//
//  Diagnose.swift
//  macgui
//
//  The Diagnose tools: whether the samples of a chain give cause to doubt that
//  it had converged. One looks at the numbers of a Number Set tool, the other at
//  the trees of a Tree Set tool. Either is connected to the set itself, or to
//  the tool that summarizes it (it then looks through that tool to the set).
//
//  The information button sets what counts as cause for doubt; the magnifying
//  glass shows the diagnosis.
//

import Cocoa
import Accelerate
import UniformTypeIdentifiers

// MARK: - The measures

/// Measures of whether a chain had converged, of the samples of one quantity.
enum ConvergenceMeasures {

    /// How well the halves of the runs agree (the potential scale reduction factor of Gelman
    /// and Rubin, of each run cut in two): near 1 when the chain samples the same distribution
    /// from start to end, and in every run. It can be worked out of a single run. Not a number
    /// if the runs are too short, or the quantity does not vary.
    static func splitScaleReduction(of runs: [[Double]]) -> Double {
        var halves: [[Double]] = []
        for run in runs where run.count >= 4 {
            let half = run.count / 2
            halves.append(Array(run.prefix(half)))
            halves.append(Array(run.suffix(half)))
        }
        guard halves.count >= 2 else { return .nan }
        return ParameterTrace(name: "", runs: halves).potentialScaleReduction
    }

    /// Whether the start of a run differs from its end (the diagnostic of Geweke): the mean of
    /// the first tenth of the samples less that of the last half, in standard errors (worked
    /// out with the effective sizes of the two parts). Like a standard normal deviate when the
    /// chain samples the same distribution throughout. Not a number if the run is too short or
    /// the quantity does not vary.
    static func geweke(of run: [Double]) -> Double {
        guard run.count >= 20 else { return .nan }
        let first = Array(run.prefix(max(run.count / 10, 2)))
        let last = Array(run.suffix(run.count / 2))
        func part(_ values: [Double]) -> (mean: Double, error: Double) {
            let mean = values.reduce(0, +) / Double(values.count)
            let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(values.count - 1, 1))
            return (mean, variance / max(ParameterTrace.effectiveSampleSize(of: values), 1))
        }
        let a = part(first), b = part(last)
        let error = (a.error + b.error).squareRoot()
        guard error > 0 else { return .nan }
        return (a.mean - b.mean) / error
    }

    /// The Geweke deviate of the run in which it is furthest from zero.
    static func worstGeweke(of runs: [[Double]]) -> Double {
        let deviates = runs.map { geweke(of: $0) }.filter { !$0.isNaN }
        return deviates.max { abs($0) < abs($1) } ?? .nan
    }

    static func isConstant(_ values: [Double]) -> Bool {
        guard let first = values.first else { return true }
        return !values.contains { $0 != first }
    }
}

// MARK: - A diagnosis

/// What a Diagnose tool finds: a verdict, what is said of the samples as a whole, and a table
/// with a line for each parameter (or each group of taxa).
struct DiagnosisReport {

    enum Verdict {
        /// There is nothing to judge.
        case none
        /// Nothing gives cause for doubt.
        case sound
        case doubtful
    }

    struct Column {
        var id: String
        var title: String
        var tip: String = ""
    }

    struct Cell {
        var text: String
        /// Whether the value gives cause for doubt: it is shown in red.
        var flagged = false
        var tip: String = ""
    }

    var verdict: Verdict = .none
    var headline = ""
    /// What is said under the headline, a line each. A line that gives cause for doubt starts with the mark.
    var lines: [String] = []
    var columns: [Column] = []
    var rows: [[Cell]] = []

    /// The mark before a line that gives cause for doubt.
    static let mark = "⚠︎ "

    /// The measures of the samples as a whole, by name: for those who would rather have numbers than words.
    var measures: [String: Double] = [:]

    /// The diagnosis as text, with tabs between the columns of the table.
    var text: String {
        var out = [headline] + lines + [""]
        out.append(columns.map { $0.title }.joined(separator: "\t"))
        for row in rows { out.append(row.map { $0.text }.joined(separator: "\t")) }
        return out.joined(separator: "\n") + "\n"
    }

    static func number(_ value: Double, digits: Int = 3) -> String {
        if value.isNaN { return "–" }
        if abs(value) >= 1000 { return String(format: "%.0f", value) }
        return String(format: "%.\(digits)g", value)
    }
}

// MARK: - The tools

/// What the two Diagnose tools share: what counts as cause for doubt.
@objcMembers
class Diagnose: Connectable {

    func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    /// Fewer independent samples than this (the effective sample size) give cause for doubt.
    var minimumESS: Double = 200 { didSet { settingsDidChange() } }
    /// A potential scale reduction factor above this gives cause for doubt.
    var maximumScaleReduction: Double = 1.05 { didSet { settingsDidChange() } }
    /// A Geweke deviate further from zero than this gives cause for doubt. (2.58 is passed by
    /// chance once in a hundred times; with many parameters, 1.96 would be passed by a few of them.)
    var maximumGeweke: Double = 2.58 { didSet { settingsDidChange() } }

    override init(name: String, frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: name, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .diagnosis)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: "minimumESS") {
            minimumESS = aDecoder.decodeDouble(forKey: "minimumESS")
            maximumScaleReduction = aDecoder.decodeDouble(forKey: "maximumScaleReduction")
            maximumGeweke = aDecoder.decodeDouble(forKey: "maximumGeweke")
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(minimumESS, forKey: "minimumESS")
        coder.encode(maximumScaleReduction, forKey: "maximumScaleReduction")
        coder.encode(maximumGeweke, forKey: "maximumGeweke")
    }

    /// The tool at the start of the arrow into the inlet.
    var connectedTool: ToolObject? {
        return analysis.arrows.first { $0.to === self }?.from
    }

    /// What is wrong with what the tool is connected to. Empty if it has samples to look at.
    var connectionProblems: [String] { return [] }

    /// Whether there are samples to diagnose.
    var hasSamples: Bool { return false }

    /// Take what a diagnosis needs, as it is now (on the main thread), and give back the work
    /// of making the diagnosis of it, which can be done on any thread.
    func diagnosisJob() -> () -> DiagnosisReport {
        return { DiagnosisReport() }
    }

    /// The diagnosis of the samples as they are now.
    func diagnose() -> DiagnosisReport {
        return diagnosisJob()()
    }

    /// The thresholds every Diagnose tool has, as they are said under a diagnosis.
    var thresholdsLine: String {
        return "Shown in red: an effective sample size (ESS) below \(DiagnosisReport.number(minimumESS)), "
            + "a scale reduction factor above \(DiagnosisReport.number(maximumScaleReduction)), "
            + "a Geweke deviate beyond ±\(DiagnosisReport.number(maximumGeweke))."
    }

    static let caution = "Passing these checks does not show that the chain converged: only that these checks found no sign that it did not."

    // MARK: Settings

    /// The settings of the tool, as rows of a sheet: a label, the value, and how to take a new value.
    struct Setting {
        var label: String
        var value: Double
        var range: ClosedRange<Double>
        var apply: (Double) -> Void
    }

    var settings: [Setting] {
        return [
            Setting(label: "Smallest ESS that is enough:", value: minimumESS, range: 1...1_000_000) { [weak self] in self?.minimumESS = $0 },
            Setting(label: "Largest scale reduction factor:", value: maximumScaleReduction, range: 1.0001...10) { [weak self] in self?.maximumScaleReduction = $0 },
            Setting(label: "Largest Geweke deviate (±):", value: maximumGeweke, range: 0.1...100) { [weak self] in self?.maximumGeweke = $0 },
        ]
    }

    var settingsExplanation: String { return "" }

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = descriptiveName
        alert.informativeText = settingsExplanation
        let settings = self.settings
        let rowHeight: CGFloat = 28
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: rowHeight * CGFloat(settings.count)))
        var fields: [NSTextField] = []
        for (index, setting) in settings.enumerated() {
            let y = rowHeight * CGFloat(settings.count - 1 - index)
            let label = NSTextField(labelWithString: setting.label)
            label.alignment = .right
            label.frame = NSRect(x: 0, y: y + 3, width: 250, height: 17)
            let field = NSTextField(string: DiagnosisReport.number(setting.value, digits: 6))
            field.alignment = .right
            field.frame = NSRect(x: 256, y: y, width: 80, height: 22)
            accessory.addSubview(label)
            accessory.addSubview(field)
            fields.append(field)
        }
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            for (setting, field) in zip(settings, fields) {
                // (what is not a number, or is out of range, leaves the setting as it was)
                if let value = field.typedNumber, setting.range.contains(value) { setting.apply(value) }
            }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }
}

// MARK: - Numbers

@objcMembers
class NumberSetDiagnose: Diagnose {

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.numbersetdiagnose.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }

    /// The Number Set tool whose samples are diagnosed: the one connected to the inlet, or the
    /// one behind the Number Set Summary tool connected to it.
    var source: NumberSet? {
        for connection in analysis.arrows where connection.to === self {
            if let numbers = connection.from as? NumberSet { return numbers }
            if let numbers = (connection.from as? NumberSetSummary)?.source { return numbers }
        }
        return nil
    }

    override var connectionProblems: [String] {
        if source != nil { return [] }
        return [connectedTool is NumberSetSummary ? "The Number Set Summary tool it is connected to has no Number Set tool."
                                                  : "No Number Set tool (or Number Set Summary tool) is connected to its sky blue circle inlet."]
    }

    override var hasSamples: Bool {
        return !(source?.traces.isEmpty ?? true)
    }

    override var settingsExplanation: String {
        return "This tool examines the post-burnin samples of each parameter sampled by MCMC. It applies statistics to determine if the MCMC is converging to and exploring the posterior distribution of the parameters sufficiently well to make solid inferences. Specifically, it calculates the effective sample size (ESS) of each parameter, which is the number of independent samples the MCMC samples are worth. It also calculates the potential scale reduction factor (PSRF), which compares the variance within MCMC runs to the variance of all the samples combined. When the PSRF is near one the runs agree. Finally, the Geweke statistic compares the samples from the start of a run to the samples from its end. The diagnosis is revealed by the magnifying glass on the tool."
    }

    override func diagnosisJob() -> () -> DiagnosisReport {
        let source = self.source
        let samples = source?.passedTraces ?? []
        let burnin = source?.burninFraction ?? 0
        let isConnected = source != nil
        let minimumESS = self.minimumESS, maximumScaleReduction = self.maximumScaleReduction, maximumGeweke = self.maximumGeweke
        let thresholds = thresholdsLine
        return {
            NumberSetDiagnose.report(samples: samples, burninFraction: burnin, isConnected: isConnected, minimumESS: minimumESS,
                                     maximumScaleReduction: maximumScaleReduction, maximumGeweke: maximumGeweke, thresholds: thresholds)
        }
    }

    /// Work out the diagnosis of the samples of some parameters. Nothing of a tool is touched: this can run on any thread.
    static func report(samples: [ParameterTrace], burninFraction: Double, isConnected: Bool = true, minimumESS: Double = 200,
                       maximumScaleReduction: Double = 1.05, maximumGeweke: Double = 2.58, thresholds: String = "") -> DiagnosisReport {
        var report = DiagnosisReport()
        guard isConnected else {
            report.headline = "Connect a Number Set tool, or the tool that summarizes one, to this tool."
            return report
        }
        let traces = samples.map { $0.discardingBurnin(burninFraction) }.filter { !$0.values.isEmpty }
        guard !traces.isEmpty else {
            report.headline = "The Number Set tool has no samples yet."
            return report
        }
        let severalRuns = traces.contains { $0.runs.count > 1 }
        report.columns = [DiagnosisReport.Column(id: "name", title: "Parameter"),
                          DiagnosisReport.Column(id: "ess", title: "ESS", tip: "The effective sample size: how many independent samples the chain is worth, over all runs.")]
        if severalRuns {
            report.columns.append(DiagnosisReport.Column(id: "runess", title: "Least ESS of a run", tip: "The effective sample size of the run that has the smallest."))
            report.columns.append(DiagnosisReport.Column(id: "rhat", title: "R̂ of runs", tip: "The potential scale reduction factor between the runs: near 1 when the runs sample the same distribution."))
        }
        report.columns.append(DiagnosisReport.Column(id: "split", title: "Split R̂", tip: "The potential scale reduction factor between the halves of the runs: near 1 when the chain samples the same distribution from start to end."))
        report.columns.append(DiagnosisReport.Column(id: "geweke", title: "Geweke z", tip: "The mean of the first tenth of a run less that of its last half, in standard errors. (Of the run in which it is furthest from zero.)"))
        report.columns.append(DiagnosisReport.Column(id: "verdict", title: "Cause for doubt"))

        var doubtful = 0, judged = 0
        var smallest: (name: String, value: Double)?
        var largest: (name: String, value: Double)?
        for trace in traces {
            let runs = trace.runs.filter { !$0.isEmpty }
            var cells = [DiagnosisReport.Cell(text: trace.name)]
            if ConvergenceMeasures.isConstant(trace.values) {
                // (a quantity that never changed: there is nothing to judge)
                cells += Array(repeating: DiagnosisReport.Cell(text: "–"), count: report.columns.count - 2)
                cells.append(DiagnosisReport.Cell(text: "(does not vary)"))
                report.rows.append(cells)
                continue
            }
            judged += 1
            let size = trace.effectiveSampleSize
            let leastOfRun = runs.map { ParameterTrace.effectiveSampleSize(of: $0) }.min() ?? .nan
            let between = trace.potentialScaleReduction
            let split = ConvergenceMeasures.splitScaleReduction(of: runs)
            let deviate = ConvergenceMeasures.worstGeweke(of: runs)
            var causes: [String] = []
            if size < minimumESS { causes.append("few independent samples") }
            if between > maximumScaleReduction { causes.append("the runs disagree") }
            if split > maximumScaleReduction { causes.append("the halves of a run disagree") }
            if abs(deviate) > maximumGeweke { causes.append("the start of a run differs from its end") }
            cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(size), flagged: size < minimumESS))
            if severalRuns {
                cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(leastOfRun)))
                cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(between, digits: 4), flagged: between > maximumScaleReduction))
            }
            cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(split, digits: 4), flagged: split > maximumScaleReduction))
            cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(deviate), flagged: abs(deviate) > maximumGeweke))
            cells.append(DiagnosisReport.Cell(text: causes.joined(separator: "; "), flagged: !causes.isEmpty))
            report.rows.append(cells)
            if !causes.isEmpty { doubtful += 1 }
            if smallest == nil || size < smallest!.value { smallest = (trace.name, size) }
            let agreement = [between, split].filter { !$0.isNaN }.max() ?? .nan
            if !agreement.isNaN, largest == nil || agreement > largest!.value { largest = (trace.name, agreement) }
        }

        let used = traces.first?.values.count ?? 0
        let sampled = samples.first?.values.count ?? 0
        let runs = traces.first?.runs.count ?? 1
        if judged == 0 {
            report.verdict = .none
            report.headline = "None of the parameters varies: there is nothing to judge."
        } else if doubtful == 0 {
            report.verdict = .sound
            report.headline = judged == 1 ? "No sign of trouble in the parameter." : "No sign of trouble in any of the \(judged) parameters."
        } else {
            report.verdict = .doubtful
            report.headline = "\(doubtful) of \(judged) \(judged == 1 ? "parameter gives" : "parameters give") cause for doubt."
        }
        report.lines.append("From \(used) of \(sampled) samples in \(runs) \(runs == 1 ? "run" : "runs"): the first \(String(format: "%.0f", burninFraction * 100))% of each run is left out as burn-in (set in the Number Set tool).")
        if let smallest = smallest {
            report.lines.append("\(smallest.value < minimumESS ? DiagnosisReport.mark : "")Smallest ESS: \(DiagnosisReport.number(smallest.value)) (\(smallest.name)).")
            report.measures["smallestESS"] = smallest.value
        }
        if let largest = largest {
            report.lines.append("\(largest.value > maximumScaleReduction ? DiagnosisReport.mark : "")Largest scale reduction factor: \(DiagnosisReport.number(largest.value, digits: 4)) (\(largest.name)).")
            report.measures["largestScaleReduction"] = largest.value
        }
        if runs == 1 {
            report.lines.append("With a single run, whether runs agree cannot be judged: two or more runs (set in the MCMC Tool) make a stronger check.")
        }
        if !thresholds.isEmpty { report.lines.append(thresholds) }
        report.lines.append(Diagnose.caution)
        report.measures["doubtful"] = Double(doubtful)
        report.measures["judged"] = Double(judged)
        return report
    }
}

// MARK: - Trees

@objcMembers
class TreeSetDiagnose: Diagnose {

    /// An average standard deviation of the frequencies of the groups, between runs, above this gives cause for doubt.
    var maximumDeviation: Double = 0.01 { didSet { settingsDidChange() } }
    /// Groups rarer than this in every run are left out of the comparison of the runs.
    var minimumFrequency: Double = 0.10 { didSet { settingsDidChange() } }

