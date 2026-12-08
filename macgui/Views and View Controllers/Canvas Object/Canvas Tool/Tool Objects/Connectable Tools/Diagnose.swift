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
                let value = field.doubleValue
                // (what is not a number, or is out of range, leaves the setting as it was)
                if value.isFinite, setting.range.contains(value) { setting.apply(value) }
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
                                                  : "No Number Set tool (or Number Set Summary tool) is connected to its inlet."]
    }

    override var hasSamples: Bool {
        return !(source?.traces.isEmpty ?? true)
    }

    override var settingsExplanation: String {
        return "The tool looks for signs that the chain had not converged in the samples of each parameter of the Number Set tool, without their burn-in. The effective sample size (ESS) is how many independent samples the chain is worth. The scale reduction factor compares the spread within runs (and within the halves of each run) with the spread of all the samples: it is near 1 when they agree. The Geweke deviate compares the start of a run with its end. The diagnosis is shown by the magnifying glass on the tool."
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
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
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
                                                : "No Tree Set tool (or Tree Set Summary tool) is connected to its inlet."]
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
        return "The tool looks for signs that the chain had not converged in the trees of the Tree Set tool, without their burn-in. It compares how often each group of taxa is found in each run (or, with a single run, in each half of it): the average standard deviation of those frequencies (ASDSF) is near zero when the runs agree. The effective sample size (ESS) of the trees is worked out from how far each tree is from some trees of the sample, and that of each group from where in the run it is found. The length of the tree is judged as a parameter is. The diagnosis is shown by the magnifying glass on the tool."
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
// come through its red inlet, from any tools that have trees. The distances are worked out in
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
            return "For each branch, the difference between its length in one tree and its length in the other; a branch that is in only one tree counts with its whole length. The distance is the sum of these differences. (Robinson and Foulds, 1979.)"
        case .branchScore:
            return "For each branch, the difference between its length in one tree and its length in the other; a branch that is in only one tree counts with its whole length. The distance is the square root of the sum of the squared differences. (Kuhner and Felsenstein, 1994.)"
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
        /// The tool the tree came from (the points of a plot are coloured by it).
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
    var headline = "Connect tools that have trees to the red inlet, to compare their trees."
    /// What else is said: trees that were left out, trees on other taxa.
    var lines: [String] = []

    /// The groups of each tree, for saying where two trees differ.
    private var groups: [Set<Set<String>>] = []
    private var taxa: [Set<String>] = []
    /// Whether each tree has branch lengths.
    private var hasLengths: [Bool] = []
    /// Whether the distances were left out because they would take too long.
    private var tooMuch = false

    /// No more work than this is done for one table (about a second or two): of the measures
    /// that pair the groups or count the fours, and of those that only add up.
    static var mostWork = 1.0e8
    static var mostQuickWork = 5.0e9
    /// A number that is the same for the same trees and settings (0 if it was not worked out):
    /// what is made of a comparison need not be made again while it stays the same.
    var fingerprint = 0

    init() {}

    init(entries: [Entry], measure: TreeDistanceMeasure, rooted asRooted: Bool, leftOut: Int = 0) {
        self.measure = measure
        self.rooted = asRooted
        // (a measure that makes nothing of the root is worked out the same either way)
        let rooted = asRooted && measure.usesRoot
        labels = entries.map { $0.label }
        sources = entries.map { $0.source }
        for entry in entries {
            let names = Set(entry.tree.tSequence.filter { $0.isLeaf }.map { $0.name })
            taxa.append(names)
            let reference = names.min() ?? ""
            groups.append(CredibleSetOfTrees.groups(of: entry.tree, all: names, reference: reference, rooted: rooted) ?? [])
            // (a tree that is fully resolved has this many groups; so twice as many can differ)
            switch measure {
            case .robinsonFoulds: largest.append(Double(2 * max(names.count - (rooted ? 2 : 3), 0)))
            case .normalizedRobinsonFoulds: largest.append(names.count > (rooted ? 2 : 3) ? 1 : 0)
            default: largest.append(0)      // (nothing is said of the largest distance)
            }
            hasLengths.append(entry.tree.hasBranchLengths)
        }
        // what the other measures need of each tree, and whether there is too much to do
        let count = entries.count
        var shapes: [TreeShape] = []
        var quartets: [[UInt8]] = []
        if measure != .robinsonFoulds && measure != .normalizedRobinsonFoulds {
            let pairs = Double(count * (count + 1) / 2)
            let most = Double(taxa.map { $0.count }.max() ?? 0)
            switch measure {
            case .matchingSplit, .clusteringInformation: tooMuch = pairs * most * most * most > TreeComparison.mostWork
            case .quartet: tooMuch = pairs * most * most * most * most / 24 > TreeComparison.mostWork
            case .pathDifference, .pathLengthDifference: tooMuch = pairs * most * most > TreeComparison.mostQuickWork
            default: tooMuch = pairs * most * 40 > TreeComparison.mostQuickWork
            }
            if !tooMuch {
                let withPaths = measure == .quartet || measure == .pathDifference || measure == .pathLengthDifference
                shapes = entries.map { TreeShape(tree: $0.tree, rooted: rooted, withPaths: withPaths) }
            }
            if measure == .quartet && !tooMuch { quartets = shapes.map { $0.quartets() } }
        }
        // the sets of taxa as numbers: two numbers are quicker to compare than two sets of names
        var numberOfTaxa: [Set<String>: Int] = [:]
        let taxaNumber: [Int] = taxa.map { names in
            if let number = numberOfTaxa[names] { return number }
            numberOfTaxa[names] = numberOfTaxa.count
            return numberOfTaxa.count - 1
        }
        // the groups of each tree as bits, a bit for each group that any tree has: the groups in
        // one tree and not in another are then counted a word at a time
        var numberOfGroup: [Set<String>: Int] = [:]
        let numbered: [[Int]] = groups.map { $0.map { group -> Int in
            if let number = numberOfGroup[group] { return number }
            numberOfGroup[group] = numberOfGroup.count
            return numberOfGroup.count - 1
        } }
        let words = max((numberOfGroup.count + 63) / 64, 1)
        var groupBits = Array(repeating: UInt64(0), count: count * words)
        for (tree, numbers) in numbered.enumerated() {
            for number in numbers { groupBits[tree * words + number / 64] |= UInt64(1) << UInt64(number % 64) }
        }
        // the branches of each tree with their lengths, in the order of a number for each branch
        // that any tree has: the branches of two trees are then gone through side by side
        var branchNumbers: [[Int]] = [], branchLengths: [[Double]] = []
        if (measure == .weightedRobinsonFoulds || measure == .branchScore) && !tooMuch {
            var numberOfBranch: [[UInt64]: Int] = [:]
            for shape in shapes {
                let branches = shape.lengths.map { branch -> (Int, Double) in
                    if let number = numberOfBranch[branch.key] { return (number, branch.value) }
                    numberOfBranch[branch.key] = numberOfBranch.count
                    return (numberOfBranch.count - 1, branch.value)
                }.sorted { $0.0 < $1.0 }
                branchNumbers.append(branches.map { $0.0 })
                branchLengths.append(branches.map { $0.1 })
            }
        }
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
        var unmeasured = false
        var mismatched = false
        distances = Array(repeating: Array(repeating: nil, count: count), count: count)
        let needsLengths = measure.needsBranchLengths
        for i in 0..<count {
            let mostGroups = Double(2 * max(taxa[i].count - (rooted ? 2 : 3), 0))
            for j in i..<count {
                guard taxaNumber[i] == taxaNumber[j] else { mismatched = true; continue }
                if needsLengths && !(hasLengths[i] && hasLengths[j]) { unmeasured = true; continue }
                if tooMuch { continue }
                let distance: Double
                switch measure {
                case .robinsonFoulds, .normalizedRobinsonFoulds:
                    var differing = 0
                    groupBits.withUnsafeBufferPointer { bits in
                        for word in 0..<words { differing += (bits[i * words + word] ^ bits[j * words + word]).nonzeroBitCount }
                    }
                    if measure == .robinsonFoulds { distance = Double(differing) }
                    else { distance = mostGroups > 0 ? Double(differing) / mostGroups : 0 }
                case .matchingSplit:
                    distance = shapes[i].matchingDistance(to: shapes[j], rooted: rooted)
                case .clusteringInformation:
                    distance = shapes[i].clusteringInformationDistance(to: shapes[j])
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
                distances[i][j] = distance
                distances[j][i] = distance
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
        if unmeasured { lines.append("Some trees have no branch lengths. No distance of this kind is given for such a tree.") }
        if mismatched { lines.append("Some trees are on different taxa. No distance is given between two such trees.") }
        if leftOut > 0 {
            lines.append("Only the first \(entries.count) trees are compared: \(leftOut) more \(leftOut == 1 ? "was" : "were") left out.")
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
        let first = groups[i].subtracting(groups[j]), second = groups[j].subtracting(groups[i])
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
    /// The part of the variation of the distances that is along each of the two axes (of 1): of the classical scaling.
    var shares: [Double] = [0, 0]
    /// How badly the order of the distances in the plot agrees with that of the distances between
    /// the trees (the stress of Kruskal; 0 is perfect agreement): of the non-metric scaling.
    var stress: Double?
    /// How many trees have no place, because they have no distance to the others.
    var leftOut = 0
    /// What is said in place of the plot, where there is none.
    var message: String?

    init() { message = "A plot needs three trees or more." }

    init(distances: [[Double?]], scaling: TreeScaling = .classical) {
        self.scaling = scaling
        // the trees that have a distance to every other: those that have one to the tree with the most
        let known = distances.map { row in row.filter { $0 != nil }.count }
        guard let fullest = known.indices.max(by: { known[$0] < known[$1] }), known[fullest] > 0 else {
            message = distances.count < 3 ? "A plot needs three trees or more." : "There are no distances to plot."
            return
        }
        var kept = distances.indices.filter { distances[fullest][$0] != nil }
        kept = kept.filter { i in kept.allSatisfy { distances[i][$0] != nil } }
        leftOut = distances.count - kept.count
        let n = kept.count
        guard n >= 3 else { message = "A plot needs three trees or more."; return }
        var delta = Array(repeating: 0.0, count: n * n)
        for i in 0..<n { let row = distances[kept[i]]; for j in 0..<n { delta[i * n + j] = row[kept[j]] ?? 0 } }
        // the squared distances, centered on the means of their rows and columns
        var b = delta.map { -0.5 * $0 * $0 }
        var rowMeans = Array(repeating: 0.0, count: n)
        var mean = 0.0
        for i in 0..<n { var sum = 0.0; for j in 0..<n { sum += b[i * n + j] }; rowMeans[i] = sum / Double(n) }
        for i in 0..<n { mean += rowMeans[i] / Double(n) }
        var trace = 0.0
        for i in 0..<n {
            for j in 0..<n { b[i * n + j] += mean - rowMeans[i] - rowMeans[j] }
            trace += b[i * n + i]
        }
        let (values, vectors) = TreeSpace.largestTwo(of: b, size: n)
        var x = Array(repeating: 0.0, count: n), y = Array(repeating: 0.0, count: n)
        for axis in 0..<2 {
            let value = values[axis]
            guard value > 1e-12 * max(trace, 1e-300) else { continue }
            shares[axis] = min(value / trace, 1)
            let root = value.squareRoot()
            for i in 0..<n { if axis == 0 { x[i] = vectors[axis][i] * root } else { y[i] = vectors[axis][i] * root } }
        }
        if scaling == .nonMetric && trace > 0 {
            stress = TreeSpace.improveByOrder(x: &x, y: &y, delta: delta, size: n)
            shares = [0, 0]
        }
        TreeSpace.settle(&x)
        TreeSpace.settle(&y)
        trees = kept
        points = (0..<n).map { NSPoint(x: x[$0], y: y[$0]) }
    }

    /// An axis can point either way: its largest part is made positive, so that the plot is always the same.
    static func settle(_ axis: inout [Double]) {
        var largest = 0.0
        for value in axis where abs(value) > abs(largest) * (1 + 1e-9) + 1e-12 { largest = value }
        if largest < 0 { for index in axis.indices { axis[index] = -axis[index] } }
    }

    /// The trees and where they are, as text with tabs between its columns.
    func text(labels: [String], sources: [String]) -> String {
        var rows = ["Tree\tTool\tAxis 1\tAxis 2"]
        for (index, tree) in trees.enumerated() {
            let label = tree < labels.count ? labels[tree] : String(tree + 1), source = tree < sources.count ? sources[tree] : ""
            rows.append("\(label)\t\(source)\t\(String(format: "%.6g", Double(points[index].x)))\t\(String(format: "%.6g", Double(points[index].y)))")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// The two largest eigenvalues of a symmetric table, with their eigenvectors.
    static func largestTwo(of b: [Double], size n: Int) -> (values: [Double], vectors: [[Double]]) {
        if n <= 150 {
            // (a small table: all of its eigenvalues, by rotations)
            let (values, vectors) = eigen(of: b, size: n)
            let order = values.indices.sorted { values[$0] > values[$1] }.prefix(2)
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
                let top = ritzValues.sorted(by: >).prefix(2), was = before.sorted(by: >).prefix(2)
                let scale = max(abs(ritzValues.map { abs($0) }.max() ?? 0), 1e-300)
                let settled = zip(top, was).allSatisfy { abs($0 - $1) <= 1e-11 * scale }
                before = ritzValues
                if settled || round == 399 { break }
            }
            q = z
            straighten(&q)
        }
        let order = ritzValues.indices.sorted { ritzValues[$0] > ritzValues[$1] }.prefix(2)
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
    static func improveByOrder(x: inout [Double], y: inout [Double], delta: [Double], size n: Int) -> Double {
        let pairCount = n * (n - 1) / 2
        guard pairCount > 0 else { return 0 }
        // the pairs of trees, from the nearest to the farthest, and where the distance changes
        var first = [Int32](), second = [Int32](), far = [Double]()
        first.reserveCapacity(pairCount); second.reserveCapacity(pairCount); far.reserveCapacity(pairCount)
        for i in 0..<n { for j in (i + 1)..<max(n, i + 1) { first.append(Int32(i)); second.append(Int32(j)); far.append(delta[i * n + j]) } }
        let order = (0..<pairCount).sorted { far[$0] < far[$1] }
        let one = order.map { Int(first[$0]) }, other = order.map { Int(second[$0]) }
        var blockOfPair = Array(repeating: 0, count: pairCount)
        var blockSizes: [Double] = []
        for (place, pair) in order.enumerated() {
            if place == 0 || far[pair] > far[order[place - 1]] { blockSizes.append(0) }
            blockOfPair[place] = blockSizes.count - 1
            blockSizes[blockSizes.count - 1] += 1
        }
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
                    let d = (dx * dx + dy * dy).squareRoot()
                    between[place] = d
                    means[blockOfPair[place]] += d
                    total += d * d
                }
            } }
            // (neighbours that are out of order are pooled, each by the number of its pairs)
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
            for place in 0..<pairCount { let difference = between[place] - fitted[blockOfPair[place]]; apart += difference * difference }
            return (apart / total).squareRoot()
        }

        let rounds = min(max(Int(2.0e8 / Double(pairCount)), 10), 300)
        var stress = fit()
        var moveX = Array(repeating: 0.0, count: n), moveY = Array(repeating: 0.0, count: n)
        for _ in 0..<rounds {
            if stress < 1e-9 { break }
            // each point is moved to where the fitted distances would have it (the step of Guttman)
            var sumOfSquares = 0.0
            for place in 0..<pairCount { let value = fitted[blockOfPair[place]]; sumOfSquares += value * value }
            guard sumOfSquares > 0 else { break }
            let scale = (Double(pairCount) / sumOfSquares).squareRoot()
            for index in 0..<n { moveX[index] = 0; moveY[index] = 0 }
            for place in 0..<pairCount where between[place] > 0 {
                let ratio = fitted[blockOfPair[place]] * scale / between[place]
                let i = one[place], j = other[place]
                let dx = ratio * (x[i] - x[j]), dy = ratio * (y[i] - y[j])
                moveX[i] += dx; moveX[j] -= dx
                moveY[i] += dy; moveY[j] -= dy
            }
            let keptX = x, keptY = y
            for index in 0..<n { x[index] = moveX[index] / Double(n); y[index] = moveY[index] / Double(n) }
            let next = fit()
            if next > stress { x = keptX; y = keptY; _ = fit(); break }
            let gained = stress - next
            stress = next
            if gained < 1e-7 { break }
        }
        // the points about their middle, with the direction in which they are most spread out as the first axis
        let middleX = x.reduce(0, +) / Double(n), middleY = y.reduce(0, +) / Double(n)
        var xx = 0.0, yy = 0.0, xy = 0.0
        for index in 0..<n {
            x[index] -= middleX; y[index] -= middleY
            xx += x[index] * x[index]; yy += y[index] * y[index]; xy += x[index] * y[index]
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

/// The plot of the trees of a comparison: a point for each tree, coloured by the tool it came from.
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

    static let colors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemRed, .systemTeal, .systemBrown, .systemPink, .systemGray]

    override var isFlipped: Bool { return true }

    func color(ofTree tree: Int) -> NSColor {
        let index = tree < sources.count ? (numberOfSource[sources[tree]] ?? 0) : 0
        return TreeSpacePlotView.colors[index % TreeSpacePlotView.colors.count]
    }

    /// The part of the view the points are drawn in.
    var plotRect: NSRect {
        let legend = distinctSources.count > 1 ? min(CGFloat(distinctSources.count) * 16 + 8, bounds.height / 3) : 0
        return NSRect(x: 44, y: 12 + legend, width: max(bounds.width - 60, 10), height: max(bounds.height - 52 - legend, 10))
    }

    /// Where each point is in the view. The two axes have the same scale, so that the distances
    /// between the points are as they are between the trees.
    var places: [NSPoint] {
        guard !space.points.isEmpty else { return [] }
        let xs = space.points.map { $0.x }, ys = space.points.map { $0.y }
        let rect = plotRect.insetBy(dx: 14, dy: 14)
        let midX = (xs.min()! + xs.max()!) / 2, midY = (ys.min()! + ys.max()!) / 2
        let spanX = xs.max()! - xs.min()!, spanY = ys.max()! - ys.min()!
        let scale = min(spanX > 0 ? rect.width / spanX : .greatestFiniteMagnitude, spanY > 0 ? rect.height / spanY : .greatestFiniteMagnitude)
        let used = scale == .greatestFiniteMagnitude ? 0 : scale
        return space.points.map { NSPoint(x: rect.midX + ($0.x - midX) * used, y: rect.midY - ($0.y - midY) * used) }
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        for (index, place) in places.enumerated() {
            addToolTip(NSRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12), owner: self, userData: UnsafeMutableRawPointer(bitPattern: index + 1))
        }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = Int(bitPattern: data) - 1
        guard index >= 0, index < space.trees.count, space.trees[index] < labels.count else { return "" }
        return "\(space.trees[index] + 1)  \(labels[space.trees[index]])"
    }

    /// The tree whose point is nearest to a place in the view, if one is near.
    func tree(at place: NSPoint) -> Int? {
        let near = places.enumerated().map { ($0.offset, hypot($0.element.x - place.x, $0.element.y - place.y)) }.filter { $0.1 <= 8 }
        return near.min { $0.1 < $1.1 }.map { space.trees[$0.0] }
    }

    override func mouseDown(with event: NSEvent) {
        guard let tree = tree(at: convert(event.locationInWindow, from: nil)) else { return }
        onClick?(tree, event.modifierFlags.contains(.command))
    }

    static func axisTitle(_ number: Int, share: Double?) -> String {
        guard let share = share else { return "Axis \(number)" }
        return "Axis \(number) (\(Int((share * 100).rounded()))%)"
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
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]
        if let message = space.message {
            let text = NSAttributedString(string: message, attributes: small)
            text.draw(at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - text.size().height / 2))
            return
        }
        let rect = plotRect
        NSBezierPath(rect: rect).stroke()
        // the names of the axes: the first along the bottom, the second up the left side
        let classical = space.scaling == .classical
        let first = NSAttributedString(string: TreeSpacePlotView.axisTitle(1, share: classical ? space.shares[0] : nil), attributes: small)
        first.draw(at: NSPoint(x: rect.midX - first.size().width / 2, y: rect.maxY + 8))
        if let stress = space.stress {
            let text = NSAttributedString(string: TreeSpacePlotView.stressText(stress), attributes: small)
            text.draw(at: NSPoint(x: rect.maxX - text.size().width, y: rect.maxY + 8))
        }
        let second = NSAttributedString(string: TreeSpacePlotView.axisTitle(2, share: classical ? space.shares[1] : nil), attributes: small)
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: rect.minX - 12 - second.size().height, yBy: rect.midY + second.size().width / 2)
        turn.rotate(byDegrees: -90)
        turn.concat()
        second.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        // the tools, if there are several
        let tools = distinctSources
        if tools.count > 1 {
            for (index, tool) in tools.enumerated() {
                let y = 8 + CGFloat(index) * 16
                guard y + 16 <= rect.minY else { break }
                TreeSpacePlotView.colors[index % TreeSpacePlotView.colors.count].setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.minX + 2, y: y + 3, width: 8, height: 8)).fill()
                NSAttributedString(string: tool, attributes: small).draw(at: NSPoint(x: rect.minX + 16, y: y))
            }
        }
        // the points: those that are selected last, with a ring
        let places = self.places
        let order = places.indices.sorted { !selected.contains(space.trees[$0]) && selected.contains(space.trees[$1]) }
        for index in order {
            let tree = space.trees[index], place = places[index]
            let isSelected = selected.contains(tree)
            color(ofTree: tree).withAlphaComponent(isSelected ? 1 : 0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: place.x - 4, y: place.y - 4, width: 8, height: 8)).fill()
            if isSelected {
                NSColor.labelColor.setStroke()
                let ring = NSBezierPath(ovalIn: NSRect(x: place.x - 6.5, y: place.y - 6.5, width: 13, height: 13))
                ring.lineWidth = 1.5
                ring.stroke()
            }
        }
    }
}

