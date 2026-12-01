import AppKit

/// A top-aligned stack for use as a scroll view's document view.
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

final class MainController: NSObject {

    let view: NSView

    private let monitor = DeviceMonitor()
    private let mirror = Mirror()
    private let notifications = NotificationBridge()

    // ---------------------------------------------------------------- hero

    private let pairView = PairAnimationView()
    private let heroTitle = NSTextField(labelWithString: "")
    private let heroSub = NSTextField(labelWithString: "")
    private let heroTransport = Chip()
    private let heroSpeed = Chip()
    private let heroFPS = Chip()

    // ------------------------------------------------------ "Your phone" card

    private let macNameLabel = NSTextField(labelWithString: "")
    private let phoneNameLabel = NSTextField(labelWithString: "")
    private let linkArrowLabel = NSTextField(labelWithString: "")
    private let statusHeadline = NSTextField(labelWithString: "")
    private let statusDetail = NSTextField(labelWithString: "")
    private let chipTransport = Chip()
    private let chipLatency = Chip()
    private let chipFPS = Chip()
    private let chipQuality = Chip()

    // ------------------------------------------------------- permission banner

    private let banner = Card()
    private let bannerTitle = NSTextField(labelWithString: "")
    private let bannerBody = NSTextField(labelWithString: "")
    private let bannerSteps = NSTextField(labelWithString: "")
    private var bannerSerial: String?
    private var audioHintShown = false

    // ------------------------------------------------------------------- key

    private let keyField = NSTextField(string: "")
    private let keyStatus = NSTextField(labelWithString: "")

    // -------------------------------------------------------- notifications

    private let notifySwitch = NSButton(checkboxWithTitle: "Show phone notifications on this Mac",
                                        target: nil, action: nil)
    private let notificationStatus = NSTextField(labelWithString: "Off")
    private let notificationList = NSTextField(labelWithString: "Nothing yet.")

    // ----------------------------------------------------------------- audio

    private let audioCodecPopup = NSPopUpButton()
    private let audioBufferPopup = NSPopUpButton()

    /// Serials this Mac has already seen, so the first-plug banner only appears once.
    private var knownSerials: Set<String> = []

    // ------------------------------------------------------ adaptive quality

    private let autoQualitySwitch = NSButton(
        checkboxWithTitle: "Adjust the picture to the network automatically", target: nil, action: nil)
    private var liveFPS: Double = 0
    private var skippedFrames = 0
    private var lastSample: LinkSample?
    private var slowWindows = 0
    private var qualityTimer: Timer?
    private var statusTimer: Timer?
    private var lastQualityChange = Date.distantPast
    private var goodWindows = 0
    private var currentPreset = LinkQuality.balanced
    private var recentNotifications: [PhoneNotification] = []

    // ----------------------------------------------------------------- stage

    private let stage = PhoneStageView()
    private let stageTitle = NSTextField(labelWithString: "")
    private let stageSubtitle = NSTextField(labelWithString: "")

    // --------------------------------------------------------------- buttons

    private var startButton: PillButton!
    private var stopButton: PillButton!
    private var fitButton: PillButton!
    private var quickButtons: [PillButton] = []
    private var wirelessButtons: [PillButton] = []
    private var keyAdvancedBody: NSStackView!
    private var keyAdvancedToggle: PillButton!
    private var pictureAdvancedBody: NSStackView!
    private var pictureAdvancedToggle: PillButton!
    private var activityBody: NSView!
    private var activityToggle: PillButton!

    // -------------------------------------------------------------- wireless

    private let addressField = NSTextField(string: "")
    private let pairField = NSTextField(string: "")
    private let codeField = NSTextField(string: "")

    // --------------------------------------------------------------- quality

    private let presetControl = NSSegmentedControl(labels: ["Smooth", "Balanced", "Sharp"],
                                                   trackingMode: .selectOne, target: nil, action: nil)
    private let sizePopup = NSPopUpButton()
    private let bitratePopup = NSPopUpButton()
    private let fpsPopup = NSPopUpButton()
    private let fitSwitch = NSButton(checkboxWithTitle: "Pin the mirror to the phone frame",
                                     target: nil, action: nil)
    private let screenOffSwitch = NSButton(checkboxWithTitle: "Turn the phone's screen off while mirroring",
                                           target: nil, action: nil)
    private let audioSwitch = NSButton(checkboxWithTitle: "Play the phone's sound on this Mac",
                                       target: nil, action: nil)
    private let awakeSwitch = NSButton(checkboxWithTitle: "Keep the phone awake",
                                       target: nil, action: nil)
    private let onTopSwitch = NSButton(checkboxWithTitle: "Keep the mirror window on top",
                                       target: nil, action: nil)
    private let minimizeSwitch = NSButton(
        checkboxWithTitle: "Hide MirrorDock while the mirror is showing", target: nil, action: nil)

    private let logView = NSTextView()

    private var devices: [Device] = []
    private var device: Device?
    private var activeSerial: String?
    private var isFailingOver = false
    private var isPreparingMirror = false
    /// The frame the running mirror was launched with, so moves can be detected.
    private var lastFrame: MirrorFrame?
    private var refitWork: DispatchWorkItem?
    private var autoMinimizeWork: DispatchWorkItem?
    private var didAutoMinimize = false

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

