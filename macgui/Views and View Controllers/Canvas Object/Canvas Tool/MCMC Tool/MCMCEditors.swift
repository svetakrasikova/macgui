//
//  MCMCEditors.swift
//  macgui
//
//  Sheets of the MCMC window for adding a move that acts on several variables
//  and for adding a monitor from RevBayes' list.
//

import Cocoa

/// A sheet built from rows of controls, with OK and Cancel.
class FormSheetController: NSWindowController {

    let rows = NSStackView()
    private var onOK: (() -> Bool)?

    /// The place in the help book that is about the sheet; each kind of sheet says its own. The
    /// sheet has its help button among its own buttons, at the left (a sheet is not given one as
    /// other windows are, when it comes to the front).
    class var helpAnchor: String? { return nil }
    /// The help button of the sheet, if it has one. (A sheet shown from several places can be
    /// pointed at the page about the place it is shown from.)
    private(set) var helpButton: HelpButton?

    init(title: String, explanation: String, width: CGFloat = 460) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let heading = NSTextField(labelWithString: title)
        heading.font = NSFont.boldSystemFont(ofSize: 13)
        let detail = NSTextField(wrappingLabelWithString: explanation)
        detail.textColor = .labelColor
        detail.preferredMaxLayoutWidth = width - 40
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8

        let ok = NSButton(title: "OK", target: self, action: #selector(okClicked(_:)))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked(_:)))
        cancel.keyEquivalent = "\u{1b}"
        var inRow: [NSView] = [NSView(), cancel, ok]
        if let anchor = type(of: self).helpAnchor {
            let help = HelpButton(anchor: anchor)
            helpButton = help
            inRow.insert(help, at: 0)
        }
        let buttons = NSStackView(views: inRow)
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [heading, detail, rows, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: width),
        ])
        window.contentView = content
    }

    required init?(coder: NSCoder) {
        fatalError("FormSheetController is created in code")
    }

    /// A row with a right-aligned label and a control.
    @discardableResult
    func addRow(_ label: String, _ control: NSView, toolTip: String? = nil) -> NSStackView {
        let text = NSTextField(labelWithString: label)
        text.alignment = .right
        text.translatesAutoresizingMaskIntoConstraints = false
        text.widthAnchor.constraint(equalToConstant: 150).isActive = true
        text.lineBreakMode = .byTruncatingTail
        let row = NSStackView(views: [text, control])
        row.orientation = .horizontal
        row.spacing = 8
        row.toolTip = toolTip
        rows.addArrangedSubview(row)
        return row
    }

    /// Show the sheet. `onOK` returns whether the entries are acceptable; if so the sheet closes.
    func begin(on parent: NSWindow, onOK: @escaping () -> Bool) {
        self.onOK = onOK
        guard let window = self.window else { return }
        window.layoutIfNeeded()
        parent.beginSheet(window, completionHandler: nil)
    }

    @objc func okClicked(_ sender: Any?) {
        if onOK?() ?? true {
            end()
        }
    }

    @objc func cancelClicked(_ sender: Any?) {
        end()
    }

    private func end() {
        guard let window = self.window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
        onOK = nil
    }
}

/// Choosing a move on several variables: its kind, weight and variables.
class JointMoveEditor: FormSheetController {

    override class var helpAnchor: String? { return "mcmc-moves" }

    let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let weightField = NSTextField(string: "1")
    private(set) var variableBoxes: [NSButton] = []
    private(set) var directionPopups: [NSPopUpButton] = []
    let variables: [SampledVariable]

    init(variables: [SampledVariable]) {
        self.variables = variables
        super.init(title: "Move on Several Variables",
                   explanation: "The move changes the chosen variables together in one step. Choose at least two. Variables on a plate are moved as a whole.")
        let available = JointMoveSetting.kinds.filter { kind in RevBayesCatalog.shared.moves.contains { $0.revName == kind.revName } || !RevBayesCatalog.shared.isFromCore }
        kindPopup.addItems(withTitles: available.map { $0.revName })
        kindPopup.target = self
        kindPopup.action = #selector(kindChanged(_:))
        addRow("Move:", kindPopup)
        weightField.alignment = .right
        weightField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        addRow("Weight:", weightField, toolTip: "How often the move is tried in each generation, relative to the others.")
        for variable in variables {
            let box = NSButton(checkboxWithTitle: variable.name, target: nil, action: nil)
            let direction = NSPopUpButton(frame: .zero, pullsDown: false)
            direction.addItems(withTitles: ["Up", "Down"])
            let row = NSStackView(views: [box, direction])
            row.orientation = .horizontal
            box.widthAnchor.constraint(equalToConstant: 180).isActive = true
            addRow("", row, toolTip: variable.type + String(repeating: "[]", count: variable.dimension))
            variableBoxes.append(box)
            directionPopups.append(direction)
        }
        kindChanged(nil)
    }

    required init?(coder: NSCoder) {
        fatalError("JointMoveEditor is created in code")
    }

    @objc private func kindChanged(_ sender: Any?) {
        let hasDirection = JointMoveSetting.kinds.first { $0.revName == kindPopup.titleOfSelectedItem }?.hasDirection ?? false
        directionPopups.forEach { $0.isHidden = !hasDirection }
        kindPopup.toolTip = JointMoveSetting.kinds.first { $0.revName == kindPopup.titleOfSelectedItem }?.explanation
    }