    /// A standard deviation of the frequency of one group above this is shown in red.
    static let deviationOfConcern = 0.05

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.treesetdiagnose.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treeDiagnosis)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        inlets = Connector.withTreeDiagnosis(inlets)
        if aDecoder.containsValue(forKey: "maximumDeviation") {
            maximumDeviation = aDecoder.decodeDouble(forKey: "maximumDeviation")
            minimumFrequency = aDecoder.decodeDouble(forKey: "minimumFrequency")
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(maximumDeviation, forKey: "maximumDeviation")
        coder.encode(minimumFrequency, forKey: "minimumFrequency")
    }

    /// The Tree Set tool whose trees are diagnosed: the one connected to the inlet, or the one
    /// behind the Tree Set Summary tool connected to it.
    var source: TreeSet? {
        for connection in analysis.arrows where connection.to === self {
            if let trees = connection.from as? TreeSet { return trees }
            if let trees = (connection.from as? TreeSetSummary)?.source { return trees }
        }
        return nil
    }

    override var connectionProblems: [String] {
        if source != nil { return [] }
        return [connectedTool is TreeSetSummary ? "The Tree Set Summary tool it is connected to has no Tree Set tool."
                                                : "No Tree Set tool (or Tree Set Summary tool) is connected to its vermilion circle inlet."]
    }

    override var hasSamples: Bool {
        return !(source?.trees.isEmpty ?? true)
    }

    override var settings: [Setting] {
        return super.settings + [
            Setting(label: "Largest average deviation of frequencies:", value: maximumDeviation, range: 0.0001...1) { [weak self] in self?.maximumDeviation = $0 },
            Setting(label: "Rarest group that is compared:", value: minimumFrequency, range: 0...0.5) { [weak self] in self?.minimumFrequency = $0 },
        ]
    }

    override var settingsExplanation: String {
        return "This tool examines the post-burnin trees sampled by MCMC. It applies statistics to determine if the MCMC is converging to and exploring the posterior distribution of trees sufficiently well to make solid inferences. Specifically, it examines the frequencies with which clades are found, ideally the same clade from different MCMC runs, calculating the average standard deviation of those frequencies (ASDSF). When the ASDSF is near zero the runs agree. If there is only a single MCMC run, the clade frequencies from the first half of the run are compared to those from the second half. The effective sample size (ESS) of clades is also calculated, as is the ESS of the trees as a whole, which is based on the distances between the sampled trees. The tree length parameter is evaluated as a normal parameter (see the Number Set Diagnostic Tool). The diagnosis is revealed by the magnifying glass on the tool."
    }

    override func diagnosisJob() -> () -> DiagnosisReport {
        let source = self.source
        let runs = source?.summarizedRuns ?? []
        let sampled = source?.trees.count ?? 0
        let burnin = source?.burninFraction ?? 0
        let rooted = source?.keepsRootOfTrees ?? false
        let isConnected = source != nil
        let minimumESS = self.minimumESS, maximumScaleReduction = self.maximumScaleReduction, maximumGeweke = self.maximumGeweke
        let maximumDeviation = self.maximumDeviation, minimumFrequency = self.minimumFrequency
        let thresholds = thresholdsLine
        return {
            TreeSetDiagnose.report(runs: runs, sampled: sampled, burninFraction: burnin, rooted: rooted, isConnected: isConnected,
                                   minimumESS: minimumESS, maximumScaleReduction: maximumScaleReduction, maximumGeweke: maximumGeweke,
                                   maximumDeviation: maximumDeviation, minimumFrequency: minimumFrequency, thresholds: thresholds)
        }
    }

    /// The effective sample size of the trees of a run: that of how far each tree is (how many
    /// groups differ) from one tree of the run, for up to ten such trees spread over the run;
    /// the median of those.
    static func topologicalESS(of trees: [Set<Int>]) -> Double {
        guard trees.count > 3 else { return Double(trees.count) }
        let focalCount = min(10, trees.count)
        var sizes: [Double] = []
        for k in 0..<focalCount {
            let focal = trees[(k * trees.count) / focalCount + trees.count / (2 * focalCount)]
            let distances = trees.map { Double($0.count + focal.count - 2 * $0.intersection(focal).count) }
            // (every tree as far from this one as every other: one topology was sampled, or all are apart alike)
            if ConvergenceMeasures.isConstant(distances) { continue }
            sizes.append(ParameterTrace.effectiveSampleSize(of: distances))
        }
        guard !sizes.isEmpty else { return Double(trees.count) }
        sizes.sort()
        return sizes.count % 2 == 1 ? sizes[sizes.count / 2] : (sizes[sizes.count / 2 - 1] + sizes[sizes.count / 2]) / 2
    }

    /// Work out the diagnosis of the trees of some runs (without their burn-in). Nothing of a
    /// tool is touched: this can run on any thread.
    static func report(runs given: [[Tree]], sampled: Int, burninFraction: Double, rooted: Bool = false, isConnected: Bool = true,
                       minimumESS: Double = 200, maximumScaleReduction: Double = 1.05, maximumGeweke: Double = 2.58,
                       maximumDeviation: Double = 0.01, minimumFrequency: Double = 0.10, thresholds: String = "") -> DiagnosisReport {
        var report = DiagnosisReport()
        guard isConnected else {
            report.headline = "Connect a Tree Set tool, or the tool that summarizes one, to this tool."
            return report
        }
        guard let first = given.first(where: { !$0.isEmpty })?.first else {
            report.headline = "The Tree Set tool has no trees of a chain yet."
            return report
        }
        let taxa = first.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted()
        guard taxa.count >= 4 else {
            report.headline = "Trees of fewer than four taxa are all alike: there is nothing to judge."
            return report
        }
        let all = Set(taxa)

        // every tree as the numbers of its groups, and its length; run by run
        var numberOfGroup: [Set<String>: Int] = [:]
        var groups: [Set<String>] = []
        var topologies: [[Set<Int>]] = []
        var weights: [[Double]] = []
        var lengths: [[Double]] = []
        for run in given {
            var topologiesOfRun: [Set<Int>] = []
            var weightsOfRun: [Double] = []
            var lengthsOfRun: [Double] = []
            for tree in run {
                guard let found = CredibleSetOfTrees.groups(of: tree, all: all, reference: taxa[0], rooted: rooted) else { continue }
                var numbers = Set<Int>()
                for group in found {
                    if let number = numberOfGroup[group] {
                        numbers.insert(number)
                    } else {
                        numberOfGroup[group] = groups.count
                        numbers.insert(groups.count)
                        groups.append(group)
                    }
                }
                topologiesOfRun.append(numbers)
                weightsOfRun.append(max(tree.weight, 0))
                lengthsOfRun.append(tree.tSequence.reduce(0) { $0 + ($1.ancestor == nil ? 0 : $1.branchLength) })
            }
            if !topologiesOfRun.isEmpty {
                topologies.append(topologiesOfRun)
                weights.append(weightsOfRun)
                lengths.append(lengthsOfRun)
            }
        }
        let treeCount = topologies.reduce(0) { $0 + $1.count }
        guard treeCount >= 4 else {
            report.headline = "There are too few trees to judge."
            return report
        }

        // the parts that are compared: the runs, or with one run its two halves
        let severalRuns = topologies.count > 1
        var parts: [(topologies: [Set<Int>], weights: [Double])] = []
        if severalRuns {
            parts = zip(topologies, weights).map { ($0, $1) }
        } else {
            let half = topologies[0].count / 2
            parts = [(Array(topologies[0].prefix(half)), Array(weights[0].prefix(half))),
                     (Array(topologies[0].suffix(half)), Array(weights[0].suffix(half)))]
        }
        let partNames = severalRuns ? parts.indices.map { "Run \($0 + 1)" } : ["First half", "Second half"]

        // how often each group is found in each part, and over all
        var frequencies = Array(repeating: Array(repeating: 0.0, count: parts.count), count: groups.count)
        for (p, part) in parts.enumerated() {
            let total = part.weights.reduce(0, +)
            guard total > 0 else { continue }
            for (topology, weight) in zip(part.topologies, part.weights) {
                for group in topology { frequencies[group][p] += weight / total }
            }
        }
        var overall = Array(repeating: 0.0, count: groups.count)
        let totalWeight = weights.reduce(0) { $0 + $1.reduce(0, +) }
        if totalWeight > 0 {
            for (run, runWeights) in zip(topologies, weights) {
                for (topology, weight) in zip(run, runWeights) {
                    for group in topology { overall[group] += weight / totalWeight }
                }
            }
        }
        func deviation(_ values: [Double]) -> Double {
            guard values.count > 1 else { return .nan }
            let mean = values.reduce(0, +) / Double(values.count)
            return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)).squareRoot()
        }
        // (a group counts if it is frequent enough in some part)
        let compared = groups.indices.filter { (frequencies[$0].max() ?? 0) >= minimumFrequency }
        let deviations = compared.map { deviation(frequencies[$0]) }
        let average = deviations.isEmpty ? Double.nan : deviations.reduce(0, +) / Double(deviations.count)
        let greatest = deviations.max() ?? .nan

        // the effective sample sizes: of the trees, and of each group (of whether a tree has it)
        let topological = topologies.reduce(0) { $0 + topologicalESS(of: $1) }
        func sizeOfGroup(_ group: Int) -> Double {
            // (a run in which every tree has the group, or none has: it says nothing of how the chain mixes)
            let sizes: [Double] = topologies.compactMap { run in
                let has = run.map { $0.contains(group) ? 1.0 : 0.0 }
                return ConvergenceMeasures.isConstant(has) ? nil : ParameterTrace.effectiveSampleSize(of: has)
            }
            return sizes.isEmpty ? .nan : sizes.reduce(0, +)
        }

        // the table: a line for each group that is compared, the most frequent first
        report.columns = [DiagnosisReport.Column(id: "name", title: rooted ? "Clade" : "Group of taxa",
                                                 tip: rooted ? "The taxa of a clade." : "The taxa on one side of a branch (the side with fewer taxa)."),
                          DiagnosisReport.Column(id: "frequency", title: "Frequency", tip: "The share of all the trees that have the group.")]
        for name in partNames { report.columns.append(DiagnosisReport.Column(id: name, title: name, tip: "The share of the trees of this part that have the group.")) }
        report.columns.append(DiagnosisReport.Column(id: "sd", title: "SD", tip: "The standard deviation of those frequencies: near zero when the parts agree."))
        report.columns.append(DiagnosisReport.Column(id: "ess", title: "ESS", tip: "The effective sample size of the group: how many independent samples of whether a tree has it the chain is worth."))
        var groupsInDoubt = 0
        func label(_ group: Int) -> String {
            let side = (!rooted && groups[group].count * 2 > all.count) ? all.subtracting(groups[group]) : groups[group]
            return side.sorted().joined(separator: ", ")
        }
        // (groups that are as frequent, by their names: the same order each time)
        let order = compared.sorted { abs(overall[$0] - overall[$1]) < 1e-12 ? label($0) < label($1) : overall[$0] > overall[$1] }
        var smallestOfGroups = Double.nan
        for group in order {
            let names = label(group)
            let spread = deviation(frequencies[group])
            let size = sizeOfGroup(group)
            let fewSamples = !size.isNaN && size < minimumESS
            let disagree = spread > TreeSetDiagnose.deviationOfConcern
            if !size.isNaN, smallestOfGroups.isNaN || size < smallestOfGroups { smallestOfGroups = size }
            var cells = [DiagnosisReport.Cell(text: names, tip: names),
                         DiagnosisReport.Cell(text: DiagnosisReport.number(overall[group]))]
            for value in frequencies[group] { cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(value))) }
            cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(spread), flagged: disagree))
            cells.append(DiagnosisReport.Cell(text: DiagnosisReport.number(size), flagged: fewSamples))
            report.rows.append(cells)
            if fewSamples || disagree { groupsInDoubt += 1 }
        }

        // the length of the tree, as a parameter
        var lengthLine: String?
        var lengthInDoubt = false
        if !ConvergenceMeasures.isConstant(lengths.flatMap { $0 }) {
            let trace = ParameterTrace(name: "tree length", runs: lengths)
            let size = trace.effectiveSampleSize
            let agreement = [trace.potentialScaleReduction, ConvergenceMeasures.splitScaleReduction(of: lengths)].filter { !$0.isNaN }.max() ?? .nan
            let deviate = ConvergenceMeasures.worstGeweke(of: lengths)
            lengthInDoubt = size < minimumESS || agreement > maximumScaleReduction || abs(deviate) > maximumGeweke
            lengthLine = "\(lengthInDoubt ? DiagnosisReport.mark : "")Length of the tree: ESS \(DiagnosisReport.number(size)), scale reduction factor \(DiagnosisReport.number(agreement, digits: 4)), Geweke deviate \(DiagnosisReport.number(deviate))."
            report.measures["treeLengthESS"] = size
        }

        let distinct = Set(topologies.flatMap { $0 }).count
        let between = severalRuns ? "the \(parts.count) runs" : "the two halves of the run"
        let deviationInDoubt = average > maximumDeviation
        let sizeInDoubt = topological < minimumESS
        var causes: [String] = []
        if deviationInDoubt { causes.append(severalRuns ? "the runs disagree on the groups" : "the halves of the run disagree on the groups") }
        if sizeInDoubt { causes.append("few independent trees") }
        if lengthInDoubt { causes.append("the length of the tree") }
        if groupsInDoubt > 0 { causes.append("\(groupsInDoubt) of \(order.count) \(order.count == 1 ? "group" : "groups")") }
        if distinct == 1 {
            // (every tree alike: the data may settle the tree, or the chain may never have moved)
            report.verdict = lengthInDoubt ? .doubtful : .none
            report.headline = "Every tree has the same topology: whether the chain moved among trees cannot be judged."
        } else if causes.isEmpty {
            report.verdict = .sound
            report.headline = "No sign of trouble in the trees."
        } else {
            report.verdict = .doubtful
            report.headline = "Cause for doubt: \(causes.joined(separator: "; "))."
        }
        report.lines.append("From \(treeCount) of \(sampled) trees in \(topologies.count) \(topologies.count == 1 ? "run" : "runs"): the first \(String(format: "%.0f", burninFraction * 100))% of each run is left out as burn-in (set in the Tree Set tool). \(distinct) distinct \(distinct == 1 ? "topology" : "topologies"); the trees are compared \(rooted ? "with" : "without") their roots.")
        if !average.isNaN {
            report.lines.append("\(deviationInDoubt ? DiagnosisReport.mark : "")Average standard deviation of the frequencies of the groups (ASDSF) between \(between): \(DiagnosisReport.number(average)); the largest is \(DiagnosisReport.number(greatest)). (Of the \(compared.count) \(compared.count == 1 ? "group" : "groups") with a frequency of \(DiagnosisReport.number(minimumFrequency)) or more in one of them.)")
            report.measures["averageDeviation"] = average
            report.measures["largestDeviation"] = greatest
        }
        if distinct > 1 {
            report.lines.append("\(sizeInDoubt ? DiagnosisReport.mark : "")ESS of the trees (from how far each is from trees of the sample): \(DiagnosisReport.number(topological)).\(smallestOfGroups.isNaN ? "" : " Smallest ESS of a group: \(DiagnosisReport.number(smallestOfGroups)).")")
            report.measures["topologicalESS"] = topological
        }
        if let lengthLine = lengthLine { report.lines.append(lengthLine) }
        if !severalRuns {
            report.lines.append("With a single run, its two halves are compared: two or more runs (set in the MCMC Tool) make a stronger check.")
        }
        if !thresholds.isEmpty {
            report.lines.append(thresholds + " Also an ASDSF above \(DiagnosisReport.number(maximumDeviation)), and a standard deviation of one group above \(DiagnosisReport.number(TreeSetDiagnose.deviationOfConcern)).")
        }
        report.lines.append(Diagnose.caution)
        report.measures["distinct"] = Double(distinct)
        report.measures["groupsInDoubt"] = Double(groupsInDoubt)
        return report
    }
}

// MARK: - The window

/// Shows the diagnosis of a Diagnose tool: the verdict, what is said of the samples as a whole,
/// and the table. It follows the samples as a chain runs.
class DiagnosisWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: Diagnose
    let table = NSTableView()
    let headlineLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    private(set) var report = DiagnosisReport()

    init(tool: Diagnose) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 320)
        super.init(window: window)

        headlineLabel.font = NSFont.boldSystemFont(ofSize: 14)
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.maximumNumberOfLines = 3
        headlineLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.textColor = .labelColor
        detailLabel.isSelectable = true
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        copyButton.target = self
        copyButton.action = #selector(copyReport(_:))
        copyButton.toolTip = "Copy the diagnosis, to paste into a spreadsheet or a document"
        exportButton.target = self
        exportButton.action = #selector(exportReport(_:))
        exportButton.toolTip = "Save the diagnosis as a text file with tabs between the columns of its table"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [headlineLabel, detailLabel, scrollView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [headlineLabel, detailLabel, scrollView, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()

        // the samples and the burn-in belong to the set, and the thresholds to this tool: follow both
        NotificationCenter.default.addObserver(self, selector: #selector(sourceMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("DiagnosisWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Works the diagnosis out in the background while a chain runs, as often as it can be kept up with.
    private(set) lazy var refresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.makeJob = { [weak self] in
            guard let self = self, self.window?.isVisible == true else { return nil }
            let job = self.tool.diagnosisJob()
            return {
                let report = job()
                return { [weak self] in self?.show(report) }
            }
        }
        return refresher
    }()

    @objc private func sourceMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        refresher.request()
    }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
    }

    /// Work the diagnosis out now, and show it.
    @objc func reload() {
        show(tool.diagnose())
    }

    private func show(_ report: DiagnosisReport) {
        self.report = report
        if table.tableColumns.map({ $0.identifier.rawValue }) != report.columns.map({ $0.id }) {
            for tableColumn in table.tableColumns { table.removeTableColumn(tableColumn) }
            for (index, column) in report.columns.enumerated() {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                tableColumn.title = column.title
                tableColumn.width = index == 0 ? 220 : (column.id == "verdict" ? 240 : 90)
                tableColumn.minWidth = 50
                tableColumn.resizingMask = [.autoresizingMask, .userResizingMask]
                if index > 0 && column.id != "verdict" { tableColumn.headerCell.alignment = .right }
                if !column.tip.isEmpty { tableColumn.headerToolTip = column.tip }
                table.addTableColumn(tableColumn)
            }
        }
        table.reloadData()
        headlineLabel.stringValue = report.headline
        switch report.verdict {
        case .none: headlineLabel.textColor = .labelColor
        case .sound: headlineLabel.textColor = .systemGreen
        case .doubtful: headlineLabel.textColor = .systemRed
        }
        detailLabel.stringValue = report.lines.joined(separator: "\n")
        detailLabel.isHidden = report.lines.isEmpty
        copyButton.isEnabled = !report.rows.isEmpty
        exportButton.isEnabled = !report.rows.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return report.rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < report.rows.count,
              let index = report.columns.firstIndex(where: { $0.id == id }), index < report.rows[row].count else { return nil }
        let cell = report.rows[row][index]
        let field = NSTextField(labelWithString: cell.text)
        field.alignment = (index == 0 || id == "verdict") ? .left : .right
        field.lineBreakMode = .byTruncatingTail
        if cell.flagged { field.textColor = .systemRed }
        if !cell.tip.isEmpty { field.toolTip = cell.tip }
        return field
    }

    @objc func copyReport(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report.text, forType: .string)
    }

    @objc func exportReport(_ sender: Any?) {
        guard let window = self.window else { return }
        let text = report.text
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "diagnosis.tsv"
        panel.allowedContentTypes = [UTType.tabSeparatedText, UTType.plainText]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert.runInfoAlert(message: "The diagnosis could not be saved.", infoText: error.localizedDescription)
            }
        }
    }
}


// MARK: - Compare Trees: the distances
//
// The Compare Trees tool says how far the trees it is given are from each other. The trees
// come through its vermilion triangle inlet, from any tools that have trees. The distances are worked out in
// the program itself (PAUP* and RevBayes are not needed), when the window of the tool is shown.
//
// A new kind of distance is a new case of TreeDistanceMeasure: its name, what is said of it,
// what it needs of the trees, how its numbers are written, and how it is worked out. The window
// has the measures in a menu, and makes nothing else of which measure is chosen.

/// A kind of distance between two trees. (The numbers of the cases are saved with the tool: a
/// new measure is given a new number, and the old numbers are left as they are.)
enum TreeDistanceMeasure: Int, CaseIterable {
    case robinsonFoulds = 0
    case normalizedRobinsonFoulds = 1
    case matchingSplit = 2
    case clusteringInformation = 3
    case quartet = 4
    case pathDifference = 5
    case weightedRobinsonFoulds = 6
    case branchScore = 7
    case pathLengthDifference = 8

    /// The name of the measure, as in the menu of the window.
    var title: String {
        switch self {
        case .robinsonFoulds: return "Robinson–Foulds"
        case .normalizedRobinsonFoulds: return "Normalized Robinson–Foulds"
        case .matchingSplit: return "Matching split"
        case .clusteringInformation: return "Clustering information"
        case .quartet: return "Quartet"
        case .pathDifference: return "Path difference"
        case .weightedRobinsonFoulds: return "Weighted Robinson–Foulds"
        case .branchScore: return "Branch score"
        case .pathLengthDifference: return "Path length difference"
        }
    }

