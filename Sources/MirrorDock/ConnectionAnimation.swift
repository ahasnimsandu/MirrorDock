import AppKit

/// The connection animation.
///
/// Apple's own "your iPhone is near your Mac" moment is not a spinner: a soft glow blooms out
/// from the pair of devices, a connection draws itself between them, and then everything
/// settles into a calm breathing state while they talk. This recreates that, drawn with
/// Core Animation so it stays smooth next to the video.
///
/// Three states, matching the three things that can be true:
///   .empty      nothing attached - the pair sits dim and still
///   .waiting    a phone is attached and ready - rings pulse outward from the link
///   .connected  a Mac and a phone are talking - the line lights up and a spark runs along it
final class PairAnimationView: NSView {

    enum State {
        case empty, waiting, connected
    }

    private(set) var state: State = .empty

    private let glow = CAGradientLayer()
    private let link = CAShapeLayer()
    private let spark = CALayer()
    private let rings = (0..<3).map { _ in CAShapeLayer() }
    private var glyphLayer: CALayer?

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        buildLayers()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildLayers() {
        guard let root = layer else { return }

        glow.type = .radial
        glow.colors = [NSColor.white.withAlphaComponent(0.30).cgColor,
                       NSColor.white.withAlphaComponent(0.0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1.0, y: 1.0)
        root.addSublayer(glow)

        for ring in rings {
            ring.fillColor = NSColor.clear.cgColor
            ring.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
            ring.lineWidth = 1
            root.addSublayer(ring)
        }

        link.fillColor = NSColor.clear.cgColor
        link.strokeColor = NSColor.white.withAlphaComponent(0.30).cgColor
        link.lineWidth = 2
        link.lineCap = .round
        root.addSublayer(link)

        spark.backgroundColor = NSColor.white.cgColor
        spark.cornerRadius = 2.5
        spark.shadowColor = NSColor.white.cgColor
        spark.shadowOpacity = 0.9
        spark.shadowRadius = 5
        spark.shadowOffset = .zero
        spark.isHidden = true
        root.addSublayer(spark)
    }

    // ------------------------------------------------------------------ geometry

    private struct PairLayout {
        let mac: NSRect
        let phone: NSRect
        let linkStart: CGPoint
        let linkEnd: CGPoint
        let center: CGPoint
    }

    private var pair: PairLayout {
        let width = bounds.width
        let midY = bounds.midY
        let macSize = NSSize(width: 74, height: 50)
        let phoneSize = NSSize(width: 34, height: 60)
        let gap = min(78, width * 0.18)
        let totalWidth = macSize.width + gap + phoneSize.width
        let startX = bounds.midX - totalWidth / 2

        let mac = NSRect(x: startX, y: midY - macSize.height / 2,
                         width: macSize.width, height: macSize.height)
        let phone = NSRect(x: startX + macSize.width + gap, y: midY - phoneSize.height / 2,
                           width: phoneSize.width, height: phoneSize.height)
        return PairLayout(
            mac: mac,
            phone: phone,
            linkStart: CGPoint(x: mac.maxX + 6, y: midY),
            linkEnd: CGPoint(x: phone.minX - 6, y: midY),
            center: CGPoint(x: bounds.midX, y: midY)
        )
    }

    override func layout() {
        super.layout()
        let p = pair
        let linkRect = NSRect(x: p.linkStart.x, y: p.center.y - 12,
                              width: max(1, p.linkEnd.x - p.linkStart.x), height: 24)
        link.frame = linkRect
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 12))
        path.addLine(to: CGPoint(x: linkRect.width, y: 12))
        link.path = path
        let dash: [NSNumber] = [3, 5]
        link.lineDashPattern = state == .connected ? nil : dash

        glow.frame = NSRect(x: p.center.x - 90, y: p.center.y - 90, width: 180, height: 180)
        spark.frame = NSRect(x: p.linkStart.x - 2.5, y: p.center.y - 2.5, width: 5, height: 5)

