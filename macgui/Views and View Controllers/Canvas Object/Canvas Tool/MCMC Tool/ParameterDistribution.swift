//
//  ParameterDistribution.swift
//  macgui
//
//  The distribution of one sampled parameter, as a picture: what a line of
//  the Number Set Summary sums up in a few numbers, drawn. How it is drawn
//  depends on the kind of number the parameter is: a density for a real
//  number (kept at or above zero for a positive one, and between 0 and 1 for a
//  probability), a bar for each value of a whole number, two bars for an
//  indicator. Under it, the samples in the order they were taken.
//

import Cocoa
import UniformTypeIdentifiers

// MARK: - The kind of number a parameter is

enum ParameterKind: String {
    /// Any real number.
    case real
    /// A real number that is not negative: a rate, a length.
    case positive
    /// A number between 0 and 1: a probability, an element of a simplex.
    case probability
    /// A whole number.
    case integer
    /// A whole number that is not negative: a count.
    case natural
    /// 0 or 1: whether something is so.
    case indicator

    var isWhole: Bool { return self == .integer || self == .natural || self == .indicator }

    var title: String {
        switch self {
        case .real: return "real number"
        case .positive: return "positive real number"
        case .probability: return "probability"
        case .integer: return "integer"
        case .natural: return "natural number"
        case .indicator: return "indicator (0 or 1)"
        }
    }

    /// The kind of a variable of a model, by its type in Rev; nil if the type says nothing of it.
    init?(revType: String, isElementOfVector: Bool = false) {
        switch revType {
        case "Real": self = .real
        case "RealPos": self = .positive
        case "Probability", "Simplex": self = .probability
        case "Integer": self = .integer
        case "Natural", "IntegerPos": self = .natural
        case "Bool", "Boolean": self = .indicator
        default: return nil
        }
    }

    /// The kind the samples themselves suggest, when no model says what the parameter is.
    static func inferred(from values: [Double]) -> ParameterKind {
        guard let low = values.min(), let high = values.max() else { return .real }
        if values.allSatisfy({ $0 == $0.rounded() }) {
            if low >= 0 && high <= 1 { return .indicator }
            return low >= 0 ? .natural : .integer
        }
        return low >= 0 ? .positive : .real
    }
}

/// What a model says of a parameter, for drawing its distribution.
struct ParameterHint {
    var kind: ParameterKind?
    /// The prior probability of the value 1 of an indicator, or of the fixed value of a
    /// parameter that is at a fixed value with some probability (a reversible-jump mixture).
    var priorProbability: Double?
}

// MARK: - The distribution, worked out

/// The distribution of the samples of one parameter, ready to be drawn. It is worked out from a
/// snapshot of the samples, away from the main thread.
struct ParameterDistribution {

    var name = ""
    var kind = ParameterKind.real
    /// Whether every sample has the same value.
    var isConstant = false
    /// How many samples it is of (without the burn-in), and of how many runs.
    var count = 0
    var runCount = 0
    var mean = Double.nan
    var median = Double.nan
    /// The credible interval, and what it is called ("95% HPD").
    var lower = Double.nan
    var upper = Double.nan
    var intervalName = ""

    /// The range of values the picture covers.
    var low = 0.0
    var high = 1.0

    /// For a real number: the histogram, as densities, and the smoothed density, of all runs
    /// together and of each run. They are of the samples that are not at the fixed value.
    var bins: [(lower: Double, upper: Double, density: Double)] = []
    var curve: [(x: Double, y: Double)] = []
    var runCurves: [[(x: Double, y: Double)]] = []

    /// For a whole number: the share of the samples at each value (or in each stretch of values,
    /// if there are too many values for a bar each).
    var bars: [(lower: Double, upper: Double, probability: Double)] = []

    /// A value that a share of the samples is exactly at (a rate that a reversible jump sets to
    /// zero): the value and the share.
    var pointMass: (value: Double, probability: Double)?

    /// The prior probability of the value 1 of an indicator, or of the fixed value; and the Bayes
    /// factor in its favour that the samples give, if both can be said.
    var priorProbability: Double?
    var bayesFactor: Double?

