//
//  TreePrint.swift
//  macgui
//
//  Printing one tree: a window that shows the tree on a page as it will be
//  printed, with what can be chosen of its look beside it (how the tree is
//  laid out, its lines, the names of its taxa, the labels of its nodes, the
//  page). It is opened by the Print button of the window that shows one tree.
//
//  What is chosen is kept for the application, not for a document: the next
//  tree that is printed is drawn the same way.
//

import Cocoa

// MARK: - The look of a printed tree

struct TreePrintStyle: Codable, Equatable {

    enum Layout: String, Codable, CaseIterable {
        /// Branches with right angles, the tips in a column (or a row).
        case rectangular
        /// Straight lines from each node to its descendants.
        case slanted
        /// The root in the middle, the tips around it.
        case circular
        /// Splayed out without a root: each group of taxa has a share of the circle as large as its share of the taxa.
        case unrooted

        var title: String {
            switch self {
            case .rectangular: return "Rectangular"
            case .slanted: return "Slanted"
            case .circular: return "Circular"
            case .unrooted: return "Unrooted"
            }
        }

        /// Whether the tips are in a column or a row, with the root at one side.
        var isInRows: Bool { return self == .rectangular || self == .slanted }
    }

    /// Where the root is, for the layouts that have it at a side.
    enum RootSide: String, Codable, CaseIterable {
        /// The tips in a column at the right.
        case left
        /// The tips in a row at the top: as the trees are drawn in the rest of the program (and as trees grow).
        case bottom
        /// The tips in a row at the bottom.
        case top

        var title: String {
            switch self {
            case .left: return "Root at the left"
            case .bottom: return "Root at the bottom"
            case .top: return "Root at the top"
            }
        }
    }

    var layout: Layout = .rectangular
    var root: RootSide = .left

    /// Branches as long as their lengths say, if the tree has lengths.
    var proportional = true
    var showsScaleBar = true
    /// Whether a tree that has the ages of its nodes is drawn with a bar at each node for the
    /// interval of its age, and with a scale of time in place of the scale bar.
    var showsNodeAges = true
    var lineWidth: Double = 1
    /// The color of the branches: red, green, blue, alpha.
    var lineColor: [Double] = [0, 0, 0, 1]

    var fontName = "Helvetica"
    var fontSize: Double = 11
    var italic = false
    var underscoresAsSpaces = true
    /// The names in a column at the far side, with dotted lines to their tips (where the tips are in a column or a row).
    var alignsNames = false
    /// The names written along their branches (where the tips are around the tree).
    var rotatesNames = true

    var showsNodeLabels = true
    var nodeLabelSize: Double = 8
    /// A label that is a number below this is not shown (the support of a group, say).
    var supportThreshold: Double = 0

    var landscape = false
    /// The margin of the page, in points.
    var margin: Double = 36
    var showsTitle = false

    static let defaultsKey = "treePrintStyle"

    init() {}

    /// A style that was kept is read with whatever it has: what it lacks (a setting that came
    /// later) is as it is to begin with, so that what was chosen is not lost when one is added.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fresh = TreePrintStyle()
        layout = (try? values.decodeIfPresent(Layout.self, forKey: .layout)) ?? fresh.layout
        root = (try? values.decodeIfPresent(RootSide.self, forKey: .root)) ?? fresh.root
        // (kept before the root could be at the bottom)
        if !values.contains(.root), let old = try? decoder.container(keyedBy: OldKeys.self), (try? old.decodeIfPresent(Bool.self, forKey: .rootAtTop)) == true { root = .top }
        proportional = (try? values.decodeIfPresent(Bool.self, forKey: .proportional)) ?? fresh.proportional
        showsScaleBar = (try? values.decodeIfPresent(Bool.self, forKey: .showsScaleBar)) ?? fresh.showsScaleBar
        showsNodeAges = (try? values.decodeIfPresent(Bool.self, forKey: .showsNodeAges)) ?? fresh.showsNodeAges
        lineWidth = (try? values.decodeIfPresent(Double.self, forKey: .lineWidth)) ?? fresh.lineWidth
        lineColor = (try? values.decodeIfPresent([Double].self, forKey: .lineColor)) ?? fresh.lineColor
        fontName = (try? values.decodeIfPresent(String.self, forKey: .fontName)) ?? fresh.fontName
        fontSize = (try? values.decodeIfPresent(Double.self, forKey: .fontSize)) ?? fresh.fontSize
        italic = (try? values.decodeIfPresent(Bool.self, forKey: .italic)) ?? fresh.italic
        underscoresAsSpaces = (try? values.decodeIfPresent(Bool.self, forKey: .underscoresAsSpaces)) ?? fresh.underscoresAsSpaces
        alignsNames = (try? values.decodeIfPresent(Bool.self, forKey: .alignsNames)) ?? fresh.alignsNames
        rotatesNames = (try? values.decodeIfPresent(Bool.self, forKey: .rotatesNames)) ?? fresh.rotatesNames
        showsNodeLabels = (try? values.decodeIfPresent(Bool.self, forKey: .showsNodeLabels)) ?? fresh.showsNodeLabels
        nodeLabelSize = (try? values.decodeIfPresent(Double.self, forKey: .nodeLabelSize)) ?? fresh.nodeLabelSize
        supportThreshold = (try? values.decodeIfPresent(Double.self, forKey: .supportThreshold)) ?? fresh.supportThreshold
        landscape = (try? values.decodeIfPresent(Bool.self, forKey: .landscape)) ?? fresh.landscape
        margin = (try? values.decodeIfPresent(Double.self, forKey: .margin)) ?? fresh.margin
        showsTitle = (try? values.decodeIfPresent(Bool.self, forKey: .showsTitle)) ?? fresh.showsTitle
    }

    private enum OldKeys: String, CodingKey {
        case rootAtTop
    }

    /// The look that was last chosen, or the one a tree has to begin with.
    static func load(from defaults: UserDefaults = .standard) -> TreePrintStyle {
        guard let data = defaults.data(forKey: defaultsKey), let style = try? JSONDecoder().decode(TreePrintStyle.self, from: data) else { return TreePrintStyle() }
        return style.corrected
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: TreePrintStyle.defaultsKey) }
    }

    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    /// The style with every number within what can be drawn.
    var corrected: TreePrintStyle {
        var style = self
        style.lineWidth = min(max(lineWidth, 0.1), 12)
        style.fontSize = min(max(fontSize, 3), 96)
        style.nodeLabelSize = min(max(nodeLabelSize, 3), 96)
        style.margin = min(max(margin, 0), 200)
        if style.lineColor.count != 4 { style.lineColor = [0, 0, 0, 1] }
        return style
    }

    var font: NSFont {
        let base = NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }

    var color: NSColor {
        let c = lineColor.count == 4 ? lineColor : [0, 0, 0, 1]
        return NSColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: CGFloat(c[3]))
    }

    mutating func setColor(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        lineColor = [Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent), Double(rgb.alphaComponent)]
    }
}