    /// What is said of the measure, under the menu.
    var explanation: String {
        switch self {
        case .robinsonFoulds:
            return "The number of groups of taxa that are in one tree but not in the other. Two trees with the same branching are at distance 0. The lengths of the branches are not used."
        case .normalizedRobinsonFoulds:
            return "The Robinson–Foulds distance, divided by the largest value it can have for trees on these taxa. It is 0 for two trees with the same branching and 1 for two fully resolved trees with no group in common. The lengths of the branches are not used."
        case .matchingSplit:
            return "Each group of one tree is paired with a group of the other, so that the paired groups differ in as few taxa as possible. The distance is the number of taxa by which the paired groups differ, added up over the pairs. Unlike the Robinson–Foulds distance, it is small when one taxon is in another place and the rest of the tree is the same. The lengths of the branches are not used. (Bogdanowicz and Giaro, 2012.)"
        case .clusteringInformation:
            return "Each group of one tree is paired with a group of the other, so that the paired groups have as much information in common as possible. The distance is the information, in bits, that the groups of the two trees do not have in common. The lengths of the branches are not used. (Smith, 2020.)"
        case .quartet:
            return "The number of sets of four taxa that are joined differently in the two trees. The lengths of the branches and the place of the root are not used. (Estabrook, McMorris and Meacham, 1985.)"
        case .pathDifference:
            return "For each pair of taxa, the number of branches between them is counted in both trees. The distance is the square root of the sum of the squared differences. The lengths of the branches and the place of the root are not used. (Steel and Penny, 1993.)"
        case .weightedRobinsonFoulds:
            return "The smallest amount by which the branches must be lengthened or shortened to change one tree into the other. A branch that is in both trees is changed to its length in the other tree. A branch that is in only one tree is shortened to nothing, and a branch that is in only the other tree is grown to its whole length. The distance is the sum of these changes. (Robinson and Foulds, 1979.)"
        case .branchScore:
            return "Like the weighted Robinson–Foulds distance, but the change in the length of each branch is squared. The distance is the square root of the sum of the squared changes, so a few large changes count for more than many small ones. (Kuhner and Felsenstein, 1994.)"
        case .pathLengthDifference:
            return "For each pair of taxa, the lengths of the branches between them are added up in both trees. The distance is the square root of the sum of the squared differences. The place of the root is not used."
        }
    }

    /// Whether the measure is of the lengths of the branches (such a measure cannot be worked
    /// out for a tree that has none).
    var needsBranchLengths: Bool {
        switch self {
        case .weightedRobinsonFoulds, .branchScore, .pathLengthDifference: return true
        default: return false
        }
    }

    /// Whether it makes a difference to the measure where the root of a tree is.
    var usesRoot: Bool {
        switch self {
        case .quartet, .pathDifference, .pathLengthDifference: return false
        default: return true
        }
    }

    /// Whether the distances are whole numbers.
    var isCount: Bool {
        switch self {
        case .robinsonFoulds, .matchingSplit, .quartet: return true
        default: return false
        }
    }

    /// A distance, as it is written in the table.
    func text(_ value: Double) -> String {
        if isCount { return String(Int(value.rounded())) }
        if value == 0 { return "0" }
        if self == .normalizedRobinsonFoulds { return String(format: "%.3f", value) }
        return abs(value) >= 10000 ? String(format: "%.0f", value) : String(format: "%.4g", value)
    }
}

/// What is worked out of one tree, once, for the distances to the other trees: its taxa in
/// order, its groups as sets of bits, the lengths of its branches, and how far each two taxa are.
struct TreeShape {
    /// The names of the taxa, in order: a taxon is known by its place here.
    let names: [String]
    var count: Int { return names.count }
    /// The groups of the tree with two taxa or more: a bit for each taxon. (Of an unrooted tree,
    /// the side of each branch that does not have the first taxon.)
    private(set) var groups: [[UInt64]] = []
    private(set) var sizes: [Int] = []
    /// The length of every branch, by its group; those to the tips too.
    private(set) var lengths: [[UInt64]: Double] = [:]
    /// The number of branches between each two taxa, and the lengths of those branches added up.
    private(set) var steps: [Double]
    private(set) var paths: [Double]
    let hasLengths: Bool

    init(tree: Tree, rooted: Bool, withPaths: Bool = true) {
        let nodes = tree.tSequence          // descendants before ancestors
        names = Set(nodes.filter { $0.isLeaf }.map { $0.name }).sorted()
        let n = names.count
        hasLengths = tree.hasBranchLengths
        var steps = Array(repeating: 0.0, count: withPaths ? n * n : 0)
        var paths = Array(repeating: 0.0, count: withPaths ? n * n : 0)
        defer { self.steps = steps; self.paths = paths }
        self.steps = []
        self.paths = []
        var place: [String: Int] = [:]
        for (index, name) in names.enumerated() { place[name] = index }
        let words = (n + 63) / 64
        var below: [ObjectIdentifier: [Int]] = [:]
        var seen = Set<[UInt64]>()
        for node in nodes {
            let members = node.isLeaf ? [place[node.name] ?? 0] : node.descendants.flatMap { below[ObjectIdentifier($0)] ?? [] }
            below[ObjectIdentifier(node)] = members
            guard let ancestor = node.ancestor else { continue }
            var inside = Array(repeating: false, count: n)
            for member in members { inside[member] = true }
            // a root with two branches is no node of the unrooted tree: its two branches are one
            let isSecondOfTwoAtRoot = ancestor.ancestor == nil && ancestor.descendants.count == 2 && ancestor.descendants.last === node
            let step: Double = isSecondOfTwoAtRoot ? 0 : 1
            if withPaths {
                let length = node.branchLength
                let outside = (0..<n).filter { !inside[$0] }
                steps.withUnsafeMutableBufferPointer { steps in
                    paths.withUnsafeMutableBufferPointer { paths in
                        for i in members {
                            for j in outside {
                                steps[i * n + j] += step; steps[j * n + i] += step
                                paths[i * n + j] += length; paths[j * n + i] += length
                            }
                        }
                    }
                }
            }
            let otherSide = !rooted && n > 0 && inside[0]
            var bits = Array(repeating: UInt64(0), count: words)
            var size = 0
            for j in 0..<n where inside[j] != otherSide { bits[j / 64] |= UInt64(1) << UInt64(j % 64); size += 1 }
            lengths[bits, default: 0] += node.branchLength
            let isGroup = rooted ? (size >= 2 && size < n) : (size >= 2 && size <= n - 2)
            if isGroup && seen.insert(bits).inserted { groups.append(bits); sizes.append(size) }
        }
    }

    /// How many taxa two groups have in common.
    static func common(_ a: [UInt64], _ b: [UInt64]) -> Int {
        var count = 0
        for index in a.indices { count += (a[index] & b[index]).nonzeroBitCount }
        return count
    }

    /// How each four taxa are joined: 1, 2 or 3 for the three ways, 0 if the tree does not say.
    /// (The two taxa that are together are the two that are nearest, with their two fellows.)
    func quartets() -> [UInt8] {
        let n = count
        var states: [UInt8] = []
        guard n >= 4 else { return states }
        states.reserveCapacity(n * (n - 1) * (n - 2) * (n - 3) / 24)
        steps.withUnsafeBufferPointer { d in
            for i in 0..<(n - 3) {
                for j in (i + 1)..<(n - 2) {
                    for k in (j + 1)..<(n - 1) {
                        for l in (k + 1)..<n {
                            let first = d[i * n + j] + d[k * n + l]
                            let second = d[i * n + k] + d[j * n + l]
                            let third = d[i * n + l] + d[j * n + k]
                            if first < second && first < third { states.append(1) }
                            else if second < first && second < third { states.append(2) }
                            else if third < first && third < second { states.append(3) }
                            else { states.append(0) }
                        }
                    }
                }
            }
        }
        return states
    }

    /// The matching split distance (of rooted trees, the matching cluster distance): the groups
    /// are paired at the least cost; a group that is left over is paired with no group at all.
    func matchingDistance(to other: TreeShape, rooted: Bool) -> Double {
        let n = count
        func alone(_ size: Int) -> Double { return Double(rooted ? size : min(size, n - size)) }
        let m = max(groups.count, other.groups.count)
        var cost = Array(repeating: Array(repeating: 0.0, count: m), count: m)
        for i in 0..<m {
            for j in 0..<m {
                if i < groups.count && j < other.groups.count {
                    let differing = sizes[i] + other.sizes[j] - 2 * TreeShape.common(groups[i], other.groups[j])
                    cost[i][j] = Double(rooted ? differing : min(differing, n - differing))
                } else if i < groups.count {
                    cost[i][j] = alone(sizes[i])
                } else if j < other.groups.count {
                    cost[i][j] = alone(other.sizes[j])
                }
            }
        }
        return TreeShape.leastCostOfPairing(cost)
    }

    /// The clustering information distance, in bits.
    func clusteringInformationDistance(to other: TreeShape) -> Double {
        let n = Double(count)
        func part(_ cell: Int, _ row: Int, _ column: Int) -> Double {
            guard cell > 0 else { return 0 }
            return Double(cell) / n * log2(Double(cell) * n / (Double(row) * Double(column)))
        }
        func entropy(_ size: Int) -> Double {
            let p = Double(size) / n
            return -p * log2(p) - (1 - p) * log2(1 - p)
        }
        let own = sizes.reduce(0.0) { $0 + entropy($1) }, others = other.sizes.reduce(0.0) { $0 + entropy($1) }
        let m = max(groups.count, other.groups.count)
        guard m > 0 else { return 0 }
        var cost = Array(repeating: Array(repeating: 0.0, count: m), count: m)
        for i in groups.indices {
            for j in other.groups.indices {
                let a = sizes[i], b = other.sizes[j], both = TreeShape.common(groups[i], other.groups[j])
                let shared = part(both, a, b) + part(a - both, a, count - b) + part(b - both, count - a, b) + part(count - a - b + both, count - a, count - b)
                cost[i][j] = -shared
            }
        }
        let distance = own + others + 2 * TreeShape.leastCostOfPairing(cost)
        return distance < 1e-9 ? 0 : distance
    }

    /// The least cost of pairing each row of a square table with a column of its own.
    static func leastCostOfPairing(_ cost: [[Double]]) -> Double {
        let n = cost.count
        guard n > 0 else { return 0 }
        var u = Array(repeating: 0.0, count: n + 1), v = Array(repeating: 0.0, count: n + 1)
        var rowOf = Array(repeating: 0, count: n + 1), way = Array(repeating: 0, count: n + 1)
        for i in 1...n {
            rowOf[0] = i
            var column = 0
            var least = Array(repeating: Double.infinity, count: n + 1)
            var used = Array(repeating: false, count: n + 1)
            repeat {
                used[column] = true
                let row = rowOf[column]
                var delta = Double.infinity
                var next = 0
                for j in 1...n where !used[j] {
                    let reduced = cost[row - 1][j - 1] - u[row] - v[j]
                    if reduced < least[j] { least[j] = reduced; way[j] = column }
                    if least[j] < delta { delta = least[j]; next = j }
                }
                for j in 0...n {
                    if used[j] { u[rowOf[j]] += delta; v[j] -= delta } else { least[j] -= delta }
                }
                column = next
            } while rowOf[column] != 0
            repeat {
                let previous = way[column]
                rowOf[column] = rowOf[previous]
                column = previous
            } while column != 0
        }
        var total = 0.0
        for j in 1...n { total += cost[rowOf[j] - 1][j - 1] }
        return total
    }
}

/// The distances between some trees, with what is said of them.
struct TreeComparison {

    /// A tree that is compared: what it is called, and the tree.
    struct Entry {
        var label: String
        var tree: Tree
        /// The tool the tree came from (the points of a plot are colored by it).
        var source: String = ""
    }

    var measure: TreeDistanceMeasure = .robinsonFoulds
    var rooted = false
    /// What the trees are called, in order.
    var labels: [String] = []
    /// The tool each tree came from.
    var sources: [String] = []
    /// The distance between each two trees. Nil where there is none: the two are on different taxa.
    var distances: [[Double?]] = []
    /// The largest distance two trees on the taxa of each tree could be at.
    var largest: [Double] = []
    var headline = "Connect tools that have trees to the vermilion triangle inlet, to compare their trees."
    /// What else is said: trees that were left out, trees on other taxa.
    var lines: [String] = []

    /// How many of the trees are different from one another, as the measure sees them.
    private(set) var different = 0
    /// The taxa of each tree in order, and its groups (a bit for each taxon), for saying where
    /// two trees differ.
    private var names: [[String]] = []
    private var patterns: [[[UInt64]]] = []
    private var taxa: [Set<String>] = []

    /// The groups of a tree, by the names of their taxa.
    private func groups(_ tree: Int) -> Set<Set<String>> {
        let names = self.names[tree]
        return Set(patterns[tree].map { bits in
            Set(names.indices.filter { bits[$0 / 64] & (UInt64(1) << UInt64($0 % 64)) != 0 }.map { names[$0] })
        })
    }
    /// Whether each tree has branch lengths.
    private var hasLengths: [Bool] = []
    /// Whether the distances were left out because they would take too long.
    private var tooMuch = false

    /// No more work than this is done for one table (a second or so, on several threads): of the measures
    /// that pair the groups or count the fours, and of those that only add up.
    static var mostWork = 4.0e9
    static var mostQuickWork = 2.0e10
    /// A number that is the same for the same trees and settings (0 if it was not worked out):
    /// what is made of a comparison need not be made again while it stays the same.
    var fingerprint = 0

    init() {}

    /// About how much work the distance between two trees of this many taxa is, and how much
    /// of it is done for one table.
    static func work(of measure: TreeDistanceMeasure, taxa: Double) -> Double {
        switch measure {
        case .robinsonFoulds, .normalizedRobinsonFoulds: return 0
        case .matchingSplit, .clusteringInformation: return taxa * taxa * taxa
        case .quartet: return taxa * taxa * taxa * taxa / 24
        case .pathDifference, .pathLengthDifference: return taxa * taxa
        default: return taxa * 40
        }
    }

    static func most(of measure: TreeDistanceMeasure) -> Double {
        switch measure {
        case .matchingSplit, .clusteringInformation, .quartet: return mostWork
        default: return mostQuickWork
        }
    }

    /// How many trees of this many taxa can be compared by this measure in a reasonable time.
    static func mostTrees(for measure: TreeDistanceMeasure, taxa: Int) -> Int {
        let work = TreeComparison.work(of: measure, taxa: Double(taxa))
        guard work > 0 else { return Int.max }
        // (as many trees as have no more pairs than can be done: n (n + 1) / 2 pairs of n trees)
        return Int((sqrt(8 * most(of: measure) / work + 1) - 1) / 2)
    }

    /// Do a thing for each of a number of things, on as many threads as the machine has to
    /// spare. What is done for one must not touch what is done for another.
    static func forEach(of count: Int, _ body: (Int) -> Void) {
        guard count > 1 else { if count == 1 { body(0) }; return }
        DispatchQueue.concurrentPerform(iterations: count, execute: body)
    }

    /// Make a thing of each of a number of things, on as many threads as there are to spare.
    static func made<T>(of count: Int, _ make: (Int) -> T) -> [T] {
        guard count > 0 else { return [] }
        let made = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { made.deallocate() }
        forEach(of: count) { (made + $0).initialize(to: make($0)) }
        defer { made.deinitialize(count: count) }
        return Array(UnsafeBufferPointer(start: made, count: count))
    }

