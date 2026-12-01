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
    private let notifications = NotificationBridge()

    // A phone that is waiting for a tap on its own screen says so here, above everything else.
    private let banner = Card(frame: .zero)
    private let bannerTitle = NSTextField(labelWithString: "")
    private let bannerBody = NSTextField(labelWithString: "")
    private let bannerSteps = NSTextField(labelWithString: "")
    private var bannerSerial: String?
    private var audioHintShown = false

    // Remote pairing key copied from the phone app.
    private let keyField = NSTextField(string: "")
    /// Says what the last key attempt did. Without this the button looked dead, because a
    /// successful connect changed nothing visible and a bad key only wrote to the log.
    private let keyStatus = NSTextField(labelWithString: "")

    // Notifications
    private let notifySwitch = NSButton(checkboxWithTitle: "Send phone notifications here",
                                        target: nil, action: nil)
    private let notificationStatus = NSTextField(labelWithString: "Off")
    private let notificationList = NSTextField(labelWithString: "Nothing yet.")
    private var recentNotifications: [PhoneNotification] = []

    // Audio
    private let audioCodecPopup = NSPopUpButton()
    private let audioBufferPopup = NSPopUpButton()

    /// Serials this Mac has already seen, so the first-plug banner only appears once.
    private var knownSerials: Set<String> = []

    // Adaptive quality
    private let autoQualitySwitch = NSButton(
        checkboxWithTitle: "Adjust quality to the network automatically", target: nil, action: nil)
    private let fpsBadge = NSTextField(labelWithString: "")
    private var liveFPS: Double = 0
    private var skippedFrames = 0
    private var lastSample: LinkSample?

    // The highlighted "two devices" panel
    private let linkMacLabel = NSTextField(labelWithString: "This Mac")
    private let linkPhoneLabel = NSTextField(labelWithString: "No phone")
    private let linkArrowLabel = NSTextField(labelWithString: "disconnected")
    private let linkDetailLabel = NSTextField(labelWithString: "")
    private var slowWindows = 0
    private var qualityTimer: Timer?
    private var statusTimer: Timer?
    private var lastQualityChange = Date.distantPast
    private var goodWindows = 0
    private var currentPreset = LinkQuality.balanced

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
    private static let audioCodecs = ["aac", "opus"]
    private static let audioBuffers = [50, 100, 200, 400]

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
        monitor.onChange = { [weak self] list, status, states in
            self?.refreshDevices(list, status: status, states: states)
        }
        refreshDevices(nil)
        notifications.onStatus = { [weak self] text in self?.setNotificationStatus(text) }
        notifications.onNotification = { [weak self] note in self?.record(note) }
        mirror.onLog = { [weak self] text in self?.appendLog(text) }
        mirror.onExit = { [weak self] intentional in
            guard let self else { return }
            self.appendLog("\n[mirror stopped]\n")
            if !intentional { self.failoverToWiFiIfAvailable() }
            self.updateButtons()
        }
        mirror.onFPS = { [weak self] fps, skipped in self?.updateFPS(fps, skipped: skipped) }

        // Watch the reported framerate and report back to the phone while a mirror runs.
        qualityTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.evaluateQuality()
        }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            guard let self, self.mirror.isRunning else { return }
            self.announceToPhone("connected")
        }

        // Fitted mirrors are pinned to this window's frame, so the window is what the user
        // drags. When the drag ends the mirror is re-fitted to the new spot.
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidMove(_:)),
            name: NSWindow.didMoveNotification, object: nil)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        appendLog("MirrorDock \(version) started. Log file: \(MirrorLog.url.path)\n")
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

        fpsBadge.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        fpsBadge.textColor = .secondaryLabelColor

        let footer = hstack([statusPill, transportBadge, fpsBadge, spacer()], spacing: 8)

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

        for section in [headerCard(), linkCard(), bannerCard(), connectionCard(), mirrorCard(),
                        controlsCard(), notificationsCard(), qualityCard(), logCard()] {
            doc.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: doc.widthAnchor, constant: -36).isActive = true
        }
        return scroll
    }

    private func headerCard() -> NSView {
        let title = label("Your phone, on Mac.", .title1, weight: .bold)
        let sub = label("A private, low-latency screen share over USB or Wi-Fi.", .subheadline,
                        color: .secondaryLabelColor)
        let made = label("Made by Ahas \u{00B7} with love for IU", .caption2,
                         color: .tertiaryLabelColor)
        return card(vstack([title, sub, made], spacing: 5))
    }

    /// The highlighted panel: which two devices are talking, over what, and how well.
    private func linkCard() -> NSView {
        let box = Card(frame: .zero)
        box.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.5).cgColor
        box.layer?.borderWidth = 1

        linkMacLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        linkPhoneLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        linkPhoneLabel.alignment = .right
        linkArrowLabel.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        linkArrowLabel.textColor = .controlAccentColor
        linkArrowLabel.alignment = .center
        linkDetailLabel.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        linkDetailLabel.textColor = .secondaryLabelColor
        linkDetailLabel.alignment = .center
        linkDetailLabel.lineBreakMode = .byWordWrapping
        linkDetailLabel.maximumNumberOfLines = 2

        let row = hstack([linkMacLabel, spacer(), linkArrowLabel, spacer(), linkPhoneLabel], spacing: 8)
        let content = vstack([sectionTitle("Live connection"), row, linkDetailLabel], spacing: 8)
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            row.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        refreshLinkCard()
        return box
    }

    private func refreshLinkCard() {
        linkMacLabel.stringValue = Host.current().localizedName ?? "This Mac"
        guard let d = device else {
            linkPhoneLabel.stringValue = "No phone"
            linkArrowLabel.stringValue = "disconnected"
            linkArrowLabel.textColor = .tertiaryLabelColor
            linkDetailLabel.stringValue = "Plug in a cable, or paste the key from MirrorDock Link."
            return
        }

        linkPhoneLabel.stringValue = d.model
        linkArrowLabel.stringValue = "\u{2194} \(transportName(for: d))"
        linkArrowLabel.textColor = .controlAccentColor

        var parts: [String] = []
        if let sample = lastSample {
            parts.append(String(format: "%.0f ms", sample.rttMs))
            parts.append(String(format: "%.1f Mbps link", sample.mbps))
        }
        if mirror.isRunning {
            parts.append(String(format: "%.0f fps", liveFPS))
            if skippedFrames > 0 { parts.append("\(skippedFrames) dropped") }
            parts.append("\(currentPreset.size) px \u{00B7} \(currentPreset.bitrate) Mbps")
        } else {
            parts.append("\(currentPreset.name) preset") 
        }
        linkDetailLabel.stringValue = parts.joined(separator: "  \u{00B7}  ")
    }

    /// USB, local Wi-Fi, or a private VPN across the internet - the difference matters when
    /// the picture is lagging.
    private func transportName(for d: Device) -> String {
        guard d.isWireless else { return "USB" }
        let host = d.serial.split(separator: ":").first.map(String.init) ?? ""
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4, octets[0] == 100, octets[1] >= 64, octets[1] <= 127 {
            return "Internet"
        }
        if octets.count == 4, octets[0] == 10 || octets[0] == 192 || octets[0] == 172 {
            return "Wi-Fi"
        }
        return "Network"
    }

    private func connectionCard() -> NSView {
        let findButton = NSButton(title: "Connect over the internet", target: self,
                                  action: #selector(connectOnline))
        findButton.bezelStyle = .rounded
        findButton.contentTintColor = .controlAccentColor

        let note = label("Far away: put both devices on the same private network (Tailscale), then paste the key from MirrorDock Link.",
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

        keyField.placeholderString = "MD-XXXX-XXXX… from MirrorDock Link"
        keyField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        keyField.target = self
        keyField.action = #selector(connectWithKey)
        let keyButton = NSButton(title: "Connect with key", target: self,
                                 action: #selector(connectWithKey))
        keyButton.bezelStyle = .rounded
        // A button that reads the pasteboard directly works even when no field has focus
        // and regardless of what the menu bar is doing.
        let pasteButton = NSButton(title: "Paste", target: self, action: #selector(pasteKey))
        pasteButton.bezelStyle = .rounded
        let keyRow = hstack([keyField, pasteButton, keyButton], spacing: 8)
        keyField.widthAnchor.constraint(equalToConstant: 176).isActive = true

        keyStatus.font = .systemFont(ofSize: 10)
        keyStatus.textColor = .tertiaryLabelColor
        keyStatus.lineBreakMode = .byWordWrapping
        keyStatus.maximumNumberOfLines = 2
        keyStatus.stringValue = "Paste the key from MirrorDock Link, then press Connect with key."

        return card(vstack([sectionTitle("Wireless & remote"), row1, note, row2, keyRow,
                            keyStatus, row3, remoteGuide], spacing: 8))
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

        audioCodecPopup.addItems(withTitles: ["AAC", "Opus"])
        audioBufferPopup.addItems(withTitles: Self.audioBuffers.map { "\($0) ms" })
        for p in [audioCodecPopup, audioBufferPopup] {
            p.target = self
            p.action = #selector(qualityChanged)
            p.controlSize = .small
        }

        let row1 = hstack([label("Max size", .caption2, color: .tertiaryLabelColor), sizePopup,
                           label("Bitrate", .caption2, color: .tertiaryLabelColor), bitratePopup,
                           label("FPS", .caption2, color: .tertiaryLabelColor), fpsPopup], spacing: 5)
        autoQualitySwitch.target = self
        autoQualitySwitch.action = #selector(qualityChanged)
        autoQualitySwitch.font = .systemFont(ofSize: 11)

        let row2 = vstack([autoQualitySwitch, fitSwitch, screenOffSwitch, onTopSwitch], spacing: 4)
        let row3 = vstack([awakeSwitch, audioSwitch], spacing: 4)
        let row4 = hstack([label("Audio codec", .caption2, color: .tertiaryLabelColor),
                           audioCodecPopup,
                           label("Buffer", .caption2, color: .tertiaryLabelColor),
                           audioBufferPopup], spacing: 5)
        let audioHint = label("AAC uses the phone's hardware encoder. Raise the buffer if audio crackles over Wi-Fi.",
                              .caption2, color: .tertiaryLabelColor)
        audioHint.lineBreakMode = .byWordWrapping
        audioHint.maximumNumberOfLines = 2

        return card(vstack([sectionTitle("More options"), row1, row2, row3,
                            row4, audioHint], spacing: 10))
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

    // ------------------------------------------------------- permission banner

    /// A phone that is plugged in but not trusted shows nothing in the device list, which
    /// looks like a broken app. This banner says what to tap on the phone instead.
    private func bannerCard() -> NSView {
        bannerTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        bannerBody.font = .systemFont(ofSize: 11)
        bannerBody.textColor = .secondaryLabelColor
        bannerBody.lineBreakMode = .byWordWrapping
        bannerBody.maximumNumberOfLines = 3
        bannerSteps.font = .systemFont(ofSize: 11)
        bannerSteps.textColor = .secondaryLabelColor
        bannerSteps.lineBreakMode = .byWordWrapping
        bannerSteps.maximumNumberOfLines = 8

        let hide = NSButton(title: "Hide", target: self, action: #selector(dismissBanner))
        hide.bezelStyle = .inline
        hide.controlSize = .small
        let head = hstack([bannerTitle, spacer(), hide], spacing: 8)
        let content = vstack([head, bannerBody, bannerSteps], spacing: 6)
        content.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: banner.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -12),
            bannerBody.widthAnchor.constraint(equalTo: content.widthAnchor),
            bannerSteps.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        banner.isHidden = true
        return banner
    }

    private func updateBanner(states: [Adb.AttachedDevice]) {
        let pending = states.first { $0.state == "unauthorized" || $0.state == "offline" }
        let fresh = states.first { $0.state == "device" && !knownSerials.contains($0.serial) }

        for state in states where state.state == "device" {
            if knownSerials.insert(state.serial).inserted {
                UserDefaults.standard.set(Array(knownSerials), forKey: "knownSerials")
            }
        }

        guard let subject = pending ?? fresh else {
            banner.isHidden = true
            bannerSerial = nil
            return
        }

        bannerSerial = subject.serial
        banner.isHidden = false
        banner.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.55).cgColor
        banner.layer?.borderWidth = 1

        if subject.state == "unauthorized" || subject.state == "offline" {
            bannerTitle.stringValue = "Allow USB access on your phone"
            bannerBody.stringValue = "Android has not trusted this Mac yet, so a banner is waiting on the phone itself."
            bannerSteps.stringValue = "1. Unlock the phone.\n"
                + "2. Tap Allow on “Allow USB debugging?”\n"
                + "3. No prompt? Pull down the notification shade, tap the USB notification and choose “File transfer”.\n"
                + "USB tethering is not required - MirrorDock only needs debugging access."
        } else {
            bannerTitle.stringValue = "Phone connected"
            bannerBody.stringValue = "\(subject.serial) is ready. Nothing is installed on the phone."
            bannerSteps.stringValue = "If the phone asks how to use the USB connection, pick “File transfer”.\n"
                + "USB tethering is not needed for mirroring."
        }
    }

    @objc private func dismissBanner() {
        if let serial = bannerSerial {
            knownSerials.insert(serial)
            UserDefaults.standard.set(Array(knownSerials), forKey: "knownSerials")
        }
        banner.isHidden = true
        bannerSerial = nil
    }

    // ----------------------------------------------------------- notifications

    private func notificationsCard() -> NSView {
        notifySwitch.target = self
        notifySwitch.action = #selector(toggleNotifications)
        notifySwitch.font = .systemFont(ofSize: 11)

        notificationStatus.font = .systemFont(ofSize: 10)
        notificationStatus.textColor = .tertiaryLabelColor
        notificationStatus.lineBreakMode = .byWordWrapping
        notificationStatus.maximumNumberOfLines = 3

        notificationList.font = .systemFont(ofSize: 10)
        notificationList.textColor = .secondaryLabelColor
        notificationList.lineBreakMode = .byTruncatingTail
        notificationList.maximumNumberOfLines = 6

        return card(vstack([sectionTitle("Notifications"), notifySwitch,
                            notificationStatus, notificationList], spacing: 6))
    }

    @objc private func toggleNotifications() {
        let on = notifySwitch.state == .on
        UserDefaults.standard.set(on, forKey: "notifications")
        if on, let serial = device?.serial {
            notifications.start(serial: serial)
        } else {
            notifications.stop()
            setNotificationStatus("Off")
        }
    }

    private func setNotificationStatus(_ text: String) {
        notificationStatus.stringValue = text
    }

    private func record(_ note: PhoneNotification) {
        recentNotifications.insert(note, at: 0)
        if recentNotifications.count > 12 { recentNotifications.removeLast() }
        let lines = recentNotifications.prefix(6).map { item -> String in
            let headline = item.title.isEmpty ? item.text : item.title
            return "\(item.app) \u{00B7} \(headline)"
        }
        notificationList.stringValue = lines.isEmpty ? "Nothing yet." : lines.joined(separator: "\n")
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
        // The software Opus encoder on a low-end phone cannot keep up with scrcpy's 50 ms
        // buffer, which is what made forwarded audio crackle. AAC is hardware-encoded on
        // Samsung devices and a deeper buffer absorbs Wi-Fi jitter.
        if d.integer(forKey: "settingsVersion") < 4 {
            d.set("aac", forKey: "audioCodec")
            d.set(200, forKey: "audioBuffer")
            d.set(4, forKey: "settingsVersion")
        }
        let codec = d.string(forKey: "audioCodec") ?? "aac"
        audioCodecPopup.selectItem(at: Self.audioCodecs.firstIndex(of: codec) ?? 0)
        let buffer = d.integer(forKey: "audioBuffer").nonZeroOr(200)
        audioBufferPopup.selectItem(at: Self.audioBuffers.firstIndex(of: buffer) ?? 2)
        notifySwitch.state = (d.object(forKey: "notifications") as? Bool ?? false) ? .on : .off
        autoQualitySwitch.state = (d.object(forKey: "autoQuality") as? Bool ?? true) ? .on : .off
        knownSerials = Set(d.stringArray(forKey: "knownSerials") ?? [])
        fitSwitch.state = (d.object(forKey: "fitFrame") as? Bool ?? false) ? .on : .off
        screenOffSwitch.state = (d.object(forKey: "turnScreenOff") as? Bool ?? true) ? .on : .off
        audioSwitch.state = (d.object(forKey: "audio") as? Bool ?? true) ? .on : .off
        awakeSwitch.state = (d.object(forKey: "stayAwake") as? Bool ?? true) ? .on : .off
        onTopSwitch.state = (d.object(forKey: "alwaysOnTop") as? Bool ?? false) ? .on : .off
    }

    // ---------------------------------------------------------------- device

    private func refreshDevices(_ list: [Device]?, status: String? = nil,
                                states: [Adb.AttachedDevice] = []) {
        if let list { devices = list }

        let chosen = devices.first(where: { !$0.isWireless }) ?? devices.first
        apply(chosen, status: status)
        updateBanner(states: states)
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
        refreshLinkCard()
        if notifySwitch.state == .on, let d { notifications.start(serial: d.serial) }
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
        var text = text
        // scrcpy keeps mirroring without sound when the phone refuses audio capture, so the
        // reason has to be spelled out or it just looks like a silent failure.
        if !audioHintShown, text.contains("Failed to start audio capture") {
            audioHintShown = true
            text += "\nAudio needs the phone unlocked before starting: unlock it and press Re-fit. "
                + "Mirroring continues without sound.\n"
        }
        logView.string += text
        MirrorLog.append(text)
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
            audioBufferMs: Self.audioBuffers[max(0, audioBufferPopup.indexOfSelectedItem)],
            audioCodec: Self.audioCodecs[max(0, audioCodecPopup.indexOfSelectedItem)],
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
        d.set(o.audioCodec, forKey: "audioCodec")
        d.set(o.audioBufferMs, forKey: "audioBuffer")
        d.set(autoQualitySwitch.state == .on, forKey: "autoQuality")
        d.set(screenOffSwitch.state == .on, forKey: "turnScreenOff")
        d.set(awakeSwitch.state == .on, forKey: "stayAwake")
        d.set(onTopSwitch.state == .on, forKey: "alwaysOnTop")
        presetControl.selectedSegment =
            Self.presets.firstIndex(where: { $0 == (o.maxSize, o.bitrateMbps, o.maxFps) }) ?? -1
    }

    @objc private func startMirror() {
        guard let d = device else { return }
        guard autoQualitySwitch.state == .on else {
            beginMirror(for: d)
            return
        }
        isPreparingMirror = true
        updateButtons()
        appendLog("\nmeasuring the link...\n")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sample = LinkQuality.measure(serial: d.serial)
            let preset = LinkQuality.preset(for: sample)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreparingMirror = false
                self.lastSample = sample
                self.applyPreset(preset)
                self.refreshLinkCard()
                self.appendLog("link \(sample.summary) -> \(preset.name): "
                    + "\(preset.size) px, \(preset.bitrate) Mbps, \(preset.fps) fps\n")
                self.beginMirror(for: d)
            }
        }
    }

    private func beginMirror(for d: Device) {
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
        announceToPhone("connected")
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
        announceToPhone("disconnected")
        mirror.stop()
        fpsBadge.stringValue = ""
        updateButtons()
    }

    // -------------------------------------------------------- adaptive quality

    private func updateFPS(_ fps: Double, skipped: Int) {
        liveFPS = fps
        skippedFrames = skipped
        guard mirror.isRunning else { return }
        let target = currentPreset.fps
        let colour: NSColor = fps >= Double(target) * 0.9 ? .systemGreen
            : (fps >= Double(target) * 0.6 ? .systemOrange : .systemRed)
        fpsBadge.stringValue = String(format: "%.0f fps", fps)
        fpsBadge.textColor = colour
        refreshLinkCard()
    }

    /// Called every five seconds while a mirror runs. Steps the quality down when the picture
    /// is not keeping up and back up once the link has been healthy for half a minute.
    private func evaluateQuality() {
        guard autoQualitySwitch.state == .on, mirror.isRunning, let d = device else { return }
        guard Date().timeIntervalSince(lastQualityChange) > 18 else { return }
        let target = Double(currentPreset.fps)

        // Dropped frames are the honest signal: a phone sitting on a still screen reports
        // 0 fps while the link is perfectly fine, so the framerate alone would make quality
        // fall for no reason. Skipped frames only happen when the link cannot keep up.
        slowWindows = skippedFrames > 0 ? slowWindows + 1 : 0

        if slowWindows >= 2 {
            goodWindows = 0
            if let lower = LinkQuality.lower(than: currentPreset) {
                slowWindows = 0
                step(to: lower, device: d, note: "link dropping frames - dropping to \(lower.name)")
            }
        } else if liveFPS >= target * 0.95, skippedFrames == 0 {
            goodWindows += 1
            if goodWindows >= 8, let higher = LinkQuality.higher(than: currentPreset) {
                goodWindows = 0
                step(to: higher, device: d, note: "link healthy - moving up to \(higher.name)")
            }
        } else {
            goodWindows = 0
        }
    }

    private func step(to preset: LinkQuality.Preset, device d: Device, note: String) {
        lastQualityChange = Date()
        goodWindows = 0
        appendLog("\n\(note): \(preset.size) px, \(preset.bitrate) Mbps, \(preset.fps) fps\n")
        applyPreset(preset)
        mirror.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.device?.serial == d.serial else { return }
            self.mirror.start(serial: d.serial, model: d.model, options: self.options)
        }
    }

    private func applyPreset(_ preset: LinkQuality.Preset) {
        currentPreset = preset
        sizePopup.selectItem(at: Self.sizes.firstIndex(of: preset.size) ?? 1)
        bitratePopup.selectItem(at: Self.bitrates.firstIndex(of: preset.bitrate) ?? 1)
        fpsPopup.selectItem(at: Self.fpsValues.firstIndex(of: preset.fps) ?? 1)
        presetControl.selectedSegment = Self.presets.firstIndex {
            $0 == (preset.size, preset.bitrate, preset.fps)
        } ?? -1
        qualityChanged()
    }

    /// Tells the phone app that a Mac is attached, so its own screen says so too.
    private func announceToPhone(_ state: String) {
        guard let serial = device?.serial else { return }
        let host = Host.current().localizedName ?? "Mac"
        let transport = transportName(for: device!)
        let fps = String(format: "%.0f", liveFPS)
        let latency = lastSample.map { String(format: "%.0f", $0.rttMs) } ?? ""
        DispatchQueue.global(qos: .utility).async {
            // The component is named explicitly: an implicit broadcast can be dropped, and
            // this one only has to reach the companion app.
            _ = Adb.run(["-s", serial, "shell", "am", "broadcast",
                         "-n", "app.mirrordock.link/.StatusReceiver",
                         "-a", "app.mirrordock.link.STATUS",
                         "--es", "host", host, "--es", "state", state,
                         "--es", "transport", transport,
                         "--es", "fps", fps,
                         "--es", "latency", latency])
        }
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

    /// Connects using the pairing key, or the address already in the field.
    ///
    /// This replaces the old local-network scan. Scanning only ever found a phone on the same
    /// Wi-Fi, and told you nothing once it was somewhere else; the key travels over the
    /// internet instead, so the same button works from another network or another country.
    @objc private func connectOnline() {
        if !keyField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
            connectWithKey()
            return
        }
        if !addressField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
            connectWireless()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Connect from anywhere"
        alert.informativeText = "Open MirrorDock Link on the phone and copy its pairing key, then paste it into Wireless & remote.\n\nThe key carries the phone's addresses, so this Mac reaches it over the internet exactly the way it does on your own Wi-Fi - no scanning, no network to share."
        alert.addButton(withTitle: "Got it")
        alert.runModal()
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

    private func setKeyStatus(_ text: String, tone: NSColor) {
        keyStatus.stringValue = text
        keyStatus.textColor = tone
    }

    @objc private func pasteKey() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.isEmpty else {
            appendLog("\nNothing to paste - copy the key from MirrorDock Link first.\n")
            return
        }
        keyField.stringValue = text.trimmingCharacters(in: .whitespacesAndNewlines)
        connectWithKey()
    }

    /// Connects using the short key the phone app shows, trying the private VPN address
    /// first, then the local network.
    @objc private func connectWithKey() {
        let raw = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            setKeyStatus("The key field is empty. Press Paste, or type the 20-character key from MirrorDock Link.",
                         tone: .systemOrange)
            return
        }
        guard let endpoints = PairKey.decode(raw) else {
            let compact = raw.filter { $0.isLetter || $0.isNumber }
            setKeyStatus("That key is not valid (\(compact.count) characters read). Copy it from MirrorDock Link and press Paste. ",
                         tone: .systemRed)
            return
        }
        let candidates = endpoints.candidates
        guard !candidates.isEmpty else {
            setKeyStatus("The key has no addresses in it. Open MirrorDock Link on the phone and copy it again.",
                         tone: .systemRed)
            return
        }

        setKeyStatus("Connecting to \(candidates.joined(separator: " then "))…", tone: .secondaryLabelColor)
        appendLog("\nkey: \(PairKey.describe(endpoints)) - trying \(candidates.joined(separator: ", "))\n")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for candidate in candidates {
                let reachable = Adb.reachable(candidate)
                let message = reachable ? Adb.connect(candidate) : "no answer on that port"
                let connected = reachable && Adb.attachedSerials().contains(candidate)

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.appendLog("\(candidate): \(message)\n")
                    if connected {
                        self.addressField.stringValue = candidate
                        self.setKeyStatus("Connected to \(candidate). The phone is in the list now.",
                                          tone: .systemGreen)
                        self.monitor.refresh()
                    }
                }
                if connected { return }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.setKeyStatus("No address in the key answered. Check that MirrorDock Link is installed and the phone is\n"
                    + "on Wi-Fi; for a phone far away, keep Tailscale connected on both devices.",
                    tone: .systemOrange)
            }
        }
    }

    @objc private func showRemoteGuide() {
        let alert = NSAlert()
        alert.messageText = "Mirror your phone from anywhere"
        alert.informativeText = "MirrorDock reaches the phone directly, so a phone on another network needs a path to it. Tailscale is free for personal use, gives a direct device-to-device link over WireGuard, and is the lowest-latency option that needs no router configuration.\n\nOne-time setup near the phone:\n1. Plug in by USB and tap Allow on Android.\n2. Tap Enable over Wi-Fi in MirrorDock.\n3. Install Tailscale on the phone and on this Mac, sign into the same account.\n4. Open MirrorDock Link on the phone, turn on the pairing key, and copy it.\n5. Paste the key here and press Connect with key.\n\nThe key carries the phone's private address, so there is nothing to look up. Keep Tailscale running on both devices and never forward ADB port 5555 to the public internet."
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
        announceToPhone("disconnected")
        qualityTimer?.invalidate()
        statusTimer?.invalidate()
        notifications.stop()
        mirror.stop()
        monitor.invalidate()
    }
}

private extension Int {
    func nonZeroOr(_ fallback: Int) -> Int { self == 0 ? fallback : self }
}

/// Mirrors the in-app output to ~/Library/Logs/MirrorDock.log.
///
/// The window shows a log, but it scrolls and it is gone when the app quits, which makes a
/// report of "the button did nothing" impossible to diagnose. Writes are coalesced on a
/// background queue and the file is capped so it cannot grow without limit.
enum MirrorLog {

    static let url: URL = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let directory = library.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("MirrorDock.log")
    }()

    private static let queue = DispatchQueue(label: "app.mirrordock.log")
    private static var pending = ""
    private static var scheduled = false

    static func append(_ text: String) {
        queue.async {
            pending += text
            guard !scheduled else { return }
            scheduled = true
            queue.asyncAfter(deadline: .now() + 0.5) { flush() }
        }
    }

    private static func flush() {
        let text = pending
        pending = ""
        scheduled = false
        guard !text.isEmpty else { return }

        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] " + text
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
           size > 1_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