// MARK: - Where the nodes of a tree go

enum TreePrintGeometry {

    /// The nodes of a tree, each before its descendants.
    static func nodes(of tree: Tree) -> [Node] {
        var result: [Node] = []
        var stack: [Node] = [tree.root]
        while let node = stack.popLast() {
            result.append(node)
            stack.append(contentsOf: node.descendants.reversed())
        }
        return result
    }

    /// How far each node is from the root: along the branches, by their lengths; or, without
    /// lengths, by steps, with every tip as far as the farthest. And how far the farthest is.
    static func depths(of tree: Tree, proportional: Bool) -> (depth: [ObjectIdentifier: CGFloat], greatest: CGFloat) {
        let nodes = self.nodes(of: tree)
        var depth: [ObjectIdentifier: CGFloat] = [:]
        if proportional {
            var greatest: CGFloat = 0
            for node in nodes {
                let above = node.ancestor.flatMap { depth[ObjectIdentifier($0)] } ?? 0
                let own = node.ancestor == nil ? 0 : above + CGFloat(max(node.branchLength, 0))
                depth[ObjectIdentifier(node)] = own
                greatest = max(greatest, own)
            }
            if greatest > 0 { return (depth, greatest) }
        }
        // the steps from a node down to its farthest tip
        var height: [ObjectIdentifier: CGFloat] = [:]
        for node in nodes.reversed() {
            height[ObjectIdentifier(node)] = node.isLeaf ? 0 : (node.descendants.map { height[ObjectIdentifier($0)] ?? 0 }.max() ?? 0) + 1
        }
        let whole = max(height[ObjectIdentifier(tree.root)] ?? 1, 1)
        for node in nodes { depth[ObjectIdentifier(node)] = whole - (height[ObjectIdentifier(node)] ?? 0) }
        return (depth, whole)
    }

    /// The place of each node across the tree: the tips are numbered from 0 as they are met;
    /// a node within is half way between the first and the last of its descendants.
    static func tipPlaces(of tree: Tree) -> (place: [ObjectIdentifier: CGFloat], tips: [Node]) {
        let nodes = self.nodes(of: tree)
        var place: [ObjectIdentifier: CGFloat] = [:]
        var tips: [Node] = []
        for node in nodes where node.isLeaf {
            place[ObjectIdentifier(node)] = CGFloat(tips.count)
            tips.append(node)
        }
        for node in nodes.reversed() where !node.isLeaf {
            let below = node.descendants.compactMap { place[ObjectIdentifier($0)] }
            place[ObjectIdentifier(node)] = ((below.min() ?? 0) + (below.max() ?? 0)) / 2
        }
        return (place, tips)
    }

    /// The tree splayed out without a root (the equal-angle way): each node has a share of the
    /// circle as large as its share of the tips, and its branch points down the middle of that
    /// share. Gives where each node is (the root at the origin, in the measure of the branch
    /// lengths) and which way its branch points.
    static func unrooted(_ tree: Tree, proportional: Bool) -> [ObjectIdentifier: (point: CGPoint, angle: CGFloat)] {
        let nodes = self.nodes(of: tree)
        var tips: [ObjectIdentifier: CGFloat] = [:]
        for node in nodes.reversed() {
            tips[ObjectIdentifier(node)] = node.isLeaf ? 1 : node.descendants.map { tips[ObjectIdentifier($0)] ?? 0 }.reduce(0, +)
        }
        let lengths = proportional && nodes.contains { $0.ancestor != nil && $0.branchLength > 0 }
        var placed: [ObjectIdentifier: (point: CGPoint, angle: CGFloat)] = [ObjectIdentifier(tree.root): (.zero, 0)]
        // the share of the circle each node has: where it starts, and how wide it is
        var share: [ObjectIdentifier: (start: CGFloat, width: CGFloat)] = [ObjectIdentifier(tree.root): (0, 2 * .pi)]
        for node in nodes where !node.isLeaf {
            guard let own = share[ObjectIdentifier(node)], let at = placed[ObjectIdentifier(node)] else { continue }
            let all = max(tips[ObjectIdentifier(node)] ?? 1, 1)
            var start = own.start
            for descendant in node.descendants {
                let width = own.width * (tips[ObjectIdentifier(descendant)] ?? 0) / all
                let angle = start + width / 2
                let length: CGFloat = lengths ? CGFloat(max(descendant.branchLength, 0)) : 1
                placed[ObjectIdentifier(descendant)] = (CGPoint(x: at.point.x + length * cos(angle), y: at.point.y + length * sin(angle)), angle)
                share[ObjectIdentifier(descendant)] = (start, width)
                start += width
            }
        }
        return placed
    }
}

// MARK: - The drawing

/// Draws a tree on a page. In the window it shows the page on a desk, as large as fits; for
/// the printer (and a PDF) it is the page itself.
final class TreePrintView: NSView {

    var tree: Tree { didSet { needsDisplay = true } }
    var style: TreePrintStyle { didSet { needsDisplay = true } }
    var title: String { didSet { needsDisplay = true } }
    /// The size of the paper, upright.
    var paperSize = NSPrintInfo.shared.paperSize
    /// Whether the page is shown on a desk, made to fit the view (the window), or the view is the page (the printer).
    var showsDesk = true