    init(entries: [Entry], measure: TreeDistanceMeasure, rooted asRooted: Bool, leftOut: Int = 0) {
        self.measure = measure
        self.rooted = asRooted
        // (a measure that makes nothing of the root is worked out the same either way)
        let rooted = asRooted && measure.usesRoot
        let count = entries.count
        let trees = entries.map { $0.tree }
        // the groups of each tree (a tree is only read, so the trees are done side by side)
        let light = TreeComparison.made(of: count) { TreeShape(tree: trees[$0], rooted: rooted, withPaths: false) }

        // the sets of taxa as numbers: two numbers are quicker to compare than two sets of names
        var numberOfTaxa: [[String]: Int] = [:]
        let taxaNumber: [Int] = light.map { shape in
            if let number = numberOfTaxa[shape.names] { return number }
            numberOfTaxa[shape.names] = numberOfTaxa.count
            return numberOfTaxa.count - 1
        }
        // the groups as numbers, a number for each group that any tree has
        var numberOfGroup: [[UInt64]: Int] = [:]
        let numbered: [[Int]] = light.enumerated().map { tree, shape in
            shape.groups.map { group -> Int in
                let key = group + [UInt64(taxaNumber[tree])]
                if let number = numberOfGroup[key] { return number }
                numberOfGroup[key] = numberOfGroup.count
                return numberOfGroup.count - 1
            }.sorted()
        }
        // Trees that are the same need be compared with the others only once: this is so of
        // many trees of a chain, or of a bootstrap. For a measure of the branching pattern,
        // two trees with the same groups are the same; with branch lengths, no two are taken to be.
        let byPattern = !measure.needsBranchLengths
        var unitOf = Array(0..<count)       // which of the different trees each tree is
        var first: [Int] = Array(0..<count) // a tree that is each of the different trees
        if byPattern {
            var unitOfPattern: [[Int]: Int] = [:]
            first = []
            for tree in 0..<count {
                let key = numbered[tree] + [-1 - taxaNumber[tree]]
                if let unit = unitOfPattern[key] { unitOf[tree] = unit; continue }
                unitOfPattern[key] = first.count
                unitOf[tree] = first.count
                first.append(tree)
            }
        }
        let units = first.count
        different = units

        // whether there is too much to do; if so, and there are many trees, fewer are compared
        let mostTaxa = light.map { $0.count }.max() ?? 0
        let pairs = Double(units * (units + 1) / 2)
        tooMuch = pairs * TreeComparison.work(of: measure, taxa: Double(mostTaxa)) > TreeComparison.most(of: measure)
        let affordable = TreeComparison.mostTrees(for: measure, taxa: mostTaxa)
        if tooMuch && count > CompareTrees.fewestTreesPicked && affordable >= CompareTrees.fewestTreesPicked {
            // as many trees, taken evenly, as have no more different trees than can be compared
            var keep = count, kept = Array(0..<count), found = units
            while found > affordable && keep > affordable {
                keep = max(min(keep * affordable / found, keep - 1), affordable)
                kept = CompareTrees.kept(of: count, atMost: keep)
                found = Set(kept.map { unitOf[$0] }).count
            }
            if kept.count < count {
                self = TreeComparison(entries: kept.map { entries[$0] }, measure: measure, rooted: asRooted, leftOut: leftOut + count - kept.count)
                return
            }
        }

        labels = entries.map { $0.label }
        sources = entries.map { $0.source }
        names = light.map { $0.names }
        taxa = light.map { Set($0.names) }
        patterns = light.map { $0.groups }
        hasLengths = light.map { $0.hasLengths }
        largest = light.map { shape in
            // (a tree that is fully resolved has this many groups; so twice as many can differ)
            switch measure {
            case .robinsonFoulds: return Double(2 * max(shape.count - (rooted ? 2 : 3), 0))
            case .normalizedRobinsonFoulds: return shape.count > (rooted ? 2 : 3) ? 1 : 0
            default: return 0       // (nothing is said of the largest distance)
            }
        }

        // what the measure needs of each of the different trees
        let withPaths = measure == .quartet || measure == .pathDifference || measure == .pathLengthDifference
        let shapes: [TreeShape]
        if tooMuch { shapes = [] }
        else if withPaths { shapes = TreeComparison.made(of: units) { TreeShape(tree: trees[first[$0]], rooted: rooted, withPaths: true) } }
        else { shapes = first.map { light[$0] } }
        let quartets: [[UInt8]] = measure == .quartet && !tooMuch ? TreeComparison.made(of: units) { shapes[$0].quartets() } : []
        // the groups of each tree as bits, a bit for each group that any tree has: the groups in
        // one tree and not in another are then counted a word at a time
        let isFoulds = measure == .robinsonFoulds || measure == .normalizedRobinsonFoulds
        let words = max((numberOfGroup.count + 63) / 64, 1)
        var groupBits: [UInt64] = []
        if isFoulds {
            groupBits = Array(repeating: UInt64(0), count: units * words)
            for (unit, tree) in first.enumerated() {
                for number in numbered[tree] { groupBits[unit * words + number / 64] |= UInt64(1) << UInt64(number % 64) }
            }
        }
        // the branches of each tree with their lengths, in the order of a number for each branch
        // that any tree has: the branches of two trees are then gone through side by side
        var numbersOfBranches: [[Int]] = [], lengthsOfBranches: [[Double]] = []
        if (measure == .weightedRobinsonFoulds || measure == .branchScore) && !tooMuch {
            var numberOfBranch: [[UInt64]: Int] = [:]
            for shape in shapes {
                let branches = shape.lengths.map { branch -> (Int, Double) in
                    if let number = numberOfBranch[branch.key] { return (number, branch.value) }
                    numberOfBranch[branch.key] = numberOfBranch.count
                    return (numberOfBranch.count - 1, branch.value)
                }.sorted { $0.0 < $1.0 }
                numbersOfBranches.append(branches.map { $0.0 })
                lengthsOfBranches.append(branches.map { $0.1 })
            }
        }
        let branchNumbers = numbersOfBranches, branchLengths = lengthsOfBranches, bitsOfGroups = groupBits
        /// The sum over the branches of two trees of the differences of their lengths, or of the squares of those.
        func overBranches(_ i: Int, _ j: Int, squared: Bool) -> Double {
            return branchNumbers[i].withUnsafeBufferPointer { a in branchNumbers[j].withUnsafeBufferPointer { b in
                branchLengths[i].withUnsafeBufferPointer { x in branchLengths[j].withUnsafeBufferPointer { y in
                    var sum = 0.0, p = 0, q = 0
                    while p < a.count || q < b.count {
                        var difference: Double
                        if q == b.count || (p < a.count && a[p] < b[q]) { difference = x[p]; p += 1 }
                        else if p == a.count || b[q] < a[p] { difference = y[q]; q += 1 }
                        else { difference = x[p] - y[q]; p += 1; q += 1 }
                        sum += squared ? difference * difference : abs(difference)
                    }
                    return sum
                } }
            } }
        }
        /// The square root of the sum, over the pairs of taxa, of the squared differences of two tables.
        func rootOfSquares(_ a: [Double], _ b: [Double]) -> Double {
            guard !a.isEmpty, a.count == b.count else { return 0 }
            var sum = 0.0
            vDSP_distancesqD(a, 1, b, 1, &sum, vDSP_Length(a.count))
            return (sum / 2).squareRoot()       // (each pair is in the table twice)
        }
        let needsLengths = measure.needsBranchLengths
        let mismatched = numberOfTaxa.count > 1
        let unmeasured = needsLengths && hasLengths.contains(false)
        // The distance between each two of the different trees (not a number where there is
        // none). A row of the table at a time, the rows side by side: a row writes its own
        // distances and no others.
        let table = UnsafeMutablePointer<Double>.allocate(capacity: max(units * units, 1))
        defer { table.deallocate() }
        table.initialize(repeating: .nan, count: max(units * units, 1))
        let taxaOfUnit = first.map { taxaNumber[$0] }, lengthsOfUnit = first.map { light[$0].hasLengths }
        let taxaCount = first.map { light[$0].count }
        if !tooMuch {
            TreeComparison.forEach(of: units) { i in
                let mostGroups = Double(2 * max(taxaCount[i] - (rooted ? 2 : 3), 0))
                for j in i..<units {
                    guard taxaOfUnit[i] == taxaOfUnit[j] else { continue }
                    if needsLengths && !(lengthsOfUnit[i] && lengthsOfUnit[j]) { continue }
                    let distance: Double
                    switch measure {
                    case .robinsonFoulds, .normalizedRobinsonFoulds:
                        var differing = 0
                        bitsOfGroups.withUnsafeBufferPointer { bits in
                            for word in 0..<words { differing += (bits[i * words + word] ^ bits[j * words + word]).nonzeroBitCount }
                        }
                        if measure == .robinsonFoulds { distance = Double(differing) }
                        else { distance = mostGroups > 0 ? Double(differing) / mostGroups : 0 }
                    case .matchingSplit:
                        distance = i == j ? 0 : shapes[i].matchingDistance(to: shapes[j], rooted: rooted)
                    case .clusteringInformation:
                        distance = i == j ? 0 : shapes[i].clusteringInformationDistance(to: shapes[j])
                    case .quartet:
                        var differing = 0
                        quartets[i].withUnsafeBufferPointer { one in quartets[j].withUnsafeBufferPointer { other in
                            for index in 0..<min(one.count, other.count) where one[index] != other[index] { differing += 1 }
                        } }
                        distance = Double(differing)
                    case .pathDifference:
                        distance = rootOfSquares(shapes[i].steps, shapes[j].steps)
                    case .weightedRobinsonFoulds:
                        distance = overBranches(i, j, squared: false)
                    case .branchScore:
                        distance = overBranches(i, j, squared: true).squareRoot()
                    case .pathLengthDifference:
                        distance = rootOfSquares(shapes[i].paths, shapes[j].paths)
                    }
                    table[i * units + j] = distance
                    table[j * units + i] = distance
                }
            }
        }
        // the table of all the trees: each has the distances of the different tree that it is
        distances = TreeComparison.made(of: count) { i -> [Double?] in
            let row = table + unitOf[i] * units
            return (0..<count).map { j in
                let distance = row[unitOf[j]]
                return distance.isNaN ? nil : distance
            }
        }
        switch entries.count {
        case 0: break
        case 1: headline = "There is one tree. Connect more trees to compare it with them."
        default: headline = "\(entries.count) trees, compared by the \(measure.title) distance" + (rooted ? ", as rooted trees." : ".")
        }
        if tooMuch && entries.count > 1 {
            lines.append("There are too many trees, or too many taxa, to work out this distance in a reasonable time. Connect fewer trees, or choose another distance.")
        }
        if byPattern && units < count && units > 0 {
            lines.append(units == 1 ? "All the trees have the same branching pattern." : "The \(count) trees have \(units) different branching patterns.")
        }
        if unmeasured { lines.append("Some trees have no branch lengths. No distance of this kind is given for such a tree.") }
        if mismatched { lines.append("Some trees are on different taxa. No distance is given between two such trees.") }
        if leftOut > 0 {
            lines.append("Only \(entries.count) of the \(entries.count + leftOut) trees are compared. They are taken evenly from the first tree to the last.")
        }
    }

    /// What is said of the distance between two of the trees, when the mouse rests on it.
    func tip(_ i: Int, _ j: Int) -> String {
        guard i < labels.count, j < labels.count else { return "" }
        guard let distance = distances[i][j] else {
            if taxa[i] != taxa[j] { return "\(labels[i]) and \(labels[j]) are on different taxa." }
            if tooMuch { return "The distance between \(labels[i]) and \(labels[j]) was not worked out." }
            if measure.needsBranchLengths, let bare = [i, j].first(where: { !hasLengths[$0] }) { return "\(labels[bare]) has no branch lengths." }
            return "The distance between \(labels[i]) and \(labels[j]) was not worked out."
        }
        let most = largest[i] > 0 ? " The largest distance two trees on these taxa can be at is \(measure.text(largest[i]))." : ""
        return "\(labels[i]) and \(labels[j]): \(measure.text(distance))." + most
    }

    /// Where two of the trees differ: the groups of each that the other has not.
    func disagreement(_ i: Int, _ j: Int) -> String {
        guard i != j, i < labels.count, j < labels.count else { return "" }
        guard taxa[i] == taxa[j] else { return "\(labels[i]) and \(labels[j]) are on different taxa." }
        func list(_ only: Set<Set<String>>) -> String {
            // (a branch of an unrooted tree has a group on each side: the smaller one is written)
            let all = taxa[i]
            let sides = rooted ? Array(only) : only.map { group -> Set<String> in
                let rest = all.subtracting(group)
                if rest.count != group.count { return rest.count < group.count ? rest : group }
                return (rest.min() ?? "") < (group.min() ?? "") ? rest : group
            }
            let written = sides.map { "(" + $0.sorted().joined(separator: ", ") + ")" }.sorted { ($0.count, $0) < ($1.count, $1) }
            let shown = written.prefix(8).joined(separator: "\n    ")
            return written.count > 8 ? shown + "\n    and \(written.count - 8) more" : shown
        }
        let groupsOfFirst = groups(i), groupsOfSecond = groups(j)
        let first = groupsOfFirst.subtracting(groupsOfSecond), second = groupsOfSecond.subtracting(groupsOfFirst)
        if first.isEmpty && second.isEmpty { return "\(labels[i]) and \(labels[j]) have the same groups of taxa." }
        var parts: [String] = []
        if !first.isEmpty { parts.append("Groups of \(labels[i]) that \(labels[j]) has not:\n    " + list(first)) }
        if !second.isEmpty { parts.append("Groups of \(labels[j]) that \(labels[i]) has not:\n    " + list(second)) }
        return parts.joined(separator: "\n")
    }

