//
//  ParameterPlots.swift
//  macgui
//
//  Pictures of more than one sampled parameter, opened from the Number Set
//  Summary: two parameters against each other (where the samples lie, and how
//  the two go together), and several parameters side by side (their intervals
//  on one axis, or their densities laid over one another).
//

import Cocoa
import UniformTypeIdentifiers

// MARK: - Two parameters against each other

/// Where the samples of two parameters lie, taken together.
struct JointDistribution {

    var xName = ""
    var yName = ""
    var count = 0
    /// How the two go together: the correlation of the samples (Pearson's), from -1 to 1.
    var correlation = Double.nan
    var xLow = 0.0, xHigh = 1.0, yLow = 0.0, yHigh = 1.0
    /// Some of the samples, to draw as dots.
    var points: [(x: Double, y: Double)] = []
    /// The share of the samples in each cell of a grid laid over the picture, smoothed: rows of
    /// it go up the picture, and the cells of a row across it.
    var grid: [[Double]] = []
    /// For each share of the samples that is outlined (the densest half, the densest 95%): the
    /// height of the grid at its edge.
    var levels: [(share: Double, height: Double)] = []

    static let cells = 48

    /// - Parameters: the samples of the two parameters, with their burn-in; they are paired run by run, in the order they were taken.
    static func make(x: ParameterTrace, y: ParameterTrace, burninFraction: Double) -> JointDistribution {
        var result = JointDistribution()
        result.xName = x.name
        result.yName = y.name
        let fraction = min(max(burninFraction, 0), 1)
        var xs: [Double] = [], ys: [Double] = []
        for (first, second) in zip(x.runs, y.runs) {
            let length = min(first.count, second.count)
            let burnin = Int((Double(length) * fraction).rounded(.down))
            xs.append(contentsOf: first[burnin..<length])
            ys.append(contentsOf: second[burnin..<length])
        }
        result.count = xs.count
        guard xs.count >= 2, let xMin = xs.min(), let xMax = xs.max(), let yMin = ys.min(), let yMax = ys.max() else { return result }
        let n = Double(xs.count)
        let xMean = xs.reduce(0, +) / n, yMean = ys.reduce(0, +) / n
        var xx = 0.0, yy = 0.0, xy = 0.0
        for index in xs.indices {
            let dx = xs[index] - xMean, dy = ys[index] - yMean
            xx += dx * dx
            yy += dy * dy
            xy += dx * dy
        }
        if xx > 0, yy > 0 { result.correlation = xy / (xx * yy).squareRoot() }
        func padded(_ low: Double, _ high: Double) -> (Double, Double) {
            let span = high > low ? high - low : max(abs(low) * 0.1, 1e-9)
            return (low - span * 0.06, high + span * 0.06)
        }
        (result.xLow, result.xHigh) = padded(xMin, xMax)
        (result.yLow, result.yHigh) = padded(yMin, yMax)

        // the dots: no more than three thousand of the samples, evenly through them
        let stride = max(xs.count / 3000, 1)
        result.points = Swift.stride(from: 0, to: xs.count, by: stride).map { (xs[$0], ys[$0]) }

        // the grid, smoothed twice over the cells beside each cell
        let cells = JointDistribution.cells
        var grid = Array(repeating: Array(repeating: 0.0, count: cells), count: cells)
        for index in xs.indices {
            let column = min(Int((xs[index] - result.xLow) / (result.xHigh - result.xLow) * Double(cells)), cells - 1)
            let row = min(Int((ys[index] - result.yLow) / (result.yHigh - result.yLow) * Double(cells)), cells - 1)
            grid[max(row, 0)][max(column, 0)] += 1 / n
        }
        for _ in 0..<2 {
            var smoothed = grid
            for row in 0..<cells {
                for column in 0..<cells {
                    var sum = 0.0, weight = 0.0
                    for (dr, dc, w) in [(0, 0, 4.0), (0, 1, 2.0), (0, -1, 2.0), (1, 0, 2.0), (-1, 0, 2.0), (1, 1, 1.0), (1, -1, 1.0), (-1, 1, 1.0), (-1, -1, 1.0)] {
                        let r = row + dr, c = column + dc
                        guard r >= 0, r < cells, c >= 0, c < cells else { continue }
                        sum += grid[r][c] * w
                        weight += w
                    }
                    smoothed[row][column] = sum / weight
                }
            }
            grid = smoothed
        }
        result.grid = grid
        // the height at which the densest cells hold a half, and 95%, of what the grid holds
        let heights = grid.flatMap { $0 }.sorted(by: >)
        let total = heights.reduce(0, +)
        for share in [0.5, 0.95] {
            var sum = 0.0
            for height in heights {
                sum += height
                if sum >= share * total {
                    result.levels.append((share, height))
                    break
                }
            }
        }
        return result
    }