    init(frame: NSRect, tree: Tree, style: TreePrintStyle, title: String) {
        self.tree = tree
        self.style = style
        self.title = title
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("TreePrintView is created in code")
    }

    /// The page as it is turned.
    var pageSize: NSSize {
        let upright = NSSize(width: min(paperSize.width, paperSize.height), height: max(paperSize.width, paperSize.height))
        return style.landscape ? NSSize(width: upright.height, height: upright.width) : upright
    }

    override func draw(_ dirtyRect: NSRect) {
        guard showsDesk else {
            NSColor.white.setFill()
            bounds.fill()
            drawPage(in: bounds)
            return
        }
        NSColor(white: 0.5, alpha: 1).setFill()
        bounds.fill()
        let page = pageSize
        let room = bounds.insetBy(dx: 16, dy: 16)
        guard room.width > 10, room.height > 10, page.width > 0, page.height > 0 else { return }
        let scale = min(room.width / page.width, room.height / page.height)
        let shown = NSRect(x: bounds.midX - page.width * scale / 2, y: bounds.midY - page.height * scale / 2, width: page.width * scale, height: page.height * scale)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.set()
        NSColor.white.setFill()
        shown.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: shown).addClip()
        let transform = NSAffineTransform()
        transform.translateX(by: shown.minX, yBy: shown.minY)
        transform.scale(by: scale)
        transform.concat()
        drawPage(in: NSRect(origin: .zero, size: page))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The tree as a PDF of one page.
    func pdfData() -> Data {
        let page = TreePrintView(frame: NSRect(origin: .zero, size: pageSize), tree: tree, style: style, title: title)
        page.paperSize = paperSize
        page.showsDesk = false
        return page.dataWithPDF(inside: page.bounds)
    }

    // MARK: Names and labels

    /// The color of the bars of the ages of the nodes.
    static let ageBarColor = NSColor(calibratedRed: 0.35, green: 0.56, blue: 0.95, alpha: 0.4)
    /// The bars of the ages that were drawn last, on the page, and the ages at the ticks of the scale of time.
    private(set) var ageBars: [NSRect] = []
    private(set) var ageTicks: [Double] = []

    func name(of node: Node) -> String {
        return style.underscoresAsSpaces ? node.name.replacingOccurrences(of: "_", with: " ") : node.name
    }

    /// The label of a node within the tree, if it is to be shown.
    func label(of node: Node) -> String? {
        guard style.showsNodeLabels, !node.isLeaf, node.ancestor != nil else { return nil }
        let text = node.name.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if let value = Double(text), value < style.supportThreshold { return nil }
        return text
    }

    private var nameAttributes: [NSAttributedString.Key: Any] {
        return [.font: style.font, .foregroundColor: NSColor.black]
    }

    private var labelAttributes: [NSAttributedString.Key: Any] {
        return [.font: NSFont(name: style.fontName, size: CGFloat(style.nodeLabelSize)) ?? NSFont.systemFont(ofSize: CGFloat(style.nodeLabelSize)),
                .foregroundColor: NSColor(white: 0.25, alpha: 1)]
    }

