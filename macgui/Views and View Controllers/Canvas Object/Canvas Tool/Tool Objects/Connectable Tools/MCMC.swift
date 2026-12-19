//
//  MCMC.swift
//  macgui
//
//  Samples the posterior distribution of the model it is connected to by
//  running a Markov chain Monte Carlo analysis in the RevBayes core.
//

import Cocoa
import CryptoKit

extension ToolObject {

    /// The MCMC Tool whose results this tool holds or is made from, if those results are out of
    /// date: the tool itself, or one that is found against the arrows from this tool.
    var outOfDateRun: MCMC? {
        guard let analysis = analysisIfStillThere else { return nil }
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)], next: [ToolObject] = [self]
        while let tool = next.popLast() {
            if let mcmc = tool as? MCMC {
                if mcmc.resultsAreOutOfDate { return mcmc }
                continue
            }
            for arrow in analysis.arrows where arrow.to === tool {
                if seen.insert(ObjectIdentifier(arrow.from)).inserted { next.append(arrow.from) }
            }
        }
        return nil
    }
}

@objcMembers
class MCMC: DataTool {

    enum Key: String {
        case generations, burnin, runs, sampleEvery, moves, variablesWithMoves, monitors, parameterTraces, outputFolderBookmark, jointMoves, customMonitors
    }

    enum MCMCError: Error, LocalizedError {
        case noModel
        case nothingToSample
        case alreadyRunning

        var errorDescription: String? {
            switch self {
            case .noModel: return "Connect a Model Tool to the MCMC Tool first."
            case .nothingToSample: return "The model has no random variable that can be sampled."
            case .alreadyRunning: return "The analysis is already running."
            }
        }
    }

    override var dataToolType: DataTool.DataToolType {
        return .treeData
    }

    // MARK: - Settings

    /// The length of the chain.
    dynamic var generations: Int = 10000 {
        didSet { settingsDidChange() }
    }

    /// Generations run before sampling starts, during which the moves are tuned.
    dynamic var burnin: Int = 1000 {
        didSet { settingsDidChange() }
    }

    /// How often, in generations of burn-in, the moves are tuned. Zero leaves
    /// it to the tool: a tenth of the burn-in, so that they are tuned ten times.
    dynamic var tuningInterval: Int = 0 {
        didSet { settingsDidChange() }
    }

    /// How often the moves are tuned in burn-in, as it is run.
    var effectiveTuningInterval: Int {
        let automatic = max(burnin / 10, 1)
        guard tuningInterval > 0 else { return automatic }
        return burnin > 0 ? min(tuningInterval, burnin) : tuningInterval
    }

    /// The number of independent chains.
    dynamic var runs: Int = 1 {
        didSet { settingsDidChange() }
    }

    /// The number of chains in each run. With more than one the run is Metropolis-coupled (mcmcmc):
    /// one chain samples the posterior as it is and the others a flattened ("heated") copy of it,
    /// and chains swap places now and then, which helps the first across valleys. Only the first
    /// is recorded.
    dynamic var chains: Int = 1 {
        didSet { settingsDidChange() }
    }

    /// How much hotter each chain is than the one before it (RevBayes' deltaHeat): chain i has heat 1 / (1 + delta (i - 1)).
    dynamic var heatStep: Double = MCMC.defaultHeatStep {
        didSet { settingsDidChange() }
    }
    static let defaultHeatStep = 0.2
    /// (each chain is as much work as a run)
    /// The most generations a chain, its burn-in or an interval of the chain can have.
    static let mostGenerations = 1_000_000_000_000_000
    static let mostChains = 100
    /// The most runs.
    static let mostRuns = 100

    /// Every how many generations two chains are asked to swap places.
    dynamic var swapEvery: Int = MCMC.defaultSwapEvery {
        didSet { settingsDidChange() }
    }
    static let defaultSwapEvery = 10

    var isCoupled: Bool { return chains > 1 }

    /// The chain samples the priors alone: what the model is observed to be (its data) is left out
    /// of the reckoning (RevBayes' mymodel.ignoreAllData()). For looking at what the priors say by
    /// themselves, to set against what the data add.
    dynamic var ignoresData: Bool = false {
        didSet { settingsDidChange() }
    }

    // MARK: Threads

    /// How many threads RevBayes may calculate on at the same time (its option numThreads). Only
    /// the calculations of RevBayes that are written for several threads are faster with more
    /// (those of dnPhyloTKF91 and dnPhyloPIP); the results do not depend on the number.
    dynamic var threads: Int = 1 {
        didSet { settingsDidChange() }
    }

    /// Whether the RevBayes the program was built with has the option numThreads.
    static let coreHasThreads: Bool = CoreBridge.coreHasThreads()

    /// The most threads that can be asked for: the processors of this computer.
    static var mostThreads: Int { return max(ProcessInfo.processInfo.activeProcessorCount, 1) }

    /// The variables that are left out of the file of the parameters.
    var parametersExclude: [String] {
        get { return monitor(.parameters).exclude }
        set {
            guard monitor(.parameters).exclude != newValue else { return }
            monitor(.parameters).exclude = newValue
            settingsDidChange()
        }
    }

    // MARK: Checkpoints

    /// Every how many generations the state of the chain is written to a file, from which the run
    /// can be taken up again after it was stopped (or the application was); 0 for never.
    dynamic var checkpointEvery: Int = 0 {
        didSet { settingsDidChange() }
    }

    static let checkpointFileName = "\(MCMC.outputPrefix).state"

    /// Asked for in the tool's window: the next time the analysis is run, the last run is taken up
    /// again from its checkpoint, if it can be. It is asked for one run at a time.
    dynamic var resumesNextRun = false