    /// The outline of the cells that are at least a height: line segments, in the measure of the
    /// grid (0 to `cells` each way, a cell's middle at half past its number).
    func outline(atHeight height: Double) -> [(from: NSPoint, to: NSPoint)] {
        let cells = grid.count
        guard cells > 1 else { return [] }
        var segments: [(from: NSPoint, to: NSPoint)] = []
        // between the middles of four cells that meet, the line runs where the height is crossed
        func crossing(_ a: NSPoint, _ va: Double, _ b: NSPoint, _ vb: Double) -> NSPoint {
            let t = vb == va ? 0.5 : CGFloat((height - va) / (vb - va))
            return NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        for row in 0..<(cells - 1) {
            for column in 0..<(cells - 1) {
                let corners = [(NSPoint(x: CGFloat(column) + 0.5, y: CGFloat(row) + 0.5), grid[row][column]),
                               (NSPoint(x: CGFloat(column) + 1.5, y: CGFloat(row) + 0.5), grid[row][column + 1]),
                               (NSPoint(x: CGFloat(column) + 1.5, y: CGFloat(row) + 1.5), grid[row + 1][column + 1]),
                               (NSPoint(x: CGFloat(column) + 0.5, y: CGFloat(row) + 1.5), grid[row + 1][column])]
                var crossings: [NSPoint] = []
                for side in 0..<4 {
                    let (a, va) = corners[side], (b, vb) = corners[(side + 1) % 4]
                    if (va >= height) != (vb >= height) { crossings.append(crossing(a, va, b, vb)) }
                }
                if crossings.count == 2 {
                    segments.append((crossings[0], crossings[1]))
                } else if crossings.count == 4 {
                    segments.append((crossings[0], crossings[1]))
                    segments.append((crossings[2], crossings[3]))
                }
            }
        }
        return segments
    }

    var caption: String {
        guard count >= 2 else { return "No samples yet." }
        var text = "\(count) samples of \(xName) (x-axis) and \(yName) (y-axis)."
        if correlation.isFinite {
            text += String(format: " Correlation %.3f.", correlation)
        } else {
            text += " One of them does not change, so there is no correlation to speak of."
        }
        return text + " The lines enclose the densest half (solid) and the densest 95% (dashed) of the samples."
    }
}

/// Draws two parameters against each other: dots for the samples, and outlines of where they are densest.
final class JointPlotView: NSView {

    var joint = JointDistribution() {
        didSet { needsDisplay = true }
    }

    private let font = NSFont.systemFont(ofSize: 10)

