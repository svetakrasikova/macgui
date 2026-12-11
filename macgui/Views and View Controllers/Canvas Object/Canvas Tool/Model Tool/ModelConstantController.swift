//
//  ModelConstantController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/6/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ModelConstantController: ModelPaletteItemController {

    
 
    @IBOutlet weak var valuePopup: NSPopUpButton!
    @IBOutlet weak var valueTextField: NSTextField!
    @IBOutlet weak var popupStack: NSStackView!
    @IBOutlet weak var textFieldStack: NSStackView!
    @IBOutlet var arrayController: NSArrayController!
    
    
    @objc dynamic var valueData: [TypeBundle] {
        var bundles: [TypeBundle] = []
        guard let modelNode = modelNode else { return bundles }
        guard let constant = modelNode.node as? PaletteVariable
        else { return bundles }
        guard let delegate = self.delegate as? ModelCanvasViewController, let model = delegate.model
        else { return bundles }
        if constant.type == MatrixDataType.AbstractHomologousDiscreteCharacterData.rawValue || constant.superclasses.contains(MatrixDataType.AbstractHomologousDiscreteCharacterData.rawValue) {
            for dm in model.dataMatrices {
                bundles.append(TypeBundle(dataMatrix: dm))
            }
        } else {
            var data: [NumberList] = []
            for l in model.numberData.numberLists {
                if constant.type == l.type.rawValue && constant.dimension == l.dimension {
                    data.append(l)
                }
            }
            guard !data.isEmpty else { return [] }
            let numberList = try! NumberList.flattenLists(lists: data)
            bundles =  numberList.numberBundles
        }
        return bundles
    }
    
    
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setValueSelector()
    }
    
    
    override func viewWillAppear() {
        super.viewWillAppear()
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: 250, height: fittingSize.height)
        arrayController.content = valueData
        
    }
    
    func setValueSelector() {
        guard let modelNode = modelNode, let variable = modelNode.node as? PaletteVariable
        else { return }
        if modelNode.isTree {
            prepareTreeMenu()
            return
        }
        switch variable.dimension {
        case 0:
            displayValueSelector(hideTextField: false)
            valueTextField.formatter = ModelConstantController.formatter(forType: variable.type)
        default:
            // the values are typed into the Value field; the number of values
            // typed is the length of the vector
            displayValueSelector(hideTextField: false)
            prepareTypedValueField(for: variable)
        }
        
    }
    
    /// How a single value of the given type is shown and what may be typed
    /// for it: whole numbers only for the integer types, and nothing outside
    /// the range of the type.
    class func formatter(forType type: String) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        switch type {
        case "Integer", "Natural", "IntegerPos":
            formatter.allowsFloats = false
            formatter.maximumFractionDigits = 0
            formatter.minimumFractionDigits = 0
            formatter.roundingMode = .halfEven
            if type == "Natural" { formatter.minimum = 0 }
            if type == "IntegerPos" { formatter.minimum = 1 }
        default:
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 10
            if type == "RealPos" { formatter.minimum = 0 }
            if type == "Probability" {
                formatter.minimum = 0
                formatter.maximum = 1
            }
        }
        return formatter
    }
    
    // MARK: - A tree that was read from a file

    /// The trees a constant that is a tree can be: those read by the Read
    /// Tree tools connected to the Model Tool.
    private(set) var treeChoices: [TypeBundle] = []

    /// A constant that is a tree is not typed: it is chosen from the trees
    /// given to the model.
    private func prepareTreeMenu() {
        guard let node = modelNode, let model = (delegate as? ModelCanvasViewController)?.model else { return }
        displayValueSelector(hideTextField: true)
        // the menu is filled here, not from the list of number data
        for binding in [NSBindingName.selectedIndex, .contentValues, .content] { valuePopup.unbind(binding) }
        treeChoices = model.inputTreeChoices()
        valuePopup.removeAllItems()
        let held = (node.constantValue as? TypeBundle)?.inputTreeNumber
        if treeChoices.isEmpty {
            valuePopup.addItem(withTitle: held == nil ? "No trees: connect a Read Tree tool" : "Tree \(held!) (no Read Tree tool is connected)")
            valuePopup.isEnabled = false
            valuePopup.toolTip = "Connect a Read Tree tool that has read a file of trees to the Model Tool; its trees can then be chosen here."
            return
        }
        valuePopup.isEnabled = true
        valuePopup.addItem(withTitle: "Choose a tree")
        for choice in treeChoices {
            // (a menu item for each tree, even if two have the same title)
            let item = NSMenuItem(title: choice.valueString, action: nil, keyEquivalent: "")
            valuePopup.menu?.addItem(item)
        }
        valuePopup.target = self
        valuePopup.action = #selector(treeChosen(_:))
        valuePopup.toolTip = "The tree, read by a Read Tree tool, that this constant of the model is."
        if let number = held, number >= 1, number <= treeChoices.count {
            valuePopup.selectItem(at: number)
        } else if treeChoices.count == 1 && held == nil {
            // the only tree there is: take it
            valuePopup.selectItem(at: 1)
            node.constantValue = treeChoices[0]
        }
    }

    @objc private func treeChosen(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 1, index <= treeChoices.count else { return }
        modelNode?.constantValue = treeChoices[index - 1]
    }

    // MARK: - Typing a vector or a matrix
    
    enum TypedConstantError: Error, LocalizedError {
        case empty
        case notANumber(String)
        case outOfRange(String, String)
        case ragged
        case notASimplex(Double)
        case wrongDimension(Int)
        
        var errorDescription: String? {
            switch self {
            case .empty: return "Type at least one number."
            case .notANumber(let text): return "\"\(text)\" is not a number."
            case .outOfRange(let text, let type): return "\(text) is not a value of type \(type)."
            case .ragged: return "Every row of a matrix must have the same number of values."
            case .notASimplex(let sum): return "The values of a Simplex must add up to 1; these add up to \(sum)."
            case .wrongDimension(let dimension): return dimension == 1 ? "Type one row of values." : "Values with \(dimension) dimensions cannot be typed."
            }
        }
    }
    
    /// The field in which the values of a vector or matrix are typed.
    private(set) var typedValueField: NSTextField?
    
    /// A menu of the number lists that have been read in, if there are any.
    private(set) var dataMenu: NSPopUpButton?
    
    private func prepareTypedValueField(for variable: PaletteVariable) {
        guard typedValueField == nil, variable.dimension <= 2 else { return }
        // the field is bound to a single number for a scalar; here it holds a list
        valueTextField.unbind(.value)
        valueTextField.formatter = nil
        valueTextField.placeholderString = variable.dimension == 1 ? "1, 1, 1, 1" : "1, 2; 3, 4"
        let explanation = variable.dimension == 1
            ? "Type the values of the vector, separated by commas. The vector is as long as the list of values."
            : "Type the rows of the matrix, separated by semicolons, with the values in a row separated by commas."
        valueTextField.toolTip = explanation
        for case let label as NSTextField in textFieldStack.arrangedSubviews where label !== valueTextField {
            label.stringValue = "Values"
            label.toolTip = explanation
        }
        typedValueField = valueTextField
        
        // values typed (or chosen) before
        valueTextField.stringValue = ""
        if let bundle = modelNode?.constantValue as? TypeBundle, bundle.value is [Any] {
            valueTextField.stringValue = ModelConstantController.editableText(of: bundle)
        }
        
        // number lists read in by a Read Numbers tool can be used as the values
        let lists = valueData.filter { $0.value is [Any] }
        if !lists.isEmpty {
            let menu = NSPopUpButton(frame: .zero, pullsDown: true)
            menu.addItem(withTitle: "From Data")
            for list in lists {
                menu.addItem(withTitle: list.valueString)
            }
            menu.target = self
            menu.action = #selector(dataListChosen(_:))
            menu.toolTip = "Use a list of numbers that was read in by a Read Numbers tool."
            textFieldStack.addArrangedSubview(menu)
            dataMenu = menu
        }
    }
    
    /// The values of a constant as they are typed: "1.0, 1.0" or "1.0, 2.0; 3.0, 4.0".
    class func editableText(of bundle: TypeBundle) -> String {
        return bundle.valueString.replacingOccurrences(of: "], [", with: "; ")
            .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
    }
    
    @objc private func dataListChosen(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem > 0, let title = sender.titleOfSelectedItem else { return }
        typedValueField?.stringValue = title.replacingOccurrences(of: "], [", with: "; ")
            .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
    }
    
    /// Read typed values as a constant of the given type: a vector such as
    /// "1, 1, 1, 1", or a matrix with its rows separated by semicolons or new lines.
    class func parseTypedConstant(_ text: String, type: String, dimension: Int) throws -> TypeBundle {
        guard dimension == 1 || dimension == 2 else { throw TypedConstantError.wrongDimension(dimension) }
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v(") { cleaned.removeFirst(1) }
        cleaned = cleaned.replacingOccurrences(of: "],", with: ";").replacingOccurrences(of: "] [", with: ";").replacingOccurrences(of: "\n", with: ";")
        for bracket in ["[", "]", "(", ")"] {
            cleaned = cleaned.replacingOccurrences(of: bracket, with: " ")
        }
        let isInteger = ["Natural", "Integer", "IntegerPos"].contains(type)
        var rows: [[NSNumber]] = []
        for rowText in cleaned.split(separator: ";") {
            var row: [NSNumber] = []
            for token in rowText.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" }) {
                let word = String(token)
                guard let value = Double(word), value.isFinite else { throw TypedConstantError.notANumber(word) }
                let fits: Bool
                switch type {
                case "RealPos": fits = value >= 0
                case "Probability", "Simplex": fits = value >= 0 && value <= 1
                case "Natural": fits = value >= 0 && value == value.rounded()
                case "IntegerPos": fits = value >= 1 && value == value.rounded()
                case "Integer": fits = value == value.rounded()
                default: fits = true
                }
                guard fits else { throw TypedConstantError.outOfRange(word, type) }
                if isInteger {
                    // (a whole number that is too large to be held, 1e30 say, is not a value of the type)
                    guard let whole = Int(exactly: value) else { throw TypedConstantError.outOfRange(word, type) }
                    row.append(NSNumber(value: whole))
                } else {
                    row.append(NSNumber(value: value))
                }
            }
            if !row.isEmpty { rows.append(row) }
        }
        guard !rows.isEmpty else { throw TypedConstantError.empty }
        if dimension == 1 && rows.count > 1 { throw TypedConstantError.wrongDimension(1) }
        guard Set(rows.map { $0.count }).count == 1 else { throw TypedConstantError.ragged }
        if type == "Simplex" {
            for row in rows {
                let sum = row.reduce(0.0) { $0 + $1.doubleValue }
                guard abs(sum - 1.0) < 1e-6 else { throw TypedConstantError.notASimplex(sum) }
            }
        }
        func literal(_ row: [NSNumber]) -> String {
            return "[" + row.map { isInteger ? String($0.intValue) : ModelRevGenerator.number($0.doubleValue) }.joined(separator: ", ") + "]"
        }
        if dimension == 1 {
            return TypeBundle(value: rows[0] as [Any], type: type, dimension: 1, valueString: literal(rows[0]))
        }
        return TypeBundle(value: rows as [Any], type: type, dimension: 2, valueString: "[" + rows.map(literal).joined(separator: ", ") + "]")
    }
    
    /// Take the typed values of a vector or matrix as the value of the
    /// constant. Returns false, after saying why, if they cannot be used.
    @discardableResult
    func commitTypedValues() -> Bool {
        guard let field = typedValueField, let modelNode = modelNode, let variable = modelNode.node as? PaletteVariable else { return true }
        do {
            modelNode.constantValue = try ModelConstantController.parseTypedConstant(field.stringValue, type: variable.type, dimension: variable.dimension)
            return true
        } catch {
            let alert = NSAlert()
            alert.messageText = "The values could not be used."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }
    
    override func applyPendingChanges() -> Bool {
        return commitTypedValues()
    }
    
    /// Values typed for a vector or matrix are not on the node until Save;
    /// neither is a number that is still being typed.
    override var hasPendingEdits: Bool {
        if super.hasPendingEdits { return true }
        guard let node = modelNode, isViewLoaded else { return false }
        if let field = typedValueField {
            let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
            let held = (node.constantValue as? TypeBundle).map { ModelConstantController.editableText(of: $0) } ?? ""
            return typed != held
        }
        return false
    }
    
    func displayValueSelector(hideTextField: Bool) {
        textFieldStack.isHidden = hideTextField
        popupStack.isHidden = !hideTextField
    }
}
