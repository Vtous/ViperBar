import Cocoa
import CoreGraphics

private let kViperBarScrollMagic: Int64 = 0x5649505242415201

final class SmoothScrollEngine {
    // Configurable user parameters (defaulting to crisp, trackpad-like feel)
    var smoothEnabled: Bool = true { didSet { updateTapState() } }
    var reverseEnabled: Bool = true { didSet { updateTapState() } }

    var stepSize: Double = 33.6      // Base pixel distance per discrete wheel notch
    var speedGain: Double = 2.70     // Acceleration multiplier on rapid consecutive notches
    var duration: Double = 4.35      // Glide decay duration factor (1.0 .. 8.0)

    var onPermissionStatusChanged: ((Bool) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permPollTimer: Timer?

    // 120Hz animation state (protected by stateLock)
    private let stateLock = NSLock()
    private var remY: Double = 0.0
    private var remX: Double = 0.0
    private var accumY: Double = 0.0
    private var accumX: Double = 0.0
    private var lastWheelTime: CFAbsoluteTime = 0.0
    private var animTimer: DispatchSourceTimer?
    private var animRunning: Bool = false

    private let animQueue = DispatchQueue(label: "com.local.viperbar.scrollanim", qos: .userInteractive)

    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    var isTapActive: Bool {
        eventTap != nil
    }

    func start() {
        updateTapState()
    }

    func stop() {
        permPollTimer?.invalidate()
        permPollTimer = nil
        teardownTap()
        stopAnimationTimer()
    }

    func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPermissionPolling()
    }

    private func updateTapState() {
        let needed = smoothEnabled || reverseEnabled
        if !needed {
            teardownTap()
            stopAnimationTimer()
            permPollTimer?.invalidate()
            permPollTimer = nil
            return
        }

        if !AXIsProcessTrusted() {
            teardownTap()
            startPermissionPolling()
            onPermissionStatusChanged?(false)
            return
        }

        permPollTimer?.invalidate()
        permPollTimer = nil
        if eventTap == nil {
            setupTap()
        }
        onPermissionStatusChanged?(eventTap != nil)
    }

