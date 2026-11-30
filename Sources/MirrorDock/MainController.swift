import AppKit

/// A rounded panel that follows light/dark appearance.
final class Card: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 16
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
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.32).cgColor
        }
    }
}

/// A top-aligned stack for use as a scroll view's document view.
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

final class MainController: NSObject {

    let view: NSView

    private let monitor = DeviceMonitor()
    private let mirror = Mirror()

    // Stage
    private let stage = PhoneStageView()
    private let stageTitle = NSTextField(labelWithString: "No device")
    private let stageSubtitle = NSTextField(labelWithString: "Connect a phone to begin")
    private let statusPill = NSTextField(labelWithString: "OFFLINE")
    private let transportBadge = NSTextField(labelWithString: "")

    // Mirror
    private var startButton: NSButton!
    private var stopButton: NSButton!
    private var fitButton: NSButton!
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
    private let fitSwitch = NSButton(checkboxWithTitle: "Pin the mirror to the phone frame",
                                     target: nil, action: nil)
    private let screenOffSwitch = NSButton(checkboxWithTitle: "Turn the phone screen off",
                                           target: nil, action: nil)
    private let audioSwitch = NSButton(checkboxWithTitle: "Forward audio", target: nil, action: nil)
    private let awakeSwitch = NSButton(checkboxWithTitle: "Keep device awake", target: nil, action: nil)
    private let onTopSwitch = NSButton(checkboxWithTitle: "Mirror window on top", target: nil, action: nil)

    private let logView = NSTextView()

    private var devices: [Device] = []
    private var device: Device?
    private var activeSerial: String?
    private var isFailingOver = false
    private var isPreparingMirror = false
    /// The frame the running mirror was launched with, so moves can be detected.
    private var lastFrame: MirrorFrame?
    private var refitWork: DispatchWorkItem?

    private static let sizes = [720, 1024, 1280, 1920]
    private static let bitrates = [4, 8, 16, 24]
    private static let fpsValues = [30, 60]
    private static let presets: [(Int, Int, Int)] = [(720, 4, 30), (1024, 8, 60), (1280, 16, 60)]