// MARK: - Compare Trees: the tool

@objcMembers
class CompareTrees: Connectable {

    /// No more trees than this are compared (the table has a row and a column for each).
    static let mostTrees = 2000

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

    /// The tools that give this one trees, through its red inlet. (Any number of arrows can
    /// come to the inlet.)
    var treeSources: [Connectable] {
        return analysis.arrows.filter { $0.type == .treedata && $0.to === self }.map { $0.from }
    }

    /// The trees a tool gives, as they are now. A tool that sums up a Tree Set gives its one
    /// tree: the tree as it was last made (it is made now if it never was).
    static func trees(of source: Connectable) -> [Tree] {
        if let summary = source as? TreeSetSummary {
            if summary.givenTree == nil { summary.makeGivenTree() }
            return summary.givenTree.map { [$0] } ?? []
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
            let trees = CompareTrees.trees(of: source)
            for (index, tree) in trees.enumerated() {
                entries.append(TreeComparison.Entry(label: trees.count == 1 ? name : "\(name), tree \(index + 1)", tree: tree, source: name))
            }
        }
        let leftOut = max(entries.count - CompareTrees.mostTrees, 0)
        return (Array(entries.prefix(CompareTrees.mostTrees)), leftOut)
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

/// The window of a Compare Trees tool. From the top: the settings (the kind of distance, and
/// what belongs to it), what is said of that distance, the table of the distances, and where the
/// two trees that are selected differ. A measure that is added later is one more item of the
/// menu; settings of its own go into the row of the settings.
class CompareTreesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: CompareTrees
    let measurePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let rootedCheckbox = NSButton(checkboxWithTitle: "Take the trees as rooted", target: nil, action: nil)
    /// The settings, in a row: the menu of the measures first.
    let settingsRow = NSStackView()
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

        for measure in TreeDistanceMeasure.allCases {
            measurePopUp.addItem(withTitle: measure.title)
            measurePopUp.lastItem?.tag = measure.rawValue
        }
        measurePopUp.target = self
        measurePopUp.action = #selector(settingChanged(_:))
        measurePopUp.toolTip = "The kind of distance between two trees"
        rootedCheckbox.target = self
        rootedCheckbox.action = #selector(settingChanged(_:))
        rootedCheckbox.toolTip = "If this is off, a tree is taken as unrooted: where its root is makes no difference to the distance."
        let measureLabel = NSTextField(labelWithString: "Distance:")
        settingsRow.orientation = .horizontal
        settingsRow.spacing = 8
        settingsRow.setViews([measureLabel, measurePopUp, rootedCheckbox], in: .leading)
        settingsRow.setCustomSpacing(20, after: measurePopUp)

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

        let rows: [NSView] = [settingsRow, explanationLabel, headlineLabel, notesLabel, scrollView, differenceLabel, buttons]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(4, after: settingsRow)
        stack.setCustomSpacing(16, after: explanationLabel)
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

    @objc func settingChanged(_ sender: Any?) {
        tool.measure = TreeDistanceMeasure(rawValue: measurePopUp.selectedTag()) ?? .robinsonFoulds
        tool.rooted = rootedCheckbox.state == .on
        reload()
    }

    /// Work the distances out now, and show them.
    @objc func reload() {
        show(tool.compare())
    }

    private func show(_ comparison: TreeComparison) {
        self.comparison = comparison
        measurePopUp.selectItem(withTag: comparison.measure.rawValue)
        rootedCheckbox.state = comparison.rooted ? .on : .off
        rootedCheckbox.isEnabled = comparison.measure.usesRoot
        explanationLabel.stringValue = comparison.measure.explanation
        headlineLabel.stringValue = comparison.headline
        notesLabel.stringValue = comparison.lines.joined(separator: "\n")
        notesLabel.isHidden = comparison.lines.isEmpty

        // a column for the names of the trees, and one for each tree, by its number
        let wanted = ["tree"] + comparison.labels.indices.map { String($0) }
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
        return comparison.labels.count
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
// The MDS Tool shows the trees of a Compare Trees tool as points on a plane, placed by the
// distances that tool works out (multidimensional scaling). The distances come through its olive
// inlet. Several MDS Tools can be joined to one Compare Trees tool, each with its own scaling.

@objcMembers
class MDSTool: Connectable {

    /// How the trees are placed in the plot.
    var scaling: TreeScaling = .classical { didSet { if scaling != oldValue { settingsDidChange() } } }

    func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.mds.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treeDistances)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        scaling = TreeScaling(rawValue: aDecoder.decodeInteger(forKey: "scalingOfPlot")) ?? .classical
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(scaling.rawValue, forKey: "scalingOfPlot")
    }

    /// The Compare Trees tool the distances come from.
    var source: CompareTrees? {
        return analysis.arrows.first { $0.type == .treeDistances && $0.to === self }?.from as? CompareTrees
    }

    /// Whether there are distances to plot.
    var hasDistances: Bool {
        return source?.hasTrees ?? false
    }

    var connectionProblems: [String] {
        return source == nil ? ["No Compare Trees tool is connected to its inlet."] : []
    }

    /// The plot as it was last made, and what it was made of.
    private var lastSpace: (fingerprint: Int, scaling: TreeScaling, space: TreeSpace)?

    /// The distances as they are now, and the trees placed by them. (The trees are not placed
    /// again while the distances and the scaling stay the same.)
    func plot() -> (comparison: TreeComparison, space: TreeSpace) {
        guard let comparison = source?.compare() else { return (TreeComparison(), TreeSpace()) }
        if let last = lastSpace, last.fingerprint == comparison.fingerprint, last.scaling == scaling { return (comparison, last.space) }
        let space = TreeSpace(distances: comparison.distances, scaling: scaling)
        lastSpace = (comparison.fingerprint, scaling, space)
        return (comparison, space)
    }
}

/// The window of an MDS Tool. From the top: the scaling, what the plot is of, the plot, where
/// the two trees that are selected differ, and the buttons to copy and save the plot.
class MDSWindowController: NSWindowController {

