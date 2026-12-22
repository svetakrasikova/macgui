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

/// The prior a model gives a parameter, where it is one of the usual distributions with numbers
/// for its parameters: drawn behind the posterior, to show what the data added.
enum PriorDensity: Equatable {
    case exponential(rate: Double, offset: Double)
    case uniform(lower: Double, upper: Double)
    case gamma(shape: Double, rate: Double)
    case lognormal(mean: Double, sd: Double)
    case normal(mean: Double, sd: Double)
    case beta(alpha: Double, beta: Double)

    func density(at x: Double) -> Double {
        switch self {
        case .exponential(let rate, let offset):
            return x >= offset && rate > 0 ? rate * exp(-rate * (x - offset)) : 0
        case .uniform(let lower, let upper):
            return x >= lower && x <= upper && upper > lower ? 1 / (upper - lower) : 0
        case .gamma(let shape, let rate):
            guard x > 0, shape > 0, rate > 0 else { return 0 }
            let kernel: Double = (shape - 1) * log(x) - rate * x
            let constant: Double = shape * log(rate) - lgamma(shape)
            return exp(kernel + constant)
        case .lognormal(let mean, let sd):
            guard x > 0, sd > 0 else { return 0 }
            let z = (log(x) - mean) / sd
            return exp(-0.5 * z * z) / (x * sd * (2 * Double.pi).squareRoot())
        case .normal(let mean, let sd):
            guard sd > 0 else { return 0 }
            let z = (x - mean) / sd
            return exp(-0.5 * z * z) / (sd * (2 * Double.pi).squareRoot())
        case .beta(let a, let b):
            guard x > 0, x < 1, a > 0, b > 0 else { return 0 }
            let kernel: Double = (a - 1) * log(x) + (b - 1) * log(1 - x)
            let constant: Double = lgamma(a + b) - lgamma(a) - lgamma(b)
            return exp(kernel + constant)
        }
    }

    /// The logarithm of the density: it stays a number far out where the density itself is too
    /// small to be written. Minus infinity where the parameter cannot be.
    func logDensity(at x: Double) -> Double {
        let halfLogTwoPi: Double = 0.5 * log(2 * Double.pi)
        switch self {
        case .exponential(let rate, let offset):
            return x >= offset && rate > 0 ? log(rate) - rate * (x - offset) : -.infinity
        case .uniform(let lower, let upper):
            return x >= lower && x <= upper && upper > lower ? -log(upper - lower) : -.infinity
        case .gamma(let shape, let rate):
            guard x > 0, shape > 0, rate > 0 else { return -.infinity }
            let kernel: Double = (shape - 1) * log(x) - rate * x
            return kernel + shape * log(rate) - lgamma(shape)
        case .lognormal(let mean, let sd):
            guard x > 0, sd > 0 else { return -.infinity }
            let z = (log(x) - mean) / sd
            return -0.5 * z * z - log(x) - log(sd) - halfLogTwoPi
        case .normal(let mean, let sd):
            guard sd > 0 else { return -.infinity }
            let z = (x - mean) / sd
            return -0.5 * z * z - log(sd) - halfLogTwoPi
        case .beta(let a, let b):
            guard x > 0, x < 1, a > 0, b > 0 else { return -.infinity }
            let kernel: Double = (a - 1) * log(x) + (b - 1) * log(1 - x)
            return kernel + lgamma(a + b) - lgamma(a) - lgamma(b)
        }
    }

    var title: String {
        func n(_ value: Double) -> String { return ParameterDistribution.format(value) }
        switch self {
        case .exponential(let rate, let offset): return "Exponential(\(n(rate)))" + (offset != 0 ? " + \(n(offset))" : "")
        case .uniform(let lower, let upper): return "Uniform(\(n(lower)), \(n(upper)))"
        case .gamma(let shape, let rate): return "Gamma(\(n(shape)), \(n(rate)))"
        case .lognormal(let mean, let sd): return "Lognormal(\(n(mean)), \(n(sd)))"
        case .normal(let mean, let sd): return "Normal(\(n(mean)), \(n(sd)))"
        case .beta(let a, let b): return "Beta(\(n(a)), \(n(b)))"
        }
    }
}

/// What a model says of a parameter, for drawing its distribution.
struct ParameterHint {
    var kind: ParameterKind?
    /// The prior probability of the value 1 of an indicator, or of the fixed value of a
    /// parameter that is at a fixed value with some probability (a reversible-jump mixture).
    var priorProbability: Double?
    /// The prior density of the parameter, if the model gives it one that can be drawn.
    var prior: PriorDensity?
}

// MARK: - How far the posterior is from the prior

/// The Kullback-Leibler divergence of the posterior of one parameter from its prior, in nats:
/// how much the data changed what is known of the parameter. Zero if the posterior is the prior.
/// It is of the parameter alone (its marginal distribution), estimated from the samples.
struct PriorDivergence: Equatable {
    var value: Double
    /// Half the width of the range the divergence is in (95%), given how many independent
    /// samples the samples are worth; not a number if that cannot be said.
    var error = Double.nan

    var range: (lower: Double, upper: Double)? {
        return error.isFinite ? (max(value - error, 0), value + error) : nil
    }

    /// In words: "1.04 nats (0.98 to 1.10)".
    var text: String {
        let number = ParameterDistribution.format(value, digits: 3)
        guard let range = range else { return "\(number) nats" }
        return "\(number) nats (\(ParameterDistribution.format(range.lower, digits: 3)) to \(ParameterDistribution.format(range.upper, digits: 3)))"
    }

    /// The divergence of the samples of a parameter (without their burn-in) from the prior the
    /// model gives it; nil if the model gives none that can be used, or the samples do not allow it.
    ///
    /// For an indicator it is worked out from the share of the samples that are 1. For a real
    /// number it is the mean, over the samples, of the logarithm of the posterior density over
    /// the prior density. The prior density is known; the posterior density at a sample is
    /// taken from how close together the samples around it are (the spacing between the samples
    /// some places below and above it, as Vasicek does for the entropy), which needs no
    /// smoothing width and holds at the edge of what the parameter can be.
    /// The digamma function (the slope of the logarithm of the gamma function), for a positive number.
    static func digamma(_ x: Double) -> Double {
        var x = x, result = 0.0
        while x < 8 {
            result -= 1 / x
            x += 1
        }
        let inverse = 1 / (x * x)
        let tail: Double = 1.0 / 252 - inverse / 240
        let series: Double = inverse * (1.0 / 12 - inverse * (1.0 / 120 - inverse * tail))
        return result + log(x) - 0.5 / x - series
    }

