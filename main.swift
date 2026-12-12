import Cocoa
import UserNotifications

private let kLaunchAgentLabel = "com.local.viperbar"
private let kPrefLowBatteryThreshold = "lowBatteryThreshold"
private let kPrefIdleSeconds = "idleSeconds"

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let usbQueue = DispatchQueue(label: "com.local.viperbar.usb", qos: .utility)

    private var timer: Timer?
    private var isRefreshing = false

    private var latestStatus = razer_status_t()
    private var lastKnownBattery: Int? = nil
    private var lastKnownBatteryTime: Date? = nil
    private var lastKnownDpiX: UInt16? = nil
    private var lastKnownDpiY: UInt16? = nil
    private var lastKnownPollingHz: UInt16? = nil
    private var notifiedLowBattery = false

    private let dpiPresets: [UInt16] = [400, 800, 1200, 1600, 2400, 3200, 4000, 6400, 8000]
    private let pollingPresets: [UInt16] = [1000, 500, 125]
    private let idlePresets: [(title: String, seconds: UInt16)] = [
        ("1 分钟", 60),
        ("3 分钟", 180),
        ("5 分钟", 300),
        ("10 分钟", 600),
        ("15 分钟", 900),
    ]
    private let lowBatteryPresets: [(title: String, percent: Int)] = [
        ("低于 20% 提醒", 20),
        ("低于 15% 提醒", 15),
        ("低于 10% 提醒", 10),
        ("关闭提醒", 0),
    ]

    private var lowBatteryThreshold: Int {
        get {
            if UserDefaults.standard.object(forKey: kPrefLowBatteryThreshold) == nil {
                return 20
            }
            return UserDefaults.standard.integer(forKey: kPrefLowBatteryThreshold)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: kPrefLowBatteryThreshold)
        }
    }

    private var selectedIdleSeconds: Int {
        get { UserDefaults.standard.integer(forKey: kPrefIdleSeconds) }
        set { UserDefaults.standard.set(newValue, forKey: kPrefIdleSeconds) }
    }

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(kLaunchAgentLabel).plist")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar instances
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        // Request notification permission for low-battery alerts
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu

        updateStatusButton()
        rebuildMenu()

        // Initial refresh
        refreshStatus()

        // Gentle periodic polling every 120 seconds
        timer = Timer.scheduledTimer(withTimeInterval: 120.0, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }

        // Refresh after Mac wakes from sleep
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleSystemWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.refreshStatus()
        }
    }

    // MARK: - NSMenuDelegate
    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
        refreshStatus()
    }

    // MARK: - USB Polling
    @objc private func refreshStatus() {
        if isRefreshing { return }
        isRefreshing = true

        usbQueue.async { [weak self] in
            let status = razer_read_status()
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
        rebuildMenu()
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
            let request = UNNotificationRequest(
                identifier: "viperbar.lowbattery",
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request)
        }
    }

    // MARK: - Status Bar Rendering
    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let effectiveBattery: Int?
        if !latestStatus.connected {
            effectiveBattery = nil
        } else if latestStatus.battery_valid {
            effectiveBattery = Int(latestStatus.battery_percent)
        } else {
            effectiveBattery = lastKnownBattery
        }
        let isLowBattery = (effectiveBattery != nil && effectiveBattery! < 20)

        let iconName = latestStatus.connected ? "computermouse.fill" : "computermouse"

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

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        ]
        button.attributedTitle = NSAttributedString(string: titleText, attributes: attrs)
        button.toolTip = buildTooltip()
    }

    private func buildTooltip() -> String {
        if !latestStatus.connected {
            return "Razer Viper V2 Pro 未连接"
        }
        var lines: [String] = []
        lines.append("Razer Viper V2 Pro (\(latestStatus.is_wireless ? "2.4GHz 无线" : "USB 有线"))")
        if latestStatus.battery_valid {
            let chg = (latestStatus.charging_valid && latestStatus.is_charging) ? " · 充电中" : ""
            lines.append("电量: \(latestStatus.battery_percent)%\(chg)")
        } else if let cached = lastKnownBattery {
            lines.append("电量: \(cached)% (鼠标休眠中)")
        }
        if let dx = lastKnownDpiX, let dy = lastKnownDpiY {
            let dpiText = (dx == dy) ? "\(dx)" : "\(dx)×\(dy)"
            let hzText = lastKnownPollingHz.map { " · \($0) Hz" } ?? ""
            lines.append("配置: \(dpiText) DPI\(hzText)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Menu Construction
    private func rebuildMenu() {
        menu.removeAllItems()

        // 1. Device Header
        let headerTitle: String
        if latestStatus.connected {
            let mode = latestStatus.is_wireless ? "2.4GHz 无线" : "USB 有线"
            headerTitle = "Razer Viper V2 Pro（\(mode)）"
        } else {
            headerTitle = "Razer Viper V2 Pro（未连接）"
        }
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        // 2. Battery Details
        let batteryLine: String
        if !latestStatus.connected {
            batteryLine = "请检查 USB 接收器或数据线"
        } else if latestStatus.battery_valid {
            let chg = (latestStatus.charging_valid && latestStatus.is_charging) ? "正在充电" : "未充电"
            batteryLine = "电量：\(latestStatus.battery_percent)% · \(chg)"
        } else if let cached = lastKnownBattery {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            let ts = lastKnownBatteryTime.map { fmt.string(from: $0) } ?? ""
            batteryLine = "休眠中 · 上次电量：\(cached)% (\(ts))"
        } else {
            batteryLine = "电量：读取中（动一下鼠标可唤醒）"
        }
        let batItem = NSMenuItem(title: batteryLine, action: nil, keyEquivalent: "")
        batItem.isEnabled = false
        menu.addItem(batItem)

        // 3. DPI & Polling Summary
        if latestStatus.connected {
            let dpiStr: String
            if let dx = lastKnownDpiX, let dy = lastKnownDpiY {
                dpiStr = (dx == dy) ? "\(dx) DPI" : "\(dx)×\(dy) DPI"
            } else {
                dpiStr = "-- DPI"
            }
            let hzStr = lastKnownPollingHz.map { "\($0) Hz" } ?? "-- Hz"
            let cfgItem = NSMenuItem(title: "当前：\(dpiStr) · \(hzStr)", action: nil, keyEquivalent: "")
            cfgItem.isEnabled = false
            menu.addItem(cfgItem)
        }

        menu.addItem(.separator())

        // 4. DPI Submenu
        let dpiMenuItem = NSMenuItem(title: "DPI 设置", action: nil, keyEquivalent: "")
        let dpiSubmenu = NSMenu()
        for preset in dpiPresets {
            let item = NSMenuItem(title: "\(preset) DPI", action: #selector(selectDpiPreset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(preset)
            item.isEnabled = latestStatus.connected
            if let dx = lastKnownDpiX, let dy = lastKnownDpiY, dx == preset && dy == preset {
                item.state = .on
            }
            dpiSubmenu.addItem(item)
        }
        dpiSubmenu.addItem(.separator())
        let customDpiItem = NSMenuItem(title: "自定义 DPI...", action: #selector(promptCustomDpi), keyEquivalent: "")
        customDpiItem.target = self
        customDpiItem.isEnabled = latestStatus.connected
        if let dx = lastKnownDpiX, let dy = lastKnownDpiY, !(dx == dy && dpiPresets.contains(dx)) {
            customDpiItem.title = "自定义 DPI...（当前 \(dx == dy ? "\(dx)" : "\(dx)×\(dy)")）"
            customDpiItem.state = .on
        }
        dpiSubmenu.addItem(customDpiItem)
        dpiMenuItem.submenu = dpiSubmenu
        menu.addItem(dpiMenuItem)

        // 5. Polling Rate Submenu
        let pollingMenuItem = NSMenuItem(title: "回报率", action: nil, keyEquivalent: "")
        let pollingSubmenu = NSMenu()
        for hz in pollingPresets {
            let item = NSMenuItem(title: "\(hz) Hz", action: #selector(selectPollingRate(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(hz)
            item.isEnabled = latestStatus.connected
            if lastKnownPollingHz == hz {
                item.state = .on
            }
            pollingSubmenu.addItem(item)
        }
        pollingMenuItem.submenu = pollingSubmenu
        menu.addItem(pollingMenuItem)

        // 6. Idle Sleep Submenu
        let idleMenuItem = NSMenuItem(title: "自动休眠时间", action: nil, keyEquivalent: "")
        let idleSubmenu = NSMenu()
        for preset in idlePresets {
            let item = NSMenuItem(title: preset.title, action: #selector(selectIdleTime(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(preset.seconds)
            item.isEnabled = latestStatus.connected
            if selectedIdleSeconds == Int(preset.seconds) {
                item.state = .on
            }
            idleSubmenu.addItem(item)
        }
        idleMenuItem.submenu = idleSubmenu
        menu.addItem(idleMenuItem)

        // 7. Low Battery Alert Submenu
        let alertMenuItem = NSMenuItem(title: "低电量提醒", action: nil, keyEquivalent: "")
        let alertSubmenu = NSMenu()
        for preset in lowBatteryPresets {
            let item = NSMenuItem(title: preset.title, action: #selector(selectLowBatteryThreshold(_:)), keyEquivalent: "")
            item.target = self
            item.tag = preset.percent
            if lowBatteryThreshold == preset.percent {
                item.state = .on
            }
            alertSubmenu.addItem(item)
        }
        alertMenuItem.submenu = alertSubmenu
        menu.addItem(alertMenuItem)

        menu.addItem(.separator())

        // 8. Refresh
        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(refreshStatus), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        // 9. Launch at Login
        let loginItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        // 10. Quit
        let quitItem = NSMenuItem(title: "退出 ViperBar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions
    @objc private func selectDpiPreset(_ sender: NSMenuItem) {
        let dpi = UInt16(sender.tag)
        applyDpi(x: dpi, y: dpi)
    }

    @objc private func promptCustomDpi() {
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
            } else {
                let err = NSAlert()
                err.messageText = "输入无效"
                err.informativeText = "请输入 100 到 30000 之间的整数。"
                err.runModal()
            }
        }
    }

    private func applyDpi(x: UInt16, y: UInt16) {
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

    @objc private func selectPollingRate(_ sender: NSMenuItem) {
        let hz = UInt16(sender.tag)
        usbQueue.async { [weak self] in
            let ok = razer_set_polling_rate(hz)
            let status = razer_read_status()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok {
                    self.lastKnownPollingHz = hz
                }
                self.applyStatus(status)
            }
        }
    }

    @objc private func selectIdleTime(_ sender: NSMenuItem) {
        let seconds = UInt16(sender.tag)
        usbQueue.async { [weak self] in
            let ok = razer_set_idle_time(seconds)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok {
                    self.selectedIdleSeconds = Int(seconds)
                    self.rebuildMenu()
                }
            }
        }
    }

    @objc private func selectLowBatteryThreshold(_ sender: NSMenuItem) {
        let pct = sender.tag
        lowBatteryThreshold = pct
        notifiedLowBattery = false
        rebuildMenu()

        if pct >= 5 && pct <= 25 {
            usbQueue.async {
                _ = razer_set_low_battery_threshold(UInt8(pct))
            }
        }
    }

    // MARK: - Launch at Login (LaunchAgent)
    private func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    @objc private func toggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled() {
            try? FileManager.default.removeItem(at: launchAgentURL)
        } else {
            installLaunchAgent()
        }
        rebuildMenu()
    }

    private func installLaunchAgent() {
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

    @objc private func quitApp() {
        NSApp.terminate(nil)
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
    if st.battery_valid {
        print("Battery: \(st.battery_percent)% (raw=\(st.battery_raw)/255), Charging: \(st.is_charging)")
    } else {
        print("Battery: unavailable (mouse may be sleeping)")
    }
    if st.dpi_valid {
        print("DPI: \(st.dpi_x)x\(st.dpi_y)")
        if CommandLine.arguments.contains("--test-write") {
            let ok = razer_set_dpi(st.dpi_x, st.dpi_y)
            print("Write DPI (\(st.dpi_x)x\(st.dpi_y)): \(ok ? "OK" : "FAILED")")
        }
    }
    if st.polling_valid {
        print("Polling Rate: \(st.polling_hz) Hz")
    }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
