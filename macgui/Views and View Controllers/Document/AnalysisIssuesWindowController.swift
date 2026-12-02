//
//  AnalysisIssuesWindowController.swift
//  macgui
//
//  The result of Check Analysis: a list of what has to be put right. Clicking
//  an issue selects the tool it is about on the canvas.
//

import Cocoa

class AnalysisIssuesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let issues: [AnalysisIssue]
    /// Called with the tool of the issue that was clicked.
    var onSelect: ((ToolObject?) -> Void)?

    let table = NSTableView()

    init(title: String, explanation: String, issues: [AnalysisIssue]) {
        // errors first
        self.issues = issues.filter { $0.isError } + issues.filter { !$0.isError }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 220)
        super.init(window: window)

        let heading = NSTextField(labelWithString: title)
        heading.font = NSFont.boldSystemFont(ofSize: 13)
        let detail = NSTextField(wrappingLabelWithString: explanation)
        detail.textColor = .labelColor

        for (id, columnTitle, width) in [("kind", "", CGFloat(24)), ("tool", "Tool", CGFloat(150)), ("message", "Issue", CGFloat(340))] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = columnTitle
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let done = NSButton(title: "Done", target: self, action: #selector(dismiss(_:)))
        done.keyEquivalent = "\r"
        // (the sheet has its help button among its own buttons: a sheet is not given one when it comes to the front)
        let buttons = NSStackView(views: [HelpButton(anchor: "workspace-issues"), NSView(), done])
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [heading, detail, scrollView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [detail, scrollView, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
    }

    required init?(coder: NSCoder) {
        fatalError("AnalysisIssuesWindowController is created in code")
    }

    @objc func dismiss(_ sender: Any?) {
        guard let window = self.window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss(sender)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return issues.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < issues.count else { return nil }
        let issue = issues[row]
        switch id {
        case "kind":
            let image = NSImageView()
            image.image = NSImage(systemSymbolName: issue.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill",
                                  accessibilityDescription: issue.isError ? "Error" : "Warning")
            image.contentTintColor = issue.isError ? .systemRed : .systemYellow
            image.toolTip = issue.isError ? "Has to be put right before the analysis can run" : "A warning; the analysis can run"
            return image
        case "tool":
            let field = NSTextField(labelWithString: issue.tool?.descriptiveName ?? "Analysis")
            field.lineBreakMode = .byTruncatingTail
            return field
        default:
            let field = NSTextField(labelWithString: issue.message)
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = issue.message
            return field
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0, row < issues.count else { return }
        onSelect?(issues[row].tool)
    }
}