        buildLayout()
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
            self.pairView.setState(self.device == nil ? .empty : .waiting)
            if !intentional { self.failoverToWiFiIfAvailable() }
            self.updateButtons()
        }
        mirror.onFPS = { [weak self] fps, skipped in self?.updateFPS(fps, skipped: skipped) }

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

    // ---------------------------------------------------------------- layout

    private func buildLayout() {
        let left = leftColumn()
        let right = rightColumn()

        let split = NSStackView(views: [left, right])
        split.orientation = .horizontal
        split.alignment = .top
        split.spacing = 22
        // Without .fill the right column keeps its intrinsic width and leaves a dead gap
        // down the right-hand side of the window.
        split.distribution = .fill
        right.setContentHuggingPriority(.init(1), for: .horizontal)
        split.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(split)

        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 26),
            split.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
            split.topAnchor.constraint(equalTo: view.topAnchor, constant: 42),
            split.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
            left.widthAnchor.constraint(equalToConstant: 452)
        ])
    }

    private func leftColumn() -> NSView {
        let mark = appMark()
        let wordmark = vstack([
            label("MirrorDock", .title2, weight: .bold),
            label("Your Android phone, on your Mac", .caption1, color: .tertiaryLabelColor)
        ], spacing: 1)
        let brand = hstack([mark, wordmark, spacer()], spacing: 11)

        let hero = heroCard()

        startButton = PillButton(title: "Show my phone", symbol: "play.fill", style: .primary,
                                 target: self, action: #selector(startMirror))
        startButton.preferredHeight = 46

        stopButton = PillButton(title: "Stop", symbol: "stop.fill", style: .destructive,
                                target: self, action: #selector(stopMirror))
        stopButton.preferredHeight = 46
        stopButton.widthAnchor.constraint(equalToConstant: 104).isActive = true
        stopButton.isHidden = true

        let actions = hstack([startButton, stopButton], spacing: 10)
        // NSStackView's default distribution sizes a button to its title instead of letting
        // it fill the row, which left the primary action as a small pill marooned on the left.
        actions.distribution = .fill
        startButton.setContentHuggingPriority(.init(1), for: .horizontal)

        let footer = label("Made by Ahas \u{00B7} with love for IU", .caption2,
                           color: .tertiaryLabelColor)

        // A flexible gap that pushes the credit to the bottom without stretching the hero.
        let breather = NSView()
        breather.translatesAutoresizingMaskIntoConstraints = false
        breather.setContentHuggingPriority(.init(1), for: .vertical)
        breather.setContentCompressionResistancePriority(.init(1), for: .vertical)

        let stepAside = label("The mirror opens in its own window, and this one steps aside while it is up.",
                              .caption1, color: .tertiaryLabelColor)

        let column = vstack([brand, hero, actions, stepAside, breather, footer], spacing: 15)
        column.translatesAutoresizingMaskIntoConstraints = false

        actions.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        hero.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        hero.heightAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
        let heroHeight = hero.heightAnchor.constraint(equalToConstant: 500)
        heroHeight.priority = .defaultHigh
        heroHeight.isActive = true

        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            column.topAnchor.constraint(equalTo: holder.topAnchor),
            column.bottomAnchor.constraint(equalTo: holder.bottomAnchor)
        ])
        holder.widthAnchor.constraint(greaterThanOrEqualToConstant: 452).isActive = true
        return holder
    }

    /// A rounded gradient square with a phone glyph, drawn rather than bundled so the app has
    /// an identity without shipping an image asset per scale.
    private func appMark() -> NSView {
        let mark = GradientCard(frame: .zero)
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.layer?.cornerRadius = 12
        mark.widthAnchor.constraint(equalToConstant: 38).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 38).isActive = true

        let glyph = NSImageView()
        if let image = NSImage(systemSymbolName: "iphone.gen3", accessibilityDescription: "MirrorDock")?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .semibold)) {
            glyph.image = image.tinted(.white)
        }
        glyph.translatesAutoresizingMaskIntoConstraints = false
        mark.addSubview(glyph)
        NSLayoutConstraint.activate([
            glyph.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: mark.centerYAnchor)
        ])
        return mark
    }

    private func heroCard() -> NSView {
        let card = GradientCard(frame: .zero)
        card.translatesAutoresizingMaskIntoConstraints = false

        heroTitle.font = .systemFont(ofSize: 21, weight: .semibold)
        heroTitle.textColor = .white
        heroTitle.alignment = .center
        heroTitle.lineBreakMode = .byWordWrapping
        heroTitle.maximumNumberOfLines = 2

        heroSub.font = .systemFont(ofSize: 12)
        heroSub.textColor = NSColor.white.withAlphaComponent(0.78)
        heroSub.alignment = .center
        heroSub.lineBreakMode = .byWordWrapping
        heroSub.maximumNumberOfLines = 3

        for chip in [heroTransport, heroSpeed, heroFPS] {
            chip.tint = .white
            chip.isHidden = true
        }
        let chips = hstack([heroTransport, heroSpeed, heroFPS], spacing: 6)
        chips.alignment = .centerY

        let stack = vstack([pairView, heroTitle, heroSub, chips], spacing: 10)
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: card.centerYAnchor, constant: -4),
            pairView.heightAnchor.constraint(equalToConstant: 176),
            pairView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            heroTitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            heroSub.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        return card
    }

    private func rightColumn() -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // The window should be sized by the layout, not by the widest label inside the
        // scroll view. Without this the right column dragged the window out to 1320 points.
        scroll.setContentHuggingPriority(.init(1), for: .horizontal)
        scroll.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let doc = FlippedStackView()
        doc.orientation = .vertical
        doc.alignment = .leading
        doc.spacing = 16
        doc.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 16, right: 14)
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        doc.setContentHuggingPriority(.init(1), for: .horizontal)
        doc.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor).isActive = true

        for section in [phoneCard(), bannerCard(), keyCard(), controlsCard(),
                        notificationsCard(), pictureCard(), placementCard(), activityCard()] {
            doc.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: doc.widthAnchor, constant: -18).isActive = true
        }
        return scroll
    }

    // --------------------------------------------------------------- helpers

    private func label(_ text: String, _ style: NSFont.TextStyle,
                       weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .preferredFont(forTextStyle: style)
        if weight != .regular {
            l.font = .systemFont(ofSize: l.font?.pointSize ?? 13, weight: weight)
        }
        l.textColor = color
        l.lineBreakMode = .byWordWrapping
        // A wrapping label still reports its unwrapped width as a minimum, which is how a
        // sentence turns into a window that refuses to be narrower than 1300 points.
        l.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        return l
    }

    private func cardTitle(_ text: String, symbol: String) -> NSView {
        let title = label(text, .headline, weight: .semibold)
        var parts: [NSView] = []
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) {
            let glyph = NSImageView()
            glyph.image = image.tinted(.secondaryLabelColor)
            glyph.translatesAutoresizingMaskIntoConstraints = false
            parts.append(glyph)
        }
        parts.append(title)
        return hstack(parts, spacing: 7)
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

    private func card(_ content: NSView, radius: CGFloat = Theme.cardRadius) -> NSView {
        let card = Card(radius: radius)
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.padding),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.padding),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 15),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -15)
        ])
        return card
    }

    private func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    @discardableResult
    private func check(_ button: NSButton) -> NSButton {
        button.font = .systemFont(ofSize: 12)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    // ------------------------------------------------------- "Your phone" card

    private func phoneCard() -> NSView {
        macNameLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        macNameLabel.textColor = .labelColor
        macNameLabel.lineBreakMode = .byTruncatingTail
        macNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        phoneNameLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        phoneNameLabel.alignment = .right
        phoneNameLabel.lineBreakMode = .byTruncatingTail
        phoneNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        linkArrowLabel.font = .systemFont(ofSize: 11, weight: .medium)
        linkArrowLabel.textColor = .secondaryLabelColor
        linkArrowLabel.alignment = .center

        statusHeadline.font = .systemFont(ofSize: 15, weight: .semibold)
        statusHeadline.lineBreakMode = .byWordWrapping
        statusHeadline.maximumNumberOfLines = 2

        statusDetail.font = .systemFont(ofSize: 11.5)
        statusDetail.textColor = .secondaryLabelColor
        statusDetail.lineBreakMode = .byWordWrapping
        statusDetail.maximumNumberOfLines = 3

        let macGlyph = NSImageView()
        macGlyph.image = NSImage(systemSymbolName: "laptopcomputer",
                                 accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))?
            .tinted(.secondaryLabelColor)
        let phoneGlyph = NSImageView()
        phoneGlyph.image = NSImage(systemSymbolName: "iphone.gen3", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))?
            .tinted(.secondaryLabelColor)

        let devices = hstack([macGlyph, macNameLabel, spacer(), linkArrowLabel, spacer(),
                              phoneNameLabel, phoneGlyph], spacing: 6)

        let chips = hstack([chipTransport, chipLatency, chipFPS, chipQuality, spacer()], spacing: 6)

        let content = vstack([cardTitle("Your phone", symbol: "link"), devices,
                              statusHeadline, statusDetail, chips], spacing: 9)
        content.translatesAutoresizingMaskIntoConstraints = false
        devices.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        chips.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        statusHeadline.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        statusDetail.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        refreshPhoneCard()
        return card(content)
    }

    private func refreshPhoneCard() {
        macNameLabel.stringValue = Host.current().localizedName ?? "This Mac"
        chipQuality.isHidden = true

        guard let d = device else {
            phoneNameLabel.stringValue = "No phone yet"
            linkArrowLabel.stringValue = "\u{2026}"
            statusHeadline.stringValue = "Waiting for a phone"
            statusDetail.stringValue = "Plug in the USB cable, or paste the key from MirrorDock Link on your phone."
            chipTransport.isHidden = true
            chipLatency.isHidden = true
            chipFPS.isHidden = true
            return
        }

        phoneNameLabel.stringValue = d.model
        linkArrowLabel.stringValue = "\u{2194}"
        chipTransport.text = transportName(for: d)
        chipTransport.tint = d.isWireless ? .systemBlue : .systemGreen
        chipTransport.isHidden = false

        // A USB transport never went through a TCP probe, so it has no latency to report.
        if let sample = lastSample, sample.rttMs > 0 {
            chipLatency.text = String(format: "%.0f ms", sample.rttMs)
            chipLatency.tint = sample.rttMs < 40 ? .systemGreen : .systemOrange
            chipLatency.isHidden = false
        } else {
            chipLatency.isHidden = true
        }

        if mirror.isRunning {
            chipFPS.text = String(format: "%.0f fps", liveFPS)
            chipFPS.tint = liveFPS >= Double(currentPreset.fps) * 0.85 ? .systemGreen : .systemOrange
            chipFPS.isHidden = false
            chipQuality.text = "\(currentPreset.name) \u{00B7} \(currentPreset.size)p"
            chipQuality.tint = .secondaryLabelColor
            chipQuality.isHidden = false
            statusHeadline.stringValue = "Mirroring now"
            statusDetail.stringValue = String(format: "%.0f frames a second over %@. The phone opens in its own window.",
                                              liveFPS, transportName(for: d).lowercased())
        } else {
            chipFPS.isHidden = true
            statusHeadline.stringValue = "Ready to show your phone"
            statusDetail.stringValue = "\(d.model) \u{00B7} Android \(d.android) \u{00B7} connected over \(transportName(for: d).lowercased())."
        }
    }

    // ---------------------------------------------------------------- hero text

    private func refreshHero() {
        guard let d = device else {
            heroTitle.stringValue = "Bring your phone close"
            heroSub.stringValue = "Plug in a cable, or paste the key from MirrorDock Link to connect over Wi\u{2011}Fi."
            heroTransport.isHidden = true
            heroSpeed.isHidden = true
            heroFPS.isHidden = true
            return
        }

        heroTransport.text = transportName(for: d)
        heroTransport.isHidden = false

        if let sample = lastSample {
            heroSpeed.text = String(format: "%.1f Mbps", sample.mbps)
            heroSpeed.isHidden = false
        } else {
            heroSpeed.isHidden = true
        }

        if mirror.isRunning {
            heroTitle.stringValue = d.model
            heroSub.stringValue = "Connected to \(Host.current().localizedName ?? "this Mac")"
            heroFPS.text = String(format: "%.0f fps", liveFPS)
            heroFPS.isHidden = false
        } else {
            heroTitle.stringValue = d.model
            heroSub.stringValue = "Connected over \(transportName(for: d).lowercased()). Ready when you are."
            heroFPS.isHidden = true
        }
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

    // -------------------------------------------------------------- key card

    private func keyCard() -> NSView {
        let intro = label("Open MirrorDock Link on the phone, copy its key, and paste it here. "
                          + "The key carries the phone's address, so it works on your own Wi-Fi "
                          + "and from far away.", .caption1, color: .secondaryLabelColor)

        keyField.placeholderString = "Paste the phone's key"
        keyField.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        keyField.target = self
        keyField.action = #selector(connectWithKey)
        keyField.translatesAutoresizingMaskIntoConstraints = false
        keyField.heightAnchor.constraint(equalToConstant: 32).isActive = true
        keyField.setContentHuggingPriority(.init(1), for: .horizontal)
        keyField.setContentCompressionResistancePriority(.init(500), for: .horizontal)

        let paste = PillButton(title: "Paste", symbol: "doc.on.clipboard", target: self,
                               action: #selector(pasteKey))
        paste.preferredHeight = 32

        let connect = PillButton(title: "Connect", symbol: "arrow.right", style: .primary,
                                 target: self, action: #selector(connectWithKey))
        connect.preferredHeight = 32
        connect.widthAnchor.constraint(equalToConstant: 122).isActive = true

        let row = hstack([keyField, paste, connect], spacing: 8)
        row.distribution = .fill

        keyStatus.font = .systemFont(ofSize: 11)
        keyStatus.textColor = .tertiaryLabelColor
        keyStatus.lineBreakMode = .byWordWrapping
        keyStatus.maximumNumberOfLines = 3
        keyStatus.stringValue = "Keys are 20 characters and never leave these two devices."

        // Everything to do with raw addresses stays folded away: normal people connect with
        // a key, and the cable needs nothing at all.
        addressField.placeholderString = "phone IP:port"
        addressField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pairField.placeholderString = "ip:pairing-port"
        pairField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        codeField.placeholderString = "code"
        codeField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)

        let enable = PillButton(title: "Turn on Wi-Fi", target: self, action: #selector(enableWireless))
        enable.preferredHeight = 30
        let direct = PillButton(title: "Connect", target: self, action: #selector(connectWireless))
        direct.preferredHeight = 30
        let pair = PillButton(title: "Pair", target: self, action: #selector(pairDevice))
        pair.preferredHeight = 30
        let usb = PillButton(title: "Back to cable", target: self, action: #selector(backToUsb))
        usb.preferredHeight = 30
        wirelessButtons = [enable, pair, direct, usb]

        let directRow = hstack([addressField, direct, spacer(), usb], spacing: 8)
        let pairRow = hstack([enable, pairField, codeField, pair], spacing: 8)
        addressField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        pairField.widthAnchor.constraint(equalToConstant: 130).isActive = true
        codeField.widthAnchor.constraint(equalToConstant: 78).isActive = true

        let remote = PillButton(title: "Set up remote access\u{2026}", style: .quiet,
                                target: self, action: #selector(showRemoteGuide))
        remote.preferredHeight = 26

        keyAdvancedBody = vstack([directRow, pairRow, remote], spacing: 8)
        keyAdvancedBody.isHidden = true

        keyAdvancedToggle = PillButton(title: "More connection options", symbol: "chevron.right",
                                       style: .quiet, target: self, action: #selector(toggleAdvanced))

        let content = vstack([cardTitle("Connect with a key", symbol: "key"), intro, row,
                              keyStatus, keyAdvancedToggle, keyAdvancedBody], spacing: 10)
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in [intro, row, keyStatus, keyAdvancedBody as NSView] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        return card(content)
    }

    @objc private func toggleAdvanced() {
        keyAdvancedBody.isHidden.toggle()
        keyAdvancedToggle.symbolName = keyAdvancedBody.isHidden ? "chevron.right" : "chevron.down"
    }

    // ---------------------------------------------------------- phone controls

    private func controlsCard() -> NSView {
        func tile(_ name: String, _ symbol: String, _ action: Selector) -> PillButton {
            let b = PillButton(title: name, symbol: symbol, style: .secondary, iconAbove: true,
                               target: self, action: action)
            b.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return b
        }

        let buttons = [
            tile("Home", "house.fill", #selector(actHome)),
            tile("Back", "arrow.uturn.backward", #selector(actBack)),
            tile("Recent", "square.on.square", #selector(actRecents)),
            tile("Wake", "sun.max.fill", #selector(actPower)),
            tile("Rotate", "arrow.clockwise", #selector(actRotate)),
            tile("Volume", "speaker.plus.fill", #selector(actVolUp)),
            tile("Mute", "speaker.minus.fill", #selector(actVolDown)),
            tile("Screenshot", "camera.fill", #selector(actShot))
        ]
        quickButtons = buttons

        func row(_ slice: ArraySlice<PillButton>) -> NSStackView {
            let s = NSStackView(views: Array(slice))
            s.orientation = .horizontal
            s.distribution = .fillEqually
            s.spacing = 8
            return s
        }

        let first = row(buttons[0..<4])
        let second = row(buttons[4..<8])
        let content = vstack([cardTitle("Control the phone", symbol: "hand.tap"),
                              first, second], spacing: 10)
        content.translatesAutoresizingMaskIntoConstraints = false
        first.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        second.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return card(content)
    }

    // -------------------------------------------------------------- placement

    private func placementCard() -> NSView {
        stage.translatesAutoresizingMaskIntoConstraints = false

        stageTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        stageTitle.alignment = .center
        stageTitle.textColor = .white
        stageSubtitle.font = .systemFont(ofSize: 10)
        stageSubtitle.alignment = .center
        stageSubtitle.textColor = NSColor.white.withAlphaComponent(0.55)
        let overlay = vstack([stageTitle, stageSubtitle], spacing: 3)
        overlay.alignment = .centerX
        overlay.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(overlay)

        fitButton = PillButton(title: "Place the mirror here", symbol: "rectangle.dashed",
                               target: self, action: #selector(refitMirror))
        fitButton.preferredHeight = 32
        fitButton.widthAnchor.constraint(equalToConstant: 186).isActive = true

        let caption = label("With \u{201C}Pin\u{201D} on, the mirror opens exactly inside this "
                            + "phone frame and follows it when you move the window.",
                            .caption1, color: .tertiaryLabelColor)
        caption.widthAnchor.constraint(equalToConstant: 300).isActive = true

        fitSwitch.target = self
        fitSwitch.action = #selector(qualityChanged)
        check(fitSwitch)

        let placeRow = hstack([fitButton, spacer(), fitSwitch], spacing: 10)
        let content = vstack([cardTitle("Where the mirror appears", symbol: "rectangle.on.rectangle"),
                              stage, placeRow, caption], spacing: 12)
        content.alignment = .centerX
        content.translatesAutoresizingMaskIntoConstraints = false
        stage.widthAnchor.constraint(equalToConstant: 340).isActive = true
        stage.aspectConstraint().isActive = true
        placeRow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        NSLayoutConstraint.activate([
            overlay.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            overlay.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            overlay.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -20)
        ])
        return card(content)
    }

    // ------------------------------------------------------------ preferences

    private func pictureCard() -> NSView {
        presetControl.target = self
        presetControl.action = #selector(presetChanged)
        presetControl.selectedSegment = 1
        presetControl.translatesAutoresizingMaskIntoConstraints = false
        presetControl.segmentStyle = .rounded
        presetControl.controlSize = .large

        for (switchControl, action) in [(audioSwitch, #selector(qualityChanged)),
                                        (screenOffSwitch, #selector(qualityChanged)),
                                        (awakeSwitch, #selector(qualityChanged)),
                                        (onTopSwitch, #selector(qualityChanged)),
                                        (minimizeSwitch, #selector(minimizeChanged))] {
            switchControl.target = self
            switchControl.action = action
            check(switchControl)
        }

        let presets = vstack([presetControl, label("Smooth saves data, Balanced is the everyday "
                                                   + "choice, Sharp is the crispest picture.",
                                                   .caption1, color: .tertiaryLabelColor),
                              audioSwitch, screenOffSwitch, minimizeSwitch, awakeSwitch,
                              onTopSwitch], spacing: 8)

        // Advanced knobs stay folded away.
        sizePopup.addItems(withTitles: Self.sizes.map { "\($0) px" })
        bitratePopup.addItems(withTitles: Self.bitrates.map { "\($0) Mbps" })
        fpsPopup.addItems(withTitles: Self.fpsValues.map { "\($0) fps" })
        audioCodecPopup.addItems(withTitles: ["AAC", "Opus"])
        audioBufferPopup.addItems(withTitles: Self.audioBuffers.map { "\($0) ms" })
        for popup in [sizePopup, bitratePopup, fpsPopup, audioCodecPopup, audioBufferPopup] {
            popup.target = self
            popup.action = #selector(qualityChanged)
            popup.controlSize = .small
        }
        check(autoQualitySwitch)
        autoQualitySwitch.target = self
        autoQualitySwitch.action = #selector(qualityChanged)

        let knobs = hstack([label("Size", .caption1, color: .tertiaryLabelColor), sizePopup,
                            label("Rate", .caption1, color: .tertiaryLabelColor), bitratePopup,
                            label("Frames", .caption1, color: .tertiaryLabelColor), fpsPopup],
                           spacing: 6)
        let audioKnobs = hstack([label("Sound format", .caption1, color: .tertiaryLabelColor),
                                 audioCodecPopup,
                                 label("Buffer", .caption1, color: .tertiaryLabelColor),
                                 audioBufferPopup], spacing: 6)

        let extra = vstack([autoQualitySwitch, knobs, audioKnobs,
                            label("AAC uses the phone's own audio chip. Raise the buffer if the "
                                  + "sound crackles over Wi-Fi.", .caption1,
                                  color: .tertiaryLabelColor)], spacing: 8)
        extra.isHidden = true

        pictureAdvancedToggle = PillButton(title: "Advanced", symbol: "chevron.right",
                                           style: .quiet, target: self,
                                           action: #selector(togglePictureAdvanced))

        let content = vstack([cardTitle("Picture & sound", symbol: "sparkles"),
                              presets, pictureAdvancedToggle, extra], spacing: 10)
        content.translatesAutoresizingMaskIntoConstraints = false
        presetControl.widthAnchor.constraint(equalToConstant: 320).isActive = true
        presetControl.heightAnchor.constraint(equalToConstant: 26).isActive = true
        pictureAdvancedBody = extra
        return card(content)
    }

    @objc private func togglePictureAdvanced() {
        pictureAdvancedBody.isHidden.toggle()
        pictureAdvancedToggle.symbolName = pictureAdvancedBody.isHidden
            ? "chevron.right" : "chevron.down"
    }

    @objc private func minimizeChanged() {
        UserDefaults.standard.set(minimizeSwitch.state == .on, forKey: "autoMinimize")
    }

    private func notificationsCard() -> NSView {
        notifySwitch.target = self
        notifySwitch.action = #selector(toggleNotifications)
        check(notifySwitch)

        notificationStatus.font = .systemFont(ofSize: 11)
        notificationStatus.textColor = .tertiaryLabelColor
        notificationStatus.lineBreakMode = .byWordWrapping
        notificationStatus.maximumNumberOfLines = 3

        notificationList.font = .systemFont(ofSize: 11)
        notificationList.textColor = .secondaryLabelColor
        notificationList.lineBreakMode = .byTruncatingTail
        notificationList.maximumNumberOfLines = 6

        let content = vstack([cardTitle("Notifications", symbol: "bell"),
                              notifySwitch, notificationStatus, notificationList], spacing: 8)
        content.translatesAutoresizingMaskIntoConstraints = false
        notificationStatus.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        notificationList.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return card(content)
    }

    // --------------------------------------------------------------- activity

    private func activityCard() -> NSView {
        logView.isEditable = false
        logView.drawsBackground = false
        logView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        logView.textColor = .secondaryLabelColor
        logView.string = "Ready."
        // A text view that is free to be as wide as its longest line is the classic way to
        // make a whole window refuse to be narrow.
        logView.isHorizontallyResizable = false
        logView.isVerticallyResizable = true
        logView.textContainer?.widthTracksTextView = true
        logView.textContainer?.containerSize = NSSize(width: 0,
                                                     height: CGFloat.greatestFiniteMagnitude)
        logView.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = logView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 120).isActive = true
        activityBody = scroll
        scroll.isHidden = true

        activityToggle = PillButton(title: "Show activity", symbol: "chevron.right", style: .quiet,
                                    target: self, action: #selector(toggleActivity))
        activityToggle.preferredHeight = 26
        activityToggle.widthAnchor.constraint(equalToConstant: 130).isActive = true

        let content = vstack([hstack([cardTitle("Activity", symbol: "waveform"), spacer(),
                                      activityToggle], spacing: 8), scroll], spacing: 8)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return card(content)
    }

    @objc private func toggleActivity() {
        activityBody.isHidden.toggle()
        activityToggle.symbolName = activityBody.isHidden ? "chevron.right" : "chevron.down"
        activityToggle.title = activityBody.isHidden ? "Show activity" : "Hide activity"
    }

    // ------------------------------------------------------ permission banner

    /// A phone that is plugged in but not trusted shows nothing in the device list, which
    /// looks like a broken app. This banner says what to tap on the phone instead.
    private func bannerCard() -> NSView {
        bannerTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        bannerBody.font = .systemFont(ofSize: 11.5)
        bannerBody.textColor = .secondaryLabelColor
        bannerBody.lineBreakMode = .byWordWrapping
        bannerBody.maximumNumberOfLines = 3
        bannerSteps.font = .systemFont(ofSize: 11.5)
        bannerSteps.textColor = .secondaryLabelColor
        bannerSteps.lineBreakMode = .byWordWrapping
        bannerSteps.maximumNumberOfLines = 8

        let hide = PillButton(title: "Hide", style: .quiet, target: self,
                              action: #selector(dismissBanner))
        hide.preferredHeight = 24

        let head = hstack([bannerTitle, spacer(), hide], spacing: 8)
        let content = vstack([head, bannerBody, bannerSteps], spacing: 7)
        content.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: Theme.padding),
            content.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -Theme.padding),
            content.topAnchor.constraint(equalTo: banner.topAnchor, constant: 15),
            content.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -15),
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
        banner.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.5).cgColor

        if subject.state == "unauthorized" || subject.state == "offline" {
            bannerTitle.stringValue = "Your phone needs one tap"
            bannerBody.stringValue = "Android has not trusted this Mac yet, so a prompt is waiting on the phone."
            bannerSteps.stringValue = "1. Unlock the phone.\n"
                + "2. Tap Allow on \u{201C}Allow USB debugging?\u{201D}\n"
                + "3. No prompt? Pull down the notification shade, tap the USB notification "
                + "and choose \u{201C}File transfer\u{201D}.\n"
                + "USB tethering is not needed \u{2014} MirrorDock only needs debugging access."
        } else {
            bannerTitle.stringValue = "Phone connected"
            bannerBody.stringValue = "\(subject.serial) is ready. Nothing needs installing on the phone."
            bannerSteps.stringValue = "If the phone asks how to use the cable, pick \u{201C}File transfer\u{201D}.\n"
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
        // Audio forwarding uses scrcpy's default source, which works on Android 11.
        if d.integer(forKey: "settingsVersion") < 3 {
            d.set(true, forKey: "audio")
            d.set(3, forKey: "settingsVersion")
        }
        // The software Opus encoder on a low-end phone cannot keep up with scrcpy's 50 ms
        // buffer, which is what made forwarded audio crackle.
        if d.integer(forKey: "settingsVersion") < 4 {
            d.set("aac", forKey: "audioCodec")
            d.set(200, forKey: "audioBuffer")
            d.set(4, forKey: "settingsVersion")
        }
        // Getting out of the way once the mirror is up is the behaviour people expect from
        // a screen-sharing app, so it is on unless someone turns it off deliberately.
        if d.integer(forKey: "settingsVersion") < 5 {
            d.set(true, forKey: "autoMinimize")
            d.set(5, forKey: "settingsVersion")
        }
        // The old adaptive controller stepped quality down while the phone was idle and then
        // stored it, so machines that ran it are left on 720 px / 30 fps / 4 Mbps. Reset to
        // the balanced preset once now that the thresholds are measured correctly.
        if d.integer(forKey: "settingsVersion") < 6 {
            // Only the exact signature of the old step-down, so a deliberately chosen
            // preset is left alone.
            if d.integer(forKey: "maxSize") == 720, d.integer(forKey: "maxFps") == 30 {
                d.set(1024, forKey: "maxSize")
                d.set(8, forKey: "bitrate")
                d.set(60, forKey: "maxFps")
            }
            d.set(6, forKey: "settingsVersion")
            // The controls were already filled from the old values above.
            let size = d.integer(forKey: "maxSize").nonZeroOr(1024)
            let bitrate = d.integer(forKey: "bitrate").nonZeroOr(8)
            let fps = d.integer(forKey: "maxFps").nonZeroOr(60)
            sizePopup.selectItem(at: Self.sizes.firstIndex(of: size) ?? 1)
            bitratePopup.selectItem(at: Self.bitrates.firstIndex(of: bitrate) ?? 1)
            fpsPopup.selectItem(at: Self.fpsValues.firstIndex(of: fps) ?? 1)
            presetControl.selectedSegment =
                Self.presets.firstIndex(where: { $0 == (size, bitrate, fps) }) ?? -1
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
        minimizeSwitch.state = (d.object(forKey: "autoMinimize") as? Bool ?? true) ? .on : .off
    }

    // ---------------------------------------------------------------- device

    private func refreshDevices(_ list: [Device]?, status: String? = nil,
                                states: [Adb.AttachedDevice] = []) {
        if let list { devices = list }

        let chosen = devices.first(where: { !$0.isWireless }) ?? devices.first
        let appeared = device == nil && chosen != nil
        apply(chosen, status: status)
        updateBanner(states: states)
        if appeared { celebrateConnection() }
    }

    /// The moment a phone shows up: the pair lights up and blooms once, which is the
    /// feedback that was missing before. Connecting with a key used to look like nothing had
    /// happened even when it worked.
    private func celebrateConnection() {
        pairView.setState(.connected, celebrate: true)
        appendLog("\nphone attached - connection animation played\n")
    }

    private func apply(_ d: Device?, status: String? = nil) {
        device = d
        if let d {
            stageTitle.stringValue = d.model
            stageSubtitle.stringValue = "Android \(d.android) \u{00B7} \(d.resolution)"
            if d.isWireless {
                addressField.stringValue = d.serial
            } else if let ip = Adb.wifiAddress(d.serial) {
                addressField.stringValue = "\(ip):5555"
            }
            pairView.setState(mirror.isRunning ? .connected : .waiting)
        } else {
            stageTitle.stringValue = "No phone"
            stageSubtitle.stringValue = status ?? "Waiting for a device"
            pairView.setState(.empty)
        }
        view.needsLayout = true
        view.needsDisplay = true
        refreshPhoneCard()
        refreshHero()
        if notifySwitch.state == .on, let d { notifications.start(serial: d.serial) }
        updateButtons()
    }

    private func updateButtons() {
        let hasDevice = device != nil
        startButton.isEnabled = hasDevice && !mirror.isRunning && !isFailingOver && !isPreparingMirror
        startButton.title = mirror.isRunning ? "Mirroring" : "Show my phone"
        startButton.symbolName = mirror.isRunning ? "checkmark" : "play.fill"
        stopButton.isHidden = !mirror.isRunning
        fitButton.isEnabled = hasDevice
        for b in quickButtons { b.isEnabled = hasDevice }
        for b in wirelessButtons { b.isEnabled = hasDevice }
        if let d = device, d.isWireless { wirelessButtons.first?.isEnabled = false }
        refreshPhoneCard()
        refreshHero()
    }

    private func appendLog(_ text: String) {
        if logView.string == "Ready." { logView.string = "" }
        var text = text
        // scrcpy keeps mirroring without sound when the phone refuses audio capture, so the
        // reason has to be spelled out or it just looks like a silent failure.
        if !audioHintShown, text.contains("Failed to start audio capture") {
            audioHintShown = true
            text += "\nSound needs the phone unlocked before starting: unlock it and press "
                + "Re-fit. Mirroring continues without sound.\n"
        }
        logView.string += text
        MirrorLog.append(text)
        if logView.string.count > 24_000 {
            logView.string = String(logView.string.suffix(14_000))
        }
        logView.scrollToEndOfDocument(nil)
    }

    /// The frame the mirror is fitted into, when pinning is on.
    ///
    /// The preview cannot be allowed to decide that the mirror should be tiny: on a small
    /// window the phone frame comes out under 260 points wide, and pinning to that produced
    /// a postage-stamp mirror. Below that width the mirror opens at its own size instead.
    private var pinFrame: MirrorFrame? {
        guard fitSwitch.state == .on, let frame = stage.mirrorFrame() else { return nil }
        guard frame.width >= 260 else { return nil }
        // The frame is a place on the display, so it has to actually be on the display: the
        // phone preview lives in a scrolling column and its rectangle moves with the scroll.
        let screen = (view.window?.screen ?? NSScreen.main)?.frame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let inside = frame.x >= 0 && frame.y >= 0
            && frame.x + frame.width <= Int(screen.width)
            && frame.y + frame.height <= Int(screen.height)
        return inside ? frame : nil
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
            frame: pinFrame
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
        guard let d = device else {
            setKeyStatus("Connect a phone first \u{2014} plug in the cable or paste a key.",
                         tone: .systemOrange)
            return
        }
        guard autoQualitySwitch.state == .on else {
            beginMirror(for: d)
            return
        }
        isPreparingMirror = true
        updateButtons()
        appendLog("\nmeasuring the link...\n")
        let fallback = currentPreset
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sample = LinkQuality.measure(serial: d.serial)
            // A probe that moved no data is a failed probe, not a slow link. Treating it as
            // a slow link is what quietly dropped people to 720p.
            let measured = sample.mbps > 0.5
            let preset = measured ? LinkQuality.preset(for: sample) : fallback
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreparingMirror = false
                self.lastSample = measured ? sample : nil
                self.applyPreset(preset)
                self.refreshPhoneCard()
                self.refreshHero()
                if measured {
                    self.appendLog("link \(sample.summary) -> \(preset.name): "
                        + "\(preset.size) px, \(preset.bitrate) Mbps, \(preset.fps) fps\n")
                } else {
                    self.appendLog("the link measurement returned no data; keeping \(preset.name)\n")
                }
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
        appendLog("Preparing a Wi-Fi fallback (ADB over Wi-Fi is unencrypted; use a trusted private network)...\n")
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
        // The measuring and Wi-Fi fallback steps run in the background; the phone can be
        // unplugged while they do, and launching then would start scrcpy on nothing.
        guard device?.serial == d.serial else {
            isPreparingMirror = false
            appendLog("the phone changed before the mirror could start; not launching\n")
            updateButtons()
            return
        }
        activeSerial = d.serial
        isFailingOver = false
        didAutoMinimize = false
        // One bad session must not bias the next one's quality decisions.
        liveFPS = 0
        skippedFrames = 0
        slowWindows = 0
        goodWindows = 0
        if d.android.hasPrefix("11"), audioSwitch.state == .on {
            if screenOffSwitch.state == .on {
                screenOffSwitch.state = .off
                qualityChanged()
                appendLog("Android 11 needs the phone screen on for sound; leaving it on.\n")
            }
            Adb.key(d.serial, "KEYCODE_WAKEUP")
            appendLog("Unlock the phone if its lock screen is showing; Android 11 requires an unlocked device for sound.\n")
        }
        // Bring the phone preview on screen first: the mirror is placed at that rectangle's
        // position on the display, and the preview sits in a scrolling column.
        if fitSwitch.state == .on {
            stage.scrollToVisible(stage.bounds)
            view.window?.displayIfNeeded()
        }
        let frame = options.frame
        appendLog("--- \(d.model) over \(d.transport) ---\n")
        if let frame {
            appendLog("fitting to frame x:\(frame.x) y:\(frame.y) \(frame.width)x\(frame.height)\n")
        }
        lastFrame = frame
        mirror.start(serial: d.serial, model: d.model, options: options)
        pairView.setState(.connected, celebrate: true)
        announceToPhone("connected")
        scheduleAutoMinimize()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.updateButtons() }
    }

    /// Gets the app out of the way once the mirror is actually up.
    ///
    /// The whole point of mirroring is to look at the phone, not at this window; Apple does
    /// the same thing when iPhone Mirroring takes over. It waits a moment for scrcpy to open
    /// its window, and only minimises if the mirror really is running.
    private func scheduleAutoMinimize() {
        autoMinimizeWork?.cancel()
        guard minimizeSwitch.state == .on else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.didAutoMinimize, self.mirror.isRunning else { return }
            guard let window = self.view.window, window.isVisible, !window.isMiniaturized else { return }
            self.didAutoMinimize = true
            window.miniaturize(nil)
            self.appendLog("\nmirror is up - MirrorDock stepped aside. Click its Dock icon to come back.\n")
        }
        autoMinimizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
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
        autoMinimizeWork?.cancel()
        announceToPhone("disconnected")
        mirror.stop()
        liveFPS = 0
        skippedFrames = 0
        slowWindows = 0
        goodWindows = 0
        pairView.setState(.waiting)
        updateButtons()
    }

    // -------------------------------------------------------- adaptive quality

    private func updateFPS(_ fps: Double, skipped: Int) {
        liveFPS = fps
        skippedFrames = skipped
        guard mirror.isRunning else { return }
        refreshPhoneCard()
        refreshHero()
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
        guard let d = device else { return }
        // Announce on the transport the mirror is actually using, which is not necessarily
        // the device the picker settled on (a USB-to-Wi-Fi failover moves the serial).
        let serial = mirror.isRunning ? (activeSerial ?? d.serial) : d.serial
        let host = Host.current().localizedName ?? "Mac"
        let transport = transportName(for: d)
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
                    self.appendLog("Wi-Fi fallback unavailable. Turn on Wi-Fi ADB before unplugging the cable.\n")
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

    /// Connects using the pairing key, or the address already in the hidden field.
    ///
    /// This replaces the old local-network scan. Scanning only ever found a phone on the same
    /// Wi-Fi, and told you nothing once it was somewhere else; the key travels over the
    /// internet instead, so the same button works from another network or another country.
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
                    self?.setKeyStatus("No Wi-Fi address. Join a network on the phone first.",
                                       tone: .systemOrange)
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
            setKeyStatus("Enter the pairing address and code shown on the phone.", tone: .systemOrange)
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
                    self?.appendLog("Pairing complete, but the connect port was not advertised.\n")
                }
                self?.codeField.stringValue = ""
                self?.updateButtons()
            }
        }
    }

    @objc private func connectWireless() {
        var host = addressField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else {
            setKeyStatus("Enter the phone's address first.", tone: .systemOrange)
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
            setKeyStatus("Nothing to paste \u{2014} copy the key from MirrorDock Link first.",
                         tone: .systemOrange)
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
            setKeyStatus("That key is not valid (\(compact.count) characters read). Copy it from MirrorDock Link and press Paste.",
                         tone: .systemRed)
            return
        }
        let candidates = endpoints.candidates
        guard !candidates.isEmpty else {
            setKeyStatus("The key has no addresses in it. Open MirrorDock Link on the phone and copy it again.",
                         tone: .systemRed)
            return
        }

        setKeyStatus("Connecting to \(candidates.joined(separator: ", then "))\u{2026}",
                     tone: .secondaryLabelColor)
        pairView.setState(.waiting)
        appendLog("\nkey: \(PairKey.describe(endpoints)) - trying \(candidates.joined(separator: ", "))\n")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for candidate in candidates {
                let reachable = Adb.reachable(candidate)
                var message = reachable ? Adb.connect(candidate) : "no answer on that port"
                // adb adds a transport before it has finished handshaking, so a phone that
                // is arriving right now is not in the list yet on the first look.
                var connected = reachable && Adb.attachedSerials().contains(candidate)
                var waited = 0
                while reachable, !connected, waited < 6 {
                    Thread.sleep(forTimeInterval: 0.4)
                    connected = Adb.attachedSerials().contains(candidate)
                    waited += 1
                }
                if reachable, !connected {
                    message = message.isEmpty ? "the port answered but the phone did not attach" : message
                }

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.appendLog("\(candidate): \(message)\n")
                    if connected {
                        self.addressField.stringValue = candidate
                        self.setKeyStatus("Connected to \(candidate) \u{2014} the phone is ready.",
                                          tone: .systemGreen)
                        self.monitor.refresh()
                    }
                }
                if connected { return }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.setKeyStatus("No address in the key answered. Check that MirrorDock Link is installed "
                    + "and the phone is on Wi-Fi; for a phone far away, keep Tailscale connected on both devices.",
                    tone: .systemOrange)
            }
        }
    }

    @objc private func showRemoteGuide() {
        let alert = NSAlert()
        alert.messageText = "Mirror your phone from anywhere"
        alert.informativeText = "MirrorDock reaches the phone directly, so a phone on another network needs a path to it. Tailscale is free for personal use, gives a direct device-to-device link over WireGuard, and is the lowest-latency option that needs no router configuration.\n\nOne-time setup near the phone:\n1. Plug in by USB and tap Allow on Android.\n2. Tap More connection options, then Turn on Wi-Fi.\n3. Install Tailscale on the phone and on this Mac, signed into the same account.\n4. Open MirrorDock Link on the phone and copy its key.\n5. Paste the key here and press Connect.\n\nThe key carries the phone's private address, so there is nothing to look up. Keep Tailscale running on both devices and never forward ADB port 5555 to the public internet."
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
        autoMinimizeWork?.cancel()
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