    let tool: MDSTool
    let scalingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let explanationLabel = NSTextField(wrappingLabelWithString: "")
    let headlineLabel = NSTextField(labelWithString: "")
    let notesLabel = NSTextField(wrappingLabelWithString: "")
    let plotView = TreeSpacePlotView()
    let differenceLabel = NSTextField(wrappingLabelWithString: "")
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    private(set) var comparison = TreeComparison()
    private(set) var space = TreeSpace()
    /// The trees that are selected, by their place in the comparison: no more than two, the last two that were clicked.
    private(set) var selected: [Int] = []

    static let selectTwo = "Click two trees in the plot (hold down Command for the second) to see where they differ."
    static let noSource = "Connect the olive outlet of a Compare Trees tool to the inlet, to plot its trees."

    static func explanation(of scaling: TreeScaling) -> String {
        switch scaling {
        case .classical:
            return "Classical scaling: the distances between the points are as near as can be to the distances between the trees. The percentage on each axis is the part of the variation of the distances that lies along it."
        case .nonMetric:
            return "Non-metric scaling: only the order of the distances is kept. Trees that are farther apart are placed farther apart. A stress near 0 is a good fit; above 0.2 it is a poor one."
        }
    }

    init(tool: MDSTool) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 420)
        super.init(window: window)

