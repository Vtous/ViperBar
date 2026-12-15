import Cocoa
import UserNotifications

private let kLaunchAgentLabel        = "com.local.viperbar"
private let kPrefLowBatteryThreshold = "lowBatteryThreshold"
private let kPrefIdleSeconds         = "idleSeconds"
private let kPrefSmoothEnabled       = "vb_smooth_enabled"
private let kPrefReverseEnabled      = "vb_reverse_enabled"
private let kPrefScrollStep          = "vb_scroll_step"
private let kPrefScrollSpeed         = "vb_scroll_speed"
private let kPrefScrollDuration      = "vb_scroll_duration"

final class BatteryBarView: NSView {
    private var percent: Int? = nil

    func update(percent: Int?) {
        if self.percent != percent {
            self.percent = percent
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 308, height: 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        bg.fill()

        guard let pct = percent, pct > 0 else { return }
        let ratio = CGFloat(max(0, min(100, pct))) / 100.0
        let fillRect = NSRect(x: 0, y: 0, width: max(6, bounds.width * ratio), height: bounds.height)
        let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 3, yRadius: 3)

        let color: NSColor
        if pct < 20 {
            color = .systemRed
        } else if pct < 45 {
            color = .systemYellow
        } else {
            color = NSColor(calibratedRed: 0.27, green: 0.84, blue: 0.17, alpha: 1.0) // Razer green
        }
        color.setFill()
        fillPath.fill()
    }
}

final class ViperPopoverController: NSViewController {
    private let connBadge       = NSTextField(labelWithString: "")
    private let batteryLabel    = NSTextField(labelWithString: "电量：读取中...")
    private let refreshBtn      = NSButton(title: "刷新", target: nil, action: nil)
    private let batteryBar      = BatteryBarView()

    private let dpiValLabel     = NSTextField(labelWithString: "-- DPI")
    private let customDpiBtn    = NSButton(title: "自定义...", target: nil, action: nil)
    private let dpiPresets: [UInt16] = [800, 1600, 2400, 3200, 6400]
    private lazy var dpiSegment = NSSegmentedControl(
        labels: dpiPresets.map { "\($0)" },
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )

