//
//  ToolProgressViews.swift
//  macgui
//
//  The bar a tool on the canvas shows for how far it has got with its work.
//  It is drawn dark, to stand out against the pale pictures of the tools.
//

import Cocoa

extension NSColor {
    /// The dark blue of a tool's progress bar.
    static let toolProgress = NSColor(srgbRed: 0.04, green: 0.16, blue: 0.48, alpha: 1.0)
    /// The orange of the bar while a chain is in its burn-in.
    static let toolBurnin = NSColor(srgbRed: 0.90, green: 0.38, blue: 0.0, alpha: 1.0)
}

/// A bar with square corners that fills from the left: white, and dark blue
/// for the part that is done. It can be given an outline (`outlineWidth`);
/// it has none as it is used on the tools.
final class ToolProgressBar: NSView {

    /// From 0 to 1.
    var doubleValue: Double = 0 {
        didSet {
            if doubleValue != oldValue { needsDisplay = true }
        }
    }

    var fillColor = NSColor.toolProgress {
        didSet { if fillColor != oldValue { needsDisplay = true } }
    }
    var trackColor = NSColor.white
    var outlineColor = NSColor(srgbRed: 0.02, green: 0.08, blue: 0.25, alpha: 1.0)
    /// The width of the line around the bar; none by default.
    var outlineWidth: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { return false }

    /// The part of the bar that is filled, inside its outline.
    var filledRect: NSRect {
        let inner = bounds.insetBy(dx: outlineWidth, dy: outlineWidth)
        let fraction = CGFloat(min(max(doubleValue, 0), 1))
        return NSRect(x: inner.minX, y: inner.minY, width: (inner.width * fraction).rounded(), height: inner.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if outlineWidth > 0 {
            outlineColor.setFill()
            bounds.fill()
        }
        trackColor.setFill()
        bounds.insetBy(dx: outlineWidth, dy: outlineWidth).fill()
        fillColor.setFill()
        filledRect.fill()
    }
}

/// The sign that a tool is working when it cannot say how far it has got: a blue arc that
/// turns, on a white disc, so that it shows against any tool. (The spinner of the system is
/// thin gray spokes, which are lost on a gray picture.)
final class ToolSpinner: NSView {

    var arcColor = NSColor.toolProgress
    var discColor = NSColor.white
    var rimColor = NSColor(white: 0.55, alpha: 1.0)

    /// How far the arc has turned, in degrees.
    private(set) var angle: CGFloat = 90
    private var timer: Timer?

    /// Whether the arc is turning.
    var isAnimating: Bool { return timer != nil }

    override var isOpaque: Bool { return false }

    /// The spinner is not clicked: a click goes to the tool beneath it.
    override func hitTest(_ point: NSPoint) -> NSView? { return nil }

    /// Show the spinner, and turn the arc: once round in a second.
    func start() {
        isHidden = false
        guard timer == nil else { return }
        let turning = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.angle = (self.angle - 12).truncatingRemainder(dividingBy: 360)
            self.needsDisplay = true
        }
        // (in every mode of the run loop: it turns while a menu is open or the canvas is scrolled)
        RunLoop.main.add(turning, forMode: .common)
        timer = turning
    }

    /// Hide the spinner.
    func stop() {
        timer?.invalidate()
        timer = nil
        isHidden = true
    }

    deinit {
        timer?.invalidate()
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let rim = max(side / 24, 0.25)
        let disc = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side).insetBy(dx: rim / 2, dy: rim / 2)
        let circle = NSBezierPath(ovalIn: disc)
        discColor.setFill()
        circle.fill()
        rimColor.setStroke()
        circle.lineWidth = rim
        circle.stroke()
        // three quarters of a ring, well inside the disc
        let width = side * 0.16
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: bounds.midX, y: bounds.midY), radius: side / 2 - rim - width * 0.9,
                      startAngle: angle, endAngle: angle - 270, clockwise: true)
        arc.lineWidth = width
        arc.lineCapStyle = .round
        arcColor.setStroke()
        arc.stroke()
    }
}
