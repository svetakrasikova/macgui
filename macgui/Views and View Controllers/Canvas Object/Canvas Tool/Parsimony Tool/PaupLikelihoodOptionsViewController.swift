//
//  PaupLikelihoodOptionsViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 12/15/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// The settings of the likelihood model of PAUP*.
///
/// The settings are the options of the `lset` command (see PaupLikelihoodSetting). They are
/// shown a group at a time: the groups are listed on the left, and the settings of the chosen
/// group are on the right, one to a row, each with its keyword and its value. A setting that
/// is not used, given the others, is dimmed and says when it is used. The command that will
/// be sent to PAUP* is shown at the bottom.
///
/// The view is made here, not in the storyboard: the scene of the storyboard only names the
/// class.
class PaupLikelihoodOptionsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    @objc dynamic var options: PaupOptions?

    /// The tool the settings belong to, which is told when one changes.
    weak var tool: Parsimony?

    /// The controls of one setting.
    final class Row {
        let setting: PaupLikelihoodSetting
        let view: NSView
        let label: NSTextField
        var popup: NSPopUpButton?
        var checkbox: NSButton?
        /// The fields that are typed into, and the views that are hidden with them.
        var fields: [NSTextField] = []
        var fieldHolders: [NSView] = []
        /// The field of the number that is not typed: what is left of 1 after the others.
        var remainderField: NSTextField?
        let note: NSTextField

        init(setting: PaupLikelihoodSetting, view: NSView, label: NSTextField, note: NSTextField) {
            self.setting = setting
            self.view = view
            self.label = label
            self.note = note
        }
    }

    static let noCommand = "No command is needed: every setting has its factory value."
    static let contentSize = NSSize(width: 930, height: 600)

    private(set) var selectedGroup = 0
    private(set) var rows: [Row] = []
    /// What was wrong with the last thing typed for a setting, by keyword.
    private(set) var problems: [String: String] = [:]

    let groupList = NSTableView()
    let rowsStack = NSStackView()
    let commandField = NSTextField(wrappingLabelWithString: "")
    let factoryButton = NSButton(title: "Factory Settings", target: nil, action: nil)

    // MARK: - The view

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: PaupLikelihoodOptionsViewController.contentSize))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("group"))
        column.resizingMask = .autoresizingMask
        groupList.addTableColumn(column)
        groupList.headerView = nil
        groupList.style = .inset
        groupList.rowHeight = 26
        groupList.allowsEmptySelection = false
        groupList.dataSource = self
        groupList.delegate = self
        groupList.setAccessibilityLabel("Groups of settings")
        let listScroll = NSScrollView()
        listScroll.documentView = groupList
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .bezelBorder
        listScroll.translatesAutoresizingMaskIntoConstraints = false

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        let caption = NSTextField(labelWithString: "Command sent to PAUP*")
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .secondaryLabelColor
        commandField.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        commandField.isSelectable = true
        commandField.maximumNumberOfLines = 4
        commandField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        commandField.setAccessibilityLabel("Command sent to PAUP*")
        factoryButton.target = self
        factoryButton.action = #selector(revertToFactorySettings(_:))
        factoryButton.setContentHuggingPriority(.required, for: .horizontal)
        let commandStack = NSStackView(views: [caption, commandField])
        commandStack.orientation = .vertical
        commandStack.alignment = .leading
        commandStack.spacing = 4
        commandStack.setHuggingPriority(.defaultLow, for: .horizontal)
        commandField.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let bottom = NSStackView(views: [commandStack, factoryButton])
        bottom.orientation = .horizontal
        bottom.distribution = .fill
        bottom.alignment = .top
        bottom.spacing = 16
        bottom.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(listScroll)
        root.addSubview(rowsStack)
        root.addSubview(line)
        root.addSubview(bottom)
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            listScroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            listScroll.widthAnchor.constraint(equalToConstant: 240),
            listScroll.bottomAnchor.constraint(equalTo: line.topAnchor, constant: -16),

            rowsStack.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor, constant: 20),
            rowsStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            rowsStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            rowsStack.bottomAnchor.constraint(lessThanOrEqualTo: line.topAnchor, constant: -8),

            line.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            line.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            line.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -12),

            bottom.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            bottom.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            bottom.heightAnchor.constraint(equalToConstant: 76),

            root.widthAnchor.constraint(equalToConstant: PaupLikelihoodOptionsViewController.contentSize.width),
            root.heightAnchor.constraint(equalToConstant: PaupLikelihoodOptionsViewController.contentSize.height),
        ])
        view = root
        preferredContentSize = PaupLikelihoodOptionsViewController.contentSize
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        takeSettingsOfTheTool()
        preferredContentSize = PaupLikelihoodOptionsViewController.contentSize
        show(group: selectedGroup)
    }

    /// (The page is in its window by now, if it was not when it was about to appear: without
    /// the settings of the tool nothing on the page is brought up to date.)
    override func viewDidAppear() {
        super.viewDidAppear()
        let had = options
        takeSettingsOfTheTool()
        if had !== options { show(group: selectedGroup) }
    }

    /// The settings shown are those of the tool whose window the page is in. (A page that is
    /// about to be shown is not in the window yet: the tool is found through the page that holds it.)
    private func takeSettingsOfTheTool() {
        guard let parsimony = paupToolOfWindow else { return }
        tool = parsimony
        options = parsimony.options
    }

    // MARK: - The groups

    func numberOfRows(in tableView: NSTableView) -> Int {
        return PaupLikelihoodSetting.groups.count
    }

    /// How many settings of a group are told to PAUP*.
    func numberChanged(inGroup index: Int) -> Int {
        guard let options = options else { return 0 }
        return PaupLikelihoodSetting.groups[index].settings.filter { options.likelihoodIsChanged($0) }.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let title = NSTextField(labelWithString: PaupLikelihoodSetting.groups[row].title)
        title.lineBreakMode = .byTruncatingTail
        let changed = numberChanged(inGroup: row)
        let count = NSTextField(labelWithString: changed == 0 ? "" : "\(changed)")
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        count.setContentHuggingPriority(.required, for: .horizontal)
        count.setAccessibilityLabel(changed == 1 ? "1 setting changed" : "\(changed) settings changed")
        for field in [title, count] {
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        }
        cell.textField = title
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 4),
            count.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = groupList.selectedRow
        if row >= 0 && row != selectedGroup { show(group: row) }
    }

    /// Show the settings of a group.
    func show(group index: Int) {
        _ = view
        selectedGroup = index
        for row in rows { rowsStack.removeView(row.view); row.view.removeFromSuperview() }
        rows = PaupLikelihoodSetting.groups[index].settings.map { makeRow(for: $0) }
        for row in rows {
            rowsStack.addArrangedSubview(row.view)
            row.view.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        refresh()
    }

    // MARK: - The rows

    private func identifier(_ setting: PaupLikelihoodSetting) -> NSUserInterfaceItemIdentifier {
        return NSUserInterfaceItemIdentifier(setting.key)
    }

    private func makeField(for setting: PaupLikelihoodSetting, width: CGFloat, element: Int = -1, name: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.identifier = identifier(setting)
        field.tag = element
        field.target = self
        field.action = #selector(fieldChanged(_:))
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = true
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.setAccessibilityLabel(name)
        return field
    }

    private func makeRow(for setting: PaupLikelihoodSetting) -> Row {
        let label = NSTextField(labelWithString: setting.label)
        label.lineBreakMode = .byTruncatingTail
        let keyword = NSTextField(labelWithString: setting.key)
        keyword.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        keyword.textColor = .tertiaryLabelColor
        let names = NSStackView(views: [label, keyword])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 1
        names.translatesAutoresizingMaskIntoConstraints = false
        names.widthAnchor.constraint(equalToConstant: 210).isActive = true

        let note = NSTextField(labelWithString: "")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .bottom
        controls.spacing = 8
        let values = NSStackView(views: [controls, note])
        values.orientation = .vertical
        values.alignment = .leading
        values.spacing = 2

        let line = NSStackView(views: [names, values])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 12
        line.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        container.addSubview(separator)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            line.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            line.topAnchor.constraint(equalTo: container.topAnchor, constant: 7),
            line.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -7),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
        ])

        let row = Row(setting: setting, view: container, label: label, note: note)
        // what the setting is for, when the pointer rests anywhere on its row
        for part in [container, label, keyword, controls] as [NSView] { part.toolTip = setting.toolTip }

        if !setting.choices.isEmpty {
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: setting.choices.map { $0.title })
            popup.identifier = identifier(setting)
            popup.target = self
            popup.action = #selector(choiceChanged(_:))
            popup.setAccessibilityLabel(setting.label)
            controls.addArrangedSubview(popup)
            row.popup = popup
        }
        switch setting.kind {
        case .choice:
            break
        case .flag:
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(flagChanged(_:)))
            checkbox.identifier = identifier(setting)
            checkbox.setAccessibilityLabel(setting.label)
            controls.addArrangedSubview(checkbox)
            row.checkbox = checkbox
        case .number, .text:
            let field = makeField(for: setting, width: 130, name: setting.label)
            if setting.factory.isEmpty { field.placeholderString = "none" }
            controls.addArrangedSubview(field)
            row.fields = [field]
        case .choiceOrValue where !setting.elements.isEmpty:
            for (index, element) in setting.elements.enumerated() {
                let caption = NSTextField(labelWithString: element)
                caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                caption.textColor = .secondaryLabelColor
                let field = makeField(for: setting, width: 50, element: index, name: "\(setting.label), \(element)")
                let holder = NSStackView(views: [caption, field])
                holder.orientation = .vertical
                holder.alignment = .leading
                holder.spacing = 1
                controls.addArrangedSubview(holder)
                row.fields.append(field)
                row.fieldHolders.append(holder)
            }
            if !setting.remainder.isEmpty {
                // (what is left of 1: shown as the others are, and not typed into)
                let caption = NSTextField(labelWithString: setting.remainder)
                caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                caption.textColor = .secondaryLabelColor
                let field = NSTextField(string: "")
                field.isEditable = false
                field.isSelectable = true
                field.textColor = .secondaryLabelColor
                field.translatesAutoresizingMaskIntoConstraints = false
                field.widthAnchor.constraint(equalToConstant: 50).isActive = true
                field.setAccessibilityLabel("\(setting.label), \(setting.remainder), calculated from the others")
                field.toolTip = "1 minus the other values. It cannot be changed here."
                let holder = NSStackView(views: [caption, field])
                holder.orientation = .vertical
                holder.alignment = .leading
                holder.spacing = 1
                controls.addArrangedSubview(holder)
                row.remainderField = field
                row.fieldHolders.append(holder)
            }
        case .choiceOrValue:
            let field = makeField(for: setting, width: setting.isList ? 200 : 90, name: "\(setting.label), value")
            if setting.isList { field.placeholderString = "0.1 0.2 0.3" }
            controls.addArrangedSubview(field)
            row.fields = [field]
            row.fieldHolders = [field]
        case .choiceOrName:
            let field = makeField(for: setting, width: 150, name: "\(setting.label), name")
            field.placeholderString = "name"
            controls.addArrangedSubview(field)
            row.fields = [field]
            row.fieldHolders = [field]
        }
        row.popup?.toolTip = setting.toolTip
        row.checkbox?.toolTip = setting.toolTip
        for field in row.fields { field.toolTip = setting.toolTip }
        return row
    }

    /// Whether the fields that are typed into are shown for a setting, given its value.
    private func showsTyped(_ setting: PaupLikelihoodSetting, value: String) -> Bool {
        switch setting.kind {
        case .choiceOrValue: return value == PaupLikelihoodSetting.typed
        case .choiceOrName: return setting.named.contains(value)
        default: return true
        }
    }

    /// Bring what is shown up to date with the settings.
    func refresh() {
        guard let options = options else { return }
        let earlier = tool?.earlierEstimatingOptions ?? []
        for row in rows {
            let setting = row.setting
            let applies = options.likelihoodApplies(setting)
            let value = options.likelihood(setting.key)
            row.label.textColor = applies ? .labelColor : .tertiaryLabelColor
            if let popup = row.popup {
                popup.selectItem(at: setting.choices.firstIndex { $0.value == value } ?? 0)
                popup.isEnabled = applies
                // Previous can be chosen where a tool before this one in the session makes the estimate
                if let index = setting.choices.firstIndex(where: { $0.value == PaupLikelihoodSetting.previous }) {
                    popup.autoenablesItems = false
                    popup.item(at: index)?.isEnabled = options.likelihoodPreviousIsAvailable(setting, after: earlier)
                }
            }
            if let checkbox = row.checkbox {
                checkbox.state = value == "yes" ? .on : .off
                checkbox.isEnabled = applies
            }
            let typed = options.likelihoodTyped(setting.key)
            let parts = typed.split(separator: " ").map(String.init)
            for (index, field) in row.fields.enumerated() {
                switch setting.kind {
                case .number, .text: field.stringValue = value
                case .choiceOrValue where !setting.elements.isEmpty: field.stringValue = index < parts.count ? parts[index] : ""
                default: field.stringValue = typed
                }
                field.isEnabled = applies
            }
            row.remainderField?.stringValue = setting.remainderText(ofTyped: typed) ?? ""
            row.remainderField?.isEnabled = applies
            for holder in row.fieldHolders { holder.isHidden = !showsTyped(setting, value: value) }

            if let problem = problems[setting.key] {
                row.note.stringValue = problem
                row.note.textColor = .systemRed
            } else if applies, value == PaupLikelihoodSetting.previous, !options.likelihoodPreviousIsAvailable(setting, after: earlier) {
                row.note.stringValue = "No PAUP* Tool before this one in the session estimates it."
                row.note.textColor = .systemRed
            } else if !applies {
                row.note.stringValue = setting.usedWhen
                row.note.textColor = .tertiaryLabelColor
            } else if showsTyped(setting, value: value), setting.leavesNoRemainder(options.likelihoodTyped(setting.key)) {
                row.note.stringValue = "The values have to add up to less than 1."
                row.note.textColor = .systemRed
            } else if options.likelihoodIsIncomplete(setting) {
                row.note.stringValue = "Enter the values, with a space between them."
                row.note.textColor = .secondaryLabelColor
            } else {
                row.note.stringValue = ""
            }
            row.note.isHidden = row.note.stringValue.isEmpty
        }
        let command = options.lsetString(after: earlier)
        commandField.stringValue = command.isEmpty ? PaupLikelihoodOptionsViewController.noCommand : command
        factoryButton.isEnabled = !options.lsSettings.isEmpty
        // the counts of the groups (the rows are made again; which one is chosen stays)
        groupList.reloadData(forRowIndexes: IndexSet(integersIn: 0..<groupList.numberOfRows), columnIndexes: IndexSet(integer: 0))
        if groupList.selectedRow != selectedGroup {
            groupList.selectRowIndexes(IndexSet(integer: selectedGroup), byExtendingSelection: false)
        }
    }

    // MARK: - Changes

    /// A setting was changed: the document is edited, and what is shown is brought up to date.
    private func settingChanged() {
        if let tool = tool {
            NotificationCenter.default.post(name: .didUpdateDocument, object: tool)
        }
        refresh()
    }

    private func setting(of control: NSControl) -> PaupLikelihoodSetting? {
        guard let key = control.identifier?.rawValue else { return nil }
        return PaupLikelihoodSetting.byKey[key]
    }

    @objc func choiceChanged(_ sender: NSPopUpButton) {
        guard let options = options, let setting = setting(of: sender), setting.choices.indices.contains(sender.indexOfSelectedItem) else { return }
        problems[setting.key] = nil
        options.setLikelihood(setting.key, to: setting.choices[sender.indexOfSelectedItem].value)
        settingChanged()
    }

    @objc func flagChanged(_ sender: NSButton) {
        guard let options = options, let setting = setting(of: sender) else { return }
        options.setLikelihood(setting.key, to: sender.state == .on ? "yes" : "no")
        settingChanged()
    }

    /// Something was typed. What cannot be read is not kept: the field goes back to what it
    /// held, and the row says what was wrong.
    @objc func fieldChanged(_ sender: NSTextField) {
        guard let options = options, let setting = setting(of: sender) else { return }
        let text = sender.stringValue.trimmingCharacters(in: .whitespaces)
        var problem: String? = nil
        switch setting.kind {
        case .number:
            problem = setting.problem(withTyped: text)
            if problem == nil { options.setLikelihood(setting.key, to: text) }
        case .text:
            options.setLikelihood(setting.key, to: text)
        case .choiceOrValue where !setting.elements.isEmpty:
            var parts = options.likelihoodTyped(setting.key).split(separator: " ").map(String.init)
            while parts.count < setting.elements.count { parts.append("0") }
            if parts.indices.contains(sender.tag) { parts[sender.tag] = text.isEmpty ? "?" : text }
            let whole = parts.joined(separator: " ")
            problem = setting.problem(withTyped: whole)
            if problem == nil { options.setLikelihoodTyped(setting.key, to: whole) }
        case .choiceOrValue:
            problem = setting.problem(withTyped: text)
            if problem == nil { options.setLikelihoodTyped(setting.key, to: text) }
        default:
            options.setLikelihoodTyped(setting.key, to: text)
        }
        problems[setting.key] = problem
        settingChanged()
    }

    /// Give every setting the value PAUP* starts with.
    @objc func revertToFactorySettings(_ sender: Any?) {
        guard let options = options else { return }
        view.window?.makeFirstResponder(nil)
        options.revertLikelihoodToFactorySettings()
        problems = [:]
        settingChanged()
    }
}
