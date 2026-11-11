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
        case intervalLevel, intervalKind, runsSeparately, excludedParameters, significantDigits, flagsLowESS, lowESS
    }

    // MARK: - How the summary is made

    private func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    /// The share of the samples the credible interval holds.
    var intervalLevel: Double = 0.95 { didSet { settingsDidChange() } }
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
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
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
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(intervalLevel, forKey: Key.intervalLevel.rawValue)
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
    }

    func interval(of trace: ParameterTrace) -> (lower: Double, upper: Double) {
        switch intervalKind {
        case .highestDensity: return trace.highestDensityInterval(level: intervalLevel)
        case .equalTailed: return trace.equalTailedInterval(level: intervalLevel)
        }
    }

    private func row(_ trace: ParameterTrace, run: Int?, scaleReduction: Double) -> Row {
        let bounds = interval(of: trace)
        return Row(name: trace.name, run: run, mean: trace.mean, standardDeviation: trace.standardDeviation, median: trace.median,
                   lower: bounds.lower, upper: bounds.upper, effectiveSampleSize: trace.effectiveSampleSize, scaleReduction: scaleReduction)
    }

    /// The summary, line by line.
    var rows: [Row] {
        var rows: [Row] = []
        for trace in traces {
            let agreement = trace.potentialScaleReduction
            if runsSeparately && trace.runs.count > 1 {
                for (index, run) in trace.runs.enumerated() {
                    rows.append(row(ParameterTrace(name: trace.name, runs: [run]), run: index + 1, scaleReduction: agreement))
                }
            } else {
                rows.append(row(trace, run: nil, scaleReduction: agreement))
            }
        }
        return rows
    }

    /// Whether the samples are of more than one run.
    var hasSeveralRuns: Bool {
        return traces.contains { $0.runs.count > 1 }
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
        var columns = [Column(id: "name", title: "Parameter", value: { $0.name })]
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
            let checkbox = NSButton(checkboxWithTitle: trace.name, target: nil, action: nil)
            checkbox.state = tool.excludedParameters.contains(trace.name) ? .off : .on
            parameterCheckboxes.append(checkbox)
            list.addArrangedSubview(checkbox)
        }
        if parameterCheckboxes.isEmpty {
            let none = NSTextField(labelWithString: tool.source == nil ? "No Number Set tool is connected." : "The Number Set tool has no samples yet.")
            none.textColor = .secondaryLabelColor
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
        burninLabel.textColor = .secondaryLabelColor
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
        table.delegate = self
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        statusLabel.textColor = .secondaryLabelColor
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
        let buttons = NSStackView(views: [spacer, copyButton, exportButton])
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

    @objc private func sourceMayHaveChanged(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(reload), object: nil)
        perform(#selector(reload), with: nil, afterDelay: 0.3)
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

    @objc func reload() {
        rows = tool.rows
        updateColumns()
        table.reloadData()
        copyButton.isEnabled = !rows.isEmpty
        exportButton.isEnabled = !rows.isEmpty
        guard let source = tool.source else {
            statusLabel.stringValue = "Connect a Number Set tool to this tool."
            return
        }
        let traces = tool.traces
        if tool.availableTraces.isEmpty {
            statusLabel.stringValue = "The Number Set tool has no samples yet."
        } else {
            let runs = traces.first?.runs.count ?? tool.availableTraces.first?.runs.count ?? 0
            let used = traces.first?.values.count ?? tool.availableTraces.first?.values.count ?? 0
            let leftOut = tool.availableTraces.count - traces.count
            statusLabel.stringValue = "\(traces.count) \(traces.count == 1 ? "parameter" : "parameters")\(leftOut > 0 ? " (\(leftOut) left out)" : ""), summarized from \(used) of \(source.sampleCount) samples in \(runs) \(runs == 1 ? "run" : "runs"). \(tool.burninDescription)"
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