    override init() {
        let backdrop = NSVisualEffectView()
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        view = backdrop
        super.init()

        let split = NSStackView(views: [stageColumn(), separator(), controlsColumn()])
        split.orientation = .horizontal
        split.alignment = .top
        split.spacing = 0
        split.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            split.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            split.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            split.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18)
        ])

        loadStoredSettings()
        monitor.onChange = { [weak self] list, status in self?.refreshDevices(list, status: status) }
        refreshDevices(nil)
        mirror.onLog = { [weak self] text in self?.appendLog(text) }
        mirror.onExit = { [weak self] intentional in
            guard let self else { return }
            self.appendLog("\n[mirror stopped]\n")
            if !intentional { self.failoverToWiFiIfAvailable() }
            self.updateButtons()
        }
        Adb.startDiscovery()

        // Fitted mirrors are pinned to this window's frame, so the window is what the user
        // drags. When the drag ends the mirror is re-fitted to the new spot.
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidMove(_:)),
            name: NSWindow.didMoveNotification, object: nil)
    }

    // ---------------------------------------------------------------- helpers

    private func label(_ text: String, _ style: NSFont.TextStyle, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .preferredFont(forTextStyle: style)
        if weight != .regular {
            l.font = .systemFont(ofSize: l.font?.pointSize ?? 13, weight: weight)
        }
        l.textColor = color
        return l
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        label(text.uppercased(), .caption2, weight: .semibold, color: .tertiaryLabelColor)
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
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
        return card
    }

    private func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        return box
    }

    // ------------------------------------------------------------ left column

    private func stageColumn() -> NSView {
        stage.translatesAutoresizingMaskIntoConstraints = false

        stageTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        stageTitle.alignment = .center
        stageTitle.textColor = .white
        stageSubtitle.font = .systemFont(ofSize: 11)
        stageSubtitle.alignment = .center
        stageSubtitle.textColor = NSColor.white.withAlphaComponent(0.55)

        let overlay = vstack([stageTitle, stageSubtitle], spacing: 4)
        overlay.alignment = .centerX
        overlay.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(overlay)

        statusPill.font = .systemFont(ofSize: 9, weight: .bold)
        statusPill.textColor = .secondaryLabelColor
        statusPill.alignment = .center
        statusPill.wantsLayer = true
        statusPill.layer?.cornerRadius = 8
        statusPill.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        statusPill.translatesAutoresizingMaskIntoConstraints = false

        transportBadge.font = .systemFont(ofSize: 10, weight: .medium)
        transportBadge.textColor = .secondaryLabelColor
        transportBadge.alignment = .center

        let footer = hstack([statusPill, transportBadge, spacer()], spacing: 8)

        let hint = label("Drag anywhere to move \u{00B7} the mirror re-fits when you let go",
                         .caption2, color: .tertiaryLabelColor)
        hint.alignment = .center
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 2

        let column = vstack([stage, footer, hint], spacing: 12)
        column.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            overlay.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            overlay.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            overlay.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -30),
            statusPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 78),
            statusPill.heightAnchor.constraint(equalToConstant: 16)
        ])

        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor, constant: 24),
            column.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -24),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 410),
            holder.widthAnchor.constraint(greaterThanOrEqualToConstant: 460)
        ])
        stage.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
        stage.widthAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        stage.aspectConstraint().isActive = true
        return holder
    }

    // ----------------------------------------------------------- right column

    private func controlsColumn() -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedStackView()
        doc.orientation = .vertical
        doc.alignment = .leading
        doc.spacing = 14
        doc.edgeInsets = NSEdgeInsets(top: 10, left: 22, bottom: 10, right: 22)
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)
        ])

        for section in [headerCard(), connectionCard(), mirrorCard(), controlsCard(),
                        qualityCard(), logCard()] {
            doc.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: doc.widthAnchor, constant: -36).isActive = true
        }
        return scroll
    }

    private func headerCard() -> NSView {
        let title = label("Your phone, on Mac.", .title1, weight: .bold)
        let sub = label("A private, low-latency screen share over USB or Wi-Fi.", .subheadline,
                        color: .secondaryLabelColor)
        return card(vstack([title, sub], spacing: 5))
    }

    private func connectionCard() -> NSView {
        let findButton = NSButton(title: "Connect over Wi-Fi", target: self, action: #selector(findWireless))
        findButton.bezelStyle = .rounded
        findButton.contentTintColor = .controlAccentColor

        let note = label("Remote access uses a private VPN between the phone and Mac, then the phone's VPN IP.",
                         .caption2, color: .tertiaryLabelColor)

        addressField.placeholderString = "phone IP:port (LAN or VPN)"
        addressField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pairField.placeholderString = "ip:pairing-port"
        pairField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        codeField.placeholderString = "code"
        codeField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)

        let enable = NSButton(title: "Enable over Wi-Fi", target: self, action: #selector(enableWireless))
        enable.bezelStyle = .rounded
        let connect = NSButton(title: "Connect", target: self, action: #selector(connectWireless))
        connect.bezelStyle = .rounded
        let pair = NSButton(title: "Pair", target: self, action: #selector(pairDevice))
        pair.bezelStyle = .rounded
        let usb = NSButton(title: "Back to USB", target: self, action: #selector(backToUsb))
        usb.bezelStyle = .rounded
        wirelessButtons = [enable, pair, connect, usb]

        let row1 = hstack([findButton, spacer(), usb], spacing: 8)
        let row2 = hstack([enable, addressField, connect], spacing: 8)
        let row3 = hstack([pair, pairField, codeField,
                           label("Wireless debugging · Pair with code",
                                 .caption2, color: .tertiaryLabelColor)], spacing: 6)
        let remoteGuide = NSButton(title: "Set up remote access…", target: self,
                                   action: #selector(showRemoteGuide))
        remoteGuide.bezelStyle = .inline
        remoteGuide.controlSize = .small

        addressField.widthAnchor.constraint(equalToConstant: 152).isActive = true
        pairField.widthAnchor.constraint(equalToConstant: 132).isActive = true
        codeField.widthAnchor.constraint(equalToConstant: 82).isActive = true

        return card(vstack([sectionTitle("Wireless & remote"), row1, note, row2, row3, remoteGuide], spacing: 8))
    }

    private func mirrorCard() -> NSView {
        startButton = NSButton(title: "Start mirroring", target: self, action: #selector(startMirror))
        startButton.bezelStyle = .rounded
        startButton.controlSize = .large
        startButton.contentTintColor = .white
        startButton.bezelColor = .controlAccentColor
        startButton.keyEquivalent = "\r"
        stopButton = NSButton(title: "Stop", target: self, action: #selector(stopMirror))
        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .large
        stopButton.hasDestructiveAction = true
        fitButton = NSButton(title: "Re-fit", target: self, action: #selector(refitMirror))
        fitButton.bezelStyle = .rounded
        fitButton.toolTip = "Restart the mirror and place it in the phone frame again"

        presetControl.selectedSegment = 1
        presetControl.target = self
        presetControl.action = #selector(presetChanged)

        let hint = label("Your phone opens in its own window. Choose Pin to align it with this preview.",
                         .caption2, color: .tertiaryLabelColor)

        let row = hstack([startButton, stopButton, fitButton, spacer(), presetControl], spacing: 8)
        return card(vstack([sectionTitle("Mirror"), row, hint], spacing: 8))
    }

    private func controlsCard() -> NSView {
        func button(_ name: String, _ symbol: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: name, target: self, action: action)
            b.bezelStyle = .rounded
            b.imagePosition = .imageAbove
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
        grid.spacing = 8
        for control in buttons { control.controlSize = .large }

        let stack = vstack([sectionTitle("Phone controls"), grid], spacing: 10)
        grid.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return card(stack)
    }

    private func qualityCard() -> NSView {
        sizePopup.addItems(withTitles: Self.sizes.map { "\($0) px" })
        bitratePopup.addItems(withTitles: Self.bitrates.map { "\($0) Mbps" })
        fpsPopup.addItems(withTitles: Self.fpsValues.map { "\($0) fps" })
        for p in [sizePopup, bitratePopup, fpsPopup] {
            p.target = self
            p.action = #selector(qualityChanged)
            p.controlSize = .small
        }
        for s in [fitSwitch, screenOffSwitch, audioSwitch, awakeSwitch, onTopSwitch] {
            s.target = self
            s.action = #selector(qualityChanged)
            s.font = .systemFont(ofSize: 11)
        }

        let row1 = hstack([label("Max size", .caption2, color: .tertiaryLabelColor), sizePopup,
                           label("Bitrate", .caption2, color: .tertiaryLabelColor), bitratePopup,
                           label("FPS", .caption2, color: .tertiaryLabelColor), fpsPopup], spacing: 5)
        let row2 = vstack([fitSwitch, screenOffSwitch, onTopSwitch], spacing: 4)
        let row3 = vstack([awakeSwitch, audioSwitch], spacing: 4)

        return card(vstack([sectionTitle("More options"), row1, row2, row3], spacing: 10))
    }

    private func logCard() -> NSView {
        logView.isEditable = false
        logView.drawsBackground = false
        logView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        logView.textColor = .secondaryLabelColor
        logView.string = "Ready."

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = logView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 84).isActive = true

        let stack = vstack([sectionTitle("Output"), scroll], spacing: 5)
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
        presetControl.selectedSegment =
            Self.presets.firstIndex(where: { $0 == (size, bitrate, fps) }) ?? -1

        // v1.2 launched the mirror borderless, which removed the title bar people use to
        // drag and close it. Forget that stored choice once and default to a normal window.
        if d.integer(forKey: "settingsVersion") < 2 {
            d.set(false, forKey: "fitFrame")
            d.set(2, forKey: "settingsVersion")
        }
        // Audio forwarding now uses scrcpy's default source, which works on the
        // connected Android 11 device. Enable it for existing installs once.
        if d.integer(forKey: "settingsVersion") < 3 {
            d.set(true, forKey: "audio")
            d.set(3, forKey: "settingsVersion")
        }
        fitSwitch.state = (d.object(forKey: "fitFrame") as? Bool ?? false) ? .on : .off
        screenOffSwitch.state = (d.object(forKey: "turnScreenOff") as? Bool ?? true) ? .on : .off
        audioSwitch.state = (d.object(forKey: "audio") as? Bool ?? true) ? .on : .off
        awakeSwitch.state = (d.object(forKey: "stayAwake") as? Bool ?? true) ? .on : .off
        onTopSwitch.state = (d.object(forKey: "alwaysOnTop") as? Bool ?? false) ? .on : .off
    }

    // ---------------------------------------------------------------- device

    private func refreshDevices(_ list: [Device]?, status: String? = nil) {
        if let list { devices = list }

        let chosen = devices.first(where: { !$0.isWireless }) ?? devices.first
        apply(chosen, status: status)
    }

    private func apply(_ d: Device?, status: String? = nil) {
        device = d
        if let d {
            stageTitle.stringValue = d.model
            stageSubtitle.stringValue = "Android \(d.android) · \(d.resolution)"
            transportBadge.stringValue = d.isWireless ? "Wi-Fi" : "USB"
            statusPill.stringValue = d.isWireless ? "WI-FI" : "USB"
            statusPill.textColor = .systemGreen
            statusPill.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.16).cgColor
            if d.isWireless {
                addressField.stringValue = d.serial
            } else if let ip = Adb.wifiAddress(d.serial) {
                addressField.stringValue = "\(ip):5555"
            }
        } else {
            stageTitle.stringValue = "No device"
            stageSubtitle.stringValue = status ?? "Connect a phone to begin"
            statusPill.stringValue = "OFFLINE"
            statusPill.textColor = .secondaryLabelColor
            statusPill.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
            transportBadge.stringValue = ""
        }
        view.needsLayout = true
        view.needsDisplay = true
        updateButtons()
    }

    private func updateButtons() {
        let hasDevice = device != nil
        startButton.isEnabled = hasDevice && !mirror.isRunning && !isFailingOver && !isPreparingMirror
        stopButton.isEnabled = mirror.isRunning
        fitButton.isEnabled = hasDevice
        for b in quickButtons { b.isEnabled = hasDevice }
        for b in wirelessButtons { b.isEnabled = hasDevice }
        if let d = device, d.isWireless { wirelessButtons.first?.isEnabled = false }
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
            fullscreen: false,
            stayAwake: awakeSwitch.state == .on,
            frame: fitSwitch.state == .on ? stage.mirrorFrame() : nil
        )
    }

    // --------------------------------------------------------------- actions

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
        d.set(fitSwitch.state == .on, forKey: "fitFrame")
        d.set(audioSwitch.state == .on, forKey: "audio")
        d.set(screenOffSwitch.state == .on, forKey: "turnScreenOff")
        d.set(awakeSwitch.state == .on, forKey: "stayAwake")
        d.set(onTopSwitch.state == .on, forKey: "alwaysOnTop")
        presetControl.selectedSegment =
            Self.presets.firstIndex(where: { $0 == (o.maxSize, o.bitrateMbps, o.maxFps) }) ?? -1
    }

    @objc private func startMirror() {
        guard let d = device else { return }
        guard !d.isWireless else {
            launchMirror(for: d)
            return
        }
        isPreparingMirror = true
        updateButtons()
        appendLog("Preparing Wi-Fi fallback (ADB over Wi-Fi uses an unencrypted port; use a trusted private network)...\n")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let existingWireless = Adb.attachedSerials()
                .filter { $0.contains(":") }
                .compactMap { Adb.info($0) }
                .first(where: { $0.model == d.model })
            var fallbackMessage = ""
            if let existingWireless {
                fallbackMessage = "Wi-Fi fallback already connected at \(existingWireless.serial)."
            } else {
                if !Adb.isWifiOn(d.serial) {
                    _ = Adb.run(["-s", d.serial, "shell", "svc", "wifi", "enable"])
                    for _ in 0..<8 {
                        if Adb.wifiAddress(d.serial) != nil { break }
                        Thread.sleep(forTimeInterval: 0.75)
                    }
                }
                if let ip = Adb.wifiAddress(d.serial) {
                    let tcpPort = Adb.run(["-s", d.serial, "shell", "getprop", "service.adb.tcp.port"])
                        .out.trimmingCharacters(in: .whitespacesAndNewlines)
                    if tcpPort != "5555" { _ = Adb.enableTcpip(d.serial, port: 5555) }
                    fallbackMessage = Adb.connect("\(ip):5555")
                } else {
                    fallbackMessage = "No Wi-Fi address; USB mirroring will start without a wireless fallback."
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreparingMirror = false
                self.appendLog("Wi-Fi fallback: \(fallbackMessage)\n")
                self.launchMirror(for: d)
            }
        }
    }

    private func launchMirror(for d: Device) {
        activeSerial = d.serial
        isFailingOver = false
        if d.android.hasPrefix("11"), audioSwitch.state == .on {
            if screenOffSwitch.state == .on {
                screenOffSwitch.state = .off
                qualityChanged()
                appendLog("Android 11 needs the phone screen on for audio capture; leaving it on.\n")
            }
            Adb.key(d.serial, "KEYCODE_WAKEUP")
            appendLog("Unlock the phone if its lock screen is showing; Android 11 requires an unlocked device for audio.\n")
        }
        let frame = options.frame
        appendLog("--- \(d.model) over \(d.transport) ---\n")
        if let frame {
            appendLog("fitting to frame x:\(frame.x) y:\(frame.y) \(frame.width)x\(frame.height)\n")
        }
        lastFrame = frame
        mirror.start(serial: d.serial, model: d.model, options: options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.updateButtons() }
    }

    /// A move finished: if the mirror is pinned, put it back on the frame.
    @objc private func windowDidMove(_ note: Notification) {
        guard note.object as? NSWindow === view.window else { return }
        guard mirror.isRunning, mirror.fitted else { return }
        refitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refitToFrame() }
        refitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func refitToFrame() {
        guard let d = device, mirror.isRunning, mirror.fitted else { return }
        guard let frame = stage.mirrorFrame() else { return }
        if let previous = lastFrame,
           abs(previous.x - frame.x) <= 2, abs(previous.y - frame.y) <= 2,
           abs(previous.width - frame.width) <= 2, abs(previous.height - frame.height) <= 2 {
            return
        }
        appendLog("\nmoved \u{2014} re-fitting the mirror\n")
        lastFrame = frame
        mirror.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            self.mirror.start(serial: d.serial, model: d.model, options: self.options)
            self.updateButtons()
        }
    }

    @objc private func stopMirror() {
        isFailingOver = false
        isPreparingMirror = false
        mirror.stop()
        updateButtons()
    }

    @objc private func refitMirror() {
        guard let d = device else { return }
        mirror.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.mirror.start(serial: d.serial, model: d.model, options: self.options)
            self.updateButtons()
        }
    }

    /// If a USB scrcpy session dies while this same phone is already connected over
    /// ADB/Wi-Fi, continue the mirror over that transport without user action.
    private func failoverToWiFiIfAvailable() {
        guard let lostSerial = activeSerial, !lostSerial.contains(":"), !isFailingOver else { return }
        let expectedModel = devices.first(where: { $0.serial == lostSerial })?.model ?? stageTitle.stringValue
        isFailingOver = true
        updateButtons()
        appendLog("USB mirror ended; checking for the phone's Wi-Fi connection...\n")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let wireless = Adb.attachedSerials()
                .filter { $0.contains(":") }
                .compactMap { Adb.info($0) }
            let candidate = wireless.first(where: { $0.model == expectedModel })
            DispatchQueue.main.async {
                guard let self else { return }
                self.isFailingOver = false
                guard let candidate, self.activeSerial == lostSerial else {
                    self.appendLog("Wi-Fi fallback unavailable. Enable Wi-Fi ADB before unplugging USB.\n")
                    self.updateButtons()
                    return
                }
                self.device = candidate
                self.activeSerial = candidate.serial
                self.apply(candidate)
                self.appendLog("Continuing over Wi-Fi at \(candidate.serial).\n")
                self.mirror.start(serial: candidate.serial, model: candidate.model, options: self.options)
                self.updateButtons()
            }
        }
    }

    // ------------------------------------------------------------- wireless

    /// Discovers the phone through mDNS: no cable, no typed address.
    @objc private func findWireless() {
        appendLog("\nsearching the local network (mDNS)...\n")
        for b in wirelessButtons { b.isEnabled = false }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            Adb.startDiscovery()
            var services: [Adb.MdnsService] = []
            for _ in 0..<8 {
                services = Adb.discover()
                if services.contains(where: { $0.kind.contains("_adb-tls-connect") }) { break }
                Thread.sleep(forTimeInterval: 0.75)
            }

            let pairing = services.first { $0.kind.contains("_adb-tls-pairing") }
            let connectable = services.first {
                $0.kind.contains("_adb-tls-connect") || $0.kind.contains("_adb._tcp")
            }

            if let connectable {
                let message = Adb.connect(connectable.address)
                DispatchQueue.main.async {
                    self?.addressField.stringValue = connectable.address
                    self?.appendLog("found \(connectable.name) at \(connectable.address)\n\(message)\n")
                    self?.monitor.refresh()
                    self?.updateButtons()
                }
            } else if let pairing {
                DispatchQueue.main.async {
                    self?.pairField.stringValue = pairing.address
                    self?.appendLog("found a pairing service at \(pairing.address).\n"
                        + "Enter the code from the phone, then press Pair.\n")
                    self?.updateButtons()
                }
            } else {
                DispatchQueue.main.async {
                    self?.appendLog("No Android debugging service was discovered. On the phone, open\n"
                        + "Developer options → Wireless debugging and turn it on. Keep the phone\n"
                        + "unlocked, allow MirrorDock's Local Network access in macOS Settings,\n"
                        + "then tap Find again. Both devices must be on the same Wi-Fi network.\n")
                    self?.updateButtons()
                }
            }
        }
    }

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
                    self?.appendLog("No Wi-Fi address. Join a network on the phone first.\n")
                    self?.updateButtons()
                }
                return
            }
            let ok = Adb.enableTcpip(serial, port: 5555)
            let message = Adb.connect("\(ip):5555")
            DispatchQueue.main.async {
                self?.addressField.stringValue = "\(ip):5555"
                self?.appendLog("tcpip: \(ok ? "on" : "failed")\n\(message)\n")
                self?.monitor.refresh()
                self?.updateButtons()
            }
        }
    }

    @objc private func pairDevice() {
        let host = pairField.stringValue.trimmingCharacters(in: .whitespaces)
        let code = codeField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !code.isEmpty else {
            appendLog("\nEnter the pairing address and code from the phone.\n")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = Adb.pair(host, code: code)
            Adb.startDiscovery()
            Thread.sleep(forTimeInterval: 1.0)
            let connectService = Adb.discover().first { $0.kind.contains("_adb-tls-connect") }
            let connection = connectService.map { Adb.connect($0.address) }
            DispatchQueue.main.async {
                self?.appendLog("\npairing: \(message)\n")
                if let connectService, let connection {
                    self?.addressField.stringValue = connectService.address
                    self?.appendLog("connected \(connectService.address): \(connection)\n")
                    self?.monitor.refresh()
                } else {
                    self?.appendLog("Pairing complete. Tap Find phone over Wi-Fi to connect.\n")
                }
                self?.codeField.stringValue = ""
                self?.updateButtons()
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
                self?.appendLog("\nconnect \(host): \(message)\n")
                self?.monitor.refresh()
            }
        }
    }

    @objc private func showRemoteGuide() {
        let alert = NSAlert()
        alert.messageText = "Mirror your phone remotely"
        alert.informativeText = "A secure private VPN must connect both devices; MirrorDock alone cannot reach a phone behind another network. Install Tailscale on the Mac and Android phone and sign into the same tailnet.\n\nOne-time setup near the phone:\n1. Connect by USB and approve ADB on Android.\n2. Tap Enable over Wi-Fi in MirrorDock.\n3. Connect both devices to Tailscale.\n4. Enter the phone's Tailscale IP with :5555 in the address field and tap Connect.\n\nKeep Tailscale running on Android. Never expose ADB port 5555 to the public internet."
        alert.addButton(withTitle: "Got it")
        alert.runModal()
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
        NotificationCenter.default.removeObserver(self)
        refitWork?.cancel()
        mirror.stop()
        monitor.invalidate()
    }
}

private extension Int {
    func nonZeroOr(_ fallback: Int) -> Int { self == 0 ? fallback : self }
}