    private func draw(_ text: String, at point: NSPoint, align: NSTextAlignment = .center, color: NSColor = .labelColor, upright: Bool = false) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = string.size()
        if upright {
            NSGraphicsContext.saveGraphicsState()
            let turn = NSAffineTransform()
            turn.translateX(by: point.x, yBy: point.y)
            turn.rotate(byDegrees: 90)
            turn.concat()
            string.draw(at: NSPoint(x: -size.width / 2, y: 0))
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        var origin = point
        if align == .center { origin.x -= size.width / 2 } else if align == .right { origin.x -= size.width }
        string.draw(at: origin)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let j = joint
        guard j.count >= 2 else {
            draw("No samples yet", at: NSPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        let plot = NSRect(x: 70, y: 44, width: bounds.width - 70 - 18, height: bounds.height - 44 - 16)
        guard plot.width > 40, plot.height > 40 else { return }
        let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - j.xLow) / (j.xHigh - j.xLow)) * plot.width }
        let y: (Double) -> CGFloat = { plot.minY + CGFloat(($0 - j.yLow) / (j.yHigh - j.yLow)) * plot.height }
        // the axes
        NSColor.separatorColor.setStroke()
        NSBezierPath.stroke(plot)
        for mark in ParameterDistributionView.ticks(from: j.xLow, to: j.xHigh, wanted: max(Int(plot.width / 80), 2)) {
            NSBezierPath.strokeLine(from: NSPoint(x: x(mark), y: plot.minY), to: NSPoint(x: x(mark), y: plot.minY - 4))
            draw(ParameterDistribution.format(mark), at: NSPoint(x: x(mark), y: plot.minY - 17))
        }
        for mark in ParameterDistributionView.ticks(from: j.yLow, to: j.yHigh, wanted: max(Int(plot.height / 50), 2)) {
            NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: y(mark)), to: NSPoint(x: plot.minX - 4, y: y(mark)))
            draw(ParameterDistribution.format(mark), at: NSPoint(x: plot.minX - 7, y: y(mark) - 6), align: .right)
        }
        draw(j.xName, at: NSPoint(x: plot.midX, y: plot.minY - 34), color: .labelColor)
        draw(j.yName, at: NSPoint(x: 14, y: plot.midY), color: .labelColor, upright: true)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: plot).addClip()
        // the samples, as dots
        NSColor.systemBlue.withAlphaComponent(j.points.count > 1500 ? 0.18 : 0.35).setFill()
        for point in j.points {
            NSBezierPath(ovalIn: NSRect(x: x(point.x) - 1.5, y: y(point.y) - 1.5, width: 3, height: 3)).fill()
        }
        // where they are densest, outlined
        let cells = CGFloat(j.grid.count)
        for (index, level) in j.levels.enumerated() {
            let path = NSBezierPath()
            for segment in j.outline(atHeight: level.height) {
                path.move(to: NSPoint(x: plot.minX + segment.from.x / cells * plot.width, y: plot.minY + segment.from.y / cells * plot.height))
                path.line(to: NSPoint(x: plot.minX + segment.to.x / cells * plot.width, y: plot.minY + segment.to.y / cells * plot.height))
            }
            path.lineWidth = index == 0 ? 2 : 1.2
            if index > 0 { path.setLineDash([5, 3], count: 2, phase: 0) }
            NSColor.labelColor.withAlphaComponent(0.85).setStroke()
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Several parameters side by side

/// Several parameters, summed up each in a line, to be drawn on one axis.
struct ParameterComparison {

    struct Row {
        var name: String
        var mean: Double
        var median: Double
        /// The credible interval, and the interval that holds the middle half of the samples.
        var lower: Double
        var upper: Double
        var innerLower: Double
        var innerUpper: Double
        /// The smoothed density, if the parameter is not a whole number.
        var curve: [(x: Double, y: Double)]
    }

    var rows: [Row] = []
    var intervalName = ""
    /// The range of the axis they share: that of the intervals, and that of the densities.
    var low = 0.0, high = 1.0
    var curveLow = 0.0, curveHigh = 1.0

    static func make(of traces: [ParameterTrace], burninFraction: Double, intervalKind: NumberSetSummary.IntervalKind = .highestDensity,
                     intervalLevel: Double = 0.95) -> ParameterComparison {
        var result = ParameterComparison()
        result.intervalName = String(format: "%.0f%% %@", intervalLevel * 100, intervalKind == .highestDensity ? "HPD" : "CI")
        for trace in traces {
            let used = trace.discardingBurnin(burninFraction)
            guard !used.values.isEmpty else { continue }
            let outer = intervalKind == .highestDensity ? used.highestDensityInterval(level: intervalLevel) : used.equalTailedInterval(level: intervalLevel)
            let inner = intervalKind == .highestDensity ? used.highestDensityInterval(level: 0.5) : used.equalTailedInterval(level: 0.5)
            let distribution = ParameterDistribution.make(of: trace, burninFraction: burninFraction, intervalKind: intervalKind, intervalLevel: intervalLevel)
            result.rows.append(Row(name: trace.name, mean: used.mean, median: used.median, lower: outer.lower, upper: outer.upper,
                                   innerLower: inner.lower, innerUpper: inner.upper, curve: distribution.curve))
        }
        func range(_ low: Double?, _ high: Double?) -> (Double, Double) {
            guard let low = low, let high = high else { return (0, 1) }
            let span = high > low ? high - low : max(abs(low) * 0.1, 1e-9)
            return (low - span * 0.05, high + span * 0.05)
        }
        (result.low, result.high) = range(result.rows.map { min($0.lower, $0.mean) }.min(), result.rows.map { max($0.upper, $0.mean) }.max())
        let points = result.rows.flatMap { $0.curve }
        (result.curveLow, result.curveHigh) = range(points.map { $0.x }.min(), points.map { $0.x }.max())
        return result
    }

    var caption: String { return caption(densities: false) }

    /// What the plot shows: the intervals of each parameter, or (`densities`) their densities.
    func caption(densities: Bool) -> String {
        guard !rows.isEmpty else { return "No samples yet." }
        let number = ParameterComparison.written(rows.count)
        let parameters = rows.count == 1 ? "parameter" : "parameters"
        guard densities else {
            return "\(number.prefix(1).uppercased() + number.dropFirst()) \(parameters) on one axis. Thin bar: \(intervalName). Thick bar: the middle half of the samples. Dot: median. Tick: mean."
        }
        let drawn = rows.filter { $0.curve.count > 1 }.count
        if drawn == 0 { return "None of the \(number) \(parameters) has a density to draw." }
        let missing = rows.count - drawn
        return "The density of the samples for \(number) \(parameters), indicated by the key in the upper-right corner, plotted on one axis."
            + (missing > 0 ? " \(ParameterComparison.written(missing).prefix(1).uppercased() + ParameterComparison.written(missing).dropFirst()) of them \(missing == 1 ? "has" : "have") no density to draw." : "")
    }

    /// A count as it is written in a sentence: in words up to ten, in figures from 11.
    static func written(_ count: Int) -> String {
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return count >= 0 && count < words.count ? words[count] : String(count)
    }
}

/// Draws several parameters side by side: a line for each with its intervals, or their densities laid over one another.
final class ComparisonView: NSView {

    enum Mode: Int {
        case intervals
        case densities
    }

    var comparison = ParameterComparison() {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    var mode = Mode.intervals {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    static let rowHeight: CGFloat = 24
    private let font = NSFont.systemFont(ofSize: 11)

    /// The plot is drawn again for the size it is given.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    private let small = NSFont.systemFont(ofSize: 10)

    /// As tall as its lines need, when it shows a line for each parameter.
    override var intrinsicContentSize: NSSize {
        guard mode == .intervals else { return NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
        return NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(comparison.rows.count) * ComparisonView.rowHeight + 56)
    }

    private func draw(_ text: String, at point: NSPoint, align: NSTextAlignment = .center, color: NSColor = .labelColor, font: NSFont? = nil) {
        let string = NSAttributedString(string: text, attributes: [.font: font ?? small, .foregroundColor: color])
        let size = string.size()
        var origin = point
        if align == .center { origin.x -= size.width / 2 } else if align == .right { origin.x -= size.width }
        string.draw(at: origin)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        guard !comparison.rows.isEmpty else {
            draw("No samples yet", at: NSPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        if mode == .intervals { drawIntervals() } else { drawDensities() }
    }

    private func drawIntervals() {
        let c = comparison
        let widest = c.rows.map { NSAttributedString(string: $0.name, attributes: [.font: font]).size().width }.max() ?? 60
        let left = min(max(widest + 20, 60), bounds.width * 0.4)
        let plot = NSRect(x: left, y: 36, width: bounds.width - left - 18, height: bounds.height - 36 - 14)
        guard plot.width > 40, c.high > c.low else { return }
        let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - c.low) / (c.high - c.low)) * plot.width }
        for mark in ParameterDistributionView.ticks(from: c.low, to: c.high, wanted: max(Int(plot.width / 80), 2)) {
            NSColor.separatorColor.withAlphaComponent(mark == 0 ? 0.9 : 0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: x(mark), y: plot.minY), to: NSPoint(x: x(mark), y: plot.maxY))
            draw(ParameterDistribution.format(mark), at: NSPoint(x: x(mark), y: plot.minY - 17))
        }
        NSColor.separatorColor.setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: plot.minY), to: NSPoint(x: plot.maxX, y: plot.minY))
        // (the lines share the height there is: in a window made taller they are farther apart)
        let rowHeight = max(plot.height / CGFloat(c.rows.count), ComparisonView.rowHeight)
        for (index, row) in c.rows.enumerated() {
            let y = plot.maxY - (CGFloat(index) + 0.5) * rowHeight
            draw(row.name, at: NSPoint(x: left - 10, y: y - 7), align: .right, color: .labelColor, font: font)
            NSColor.systemBlue.setStroke()
            let outer = NSBezierPath()
            outer.move(to: NSPoint(x: x(row.lower), y: y))
            outer.line(to: NSPoint(x: x(row.upper), y: y))
            outer.lineWidth = 1.5
            outer.stroke()
            let inner = NSBezierPath()
            inner.move(to: NSPoint(x: x(row.innerLower), y: y))
            inner.line(to: NSPoint(x: x(row.innerUpper), y: y))
            inner.lineWidth = 5
            inner.lineCapStyle = .round
            inner.stroke()
            NSColor.labelColor.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: x(row.mean), y: y - 6), to: NSPoint(x: x(row.mean), y: y + 6))
            NSColor.textBackgroundColor.setFill()
            let dot = NSBezierPath(ovalIn: NSRect(x: x(row.median) - 3.5, y: y - 3.5, width: 7, height: 7))
            dot.fill()
            NSColor.systemBlue.setStroke()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    private func drawDensities() {
        let c = comparison
        let drawn = c.rows.filter { $0.curve.count > 1 }
        guard !drawn.isEmpty, c.curveHigh > c.curveLow else {
            draw("None of these parameters has a density to draw (whole numbers are drawn as bars, one at a time)", at: NSPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        let plot = NSRect(x: 54, y: 36, width: bounds.width - 54 - 18, height: bounds.height - 36 - 14)
        guard plot.width > 40, plot.height > 40 else { return }
        let top = (drawn.flatMap { $0.curve }.map { $0.y }.max() ?? 1) * 1.08
        let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - c.curveLow) / (c.curveHigh - c.curveLow)) * plot.width }
        let y: (Double) -> CGFloat = { plot.minY + CGFloat($0 / top) * plot.height }
        NSColor.separatorColor.setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: plot.minY), to: NSPoint(x: plot.maxX, y: plot.minY))
        NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: plot.minY), to: NSPoint(x: plot.minX, y: plot.maxY))
        for mark in ParameterDistributionView.ticks(from: c.curveLow, to: c.curveHigh, wanted: max(Int(plot.width / 80), 2)) {
            NSBezierPath.strokeLine(from: NSPoint(x: x(mark), y: plot.minY), to: NSPoint(x: x(mark), y: plot.minY - 4))
            draw(ParameterDistribution.format(mark), at: NSPoint(x: x(mark), y: plot.minY - 17))
        }
        for mark in ParameterDistributionView.ticks(from: 0, to: top, wanted: max(Int(plot.height / 50), 2)) {
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: y(mark)), to: NSPoint(x: plot.maxX, y: y(mark)))
            draw(ParameterDistribution.format(mark, digits: 3), at: NSPoint(x: plot.minX - 6, y: y(mark) - 6), align: .right)
        }
        for (index, row) in drawn.enumerated() {
            let color = ParameterDistributionView.runColors[index % ParameterDistributionView.runColors.count]
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(row.curve[0].x), y: y(row.curve[0].y)))
            for point in row.curve.dropFirst() { path.line(to: NSPoint(x: x(point.x), y: y(point.y))) }
            path.lineWidth = 2
            color.setStroke()
            path.stroke()
            // which line is which, down the right of the picture
            let line = plot.maxY - 14 - CGFloat(index) * 15
            color.setFill()
            NSRect(x: plot.maxX - 12, y: line + 3, width: 10, height: 4).fill()
            draw(row.name, at: NSPoint(x: plot.maxX - 17, y: line - 2), align: .right, color: .labelColor)
        }
    }
}

