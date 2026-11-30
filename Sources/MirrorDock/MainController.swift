import AppKit

/// A rounded panel that follows light/dark appearance.
final class Card: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

final class MainController: NSObject, NSTextFieldDelegate {

    let view: NSView

    private let monitor = DeviceMonitor()
    private let mirror = Mirror()

    // Header
    private let statusPill = NSTextField(labelWithString: "searching")
    private let transportBadge = NSTextField(labelWithString: "")

    // Device
    private let devicePopup = NSPopUpButton()
    private let modelLabel = NSTextField(labelWithString: "No device")
    private let detailLabel = NSTextField(labelWithString: "Plug in the phone with USB debugging enabled.")
    private let batteryLabel = NSTextField(labelWithString: "")
    private let dot = NSView()

    // Buttons
    private var startButton: NSButton!
    private var stopButton: NSButton!
    private var quickButtons: [NSButton] = []
    private var wirelessButtons: [NSButton] = []

    // Wireless
    private let addressField = NSTextField(string: "")
    private let pairField = NSTextField(string: "")
    private let codeField = NSTextField(string: "")

    // Quality
    private let presetControl = NSSegmentedControl(labels: ["Fast", "Balanced", "Sharp"],
                                                   trackingMode: .selectOne, target: nil, action: nil)
    private let sizePopup = NSPopUpButton()
    private let bitratePopup = NSPopUpButton()
    private let fpsPopup = NSPopUpButton()
    private let audioSwitch = NSButton(checkboxWithTitle: "Forward audio", target: nil, action: nil)
    private let screenOffSwitch = NSButton(checkboxWithTitle: "Turn the phone screen off while mirroring",
                                           target: nil, action: nil)
    private let onTopSwitch = NSButton(checkboxWithTitle: "Keep the mirror window on top", target: nil, action: nil)
    private let fullscreenSwitch = NSButton(checkboxWithTitle: "Open the mirror fullscreen", target: nil, action: nil)
    private let awakeSwitch = NSButton(checkboxWithTitle: "Keep the device awake", target: nil, action: nil)

    private let logView = NSTextView()

    private var devices: [Device] = []
    private var device: Device?
    private var wirelessTarget: String = ""

    private static let sizes = [720, 1024, 1280, 1920]
    private static let bitrates = [4, 8, 16, 24]
    private static let fpsValues = [30, 60]
    private static let presets: [(Int, Int, Int)] = [(720, 4, 30), (1024, 8, 60), (1280, 16, 60)]

