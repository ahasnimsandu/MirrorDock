import AppKit

/// The look of the app, in one place.
///
/// The first two releases used a dense, technical layout: monospaced numbers, seven cards of
/// switches, an uppercase caption over every block. That reads like a developer tool, which
/// is not what a phone-mirroring app should feel like. This is the softer set of values the
/// whole window now draws from.
enum Theme {

    static let cardRadius: CGFloat = 20
    static let heroRadius: CGFloat = 26
    static let padding: CGFloat = 18

    /// Indigo to violet, the same pair the app icon uses.
    static let gradientTop = NSColor(srgbRed: 0.34, green: 0.40, blue: 0.98, alpha: 1)
    static let gradientBottom = NSColor(srgbRed: 0.64, green: 0.33, blue: 0.95, alpha: 1)

    static var heroGradient: NSGradient {
        NSGradient(starting: gradientTop, ending: gradientBottom)
            ?? NSGradient(colors: [gradientTop, gradientBottom])!
    }

    /// A quiet surface that still separates itself from the window behind it.
    static var cardFill: NSColor { NSColor.controlBackgroundColor.withAlphaComponent(0.66) }
    static var cardStroke: NSColor { NSColor.separatorColor.withAlphaComponent(0.38) }

    /// Rounded, softened, and slightly lifted - the default shape for every panel.
    static func decorate(_ layer: CALayer, radius: CGFloat, shadow: Bool = true) {
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        if shadow {
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = 0.10
            layer.shadowRadius = 14
            layer.shadowOffset = CGSize(width: 0, height: -3)
        }
    }
}

/// A panel: rounded, hairline border, a soft shadow, and colours that follow the appearance.
final class Card: NSView {

    let radius: CGFloat

    init(radius: CGFloat = Theme.cardRadius) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.needsDisplayOnBoundsChange = true
        Theme.decorate(layer!, radius: radius)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.cardFill.cgColor
            layer?.borderColor = Theme.cardStroke.cgColor
        }
    }
}

/// The hero panel: a gradient slab with clipped corners and no shadow, because the shadow
/// would be drawn from a translucent shape and come out muddy.
final class GradientCard: NSView {

    private let gradient = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Theme.heroRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        gradient.colors = [Theme.gradientTop.cgColor, Theme.gradientBottom.cgColor]
        gradient.startPoint = CGPoint(x: 0.1, y: 1.0)
        gradient.endPoint = CGPoint(x: 0.9, y: 0.0)
        layer?.insertSublayer(gradient, at: 0)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        gradient.frame = bounds
    }
}

/// A pill button, drawn by hand.
///
/// macOS stock buttons are rounded rectangles with a grey fill; a capsule with a tinted fill
/// and a matching symbol is the shape the rest of modern macOS UI has moved to, and it lets
/// the primary action be unmistakably the primary action.
final class PillButton: NSButton {

    enum Style {
        case primary, secondary, quiet, destructive
    }

