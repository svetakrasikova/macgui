//
//  Model.swift
//  macgui
//
//  Created by Svetlana Krasikova on 9/11/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

@objcMembers

class Model: DataTool {
    
    enum Key: String {
        case palettItems, nodes, edges, distributions, functions, plates, errors
    }

    
    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    dynamic var palettItems: [PalettItem] = []
    dynamic var distributions: [Distribution] = []
    dynamic var functions: [Distribution] = []
    
    var errors: [Error]? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    dynamic var nodes: [ModelNode] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    dynamic var edges: [Connection] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    /// The seed of the random number generator the script the model was read from asked for
    /// (seed(3)), so that an analysis of the model repeats exactly. Nil if it asked for none.
    var seed: Int? {
        didSet { if seed != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// Whether the alignments of the model are of different taxa, each to be given the taxa of the
    /// others as unknown, so that the model is of all the taxa together.
    /// The number (from 1) of the tree given to the model whose taxa every alignment is brought
    /// to: taxa the tree does not have are left out of an alignment, and taxa the alignment lacks
    /// are added as unknown. Zero if the alignments are used as they are.
    /// How many trees each tool that gives trees to the model held when its variables were last
    /// given trees by their numbers (see `rebaseTreeReferences`).
    var treeLayout: [Int] = []

    /// The script the model was last read from, with what the model said then (nil if it could
    /// not be written out, for want of trees) and the trees it was given then: see `readAgainIfTreesChanged`.
    var sourceScript: String?
    var signatureWhenRead: String?
    var treesSignatureWhenRead: String?

    var matchesTaxaToTree = 0 {
        didSet { if matchesTaxaToTree != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    var unitesTaxa = false {
        didSet { if unitesTaxa != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// What the script the model was read from says of the analysis (the length of the chain, what is
    /// recorded, joint moves), for an MCMC Tool connected to the Model Tool to take up. Nil if it says nothing.
    var scriptAnalysis: RevAnalysisSettings? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    dynamic var plates: [Plate] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    
    override dynamic var alignedDataMatrices: [DataMatrix] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            dataDidChange()
        }
    }
   
    override dynamic var unalignedDataMatrices: [DataMatrix] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            dataDidChange()
        }
    }
    
    /// Plates whose size comes from the data follow the data. A plate over
    /// the branches of a tree stays one when the data is taken away, and
    /// takes its size from the alignment that is connected next.
    private func dataDidChange() {
        let branches = Plate.IteratorRange.numberBranches.rawValue
        if unalignedDataMatrices.count == 0 && alignedDataMatrices.count == 0 {
            for plate in plates {
                if plate.rangeType == branches {
                    plate.assignedMatrix = nil
                } else {
                    plate.rangeType = Plate.IteratorRange.number.rawValue
                }
            }
        } else if dataMatrices.count == 1 {
            for plate in plates where plate.rangeType == branches {
                if plate.assignedMatrix == nil || !dataMatrices.contains(where: { $0.matrixName == plate.assignedMatrix?.matrixName }) {
                    plate.assignedMatrix = dataMatrices[0]
                }
                plate.setNumBranchesUpperRange()
            }
        }
    }
    
   
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        
        super.init(name: ToolType.model.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
        let green = Connector(type: .alignedData)
        let purple = Connector(type: .purple)
        let olive = Connector(type: .readnumbers)
        self.inlets = [green, olive, Connector(type: .treedata), Connector(type: .taxa)]
        self.outlets = [purple]
        
        loadCatalog()
    }
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        nodes = aDecoder.decodeObject(forKey: Key.nodes.rawValue) as? [ModelNode] ?? []
        edges = aDecoder.decodeObject(forKey: Key.edges.rawValue) as? [Connection] ?? []
        plates = aDecoder.decodeObject(forKey: Key.plates.rawValue) as? [Plate] ?? []
        seed = (aDecoder.decodeObject(forKey: "seed") as? NSNumber)?.intValue
        unitesTaxa = aDecoder.decodeBool(forKey: "unitesTaxa")
        matchesTaxaToTree = aDecoder.decodeInteger(forKey: "matchesTaxaToTree")
        treeLayout = (aDecoder.decodeObject(forKey: "treeLayout") as? [NSNumber] ?? []).map { $0.intValue }
        sourceScript = aDecoder.decodeObject(forKey: "sourceScript") as? String
        signatureWhenRead = aDecoder.decodeObject(forKey: "signatureWhenRead") as? String
        treesSignatureWhenRead = aDecoder.decodeObject(forKey: "treesSignatureWhenRead") as? String
        scriptAnalysis = aDecoder.decodeObject(forKey: "scriptAnalysis") as? RevAnalysisSettings
        errors = aDecoder.decodeObject(forKey: Key.errors.rawValue) as? [Error] ?? []
        // models saved before trees could be given to a model have no inlet for them
        if !inlets.contains(where: { $0.type == .treedata }) {
            inlets.append(Connector(type: .treedata))
        }
        if !inlets.contains(where: { $0.type == .taxa }) {
            inlets.append(Connector(type: .taxa))
        }
        loadCatalog()
        
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(nodes, forKey: Key.nodes.rawValue)
        coder.encode(edges, forKey: Key.edges.rawValue)
        coder.encode(plates, forKey: Key.plates.rawValue)
        coder.encode(seed.map { NSNumber(value: $0) }, forKey: "seed")
        coder.encode(unitesTaxa, forKey: "unitesTaxa")
        coder.encode(matchesTaxaToTree, forKey: "matchesTaxaToTree")
        coder.encode(treeLayout.map { NSNumber(value: $0) }, forKey: "treeLayout")
        coder.encode(sourceScript, forKey: "sourceScript")
        coder.encode(signatureWhenRead, forKey: "signatureWhenRead")
        coder.encode(treesSignatureWhenRead, forKey: "treesSignatureWhenRead")
        coder.encode(scriptAnalysis, forKey: "scriptAnalysis")
        coder.encode(errors, forKey: Key.errors.rawValue)
    }
    
    /// A variable that is a parameter of another is connected to it by an
    /// edge. Should an edge be missing while the parameter is still set, it is
    /// put back, so that the arrow is drawn and the choice is not lost when
    /// the variable is next edited.
    func restoreMissingEdges() {
        for node in nodes {
            for case let parent as ModelNode in node.distributionParameters where nodes.contains(parent) {
                if !edges.contains(where: { $0.from === parent && $0.to === node }),
                   let edge = Connection(to: node, from: parent, type: .modelParameter) {
                    edges.append(edge)
                }
            }
        }
    }
    
    /// The palette, distributions and functions are not document data: they
    /// describe what the RevBayes core offers, so they are read from the core.
    func loadCatalog() {
        let catalog = RevBayesCatalog.shared
        palettItems = catalog.variables
        distributions = catalog.distributions
        functions = catalog.functions
    }
    
    func isValid() -> Bool? {
        var undiscovered: [ModelNode] = self.nodes
        self.errors = nil
        var segments: Int = 0
        guard !undiscovered.isEmpty else {
            return nil
        }
        for node in self.nodes {
            if undiscovered.contains(node),  let (discovered, errors) = traverse(node: node, undiscovered: undiscovered) {
                undiscovered = undiscovered.filter {node in !discovered.contains(node) }
                if !isConnected(discovered: discovered)
                {
                    segments += 1
                }
                self.errors?.append(contentsOf: errors)
            }
        }
        return segments == 0 && self.errors == nil
        
    }
    
    func isConnected(discovered: [ModelNode]) -> Bool {
        let undiscovered = self.nodes.filter {node in !discovered.contains(node)}
        return undiscovered.isEmpty
    }
    

    func traverse(node: ModelNode, undiscovered: [ModelNode]) -> ([ModelNode], [Error])? {
        
        guard !self.nodes.isEmpty else { return nil }
      
        let updatedUndiscovered: [ModelNode] = undiscovered.filter {n in n !== node}
        var discovered: [ModelNode] = [node]
        let nodeChecker = ModelNodeChecker(node: node)
        try! nodeChecker.runCheck()
        var errors = nodeChecker.errors
     
        for edge in self.edges {
            var startNode: ModelNode?
            if edge.from === node, let to = edge.to as? ModelNode, updatedUndiscovered.contains(to) {
                startNode = to
            } else if edge.to === node, let from = edge.from as? ModelNode, updatedUndiscovered.contains(from){
                startNode = from
            }
            if let node = startNode, let result = traverse(node: node, undiscovered: updatedUndiscovered) {
                discovered.append(contentsOf: result.0)
                errors.append(contentsOf: result.1)
            }
        }
        return (discovered, errors)
    }
    
    
    
    private func sharePlate(n1: ModelNode, n2: ModelNode) -> Bool {
        for plate in plates {
            if plate.embeddedNodes.contains(n1) && plate.embeddedNodes.contains(n2) {
                return true
            }
        }
        return false
    }
    
    private func isUnembeddedNode(node: ModelNode) -> Bool {
        for plate in plates {
            if plate.embeddedNodes.contains(node) {
                return false
            }
        }
        return true
    }
    
    
    func incomingNodesWithMatchingTypeAndDimension(targetNode: ModelNode, parameter: Parameter) -> [ModelNode] {
        var matchingNodes: [ModelNode] = []
        for connection in edges {
            if targetNode == connection.to, let incomingNode = connection.from as? ModelNode {
                guard let variable = incomingNode.node as? PaletteVariable else { return [] }
                // A node on a plate that the target is not on is seen from outside
                // as a container with one more dimension per plate.
                let sameScope = sharePlate(n1: targetNode, n2: incomingNode) || isUnembeddedNode(node: incomingNode)
                let dimension = sameScope ? variable.dimension : incomingNode.loopEmbedLevel
                if parameter.accepts(type: variable.type, superclasses: variable.superclasses, dimension: dimension) {
                    matchingNodes.append(incomingNode)
                }
            }
            
        }
        return matchingNodes
    }
    

    
    
}