    /// The comparison as text, with tabs between the columns of its table.
    var text: String {
        var rows = [headline] + lines + [""]
        rows.append((["Tree"] + labels).joined(separator: "\t"))
        for (i, label) in labels.enumerated() {
            rows.append(([label] + distances[i].map { $0.map { measure.text($0) } ?? "" }).joined(separator: "\t"))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}

// MARK: - Compare Trees: the plot
//
// The trees as points on a plane, placed so that the distances between the points are as near
// as can be to the distances between the trees: classical multidimensional scaling (principal
// coordinates analysis; Gower, 1966). The squared distances are centered on their means, and
// the two axes are the two eigenvectors of that table with the largest eigenvalues.

/// How the trees are placed in the plot. (The numbers are saved with the tool.)
enum TreeScaling: Int, CaseIterable {
    /// The distances between the points are as near as can be to the distances between the trees.
    case classical = 0
    /// Only the order of the distances is kept: trees that are farther apart are farther apart in the plot.
    case nonMetric = 1

    var title: String {
        switch self {
        case .classical: return "Classical"
        case .nonMetric: return "Non-metric"
        }
    }
}

/// The trees of a comparison as points on a plane.
struct TreeSpace {
    var scaling: TreeScaling = .classical
    /// The trees that are plotted, by their place in the comparison, and where each is.
    var trees: [Int] = []
    var points: [NSPoint] = []
    /// Where each is along every axis: three axes of the classical scaling, two of the non-metric
    /// (its third is all zeros). The points above are the first two.
    var axes: [[Double]] = [[], [], []]
    /// The part of the variation of the distances that is along each axis (of 1): of the classical scaling.
    var shares: [Double] = [0, 0, 0]

    /// In how many dimensions the non-metric scaling was done: two, or three for a plot that can be turned.
    var dimensions = 2

    /// How many axes there are.
    var axisCount: Int { return scaling == .classical ? 3 : dimensions }

    /// Where the points are on two of the axes.
    func points(on pair: (Int, Int)) -> [NSPoint] {
        guard pair.0 < axes.count, pair.1 < axes.count, axes[pair.0].count == trees.count, axes[pair.1].count == trees.count else { return points }
        return trees.indices.map { NSPoint(x: axes[pair.0][$0], y: axes[pair.1][$0]) }
    }
    /// How badly the order of the distances in the plot agrees with that of the distances between
    /// the trees (the stress of Kruskal; 0 is perfect agreement): of the non-metric scaling.
    var stress: Double?
    /// How many trees have no place, because they have no distance to the others.
    var leftOut = 0
    /// What is said in place of the plot, where there is none.
    var message: String?

    /// How many of the trees are at different places from one another.
    private(set) var different = 0
    /// Whether trees that are the same are placed as one (it is turned off to test that the
    /// plot is the same either way).
    static var mergesSameTrees = true

    init() { message = "A plot needs three trees or more." }

    init(distances: [[Double?]], scaling: TreeScaling = .classical, dimensions: Int = 2) {
        self.scaling = scaling
        self.dimensions = dimensions == 3 ? 3 : 2
        // the trees that have a distance to every other: those that have one to the tree with the most
        let known = distances.map { row in row.filter { $0 != nil }.count }
        guard let fullest = known.indices.max(by: { known[$0] < known[$1] }), known[fullest] > 0 else {
            message = distances.count < 3 ? "A plot needs three trees or more." : "There are no distances to plot."
            return
        }
        var kept = distances.indices.filter { distances[fullest][$0] != nil }
        kept = kept.filter { i in kept.allSatisfy { distances[i][$0] != nil } }
        leftOut = distances.count - kept.count
        let all = kept.count
        guard all >= 3 else { message = "A plot needs three trees or more."; return }
        // Trees at no distance from one another, and at the same distances from the others, are
        // at one place: only one of them is placed, and it counts for as many as there are of
        // them. (Many trees of a chain or of a bootstrap are the same tree.)
        var unitOf = Array(0..<all)         // which of the different trees each tree is
        var first = Array(0..<all)          // a tree that is each of the different trees
        if TreeSpace.mergesSameTrees {
            var unitsOfRow: [Int: [Int]] = [:]
            first = []
            for i in 0..<all {
                let row = distances[kept[i]]
                var hasher = Hasher()
                for j in kept { hasher.combine(row[j] ?? 0) }
                let key = hasher.finalize()
                let same = (unitsOfRow[key] ?? []).first { unit in
                    let other = distances[kept[first[unit]]]
                    return (row[kept[first[unit]]] ?? 0) == 0 && kept.allSatisfy { row[$0] == other[$0] }
                }
                if let same = same { unitOf[i] = same; continue }
                unitsOfRow[key, default: []].append(first.count)
                unitOf[i] = first.count
                first.append(i)
            }
        }
        different = first.count
        let n = first.count
        var weights = Array(repeating: 0.0, count: n)
        for unit in unitOf { weights[unit] += 1 }
        let roots = weights.map { $0.squareRoot() }
        let total = Double(all)
        var delta = Array(repeating: 0.0, count: n * n)
        for i in 0..<n { let row = distances[kept[first[i]]]; for j in 0..<n { delta[i * n + j] = row[kept[first[j]]] ?? 0 } }
        // the squared distances, centered on the means of their rows and columns (each tree
        // counted as often as it is there)
        var b = delta.map { -0.5 * $0 * $0 }
        var rowMeans = Array(repeating: 0.0, count: n)
        var mean = 0.0
        for i in 0..<n { var sum = 0.0; for j in 0..<n { sum += weights[j] * b[i * n + j] }; rowMeans[i] = sum / total }
        for i in 0..<n { mean += weights[i] * rowMeans[i] / total }
        var trace = 0.0
        for i in 0..<n {
            for j in 0..<n { b[i * n + j] = (b[i * n + j] + mean - rowMeans[i] - rowMeans[j]) * roots[i] * roots[j] }
            trace += b[i * n + i]
        }
        let (values, vectors) = TreeSpace.largest(3, of: b, size: n)
        var x = Array(repeating: 0.0, count: n), y = Array(repeating: 0.0, count: n), z = Array(repeating: 0.0, count: n)
        for axis in 0..<min(3, values.count) {
            let value = values[axis]
            guard value > 1e-12 * max(trace, 1e-300) else { continue }
            shares[axis] = min(value / trace, 1)
            let root = value.squareRoot()
            for i in 0..<n {
                let place = vectors[axis][i] * root / roots[i]
                if axis == 0 { x[i] = place } else if axis == 1 { y[i] = place } else { z[i] = place }
            }
        }
        if scaling == .nonMetric && trace > 0 {
            if self.dimensions == 2 { z = Array(repeating: 0.0, count: n) }
            stress = TreeSpace.improveByOrder(x: &x, y: &y, z: &z, dimensions: self.dimensions, delta: delta, size: n, weights: weights)
            shares = [0, 0, 0]
        }
        // every tree is where the tree that it is the same as is
        x = unitOf.map { x[$0] }
        y = unitOf.map { y[$0] }
        z = unitOf.map { z[$0] }
        TreeSpace.settle(&x)
        TreeSpace.settle(&y)
        TreeSpace.settle(&z)
        trees = kept
        axes = [x, y, z]
        points = (0..<all).map { NSPoint(x: x[$0], y: y[$0]) }
    }

    /// An axis can point either way: its largest part is made positive, so that the plot is always the same.
    static func settle(_ axis: inout [Double]) {
        var largest = 0.0
        for value in axis where abs(value) > abs(largest) * (1 + 1e-9) + 1e-12 { largest = value }
        if largest < 0 { for index in axis.indices { axis[index] = -axis[index] } }
    }

    /// The trees and where they are, as text with tabs between its columns.
    func text(labels: [String], sources: [String]) -> String {
        let count = axisCount
        var rows = ["Tree\tTool\t" + (1...count).map { "Axis \($0)" }.joined(separator: "\t")]
        for (index, tree) in trees.enumerated() {
            let label = tree < labels.count ? labels[tree] : String(tree + 1), source = tree < sources.count ? sources[tree] : ""
            let places = (0..<count).map { String(format: "%.6g", axes[$0][index]) }.joined(separator: "\t")
            rows.append("\(label)\t\(source)\t\(places)")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// The largest eigenvalues of a symmetric table (no more than three of them), with their eigenvectors.
    static func largest(_ wanted: Int, of b: [Double], size n: Int) -> (values: [Double], vectors: [[Double]]) {
        if n <= 150 {
            // (a small table: all of its eigenvalues, by rotations)
            let (values, vectors) = eigen(of: b, size: n)
            let order = values.indices.sorted { values[$0] > values[$1] }.prefix(wanted)
            return (order.map { values[$0] }, order.map { column in (0..<n).map { vectors[$0 * n + column] } })
        }
        // a large table: a few vectors are multiplied by it again and again, and kept at right
        // angles; they turn to the eigenvectors with the largest eigenvalues
        let k = 6
        var q = Array(repeating: 0.0, count: n * k)
        var seed: UInt64 = 88172645463325252
        for index in q.indices {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            q[index] = Double(seed % 2_000_001) / 1_000_000 - 1
        }
        var z = Array(repeating: 0.0, count: n * k)
        func straighten(_ m: inout [Double]) {
            m.withUnsafeMutableBufferPointer { m in
                for c in 0..<k {
                    var whole = 0.0
                    for i in 0..<n { whole += m[i * k + c] * m[i * k + c] }
                    // (twice: what is left after the first time is small, and not yet at right angles)
                    for _ in 0..<2 {
                        for earlier in 0..<c {
                            var dot = 0.0
                            for i in 0..<n { dot += m[i * k + c] * m[i * k + earlier] }
                            for i in 0..<n { m[i * k + c] -= dot * m[i * k + earlier] }
                        }
                    }
                    var norm = 0.0
                    for i in 0..<n { norm += m[i * k + c] * m[i * k + c] }
                    // (a vector that is all but made of the earlier ones has nothing of its own: it is left out)
                    let own = norm > 1e-18 * whole && norm > 1e-300
                    norm = norm.squareRoot()
                    for i in 0..<n { m[i * k + c] = own ? m[i * k + c] / norm : 0 }
                }
            }
        }
        straighten(&q)
        var ritzValues = Array(repeating: 0.0, count: k), ritzVectors = Array(repeating: 0.0, count: k * k)
        var before = Array(repeating: Double.infinity, count: k)
        for round in 0..<400 {
            vDSP_mmulD(b, 1, q, 1, &z, 1, vDSP_Length(n), vDSP_Length(k), vDSP_Length(n))
            if round % 4 == 3 {
                // the table as it is among the vectors, and its eigenvalues
                var h = Array(repeating: 0.0, count: k * k)
                for c in 0..<k { for d in 0..<k { var dot = 0.0; for i in 0..<n { dot += q[i * k + c] * z[i * k + d] }; h[c * k + d] = dot } }
                for c in 0..<k { for d in 0..<c { let mid = (h[c * k + d] + h[d * k + c]) / 2; h[c * k + d] = mid; h[d * k + c] = mid } }
                (ritzValues, ritzVectors) = eigen(of: h, size: k)
                let top = ritzValues.sorted(by: >).prefix(wanted), was = before.sorted(by: >).prefix(wanted)
                let scale = max(abs(ritzValues.map { abs($0) }.max() ?? 0), 1e-300)
                let settled = zip(top, was).allSatisfy { abs($0 - $1) <= 1e-11 * scale }
                before = ritzValues
                if settled || round == 399 { break }
            }
            q = z
            straighten(&q)
        }
        let order = ritzValues.indices.sorted { ritzValues[$0] > ritzValues[$1] }.prefix(wanted)
        let vectors: [[Double]] = order.map { column in
            var vector = (0..<n).map { i -> Double in var sum = 0.0; for c in 0..<k { sum += q[i * k + c] * ritzVectors[c * k + column] }; return sum }
            let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
            if norm > 0 { vector = vector.map { $0 / norm } }
            return vector
        }
        return (order.map { ritzValues[$0] }, vectors)
    }

    /// Non-metric scaling (Kruskal, 1964): the points are moved until the order of the distances
    /// between them agrees as well as it can with the order of the distances between the trees.
    /// Trees at the same distance are asked to be at the same distance in the plot. The points
    /// start where they are given, and the stress they end with is returned.
    /// A point may stand for several trees that are the same (its weight): the outcome is then
    /// what it would be with each of those trees as a point of its own, at that place.
    static func improveByOrder(x: inout [Double], y: inout [Double], z: inout [Double], dimensions: Int, delta: [Double], size n: Int, weights given: [Double]? = nil) -> Double {
        let deep = dimensions == 3
        let pairCount = n * (n - 1) / 2
        guard pairCount > 0 else { return 0 }
        let w = given ?? Array(repeating: 1.0, count: n)
        let all = w.reduce(0, +)
        // (the pairs of all the trees; those of trees that are the same are at no distance)
        let allPairs = all * (all - 1) / 2
        var samePairs = 0.0
        for weight in w { samePairs += weight * (weight - 1) / 2 }
        // the pairs of trees, from the nearest to the farthest, and where the distance changes
        var first = [Int32](), second = [Int32](), far = [Double]()
        first.reserveCapacity(pairCount); second.reserveCapacity(pairCount); far.reserveCapacity(pairCount)
        for i in 0..<n { for j in (i + 1)..<max(n, i + 1) { first.append(Int32(i)); second.append(Int32(j)); far.append(delta[i * n + j]) } }
        let order = (0..<pairCount).sorted { far[$0] < far[$1] }
        let one = order.map { Int(first[$0]) }, other = order.map { Int(second[$0]) }
        let weight = (0..<pairCount).map { w[one[$0]] * w[other[$0]] }
        var blockOfPair = Array(repeating: 0, count: pairCount)
        var blockSizes: [Double] = []
        for (place, pair) in order.enumerated() {
            if place == 0 || far[pair] > far[order[place - 1]] { blockSizes.append(0) }
            blockOfPair[place] = blockSizes.count - 1
            blockSizes[blockSizes.count - 1] += weight[place]
        }
        // (trees that are the same are among those at no distance, if there are others)
        if let nearest = order.first, far[nearest] <= 0 { blockSizes[0] += samePairs }
        let blocks = blockSizes.count
        var between = Array(repeating: 0.0, count: pairCount), fitted = Array(repeating: 0.0, count: blocks)
        var means = Array(repeating: 0.0, count: blocks)

        /// The distances in the plot, and those that are nearest to them of all that never go down
        /// as the distances between the trees go up; the stress is how far the two are apart.
        func fit() -> Double {
            for index in means.indices { means[index] = 0 }
            var total = 0.0
            x.withUnsafeBufferPointer { x in y.withUnsafeBufferPointer { y in
                for place in 0..<pairCount {
                    let dx = x[one[place]] - x[other[place]], dy = y[one[place]] - y[other[place]]
                    let dz = deep ? z[one[place]] - z[other[place]] : 0
                    let d = (dx * dx + dy * dy + dz * dz).squareRoot()
                    between[place] = d
                    means[blockOfPair[place]] += weight[place] * d
                    total += weight[place] * d * d
                }
            } }
            // (neighbors that are out of order are pooled, each by the number of its pairs)
            var values: [Double] = [], weights: [Double] = [], spans: [Int] = []
            for block in 0..<blocks {
                values.append(means[block] / blockSizes[block]); weights.append(blockSizes[block]); spans.append(1)
                while values.count > 1 && values[values.count - 2] > values[values.count - 1] {
                    let last = values.count - 1
                    let weight = weights[last - 1] + weights[last]
                    values[last - 1] = (values[last - 1] * weights[last - 1] + values[last] * weights[last]) / weight
                    weights[last - 1] = weight
                    spans[last - 1] += spans[last]
                    values.removeLast(); weights.removeLast(); spans.removeLast()
                }
            }
            var block = 0
            for (index, span) in spans.enumerated() { for _ in 0..<span { fitted[block] = values[index]; block += 1 } }
            guard total > 0 else { return 0 }
            var apart = 0.0
            for place in 0..<pairCount { let difference = between[place] - fitted[blockOfPair[place]]; apart += weight[place] * difference * difference }
            return (apart / total).squareRoot()
        }

        let rounds = min(max(Int(2.0e8 / Double(pairCount)), 10), 300)
        var stress = fit()
        var moveX = Array(repeating: 0.0, count: n), moveY = Array(repeating: 0.0, count: n), moveZ = Array(repeating: 0.0, count: n)
        for _ in 0..<rounds {
            if stress < 1e-9 { break }
            // each point is moved to where the fitted distances would have it (the step of Guttman)
            var sumOfSquares = 0.0
            for place in 0..<pairCount { let value = fitted[blockOfPair[place]]; sumOfSquares += weight[place] * value * value }
            guard sumOfSquares > 0 else { break }
            let scale = (allPairs / sumOfSquares).squareRoot()
            for index in 0..<n { moveX[index] = 0; moveY[index] = 0; moveZ[index] = 0 }
            for place in 0..<pairCount where between[place] > 0 {
                let ratio = fitted[blockOfPair[place]] * scale / between[place]
                let i = one[place], j = other[place]
                let dx = ratio * (x[i] - x[j]), dy = ratio * (y[i] - y[j])
                moveX[i] += w[j] * dx; moveX[j] -= w[i] * dx
                moveY[i] += w[j] * dy; moveY[j] -= w[i] * dy
                if deep { let dz = ratio * (z[i] - z[j]); moveZ[i] += w[j] * dz; moveZ[j] -= w[i] * dz }
            }
            let keptX = x, keptY = y, keptZ = z
            for index in 0..<n { x[index] = moveX[index] / all; y[index] = moveY[index] / all }
            if deep { for index in 0..<n { z[index] = moveZ[index] / all } }
            let next = fit()
            if next > stress { x = keptX; y = keptY; z = keptZ; _ = fit(); break }
            let gained = stress - next
            stress = next
            if gained < 1e-7 { break }
        }
        // the points about their middle, with the direction in which they are most spread out as the first axis
        if deep {
            let middle = [x, y, z].map { axis in zip(axis, w).reduce(0) { $0 + $1.0 * $1.1 } / all }
            var spread = Array(repeating: 0.0, count: 9)
            for index in 0..<n {
                x[index] -= middle[0]; y[index] -= middle[1]; z[index] -= middle[2]
                let at = [x[index], y[index], z[index]]
                for a in 0..<3 { for b in 0..<3 { spread[a * 3 + b] += w[index] * at[a] * at[b] } }
            }
            let (values, vectors) = eigen(of: spread, size: 3)
            let order = [0, 1, 2].sorted { values[$0] > values[$1] }
            for index in 0..<n {
                let at = [x[index], y[index], z[index]]
                func along(_ column: Int) -> Double { return at[0] * vectors[column] + at[1] * vectors[3 + column] + at[2] * vectors[6 + column] }
                x[index] = along(order[0]); y[index] = along(order[1]); z[index] = along(order[2])
            }
            return stress
        }
        let middleX = zip(x, w).reduce(0) { $0 + $1.0 * $1.1 } / all, middleY = zip(y, w).reduce(0) { $0 + $1.0 * $1.1 } / all
        var xx = 0.0, yy = 0.0, xy = 0.0
        for index in 0..<n {
            x[index] -= middleX; y[index] -= middleY
            xx += w[index] * x[index] * x[index]; yy += w[index] * y[index] * y[index]; xy += w[index] * x[index] * y[index]
        }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        let c = cos(angle), sn = sin(angle)
        for index in 0..<n {
            let px = x[index], py = y[index]
            x[index] = c * px + sn * py
            y[index] = -sn * px + c * py
        }
        return stress
    }

    /// The eigenvalues of a symmetric table, and its eigenvectors as the columns of a table
    /// (by the rotations of Jacobi: slow for large tables, so it is only used for small ones).
    static func eigen(of matrix: [Double], size n: Int) -> (values: [Double], vectors: [Double]) {
        var a = matrix
        var v = Array(repeating: 0.0, count: n * n)
        for i in 0..<n { v[i * n + i] = 1 }
        var whole = 0.0
        for value in a { whole += value * value }
        a.withUnsafeMutableBufferPointer { a in
            v.withUnsafeMutableBufferPointer { v in
                for _ in 0..<60 {
                    var off = 0.0
                    for p in 0..<n { for q in (p + 1)..<max(n, p + 1) { off += a[p * n + q] * a[p * n + q] } }
                    if off <= 1e-24 * whole { break }
                    for p in 0..<(n - 1) {
                        for q in (p + 1)..<n {
                            let apq = a[p * n + q]
                            if abs(apq) < 1e-300 { continue }
                            let theta = (a[q * n + q] - a[p * n + p]) / (2 * apq)
                            let t = (theta >= 0 ? 1 : -1) / (abs(theta) + (theta * theta + 1).squareRoot())
                            let c = 1 / (t * t + 1).squareRoot(), s = t * c
                            for k in 0..<n {
                                let akp = a[k * n + p], akq = a[k * n + q]
                                a[k * n + p] = c * akp - s * akq
                                a[k * n + q] = s * akp + c * akq
                            }
                            for k in 0..<n {
                                let apk = a[p * n + k], aqk = a[q * n + k]
                                a[p * n + k] = c * apk - s * aqk
                                a[q * n + k] = s * apk + c * aqk
                            }
                            for k in 0..<n {
                                let vkp = v[k * n + p], vkq = v[k * n + q]
                                v[k * n + p] = c * vkp - s * vkq
                                v[k * n + q] = s * vkp + c * vkq
                            }
                        }
                    }
                }
            }
        }
        return ((0..<n).map { a[$0 * n + $0] }, v)
    }
}

/// The plot of the trees of a comparison: a point for each tree, colored by the tool it came from.
class TreeSpacePlotView: NSView {

    var space = TreeSpace() { didSet { sourcesDidChange(); needsLayout = true; needsDisplay = true } }
    var labels: [String] = []
    var sources: [String] = [] { didSet { sourcesDidChange() } }
    /// The tools the trees that are plotted came from, in order, each once.
    private(set) var distinctSources: [String] = []
    private var numberOfSource: [String: Int] = [:]

    private func sourcesDidChange() {
        distinctSources = []
        numberOfSource = [:]
        for tree in space.trees where tree < sources.count && numberOfSource[sources[tree]] == nil {
            numberOfSource[sources[tree]] = distinctSources.count
            distinctSources.append(sources[tree])
        }
    }
    /// The trees that are selected, by their place in the comparison.
    var selected = IndexSet() { didSet { needsDisplay = true } }
    /// What is done when a point is clicked: the tree, and whether the Command key was down.
    var onClick: ((Int, Bool) -> Void)?
    /// The color behind the plot; nil for that of the window (light or dark, as the Mac is set).
    var background: NSColor? { didSet { needsDisplay = true } }
    /// How wide a point is.
    var dotSize: CGFloat = TreeSpacePlotView.usualDotSize { didSet { needsLayout = true; needsDisplay = true } }
    /// The colors of the points of the tools that were given one; the others have the usual colors, in order.
    var dotColors: [String: NSColor] = [:] { didSet { needsDisplay = true } }

    static let usualDotSize: CGFloat = 8
    /// The two axes that are shown, counted from 0: the first runs across, the second up.
    var axisPair: (Int, Int) = (0, 1) { didSet { needsLayout = true; needsDisplay = true } }
    /// Whether what each point is called is written next to it.
    var showsNames = false { didSet { needsDisplay = true } }

    /// The points on the axes that are shown.
    private var shownPoints: [NSPoint] { return space.points(on: axisPair) }

    /// Whether the points are shown in three dimensions, on all three axes, and can be turned with the mouse.
    var isThreeDimensional = false { didSet { needsLayout = true; needsDisplay = true } }
    /// How the points are turned: the rows of a rotation, which takes the three axes to across, up and toward the viewer.
    private(set) var turn: [CGFloat] = TreeSpacePlotView.usualTurn { didSet { needsDisplay = true } }

    /// The view from a little to the right and above, so that all three axes are seen.
    static let usualTurn: [CGFloat] = TreeSpacePlotView.turned(TreeSpacePlotView.turned([1, 0, 0, 0, 1, 0, 0, 0, 1], aboutUp: -0.6), aboutAcross: 0.35)

    /// A rotation, turned further about the axis that runs up the screen.
    static func turned(_ m: [CGFloat], aboutUp angle: CGFloat) -> [CGFloat] {
        let c = cos(angle), s = sin(angle)
        return [c * m[0] + s * m[6], c * m[1] + s * m[7], c * m[2] + s * m[8],
                m[3], m[4], m[5],
                -s * m[0] + c * m[6], -s * m[1] + c * m[7], -s * m[2] + c * m[8]]
    }

    /// A rotation, turned further about the axis that runs across the screen.
    static func turned(_ m: [CGFloat], aboutAcross angle: CGFloat) -> [CGFloat] {
        let c = cos(angle), s = sin(angle)
        return [m[0], m[1], m[2],
                c * m[3] - s * m[6], c * m[4] - s * m[7], c * m[5] - s * m[8],
                s * m[3] + c * m[6], s * m[4] + c * m[7], s * m[5] + c * m[8]]
    }

    /// Turn the points as the mouse was dragged: across the view turns them about the upright
    /// axis, up and down about the level one.
    func turn(byDragging delta: NSSize) {
        turn = TreeSpacePlotView.turned(TreeSpacePlotView.turned(turn, aboutUp: delta.width * 0.01), aboutAcross: delta.height * 0.01)
    }

    /// A rotation, turned further in the plane of the screen (about the axis that points at the viewer): counter-clockwise.
    static func turned(_ m: [CGFloat], inPlane angle: CGFloat) -> [CGFloat] {
        let c = cos(angle), s = sin(angle)
        return [c * m[0] - s * m[3], c * m[1] - s * m[4], c * m[2] - s * m[5],
                s * m[0] + c * m[3], s * m[1] + c * m[4], s * m[2] + c * m[5],
                m[6], m[7], m[8]]
    }

    /// The ball the points are turned by: its middle is the middle of the plot.
    private var ball: (middle: NSPoint, radius: CGFloat) {
        let rect = plotRect
        return (NSPoint(x: rect.midX, y: rect.midY), max(min(rect.width, rect.height) / 2 * 0.8, 1))
    }

    /// Whether a place in the view is outside the ball: a drag that starts there turns the plot in its plane.
    func isOutsideBall(_ place: NSPoint) -> Bool {
        let ball = self.ball
        return hypot(place.x - ball.middle.x, place.y - ball.middle.y) > ball.radius
    }

    /// Turn the plot as if the mouse held a ball the points are in, and rolled it from one
    /// place in the view to another: what is under the mouse stays under it.
    func turnBall(from: NSPoint, to: NSPoint) {
        let ball = self.ball
        func onBall(_ place: NSPoint) -> [CGFloat] {
            let x = (place.x - ball.middle.x) / ball.radius, y = -(place.y - ball.middle.y) / ball.radius      // (the view counts down, the ball up)
            let d = x * x + y * y
            // (beyond its edge the ball goes on as a sheet that flattens out, so that nothing jumps there)
            let z = d <= 0.5 ? (1 - d).squareRoot() : 0.5 / d.squareRoot()
            let length = (d + z * z).squareRoot()
            return [x / length, y / length, z / length]
        }
        let a = onBall(from), b = onBall(to)
        let axis = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
        let sine = (axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2]).squareRoot()
        let cosine = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
        guard sine > 1e-9 else { return }
        let angle = atan2(sine, cosine)
        let u = axis.map { $0 / sine }, c = cos(angle), s = sin(angle), t = 1 - c
        // (the rotation by that angle about that axis, of Rodrigues, before the turn there was)
        let r: [CGFloat] = [t * u[0] * u[0] + c, t * u[0] * u[1] - s * u[2], t * u[0] * u[2] + s * u[1],
                            t * u[0] * u[1] + s * u[2], t * u[1] * u[1] + c, t * u[1] * u[2] - s * u[0],
                            t * u[0] * u[2] - s * u[1], t * u[1] * u[2] + s * u[0], t * u[2] * u[2] + c]
        var product = Array(repeating: CGFloat(0), count: 9)
        for row in 0..<3 { for column in 0..<3 { for k in 0..<3 { product[row * 3 + column] += r[row * 3 + k] * turn[k * 3 + column] } } }
        turn = product
    }

    /// Turn the plot in its plane, as the mouse goes round the middle of the plot from one place to another.
    func turnInPlane(from: NSPoint, to: NSPoint) {
        let middle = ball.middle
        let before = atan2(-(from.y - middle.y), from.x - middle.x), after = atan2(-(to.y - middle.y), to.x - middle.x)
        var angle = after - before
        if angle > .pi { angle -= 2 * .pi } else if angle < -.pi { angle += 2 * .pi }
        turn = TreeSpacePlotView.turned(turn, inPlane: angle)
    }

    /// Two fingers turned on the trackpad: the plot is turned in its plane with them.
    override func rotate(with event: NSEvent) {
        guard isThreeDimensional else { super.rotate(with: event); return }
        turn = TreeSpacePlotView.turned(turn, inPlane: CGFloat(event.rotation) * .pi / 180)
        if event.phase == .ended || event.phase == .cancelled { needsLayout = true }
    }

    /// Whether the drag that is going on turns the plot in its plane: it began outside the ball, or with the Shift key.
    private var dragIsInPlane = false

    /// The points seen as they were at first.
    func resetTurn() {
        turn = TreeSpacePlotView.usualTurn
        needsLayout = true
    }

    /// Half the width of what the three axes span, about its middle; and the middle.
    private var extent: (middle: [CGFloat], reach: CGFloat) {
        var middle: [CGFloat] = [0, 0, 0]
        guard space.axes.count == 3, !space.axes[0].isEmpty else { return (middle, 0) }
        for axis in 0..<3 { middle[axis] = CGFloat((space.axes[axis].min()! + space.axes[axis].max()!) / 2) }
        var reach: CGFloat = 0
        for index in space.axes[0].indices {
            let dx = CGFloat(space.axes[0][index]) - middle[0], dy = CGFloat(space.axes[1][index]) - middle[1], dz = CGFloat(space.axes[2][index]) - middle[2]
            reach = max(reach, (dx * dx + dy * dy + dz * dz).squareRoot())
        }
        return (middle, reach)
    }

    /// Where a place among the axes is seen in the view, and how much larger it looks for being
    /// near (things that are nearer are drawn larger). The place is counted in reaches from the middle.
    private func seen(_ at: [CGFloat]) -> (place: NSPoint, size: CGFloat, depth: CGFloat) {
        let rect = plotRect
        let across = turn[0] * at[0] + turn[1] * at[1] + turn[2] * at[2]
        let up = turn[3] * at[0] + turn[4] * at[1] + turn[5] * at[2]
        let near = turn[6] * at[0] + turn[7] * at[1] + turn[8] * at[2]
        let size = 4 / (4 - near)                      // (the eye is four reaches from the middle)
        let scale = min(rect.width, rect.height) / 2 * 0.72
        return (NSPoint(x: rect.midX + across * scale * size, y: rect.midY - up * scale * size), size, near)
    }

    /// The points in three dimensions as they are seen: where, how large, and how near.
    var seenPoints: [(place: NSPoint, size: CGFloat, depth: CGFloat)] {
        guard space.axes.count == 3, space.axes.allSatisfy({ $0.count == space.trees.count }) else { return [] }
        let (middle, reach) = extent
        return space.trees.indices.map { index in
            guard reach > 0 else { return seen([0, 0, 0]) }
            return seen((0..<3).map { (CGFloat(space.axes[$0][index]) - middle[$0]) / reach })
        }
    }

    private var dragStart: NSPoint?
    private var lastDrag: NSPoint?

    /// The color of the points of a tool.
    func color(ofSource source: String) -> NSColor {
        if let chosen = dotColors[source] { return chosen }
        return TreeSpacePlotView.colors[(numberOfSource[source] ?? 0) % TreeSpacePlotView.colors.count]
    }

    /// The colors of what is written and ruled on the plot: dark on a light background, light on a dark one.
    private var inks: (text: NSColor, strong: NSColor, rule: NSColor) {
        guard let background = background?.usingColorSpace(.deviceRGB) else { return (.secondaryLabelColor, .labelColor, .separatorColor) }
        let light = 0.299 * background.redComponent + 0.587 * background.greenComponent + 0.114 * background.blueComponent > 0.55
        let ink = light ? NSColor.black : NSColor.white
        return (ink.withAlphaComponent(0.7), ink, ink.withAlphaComponent(0.3))
    }

    static let colors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemRed, .systemTeal, .systemBrown, .systemPink, .systemGray]

    override var isFlipped: Bool { return true }

    func color(ofTree tree: Int) -> NSColor {
        return color(ofSource: tree < sources.count ? sources[tree] : "")
    }

    /// The part of the view the points are drawn in.
    var plotRect: NSRect {
        let legend = distinctSources.count > 1 ? min(CGFloat(distinctSources.count) * 16 + 8, bounds.height / 3) : 0
        return NSRect(x: 44, y: 12 + legend, width: max(bounds.width - 60, 10), height: max(bounds.height - 52 - legend, 10))
    }

    /// Where each point is in the view. The two axes have the same scale, so that the distances
    /// between the points are as they are between the trees.
    var places: [NSPoint] {
        if isThreeDimensional { return seenPoints.map { $0.place } }
        let points = shownPoints
        guard !points.isEmpty else { return [] }
        let xs = points.map { $0.x }, ys = points.map { $0.y }
        let rect = plotRect.insetBy(dx: 14, dy: 14)
        let midX = (xs.min()! + xs.max()!) / 2, midY = (ys.min()! + ys.max()!) / 2
        let spanX = xs.max()! - xs.min()!, spanY = ys.max()! - ys.min()!
        let scale = min(spanX > 0 ? rect.width / spanX : .greatestFiniteMagnitude, spanY > 0 ? rect.height / spanY : .greatestFiniteMagnitude)
        let used = scale == .greatestFiniteMagnitude ? 0 : scale
        return points.map { NSPoint(x: rect.midX + ($0.x - midX) * used, y: rect.midY - ($0.y - midY) * used) }
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        for (index, place) in places.enumerated() {
            let reach = max(dotSize / 2 + 2, 6)
            addToolTip(NSRect(x: place.x - reach, y: place.y - reach, width: 2 * reach, height: 2 * reach), owner: self, userData: UnsafeMutableRawPointer(bitPattern: index + 1))
        }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = Int(bitPattern: data) - 1
        guard index >= 0, index < space.trees.count, space.trees[index] < labels.count else { return "" }
        return "\(space.trees[index] + 1)  \(labels[space.trees[index]])"
    }

    /// The tree whose point is nearest to a place in the view, if one is near.
    func tree(at place: NSPoint) -> Int? {
        let near = places.enumerated().map { ($0.offset, hypot($0.element.x - place.x, $0.element.y - place.y)) }.filter { $0.1 <= max(dotSize / 2 + 4, 8) }
        return near.min { $0.1 < $1.1 }.map { space.trees[$0.0] }
    }

    override func mouseDown(with event: NSEvent) {
        let place = convert(event.locationInWindow, from: nil)
        if isThreeDimensional && event.clickCount == 2 && tree(at: place) == nil { resetTurn(); return }
        dragStart = place
        lastDrag = place
        dragIsInPlane = event.modifierFlags.contains(.shift) || isOutsideBall(place)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isThreeDimensional, let last = lastDrag else { return }
        let place = convert(event.locationInWindow, from: nil)
        if dragIsInPlane { turnInPlane(from: last, to: place) } else { turnBall(from: last, to: place) }
        lastDrag = place
    }

    override func mouseUp(with event: NSEvent) {
        let place = convert(event.locationInWindow, from: nil)
        defer { dragStart = nil; lastDrag = nil }
        guard let start = dragStart else { return }
        // (the mouse went down and up at one place: a click; if not, the points were turned, and are now elsewhere)
        if hypot(place.x - start.x, place.y - start.y) < 3 {
            if let tree = tree(at: place) { onClick?(tree, event.modifierFlags.contains(.command)) }
        } else {
            needsLayout = true
        }
    }

    /// The plot in three dimensions: the three axes through the middle of the points, and the
    /// points, the farthest first, each larger the nearer it is.
    private func drawThreeDimensions(_ small: [NSAttributedString.Key: Any], inks: (text: NSColor, strong: NSColor, rule: NSColor)) {
        let rect = plotRect
        let classical = space.scaling == .classical
        // the box the points are in, faintly, and the axes with their names at their ends
        inks.rule.withAlphaComponent(0.18).setStroke()
        let corners: [[CGFloat]] = (0..<8).map { [($0 & 1) == 0 ? -0.8 : 0.8, ($0 & 2) == 0 ? -0.8 : 0.8, ($0 & 4) == 0 ? -0.8 : 0.8] }
        let box = NSBezierPath()
        for a in 0..<8 { for bit in [1, 2, 4] where a & bit == 0 { box.move(to: seen(corners[a]).place); box.line(to: seen(corners[a | bit]).place) } }
        box.lineWidth = 1
        box.stroke()
        for axis in 0..<3 {
            var from: [CGFloat] = [0, 0, 0], to: [CGFloat] = [0, 0, 0]
            from[axis] = -1; to[axis] = 1
            let line = NSBezierPath()
            line.move(to: seen(from).place); line.line(to: seen(to).place)
            inks.rule.setStroke()
            line.lineWidth = 1
            line.stroke()
            // (the axes turn with the points, so only their names are at their ends; their shares are in a line under the plot)
            let title = NSAttributedString(string: TreeSpacePlotView.axisTitle(axis + 1, share: nil), attributes: small)
            let end = seen(to).place
            let x = min(max(end.x + (end.x >= rect.midX ? 4 : -4 - title.size().width), bounds.minX + 2), bounds.maxX - title.size().width - 2)
            title.draw(at: NSPoint(x: x, y: end.y - title.size().height / 2))
        }
        if let stress = space.stress {
            let text = NSAttributedString(string: TreeSpacePlotView.stressText(stress) + " (three dimensions)", attributes: small)
            text.draw(at: NSPoint(x: rect.maxX - text.size().width, y: rect.maxY + 8))
        }
        if classical {
            let text = NSAttributedString(string: TreeSpacePlotView.sharesText(space.shares), attributes: small)
            text.draw(at: NSPoint(x: max(rect.maxX - text.size().width, bounds.minX + 2), y: rect.maxY + 8))
        }
        let seenPoints = self.seenPoints
        for index in seenPoints.indices.sorted(by: { seenPoints[$0].depth < seenPoints[$1].depth }) {
            let tree = space.trees[index], point = seenPoints[index]
            let isSelected = selected.contains(tree)
            // (the points that are far are a little paler, as well as smaller)
            let fade = 0.55 + 0.45 * min(max((point.depth + 1) / 2, 0), 1)
            color(ofTree: tree).withAlphaComponent(isSelected ? 1 : fade).setFill()
            let width = dotSize * point.size, half = width / 2
            NSBezierPath(ovalIn: NSRect(x: point.place.x - half, y: point.place.y - half, width: width, height: width)).fill()
            if isSelected {
                inks.strong.setStroke()
                let ring = NSBezierPath(ovalIn: NSRect(x: point.place.x - half - 2.5, y: point.place.y - half - 2.5, width: width + 5, height: width + 5))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            if showsNames, tree < labels.count {
                NSAttributedString(string: labels[tree], attributes: small).draw(at: NSPoint(x: point.place.x + half + 3, y: point.place.y - 7))
            }
        }
    }

    static func axisTitle(_ number: Int, share: Double?) -> String {
        guard let share = share else { return "Axis \(number)" }
        return "Axis \(number) (\(Int((share * 100).rounded()))%)"
    }

    /// The part of the variation of the distances along each of the three axes, and along the three together.
    static func sharesText(_ shares: [Double]) -> String {
        func percent(_ share: Double) -> String { return "\(Int((share * 100).rounded()))%" }
        let each = shares.prefix(3).enumerated().map { "axis \($0.offset + 1), \(percent($0.element))" }.joined(separator: "; ")
        return "Variation explained: \(each) (\(percent(min(shares.prefix(3).reduce(0, +), 1))) in all)"
    }

    static func stressText(_ stress: Double) -> String {
        return "Stress " + String(format: "%.3f", stress)
    }

    /// The plot as a picture: a PDF, or a PNG at twice its size on the screen.
    func picture(asPDF: Bool) -> Data? {
        if asPDF { return dataWithPDF(inside: bounds) }
        guard bounds.width > 0, bounds.height > 0,
              let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        image.size = bounds.size
        cacheDisplay(in: bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }

    override func draw(_ dirtyRect: NSRect) {
        let inks = self.inks
        (background ?? NSColor.textBackgroundColor).setFill()
        bounds.fill()
        inks.rule.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: inks.text]
        if let message = space.message {
            let text = NSAttributedString(string: message, attributes: small)
            text.draw(at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - text.size().height / 2))
            return
        }
        let rect = plotRect
        // the tools, if there are several
        let tools = distinctSources
        if tools.count > 1 {
            for (index, tool) in tools.enumerated() {
                let y = 8 + CGFloat(index) * 16
                guard y + 16 <= rect.minY else { break }
                color(ofSource: tool).setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.minX + 2, y: y + 3, width: 8, height: 8)).fill()
                NSAttributedString(string: tool, attributes: small).draw(at: NSPoint(x: rect.minX + 16, y: y))
            }
        }
        if isThreeDimensional { drawThreeDimensions(small, inks: inks); return }
        NSBezierPath(rect: rect).stroke()
        // the names of the axes: the first along the bottom, the second up the left side
        let classical = space.scaling == .classical
        let first = NSAttributedString(string: TreeSpacePlotView.axisTitle(axisPair.0 + 1, share: classical ? space.shares[axisPair.0] : nil), attributes: small)
        first.draw(at: NSPoint(x: rect.midX - first.size().width / 2, y: rect.maxY + 8))
        if let stress = space.stress {
            let text = NSAttributedString(string: TreeSpacePlotView.stressText(stress), attributes: small)
            text.draw(at: NSPoint(x: rect.maxX - text.size().width, y: rect.maxY + 8))
        }
        let second = NSAttributedString(string: TreeSpacePlotView.axisTitle(axisPair.1 + 1, share: classical ? space.shares[axisPair.1] : nil), attributes: small)
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: rect.minX - 12 - second.size().height, yBy: rect.midY + second.size().width / 2)
        turn.rotate(byDegrees: -90)
        turn.concat()
        second.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        // the points: those that are selected last, with a ring
        let places = self.places
        let order = places.indices.sorted { !selected.contains(space.trees[$0]) && selected.contains(space.trees[$1]) }
        for index in order {
            let tree = space.trees[index], place = places[index]
            let isSelected = selected.contains(tree)
            color(ofTree: tree).withAlphaComponent(isSelected ? 1 : 0.7).setFill()
            let half = dotSize / 2
            NSBezierPath(ovalIn: NSRect(x: place.x - half, y: place.y - half, width: dotSize, height: dotSize)).fill()
            if isSelected {
                inks.strong.setStroke()
                let ring = NSBezierPath(ovalIn: NSRect(x: place.x - half - 2.5, y: place.y - half - 2.5, width: dotSize + 5, height: dotSize + 5))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            if showsNames, tree < labels.count {
                // (the name to the right of its point; to the left where it would run out of the plot)
                let name = NSAttributedString(string: labels[tree], attributes: small)
                let width = name.size().width, height = name.size().height
                let x = place.x + half + 3 + width <= rect.maxX ? place.x + half + 3 : place.x - half - 3 - width
                name.draw(at: NSPoint(x: x, y: place.y - height / 2))
            }
        }
    }
}