    private func startPermissionPolling() {
        if permPollTimer != nil { return }
        permPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if AXIsProcessTrusted() {
                self.permPollTimer?.invalidate()
                self.permPollTimer = nil
                self.updateTapState()
            }
        }
    }

    private func setupTap() {
        teardownTap()

        let mask: CGEventMask = (1 << CGEventType.scrollWheel.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                let engine = Unmanaged<SmoothScrollEngine>.fromOpaque(userInfo).takeUnretainedValue()
                return engine.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func teardownTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .scrollWheel else {
            return Unmanaged.passUnretained(event)
        }

        // Pass through our own synthesized smooth events immediately
        if event.getIntegerValueField(.eventSourceUserData) == kViperBarScrollMagic {
            return Unmanaged.passUnretained(event)
        }

        // Preserve native Apple Trackpad / Magic Mouse continuous gesture scrolling untouched
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous)
        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        if isContinuous != 0 || phase != 0 || momentumPhase != 0 {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let cmdHeld   = flags.contains(.maskCommand)
        let shiftHeld = flags.contains(.maskShift)
        let optHeld   = flags.contains(.maskAlternate)

        var rawY = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        var rawX = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        let lineY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let lineX = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)

        if rawY == 0 && lineY != 0 { rawY = Double(lineY) * 10.0 }
        if rawX == 0 && lineX != 0 { rawX = Double(lineX) * 10.0 }
        if rawY == 0 && rawX == 0 {
            return Unmanaged.passUnretained(event)
        }

        // Apply mouse-only scroll direction reversal
        let dirSign: Double = reverseEnabled ? -1.0 : 1.0

        // When smooth scroll is off, OR Command key is held (for crisp zoom), pass discrete event
        if !smoothEnabled || cmdHeld {
            if reverseEnabled {
                if lineY != 0 { event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lineY) }
                if lineX != 0 { event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: -lineX) }
                let ptY = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                let ptX = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
                event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -ptY)
                event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: -ptX)
                let fxY = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
                let fxX = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fxY)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -fxX)
            }
            return Unmanaged.passUnretained(event)
        }

        // Determine signed notch step
        let notchesY: Double = (lineY != 0) ? Double(lineY) : (rawY > 0 ? 1.0 : (rawY < 0 ? -1.0 : 0.0))
        let notchesX: Double = (lineX != 0) ? Double(lineX) : (rawX > 0 ? 1.0 : (rawX < 0 ? -1.0 : 0.0))

        let now = CFAbsoluteTimeGetCurrent()
        stateLock.lock()
        let dt = now - lastWheelTime
        lastWheelTime = now

        // Velocity boost for rapid consecutive wheel clicks
        let rapidWindow = 0.20
        let rapidFactor = (dt > 0.001 && dt < rapidWindow) ? ((rapidWindow - dt) / rapidWindow) : 0.0
        let gainMult = 1.0 + max(0.0, speedGain - 1.0) * rapidFactor
        let optMult: Double = optHeld ? 2.2 : 1.0

        var addY = notchesY * dirSign * stepSize * gainMult * optMult
        var addX = notchesX * dirSign * stepSize * gainMult * optMult

        // Shift key converts vertical wheel scroll into horizontal scroll
        if shiftHeld && addY != 0 {
            addX += addY
            addY = 0
        }

        // Cancel opposite momentum immediately for snappy direction changes
        if (addY > 0 && remY < 0) || (addY < 0 && remY > 0) {
            remY = 0
            accumY = 0
        }
        if (addX > 0 && remX < 0) || (addX < 0 && remX > 0) {
            remX = 0
            accumX = 0
        }

        remY += addY
        remX += addX

        // Clamp runaway distance
        let maxRem = stepSize * 45.0
        remY = max(-maxRem, min(maxRem, remY))
        remX = max(-maxRem, min(maxRem, remX))

        let shouldStart = !animRunning
        if shouldStart { animRunning = true }
        stateLock.unlock()

        if shouldStart {
            startAnimationTimer()
        }

        // Swallow original discrete wheel event (replaced by smooth synthesized frames)
        return nil
    }

    private func startAnimationTimer() {
        animQueue.async { [weak self] in
            guard let self = self else { return }
            if self.animTimer != nil { return }

            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.animQueue)
            // 120Hz frame tick (8.33ms) for ultra-fluid motion on 60Hz & 120Hz displays
            timer.schedule(deadline: .now(), repeating: .microseconds(8333), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in
                self?.animationTick()
            }
            self.animTimer = timer
            timer.resume()
        }
    }

    private func stopAnimationTimer() {
        animQueue.async { [weak self] in
            guard let self = self else { return }
            self.animTimer?.cancel()
            self.animTimer = nil
            self.stateLock.lock()
            self.animRunning = false
            self.remY = 0
            self.remX = 0
            self.accumY = 0
            self.accumX = 0
            self.stateLock.unlock()
        }
    }

    private func animationTick() {
        let dt = 1.0 / 120.0

        stateLock.lock()
        let tau = 0.035 + max(0.5, min(10.0, duration)) * 0.028
        let frac = 1.0 - exp(-dt / tau)

        let stepY = remY * frac
        let stepX = remX * frac
        remY -= stepY
        remX -= stepX

        accumY += stepY
        accumX += stepX

        let emitY = Int32(accumY.rounded(.towardZero))
        let emitX = Int32(accumX.rounded(.towardZero))
        accumY -= Double(emitY)
        accumX -= Double(emitX)

        let finished = (abs(remY) < 0.25 && abs(remX) < 0.25 && emitY == 0 && emitX == 0)
        if finished {
            remY = 0
            remX = 0
            accumY = 0
            accumX = 0
            animRunning = false
        }
        stateLock.unlock()

        if emitY != 0 || emitX != 0 {
            if let ev = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: emitY,
                wheel2: emitX,
                wheel3: 0
            ) {
                ev.setIntegerValueField(.eventSourceUserData, value: kViperBarScrollMagic)
                ev.post(tap: .cgSessionEventTap)
            }
        }

        if finished {
            animTimer?.cancel()
            animTimer = nil
        }
    }
}
