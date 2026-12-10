//
//  ModelPrint.swift
//  macgui
//
//  Printing the graph of a model: a window that shows the graph on a page as
//  it will be printed, with what can be chosen of its look beside it (what is
//  written in and under the nodes, whether observed variables are shaded, the
//  plates, a legend of the shapes, the page). It is opened by the Print
//  button of the Model Tool.
//
//  The graph is drawn anew for the page, in black on white, from the model
//  itself: where its nodes and plates are on the canvas, and what they are.
//  What is chosen is kept for the application, not for a document.
//

import Cocoa

// MARK: - The look of a printed model

struct ModelPrintStyle: Codable, Equatable {

    /// What is written inside a node.
    enum Inside: String, Codable, CaseIterable {
        /// The symbol of the kind of value, as on the canvas (the positive reals, a simplex, a tree).
        case symbol
        /// The name of the variable, as in a graphical model in a paper.
        case name
        case nothing

        var title: String {
            switch self {
            case .symbol: return "The symbol of its type"
            case .name: return "Its name"
            case .nothing: return "Nothing"
            }
        }
    }

    /// What is written under a node.
    enum Below: String, Codable, CaseIterable {
        case name
        /// The name, and under it the distribution of a random variable or the function of a deterministic one.
        case nameAndSource
        case nothing

        var title: String {
            switch self {
            case .name: return "Its name"
            case .nameAndSource: return "Its name, and its distribution or function"
            case .nothing: return "Nothing"
            }
        }
    }

    /// How large the graph is on the page.
    enum Sizing: String, Codable, CaseIterable {
        /// As large as the page has room for (up to three times its size on the canvas).
        case fit
        /// As it is on the canvas, or smaller if the page has no room for that.
        case actual

        var title: String {
            switch self {
            case .fit: return "As large as fits the page"
            case .actual: return "As on the canvas"
            }
        }
    }

    var sizing: Sizing = .fit
    var inside: Inside = .symbol
    var below: Below = .name
    /// Observed (clamped) variables with a gray fill, as is the custom for graphical models.
    var shadesObserved = true
    var lineWidth: Double = 1
    var fontName = "Helvetica"
    var fontSize: Double = 10
    var showsPlates = true
    var showsPlateLabels = true
    var showsLegend = false
    var landscape = false
    /// The margin of the page, in points.
    var margin: Double = 36
    var showsTitle = false

    static let defaultsKey = "modelPrintStyle"

    init() {}

    /// A style that was kept is read with whatever it has: what it lacks is as it is to begin with.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fresh = ModelPrintStyle()
        sizing = (try? values.decodeIfPresent(Sizing.self, forKey: .sizing)) ?? fresh.sizing
        inside = (try? values.decodeIfPresent(Inside.self, forKey: .inside)) ?? fresh.inside
        below = (try? values.decodeIfPresent(Below.self, forKey: .below)) ?? fresh.below
        shadesObserved = (try? values.decodeIfPresent(Bool.self, forKey: .shadesObserved)) ?? fresh.shadesObserved
        lineWidth = (try? values.decodeIfPresent(Double.self, forKey: .lineWidth)) ?? fresh.lineWidth
        fontName = (try? values.decodeIfPresent(String.self, forKey: .fontName)) ?? fresh.fontName
        fontSize = (try? values.decodeIfPresent(Double.self, forKey: .fontSize)) ?? fresh.fontSize
        showsPlates = (try? values.decodeIfPresent(Bool.self, forKey: .showsPlates)) ?? fresh.showsPlates
        showsPlateLabels = (try? values.decodeIfPresent(Bool.self, forKey: .showsPlateLabels)) ?? fresh.showsPlateLabels
        showsLegend = (try? values.decodeIfPresent(Bool.self, forKey: .showsLegend)) ?? fresh.showsLegend
        landscape = (try? values.decodeIfPresent(Bool.self, forKey: .landscape)) ?? fresh.landscape
        margin = (try? values.decodeIfPresent(Double.self, forKey: .margin)) ?? fresh.margin
        showsTitle = (try? values.decodeIfPresent(Bool.self, forKey: .showsTitle)) ?? fresh.showsTitle
    }

    static func load(from defaults: UserDefaults = .standard) -> ModelPrintStyle {
        guard let data = defaults.data(forKey: defaultsKey), let style = try? JSONDecoder().decode(ModelPrintStyle.self, from: data) else { return ModelPrintStyle() }
        return style.corrected
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: ModelPrintStyle.defaultsKey) }
    }

    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    /// The style with every number within what can be drawn.
    var corrected: ModelPrintStyle {
        var style = self
        style.lineWidth = min(max(lineWidth, 0.1), 8)
        style.fontSize = min(max(fontSize, 3), 48)
        style.margin = min(max(margin, 0), 200)
        return style
    }

    var font: NSFont {
        return NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
    }
}

