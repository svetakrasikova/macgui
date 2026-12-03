//
//  PuffEffect.swift
//  macgui
//
//  The puff of cloud that is shown where something was deleted, as when an icon is dragged off
//  the Dock. AppKit has such an effect (NSShowAnimationEffect with .poof), but it is deprecated,
//  so this class makes its own. It works as that one does: it is a flip-book of a few drawings of
//  a cloud, each more broken up than the one before, shown one after another in a small
//  transparent window over the place. The drawings are made here; they are not Apple's.
//

import Cocoa

final class PuffEffect {

    /// The number of drawings of the cloud, and how long they take to be shown, all of them.
    static let frameCount = 5
    static let duration: TimeInterval = 0.3

    /// The puff is larger than the thing that was deleted, by this much; and never smaller than this.
    static let spread: CGFloat = 1.5
    static let smallestSide: CGFloat = 48

    /// The drawings, made once.
    static let frames: [CGImage] = (0..<frameCount).compactMap { image(ofFrame: $0, side: 256) }

    /// The windows of the puffs that are being shown now.
    private(set) static var showing: [NSWindow] = []

    // MARK: - Showing

    /// Shows a puff in place of a view that is about to be removed. Returns the window the puff
    /// is shown in (it closes itself), or nil if the view is not in a window.
    @discardableResult
    static func show(inPlaceOf view: NSView) -> NSWindow? {
        guard let window = view.window else { return nil }
        let place = window.convertToScreen(view.convert(view.bounds, to: nil))
        return show(over: place, in: window)
    }

    /// Shows a puff centred on a rectangle of the screen, above the given window.
    @discardableResult
    static func show(over place: NSRect, in parent: NSWindow?) -> NSWindow? {
        guard !frames.isEmpty else { return nil }
        let side = max(max(place.width, place.height) * spread, smallestSide)
        let frame = NSRect(x: place.midX - side / 2, y: place.midY - side / 2, width: side, height: side)

        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        window.contentView = content
        let cloud = CALayer()
        cloud.frame = content.bounds
        cloud.contentsGravity = .resizeAspect
        content.layer?.addSublayer(cloud)

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // for someone who has asked for less motion: one cloud that fades, without breaking up
            cloud.contents = frames[0]
            cloud.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.9
            fade.toValue = 0.0
            fade.duration = duration
            cloud.add(fade, forKey: "puff")
        } else {
            // the drawings one after another, each for the same time, with nothing between them
            cloud.contents = frames[frames.count - 1]
            cloud.opacity = 0
            let pages = CAKeyframeAnimation(keyPath: "contents")
            pages.values = frames
            pages.calculationMode = .discrete
            pages.duration = duration
            let shown = CABasicAnimation(keyPath: "opacity")
            shown.fromValue = 1.0
            shown.toValue = 1.0
            shown.duration = duration
            cloud.add(pages, forKey: "puff")
            cloud.add(shown, forKey: "shown")
        }

        if let parent = parent {
            parent.addChildWindow(window, ordered: .above)
        } else {
            window.level = .floating
            window.orderFront(nil)
        }
        showing.append(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            showing.removeAll { $0 === window }
        }
        return window
    }

    // MARK: - The drawings

    /// One ball of the cloud: where it is at first (the angle from the middle and how far out, as
    /// a part of half the side), how large it is, and the last drawing it is still in.
    private struct Ball {
        let angle: CGFloat, distance: CGFloat, radius: CGFloat, last: Int
    }

    /// (Fixed, so that the puff looks the same each time. The balls in the middle go first.)
    private static let balls: [Ball] = [
        Ball(angle: 0.00, distance: 0.00, radius: 0.36, last: 1),
        Ball(angle: 0.35, distance: 0.26, radius: 0.30, last: 4),
        Ball(angle: 1.20, distance: 0.24, radius: 0.27, last: 2),
        Ball(angle: 1.95, distance: 0.30, radius: 0.31, last: 4),
        Ball(angle: 2.85, distance: 0.25, radius: 0.26, last: 3),
        Ball(angle: 3.60, distance: 0.29, radius: 0.30, last: 4),
        Ball(angle: 4.40, distance: 0.23, radius: 0.25, last: 2),
        Ball(angle: 5.10, distance: 0.30, radius: 0.29, last: 3),
        Ball(angle: 5.85, distance: 0.22, radius: 0.24, last: 4),
    ]

    /// The drawing with the given number (from 0), in a square of the given side in pixels. In the
    /// first the balls are together as one cloud. From one drawing to the next they move out from
    /// the middle, get smaller and paler, and some are gone, until a few scraps are left.
    static func image(ofFrame frame: Int, side: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let half = CGFloat(side) / 2
        let step = CGFloat(frame) / CGFloat(max(frameCount - 1, 1))      // from 0 at the first drawing to 1 at the last
        for ball in balls where frame <= ball.last {
            let distance = (ball.distance + 0.40 * step) * half
            let radius = ball.radius * (1 - 0.55 * step) * half
            let centre = CGPoint(x: half + cos(ball.angle) * distance, y: half + sin(ball.angle) * distance)
            draw(ballAt: centre, radius: radius, alpha: 1 - 0.55 * step, in: context)
        }
        return context.makeImage()
    }

    /// A ball of cloud: nearly white in the middle, grey towards its edge (so that it shows on
    /// white paper as well as on a dark window), and soft at the edge itself.
    private static func draw(ballAt centre: CGPoint, radius: CGFloat, alpha: CGFloat, in context: CGContext) {
        let colours = [NSColor(white: 0.99, alpha: alpha), NSColor(white: 0.93, alpha: alpha), NSColor(white: 0.70, alpha: alpha * 0.9), NSColor(white: 0.62, alpha: 0)]
        let places: [CGFloat] = [0, 0.55, 0.86, 1]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours.map { $0.cgColor } as CFArray, locations: places) else { return }
        // (the light comes from above and to the left: the middle of the shading is a little that way)
        let light = CGPoint(x: centre.x - radius * 0.18, y: centre.y + radius * 0.18)
        context.saveGState()
        context.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        context.clip()
        context.drawRadialGradient(gradient, startCenter: light, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
        context.restoreGState()
    }
}