    /// The samples in the order they were taken, run by run, with their burn-in: thinned for
    /// drawing, each point with its place in its run (from 0).
    var traces: [[(index: Int, value: Double)]] = []
    var runLengths: [Int] = []
    var burninLengths: [Int] = []

    // MARK: Working it out

    /// - Parameters:
    ///   - samples: the samples of the parameter, with their burn-in.
    ///   - run: the run to draw (from 1), or nil for all runs together.
    static func make(of samples: ParameterTrace, burninFraction: Double, run: Int? = nil, hint: ParameterHint = ParameterHint(),
                     intervalKind: NumberSetSummary.IntervalKind = .highestDensity, intervalLevel: Double = 0.95) -> ParameterDistribution {
        var result = ParameterDistribution()
        result.name = samples.name
        let all = run.map { $0 >= 1 && $0 <= samples.runs.count ? [samples.runs[$0 - 1]] : [] } ?? samples.runs
        let fraction = min(max(burninFraction, 0), 1)
        result.runLengths = all.map { $0.count }
        result.burninLengths = all.map { Int((Double($0.count) * fraction).rounded(.down)) }
        let kept = zip(all, result.burninLengths).map { Array($0.dropFirst($1)) }
        let values = kept.flatMap { $0 }
        result.runCount = all.count
        result.count = values.count
        result.traces = all.map(thinned)
        result.intervalName = String(format: "%.0f%% %@", intervalLevel * 100, intervalKind == .highestDensity ? "HPD" : "CI")
        result.priorProbability = hint.priorProbability
        guard !values.isEmpty, let least = values.min(), let most = values.max() else { return result }
        let used = ParameterTrace(name: samples.name, runs: kept)
        result.mean = used.mean
        result.median = used.median
        let interval = intervalKind == .highestDensity ? used.highestDensityInterval(level: intervalLevel) : used.equalTailedInterval(level: intervalLevel)
        result.lower = interval.lower
        result.upper = interval.upper
        result.kind = hint.kind ?? ParameterKind.inferred(from: values)
        result.isConstant = least == most
        // The samples have the last word on whether the parameter is whole. One that the model calls
        // a real number or a probability, but that is only ever 0 or 1 (whether the model is the
        // reversible one, worked out from an indicator), is drawn as an indicator: two bars. One
        // that is only ever a whole number is drawn with a bar for each value. And one that was
        // said to be whole but has other samples is drawn as the real number it is.
        let allWhole = values.allSatisfy { $0 == $0.rounded() }
        if allWhole, !result.kind.isWhole {
            result.kind = ParameterKind.inferred(from: values)
        } else if !allWhole, result.kind.isWhole {
            result.kind = least >= 0 ? .positive : .real
        }

        if result.kind.isWhole {
            result.makeBars(values, least: least, most: most)
            if result.kind == .indicator, let prior = hint.priorProbability, prior > 0, prior < 1 {
                let posterior = Double(values.filter { $0 == 1 }.count) / Double(values.count)
                if posterior > 0, posterior < 1 { result.bayesFactor = (posterior / (1 - posterior)) / (prior / (1 - prior)) }
            }
            return result
        }

        // a value that many of the samples are exactly at
        var rest = values
        var counts: [Double: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        if let commonest = counts.max(by: { $0.value < $1.value }), commonest.value >= 5, commonest.value < values.count,
           Double(commonest.value) / Double(values.count) >= 0.02 {
            let share = Double(commonest.value) / Double(values.count)
            result.pointMass = (commonest.key, share)
            rest = values.filter { $0 != commonest.key }
            if let prior = hint.priorProbability, prior > 0, prior < 1 {
                result.bayesFactor = (share / (1 - share)) / (prior / (1 - prior))
            }
        }
        result.makeDensity(rest, runs: kept.map { run in result.pointMass.map { mass in run.filter { $0 != mass.value } } ?? run }, all: values)
        return result
    }

    /// A bar for each value; or, of more than sixty values, for each of sixty stretches of them.
    private mutating func makeBars(_ values: [Double], least: Double, most: Double) {
        let total = Double(values.count)
        var from = least, to = most
        if kind == .indicator { from = 0; to = 1 }
        let span = Int(to - from) + 1
        let width = max(Int((Double(span) / 60).rounded(.up)), 1)
        let barCount = Int((Double(span) / Double(width)).rounded(.up))
        var counts = Array(repeating: 0, count: barCount)
        for value in values { counts[min(Int(value - from) / width, barCount - 1)] += 1 }
        bars = counts.enumerated().map { index, count in
            let start = from + Double(index * width)
            return (start, start + Double(width) - 1, Double(count) / total)
        }
        low = from - 0.5
        high = from + Double(barCount * width) - 0.5
    }

    /// The histogram and the smoothed density of the samples that are not at a fixed value.
    private mutating func makeDensity(_ values: [Double], runs: [[Double]], all: [Double]) {
        let sorted = values.sorted()
        guard let least = sorted.first, let most = sorted.last else { return }
        let floor: Double? = kind == .positive || kind == .probability ? 0 : nil
        let ceiling: Double? = kind == .probability ? 1 : nil
        let share = 1 - (pointMass?.probability ?? 0)       // of all the samples, those that are drawn as a density
        guard most > least else {
            // (all at one value besides the fixed one: a bar there)
            let half = max(abs(least) * 0.01, 1e-9)
            bins = [(least - half, least + half, share / (2 * half))]
            low = min(least - 5 * half, pointMass?.value ?? least)
            high = max(least + 5 * half, pointMass?.value ?? least)
            return
        }
        func quantile(_ p: Double) -> Double {
            let position = p * Double(sorted.count - 1)
            let below = Int(position.rounded(.down)), above = min(below + 1, sorted.count - 1)
            return sorted[below] + (sorted[above] - sorted[below]) * (position - Double(below))
        }
        let n = Double(sorted.count)
        let mean = sorted.reduce(0, +) / n
        let deviation = (sorted.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / max(n - 1, 1)).squareRoot()
        let spread = quantile(0.75) - quantile(0.25)
        // how wide a sample is smeared (Silverman's rule)
        var bandwidth = 0.9 * min(deviation, spread > 0 ? spread / 1.34 : deviation) * pow(n, -0.2)
        if !(bandwidth > 0) { bandwidth = (most - least) / 50 }

        // the range of the picture: a little beyond the samples, and not beyond what the number can be
        var from = least - 3 * bandwidth, to = most + 3 * bandwidth
        if let floor = floor { from = max(from, floor) }
        if let ceiling = ceiling { to = min(to, ceiling) }
        if let mass = pointMass?.value { from = min(from, mass); to = max(to, mass) }
        if kind == .probability { from = 0; to = 1 }
        low = from
        high = to

        // the histogram (as many bars as Freedman and Diaconis would have, between 12 and 60)
        var binWidth = spread > 0 ? 2 * spread * pow(n, -1.0 / 3.0) : (most - least) / 20
        var binCount = Int(((most - least) / max(binWidth, 1e-300)).rounded(.up))
        binCount = min(max(binCount, 12), 60)
        binWidth = (most - least) / Double(binCount)
        var counts = Array(repeating: 0, count: binCount)
        for value in sorted { counts[min(Int((value - least) / binWidth), binCount - 1)] += 1 }
        bins = counts.enumerated().map { index, count in
            (least + Double(index) * binWidth, least + Double(index + 1) * binWidth, share * Double(count) / (n * binWidth))
        }

        // the smoothed density, on a grid; each run on the same grid, so that the runs can be compared
        let points = 240
        let step = (to - from) / Double(points - 1)
        func density(of samples: [Double], weight: Double) -> [(x: Double, y: Double)] {
            guard !samples.isEmpty else { return [] }
            // the samples are counted in fine cells first, so that many samples cost no more than few
            let reach = 4 * bandwidth
            let cellStart = from - reach, cells = 1024
            let cellWidth = (to + reach - cellStart) / Double(cells)
            var filled = Array(repeating: 0.0, count: cells)
            for value in samples {
                let cell = Int((value - cellStart) / cellWidth)
                if cell >= 0 && cell < cells { filled[cell] += 1 }
            }
            let norm = weight / (Double(samples.count) * bandwidth * (2 * Double.pi).squareRoot())
            func at(_ x: Double) -> Double {
                let first = max(Int((x - reach - cellStart) / cellWidth), 0), last = min(Int((x + reach - cellStart) / cellWidth), cells - 1)
                guard first <= last else { return 0 }
                var sum = 0.0
                for cell in first...last where filled[cell] > 0 {
                    let z = (x - (cellStart + (Double(cell) + 0.5) * cellWidth)) / bandwidth
                    sum += filled[cell] * exp(-0.5 * z * z)
                }
                return sum * norm
            }
            return (0..<points).map { index -> (x: Double, y: Double) in
                let x = from + Double(index) * step
                // what would be smeared past the end of what the number can be is put back inside
                var y = at(x)
                if let floor = floor { y += at(2 * floor - x) }
                if let ceiling = ceiling { y += at(2 * ceiling - x) }
                return (x, y)
            }
        }
        curve = density(of: sorted, weight: share)
        if runs.count > 1 { runCurves = runs.map { density(of: $0, weight: share) } }
    }

    /// The samples of a run, few enough to draw: of each stretch of them the smallest and the
    /// largest, so that the picture keeps how far they range.
    private static func thinned(_ run: [Double]) -> [(index: Int, value: Double)] {
        let limit = 600
        guard run.count > 2 * limit else { return run.enumerated().map { ($0.offset, $0.element) } }
        var points: [(index: Int, value: Double)] = []
        let stretch = Double(run.count) / Double(limit)
        for piece in 0..<limit {
            let start = Int(Double(piece) * stretch), end = min(Int(Double(piece + 1) * stretch), run.count)
            guard start < end else { continue }
            var least = start, most = start
            for index in start..<end {
                if run[index] < run[least] { least = index }
                if run[index] > run[most] { most = index }
            }
            for index in [least, most].sorted() where points.last?.index != index { points.append((index, run[index])) }
        }
        return points
    }

    // MARK: Saying it

    static func format(_ value: Double, digits: Int = 4) -> String {
        return value.isNaN ? "–" : String(format: "%.\(digits)g", value)
    }

    /// The distribution in a line or two of words, under the picture.
    var caption: String {
        guard count > 0 else { return "No samples yet." }
        var text = "\(count) samples\(runCount > 1 ? " of \(runCount) runs" : "") (\(kind.title))."
        if isConstant { return text + " Every sample is \(ParameterDistribution.format(mean)): the parameter did not change." }
        if kind == .indicator {
            let one = bars.last?.probability ?? 0
            text += String(format: " Posterior probability of 1: %.3f; of 0: %.3f.", one, 1 - one)
        } else {
            text += " Mean \(ParameterDistribution.format(mean)), median \(ParameterDistribution.format(median)), "
                + "\(intervalName) \(ParameterDistribution.format(lower)) to \(ParameterDistribution.format(upper))."
        }
        if let mass = pointMass {
            text += String(format: " %.1f%% of the samples are exactly %@.", mass.probability * 100, ParameterDistribution.format(mass.value))
        }
        if let prior = priorProbability {
            let what = kind == .indicator ? "1" : (pointMass.map { ParameterDistribution.format($0.value) } ?? "the fixed value")
            text += String(format: " Prior probability of %@: %.3f.", what, prior)
            if let factor = bayesFactor {
                text += factor >= 1 ? String(format: " Bayes factor %.3g in favour of %@.", factor, what)
                                    : String(format: " Bayes factor %.3g against %@.", 1 / factor, what)
            }
        }
        return text
    }
}

// MARK: - The picture

/// Draws a distribution: the density or the bars above, the samples in the order they were taken below.
final class ParameterDistributionView: NSView {

