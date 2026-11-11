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

    var fillColor = NSColor.toolProgress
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