// MARK: - What is drawn of a model

/// A model as it is drawn on a page: taken from the model once, so that the drawing needs
/// nothing more of it.
struct ModelPrintGraph {

    enum Shape {
        /// A constant: a square.
        case constant
        /// A random variable: a circle.
        case random
        /// A deterministic variable (a function of others): a circle drawn with dashes.
        case function
    }

    struct Item {
        var frame: NSRect
        var shape: Shape
        var isObserved: Bool
        var symbol: String
        /// The index of the plates the node is on, written after the symbol as a subscript.
        var index: String
        var name: String
        /// The distribution of a random variable ("~ Exponential"), or the function of a deterministic one (":= exp").
        var source: String
    }

    struct Frame {
        var frame: NSRect
        var label: String
    }

    var items: [Item] = []
    /// The arrows, by the places of their nodes among the items: from one, to another.
    var arrows: [(from: Int, to: Int)] = []
    var plates: [Frame] = []

    init() {}

    init(model: Model) {
        let plates = model.plates
        for node in model.nodes {
            let shape: Shape
            switch node.nodeType {
            case .constant?: shape = .constant
            case .function?: shape = .function
            default: shape = .random
            }
            // the plates the node is on, the innermost last
            let innermost = plates.filter { plate in plate.embeddedNodes.contains { $0 === node } }.max { $0.embedLevel() < $1.embedLevel() }
            var source = ""
            // (the name alone: "dnExponential", without the list of what it takes)
            if let whole = node.distribution?.name, let name = whole.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                source = shape == .random ? "~ \(name)" : (shape == .function ? ":= \(name)" : "")
            }
            items.append(Item(frame: node.frameOnCanvas, shape: shape, isObserved: node.clamped,
                              symbol: (node.node as? PaletteVariable)?.symbol ?? "",
                              index: shape == .constant ? "" : (innermost?.indexPath() ?? ""),
                              name: node.parameterName?.trimmingCharacters(in: .whitespaces) ?? "", source: source))
        }
        for edge in model.edges {
            guard let from = model.nodes.firstIndex(where: { $0 === edge.from }), let to = model.nodes.firstIndex(where: { $0 === edge.to }) else { continue }
            arrows.append((from, to))
        }
        self.plates = plates.map { Frame(frame: $0.frameOnCanvas, label: ModelPrintGraph.label(of: $0)) }
    }

    /// What a plate says of itself: its index, and what the index runs over.
    static func label(of plate: Plate) -> String {
        let count = plate.upperRange
        var over = ""
        switch plate.rangeType {
        case Plate.IteratorRange.numberTaxa.rawValue: over = "taxa"
        case Plate.IteratorRange.numberChar.rawValue: over = "sites"
        case Plate.IteratorRange.numberBranches.rawValue: over = "branches"
        case Plate.IteratorRange.numberMatrices.rawValue: over = "alignments"
        default: break
        }
        if count > 1 {
            return "\(plate.index) = \(max(plate.lowerRange, 1)),…,\(count)" + (over.isEmpty ? "" : " (\(over))")
        }
        return over.isEmpty ? "\(plate.index) = 1" : "\(plate.index) over the \(over)"
    }

    /// The room on the canvas the graph takes: its nodes, and its plates if they are drawn.
    func bounds(withPlates: Bool) -> NSRect {
        var all = items.map { $0.frame }
        if withPlates { all += plates.map { $0.frame } }
        guard var result = all.first else { return .zero }
        for frame in all.dropFirst() { result = result.union(frame) }
        return result
    }
}

// MARK: - The drawing

/// Draws the graph of a model on a page. In the window it shows the page on a desk, as large
/// as fits; for the printer (and a PDF) it is the page itself.
final class ModelPrintView: NSView {

