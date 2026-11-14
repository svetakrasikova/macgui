//
//  ModelNode.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/25/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

@objcMembers

class ModelNode: Connectable {
    
    var node: PalettItem
    
    var nodeType: PaletteVariable.VariableType?
    
    var loopEmbedLevel: Int = 0

    override var descriptiveName: String {
        var typeOfNode = ""
        if let nodeType = nodeType {
            switch nodeType {
            case .constant: typeOfNode = "Constant"
            case .function: typeOfNode = "Function"
            case . randomVariable: typeOfNode = "Random variable"
            }
        }
        if let name = parameterName {
            return "\(typeOfNode) \(name) of type \(node.type)"
        }
        return super.descriptiveName
    }
   
    dynamic var parameterName: String? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var defaultParameterName: String? {
        didSet {
            parameterName = defaultParameterName
        }
    }
    var distribution: Distribution? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
   
    var distributionParameters: [Any] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
   
    dynamic var constantValue: Any? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    dynamic var observedValue: Any? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    /// The value a random variable starts the chain with, if the model gives
    /// it one: a number, or one of the trees given to the model.
    var startingValue: TypeBundle? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// What is done to the tree the chain starts from before it is taken (it is given a root, made
    /// ultrametric, brought to the age of the root), as the script that was read does it: lines of
    /// Rev, with @tree@ for the tree that is read, @target@ for the variable and @file@ for a file
    /// the tree is written to and read from again. The last of them set the value. Empty if the
    /// tree is taken as it is.
    var startingTreeSteps: [String] = [] {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// For a variable on a plate whose element is not numbered by the index of the loop alone but by a
    /// formula of it (x[i+1]; x[i+(j*2)-2] in two loops, filling one vector): the formula, in Rev, with
    /// @index1@ for the index of the outermost plate, @index2@ for the next. Nil for x[i], x[i][j].
    var elementIndex: String? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// For a random variable drawn from a distribution that is moved or scaled by other variables
    /// (x ~ age - dnExponential(1)): how, as Rev text with @dist@ where the distribution stands, and
    /// the variables the text names.
    var distributionTransform: RevLiteral? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// For a tree that carries a character (a birth-death process whose rates depend on a state):
    /// the data the character is observed to be at the tips, besides the tree itself.
    var observedCharacters: DataExpression? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// For a variable observed to be data that is made from what was read
    /// (translated, expanded, combined): how it is made.
    var observedDataExpression: DataExpression? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// The moves the model itself proposes for the variable (those of the
    /// script it was read from), used in place of the usual ones for its type.
    var preferredMoves: [MoveSetting]? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// For a function that holds only under a condition: the condition, and
    /// what the variable is otherwise.
    /// For a variable a script fills element by element in loops: the lines of Rev that make it.
    var revBlock: RevBlock? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    var alternative: RevAlternative? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    dynamic var clamped: Bool {
        return observedValue != nil
    }
    
    enum CodingKeys: String {
        case node, nodeType, parameterName, distribution, distributionParameters, constantValue, observedValue, loopEmbedLevel
    }
    
    init(name: String, frameOnCanvas: NSRect, analysis: Analysis, node: PalettItem){
        self.node = node
        super.init(name: name, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
    }
    
    
    func resetToDefaults() {
        constantValue = 0.0
        distributionParameters = []
        distribution = nil
        if let defaultParameterName = self.defaultParameterName {
            parameterName = defaultParameterName
        }
    }
    
    required init?(coder aDecoder: NSCoder) {
        self.node = aDecoder.decodeObject(forKey: CodingKeys.node.rawValue) as? PalettItem ?? PaletteVariable()
        self.nodeType = PaletteVariable.VariableType(rawValue: aDecoder.decodeObject(forKey: CodingKeys.nodeType.rawValue) as! String)
        self.parameterName = aDecoder.decodeObject(forKey: CodingKeys.parameterName.rawValue) as? String
        self.distribution = aDecoder.decodeObject(forKey: CodingKeys.distribution.rawValue) as? Distribution
        self.distributionParameters = aDecoder.decodeObject(forKey: CodingKeys.distributionParameters.rawValue) as? [Any] ?? []
        self.constantValue = aDecoder.decodeObject(forKey: CodingKeys.constantValue.rawValue)
        self.observedValue = aDecoder.decodeObject(forKey: CodingKeys.observedValue.rawValue)
        self.loopEmbedLevel = aDecoder.decodeInteger(forKey: CodingKeys.loopEmbedLevel.rawValue)
        self.startingValue = aDecoder.decodeObject(forKey: "startingValue") as? TypeBundle
        self.startingTreeSteps = aDecoder.decodeObject(forKey: "startingTreeSteps") as? [String] ?? []
        self.preferredMoves = aDecoder.decodeObject(forKey: "preferredMoves") as? [MoveSetting]
        self.observedDataExpression = aDecoder.decodeObject(forKey: "observedDataExpression") as? DataExpression
        self.alternative = aDecoder.decodeObject(forKey: "alternative") as? RevAlternative
        self.revBlock = aDecoder.decodeObject(forKey: "revBlock") as? RevBlock
        self.observedCharacters = aDecoder.decodeObject(forKey: "observedCharacters") as? DataExpression
        self.elementIndex = aDecoder.decodeObject(forKey: "elementIndex") as? String
        self.distributionTransform = aDecoder.decodeObject(forKey: "distributionTransform") as? RevLiteral
        super.init(coder: aDecoder)
    }
    
    override func encode(with coder: NSCoder) {
        coder.encode(node, forKey: CodingKeys.node.rawValue)
        coder.encode(nodeType?.rawValue, forKey: CodingKeys.nodeType.rawValue)
        coder.encode(parameterName, forKey: CodingKeys.parameterName.rawValue)
        coder.encode(distribution, forKey: CodingKeys.distribution.rawValue)
        coder.encode(distributionParameters, forKey: CodingKeys.distributionParameters.rawValue)
        coder.encode(constantValue, forKey: CodingKeys.constantValue.rawValue)
        coder.encode(observedValue, forKey: CodingKeys.observedValue.rawValue)
        coder.encode(loopEmbedLevel, forKey: CodingKeys.loopEmbedLevel.rawValue)
        coder.encode(startingValue, forKey: "startingValue")
        if !startingTreeSteps.isEmpty { coder.encode(startingTreeSteps, forKey: "startingTreeSteps") }
        coder.encode(preferredMoves, forKey: "preferredMoves")
        coder.encode(observedDataExpression, forKey: "observedDataExpression")
        coder.encode(observedCharacters, forKey: "observedCharacters")
        coder.encode(elementIndex, forKey: "elementIndex")
        coder.encode(distributionTransform, forKey: "distributionTransform")
        coder.encode(alternative, forKey: "alternative")
        if let block = revBlock { coder.encode(block, forKey: "revBlock") }
        super.encode(with: coder)
    }
    
    
    override func setNilValueForKey(_ key: String) {
        switch key {
        case CodingKeys.constantValue.rawValue:
            self.constantValue = 0.0
        default: super.setNilValueForKey(key)
        }
       
    }
    
    func changeObservedValueTo(_ value: TypeBundle?) {
        if let data = value {
            observedValue = data
        } else {
            observedValue = nil
            observedDataExpression = nil    // no longer observed: nothing is made of the data for it
        }
    }
    
    func updateLoopEmbedLevel(loopIndexPath: String?) {
        guard let variable = node as? PaletteVariable else { return }
        let currentDimension = variable.dimension
        if let index = loopIndexPath {
            loopEmbedLevel = currentDimension + index.count
        } else {
            loopEmbedLevel = 0
        }
    }
    
    func removeNodeFromParameters(_ node: ModelNode) {
        guard !distributionParameters.isEmpty else { return }
        guard distributionParameters.contains(where: { ($0 as? ModelNode) === node }) else { return }
        distributionParameters = distributionParameters.map { ($0 as? ModelNode) === node ? 0 : $0 }
    }
    
    
}