    /// The generation the chain of the last run was at when its state was last written, if the
    /// files of that run are still there: where the run can be taken up from. (RevBayes writes it
    /// beside the state, in a file of its own for each run.)
    var checkpointGeneration: Int? {
        guard let directory = outputDirectory else { return nil }
        for name in ["\(MCMC.outputPrefix)_mcmc.state", "\(MCMC.outputPrefix)_run_1_mcmc.state"] {
            guard let text = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: " = ")
                if parts.count == 2, parts[0] == "iter", let generation = Int(parts[1].trimmingCharacters(in: .whitespaces)), generation > 0 { return generation }
            }
        }
        return nil
    }

    /// Whether the last run can be taken up from its checkpoint: it is not running, its state was
    /// written, and there are generations left to run.
    var canResume: Bool {
        guard !isRunning, let generation = checkpointGeneration else { return false }
        return generation < max(generations, 1)
    }

    // MARK: Stopping rules

    /// The chain is stopped before its last generation once the smallest effective sample size among
    /// the parameters reaches this (RevBayes' srMinESS); 0 if it is not asked for.
    dynamic var stopAtESS: Double = 0 {
        didSet { settingsDidChange() }
    }

    /// ... and once the potential scale reduction factor of every parameter, between the runs, is
    /// down to this (srGelmanRubin: it takes two runs or more); 0 if it is not asked for.
    dynamic var stopAtPSRF: Double = 0 {
        didSet { settingsDidChange() }
    }

    /// The chain is stopped after this many minutes of sampling, whatever else (srMaxTime); 0 for no limit.
    dynamic var stopAfterMinutes: Double = 0 {
        didSet { settingsDidChange() }
    }

    /// Every how many generations RevBayes looks whether the chain can stop.
    dynamic var checkEvery: Int = MCMC.defaultCheckEvery {
        didSet { settingsDidChange() }
    }
    static let defaultCheckEvery = 1000

    /// Whether the chain may stop early because it has converged (RevBayes then reads the parameters it has sampled).
    var hasConvergenceRules: Bool { return stopAtESS > 0 || stopAtPSRF > 0 }
    var hasStoppingRules: Bool { return hasConvergenceRules || stopAfterMinutes > 0 }

    /// How often the rules are looked at: a whole number of samples of the parameters, so that the
    /// generation a chain stops at is one that was recorded.
    var effectiveCheckEvery: Int {
        let every = max(monitor(.parameters).every, 1)
        return max((max(checkEvery, 1) + every - 1) / every, 1) * every
    }

    /// Why the last run ended before its last generation, with the generation it ended at; nil if it ran its length.
    private(set) var stoppedEarly: (generation: Int, reason: String)?

    /// The last generation recorded in a file of sampled parameters (the first number of its last line); nil if there is none.
    static func lastIteration(inLog file: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = handle.seekToEndOfFile()
        handle.seek(toFileOffset: size > 65536 ? size - 65536 : 0)
        guard let text = String(data: handle.readDataToEndOfFile(), encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n").reversed() {
            if let first = line.split(separator: "\t").first, let number = Int(first.trimmingCharacters(in: .whitespaces)) { return number }
        }
        return nil
    }

    /// The call that makes the analysis, as it is written in Rev.
    var analysisCall: String {
        let common = "mymodel, monitors, moves, nruns=\(max(runs, 1)), combine=\"none\""
        guard isCoupled else { return "mcmc(\(common))" }
        return "mcmcmc(\(common), nchains=\(chains), deltaHeat=\(ModelRevGenerator.number(max(heatStep, 0))), swapInterval=\(max(swapEvery, 1)))"
    }

    /// How often the parameters and the trees are sampled. Each monitor can
    /// also be given its own interval.
    var sampleEvery: Int {
        get {
            return monitor(.parameters).every
        }
        set {
            monitor(.parameters).every = max(newValue, 1)
            monitor(.trees).every = max(newValue, 1)
            settingsDidChange()
        }
    }

    /// The folder the files of each run are copied to, as a bookmark that the
    /// sandbox lets the app use again after a restart. Without one the files
    /// stay in a temporary folder.
    dynamic var outputFolderBookmark: Data? {
        didSet { settingsDidChange() }
    }

    /// The folder chosen for the files of the runs, if there is one and it can still be reached.
    var outputFolder: URL? {
        guard let bookmark = outputFolderBookmark else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    func setOutputFolder(_ url: URL?) {
        guard let url = url else {
            outputFolderBookmark = nil
            return
        }
        outputFolderBookmark = (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData())
    }

    /// Where the files of the last run were copied to, if they were.
    private(set) var savedRunFolder: URL?

    /// Copy the files of the run (script, data, log, trees) into a new,
    /// dated folder inside the chosen folder. Returns that folder.
    /// `addingTo`: a folder the files were copied to earlier in the run; the
    /// files written since are added to it, and no new folder is made.
    @discardableResult
    func copyRunFilesToOutputFolder(addingTo earlier: URL? = nil) -> URL? {
        guard let source = outputDirectory, let folder = outputFolder else { return nil }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = (analysis.name.isEmpty ? "Analysis" : analysis.name).replacingOccurrences(of: "/", with: "-")
        let destination = earlier ?? folder.appendingPathComponent("\(name) \(formatter.string(from: Date()))")
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            where file.lastPathComponent != "setup.Rev" && file.lastPathComponent != MCMC.marginalBurninFolderName {
                let copy = destination.appendingPathComponent(file.lastPathComponent)
                if earlier != nil, FileManager.default.fileExists(atPath: copy.path) { continue }
                try FileManager.default.copyItem(at: file, to: copy)
            }
            savedRunFolder = destination
            return destination
        } catch {
            log += "\nThe files of the run could not be copied to \(folder.path): \(error.localizedDescription)\n"
            return nil
        }
    }

    /// The seed of the random number generator, to make a run repeatable. Not
    /// saved and not yet offered in the window: a run normally uses a new seed.
    var seed: Int?

    /// What is recorded during the analysis: one setting of each kind.
    dynamic var monitors: [MonitorSetting] = MCMC.defaultMonitors() {
        didSet { settingsDidChange() }
    }

    class func defaultMonitors(every: Int = 10) -> [MonitorSetting] {
        return [MonitorSetting(kind: .parameters, every: every),
                MonitorSetting(kind: .trees, every: every),
                MonitorSetting(kind: .screen, every: max(every * 10, 100))]
    }

    func monitor(_ kind: MonitorSetting.Kind) -> MonitorSetting {
        if let setting = monitors.first(where: { $0.kind == kind }) {
            return setting
        }
        let setting = MCMC.defaultMonitors().first { $0.kind == kind }!
        monitors.append(setting)
        return setting
    }

    /// The moves of the analysis. See `updateMoves()`.
    dynamic var moves: [MoveSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Moves that act on several variables at once.
    dynamic var jointMoves: [JointMoveSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Monitors from RevBayes' list, besides the three that are always offered.
    dynamic var customMonitors: [CustomMonitorSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Whether data are simulated from the posterior once the chain has been
    /// sampled (posterior predictive simulation): for each sample that is
    /// used, the observed variables of the model are drawn anew with the
    /// sampled values of the others, and written as a data set.
    dynamic var simulatesFromPosterior = false {
        didSet { settingsDidChange() }
    }

    /// Every how many samples of the chain a data set is simulated.
    dynamic var simulationThinning = 10 {
        didSet { settingsDidChange() }
    }

    /// How many data sets the last run simulated from the posterior.
    private(set) var simulatedDataSetCount = 0

    /// The folder of a run that holds the simulated data sets, one folder each.
    static let simulationFolderName = "posterior_predictive"
    static let stochasticVariablesFileName = "posterior_variables.var"

    // MARK: - Statistics of the data simulated from the posterior

    static let simulatedStatisticsFileName = "posterior_predictive_simulated.csv"
    static let observedStatisticsFileName = "posterior_predictive_observed.csv"
    static let predictiveTestFileName = "posterior_predictive_pvalues.csv"

    /// The statistics of an alignment of nucleotides that the simulated data
    /// are compared with the observed data by, with the expression of
    /// RevBayes for each (# stands for the alignment). They are those of the
    /// RevBayes tutorial on posterior predictive simulation.
    static let alignmentStatistics: [(title: String, expression: String)] = {
        var list: [(String, String)] = []
        func both(_ title: String, _ method: String, _ first: String = "") {
            list.append((title, "#.\(method)(\(first)excludeAmbiguous=FALSE)"))
            list.append((title + " Excluding Ambiguous", "#.\(method)(\(first)excludeAmbiguous=TRUE)"))
        }
        both("Number Invariant Sites", "getNumInvariantSites")
        both("Max GC", "maxGcContent")
        both("Max Invariant Block Length", "maxInvariableBlockLength")
        both("Max Pairwise Difference", "maxPairwiseDifference")
        both("Max Variable Block Length", "maxVariableBlockLength")
        both("Min GC", "minGcContent")
        both("Min Pairwise Difference", "minPairwiseDifference")
        both("Number Invariable Block", "numInvariableBlocks")
        both("Mean GC", "meanGcContent")
        for position in 1...3 { both("Mean GC \(position)", "meanGcContentByCodonPosition", "\(position), ") }
        both("Var GC", "varGcContent")
        for position in 1...3 { both("Var GC \(position)", "varGcContentByCodonPosition", "\(position), ") }
        list.append(("Theta", "fnWattersonsTheta(#)"))
        list.append(("Segregating-Sites", "fnSegregatingSites(#)"))
        list.append(("Tajima-D", "fnTajimasD(#)"))
        list.append(("Tajima-Pi", "fnTajimasPi(#)"))
        return list
    }()

    /// The Rev lines that write the statistics of every simulated data set to
    /// one table and those of the observed data to another.
    /// - Parameters: the variable that is observed (its simulated values are in files of its name), the
    ///   name the observed data have in the script, the folder of the simulations and that of the run.
    class func statisticsScript(variable: String, observed: String, simulations: String, folder: String) -> [String] {
        let titles = alignmentStatistics.map { ModelRevGenerator.quoted($0.title) }.joined(separator: ", ")
        func values(of data: String) -> String { return alignmentStatistics.map { $0.expression.replacingOccurrences(of: "#", with: data) }.joined(separator: ", ") }
        let simulated = ModelRevGenerator.quoted(folder + "/" + simulatedStatisticsFileName), real = ModelRevGenerator.quoted(folder + "/" + observedStatisticsFileName)
        return [
            "pps_count = listFiles(path=\(ModelRevGenerator.quoted(simulations))).size()",
            "write(file=\(simulated), sep=\",\", append=FALSE, \(titles))",
            "write(file=\(simulated), \"\\n\", append=TRUE)",
            "for (pps_i in 1:pps_count) {",
            "    pps_data <- readDiscreteCharacterData(\(ModelRevGenerator.quoted(simulations + "/posterior_predictive_sim_")) + pps_i + \"/\(variable).nex\")",
            "    write(file=\(simulated), sep=\",\", append=TRUE, \(values(of: "pps_data")))",
            "    write(file=\(simulated), \"\\n\", append=TRUE)",
            "}",
            "write(file=\(real), sep=\",\", append=FALSE, \(titles))",
            "write(file=\(real), \"\\n\", append=TRUE)",
            "write(file=\(real), sep=\",\", append=TRUE, \(values(of: observed)))",
            "write(file=\(real), \"\\n\", append=TRUE)",
        ]
    }

    /// How the observed data compare with the simulated data in one statistic.
    struct PredictiveTest: Equatable {
        var statistic: String
        var observed: Double
        /// The middle of the simulated values.
        var simulatedMedian: Double
        /// The share of the simulated values at or below the observed one, and at or above it.
        var lower: Double
        var upper: Double
        var twoTailed: Double
        var midpoint: Double
        /// How far the observed value is from the middle of the simulated ones, in their standard deviations.
        var effectSize: Double
    }

    /// The tests the last run made of the model: one for each statistic of the data.
    private(set) var predictiveTests: [PredictiveTest] = []

    /// The numbers of a table of statistics as RevBayes writes it: a line of titles, and a line of numbers for each data set.
    class func statisticsTable(_ text: String) -> (titles: [String], rows: [[Double]]) {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { String($0) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.first else { return ([], []) }
        let titles = first.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let rows = lines.dropFirst().map { $0.components(separatedBy: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) ?? .nan } }
        return (titles, rows.filter { $0.count == titles.count })
    }

    /// Compare the observed data with the simulated data, statistic by statistic, as the tutorial of RevBayes does:
    /// the shares of the simulated values below, at and above the observed one, and the effect size.
    class func predictiveTests(simulated: String, observed: String) -> [PredictiveTest] {
        let sims = statisticsTable(simulated), real = statisticsTable(observed)
        guard let values = real.rows.first, real.titles == sims.titles, !sims.rows.isEmpty else { return [] }
        var tests: [PredictiveTest] = []
        for (column, title) in sims.titles.enumerated() {
            let numbers = sims.rows.map { $0[column] }.filter { !$0.isNaN }
            let value = values[column]
            guard !numbers.isEmpty, !value.isNaN else { continue }
            let n = Double(numbers.count)
            let below = Double(numbers.filter { $0 < value }.count) / n, equal = Double(numbers.filter { $0 == value }.count) / n
            let above = 1.0 - below - equal
            let sorted = numbers.sorted()
            let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
            let mean = numbers.reduce(0, +) / n
            let deviation = numbers.count > 1 ? (numbers.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / (n - 1)).squareRoot() : 0
            tests.append(PredictiveTest(statistic: title, observed: value, simulatedMedian: median, lower: below + equal, upper: above + equal,
                                        twoTailed: min(2 * min(below + equal, above + equal), 1), midpoint: below + 0.5 * equal,
                                        effectSize: deviation > 0 ? abs((median - value) / deviation) : (median == value ? 0 : .infinity)))
        }
        return tests
    }

    /// The tests as a table, as the tutorial writes it.
    class func table(of tests: [PredictiveTest]) -> String {
        var text = "Statistic,Observed,Simulated Median,Lower 1-tailed,Upper 1-tailed,Two-tailed,Midpoint,Effect Size\n"
        for test in tests {
            text += ([test.statistic] + [test.observed, test.simulatedMedian, test.lower, test.upper, test.twoTailed, test.midpoint, test.effectSize].map { String($0) }).joined(separator: ",") + "\n"
        }
        return text
    }

    /// Read the statistics a run wrote, and compare the observed data with the simulated; the table of the tests is written beside them.
    @discardableResult
    func readPredictiveTests(in folder: URL? = nil) -> [PredictiveTest] {
        guard let directory = folder ?? outputDirectory,
              let simulated = try? String(contentsOf: directory.appendingPathComponent(MCMC.simulatedStatisticsFileName), encoding: .utf8),
              let observed = try? String(contentsOf: directory.appendingPathComponent(MCMC.observedStatisticsFileName), encoding: .utf8) else { return [] }
        let tests = MCMC.predictiveTests(simulated: simulated, observed: observed)
        try? MCMC.table(of: tests).write(to: directory.appendingPathComponent(MCMC.predictiveTestFileName), atomically: true, encoding: .utf8)
        return tests
    }

    /// The folders of the data sets a run simulated from the posterior.
    func simulatedDataSets(in folder: URL? = nil) -> [URL] {
        guard let directory = folder ?? outputDirectory else { return [] }
        let place = directory.appendingPathComponent(MCMC.simulationFolderName)
        return ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Whether, and how, the marginal likelihood of the model is estimated after the chain (or in place of it).
    dynamic var marginal = MarginalLikelihoodSetting() {
        didSet { settingsDidChange() }
    }

    /// The marginal likelihood (its logarithm) the last run estimated, by
    /// stepping-stone sampling and by path sampling.
    private(set) var marginalLikelihood: (steppingStone: Double, pathSampling: Double)?

    /// For a label: "stepping-stone −1234.56, path sampling −1234.60".
    var marginalLikelihoodText: String? {
        guard let estimate = marginalLikelihood else { return nil }
        return String(format: "stepping-stone %.4f, path sampling %.4f", estimate.steppingStone, estimate.pathSampling)
    }

    /// Whether the settings are still those a new MCMC Tool has: nothing the user chose would be lost by replacing them.
    var hasDefaultSettings: Bool {
        return generations == 10000 && burnin == 1000 && runs == 1 && chains == 1 && !hasStoppingRules && !ignoresData && checkpointEvery == 0 && threads == 1 && parametersExclude.isEmpty && tuningInterval == 0 && jointMoves.isEmpty && customMonitors.isEmpty && !marginal.isEnabled && !simulatesFromPosterior
    }

    /// Take up what a script says of the analysis: the length of the chain and its burn-in, the
    /// number of chains, how often things are recorded, the further monitors and the joint moves.
    /// What the script does not say is left as it is.
    func adopt(_ settings: RevAnalysisSettings) {
        if let value = settings.generations, value > 0 { generations = value }
        if let value = settings.burnin, value >= 0 { burnin = value }
        if let value = settings.tuningInterval, value > 0 { tuningInterval = value }
        if let value = settings.runs, value >= 1 { runs = min(value, MCMC.mostRuns) }
        if let value = settings.chains, value >= 1 { chains = min(value, MCMC.mostChains) }
        if let value = settings.heatStep, value >= 0 { heatStep = value }
        if let value = settings.swapEvery, value >= 1 { swapEvery = value }
        if let value = settings.stopAtESS, value > 0 { stopAtESS = value }
        if let value = settings.stopAtPSRF, value > 0 { stopAtPSRF = value }
        if let value = settings.stopAfterMinutes, value > 0 { stopAfterMinutes = value }
        if let value = settings.checkEvery, value >= 1 { checkEvery = value }
        if let value = settings.ignoresData { ignoresData = value }
        if let value = settings.checkpointEvery, value >= 1 { checkpointEvery = value }
        if let value = settings.parametersEvery, value >= 1 { monitor(.parameters).every = value }
        if !settings.parametersExclude.isEmpty { monitor(.parameters).exclude = settings.parametersExclude }
        if let value = settings.threads, value >= 1 { threads = min(value, MCMC.mostThreads) }
        if let value = settings.treesEvery, value >= 1 { monitor(.trees).every = value }
        if let value = settings.screenEvery, value >= 1 { monitor(.screen).every = value }
        if let value = settings.alignmentsEvery, value >= 1 {
            scriptAlignmentsEvery = value
            for set in alignmentSets { set.every = value }
        }
        if let value = settings.mappingsEvery, value >= 1 {
            scriptMappingsEvery = value
            for set in historySets { set.every = value }
        }
        if !settings.customMonitors.isEmpty {
            customMonitors = settings.customMonitors.map { CustomMonitorSetting(revName: $0.revName, every: $0.every, arguments: $0.arguments, isEnabled: $0.isEnabled) }
        }
        if !settings.jointMoves.isEmpty {
            jointMoves = settings.jointMoves.map { JointMoveSetting(revName: $0.revName, weight: $0.weight, variables: $0.variables, directions: $0.directions, isEnabled: $0.isEnabled) }
        }
        if let thinning = settings.predictiveThinning {
            simulatesFromPosterior = true
            simulationThinning = max(thinning, 1)
        }
        if !settings.marginal.isEmpty {
            let setting = MarginalLikelihoodSetting(settings.marginal)
            // a script that only estimates the marginal likelihood never runs a chain of its own
            setting.insteadOfChain = settings.generations == nil
            marginal = setting
        }
        settingsDidChange()
    }

    /// The Rev name and type of every variable of the connected model.
    func modelVariables() -> [(name: String, type: String)] {
        guard let model = self.model else { return [] }
        let generator = ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false)
        return (try? generator.generate().variables) ?? []
    }

    /// The variables that have been given their default moves. A variable in
    /// this list without moves is one the user removed the moves of.
    private var variablesWithMoves: [String] = []

    func settingsChanged() {
        settingsDidChange()
    }

    private func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    // MARK: - State of the run (not saved)

    dynamic var isRunning: Bool = false

    /// From 0 to 1.
    dynamic var progress: Double = 0.0
    /// Whether the chain that is running is in its burn-in: `progress` is then how far the burn-in is.
    private(set) var isBurningIn = false

    /// The script that was run and what RevBayes printed.
    dynamic var log: String = ""

    /// How many trees and parameters the last run sampled. The samples
    /// themselves are not kept here: they are handed to the Tree Set and
    /// Number Set tools connected to the outlets, which hold and save them.
    private(set) var sampledTreeCount = 0
    private(set) var sampledParameterCount = 0

    /// Where the files of the last run are.
    private(set) var outputDirectory: URL?

    private var progressTimer: Timer?

    // MARK: - Life cycle

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.mcmc.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .purple)]
        self.outlets = [Connector(type: .treedata), Connector(type: .parameterSamples), Connector(type: .histories), Connector(type: .sampledAlignments)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        ranOn = aDecoder.decodeObject(forKey: "ranOn") as? String
        if aDecoder.containsValue(forKey: Key.generations.rawValue) {
            generations = aDecoder.decodeInteger(forKey: Key.generations.rawValue)
            burnin = aDecoder.decodeInteger(forKey: Key.burnin.rawValue)
            runs = min(max(aDecoder.decodeInteger(forKey: Key.runs.rawValue), 1), MCMC.mostRuns)
            tuningInterval = aDecoder.decodeInteger(forKey: "tuningInterval")
            if aDecoder.containsValue(forKey: "chains") {
                chains = min(max(aDecoder.decodeInteger(forKey: "chains"), 1), MCMC.mostChains)
                heatStep = aDecoder.decodeDouble(forKey: "heatStep")
                swapEvery = max(aDecoder.decodeInteger(forKey: "swapEvery"), 1)
            }
            if aDecoder.containsValue(forKey: "checkEvery") {
                stopAtESS = aDecoder.decodeDouble(forKey: "stopAtESS")
                stopAtPSRF = aDecoder.decodeDouble(forKey: "stopAtPSRF")
                stopAfterMinutes = aDecoder.decodeDouble(forKey: "stopAfterMinutes")
                checkEvery = max(aDecoder.decodeInteger(forKey: "checkEvery"), 1)
            }
            ignoresData = aDecoder.decodeBool(forKey: "ignoresData")
            checkpointEvery = max(aDecoder.decodeInteger(forKey: "checkpointEvery"), 0)
            threads = min(max(aDecoder.decodeInteger(forKey: "threads"), 1), MCMC.mostThreads)
            if aDecoder.containsValue(forKey: "scriptMappingsEvery") { scriptMappingsEvery = max(aDecoder.decodeInteger(forKey: "scriptMappingsEvery"), 1) }
            if aDecoder.containsValue(forKey: "scriptAlignmentsEvery") { scriptAlignmentsEvery = max(aDecoder.decodeInteger(forKey: "scriptAlignmentsEvery"), 1) }
            if let monitors = aDecoder.decodeObject(forKey: Key.monitors.rawValue) as? [MonitorSetting], !monitors.isEmpty {
                self.monitors = monitors
            } else {
                self.monitors = MCMC.defaultMonitors(every: max(aDecoder.decodeInteger(forKey: Key.sampleEvery.rawValue), 1))
            }
            moves = aDecoder.decodeObject(forKey: Key.moves.rawValue) as? [MoveSetting] ?? []
            variablesWithMoves = aDecoder.decodeObject(forKey: Key.variablesWithMoves.rawValue) as? [String] ?? []
            // (documents of earlier versions held the sampled parameters here as well; they are in the Number Set)
            trees = []
            outputFolderBookmark = aDecoder.decodeObject(forKey: Key.outputFolderBookmark.rawValue) as? Data
            jointMoves = aDecoder.decodeObject(forKey: Key.jointMoves.rawValue) as? [JointMoveSetting] ?? []
            customMonitors = aDecoder.decodeObject(forKey: Key.customMonitors.rawValue) as? [CustomMonitorSetting] ?? []
            marginal = aDecoder.decodeObject(forKey: "marginal") as? MarginalLikelihoodSetting ?? MarginalLikelihoodSetting()
            simulatesFromPosterior = aDecoder.decodeBool(forKey: "simulatesFromPosterior")
            simulationThinning = max(aDecoder.decodeInteger(forKey: "simulationThinning"), 1)
            simulatedDataSetCount = aDecoder.decodeInteger(forKey: "simulatedDataSetCount")
            if let text = aDecoder.decodeObject(forKey: "predictiveTests") as? String {
                predictiveTests = text.split(separator: "\n").dropFirst().compactMap { line in
                    let parts = line.components(separatedBy: ",")
                    let numbers = parts.dropFirst().compactMap { Double($0) }
                    guard parts.count == 8, numbers.count == 7 else { return nil }
                    return PredictiveTest(statistic: parts[0], observed: numbers[0], simulatedMedian: numbers[1], lower: numbers[2], upper: numbers[3],
                                          twoTailed: numbers[4], midpoint: numbers[5], effectSize: numbers[6])
                }
            }
            if aDecoder.containsValue(forKey: "marginalSteppingStone") {
                marginalLikelihood = (aDecoder.decodeDouble(forKey: "marginalSteppingStone"), aDecoder.decodeDouble(forKey: "marginalPathSampling"))
            }
        }
        // a tool saved before parameters were sent on has only the tree outlet
        if !outlets.contains(where: { $0.type == .parameterSamples }) {
            outlets.append(Connector(type: .parameterSamples))
        }
        // and one saved before histories were sent on has no outlet for them
        if !outlets.contains(where: { $0.type == .sampledAlignments }) {
            // (after the outlet for the mappings, which a document of before that outlet gets first)
            if !outlets.contains(where: { $0.type == .histories }) { outlets.append(Connector(type: .histories)) }
            outlets.append(Connector(type: .sampledAlignments))
        }
        if !outlets.contains(where: { $0.type == .histories }) {
            outlets.append(Connector(type: .histories))
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        if let ranOn = ranOn { coder.encode(ranOn, forKey: "ranOn") }
        coder.encode(generations, forKey: Key.generations.rawValue)
        coder.encode(burnin, forKey: Key.burnin.rawValue)
        coder.encode(runs, forKey: Key.runs.rawValue)
        coder.encode(tuningInterval, forKey: "tuningInterval")
        coder.encode(chains, forKey: "chains")
        coder.encode(heatStep, forKey: "heatStep")
        coder.encode(swapEvery, forKey: "swapEvery")
        coder.encode(stopAtESS, forKey: "stopAtESS")
        coder.encode(stopAtPSRF, forKey: "stopAtPSRF")
        coder.encode(stopAfterMinutes, forKey: "stopAfterMinutes")
        coder.encode(checkEvery, forKey: "checkEvery")
        coder.encode(ignoresData, forKey: "ignoresData")
        coder.encode(checkpointEvery, forKey: "checkpointEvery")
        coder.encode(threads, forKey: "threads")
        if let every = scriptMappingsEvery { coder.encode(every, forKey: "scriptMappingsEvery") }
        if let every = scriptAlignmentsEvery { coder.encode(every, forKey: "scriptAlignmentsEvery") }
        coder.encode(sampleEvery, forKey: Key.sampleEvery.rawValue)
        coder.encode(monitors, forKey: Key.monitors.rawValue)
        coder.encode(moves, forKey: Key.moves.rawValue)
        coder.encode(variablesWithMoves, forKey: Key.variablesWithMoves.rawValue)
        coder.encode(outputFolderBookmark, forKey: Key.outputFolderBookmark.rawValue)
        coder.encode(jointMoves, forKey: Key.jointMoves.rawValue)
        coder.encode(customMonitors, forKey: Key.customMonitors.rawValue)
        coder.encode(marginal, forKey: "marginal")
        coder.encode(simulatesFromPosterior, forKey: "simulatesFromPosterior")
        coder.encode(simulationThinning, forKey: "simulationThinning")
        coder.encode(simulatedDataSetCount, forKey: "simulatedDataSetCount")
        coder.encode(predictiveTests.isEmpty ? nil : MCMC.table(of: predictiveTests), forKey: "predictiveTests")
        if let estimate = marginalLikelihood {
            coder.encode(estimate.steppingStone, forKey: "marginalSteppingStone")
            coder.encode(estimate.pathSampling, forKey: "marginalPathSampling")
        }
    }

    // MARK: - Moves

    /// The random variables of the connected model that the analysis samples.
    func sampledVariables() -> [SampledVariable] {
        guard let model = self.model else { return [] }
        let generator = ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false)
        return (try? generator.generate().sampledVariables) ?? []
    }

    /// Bring the moves in line with the model: a variable that is new gets its
    /// default moves, and the moves of a variable that is gone are dropped.
    /// Moves the user changed or removed are left as they are.
    @discardableResult
    func updateMoves() -> [SampledVariable] {
        let variables = sampledVariables()
        guard model != nil, !variables.isEmpty || moves.isEmpty else { return variables }
        let names = Set(variables.map { $0.name })
        var updated = moves.filter { names.contains($0.variable) }
        var known = variablesWithMoves.filter { names.contains($0) }
        for variable in variables where !known.contains(variable.name) {
            known.append(variable.name)
            for move in variable.defaultMoves {
                updated.append(MoveSetting(variable: variable.name, revName: move.revName, weight: move.weight, options: move.options, onWhole: move.onWhole))
            }
        }
        // keep the moves in the order of the variables
        let order = Dictionary(uniqueKeysWithValues: variables.enumerated().map { ($1.name, $0) })
        updated = updated.enumerated().sorted {
            let a = order[$0.element.variable] ?? 0, b = order[$1.element.variable] ?? 0
            return a == b ? $0.offset < $1.offset : a < b
        }.map { $0.element }
        if updated.count != moves.count || known != variablesWithMoves || zip(updated, moves).contains(where: { $0 !== $1 }) {
            variablesWithMoves = known
            moves = updated
        }
        return variables
    }

    /// Discard the user's changes and give every variable its default moves.
    func resetMoves() {
        variablesWithMoves = []
        moves = []
        updateMoves()
    }

    // MARK: - The model

    /// The Model Tool connected to the inlet.
    var model: Model? {
        for connection in analysis.arrows where connection.to === self {
            if let model = connection.from as? Model {
                return model
            }
        }
        return nil
    }

    // MARK: - The script

    struct Script {
        /// The whole analysis, as it would be run from the command line.
        var text: String
        /// Everything up to and including the creation of the mcmc object. The
        /// GUI runs this and then asks for the chain a segment at a time.
        var setupText: String
        /// The interval at which moves are tuned during burn-in.
        var tuningInterval: Int
        /// The commands that estimate the marginal likelihood, if it is asked for.
        var marginalCommands: [String] = []
        /// If the chain may stop early because it has converged: every how many generations RevBayes
        /// looks, how often the parameters are recorded, and the file of the first run's parameters.
        var convergenceCheck: (every: Int, sampleEvery: Int, log: URL)?
        /// If the state of the chain is written as it runs: what the run is told of that, as Rev (", checkpointFile=..., checkpointInterval=..."), and the file.
        var checkpointArguments = ""
        var checkpointFile: URL?
        /// The commands that simulate data from the posterior, if that is asked for.
        var simulationCommands: [String] = []
        /// The script that works out the statistics of the simulated and the observed data; empty if there is none.
        var statisticsText = ""
        var dataFiles: [(matrix: DataMatrix, url: URL)]
        var variablesWithoutMoves: [String]
        var startingTreeNotes: [String] = []
        var hasTree: Bool
        /// The alignments whose histories the run records for a History Set tool, with their files;
        /// and the trees whose samples are written with them (the Rev name of each, and its file without the extension).
        var histories: [HistoryRecord] = []
        var historyTrees: [(name: String, stem: String)] = []
        /// The alignment variables whose alignments the run records for an Alignment Set tool, with their files.
        var alignments: [HistoryRecord] = []
    }

    /// The files of the histories a run records: their names start with this, and these are their
    /// extensions (of the histories, the alignments and the trees). They are not read as samples of
    /// parameters or of trees.
    static let historyPrefix = "samples_history"
    static let historyMapExtension = "hmap"
    static let historyAlignmentExtension = "haln"
    static let historyTreesExtension = "htrees"
    /// The files of the alignments recorded for an Alignment Set tool.
    static let alignmentSetPrefix = "samples_alignment"
    static let alignmentSetExtension = "saln"

    /// Every how many generations a history is recorded: the least of what the History Set tools
    /// joined to the tool ask for. Nil if none is joined.
    var historiesEvery: Int? {
        return historySets.map { $0.every }.min().map { max($0, 1) }
    }

    /// How often the script the settings were read from records a stochastic mapping: for the
    /// Stochastic Mapping Tool that is added for it, or joined to the tool later. It is saved with the tool.
    private(set) var scriptMappingsEvery: Int?

    /// How often the script the settings were read from records the alignments, for the Alignment
    /// Set tool that is added for it, or joined to the tool later. It is saved with the tool.
    private(set) var scriptAlignmentsEvery: Int?

    /// The Alignment Set tools joined to the tool.
    var alignmentSets: [AlignmentSet] {
        return analysis.arrows.filter { $0.from === self }.compactMap { $0.to as? AlignmentSet }
    }

    /// Every how many generations the alignments are recorded: the least of what the Alignment Set
    /// tools joined to the outlet ask for. Nil if none is joined: no alignments are recorded then.
    var alignmentsEvery: Int? {
        return alignmentSets.map { $0.every }.min().map { max($0, 1) }
    }

    /// The Stochastic Mapping Tools (History Sets) joined to the tool.
    var historySets: [HistorySet] {
        return analysis.arrows.filter { $0.from === self }.compactMap { $0.to as? HistorySet }
    }

    /// Whether the model has an alignment that is sampled (the TKF91 model or the Poisson Indel Process), of which histories can be sampled.
    var modelHasHistories: Bool {
        return model?.nodes.contains { ModelRevScript.historyDistributions.contains($0.distribution?.revName ?? "") } ?? false
    }

    /// Whether the model has an alignment that is fixed (an ordinary substitution model), of which
    /// the substitutions at every site can be sampled.
    var modelHasFixedHistories: Bool {
        return model?.nodes.contains { ModelRevScript.fixedHistoryDistributions.contains($0.distribution?.revName ?? "") } ?? false
    }

    /// Whether the list of the monitors has a line for the stochastic mappings: always for a model
    /// with an alignment that is sampled, and for a model with a fixed alignment once a Stochastic
    /// Mapping Tool is joined (most analyses with a fixed alignment do not record mappings).
    var listsMappingsMonitor: Bool {
        return modelHasHistories || (modelHasFixedHistories && !historySets.isEmpty)
    }

    /// The parts of a list written with commas, not counting the commas inside brackets.
    class func partsAtTopLevel(of list: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in list {
            if "([{".contains(character) { depth += 1 }
            if ")]}".contains(character) { depth -= 1 }
            if character == ",", depth == 0 {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current.trimmingCharacters(in: .whitespaces))
        return parts.filter { !$0.isEmpty }
    }

    static let outputPrefix = "samples"
    /// The files of the power posterior analysis: the likelihoods of its stones, and the two estimates.
    static let powerPosteriorFileName = "power_posterior.out"
    static let steppingStoneFileName = "marginal_stepping_stone.out"
    static let pathSamplingFileName = "marginal_path_sampling.out"

    /// The marginal likelihood a run wrote into its folder, if it estimated it.
    /// How far the stones of a power posterior analysis have got, from the files RevBayes writes
    /// in `folder`: one for each stone, with a line for each sample of it. RevBayes first runs a
    /// stone for as many generations again without sampling it, and begins its file after that:
    /// a stone whose file is begun is taken to be half done, and the other half is read from its
    /// samples. `completed`: the stones that are done. `fraction`: of the whole. Nil if no file
    /// has been begun.
    static func marginalProgress(in folder: URL, stones: Int, generations: Int) -> (completed: Int, fraction: Double)? {
        let stem = (powerPosteriorFileName as NSString).deletingPathExtension + "_stone_"
        let ending = "." + (powerPosteriorFileName as NSString).pathExtension
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var begun: [Int] = []
        for name in names where name.hasPrefix(stem) && name.hasSuffix(ending) {
            if let index = Int(name.dropFirst(stem.count).dropLast(ending.count)) { begun.append(index) }
        }
        guard let newest = begun.max(), stones > 0 else { return nil }
        // (the stone that was begun last: the generation of its last sample)
        var generation = 0
        if let text = try? String(contentsOf: folder.appendingPathComponent(stem + String(newest) + ending), encoding: .utf8),
           let line = text.split(separator: "\n").last, let first = line.split(separator: "\t").first, let state = Int(first) {
            generation = state
        }
        let within = 0.5 + 0.5 * min(max(Double(generation) / Double(max(generations, 1)), 0), 1)
        let completed = min(begun.count - 1 + (generation >= generations ? 1 : 0), stones)
        return (completed, min((Double(begun.count - 1) + within) / Double(stones), 1))
    }

    /// The folder (in the folder of the run) in which RevBayes notes how far the burn-in of a power
    /// posterior analysis has got. It is removed when the burn-in is over.
    static let marginalBurninFolderName = "marginal_burnin_progress"

    /// The generation the burn-in of a power posterior analysis has reached, from what RevBayes
    /// notes in `folder` ("iter = 350"). Nil if it has noted nothing yet.
    static func marginalBurninGeneration(in folder: URL) -> Int? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard let name = names.first(where: { $0.contains("_burnin_info") && !$0.hasPrefix(".") }),
              let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: " = ")
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "iter" { return Int(parts[1].trimmingCharacters(in: .whitespaces)) }
        }
        return nil
    }

    /// What the tool tip of the bar says while the stones are run.
    static func marginalNote(completed: Int, stones: Int) -> String {
        return completed >= stones ? "Marginal likelihood: \(stones) of \(stones) stones done"
                                   : "Marginal likelihood: stone \(completed + 1) of \(stones)"
    }

    func readMarginalLikelihood(in folder: URL? = nil) -> (steppingStone: Double, pathSampling: Double)? {
        guard let directory = folder ?? outputDirectory else { return nil }
        func number(_ name: String) -> Double? {
            return (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        guard let first = number(MCMC.steppingStoneFileName), let second = number(MCMC.pathSamplingFileName) else { return nil }
        return (first, second)
    }
    /// The monitors that record states for the nodes of a tree, and the file the tree is written to for summing them up.
    /// The index of the loop that makes a monitor for each element of a variable on a plate.
    static let monitorIndex = "monitor_index"

    /// The start of the name of the file of each element, for a monitor of a variable on a plate: the
    /// number of the element and ".txt" come after it (samples_mnAlignment_2_element_17.txt).
    static func elementMonitorStem(_ revName: String, _ number: Int) -> String {
        return "\(MCMC.outputPrefix)_\(revName)_\(number)_element_"
    }

    /// Whether a monitor takes one variable for a parameter, not a vector of them.
    static func takesOneVariable(_ parameter: Parameter) -> Bool {
        return !parameter.isEllipsis && parameter.dimension == 0 && !parameter.acceptedTypes.contains { $0.hasSuffix("[]") }
    }

    static let stateMonitors: Set<String> = ["mnJointConditionalAncestralState", "mnStochasticCharacterMap"]
    static let stateTreeFileName = "samples_state_tree.txt"

    /// The complete Rev script of the analysis: data, model, moves, monitors and the run.
    func script(outputDirectory: URL) throws -> Script {

        guard let model = self.model else { throw MCMCError.noModel }
        updateMoves()
        let generator = ModelRevGenerator(model: model, dataDirectory: outputDirectory)
        var chosen: [String: [MoveChoice]] = [:]
        for name in variablesWithMoves {
            chosen[name] = moves.filter { $0.variable == name && $0.isEnabled && $0.weight > 0 }.map { ($0.revName, $0.weight, $0.options, $0.onWhole) }
        }
        generator.chosenMoves = chosen
        let modelScript = try generator.generate()
        guard modelScript.lines.contains(where: { $0.contains("moves.append(") }) else { throw MCMCError.nothingToSample }

        let length = max(generations, 1)
        func file(_ ext: String) -> String {
            return ModelRevGenerator.quoted(outputDirectory.appendingPathComponent("\(MCMC.outputPrefix).\(ext)").path)
        }

        var lines: [String] = []
        lines.append("# Written by the RevBayes GUI")
        lines.append("clear()")
        // (the seed of this tool, or else the one the script the model was read from asked for)
        if let seed = seed ?? modelScript.seed {
            lines.append("seed(\(seed))")
        }
        // (a script starts with one thread; the option is not saved in the settings file of RevBayes)
        if MCMC.coreHasThreads, threads > 1, MCMC.mostThreads > 1 {
            lines.append("setOption(\"numThreads\", \(min(threads, MCMC.mostThreads)), save=FALSE)")
        }
        lines.append("")
        lines.append("# The model")
        lines.append(contentsOf: modelScript.lines)
        // moves on several variables together; a variable that has left the model is left out
        let sampled = Set(modelScript.sampledVariables.map { $0.name })
        var jointLines: [String] = []
        for (index, move) in jointMoves.enumerated() where move.isEnabled && move.weight > 0 {
            let members = MCMC.members(of: move, among: sampled)
            guard members.count >= 2 else { continue }
            let name = "joint_move_\(index + 1)"
            jointLines.append("\(name) = \(move.revName)(weight=\(ModelRevGenerator.number(move.weight)))")
            for (variable, up) in members {
                let direction = move.hasDirection ? ", up=\(up ? "TRUE" : "FALSE")" : ""
                if let range = modelScript.elementRanges[variable] {
                    // a variable on a plate is given element by element: together its elements are not one variable of RevBayes
                    jointLines.append("for (\(range.index) in \(range.first):\(range.last)) {")
                    jointLines.append("    \(name).addVariable(\(variable)[\(range.index)]\(direction))")
                    jointLines.append("}")
                } else {
                    jointLines.append("\(name).addVariable(\(variable)\(direction))")
                }
            }
            jointLines.append("moves.append( \(name) )")
        }
        if !jointLines.isEmpty {
            lines.append("# Moves on several variables together")
            lines.append(contentsOf: jointLines)
            lines.append("")
        }
        lines.append("mymodel = model(\(modelScript.anyVariable))")
        if ignoresData {
            // the priors alone: what is observed takes no part
            lines.append("mymodel.ignoreAllData()")
        }
        // The states recorded for the nodes of a tree are summed up on that
        // tree afterward (in a Tree Set Summary tool): a tree that is not
        // sampled is written beside them, with the numbers of its nodes.
        let stateMonitors = customMonitors.filter { $0.isEnabled && $0.missingArguments.isEmpty && MCMC.stateMonitors.contains($0.revName) }
        if !stateMonitors.isEmpty {
            let named = stateMonitors.compactMap { monitor in ["tree", "cdbdp", "glhbdsp"].compactMap { monitor.arguments[$0] }.first { !$0.isEmpty } }.first
            let tree = named ?? modelScript.variables.first { $0.type.hasSuffix("Tree") }?.name
            if let tree = tree, tree != modelScript.treeVariable {
                lines.append("write(\(tree), filename=\(ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(MCMC.stateTreeFileName).path)))")
            }
        }
        lines.append("")
        lines.append("# What is recorded")
        lines.append("monitors = VectorMonitors()")
        let parameters = monitor(.parameters), trees = monitor(.trees), screen = monitor(.screen)
        if parameters.isEnabled {
            // (a variable that has left the model is not named: RevBayes would have nothing to leave out)
            let known = Set(modelScript.variables.map { $0.name })
            let excluded = parameters.exclude.filter { known.contains($0) }
            let exclude = excluded.isEmpty ? "" : ", exclude=[\(excluded.map { ModelRevGenerator.quoted($0) }.joined(separator: ", "))]"
            lines.append("monitors.append( mnModel(filename=\(file("log")), printgen=\(max(parameters.every, 1))\(exclude)) )")
        }
        if trees.isEnabled, let tree = modelScript.treeVariable {
            lines.append("monitors.append( mnFile(filename=\(file("trees")), printgen=\(max(trees.every, 1)), \(tree)) )")
        }
        // the trees on a plate (a tree for each gene), each element in a file of its own
        if trees.isEnabled {
            for vector in modelScript.treeVectors {
                let stem = ModelRevGenerator.quoted(outputDirectory.appendingPathComponent("\(MCMC.outputPrefix)_\(vector.name)_").path)
                lines.append("for (tree_index in \(vector.first):\(vector.last)) {")
                lines.append("    monitors.append( mnFile(filename=\(stem) + tree_index + \".\(MCMC.elementTreesExtension)\", printgen=\(max(trees.every, 1)), \(vector.name)[tree_index]) )")
                lines.append("}")
            }
        }
        if screen.isEnabled {
            lines.append("monitors.append( mnScreen(printgen=\(max(screen.every, 1))) )")
        }
        // for a History Set tool: a history of each alignment that has them, with the alignment and the tree of the sample
        var historyRecords: [HistoryRecord] = []
        var historyTrees: [(name: String, stem: String)] = []
        if samplesChain, let every = historiesEvery {
            func path(_ stem: String) -> String { return outputDirectory.appendingPathComponent(stem).path }
            // (a variable on more than one plate is not one alignment for each pass of one loop: it is left out)
            for (number, variable) in modelScript.historyVariables.enumerated() where variable.plates <= 1 {
                // the trees of the samples, once for each tree (a tree that is an element of a vector is not written)
                var tree = ""
                if variable.tree.range(of: #"^[A-Za-z_][A-Za-z0-9_.]*$"#, options: .regularExpression) != nil {
                    tree = variable.tree
                    if !historyTrees.contains(where: { $0.name == tree }) {
                        let stem = "\(MCMC.historyPrefix)_tree_\(historyTrees.count + 1)"
                        historyTrees.append((tree, stem))
                        lines.append("monitors.append( mnFile(filename=\(ModelRevGenerator.quoted(path(stem) + "." + MCMC.historyTreesExtension)), printgen=\(every), \(tree)) )")
                    }
                }
                let stem = "\(MCMC.historyPrefix)_\(number + 1)"
                // (a sampled alignment has insertions and deletions too; of a fixed one, the substitutions at every site)
                let map = variable.fixed ? "mnCTMCStochasticMap(ctmc=" : "mnTKF91StochasticMap(x="
                let monitors = [(map, MCMC.historyMapExtension), ("mnAlignment(x=", MCMC.historyAlignmentExtension)]
                if let range = modelScript.elementRanges[variable.name], variable.plates == 1 {
                    lines.append("for (\(MCMC.monitorIndex) in \(range.first):\(range.last)) {")
                    for (monitor, ext) in monitors {
                        lines.append("    monitors.append( \(monitor)\(variable.name)[\(MCMC.monitorIndex)], filename=\(ModelRevGenerator.quoted(path(stem) + "_")) + \(MCMC.monitorIndex) + \".\(ext)\", printgen=\(every)) )")
                    }
                    lines.append("}")
                    let count = range.last - range.first + 1
                    for element in stride(from: range.first, through: range.last, by: 1) {
                        let label = variable.labels.count == count ? variable.labels[element - range.first] : ""
                        historyRecords.append(HistoryRecord(name: "\(variable.name)[\(element)]", label: label, tree: tree, stem: "\(stem)_\(element)", states: variable.states))
                    }
                } else if variable.plates == 0 {
                    for (monitor, ext) in monitors {
                        lines.append("monitors.append( \(monitor)\(variable.name), filename=\(ModelRevGenerator.quoted(path(stem) + "." + ext)), printgen=\(every)) )")
                    }
                    historyRecords.append(HistoryRecord(name: variable.name, label: variable.labels.count == 1 ? variable.labels[0] : "", tree: tree, stem: stem, states: variable.states))
                }
            }
        }
        // for an Alignment Set tool: the alignment of each variable whose alignment is sampled
        var alignmentRecords: [HistoryRecord] = []
        if samplesChain, let every = alignmentsEvery {
            func path(_ stem: String) -> String { return outputDirectory.appendingPathComponent(stem).path }
            let ext = MCMC.alignmentSetExtension
            // (an alignment that is fixed is the same in every sample: it is not recorded)
            for (number, variable) in modelScript.historyVariables.filter({ !$0.fixed }).enumerated() where variable.plates <= 1 {
                let stem = "\(MCMC.alignmentSetPrefix)_\(number + 1)"
                if let range = modelScript.elementRanges[variable.name], variable.plates == 1 {
                    lines.append("for (\(MCMC.monitorIndex) in \(range.first):\(range.last)) {")
                    lines.append("    monitors.append( mnAlignment(x=\(variable.name)[\(MCMC.monitorIndex)], filename=\(ModelRevGenerator.quoted(path(stem) + "_")) + \(MCMC.monitorIndex) + \".\(ext)\", printgen=\(every)) )")
                    lines.append("}")
                    let count = range.last - range.first + 1
                    for element in stride(from: range.first, through: range.last, by: 1) {
                        let label = variable.labels.count == count ? variable.labels[element - range.first] : ""
                        alignmentRecords.append(HistoryRecord(name: "\(variable.name)[\(element)]", label: label, tree: "", stem: "\(stem)_\(element)"))
                    }
                } else if variable.plates == 0 {
                    lines.append("monitors.append( mnAlignment(x=\(variable.name), filename=\(ModelRevGenerator.quoted(path(stem) + "." + ext)), printgen=\(every)) )")
                    alignmentRecords.append(HistoryRecord(name: variable.name, label: variable.labels.count == 1 ? variable.labels[0] : "", tree: "", stem: stem))
                }
            }
        }
        // every random variable of each sample, for simulating data from the posterior afterward
        let simulates = simulatesFromPosterior && !(marginal.isEnabled && marginal.insteadOfChain)
        let variablesFile = outputDirectory.appendingPathComponent(MCMC.stochasticVariablesFileName)
        if simulates {
            let every = customMonitors.first { $0.isEnabled && $0.revName == "mnStochasticVariable" }?.every ?? parameters.every
            lines.append("monitors.append( mnStochasticVariable(filename=\(ModelRevGenerator.quoted(variablesFile.path)), printgen=\(max(every, 1))) )")
        }
        for (index, custom) in customMonitors.enumerated() where custom.isEnabled && custom.missingArguments.isEmpty {
            var arguments: [String] = []
            // A variable on a plate, given where the monitor takes one variable (the alignment of a word,
            // for mnAlignment): the monitor is made for each element of the variable, with a file for each.
            var elements: (first: Int, last: Int)?
            for parameter in custom.editableParameters {
                guard let value = custom.arguments[parameter.name], !value.isEmpty else { continue }
                // (further variables to record, which RevBayes takes without a name; one that is
                // worked out from the model, "name := expression", is made a variable first)
                if parameter.isEllipsis {
                    var names: [String] = []
                    for part in MCMC.partsAtTopLevel(of: value) {
                        if let made = part.range(of: " := ") {
                            // (it has to be there when the model is taken up, to be part of it)
                            let at = lines.firstIndex { $0.hasPrefix("mymodel = model(") } ?? lines.count
                            if !lines.contains(part) { lines.insert(part, at: at) }
                            names.append(String(part[..<made.lowerBound]))
                        } else {
                            names.append(part)
                        }
                    }
                    arguments.append(names.joined(separator: ", "))
                } else if parameter.type != "String", MCMC.takesOneVariable(parameter), let range = modelScript.elementRanges[value],
                          elements == nil || (elements!.first == range.first && elements!.last == range.last) {
                    elements = (range.first, range.last)
                    arguments.append("\(parameter.name)=\(value)[\(MCMC.monitorIndex)]")
                } else {
                    arguments.append("\(parameter.name)=\(parameter.type == "String" ? ModelRevGenerator.quoted(value) : value)")
                }
            }
            arguments.append("printgen=\(max(custom.every, 1))")
            if let elements = elements {
                let stem = outputDirectory.appendingPathComponent(MCMC.elementMonitorStem(custom.revName, index + 1)).path
                arguments.insert("filename=\(ModelRevGenerator.quoted(stem)) + \(MCMC.monitorIndex) + \".txt\"", at: arguments.count - 1)
                lines.append("for (\(MCMC.monitorIndex) in \(elements.first):\(elements.last)) {")
                lines.append("    monitors.append( \(custom.revName)(\(arguments.joined(separator: ", "))) )")
                lines.append("}")
                continue
            }
            let name = "\(MCMC.outputPrefix)_\(custom.revName)_\(index + 1).txt"   // not .log: those are read as parameter samples
            arguments.insert("filename=\(ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(name).path))", at: arguments.count - 1)
            lines.append("monitors.append( \(custom.revName)(\(arguments.joined(separator: ", "))) )")
        }
        lines.append("")
        lines.append("# The analysis")
        lines.append("mymcmc = \(analysisCall)")
        // the state of the chain, written as it runs
        let checkpointFile = outputDirectory.appendingPathComponent(MCMC.checkpointFileName)
        let checkpointArguments = checkpointEvery > 0
            ? ", checkpointFile=\(ModelRevGenerator.quoted(checkpointFile.path)), checkpointInterval=\(checkpointEvery)" : ""
        // When the chain may stop before its last generation. The rules about convergence read the file of
        // the sampled parameters (RevBayes finds the file of each run from its name).
        var ruleCount = 0
        var convergenceCheck: (every: Int, sampleEvery: Int, log: URL)?
        if hasConvergenceRules {
            let frequency = effectiveCheckEvery
            if stopAtESS > 0 {
                ruleCount += 1
                lines.append("stop_rules[\(ruleCount)] = srMinESS(\(ModelRevGenerator.number(stopAtESS)), filename=\(file("log")), frequency=\(frequency))")
            }
            if stopAtPSRF > 0 {
                ruleCount += 1
                lines.append("stop_rules[\(ruleCount)] = srGelmanRubin(\(ModelRevGenerator.number(stopAtPSRF)), filename=\(file("log")), frequency=\(frequency))")
            }
            let name = max(runs, 1) > 1 ? "\(MCMC.outputPrefix)_run_1.log" : "\(MCMC.outputPrefix).log"
            convergenceCheck = (frequency, max(monitor(.parameters).every, 1), outputDirectory.appendingPathComponent(name))
        }
        if stopAfterMinutes > 0 {
            // (in the GUI the tool keeps the time itself, between the pieces it runs the chain in)
            ruleCount += 1
            lines.append("stop_rules[\(ruleCount)] = srMaxTime(\(ModelRevGenerator.number(stopAfterMinutes)), unit=\"minutes\")")
        }
        // the GUI reports progress itself, segment by segment; RevBayes' screen
        // monitor would print its heading again for every segment
        let setupText = lines.filter { !$0.contains("mnScreen(") && !$0.contains("= srMaxTime(") }.joined(separator: "\n") + "\n"
        let tuningInterval = effectiveTuningInterval
        let samplesChain = !(marginal.isEnabled && marginal.insteadOfChain)
        if samplesChain {
            if burnin > 0 {
                lines.append("mymcmc.burnin(generations=\(burnin), tuningInterval=\(tuningInterval))")
            }
            lines.append("mymcmc.run(generations=\(length)\(ruleCount > 0 ? ", rules=stop_rules" : "")\(checkpointArguments))")
        }

        // Data simulated from the posterior: the samples of every random
        // variable are read back, and the observed ones drawn anew for each.
        var simulationCommands: [String] = []
        var statisticsLines: [String] = []
        if simulates {
            // (RevBayes writes a file for each run; the first is used)
            let read = max(runs, 1) > 1 ? variablesFile.deletingPathExtension().path + "_run_1.var" : variablesFile.path
            let place = outputDirectory.appendingPathComponent(MCMC.simulationFolderName).path
            simulationCommands.append("pps_trace = readStochasticVariableTrace(\(ModelRevGenerator.quoted(read)))")
            simulationCommands.append("pps = posteriorPredictiveSimulation(mymodel, directory=\(ModelRevGenerator.quoted(place)), pps_trace)")
            simulationCommands.append("pps.run(thinning=\(max(simulationThinning, 1)))")
            lines.append("")
            lines.append("# Data simulated from the posterior")
            lines.append(contentsOf: simulationCommands)
            // Statistics of the simulated data sets and of the observed data,
            // for an alignment of nucleotides: the first that is observed.
            for line in modelScript.lines {
                guard let match = line.range(of: #"^[A-Za-z_][A-Za-z0-9_.]*\.clamp\([A-Za-z_][A-Za-z0-9_.]*\)$"#, options: .regularExpression) else { continue }
                let parts = line[match].dropLast().components(separatedBy: ".clamp(")
                guard parts.count == 2, let file = modelScript.dataFiles.first(where: { $0.url.deletingPathExtension().lastPathComponent == parts[1] }),
                      file.matrix.dataType == .DNA || file.matrix.dataType == .RNA else { continue }
                statisticsLines = MCMC.statisticsScript(variable: parts[0], observed: parts[1], simulations: place, folder: outputDirectory.path)
                lines.append("")
                lines.append("# Statistics of the simulated and the observed data")
                lines.append(contentsOf: statisticsLines)
                break
            }
        }
        // The marginal likelihood: a power posterior analysis, and what
        // stepping-stone and path sampling make of it. (It records only the
        // likelihoods of its stones: the monitors are those of the chain.)
        var marginalCommands: [String] = []
        if marginal.isEnabled {
            let powers = ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(MCMC.powerPosteriorFileName).path)
            func result(_ name: String) -> String { return ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(name).path) }
            marginalCommands.append("pow_p = powerPosterior(mymodel, moves, VectorMonitors(), \(powers), cats=\(max(marginal.stones, 1)), alpha=\(marginal.alpha), sampleFreq=\(max(marginal.sampleEvery, 1)))")
            if marginal.burnin > 0 {
                marginalCommands.append("pow_p.burnin(generations=\(marginal.burnin), tuningInterval=\(max(marginal.burnin / 10, 1)))")
            }
            marginalCommands.append("pow_p.run(generations=\(max(marginal.generations, 1)))")
            marginalCommands.append("ss = steppingStoneSampler(file=\(powers), powerColumnName=\"power\", likelihoodColumnName=\"likelihood\")")
            marginalCommands.append("ps = pathSampler(file=\(powers), powerColumnName=\"power\", likelihoodColumnName=\"likelihood\")")
            marginalCommands.append("write(ss.marginal(), filename=\(result(MCMC.steppingStoneFileName)))")
            marginalCommands.append("write(ps.marginal(), filename=\(result(MCMC.pathSamplingFileName)))")
            lines.append("")
            lines.append("# The marginal likelihood")
            lines.append(contentsOf: marginalCommands)
        }

        // the trees the model reads are written where the script looks for them
        try modelScript.writeTreeFiles()

        return Script(text: lines.joined(separator: "\n") + "\n",
                      setupText: setupText,
                      tuningInterval: tuningInterval,
                      marginalCommands: marginalCommands,
                      convergenceCheck: samplesChain ? convergenceCheck : nil,
                      checkpointArguments: samplesChain ? checkpointArguments : "",
                      checkpointFile: samplesChain && checkpointEvery > 0 ? checkpointFile : nil,
                      simulationCommands: simulationCommands,
                      statisticsText: statisticsLines.isEmpty ? "" : statisticsLines.joined(separator: "\n") + "\n",
                      dataFiles: modelScript.dataFiles,
                      variablesWithoutMoves: modelScript.variablesWithoutMoves,
                      startingTreeNotes: modelScript.startingTreeNotes,
                      hasTree: modelScript.treeVariable != nil,
                      histories: historyRecords,
                      historyTrees: historyTrees,
                      alignments: alignmentRecords)
    }

    // MARK: - Results that are out of date

    /// What the last run was given, as a hash (see `fingerprint(of:in:)`): nil if the tool has
    /// not run, its results were cleared, or it ran before this was recorded.
    private(set) var ranOn: String?

    /// A hash of what a run is given: its script, and the files written for it to read (the
    /// alignments, the trees, the tables). The folder the files are in differs from run to run
    /// and is left out of the script, and so is the seed. Two runs with the same hash are runs
    /// of the same analysis; moving a tool or renaming it does not change the hash.
    static func fingerprint(of script: Script, in directory: URL) -> String {
        var hash = SHA256()
        var text = script.text
        for path in Set([directory.path, directory.resolvingSymlinksInPath().path, directory.standardizedFileURL.path]).sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: path, with: "@")
        }
        text = text.components(separatedBy: "\n").filter { !$0.hasPrefix("seed(") }.joined(separator: "\n")
        hash.update(data: Data(text.utf8))
        let made = ["analysis.Rev", "setup.Rev"]
        let root = directory.resolvingSymlinksInPath().path
        var files: [(name: String, url: URL)] = []
        if let all = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in all where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let name = String(url.resolvingSymlinksInPath().path.dropFirst(root.count))
                if !made.contains(url.lastPathComponent) { files.append((name, url)) }
            }
        }
        for file in files.sorted(by: { $0.name < $1.name }) {
            hash.update(data: Data("\n\(file.name)\n".utf8))
            if let bytes = try? Data(contentsOf: file.url) { hash.update(data: bytes) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The hash of what a run would be given now. Nil if a run cannot be made ready (the model is not complete, say).
    func givenNow() -> String? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-given-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
              let script = try? self.script(outputDirectory: directory) else { return nil }
        for (matrix, url) in script.dataFiles {
            guard (try? matrix.writeDataFile(dataFileURL: url)) != nil else { return nil }
        }
        return MCMC.fingerprint(of: script, in: directory)
    }

    /// How many times a document has said that it changed: what is known of the results being out of date is as of one of these.
    private(set) static var changes = 0
    private static let watchesChanges: Void = {
        for name in [Notification.Name.didUpdateDocument, .didAddNewArrow] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in MCMC.changes += 1 }
        }
    }()
    private var outOfDate: (changes: Int, isOutOfDate: Bool)?

    /// Whether the results of the last run are of an analysis that has since changed: the run
    /// was given something else than a run would be given now (other data, another model, other
    /// settings of the chain). False for a tool that has not run, or ran before what a run was
    /// given was recorded. While an analysis runs, this is as it was when the run started.
    var resultsAreOutOfDate: Bool {
        _ = MCMC.watchesChanges
        guard let ranOn = ranOn else { return false }
        if let known = outOfDate, known.changes == MCMC.changes || isRunning || AnalysisRunner.runningAnalysis != nil { return known.isOutOfDate }
        if isRunning || AnalysisRunner.runningAnalysis != nil { return false }
        let isOutOfDate = givenNow() != ranOn
        outOfDate = (MCMC.changes, isOutOfDate)
        return isOutOfDate
    }

    static let outOfDateNote = "Out of date: these are results of a run of the analysis as it was. The data, the model or the settings of the chain have changed since. Run the analysis again to replace them."

    // MARK: - Running

    /// Writes the script and its data to a new directory. Returns the script file.
    /// (`reusing`: the folder of the run that is taken up again from its checkpoint, whose files are kept.)
    func prepareRun(reusing kept: URL? = nil) throws -> (scriptFile: URL, script: Script) {

        let directory = kept ?? FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-mcmc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = try self.script(outputDirectory: directory)
        for (matrix, url) in script.dataFiles {
            try matrix.writeDataFile(dataFileURL: url)
        }
        let scriptFile = directory.appendingPathComponent("analysis.Rev")
        try script.text.write(to: scriptFile, atomically: true, encoding: .utf8)
        outputDirectory = directory
        return (scriptFile, script)
    }

    /// Run the script in the core. Blocks until the analysis is done; returns
    /// whether it succeeded and what RevBayes printed.
    func runInCore(scriptFile: URL) -> (succeeded: Bool, output: String) {
        _ = revbayesBridge.takeOutput()
        let result = revbayesBridge.sourceFile(scriptFile.path)
        return (result == 0, revbayesBridge.takeOutput() ?? "")
    }

    enum RunOutcome: Equatable {
        case finished
        /// Stopped by the user; the samples taken so far are kept.
        case stopped
        case failed(String)
    }

    /// The most generations run in one segment. The length is otherwise chosen
    /// so that a segment takes about a third of a second.
    var longestSegment: Int = 100_000

    private let cancelLock = NSLock()
    private var cancelRequested = false

    /// Ask a running analysis to stop. It stops at the end of the segment of
    /// the chain it is on, which is a fraction of a second of work.
    func cancel() {
        cancelLock.lock()
        cancelRequested = true
        cancelLock.unlock()
    }

    private var isCancelled: Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelRequested
    }

    /// The samples of earlier passes, when the tool is run repeatedly in a
    /// loop, and what was last handed on. They are held only while the
    /// analysis is running, so that each pass can add to the ones before.
    private var earlierTrees: [Tree] = []
    private var earlierTraces: [ParameterTrace] = []
    private var deliveredTrees: [Tree] = []
    private var deliveredTraces: [ParameterTrace] = []
    private var earlierRunLengths: [Int] = []
    /// The samples of the pass of a loop that was last run, by themselves.
    private var passTrees: [Tree] = []
    private var passRunLengths: [Int] = []
    private var passTraces: [ParameterTrace] = []

    /// Whether a tool that collects the samples is in the loop this tool is in. Such a tool
    /// holds the samples of the pass that is being run, and not those of the passes before
    /// as well: each pass is an analysis by itself (of data that were simulated for it, say),
    /// and what is made of its samples is made in the pass. A tool outside the loop gathers
    /// the samples of every pass.
    func isInLoopWithThisTool(_ collector: ToolObject) -> Bool {
        guard let loop = AnalysisCheck.outermostLoop(of: self, in: analysis) else { return false }
        return AnalysisCheck.outermostLoop(of: collector, in: analysis) === loop
    }
    private var deliveredRunLengths: [Int] = []
    /// The trees of the elements of the trees on a plate, as the last run left them (they are
    /// not gathered over the passes of a loop).
    private var deliveredTreeTraces: [TreeTrace] = []

    /// Keep the samples taken so far, so that the next run adds to them: for
    /// the second and later passes of a loop.
    func keepResultsForNextRun() {
        earlierTrees = deliveredTrees
        earlierTraces = deliveredTraces
        earlierRunLengths = deliveredRunLengths
    }

    /// Let go of the samples held while the analysis was running: the tools
    /// that collect them have them.
    func releaseResults() {
        earlierTrees = []
        earlierTraces = []
        deliveredTrees = []
        deliveredTraces = []
        earlierRunLengths = []
        deliveredRunLengths = []
        deliveredTreeTraces = []
        passTrees = []
        passRunLengths = []
        passTraces = []
    }

    /// Forget the samples of an earlier run, on the tools that collect them.
    func clearResults() {
        releaseResults()
        ranOn = nil
        outOfDate = nil
        sampledTreeCount = 0
        sampledParameterCount = 0
        progress = 0.0
        for connection in analysis.arrows where connection.from === self {
            if let treeSet = connection.to as? TreeSet {
                treeSet.removeTreeSource(hash: self.description.hashValue)
                treeSet.traces = []
            } else if let numbers = connection.to as? NumberSet {
                numbers.traces = []
            } else if let histories = connection.to as? HistorySet {
                histories.clear()
            } else if let alignments = connection.to as? AlignmentSet {
                alignments.clear()
            }
        }
    }

    /// One command to the core. Returns whether it succeeded.
    private func send(_ command: String) -> Bool {
        return revbayesBridge.sendParser(command) == 0
    }

    /// Run the analysis in the background. `completion` is called on the main thread.
    ///
    /// The chain is run as a series of short segments. RevBayes continues the
    /// chain from where it is each time ("Appending to previous MCMC
    /// simulation"), so it is one chain with every generation sampled once.
    /// It is not draw for draw the chain a single call would give, because
    /// RevBayes rebuilds its random schedule of moves on each call. Between
    /// segments the progress and the samples so far are passed on, and a
    /// request to stop is honored.
    ///
    /// `resuming`: the last run is taken up again from where its state was last written (see
    /// `canResume`). Its files are kept and added to; the burn-in is not run again.
    func run(resuming: Bool = false, completion: ((RunOutcome) -> Void)? = nil) {

        guard !isRunning else {
            completion?(.failed(MCMCError.alreadyRunning.localizedDescription))
            return
        }
        resumesNextRun = false
        let resumeFrom = resuming ? checkpointGeneration : nil
        if resuming, resumeFrom == nil || !canResume {
            log = "There is no run to take up again: no state of a chain was written, or the chain has run its length.\n"
            completion?(.failed("There is no run to take up again."))
            return
        }

        let setupFile: URL
        let script: Script
        do {
            // the trees of an earlier analysis that the model is given, as that analysis left them
            model?.refreshSummaryTreesGiven()
            let prepared = try prepareRun(reusing: resumeFrom != nil ? outputDirectory : nil)
            script = prepared.script
            setupFile = prepared.scriptFile.deletingLastPathComponent().appendingPathComponent("setup.Rev")
            try script.setupText.write(to: setupFile, atomically: true, encoding: .utf8)
            log = script.text + "\n"
            if !script.variablesWithoutMoves.isEmpty {
                log += "Warning: no move is used for \(script.variablesWithoutMoves.joined(separator: ", ")), so it will keep its starting value.\n\n"
            }
            for note in script.startingTreeNotes { log += "Note: \(note)\n\n" }
            // (what this run is given: its results are out of date once the analysis would give a run something else)
            if resumeFrom == nil { ranOn = MCMC.fingerprint(of: script, in: prepared.scriptFile.deletingLastPathComponent()) }
            outOfDate = nil
        } catch {
            log = "The analysis could not be started.\n\n\(error.localizedDescription)\n"
            completion?(.failed(error.localizedDescription))
            return
        }

        cancelLock.lock()
        cancelRequested = false
        cancelLock.unlock()
        isRunning = true
        progress = 0.0
        // (the bar says that the chain is running, and how far it is: no spinner as well)
        isBurningIn = resumeFrom == nil && burnin > 0
        delegate?.showProgress(0.0, burnin: isBurningIn)
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            // (the log is changed only when RevBayes has written something: a window that shows
            // the log shows it again each time it changes)
            if let output = self.revbayesBridge.takeOutput(), !output.isEmpty { self.log += output }
        }

        // (a run that is taken up again has its burn-in behind it)
        let burnin = resumeFrom != nil ? 0 : max(self.burnin, 0)
        let generations = max(self.generations, 1)
        let total = Double(burnin + generations)

        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.revbayesBridge.takeOutput()
            var outcome: RunOutcome = .finished
            var setupOutput = ""
            if self.revbayesBridge.sourceFile(setupFile.path) != 0 {
                setupOutput = self.revbayesBridge.takeOutput() ?? ""
                outcome = .failed("RevBayes could not set up the analysis.\n\n" + MCMC.errorReport(in: setupOutput))
            }

            // taken up again: the chain is put where its state was last written, and its files are added to
            if outcome == .finished, let from = resumeFrom {
                let state = self.outputDirectory?.appendingPathComponent(MCMC.checkpointFileName).path ?? ""
                if !self.send("mymcmc.initializeFromCheckpoint(\(ModelRevGenerator.quoted(state)))") {
                    let output = self.revbayesBridge.takeOutput() ?? ""
                    setupOutput += output
                    outcome = .failed("RevBayes could not take the run up again from its checkpoint.\n\n" + MCMC.errorReport(in: output))
                } else {
                    DispatchQueue.main.async { self.log += "\nTaken up again from the state written at generation \(from) of \(generations).\n" }
                }
            }
            // what is sampled is read as it is written, for the tools that show it while the chain runs
            let reader = SampleReader(directory: self.outputDirectory, prefix: MCMC.outputPrefix)
            self.setCurrentReader(reader)
            // (and the histories, for a Stochastic Mapping Tool)
            self.setHistoryReader(script.histories.isEmpty ? nil : self.outputDirectory.map { HistoryReader(directory: $0, records: script.histories, trees: script.historyTrees) },
                                  alignments: script.alignments.isEmpty ? nil : self.outputDirectory.map { AlignmentReader(directory: $0, records: script.alignments) })
            // the length of a segment is adjusted to take about a third of a second
            var segment = 20
            var lastResults = Date.distantPast
            let reportEvery = self.monitor(.screen).isEnabled ? max(self.monitor(.screen).every, 1) : 0
            var stoppedEarly: (generation: Int, reason: String)?
            func runSegments(of length: Int, done alreadyDone: Int, from base: Int = 0, multipleOf unit: Int, andOneMore: Bool = false, phase: String,
                             check: (every: Int, sampleEvery: Int, log: URL)? = nil, minutes: Double = 0, command: (Int, Int) -> String) {
                var done = 0
                var reported = 0
                let began = Date()
                while done < length, outcome == .finished {
                    if self.isCancelled {
                        outcome = .stopped
                        break
                    }
                    // (the time allowed is kept here, between the pieces)
                    if minutes > 0, done > 0, Date().timeIntervalSince(began) >= minutes * 60 {
                        stoppedEarly = (base + done, "the time allowed, \(ModelRevGenerator.number(minutes)) \(minutes == 1 ? "minute" : "minutes"), was up")
                        break
                    }
                    var n = min(max(segment / unit, 1) * unit + (andOneMore ? 1 : 0), length - done)
                    if n <= 0 { n = length - done }
                    // A piece in which RevBayes looks whether the chain can stop (at generation m) goes on to the
                    // next sample of the parameters at least: if the chain stops at m, its last sample is that of
                    // m, short of where the piece would have ended, and that is how it is known to have stopped.
                    var looked = false
                    // (`base`: the generation the chain was at when this run of pieces began, if it was taken up again)
                    if let check = check {
                        let end = base + done + n
                        let m = (end / check.every) * check.every
                        if m > base + done {
                            looked = true
                            if end < m + check.sampleEvery { n = min(m + check.sampleEvery, base + length) - (base + done) }
                        }
                    }
                    let started = Date()
                    // RevBayes describes the run once, with the first segment
                    if !self.send(command(n, done == 0 ? 1 : 0)) {
                        let output = self.revbayesBridge.takeOutput() ?? ""
                        setupOutput += output
                        outcome = .failed("RevBayes reported an error while the chain was running.\n\n" + MCMC.errorReport(in: output))
                        break
                    }
                    if looked, let check = check, let last = MCMC.lastIteration(inLog: check.log),
                       last < ((base + done + n) / check.sampleEvery) * check.sampleEvery {
                        // RevBayes stopped the chain: its rules were met
                        done = max(last - base, 0)
                        stoppedEarly = (last, "it had converged by the rules given")
                    } else {
                        done += n
                    }
                    let elapsed = max(Date().timeIntervalSince(started), 0.001)
                    segment = min(max(Int(Double(n) * 0.33 / elapsed), 1), max(self.longestSegment, 1))

                    // The bar of the tool is filled once for the burn-in (in another color) and once
                    // for the generations that are sampled: a long burn-in is then seen to go on, and
                    // is not a sliver of a bar that is mostly the sampling.
                    let isBurnin = phase == "Burn-in"
                    let fraction = isBurnin ? Double(done) / Double(max(length, 1))
                                            : Double(alreadyDone - burnin + done) / Double(max(generations, 1))
                    let sampling = alreadyDone > 0 || burnin == 0
                    // What has been sampled so far is read by the reader, on its own queue: this thread runs the chain.
                    if sampling, Date().timeIntervalSince(lastResults) > 1.0, done < length {
                        lastResults = Date()
                        self.peekAtSamples(with: reader)
                    }
                    var report: String?
                    if reportEvery > 0, done / reportEvery > reported || done == length {
                        reported = done / reportEvery
                        report = "   \(phase): generation \(base + done) of \(base + length)\n"
                    }
                    DispatchQueue.main.async {
                        self.progress = fraction
                        self.isBurningIn = isBurnin
                        self.delegate?.showProgress(fraction, burnin: isBurnin)
                        if let report = report {
                            self.log += (self.revbayesBridge.takeOutput() ?? "") + report
                        }
                        self.noteWhetherSamplesAreWatched()
                    }
                    if stoppedEarly != nil { break }
                }
            }

            let samplesChain = script.marginalCommands.isEmpty || !self.marginal.insteadOfChain
            if samplesChain, outcome == .finished, burnin > 0 {
                // Whole tuning intervals, and one generation more. RevBayes
                // does not tune the moves at the last generation of a burn-in,
                // and counts what the moves did from the start of each one: a
                // piece of exactly one interval would never be tuned at all.
                // With a generation to spare, every interval of a piece ends
                // in a tuning, with a whole interval behind it to go by.
                runSegments(of: burnin, done: 0, multipleOf: script.tuningInterval, andOneMore: true, phase: "Burn-in") {
                    "mymcmc.burnin(generations=\($0), tuningInterval=\(script.tuningInterval), verbose=\($1))"
                }
            }
            if samplesChain, outcome == .finished {
                let rules = script.convergenceCheck != nil ? ", rules=stop_rules" : ""
                let from = resumeFrom ?? 0
                runSegments(of: generations - from, done: burnin + from, from: from, multipleOf: 1, phase: "Sampling", check: script.convergenceCheck, minutes: self.stopAfterMinutes) {
                    "mymcmc.run(generations=\($0)\(rules)\(script.checkpointArguments), verbose=\($1))"
                }
            }
            // Data simulated from the posterior, from the samples of the chain.
            var simulated: Int?
            var tests: [PredictiveTest] = []
            if outcome == .finished, !script.simulationCommands.isEmpty {
                DispatchQueue.main.async { self.log += "\nSimulating data from the posterior, from every \(self.simulationThinning). sample of the chain.\n" }
                for command in script.simulationCommands where outcome == .finished {
                    if !self.send(command) {
                        let output = self.revbayesBridge.takeOutput() ?? ""
                        setupOutput += output
                        outcome = .failed("RevBayes reported an error while data were simulated from the posterior.\n\n" + MCMC.errorReport(in: output))
                    }
                }
                simulated = self.simulatedDataSets().count
                // the statistics of the simulated and the observed data, and the tests made of them
                if outcome == .finished, !script.statisticsText.isEmpty, let directory = self.outputDirectory {
                    let file = directory.appendingPathComponent("statistics.Rev")
                    try? script.statisticsText.write(to: file, atomically: true, encoding: .utf8)
                    if self.revbayesBridge.sourceFile(file.path) != 0 {
                        let output = self.revbayesBridge.takeOutput() ?? ""
                        setupOutput += output
                        outcome = .failed("RevBayes reported an error while the statistics of the simulated data were worked out.\n\n" + MCMC.errorReport(in: output))
                    } else {
                        tests = self.readPredictiveTests()
                    }
                }
            }
            // The marginal likelihood. RevBayes runs all the stones in one
            // command, which cannot be stopped part of the way; what it
            // prints of its progress goes into the log.
            var estimate: (steppingStone: Double, pathSampling: Double)?
            // What the chain sampled is passed on, and its files are copied, before the stones are
            // begun: they take long and cannot be stopped, and the samples do not wait on them.
            var passedOnBeforeStones = false
            var folderBeforeStones: URL?       // (set and read on the main thread)
            if outcome == .finished, samplesChain, !script.marginalCommands.isEmpty {
                self.setCurrentReader(nil)
                self.setHistoryReader(nil)
                let treeRuns = self.readSampledTreesByRun()
                let traces = self.readSampledParameters()
                let elementTraces = self.readSampledTreeTraces()
                let histories = self.readSampledHistories(script.histories, trees: script.historyTrees)
                let alignments = self.readSampledAlignments(script.alignments)
                passedOnBeforeStones = true
                DispatchQueue.main.async {
                    self.log += "\nThe chain is done: \(treeRuns.reduce(0) { $0 + $1.count }) trees and \(traces.count) parameters were sampled. They are passed on now, before the marginal likelihood is estimated.\n"
                    folderBeforeStones = self.copyRunFilesToOutputFolder()
                    if let saved = folderBeforeStones { self.log += "The files of the chain are in \(saved.path)\n" }
                    self.deliver(treeRuns: treeRuns, traces: traces, elementTraces: elementTraces)
                    self.sendHistoriesToConnectedTools(histories.histories, trees: histories.trees)
                    self.sendAlignmentsToConnectedTools(alignments)
                    NotificationCenter.default.post(name: .didUpdateDocument, object: self)
                }
            }
            if outcome == .finished, !script.marginalCommands.isEmpty {
                DispatchQueue.main.async {
                    self.log += "\nEstimating the marginal likelihood: \(self.marginal.stones) stones of \(self.marginal.generations) generations. This part cannot be stopped.\n"
                }
                // How far it has got is not printed where it can be read. It is taken from what
                // RevBayes writes: a file for each stone, and (asked for here, with two more
                // arguments to the burn-in) a note of the generation the burn-in has reached.
                let folder = self.outputDirectory
                let stones = max(self.marginal.stones, 1), stoneGenerations = max(self.marginal.generations, 1)
                let marginalBurnin = max(self.marginal.burnin, 1)
                let burninFolder = folder?.appendingPathComponent(MCMC.marginalBurninFolderName)
                if let folder = folder {
                    // (the files of stones of an earlier analysis in this folder would be counted)
                    let stem = (MCMC.powerPosteriorFileName as NSString).deletingPathExtension + "_stone_"
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(stem) {
                        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                    }
                }
                if let burninFolder = burninFolder {
                    try? FileManager.default.removeItem(at: burninFolder)
                    try? FileManager.default.createDirectory(at: burninFolder, withIntermediateDirectories: true)
                }
                let phaseLock = NSLock()
                var phase = 0       // 1: the burn-in, 2: the stones
                var stonesReported = 0
                let watcher = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                watcher.schedule(deadline: .now() + 0.5, repeating: 0.5)
                watcher.setEventHandler { [weak self] in
                    phaseLock.lock()
                    let now = phase
                    phaseLock.unlock()
                    var fraction = 0.0, note = "", lines = ""
                    if now == 1, let burninFolder = burninFolder {
                        let generation = MCMC.marginalBurninGeneration(in: burninFolder) ?? 0
                        fraction = min(Double(generation) / Double(marginalBurnin), 1)
                        note = String(format: "Marginal likelihood, burn-in: %.0f%% done", fraction * 100)
                    } else if now == 2, let folder = folder {
                        let progress = MCMC.marginalProgress(in: folder, stones: stones, generations: stoneGenerations) ?? (0, 0.0)
                        fraction = progress.fraction
                        note = MCMC.marginalNote(completed: progress.completed, stones: stones)
                        while stonesReported < progress.completed {
                            stonesReported += 1
                            lines += "   Marginal likelihood: stone \(stonesReported) of \(stones) is done\n"
                        }
                    } else {
                        return
                    }
                    DispatchQueue.main.async {
                        guard let self = self, self.isRunning else { return }
                        self.progress = fraction
                        self.isBurningIn = now == 1
                        self.delegate?.showProgress(fraction, burnin: now == 1, note: note)
                        if !lines.isEmpty { self.log += lines }
                    }
                }
                watcher.resume()
                defer { watcher.cancel() }
                for command in script.marginalCommands where outcome == .finished {
                    var command = command
                    phaseLock.lock()
                    if command.hasPrefix("pow_p.burnin("), command.hasSuffix(")"), let burninFolder = burninFolder {
                        phase = 1
                        let file = ModelRevGenerator.quoted(burninFolder.appendingPathComponent("burnin.ckp").path)
                        command = String(command.dropLast()) + ", checkpointFile=\(file), checkpointInterval=\(max(marginalBurnin / 50, 1)))"
                    } else if command.hasPrefix("pow_p.run(") {
                        phase = 2
                    } else {
                        phase = 0
                    }
                    phaseLock.unlock()
                    defer { if command.hasPrefix("pow_p.burnin("), let burninFolder = burninFolder { try? FileManager.default.removeItem(at: burninFolder) } }
                    if !self.send(command) {
                        let output = self.revbayesBridge.takeOutput() ?? ""
                        setupOutput += output
                        outcome = .failed("RevBayes reported an error while the marginal likelihood was estimated.\n\n" + MCMC.errorReport(in: output))
                    }
                }
                estimate = self.readMarginalLikelihood()
            }

            let output = setupOutput + (self.revbayesBridge.takeOutput() ?? "")
            // (nothing more is taken from the reader: what follows is the whole of what was sampled)
            self.setCurrentReader(nil)
            self.setHistoryReader(nil)
            let treeRuns = self.readSampledTreesByRun()
            let trees = treeRuns.flatMap { $0 }
            let traces = self.readSampledParameters()
            let elementTraces = self.readSampledTreeTraces()
            let histories = self.readSampledHistories(script.histories, trees: script.historyTrees)
            let alignments = self.readSampledAlignments(script.alignments)
            DispatchQueue.main.async {
                self.progressTimer?.invalidate()
                self.progressTimer = nil
                self.log += output
                switch outcome {
                case .finished:
                    self.progress = 1.0
                    self.stoppedEarly = stoppedEarly
                    if self.ignoresData {
                        self.log += "\nThe data were left out: these are samples from the priors alone, not from the posterior.\n"
                    }
                    if let early = stoppedEarly {
                        self.log += "\nThe chain was stopped at generation \(early.generation) of \(generations): \(early.reason).\n"
                    }
                    self.log += "\nThe analysis is complete: \(trees.count) trees and \(traces.count) parameters were sampled.\n"
                    if let simulated = simulated {
                        self.simulatedDataSetCount = simulated
                        self.predictiveTests = tests
                        if !tests.isEmpty {
                            let unusual = tests.filter { $0.twoTailed < 0.05 }
                            self.log += "The observed data were compared with the simulated data in \(tests.count) statistics (the table is in the Model Testing tab, and in \(MCMC.predictiveTestFileName) with the files of the run). "
                                + (unusual.isEmpty ? "In none is the observed value unusual (two-tailed p below 0.05).\n"
                                   : "The observed value is unusual (two-tailed p below 0.05) in \(unusual.count): \(unusual.map { $0.statistic }.joined(separator: ", ")).\n")
                        }
                        self.log += "\(simulated) data sets were simulated from the posterior, in the folder \(MCMC.simulationFolderName) of the files of the run.\n"
                    }
                    if !script.marginalCommands.isEmpty {
                        self.marginalLikelihood = estimate
                        self.log += estimate == nil ? "The marginal likelihood could not be read from what RevBayes wrote.\n"
                            : "The marginal likelihood (log): \(self.marginalLikelihoodText ?? "").\n"
                    }
                case .stopped:
                    self.log += "\nThe analysis was stopped. The \(trees.count) trees sampled so far are kept.\n"
                case .failed:
                    self.log += "\nThe analysis stopped with an error.\n"
                    if passedOnBeforeStones { self.log += "What the chain sampled was passed on before the error, and is kept.\n" }
                }
                self.isRunning = false
                self.delegate?.showProgress(nil)
                // (a folder made before the stones is added to: the files of the chain are in it already)
                let earlier = passedOnBeforeStones ? folderBeforeStones : nil
                if let saved = (passedOnBeforeStones && earlier == nil) ? nil : self.copyRunFilesToOutputFolder(addingTo: earlier) {
                    self.log += "The files of the run are in \(saved.path)\n"
                }
                if case .failed = outcome, !passedOnBeforeStones {
                    // the samples of a failed run are not passed on
                } else {
                    if !passedOnBeforeStones {
                        self.deliver(treeRuns: treeRuns, traces: traces, elementTraces: elementTraces)
                        self.sendHistoriesToConnectedTools(histories.histories, trees: histories.trees)
                        self.sendAlignmentsToConnectedTools(alignments)
                    }
                    if !alignments.isEmpty {
                        let samples = alignments[0].sampleCount
                        self.log += "\(samples) \(samples == 1 ? "alignment was" : "alignments were") sampled for \(alignments.count == 1 ? "the alignment variable" : "each of \(alignments.count) alignment variables").\n"
                    }
                    if !histories.histories.isEmpty {
                        let samples = histories.histories[0].sampleCount
                        self.log += "\(samples) stochastic \(samples == 1 ? "mapping was" : "mappings were") sampled for \(histories.histories.count == 1 ? "the alignment" : "each of \(histories.histories.count) alignments").\n"
                    }
                    NotificationCenter.default.post(name: .didUpdateDocument, object: self)
                }
                completion?(outcome)
            }
        }
    }

    /// What RevBayes said went wrong, taken from what it printed: its error
    /// message and the statement it could not carry out.
    class func errorReport(in output: String) -> String {
        var lines: [String] = []
        var inError = false
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Error") || trimmed.hasPrefix("The statement that failed") {
                inError = true
            } else if trimmed.isEmpty {
                inError = false
            }
            if inError && !trimmed.isEmpty {
                lines.append(trimmed)
            }
        }
        var report = lines.joined(separator: "\n").replacingOccurrences(of: "Error:\t", with: "Error: ")
        // A tree is drawn from the priors when its variable is made, before the observed tree is set.
        // With wide priors RevBayes can fail to draw one; another start usually finds one.
        if report.contains("tree could not be simulated") {
            report += "\nRevBayes draws a tree from the priors before the observed tree is set, and this time it found none. Running the analysis again usually works."
        }
        return report.isEmpty ? "RevBayes gave no reason. The log of the MCMC Tool has what it printed." : report
    }

    // MARK: - Looking at the samples while the chain runs

    /// The reader of the run in progress. What an earlier reader read is not passed on.
    private var currentReader: SampleReader?
    private let readerLock = NSLock()
    /// The queue the files of a run are read on while its chain runs: neither the thread of the
    /// chain nor the main thread waits for it.
    private let readerQueue = DispatchQueue(label: "macgui.mcmc.samples", qos: .utility)
    private var peekInProgress = false
    private var samplesAreWatched = false
    private var hasShownSamplesOfThisRun = false

    /// Whether the samples are passed on while the chain runs, whoever is looking: for tests.
    /// Nil to pass them on only while a window that may show them is open.
    var deliversSamplesWhileRunning: Bool?

    /// The reader of the histories of the run, and when it last looked. The histories are passed on
    /// as the others are: a first time when there is a whole sample, so that the tool can be
    /// opened, and after that while a window that may show them is open (not more often than every
    /// few seconds: the files of a model with many alignments are long).
    private var historyReader: HistoryReader?
    private var alignmentReader: AlignmentReader?
    private var hasShownHistoriesOfThisRun = false
    private var lastHistoryPeek = Date.distantPast
    private var lastHistoryPeekTook: TimeInterval = 0
    static var historyPeekInterval: TimeInterval = 3

    private func setHistoryReader(_ reader: HistoryReader?, alignments: AlignmentReader? = nil) {
        readerLock.lock()
        historyReader = reader
        alignmentReader = alignments
        hasShownHistoriesOfThisRun = false
        lastHistoryPeek = Date.distantPast
        lastHistoryPeekTook = 0
        readerLock.unlock()
    }

    private func setCurrentReader(_ reader: SampleReader?) {
        readerLock.lock()
        currentReader = reader
        peekInProgress = false
        hasShownSamplesOfThisRun = false
        readerLock.unlock()
    }

    /// Whether a window is open that may show what is being sampled: any window but the main
    /// window of a document, the window of an MCMC Tool and the lab notebook. (On the main thread.)
    private func noteWhetherSamplesAreWatched() {
        let watched = deliversSamplesWhileRunning ?? NSApp.windows.contains { window in
            guard window.isVisible, !window.isMiniaturized, let controller = window.windowController else { return false }
            return !(controller is MainWindowController) && !(controller is MCMCWindowController) && !(controller is NotebookWindowController)
        }
        readerLock.lock()
        samplesAreWatched = watched
        readerLock.unlock()
    }

    /// Have the reader take what was written since it last looked, and pass it on. Only what is
    /// new is read. While nobody is looking the lines are only counted, once the tools have been
    /// given a first batch (so that they can be opened). A look that finds the last one still
    /// going is skipped.
    private func peekAtSamples(with reader: SampleReader) {
        readerLock.lock()
        let busy = peekInProgress
        let parse = samplesAreWatched || !hasShownSamplesOfThisRun
        var histories: HistoryReader?
        var sampledAlignments: AlignmentReader?
        if !busy, historyReader != nil || alignmentReader != nil, samplesAreWatched || !hasShownHistoriesOfThisRun,
           Date().timeIntervalSince(lastHistoryPeek) >= (hasShownHistoriesOfThisRun ? max(MCMC.historyPeekInterval, 10 * lastHistoryPeekTook) : 1) {
            // (long files take long to read: they are then looked at less often)
            histories = historyReader
            sampledAlignments = alignmentReader
            lastHistoryPeek = Date()
        }
        if !busy { peekInProgress = true }
        readerLock.unlock()
        guard !busy else { return }
        readerQueue.async { [weak self] in
            let found = reader.poll(parsing: parse)
            let historiesBegan = Date()
            let foundHistories = histories?.poll()
            let foundAlignments = sampledAlignments?.poll()
            let historiesTook = histories == nil && sampledAlignments == nil ? nil : Date().timeIntervalSince(historiesBegan)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.readerLock.lock()
                if let took = historiesTook { self.lastHistoryPeekTook = took }
                let current = self.currentReader === reader
                self.peekInProgress = false
                if current, let sampled = foundHistories, (sampled.histories.first?.hasSamples ?? false) { self.hasShownHistoriesOfThisRun = true }
                // (with no mappings to wait for, the first alignments are the first batch)
                if current, histories == nil, let sampled = foundAlignments, (sampled.first?.hasSamples ?? false) { self.hasShownHistoriesOfThisRun = true }
                if current, found.samples != nil, found.treeCount + found.parameterSampleCount > 0 { self.hasShownSamplesOfThisRun = true }
                self.readerLock.unlock()
                guard current, self.isRunning else { return }
                if let sampled = foundHistories, (sampled.histories.first?.hasSamples ?? false) {
                    self.sendHistoriesToConnectedTools(sampled.histories, trees: sampled.trees)
                }
                if let sampled = foundAlignments, (sampled.first?.hasSamples ?? false) {
                    self.sendAlignmentsToConnectedTools(sampled)
                }
                if let samples = found.samples {
                    self.deliver(treeRuns: samples.treeRuns, traces: samples.traces, elementTraces: samples.elementTraces)
                } else {
                    // (only how many there are so far: the tools get them when someone looks, or at the end)
                    self.sampledTreeCount = self.earlierTrees.count + found.treeCount
                }
            }
        }
    }

    /// Take the samples read from the files of the run and pass them on.
    private func deliver(treeRuns given: [[Tree]], traces: [ParameterTrace], elementTraces: [TreeTrace]) {
        // a model whose only trees are on a plate: the set shows those of the first of them
        deliveredTreeTraces = elementTraces
        var treeRuns = given
        if treeRuns.allSatisfy({ $0.isEmpty }), let first = deliveredTreeTraces.first {
            treeRuns = []
            var start = 0
            for length in first.runLengths {
                treeRuns.append(Array(first.trees[start..<(start + length)]))
                start += length
            }
        }
        deliveredTrees = earlierTrees + treeRuns.flatMap { $0 }
        deliveredRunLengths = earlierRunLengths + treeRuns.map { $0.count }
        // (those of this pass by themselves, for a tool that is in the loop with this one)
        passTrees = treeRuns.flatMap { $0 }
        passRunLengths = treeRuns.map { $0.count }
        passTraces = traces.map { ParameterTrace(name: $0.name, runs: $0.runs) }
        // each pass of a loop adds its runs to those of the passes before
        var combined = earlierTraces.map { ParameterTrace(name: $0.name, runs: $0.runs) }
        for trace in traces {
            if let existing = combined.first(where: { $0.name == trace.name }) {
                existing.runs.append(contentsOf: trace.runs)
            } else {
                combined.append(trace)
            }
        }
        deliveredTraces = combined
        sampledTreeCount = deliveredTrees.count
        sampledParameterCount = combined.count
        sendTreesToConnectedTools()
        sendParametersToConnectedTools()
    }

    /// Whether a Tree Set tool is connected to the outlet, and collects the sampled trees.
    var collectsTrees: Bool {
        return analysis.arrows.contains { $0.from === self && $0.to is TreeSet }
    }

    /// Add the tools that sum up the sampled trees as a script does after its
    /// chain: a Tree Set tool that collects the trees, with the burn-in the
    /// script reads them with, and a Tree Set Summary tool for each tree the
    /// script makes of them (mapTree, mccTree, consensusTree). The tools are
    /// put to the right of this one. Returns them, the Tree Set first; none if
    /// the script makes no such tree.
    @discardableResult
    func addTreeSummaryTools(for settings: RevAnalysisSettings) -> [ToolObject] {
        guard !settings.treeSummaries.isEmpty, !collectsTrees else { return [] }
        var frame = frameOnCanvas
        // (where the three columns to the right are free: below the tools that are there already)
        let others = analysis.tools.filter { $0 !== self }.map { $0.frameOnCanvas }
        let rows = CGFloat(max(settings.treeSummaries.count, 1))
        func isTaken(_ origin: NSRect) -> Bool {
            let wanted = NSRect(x: origin.minX + 150, y: origin.minY - 10, width: 300 + origin.width, height: (rows - 1) * 110 + origin.height + 20)
            return others.contains { $0.intersects(wanted) }
        }
        var tries = 0
        while isTaken(frame), tries < 20 {
            frame.origin.y += 110
            tries += 1
        }
        // (a tool for each kind of tree; a script may make the same kind for several characters)
        let treeSet = TreeSet(frameOnCanvas: frame.offsetBy(dx: 200, dy: 0), analysis: analysis)
        guard let arrow = Connection(to: treeSet, from: self, type: .treedata) else { return [] }
        analysis.arrows.append(arrow)
        // RevBayes' readTreeTrace leaves out the first quarter of the trees unless told otherwise
        var fraction = 0.25
        if let written = settings.treeSummaries.compactMap({ $0["burnin"] }).first, let number = Double(written) {
            if number < 1 {
                fraction = number
            } else {
                // a number of trees: as a share of those the chain is to give
                let sampled = Double(generations) / Double(max(monitor(.trees).every, 1))
                fraction = sampled > 0 ? min(number / sampled, 0.99) : fraction
            }
        }
        treeSet.burninFraction = fraction
        var tools: [ToolObject] = [treeSet]
        for (row, written) in settings.treeSummaries.enumerated() {
            guard let kind = TreeSetSummary.Kind(revName: written["kind"] ?? "") else { continue }
            let summary = TreeSetSummary(frameOnCanvas: frame.offsetBy(dx: 400, dy: CGFloat(row) * 110), analysis: analysis)
            summary.kind = kind
            var options: [String] = []
            for option in (written["options"] ?? "").components(separatedBy: ", ") where !option.isEmpty {
                if kind == .consensus {
                    // the consensus is worked out here: only how many of the trees a group has to be in is taken
                    if option.hasPrefix("cutoff="), let cutoff = Double(option.dropFirst(7)) { summary.threshold = TreeSetSummary.acceptable(cutoff) }
                } else {
                    options.append(option)
                }
            }
            summary.options = options.joined(separator: ", ")
            guard let arrow = Connection(to: summary, from: treeSet, type: .treeSummary) else { continue }
            analysis.arrows.append(arrow)
            tools.append(summary)
        }
        analysis.tools.append(contentsOf: tools)
        return tools
    }

    /// Add the tools that take up what the chain samples, for a complete analysis: a Number Set
    /// tool for the sampled parameters, with a tool that sums them up and one that diagnoses
    /// convergence; and, if the model samples a tree, a Tree Set tool with a summary of the
    /// trees and a tool that diagnoses their convergence. Tools that are there already (a Tree
    /// Set and its summaries, from `addTreeSummaryTools`) are kept and put in line with the new
    /// ones. The tools are put in columns to the right of this one, the numbers in the upper row
    /// and the trees below, or further down where other tools are in the way. Returns the tools
    /// that were added.
    @discardableResult
    func addSummaryAndDiagnosisTools() -> [ToolObject] {
        let column: CGFloat = 100, row: CGFloat = 42, between: CGFloat = 84
        func connect(_ from: Connectable, _ to: Connectable, _ type: ConnectorType) {
            if let arrow = Connection(to: to, from: from, type: type) { analysis.arrows.append(arrow) }
        }
        /// The first of the given distances down at which the given columns to the right of a
        /// frame are free of the other tools (those in `mine` are not counted: they are moved).
        func freeRow(rightOf base: NSRect, columns: [CGFloat], down candidates: [CGFloat], mine: [ToolObject]) -> CGFloat {
            let others = analysis.tools.filter { tool in tool !== self && !mine.contains { $0 === tool } }.map { $0.frameOnCanvas.insetBy(dx: -4, dy: -4) }
            for down in candidates {
                let wanted = columns.map { base.offsetBy(dx: $0 * column, dy: down) }
                if wanted.allSatisfy({ frame in frame.minY >= 10 && !others.contains { $0.intersects(frame) } }) { return down }
            }
            return candidates.last ?? 0
        }
        let further: [CGFloat] = [84, 126, 168, 210, 252, 294, 336, 420, 504]
        var added: [ToolObject] = []

        // (a tree that is fixed is not sampled: there is nothing of it to sum up or to diagnose)
        var samplesTree = false
        if let model = self.model {
            samplesTree = (try? ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate())?.treeVariable != nil
        }
        var treeSet = analysis.arrows.first(where: { $0.from === self && $0.to is TreeSet })?.to as? TreeSet
        var summaries = treeSet.map { trees in analysis.arrows.filter { $0.from === trees }.compactMap { $0.to as? TreeSetSummary } } ?? []
        // A Tree Set that hands its trees on to another tool (the model of a second analysis) is left where it is.
        let treeSetIsFixed = treeSet.map { trees in analysis.arrows.contains { $0.from === trees && !($0.to is TreeSetSummary) && !($0.to is Diagnose) } } ?? false
        var movable: [ToolObject] = summaries
        if let trees = treeSet, !treeSetIsFixed { movable.append(trees) }

        // the sampled parameters
        if !analysis.arrows.contains(where: { $0.from === self && $0.to is NumberSet }) {
            let down = freeRow(rightOf: frameOnCanvas, columns: [1, 2, 3], down: [-row] + further, mine: movable)
            let numbers = NumberSet(frameOnCanvas: frameOnCanvas.offsetBy(dx: column, dy: down), analysis: analysis)
            let summary = NumberSetSummary(frameOnCanvas: frameOnCanvas.offsetBy(dx: 2 * column, dy: down), analysis: analysis)
            let diagnosis = NumberSetDiagnose(frameOnCanvas: frameOnCanvas.offsetBy(dx: 3 * column, dy: down), analysis: analysis)
            analysis.tools.append(contentsOf: [numbers, summary, diagnosis])
            connect(self, numbers, .parameterSamples)
            connect(numbers, summary, .numberSummary)
            connect(summary, diagnosis, .diagnosis)
            added += [numbers, summary, diagnosis]
        }

        // the sampled alignments, for a model with an alignment that is sampled
        if modelHasHistories, alignmentSets.isEmpty {
            let down = freeRow(rightOf: frameOnCanvas, columns: [1], down: [-4 * row, -3 * row] + further, mine: movable)
            let alignments = AlignmentSet(frameOnCanvas: frameOnCanvas.offsetBy(dx: column, dy: down), analysis: analysis)
            if let every = scriptAlignmentsEvery { alignments.every = every }
            analysis.tools.append(alignments)
            connect(self, alignments, .sampledAlignments)
            added.append(alignments)
        }

        // the sampled histories, for a model with an alignment that is sampled; for a model with a
        // fixed alignment only if the script the settings were read from records them
        if modelHasHistories || (modelHasFixedHistories && scriptMappingsEvery != nil), !analysis.arrows.contains(where: { $0.from === self && $0.to is HistorySet }) {
            let down = freeRow(rightOf: frameOnCanvas, columns: [1, 2], down: [-3 * row] + further, mine: movable)
            let histories = HistorySet(frameOnCanvas: frameOnCanvas.offsetBy(dx: column, dy: down), analysis: analysis)
            if let every = scriptMappingsEvery { histories.every = every }
            // (and the tool that summarizes the mappings, after it)
            let summary = HistorySetSummary(frameOnCanvas: frameOnCanvas.offsetBy(dx: 2 * column, dy: down), analysis: analysis)
            analysis.tools.append(contentsOf: [histories, summary])
            connect(self, histories, .histories)
            connect(histories, summary, .historySummary)
            added += [histories, summary]
        }

        // the sampled trees
        if treeSet == nil {
            guard samplesTree else { return added }
            let down = freeRow(rightOf: frameOnCanvas, columns: [1, 2, 3], down: [row] + further, mine: [])
            let made = TreeSet(frameOnCanvas: frameOnCanvas.offsetBy(dx: column, dy: down), analysis: analysis)
            analysis.tools.append(made)
            connect(self, made, .treedata)
            added.append(made)
            treeSet = made
        } else if let trees = treeSet, !treeSetIsFixed {
            let rows = (0..<max(summaries.count, 1)).map { CGFloat($0) * between }
            let down = ([row] + further).first { start in rows.allSatisfy { freeRow(rightOf: frameOnCanvas, columns: [1, 2, 3], down: [start + $0, .infinity], mine: movable) == start + $0 } } ?? row
            trees.frameOnCanvas = frameOnCanvas.offsetBy(dx: column, dy: down)
        }
        guard let trees = treeSet else { return added }
        // the summaries to the right of the Tree Set: the one that is diagnosed in its row, the others below it
        // (the convergence of the trees is diagnosed from a summary of the trees themselves, not of the states on them)
        if samplesTree, !summaries.contains(where: { !$0.kind.isOfStates }) {
            let consensus = TreeSetSummary(frameOnCanvas: trees.frameOnCanvas.offsetBy(dx: column, dy: 0), analysis: analysis)
            consensus.kind = .consensus
            analysis.tools.append(consensus)
            connect(trees, consensus, .treeSummary)
            added.append(consensus)
            summaries.insert(consensus, at: 0)
        }
        let diagnosed = summaries.first { !$0.kind.isOfStates } ?? summaries.first
        var below: CGFloat = 0
        for summary in summaries {
            if summary === diagnosed {
                summary.frameOnCanvas = trees.frameOnCanvas.offsetBy(dx: column, dy: 0)
            } else {
                below += between
                summary.frameOnCanvas = trees.frameOnCanvas.offsetBy(dx: column, dy: below)
            }
        }
        if samplesTree, let diagnosed = diagnosed, !diagnosed.kind.isOfStates, !analysis.arrows.contains(where: { $0.from === diagnosed && $0.to is TreeSetDiagnose }) {
            let diagnosis = TreeSetDiagnose(frameOnCanvas: trees.frameOnCanvas.offsetBy(dx: 2 * column, dy: 0), analysis: analysis)
            analysis.tools.append(diagnosis)
            connect(diagnosed, diagnosis, .treeDiagnosis)
            added.append(diagnosis)
        }
        return added
    }

    /// What has to be put right before the tool can run. Empty if it is ready.
    /// Whether the chain is sampled when the analysis is run. It is not when the marginal
    /// likelihood is estimated in place of it: its settings and the monitors are then not used.
    var samplesChain: Bool { return !(marginal.isEnabled && marginal.insteadOfChain) }

    func settingsProblems() -> [String] {
        guard let model = self.model else { return ["No Model Tool is connected to its inlet."] }
        var problems: [String] = []
        // (the settings of the chain are judged only when the chain is sampled)
        let sampled = samplesChain
        if sampled, generations < 1 { problems.append("The number of generations must be at least 1.") }
        // (numbers of generations are added to one another as the chain is run: they are kept well within what can be held)
        let counts = [generations, burnin, checkEvery, tuningInterval, swapEvery, checkpointEvery] + monitors.map { $0.every } + customMonitors.map { $0.every }
        if sampled, counts.contains(where: { $0 > MCMC.mostGenerations }) {
            problems.append("A number of generations is too large. The length of the chain, the burn-in, and how often something is recorded or checked must each be 1,000,000,000,000,000 or less.")
        }
        if sampled, runs < 1 || runs > MCMC.mostRuns { problems.append("The number of runs must be from 1 to \(MCMC.mostRuns).") }
        if !DataMatrix.revBayesReadsAlleleCounts, model.dataMatrices.contains(where: { $0.isAlleleCounts }) {
            problems.append("The model takes a file of allele counts. The RevBayes this application is built with stops when it reads one (readPoMoCountFile), so the analysis cannot be run here. The script can still be shown and saved.")
        }
        if sampled, chains < 1 || chains > MCMC.mostChains { problems.append("The number of chains in a run must be from 1 to \(MCMC.mostChains).") }
        if sampled, hasConvergenceRules, !monitors.contains(where: { $0.isEnabled && $0.kind == .parameters }) {
            problems.append("To stop the chain when it has converged, RevBayes reads the parameters it has sampled: switch the monitor of the parameters on.")
        }
        if sampled, stopAtPSRF > 0, runs < 2 { problems.append("The potential scale reduction factor compares runs: it takes two runs or more.") }
        if sampled, stopAtPSRF > 0, stopAtPSRF <= 1 { problems.append("The potential scale reduction factor to stop at must be greater than 1 (1.01, say): it never falls below 1.") }
        if sampled, isCoupled, heatStep <= 0 { problems.append("With more than one chain in a run, the heat step must be greater than 0: at 0 all the chains are the same.") }
        if sampled, !monitors.contains(where: { $0.isEnabled && $0.kind != .screen }) {
            problems.append("No monitor is switched on, so nothing would be recorded.")
        }
        for custom in customMonitors where sampled && custom.isEnabled && !custom.missingArguments.isEmpty {
            problems.append("\(custom.revName) needs a value for \(custom.missingArguments.joined(separator: ", ")).")
        }
        // the moves can only be judged if the model is complete; if it is
        // not, the Model Tool reports that itself
        guard model.isResolved else { return problems }
        // (a model that waits for the trees of an earlier analysis is read, and judged, when they are there)
        guard !model.awaitsTreesOfARun else { return problems }
        let variables = updateMoves()
        if variables.isEmpty {
            problems.append("The model has no random variable to sample.")
        }
        if sampled, let problem = stateRecordingProblem() { problems.append(problem) }
        // A variable without a move is allowed, as it is in RevBayes: it keeps the value it
        // starts with (see `settingsWarnings`). With no move at all there is nothing to run.
        if !variables.isEmpty, variablesWithoutMoves(among: variables).count == variables.count {
            problems.append("No move is switched on, so nothing would be sampled.")
        }
        return problems
    }

    /// The sampled variables that no move is switched on for, by name: neither a move of
    /// their own nor a move on several variables.
    private func variablesWithoutMoves(among variables: [SampledVariable]) -> [String] {
        // (a move on several variables counts only if it is written: two of its variables are still sampled)
        let sampled = Set(variables.map { $0.name })
        let jointlyMoved = Set(jointMoves.filter { $0.isEnabled && $0.weight > 0 }.map { MCMC.members(of: $0, among: sampled) }
            .filter { $0.count >= 2 }.flatMap { $0.map { $0.0 } })
        return variables.filter { variable in
            !jointlyMoved.contains(variable.name) && !moves.contains(where: { $0.variable == variable.name && $0.isEnabled && $0.weight > 0 })
        }.map { $0.name }
    }

    /// The variables of a move on several variables that the model samples now, each with its
    /// direction. The move is written with these, and is left out if there are fewer than two.
    static func members(of move: JointMoveSetting, among sampled: Set<String>) -> [(String, Bool)] {
        return zip(move.variables, move.directions).filter { sampled.contains($0.0) }.map { ($0.0, $0.1) }
    }

    /// What is to be said of the moves on several variables: a move that has lost variables
    /// (they have left the model, or are observed now) is used with those that are left, or
    /// is not used if fewer than two are left.
    func jointMoveWarnings(among variables: [SampledVariable]) -> [String] {
        let sampled = Set(variables.map { $0.name })
        var warnings: [String] = []
        for move in jointMoves where move.isEnabled && move.weight > 0 {
            let kept = MCMC.members(of: move, among: sampled).map { $0.0 }
            let lost = move.variables.filter { !sampled.contains($0) }
            guard !lost.isEmpty || kept.count < 2 else { continue }
            let names = lost.joined(separator: ", ")
            let reason = lost.isEmpty ? "" : (lost.count == 1 ? "\(names) is not a sampled variable of the model" : "\(names) are not sampled variables of the model")
            if kept.count >= 2 {
                warnings.append("The move \(move.revName) on \(move.variables.joined(separator: ", ")): \(reason), so the move is used on \(kept.joined(separator: ", ")) only.")
            } else {
                warnings.append("The move \(move.revName) on \(move.variables.joined(separator: ", ")) is not used: " + (reason.isEmpty ? "it takes two variables or more." : "\(reason), and it takes two variables or more."))
            }
        }
        return warnings
    }

    /// What the user should know before the tool is run, though it can run: a variable that
    /// has no move stays at the value it starts with. Empty if there is nothing to say, and
    /// while the tool has problems that keep the moves from being judged.
    func settingsWarnings() -> [String] {
        guard let model = self.model, model.isResolved, !model.awaitsTreesOfARun else { return [] }
        let variables = updateMoves()
        let without = variablesWithoutMoves(among: variables)
        // (a starting tree that is given branch lengths, because it has none of its own)
        let treeNotes = (try? ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate())?.startingTreeNotes ?? []
        // (a variable that is to be left out of the file of the parameters, and is not in the model)
        let known = Set(modelVariables().map { $0.name })
        let strangers = monitor(.parameters).isEnabled ? parametersExclude.filter { !known.contains($0) } : []
        let excludeNotes = strangers.isEmpty ? [] : ["The monitor for the parameters is asked to leave out \(strangers.joined(separator: ", ")), which \(strangers.count == 1 ? "is not a variable" : "are not variables") of the model."]
        // (a History Set that is joined to the tool, and a model with no history to record)
        var historyNotes: [String] = []
        if samplesChain, historiesEvery != nil || alignmentsEvery != nil {
            let found = (try? ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate())?.historyVariables ?? []
            if found.isEmpty, historiesEvery != nil {
                let distributions = (Array(ModelRevScript.historyDistributions.sorted().reversed()) + ModelRevScript.fixedHistoryDistributions.sorted()).joined(separator: " or ")
                historyNotes = ["A Stochastic Mapping Tool is joined to the tool, but the model has no alignment with a mapping to record (a variable with the distribution \(distributions)). The Stochastic Mapping Tool stays empty."]
            }
            if !found.contains(where: { !$0.fixed }), alignmentsEvery != nil {
                historyNotes.append("An Alignment Set Tool is joined to the tool, but the model has no alignment that is sampled (a variable with the distribution \(ModelRevScript.historyDistributions.sorted().reversed().joined(separator: " or "))). The Alignment Set Tool stays empty.")
            }
            if found.contains(where: { $0.plates > 1 }) {
                historyNotes.append("The stochastic mappings and the sampled alignments of an alignment on more than one plate are not recorded.")
            }
        }
        let jointNotes = jointMoveWarnings(among: variables) + excludeNotes + historyNotes
        guard without.count < variables.count else { return jointNotes + treeNotes }
        return jointNotes + without.map { "No move is switched on for \($0), so it keeps its starting value throughout the run." } + treeNotes
    }

    /// What is wrong with how the states of a character are recorded, if the tree they are of is
    /// sampled too. The states are then summed up over the sampled trees (in a Tree Set Summary
    /// tool), which takes a tree for each sample of the states: the trees have to be recorded,
    /// and as often as the states.
    func stateRecordingProblem() -> String? {
        let recorded = customMonitors.filter { $0.isEnabled && $0.missingArguments.isEmpty && MCMC.stateMonitors.contains($0.revName) }
        guard !recorded.isEmpty, let model = self.model,
              let modelScript = try? ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate(),
              let sampledTree = modelScript.treeVariable else { return nil }
        let trees = monitor(.trees)
        for custom in recorded {
            // (a monitor that names another tree than the one that is sampled records the states of a tree that is read)
            let named = ["tree", "cdbdp", "glhbdsp"].compactMap { custom.arguments[$0] }.first { !$0.isEmpty }
            if let named = named, named != sampledTree { continue }
            if !trees.isEnabled {
                return "\(custom.revName) records the states of a tree that is sampled. To sum them up, the trees have to be recorded too: switch the monitor of the trees on."
            }
            if max(trees.every, 1) != max(custom.every, 1) {
                return "\(custom.revName) records the states of a tree that is sampled, every \(max(custom.every, 1)) generations, and the trees are recorded every \(max(trees.every, 1)). To sum the states up there has to be a tree for each sample of them: give the two monitors the same number of generations."
            }
        }
        return nil
    }

    /// Give the sampled trees to the Tree Set tools connected to the outlet,
    /// replacing the trees of an earlier run.
    func sendTreesToConnectedTools() {
        for connection in analysis.arrows where connection.type == .treedata && connection.from === self {
            guard let treeSet = connection.to as? TreeSet else { continue }
            if isInLoopWithThisTool(treeSet) {
                treeSet.replaceTrees(from: self, with: passTrees, runLengths: passRunLengths)
            } else {
                treeSet.replaceTrees(from: self, with: deliveredTrees, runLengths: deliveredRunLengths)
            }
            treeSet.traces = deliveredTreeTraces
        }
    }

    /// Give the sampled parameters to the Numbers tools connected to the outlet.
    func sendParametersToConnectedTools() {
        for connection in analysis.arrows where connection.type == .parameterSamples && connection.from === self {
            guard let numbers = connection.to as? NumberSet else { continue }
            numbers.traces = isInLoopWithThisTool(numbers) ? passTraces : deliveredTraces
        }
    }

    /// Give the sampled alignments to the Alignment Set tools connected to the outlet.
    func sendAlignmentsToConnectedTools(_ alignments: [SampledAlignments]) {
        for connection in analysis.arrows where connection.type == .sampledAlignments && connection.from === self {
            (connection.to as? AlignmentSet)?.take(alignments: alignments)
        }
    }

    /// The alignments the last run recorded for an Alignment Set tool, read from its files.
    func readSampledAlignments(_ records: [HistoryRecord], in folder: URL? = nil) -> [SampledAlignments] {
        guard let directory = folder ?? outputDirectory else { return [] }
        return records.compactMap { record in
            let runs = MCMC.runFiles(stem: record.stem, extension: MCMC.alignmentSetExtension, in: directory).map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }
            return runs.isEmpty ? nil : SampledAlignments(name: record.name, label: record.label, runs: runs)
        }
    }

    /// Give the sampled histories to the History Set tools connected to the outlet.
    func sendHistoriesToConnectedTools(_ histories: [SampledHistories], trees: [SampledTrees]) {
        for connection in analysis.arrows where connection.type == .histories && connection.from === self {
            (connection.to as? HistorySet)?.take(histories: histories, trees: trees)
        }
    }

    /// The files of one monitor of the last run, of each run of the chain in turn: the file
    /// itself, or with several runs the files RevBayes names after them (stem_run_2.ext).
    static func runFiles(stem: String, extension ext: String, in folder: URL) -> [URL] {
        let single = folder.appendingPathComponent("\(stem).\(ext)")
        if FileManager.default.fileExists(atPath: single.path) { return [single] }
        let start = stem + "_run_"
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file -> (Int, URL)? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == ext, name.hasPrefix(start), let run = Int(name.dropFirst(start.count)) else { return nil }
            return (run, file)
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    /// The histories the last run recorded, as RevBayes wrote them, with the trees of the samples.
    func readSampledHistories(_ records: [HistoryRecord], trees: [(name: String, stem: String)], in folder: URL? = nil) -> (histories: [SampledHistories], trees: [SampledTrees]) {
        guard let directory = folder ?? outputDirectory, !records.isEmpty else { return ([], []) }
        func texts(_ stem: String, _ ext: String) -> [String] {
            return MCMC.runFiles(stem: stem, extension: ext, in: directory).map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }
        }
        var found: [SampledHistories] = []
        for record in records {
            let maps = texts(record.stem, MCMC.historyMapExtension)
            guard !maps.isEmpty else { continue }
            found.append(SampledHistories(name: record.name, label: record.label, treeName: record.tree, maps: maps,
                                          alignments: texts(record.stem, MCMC.historyAlignmentExtension),
                                          states: record.states.isEmpty ? nil : record.states))
        }
        let sampledTrees = trees.map { SampledTrees(name: $0.name, runs: texts($0.stem, MCMC.historyTreesExtension)) }.filter { !$0.runs.isEmpty }
        return (found, found.isEmpty ? [] : sampledTrees)
    }

    // MARK: - Results

    /// The files of the last run with the given extension, one per chain.
    func outputFiles(withExtension ext: String, in folder: URL? = nil) -> [URL] {
        guard let directory = folder ?? outputDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == ext && $0.lastPathComponent.hasPrefix(MCMC.outputPrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The trees sampled by the last run.
    func readSampledTrees() -> [Tree] {
        return readSampledTreesByRun().flatMap { $0 }
    }

    /// The trees sampled by the last run, run by run (RevBayes writes a file for each).
    /// If the tree of the model is not sampled but a monitor writes it with
    /// values on its branches (mnExtNewick, with the rates of a relaxed model,
    /// say), the trees are those: each keeps what RevBayes wrote on it.
    /// - Parameter folder: the folder of the run, if it is not that of the tool's last run.
    func readSampledTreesByRun(in folder: URL? = nil) -> [[Tree]] {
        var files = outputFiles(withExtension: "trees", in: folder)
        if files.isEmpty {
            let prefix = "\(MCMC.outputPrefix)_mnExtNewick_"
            let written = outputFiles(withExtension: "txt", in: folder).filter { $0.lastPathComponent.hasPrefix(prefix) }
            // (of the first such monitor, if there are several)
            if let first = written.first?.lastPathComponent.dropFirst(prefix.count).prefix(while: { $0.isNumber }) {
                files = written.filter { $0.lastPathComponent.dropFirst(prefix.count).prefix(while: { $0.isNumber }) == first }
            }
        }
        var runs: [[Tree]] = []
        for file in files {
            guard let contents = try? String(contentsOf: file, encoding: .utf8) else { continue }
            runs.append(MCMC.trees(inTrace: contents))
        }
        return runs
    }

    /// The extension of the files the trees of the elements of a variable on a plate are written to.
    static let elementTreesExtension = "vtrees"

    /// The variable and the element a file of the trees of one element is of, from its name.
    static func elementOfTreeFile(_ file: URL) -> (name: String, element: Int)? {
        var stem = String(file.deletingPathExtension().lastPathComponent.dropFirst(MCMC.outputPrefix.count + 1))
        if let run = stem.range(of: #"_run_\d+$"#, options: .regularExpression) { stem.removeSubrange(run) }
        guard let cut = stem.lastIndex(of: "_"), let element = Int(stem[stem.index(after: cut)...]) else { return nil }
        return (String(stem[..<cut]), element)
    }

    /// The trees the last run sampled for each element of the trees on a plate, of each run in
    /// turn: in the order of the variables' names and of their elements.
    func readSampledTreeTraces(in folder: URL? = nil) -> [TreeTrace] {
        var found: [(name: String, element: Int, file: URL)] = []
        for file in outputFiles(withExtension: MCMC.elementTreesExtension, in: folder) {
            guard let key = MCMC.elementOfTreeFile(file) else { continue }
            found.append((key.name, key.element, file))
        }
        var traces: [TreeTrace] = []
        let keys = found.map { ($0.name, $0.element) }.reduce(into: [(String, Int)]()) { list, key in
            if !list.contains(where: { $0 == key }) { list.append(key) }
        }.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        for key in keys {
            var all: [Tree] = [], lengths: [Int] = []
            for item in found where item.name == key.0 && item.element == key.1 {
                guard let contents = try? String(contentsOf: item.file, encoding: .utf8) else { continue }
                let run = MCMC.trees(inTrace: contents)
                all.append(contentsOf: run)
                lengths.append(run.count)
            }
            traces.append(TreeTrace(name: "\(key.0)[\(key.1)]", trees: all, runLengths: lengths))
        }
        return traces
    }

    /// The trees of a table of sampled trees, as RevBayes writes it. They are
    /// read as any file of trees is (a rooted tree is written with a length
    /// on its root, which the plain reader of trees does not take); a tree
    /// with values on its nodes besides their numbers keeps the text it was read from.
    class func trees(inTrace contents: String) -> [Tree] {
        guard contents.range(of: #"\[&(?!index=\d+\])"#, options: .regularExpression) != nil else {
            return TreeFileReader.trees(in: contents)
        }
        var trees: [Tree] = []
        for line in contents.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) where !line.hasPrefix("#") {
            guard let last = line.split(separator: "\t").last, last.hasPrefix("("), let tree = TreeFileReader.trees(in: String(last)).first else { continue }
            tree.annotatedNewick = String(last).trimmingCharacters(in: .whitespaces)
            trees.append(tree)
        }
        return trees
    }

    /// The parameters sampled by the last run.
    func readSampledParameters() -> [ParameterTrace] {
        let logs = outputFiles(withExtension: "log").compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        return ParameterTrace.traces(fromLogs: logs)
    }

    /// RevBayes writes sampled trees as a table with the tree in the last
    /// column, in Newick format with a comment such as [&index=3] on each node.
    class func newickStrings(inTreeTrace contents: String) -> [String] {
        var strings: [String] = []
        for line in contents.split(separator: "\n") {
            guard !line.hasPrefix("#"), let last = line.split(separator: "\t").last else { continue }
            var newick = ""
            var depth = 0
            for character in last {
                if character == "[" {
                    depth += 1
                } else if character == "]" {
                    depth = max(depth - 1, 0)
                } else if depth == 0 {
                    newick.append(character)
                }
            }
            newick = newick.trimmingCharacters(in: .whitespaces)
            if newick.hasPrefix("(") && newick.hasSuffix(";") {
                strings.append(newick)
            }
        }
        return strings
    }
}


// MARK: - Reading what a chain has sampled so far

/// Reads the files a chain writes as it writes them: each time it is asked, only what was added
/// since it last looked. Used on one queue only. What it hands on is finished and is not changed
/// afterward, so it can be given to the main thread.
final class SampleReader {

    struct Samples {
        let treeRuns: [[Tree]]
        let traces: [ParameterTrace]
        let elementTraces: [TreeTrace]
    }

    private let directory: URL?
    private let prefix: String

    /// One file being followed: how far it has been read, and what was read of it.
    private final class Followed {
        var offset: UInt64 = 0          // how far the file has been taken apart
        var counted: UInt64 = 0         // how far its lines have been counted
        var lines = 0                   // the lines of samples counted so far (not the first line of titles)
        var sawTitles = false
        var trees: [Tree] = []
        // a table of parameters
        var names: [String] = []
        var columns: [[Double]] = []
        var isNumeric: [Bool] = []
    }
    private var followed: [URL: Followed] = [:]

    init(directory: URL?, prefix: String) {
        self.directory = directory
        self.prefix = prefix
    }

    private func files(withExtension ext: String) -> [URL] {
        guard let directory = directory,
              let all = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return all.filter { $0.pathExtension == ext && $0.lastPathComponent.hasPrefix(prefix) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The whole lines added to a file since the given place, and the place after them. A last
    /// line that is still being written is left for the next time.
    private func newLines(of file: URL, from offset: UInt64) -> (text: String, end: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty,
              let lastBreak = data.lastIndex(of: 0x0A) else { return nil }
        let whole = data[data.startIndex...lastBreak]
        guard let text = String(data: whole, encoding: .utf8) ?? String(data: whole, encoding: .isoLatin1) else { return nil }
        return (text, offset + UInt64(whole.count))
    }

    private func state(of file: URL) -> Followed {
        if let known = followed[file] { return known }
        let new = Followed()
        followed[file] = new
        return new
    }

    /// Count the lines of samples added to a file, without taking them apart.
    private func count(_ file: URL) {
        let state = self.state(of: file)
        guard let added = newLines(of: file, from: max(state.counted, state.offset)) else { return }
        var lines = added.text.utf8.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 }
        if !state.sawTitles, lines > 0 { lines -= 1; state.sawTitles = true }
        state.lines += lines
        state.counted = added.end
    }

    private func readTrees(_ file: URL) {
        let state = self.state(of: file)
        guard let added = newLines(of: file, from: state.offset) else { return }
        state.trees.append(contentsOf: MCMC.trees(inTrace: added.text))
        state.offset = added.end
        state.counted = max(state.counted, added.end)
        state.sawTitles = true
        state.lines = state.trees.count
    }

    /// The same reading of a table of parameters as ParameterTrace.columns(inLog:), a piece at a time.
    private func readLog(_ file: URL) {
        let state = self.state(of: file)
        guard let added = newLines(of: file, from: state.offset) else { return }
        var samples = 0
        for line in added.text.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if state.names.isEmpty {
                state.names = fields
                state.columns = Array(repeating: [], count: fields.count)
                state.isNumeric = Array(repeating: true, count: fields.count)
                continue
            }
            samples += 1
            for (index, field) in fields.enumerated() where index < state.names.count {
                if let value = Double(field) { state.columns[index].append(value) } else { state.isNumeric[index] = false }
            }
        }
        state.offset = added.end
        state.counted = max(state.counted, added.end)
        state.sawTitles = true
        state.lines += samples
    }

    /// Take what was added to the files since the last time. With `parsing`, the samples so far
    /// are handed on; without, only how many there are (of the trees, and of the samples of the parameters).
    func poll(parsing: Bool) -> (samples: Samples?, treeCount: Int, parameterSampleCount: Int) {
        var treeFiles = files(withExtension: "trees")
        let logFiles = files(withExtension: "log")
        if treeFiles.isEmpty {
            // trees written with values on their branches, by the first monitor of that kind (as readSampledTreesByRun takes them)
            let start = "\(prefix)_mnExtNewick_"
            let written = files(withExtension: "txt").filter { $0.lastPathComponent.hasPrefix(start) }
            if let first = written.first?.lastPathComponent.dropFirst(start.count).prefix(while: { $0.isNumber }) {
                treeFiles = written.filter { $0.lastPathComponent.dropFirst(start.count).prefix(while: { $0.isNumber }) == first }
            }
        }
        let elementFiles = files(withExtension: MCMC.elementTreesExtension)
        guard parsing else {
            (treeFiles + logFiles).forEach(count)
            return (nil, treeFiles.reduce(0) { $0 + state(of: $1).lines }, logFiles.reduce(0) { $0 + state(of: $1).lines })
        }
        treeFiles.forEach(readTrees)
        elementFiles.forEach(readTrees)
        logFiles.forEach(readLog)
        let treeRuns = treeFiles.map { state(of: $0).trees }
        // the parameters of the runs put together, as ParameterTrace.traces(fromLogs:) does
        var traces: [ParameterTrace] = []
        var index: [String: Int] = [:]
        for file in logFiles {
            let state = self.state(of: file)
            for (column, name) in state.names.enumerated() where state.isNumeric[column] && !state.columns[column].isEmpty {
                if name == "Iteration" || name == "Replicate_ID" { continue }
                if let known = index[name] {
                    traces[known].runs.append(state.columns[column])
                } else {
                    index[name] = traces.count
                    traces.append(ParameterTrace(name: name, runs: [state.columns[column]]))
                }
            }
        }
        // the trees of each element of the trees on a plate, in the order of the names and the elements
        var keys: [(name: String, element: Int)] = []
        var filesOfKey: [String: [URL]] = [:]
        for file in elementFiles {
            guard let key = MCMC.elementOfTreeFile(file) else { continue }
            let label = "\(key.name)[\(key.element)]"
            if filesOfKey[label] == nil { keys.append(key) }
            filesOfKey[label, default: []].append(file)
        }
        keys.sort { $0.name != $1.name ? $0.name < $1.name : $0.element < $1.element }
        let elementTraces = keys.map { key -> TreeTrace in
            let label = "\(key.name)[\(key.element)]"
            let runs = (filesOfKey[label] ?? []).map { state(of: $0).trees }
            return TreeTrace(name: label, trees: runs.flatMap { $0 }, runLengths: runs.map { $0.count })
        }
        return (Samples(treeRuns: treeRuns, traces: traces, elementTraces: elementTraces),
                treeRuns.reduce(0) { $0 + $1.count }, logFiles.reduce(0) { $0 + state(of: $1).lines })
    }
}