    var graph: ModelPrintGraph { didSet { needsDisplay = true } }
    var style: ModelPrintStyle { didSet { needsDisplay = true } }
    var title: String { didSet { needsDisplay = true } }
    var paperSize = NSPrintInfo.shared.paperSize
    var showsDesk = true

    init(frame: NSRect, graph: ModelPrintGraph, style: ModelPrintStyle, title: String) {
        self.graph = graph
        self.style = style
        self.title = title
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("ModelPrintView is created in code")
    }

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

    /// The graph as a PDF of one page.
    func pdfData() -> Data {
        let page = ModelPrintView(frame: NSRect(origin: .zero, size: pageSize), graph: graph, style: style, title: title)
        page.paperSize = paperSize
        page.showsDesk = false
        return page.dataWithPDF(inside: page.bounds)
    }

    /// How much larger (or smaller) than on the canvas the graph is drawn on a page.
    private(set) var lastScale: CGFloat = 1

    private func centered(_ text: String, at point: CGPoint, attributes: [NSAttributedString.Key: Any], onWhite: Bool = false) {
        let size = (text as NSString).size(withAttributes: attributes)
        if onWhite {
            // (what is written is not crossed by an arrow that passes behind it)
            NSColor.white.setFill()
            NSRect(x: point.x - size.width / 2 - 1.5, y: point.y - size.height / 2, width: size.width + 3, height: size.height).fill()
        }
        (text as NSString).draw(at: NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), withAttributes: attributes)
    }

    /// The outline of a node.
    private func outline(of shape: ModelPrintGraph.Shape, in frame: NSRect, lineWidth: CGFloat) -> NSBezierPath {
        let path = shape == .constant ? NSBezierPath(rect: frame) : NSBezierPath(ovalIn: frame)
        path.lineWidth = lineWidth
        if shape == .function { path.setLineDash([4, 2.5], count: 2, phase: 0) }
        return path
    }

    /// Where the line from the middle of a node toward a point leaves the node.
    private func edge(of shape: ModelPrintGraph.Shape, frame: NSRect, toward point: CGPoint) -> CGPoint {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard distance > 0.001 else { return center }
        if shape == .constant {
            // the side of the square the line goes through
            let along = min(abs(dx) > 0.001 ? (frame.width / 2) / abs(dx) : .greatestFiniteMagnitude, abs(dy) > 0.001 ? (frame.height / 2) / abs(dy) : .greatestFiniteMagnitude)
            return CGPoint(x: center.x + dx * along, y: center.y + dy * along)
        }
        let radius = min(frame.width, frame.height) / 2
        return CGPoint(x: center.x + dx / distance * radius, y: center.y + dy / distance * radius)
    }

    func drawPage(in page: NSRect) {
        let style = self.style.corrected
        var content = page.insetBy(dx: CGFloat(style.margin), dy: CGFloat(style.margin))
        guard content.width > 40, content.height > 40 else { return }
        let black = NSColor.black
        let nameAttributes: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: black]
        let smallFont = NSFont(name: style.fontName, size: max(CGFloat(style.fontSize) * 0.85, 3)) ?? NSFont.systemFont(ofSize: max(CGFloat(style.fontSize) * 0.85, 3))
        let sourceAttributes: [NSAttributedString.Key: Any] = [.font: smallFont, .foregroundColor: NSColor(white: 0.3, alpha: 1)]
        let lineHeight = ("Ag" as NSString).size(withAttributes: nameAttributes).height

        if style.showsTitle, !title.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica-Bold", size: 13) ?? NSFont.boldSystemFont(ofSize: 13), .foregroundColor: black]
            let size = (title as NSString).size(withAttributes: attributes)
            (title as NSString).draw(at: NSPoint(x: content.midX - min(size.width, content.width) / 2, y: content.maxY - size.height), withAttributes: attributes)
            content.size.height -= size.height + 12
        }
        if style.showsLegend {
            drawLegend(in: NSRect(x: content.minX, y: content.minY, width: content.width, height: 34), style: style)
            content.origin.y += 46
            content.size.height -= 46
        }
        guard !graph.items.isEmpty else {
            centered("The model has no variables yet.", at: CGPoint(x: content.midX, y: content.midY), attributes: nameAttributes)
            return
        }

        // room for what is written under the nodes, and beside the outermost of them
        let lines: CGFloat = style.below == .nothing ? 0 : (style.below == .name ? 1 : 2)
        let under = lines * lineHeight + (lines > 0 ? 6 : 0)
        let beside: CGFloat = lines > 0 ? 30 : 4
        let room = NSRect(x: content.minX + beside, y: content.minY + under, width: content.width - 2 * beside, height: content.height - under - 4)
        let bounds = graph.bounds(withPlates: style.showsPlates)
        guard room.width > 20, room.height > 20, bounds.width > 0, bounds.height > 0 else { return }
        var scale = min(room.width / bounds.width, room.height / bounds.height)
        scale = min(scale, style.sizing == .fit ? 3 : 1)
        lastScale = scale
        func placed(_ rect: NSRect) -> NSRect {
            return NSRect(x: room.midX + (rect.minX - bounds.midX) * scale, y: room.midY + (rect.minY - bounds.midY) * scale, width: rect.width * scale, height: rect.height * scale)
        }
        let lineWidth = CGFloat(style.lineWidth)

        // the plates, under everything else
        if style.showsPlates {
            for plate in graph.plates {
                let frame = placed(plate.frame).insetBy(dx: 2 * scale, dy: 2 * scale)
                let path = NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5)
                path.lineWidth = max(lineWidth * 0.75, 0.4)
                NSColor(white: 0.35, alpha: 1).setStroke()
                path.stroke()
            }
        }

        // the arrows, from the edge of one node to the edge of the other
        let frames = graph.items.map { placed($0.frame) }
        black.setStroke()
        black.setFill()
        let head = max(5, 3 + lineWidth * 2.5) * min(max(scale, 0.6), 1.4)
        for arrow in graph.arrows where arrow.from != arrow.to {
            let a = frames[arrow.from], b = frames[arrow.to]
            let start = edge(of: graph.items[arrow.from].shape, frame: a, toward: CGPoint(x: b.midX, y: b.midY))
            let end = edge(of: graph.items[arrow.to].shape, frame: b, toward: CGPoint(x: a.midX, y: a.midY))
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 1 else { continue }
            let ux = (end.x - start.x) / length, uy = (end.y - start.y) / length
            let line = NSBezierPath()
            line.lineWidth = lineWidth
            line.move(to: start)
            line.line(to: CGPoint(x: end.x - ux * head * 0.8, y: end.y - uy * head * 0.8))
            line.stroke()
            let tip = NSBezierPath()
            tip.move(to: end)
            tip.line(to: CGPoint(x: end.x - ux * head - uy * head * 0.42, y: end.y - uy * head + ux * head * 0.42))
            tip.line(to: CGPoint(x: end.x - ux * head + uy * head * 0.42, y: end.y - uy * head - ux * head * 0.42))
            tip.close()
            tip.fill()
        }

        // what each plate runs over, written over the arrows that cross its edge
        if style.showsPlates {
            for plate in graph.plates {
                let frame = placed(plate.frame).insetBy(dx: 2 * scale, dy: 2 * scale)
                if style.showsPlateLabels, !plate.label.isEmpty {
                    // on the lower edge of the plate, at its right: clear of what is written under the nodes within
                    let size = (plate.label as NSString).size(withAttributes: sourceAttributes)
                    let at = NSPoint(x: frame.maxX - size.width - 8, y: frame.minY - size.height / 2)
                    NSColor.white.setFill()
                    NSRect(x: at.x - 3, y: at.y, width: size.width + 6, height: size.height).fill()
                    (plate.label as NSString).draw(at: at, withAttributes: sourceAttributes)
                }
            }
        }

        // the nodes, with what is written in and under them
        for (item, frame) in zip(graph.items, frames) {
            let path = outline(of: item.shape, in: frame, lineWidth: lineWidth)
            (item.isObserved && style.shadesObserved ? NSColor(white: 0.78, alpha: 1) : NSColor.white).setFill()
            path.fill()
            black.setStroke()
            path.stroke()

            let center = CGPoint(x: frame.midX, y: frame.midY)
            switch style.inside {
            case .symbol where !item.symbol.isEmpty:
                let size = max(frame.height * 0.36, 4)
                let font = NSFont(name: "Hoefler Text", size: size) ?? NSFont.systemFont(ofSize: size)
                let text = NSMutableAttributedString(string: item.symbol, attributes: [.font: font, .foregroundColor: black])
                if !item.index.isEmpty {
                    let small = NSFont(name: "Hoefler Text", size: size * 0.6) ?? NSFont.systemFont(ofSize: size * 0.6)
                    text.append(NSAttributedString(string: item.index, attributes: [.font: small, .foregroundColor: black, .baselineOffset: -size * 0.18]))
                }
                let measured = text.size()
                text.draw(at: NSPoint(x: center.x - measured.width / 2, y: center.y - measured.height / 2))
            case .name where !item.name.isEmpty:
                // as large as the node has room for, and no larger than the names are written
                var size = CGFloat(style.fontSize)
                var attributes = nameAttributes
                let shown = item.name + (item.index.isEmpty ? "" : "[\(item.index)]")
                while size > 4, (shown as NSString).size(withAttributes: attributes).width > frame.width - 6 {
                    size -= 0.5
                    attributes[.font] = NSFont(name: style.fontName, size: size) ?? NSFont.systemFont(ofSize: size)
                }
                centered(shown, at: center, attributes: attributes)
            default:
                break
            }

            var y = frame.minY - 3 - lineHeight / 2
            // (a name that is written inside the node is not written under it again)
            if style.below != .nothing, style.inside != .name, !item.name.isEmpty {
                centered(item.name, at: CGPoint(x: center.x, y: y), attributes: nameAttributes, onWhite: true)
                y -= lineHeight
            }
            if style.below == .nameAndSource, !item.source.isEmpty {
                centered(item.source, at: CGPoint(x: center.x, y: y + 1), attributes: sourceAttributes, onWhite: true)
            }
        }
    }

    /// What the shapes stand for, in a row at the foot of the page.
    private func drawLegend(in rect: NSRect, style: ModelPrintStyle) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: style.fontName, size: 9) ?? NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.black]
        var entries: [(shape: ModelPrintGraph.Shape, shaded: Bool, text: String)] = [
            (.constant, false, "Constant"), (.random, false, "Random variable"), (.function, false, "Deterministic variable"),
        ]
        if style.shadesObserved { entries.append((.random, true, "Observed")) }
        let side: CGFloat = 16
        let widths = entries.map { side + 6 + ($0.text as NSString).size(withAttributes: attributes).width }
        let gap: CGFloat = 22
        var x = rect.midX - (widths.reduce(0, +) + gap * CGFloat(entries.count - 1)) / 2
        for (entry, width) in zip(entries, widths) {
            let frame = NSRect(x: x, y: rect.midY - side / 2, width: side, height: side)
            let path = outline(of: entry.shape, in: frame, lineWidth: 1)
            (entry.shaded ? NSColor(white: 0.78, alpha: 1) : NSColor.white).setFill()
            path.fill()
            NSColor.black.setStroke()
            path.stroke()
            let size = (entry.text as NSString).size(withAttributes: attributes)
            (entry.text as NSString).draw(at: NSPoint(x: x + side + 6, y: rect.midY - size.height / 2), withAttributes: attributes)
            x += width + gap
        }
    }
}

