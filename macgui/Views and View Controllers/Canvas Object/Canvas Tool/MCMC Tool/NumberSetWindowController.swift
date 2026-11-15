//
//  NumberSetWindowController.swift
//  macgui
//
//  The viewer of the Number Set tool: the sampled values as they were taken,
//  one sample to a line. Built in code.
//

import Cocoa

/// Plots the samples of a parameter in the order they were taken, one line
/// per run. Not shown anywhere at present; kept for the graphs of the Number
/// Set Summary tool.
class TracePlotView: NSView {

    var trace: ParameterTrace? {
        didSet { needsDisplay = true }
    }

    static let runColors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemRed, .systemTeal]

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()

        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor]
        guard let trace = trace, let low = trace.values.min(), let high = trace.values.max() else { return }

        let plot = bounds.insetBy(dx: 12, dy: 20)
        let range = high > low ? high - low : 1.0
        NSAttributedString(string: String(format: "%.5g", high), attributes: attributes).draw(at: NSPoint(x: plot.minX, y: plot.maxY + 3))
        NSAttributedString(string: String(format: "%.5g", low), attributes: attributes).draw(at: NSPoint(x: plot.minX, y: plot.minY - 16))
        for (index, run) in trace.runs.enumerated() where run.count > 0 {
            let path = NSBezierPath()
            path.lineWidth = 1
            for (i, value) in run.enumerated() {
                let x = plot.minX + (run.count > 1 ? CGFloat(i) / CGFloat(run.count - 1) : 0.5) * plot.width
                let y = plot.minY + CGFloat((value - low) / range) * plot.height
                if i == 0 { path.move(to: NSPoint(x: x, y: y)) } else { path.line(to: NSPoint(x: x, y: y)) }
            }
            TracePlotView.runColors[index % TracePlotView.runColors.count].setStroke()
            path.stroke()
        }
    }
}

class NumberSetWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: NumberSet

    let table = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var observers: [NSKeyValueObservation] = []

    /// One line of the table: a sample of one run.
    struct Row {
        var run: Int            // from 1
        var sample: Int         // from 1, within the run
        var isBurnin: Bool
    }
    private(set) var rows: [Row] = []
    private var traces: [ParameterTrace] = []

    init(tool: NumberSet) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 300)
        super.init(window: window)
        buildContent()
        observers = [
            tool.observe(\NumberSet.traces, options: [.new]) { [weak self] _, _ in self?.reload() },
            tool.observe(\NumberSet.burninFraction, options: [.initial, .new]) { [weak self] _, _ in self?.reload() },
        ]
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("NumberSetWindowController is created in code")
    }

    private func buildContent() {
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [statusLabel, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window?.contentView = content
    }

    /// Lay the samples out line by line: the runs one after another, each in the order it was sampled.
    func reload() {
        // What is in sight, and what is selected, by run and sample: a chain that is running adds
        // samples to every run, so the lines of the later runs move down the table.
        func key(_ row: Int) -> (run: Int, sample: Int)? {
            return row >= 0 && row < rows.count ? (rows[row].run, rows[row].sample) : nil
        }
        let visible = table.visibleRect
        let topRow = table.rows(in: visible).location
        let top = table.numberOfRows > 0 ? key(topRow) : nil
        let offset = top == nil ? 0 : visible.minY - table.rect(ofRow: topRow).minY
        let selected = table.selectedRowIndexes.compactMap(key)
        let namesBefore = traces.map { $0.name }

        traces = tool.traces
        rows = []
        var firstRowOfRun: [Int] = []
        let runs = traces.first?.runs ?? []
        for (runIndex, run) in runs.enumerated() {
            firstRowOfRun.append(rows.count)
            let discarded = Int((Double(run.count) * tool.burninFraction).rounded(.down))
            for sample in 0..<run.count {
                rows.append(Row(run: runIndex + 1, sample: sample + 1, isBurnin: sample < discarded))
            }
        }
        func row(of key: (run: Int, sample: Int)) -> Int? {
            guard key.run >= 1, key.run <= runs.count, key.sample >= 1, key.sample <= runs[key.run - 1].count else { return nil }
            return firstRowOfRun[key.run - 1] + key.sample - 1
        }
        defer {
            // the same samples selected, and the same sample at the top, as before
            let kept = IndexSet(selected.compactMap(row))
            if kept != table.selectedRowIndexes { table.selectRowIndexes(kept, byExtendingSelection: false) }
            if let top = top, let now = row(of: top), now < table.numberOfRows {
                let y = table.rect(ofRow: now).minY + offset
                if abs(y - table.visibleRect.minY) > 0.5 { table.scroll(NSPoint(x: visible.minX, y: y)) }
            }
        }
        // the same parameters as before: only the lines are new, and the columns stay as the user left them
        if !table.tableColumns.isEmpty, namesBefore == traces.map({ $0.name }), !traces.isEmpty {
            table.reloadData()
            updateStatus(runs: runs.count)
            return
        }

        // a column for the run and the sample, then one for each parameter
        for column in table.tableColumns {
            table.removeTableColumn(column)
        }
        for (id, title, width) in [("run", "Run", CGFloat(40)), ("sample", "Sample", CGFloat(60))] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        for (index, trace) in traces.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("p\(index)"))
            column.title = trace.name
            column.width = 90
            column.headerCell.alignment = .right
            table.addTableColumn(column)
        }
        table.reloadData()
        updateStatus(runs: runs.count)
    }

    private func updateStatus(runs runCount: Int) {
        let runs = Array(repeating: 0, count: runCount)
        if traces.isEmpty {
            statusLabel.stringValue = "No samples yet. Connect an MCMC Tool to this tool and run the analysis."
        } else {
            let burnin = rows.filter { $0.isBurnin }.count
            statusLabel.stringValue = "\(rows.count) samples of \(traces.count) parameters from \(runs.count) \(runs.count == 1 ? "run" : "runs"). "
                + "The first \(String(format: "%.0f", tool.burninFraction * 100))% of each run (\(burnin) samples, shown in grey) is burn-in and is not passed on; change it with the tool's information button."
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    /// The text of a cell, for a row and the identifier of a column.
    func text(row: Int, column id: String) -> String {
        guard row < rows.count else { return "" }
        let line = rows[row]
        switch id {
        case "run": return String(line.run)
        case "sample": return String(line.sample)
        default:
            guard let index = Int(id.dropFirst()), index < traces.count, line.run - 1 < traces[index].runs.count,
                  line.sample - 1 < traces[index].runs[line.run - 1].count else { return "" }
            return String(format: "%.6g", traces[index].runs[line.run - 1][line.sample - 1])
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < rows.count else { return nil }
        let field = NSTextField(labelWithString: text(row: row, column: id))
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.textColor = rows[row].isBurnin ? .tertiaryLabelColor : .labelColor
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}