    override init() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 840))
        super.init()

        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 14
        root.alignment = .leading
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18)
        ])

        for section in [headerRow(), deviceCard(), mirrorCard(), controlsCard(), wirelessCard(),
                        qualityCard(), logCard()] {
            root.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }

        loadStoredSettings()
        wire()
        refreshDevices(nil)
        mirror.onLog = { [weak self] text in self?.appendLog(text) }
        mirror.onExit = { [weak self] in
            self?.appendLog("\n[mirror stopped]\n")
            self?.updateButtons()
        }
    }

    // ---------------------------------------------------------------- helpers

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        return l
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let l = label(text.uppercased(), size: 10, weight: .semibold, color: .tertiaryLabelColor)
        return l
    }

    private func hstack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        s.alignment = .centerY
        return s
    }

    private func vstack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.spacing = spacing
        s.alignment = .leading
        return s
    }

    private func card(_ content: NSView) -> NSView {
        let card = Card()
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])
        return card
    }

    private func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    // ------------------------------------------------------------------ cards

    private func headerRow() -> NSView {
        let title = label("MirrorDock", size: 13, weight: .semibold)
        let subtitle = label("Android screen mirroring over USB or Wi-Fi", size: 11, color: .secondaryLabelColor)

        statusPill.font = .systemFont(ofSize: 10, weight: .semibold)
        statusPill.textColor = .secondaryLabelColor
        statusPill.alignment = .center
        statusPill.wantsLayer = true
        statusPill.layer?.cornerRadius = 8
        statusPill.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        statusPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
        statusPill.heightAnchor.constraint(equalToConstant: 18).isActive = true

        return hstack([title, subtitle, spacer(), statusPill])
    }

    private func deviceCard() -> NSView {
        modelLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        batteryLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true

        transportBadge.font = .systemFont(ofSize: 10, weight: .medium)
        transportBadge.textColor = .secondaryLabelColor
        transportBadge.wantsLayer = true
        transportBadge.layer?.cornerRadius = 6
        transportBadge.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        transportBadge.alignment = .center
        transportBadge.translatesAutoresizingMaskIntoConstraints = false
        transportBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        transportBadge.heightAnchor.constraint(equalToConstant: 16).isActive = true

        devicePopup.isHidden = true
        devicePopup.target = self
        devicePopup.action = #selector(devicePicked)

        let text = vstack([hstack([modelLabel, transportBadge], spacing: 8), detailLabel], spacing: 3)
        let battery = vstack([batteryLabel, label("battery", size: 9, color: .tertiaryLabelColor)], spacing: 0)
        battery.alignment = .trailing

        let top = hstack([dot, text, spacer(), devicePopup, battery], spacing: 10)
        return card(vstack([sectionTitle("Device"), top], spacing: 8))
    }

    private func mirrorCard() -> NSView {
        startButton = NSButton(title: "Start mirroring", target: self, action: #selector(startMirror))
        startButton.bezelStyle = .rounded
        startButton.controlSize = .large
        startButton.keyEquivalent = "\r"
        stopButton = NSButton(title: "Stop", target: self, action: #selector(stopMirror))
        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .large

        presetControl.selectedSegment = 1
        presetControl.target = self
        presetControl.action = #selector(presetChanged)

        let hint = label("The screen opens in its own window — click, drag and type there to control the phone.",
                         size: 11, color: .secondaryLabelColor)

        let top = hstack([startButton, stopButton, spacer(), presetControl], spacing: 10)
        return card(vstack([sectionTitle("Mirror"), top, hint], spacing: 10))
    }

    private func controlsCard() -> NSView {
        func button(_ name: String, _ symbol: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: name, target: self, action: action)
            b.bezelStyle = .rounded
            b.imagePosition = .imageAbove
            b.imageScaling = .scaleProportionallyDown
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                b.image = img
            }
            b.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return b
        }

        let buttons = [
            button("Home", "house", #selector(actHome)),
            button("Back", "arrow.uturn.backward", #selector(actBack)),
            button("Recents", "square.on.square", #selector(actRecents)),
            button("Wake", "sun.max", #selector(actPower)),
            button("Rotate", "arrow.clockwise", #selector(actRotate)),
            button("Vol \u{2212}", "speaker.minus", #selector(actVolDown)),
            button("Vol +", "speaker.plus", #selector(actVolUp)),
            button("Shot", "camera", #selector(actShot))
        ]
        quickButtons = buttons
        let grid = NSStackView(views: buttons)
        grid.orientation = .horizontal
        grid.distribution = .fillEqually
        grid.spacing = 6

        let stack = vstack([sectionTitle("Controls"), grid], spacing: 8)
        grid.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return card(stack)
    }

    private func wirelessCard() -> NSView {
        addressField.placeholderString = "192.168.1.7:5555"
        addressField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        addressField.widthAnchor.constraint(equalToConstant: 168).isActive = true

        pairField.placeholderString = "ip:pairing-port"
        pairField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        pairField.widthAnchor.constraint(equalToConstant: 150).isActive = true

        codeField.placeholderString = "6-digit code"
        codeField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        codeField.widthAnchor.constraint(equalToConstant: 96).isActive = true

        let enable = NSButton(title: "Enable over Wi-Fi", target: self, action: #selector(enableWireless))
        enable.bezelStyle = .rounded
        let pair = NSButton(title: "Pair", target: self, action: #selector(pairDevice))
        pair.bezelStyle = .rounded
        let connect = NSButton(title: "Connect", target: self, action: #selector(connectWireless))
        connect.bezelStyle = .rounded
        let disconnect = NSButton(title: "Back to USB", target: self, action: #selector(backToUsb))
        disconnect.bezelStyle = .rounded
        wirelessButtons = [enable, pair, connect, disconnect]

        let line1 = hstack([enable, label("then", size: 11, color: .tertiaryLabelColor),
                            addressField, connect, disconnect], spacing: 8)
        let line2 = hstack([pair, pairField, codeField,
                            label("Android 11+ shows these under Wireless debugging \u{2192} Pair with code",
                                  size: 11, color: .tertiaryLabelColor)], spacing: 8)

        let note = label("The phone and this Mac must share a Wi-Fi network. Enabling Wi-Fi debugging leaves port 5555 open on your LAN until you press Back to USB.",
                         size: 11, color: .secondaryLabelColor)
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 2
        note.preferredMaxLayoutWidth = 790

        return card(vstack([sectionTitle("Wireless"), line1, line2, note], spacing: 8))
    }

    private func qualityCard() -> NSView {
        sizePopup.addItems(withTitles: Self.sizes.map { "\($0) px" })
        bitratePopup.addItems(withTitles: Self.bitrates.map { "\($0) Mbps" })
        fpsPopup.addItems(withTitles: Self.fpsValues.map { "\($0) fps" })
        for p in [sizePopup, bitratePopup, fpsPopup] {
            p.target = self
            p.action = #selector(qualityChanged)
        }
        for s in [audioSwitch, screenOffSwitch, onTopSwitch, fullscreenSwitch, awakeSwitch] {
            s.target = self
            s.action = #selector(qualityChanged)
            s.font = .systemFont(ofSize: 12)
        }

        let row1 = hstack([label("Max size", size: 11, color: .tertiaryLabelColor), sizePopup,
                           label("Bitrate", size: 11, color: .tertiaryLabelColor), bitratePopup,
                           label("FPS", size: 11, color: .tertiaryLabelColor), fpsPopup], spacing: 6)
        let row2 = hstack([screenOffSwitch, onTopSwitch], spacing: 14)
        let row3 = hstack([awakeSwitch, fullscreenSwitch, audioSwitch], spacing: 14)

        let note = label("Quality changes apply the next time you start mirroring.",
                         size: 11, color: .tertiaryLabelColor)

        return card(vstack([sectionTitle("Stream quality"), row1, row2, row3, note], spacing: 8))
    }

    private func logCard() -> NSView {
        logView.isEditable = false
        logView.drawsBackground = false
        logView.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        logView.textColor = .secondaryLabelColor
        logView.string = "Ready."

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = logView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let stack = vstack([sectionTitle("Output"), scroll], spacing: 6)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return card(stack)
    }

    // -------------------------------------------------------------- settings

    private func loadStoredSettings() {
        let d = UserDefaults.standard
        let size = d.integer(forKey: "maxSize").nonZeroOr(1024)
        let bitrate = d.integer(forKey: "bitrate").nonZeroOr(8)
        let fps = d.integer(forKey: "maxFps").nonZeroOr(60)
        sizePopup.selectItem(at: Self.sizes.firstIndex(of: size) ?? 1)
        bitratePopup.selectItem(at: Self.bitrates.firstIndex(of: bitrate) ?? 1)
        fpsPopup.selectItem(at: Self.fpsValues.firstIndex(of: fps) ?? 1)
        if let idx = Self.presets.firstIndex(where: { $0 == (size, bitrate, fps) }) {
            presetControl.selectedSegment = idx
        } else {
            presetControl.selectedSegment = -1
        }

        // The screen goes dark by default: mirroring with the panel off saves battery
        // and stops the phone's own display competing for your attention.
        screenOffSwitch.state = (d.object(forKey: "turnScreenOff") as? Bool ?? true) ? .on : .off
        audioSwitch.state = (d.object(forKey: "audio") as? Bool ?? false) ? .on : .off
        onTopSwitch.state = (d.object(forKey: "alwaysOnTop") as? Bool ?? false) ? .on : .off
        fullscreenSwitch.state = (d.object(forKey: "fullscreen") as? Bool ?? false) ? .on : .off
        awakeSwitch.state = (d.object(forKey: "stayAwake") as? Bool ?? true) ? .on : .off
    }

    private func wire() {
        monitor.onChange = { [weak self] devices, status in
            self?.refreshDevices(devices, status: status)
        }
    }

    // ---------------------------------------------------------------- device

    private func refreshDevices(_ list: [Device]?, status: String? = nil) {
        if let list { devices = list }

        devicePopup.removeAllItems()
        devicePopup.isHidden = devices.count < 2
        for d in devices {
            devicePopup.addItem(withTitle: "\(d.model) \u{00B7} \(d.transport)")
        }

        // Prefer USB when both transports are present: it is faster and steadier.
        let chosen = devices.first(where: { !$0.isWireless }) ?? devices.first
        if let chosen, let idx = devices.firstIndex(of: chosen) {
            devicePopup.selectItem(at: idx)
        }
        apply(chosen, status: status)
    }

    private func apply(_ d: Device?, status: String? = nil) {
        device = d
        if let d {
            modelLabel.stringValue = d.model
            detailLabel.stringValue = "Android \(d.android)  \u{00B7}  \(d.resolution)  \u{00B7}  \(d.serial)"
            batteryLabel.stringValue = d.battery >= 0 ? "\(d.battery)%" : ""
            transportBadge.stringValue = d.transport
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            statusPill.stringValue = "CONNECTED"
            statusPill.textColor = .systemGreen
            if d.isWireless {
                addressField.stringValue = d.serial
                wirelessTarget = d.serial
            } else if let ip = Adb.wifiAddress(d.serial) {
                addressField.stringValue = "\(ip):5555"
            }
        } else {
            modelLabel.stringValue = "No device"
            detailLabel.stringValue = status ?? "Plug in the phone with USB debugging enabled."
            batteryLabel.stringValue = ""
            transportBadge.stringValue = ""
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
            statusPill.stringValue = "OFFLINE"
            statusPill.textColor = .secondaryLabelColor
        }
        updateButtons()
    }

    private func updateButtons() {
        let hasDevice = device != nil
        startButton.isEnabled = hasDevice && !mirror.isRunning
        stopButton.isEnabled = mirror.isRunning
        for b in quickButtons { b.isEnabled = hasDevice }
        for b in wirelessButtons { b.isEnabled = hasDevice }
        if let d = device, d.isWireless {
            // Nothing to switch when we are already on Wi-Fi.
            wirelessButtons.first?.isEnabled = false
        }
    }

    private func appendLog(_ text: String) {
        if logView.string == "Ready." { logView.string = "" }
        logView.string += text
        if logView.string.count > 24_000 {
            logView.string = String(logView.string.suffix(14_000))
        }
        logView.scrollToEndOfDocument(nil)
    }

    private var options: MirrorOptions {
        MirrorOptions(
            maxSize: Self.sizes[max(0, sizePopup.indexOfSelectedItem)],
            bitrateMbps: Self.bitrates[max(0, bitratePopup.indexOfSelectedItem)],
            maxFps: Self.fpsValues[max(0, fpsPopup.indexOfSelectedItem)],
            audio: audioSwitch.state == .on,
            turnScreenOff: screenOffSwitch.state == .on,
            alwaysOnTop: onTopSwitch.state == .on,
            fullscreen: fullscreenSwitch.state == .on,
            stayAwake: awakeSwitch.state == .on
        )
    }

    // --------------------------------------------------------------- actions

    @objc private func devicePicked() {
        let idx = devicePopup.indexOfSelectedItem
        guard idx >= 0, idx < devices.count else { return }
        apply(devices[idx])
    }

    @objc private func presetChanged() {
        let idx = presetControl.selectedSegment
        guard idx >= 0, idx < Self.presets.count else { return }
        let (size, bitrate, fps) = Self.presets[idx]
        sizePopup.selectItem(at: Self.sizes.firstIndex(of: size) ?? 1)
        bitratePopup.selectItem(at: Self.bitrates.firstIndex(of: bitrate) ?? 1)
        fpsPopup.selectItem(at: Self.fpsValues.firstIndex(of: fps) ?? 1)
        qualityChanged()
    }

    @objc private func qualityChanged() {
        let o = options
        let d = UserDefaults.standard
        d.set(o.maxSize, forKey: "maxSize")
        d.set(o.bitrateMbps, forKey: "bitrate")
        d.set(o.maxFps, forKey: "maxFps")
        d.set(audioSwitch.state == .on, forKey: "audio")
        d.set(screenOffSwitch.state == .on, forKey: "turnScreenOff")
        d.set(onTopSwitch.state == .on, forKey: "alwaysOnTop")
        d.set(fullscreenSwitch.state == .on, forKey: "fullscreen")
        d.set(awakeSwitch.state == .on, forKey: "stayAwake")
        if let idx = Self.presets.firstIndex(where: { $0 == (o.maxSize, o.bitrateMbps, o.maxFps) }) {
            presetControl.selectedSegment = idx
        } else {
            presetControl.selectedSegment = -1
        }
    }

    @objc private func startMirror() {
        guard let d = device else { return }
        appendLog("--- mirroring \(d.model) over \(d.transport) ---\n")
        mirror.start(serial: d.serial, model: d.model, options: options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.updateButtons() }
    }

    @objc private func stopMirror() {
        mirror.stop()
        updateButtons()
    }

    // ------------------------------------------------------------- wireless

    @objc private func enableWireless() {
        guard let d = device, !d.isWireless else { return }
        let serial = d.serial
        appendLog("\nswitching adbd to Wi-Fi...\n")
        for b in wirelessButtons { b.isEnabled = false }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var ip = Adb.wifiAddress(serial)
            if ip == nil || !Adb.isWifiOn(serial) {
                _ = Adb.run(["-s", serial, "shell", "svc", "wifi", "enable"])
                Thread.sleep(forTimeInterval: 4)
                ip = Adb.wifiAddress(serial)
            }
            guard let ip else {
                DispatchQueue.main.async {
                    self?.appendLog("Could not find a Wi-Fi address. Turn Wi-Fi on and join a network first.\n")
                    self?.updateButtons()
                }
                return
            }
            let ok = Adb.enableTcpip(serial, port: 5555)
            let message = Adb.connect("\(ip):5555")
            DispatchQueue.main.async {
                self?.addressField.stringValue = "\(ip):5555"
                self?.wirelessTarget = "\(ip):5555"
                self?.appendLog("tcpip mode: \(ok ? "on" : "failed")\n\(message)\n")
                self?.monitor.refresh()
                self?.updateButtons()
            }
        }
    }

    @objc private func pairDevice() {
        let host = pairField.stringValue.trimmingCharacters(in: .whitespaces)
        let code = codeField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !code.isEmpty else {
            appendLog("\nEnter the pairing address and code shown on the phone.\n")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = Adb.pair(host, code: code)
            DispatchQueue.main.async {
                self?.appendLog("\npairing: \(message)\n")
                self?.codeField.stringValue = ""
            }
        }
    }

    @objc private func connectWireless() {
        var host = addressField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else {
            appendLog("\nEnter the phone's address first.\n")
            return
        }
        if !host.contains(":") { host += ":5555" }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = Adb.connect(host)
            DispatchQueue.main.async {
                self?.wirelessTarget = host
                self?.appendLog("\nconnect \(host): \(message)\n")
                self?.monitor.refresh()
            }
        }
    }

    @objc private func backToUsb() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = Adb.backToUsb()
            DispatchQueue.main.async {
                self?.appendLog("\nback to USB: \(message)\n")
                self?.monitor.refresh()
            }
        }
    }

    // -------------------------------------------------------------- controls

    private func onDevice(_ body: @escaping (String) -> Void) {
        guard let serial = device?.serial else { return }
        DispatchQueue.global(qos: .userInitiated).async { body(serial) }
    }

    @objc private func actHome() { onDevice { Adb.key($0, "KEYCODE_HOME") } }
    @objc private func actBack() { onDevice { Adb.key($0, "KEYCODE_BACK") } }
    @objc private func actRecents() { onDevice { Adb.key($0, "KEYCODE_APP_SWITCH") } }
    @objc private func actPower() { onDevice { Adb.key($0, "KEYCODE_WAKEUP") } }
    @objc private func actVolUp() { onDevice { Adb.volume($0, up: true) } }
    @objc private func actVolDown() { onDevice { Adb.volume($0, up: false) } }
    @objc private func actRotate() { onDevice { Adb.rotate($0) } }

    @objc private func actShot() {
        onDevice { [weak self] serial in
            let path = Adb.screenshot(serial)
            DispatchQueue.main.async {
                self?.appendLog(path.map { "\nscreenshot: \($0)\n" } ?? "\nscreenshot failed\n")
            }
        }
    }

    func shutdown() {
        mirror.stop()
        monitor.invalidate()
    }
}

private extension Int {
    func nonZeroOr(_ fallback: Int) -> Int { self == 0 ? fallback : self }
}