// MARK: - The window

final class ModelPrintWindowController: NSWindowController, NSWindowDelegate, NSFontChanging, NSTextFieldDelegate {

    /// The windows that are open: each is kept until it is closed.
    private static var open: [ModelPrintWindowController] = []

    /// Open a window to print the graph of a model from.
    @discardableResult
    static func show(model: Model, title: String) -> ModelPrintWindowController {
        let controller = ModelPrintWindowController(graph: ModelPrintGraph(model: model), title: title)
        open.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    let preview: ModelPrintView
    var defaults: UserDefaults = .standard
    private(set) var style: ModelPrintStyle

    let sizingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let insidePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let belowPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let shadeBox = NSButton(checkboxWithTitle: "Shade the observed variables", target: nil, action: nil)
    let widthSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 4, target: nil, action: nil)
    let widthLabel = NSTextField(labelWithString: "")
    let fontButton = NSButton(title: "Font…", target: nil, action: nil)
    let sizeField = NSTextField(string: "")
    let sizeStepper = NSStepper()
    let platesBox = NSButton(checkboxWithTitle: "Show the plates", target: nil, action: nil)
    let plateLabelsBox = NSButton(checkboxWithTitle: "With what each runs over", target: nil, action: nil)
    let legendBox = NSButton(checkboxWithTitle: "A legend of the shapes", target: nil, action: nil)
    let pagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let marginField = NSTextField(string: "")
    let titleBox = NSButton(checkboxWithTitle: "Title:", target: nil, action: nil)
    let titleField = NSTextField(string: "")

