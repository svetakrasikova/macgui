//
//  MCMCSettings.swift
//  macgui
//
//  The moves and monitors of an MCMC analysis, and the parameter samples it produces.
//

import Cocoa

/// A proposal that updates one random variable of the model.
@objcMembers
class MoveSetting: NSObject, NSCoding {

    /// The Rev name of the variable. A variable on a plate has one setting for all its elements.
    var variable: String
    /// The Rev name of the move, e.g. "mvScale".
    var revName: String
    /// How often the move is tried, relative to the other moves.
    var weight: Double
    var isEnabled: Bool
    /// Any other arguments the move is given, as Rev text: "tune=TRUE, updateRoot=FALSE".
    var options: String = ""
    /// For a variable on a plate: whether the move is on all its elements together, and not one on each.
    var onWhole: Bool = false

    init(variable: String, revName: String, weight: Double, isEnabled: Bool = true, options: String = "", onWhole: Bool = false) {
        self.onWhole = onWhole
        self.variable = variable
        self.revName = revName
        self.weight = weight
        self.isEnabled = isEnabled
        self.options = options
    }

    func encode(with coder: NSCoder) {
        coder.encode(variable, forKey: "variable")
        coder.encode(revName, forKey: "revName")
        coder.encode(weight, forKey: "weight")
        coder.encode(isEnabled, forKey: "isEnabled")
        coder.encode(options, forKey: "options")
        coder.encode(onWhole, forKey: "onWhole")
    }

    required init?(coder: NSCoder) {
        variable = coder.decodeObject(forKey: "variable") as? String ?? ""
        revName = coder.decodeObject(forKey: "revName") as? String ?? ""
        weight = coder.decodeDouble(forKey: "weight")
        isEnabled = coder.decodeBool(forKey: "isEnabled")
        options = coder.decodeObject(forKey: "options") as? String ?? ""
        onWhole = coder.decodeBool(forKey: "onWhole")
    }
}

/// A proposal that updates several variables together, such as scaling some
/// up and others down by the same factor.
@objcMembers
class JointMoveSetting: NSObject, NSCoding {

    /// The moves of this kind that the GUI offers, and whether each variable is given a direction.
    static let kinds: [(revName: String, hasDirection: Bool, explanation: String)] = [
        ("mvUpDownScale", true, "Scales some variables up and others down by the same factor."),
        ("mvUpDownSlide", true, "Slides some variables up and others down by the same amount."),
        ("mvAVMVN", false, "Updates the variables together, learning their correlations as it goes."),
    ]

    var revName: String
    var weight: Double
    var isEnabled: Bool
    /// The Rev names of the variables the move acts on.
    var variables: [String]
    /// For each variable, whether it goes up (true) or down. Unused by moves without a direction.
    var directions: [Bool]

    init(revName: String, weight: Double, variables: [String], directions: [Bool], isEnabled: Bool = true) {
        self.revName = revName
        self.weight = weight
        self.variables = variables
        self.directions = directions
        self.isEnabled = isEnabled
    }

    var hasDirection: Bool {
        return JointMoveSetting.kinds.first { $0.revName == revName }?.hasDirection ?? false
    }

    /// For a table: "alpha ↑, bl ↓".
    var summary: String {
        return zip(variables, directions).map { hasDirection ? "\($0) \($1 ? "\u{2191}" : "\u{2193}")" : $0 }.joined(separator: ", ")
    }

    func encode(with coder: NSCoder) {
        coder.encode(revName, forKey: "revName")
        coder.encode(weight, forKey: "weight")
        coder.encode(isEnabled, forKey: "isEnabled")
        coder.encode(variables, forKey: "variables")
        coder.encode(directions.map { NSNumber(value: $0) }, forKey: "directions")
    }

    required init?(coder: NSCoder) {
        revName = coder.decodeObject(forKey: "revName") as? String ?? ""
        weight = coder.decodeDouble(forKey: "weight")
        isEnabled = coder.decodeBool(forKey: "isEnabled")
        variables = coder.decodeObject(forKey: "variables") as? [String] ?? []
        directions = (coder.decodeObject(forKey: "directions") as? [NSNumber] ?? []).map { $0.boolValue }
    }
}

/// How the marginal likelihood of the model is estimated: by a power posterior
/// analysis (a series of chains, "stones", from the posterior to the prior),
/// summed up by stepping-stone and path sampling.
@objcMembers
class MarginalLikelihoodSetting: NSObject, NSCoding {