    private let pollingPresets: [UInt16] = [125, 500, 1000]
    private lazy var pollingSegment = NSSegmentedControl(
        labels: ["125 Hz", "500 Hz", "1000 Hz"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )

    private let idleOptions: [(title: String, sec: UInt16)] = [
        ("1 分钟", 60), ("3 分钟", 180), ("5 分钟", 300), ("10 分钟", 600), ("15 分钟", 900)
    ]
    private let idlePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let alertOptions: [(title: String, pct: Int)] = [
        ("低于 20%", 20), ("低于 15%", 15), ("低于 10%", 10), ("关闭提醒", 0)
    ]
    private let alertPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    // Smooth Scroll section
    private let scrollStatusBadge = NSTextField(labelWithString: "")
    private let grantPermBtn      = NSButton(title: "前往授权", target: nil, action: nil)
    private let smoothCheckbox    = NSButton(checkboxWithTitle: "平滑滚动", target: nil, action: nil)
    private let reverseCheckbox   = NSButton(checkboxWithTitle: "反转滚轮方向", target: nil, action: nil)
    private let resetScrollBtn    = NSButton(title: "恢复默认", target: nil, action: nil)

    private let stepValLabel     = NSTextField(labelWithString: "33.6")
    private let stepSlider       = NSSlider(value: 33.6, minValue: 10.0, maxValue: 80.0, target: nil, action: nil)
    private let speedValLabel    = NSTextField(labelWithString: "2.70")
    private let speedSlider      = NSSlider(value: 2.70, minValue: 1.0, maxValue: 8.0, target: nil, action: nil)
    private let durationValLabel = NSTextField(labelWithString: "4.35")
    private let durationSlider   = NSSlider(value: 4.35, minValue: 1.0, maxValue: 8.0, target: nil, action: nil)

    private let loginCheckbox = NSButton(checkboxWithTitle: "开机自启", target: nil, action: nil)
    private let quitBtn       = NSButton(title: "退出", target: nil, action: nil)

    weak var appDelegate: AppDelegate?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 520))
        self.view = root

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 13),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -13),
        ])

        // 1. Header
        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        let title = NSTextField(labelWithString: "Razer Viper V2 Pro")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        connBadge.font = .systemFont(ofSize: 11, weight: .medium)
        connBadge.alignment = .right
        header.addArrangedSubview(title)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(connBadge)
        header.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(header)

        // 2. Battery row + bar
        let batRow = NSStackView()
        batRow.orientation = .horizontal
        batRow.alignment = .centerY
        batteryLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        batteryLabel.textColor = .secondaryLabelColor
        refreshBtn.bezelStyle = .rounded
        refreshBtn.controlSize = .mini
        refreshBtn.target = self
        refreshBtn.action = #selector(refreshClicked)
        batRow.addArrangedSubview(batteryLabel)
        batRow.addArrangedSubview(NSView())
        batRow.addArrangedSubview(refreshBtn)
        batRow.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(batRow)

        batteryBar.translatesAutoresizingMaskIntoConstraints = false
        batteryBar.widthAnchor.constraint(equalToConstant: 308).isActive = true
        batteryBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        stack.addArrangedSubview(batteryBar)

        stack.addArrangedSubview(makeSeparator())

        // 3. DPI
        let dpiHeader = NSStackView()
        dpiHeader.orientation = .horizontal
        dpiHeader.alignment = .centerY
        let dpiTitle = NSTextField(labelWithString: "DPI 灵敏度")
        dpiTitle.font = .systemFont(ofSize: 11.5, weight: .medium)
        dpiValLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        dpiValLabel.textColor = .secondaryLabelColor
        customDpiBtn.bezelStyle = .rounded
        customDpiBtn.controlSize = .mini
        customDpiBtn.target = self
        customDpiBtn.action = #selector(customDpiClicked)
        dpiHeader.addArrangedSubview(dpiTitle)
        dpiHeader.addArrangedSubview(NSView())
        dpiHeader.addArrangedSubview(dpiValLabel)
        dpiHeader.addArrangedSubview(customDpiBtn)
        dpiHeader.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(dpiHeader)

        dpiSegment.segmentStyle = .rounded
        dpiSegment.controlSize = .regular
        dpiSegment.target = self
        dpiSegment.action = #selector(dpiPresetChanged)
        dpiSegment.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(dpiSegment)

        // 4. Polling Rate
        let pollHeader = NSTextField(labelWithString: "回报率（Polling Rate）")
        pollHeader.font = .systemFont(ofSize: 11.5, weight: .medium)
        stack.addArrangedSubview(pollHeader)

        pollingSegment.segmentStyle = .rounded
        pollingSegment.controlSize = .regular
        pollingSegment.target = self
        pollingSegment.action = #selector(pollingChanged)
        pollingSegment.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(pollingSegment)

        // 5. Idle Sleep + Low Battery Alert (compact 2-column row)
        let powerRow = NSStackView()
        powerRow.orientation = .horizontal
        powerRow.alignment = .centerY
        powerRow.spacing = 6

        let idleLbl = NSTextField(labelWithString: "休眠")
        idleLbl.font = .systemFont(ofSize: 11)
        idleLbl.textColor = .secondaryLabelColor
        idlePopup.controlSize = .small
        for o in idleOptions { idlePopup.addItem(withTitle: o.title) }
        idlePopup.target = self
        idlePopup.action = #selector(idleChanged)

        let alertLbl = NSTextField(labelWithString: "低电通知")
        alertLbl.font = .systemFont(ofSize: 11)
        alertLbl.textColor = .secondaryLabelColor
        alertPopup.controlSize = .small
        for o in alertOptions { alertPopup.addItem(withTitle: o.title) }
        alertPopup.target = self
        alertPopup.action = #selector(alertChanged)

        powerRow.addArrangedSubview(idleLbl)
        powerRow.addArrangedSubview(idlePopup)
        powerRow.addArrangedSubview(NSView())
        powerRow.addArrangedSubview(alertLbl)
        powerRow.addArrangedSubview(alertPopup)
        powerRow.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(powerRow)

        stack.addArrangedSubview(makeSeparator())

        // 6. Smooth Scroll & Reverse section
        let scrollHeader = NSStackView()
        scrollHeader.orientation = .horizontal
        scrollHeader.alignment = .centerY
        let scrollTitle = NSTextField(labelWithString: "鼠标滚轮优化")
        scrollTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        scrollStatusBadge.font = .systemFont(ofSize: 10.5, weight: .medium)
        grantPermBtn.bezelStyle = .rounded
        grantPermBtn.controlSize = .mini
        grantPermBtn.target = self
        grantPermBtn.action = #selector(grantPermClicked)
        scrollHeader.addArrangedSubview(scrollTitle)
        scrollHeader.addArrangedSubview(NSView())
        scrollHeader.addArrangedSubview(scrollStatusBadge)
        scrollHeader.addArrangedSubview(grantPermBtn)
        scrollHeader.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(scrollHeader)

        let toggleRow = NSStackView()
        toggleRow.orientation = .horizontal
        toggleRow.alignment = .centerY
        toggleRow.spacing = 12
        smoothCheckbox.controlSize = .small
        smoothCheckbox.target = self
        smoothCheckbox.action = #selector(scrollToggleChanged)
        reverseCheckbox.controlSize = .small
        reverseCheckbox.target = self
        reverseCheckbox.action = #selector(scrollToggleChanged)
        resetScrollBtn.bezelStyle = .rounded
        resetScrollBtn.controlSize = .mini
        resetScrollBtn.target = self
        resetScrollBtn.action = #selector(resetScrollDefaults)
        toggleRow.addArrangedSubview(smoothCheckbox)
        toggleRow.addArrangedSubview(reverseCheckbox)
        toggleRow.addArrangedSubview(NSView())
        toggleRow.addArrangedSubview(resetScrollBtn)
        toggleRow.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(toggleRow)

        let modHint = NSTextField(labelWithString: "⌥ 加速滚动 · ⇧ 水平滚动 · ⌘ 暂禁平滑（方便缩放）")
        modHint.font = .systemFont(ofSize: 10)
        modHint.textColor = .tertiaryLabelColor
        stack.addArrangedSubview(modHint)

        // 3 Feel Sliders
        stack.addArrangedSubview(makeSliderHeader(left: "最短步长（单格滚动距离）", rightField: stepValLabel))
        stepSlider.isContinuous = true
        stepSlider.controlSize = .small
        stepSlider.target = self
        stepSlider.action = #selector(scrollParamsChanged)
        stepSlider.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(stepSlider)

        stack.addArrangedSubview(makeSliderHeader(left: "速度增益（连续滚动加速）", rightField: speedValLabel))
        speedSlider.isContinuous = true
        speedSlider.controlSize = .small
        speedSlider.target = self
        speedSlider.action = #selector(scrollParamsChanged)
        speedSlider.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(speedSlider)

        stack.addArrangedSubview(makeSliderHeader(left: "持续时间（惯性缓动时长）", rightField: durationValLabel))
        durationSlider.isContinuous = true
        durationSlider.controlSize = .small
        durationSlider.target = self
        durationSlider.action = #selector(scrollParamsChanged)
        durationSlider.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(durationSlider)

        stack.addArrangedSubview(makeSeparator())

        // 7. Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        loginCheckbox.controlSize = .small
        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginToggled)
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        quitBtn.target = self
        quitBtn.action = #selector(quitClicked)
        footer.addArrangedSubview(loginCheckbox)
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(quitBtn)
        footer.widthAnchor.constraint(equalToConstant: 308).isActive = true
        stack.addArrangedSubview(footer)
    }

    private func makeSeparator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 308).isActive = true
        return box
    }

    private func makeSliderHeader(left: String, rightField: NSTextField) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        let lbl = NSTextField(labelWithString: left)
        lbl.font = .systemFont(ofSize: 11)
        lbl.textColor = .secondaryLabelColor
        rightField.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        rightField.textColor = .secondaryLabelColor
        row.addArrangedSubview(lbl)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(rightField)
        row.widthAnchor.constraint(equalToConstant: 308).isActive = true
        return row
    }

    func refreshUI() {
        guard let app = appDelegate else { return }
        let st = app.latestStatus

        if st.connected {
            connBadge.stringValue = st.is_wireless ? "● 2.4GHz 无线" : "● USB 有线"
            connBadge.textColor = .systemGreen
        } else {
            connBadge.stringValue = "○ 未连接"
            connBadge.textColor = .tertiaryLabelColor
        }

        let effBat = app.effectiveBatteryPercent
        batteryBar.update(percent: effBat)
        if !st.connected {
            batteryLabel.stringValue = "未检测到鼠标或 USB 接收器"
        } else if st.battery_valid {
            let chg = (st.charging_valid && st.is_charging) ? " · 正在充电 ⚡" : " · 未充电"
            batteryLabel.stringValue = "电量：\(st.battery_percent)%\(chg)"
        } else if let cached = app.lastKnownBattery {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            let ts = app.lastKnownBatteryTime.map { fmt.string(from: $0) } ?? ""
            batteryLabel.stringValue = "鼠标休眠中 · 上次 \(cached)% (\(ts))"
        } else {
            batteryLabel.stringValue = "电量：读取中（轻动鼠标可唤醒）"
        }

        // DPI
        dpiSegment.isEnabled = st.connected
        customDpiBtn.isEnabled = st.connected
        if let dx = app.lastKnownDpiX, let dy = app.lastKnownDpiY {
            dpiValLabel.stringValue = (dx == dy) ? "\(dx) DPI" : "\(dx)×\(dy) DPI"
            if dx == dy, let idx = dpiPresets.firstIndex(of: dx) {
                dpiSegment.selectedSegment = idx
            } else {
                dpiSegment.selectedSegment = -1
            }
        } else {
            dpiValLabel.stringValue = "-- DPI"
            dpiSegment.selectedSegment = -1
        }

        // Polling rate
        pollingSegment.isEnabled = st.connected
        if let hz = app.lastKnownPollingHz, let idx = pollingPresets.firstIndex(of: hz) {
            pollingSegment.selectedSegment = idx
        } else {
            pollingSegment.selectedSegment = -1
        }

        // Idle & Low Battery
        idlePopup.isEnabled = st.connected
        if let idx = idleOptions.firstIndex(where: { Int($0.sec) == app.selectedIdleSeconds }) {
            idlePopup.selectItem(at: idx)
        }
        if let idx = alertOptions.firstIndex(where: { $0.pct == app.lowBatteryThreshold }) {
            alertPopup.selectItem(at: idx)
        }

        // Smooth scroll status & sliders
        let sc = app.scrollEngine
        let needTap = sc.smoothEnabled || sc.reverseEnabled
        if !needTap {
            scrollStatusBadge.stringValue = "已关闭"
            scrollStatusBadge.textColor = .tertiaryLabelColor
            grantPermBtn.isHidden = true
        } else if sc.isAccessibilityTrusted && sc.isTapActive {
            scrollStatusBadge.stringValue = "● 已生效"
            scrollStatusBadge.textColor = .systemGreen
            grantPermBtn.isHidden = true
        } else {
            scrollStatusBadge.stringValue = "需辅助功能权限"
            scrollStatusBadge.textColor = .systemOrange
            grantPermBtn.isHidden = false
        }

        smoothCheckbox.state = sc.smoothEnabled ? .on : .off
        reverseCheckbox.state = sc.reverseEnabled ? .on : .off
        stepSlider.isEnabled = sc.smoothEnabled
        speedSlider.isEnabled = sc.smoothEnabled
        durationSlider.isEnabled = sc.smoothEnabled

        let isDragging = (NSApp.currentEvent?.type == .leftMouseDragged)
        if !isDragging {
            stepSlider.doubleValue = sc.stepSize
            speedSlider.doubleValue = sc.speedGain
            durationSlider.doubleValue = sc.duration
        }
        stepValLabel.stringValue = String(format: "%.1f", sc.stepSize)
        speedValLabel.stringValue = String(format: "%.2f", sc.speedGain)
        durationValLabel.stringValue = String(format: "%.2f", sc.duration)

        loginCheckbox.state = app.isLaunchAtLoginEnabled() ? .on : .off
    }

    // MARK: - Actions
    @objc private func refreshClicked() { appDelegate?.refreshStatus() }
    @objc private func customDpiClicked() { appDelegate?.promptCustomDpi() }

    @objc private func dpiPresetChanged() {
        let idx = dpiSegment.selectedSegment
        guard idx >= 0 && idx < dpiPresets.count else { return }
        let dpi = dpiPresets[idx]
        appDelegate?.applyDpi(x: dpi, y: dpi)
    }

    @objc private func pollingChanged() {
        let idx = pollingSegment.selectedSegment
        guard idx >= 0 && idx < pollingPresets.count else { return }
        appDelegate?.applyPollingRate(pollingPresets[idx])
    }

    @objc private func idleChanged() {
        let idx = idlePopup.indexOfSelectedItem
        guard idx >= 0 && idx < idleOptions.count else { return }
        appDelegate?.applyIdleTime(idleOptions[idx].sec)
    }

    @objc private func alertChanged() {
        let idx = alertPopup.indexOfSelectedItem
        guard idx >= 0 && idx < alertOptions.count else { return }
        appDelegate?.applyLowBatteryThreshold(alertOptions[idx].pct)
    }

    @objc private func grantPermClicked() {
        appDelegate?.scrollEngine.requestAccessibilityPermission()
    }

    @objc private func scrollToggleChanged() {
        appDelegate?.updateScrollSettings(
            smooth: smoothCheckbox.state == .on,
            reverse: reverseCheckbox.state == .on,
            step: stepSlider.doubleValue,
            speed: speedSlider.doubleValue,
            duration: durationSlider.doubleValue
        )
        refreshUI()
    }

    @objc private func scrollParamsChanged() {
        stepValLabel.stringValue = String(format: "%.1f", stepSlider.doubleValue)
        speedValLabel.stringValue = String(format: "%.2f", speedSlider.doubleValue)
        durationValLabel.stringValue = String(format: "%.2f", durationSlider.doubleValue)
        appDelegate?.updateScrollSettings(
            smooth: smoothCheckbox.state == .on,
            reverse: reverseCheckbox.state == .on,
            step: stepSlider.doubleValue,
            speed: speedSlider.doubleValue,
            duration: durationSlider.doubleValue
        )
    }

    @objc private func resetScrollDefaults() {
        appDelegate?.updateScrollSettings(
            smooth: true, reverse: true,
            step: 33.6, speed: 2.70, duration: 4.35
        )
        refreshUI()
    }

    @objc private func loginToggled() {
        appDelegate?.toggleLaunchAtLogin()
        refreshUI()
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover?
    private var popoverVC: ViperPopoverController?
    private let usbQueue = DispatchQueue(label: "com.local.viperbar.usb", qos: .utility)

    let scrollEngine = SmoothScrollEngine()

    private var timer: Timer?
    private var isRefreshing = false
    private var lastStatusRenderKey: String = ""

    var latestStatus = razer_status_t()
    var lastKnownBattery: Int? = nil
    var lastKnownBatteryTime: Date? = nil
    var lastKnownDpiX: UInt16? = nil
    var lastKnownDpiY: UInt16? = nil
    var lastKnownPollingHz: UInt16? = nil
    private var notifiedLowBattery = false

    var effectiveBatteryPercent: Int? {
        if !latestStatus.connected { return nil }
        if latestStatus.battery_valid { return Int(latestStatus.battery_percent) }
        return lastKnownBattery
    }

    var lowBatteryThreshold: Int {
        get {
            if UserDefaults.standard.object(forKey: kPrefLowBatteryThreshold) == nil { return 20 }
            return UserDefaults.standard.integer(forKey: kPrefLowBatteryThreshold)
        }
        set { UserDefaults.standard.set(newValue, forKey: kPrefLowBatteryThreshold) }
    }

    var selectedIdleSeconds: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: kPrefIdleSeconds)
            return v > 0 ? v : 300
        }
        set { UserDefaults.standard.set(newValue, forKey: kPrefIdleSeconds) }
    }

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(kLaunchAgentLabel).plist")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        // Restore smooth scroll settings
        let ud = UserDefaults.standard
        scrollEngine.smoothEnabled  = (ud.object(forKey: kPrefSmoothEnabled) == nil) ? true : ud.bool(forKey: kPrefSmoothEnabled)
        scrollEngine.reverseEnabled = (ud.object(forKey: kPrefReverseEnabled) == nil) ? true : ud.bool(forKey: kPrefReverseEnabled)
        scrollEngine.stepSize       = (ud.object(forKey: kPrefScrollStep) == nil) ? 33.6 : ud.double(forKey: kPrefScrollStep)
        scrollEngine.speedGain      = (ud.object(forKey: kPrefScrollSpeed) == nil) ? 2.70 : ud.double(forKey: kPrefScrollSpeed)
        scrollEngine.duration       = (ud.object(forKey: kPrefScrollDuration) == nil) ? 4.35 : ud.double(forKey: kPrefScrollDuration)
        scrollEngine.onPermissionStatusChanged = { [weak self] _ in
            DispatchQueue.main.async {
                if self?.popover?.isShown == true {
                    self?.popoverVC?.refreshUI()
                }
            }
        }
        scrollEngine.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.target = self
            btn.action = #selector(togglePopover)
        }

        updateStatusButton()
        refreshStatus(full: true)

        // Lightweight 5-minute background battery poll with 30s timer coalescing
        let pollTimer = Timer.scheduledTimer(withTimeInterval: 300.0, repeats: true) { [weak self] _ in
            self?.refreshStatus(full: false)
        }
        pollTimer.tolerance = 30.0
        timer = pollTimer

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        scrollEngine.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleSystemWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.refreshStatus(full: true)
            self?.scrollEngine.start()
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if let existing = popover, existing.isShown {
            existing.performClose(nil)
            return
        }

        // Lazily create popover & view hierarchy on demand; released in popoverDidClose to minimize RAM
        let vc = ViperPopoverController()
        vc.appDelegate = self
        let pop = NSPopover()
        pop.delegate = self
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.animates = true

        self.popoverVC = vc
        self.popover = pop

        _ = vc.view
        vc.refreshUI()
        refreshStatus(full: true)
        NSApp.activate(ignoringOtherApps: true)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        popoverVC = nil
    }

    func refreshStatus(full: Bool = true) {
        if isRefreshing { return }
        isRefreshing = true
        usbQueue.async { [weak self] in
            let status = full ? razer_read_status() : razer_read_battery_only()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isRefreshing = false
                self.applyStatus(status)
            }
        }
    }

    private func applyStatus(_ status: razer_status_t) {
        latestStatus = status
        if status.connected {
            if status.battery_valid {
                lastKnownBattery = Int(status.battery_percent)
                lastKnownBatteryTime = Date()
                checkLowBatteryNotification(percent: Int(status.battery_percent), isCharging: status.is_charging)
            }
            if status.dpi_valid {
                lastKnownDpiX = status.dpi_x
                lastKnownDpiY = status.dpi_y
            }
            if status.polling_valid {
                lastKnownPollingHz = status.polling_hz
            }
        } else {
            lastKnownBattery = nil
            lastKnownBatteryTime = nil
            lastKnownDpiX = nil
            lastKnownDpiY = nil
            lastKnownPollingHz = nil
        }

        updateStatusButton()
        if popover?.isShown == true {
            popoverVC?.refreshUI()
        }
    }

    private func checkLowBatteryNotification(percent: Int, isCharging: Bool) {
        let threshold = lowBatteryThreshold
        guard threshold > 0 else { return }
        if isCharging || percent >= threshold + 5 {
            notifiedLowBattery = false
            return
        }
        if percent <= threshold && !notifiedLowBattery {
            notifiedLowBattery = true
            let content = UNMutableNotificationContent()
            content.title = "Razer Viper V2 Pro 电量偏低"
            content.body = "当前鼠标电量仅剩 \(percent)%，建议及时充电。"
            content.sound = .default
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "viperbar.lowbattery", content: content, trigger: nil)
            )
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let eff = effectiveBatteryPercent
        let isLowBattery = (eff != nil && eff! < 20)
        let iconName = latestStatus.connected ? "computermouse.fill" : "computermouse"

        let titleText: String
        if !latestStatus.connected {
            titleText = " --"
        } else if latestStatus.battery_valid {
            let prefix = (latestStatus.charging_valid && latestStatus.is_charging) ? " ⚡" : " "
            titleText = "\(prefix)\(latestStatus.battery_percent)%"
        } else if let cached = lastKnownBattery {
            titleText = " \(cached)%"
        } else {
            titleText = " --"
        }

        let renderKey = "\(iconName)|\(isLowBattery)|\(titleText)"
        if renderKey == lastStatusRenderKey { return }
        lastStatusRenderKey = renderKey

        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Razer Viper V2 Pro") {
            let sizeConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let configured: NSImage
            if isLowBattery {
                let colorConfig = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
                configured = image.withSymbolConfiguration(sizeConfig.applying(colorConfig)) ?? image
                configured.isTemplate = false
            } else {
                configured = image.withSymbolConfiguration(sizeConfig) ?? image
                configured.isTemplate = true
            }
            button.image = configured
            button.imagePosition = .imageLeading
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        ]
        button.attributedTitle = NSAttributedString(string: titleText, attributes: attrs)
    }

    // MARK: - Hardware Controls
    func promptCustomDpi() {
        popover?.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "自定义 DPI"
        alert.informativeText = "输入 100–30000 之间的数值（如 1600），或用逗号分隔 X/Y 轴（如 1600,1800）："
        alert.addButton(withTitle: "应用")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        if let dx = lastKnownDpiX, let dy = lastKnownDpiY {
            input.stringValue = (dx == dy) ? "\(dx)" : "\(dx),\(dy)"
        } else {
            input.stringValue = "1600"
        }
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            let raw = input.stringValue
                .replacingOccurrences(of: "，", with: ",")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 1, let v = Int(parts[0]), v >= 100, v <= 30000 {
                applyDpi(x: UInt16(v), y: UInt16(v))
            } else if parts.count == 2,
                      let vx = Int(parts[0]), let vy = Int(parts[1]),
                      vx >= 100, vx <= 30000, vy >= 100, vy <= 30000 {
                applyDpi(x: UInt16(vx), y: UInt16(vy))
            }
        }
    }

    func applyDpi(x: UInt16, y: UInt16) {
        usbQueue.async { [weak self] in
            let ok = razer_set_dpi(x, y)
            let status = razer_read_status()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok {
                    self.lastKnownDpiX = x
                    self.lastKnownDpiY = y
                }
                self.applyStatus(status)
            }
        }
    }

    func applyPollingRate(_ hz: UInt16) {
        usbQueue.async { [weak self] in
            let ok = razer_set_polling_rate(hz)
            let status = razer_read_status()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok { self.lastKnownPollingHz = hz }
                self.applyStatus(status)
            }
        }
    }

    func applyIdleTime(_ seconds: UInt16) {
        usbQueue.async { [weak self] in
            let ok = razer_set_idle_time(seconds)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok {
                    self.selectedIdleSeconds = Int(seconds)
                    if self.popover?.isShown == true { self.popoverVC?.refreshUI() }
                }
            }
        }
    }

    func applyLowBatteryThreshold(_ pct: Int) {
        lowBatteryThreshold = pct
        notifiedLowBattery = false
        if pct >= 5 && pct <= 25 {
            usbQueue.async { _ = razer_set_low_battery_threshold(UInt8(pct)) }
        }
    }

    func updateScrollSettings(smooth: Bool, reverse: Bool, step: Double, speed: Double, duration: Double) {
        let ud = UserDefaults.standard
        ud.set(smooth, forKey: kPrefSmoothEnabled)
        ud.set(reverse, forKey: kPrefReverseEnabled)
        ud.set(step, forKey: kPrefScrollStep)
        ud.set(speed, forKey: kPrefScrollSpeed)
        ud.set(duration, forKey: kPrefScrollDuration)

        scrollEngine.stepSize = step
        scrollEngine.speedGain = speed
        scrollEngine.duration = duration
        scrollEngine.smoothEnabled = smooth
        scrollEngine.reverseEnabled = reverse
    }

    // MARK: - Launch at Login
    func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    func toggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled() {
            try? FileManager.default.removeItem(at: launchAgentURL)
        } else {
            guard let execPath = Bundle.main.executablePath else { return }
            let dir = launchAgentURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": kLaunchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive",
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL, options: .atomic)
            }
        }
    }
}

// MARK: - Entry Point
if CommandLine.arguments.contains("--test") {
    let st = razer_read_status()
    if !st.connected {
        fputs("未检测到 Razer Viper V2 Pro\n", stderr)
        exit(2)
    }
    print("Connected: \(st.is_wireless ? "Wireless" : "Wired") (PID=0x\(String(st.product_id, radix: 16)))")
    if st.battery_valid { print("Battery: \(st.battery_percent)% (raw=\(st.battery_raw)/255)") }
    if st.dpi_valid { print("DPI: \(st.dpi_x)x\(st.dpi_y)") }
    if st.polling_valid { print("Polling Rate: \(st.polling_hz) Hz") }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
