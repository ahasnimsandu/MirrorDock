import AppKit

/// Draws a phone bezel and reports the exact screen rectangle so the mirror window can be
/// fitted into it. macOS cannot embed another process's window, so "looks like iPhone
/// Mirroring" is achieved by launching scrcpy borderless, sized and positioned to land
/// precisely inside this frame.
final class PhoneStageView: NSView {

    /// Screen aspect (height / width). 720x1560 -> 2.1667
    var aspect: CGFloat = 1560.0 / 720.0

    /// Fraction of the width used as bezel thickness on every side.
    private let bezelFraction: CGFloat = 0.028

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        // Keep the requested phone proportions whoever the superview resizes us.
        wantsLayer = true
    }

    private var screenRect: NSRect {
        let inset = bounds.width * bezelFraction
        return bounds.insetBy(dx: inset, dy: inset)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 8 else { return }
        let radius = bounds.width * 0.105

        // Outer bezel: a hair of highlight, then a dark gradient body.
        let bezelPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor(white: 1.0, alpha: 0.16).setFill()
        bezelPath.fill()

        let inner = bounds.insetBy(dx: 1.0, dy: 1.0)
        let bodyPath = NSBezierPath(roundedRect: inner, xRadius: radius, yRadius: radius)
        if let gradient = NSGradient(starting: NSColor(white: 0.20, alpha: 1.0),
                                     ending: NSColor(white: 0.07, alpha: 1.0)) {
            gradient.draw(in: bodyPath, angle: -80)
        }

        // Screen: near-black so a dark mirror blends into the frame.
        let screenPath = NSBezierPath(roundedRect: screenRect,
                                      xRadius: radius * 0.74, yRadius: radius * 0.74)
        NSColor(white: 0.045, alpha: 1.0).setFill()
        screenPath.fill()

        // A thin inner rim reads as glass.
        NSColor(white: 1.0, alpha: 0.06).setStroke()
        screenPath.lineWidth = 1.0
        screenPath.stroke()
    }

    /// The screen area in global screen coordinates, bottom-left origin.
    func screenRectInScreen() -> NSRect? {
        guard let window, window.screen != nil else { return nil }
        let inWindow = convert(screenRect, to: nil)
        return window.convertToScreen(inWindow)
    }

    /// The same rectangle converted to the top-left origin that scrcpy/SDL expects.
    func mirrorFrame() -> MirrorFrame? {
        guard let rect = screenRectInScreen(), let window else { return nil }
        guard let screen = window.screen ?? NSScreen.main else { return nil }
        guard rect.width > 40, rect.height > 40 else { return nil }
        let topLeftY = screen.frame.maxY - rect.maxY
        return MirrorFrame(x: Int(rect.minX.rounded()),
                           y: Int(topLeftY.rounded()),
                           width: Int(rect.width.rounded()),
                           height: Int(rect.height.rounded()))
    }

    /// Height constraint that holds the phone's aspect ratio.
    func aspectConstraint() -> NSLayoutConstraint {
        heightAnchor.constraint(equalTo: widthAnchor, multiplier: aspect)
    }
}