    var isEnabled = false
    /// The marginal likelihood is estimated without the chain being sampled first.
    var insteadOfChain = false
    /// The number of stones (RevBayes' cats), and the shape of the powers they are run at.
    var stones = 50
    var alpha = 0.2
    /// How often the likelihood is recorded on each stone.
    var sampleEvery = 10
    /// Generations before the first stone, and generations on each stone.
    var burnin = 1000
    var generations = 1000

    override init() {
        super.init()
    }

    /// As a script says it: powerPosterior(..., cats=, alpha=, sampleFreq=), its burn-in and its run.
    convenience init(_ written: [String: String]) {
        self.init()
        isEnabled = true
        if let value = written["cats"].flatMap({ Int($0) }), value >= 1 { stones = value }
        if let value = written["alpha"].flatMap({ Double($0) }), value > 0 { alpha = value }
        if let value = written["sampleFreq"].flatMap({ Int($0) }), value >= 1 { sampleEvery = value }
        if let value = written["burnin"].flatMap({ Int($0) }), value >= 0 { burnin = value } else { burnin = 0 }
        if let value = written["generations"].flatMap({ Int($0) }), value >= 1 { generations = value }
    }

    func encode(with coder: NSCoder) {
        coder.encode(isEnabled, forKey: "isEnabled")
        coder.encode(insteadOfChain, forKey: "insteadOfChain")
        coder.encode(stones, forKey: "stones")
        coder.encode(alpha, forKey: "alpha")
        coder.encode(sampleEvery, forKey: "sampleEvery")
        coder.encode(burnin, forKey: "burnin")
        coder.encode(generations, forKey: "generations")
    }

    required init?(coder: NSCoder) {
        isEnabled = coder.decodeBool(forKey: "isEnabled")
        insteadOfChain = coder.decodeBool(forKey: "insteadOfChain")
        stones = max(coder.decodeInteger(forKey: "stones"), 1)
        alpha = coder.decodeDouble(forKey: "alpha") > 0 ? coder.decodeDouble(forKey: "alpha") : 0.2
        sampleEvery = max(coder.decodeInteger(forKey: "sampleEvery"), 1)
        burnin = max(coder.decodeInteger(forKey: "burnin"), 0)
        generations = max(coder.decodeInteger(forKey: "generations"), 1)
    }
}

/// A monitor from RevBayes' own list, besides the three the GUI always offers.
@objcMembers
class CustomMonitorSetting: NSObject, NSCoding {

    /// Arguments the GUI fills in itself, so they are not asked for.
    static let managedArguments: Set<String> = ["filename", "printgen", "append", "separator", "version"]

    /// The Rev name of the monitor, e.g. "mnStochasticVariable".
    var revName: String
    var isEnabled: Bool
    var every: Int
    /// The other arguments, by name, as they are written in Rev (a variable
    /// name, TRUE, a number; text for a String argument is quoted when the script is written).
    var arguments: [String: String]

    init(revName: String, every: Int, arguments: [String: String] = [:], isEnabled: Bool = true) {
        self.revName = revName
        self.every = every
        self.arguments = arguments
        self.isEnabled = isEnabled
    }

    /// The description of the monitor in RevBayes' list.
    var definition: Distribution? {
        return RevBayesCatalog.shared.monitors.first { $0.revName == revName }
    }

    /// The arguments to ask the user for, required ones first.
    var editableParameters: [Parameter] {
        let parameters = (definition?.parameters ?? []).filter { !CustomMonitorSetting.managedArguments.contains($0.name) }
        return parameters.filter { !$0.isOptional } + parameters.filter { $0.isOptional }
    }

    /// For a table: "mnExtNewick(tree=psi)".
    var summary: String {
        let shown = editableParameters.compactMap { parameter in arguments[parameter.name].map { "\(parameter.name)=\($0)" } }
        return "\(revName)(\(shown.joined(separator: ", ")))"
    }

    /// The required arguments that have no value yet.
    var missingArguments: [String] {
        return editableParameters.filter { !$0.isOptional && (arguments[$0.name] ?? "").isEmpty }.map { $0.name }
    }

    func encode(with coder: NSCoder) {
        coder.encode(revName, forKey: "revName")
        coder.encode(isEnabled, forKey: "isEnabled")
        coder.encode(every, forKey: "every")
        coder.encode(arguments, forKey: "arguments")
    }

    required init?(coder: NSCoder) {
        revName = coder.decodeObject(forKey: "revName") as? String ?? ""
        isEnabled = coder.decodeBool(forKey: "isEnabled")
        every = max(coder.decodeInteger(forKey: "every"), 1)
        arguments = coder.decodeObject(forKey: "arguments") as? [String: String] ?? [:]
    }
}