// MARK: - Compare Trees: the tool

@objcMembers
class CompareTrees: Connectable {

    /// No more trees than this are compared.
    static let mostTrees = 5000
    /// No more trees than this are shown in the table (it has a row and a column for each):
    /// of more, the table has the distances between the first of them.
    static let mostTreesInTable = 2000
    /// Fewer trees than this are not picked out of many: if a distance takes so long that not
    /// even these can be compared, none are.
    static let fewestTreesPicked = 50

    /// Which of a number of trees are compared when there are more than can be: they are taken
    /// evenly from the first to the last, so that a sample of a chain is seen from end to end.
    static func kept(of count: Int, atMost most: Int = CompareTrees.mostTrees) -> [Int] {
        guard count > most, most > 0 else { return Array(0..<max(count, 0)) }
        return (0..<most).map { $0 * count / most }
    }

    /// The kind of distance.
    var measure: TreeDistanceMeasure = .robinsonFoulds { didSet { if measure != oldValue { settingsDidChange() } } }
    /// Whether the trees are taken as rooted: the groups are then those below each branch.
    var rooted = false { didSet { if rooted != oldValue { settingsDidChange() } } }
    /// The comparison as it was last worked out, and the fingerprint of what it was worked out of.
    private var lastComparison: TreeComparison?

    func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.treecompare.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treedata)]
        self.outlets = [Connector(type: .treeDistances)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // (a tool saved before it had an outlet for its distances is given one)
        if !outlets.contains(where: { $0.type == .treeDistances }) { outlets.append(Connector(type: .treeDistances)) }
        if aDecoder.containsValue(forKey: "treeDistanceMeasure") {
            measure = TreeDistanceMeasure(rawValue: aDecoder.decodeInteger(forKey: "treeDistanceMeasure")) ?? .robinsonFoulds
            rooted = aDecoder.decodeBool(forKey: "treesAreRooted")
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(measure.rawValue, forKey: "treeDistanceMeasure")
        coder.encode(rooted, forKey: "treesAreRooted")
    }

    /// The tools that give this one trees, through its vermilion triangle inlet. (Any number of arrows can
    /// come to the inlet.)
    var treeSources: [Connectable] {
        return analysis.arrows.filter { $0.type == .treedata && $0.to === self }.map { $0.from }
    }

    /// The trees a tool gives, as they are now. A tool that sums up a Tree Set gives its one
    /// tree: the tree as it was last made (it is made now if it never was).
    /// The trees a tool gives to be compared, each with where it came from within the tool and
    /// its place there (from 0). A Tree Set gives its trees without their burn-in, by the run
    /// of the chain (or the tool) each came from; a Root Tool gives the trees of the tool
    /// before it, which keep where they came from. Of another tool, the origin is empty.
    static func treesByOrigin(of source: Connectable) -> [(origin: String, place: Int, tree: Tree)] {
        if let set = source as? TreeSet { return set.treesByOrigin }
        if let root = source as? RootTool {
            let rooted = root.trees
            let before = root.source.map { treesByOrigin(of: $0) } ?? []
            if before.count == rooted.count { return zip(before, rooted).map { ($0.origin, $0.place, $1) } }
            return rooted.enumerated().map { ("", $0.offset, $0.element) }
        }
        return trees(of: source).enumerated().map { ("", $0.offset, $0.element) }
    }

    static func trees(of source: Connectable) -> [Tree] {
        if let summary = source as? TreeSetSummary {
            return summary.currentGivenTree().map { [$0] } ?? []
        }
        return (source as? DataTool)?.trees ?? []
    }

    /// What a tool that gives trees is called in the table.
    static func name(of source: Connectable) -> String {
        if let paup = source as? Parsimony { return "PAUP* " + PaupTaskIcon.caption(for: paup) }
        let name = source.descriptiveName
        return name.hasSuffix(" Tool") ? String(name.dropLast(5)) : name
    }

    /// The trees that are compared, as they are now, each with what it is called; and how many
    /// were left out because there are too many.
    func entries() -> (entries: [TreeComparison.Entry], leftOut: Int) {
        let sources = treeSources
        var names = sources.map { CompareTrees.name(of: $0) }
        // (two tools of the same name are told apart by a number)
        for name in Set(names) where names.filter({ $0 == name }).count > 1 {
            var count = 0
            for index in names.indices where names[index] == name { count += 1; names[index] = "\(name) \(count)" }
        }
        var entries: [TreeComparison.Entry] = []
        for (source, name) in zip(sources, names) {
            let trees = CompareTrees.treesByOrigin(of: source)
            for (origin, place, tree) in trees {
                // (the trees of each run of a chain, and of each tool a Tree Set has trees of, are a source of their own)
                let from = origin.isEmpty ? name : "\(name), \(origin)"
                entries.append(TreeComparison.Entry(label: trees.count == 1 ? name : "\(from), tree \(place + 1)", tree: tree, source: from))
            }
        }
        let kept = CompareTrees.kept(of: entries.count)
        return (kept.count == entries.count ? entries : kept.map { entries[$0] }, entries.count - kept.count)
    }

    /// Whether there are trees to compare.
    var hasTrees: Bool {
        return treeSources.contains { $0 is TreeSetSummary || !(($0 as? DataTool)?.trees.isEmpty ?? true) }
    }

    var connectionProblems: [String] {
        return treeSources.isEmpty ? ["No tool with trees is connected to its inlet."] : []
    }

    /// The comparison of the trees as they are now.
    func compare() -> TreeComparison {
        let (entries, leftOut) = self.entries()
        // (the distances between many trees take a while: they are not worked out again for the same trees)
        var hasher = Hasher()
        hasher.combine(measure.rawValue); hasher.combine(rooted); hasher.combine(leftOut)
        hasher.combine(TreeComparison.mostWork); hasher.combine(TreeComparison.mostQuickWork)
        for entry in entries {
            hasher.combine(entry.label); hasher.combine(entry.source)
            for node in entry.tree.tSequence {
                hasher.combine(node.name); hasher.combine(node.branchLength); hasher.combine(node.descendants.count)
            }
        }
        let hash = hasher.finalize()
        let fingerprint = hash == 0 ? 1 : hash
        if let last = lastComparison, last.fingerprint == fingerprint { return last }
        var comparison = TreeComparison(entries: entries, measure: measure, rooted: rooted, leftOut: leftOut)
        comparison.fingerprint = fingerprint
        lastComparison = comparison
        return comparison
    }
}