    var style: Style = .secondary { didSet { needsDisplay = true } }
    var symbolName: String? {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// Symbol above the caption, for the phone-control tiles.
    var iconAbove = false { didSet { needsDisplay = true } }
    var preferredHeight: CGFloat = 38 {
        didSet { heightConstraint?.constant = preferredHeight }
    }

    private var heightConstraint: NSLayoutConstraint?

    init(title: String, symbol: String? = nil, style: Style = .secondary,
         iconAbove: Bool = false, target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.symbolName = symbol
        self.style = style
        self.iconAbove = iconAbove
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryPushIn)
        self.font = iconAbove
            ? .systemFont(ofSize: 10.5, weight: .medium)
            : .systemFont(ofSize: 13, weight: .semibold)
        self.preferredHeight = iconAbove ? 58 : 38
        self.translatesAutoresizingMaskIntoConstraints = false
        let height = heightAnchor.constraint(equalToConstant: preferredHeight)
        height.isActive = true
        heightConstraint = height
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override var title: String {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }

    /// NSButton measures only its title, so a pill with a symbol in it was being given a
    /// frame narrower than the artwork it draws and clipped itself.
    override var intrinsicContentSize: NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: font as Any]
        let caption = (title as NSString).size(withAttributes: attrs)
        var symbolWidth: CGFloat = 0
        if let symbolName,
           let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: iconAbove ? 17 : 14,
                                                     weight: .semibold)
            symbolWidth = base.withSymbolConfiguration(config)?.size.width ?? 0
        }
        if iconAbove {
            return NSSize(width: max(caption.width, symbolWidth) + 26, height: preferredHeight)
        }
        let gap: CGFloat = symbolWidth > 0 ? 7 : 0
        return NSSize(width: caption.width + symbolWidth + gap + 32, height: preferredHeight)
    }

    private var pressed: Bool { (cell as? NSButtonCell)?.isHighlighted ?? false }

    private var contentColor: NSColor {
        switch style {
        case .primary: return .white
        case .quiet: return .secondaryLabelColor
        case .destructive: return .systemRed
        case .secondary: return .labelColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isEnabled ? 1 : 0.42
        let body = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: body, xRadius: body.height / 2,
                                yRadius: body.height / 2)

        switch style {
        case .primary:
            Theme.heroGradient.draw(in: path, angle: -90)
            if pressed {
                NSColor.black.withAlphaComponent(0.14).setFill()
                path.fill()
            }
        case .destructive:
            NSColor.systemRed.withAlphaComponent(pressed ? 0.26 : 0.14).setFill()
            path.fill()
            NSColor.systemRed.withAlphaComponent(0.35).setStroke()
            path.lineWidth = 1
            path.stroke()
        case .secondary:
            NSColor.labelColor.withAlphaComponent(pressed ? 0.17 : 0.085).setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(pressed ? 0.55 : 0.4).setStroke()
            path.lineWidth = 1
            path.stroke()
        case .quiet:
            if pressed {
                NSColor.labelColor.withAlphaComponent(0.08).setFill()
                path.fill()
            }
        }

        let color = contentColor.withAlphaComponent(alpha)
        let caption = title as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font as Any, .foregroundColor: color]
        let captionSize = caption.size(withAttributes: attrs)

        var symbolSize = NSSize.zero
        var symbol: NSImage?
        if let symbolName,
           let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: iconAbove ? 17 : 14,
                                                     weight: .semibold)
            symbol = base.withSymbolConfiguration(config)?.tinted(color)
            symbolSize = symbol?.size ?? .zero
        }

        if iconAbove {
            let gap: CGFloat = 5
            let total = symbolSize.height + gap + captionSize.height
            let top = bounds.midY + total / 2
            if let symbol {
                let rect = NSRect(x: bounds.midX - symbolSize.width / 2,
                                  y: top - symbolSize.height,
                                  width: symbolSize.width, height: symbolSize.height)
                symbol.draw(in: rect)
            }
            caption.draw(at: NSPoint(x: bounds.midX - captionSize.width / 2,
                                     y: top - symbolSize.height - gap - captionSize.height),
                         withAttributes: attrs)
            return
        }

        let gap: CGFloat = symbol == nil ? 0 : 7
        let total = symbolSize.width + gap + captionSize.width
        let startX = bounds.midX - total / 2
        if let symbol {
            let rect = NSRect(x: startX, y: bounds.midY - symbolSize.height / 2,
                              width: symbolSize.width, height: symbolSize.height)
            symbol.draw(in: rect)
        }
        caption.draw(at: NSPoint(x: startX + symbolSize.width + gap,
                                 y: bounds.midY - captionSize.height / 2),
                     withAttributes: attrs)
    }
}

/// A small tinted capsule: "Wi-Fi", "42 fps", "usb".
final class Chip: NSView {

    var text: String = "" {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var tint: NSColor = .secondaryLabelColor {
        didSet { needsDisplay = true }
    }

    private let font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        return NSSize(width: ceil(width) + 20, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2,
                                yRadius: bounds.height / 2)
        tint.withAlphaComponent(0.16).setFill()
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: tint]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2,
                                            y: bounds.midY - size.height / 2),
                                withAttributes: attrs)
    }
}

extension NSImage {
    /// Template symbols draw in whatever colour the control decides; this bakes a colour in
    /// so a hand-drawn button can tint its own artwork.
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}