    /// Write text from a point, in a direction; or up to the point, if it ends there.
    private func write(_ text: String, at point: CGPoint, angle: CGFloat = 0, endsAtPoint: Bool = false, attributes: [NSAttributedString.Key: Any]) {
        let size = (text as NSString).size(withAttributes: attributes)
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: point.x, yBy: point.y)
        transform.rotate(byRadians: angle)
        transform.concat()
        (text as NSString).draw(at: NSPoint(x: endsAtPoint ? -size.width : 0, y: -size.height / 2), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Write a name at a tip of a tree whose tips are around it: along its branch, turned so
    /// that it is never upside down; or level, to the side of the tip it is on.
    private func writeName(_ text: String, atTip point: CGPoint, angle: CGFloat, gap: CGFloat) {
        let outward = CGPoint(x: point.x + gap * cos(angle), y: point.y + gap * sin(angle))
        let leftward = cos(angle) < -1e-9
        if style.rotatesNames {
            write(text, at: outward, angle: leftward ? angle + .pi : angle, endsAtPoint: leftward, attributes: nameAttributes)
        } else {
            // (level: a little above or below the tip as the branch points up or down)
            let size = (text as NSString).size(withAttributes: nameAttributes)
            let lifted = CGPoint(x: outward.x, y: outward.y + sin(angle) * size.height / 2)
            write(text, at: lifted, endsAtPoint: leftward, attributes: nameAttributes)
        }
    }

    // MARK: The page

    func drawPage(in page: NSRect) {
        let style = self.style.corrected
        var content = page.insetBy(dx: CGFloat(style.margin), dy: CGFloat(style.margin))
        guard content.width > 40, content.height > 40 else { return }

        if style.showsTitle, !title.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica-Bold", size: 13) ?? NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black]
            let size = (title as NSString).size(withAttributes: attributes)
            (title as NSString).draw(at: NSPoint(x: content.midX - min(size.width, content.width) / 2, y: content.maxY - size.height), withAttributes: attributes)
            content.size.height -= size.height + 10
        }

        let tips = TreePrintGeometry.tipPlaces(of: tree)
        guard !tips.tips.isEmpty else { return }
        let proportional = style.proportional && tree.hasBranchLengths
        // The ages of the nodes: a bar at each node, along a scale of time (in the layouts with a
        // root; a tree drawn without its root has no direction for time).
        let agesRootAge = proportional && tree.hasNodeAges && style.showsNodeAges && style.layout != .unrooted
            ? Double(TreePrintGeometry.depths(of: tree, proportional: true).greatest) : 0
        let hasAges = agesRootAge > 0
        /// How much older than the root the oldest end of a bar is: room is left for it before the root.
        let olderThanRoot = hasAges ? CGFloat(max((TreePrintGeometry.nodes(of: tree).compactMap { $0.ageInterval?.upper }.max() ?? agesRootAge) - agesRootAge, 0)) : 0
        ageBars = []
        ageTicks = []
        let hasTimeScale = hasAges && style.showsScaleBar && style.layout.isInRows
        let hasScaleBar = proportional && style.showsScaleBar && !hasAges
        // the bar lies as the branches do: across the page, or up it where the tips are in a row
        let barIsUpright = style.layout.isInRows && style.root != .left
        if hasScaleBar || hasTimeScale {
            if barIsUpright {
                content.origin.x += 26
                content.size.width -= 26
            } else {
                content.origin.y += 26
                content.size.height -= 26
            }
        }
        let widestName = tips.tips.map { (name(of: $0) as NSString).size(withAttributes: nameAttributes).width }.max() ?? 0
        let lineHeight = ("Ag" as NSString).size(withAttributes: nameAttributes).height
        let gap = max(CGFloat(style.fontSize) * 0.4, 3)

        style.color.setStroke()
        let lines = NSBezierPath()
        lines.lineWidth = CGFloat(style.lineWidth)
        lines.lineCapStyle = .square
        lines.lineJoinStyle = .miter
        /// How many points a unit of branch length is drawn as, for the scale bar.
        var pointsPerUnit: CGFloat = 0

        switch style.layout {
        case .rectangular, .slanted:
            let depths = TreePrintGeometry.depths(of: tree, proportional: proportional)
            let stub: CGFloat = 8
            let count = CGFloat(tips.tips.count)
            // the room for the tree itself: what is left beside the names
            var room = content
            let upright = style.root != .left      // the tips in a row, their names written up or down the page
            if style.root == .top {
                room.origin.y += widestName + gap
                room.size.height -= widestName + gap + stub
                room = room.insetBy(dx: lineHeight / 2, dy: 0)
            } else if style.root == .bottom {
                room.origin.y += stub
                room.size.height -= widestName + gap + stub
                room = room.insetBy(dx: lineHeight / 2, dy: 0)
            } else {
                room.origin.x += stub
                room.size.width -= widestName + gap + stub
                room = room.insetBy(dx: 0, dy: lineHeight / 2)
            }
            guard room.width > 10, room.height > 10 else { return }
            let along = upright ? room.height : room.width
            let across = upright ? room.width : room.height
            /// Which way the tips are from the root, up the page (1) or down it (-1), where they are in a row.
            let rise: CGFloat = style.root == .bottom ? 1 : -1
            // (with the ages, the oldest end of a bar is where the root would otherwise be)
            let span = depths.greatest + olderThanRoot
            pointsPerUnit = along / span
            let step = count > 1 ? across / (count - 1) : 0
            func point(_ depth: CGFloat, _ place: CGFloat) -> CGPoint {
                let a = (depth + olderThanRoot) / span * along
                let b = count > 1 ? place * step : across / 2
                switch style.root {
                case .top: return CGPoint(x: room.minX + b, y: room.maxY - a)
                case .bottom: return CGPoint(x: room.minX + b, y: room.minY + a)
                case .left: return CGPoint(x: room.minX + a, y: room.maxY - b)
                }
            }
            func depth(_ node: Node) -> CGFloat { return depths.depth[ObjectIdentifier(node)] ?? 0 }
            func place(_ node: Node) -> CGFloat { return tips.place[ObjectIdentifier(node)] ?? 0 }
            let nodes = TreePrintGeometry.nodes(of: tree)
            if hasAges {
                // the bars, under the lines of the tree
                let thickness = max(min(step * 0.4, 9), CGFloat(style.lineWidth) * 3)
                for node in nodes where !node.isLeaf {
                    guard let interval = node.ageInterval else { continue }
                    let old = point(CGFloat(agesRootAge - interval.upper), place(node)), young = point(CGFloat(agesRootAge - interval.lower), place(node))
                    let bar = upright ? NSRect(x: old.x - thickness / 2, y: min(old.y, young.y), width: thickness, height: max(abs(young.y - old.y), 1))
                                      : NSRect(x: min(old.x, young.x), y: old.y - thickness / 2, width: max(abs(young.x - old.x), 1), height: thickness)
                    ageBars.append(bar)
                }
                TreePrintView.ageBarColor.setFill()
                for bar in ageBars { NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill() }
                if hasTimeScale {
                    // the scale of time, beside the tree: zero at the youngest tip, to the oldest end of a bar
                    let oldest = agesRootAge + Double(olderThanRoot)
                    let tick = TreeSetView.ageStep(forSpan: oldest)
                    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: style.fontName, size: 8) ?? NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.black]
                    let axis = NSBezierPath()
                    axis.lineWidth = max(CGFloat(style.lineWidth) * 0.75, 0.5)
                    func along(_ age: Double) -> CGPoint { return point(CGFloat(agesRootAge - age), 0) }
                    let first = along(0), last = along(oldest)
                    let line: CGFloat = upright ? content.minX - 6 : content.minY - 6
                    axis.move(to: upright ? CGPoint(x: line, y: first.y) : CGPoint(x: first.x, y: line))
                    axis.line(to: upright ? CGPoint(x: line, y: last.y) : CGPoint(x: last.x, y: line))
                    var age = 0.0
                    while tick > 0, age <= oldest * (1 + 1e-9) {
                        let at = along(age)
                        let text = String(format: "%g", (age / tick).rounded() * tick)
                        let size = (text as NSString).size(withAttributes: attributes)
                        if upright {
                            axis.move(to: CGPoint(x: line - 3, y: at.y))
                            axis.line(to: CGPoint(x: line, y: at.y))
                            (text as NSString).draw(at: CGPoint(x: line - 5 - size.width, y: at.y - size.height / 2), withAttributes: attributes)
                        } else {
                            axis.move(to: CGPoint(x: at.x, y: line - 3))
                            axis.line(to: CGPoint(x: at.x, y: line))
                            (text as NSString).draw(at: CGPoint(x: at.x - size.width / 2, y: line - 5 - size.height), withAttributes: attributes)
                        }
                        ageTicks.append(age)
                        age += tick
                    }
                    NSColor.black.setStroke()
                    axis.stroke()
                    style.color.setStroke()
                }
            }
            for node in nodes {
                if let ancestor = node.ancestor {
                    if style.layout == .rectangular {
                        lines.move(to: point(depth(ancestor), place(node)))
                    } else {
                        lines.move(to: point(depth(ancestor), place(ancestor)))
                    }
                    lines.line(to: point(depth(node), place(node)))
                } else {
                    // a short line into the root
                    let at = point(0, place(node))
                    lines.move(to: upright ? CGPoint(x: at.x, y: at.y - rise * stub) : CGPoint(x: at.x - stub, y: at.y))
                    lines.line(to: at)
                }
                if style.layout == .rectangular, !node.isLeaf {
                    let below = node.descendants.map { place($0) }
                    lines.move(to: point(depth(node), below.min() ?? 0))
                    lines.line(to: point(depth(node), below.max() ?? 0))
                }
            }
            lines.stroke()