// MARK: - The windows

/// A window with a picture made from the samples of a Number Set Summary, which follows the
/// samples as a chain that is running adds to them. What the picture is, is for a subclass to say.
class SamplePlotWindowController: NSWindowController {

    let tool: NumberSetSummary
    let captionLabel = NSTextField(wrappingLabelWithString: "")

    /// The view the picture is drawn in.
    var plotView: NSView { fatalError("for a subclass to say") }
    /// What is above the picture, if anything.
    var controls: [NSView] { return [] }
    /// What the saved picture is called, without its ending.
    var exportName: String { return "plot" }

    init(tool: NumberSetSummary, title: String, size: NSSize) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 380, height: 300)
        super.init(window: window)
    }

    /// Put the window together: called once the subclass has its picture.
    func build(scrolls: Bool = false) {
        captionLabel.textColor = .labelColor
        captionLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        captionLabel.isSelectable = true
        let copy = NSButton(title: "Copy Picture", target: self, action: #selector(copyPicture(_:)))
        let export = NSButton(title: "Export PDF…", target: self, action: #selector(exportPicture(_:)))
        let buttons = NSStackView(views: [copy, export])
        buttons.orientation = .horizontal
        let picture: NSView
        if scrolls {
            // (a line for each of many parameters is taller than the window)
            let scrollView = NSScrollView()
            scrollView.hasVerticalScroller = true
            scrollView.drawsBackground = false
            scrollView.documentView = plotView
            plotView.translatesAutoresizingMaskIntoConstraints = false
            // (the plot is as wide as the window shows, and at least as tall: it follows the window
            // when the window is made larger or smaller, and scrolls only when its lines need more)
            plotView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor).isActive = true
            plotView.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.heightAnchor).isActive = true
            plotView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor).isActive = true
            plotView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor).isActive = true
            let fill = plotView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor)
            fill.priority = .defaultLow
            fill.isActive = true
            plotView.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
            picture = scrollView
        } else {
            picture = plotView
        }
        var parts: [NSView] = []
        if !controls.isEmpty {
            let row = NSStackView(views: controls)
            row.orientation = .horizontal
            row.spacing = 12
            parts.append(row)
        }
        parts += [picture, captionLabel, buttons]
        let stack = NSStackView(views: parts)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        picture.translatesAutoresizingMaskIntoConstraints = false
        picture.setContentHuggingPriority(.defaultLow, for: .vertical)
        picture.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            picture.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            captionLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            picture.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
        window?.contentView = content
        window?.center()
        NotificationCenter.default.addObserver(self, selector: #selector(sourceMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Work the picture out now, and show it.
    func reload() {
        if let job = makeJob() { job()() }
    }

    /// What the picture needs, taken now; the work that makes it, to run in the background; and
    /// what shows it, to run on the main thread. Nil if there is nothing to draw from.
    func makeJob() -> (() -> (() -> Void))? {
        return nil
    }

    private(set) lazy var refresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.makeJob = { [weak self] in
            guard let self = self, self.window?.isVisible == true else { return nil }
            return self.makeJob()
        }
        return refresher
    }()

    @objc private func sourceMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        refresher.request()
    }

    var pictureAsPDF: Data {
        return plotView.dataWithPDF(inside: plotView.bounds)
    }

    @objc func copyPicture(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pictureAsPDF, forType: .pdf)
        if let image = NSImage(data: pictureAsPDF), let tiff = image.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
    }

    @objc func exportPicture(_ sender: Any?) {
        guard let window = self.window else { return }
        let data = pictureAsPDF
        let panel = NSSavePanel()
        panel.nameFieldStringValue = exportName.replacingOccurrences(of: "/", with: "_") + ".pdf"
        panel.allowedContentTypes = [UTType.pdf]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }
}

