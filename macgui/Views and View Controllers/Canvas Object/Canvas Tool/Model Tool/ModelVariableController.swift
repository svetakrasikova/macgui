//
//  ModelVariableController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/4/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ModelVariableController: ModelPaletteItemController {
    
    private var observers = [NSKeyValueObservation]()
    
    @IBOutlet weak var distributionPopup: NSPopUpButton!
    @IBOutlet weak var distributionLabel: NSTextField!
    @IBOutlet weak var distributionStackView: NSStackView!
    
    @IBOutlet weak var boxContainer: NSBox!
    @IBOutlet weak var distributionParametersStackView: NSStackView!
    
    @IBOutlet weak var distributionParametersTopConstraint: NSLayoutConstraint!
    @IBOutlet weak var param1StackView: NSStackView!
    @IBOutlet weak var param2StackView: NSStackView!
    @IBOutlet weak var param3StackView: NSStackView!
    @IBOutlet weak var param4StackView: NSStackView!
    @IBOutlet weak var param5StackView: NSStackView!
    
    var dataTypes: [String] {
        return DataType.allCases.map {$0.rawValue}
    }
    
    var boxHeightConstraint = NSLayoutConstraint()
    
    /// Rows added in code when a distribution has more parameters than the
    /// five rows laid out in the storyboard.
    private var extraParameterStackViews: [NSStackView] = []
    
    var parametersStack: [NSStackView] {
        return [param1StackView, param2StackView, param3StackView, param4StackView, param5StackView] + extraParameterStackViews
    }
    
    /// Make sure there is a row (label and popup) for each of `count` parameters.
    func ensureParameterRows(_ count: Int) {
        guard let templatePopup = param1StackView.subviews.compactMap({ $0 as? NSPopUpButton }).first else { return }
        let templateLabel = param1StackView.subviews.compactMap({ $0 as? NSTextField }).first
        while parametersStack.count < count {
            let label = NSTextField(labelWithString: "")
            label.font = templateLabel?.font
            label.alignment = .right
            label.lineBreakMode = .byClipping
            label.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.font = templatePopup.font
            popup.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            let row = NSStackView(views: [label, popup])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = param1StackView.spacing
            row.isHidden = true
            distributionParametersStackView.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                popup.widthAnchor.constraint(equalTo: templatePopup.widthAnchor),
                popup.trailingAnchor.constraint(equalTo: templatePopup.trailingAnchor)
            ])
            extraParameterStackViews.append(row)
        }
    }
    
    
    /// For a function that holds only under a condition: the condition and
    /// what the variable is otherwise, as the script the model was read from wrote them.
    private var alternativeLabel: NSTextField?

    func showAlternative() {
        alternativeLabel?.removeFromSuperview()
        alternativeLabel = nil
        guard let node = modelNode else { return }
        let label: NSTextField
        if let alternative = node.alternative {
            let index = (delegate as? ModelCanvasViewController)?.model?.plates.first(where: { $0.contains(node: node) })?.index ?? "i"
            label = NSTextField(wrappingLabelWithString: "This function holds \(alternative.summary(index: index)).")
            label.toolTip = "The condition was read from a Rev script and is kept as it was written."
        } else if let characters = node.observedCharacters {
            // a tree that carries a character: what the character is observed to be at the tips
            label = NSTextField(wrappingLabelWithString: "The character it carries is observed to be \(characters.summary).")
            label.toolTip = "This was read from a Rev script (clampCharData) and is kept as it was written."
        } else {
            return
        }
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = NSColor.labelColor
        label.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: NSLayoutConstraint.Orientation.horizontal)
        distributionParametersStackView.addArrangedSubview(label)
        alternativeLabel = label
    }

    var parametersStackShouldBeHidden: Bool = true {
        didSet {
            distributionParametersTopConstraint.constant = parametersStackShouldBeHidden ? 0 : 15.0
            self.distributionParametersStackView.isHidden = parametersStackShouldBeHidden
        }
    }
    
  
    
    var distributions: [Distribution] {
        return []
    }
    
    @objc dynamic var distributionNames: [String] {
        return distributions.map { $0.name }
    }
    
    var parameters: [Parameter] = []
    
    //    MARK: -- View Controller Life Cycle
    
    
    // MARK: - The value a variable starts with

    /// The row for the value the chain starts the variable from (x.setValue(0.3) in the script).
    private var startingValueRow: NSStackView?
    private var startingValueField: NSTextField?

    /// The types of variables whose starting value is a number that can be typed.
    static let numberTypes: Set<String> = ["Real", "RealPos", "Probability", "Natural", "Integer"]

    enum StartingValueText: Equatable {
        case none                       // nothing typed: RevBayes draws the value
        case number(Double, String)     // the number, and how it is written
        case faulty(String)             // what is wrong with what was typed
    }

    /// What a text typed as the starting value of a variable of a type says.
    static func startingValue(typed text: String, type: String) -> StartingValueText {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .none }
        guard let number = Double(trimmed), number.isFinite else { return .faulty("\u{201C}\(trimmed)\u{201D} is not a number.") }
        switch type {
        case "RealPos" where number <= 0: return .faulty("The value has to be greater than 0.")
        case "Probability" where number < 0 || number > 1: return .faulty("The value has to be from 0 to 1.")
        case "Natural" where number < 0 || number != number.rounded(): return .faulty("The value has to be a whole number, 0 or greater.")
        case "Integer" where number != number.rounded(): return .faulty("The value has to be a whole number.")
        default: break
        }
        let whole = type == "Natural" || type == "Integer"
        return .number(number, whole ? String(Int(number)) : ModelRevGenerator.number(number))
    }

    /// Whether the variable, with the distribution chosen, starts from a number that can be typed:
    /// one number, drawn from a distribution, that does not already start from something else (a tree, Rev text).
    private var hasStartingNumber: Bool {
        guard let modelNode = self.modelNode, ModelVariableController.numberTypes.contains(modelNode.node.type),
              ((modelNode.node as? PaletteVariable)?.dimension ?? 0) == 0 else { return false }
        let chosen = distributions.first(where: { $0.name == distributionPopup.selectedItem?.title }) ?? modelNode.distribution
        guard let distribution = chosen, distribution.revName.hasPrefix("dn") else { return false }
        if let start = modelNode.startingValue, !(start.value is NSNumber) { return false }
        return true
    }

    /// The starting value the node has, as it is written in the field.
    private var startingValueText: String {
        guard let start = modelNode?.startingValue, start.value is NSNumber else { return "" }
        return start.valueString
    }

    /// Show the row for the starting value below the parameters, or hide it.
    private func showStartingValue() {
        guard hasStartingNumber, let templatePopup = param1StackView.subviews.compactMap({ $0 as? NSPopUpButton }).first else {
            startingValueRow?.isHidden = true
            return
        }
        if startingValueRow == nil {
            let label = NSTextField(labelWithString: "starts at")
            label.font = param1StackView.subviews.compactMap({ $0 as? NSTextField }).first?.font
            label.alignment = .right
            label.textColor = .secondaryLabelColor
            label.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
            let field = NSTextField(string: "")
            field.font = templatePopup.font
            field.placeholderString = "drawn by RevBayes"
            field.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            let row = NSStackView(views: [label, field])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = param1StackView.spacing
            row.toolTip = "The value the chain starts this variable from. Leave it empty to let RevBayes draw the value."
            startingValueRow = row
            startingValueField = field
            distributionParametersStackView.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                field.widthAnchor.constraint(equalTo: templatePopup.widthAnchor),
                field.trailingAnchor.constraint(equalTo: templatePopup.trailingAnchor)
            ])
        } else if let row = startingValueRow, distributionParametersStackView.arrangedSubviews.last !== row {
            // (below the rows of the parameters, also those that were added since)
            distributionParametersStackView.removeArrangedSubview(row)
            distributionParametersStackView.addArrangedSubview(row)
        }
        startingValueField?.stringValue = startingValueText
        startingValueRow?.isHidden = false
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setUpTitle()
        setUpDistribution()
    }
    
    override func viewWillAppear() {
        // show what the node has first, so that the editor opens without changes
        resetDistribution()
        super.viewWillAppear()
    }
    
    func setUpDistribution() {
        guard let modelNode = self.modelNode, let distributionName =  modelNode.distribution?.name, let descriptiveString = modelNode.distribution?.descriptiveString  else { return }
        distributionLabel.toolTip = descriptiveString
        let itemToSelect = self.distributionPopup.item(withTitle: distributionName)
        self.distributionPopup.select(itemToSelect)
        setDistributionParameters(distributionName: distributionName)
        parametersStackShouldBeHidden = false
    }
    
    func setDistributionParameters(distributionName: String) {
        
        for distribution in self.distributions {
            if distribution.name == distributionName {
                self.parameters = distribution.parameters
                break
            }
        }
        
        ensureParameterRows(parameters.count)
        showAlternative()
        showStartingValue()
        for (index, parameter) in parameters.enumerated() {
            guard index < parametersStack.count else { return }
            let parameterStackView = parametersStack[index]
            setParameterStackView(parameterStackView, parameter: parameter, index: index)
            parameterStackView.isHidden = false
        }
        
        if parameters.count < parametersStack.count {
            for index in parameters.count ... parametersStack.count-1 {
                let parameterStackView = parametersStack[index]
                parameterStackView.isHidden = true
            }
        }
    }
    
    func setParameterStackView(_ stackView: NSStackView, parameter: Parameter, index: Int) {
        let typeDescription = parameter.acceptedTypes.isEmpty
            ? parameter.type + String(repeating: "[]", count: parameter.dimension)
            : parameter.acceptedTypes.joined(separator: " or ")
        stackView.toolTip = parameter.descriptiveString + "\n\(typeDescription)" + (parameter.isOptional ? " (optional)" : "")
        for subview in stackView.subviews {
            if let label = subview as? NSTextField {
                label.stringValue = parameter.name
                // parameters with a default value in RevBayes may be left unset
                label.textColor = parameter.isOptional ? .secondaryLabelColor : .labelColor
            } else if let popup = subview as? NSPopUpButton {
                if let delegate = self.delegate as? ModelCanvasViewController, let model = delegate.model {
                    var selectionItemNames: [String] = []
                    switch parameter.type {
                    case "Taxon":
                        if parameter.dimension == 1 {
                            selectionItemNames = model.taxaDict.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                            // (alignments of different taxa: the taxa of all of them together)
                            if model.dataMatrices.count > 1 { selectionItemNames.insert(ModelRevGenerator.allAlignmentsTitle, at: 0) }
                        }
                    case "DataType":
                        selectionItemNames = dataTypes
                    default:
                        guard let modelNode = modelNode else { return }
                        let modelNodes = model.incomingNodesWithMatchingTypeAndDimension(targetNode: modelNode, parameter: parameter)
                        selectionItemNames = modelNodes.map { ($0.parameterName ?? "Unknown") }
                    }
                    
                    
                    popup.removeAllItems()
                    popup.addItem(withTitle: "<no selection>")
                    popup.addItems(withTitles: selectionItemNames)
                    
                    if let modelNode = self.modelNode {
                        guard index < modelNode.distributionParameters.count else { return }
                        var itemToSelect: NSMenuItem?
                        if let selectedNode = modelNode.distributionParameters[index] as? ModelNode, let selectedNodeName = selectedNode.parameterName {
                            itemToSelect = popup.item(withTitle: selectedNodeName)
                        } else {
                            if let matrixTaxaPair = modelNode.distributionParameters[index] as? MatrixTaxaPair {
                                itemToSelect = popup.item(withTitle: matrixTaxaPair.matrixName)
                            } else if let dataType = modelNode.distributionParameters[index] as? String, dataTypes.contains(dataType) {
                                itemToSelect = popup.item(withTitle: dataType)
                            } else if let literal = modelNode.distributionParameters[index] as? RevLiteral, parameter.type == "Taxon",
                                      case let named = ModelRevGenerator.taxaNamed(in: literal.text), !named.isEmpty,
                                      Set(named) == Set(ModelRevGenerator.taxaOfAll(model.dataMatrices)) {
                                // (taxa written out one by one that are those of all the alignments)
                                itemToSelect = popup.item(withTitle: ModelRevGenerator.allAlignmentsTitle) ?? popup.item(withTitle: "<no selection>")
                            } else {
                                itemToSelect = popup.item(withTitle: "<no selection>")
                            }
                           
                        }
                        popup.select(itemToSelect)
                    } else {
                        let itemToSelect = popup.item(withTitle: "<no selection>")
                        popup.select(itemToSelect)
                    }
                }
            }
        }
    }
    
    
    
    func resetDistribution() {
        
        if let modelNode = self.modelNode, let distributionName =  modelNode.distribution?.name {
            removeHeightConstraintFromBox()
            
            let itemToSelect = self.distributionPopup.item(withTitle: distributionName)
            self.distributionPopup.select(itemToSelect)
            parametersStackShouldBeHidden = false
            
            for distribution in self.distributions {
                if distribution.name == distributionName {
                    distributionLabel.toolTip = distribution.descriptiveString
                    break
                }
            }
            
            
            setDistributionParameters(distributionName: distributionName)
            addHeightConstraintToBox(height:  boxContainer.fittingSize.height)
        } else {
            resetParametersStack()
        }
    }
    
    
    //   MARK: -- IB Actions
    
    @IBAction func selectDistribution(_ sender: NSPopUpButton) {
        
        if let distributionName = sender.selectedItem?.title, distributionNames.contains(distributionName) {
            removeHeightConstraintFromBox()
            parametersStackShouldBeHidden = false
            for distribution in self.distributions {
                if distribution.name == distributionName {
                    distributionLabel.toolTip = distribution.descriptiveString
                }
            }
            setDistributionParameters(distributionName: distributionName)
            addHeightConstraintToBox(height:  boxContainer.fittingSize.height)
            
        } else {
//            resetParametersStack()
            
        }
    }
    func addHeightConstraintToBox(height: CGFloat) {
        removeHeightConstraintFromBox()
        boxHeightConstraint    = NSLayoutConstraint(item: boxContainer as Any,
                                                    attribute: NSLayoutConstraint.Attribute.height,
                                                    relatedBy: NSLayoutConstraint.Relation.equal,
                                                    toItem: nil,
                                                    attribute: NSLayoutConstraint.Attribute.notAnAttribute,
                                                    multiplier: 1,
                                                    constant: height)
        boxContainer.addConstraint(boxHeightConstraint)
    }
    
    func removeHeightConstraintFromBox() {
        boxContainer.removeConstraint(boxHeightConstraint)
    }
    
    func resetParametersStack() {
        for subview in distributionParametersStackView.subviews {
            if subview.isHidden == false {
                subview.isHidden = true
            }
        }
        parametersStackShouldBeHidden = true
        addHeightConstraintToBox(height: boxContainer.fittingSize.height)
        
    }
    
    /// The name a parameter's value has in its menu.
    private func menuTitle(of value: Any?) -> String {
        switch value {
        case let node as ModelNode: return node.parameterName ?? "Unknown"
        case let pair as MatrixTaxaPair: return pair.matrixName
        case let text as String: return text
        case let literal as RevLiteral:
            // (Rev text has no entry in a menu, but for taxa written out that are those of all the alignments)
            let named = ModelRevGenerator.taxaNamed(in: literal.text)
            if !named.isEmpty, let model = (delegate as? ModelCanvasViewController)?.model, model.dataMatrices.count > 1,
               Set(named) == Set(ModelRevGenerator.taxaOfAll(model.dataMatrices)) { return ModelRevGenerator.allAlignmentsTitle }
            return "<no selection>"
        default: return "<no selection>"
        }
    }
    
    /// The distribution chosen in the menu, or a parameter chosen in one of
    /// the parameter menus, is not on the node until Save.
    override var hasPendingEdits: Bool {
        if super.hasPendingEdits { return true }
        guard let modelNode = self.modelNode, isViewLoaded else { return false }
        guard let chosen = distributionPopup.selectedItem?.title, distributionNames.contains(chosen) else { return false }
        if chosen != modelNode.distribution?.name { return true }
        if let row = startingValueRow, !row.isHidden, let field = startingValueField,
           field.stringValue.trimmingCharacters(in: .whitespaces) != startingValueText { return true }
        for (index, _) in parameters.enumerated() where index < parametersStack.count {
            // only a menu that has been filled with the variables to choose from says anything
            guard let popup = parametersStack[index].subviews.compactMap({ $0 as? NSPopUpButton }).first,
                  popup.numberOfItems > 1, popup.itemTitles.first == "<no selection>" else { continue }
            let current = index < modelNode.distributionParameters.count ? menuTitle(of: modelNode.distributionParameters[index]) : "<no selection>"
            if popup.selectedItem?.title != current { return true }
        }
        return false
    }
    
    override func applyPendingChanges() -> Bool {

        // the value the variable starts with, if it was typed
        if let modelNode = self.modelNode, let row = startingValueRow, !row.isHidden, let field = startingValueField {
            switch ModelVariableController.startingValue(typed: field.stringValue, type: modelNode.node.type) {
            case .faulty(let reason):
                NSAlert.runInfoAlert(message: "The starting value cannot be used.", infoText: reason)
                return false
            case .none:
                if modelNode.startingValue?.value is NSNumber { modelNode.startingValue = nil }
            case .number(let number, let text):
                if text != startingValueText {
                    let whole = modelNode.node.type == "Natural" || modelNode.node.type == "Integer"
                    modelNode.startingValue = TypeBundle(value: whole ? NSNumber(value: Int(number)) : NSNumber(value: number),
                                                         type: modelNode.node.type, dimension: 0, valueString: text)
                }
            }
        }

        if let delegate = self.delegate as? ModelCanvasViewController, let modelNode = self.modelNode, let selectedDistribution = (modelNode.distribution?.name == distributionPopup.selectedItem?.title ? modelNode.distribution : nil)
            ?? distributions.first(where: { $0.name == distributionPopup.selectedItem?.title}) {
            // the choices made before, if the same distribution is kept
            let previousParameters: [Any] = modelNode.distribution?.name == selectedDistribution.name ? modelNode.distributionParameters : []
            modelNode.distribution = selectedDistribution
            modelNode.distributionParameters.removeAll()
            let numberOfParam = selectedDistribution.parameters.count
            modelNode.distributionParameters = Array(repeating: 0, count: numberOfParam)
            for (index, _) in parameters.enumerated() {
                guard index < parametersStack.count else { return true }
                let parameterStackView = parametersStack[index]
                for subview in parameterStackView.subviews {
                    if let parameterPopup = subview as? NSPopUpButton {
                        // A menu with nothing to choose from says nothing about
                        // the parameter, so what was chosen before is kept. (The
                        // menu lists the variables connected to this one; if a
                        // connection is not there, the choice must not be wiped.)
                        if parameterPopup.numberOfItems <= 1, index < previousParameters.count,
                           previousParameters[index] is ModelNode || previousParameters[index] is MatrixTaxaPair || previousParameters[index] is String || previousParameters[index] is RevLiteral {
                            modelNode.distributionParameters[index] = previousParameters[index]
                            break
                        }
                        // Rev text that the model was read with has no entry in the menu: it is kept unless something is chosen.
                        if parameterPopup.selectedItem?.title == "<no selection>", index < previousParameters.count, previousParameters[index] is RevLiteral {
                            modelNode.distributionParameters[index] = previousParameters[index]
                            break
                        }
                        if let parameterNode = delegate.model?.nodes.first(where: {$0.parameterName == parameterPopup.selectedItem?.title}) {
                            modelNode.distributionParameters[index] = parameterNode
                        } else {
                            if parameterPopup.selectedItem?.title == ModelRevGenerator.allAlignmentsTitle, index < parameters.count,
                               ModelRevGenerator.isTaxa(parameters[index]), let model = delegate.model, model.taxaDict[ModelRevGenerator.allAlignmentsTitle] == nil {
                                modelNode.distributionParameters[index] = RevLiteral(text: ModelRevGenerator.taxaText(ModelRevGenerator.taxaOfAll(model.dataMatrices)))
                            } else if let matrixName = parameterPopup.selectedItem?.title, let taxa = delegate.model?.taxaDict[matrixName] {
                                let matrixTaxaPair = MatrixTaxaPair(matrixName: matrixName, taxaList: taxa)
                                modelNode.distributionParameters[index] = matrixTaxaPair
                            } else if let dataType = parameterPopup.selectedItem?.title, dataTypes.contains(dataType) {
                                modelNode.distributionParameters[index] = dataType
                            }
                            
                        }
                        break
                    }
                }
            }
            
        }
        return true
    }
    
}

// MARK: -- ModelVariableControllerDelegate

protocol ModelVariableControllerDelegate: AnyObject {
    func getDistributionsForParameter(_ modelNode: ModelNode) -> [Distribution]
    func getFunctionsForParameter(_ modelNode: ModelNode) -> [Distribution]
}

class MatrixTaxaPair: NSObject, NSCoding {
    
    enum CodingKey: String {
        case matrixName, taxaList
    }
    var matrixName: String
    var taxaList: [String]
    
    init(matrixName: String, taxaList: [String]) {
        self.matrixName = matrixName
        self.taxaList = taxaList
    }
    
    func encode(with coder: NSCoder) {
        coder.encode(matrixName, forKey: CodingKey.matrixName.rawValue)
        coder.encode(taxaList, forKey: CodingKey.taxaList.rawValue)
    }
    
    required init?(coder: NSCoder) {
        matrixName = coder.decodeObject(forKey: CodingKey.matrixName.rawValue) as? String ?? "unnamed"
        taxaList = coder.decodeObject(forKey: CodingKey.taxaList.rawValue) as? [String] ?? []
    }
    
    
}
