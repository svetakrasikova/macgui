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

    // MARK: - A model that stands by itself (to simulate from)

    /// How many taxa the model has when nothing gives it its taxa: no alignment, no tree and
    /// no Read Taxa tool is connected. They are named t1, t2, … unless `ownTaxaNames` names them.
    /// Zero if the model has no taxa of its own.
    var ownTaxaCount = 0 {
        didSet { if ownTaxaCount != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The names of the taxa of the model's own, if they were given. Empty for t1, t2, ….
    var ownTaxaNames: [String] = [] {
        didSet { if ownTaxaNames != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// How many sites a variable of character data has when it is not observed, and nothing
    /// else says: the length of the sequences that are simulated.
    var ownSites = Model.defaultOwnSites {
        didSet { if ownSites != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The kind of character data a variable has when it is not observed and does not say: "DNA", "RNA" or "AA".
    var ownDataType = "DNA" {
        didSet { if ownDataType != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    static let defaultOwnSites = 1000
    static let ownDataTypes = ["DNA", "RNA", "AA"]

    /// The taxa of the model's own, by name.
    var ownTaxa: [String] {
        if !ownTaxaNames.isEmpty { return ownTaxaNames }
        return ownTaxaCount > 0 ? (1...ownTaxaCount).map { "t\($0)" } : []
    }

    /// Whether the model takes its taxa from itself: it has taxa of its own, and nothing that
    /// is connected to it gives it taxa.
    var usesOwnTaxa: Bool {
        return !ownTaxa.isEmpty && dataMatrices.isEmpty && taxaSources.isEmpty && inputTrees.isEmpty
    }

    /// Names typed as a list: on lines, or with commas between them. A name is one word, as in a file of trees.
    static func taxonNames(from text: String) -> [String] {
        var names: [String] = []
        for piece in text.split(whereSeparator: { $0 == "," || $0.isNewline }) {
            let name = piece.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_")
            if !name.isEmpty && !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// Where the model takes its taxa from, in words.
    var taxaSourceSummary: String {
        func count(_ number: Int) -> String { return number == 1 ? "1 taxon" : "\(number) taxa" }
        if !dataMatrices.isEmpty { return "The taxa are those of the data connected to the Model Tool (\(count(dataMatrices[0].numTaxa)))." }
        if !taxaSources.isEmpty { return "The taxa are those of the Read Taxa tool connected to the Model Tool (\(count(inputTaxa.count)))." }
        if !inputTrees.isEmpty { return "The taxa are those of the tree connected to the Model Tool." }
        if usesOwnTaxa { return "The model has \(count(ownTaxa.count)) of its own\(ownTaxaNames.isEmpty ? ", named t1, t2, …" : "")." }
        return "Nothing gives the model its taxa: no data, tree or Read Taxa tool is connected, and it has none of its own."
    }

    /// The taxa or the sites of the model have changed: a Simulate tool connected to it, which
    /// has not simulated yet, stands for other data than it did.
    func dimensionsDidChange() {
        for connection in analysis.arrows where connection.from === self {
            (connection.to as? Simulate)?.showPlaceholderIfNeeded()
        }
    }

    /// Set the taxa and the sites the model has when it stands by itself.
    func editOwnDimensions(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: "model-tool")
        alert.messageText = "Taxa and Sites of the Model"
        alert.informativeText = "A model usually takes its taxa and the number of its sites from the data it is connected to. To simulate data from a model that is connected to none, give it taxa of its own, and the length and kind of the sequences. These are used only when no data, tree or Read Taxa tool is connected to the Model Tool, and for variables of character data that are not observed.\n\n\(taxaSourceSummary)"
        func label(_ text: String, _ y: CGFloat) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            label.frame = NSRect(x: 0, y: y + 3, width: 150, height: 17)
            return label
        }
        let taxaField = NSTextField(string: String(ownTaxaNames.isEmpty ? ownTaxaCount : ownTaxaNames.count))
        taxaField.frame = NSRect(x: 155, y: 148, width: 70, height: 22)
        let namesField = NSTextField(string: ownTaxaNames.joined(separator: ", "))
        namesField.placeholderString = "t1, t2, … (or type names, with commas between them)"
        namesField.frame = NSRect(x: 155, y: 62, width: 285, height: 78)
        namesField.usesSingleLineMode = false
        namesField.cell?.wraps = true
        namesField.cell?.isScrollable = false
        let sitesField = NSTextField(string: String(ownSites))
        sitesField.frame = NSRect(x: 155, y: 31, width: 70, height: 22)
        let kinds = NSPopUpButton(frame: NSRect(x: 153, y: -2, width: 120, height: 26), pullsDown: false)
        kinds.addItems(withTitles: ["DNA", "RNA", "Protein"])
        kinds.selectItem(at: Model.ownDataTypes.firstIndex(of: ownDataType) ?? 0)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 172))
        for view in [label("Number of taxa:", 148), taxaField, label("Names of the taxa:", 123), namesField,
                     label("Number of sites:", 31), sitesField, label("Kind of sequences:", 0), kinds] as [NSView] {
            accessory.addSubview(view)
        }
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self = self else { return }
            let names = Model.taxonNames(from: namesField.stringValue)
            self.ownTaxaNames = names
            self.ownTaxaCount = names.isEmpty ? min(max(taxaField.integerValue, 0), 100000) : names.count
            // (what is not a whole number leaves the number of sites as it was)
            if let typed = sitesField.typedWholeNumber { self.ownSites = min(max(typed, 1), 100_000_000) }
            self.ownDataType = Model.ownDataTypes[max(kinds.indexOfSelectedItem, 0)]
            self.dimensionsDidChange()
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    /// How the model reads the regional features connected to it, as Rev lines a script gave
    /// (which features are taken, under which names; how they are made comparable): the model
    /// names what they give ("layer_CW") where a function takes it. Empty if it takes none.
    var featureLines: [String] = []

    /// What the model takes that RevBayes reads from files with readers of its own (see `ModelFileInput`).
    var fileInputs: [ModelFileInput] = []

    var unitesTaxa = false {
        didSet { if unitesTaxa != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// What the script the model was read from says of the analysis (the length of the chain, what is
    /// recorded, joint moves), for an MCMC Tool connected to the Model Tool to take up. Nil if it says nothing.
    /// Give what a script says of the analysis to the MCMC Tools the model is connected to. A
    /// tool that is as it was made takes it. Tools whose settings have been changed take it
    /// only if `replaceChanged` says so: it is asked once, with the number of such tools.
    @discardableResult
    func giveScriptAnalysis(_ settings: RevAnalysisSettings, replaceChanged: (Int) -> Bool) -> (taken: Int, kept: Int) {
        let samplers = analysis.arrows.filter { $0.from === self }.compactMap { $0.to as? MCMC }
        let changed = samplers.filter { !$0.hasDefaultSettings }
        let replaces = changed.isEmpty ? false : replaceChanged(changed.count)
        var taken = 0
        for sampler in samplers where replaces || sampler.hasDefaultSettings {
            sampler.adopt(settings)
            taken += 1
        }
        return (taken, samplers.count - taken)
    }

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
    
    /// The names of the data matrices the variables of the model speak of, in the order they
    /// were connected. They are kept when the data are taken away, and when data of other
    /// names are connected in their place.
    var namesOfModelData: [String] = []

    /// The matrix connected to the model that a name stands for: the one of that name, or
    /// failing that the one in the place of the matrix that had that name when the model was
    /// made. So data read into an empty Read Data tool take the place of the data the model
    /// was made with, whatever their file is called.
    func matrix(named name: String) -> DataMatrix? {
        let connected = dataMatrices
        if let matrix = connected.first(where: { $0.matrixName == name }) { return matrix }
        guard namesOfModelData.count == connected.count, let place = namesOfModelData.firstIndex(of: name) else { return nil }
        return connected[place]
    }

    /// Plates whose size comes from the data follow the data. A plate over
    /// the branches of a tree stays one when the data is taken away, and
    /// takes its size from the alignment that is connected next.
    private func dataDidChange() {
        let branches = Plate.IteratorRange.numberBranches.rawValue
        // Data of other names, as many as before, stand in for the data the model was made
        // with (see `matrix(named:)`); anything else is the data of the model from now on.
        let names = dataMatrices.map { $0.matrixName }
        if !names.isEmpty, namesOfModelData.count != names.count || namesOfModelData.contains(where: { names.contains($0) }) {
            namesOfModelData = names
        }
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
        // a plate over the alignments, the characters or the taxa has as many passes as there are now
        for plate in plates { plate.followData(dataMatrices) }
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
        featureLines = aDecoder.decodeObject(forKey: "featureLines") as? [String] ?? []
        fileInputs = aDecoder.decodeObject(forKey: "fileInputs") as? [ModelFileInput] ?? []
        namesOfModelData = aDecoder.decodeObject(forKey: "namesOfModelData") as? [String] ?? dataMatrices.map { $0.matrixName }
        matchesTaxaToTree = aDecoder.decodeInteger(forKey: "matchesTaxaToTree")
        ownTaxaCount = aDecoder.decodeInteger(forKey: "ownTaxaCount")
        ownTaxaNames = aDecoder.decodeObject(forKey: "ownTaxaNames") as? [String] ?? []
        if aDecoder.containsValue(forKey: "ownSites") { ownSites = max(aDecoder.decodeInteger(forKey: "ownSites"), 1) }
        ownDataType = aDecoder.decodeObject(forKey: "ownDataType") as? String ?? "DNA"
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
        coder.encode(featureLines, forKey: "featureLines")
        coder.encode(fileInputs, forKey: "fileInputs")
        coder.encode(namesOfModelData, forKey: "namesOfModelData")
        coder.encode(matchesTaxaToTree, forKey: "matchesTaxaToTree")
        coder.encode(ownTaxaCount, forKey: "ownTaxaCount")
        coder.encode(ownTaxaNames, forKey: "ownTaxaNames")
        coder.encode(ownSites, forKey: "ownSites")
        coder.encode(ownDataType, forKey: "ownDataType")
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