/// Two parameters of a Number Set Summary against each other.
final class JointPlotWindowController: SamplePlotWindowController {

    let xParameter: String
    let yParameter: String
    let picture = JointPlotView()

    override var plotView: NSView { return picture }
    override var exportName: String { return "\(xParameter) and \(yParameter)" }

    init(tool: NumberSetSummary, x: String, y: String) {
        xParameter = x
        yParameter = y
        super.init(tool: tool, title: "\(x) and \(y): joint distribution", size: NSSize(width: 600, height: 560))
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    override func makeJob() -> (() -> (() -> Void))? {
        // (the runs the Number Set passes on: all of them, or the one it is set to)
        guard let source = tool.source, let sampledX = source.passedTraces.first(where: { $0.name == xParameter }),
              let sampledY = source.passedTraces.first(where: { $0.name == yParameter }) else {
            picture.joint = JointDistribution()
            captionLabel.stringValue = picture.joint.caption
            return nil
        }
        let burnin = source.burninFraction
        // (drawn with the names the parameters are shown by)
        let x = ParameterTrace(name: source.shownName(sampledX.name), runs: sampledX.runs)
        let y = ParameterTrace(name: source.shownName(sampledY.name), runs: sampledY.runs)
        return {
            let made = JointDistribution.make(x: x, y: y, burninFraction: burnin)
            return { [weak self] in
                self?.picture.joint = made
                self?.captionLabel.stringValue = made.caption
            }
        }
    }
}

/// Several parameters of a Number Set Summary side by side.
final class ComparisonWindowController: SamplePlotWindowController {