    static func estimate(values: [Double], hint: ParameterHint, effectiveSampleSize: Double) -> PriorDivergence? {
        let count = values.count
        guard count > 0 else { return nil }
        let n = Double(count)
        let independent: Double = effectiveSampleSize.isFinite && effectiveSampleSize >= 1 ? min(effectiveSampleSize, n) : n

        if let prior = hint.priorProbability, prior > 0, prior < 1, values.allSatisfy({ $0 == 0 || $0 == 1 }) {
            let p = Double(values.filter { $0 == 1 }.count) / n
            func part(_ posterior: Double, _ prior: Double) -> Double { return posterior > 0 ? posterior * log(posterior / prior) : 0 }
            var result = PriorDivergence(value: part(p, prior) + part(1 - p, 1 - prior))
            if p > 0, p < 1 {
                // (how fast the divergence changes with the share, times how well the share is known)
                let slope: Double = log(p / prior) - log((1 - p) / (1 - prior))
                result.error = 1.96 * abs(slope) * (p * (1 - p) / independent).squareRoot()
            }
            return result
        }

        guard let prior = hint.prior, count >= 50 else { return nil }
        let sorted = values.sorted()
        // A chain that stays where it is when a move is refused repeats its samples: how many
        // times each value is there, on average. The spacing is then taken over more samples, and
        // counted as being between that many times fewer.
        var distinct = 1
        for index in 1..<count where sorted[index] != sorted[index - 1] { distinct += 1 }
        let repeats = n / Double(distinct)
        let reach = max(Int((repeats * pow(n / repeats, 1.0 / 3.0)).rounded()), 2)
        var terms: [Double] = []
        terms.reserveCapacity(count)
        for index in 0..<count {
            let logPrior = prior.logDensity(at: sorted[index])
            // (a sample where the prior has nothing: no divergence can be given)
            guard logPrior.isFinite else { return nil }
            // the samples some places below and above this one (fewer near the ends); further
            // out if those are all at one value
            var span = reach
            var below = max(index - span, 0), above = min(index + span, count - 1)
            while sorted[above] == sorted[below], below > 0 || above < count - 1 {
                span *= 2
                below = max(index - span, 0)
                above = min(index + span, count - 1)
            }
            let width = sorted[above] - sorted[below]
            guard width > 0 else { return nil }        // (the parameter did not change)
            // the logarithm of the share of the samples that is between them is, on average,
            // the digamma function of how many spacings there are, less the logarithm of how many samples
            let spacings = max(Double(above - below) / repeats, 1)
            let logPosterior: Double = digamma(spacings) + log(repeats) - log(n) - log(width)
            terms.append(logPosterior - logPrior)
        }
        let mean = terms.reduce(0, +) / n
        var squares = 0.0
        for term in terms { squares += (term - mean) * (term - mean) }
        let deviation = (squares / max(n - 1, 1)).squareRoot()
        return PriorDivergence(value: max(mean, 0), error: 1.96 * deviation / independent.squareRoot())
    }
}

// MARK: - The distribution, worked out

/// The distribution of the samples of one parameter, ready to be drawn. It is worked out from a
/// snapshot of the samples, away from the main thread.
/// The ends of the horizontal axis that are set by hand for a parameter, as values of the
/// parameter. An end that is not set is where the program puts it.
struct ParameterAxisLimits: Equatable {
    var from: Double?
    var to: Double?