            // the names, and the dotted lines to those that are put in a column
            let leaders = NSBezierPath()
            leaders.lineWidth = max(CGFloat(style.lineWidth) * 0.5, 0.25)
            leaders.setLineDash([1, 3], count: 2, phase: 0)
            for tip in tips.tips {
                let at = point(depth(tip), place(tip))
                let far = point(depths.greatest, place(tip))
                let from = style.alignsNames ? far : at
                if style.alignsNames, abs(far.x - at.x) + abs(far.y - at.y) > 6 {
                    leaders.move(to: upright ? CGPoint(x: at.x, y: at.y + rise * 3) : CGPoint(x: at.x + 3, y: at.y))
                    leaders.line(to: upright ? CGPoint(x: far.x, y: far.y + rise * (gap - 2)) : CGPoint(x: far.x + gap - 2, y: far.y))
                }
                if upright {
                    // (away from the tree: up the page from tips at the top, down it from tips at the bottom)
                    write(name(of: tip), at: CGPoint(x: from.x, y: from.y + rise * gap), angle: rise * .pi / 2, attributes: nameAttributes)
                } else {
                    write(name(of: tip), at: CGPoint(x: from.x + gap, y: from.y), attributes: nameAttributes)
                }
            }
            NSColor(white: 0.45, alpha: 1).setStroke()
            leaders.stroke()

            for node in nodes {
                guard let text = label(of: node) else { continue }
                let at = point(depth(node), place(node))
                let size = (text as NSString).size(withAttributes: labelAttributes)
                if style.layout == .rectangular && style.root == .left {
                    // over the branch, up against the node
                    write(text, at: CGPoint(x: at.x - 2, y: at.y + size.height / 2 + 1), endsAtPoint: true, attributes: labelAttributes)
                } else {
                    write(text, at: CGPoint(x: at.x + 3, y: at.y + size.height / 2 + 1), attributes: labelAttributes)
                }
            }

        case .circular:
            let depths = TreePrintGeometry.depths(of: tree, proportional: proportional)
            let count = CGFloat(tips.tips.count)
            let center = CGPoint(x: content.midX, y: content.midY)
            let radius = max(min(content.width, content.height) / 2 - widestName - gap, min(content.width, content.height) / 6)
            // (with the ages, the oldest end of a bar is at the middle, and the root a little out from it)
            let span = depths.greatest + olderThanRoot
            pointsPerUnit = radius / span
            func angle(_ node: Node) -> CGFloat { return 2 * .pi * (tips.place[ObjectIdentifier(node)] ?? 0) / max(count, 1) }
            func reach(_ node: Node) -> CGFloat { return ((depths.depth[ObjectIdentifier(node)] ?? 0) + olderThanRoot) / span * radius }
            func point(_ reach: CGFloat, _ angle: CGFloat) -> CGPoint { return CGPoint(x: center.x + reach * cos(angle), y: center.y + reach * sin(angle)) }
            let nodes = TreePrintGeometry.nodes(of: tree)
            if hasAges {
                // the bars lie along the radius of their nodes
                let bars = NSBezierPath()
                bars.lineWidth = max(min(2 * .pi * radius / max(count, 1) * 0.3, 8), CGFloat(style.lineWidth) * 3)
                bars.lineCapStyle = .butt
                for node in nodes where !node.isLeaf {
                    guard let interval = node.ageInterval else { continue }
                    let old = point((CGFloat(agesRootAge - interval.upper) + olderThanRoot) / span * radius, angle(node))
                    let young = point((CGFloat(agesRootAge - interval.lower) + olderThanRoot) / span * radius, angle(node))
                    bars.move(to: old)
                    bars.line(to: young)
                    ageBars.append(NSRect(x: min(old.x, young.x), y: min(old.y, young.y), width: abs(young.x - old.x), height: abs(young.y - old.y)))
                }
                TreePrintView.ageBarColor.setStroke()
                bars.stroke()
                style.color.setStroke()
            }
            for node in nodes {
                if let ancestor = node.ancestor {
                    lines.move(to: point(reach(ancestor), angle(node)))
                    lines.line(to: point(reach(node), angle(node)))
                }
                if !node.isLeaf, reach(node) > 0.01 {
                    let below = node.descendants.map { angle($0) }
                    if let first = below.min(), let last = below.max(), last > first {
                        lines.move(to: point(reach(node), first))
                        lines.appendArc(withCenter: center, radius: reach(node), startAngle: first * 180 / .pi, endAngle: last * 180 / .pi)
                    }
                }
            }
            lines.lineCapStyle = .round
            lines.stroke()
            for tip in tips.tips {
                writeName(name(of: tip), atTip: point(reach(tip), angle(tip)), angle: angle(tip), gap: gap)
            }
            for node in nodes {
                guard let text = label(of: node) else { continue }
                let at = point(reach(node), angle(node))
                write(text, at: CGPoint(x: at.x + 3, y: at.y + 4), attributes: labelAttributes)
            }