    var distribution = ParameterDistribution() {
        didSet { needsDisplay = true }
    }

    /// The colours of the runs, in turn.
    static let runColors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemRed, .systemTeal, .systemBrown, .systemPink]

    override var isFlipped: Bool { return false }

    private let font = NSFont.systemFont(ofSize: 10)
    private var textAttributes: [NSAttributedString.Key: Any] {
        return [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
    }

    /// Round numbers to mark an axis with: about `wanted` of them between two values.
    static func ticks(from low: Double, to high: Double, wanted: Int = 6) -> [Double] {
        guard high > low, low.isFinite, high.isFinite else { return [] }
        let rough = (high - low) / Double(max(wanted, 1))
        let magnitude = pow(10, (log10(rough)).rounded(.down))
        let step = [1.0, 2.0, 5.0, 10.0].map { $0 * magnitude }.first { $0 >= rough } ?? rough
        var ticks: [Double] = []
        var value = (low / step).rounded(.up) * step
        while value <= high + step * 1e-9 && ticks.count < 50 {
            // (as the number is written: 0.6, not the 0.6000000000000001 that adding steps gives)
            ticks.append(abs(value) < step * 1e-9 ? 0 : (Double(String(format: "%.12g", value)) ?? value))
            value += step
        }
        return ticks
    }

    private func draw(_ text: String, at point: NSPoint, align: NSTextAlignment = .center, color: NSColor? = nil) {
        var attributes = textAttributes
        if let color = color { attributes[.foregroundColor] = color }
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        var origin = point
        if align == .center { origin.x -= size.width / 2 } else if align == .right { origin.x -= size.width }
        string.draw(at: origin)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let d = distribution
        guard d.count > 0 else {
            draw("No samples yet", at: NSPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        // the trace takes the lower quarter (if the view is tall enough), the distribution the rest
        let hasTrace = bounds.height >= 220 && d.traces.contains { $0.count > 1 }
        let traceHeight = hasTrace ? max((bounds.height * 0.24).rounded(), 60) : 0
        let left: CGFloat = 54, right: CGFloat = 16
        let plot = NSRect(x: left, y: traceHeight + 34, width: bounds.width - left - right, height: bounds.height - traceHeight - 34 - 16)
        guard plot.width > 40, plot.height > 40 else { return }
        if d.kind.isWhole { drawBars(d, in: plot) } else { drawDensity(d, in: plot) }
        if hasTrace {
            drawTrace(d, in: NSRect(x: left, y: 22, width: plot.width, height: traceHeight - 24))
        }
    }

    private func frame(_ rect: NSRect) {
        NSColor.separatorColor.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        path.lineWidth = 1
        path.stroke()
    }

    /// The marks along the bottom of a plot, and the lines up the side.
    private func drawAxes(in rect: NSRect, low: Double, high: Double, top: Double, x: (Double) -> CGFloat, y: (Double) -> CGFloat, wholeNumbers: Bool = false) {
        frame(rect)
        var marks = ParameterDistributionView.ticks(from: low, to: high, wanted: max(Int(rect.width / 80), 2))
        if wholeNumbers { marks = marks.filter { $0 == $0.rounded() } }
        for mark in marks {
            let at = x(mark)
            NSColor.separatorColor.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: at, y: rect.minY), to: NSPoint(x: at, y: rect.minY - 4))
            draw(ParameterDistribution.format(mark), at: NSPoint(x: at, y: rect.minY - 17))
        }
        for mark in ParameterDistributionView.ticks(from: 0, to: top, wanted: max(Int(rect.height / 50), 2)) {
            let at = y(mark)
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: at), to: NSPoint(x: rect.maxX, y: at))
            draw(ParameterDistribution.format(mark, digits: 3), at: NSPoint(x: rect.minX - 6, y: at - 6), align: .right)
        }
    }

    /// The mean and the median, as lines across the plot with their names at the top.
    private func drawCentre(_ d: ParameterDistribution, in rect: NSRect, x: (Double) -> CGFloat) {
        for (value, name, dashed) in [(d.mean, "mean", false), (d.median, "median", true)] where value.isFinite {
            let at = x(value)
            guard at >= rect.minX - 0.5, at <= rect.maxX + 0.5 else { continue }
            let line = NSBezierPath()
            line.move(to: NSPoint(x: at, y: rect.minY))
            line.line(to: NSPoint(x: at, y: rect.maxY))
            if dashed { line.setLineDash([4, 3], count: 2, phase: 0) }
            line.lineWidth = 1
            NSColor.labelColor.withAlphaComponent(0.7).setStroke()
            line.stroke()
            // (the two names are kept apart where the lines are close together)
            let leftOfOther = dashed ? d.median < d.mean : d.mean <= d.median
            draw(name, at: NSPoint(x: at + (leftOfOther ? -3 : 3), y: rect.maxY - 12), align: leftOfOther ? .right : .left, color: .labelColor)
        }
    }

    private func drawDensity(_ d: ParameterDistribution, in rect: NSRect) {
        // a share of the samples at one value is drawn as a bar of its own, at the left
        var plot = rect
        if let mass = d.pointMass {
            let width = min(max(rect.width * 0.14, 46), 90)
            let box = NSRect(x: rect.minX, y: rect.minY, width: width - 26, height: rect.height)
            plot = NSRect(x: rect.minX + width, y: rect.minY, width: rect.width - width, height: rect.height)
            frame(box)
            let bar = NSRect(x: box.minX + 6, y: box.minY, width: box.width - 12, height: box.height * CGFloat(mass.probability))
            NSColor.systemGray.withAlphaComponent(0.55).setFill()
            bar.fill()
            draw(String(format: "%.1f%%", mass.probability * 100), at: NSPoint(x: box.midX, y: min(bar.maxY + 3, box.maxY - 12)), color: .labelColor)
            draw("= " + ParameterDistribution.format(mass.value), at: NSPoint(x: box.midX, y: box.minY - 17))
            draw("1", at: NSPoint(x: box.minX - 6, y: box.maxY - 6), align: .right)
        }
        let top = max(d.bins.map { $0.density }.max() ?? 0, d.curve.map { $0.y }.max() ?? 0, (d.runCurves.flatMap { $0 }.map { $0.y }.max() ?? 0) * 0.999) * 1.08
        guard top > 0, d.high > d.low else { return }
        let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - d.low) / (d.high - d.low)) * plot.width }
        let y: (Double) -> CGFloat = { plot.minY + CGFloat($0 / top) * plot.height }
        drawAxes(in: plot, low: d.low, high: d.high, top: top, x: x, y: y)

        // the histogram, pale
        NSColor.systemBlue.withAlphaComponent(0.18).setFill()
        for bin in d.bins {
            NSRect(x: x(bin.lower), y: plot.minY, width: max(x(bin.upper) - x(bin.lower) - 0.5, 0.5), height: y(bin.density) - plot.minY).fill()
        }
        // the credible interval, shaded under the curve
        if !d.curve.isEmpty, d.lower.isFinite, d.upper.isFinite, d.upper > d.lower {
            let inside = d.curve.filter { $0.x >= d.lower && $0.x <= d.upper }
            if let first = inside.first, let last = inside.last {
                let area = NSBezierPath()
                area.move(to: NSPoint(x: x(first.x), y: plot.minY))
                for point in inside { area.line(to: NSPoint(x: x(point.x), y: y(point.y))) }
                area.line(to: NSPoint(x: x(last.x), y: plot.minY))
                area.close()
                NSColor.systemBlue.withAlphaComponent(0.28).setFill()
                area.fill()
            }
        }
        // each run, thin; all together, bold
        func stroke(_ points: [(x: Double, y: Double)], color: NSColor, width: CGFloat) {
            guard points.count > 1 else { return }
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(points[0].x), y: y(points[0].y)))
            for point in points.dropFirst() { path.line(to: NSPoint(x: x(point.x), y: y(point.y))) }
            path.lineWidth = width
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
        for (index, run) in d.runCurves.enumerated() {
            stroke(run, color: ParameterDistributionView.runColors[index % ParameterDistributionView.runColors.count].withAlphaComponent(0.8), width: 1)
        }
        stroke(d.curve, color: d.runCurves.isEmpty ? .systemBlue : .labelColor, width: 2)
        drawCentre(d, in: plot, x: x)
    }

    private func drawBars(_ d: ParameterDistribution, in rect: NSRect) {
        // (room above the tallest bar for its number, and above that for the names of the mean and the median)
        let top = (d.bars.map { $0.probability }.max() ?? 0) * (d.kind == .indicator ? 1.12 : 1.3)
        guard top > 0, d.high > d.low else { return }
        let x: (Double) -> CGFloat = { rect.minX + CGFloat(($0 - d.low) / (d.high - d.low)) * rect.width }
        let y: (Double) -> CGFloat = { rect.minY + CGFloat($0 / top) * rect.height }
        drawAxes(in: rect, low: d.low, high: d.high, top: top, x: x, y: y, wholeNumbers: true)
        for bar in d.bars where bar.probability > 0 {
            let from = x(bar.lower - 0.5), to = x(bar.upper + 0.5)
            let gap = d.bars.count <= 3 ? (to - from) * 0.22 : min((to - from) * 0.12, 6)
            let box = NSRect(x: from + gap, y: rect.minY, width: max(to - from - 2 * gap, 1), height: y(bar.probability) - rect.minY)
            // the values of the credible interval are drawn stronger
            let inside = d.kind != .indicator && bar.upper >= d.lower && bar.lower <= d.upper
            NSColor.systemBlue.withAlphaComponent(d.kind == .indicator || inside ? 0.6 : 0.25).setFill()
            box.fill()
            if d.bars.count <= 12 {
                draw(String(format: "%.3f", bar.probability), at: NSPoint(x: box.midX, y: min(box.maxY + 3, rect.maxY - 12)), color: .labelColor)
            }
        }
        if d.kind != .indicator { drawCentre(d, in: rect, x: x) }
    }

    private func drawTrace(_ d: ParameterDistribution, in rect: NSRect) {
        let values = d.traces.flatMap { $0 }.map { $0.value }
        guard var low = values.min(), var high = values.max(), let longest = d.runLengths.max(), longest > 1 else { return }
        if high == low { high += 1; low -= 1 }
        let pad = (high - low) * 0.05
        low -= pad
        high += pad
        let x: (Int) -> CGFloat = { rect.minX + CGFloat($0) / CGFloat(longest - 1) * rect.width }
        let y: (Double) -> CGFloat = { rect.minY + CGFloat(($0 - low) / (high - low)) * rect.height }
        frame(rect)
        // the burn-in of the longest run, greyed
        if let burnin = d.burninLengths.max(), burnin > 0 {
            NSColor.systemGray.withAlphaComponent(0.16).setFill()
            NSRect(x: rect.minX, y: rect.minY, width: x(burnin) - rect.minX, height: rect.height).fill()
            draw("burn-in", at: NSPoint(x: rect.minX + 4, y: rect.maxY - 13), align: .left)
        }
        for (index, run) in d.traces.enumerated() where run.count > 1 {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(run[0].index), y: y(run[0].value)))
            for point in run.dropFirst() { path.line(to: NSPoint(x: x(point.index), y: y(point.value))) }
            path.lineWidth = 0.8
            ParameterDistributionView.runColors[index % ParameterDistributionView.runColors.count].withAlphaComponent(0.85).setStroke()
            path.stroke()
        }
        draw(ParameterDistribution.format(high - pad, digits: 3), at: NSPoint(x: rect.minX - 6, y: rect.maxY - 10), align: .right)
        draw(ParameterDistribution.format(low + pad, digits: 3), at: NSPoint(x: rect.minX - 6, y: rect.minY - 2), align: .right)
        draw("1", at: NSPoint(x: rect.minX, y: rect.minY - 15), align: .left)
        draw("sample \(longest)", at: NSPoint(x: rect.maxX, y: rect.minY - 15), align: .right)
    }
}

