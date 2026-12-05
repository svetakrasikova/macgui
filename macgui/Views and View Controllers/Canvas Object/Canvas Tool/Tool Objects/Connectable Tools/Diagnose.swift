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

/// A kind of distance between two trees.
enum TreeDistanceMeasure: Int, CaseIterable {
    case robinsonFoulds

    /// The name of the measure, as in the menu of the window.
    var title: String {
        switch self {
        case .robinsonFoulds: return "Robinson–Foulds"
        }
    }

    /// What is said of the measure, under the menu.
    var explanation: String {
        switch self {
        case .robinsonFoulds:
            return "The number of groups of taxa that are in one tree but not in the other. Two trees with the same branching are at distance 0. The lengths of the branches are not used."
        }
    }

    /// Whether the measure is of the lengths of the branches (such a measure cannot be worked
    /// out for a tree that has none).
    var needsBranchLengths: Bool {
        switch self {
        case .robinsonFoulds: return false
        }
    }

    /// A distance, as it is written in the table.
    func text(_ value: Double) -> String {
        switch self {
        case .robinsonFoulds: return String(Int(value.rounded()))
        }
    }
}

/// The distances between some trees, with what is said of them.
struct TreeComparison {

    /// A tree that is compared: what it is called, and the tree.
    struct Entry {
        var label: String
        var tree: Tree
    }

    var measure: TreeDistanceMeasure = .robinsonFoulds
    var rooted = false
    /// What the trees are called, in order.
    var labels: [String] = []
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

    init() {}

    init(entries: [Entry], measure: TreeDistanceMeasure, rooted: Bool, leftOut: Int = 0) {
        self.measure = measure
        self.rooted = rooted
        labels = entries.map { $0.label }
        for entry in entries {
            let names = Set(entry.tree.tSequence.filter { $0.isLeaf }.map { $0.name })
            taxa.append(names)
            let reference = names.min() ?? ""
            groups.append(CredibleSetOfTrees.groups(of: entry.tree, all: names, reference: reference, rooted: rooted) ?? [])
            // (a tree that is fully resolved has this many groups; so twice as many can differ)
            largest.append(Double(2 * max(names.count - (rooted ? 2 : 3), 0)))
        }
        // the groups as numbers: sets of numbers are quicker to compare than sets of sets of names
        var numberOfGroup: [Set<String>: Int] = [:]
        let numbered: [Set<Int>] = groups.map { Set($0.map { group -> Int in
            if let number = numberOfGroup[group] { return number }
            numberOfGroup[group] = numberOfGroup.count
            return numberOfGroup.count - 1
        }) }
        var mismatched = false
        distances = Array(repeating: Array(repeating: nil, count: entries.count), count: entries.count)
        for i in entries.indices {
            for j in entries.indices where j >= i {
                guard taxa[i] == taxa[j] else { mismatched = true; continue }
                let distance: Double
                switch measure {
                case .robinsonFoulds: distance = Double(numbered[i].symmetricDifference(numbered[j]).count)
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
        if mismatched { lines.append("Some trees are on different taxa. No distance is given between two such trees.") }
        if leftOut > 0 {
            lines.append("Only the first \(entries.count) trees are compared: \(leftOut) more \(leftOut == 1 ? "was" : "were") left out.")
        }
    }

    /// What is said of the distance between two of the trees, when the mouse rests on it.
    func tip(_ i: Int, _ j: Int) -> String {
        guard i < labels.count, j < labels.count else { return "" }
        guard let distance = distances[i][j] else { return "\(labels[i]) and \(labels[j]) are on different taxa." }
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

// MARK: - Compare Trees: the tool

@objcMembers
class CompareTrees: Connectable {

    /// No more trees than this are compared (the table has a row and a column for each).
    static let mostTrees = 200

    /// The kind of distance.
    var measure: TreeDistanceMeasure = .robinsonFoulds { didSet { if measure != oldValue { settingsDidChange() } } }
    /// Whether the trees are taken as rooted: the groups are then those below each branch.
    var rooted = false { didSet { if rooted != oldValue { settingsDidChange() } } }

    func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.treecompare.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treedata)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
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
                entries.append(TreeComparison.Entry(label: trees.count == 1 ? name : "\(name), tree \(index + 1)", tree: tree))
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
        return TreeComparison(entries: entries, measure: measure, rooted: rooted, leftOut: leftOut)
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
