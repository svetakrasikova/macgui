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
        switch variable.dimension {
        case 0:
            displayValueSelector(hideTextField: false)
            let onlyNumbersFormatter = NumberFormatter()
            onlyNumbersFormatter.minimumFractionDigits = 2
            valueTextField.formatter = onlyNumbersFormatter
        default:
            displayValueSelector(hideTextField: true)
            addTypedValueField(for: variable)
        }
        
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
    
    /// The field for typing the values, shown for vectors and matrices.
    private(set) var typedValueField: NSTextField?
    
    private func addTypedValueField(for variable: PaletteVariable) {
        guard typedValueField == nil, variable.dimension <= 2, let stack = popupStack.superview as? NSStackView else { return }
        let label = NSTextField(labelWithString: "or type")
        label.alignment = .right
        label.font = valueTextField.font
        let field = NSTextField(string: "")
        field.placeholderString = variable.dimension == 1 ? "1, 1, 1, 1" : "1, 2; 3, 4"
        field.toolTip = variable.dimension == 1
            ? "The values of the vector, separated by commas or spaces."
            : "The rows of the matrix, separated by semicolons; the values in a row by commas or spaces."
        let row = NSStackView(views: [label, field])
        row.orientation = .horizontal
        row.spacing = popupStack.spacing
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        let index = (stack.arrangedSubviews.firstIndex(of: popupStack) ?? stack.arrangedSubviews.count - 1) + 1
        stack.insertArrangedSubview(row, at: index)
        typedValueField = field
        // show values that were typed before
        if let bundle = modelNode?.constantValue as? TypeBundle, bundle.value is [Any], bundle.valueString.hasPrefix("[") {
            field.stringValue = bundle.valueString.replacingOccurrences(of: "], [", with: "; ")
                .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        }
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
                row.append(isInteger ? NSNumber(value: Int(value)) : NSNumber(value: value))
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
    
    @IBAction override func saveClicked(_ sender: NSButton) {
        if let field = typedValueField, !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty,
           let modelNode = modelNode, let variable = modelNode.node as? PaletteVariable {
            do {
                modelNode.constantValue = try ModelConstantController.parseTypedConstant(field.stringValue, type: variable.type, dimension: variable.dimension)
            } catch {
                let alert = NSAlert()
                alert.messageText = "The values could not be used."
                alert.informativeText = error.localizedDescription
                alert.runModal()
                return
            }
        }
        super.saveClicked(sender)
    }
    
    func displayValueSelector(hideTextField: Bool) {
            textFieldStack.isHidden = hideTextField
            popupStack.isHidden = !hideTextField
    }
    
   
}