    /// The move as entered, or nil if fewer than two variables are chosen.
    var setting: JointMoveSetting? {
        var chosen: [String] = [], directions: [Bool] = []
        for (index, box) in variableBoxes.enumerated() where box.state == .on {
            chosen.append(variables[index].name)
            directions.append(directionPopups[index].indexOfSelectedItem == 0)
        }
        guard chosen.count >= 2, let revName = kindPopup.titleOfSelectedItem else { return nil }
        return JointMoveSetting(revName: revName, weight: max(MCMCWindowController.weight(typed: weightField.stringValue, keeping: 1), 0.01), variables: chosen, directions: directions)
    }
}

/// Choosing a monitor from RevBayes' list and giving its arguments.
class CustomMonitorEditor: FormSheetController {

    override class var helpAnchor: String? { return "mcmc-monitors" }

    /// The monitors that are always offered and so are not in this list.
    static let builtIn: Set<String> = ["mnModel", "mnFile", "mnScreen"]

    let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let everyField = NSTextField(string: "10")
    private let descriptionLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var argumentControls: [(parameter: Parameter, control: NSControl)] = []
    private var argumentRows: [NSView] = []
    let modelVariables: [(name: String, type: String)]

    init(modelVariables: [(name: String, type: String)], every: Int) {
        self.modelVariables = modelVariables
        super.init(title: "Add a Monitor",
                   explanation: "RevBayes has other monitors besides the three in the list. Each writes a file of its own next to the other files of the run.",
                   width: 520)
        let names = RevBayesCatalog.shared.monitors.map { $0.revName }.filter { !CustomMonitorEditor.builtIn.contains($0) }
        kindPopup.addItems(withTitles: Array(NSOrderedSet(array: names)) as? [String] ?? names)
        kindPopup.target = self
        kindPopup.action = #selector(kindChanged(_:))
        addRow("Monitor:", kindPopup)
        descriptionLabel.textColor = .labelColor
        descriptionLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        descriptionLabel.preferredMaxLayoutWidth = 330
        addRow("", descriptionLabel)
        everyField.integerValue = every
        everyField.tag = every      // (what the monitor is given when what is typed is not a number)
        everyField.alignment = .right
        everyField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        addRow("Every (generations):", everyField)
        kindChanged(nil)
    }

    required init?(coder: NSCoder) {
        fatalError("CustomMonitorEditor is created in code")
    }

    /// The variables of the model that can be given for a parameter.
    func candidates(for parameter: Parameter) -> [String] {
        let accepted = (parameter.acceptedTypes.isEmpty ? [parameter.type] : parameter.acceptedTypes).map { $0.replacingOccurrences(of: "[]", with: "") }
        let scalars: Set<String> = ["String", "Bool", "Natural", "Integer", "IntegerPos", "Real", "RealPos", "Probability"]
        guard !accepted.allSatisfy({ scalars.contains($0) }) else { return [] }
        return modelVariables.filter { variable in
            accepted.contains { $0 == "RevObject" || RevBayesCatalog.shared.isType(variable.type, kindOf: $0) }
        }.map { $0.name }
    }

    @objc private func kindChanged(_ sender: Any?) {
        for row in argumentRows {
            rows.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        argumentRows = []
        argumentControls = []
        let template = CustomMonitorSetting(revName: kindPopup.titleOfSelectedItem ?? "", every: 10)
        descriptionLabel.stringValue = template.definition?.descriptiveString ?? ""
        for parameter in template.editableParameters {
            let control: NSControl
            let choices = candidates(for: parameter)
            if parameter.type == "Bool" {
                let popup = NSPopUpButton(frame: .zero, pullsDown: false)
                popup.addItems(withTitles: ["default", "TRUE", "FALSE"])
                control = popup
            } else if !choices.isEmpty {
                let combo = NSComboBox()
                combo.addItems(withObjectValues: choices)
                combo.completes = true
                if !parameter.isOptional, choices.count == 1 { combo.stringValue = choices[0] }
                control = combo
            } else {
                control = NSTextField(string: "")
            }
            if !(control is NSPopUpButton) {
                control.widthAnchor.constraint(equalToConstant: 200).isActive = true
            }
            let type = parameter.acceptedTypes.isEmpty ? parameter.type : parameter.acceptedTypes.joined(separator: " or ")
            let row = addRow(parameter.name + (parameter.isOptional ? " (optional):" : ":"), control, toolTip: parameter.descriptiveString + "\n" + type)
            argumentRows.append(row)
            argumentControls.append((parameter, control))
        }
        window?.layoutIfNeeded()
    }

    /// The monitor as entered.
    var setting: CustomMonitorSetting {
        var arguments: [String: String] = [:]
        for (parameter, control) in argumentControls {
            if let popup = control as? NSPopUpButton {
                if popup.indexOfSelectedItem > 0, let title = popup.titleOfSelectedItem { arguments[parameter.name] = title }
            } else {
                let text = control.stringValue.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { arguments[parameter.name] = text }
            }
        }
        return CustomMonitorSetting(revName: kindPopup.titleOfSelectedItem ?? "", every: MCMCWindowController.every(typed: everyField.stringValue, keeping: max(everyField.tag, 1)), arguments: arguments)
    }
}