        case .unrooted:
            let placed = TreePrintGeometry.unrooted(tree, proportional: proportional)
            let points = placed.values.map { $0.point }
            let minX = points.map { $0.x }.min() ?? 0, maxX = points.map { $0.x }.max() ?? 0
            let minY = points.map { $0.y }.min() ?? 0, maxY = points.map { $0.y }.max() ?? 0
            // (room for a name beyond the tips, all around)
            let border = widestName + gap
            let roomWidth = max(content.width - 2 * border, content.width / 3), roomHeight = max(content.height - 2 * border, content.height / 3)
            let scale = min(maxX > minX ? roomWidth / (maxX - minX) : .greatestFiniteMagnitude, maxY > minY ? roomHeight / (maxY - minY) : .greatestFiniteMagnitude)
            guard scale.isFinite, scale > 0 else { return }
            pointsPerUnit = scale
            func point(_ node: Node) -> CGPoint {
                let at = placed[ObjectIdentifier(node)]?.point ?? .zero
                return CGPoint(x: content.midX + (at.x - (minX + maxX) / 2) * scale, y: content.midY + (at.y - (minY + maxY) / 2) * scale)
            }
            let nodes = TreePrintGeometry.nodes(of: tree)
            for node in nodes {
                guard let ancestor = node.ancestor else { continue }
                lines.move(to: point(ancestor))
                lines.line(to: point(node))
            }
            lines.lineCapStyle = .round
            lines.lineJoinStyle = .round
            lines.stroke()
            for tip in tips.tips {
                writeName(name(of: tip), atTip: point(tip), angle: placed[ObjectIdentifier(tip)]?.angle ?? 0, gap: gap)
            }
            for node in nodes {
                guard let text = label(of: node) else { continue }
                let at = point(node)
                write(text, at: CGPoint(x: at.x + 3, y: at.y + 4), attributes: labelAttributes)
            }
        }

        if hasScaleBar, pointsPerUnit > 0, pointsPerUnit.isFinite {
            // a round length, about a fifth of what the page has room for
            let room = barIsUpright ? content.height : content.width
            let length = TreeViewOptions.scaleLength(forHeight: Double(room / pointsPerUnit))
            let drawn = CGFloat(length) * pointsPerUnit
            if length > 0, drawn > 2, drawn <= room {
                let bar = NSBezierPath()
                bar.lineWidth = max(CGFloat(style.lineWidth), 0.75)
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: style.fontName, size: 8) ?? NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.black]
                if barIsUpright {
                    // at the left of the tree, from the foot of the page up
                    let x = content.minX - 14
                    bar.move(to: CGPoint(x: x, y: content.minY))
                    bar.line(to: CGPoint(x: x, y: content.minY + drawn))
                    for y in [content.minY, content.minY + drawn] {
                        bar.move(to: CGPoint(x: x - 3, y: y))
                        bar.line(to: CGPoint(x: x + 3, y: y))
                    }
                    NSColor.black.setStroke()
                    bar.stroke()
                    write(String(format: "%g", length), at: CGPoint(x: x, y: content.minY + drawn + 5), angle: .pi / 2, attributes: attributes)
                } else {
                    let y = content.minY - 12
                    bar.move(to: CGPoint(x: content.minX, y: y))
                    bar.line(to: CGPoint(x: content.minX + drawn, y: y))
                    for x in [content.minX, content.minX + drawn] {
                        bar.move(to: CGPoint(x: x, y: y - 3))
                        bar.line(to: CGPoint(x: x, y: y + 3))
                    }
                    NSColor.black.setStroke()
                    bar.stroke()
                    write(String(format: "%g", length), at: CGPoint(x: content.minX + drawn + 5, y: y), attributes: attributes)
                }
            }
        }
    }
}

// MARK: - The window

final class TreePrintWindowController: NSWindowController, NSWindowDelegate, NSFontChanging, NSTextFieldDelegate {

    /// The windows that are open: each is kept until it is closed.
    private static var open: [TreePrintWindowController] = []