// MARK: - The window

/// The window of the distribution of one parameter of a Number Set Summary: opened by
/// double-clicking its line. It follows the samples as a chain that is running adds to them.
final class ParameterDistributionWindowController: NSWindowController {

    let tool: NumberSetSummary
    let parameter: String
    /// The run the picture is of (from 1), or nil for all runs together.
    let run: Int?
    let picture = ParameterDistributionView()
    private let captionLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var hint = ParameterHint()

    init(tool: NumberSetSummary, parameter: String, run: Int?) {
        self.tool = tool
        self.parameter = parameter
        self.run = run
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = parameter + (run.map { " (run \($0))" } ?? "") + ": distribution"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 380, height: 300)
        super.init(window: window)

        captionLabel.textColor = .secondaryLabelColor
        captionLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        captionLabel.isSelectable = true
        let copy = NSButton(title: "Copy Picture", target: self, action: #selector(copyPicture(_:)))
        let export = NSButton(title: "Export PDF…", target: self, action: #selector(exportPicture(_:)))
        let buttons = NSStackView(views: [copy, export])
        buttons.orientation = .horizontal
        let stack = NSStackView(views: [picture, captionLabel, buttons])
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
        window.contentView = content
        window.center()
        hint = tool.hint(for: parameter)
        NotificationCenter.default.addObserver(self, selector: #selector(sourceMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("ParameterDistributionWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// What the picture is made of, as it is now; nil if the parameter has no samples.
    private func snapshot() -> (samples: ParameterTrace, burnin: Double, kind: NumberSetSummary.IntervalKind, level: Double)? {
        guard let source = tool.source, let samples = source.traces.first(where: { $0.name == parameter }) else { return nil }
        return (samples, source.burninFraction, tool.intervalKind, tool.intervalLevel)
    }

    private func show(_ distribution: ParameterDistribution) {
        picture.distribution = distribution
        captionLabel.stringValue = distribution.caption
    }

    /// Work the distribution out now, and show it.
    func reload() {
        guard let now = snapshot() else {
            show(ParameterDistribution())
            return
        }
        show(ParameterDistribution.make(of: now.samples, burninFraction: now.burnin, run: run, hint: hint, intervalKind: now.kind, intervalLevel: now.level))
    }

    /// Works the distribution out in the background as samples arrive.
    private(set) lazy var refresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.makeJob = { [weak self] in
            guard let self = self, self.window?.isVisible == true, let now = self.snapshot() else { return nil }
            let run = self.run, hint = self.hint
            return {
                let made = ParameterDistribution.make(of: now.samples, burninFraction: now.burnin, run: run, hint: hint, intervalKind: now.kind, intervalLevel: now.level)
                return { [weak self] in self?.show(made) }
            }
        }
        return refresher
    }()

    @objc private func sourceMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        refresher.request()
    }

    /// The picture as a PDF, as it is drawn now.
    var pictureAsPDF: Data {
        return picture.dataWithPDF(inside: picture.bounds)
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
        panel.nameFieldStringValue = parameter.replacingOccurrences(of: "/", with: "_") + ".pdf"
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

// MARK: - What the model says of a parameter

extension NumberSetSummary {

    /// The Model Tool whose analysis gave the samples: the model of the MCMC Tool connected to the Number Set.
    var sampledModel: Model? {
        guard let source = source else { return nil }
        for connection in analysis.arrows where connection.to === source {
            if let chain = connection.from as? MCMC, let model = chain.model { return model }
        }
        return nil
    }

    /// What the model says of a parameter of the samples, by its name ("alpha", "pi[2]"): the
    /// kind of number it is, and for an indicator or a reversible-jump mixture the prior
    /// probability the model gives. Empty if there is no model to ask, or it has no such variable.
    func hint(for parameter: String) -> ParameterHint {
        guard let model = sampledModel else { return ParameterHint() }
        let base = parameter.firstIndex(of: "[").map { String(parameter[..<$0]) } ?? parameter
        guard let node = model.nodes.first(where: { ($0.parameterName.map { ModelRevGenerator.identifier(from: $0) } ?? "") == base }) else {
            return ParameterHint()
        }
        var hint = ParameterHint()
        hint.kind = ParameterKind(revType: node.node.type)
        let distribution = node.distribution?.revName ?? ""
        func number(_ name: String) -> Double? {
            guard let parameters = node.distribution?.parameters, let index = parameters.firstIndex(where: { $0.name == name }),
                  index < node.distributionParameters.count else { return nil }
            switch node.distributionParameters[index] {
            case let value as NSNumber: return value.doubleValue
            case let value as Double: return value
            case let constant as ModelNode where constant.nodeType == .constant:
                if let value = constant.constantValue as? NSNumber { return value.doubleValue }
                if let bundle = constant.constantValue as? TypeBundle { return (bundle.value as? NSNumber)?.doubleValue ?? Double(bundle.valueString) }
                return nil
            case let literal as RevLiteral: return Double(literal.text)
            default: return nil
            }
        }
        if distribution == "dnBernoulli" {
            hint.kind = .indicator
            hint.priorProbability = number("p")
        } else if distribution == "dnReversibleJumpMixture" || distribution == "dnRJMixture" {
            hint.priorProbability = number("p")
        }
        if let prior = hint.priorProbability, !(prior > 0 && prior < 1) { hint.priorProbability = nil }
        return hint
    }
}