        for scaling in TreeScaling.allCases {
            scalingPopUp.addItem(withTitle: scaling.title)
            scalingPopUp.lastItem?.tag = scaling.rawValue
        }
        scalingPopUp.target = self
        scalingPopUp.action = #selector(settingChanged(_:))
        scalingPopUp.toolTip = "How the trees are placed in the plot"
        let settingsRow = NSStackView(views: [NSTextField(labelWithString: "Scaling:"), scalingPopUp])
        settingsRow.orientation = .horizontal
        settingsRow.spacing = 8

        explanationLabel.textColor = .secondaryLabelColor
        explanationLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        headlineLabel.font = NSFont.boldSystemFont(ofSize: 13)
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.maximumNumberOfLines = 2
        notesLabel.isSelectable = true
        differenceLabel.isSelectable = true
        differenceLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        plotView.setAccessibilityLabel("Plot of the trees")
        plotView.onClick = { [weak self] tree, extend in self?.click(tree, extend: extend) }

        copyButton.target = self
        copyButton.action = #selector(copyPlot(_:))
        copyButton.toolTip = "Copy the plot as a picture, and the places of the trees as text"
        exportButton.target = self
        exportButton.action = #selector(exportPlot(_:))
        exportButton.toolTip = "Save the plot as a picture, or the places of the trees as a text file"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let rows: [NSView] = [settingsRow, explanationLabel, headlineLabel, notesLabel, plotView, differenceLabel, buttons]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(4, after: settingsRow)
        stack.setCustomSpacing(16, after: explanationLabel)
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