    init(graph: ModelPrintGraph, title: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        style = ModelPrintStyle.load(from: defaults)
        preview = ModelPrintView(frame: NSRect(x: 0, y: 0, width: 560, height: 680), graph: graph, style: style, title: title)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Print Model"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 520)
        super.init(window: window)
        window.delegate = self
        buildContent(title: title)
        showStyle()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("ModelPrintWindowController is created in code")
    }

    private func buildContent(title: String) {
        guard let window = window else { return }
        sizingPopUp.addItems(withTitles: ModelPrintStyle.Sizing.allCases.map { $0.title })
        insidePopUp.addItems(withTitles: ModelPrintStyle.Inside.allCases.map { $0.title })
        belowPopUp.addItems(withTitles: ModelPrintStyle.Below.allCases.map { $0.title })
        pagePopUp.addItems(withTitles: ["Upright", "Sideways"])
        widthSlider.isContinuous = true
        widthSlider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        sizeStepper.minValue = 3
        sizeStepper.maxValue = 48
        sizeStepper.increment = 1
        sizeStepper.valueWraps = false
        titleField.stringValue = title
        titleField.placeholderString = "A title for the page"
        titleField.lineBreakMode = .byTruncatingTail
        for field in [sizeField, marginField] {
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        }
        for control in [sizingPopUp, insidePopUp, belowPopUp, shadeBox, widthSlider, sizeField, sizeStepper, platesBox, plateLabelsBox, legendBox,
                        pagePopUp, marginField, titleBox, titleField] as [NSControl] {
            control.target = self
            control.action = #selector(controlChanged(_:))
        }
        for field in [sizeField, marginField, titleField] { field.delegate = self }
        fontButton.target = self
        fontButton.action = #selector(chooseFont(_:))
        fontButton.bezelStyle = .rounded
        shadeBox.toolTip = "A variable that is observed (clamped to data) is drawn with a gray fill, as is the custom for graphical models."
        insidePopUp.toolTip = "The symbol is that of the canvas: the kind of value the variable has. The name is how graphical models are mostly drawn in papers; a long name is written smaller to fit."
        sizingPopUp.toolTip = "The graph is laid out as it is on the canvas: move its nodes there (or use Neaten) to change it."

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
        let heads = [head("Size"), head("Nodes"), head("Names"), head("Plates and legend"), head("Page")]
        let settings = NSStackView(views: [
            heads[0],
            sizingPopUp,
            heads[1],
            row([label("Inside each:"), insidePopUp]),
            shadeBox,
            row([label("Line width:"), widthSlider, widthLabel]),
            heads[2],
            row([label("Under each:"), belowPopUp]),
            row([fontButton, label("Size:"), sizeField, sizeStepper]),
            heads[3],
            row([platesBox, plateLabelsBox]),
            legendBox,
            heads[4],
            row([pagePopUp, label("Margin:"), marginField, label("points")]),
            row([titleBox, titleField]),
            reset,
        ])
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = 7
        for head in heads.dropFirst() {
            if let index = settings.views.firstIndex(of: head), index > 0 { settings.setCustomSpacing(16, after: settings.views[index - 1]) }
        }
        settings.setCustomSpacing(16, after: settings.views[settings.views.count - 2])
        settings.translatesAutoresizingMaskIntoConstraints = false
        titleField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        belowPopUp.widthAnchor.constraint(lessThanOrEqualToConstant: 250).isActive = true

        let printButton = NSButton(title: "Print…", target: self, action: #selector(printModel(_:)))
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
            settings.widthAnchor.constraint(equalToConstant: 340),
            buttons.leadingAnchor.constraint(equalTo: settings.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: settings.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            buttons.topAnchor.constraint(greaterThanOrEqualTo: settings.bottomAnchor, constant: 12),
        ])
        window.contentView = content
    }