/// Something the analysis records while it runs.
@objcMembers
class MonitorSetting: NSObject, NSCoding {

    enum Kind: String, CaseIterable {
        /// Every parameter of the model, to a file. Feeds the Numbers tool.
        case parameters
        /// The tree, to a file. Feeds the Tree Set tool.
        case trees
        /// A progress line in the log of the MCMC window.
        case screen

        var revName: String {
            switch self {
            case .parameters: return "mnModel"
            case .trees: return "mnFile"
            case .screen: return "mnScreen"
            }
        }

        var title: String {
            switch self {
            case .parameters: return "Parameters"
            case .trees: return "Trees"
            case .screen: return "Progress"
            }
        }

        var explanation: String {
            switch self {
            case .parameters: return "Every parameter of the model, for the Numbers tool (mnModel)."
            case .trees: return "The tree, for the Tree Set tool (mnFile)."
            case .screen: return "A line in the log of this window (mnScreen)."
            }
        }
    }

    var kind: Kind
    var isEnabled: Bool
    /// A sample is recorded every this many generations.
    var every: Int
    /// The variables of the model that are left out of the file of the parameters (the "exclude" of
    /// mnModel): a vector of very many numbers, say. Of the monitor of the parameters only.
    var exclude: [String] = []

    /// The names typed in a list, with commas or spaces between them.
    static func names(typed text: String) -> [String] {
        var names: [String] = []
        for name in text.components(separatedBy: CharacterSet(charactersIn: ",; \t\n")) where !name.isEmpty && !names.contains(name) {
            names.append(name)
        }
        return names
    }

    init(kind: Kind, isEnabled: Bool = true, every: Int) {
        self.kind = kind
        self.isEnabled = isEnabled
        self.every = every
    }

    func encode(with coder: NSCoder) {
        coder.encode(kind.rawValue, forKey: "kind")
        coder.encode(isEnabled, forKey: "isEnabled")
        coder.encode(every, forKey: "every")
        if !exclude.isEmpty { coder.encode(exclude, forKey: "exclude") }
    }

    required init?(coder: NSCoder) {
        guard let kind = Kind(rawValue: coder.decodeObject(forKey: "kind") as? String ?? "") else { return nil }
        self.kind = kind
        isEnabled = coder.decodeBool(forKey: "isEnabled")
        every = max(coder.decodeInteger(forKey: "every"), 1)
        exclude = coder.decodeObject(forKey: "exclude") as? [String] ?? []
    }
}

/// The sampled values of one parameter, for each run of the analysis.
@objcMembers
class ParameterTrace: NSObject, NSCoding {

    var name: String
    var runs: [[Double]]