    let parameters: [String]
    let picture = ComparisonView()
    let modeControl = NSSegmentedControl(labels: ["Intervals", "Densities"], trackingMode: .selectOne, target: nil, action: nil)

    override var plotView: NSView { return picture }
    override var controls: [NSView] { return [modeControl] }
    override var exportName: String { return "comparison" }

    var mode: ComparisonView.Mode {
        get { return picture.mode }
        set {
            picture.mode = newValue
            modeControl.selectedSegment = newValue.rawValue
            showCaption()
        }
    }

    /// The caption says what the plot that is showing is made of.
    private func showCaption() {
        captionLabel.stringValue = picture.comparison.caption(densities: picture.mode == .densities)
    }

    init(tool: NumberSetSummary, parameters: [String]) {
        self.parameters = parameters
        super.init(tool: tool, title: "\(parameters.count) parameters compared", size: NSSize(width: 640, height: min(CGFloat(parameters.count) * ComparisonView.rowHeight + 200, 640)))
        modeControl.target = self
        modeControl.action = #selector(modeChosen(_:))
        modeControl.selectedSegment = 0
        build(scrolls: true)
    }

    required init?(coder: NSCoder) {
        fatalError("made in code")
    }

    @objc func modeChosen(_ sender: Any?) {
        picture.mode = ComparisonView.Mode(rawValue: modeControl.selectedSegment) ?? .intervals
        showCaption()
    }

    override func makeJob() -> (() -> (() -> Void))? {
        guard let source = tool.source else { return nil }
        let passed = source.passedTraces
        let traces = parameters.compactMap { name in passed.first { $0.name == name } }.map { ParameterTrace(name: source.shownName($0.name), runs: $0.runs) }
        let burnin = source.burninFraction, kind = tool.intervalKind, level = tool.intervalLevel
        return {
            let made = ParameterComparison.make(of: traces, burninFraction: burnin, intervalKind: kind, intervalLevel: level)
            return { [weak self] in
                self?.picture.comparison = made
                self?.showCaption()
            }
        }
    }
}