    /// Show the style in the controls and in the picture.
    func showStyle() {
        let style = self.style.corrected
        sizingPopUp.selectItem(at: ModelPrintStyle.Sizing.allCases.firstIndex(of: style.sizing) ?? 0)
        insidePopUp.selectItem(at: ModelPrintStyle.Inside.allCases.firstIndex(of: style.inside) ?? 0)
        belowPopUp.selectItem(at: ModelPrintStyle.Below.allCases.firstIndex(of: style.below) ?? 0)
        shadeBox.state = style.shadesObserved ? .on : .off
        widthSlider.doubleValue = style.lineWidth
        widthLabel.stringValue = String(format: "%.2g pt", style.lineWidth)
        fontButton.title = "\(style.font.displayName ?? style.fontName)…"
        sizeField.stringValue = String(format: "%g", style.fontSize)
        sizeStepper.doubleValue = style.fontSize
        platesBox.state = style.showsPlates ? .on : .off
        plateLabelsBox.state = style.showsPlateLabels ? .on : .off
        legendBox.state = style.showsLegend ? .on : .off
        pagePopUp.selectItem(at: style.landscape ? 1 : 0)
        marginField.stringValue = String(format: "%g", style.margin)
        titleBox.state = style.showsTitle ? .on : .off
        // what there is nothing of in this model, or nothing to apply to, cannot be chosen
        let hasPlates = !preview.graph.plates.isEmpty
        platesBox.isEnabled = hasPlates
        plateLabelsBox.isEnabled = hasPlates && style.showsPlates
        titleField.isEnabled = style.showsTitle
        preview.style = style
        preview.title = titleField.stringValue
    }