    var isEmpty: Bool { return from == nil && to == nil }
}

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

    /// The range that just holds the samples that are drawn, as values of the parameter.
    var fitted: ParameterAxisLimits?
    /// The ends of the axis that were asked for.
    var limits = ParameterAxisLimits()

    /// The ends that were asked for, where they are along the picture; nil for an end that was
    /// not asked for or cannot be drawn (not positive, on a logarithmic axis).
    private var placedLimits: (from: Double?, to: Double?) {
        func place(_ value: Double?) -> Double? {
            guard let value = value, value.isFinite else { return nil }
            let at = position(value)
            return at.isFinite ? at : nil
        }
        return (place(limits.from), place(limits.to))
    }

    /// Put the ends of the picture where they were asked for, if that leaves a stretch to draw.
    private func applyingLimits(from: Double, to: Double) -> (from: Double, to: Double) {
        let asked = placedLimits
        let low = asked.from ?? from, high = asked.to ?? to
        return high > low ? (low, high) : (from, to)
    }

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
    /// factor in its favor that the samples give, if both can be said.
    var priorProbability: Double?
    var bayesFactor: Double?

    /// The prior density, on the same scale as the density of the samples, and what it is called.
    var priorCurve: [(x: Double, y: Double)] = []
    var priorTitle: String?

    /// How far the posterior of the parameter is from its prior, if the model gives a prior that says.
    var divergence: PriorDivergence?

    /// Whether the picture is of the logarithm (to base 10) of the parameter: its densities are
    /// then of that, and `low` and `high` too.
    var isLog = false

    /// Where a value is along the picture.
    func position(_ value: Double) -> Double {
        return isLog ? (value > 0 ? log10(value) : -.infinity) : value
    }

    /// How far each sample is tied to the ones before it: for each run, the correlation of the
    /// samples with those 0, 1, 2, ... places earlier.
    var autocorrelation: [[Double]] = []

    /// How the summary settled as each run went on: after each stretch of a run (without its
    /// burn-in), the mean of its samples so far and the interval that holds 95% of them.
    var running: [[(index: Int, mean: Double, lower: Double, upper: Double)]] = []

    /// How many independent samples the samples are worth.
    var effectiveSampleSize = Double.nan
    /// For an indicator: the range the posterior probability of 1 is in, given how few
    /// independent samples there may be (95%).
    var probabilityInterval: (lower: Double, upper: Double)?

    /// The samples in the order they were taken, run by run, with their burn-in: thinned for
    /// drawing, each point with its place in its run (from 0).
    var traces: [[(index: Int, value: Double)]] = []
    var runLengths: [Int] = []
    var burninLengths: [Int] = []

    // MARK: Working it out

    /// - Parameters:
    ///   - samples: the samples of the parameter, with their burn-in.
    ///   - run: the run to draw (from 1), or nil for all runs together.
    ///   - logScale: draw a positive parameter by its logarithm.
    static func make(of samples: ParameterTrace, burninFraction: Double, run: Int? = nil, hint: ParameterHint = ParameterHint(),
                     intervalKind: NumberSetSummary.IntervalKind = .highestDensity, intervalLevel: Double = 0.95,
                     logScale: Bool = false, limits: ParameterAxisLimits = ParameterAxisLimits()) -> ParameterDistribution {
        var result = ParameterDistribution()
        result.limits = limits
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

        result.effectiveSampleSize = used.effectiveSampleSize
        result.divergence = PriorDivergence.estimate(values: values, hint: hint, effectiveSampleSize: result.effectiveSampleSize)
        result.makeDiagnostics(kept)
        if result.kind.isWhole {
            result.makeBars(values, least: least, most: most)
            if result.kind == .indicator {
                let posterior = Double(values.filter { $0 == 1 }.count) / Double(values.count)
                if let prior = hint.priorProbability, prior > 0, prior < 1, posterior > 0, posterior < 1 {
                    result.bayesFactor = (posterior / (1 - posterior)) / (prior / (1 - prior))
                }
                // (samples that follow one another closely say less than as many independent ones would)
                if result.effectiveSampleSize >= 1, posterior > 0, posterior < 1 {
                    let error = 1.96 * (posterior * (1 - posterior) / result.effectiveSampleSize).squareRoot()
                    result.probabilityInterval = (max(posterior - error, 0), min(posterior + error, 1))
                }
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
        var runsOfRest = kept.map { run in result.pointMass.map { mass in run.filter { $0 != mass.value } } ?? run }
        // by its logarithm, if that is asked for and can be: the parameter is positive in every sample that is drawn
        if logScale, rest.allSatisfy({ $0 > 0 }) {
            result.isLog = true
            rest = rest.map { log10($0) }
            runsOfRest = runsOfRest.map { $0.map { log10($0) } }
        }
        result.makeDensity(rest, runs: runsOfRest)
        // the prior, on the grid of the density (of the logarithm, the density is that of the logarithm)
        if let prior = hint.prior, !result.curve.isEmpty {
            result.priorTitle = prior.title
            result.priorCurve = result.curve.map { point in
                if result.isLog {
                    let x = pow(10, point.x)
                    return (point.x, prior.density(at: x) * x * log(10))
                }
                return (point.x, prior.density(at: point.x))
            }
        }
        return result
    }

    /// The autocorrelation of each run, and how its mean and its spread settled as it went on.
    private mutating func makeDiagnostics(_ runs: [[Double]]) {
        autocorrelation = runs.map { run -> [Double] in
            let n = run.count
            guard n >= 10 else { return [] }
            let mean = run.reduce(0, +) / Double(n)
            let centered = run.map { $0 - mean }
            let variance = centered.reduce(0) { $0 + $1 * $1 } / Double(n)
            guard variance > 0 else { return [] }
            return (0...min(100, n / 3)).map { lag in
                var sum = 0.0
                for index in 0..<(n - lag) { sum += centered[index] * centered[index + lag] }
                return sum / Double(n) / variance
            }
        }
        running = runs.map { run -> [(index: Int, mean: Double, lower: Double, upper: Double)] in
            let n = run.count
            guard n >= 10 else { return [] }
            let stops = min(60, n)
            var points: [(index: Int, mean: Double, lower: Double, upper: Double)] = []
            var sum = 0.0, done = 0
            for stop in 1...stops {
                let end = Int((Double(stop) / Double(stops) * Double(n)).rounded())
                guard end > done else { continue }
                for index in done..<end { sum += run[index] }
                done = end
                // (the interval is of the samples so far, sorted: not asked of very long runs at every stop)
                var lower = Double.nan, upper = Double.nan
                if end >= 20, n <= 400_000 {
                    let sorted = run[..<end].sorted()
                    lower = sorted[Int(0.025 * Double(end - 1))]
                    upper = sorted[Int((0.975 * Double(end - 1)).rounded(.up))]
                }
                points.append((end, sum / Double(end), lower, upper))
            }
            return points
        }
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
        fitted = ParameterAxisLimits(from: least, to: most)
        // (an end that is asked for is put between two bars)
        let ends = applyingLimits(from: from - 0.5, to: from + Double(barCount * width) - 0.5)
        low = limits.from == nil ? ends.from : (ends.from + 0.5).rounded(.down) - 0.5
        high = limits.to == nil ? ends.to : (ends.to - 0.5).rounded(.up) + 0.5
    }

    /// The histogram and the smoothed density of the samples that are not at a fixed value.
    private mutating func makeDensity(_ values: [Double], runs: [[Double]]) {
        let sorted = values.sorted()
        guard let least = sorted.first, let most = sorted.last else { return }
        // (the logarithm of a positive number is any number)
        let floor: Double? = !isLog && (kind == .positive || kind == .probability) ? 0 : nil
        let ceiling: Double? = !isLog && kind == .probability ? 1 : nil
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
        fitted = isLog ? ParameterAxisLimits(from: pow(10, from), to: pow(10, to)) : ParameterAxisLimits(from: from, to: to)
        if let mass = pointMass?.value, !isLog { from = min(from, mass); to = max(to, mass) }
        if kind == .probability, !isLog { from = 0; to = 1 }
        (from, to) = applyingLimits(from: from, to: to)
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

    // MARK: The numbers behind the picture

    /// What is drawn, as a table with a tab between columns: for taking into another program.
    var tableText: String {
        var lines: [String] = []
        func n(_ value: Double) -> String { return String(format: "%.8g", value) }
        if !bars.isEmpty {
            lines.append("value\tprobability")
            for bar in bars { lines.append((bar.lower == bar.upper ? n(bar.lower) : "\(n(bar.lower)) to \(n(bar.upper))") + "\t" + n(bar.probability)) }
        } else {
            if let mass = pointMass { lines.append("# share of the samples that are exactly \(n(mass.value)): \(n(mass.probability))") }
            let x = isLog ? "log10(\(name))" : name
            lines.append(([x, "density"] + runCurves.indices.map { "density of run \($0 + 1)" } + (priorCurve.isEmpty ? [] : ["prior density"])).joined(separator: "\t"))
            for (index, point) in curve.enumerated() {
                var cells = [n(point.x), n(point.y)]
                for run in runCurves { cells.append(index < run.count ? n(run[index].y) : "") }
                if !priorCurve.isEmpty { cells.append(index < priorCurve.count ? n(priorCurve[index].y) : "") }
                lines.append(cells.joined(separator: "\t"))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Saying it

    /// What is said of the density where the pointer is: the value of the parameter there, the
    /// density of the samples and, in parentheses, that of the prior, if the model gives one that
    /// can be drawn: "0.0123: density 4.56 (prior 1.00)". Both are on the scale of the picture: on
    /// a logarithmic axis they are densities of the logarithm (to the base 10) of the parameter,
    /// not of the parameter, and are called that.
    /// - Parameter at: a place on the horizontal axis (the logarithm, on a logarithmic axis).
    /// - Returns: the text, and the place on the axis of the point of the curve it is about.
    func densityReadout(near at: Double) -> (text: String, x: Double)? {
        guard let index = curve.indices.min(by: { abs(curve[$0].x - at) < abs(curve[$1].x - at) }) else { return nil }
        let point = curve[index]
        let value = isLog ? pow(10, point.x) : point.x
        let what = isLog ? "density of log\u{2081}\u{2080}" : "density"
        var text = "\(ParameterDistribution.format(value)): \(what) \(ParameterDistribution.format(point.y, digits: 3))"
        // (the prior is on the grid of the curve)
        if index < priorCurve.count, priorCurve[index].y.isFinite {
            text += " (prior \(ParameterDistribution.format(priorCurve[index].y, digits: 3)))"
        }
        return (text, point.x)
    }

    static func format(_ value: Double, digits: Int = 4) -> String {
        return value.isNaN ? "–" : String(format: "%.\(digits)g", value)
    }

    /// The distribution in a line or two of words, under the picture.
    var caption: String {
        guard count > 0 else { return "No samples yet." }
        // (in the parentheses, the name of the parameter; its kind only if it has no name)
        var text = "\(count) samples\(runCount > 1 ? " of \(runCount) runs" : "") (\(name.isEmpty ? kind.title : name))."
        if isConstant { return text + " Every sample is \(ParameterDistribution.format(mean)): the parameter did not change." }
        if kind == .indicator {
            let one = bars.last?.probability ?? 0
            text += String(format: " Posterior probability of 1: %.3f; of 0: %.3f.", one, 1 - one)
            if let range = probabilityInterval {
                text += String(format: " With an effective sample size of %.0f, that of 1 is between %.3f and %.3f.", effectiveSampleSize, range.lower, range.upper)
            }
        } else {
            text += " Mean \(ParameterDistribution.format(mean)), median \(ParameterDistribution.format(median)), "
                + "\(intervalName) \(ParameterDistribution.format(lower)) to \(ParameterDistribution.format(upper))."
        }
        if let mass = pointMass {
            text += String(format: " %.1f%% of the samples are exactly %@.", mass.probability * 100, ParameterDistribution.format(mass.value))
        }
        if let prior = priorTitle { text += " Prior: \(prior) (dashed)." }
        if isLog { text += " Drawn by its logarithm." }
        if let prior = priorProbability {
            let what = kind == .indicator ? "1" : (pointMass.map { ParameterDistribution.format($0.value) } ?? "the fixed value")
            text += String(format: " Prior probability of %@: %.3f.", what, prior)
            if let factor = bayesFactor {
                text += factor >= 1 ? String(format: " Bayes factor %.3g in favor of %@.", factor, what)
                                    : String(format: " Bayes factor %.3g against %@.", 1 / factor, what)
            }
        }
        if let divergence = divergence { text += " Divergence from the prior (Kullback-Leibler): \(divergence.text)." }
        return text
    }
}

// MARK: - The picture

/// Draws a distribution: the density or the bars above, the samples in the order they were taken below.
final class ParameterDistributionView: NSView {

    var distribution = ParameterDistribution() {
        didSet { needsDisplay = true }
    }

    /// What the upper part of the picture shows.
    enum Mode: Int {
        /// The distribution of the samples.
        case distribution
        /// How far each sample is tied to the ones before it.
        case autocorrelation
        /// How the mean and the spread of the samples settled as the runs went on.
        case running
    }
    var mode = Mode.distribution {
        didSet { needsDisplay = true }
    }

    /// Called when the edge of the burn-in has been dragged to another place in the samples below
    /// the picture: with the share of each run that is now burn-in.
    var onBurninChange: ((Double) -> Void)?

    /// Where the parts of the picture were last drawn, and where the pointer is over them.
    private(set) var plotRect = NSRect.zero
    private(set) var traceRect = NSRect.zero
    private var pointer: NSPoint?
    /// The share of a run that is burn-in while its edge is being dragged.
    private(set) var draggedBurnin: Double?

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        pointer = nil
        needsDisplay = true
    }

    override func resetCursorRects() {
        if !traceRect.isEmpty, onBurninChange != nil { addCursorRect(traceRect, cursor: .resizeLeftRight) }
    }

    /// The share of a run that a place across the samples below the plot stands for: at most nine tenths.
    func burninFraction(at point: NSPoint) -> Double {
        guard traceRect.width > 0 else { return 0 }
        return min(max(Double((point.x - traceRect.minX) / traceRect.width), 0), 0.9)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard onBurninChange != nil, traceRect.insetBy(dx: -4, dy: -4).contains(point) else { return super.mouseDown(with: event) }
        draggedBurnin = burninFraction(at: point)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard draggedBurnin != nil else { return super.mouseDragged(with: event) }
        draggedBurnin = burninFraction(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let fraction = draggedBurnin else { return super.mouseUp(with: event) }
        draggedBurnin = nil
        needsDisplay = true
        // (to a whole percent, as the Number Set tool shows it)
        onBurninChange?((fraction * 100).rounded() / 100)
    }

    /// The colors of the runs, in turn.
    static let runColors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemRed, .systemTeal, .systemBrown, .systemPink]

    override var isFlipped: Bool { return false }

    private let font = NSFont.systemFont(ofSize: 10)
    private var textAttributes: [NSAttributedString.Key: Any] {
        return [.font: font, .foregroundColor: NSColor.labelColor]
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
        plotRect = plot
        switch mode {
        case .distribution:
            if d.kind.isWhole { drawBars(d, in: plot) } else { drawDensity(d, in: plot) }
        case .autocorrelation:
            drawAutocorrelation(d, in: plot)
        case .running:
            drawRunning(d, in: plot)
        }
        let trace = hasTrace ? NSRect(x: left, y: 22, width: plot.width, height: traceHeight - 24) : .zero
        if trace != traceRect {
            traceRect = trace
            window?.invalidateCursorRects(for: self)
        }
        if hasTrace { drawTrace(d, in: trace) }
    }

    /// What is under the pointer, said beside it: the value along the picture, and how high the picture is there.
    private func drawReadout(_ text: String, at x: CGFloat, in rect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.45).setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: x, y: rect.minY), to: NSPoint(x: x, y: rect.maxY))
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let size = string.size()
        var origin = NSPoint(x: x + 6, y: rect.maxY - 28)
        if origin.x + size.width + 6 > rect.maxX { origin.x = x - 6 - size.width }
        NSColor.textBackgroundColor.withAlphaComponent(0.85).setFill()
        NSRect(x: origin.x - 3, y: origin.y - 2, width: size.width + 6, height: size.height + 4).fill()
        string.draw(at: origin)
    }

    private func runColor(_ index: Int) -> NSColor {
        return ParameterDistributionView.runColors[index % ParameterDistributionView.runColors.count]
    }

    private func drawAutocorrelation(_ d: ParameterDistribution, in rect: NSRect) {
        let longest = d.autocorrelation.map { $0.count }.max() ?? 0
        guard longest > 1 else {
            draw("Too few samples, or samples that are all alike", at: NSPoint(x: rect.midX, y: rect.midY))
            return
        }
        let least = min(d.autocorrelation.flatMap { $0 }.min() ?? 0, -0.1)
        let x: (Double) -> CGFloat = { rect.minX + CGFloat($0 / Double(longest - 1)) * rect.width }
        let y: (Double) -> CGFloat = { rect.minY + CGFloat(($0 - least) / (1 - least)) * rect.height }
        frame(rect)
        for mark in ParameterDistributionView.ticks(from: 0, to: Double(longest - 1), wanted: max(Int(rect.width / 80), 2)) where mark == mark.rounded() {
            NSColor.separatorColor.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: x(mark), y: rect.minY), to: NSPoint(x: x(mark), y: rect.minY - 4))
            draw(String(Int(mark)), at: NSPoint(x: x(mark), y: rect.minY - 17))
        }
        for mark in ParameterDistributionView.ticks(from: least, to: 1, wanted: max(Int(rect.height / 50), 2)) {
            NSColor.separatorColor.withAlphaComponent(mark == 0 ? 1 : 0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: y(mark)), to: NSPoint(x: rect.maxX, y: y(mark)))
            draw(ParameterDistribution.format(mark, digits: 3), at: NSPoint(x: rect.minX - 6, y: y(mark) - 6), align: .right)
        }
        for (index, run) in d.autocorrelation.enumerated() where run.count > 1 {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(0), y: y(run[0])))
            for (lag, value) in run.enumerated().dropFirst() { path.line(to: NSPoint(x: x(Double(lag)), y: y(value))) }
            path.lineWidth = 1.5
            runColor(index).setStroke()
            path.stroke()
        }
        draw("correlation of the samples with those this many places before them", at: NSPoint(x: rect.maxX, y: rect.maxY - 12), align: .right)
        if let pointer = pointer, rect.contains(pointer) {
            let lag = Int((Double((pointer.x - rect.minX) / rect.width) * Double(longest - 1)).rounded())
            let values = d.autocorrelation.compactMap { lag < $0.count ? String(format: "%.3f", $0[lag]) : nil }
            drawReadout("\(lag) before: " + values.joined(separator: ", "), at: x(Double(lag)), in: rect)
        }
    }

    private func drawRunning(_ d: ParameterDistribution, in rect: NSRect) {
        let points = d.running.flatMap { $0 }
        guard let last = d.running.map({ $0.last?.index ?? 0 }).max(), last > 1, !points.isEmpty else {
            draw("Too few samples", at: NSPoint(x: rect.midX, y: rect.midY))
            return
        }
        // an indicator: the share of the samples so far that are 1, between 0 and 1
        let isShare = d.kind == .indicator
        var low = isShare ? 0 : (points.map { $0.lower.isNaN ? $0.mean : $0.lower }.min() ?? 0)
        var high = isShare ? 1 : (points.map { $0.upper.isNaN ? $0.mean : $0.upper }.max() ?? 1)
        if high == low { high += 1; low -= 1 }
        let pad = isShare ? 0 : (high - low) * 0.05
        low -= pad
        high += pad
        let x: (Int) -> CGFloat = { rect.minX + CGFloat($0) / CGFloat(last) * rect.width }
        let y: (Double) -> CGFloat = { rect.minY + CGFloat(($0 - low) / (high - low)) * rect.height }
        frame(rect)
        for mark in ParameterDistributionView.ticks(from: low, to: high, wanted: max(Int(rect.height / 50), 2)) {
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: y(mark)), to: NSPoint(x: rect.maxX, y: y(mark)))
            draw(ParameterDistribution.format(mark, digits: 3), at: NSPoint(x: rect.minX - 6, y: y(mark) - 6), align: .right)
        }
        for (index, run) in d.running.enumerated() where run.count > 1 {
            let color = runColor(index)
            // the interval that holds 95% of the samples so far, as a band
            let banded = run.filter { !$0.lower.isNaN && !$0.upper.isNaN }
            if !isShare, banded.count > 1 {
                let band = NSBezierPath()
                band.move(to: NSPoint(x: x(banded[0].index), y: y(banded[0].upper)))
                for point in banded.dropFirst() { band.line(to: NSPoint(x: x(point.index), y: y(point.upper))) }
                for point in banded.reversed() { band.line(to: NSPoint(x: x(point.index), y: y(point.lower))) }
                band.close()
                color.withAlphaComponent(0.12).setFill()
                band.fill()
            }
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x(run[0].index), y: y(run[0].mean)))
            for point in run.dropFirst() { line.line(to: NSPoint(x: x(point.index), y: y(point.mean))) }
            line.lineWidth = 1.8
            color.setStroke()
            line.stroke()
        }
        draw(isShare ? "share of the samples so far that are 1, run by run" : "mean of the samples so far (line) and the range of 95% of them (band), run by run",
             at: NSPoint(x: rect.maxX, y: rect.maxY - 12), align: .right)
        draw("1", at: NSPoint(x: rect.minX, y: rect.minY - 17), align: .left)
        draw("sample \(last) after the burn-in", at: NSPoint(x: rect.maxX, y: rect.minY - 17), align: .right)
        if let pointer = pointer, rect.contains(pointer) {
            let at = Int((Double((pointer.x - rect.minX) / rect.width) * Double(last)).rounded())
            let values = d.running.compactMap { run in run.min { abs($0.index - at) < abs($1.index - at) }.map { ParameterDistribution.format($0.mean) } }
            drawReadout("after \(at): " + values.joined(separator: ", "), at: pointer.x, in: rect)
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
    private func drawAxes(in rect: NSRect, low: Double, high: Double, top: Double, x: (Double) -> CGFloat, y: (Double) -> CGFloat, wholeNumbers: Bool = false,
                          isLog: Bool = false) {
        frame(rect)
        var marks = ParameterDistributionView.ticks(from: low, to: high, wanted: max(Int(rect.width / 80), 2))
        if wholeNumbers { marks = marks.filter { $0 == $0.rounded() } }
        for mark in marks {
            let at = x(mark)
            NSColor.separatorColor.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: at, y: rect.minY), to: NSPoint(x: at, y: rect.minY - 4))
            draw(ParameterDistribution.format(isLog ? pow(10, mark) : mark, digits: isLog ? 3 : 4), at: NSPoint(x: at, y: rect.minY - 17))
        }
        for mark in ParameterDistributionView.ticks(from: 0, to: top, wanted: max(Int(rect.height / 50), 2)) {
            let at = y(mark)
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: rect.minX, y: at), to: NSPoint(x: rect.maxX, y: at))
            draw(ParameterDistribution.format(mark, digits: 3), at: NSPoint(x: rect.minX - 6, y: at - 6), align: .right)
        }
    }

    /// The mean and the median, as lines across the plot with their names at the top.
    private func drawCenter(_ d: ParameterDistribution, in rect: NSRect, x: (Double) -> CGFloat) {
        for (value, name, dashed) in [(d.mean, "mean", false), (d.median, "median", true)] where value.isFinite && d.position(value).isFinite {
            let at = x(d.position(value))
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
        let binsSeen = d.bins.filter { $0.upper > d.low && $0.lower < d.high }
        let tallestBin: Double = binsSeen.map { $0.density }.max() ?? 0
        let top = max(tallestBin, d.curve.map { $0.y }.max() ?? 0, (d.runCurves.flatMap { $0 }.map { $0.y }.max() ?? 0) * 0.999) * 1.08
        guard top > 0, d.high > d.low else { return }
        let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - d.low) / (d.high - d.low)) * plot.width }
        let y: (Double) -> CGFloat = { plot.minY + CGFloat($0 / top) * plot.height }
        drawAxes(in: plot, low: d.low, high: d.high, top: top, x: x, y: y, isLog: d.isLog)

        // (what is beyond the ends of an axis that was set by hand is not drawn)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: plot).addClip()
        // the histogram, pale
        NSColor.systemBlue.withAlphaComponent(0.18).setFill()
        for bin in d.bins {
            NSRect(x: x(bin.lower), y: plot.minY, width: max(x(bin.upper) - x(bin.lower) - 0.5, 0.5), height: y(bin.density) - plot.minY).fill()
        }
        // the credible interval, shaded under the curve
        if !d.curve.isEmpty, d.lower.isFinite, d.upper.isFinite, d.upper > d.lower {
            let from = d.position(d.lower), to = d.position(d.upper)
            let inside = d.curve.filter { $0.x >= from && $0.x <= to }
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
        NSGraphicsContext.restoreGraphicsState()
        // the prior, dashed, and no higher than the picture
        if d.priorCurve.count > 1 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: plot).addClip()
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x(d.priorCurve[0].x), y: y(d.priorCurve[0].y)))
            for point in d.priorCurve.dropFirst() { path.line(to: NSPoint(x: x(point.x), y: y(point.y))) }
            path.lineWidth = 1.5
            path.setLineDash([6, 4], count: 2, phase: 0)
            NSColor.systemGray.setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
            draw("prior (dashed)", at: NSPoint(x: plot.maxX - 4, y: plot.maxY - 26), align: .right)
        }
        drawCenter(d, in: plot, x: x)
        if let pointer = pointer, plot.contains(pointer), !d.curve.isEmpty {
            let at = d.low + Double((pointer.x - plot.minX) / plot.width) * (d.high - d.low)
            if let readout = d.densityReadout(near: at) {
                drawReadout(readout.text, at: x(readout.x), in: plot)
            }
        }
    }

    private func drawBars(_ d: ParameterDistribution, in rect: NSRect) {
        // (room above the tallest bar for its number, and above that for the names of the mean and the median)
        let top = (d.bars.map { $0.probability }.max() ?? 0) * (d.kind == .indicator ? 1.12 : 1.3)
        guard top > 0, d.high > d.low else { return }
        let x: (Double) -> CGFloat = { rect.minX + CGFloat(($0 - d.low) / (d.high - d.low)) * rect.width }
        let y: (Double) -> CGFloat = { rect.minY + CGFloat($0 / top) * rect.height }
        drawAxes(in: rect, low: d.low, high: d.high, top: top, x: x, y: y, wholeNumbers: true)
        for bar in d.bars where bar.probability > 0 && bar.lower - 0.5 >= d.low && bar.upper + 0.5 <= d.high {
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
        // the prior probabilities of an indicator, as marks across its bars
        if d.kind == .indicator, let prior = d.priorProbability, d.bars.count == 2 {
            for (bar, share) in zip(d.bars, [1 - prior, prior]) where share <= top {
                let from = x(bar.lower - 0.5), to = x(bar.upper + 0.5)
                let line = NSBezierPath()
                line.move(to: NSPoint(x: from + (to - from) * 0.15, y: y(share)))
                line.line(to: NSPoint(x: to - (to - from) * 0.15, y: y(share)))
                line.lineWidth = 1.5
                line.setLineDash([6, 4], count: 2, phase: 0)
                NSColor.systemGray.setStroke()
                line.stroke()
            }
            draw("prior (dashed)", at: NSPoint(x: rect.maxX - 4, y: rect.maxY - 12), align: .right)
        }
        if d.kind != .indicator { drawCenter(d, in: rect, x: x) }
        if let pointer = pointer, rect.contains(pointer) {
            let at = d.low + Double((pointer.x - rect.minX) / rect.width) * (d.high - d.low)
            if let bar = d.bars.first(where: { at >= $0.lower - 0.5 && at < $0.upper + 0.5 }) {
                let value = bar.lower == bar.upper ? ParameterDistribution.format(bar.lower) : "\(ParameterDistribution.format(bar.lower)) to \(ParameterDistribution.format(bar.upper))"
                drawReadout("\(value): \(String(format: "%.4f", bar.probability))", at: x((bar.lower + bar.upper) / 2), in: rect)
            }
        }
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
        // the burn-in of the longest run, grayed
        // (as it is being dragged, where it is dragged to)
        let burnin = draggedBurnin.map { Int($0 * Double(longest - 1)) } ?? d.burninLengths.max() ?? 0
        if burnin > 0 {
            NSColor.systemGray.withAlphaComponent(draggedBurnin == nil ? 0.16 : 0.3).setFill()
            NSRect(x: rect.minX, y: rect.minY, width: x(burnin) - rect.minX, height: rect.height).fill()
            draw(draggedBurnin.map { String(format: "burn-in %.0f%%", $0 * 100) } ?? "burn-in", at: NSPoint(x: rect.minX + 4, y: rect.maxY - 13), align: .left)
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
        if let pointer = pointer, rect.contains(pointer), draggedBurnin == nil {
            let at = Int((Double((pointer.x - rect.minX) / rect.width) * Double(longest - 1)).rounded())
            let values = d.traces.compactMap { run in run.min { abs($0.index - at) < abs($1.index - at) }.map { ParameterDistribution.format($0.value) } }
            drawReadout("sample \(at + 1): " + values.joined(separator: ", "), at: pointer.x, in: rect)
        }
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
    /// What the model says of the parameter.
    private(set) var hint = ParameterHint()

    /// Which picture is shown: the distribution, the autocorrelation, or how the runs settled.
    let modeControl = NSSegmentedControl(labels: ["Distribution", "Autocorrelation", "Running mean"], trackingMode: .selectOne, target: nil, action: nil)
    /// Whether a positive parameter is drawn by its logarithm.
    let logBox = NSButton(checkboxWithTitle: "Log scale", target: nil, action: nil)
    /// The kind of number the parameter is drawn as: as the model and the samples say, or as chosen here.
    let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// The ends of the horizontal axis, if they are set by hand; and the buttons that set them.
    let fromField = NSTextField(string: "")
    let toField = NSTextField(string: "")
    let fitButton = NSButton(title: "Fit to Samples", target: nil, action: nil)
    let automaticButton = NSButton(title: "Automatic", target: nil, action: nil)
    /// The ends that are set for the parameter: they are kept by the tool, and saved with the analysis.
    var axisLimits: ParameterAxisLimits {
        get { return tool.axisLimits[parameter] ?? ParameterAxisLimits() }
        set {
            guard newValue != axisLimits else { return showLimits() }
            tool.axisLimits[parameter] = newValue.isEmpty ? nil : newValue
            showLimits()
            reload()
        }
    }

    private func showLimits() {
        let limits = axisLimits
        fromField.stringValue = limits.from.map { ParameterDistribution.format($0, digits: 6) } ?? ""
        toField.stringValue = limits.to.map { ParameterDistribution.format($0, digits: 6) } ?? ""
        automaticButton.isEnabled = !limits.isEmpty
    }

    @objc func limitsTyped(_ sender: Any?) {
        // (what is not a number leaves that end as the program puts it; ends in the wrong order are put right)
        var limits = ParameterAxisLimits(from: fromField.typedNumber, to: toField.typedNumber)
        if let from = limits.from, let to = limits.to {
            if from == to { limits.to = nil }
            if from > to { limits = ParameterAxisLimits(from: to, to: from) }
        }
        axisLimits = limits
    }

    @objc func fitToSamples(_ sender: Any?) {
        guard let fitted = picture.distribution.fitted else { return }
        axisLimits = fitted
    }

    @objc func automaticAxis(_ sender: Any?) {
        axisLimits = ParameterAxisLimits()
    }

    static let kindChoices: [ParameterKind?] = [nil, .real, .positive, .probability, .integer, .natural, .indicator]
    var kindOverride: ParameterKind? {
        didSet {
            kindPopup.selectItem(at: ParameterDistributionWindowController.kindChoices.firstIndex { $0 == kindOverride } ?? 0)
            reload()
        }
    }
    var drawsLogScale = false {
        didSet {
            logBox.state = drawsLogScale ? .on : .off
            reload()
        }
    }
    var mode: ParameterDistributionView.Mode {
        get { return picture.mode }
        set {
            picture.mode = newValue
            modeControl.selectedSegment = newValue.rawValue
        }
    }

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

        captionLabel.textColor = .labelColor
        captionLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        captionLabel.isSelectable = true
        let copy = NSButton(title: "Copy Picture", target: self, action: #selector(copyPicture(_:)))
        let export = NSButton(title: "Export PDF…", target: self, action: #selector(exportPicture(_:)))
        let exportData = NSButton(title: "Export Data…", target: self, action: #selector(exportData(_:)))
        let buttons = NSStackView(views: [copy, export, exportData])
        buttons.orientation = .horizontal
        modeControl.target = self
        modeControl.action = #selector(modeChosen(_:))
        modeControl.selectedSegment = 0
        logBox.target = self
        logBox.action = #selector(logToggled(_:))
        logBox.toolTip = "Draw a positive parameter by its logarithm: for one that ranges over several powers of ten"
        for kind in ParameterDistributionWindowController.kindChoices {
            kindPopup.addItem(withTitle: kind.map { "As " + ($0 == .integer || $0 == .indicator ? "an " : "a ") + $0.title } ?? "As the model and the samples say")
        }
        kindPopup.target = self
        kindPopup.action = #selector(kindChosen(_:))
        kindPopup.toolTip = "The kind of number the parameter is drawn as"
        let controls = NSStackView(views: [modeControl, logBox, kindPopup])
        controls.orientation = .horizontal
        controls.spacing = 12
        for field in [fromField, toField] {
            field.alignment = .right
            field.placeholderString = "auto"
            field.target = self
            field.action = #selector(limitsTyped(_:))
            field.widthAnchor.constraint(equalToConstant: 84).isActive = true
            field.toolTip = "An end of the horizontal axis of the distribution, as a value of the parameter. Type a number and press Return. Leave it empty for the end the program sets."
        }
        fitButton.target = self
        fitButton.action = #selector(fitToSamples(_:))
        fitButton.toolTip = "Set the horizontal axis to the range of the samples"
        automaticButton.target = self
        automaticButton.action = #selector(automaticAxis(_:))
        automaticButton.toolTip = "Remove the ends you set, and draw the axis as the program sets it"
        let axis = NSStackView(views: [NSTextField(labelWithString: "x axis from"), fromField, NSTextField(labelWithString: "to"), toField, fitButton, automaticButton])
        axis.orientation = .horizontal
        axis.spacing = 6
        axis.setCustomSpacing(12, after: toField)
        showLimits()
        picture.onBurninChange = { [weak self] fraction in
            // the burn-in is that of the Number Set tool: every summary of its samples follows
            self?.tool.source?.burninFraction = fraction
            self?.reload()
        }
        let stack = NSStackView(views: [controls, axis, picture, captionLabel, buttons])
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
        guard let source = tool.source, let samples = source.passedTraces.first(where: { $0.name == parameter }) else { return nil }
        return (samples, source.burninFraction, tool.intervalKind, tool.intervalLevel)
    }

    private func show(_ distribution: ParameterDistribution) {
        picture.distribution = distribution
        captionLabel.stringValue = distribution.caption
            + (picture.onBurninChange != nil && distribution.count > 0 ? " Drag across the samples below the plot to set the burn-in." : "")
        // (the logarithm is of a positive number that is drawn as a density)
        logBox.isEnabled = !distribution.kind.isWhole && (distribution.isLog || distribution.low >= 0 || !distribution.limits.isEmpty)
        fitButton.isEnabled = distribution.fitted != nil
    }

    /// What the model says of the parameter, with the kind chosen in the window in place of the model's.
    private var hintInUse: ParameterHint {
        // (asked of the model each time: some of what it says is in the samples, such as the
        // prior odds of two models that are settled while the chain burns in)
        self.hint = tool.hint(for: parameter)
        var hint = self.hint
        if let chosen = kindOverride { hint.kind = chosen }
        return hint
    }

    /// Work the distribution out now, and show it.
    func reload() {
        guard let now = snapshot() else {
            show(ParameterDistribution())
            return
        }
        show(ParameterDistribution.make(of: now.samples, burninFraction: now.burnin, run: run, hint: hintInUse, intervalKind: now.kind, intervalLevel: now.level,
                                        logScale: drawsLogScale, limits: axisLimits))
    }

    @objc func modeChosen(_ sender: Any?) {
        picture.mode = ParameterDistributionView.Mode(rawValue: modeControl.selectedSegment) ?? .distribution
    }

    @objc func logToggled(_ sender: Any?) {
        drawsLogScale = logBox.state == .on
    }

    @objc func kindChosen(_ sender: Any?) {
        let index = kindPopup.indexOfSelectedItem
        kindOverride = index >= 0 && index < ParameterDistributionWindowController.kindChoices.count ? ParameterDistributionWindowController.kindChoices[index] : nil
    }

    @objc func exportData(_ sender: Any?) {
        guard let window = self.window else { return }
        let text = picture.distribution.tableText
        let panel = NSSavePanel()
        panel.nameFieldStringValue = parameter.replacingOccurrences(of: "/", with: "_") + ".tsv"
        panel.allowedContentTypes = [UTType.tabSeparatedText, UTType.plainText]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    /// Works the distribution out in the background as samples arrive.
    private(set) lazy var refresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.makeJob = { [weak self] in
            guard let self = self, self.window?.isVisible == true, let now = self.snapshot() else { return nil }
            let run = self.run, hint = self.hintInUse, logScale = self.drawsLogScale, limits = self.axisLimits
            return {
                let made = ParameterDistribution.make(of: now.samples, burninFraction: now.burnin, run: run, hint: hint, intervalKind: now.kind, intervalLevel: now.level,
                                                      logScale: logScale, limits: limits)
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
        return hints(for: [parameter])[parameter] ?? ParameterHint()
    }

    /// What the model says of each of several parameters; those it says nothing of are left out.
    /// (The variables of the model are looked through once for all of them.)
    func hints(for parameters: [String]) -> [String: ParameterHint] {
        guard !parameters.isEmpty, let model = sampledModel else { return [:] }
        var byName: [String: ModelNode] = [:]
        for node in model.nodes {
            guard let name = node.parameterName.map({ ModelRevGenerator.identifier(from: $0) }), byName[name] == nil else { continue }
            byName[name] = node
        }
        var result: [String: ParameterHint] = [:]
        for parameter in parameters {
            let base = parameter.firstIndex(of: "[").map { String(parameter[..<$0]) } ?? parameter
            if let node = byName[base] { result[parameter] = hint(for: parameter, of: node, in: model) }
        }
        return result
    }

    /// The name of the distribution of a rate matrix that is time reversible or not.
    static let rateMatrixMixture = "dnNucleotideRateMatrixMixture"

    /// The rate matrix (drawn from the mixture of the time-reversible and the non-reversible
    /// models) that a value is a method of, if the value is the method `name` of one: `Q.getPi()`.
    private func rateMatrix(_ value: Any, method name: String) -> ModelNode? {
        func isMixture(_ node: ModelNode) -> Bool { return node.distribution?.revName == NumberSetSummary.rateMatrixMixture }
        switch value {
        case let node as ModelNode:
            if isMixture(node) { return name.isEmpty ? node : nil }
            guard node.distribution?.methodName == name else { return nil }
            return node.distributionParameters.compactMap { $0 as? ModelNode }.first(where: isMixture)
        case let literal as RevLiteral:
            guard literal.text.replacingOccurrences(of: " ", with: "").contains(".\(name)()") else { return nil }
            return literal.nodes.first(where: isMixture)
        default:
            return nil
        }
    }

    /// The prior probability that a rate matrix drawn from the mixture is time reversible. The
    /// model is given the logarithm of the odds; a move may settle other odds while the chain
    /// burns in, and those are then in the samples of a variable that is `Q.lnPriorOdds()`.
    private func priorProbabilityOfReversible(_ matrix: ModelNode, in model: Model, plain: (Any) -> Double?) -> Double? {
        var odds: Double?
        for node in model.nodes where node.distribution?.methodName == "lnPriorOdds" && node.distributionParameters.contains(where: { $0 as AnyObject === matrix }) {
            guard let name = node.parameterName.map({ ModelRevGenerator.identifier(from: $0) }),
                  let last = source?.traces.first(where: { $0.name == name })?.runs.last?.last else { continue }
            odds = last
        }
        if odds == nil {
            // as the model is written, if no move changes them
            let moves = matrix.preferredMoves ?? []
            let adapts = moves.contains { $0.isEnabled && $0.options.replacingOccurrences(of: " ", with: "").lowercased().contains("tunemodelprior=true") }
            guard !adapts else { return nil }
            if let parameters = matrix.distribution?.parameters, let index = parameters.firstIndex(where: { $0.name == "lnPriorOdds" }),
               index < matrix.distributionParameters.count, !(matrix.distributionParameters[index] is NSNull) {
                guard let written = plain(matrix.distributionParameters[index]) else { return nil }
                odds = written
            } else {
                odds = 0
            }
        }
        guard let logOdds = odds, logOdds.isFinite else { return nil }
        return 1 / (1 + exp(-logOdds))
    }

    /// How many elements a variable that is drawn in a loop has: as many as were sampled, or
    /// else as many as its plate is repeated (over the branches of a tree, by the alignment).
    private func numberOfElements(of elements: ModelNode, in model: Model) -> Int? {
        if let name = elements.parameterName.map({ ModelRevGenerator.identifier(from: $0) }) {
            let sampled = (source?.traces ?? []).filter { $0.name.hasPrefix(name + "[") }.count
            if sampled > 0 { return sampled }
        }
        guard elements.loopEmbedLevel == 1, let plate = model.plates.first(where: { $0.embeddedNodes.contains { $0 === elements } }) else { return nil }
        guard plate.rangeType == Plate.IteratorRange.numberBranches.rawValue else { return plate.upperRange >= 1 ? plate.upperRange : nil }
        let matrix = plate.assignedMatrix.flatMap { assigned in model.matrix(named: assigned.matrixName) }
            ?? (model.dataMatrices.count == 1 ? model.dataMatrices[0] : nil)
        guard let taxa = matrix?.numTaxa, taxa >= 2 else { return nil }
        return Tree.numBranches(numLeaves: taxa, rooted: plate.numBranchesFunc == Plate.NumBrFunction.rooted.rawValue)
    }

    /// How many branches a tree that is drawn with its branch lengths has: by the taxa of its
    /// alignment, and one more if it is rooted.
    private func numberOfBranches(of tree: ModelNode, in model: Model) -> Int? {
        var matrix: DataMatrix?
        for case let pair as MatrixTaxaPair in tree.distributionParameters {
            matrix = model.matrix(named: pair.matrixName)
            if matrix != nil { break }
        }
        if matrix == nil, model.dataMatrices.count == 1 { matrix = model.dataMatrices[0] }
        guard let taxa = matrix?.numTaxa, taxa >= 3 else { return nil }
        var rooted = false
        if let parameters = tree.distribution?.parameters, let index = parameters.firstIndex(where: { $0.name == "rooted" }), index < tree.distributionParameters.count {
            switch tree.distributionParameters[index] {
            case let flag as ModelNode:
                if let value = flag.constantValue as? NSNumber { rooted = value.boolValue }
                else if let bundle = flag.constantValue as? TypeBundle { rooted = (bundle.value as? NSNumber)?.boolValue ?? (bundle.valueString.uppercased() == "TRUE") }
                else { return nil }
            case let literal as RevLiteral:
                rooted = literal.text.trimmingCharacters(in: .whitespaces).uppercased() == "TRUE"
            case let value as Bool:
                rooted = value
            default:
                break
            }
        }
        return Tree.numBranches(numLeaves: taxa, rooted: rooted)
    }

    /// The rate of the exponential distribution the branch lengths of a tree are drawn from,
    /// if they are, and it is a plain number: dnExponential(10.0), dnExp(lambda=10).
    private func rateOfExponentialBranchLengths(of tree: ModelNode, plain: (Any) -> Double?) -> Double? {
        guard let parameters = tree.distribution?.parameters, let index = parameters.firstIndex(where: { $0.name == "branchLengthDistribution" }),
              index < tree.distributionParameters.count, let literal = tree.distributionParameters[index] as? RevLiteral else { return nil }
        var text = literal.text.replacingOccurrences(of: " ", with: "")
        guard text.hasSuffix(")"), let start = ["dnExponential(", "dnExp("].first(where: { text.hasPrefix($0) }) else { return nil }
        text = String(text.dropFirst(start.count).dropLast())
        if text.hasPrefix("lambda=") { text = String(text.dropFirst("lambda=".count)) }
        guard !text.contains(",") else { return nil }   // (an offset as well)
        var rate = Double(text)
        if rate == nil, literal.nodes.count == 1, let name = literal.nodes[0].parameterName.map({ ModelRevGenerator.identifier(from: $0) }), name == text {
            rate = plain(literal.nodes[0])   // a constant of the model
        }
        guard let value = rate, value > 0, value.isFinite else { return nil }
        return value
    }

    private func hint(for parameter: String, of node: ModelNode, in model: Model) -> ParameterHint {
        var hint = ParameterHint()
        hint.kind = ParameterKind(revType: node.node.type)
        let distribution = node.distribution?.revName ?? ""
        /// A value of a parameter that is one plain number.
        func plain(_ value: Any) -> Double? {
            switch value {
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
        /// The numbers of a parameter that is several numbers (the concentrations of a Dirichlet distribution).
        func numbers(_ name: String, of owner: ModelNode? = nil) -> [Double]? {
            let owner: ModelNode = owner ?? node
            guard let parameters = owner.distribution?.parameters, let index = parameters.firstIndex(where: { $0.name == name }),
                  index < owner.distributionParameters.count else { return nil }
            var written: String?
            switch owner.distributionParameters[index] {
            case let values as [NSNumber]: return values.map { $0.doubleValue }
            case let constant as ModelNode where constant.nodeType == .constant:
                if let values = constant.constantValue as? [NSNumber] { return values.map { $0.doubleValue } }
                if let bundle = constant.constantValue as? TypeBundle {
                    if let values = bundle.value as? [NSNumber] { return values.map { $0.doubleValue } }
                    written = bundle.valueString
                }
            case let literal as RevLiteral: written = literal.text
            default: break
            }
            // (written out: v(1, 1, 1, 1), or [1.0, 1.0])
            guard var text = written?.trimmingCharacters(in: .whitespaces) else { return nil }
            for start in ["v(", "simplex(", "["] where text.hasPrefix(start) { text = String(text.dropFirst(start.count).dropLast()) }
            let values = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            return values.isEmpty || values.contains(where: { $0 == nil }) ? nil : values.compactMap { $0 }
        }
        switch distribution {
        case "dnBernoulli":
            hint.kind = .indicator
            hint.priorProbability = number("p")
        case "dnReversibleJumpMixture", "dnRJMixture":
            hint.priorProbability = number("p")
        case "dnExponential":
            if let rate = number("lambda"), rate > 0 { hint.prior = .exponential(rate: rate, offset: number("offset") ?? 0) }
        case "dnUniform":
            if let lower = number("lower"), let upper = number("upper"), upper > lower { hint.prior = .uniform(lower: lower, upper: upper) }
        case "dnGamma":
            if let shape = number("shape"), let rate = number("rate"), shape > 0, rate > 0 { hint.prior = .gamma(shape: shape, rate: rate) }
        case "dnLognormal":
            if let mean = number("mean"), let sd = number("sd"), sd > 0 { hint.prior = .lognormal(mean: mean, sd: sd) }
        case "dnNormal":
            if let mean = number("mean"), let sd = number("sd"), sd > 0 { hint.prior = .normal(mean: mean, sd: sd) }
        case "dnBeta":
            if let a = number("alpha"), let b = number("beta"), a > 0, b > 0 { hint.prior = .beta(alpha: a, beta: b) }
        case "dnDirichlet":
            // one element of it, alone, is Beta: its own concentration against the sum of the others
            if let alpha = numbers("alpha"), let open = parameter.firstIndex(of: "["), let close = parameter.lastIndex(of: "]"),
               let element = Int(parameter[parameter.index(after: open)..<close]), element >= 1, element <= alpha.count, alpha.allSatisfy({ $0 > 0 }), alpha.count >= 2 {
                hint.prior = .beta(alpha: alpha[element - 1], beta: alpha.reduce(0, +) - alpha[element - 1])
            }
        case ".getPi":
            // the frequencies of a rate matrix that is time reversible or not: Dirichlet in both models
            if let matrix = rateMatrix(node, method: "getPi"), let alpha = numbers("alpha", of: matrix),
               let open = parameter.firstIndex(of: "["), let close = parameter.lastIndex(of: "]"),
               let element = Int(parameter[parameter.index(after: open)..<close]), element >= 1, element <= alpha.count, alpha.allSatisfy({ $0 > 0 }), alpha.count >= 2 {
                hint.prior = .beta(alpha: alpha[element - 1], beta: alpha.reduce(0, +) - alpha[element - 1])
            }
        case ".isReversible":
            if let matrix = rateMatrix(node, method: "isReversible") {
                hint.kind = .indicator
                hint.priorProbability = priorProbabilityOfReversible(matrix, in: model, plain: plain)
            }
        case "sum":
            // the sum of independent exponentials that all have one rate is Gamma: the length of a
            // tree, whose branch lengths are each drawn in a loop
            if let elements = node.distributionParameters.first as? ModelNode, elements.distribution?.revName == "dnExponential",
               elements.loopEmbedLevel >= 1, elements.distributionParameters.count >= 1, let rate = plain(elements.distributionParameters[0]), rate > 0,
               elements.distributionParameters.count < 2 || elements.distributionParameters[1] is NSNull || plain(elements.distributionParameters[1]) == 0,
               let count = numberOfElements(of: elements, in: model), count >= 1 {
                hint.prior = .gamma(shape: Double(count), rate: rate)
            }
        case ".treeLength":
            // the same of a tree that has its branch lengths drawn with it
            if let tree = node.distributionParameters.first as? ModelNode, tree.distribution?.revName == "dnUniformTopologyBranchLength",
               let rate = rateOfExponentialBranchLengths(of: tree, plain: plain), let count = numberOfBranches(of: tree, in: model), count >= 1 {
                hint.prior = .gamma(shape: Double(count), rate: rate)
            }
        case "ifelse":
            // 1 or 0 by whether the rate matrix is time reversible: ifelse( Q.isReversible(), 1.0, 0.0 )
            let values = node.distributionParameters
            if values.count == 3, let matrix = rateMatrix(values[0], method: "isReversible"), let whenTrue = plain(values[1]), let whenFalse = plain(values[2]),
               let reversible = priorProbabilityOfReversible(matrix, in: model, plain: plain) {
                if whenTrue == 1, whenFalse == 0 {
                    hint.kind = .indicator
                    hint.priorProbability = reversible
                } else if whenTrue == 0, whenFalse == 1 {
                    hint.kind = .indicator
                    hint.priorProbability = 1 - reversible
                }
            }
        default:
            break
        }
        if let prior = hint.priorProbability, !(prior > 0 && prior < 1) { hint.priorProbability = nil }
        return hint
    }
}