    init(name: String, runs: [[Double]]) {
        self.name = name
        self.runs = runs
    }

    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: "name")
        coder.encode(runs, forKey: "runs")
    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: "name") as? String ?? ""
        runs = coder.decodeObject(forKey: "runs") as? [[Double]] ?? []
    }

    /// The trace without the first part of each run.
    func discardingBurnin(_ fraction: Double) -> ParameterTrace {
        let fraction = min(max(fraction, 0.0), 1.0)
        return ParameterTrace(name: name, runs: runs.map { Array($0.dropFirst(Int((Double($0.count) * fraction).rounded(.down)))) })
    }

    /// The samples of all runs together.
    var values: [Double] {
        return runs.flatMap { $0 }
    }

    // MARK: - Summaries

    var mean: Double {
        let v = values
        return v.isEmpty ? .nan : v.reduce(0, +) / Double(v.count)
    }

    var standardDeviation: Double {
        let v = values
        guard v.count > 1 else { return .nan }
        let m = mean
        return (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1)).squareRoot()
    }

    var median: Double {
        let v = values.sorted()
        guard !v.isEmpty else { return .nan }
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    /// The shortest interval that contains 95% of the samples.
    var hpd95: (lower: Double, upper: Double) {
        return highestDensityInterval(level: 0.95)
    }

    /// The interval that leaves the same share of the samples out below it as
    /// above it: from the (1 - level)/2 quantile to the (1 + level)/2 quantile.
    func equalTailedInterval(level: Double) -> (lower: Double, upper: Double) {
        let v = values.sorted()
        guard !v.isEmpty else { return (.nan, .nan) }
        func quantile(_ p: Double) -> Double {
            let position = p * Double(v.count - 1)
            let below = Int(position.rounded(.down)), above = min(below + 1, v.count - 1)
            return v[below] + (v[above] - v[below]) * (position - Double(below))
        }
        let level = min(max(level, 0.0), 1.0)
        return (quantile((1 - level) / 2), quantile((1 + level) / 2))
    }

    /// How well the runs agree (the potential scale reduction factor of
    /// Gelman and Rubin): the spread of all the samples against the spread
    /// within a run. Near 1 when the runs sample the same distribution. Not a
    /// number with fewer than two runs.
    var potentialScaleReduction: Double {
        let chains = runs.filter { $0.count >= 2 }
        guard chains.count >= 2, chains.count == runs.count, let n = chains.map({ $0.count }).min() else { return .nan }
        let m = Double(chains.count), length = Double(n)
        var means: [Double] = [], variances: [Double] = []
        for chain in chains {
            let used = chain.suffix(n)
            let mean = used.reduce(0, +) / length
            means.append(mean)
            variances.append(used.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (length - 1))
        }
        let within = variances.reduce(0, +) / m
        guard within > 0 else { return .nan }
        let grand = means.reduce(0, +) / m
        let between = length * means.reduce(0) { $0 + ($1 - grand) * ($1 - grand) } / (m - 1)
        return (((length - 1) / length * within + between / length) / within).squareRoot()
    }

    /// The shortest interval that contains the given share of the samples.
    func highestDensityInterval(level: Double) -> (lower: Double, upper: Double) {
        let v = values.sorted()
        guard !v.isEmpty else { return (.nan, .nan) }
        let inside = max(Int((min(max(level, 0.0), 1.0) * Double(v.count)).rounded(.up)), 1)
        guard inside < v.count else { return (v[0], v[v.count - 1]) }
        var best = 0
        for start in 0...(v.count - inside) where v[start + inside - 1] - v[start] < v[best + inside - 1] - v[best] {
            best = start
        }
        return (v[best], v[best + inside - 1])
    }

    /// The effective sample size: the number of independent samples the
    /// autocorrelated chain is worth, summed over the runs.
    var effectiveSampleSize: Double {
        return runs.reduce(0) { $0 + ParameterTrace.effectiveSampleSize(of: $1) }
    }

    class func effectiveSampleSize(of samples: [Double]) -> Double {
        let n = samples.count
        guard n > 3 else { return Double(n) }
        let mean = samples.reduce(0, +) / Double(n)
        let centered = samples.map { $0 - mean }
        let variance = centered.reduce(0) { $0 + $1 * $1 } / Double(n)
        guard variance > 0 else { return Double(n) }

        // sum the autocorrelations over pairs of lags while the pairs stay
        // positive (Geyer's initial positive sequence)
        func autocorrelation(_ lag: Int) -> Double {
            var sum = 0.0
            for i in 0..<(n - lag) {
                sum += centered[i] * centered[i + lag]
            }
            return sum / Double(n) / variance
        }
        var sumOfPairs = 0.0
        var lag = 0
        while lag + 1 < n {
            let pair = autocorrelation(lag) + autocorrelation(lag + 1)
            if pair <= 0 { break }
            sumOfPairs += pair
            lag += 2
        }
        let autocorrelationTime = max(2 * sumOfPairs - 1, 1)
        return min(Double(n) / autocorrelationTime, Double(n))
    }

    // MARK: - Reading

    /// The parameter columns of a RevBayes log file (the table that mnModel writes).
    class func columns(inLog contents: String) -> [(name: String, values: [Double])] {
        var names: [String] = []
        var columns: [[Double]] = []
        var isNumeric: [Bool] = []
        for line in contents.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if names.isEmpty {
                names = fields
                columns = Array(repeating: [], count: names.count)
                isNumeric = Array(repeating: true, count: names.count)
                continue
            }
            for (index, field) in fields.enumerated() where index < names.count {
                if let value = Double(field) {
                    columns[index].append(value)
                } else {
                    isNumeric[index] = false
                }
            }
        }
        var result: [(name: String, values: [Double])] = []
        for (index, name) in names.enumerated() where isNumeric[index] && !columns[index].isEmpty {
            if name == "Iteration" || name == "Replicate_ID" { continue }
            result.append((name, columns[index]))
        }
        return result
    }

    /// Put the log files of the runs of one analysis together, parameter by parameter.
    class func traces(fromLogs logs: [String]) -> [ParameterTrace] {
        var traces: [ParameterTrace] = []
        var index: [String: Int] = [:]
        for log in logs {
            for column in columns(inLog: log) {
                if let i = index[column.name] {
                    traces[i].runs.append(column.values)
                } else {
                    index[column.name] = traces.count
                    traces.append(ParameterTrace(name: column.name, runs: [column.values]))
                }
            }
        }
        return traces
    }
}