        // the trees and the kind of distance belong to other tools: the plot follows them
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

    @objc func settingChanged(_ sender: Any?) {
        tool.scaling = TreeScaling(rawValue: scalingPopUp.selectedTag()) ?? .classical
        reload()
    }

    /// Place the trees now, and show them.
    @objc func reload() {
        let (comparison, space) = tool.plot()
        let sameTrees = comparison.labels == self.comparison.labels
        self.comparison = comparison
        self.space = space
        if !sameTrees { selected = [] }
        scalingPopUp.selectItem(withTag: tool.scaling.rawValue)
        explanationLabel.stringValue = MDSWindowController.explanation(of: tool.scaling)
        var notes = comparison.lines
        if tool.source == nil {
            headlineLabel.stringValue = MDSWindowController.noSource
            notes = []
        } else if comparison.labels.count < 2 {
            headlineLabel.stringValue = comparison.headline
        } else {
            headlineLabel.stringValue = "\(space.trees.count) trees, placed by their \(comparison.measure.title) distances" + (comparison.rooted && comparison.measure.usesRoot ? ", as rooted trees." : ".")
            if space.message == nil && space.leftOut > 0 {
                notes.append("\(space.leftOut) \(space.leftOut == 1 ? "tree has" : "trees have") no distance to the others, and \(space.leftOut == 1 ? "is" : "are") not in the plot.")
            }
        }
        notesLabel.stringValue = notes.joined(separator: "\n")
        notesLabel.isHidden = notes.isEmpty
        plotView.labels = comparison.labels
        plotView.sources = comparison.sources
        plotView.space = space
        copyButton.isEnabled = space.message == nil
        exportButton.isEnabled = space.message == nil
        showDifference()
    }