// MARK: - Compare Trees: the window

/// The settings of a Compare Trees tool (its information button): the kind of distance, and
/// whether the trees are taken as rooted. A setting is taken up as soon as it is changed, so
/// that a table or a plot that is open shows it; Cancel puts them back. A measure that is added
/// later is one more item of the menu.
class CompareTreesSettingsController: NSObject {

    let tool: CompareTrees
    let measurePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let rootedCheckbox = NSButton(checkboxWithTitle: "Take the trees as rooted", target: nil, action: nil)
    let explanationLabel = NSTextField(wrappingLabelWithString: "")
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 170))
    private let before: (measure: TreeDistanceMeasure, rooted: Bool)

    init(tool: CompareTrees) {
        self.tool = tool
        before = (tool.measure, tool.rooted)
        super.init()
        for measure in TreeDistanceMeasure.allCases {
            measurePopUp.addItem(withTitle: measure.title)
            measurePopUp.lastItem?.tag = measure.rawValue
        }
        measurePopUp.toolTip = "The kind of distance between two trees"
        rootedCheckbox.toolTip = "If this is off, a tree is taken as unrooted: where its root is makes no difference to the distance."
        for control in [measurePopUp, rootedCheckbox] as [NSControl] {
            control.target = self
            control.action = #selector(changed(_:))
        }
        explanationLabel.textColor = .secondaryLabelColor
        explanationLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let measureRow = NSStackView(views: [NSTextField(labelWithString: "Distance:"), measurePopUp])
        measureRow.orientation = .horizontal
        measureRow.spacing = 8
        let stack = NSStackView(views: [measureRow, explanationLabel, rootedCheckbox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        // (room for the longest of the explanations, so that the sheet does not change its size)
        explanationLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
        ])
        show()
    }

    /// The controls as the tool is set.
    func show() {
        measurePopUp.selectItem(withTag: tool.measure.rawValue)
        rootedCheckbox.state = tool.rooted ? .on : .off
        // (a measure that makes nothing of the root has no use for the checkbox)
        rootedCheckbox.isEnabled = tool.measure.usesRoot
        explanationLabel.stringValue = tool.measure.explanation
    }

    /// A control was changed: the tool is set as the controls are.
    @objc func changed(_ sender: Any?) {
        tool.measure = TreeDistanceMeasure(rawValue: measurePopUp.selectedTag()) ?? .robinsonFoulds
        tool.rooted = rootedCheckbox.state == .on
        show()
    }

    /// The tool as it was before the settings were shown.
    func restore() {
        tool.measure = before.measure
        tool.rooted = before.rooted
    }
}

extension CompareTrees {

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = descriptiveName
        alert.informativeText = "These settings determine how distances between trees are calculated. You can see the distances by pressing the magnifying glass on the tool."
        let settings = CompareTreesSettingsController(tool: self)
        alert.accessoryView = settings.view
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response != .alertFirstButtonReturn { settings.restore() }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

/// The window of a Compare Trees tool (its magnifying glass). From the top: which distance it
/// is and what is said of it, the table of the distances, and where the two trees that are
/// selected differ. The kind of distance is set by the information button of the tool.
class CompareTreesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: CompareTrees
    let explanationLabel = NSTextField(wrappingLabelWithString: "")
    let headlineLabel = NSTextField(labelWithString: "")
    let notesLabel = NSTextField(wrappingLabelWithString: "")
    let table = NSTableView()
    let differenceLabel = NSTextField(wrappingLabelWithString: "")
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    private(set) var comparison = TreeComparison()

    static let selectTwo = "Select two trees in the table (hold down Command for the second) to see where they differ."

    init(tool: CompareTrees) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 380)
        super.init(window: window)


        explanationLabel.textColor = .secondaryLabelColor
        explanationLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        headlineLabel.font = NSFont.boldSystemFont(ofSize: 13)
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.maximumNumberOfLines = 2
        notesLabel.isSelectable = true
        differenceLabel.isSelectable = true
        differenceLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel("Distances between the trees")
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        copyButton.target = self
        copyButton.action = #selector(copyComparison(_:))
        copyButton.toolTip = "Copy the table, to paste into a spreadsheet or a document"
        exportButton.target = self
        exportButton.action = #selector(exportComparison(_:))
        exportButton.toolTip = "Save the table as a text file with tabs between its columns"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let rows: [NSView] = [headlineLabel, explanationLabel, notesLabel, scrollView, differenceLabel, buttons]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(4, after: headlineLabel)
        stack.setCustomSpacing(14, after: explanationLabel)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in rows {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()

        // the trees belong to other tools: the table follows them
        NotificationCenter.default.addObserver(self, selector: #selector(treesMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("CompareTreesWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func treesMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        // (many changes arrive together: the table is made once they have settled)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(reload), object: nil)
        perform(#selector(reload), with: nil, afterDelay: 0.3)
    }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
    }

    /// Work the distances out now, and show them.
    @objc func reload() {
        show(tool.compare())
    }

    private func show(_ comparison: TreeComparison) {
        self.comparison = comparison
        explanationLabel.stringValue = comparison.measure.explanation
        headlineLabel.stringValue = comparison.headline
        notesLabel.stringValue = comparison.lines.joined(separator: "\n")
        notesLabel.isHidden = comparison.lines.isEmpty

        // a column for the names of the trees, and one for each tree, by its number
        // (a table of very many trees takes long to make: it has the first of them only)
        let shown = min(comparison.labels.count, CompareTrees.mostTreesInTable)
        if shown < comparison.labels.count {
            notesLabel.stringValue = (comparison.lines + ["There are too many trees to show all pairwise distances between them in a table. Only the distances between the first \(shown) trees are shown. Use the Copy or Export buttons to see all of the distances."]).joined(separator: "\n")
            notesLabel.isHidden = false
        }
        let wanted = ["tree"] + (0..<shown).map { String($0) }
        if table.tableColumns.map({ $0.identifier.rawValue }) != wanted {
            for tableColumn in table.tableColumns { table.removeTableColumn(tableColumn) }
            for id in wanted {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
                tableColumn.title = id == "tree" ? "Tree" : String((Int(id) ?? 0) + 1)
                tableColumn.width = id == "tree" ? 240 : 48
                tableColumn.minWidth = id == "tree" ? 80 : 30
                if id != "tree" { tableColumn.headerCell.alignment = .right }
                table.addTableColumn(tableColumn)
            }
        }
        for tableColumn in table.tableColumns {
            if let index = Int(tableColumn.identifier.rawValue), index < comparison.labels.count {
                tableColumn.width = comparison.measure.isCount ? 48 : 68
                tableColumn.headerToolTip = comparison.labels[index]
            }
        }
        table.reloadData()
        copyButton.isEnabled = comparison.labels.count >= 2
        exportButton.isEnabled = comparison.labels.count >= 2
        showDifference()
    }

    /// Under the table: where the two trees that are selected differ.
    private func showDifference() {
        let selected = Array(table.selectedRowIndexes)
        differenceLabel.isHidden = comparison.labels.count < 2
        if selected.count == 2 {
            differenceLabel.stringValue = comparison.disagreement(selected[0], selected[1])
            differenceLabel.textColor = .labelColor
        } else {
            differenceLabel.stringValue = CompareTreesWindowController.selectTwo
            differenceLabel.textColor = .secondaryLabelColor
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return min(comparison.labels.count, CompareTrees.mostTreesInTable)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < comparison.labels.count else { return nil }
        guard let column = Int(id) else {
            let field = NSTextField(labelWithString: "\(row + 1)  \(comparison.labels[row])")
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = comparison.labels[row]
            return field
        }
        guard column < comparison.labels.count else { return nil }
        let distance = comparison.distances[row][column]
        let field = NSTextField(labelWithString: distance.map { comparison.measure.text($0) } ?? "–")
        field.alignment = .right
        // (a tree is at no distance from itself: said faintly)
        if row == column || distance == nil { field.textColor = .tertiaryLabelColor }
        field.toolTip = row == column ? comparison.labels[row] : comparison.tip(row, column)
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showDifference()
    }

    @objc func copyComparison(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(comparison.text, forType: .string)
    }

    @objc func exportComparison(_ sender: Any?) {
        guard let window = self.window else { return }
        let text = comparison.text
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tree distances.tsv"
        panel.allowedContentTypes = [UTType.tabSeparatedText, UTType.plainText]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert.runInfoAlert(message: "The table could not be saved.", infoText: error.localizedDescription)
            }
        }
    }
}


// MARK: - The MDS Tool
//
// The MDS Tool shows things as points on a plane, placed by the distances between them
// (multidimensional scaling): the trees of a Compare Trees tool, whose distances come through
// its vermilion diamond inlet, or the taxa of a Distance Matrix tool of PAUP*, whose distances come through
// its green star inlet. Several MDS Tools can be joined to one such tool, each with its own scaling.

/// What an MDS Tool plots: the things by name, and the distances between them.
struct MDSSubject {
    enum Kind { case nothing, trees, taxa, alignments }
    var kind = Kind.nothing
    /// What each thing is called, and what it belongs to (the points are colored by it).
    var labels: [String] = []
    var sources: [String] = []
    var distances: [[Double?]] = []
    /// A number that is the same for the same distances.
    var fingerprint = 0
    /// What is said when there is nothing to plot.
    var headline = MDSWindowController.noSource
    var notes: [String] = []
    /// The comparison of the trees, for saying where two of them differ.
    var comparison: TreeComparison?
    /// The comparison of the sampled alignments, for saying how far apart two of them are.
    var alignmentComparison: AlignmentComparison?
    /// What the distances are, in a few words: "Robinson–Foulds distances", "distances (primates)".
    var distancesName = "distances"

    /// What one thing is called: "tree" or "taxon".
    var noun: (one: String, many: String) {
        switch kind {
        case .taxa: return ("taxon", "taxa")
        case .alignments: return ("sample", "samples")
        default: return ("tree", "trees")
        }
    }
}

@objcMembers
class MDSTool: Connectable {

    /// How the points are placed in the plot.
    var scaling: TreeScaling = .classical { didSet { if scaling != oldValue { settingsDidChange() } } }
    /// Which of the distance matrices of a Distance Matrix tool is plotted (it has one for each matrix of data).
    var matrixIndex = 0 { didSet { if matrixIndex != oldValue { settingsDidChange() } } }
    /// Which two axes are shown: 0 for the first and second, 1 for the first and third, 2 for the second and third.
    var axisChoice = 0 { didSet { if axisChoice != oldValue { settingsDidChange() } } }
    /// Whether what each point is called is written next to it.
    var showsNames = false { didSet { if showsNames != oldValue { settingsDidChange() } } }

    /// Whether the plot is in three dimensions, and can be turned with the mouse.
    var isThreeDimensional = false { didSet { if isThreeDimensional != oldValue { settingsDidChange() } } }

    static let axisPairs: [(Int, Int)] = [(0, 1), (0, 2), (1, 2)]
    static let axisTitles = ["Axis 1 and axis 2", "Axis 1 and axis 3", "Axis 2 and axis 3"]

    /// The two axes that are shown. (Non-metric scaling has only two.)
    var axisPair: (Int, Int) {
        return scaling == .classical ? MDSTool.axisPairs[min(max(axisChoice, 0), 2)] : (0, 1)
    }
    /// How the plot looks: the color behind it (nil for that of the window), how wide a point
    /// is, and the colors of the points of the tools that were given one.
    var background: NSColor? { didSet { if background != oldValue { settingsDidChange() } } }
    var dotSize: Double = Double(TreeSpacePlotView.usualDotSize) { didSet { if dotSize != oldValue { settingsDidChange() } } }
    var dotColors: [String: NSColor] = [:] { didSet { if dotColors != oldValue { settingsDidChange() } } }

    func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.mds.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treeDistances), Connector(type: .paupDistances), Connector(type: .alignmentDistances)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // (a tool saved before it took the distances between taxa is given the inlet for them)
        if !inlets.contains(where: { $0.type == .paupDistances }) { inlets.append(Connector(type: .paupDistances)) }
        // (and one saved before it took the distances between sampled alignments, the inlet for those)
        if !inlets.contains(where: { $0.type == .alignmentDistances }) { inlets.append(Connector(type: .alignmentDistances)) }
        scaling = TreeScaling(rawValue: aDecoder.decodeInteger(forKey: "scalingOfPlot")) ?? .classical
        matrixIndex = aDecoder.decodeInteger(forKey: "matrixOfPlot")
        axisChoice = aDecoder.decodeInteger(forKey: "axesOfPlot")
        showsNames = aDecoder.decodeBool(forKey: "namesOnPlot")
        isThreeDimensional = aDecoder.decodeBool(forKey: "plotInThreeDimensions")
        background = aDecoder.decodeObject(forKey: "backgroundOfPlot") as? NSColor
        if aDecoder.containsValue(forKey: "dotSizeOfPlot") { dotSize = aDecoder.decodeDouble(forKey: "dotSizeOfPlot") }
        dotColors = aDecoder.decodeObject(forKey: "dotColorsOfPlot") as? [String: NSColor] ?? [:]
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(scaling.rawValue, forKey: "scalingOfPlot")
        coder.encode(matrixIndex, forKey: "matrixOfPlot")
        coder.encode(axisChoice, forKey: "axesOfPlot")
        coder.encode(showsNames, forKey: "namesOnPlot")
        coder.encode(isThreeDimensional, forKey: "plotInThreeDimensions")
        coder.encode(background, forKey: "backgroundOfPlot")
        coder.encode(dotSize, forKey: "dotSizeOfPlot")
        coder.encode(dotColors, forKey: "dotColorsOfPlot")
    }

    /// The Compare Trees tool the distances between trees come from.
    var source: CompareTrees? {
        return analysis.arrows.first { $0.type == .treeDistances && $0.to === self }?.from as? CompareTrees
    }

    /// The Compare Alignments tool the distances between sampled alignments come from.
    var alignmentSource: CompareAlignments? {
        return analysis.arrows.first { $0.type == .alignmentDistances && $0.to === self }?.from as? CompareAlignments
    }

    /// The Distance Matrix tool of PAUP* the distances between taxa come from.
    var matrixSource: Parsimony? {
        return analysis.arrows.first { $0.type == .paupDistances && $0.to === self }?.from as? Parsimony
    }

    /// Whether there are distances to plot.
    var hasDistances: Bool {
        if let source = source { return source.hasTrees }
        if let source = alignmentSource { return source.hasAlignments }
        return !(matrixSource?.distanceMatrices.isEmpty ?? true)
    }

    var connectionProblems: [String] {
        return source == nil && matrixSource == nil && alignmentSource == nil ? ["No Compare Trees tool, Compare Alignments tool or Distance Matrix tool is connected to an inlet."] : []
    }

    /// What is plotted, as it is now: the trees of the Compare Trees tool, if one is joined;
    /// if not, the taxa of the Distance Matrix tool.
    func subject() -> MDSSubject {
        var subject = MDSSubject()
        if let source = source {
            let comparison = source.compare()
            subject.kind = .trees
            subject.labels = comparison.labels
            subject.sources = comparison.sources
            subject.distances = comparison.distances
            subject.fingerprint = comparison.fingerprint
            subject.headline = comparison.headline
            subject.notes = comparison.lines
            subject.comparison = comparison
            subject.distancesName = "\(comparison.measure.title) distances" + (comparison.rooted && comparison.measure.usesRoot ? ", as rooted trees" : "")
            if matrixSource != nil { subject.notes.append("A Distance Matrix tool is connected too. The plot is of the trees; remove the vermilion diamond arrow to plot the taxa.") }
            return subject
        }
        if let source = alignmentSource {
            let comparison = source.compare()
            subject.kind = .alignments
            subject.labels = comparison.labels
            subject.sources = comparison.sources
            subject.distances = comparison.distances
            subject.fingerprint = comparison.fingerprint
            subject.headline = comparison.labels.count < 2 ? comparison.headline : "There are too few samples to plot."
            subject.notes = comparison.lines
            subject.alignmentComparison = comparison
            subject.distancesName = comparison.distancesName
            if matrixSource != nil { subject.notes.append("A Distance Matrix tool is connected too. The plot is of the sampled alignments; remove the green diamond arrow to plot the taxa.") }
            return subject
        }
        guard let matrices = matrixSource?.distanceMatrices else { return subject }
        subject.kind = .taxa
        guard !matrices.isEmpty else {
            subject.headline = "The Distance Matrix tool has no distances yet. Run the analysis to work them out."
            return subject
        }
        let matrix = matrices[min(max(matrixIndex, 0), matrices.count - 1)]
        subject.labels = matrix.names
        subject.sources = matrix.names.map { _ in matrix.title }
        subject.distances = matrix.values
        subject.headline = "There are too few taxa to plot."
        subject.distancesName = matrix.title.isEmpty ? "distances" : "distances (\(matrix.title))"
        var hasher = Hasher()
        hasher.combine(matrix.title); hasher.combine(matrix.names)
        for row in matrix.values { for value in row { hasher.combine(value) } }
        let hash = hasher.finalize()
        subject.fingerprint = hash == 0 ? 1 : hash
        return subject
    }

    /// The plot as it was last made, and what it was made of.
    private var lastSpace: (fingerprint: Int, scaling: TreeScaling, dimensions: Int, space: TreeSpace)?

    /// What is plotted, and where its points are. (The points are not placed again while the
    /// distances and the scaling stay the same.)
    func plot() -> (subject: MDSSubject, space: TreeSpace) {
        let subject = self.subject()
        // (the non-metric scaling is done in as many dimensions as are shown)
        let dimensions = isThreeDimensional ? 3 : 2
        guard subject.fingerprint != 0 else { return (subject, TreeSpace(distances: subject.distances, scaling: scaling, dimensions: dimensions)) }
        if let last = lastSpace, last.fingerprint == subject.fingerprint, last.scaling == scaling, last.dimensions == dimensions || scaling == .classical {
            return (subject, last.space)
        }
        let space = TreeSpace(distances: subject.distances, scaling: scaling, dimensions: dimensions)
        lastSpace = (subject.fingerprint, scaling, dimensions, space)
        return (subject, space)
    }
}