        let ringRadius: CGFloat = 26
        for (index, ring) in rings.enumerated() {
            let size = ringRadius * 2
            ring.frame = NSRect(x: p.center.x - ringRadius, y: p.center.y - ringRadius,
                                width: size, height: size)
            let circle = CGRect(x: 0, y: 0, width: size, height: size)
            ring.path = CGPath(ellipseIn: circle, transform: nil)
            // Each ring carries its own opacity so a stale animation cannot brighten it.
            ring.opacity = index == 0 ? 0.9 : 0.7
        }
        needsDisplay = true
    }

    // -------------------------------------------------------------------- state

    func setState(_ newState: State, celebrate: Bool = false) {
        guard newState != state else { return }
        state = newState
        applyAnimations(celebrate: celebrate)
        needsDisplay = true
    }

    private func applyAnimations(celebrate: Bool) {
        for ring in rings {
            ring.removeAllAnimations()
            ring.opacity = 0
        }
        link.removeAllAnimations()
        glow.removeAnimation(forKey: "pulse")
        spark.removeAllAnimations()
        spark.isHidden = true

        switch state {
        case .empty:
            link.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
            glow.opacity = 0.35

        case .waiting:
            link.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor
            glow.opacity = 0.45
            guard !reduceMotion else { return }
            for (index, ring) in rings.enumerated() {
                animateRing(ring, delay: Double(index) * 0.85, duration: 2.6)
            }

        case .connected:
            link.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
            glow.opacity = 0.75
            guard !reduceMotion else { return }
            if celebrate {
                for (index, ring) in rings.enumerated() {
                    animateRing(ring, delay: Double(index) * 0.22, duration: 1.6, once: true)
                }
                let press = CABasicAnimation(keyPath: "opacity")
                press.fromValue = 1.0
                press.toValue = 0.75
                press.duration = 0.9
                glow.add(press, forKey: "pulse")
            }
            for (index, ring) in rings.enumerated() {
                animateRing(ring, delay: Double(index) * 0.9, duration: 3.4)
            }
            runSpark()
        }
    }

    private func animateRing(_ ring: CAShapeLayer, delay: TimeInterval, duration: TimeInterval,
                             once: Bool = false) {
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.35
        scale.toValue = 2.6

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.55
        fade.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = duration
        group.beginTime = CACurrentMediaTime() + delay
        group.repeatCount = once ? 1 : .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true
        ring.add(group, forKey: "ring")
    }

    private func runSpark() {
        let p = pair
        let path = CGMutablePath()
        path.move(to: p.linkStart)
        path.addLine(to: p.linkEnd)

        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = 1.5
        move.repeatCount = .infinity
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        spark.isHidden = false
        spark.add(move, forKey: "travel")
    }

    // --------------------------------------------------------------------- draw

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 20 else { return }
        let p = pair
        let bright: CGFloat = state == .empty ? 0.55 : 0.97
        let fill = NSColor.white.withAlphaComponent(bright)
        // A darker cut-out reads as glass on a coloured background; white-on-white does not.
        let inner = NSColor.black.withAlphaComponent(0.22 * bright)

        // ---- Mac: a screen and a foot, the shape people already read as "computer".
        let screenRadius: CGFloat = 9
        let screen = NSBezierPath(roundedRect: p.mac, xRadius: screenRadius, yRadius: screenRadius)
        fill.setFill()
        screen.fill()

        let inset = p.mac.insetBy(dx: 4, dy: 4)
        let display = NSBezierPath(roundedRect: inset, xRadius: 6, yRadius: 6)
        inner.setFill()
        display.fill()

        // Stand / chin
        let footWidth = p.mac.width * 0.34
        let foot = NSBezierPath(
            roundedRect: NSRect(x: p.mac.midX - footWidth / 2, y: p.mac.minY - 7,
                                width: footWidth, height: 4),
            xRadius: 2, yRadius: 2)
        fill.withAlphaComponent(bright * 0.75).setFill()
        foot.fill()

        // ---- Phone: rounded slab with a notch.
        let phoneRadius: CGFloat = 9
        let body = NSBezierPath(roundedRect: p.phone, xRadius: phoneRadius, yRadius: phoneRadius)
        fill.setFill()
        body.fill()

        let phoneScreen = p.phone.insetBy(dx: 2.5, dy: 5)
        let glass = NSBezierPath(roundedRect: phoneScreen, xRadius: 6, yRadius: 6)
        inner.setFill()
        glass.fill()

        let notch = NSBezierPath(
            roundedRect: NSRect(x: p.phone.midX - 5, y: p.phone.maxY - 7.5,
                                width: 10, height: 3.2),
            xRadius: 1.6, yRadius: 1.6)
        fill.setFill()
        notch.fill()

        // ---- A small "connected" tick, only once the two are talking.
        if state == .connected {
            let badgeCenter = CGPoint(x: p.center.x, y: p.center.y - 30)
            let badge = NSRect(x: badgeCenter.x - 9, y: badgeCenter.y - 9,
                               width: 18, height: 18)
            let circle = NSBezierPath(ovalIn: badge)
            NSColor(white: 1.0, alpha: 0.22).setFill()
            circle.fill()

            let tick = NSBezierPath()
            tick.move(to: CGPoint(x: badgeCenter.x - 4.2, y: badgeCenter.y + 0.2))
            tick.line(to: CGPoint(x: badgeCenter.x - 1.2, y: badgeCenter.y - 3))
            tick.line(to: CGPoint(x: badgeCenter.x + 4.4, y: badgeCenter.y + 3.6))
            tick.lineWidth = 1.8
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        }
    }
}