    /// Open a window to print a tree from.
    @discardableResult
    static func show(tree: Tree, title: String) -> TreePrintWindowController {
        let controller = TreePrintWindowController(tree: tree, title: title)
        open.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    let preview: TreePrintView
    var defaults: UserDefaults = .standard
    private(set) var style: TreePrintStyle

    let layoutPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let rootPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Shown while the root is at the top. (It is not printed.)
    let rootRemark = NSTextField(wrappingLabelWithString: TreePrintWindowController.rootAtTopRemark)
    static let rootAtTopRemark = "Rooted as a computer scientist would have it. Next time you pass a tree, have a look at which way its branches point."
    let proportionalBox = NSButton(checkboxWithTitle: "Proportional to their lengths", target: nil, action: nil)
    let scaleBarBox = NSButton(checkboxWithTitle: "Scale bar", target: nil, action: nil)
    let nodeAgesBox = NSButton(checkboxWithTitle: "Bars for the ages of the nodes", target: nil, action: nil)
    let widthSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 6, target: nil, action: nil)
    let widthLabel = NSTextField(labelWithString: "")
    let colorWell = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 24))
    let fontButton = NSButton(title: "Font…", target: nil, action: nil)
    let sizeField = NSTextField(string: "")
    let sizeStepper = NSStepper()
    let italicBox = NSButton(checkboxWithTitle: "Italic", target: nil, action: nil)
    let underscoresBox = NSButton(checkboxWithTitle: "Underscores as spaces", target: nil, action: nil)
    let alignBox = NSButton(checkboxWithTitle: "In a column, with dotted lines to the tips", target: nil, action: nil)
    let rotateBox = NSButton(checkboxWithTitle: "Written along their branches", target: nil, action: nil)
    let nodeLabelsBox = NSButton(checkboxWithTitle: "Show the labels of the nodes", target: nil, action: nil)
    let nodeSizeField = NSTextField(string: "")
    let thresholdField = NSTextField(string: "")
    let pagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let marginField = NSTextField(string: "")
    let titleBox = NSButton(checkboxWithTitle: "Title:", target: nil, action: nil)
    let titleField = NSTextField(string: "")

    init(tree: Tree, title: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        style = TreePrintStyle.load(from: defaults)
        preview = TreePrintView(frame: NSRect(x: 0, y: 0, width: 560, height: 680), tree: tree, style: style, title: title)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Print Tree"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 520)
        super.init(window: window)
        window.delegate = self
        buildContent(title: title)
        showStyle()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("TreePrintWindowController is created in code")
    }

    // MARK: Layout of the window

    private func buildContent(title: String) {
        guard let window = window else { return }
        layoutPopUp.addItems(withTitles: TreePrintStyle.Layout.allCases.map { $0.title })
        rootPopUp.addItems(withTitles: TreePrintStyle.RootSide.allCases.map { $0.title })
        pagePopUp.addItems(withTitles: ["Upright", "Sideways"])
        widthSlider.isContinuous = true
        widthSlider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        colorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        sizeStepper.minValue = 3
        sizeStepper.maxValue = 96
        sizeStepper.increment = 1
        sizeStepper.valueWraps = false
        titleField.stringValue = title
        titleField.placeholderString = "A title for the page"
        titleField.lineBreakMode = .byTruncatingTail
        for field in [sizeField, nodeSizeField, thresholdField, marginField] {
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        }
        for control in [layoutPopUp, rootPopUp, proportionalBox, scaleBarBox, nodeAgesBox, widthSlider, colorWell, sizeField, sizeStepper, italicBox, underscoresBox, alignBox,
                        rotateBox, nodeLabelsBox, nodeSizeField, thresholdField, pagePopUp, marginField, titleBox, titleField] as [NSControl] {
            control.target = self
            control.action = #selector(controlChanged(_:))
        }
        for field in [sizeField, nodeSizeField, thresholdField, marginField, titleField] { field.delegate = self }
        fontButton.target = self
        fontButton.action = #selector(chooseFont(_:))
        fontButton.bezelStyle = .rounded
        proportionalBox.toolTip = "Draw each branch proportional to its length. Without it, the tips are in a line (and the branches of a tree without a root are all as long)."
        thresholdField.toolTip = "A label that is a number below this is not shown: the support of a group, say."
        alignBox.toolTip = "For the layouts with the tips in a column or a row."
        rotateBox.toolTip = "For the layouts with the tips around the tree. Without it, the names are written level."

        func head(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
            return label
        }
        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 6
            return stack
        }
        func label(_ text: String) -> NSTextField { return NSTextField(labelWithString: text) }

        let reset = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetToDefaults(_:)))
        reset.bezelStyle = .rounded
        let settings = NSStackView(views: [
            head("Layout"),
            row([layoutPopUp, rootPopUp]),
            rootRemark,
            head("Branches"),
            proportionalBox,
            scaleBarBox,
            nodeAgesBox,
            row([label("Line width:"), widthSlider, widthLabel]),
            row([label("Color:"), colorWell]),
            head("Names of the taxa"),
            row([fontButton, label("Size:"), sizeField, sizeStepper]),
            row([italicBox, underscoresBox]),
            alignBox,
            rotateBox,
            head("Labels of the nodes"),
            nodeLabelsBox,
            row([label("Size:"), nodeSizeField, label("Hide numbers below:"), thresholdField]),
            head("Page"),
            row([pagePopUp, label("Margin:"), marginField, label("points")]),
            row([titleBox, titleField]),
            reset,
        ])
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = 7
        for view in settings.views where (view as? NSTextField)?.font == NSFont.boldSystemFont(ofSize: NSFont.systemFontSize) {
            if let index = settings.views.firstIndex(of: view), index > 0 { settings.setCustomSpacing(16, after: settings.views[index - 1]) }
        }
        settings.setCustomSpacing(16, after: settings.views[settings.views.count - 2])
        settings.translatesAutoresizingMaskIntoConstraints = false
        titleField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        rootRemark.font = NSFontManager.shared.convert(NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), toHaveTrait: .italicFontMask)
        rootRemark.widthAnchor.constraint(equalToConstant: 330).isActive = true
        rootRemark.isHidden = true

        let printButton = NSButton(title: "Print…", target: self, action: #selector(printTree(_:)))
        printButton.image = NSImage(systemSymbolName: "printer", accessibilityDescription: "Print")
        printButton.imagePosition = .imageLeading
        printButton.keyEquivalent = "\r"
        let pdfButton = NSButton(title: "Save as PDF…", target: self, action: #selector(savePDF(_:)))
        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeWindow(_:)))
        closeButton.keyEquivalent = "\u{1b}"
        for button in [printButton, pdfButton, closeButton] { button.bezelStyle = .rounded }
        let buttons = NSStackView(views: [closeButton, NSView(), pdfButton, printButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        preview.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(preview)
        content.addSubview(settings)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            preview.topAnchor.constraint(equalTo: content.topAnchor),
            preview.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            preview.widthAnchor.constraint(greaterThanOrEqualToConstant: 360),
            settings.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 16),
            settings.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            settings.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            settings.widthAnchor.constraint(equalToConstant: 330),
            buttons.leadingAnchor.constraint(equalTo: settings.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: settings.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            buttons.topAnchor.constraint(greaterThanOrEqualTo: settings.bottomAnchor, constant: 12),
        ])
        window.contentView = content
    }

    // MARK: The style and the controls

    /// Show the style in the controls and in the picture.
    func showStyle() {
        let style = self.style.corrected
        layoutPopUp.selectItem(at: TreePrintStyle.Layout.allCases.firstIndex(of: style.layout) ?? 0)
        rootPopUp.selectItem(at: TreePrintStyle.RootSide.allCases.firstIndex(of: style.root) ?? 0)
        // (a word for those who put the root at the top)
        rootRemark.isHidden = !(style.layout.isInRows && style.root == .top)
        proportionalBox.state = style.proportional ? .on : .off
        scaleBarBox.state = style.showsScaleBar ? .on : .off
        widthSlider.doubleValue = style.lineWidth
        widthLabel.stringValue = String(format: "%.2g pt", style.lineWidth)
        colorWell.color = style.color
        let font = style.font
        fontButton.title = "\(font.displayName ?? style.fontName)…"
        sizeField.stringValue = String(format: "%g", style.fontSize)
        sizeStepper.doubleValue = style.fontSize
        italicBox.state = style.italic ? .on : .off
        underscoresBox.state = style.underscoresAsSpaces ? .on : .off
        alignBox.state = style.alignsNames ? .on : .off
        rotateBox.state = style.rotatesNames ? .on : .off
        nodeLabelsBox.state = style.showsNodeLabels ? .on : .off
        nodeSizeField.stringValue = String(format: "%g", style.nodeLabelSize)
        thresholdField.stringValue = String(format: "%g", style.supportThreshold)
        pagePopUp.selectItem(at: style.landscape ? 1 : 0)
        marginField.stringValue = String(format: "%g", style.margin)
        titleBox.state = style.showsTitle ? .on : .off
        // what does not apply to this layout, or to this tree, cannot be chosen
        let hasLengths = preview.tree.hasBranchLengths
        rootPopUp.isEnabled = style.layout.isInRows
        alignBox.isEnabled = style.layout.isInRows
        rotateBox.isEnabled = !style.layout.isInRows
        proportionalBox.isEnabled = hasLengths
        scaleBarBox.isEnabled = hasLengths && style.proportional
        // (only for a tree that has the ages of its nodes; the scale bar is then a scale of time)
        nodeAgesBox.isHidden = !preview.tree.hasNodeAges
        nodeAgesBox.state = style.showsNodeAges ? .on : .off
        nodeAgesBox.isEnabled = hasLengths && style.proportional && style.layout != .unrooted
        let scaleIsOfTime = preview.tree.hasNodeAges && style.showsNodeAges && style.layout != .unrooted
        scaleBarBox.title = scaleIsOfTime ? "Scale of time" : "Scale bar"
        if scaleIsOfTime { scaleBarBox.isEnabled = hasLengths && style.proportional && style.layout.isInRows }
        nodeSizeField.isEnabled = style.showsNodeLabels
        thresholdField.isEnabled = style.showsNodeLabels
        titleField.isEnabled = style.showsTitle
        preview.style = style
        preview.title = titleField.stringValue
    }

    /// Take the style from the controls, keep it, and draw the tree anew.
    @objc func controlChanged(_ sender: Any?) {
        var style = self.style
        style.layout = TreePrintStyle.Layout.allCases[max(layoutPopUp.indexOfSelectedItem, 0)]
        style.root = TreePrintStyle.RootSide.allCases[max(rootPopUp.indexOfSelectedItem, 0)]
        style.proportional = proportionalBox.state == .on
        style.showsScaleBar = scaleBarBox.state == .on
        if !nodeAgesBox.isHidden { style.showsNodeAges = nodeAgesBox.state == .on }
        style.lineWidth = (widthSlider.doubleValue * 4).rounded() / 4
        style.setColor(colorWell.color)
        style.fontSize = (sender as AnyObject?) === sizeStepper ? sizeStepper.doubleValue : (sizeField.doubleValue > 0 ? sizeField.doubleValue : style.fontSize)
        style.italic = italicBox.state == .on
        style.underscoresAsSpaces = underscoresBox.state == .on
        style.alignsNames = alignBox.state == .on
        style.rotatesNames = rotateBox.state == .on
        style.showsNodeLabels = nodeLabelsBox.state == .on
        if nodeSizeField.doubleValue > 0 { style.nodeLabelSize = nodeSizeField.doubleValue }
        // (what is not a number leaves these as they were)
        style.supportThreshold = thresholdField.typedNumber ?? style.supportThreshold
        style.landscape = pagePopUp.indexOfSelectedItem == 1
        style.margin = marginField.typedNumber ?? style.margin
        style.showsTitle = titleBox.state == .on
        setStyle(style)
    }

    /// Give the tree a look: it is kept for the next tree, shown in the controls, and drawn.
    func setStyle(_ new: TreePrintStyle) {
        style = new.corrected
        style.save(to: defaults)
        showStyle()
    }

    func controlTextDidChange(_ notification: Notification) {
        // the title is drawn as it is typed; the numbers are taken when they are entered
        if (notification.object as AnyObject?) === titleField { preview.title = titleField.stringValue }
    }

    @objc func resetToDefaults(_ sender: Any?) {
        TreePrintStyle.reset(in: defaults)
        style = TreePrintStyle()
        showStyle()
    }

    // MARK: The font

    @objc func chooseFont(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        let manager = NSFontManager.shared
        manager.target = self
        manager.setSelectedFont(style.font, isMultiple: false)
        manager.orderFrontFontPanel(self)
    }

    func changeFont(_ sender: NSFontManager?) {
        guard let manager = sender else { return }
        let chosen = manager.convert(style.font)
        var style = self.style
        // (the family and the size from the panel; whether it is italic is its own tick box)
        style.italic = manager.traits(of: chosen).contains(.italicFontMask)
        let upright = style.italic ? manager.convert(chosen, toNotHaveTrait: .italicFontMask) : chosen
        style.fontName = upright.fontName
        style.fontSize = Double(chosen.pointSize)
        setStyle(style)
    }

    // MARK: Printing

    /// What prints the tree: the page, as it is shown.
    func printOperation() -> NSPrintOperation {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = style.landscape ? .landscape : .portrait
        // (the margin is that of the drawing)
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let page = TreePrintView(frame: NSRect(origin: .zero, size: preview.pageSize), tree: preview.tree, style: style, title: preview.title)
        page.paperSize = preview.paperSize
        page.showsDesk = false
        let operation = NSPrintOperation(view: page, printInfo: info)
        operation.jobTitle = preview.title.isEmpty ? "Tree" : preview.title
        return operation
    }

    @objc func printTree(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        let operation = printOperation()
        if let window = window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    /// Print in the File menu, while the window is in front.
    @IBAction func printDocument(_ sender: Any?) {
        printTree(sender)
    }

    @objc func savePDF(_ sender: Any?) {
        guard let window = window else { return }
        window.makeFirstResponder(nil)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "tree.pdf"
        let data = preview.pdfData()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                let alert = NSAlert()
                alert.messageText = "The tree could not be saved."
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc func closeWindow(_ sender: Any?) {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if NSFontManager.shared.target === self { NSFontManager.shared.target = nil }
        TreePrintWindowController.open.removeAll { $0 === self }
    }
}
