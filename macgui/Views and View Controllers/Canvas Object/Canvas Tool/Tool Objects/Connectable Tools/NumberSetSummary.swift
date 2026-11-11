//
//  NumberSetSummary.swift
//  macgui
//
//  The Number Set Summary tool: summarizes the samples of the Number Set tool
//  connected to it, parameter by parameter.
//

import Cocoa

extension ConnectorType {
    /// The connection from a Tree Set tool to the tool that summarizes its trees.
    static let treeSummary: ConnectorType = .orange
}

@objcMembers
class NumberSetSummary: Connectable {

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.numbersetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .numberSummary)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }

    /// The Number Set tool connected to the inlet.
    var source: NumberSet? {
        for connection in analysis.arrows where connection.to === self {
            if let numbers = connection.from as? NumberSet {
                return numbers
            }
        }
        return nil
    }

    /// The samples that are summarized: those of the Number Set tool, without their burn-in.
    var traces: [ParameterTrace] {
        return source?.summarizedTraces ?? []
    }
}

/// The window of the Number Set Summary tool: the mean, standard deviation,
/// median, 95% credible interval and effective sample size of each parameter.
class NumberSetSummaryWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tool: NumberSetSummary

    let table = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private(set) var traces: [ParameterTrace] = []

    /// The columns of the table, with how each is computed.
    static let columns: [(id: String, title: String, value: (ParameterTrace) -> String)] = [
        ("name", "Parameter", { $0.name }),
        ("mean", "Mean", { format($0.mean) }),
        ("sd", "Std. dev.", { format($0.standardDeviation) }),
        ("median", "Median", { format($0.median) }),
        ("lower", "95% HPD lower", { format($0.hpd95.lower) }),
        ("upper", "95% HPD upper", { format($0.hpd95.upper) }),
        ("ess", "ESS", { String(format: "%.0f", $0.effectiveSampleSize) }),
    ]

    class func format(_ value: Double) -> String {
        return value.isNaN ? "–" : String(format: "%.5g", value)
    }

    init(tool: NumberSetSummary) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 280)
        super.init(window: window)

        for column in NumberSetSummaryWindowController.columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            // The columns start out equally wide and share the width of the
            // window equally, until the user makes one wider or narrower.
            tableColumn.width = 95
            tableColumn.minWidth = 50
            tableColumn.resizingMask = [.autoresizingMask, .userResizingMask]
            if column.id != "name" { tableColumn.headerCell.alignment = .right }
            table.addTableColumn(tableColumn)
        }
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
        window.contentView = content
        window.center()
        // fill the width of the table from the start
        content.layoutSubtreeIfNeeded()
        table.sizeToFit()

        // the samples and the burn-in belong to the Number Set tool; follow its changes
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

    @objc func reload() {
        traces = tool.traces
        table.reloadData()
        guard let source = tool.source else {
            statusLabel.stringValue = "Connect a Number Set tool to this tool."
            return
        }
        if traces.isEmpty {
            statusLabel.stringValue = "The Number Set tool has no samples yet."
        } else {
            let runs = traces.first?.runs.count ?? 0
            statusLabel.stringValue = "\(traces.count) parameters, summarized from \(traces.first?.values.count ?? 0) of \(source.sampleCount) samples in \(runs) \(runs == 1 ? "run" : "runs") (the burn-in set on the Number Set tool is left out)."
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return traces.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < traces.count,
              let column = NumberSetSummaryWindowController.columns.first(where: { $0.id == id }) else { return nil }
        let field = NSTextField(labelWithString: column.value(traces[row]))
        field.alignment = id == "name" ? .left : .right
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}
