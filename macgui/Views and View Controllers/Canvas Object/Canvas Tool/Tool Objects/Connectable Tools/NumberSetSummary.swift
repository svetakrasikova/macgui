//
//  NumberSetSummary.swift
//  macgui
//
//  The Number Set Summary tool: summarizes the samples of the Number Set tool
//  connected to it, parameter by parameter.
//
//  Its information button sets how the summary is made (the credible
//  interval, how the runs are treated, which parameters, how the numbers are
//  shown); its inspector shows the summary.
//

import Cocoa
import UniformTypeIdentifiers

extension ConnectorType {
    /// The connection from a Tree Set tool to the tool that summarizes its trees.
    static let treeSummary: ConnectorType = .orange
}

@objcMembers
class NumberSetSummary: Connectable {

    enum IntervalKind: Int {
        /// The shortest interval that holds the share of the samples.
        case highestDensity
        /// The interval with the same share of the samples left out on either side.
        case equalTailed
    }

    enum Key: String {
        case intervalLevel, intervalKind, runsSeparately, excludedParameters, significantDigits, flagsLowESS, lowESS, axisFrom, axisTo
    }

    // MARK: - How the summary is made

    private func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    /// The share of the samples the credible interval holds.
    var intervalLevel: Double = 0.95 { didSet { settingsDidChange() } }
    /// The ends of the horizontal axis that were set by hand in the picture of a parameter's
    /// distribution, by the name of the parameter.
    var axisLimits: [String: ParameterAxisLimits] = [:] {
        didSet { if axisLimits != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }
    static let intervalLevels: [Double] = [0.50, 0.90, 0.95, 0.99]

    var intervalKind: IntervalKind = .highestDensity { didSet { settingsDidChange() } }

    /// Whether each run is summarized on its own, rather than all runs together.
    var runsSeparately: Bool = false { didSet { settingsDidChange() } }

    /// The parameters that are left out of the summary, by name.
    var excludedParameters: [String] = [] { didSet { settingsDidChange() } }

    /// How many significant digits the numbers are shown with.
    var significantDigits: Int = 5 { didSet { settingsDidChange() } }
    static let digitChoices = Array(3...8)

    /// Whether an effective sample size below `lowESS` is pointed out.
    var flagsLowESS: Bool = true { didSet { settingsDidChange() } }
    var lowESS: Double = 200 { didSet { settingsDidChange() } }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.numbersetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .numberSummary)]
        self.outlets = [Connector(type: .diagnosis)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // (a tool saved before there were Diagnose tools has no outlet for one)
        if !outlets.contains(where: { $0.type == .diagnosis }) { outlets.append(Connector(type: .diagnosis)) }
        // (a document saved before the tool had settings has none of these)
        if aDecoder.containsValue(forKey: Key.intervalLevel.rawValue) {
            intervalLevel = aDecoder.decodeDouble(forKey: Key.intervalLevel.rawValue)
            intervalKind = IntervalKind(rawValue: aDecoder.decodeInteger(forKey: Key.intervalKind.rawValue)) ?? .highestDensity
            runsSeparately = aDecoder.decodeBool(forKey: Key.runsSeparately.rawValue)
            excludedParameters = aDecoder.decodeObject(forKey: Key.excludedParameters.rawValue) as? [String] ?? []
            significantDigits = min(max(aDecoder.decodeInteger(forKey: Key.significantDigits.rawValue), 1), 12)
            flagsLowESS = aDecoder.decodeBool(forKey: Key.flagsLowESS.rawValue)
            lowESS = aDecoder.decodeDouble(forKey: Key.lowESS.rawValue)
        }
        let from = aDecoder.decodeObject(forKey: Key.axisFrom.rawValue) as? [String: Double] ?? [:]
        let to = aDecoder.decodeObject(forKey: Key.axisTo.rawValue) as? [String: Double] ?? [:]
        for name in Set(from.keys).union(to.keys) { axisLimits[name] = ParameterAxisLimits(from: from[name], to: to[name]) }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(intervalLevel, forKey: Key.intervalLevel.rawValue)
        coder.encode(axisLimits.compactMapValues { $0.from }, forKey: Key.axisFrom.rawValue)
        coder.encode(axisLimits.compactMapValues { $0.to }, forKey: Key.axisTo.rawValue)
        coder.encode(intervalKind.rawValue, forKey: Key.intervalKind.rawValue)
        coder.encode(runsSeparately, forKey: Key.runsSeparately.rawValue)
        coder.encode(excludedParameters, forKey: Key.excludedParameters.rawValue)
        coder.encode(significantDigits, forKey: Key.significantDigits.rawValue)
        coder.encode(flagsLowESS, forKey: Key.flagsLowESS.rawValue)
        coder.encode(lowESS, forKey: Key.lowESS.rawValue)
    }

    // MARK: - What is summarized

    /// The Number Set tool connected to the inlet.
    var source: NumberSet? {
        for connection in analysis.arrows where connection.to === self {
            if let numbers = connection.from as? NumberSet {
                return numbers
            }
        }
        return nil
    }

    /// The samples of the Number Set tool, without their burn-in: every parameter it has.
    var availableTraces: [ParameterTrace] {
        return source?.summarizedTraces ?? []
    }

    /// The samples that are summarized: those of the parameters that are not left out.
    var traces: [ParameterTrace] {
        return availableTraces.filter { !excludedParameters.contains($0.name) }
    }

    // MARK: - The summary

    /// One line of the summary: a parameter, or a parameter in one run.
    struct Row {
        var name: String
        /// The run the line is for, counted from 1; nil if it is for all runs together.
        var run: Int?
        var mean: Double
        var standardDeviation: Double
        var median: Double
        var lower: Double
        var upper: Double
        var effectiveSampleSize: Double
        /// How well the runs of the parameter agree; not a number with a single run.
        var scaleReduction: Double
        /// How far the posterior of the parameter is from its prior (the Kullback-Leibler
        /// divergence); nil if the model gives no prior that says.
        var divergence: PriorDivergence? = nil
    }

    func interval(of trace: ParameterTrace) -> (lower: Double, upper: Double) {
        switch intervalKind {
        case .highestDensity: return trace.highestDensityInterval(level: intervalLevel)
        case .equalTailed: return trace.equalTailedInterval(level: intervalLevel)
        }
    }

    /// What a summary is made of, as it is at one moment: the samples and the settings. It is
    /// taken on the main thread, and the summary can then be worked out away from it.
    struct Snapshot {
        var isConnected: Bool
        /// The samples of the Number Set tool, with their burn-in.
        var samples: [ParameterTrace]
        var burninFraction: Double
        var excluded: Set<String>
        var runsSeparately: Bool
        var intervalKind: IntervalKind
        var intervalLevel: Double
        /// What the model says of the parameters, by their names: their priors.
        var hints: [String: ParameterHint] = [:]
    }

    /// The summary of a snapshot, with what is said about it under the table.
    struct Summary {
        var rows: [Row] = []
        /// How many parameters are summarized, and how many are left out.
        var parameterCount = 0
        var leftOut = 0
        /// How many samples there are without the burn-in, and with it; in how many runs.
        var used = 0
        var sampled = 0
        var runs = 0
        var isConnected = false
        var hasSamples = false
    }

    func snapshot() -> Snapshot {
        let source = self.source
        return Snapshot(isConnected: source != nil, samples: source?.passedTraces ?? [], burninFraction: source?.burninFraction ?? 0,
                        excluded: Set(excludedParameters), runsSeparately: runsSeparately, intervalKind: intervalKind, intervalLevel: intervalLevel,
                        hints: hints(for: (source?.passedTraces ?? []).map { $0.name }))
    }

    /// Work out the summary of a snapshot. Nothing of the tool is touched: this can run on any thread.
    static func summary(of snapshot: Snapshot) -> Summary {
        let available = snapshot.samples.map { $0.discardingBurnin(snapshot.burninFraction) }
        let traces = available.filter { !snapshot.excluded.contains($0.name) }
        func row(_ trace: ParameterTrace, run: Int?, scaleReduction: Double) -> Row {
            let bounds: (lower: Double, upper: Double)
            switch snapshot.intervalKind {
            case .highestDensity: bounds = trace.highestDensityInterval(level: snapshot.intervalLevel)
            case .equalTailed: bounds = trace.equalTailedInterval(level: snapshot.intervalLevel)
            }
            let independent = trace.effectiveSampleSize
            let divergence = snapshot.hints[trace.name].flatMap { PriorDivergence.estimate(values: trace.values, hint: $0, effectiveSampleSize: independent) }
            return Row(name: trace.name, run: run, mean: trace.mean, standardDeviation: trace.standardDeviation, median: trace.median,
                       lower: bounds.lower, upper: bounds.upper, effectiveSampleSize: independent, scaleReduction: scaleReduction,
                       divergence: divergence)
        }
        var summary = Summary()
        for trace in traces {
            let agreement = trace.potentialScaleReduction
            if snapshot.runsSeparately && trace.runs.count > 1 {
                for (index, run) in trace.runs.enumerated() {
                    summary.rows.append(row(ParameterTrace(name: trace.name, runs: [run]), run: index + 1, scaleReduction: agreement))
                }
            } else {
                summary.rows.append(row(trace, run: nil, scaleReduction: agreement))
            }
        }
        summary.parameterCount = traces.count
        summary.leftOut = available.count - traces.count
        summary.used = traces.first?.values.count ?? available.first?.values.count ?? 0
        summary.sampled = snapshot.samples.first?.values.count ?? 0
        summary.runs = traces.first?.runs.count ?? available.first?.runs.count ?? 0
        summary.isConnected = snapshot.isConnected
        summary.hasSamples = !available.isEmpty
        return summary
    }

    /// The summary, line by line.
    var rows: [Row] {
        return NumberSetSummary.summary(of: snapshot()).rows
    }

    /// Whether the samples are of more than one run. (Asked of the samples as they are, burn-in
    /// and all: leaving the burn-in out makes copies of them, and does not change how many runs there are.)
    var hasSeveralRuns: Bool {
        let excluded = Set(excludedParameters)
        return (source?.passedTraces ?? []).contains { !excluded.contains($0.name) && $0.runs.count > 1 }
    }

    /// How the credible interval is called in the heads of its columns: "95% HPD", "90% CI".
    var intervalName: String {
        return String(format: "%.0f%% %@", intervalLevel * 100, intervalKind == .highestDensity ? "HPD" : "CI")
    }

    func format(_ value: Double) -> String {
        return value.isNaN ? "–" : String(format: "%.\(min(max(significantDigits, 1), 12))g", value)
    }

    /// Whether an effective sample size is one to point out as low.
    func isLow(effectiveSampleSize: Double) -> Bool {
        return flagsLowESS && effectiveSampleSize < lowESS
    }

    /// A column of the summary: its head and what it shows of a line.
    struct Column {
        var id: String
        var title: String
        var value: (Row) -> String
    }

    /// The columns the summary has with the present settings and samples.
    var columns: [Column] {
        // (an element of the frequencies of states that have names is shown by the name of its state)
        let numbers = source
        var columns = [Column(id: "name", title: "Parameter", value: { numbers?.shownName($0.name) ?? $0.name })]
        if runsSeparately && hasSeveralRuns {
            columns.append(Column(id: "run", title: "Run", value: { $0.run.map { String($0) } ?? "all" }))
        }
        columns += [
            Column(id: "mean", title: "Mean", value: { [unowned self] in self.format($0.mean) }),
            Column(id: "sd", title: "Std. dev.", value: { [unowned self] in self.format($0.standardDeviation) }),
            Column(id: "median", title: "Median", value: { [unowned self] in self.format($0.median) }),
            Column(id: "lower", title: "\(intervalName) lower", value: { [unowned self] in self.format($0.lower) }),
            Column(id: "upper", title: "\(intervalName) upper", value: { [unowned self] in self.format($0.upper) }),
            Column(id: "ess", title: "ESS", value: { String(format: "%.0f", $0.effectiveSampleSize) }),
        ]
        if sampledModel != nil {
            columns.append(Column(id: "kl", title: "KL from prior", value: { [unowned self] in $0.divergence.map { self.format($0.value) } ?? "–" }))
        }
        if hasSeveralRuns {
            columns.append(Column(id: "rhat", title: "R\u{0302}", value: { $0.scaleReduction.isNaN ? "–" : String(format: "%.3f", $0.scaleReduction) }))
        }
        return columns
    }

    /// The summary as text, with a tab between columns: for pasting into a spreadsheet or a paper.
    var tableText: String {
        let columns = self.columns
        var lines = [columns.map { $0.title }.joined(separator: "\t")]
        for row in rows {
            lines.append(columns.map { $0.value(row) }.joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// What the summary is based on, in a sentence.
    var burninDescription: String {
        guard let source = source else { return "No Number Set tool is connected." }
        return String(format: "Burn-in: %.0f%% of each run, set in the Number Set tool.", source.burninFraction * 100)
    }

    // MARK: - The information button

    private var settingsController: NumberSetSummarySettingsController?

    /// Ask for the settings of the tool.
    func editSettings(in window: NSWindow?) {
        let controller = NumberSetSummarySettingsController(tool: self)
        settingsController = controller
        if let window = window {
            controller.begin(on: window) { [weak self] in
                controller.apply()
                self?.settingsController = nil
                return true
            }
        } else {
            controller.showWindow(nil)
        }
    }
}

/// The settings of the Number Set Summary tool, shown by its information button.
class NumberSetSummarySettingsController: FormSheetController {

    override class var helpAnchor: String? { return "number-set-summary" }

    let tool: NumberSetSummary
    let levelPopUp = NSPopUpButton()
    let kindPopUp = NSPopUpButton()
    let runsPopUp = NSPopUpButton()
    let digitsPopUp = NSPopUpButton()
    let flagCheckbox = NSButton(checkboxWithTitle: "Show an ESS in red when below", target: nil, action: nil)
    let lowESSField = NSTextField(string: "")
    private(set) var parameterCheckboxes: [NSButton] = []
    let burninLabel = NSTextField(labelWithString: "")

    /// A view that lays its content out from the top, as a list is read.
    private final class TopDownView: NSView {
        override var isFlipped: Bool { return true }
    }

    init(tool: NumberSetSummary) {
        self.tool = tool
        super.init(title: "Number Set Summary",
                   explanation: "How the samples of the connected Number Set tool are summarized. The summary itself is shown by the magnifying glass on the tool.",
                   width: 540)

        // the credible interval
        for level in NumberSetSummary.intervalLevels {
            levelPopUp.addItem(withTitle: String(format: "%.0f%%", level * 100))
        }
        levelPopUp.selectItem(at: NumberSetSummary.intervalLevels.firstIndex { abs($0 - tool.intervalLevel) < 1e-9 } ?? 2)
        kindPopUp.addItems(withTitles: ["Highest posterior density (HPD)", "Equal-tailed"])
        kindPopUp.selectItem(at: tool.intervalKind.rawValue)
        let interval = NSStackView(views: [levelPopUp, kindPopUp])
        interval.spacing = 8
        addRow("Credible interval:", interval, toolTip: "The highest posterior density interval is the shortest interval that holds that share of the samples. The equal-tailed interval leaves the same share out on either side.")

        // the runs
        runsPopUp.addItems(withTitles: ["Pooled: all runs together", "Separately: a line for each run"])
        runsPopUp.selectItem(at: tool.runsSeparately ? 1 : 0)
        addRow("Runs:", runsPopUp, toolTip: "With two or more runs the summary also shows how well the runs agree (R\u{0302}, near 1 when they sample the same distribution).")

        // the parameters
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 4
        list.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        list.translatesAutoresizingMaskIntoConstraints = false
        for trace in tool.availableTraces {
            let checkbox = NSButton(checkboxWithTitle: tool.source?.shownName(trace.name) ?? trace.name, target: nil, action: nil)
            checkbox.state = tool.excludedParameters.contains(trace.name) ? .off : .on
            parameterCheckboxes.append(checkbox)
            list.addArrangedSubview(checkbox)
        }
        if parameterCheckboxes.isEmpty {
            let none = NSTextField(labelWithString: tool.source == nil ? "No Number Set tool is connected." : "The Number Set tool has no samples yet.")
            none.textColor = .labelColor
            list.addArrangedSubview(none)
        }
        let document = TopDownView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(list)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            list.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 290),
            scroll.heightAnchor.constraint(equalToConstant: 132),
        ])
        let all = NSButton(title: "All", target: self, action: #selector(selectAllParameters(_:)))
        let none = NSButton(title: "None", target: self, action: #selector(selectNoParameters(_:)))
        all.controlSize = .small
        none.controlSize = .small
        let allOrNone = NSStackView(views: [all, none])
        allOrNone.spacing = 6
        let parameters = NSStackView(views: [scroll, allOrNone])
        parameters.orientation = .vertical
        parameters.alignment = .leading
        parameters.spacing = 6
        addRow("Parameters:", parameters, toolTip: "The parameters that are summarized.").alignment = .top

        // how the numbers are shown
        for digits in NumberSetSummary.digitChoices {
            digitsPopUp.addItem(withTitle: "\(digits)")
        }
        digitsPopUp.selectItem(at: NumberSetSummary.digitChoices.firstIndex(of: tool.significantDigits) ?? 2)
        addRow("Significant digits:", digitsPopUp)
        flagCheckbox.state = tool.flagsLowESS ? .on : .off
        lowESSField.stringValue = String(format: "%.0f", tool.lowESS)
        lowESSField.alignment = .right
        lowESSField.translatesAutoresizingMaskIntoConstraints = false
        lowESSField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let low = NSStackView(views: [flagCheckbox, lowESSField])
        low.spacing = 6
        addRow("Effective sample size:", low, toolTip: "An effective sample size below about 200 is usually taken to mean the chain has not run long enough for that parameter.")

        // what the summary is based on; it is set elsewhere
        burninLabel.stringValue = tool.burninDescription
        burninLabel.textColor = .labelColor
        burninLabel.lineBreakMode = .byTruncatingTail
        burninLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rows.addArrangedSubview(burninLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("NumberSetSummarySettingsController is created in code")
    }

    @objc func selectAllParameters(_ sender: Any?) {
        parameterCheckboxes.forEach { $0.state = .on }
    }

    @objc func selectNoParameters(_ sender: Any?) {
        parameterCheckboxes.forEach { $0.state = .off }
    }

    /// Put what was chosen on the tool.
    func apply() {
        let levels = NumberSetSummary.intervalLevels
        tool.intervalLevel = levels[min(max(levelPopUp.indexOfSelectedItem, 0), levels.count - 1)]
        tool.intervalKind = NumberSetSummary.IntervalKind(rawValue: kindPopUp.indexOfSelectedItem) ?? .highestDensity
        tool.runsSeparately = runsPopUp.indexOfSelectedItem == 1
        let digits = NumberSetSummary.digitChoices
        tool.significantDigits = digits[min(max(digitsPopUp.indexOfSelectedItem, 0), digits.count - 1)]
        tool.flagsLowESS = flagCheckbox.state == .on
        if let threshold = Double(lowESSField.stringValue.trimmingCharacters(in: .whitespaces)), threshold >= 0 {
            tool.lowESS = threshold
        }
        // parameters that are not in the list (of an earlier run, say) stay as they were
        let listed = Set(parameterCheckboxes.map { $0.title })
        let unchecked = parameterCheckboxes.filter { $0.state == .off }.map { $0.title }
        tool.excludedParameters = tool.excludedParameters.filter { !listed.contains($0) } + unchecked
    }
}

/// The window of the Number Set Summary tool: the summary of each parameter,
/// made as the tool's settings say.
class NumberSetSummaryWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: NumberSetSummary

    let table = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private(set) var rows: [NumberSetSummary.Row] = []
    private(set) var columns: [NumberSetSummary.Column] = []
    let copyButton = NSButton(title: "Copy Table", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    /// Pictures of the parameters whose lines are selected.
    let distributionButton = NSButton(title: "Distribution", target: nil, action: nil)
    let jointButton = NSButton(title: "Joint Plot", target: nil, action: nil)
    let compareButton = NSButton(title: "Compare", target: nil, action: nil)

    init(tool: NumberSetSummary) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 280)
        super.init(window: window)

        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        // a line is opened, as a picture of the distribution of its parameter, by double-clicking it
        table.target = self
        table.doubleAction = #selector(rowDoubleClicked(_:))
        table.toolTip = "Double-click a line to see the distribution of its parameter"
        table.delegate = self
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        copyButton.target = self
        copyButton.action = #selector(copyTable(_:))
        copyButton.toolTip = "Copy the table, to paste into a spreadsheet or a document"
        exportButton.target = self
        exportButton.action = #selector(exportTable(_:))
        exportButton.toolTip = "Save the table as a text file with tabs between the columns"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        distributionButton.target = self
        distributionButton.action = #selector(showDistributionsOfSelection(_:))
        distributionButton.toolTip = "The distribution of each parameter that is selected, as a picture (or double-click its line)"
        jointButton.target = self
        jointButton.action = #selector(showJointPlotOfSelection(_:))
        jointButton.toolTip = "Two parameters against each other: select the lines of two parameters"
        compareButton.target = self
        compareButton.action = #selector(showComparisonOfSelection(_:))
        compareButton.toolTip = "Several parameters side by side on one axis: select the lines of two or more parameters"
        // (several lines can be selected, for the pictures of several parameters)
        table.allowsMultipleSelection = true
        let buttons = NSStackView(views: [distributionButton, jointButton, compareButton, spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [statusLabel, scrollView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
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
        content.layoutSubtreeIfNeeded()

        // the samples and the burn-in belong to the Number Set tool, and the
        // settings to this tool; follow the changes of both
        NotificationCenter.default.addObserver(self, selector: #selector(sourceMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("NumberSetSummaryWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - The distribution of a parameter, as a picture

    /// The windows of the distributions that are open, by parameter and run.
    private(set) var distributionWindows: [String: ParameterDistributionWindowController] = [:]

    /// Show the distribution of the parameter of a line of the table, in a window of its own
    /// (the one that is already open for it, if there is one).
    @discardableResult
    func showDistribution(ofRow row: Int) -> ParameterDistributionWindowController? {
        guard row >= 0, row < rows.count else { return nil }
        let line = rows[row]
        let key = "\(line.name)\u{0}\(line.run ?? 0)"
        let controller = distributionWindows[key] ?? ParameterDistributionWindowController(tool: tool, parameter: line.name, run: line.run)
        distributionWindows[key] = controller
        controller.reload()
        controller.showWindow(self)
        return controller
    }

    @objc func rowDoubleClicked(_ sender: Any?) {
        showDistribution(ofRow: table.clickedRow)
    }

    /// The parameters of the lines that are selected, each once, in the order of the table.
    var selectedParameters: [String] {
        var names: [String] = []
        for row in table.selectedRowIndexes where row < rows.count && !names.contains(rows[row].name) { names.append(rows[row].name) }
        return names
    }

    /// The pictures of several parameters that are open.
    private(set) var plotWindows: [SamplePlotWindowController] = []

    @objc func showDistributionsOfSelection(_ sender: Any?) {
        for row in table.selectedRowIndexes { showDistribution(ofRow: row) }
    }

    /// Two parameters against each other: the first that is selected across, the second up.
    @discardableResult
    func showJointPlot(of x: String, and y: String) -> JointPlotWindowController {
        let controller = JointPlotWindowController(tool: tool, x: x, y: y)
        plotWindows.append(controller)
        controller.showWindow(self)
        return controller
    }

    @objc func showJointPlotOfSelection(_ sender: Any?) {
        let names = selectedParameters
        if names.count == 2 { showJointPlot(of: names[0], and: names[1]) }
    }

    /// Several parameters side by side on one axis.
    @discardableResult
    func showComparison(of parameters: [String]) -> ComparisonWindowController {
        let controller = ComparisonWindowController(tool: tool, parameters: parameters)
        plotWindows.append(controller)
        controller.showWindow(self)
        return controller
    }

    @objc func showComparisonOfSelection(_ sender: Any?) {
        let names = selectedParameters
        if names.count >= 2 { showComparison(of: names) }
    }

    /// The buttons for pictures are for the lines that are selected: one or more for a
    /// distribution, the lines of two parameters for a joint plot, of two or more to compare.
    func updatePlotButtons() {
        let count = selectedParameters.count
        distributionButton.isEnabled = count >= 1
        jointButton.isEnabled = count == 2
        compareButton.isEnabled = count >= 2
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updatePlotButtons()
    }

    /// Works the summary out away from the main thread when the samples or the settings change
    /// (as they do every second while a chain runs), no more often than it can keep up with.
    private(set) lazy var refresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.makeJob = { [weak self] in
            guard let self = self, self.window?.isVisible == true else { return nil }
            let snapshot = self.tool.snapshot()
            return {
                let summary = NumberSetSummary.summary(of: snapshot)
                return { [weak self] in self?.show(summary) }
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

    /// Make the columns of the table those of the summary. The columns start
    /// out equally wide and share the width of the window equally, until the
    /// user makes one wider or narrower; so they are made anew only when the
    /// set of columns changes, and otherwise only their heads are brought up to date.
    private func updateColumns() {
        columns = tool.columns
        if table.tableColumns.map({ $0.identifier.rawValue }) == columns.map({ $0.id }) {
            for (tableColumn, column) in zip(table.tableColumns, columns) {
                tableColumn.title = column.title
            }
            table.headerView?.needsDisplay = true
            return
        }
        for tableColumn in table.tableColumns { table.removeTableColumn(tableColumn) }
        for column in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = 95
            tableColumn.minWidth = 50
            tableColumn.resizingMask = [.autoresizingMask, .userResizingMask]
            if column.id != "name" { tableColumn.headerCell.alignment = .right }
            if column.id == "rhat" {
                tableColumn.headerToolTip = "How well the runs agree (potential scale reduction factor): near 1 when the runs sample the same distribution."
            }
            table.addTableColumn(tableColumn)
        }
        table.sizeToFit()
    }

    /// Work the summary out now, and show it. (While a chain runs it is worked out in the
    /// background instead: see `refresher`.)
    @objc func reload() {
        show(NumberSetSummary.summary(of: tool.snapshot()))
    }

    /// Show a summary that has been worked out. The lines that are selected stay selected, by
    /// the parameter (and the run) they are of.
    private func show(_ summary: NumberSetSummary.Summary) {
        func key(_ row: NumberSetSummary.Row) -> String { return "\(row.name)\u{0}\(row.run ?? 0)" }
        let selected = Set(table.selectedRowIndexes.compactMap { $0 < rows.count ? key(rows[$0]) : nil })
        rows = summary.rows
        updateColumns()
        table.reloadData()
        if !selected.isEmpty {
            table.selectRowIndexes(IndexSet(rows.indices.filter { selected.contains(key(rows[$0])) }), byExtendingSelection: false)
        }
        copyButton.isEnabled = !rows.isEmpty
        exportButton.isEnabled = !rows.isEmpty
        updatePlotButtons()
        if !summary.isConnected {
            statusLabel.stringValue = "Connect a Number Set tool to this tool."
        } else if !summary.hasSamples {
            statusLabel.stringValue = "The Number Set tool has no samples yet."
        } else {
            statusLabel.stringValue = "\(summary.parameterCount) \(summary.parameterCount == 1 ? "parameter" : "parameters")\(summary.leftOut > 0 ? " (\(summary.leftOut) left out)" : ""), summarized from \(summary.used) of \(summary.sampled) samples in \(summary.runs) \(summary.runs == 1 ? "run" : "runs"). \(tool.burninDescription)"
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < rows.count,
              let column = columns.first(where: { $0.id == id }) else { return nil }
        let field = NSTextField(labelWithString: column.value(rows[row]))
        field.alignment = id == "name" ? .left : .right
        field.lineBreakMode = .byTruncatingTail
        if id == "ess", tool.isLow(effectiveSampleSize: rows[row].effectiveSampleSize) {
            field.textColor = .systemRed
            field.toolTip = String(format: "Below %.0f: the chain may not have run long enough for this parameter.", tool.lowESS)
        }
        if id == "kl" {
            field.toolTip = rows[row].divergence.map {
                "The Kullback-Leibler divergence of the posterior of this parameter from its prior: \($0.text). "
                    + "Near zero, the data say little of the parameter."
            } ?? "The model gives this parameter no prior that the divergence can be worked out from."
        }
        return field
    }

    // MARK: - Taking the table elsewhere

    @objc func copyTable(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(tool.tableText, forType: .string)
    }

    @objc func exportTable(_ sender: Any?) {
        guard let window = self.window else { return }
        let text = tool.tableText
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "summary.tsv"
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


// MARK: - Working something out in the background, as often as it can be kept up with

/// Does a piece of work again each time it is asked for, away from the main thread, one at a
/// time. A request that comes while the work is going is remembered, and the work is done once
/// more when it ends. It is not started more often than every `minimumInterval` seconds, nor
/// more often than three times as long as it last took: a summary that takes long is made less
/// often, so that it never falls behind what it is a summary of. Used from the main thread.
final class BackgroundRefresher {

    /// Called on the main thread when the work is to be done: takes what the work needs (a
    /// snapshot), and gives back the work. The work runs in the background and gives back what
    /// is to be done with its result, which is called on the main thread. Nil if there is
    /// nothing to do now.
    var makeJob: (() -> (() -> (() -> Void))?)?

    var minimumInterval: TimeInterval = 1.0

    private static let queue = DispatchQueue(label: "macgui.summaries", qos: .utility, attributes: .concurrent)
    private var isWaiting = false
    private var isWorking = false
    private var askedAgain = false
    private var lastDuration: TimeInterval = 0
    private var lastEnded = Date.distantPast

    /// How many times the work has been done.
    private(set) var timesDone = 0
    var isBusy: Bool { return isWaiting || isWorking }

    func request() {
        if isWorking { askedAgain = true; return }
        guard !isWaiting else { return }
        isWaiting = true
        let wait = max(minimumInterval, 3 * lastDuration) - Date().timeIntervalSince(lastEnded)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(wait, 0.05)) { [weak self] in self?.start() }
    }

    private func start() {
        isWaiting = false
        guard let job = makeJob?() else { return }
        isWorking = true
        let began = Date()
        BackgroundRefresher.queue.async { [weak self] in
            let finish = job()
            DispatchQueue.main.async {
                finish()
                guard let self = self else { return }
                self.isWorking = false
                self.lastDuration = Date().timeIntervalSince(began)
                self.lastEnded = Date()
                self.timesDone += 1
                if self.askedAgain {
                    self.askedAgain = false
                    self.request()
                }
            }
        }
    }
}