/// The settings of an MDS Tool (its information button): how the points are placed, which
/// matrix and which axes are plotted, and whether the names are written. A setting is taken up
/// as soon as it is changed, so that a plot that is open shows it; Cancel puts them back.
class MDSSettingsController: NSObject {

    let tool: MDSTool
    let scalingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let matrixPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let axesPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let namesCheckbox = NSButton(checkboxWithTitle: "Write the names next to the points", target: nil, action: nil)
    let explanationLabel = NSTextField(wrappingLabelWithString: "")
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 210))
    private let before: (scaling: TreeScaling, matrix: Int, axes: Int, names: Bool)

    init(tool: MDSTool) {
        self.tool = tool
        before = (tool.scaling, tool.matrixIndex, tool.axisChoice, tool.showsNames)
        super.init()
        for scaling in TreeScaling.allCases {
            scalingPopUp.addItem(withTitle: scaling.title)
            scalingPopUp.lastItem?.tag = scaling.rawValue
        }
        scalingPopUp.toolTip = "How the points are placed in the plot"
        let matrices = tool.source == nil ? (tool.matrixSource?.distanceMatrices ?? []) : []
        matrixPopUp.addItems(withTitles: matrices.map { $0.title })
        matrixPopUp.toolTip = "Which of the distance matrices of the Distance Matrix tool is plotted"
        axesPopUp.addItems(withTitles: MDSTool.axisTitles)
        axesPopUp.toolTip = "Which two axes of the classical scaling are shown. The first axis has the most of the variation of the distances, the third the least of the three."
        namesCheckbox.toolTip = "Write the name of each tree or taxon next to its point"
        explanationLabel.textColor = .secondaryLabelColor
        explanationLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        for control in [scalingPopUp, matrixPopUp, axesPopUp, namesCheckbox] as [NSControl] {
            control.target = self
            control.action = #selector(changed(_:))
        }
        func row(_ title: String, _ control: NSView) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.alignment = .right
            label.widthAnchor.constraint(equalToConstant: 70).isActive = true
            let row = NSStackView(views: [label, control])
            row.orientation = .horizontal
            row.spacing = 8
            return row
        }
        var rows: [NSView] = [row("Scaling:", scalingPopUp), explanationLabel]
        if matrices.count >= 2 { rows.append(row("Matrix:", matrixPopUp)) }
        rows += [row("Show:", axesPopUp), row("", namesCheckbox)]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
        ])
        show()
    }

    /// The controls as the tool is set.
    func show() {
        scalingPopUp.selectItem(withTag: tool.scaling.rawValue)
        if matrixPopUp.numberOfItems > 0 { matrixPopUp.selectItem(at: min(max(tool.matrixIndex, 0), matrixPopUp.numberOfItems - 1)) }
        axesPopUp.selectItem(at: min(max(tool.axisChoice, 0), 2))
        // (non-metric scaling places the points on two axes only)
        axesPopUp.isEnabled = tool.scaling == .classical && !tool.isThreeDimensional
        namesCheckbox.state = tool.showsNames ? .on : .off
        explanationLabel.stringValue = MDSWindowController.explanation(of: tool.scaling)
    }

    /// A control was changed: the tool is set as the controls are.
    @objc func changed(_ sender: Any?) {
        tool.scaling = TreeScaling(rawValue: scalingPopUp.selectedTag()) ?? .classical
        if matrixPopUp.numberOfItems > 0 { tool.matrixIndex = max(matrixPopUp.indexOfSelectedItem, 0) }
        tool.axisChoice = max(axesPopUp.indexOfSelectedItem, 0)
        tool.showsNames = namesCheckbox.state == .on
        show()
    }

    /// The tool as it was before the settings were shown.
    func restore() {
        tool.scaling = before.scaling
        tool.matrixIndex = before.matrix
        tool.axisChoice = before.axes
        tool.showsNames = before.names
    }
}

extension MDSTool {

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = descriptiveName
        alert.informativeText = "These settings control how the multi-dimensional scaling (MDS) plot is constructed. You can see the plot by pressing the magnifying glass on the tool."
        let settings = MDSSettingsController(tool: self)
        alert.accessoryView = settings.view
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response != .alertFirstButtonReturn { settings.restore() }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

/// The window of an MDS Tool (its magnifying glass). From the top: how the plot looks, what
/// the plot is of, the plot, what is said of the points that are selected, and the buttons to
/// copy and save the plot. How the plot is made is set by the information button of the tool.
class MDSWindowController: NSWindowController {

    let tool: MDSTool
    /// The switch between the flat plot and the plot in three dimensions.
    let dimensionSwitch = NSSegmentedControl(labels: ["2D", "3D"], trackingMode: .selectOne, target: nil, action: nil)
    let backgroundWell = NSColorWell()
    let dotSizeSlider = NSSlider(value: Double(TreeSpacePlotView.usualDotSize), minValue: 2, maxValue: 24, target: nil, action: nil)
    /// A color for the points of each tool, in the order of the list on the plot.
    private(set) var dotWells: [NSColorWell] = []
    private let dotWellsRow = NSStackView()
    private let dotsLabel = NSTextField(labelWithString: "Dots:")
    let defaultsButton = NSButton(title: "Defaults", target: nil, action: nil)
    let headlineLabel = NSTextField(labelWithString: "")
    let notesLabel = NSTextField(wrappingLabelWithString: "")
    let plotView = TreeSpacePlotView()
    let differenceLabel = NSTextField(wrappingLabelWithString: "")
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    private(set) var subject = MDSSubject()
    private(set) var space = TreeSpace()
    /// The points that are selected, by their place among what is plotted: no more than two, the last two that were clicked.
    private(set) var selected: [Int] = []

    /// How the plot in three dimensions is turned: said under the plot.
    static let turnHint = "Drag in the middle of the plot to roll it. Drag near its edge, or hold down Shift, to turn it in its plane. Double-click to start again."
    let turnHintLabel = NSTextField(wrappingLabelWithString: MDSWindowController.turnHint)

    static let noSource = "Connect a Compare Trees tool (vermilion diamond), a Compare Alignments tool (green diamond) or a Distance Matrix tool (green star) to an inlet, to plot its distances."
    /// No more tools than this have a color of their own to set.
    static let mostDotWells = 9

    static func selectTwo(_ many: String) -> String {
        return "Click two \(many) in the plot (hold down Command for the second) to see how far apart they are."
    }

    static func explanation(of scaling: TreeScaling) -> String {
        switch scaling {
        case .classical:
            return "Classical scaling: the distances between the points are as near as can be to the distances that were given. The percentage given for each axis is the part of the variation of the distances that lies along it."
        case .nonMetric:
            return "Non-metric scaling: only the order of the distances is kept. Things that are farther apart are placed farther apart. A stress near 0 is a good fit; above 0.2 it is a poor one."
        }
    }

    init(tool: MDSTool) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 460)
        super.init(window: window)

        // how the plot looks
        backgroundWell.target = self
        backgroundWell.action = #selector(looksChanged(_:))
        backgroundWell.toolTip = "The color behind the plot"
        dotSizeSlider.target = self
        dotSizeSlider.action = #selector(looksChanged(_:))
        dotSizeSlider.toolTip = "How large the points are"
        dotSizeSlider.controlSize = .small
        dotSizeSlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        backgroundWell.widthAnchor.constraint(equalToConstant: 38).isActive = true
        backgroundWell.heightAnchor.constraint(equalToConstant: 22).isActive = true
        dotWellsRow.orientation = .horizontal
        dotWellsRow.spacing = 4
        defaultsButton.target = self
        defaultsButton.action = #selector(restoreDefaultLooks(_:))
        defaultsButton.controlSize = .small
        defaultsButton.bezelStyle = .rounded
        defaultsButton.toolTip = "Go back to the usual background, size and colors"
        dimensionSwitch.target = self
        dimensionSwitch.action = #selector(dimensionsChanged(_:))
        dimensionSwitch.toolTip = "2D: the plot on two axes. 3D: the plot on three axes; drag in it to turn it."
        let looksRow = NSStackView(views: [dimensionSwitch, NSTextField(labelWithString: "Background:"), backgroundWell,
                                           NSTextField(labelWithString: "Dot size:"), dotSizeSlider, dotsLabel, dotWellsRow, defaultsButton])
        looksRow.orientation = .horizontal
        looksRow.spacing = 8
        looksRow.setCustomSpacing(18, after: dimensionSwitch)
        looksRow.setCustomSpacing(18, after: backgroundWell)
        looksRow.setCustomSpacing(18, after: dotSizeSlider)
        looksRow.setCustomSpacing(18, after: dotWellsRow)

        headlineLabel.font = NSFont.boldSystemFont(ofSize: 13)
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.maximumNumberOfLines = 2
        notesLabel.isSelectable = true
        differenceLabel.isSelectable = true
        differenceLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        plotView.setAccessibilityLabel("Plot")
        plotView.onClick = { [weak self] tree, extend in self?.click(tree, extend: extend) }

        copyButton.target = self
        copyButton.action = #selector(copyPlot(_:))
        copyButton.toolTip = "Copy the plot as a picture, and the places of the points as text"
        exportButton.target = self
        exportButton.action = #selector(exportPlot(_:))
        exportButton.toolTip = "Save the plot as a picture, or the places of the points as a text file"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        turnHintLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        turnHintLabel.textColor = .secondaryLabelColor
        let rows: [NSView] = [looksRow, headlineLabel, notesLabel, plotView, differenceLabel, turnHintLabel, buttons]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(14, after: looksRow)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in rows {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        plotView.setContentHuggingPriority(.defaultLow, for: .vertical)
        plotView.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()

        // the distances belong to other tools: the plot follows them
        NotificationCenter.default.addObserver(self, selector: #selector(distancesMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("MDSWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func distancesMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(reload), object: nil)
        perform(#selector(reload), with: nil, afterDelay: 0.3)
    }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
    }

    /// The plot was switched between two dimensions and three.
    @objc func dimensionsChanged(_ sender: Any?) {
        tool.isThreeDimensional = dimensionSwitch.selectedSegment == 1
        reload()
    }

    /// The background, the size of the points or one of their colors was set.
    @objc func looksChanged(_ sender: Any?) {
        if sender as AnyObject? === backgroundWell { tool.background = backgroundWell.color }
        tool.dotSize = dotSizeSlider.doubleValue.rounded()
        if let well = sender as? NSColorWell, let index = dotWells.firstIndex(of: well), index < plotView.distinctSources.count {
            tool.dotColors[plotView.distinctSources[index]] = well.color
        }
        showLooks()
    }

    @objc func restoreDefaultLooks(_ sender: Any?) {
        tool.background = nil
        tool.dotSize = Double(TreeSpacePlotView.usualDotSize)
        tool.dotColors = [:]
        showLooks()
    }

    /// The plot and the controls as the tool says the plot looks.
    private func showLooks() {
        plotView.background = tool.background
        plotView.dotSize = CGFloat(tool.dotSize)
        plotView.dotColors = tool.dotColors
        backgroundWell.color = tool.background ?? NSColor.textBackgroundColor
        dotSizeSlider.doubleValue = tool.dotSize
        // a well for the points of each tool
        let sources = Array(plotView.distinctSources.prefix(MDSWindowController.mostDotWells))
        if dotWells.count != sources.count {
            for well in dotWells { dotWellsRow.removeView(well) }
            dotWells = sources.map { _ in
                let well = NSColorWell()
                well.target = self
                well.action = #selector(looksChanged(_:))
                well.widthAnchor.constraint(equalToConstant: 30).isActive = true
                well.heightAnchor.constraint(equalToConstant: 22).isActive = true
                dotWellsRow.addView(well, in: .leading)
                return well
            }
        }
        for (well, source) in zip(dotWells, sources) {
            well.color = plotView.color(ofSource: source)
            well.toolTip = sources.count > 1 ? "The color of the points of \(source)" : "The color of the points"
        }
        dotsLabel.isHidden = sources.isEmpty
        dotWellsRow.isHidden = sources.isEmpty
    }

    /// Place the points now, and show them.
    @objc func reload() {
        let (subject, space) = tool.plot()
        let sameThings = subject.labels == self.subject.labels
        self.subject = subject
        self.space = space
        if !sameThings { selected = [] }
        var notes = subject.notes
        if space.message == nil {
            let how = (tool.scaling == .classical ? "classical" : "non-metric") + (tool.isThreeDimensional ? " scaling, three dimensions" : "")
            headlineLabel.stringValue = "\(space.trees.count) \(subject.noun.many), placed by their \(subject.distancesName) (\(how)\(tool.isThreeDimensional ? "" : " scaling"))."
            if space.leftOut > 0 {
                notes.append("\(space.leftOut) \(space.leftOut == 1 ? "\(subject.noun.one) has" : "\(subject.noun.many) have") no distance to the others, and \(space.leftOut == 1 ? "is" : "are") not in the plot.")
            }
        } else {
            headlineLabel.stringValue = subject.headline
        }
        notesLabel.stringValue = notes.joined(separator: "\n")
        notesLabel.isHidden = notes.isEmpty
        plotView.labels = subject.labels
        plotView.sources = subject.sources
        plotView.space = space
        plotView.axisPair = tool.axisPair
        plotView.showsNames = tool.showsNames
        plotView.isThreeDimensional = tool.isThreeDimensional
        turnHintLabel.isHidden = !tool.isThreeDimensional || space.message != nil
        dimensionSwitch.selectedSegment = tool.isThreeDimensional ? 1 : 0
        copyButton.isEnabled = space.message == nil
        exportButton.isEnabled = space.message == nil
        showLooks()
        showDifference()
    }

    /// A point was clicked in the plot: it is selected; with the Command key, with the one that was selected before.
    func click(_ tree: Int, extend: Bool) {
        if extend {
            if let index = selected.firstIndex(of: tree) { selected.remove(at: index) } else { selected = Array((selected + [tree]).suffix(2)) }
        } else {
            selected = [tree]
        }
        showDifference()
    }

    /// Under the plot: how far apart the two points that are selected are; of two trees, where they differ.
    private func showDifference() {
        plotView.selected = IndexSet(selected)
        differenceLabel.isHidden = space.message != nil
        differenceLabel.textColor = .labelColor
        if selected.count == 2, selected.allSatisfy({ $0 < subject.labels.count }) {
            let (i, j) = (min(selected[0], selected[1]), max(selected[0], selected[1]))
            if let comparison = subject.comparison {
                let distance = comparison.distances[i][j].map { "Distance \(comparison.measure.text($0)). " } ?? ""
                differenceLabel.stringValue = distance + comparison.disagreement(i, j)
            } else if let comparison = subject.alignmentComparison, j < comparison.labels.count {
                differenceLabel.stringValue = comparison.tip(i, j)
            } else {
                let distance = subject.distances[i][j].map { String(format: "%.5g", $0) } ?? "not known"
                differenceLabel.stringValue = "The distance between \(subject.labels[i]) and \(subject.labels[j]) is \(distance)."
            }
        } else if selected.count == 1, selected[0] < subject.labels.count {
            differenceLabel.stringValue = "\(selected[0] + 1)  \(subject.labels[selected[0]])"
        } else {
            differenceLabel.stringValue = MDSWindowController.selectTwo(subject.noun.many)
            differenceLabel.textColor = .secondaryLabelColor
        }
    }

    /// The plot as a picture, with the places of the points as text.
    @objc func copyPlot(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let picture = plotView.picture(asPDF: true) { pasteboard.setData(picture, forType: .pdf) }
        pasteboard.setString(placesText, forType: .string)
    }

    /// Where the points are, as text with tabs between its columns.
    var placesText: String {
        let text = space.text(labels: subject.labels, sources: subject.sources)
        if subject.kind == .alignments { return text.replacingOccurrences(of: "Tree\tTool\t", with: "Sample\tRun\t") }
        return subject.kind == .taxa ? text.replacingOccurrences(of: "Tree\tTool\t", with: "Taxon\tMatrix\t") : text
    }

    /// The forms the plot can be saved in.
    enum PlotFormat: Int, CaseIterable {
        case pdf, png, places

        var title: String {
            switch self {
            case .pdf: return "Picture (PDF)"
            case .png: return "Picture (PNG)"
            case .places: return "Places of the points (text)"
            }
        }

        var type: UTType {
            switch self {
            case .pdf: return .pdf
            case .png: return .png
            case .places: return .tabSeparatedText
            }
        }
    }

    /// The plot in one of the forms it can be saved in.
    func plotData(as format: PlotFormat) -> Data? {
        switch format {
        case .pdf: return plotView.picture(asPDF: true)
        case .png: return plotView.picture(asPDF: false)
        case .places: return placesText.data(using: .utf8)
        }
    }

    private weak var exportPanel: NSSavePanel?

    @objc private func exportFormatChanged(_ sender: NSPopUpButton) {
        guard let format = PlotFormat(rawValue: sender.selectedTag()) else { return }
        exportPanel?.allowedContentTypes = [format.type]
    }

    @objc func exportPlot(_ sender: Any?) {
        guard let window = self.window else { return }
        let panel = NSSavePanel()
        let formats = NSPopUpButton(frame: .zero, pullsDown: false)
        for format in PlotFormat.allCases {
            formats.addItem(withTitle: format.title)
            formats.lastItem?.tag = format.rawValue
        }
        formats.target = self
        formats.action = #selector(exportFormatChanged(_:))
        let row = NSStackView(views: [NSTextField(labelWithString: "Save as:"), formats])
        row.orientation = .horizontal
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        panel.accessoryView = row
        panel.nameFieldStringValue = subject.kind == .taxa ? "taxon plot" : (subject.kind == .alignments ? "alignment plot" : "tree plot")
        panel.allowedContentTypes = [PlotFormat.pdf.type]
        exportPanel = panel
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self = self else { return }
            let format = PlotFormat(rawValue: formats.selectedTag()) ?? .pdf
            do {
                guard let data = self.plotData(as: format) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url, options: .atomic)
            } catch {
                NSAlert.runInfoAlert(message: "The plot could not be saved.", infoText: error.localizedDescription)
            }
        }
    }
}
