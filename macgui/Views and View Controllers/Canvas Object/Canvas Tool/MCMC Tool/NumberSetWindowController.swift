//
//  NumberSetWindowController.swift
//  macgui
//
//  The window of the Numbers tool: a summary of each sampled parameter and a
//  plot of the samples of the selected one. Built in code.
//

import Cocoa

/// Plots the samples of a parameter in the order they were taken, one line per run.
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
        guard let trace = trace, let low = trace.values.min(), let high = trace.values.max() else {
            let text = NSAttributedString(string: "Select a parameter to see its samples.", attributes: attributes)
            text.draw(at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - 6))
            return
        }

        let plot = bounds.insetBy(dx: 12, dy: 20)
        let range = high > low ? high - low : 1.0
        NSAttributedString(string: String(format: "%.5g", high), attributes: attributes).draw(at: NSPoint(x: plot.minX, y: plot.maxY + 3))
        NSAttributedString(string: String(format: "%.5g", low), attributes: attributes).draw(at: NSPoint(x: plot.minX, y: plot.minY - 16))
        let title = NSAttributedString(string: trace.name, attributes: attributes)
        title.draw(at: NSPoint(x: plot.maxX - title.size().width, y: plot.maxY + 3))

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

    private let table = NSTableView()
    private let plot = TracePlotView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var observers: [NSKeyValueObservation] = []

    /// The traces shown: those of the tool without their burn-in.
    private var traces: [ParameterTrace] = []

    /// The columns of the table, with how each is computed.
    static let columns: [(id: String, title: String, width: CGFloat, value: (ParameterTrace) -> String)] = [
        ("name", "Parameter", 150, { $0.name }),
        ("mean", "Mean", 80, { format($0.mean) }),
        ("sd", "Std. dev.", 80, { format($0.standardDeviation) }),
        ("median", "Median", 80, { format($0.median) }),
        ("lower", "95% HPD lower", 100, { format($0.hpd95.lower) }),
        ("upper", "95% HPD upper", 100, { format($0.hpd95.upper) }),
        ("ess", "ESS", 60, { String(format: "%.0f", $0.effectiveSampleSize) }),
    ]

    class func format(_ value: Double) -> String {
        return value.isNaN ? "–" : String(format: "%.5g", value)
    }

    init(tool: NumberSet) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 360)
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
        for column in NumberSetWindowController.columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [statusLabel, scrollView, plot])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [scrollView, plot] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        plot.heightAnchor.constraint(equalToConstant: 170).isActive = true
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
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

    func reload() {
        let selected = table.selectedRow
        traces = tool.summarizedTraces
        table.reloadData()
        if traces.isEmpty {
            statusLabel.stringValue = "No samples yet. Connect an MCMC Tool to this tool and run the analysis."
            plot.trace = nil
        } else {
            let runs = traces.first?.runs.count ?? 0
            let kept = traces.first?.values.count ?? 0
            statusLabel.stringValue = "\(traces.count) parameters, \(kept) of \(tool.sampleCount) samples from \(runs) \(runs == 1 ? "run" : "runs") (the first \(String(format: "%.0f", tool.burninFraction * 100))% of each run is left out as burn-in; change it with the tool's information button)."
            let row = selected >= 0 && selected < traces.count ? selected : 0
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            plot.trace = traces[row]
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return traces.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < traces.count,
              let column = NumberSetWindowController.columns.first(where: { $0.id == id }) else { return nil }
        let field = NSTextField(labelWithString: column.value(traces[row]))
        field.alignment = id == "name" ? .left : .right
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        plot.trace = row >= 0 && row < traces.count ? traces[row] : nil
    }
}