    /// A tree was clicked in the plot: it is selected; with the Command key, with the one that was selected before.
    func click(_ tree: Int, extend: Bool) {
        if extend {
            if let index = selected.firstIndex(of: tree) { selected.remove(at: index) } else { selected = Array((selected + [tree]).suffix(2)) }
        } else {
            selected = [tree]
        }
        showDifference()
    }

    /// Under the plot: where the two trees that are selected differ.
    private func showDifference() {
        plotView.selected = IndexSet(selected)
        differenceLabel.isHidden = space.message != nil
        if selected.count == 2 {
            let (i, j) = (min(selected[0], selected[1]), max(selected[0], selected[1]))
            let distance = comparison.distances[i][j].map { "Distance \(comparison.measure.text($0)). " } ?? ""
            differenceLabel.stringValue = distance + comparison.disagreement(i, j)
            differenceLabel.textColor = .labelColor
        } else if selected.count == 1, selected[0] < comparison.labels.count {
            differenceLabel.stringValue = "\(selected[0] + 1)  \(comparison.labels[selected[0]])"
            differenceLabel.textColor = .labelColor
        } else {
            differenceLabel.stringValue = MDSWindowController.selectTwo
            differenceLabel.textColor = .secondaryLabelColor
        }
    }

    /// The plot as a picture, with the places of the trees as text.
    @objc func copyPlot(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let picture = plotView.picture(asPDF: true) { pasteboard.setData(picture, forType: .pdf) }
        pasteboard.setString(space.text(labels: comparison.labels, sources: comparison.sources), forType: .string)
    }

    /// The forms the plot can be saved in.
    enum PlotFormat: Int, CaseIterable {
        case pdf, png, places

        var title: String {
            switch self {
            case .pdf: return "Picture (PDF)"
            case .png: return "Picture (PNG)"
            case .places: return "Places of the trees (text)"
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
        case .places: return space.text(labels: comparison.labels, sources: comparison.sources).data(using: .utf8)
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
        panel.nameFieldStringValue = "tree plot"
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