    /// Take the style from the controls, keep it, and draw the graph anew.
    @objc func controlChanged(_ sender: Any?) {
        var style = self.style
        style.sizing = ModelPrintStyle.Sizing.allCases[max(sizingPopUp.indexOfSelectedItem, 0)]
        style.inside = ModelPrintStyle.Inside.allCases[max(insidePopUp.indexOfSelectedItem, 0)]
        style.below = ModelPrintStyle.Below.allCases[max(belowPopUp.indexOfSelectedItem, 0)]
        style.shadesObserved = shadeBox.state == .on
        style.lineWidth = (widthSlider.doubleValue * 4).rounded() / 4
        style.fontSize = (sender as AnyObject?) === sizeStepper ? sizeStepper.doubleValue : (sizeField.doubleValue > 0 ? sizeField.doubleValue : style.fontSize)
        style.showsPlates = platesBox.state == .on
        style.showsPlateLabels = plateLabelsBox.state == .on
        style.showsLegend = legendBox.state == .on
        style.landscape = pagePopUp.indexOfSelectedItem == 1
        // (what is not a number leaves the margin as it was)
        style.margin = marginField.typedNumber ?? style.margin
        style.showsTitle = titleBox.state == .on
        setStyle(style)
    }

    /// Give the graph a look: it is kept for the next model, shown in the controls, and drawn.
    func setStyle(_ new: ModelPrintStyle) {
        style = new.corrected
        style.save(to: defaults)
        showStyle()
    }

    func controlTextDidChange(_ notification: Notification) {
        if (notification.object as AnyObject?) === titleField { preview.title = titleField.stringValue }
    }

    @objc func resetToDefaults(_ sender: Any?) {
        ModelPrintStyle.reset(in: defaults)
        style = ModelPrintStyle()
        showStyle()
    }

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
        style.fontName = chosen.fontName
        style.fontSize = Double(chosen.pointSize)
        setStyle(style)
    }

    /// What prints the graph: the page, as it is shown.
    func printOperation() -> NSPrintOperation {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = style.landscape ? .landscape : .portrait
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let page = ModelPrintView(frame: NSRect(origin: .zero, size: preview.pageSize), graph: preview.graph, style: style, title: preview.title)
        page.paperSize = preview.paperSize
        page.showsDesk = false
        let operation = NSPrintOperation(view: page, printInfo: info)
        operation.jobTitle = preview.title.isEmpty ? "Model" : preview.title
        return operation
    }

    @objc func printModel(_ sender: Any?) {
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
        printModel(sender)
    }

    @objc func savePDF(_ sender: Any?) {
        guard let window = window else { return }
        window.makeFirstResponder(nil)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "model.pdf"
        let data = preview.pdfData()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                let alert = NSAlert()
                alert.messageText = "The model could not be saved."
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
        ModelPrintWindowController.open.removeAll { $0 === self }
    }
}
