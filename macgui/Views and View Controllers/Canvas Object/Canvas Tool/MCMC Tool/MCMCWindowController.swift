//
//  MCMCWindowController.swift
//  macgui
//
//  The settings of an MCMC Tool, with the controls to run the analysis and a
//  view of the Rev script and of what RevBayes prints. Built in code.
//

import Cocoa

class MCMCWindowController: NSWindowController {

    let tool: MCMC

    private let generationsField = NSTextField()
    private let burninField = NSTextField()
    private let runsField = NSTextField()
    private let movesTable = NSTableView()
    private let monitorsTable = NSTableView()
    private var sampledVariables: [SampledVariable] = []
    private let scriptButton = NSButton(title: "Show Rev Script", target: nil, action: nil)
    private let folderLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let logView = NSTextView()
    private var observers: [NSKeyValueObservation] = []

    override func showWindow(_ sender: Any?) {
        reloadMoves()
        super.showWindow(sender)
    }

    init(tool: MCMC) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 380)
        super.init(window: window)
        buildContent()
        showSettings()
        reloadMoves()
        observeTool()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("MCMCWindowController is created in code")
    }

    // MARK: - Layout

    private func buildContent() {

        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        formatter.allowsFloats = false
        for field in [generationsField, burninField, runsField] {
            field.formatter = formatter
            field.alignment = .right
            field.target = self
            field.action = #selector(settingEdited(_:))
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        generationsField.toolTip = "The length of the chain."
        burninField.toolTip = "Generations run before sampling starts, during which the moves are tuned."
        runsField.toolTip = "The number of independent chains."

        let grid = NSGridView(views: [
            [label("Generations:"), generationsField],
            [label("Burn-in generations:"), burninField],
            [label("Number of runs:"), runsField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing

        scriptButton.target = self
        scriptButton.action = #selector(showScriptClicked(_:))
        let buttons = NSStackView(views: [scriptButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        logView.isEditable = false
        logView.isRichText = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.textContainerInset = NSSize(width: 6, height: 6)
        logView.autoresizingMask = [.width]
        logView.isVerticallyResizable = true
        logView.textContainer?.widthTracksTextView = true
        let scrollView = NSScrollView()
        scrollView.documentView = logView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let top = NSStackView(views: [grid, NSView(), buttons])
        top.orientation = .horizontal
        top.alignment = .bottom

        // where the files of a run are kept
        let chooseFolder = NSButton(title: "Choose\u{2026}", target: self, action: #selector(chooseFolderClicked(_:)))
        let clearFolder = NSButton(title: "Use a Temporary Folder", target: self, action: #selector(clearFolderClicked(_:)))
        let revealFolder = NSButton(title: "Show in Finder", target: self, action: #selector(revealFolderClicked(_:)))
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let folderRow = NSStackView(views: [NSTextField(labelWithString: "Files of a run are kept in:"), folderLabel, NSView(), chooseFolder, clearFolder, revealFolder])
        folderRow.orientation = .horizontal
        folderRow.spacing = 8

        let stack = NSStackView(views: [top, folderRow, progressIndicator, statusLabel, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [top, folderRow, progressIndicator, statusLabel, scrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        let tabView = NSTabView()
        tabView.delegate = self
        for (title, view) in [("Settings", content), ("Moves", buildMovesTab()), ("Monitors", buildMonitorsTab())] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = view
            tabView.addTabViewItem(item)
        }
        window?.contentView = tabView
    }

    // MARK: - Moves tab

    private enum Column: String {
        case enabled, variable, move, weight, monitor, every
    }

    private func column(_ id: Column, _ title: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id.rawValue))
        column.title = title
        column.width = width
        return column
    }

    private func scrollView(around table: NSTableView) -> NSScrollView {
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        return scrollView
    }

    private func tab(_ views: [NSView], stretching stretched: NSView) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stretched.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        stretched.setContentHuggingPriority(.defaultLow, for: .vertical)
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private func buildMovesTab() -> NSView {
        movesTable.addTableColumn(column(.enabled, "Use", width: 34))
        movesTable.addTableColumn(column(.variable, "Variable", width: 130))
        movesTable.addTableColumn(column(.move, "Move", width: 250))
        movesTable.addTableColumn(column(.weight, "Weight", width: 70))
        let scrollView = self.scrollView(around: movesTable)

        let explanation = NSTextField(wrappingLabelWithString: "Each random variable of the model is updated by the moves listed for it. The weight is how often a move is tried in each generation, relative to the others. A variable on a plate has one row for all its elements.")
        explanation.textColor = .secondaryLabelColor
        explanation.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        let add = NSButton(title: "Add Move", target: self, action: #selector(addMoveClicked(_:)))
        add.toolTip = "Add another move for the variable of the selected row."
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeMoveClicked(_:)))
        let reset = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetMovesClicked(_:)))
        let addJoint = NSButton(title: "Add Move on Several Variables\u{2026}", target: self, action: #selector(addJointMoveClicked(_:)))
        addJoint.toolTip = "A move that changes several variables together, such as mvUpDownScale."
        let buttons = NSStackView(views: [add, addJoint, remove, NSView(), reset])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false
        let view = tab([explanation, scrollView, buttons], stretching: scrollView)
        buttons.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        explanation.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        return view
    }

    private func buildMonitorsTab() -> NSView {
        monitorsTable.addTableColumn(column(.enabled, "Use", width: 34))
        monitorsTable.addTableColumn(column(.monitor, "Records", width: 360))
        monitorsTable.addTableColumn(column(.every, "Every (generations)", width: 130))
        let scrollView = self.scrollView(around: monitorsTable)
        let explanation = NSTextField(wrappingLabelWithString: "What the analysis records while it runs. Parameters go to a Numbers tool and trees to a Tree Set tool, if one is connected to the matching outlet of the MCMC Tool.")
        explanation.textColor = .secondaryLabelColor
        explanation.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let addMonitor = NSButton(title: "Add Monitor\u{2026}", target: self, action: #selector(addMonitorClicked(_:)))
        addMonitor.toolTip = "Add one of RevBayes' other monitors."
        let removeMonitor = NSButton(title: "Remove", target: self, action: #selector(removeMonitorClicked(_:)))
        removeMonitor.toolTip = "Remove the selected monitor. The first three can be switched off but not removed."
        let buttons = NSStackView(views: [addMonitor, removeMonitor, NSView()])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false
        let view = tab([explanation, scrollView, buttons], stretching: scrollView)
        explanation.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        buttons.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        return view
    }

    // MARK: - Moves on several variables, and other monitors

    private var editor: FormSheetController?

    @objc private func addJointMoveClicked(_ sender: Any?) {
        guard let window = self.window else { return }
        reloadMoves()
        let editor = JointMoveEditor(variables: sampledVariables)
        self.editor = editor
        editor.begin(on: window) { [weak self, weak editor] in
            guard let self = self, let setting = editor?.setting else {
                NSSound.beep()
                return false
            }
            self.tool.jointMoves = self.tool.jointMoves + [setting]
            self.movesTable.reloadData()
            return true
        }
    }

    @objc private func addMonitorClicked(_ sender: Any?) {
        guard let window = self.window else { return }
        let editor = CustomMonitorEditor(modelVariables: tool.modelVariables(), every: tool.monitor(.parameters).every)
        self.editor = editor
        editor.begin(on: window) { [weak self, weak editor] in
            guard let self = self, let setting = editor?.setting else { return false }
            guard setting.missingArguments.isEmpty else {
                let alert = NSAlert()
                alert.messageText = "\(setting.revName) needs a value for \(setting.missingArguments.joined(separator: ", "))."
                alert.runModal()
                return false
            }
            self.tool.customMonitors = self.tool.customMonitors + [setting]
            self.monitorsTable.reloadData()
            return true
        }
    }

    @objc private func removeMonitorClicked(_ sender: Any?) {
        let index = monitorsTable.selectedRow - tool.monitors.count
        guard index >= 0, index < tool.customMonitors.count else {
            NSSound.beep()
            return
        }
        var monitors = tool.customMonitors
        monitors.remove(at: index)
        tool.customMonitors = monitors
        monitorsTable.reloadData()
    }

    /// Read the model again, in case it changed since the window was opened.
    func reloadMoves() {
        sampledVariables = tool.updateMoves()
        movesTable.reloadData()
        monitorsTable.reloadData()
    }

    private func variable(named name: String) -> SampledVariable? {
        return sampledVariables.first { $0.name == name }
    }

    /// The moves that can be chosen for a row: those RevBayes has for the
    /// variable's type, and the current one even if it is not among them.
    func moveChoices(for setting: MoveSetting) -> [String] {
        var choices: [String] = []
        if let variable = variable(named: setting.variable) {
            choices = RevBayesCatalog.shared.moveNames(forType: variable.type, dimension: variable.dimension)
        }
        if !choices.contains(setting.revName) {
            choices.insert(setting.revName, at: 0)
        }
        return choices
    }

    @objc private func addMoveClicked(_ sender: NSButton) {
        let row = movesTable.selectedRow
        let variableName: String
        if row >= 0, row < tool.moves.count {
            variableName = tool.moves[row].variable
        } else if let first = sampledVariables.first {
            variableName = first.name
        } else {
            return
        }
        let template = MoveSetting(variable: variableName, revName: "", weight: 1.0)
        let used = Set(tool.moves.filter { $0.variable == variableName }.map { $0.revName })
        let choices = moveChoices(for: template).filter { !$0.isEmpty }
        guard let revName = choices.first(where: { !used.contains($0) }) ?? choices.first else { return }
        template.revName = revName
        var moves = tool.moves
        let insertAt = (moves.lastIndex { $0.variable == variableName } ?? moves.count - 1) + 1
        moves.insert(template, at: insertAt)
        tool.moves = moves
        movesTable.reloadData()
        movesTable.selectRowIndexes(IndexSet(integer: insertAt), byExtendingSelection: false)
    }

    @objc private func removeMoveClicked(_ sender: NSButton) {
        let row = movesTable.selectedRow
        if row >= tool.moves.count, row - tool.moves.count < tool.jointMoves.count {
            var joint = tool.jointMoves
            joint.remove(at: row - tool.moves.count)
            tool.jointMoves = joint
            movesTable.reloadData()
            return
        }
        guard row >= 0, row < tool.moves.count else { return }
        var moves = tool.moves
        moves.remove(at: row)
        tool.moves = moves
        movesTable.reloadData()
    }

    @objc private func resetMovesClicked(_ sender: NSButton) {
        tool.resetMoves()
        reloadMoves()
    }

    @objc private func cellEdited(_ sender: NSControl) {
        guard let table = sender.enclosingTableView else { return }
        let row = table.row(for: sender)
        let column = table.column(for: sender)
        guard row >= 0, column >= 0, let id = Column(rawValue: table.tableColumns[column].identifier.rawValue) else { return }

        if table === movesTable, row >= tool.moves.count, row - tool.moves.count < tool.jointMoves.count {
            let setting = tool.jointMoves[row - tool.moves.count]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .weight: setting.weight = max(sender.doubleValue, 0)
            default: break
            }
        } else if table === monitorsTable, row >= tool.monitors.count, row - tool.monitors.count < tool.customMonitors.count {
            let setting = tool.customMonitors[row - tool.monitors.count]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .every: setting.every = max(sender.integerValue, 1)
            default: break
            }
        } else if table === movesTable, row < tool.moves.count {
            let setting = tool.moves[row]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .move: setting.revName = (sender as? NSPopUpButton)?.titleOfSelectedItem ?? setting.revName
            case .weight: setting.weight = max(sender.doubleValue, 0)
            default: break
            }
        } else if table === monitorsTable, row < tool.monitors.count {
            let setting = tool.monitors[row]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .every: setting.every = max(sender.integerValue, 1)
            default: break
            }
        }
        tool.settingsChanged()
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    // MARK: - Settings

    @objc private func chooseFolderClicked(_ sender: NSButton) {
        guard let window = self.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Each run is kept in a folder of its own inside the folder you choose."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.tool.setOutputFolder(url)
            self?.showSettings()
        }
    }

    @objc private func clearFolderClicked(_ sender: NSButton) {
        tool.setOutputFolder(nil)
        showSettings()
    }

    @objc private func revealFolderClicked(_ sender: NSButton) {
        if let folder = tool.savedRunFolder ?? tool.outputDirectory ?? tool.outputFolder {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private func showSettings() {
        folderLabel.stringValue = tool.outputFolder?.path ?? "a temporary folder"
        folderLabel.toolTip = folderLabel.stringValue
        generationsField.integerValue = tool.generations
        burninField.integerValue = tool.burnin
        runsField.integerValue = tool.runs
    }

    /// Take the values in the fields; out-of-range values are corrected.
    func commitSettings() {
        window?.makeFirstResponder(nil)
        let generations = max(generationsField.integerValue, 1)
        let burnin = max(burninField.integerValue, 0)
        let runs = min(max(runsField.integerValue, 1), 16)
        if tool.generations != generations { tool.generations = generations }
        if tool.burnin != burnin { tool.burnin = burnin }
        if tool.runs != runs { tool.runs = runs }
        showSettings()
    }

    @objc private func settingEdited(_ sender: NSTextField) {
        commitSettings()
    }

    // MARK: - Actions

    @objc private func showScriptClicked(_ sender: NSButton) {
        commitSettings()
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-mcmc")
            let script = try tool.script(outputDirectory: directory)
            tool.log = script.text
            statusLabel.stringValue = "The Rev script of the analysis. Files are written to a new folder for each run."
        } catch {
            tool.log = "The script could not be written.\n\n\(error.localizedDescription)\n"
            statusLabel.stringValue = "The model is not complete."
        }
    }

    // MARK: - Following the run

    private func observeTool() {
        observers = [
            tool.observe(\MCMC.log, options: [.initial, .new]) { [weak self] tool, _ in
                guard let self = self else { return }
                self.logView.string = tool.log
                self.logView.scrollToEndOfDocument(nil)
            },
            tool.observe(\MCMC.progress, options: [.initial, .new]) { [weak self] tool, _ in
                self?.progressIndicator.doubleValue = tool.progress
            },
            tool.observe(\MCMC.isRunning, options: [.initial, .new]) { [weak self] tool, _ in
                guard let self = self else { return }
                if tool.isRunning {
                    self.statusLabel.stringValue = "The analysis is running. Use Stop Analysis in the main window to end it early."
                } else if tool.progress >= 1.0 {
                    self.statusLabel.stringValue = "Done: \(tool.sampledTreeCount) trees and \(tool.sampledParameterCount) parameters sampled. Files are in \(tool.outputDirectory?.path ?? "")"
                } else {
                    self.statusLabel.stringValue = "The chain is run when the analysis is run (Run Analysis in the main window)."
                }
                self.scriptButton.isEnabled = !tool.isRunning
                for field in [self.generationsField, self.burninField, self.runsField] {
                    field.isEnabled = !tool.isRunning
                }
            },
        ]
    }
}

// MARK: - Tables of moves and monitors

extension MCMCWindowController: NSTableViewDataSource, NSTableViewDelegate, NSTabViewDelegate {

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        reloadMoves()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === movesTable ? tool.moves.count + tool.jointMoves.count : tool.monitors.count + tool.customMonitors.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn = tableColumn, let id = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }
        let isMoves = tableView === movesTable
        func plainField(_ text: String, toolTip: String? = nil) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = toolTip ?? text
            return field
        }
        func editableField(_ text: String) -> NSTextField {
            let field = NSTextField(string: text)
            field.alignment = .right
            field.target = self
            field.action = #selector(cellEdited(_:))
            return field
        }
        func checkbox(_ on: Bool) -> NSButton {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(cellEdited(_:)))
            box.state = on ? .on : .off
            return box
        }
        // rows after the ordinary ones: moves on several variables, and added monitors
        if isMoves, row >= tool.moves.count {
            guard row - tool.moves.count < tool.jointMoves.count else { return nil }
            let joint = tool.jointMoves[row - tool.moves.count]
            switch id {
            case .enabled: return checkbox(joint.isEnabled)
            case .variable: return plainField(joint.summary)
            case .move: return plainField(joint.revName, toolTip: JointMoveSetting.kinds.first { $0.revName == joint.revName }?.explanation)
            case .weight: return editableField(ModelRevGenerator.number(joint.weight))
            default: return nil
            }
        }
        if !isMoves, row >= tool.monitors.count {
            guard row - tool.monitors.count < tool.customMonitors.count else { return nil }
            let custom = tool.customMonitors[row - tool.monitors.count]
            switch id {
            case .enabled: return checkbox(custom.isEnabled)
            case .monitor: return plainField(custom.summary, toolTip: custom.definition?.descriptiveString)
            case .every: return editableField(String(custom.every))
            default: return nil
            }
        }
        guard row < (isMoves ? tool.moves.count : tool.monitors.count) else { return nil }
        let move = isMoves ? tool.moves[row] : nil
        let monitor = isMoves ? nil : tool.monitors[row]

        func textField(_ text: String, editable: Bool) -> NSTextField {
            let field = NSTextField(string: text)
            field.isBordered = editable
            field.drawsBackground = editable
            field.isEditable = editable
            field.lineBreakMode = .byTruncatingTail
            if editable {
                field.alignment = .right
                field.target = self
                field.action = #selector(cellEdited(_:))
            }
            return field
        }

        switch id {
        case .enabled:
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(cellEdited(_:)))
            box.state = (move?.isEnabled ?? monitor?.isEnabled ?? false) ? .on : .off
            return box
        case .variable:
            // name the variable on its first row only, so its moves read as a group
            let isFirst = row == 0 || tool.moves[row - 1].variable != move!.variable
            let field = textField(isFirst ? move!.variable : "", editable: false)
            if let variable = variable(named: move!.variable) {
                field.toolTip = variable.type + String(repeating: "[]", count: variable.dimension)
            }
            return field
        case .move:
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.isBordered = false
            popup.addItems(withTitles: moveChoices(for: move!))
            popup.selectItem(withTitle: move!.revName)
            popup.target = self
            popup.action = #selector(cellEdited(_:))
            popup.toolTip = RevBayesCatalog.shared.moves.first { $0.revName == move!.revName }?.descriptiveString
            return popup
        case .weight:
            let field = textField(ModelRevGenerator.number(move!.weight), editable: true)
            return field
        case .monitor:
            let field = textField("\(monitor!.kind.title): \(monitor!.kind.explanation)", editable: false)
            field.toolTip = monitor!.kind.explanation
            return field
        case .every:
            return textField(String(monitor!.every), editable: true)
        }
    }
}

private extension NSView {
    var enclosingTableView: NSTableView? {
        var view = superview
        while let current = view {
            if let table = current as? NSTableView { return table }
            view = current.superview
        }
        return nil
    }
}

