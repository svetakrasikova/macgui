//
//  ModelCanvasViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 1/28/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ModelCanvasViewController: GenericCanvasViewController {
    
    weak var model: Model? {
        if let modelToolVC = parent as? ModelToolViewController {
            return modelToolVC.tool ?? nil
        }
        return nil
    }
    
    var allPlates: [Plate] {
        guard let model = self.model else { return []}
        return model.plates
    }
    
    var parameterNames: [Bool] = Array(repeating: false, count: 10)
    
    func getParameterName() -> String {
        for i in 0...parameterNames.count-1 {
            if !parameterNames[i] {
                parameterNames[i] = true
                return "Parameter \(i+1)"
            }
        }
        let nextAfterHighest = parameterNames.count
        parameterNames +=  Array(repeating: false, count: 10)
        parameterNames[nextAfterHighest] = true
        return "Parameter \(nextAfterHighest)"
    }
    
    override var activeLoopIndices: [Int] {
        var indexTable = [Int]()
        var activeIndicesList = [String]()
       
        if let model = model {
            for plate in model.plates {
                activeIndicesList.append(plate.index)
            }
            
            for index in activeIndicesList {
                if let i = loopIndices.firstIndex(of: index) {
                    indexTable.append(i)
                }
            }
        }
        return indexTable
    }
    
    var resettingCanvasView: Bool = false
    
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        
        NotificationCenter.default.addObserver(self,
                                                      selector: #selector(didConnectNodes(notification:)),
                                                      name: .didConnectNodes,
                                                      object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(deleteSelectedCanvasObjects(notification:)),
                                               name: .didSelectDeleteKey,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateChildViewControllerAppearance), name: UserDefaults.didChangeNotification, object: nil)
        
        NotificationCenter.default.addObserver(self, selector: #selector(changeModelParameterName(notification:)), name: .didChangeModelParameterName, object: nil)
    }
    
    @objc func changeModelParameterName(notification: Notification) {
        if let userInfo = notification.userInfo as? [String : String], let index = Int(userInfo["index"]!) {
            parameterNames[index-1] = false
        }
    }
    
    @objc func updateChildViewControllerAppearance(notification: Notification){
        guard ((notification.object as? ModelCanvasPreferencesController) != nil) ||
        ((notification.object as? PreferencesManager) != nil) 
        else {
            return
        }
        for child in children {
            child.view.needsDisplay = true
        }
    }
    
    @objc func didConnectNodes(notification: Notification) {
        guard let userInfo = notification.userInfo as? [String: ModelCanvasItemView]
            else { return }
        // (the model of a locked analysis is not changed)
        if userInfo["target"]?.window == self.view.window, model?.analysis.allowsChange() == false { return }
        
        guard let target = userInfo["target"]?.delegate as? ModelCanvasItemViewController else { return }

        guard let source = userInfo["source"]?.delegate as? ModelCanvasItemViewController else { return }
        
        if userInfo["target"]?.window == self.view.window, let targetNode = target.tool as? Connectable, let sourceNode = source.tool as? Connectable {
           
            guard let connection = setUpConnection(sourceNode: sourceNode, targetNode: targetNode)
                else { return }
          
           addEdgeToModel(connection: connection)
        }
    }
    
    override func removeConnection(arrowViewController: ArrowViewController) {
        super.removeConnection(arrowViewController: arrowViewController)
        if let model = self.model, let index = model.edges.firstIndex(of: arrowViewController.connection) {
            model.edges.remove(at: index)
        }
    }
    
    override func removeConnectable(viewController: CanvasObjectViewController) {
        guard let node = viewController.tool as? ModelNode else { return }
    
        super.removeConnectable(viewController: viewController)
        if let model = self.model, let index = model.nodes.firstIndex(of: node){
            model.nodes.remove(at: index)
        }
    }
    
    @objc override func deleteSelectedCanvasObjects(notification: NSNotification){
        if isDeleteKeyPressedHere(notification), model?.analysis.allowsChange() == false { return }
            super.deleteSelectedCanvasObjects(notification: notification)

    }
    
    override func removeResizable(viewController: ResizableCanvasObjectViewController) {
        super.removeResizable(viewController: viewController)
        guard let plate = viewController.tool as? Plate else { return }
        if let model = self.model, let index = model.plates.firstIndex(of: plate) {
            model.plates.remove(at: index)
        }
    }
    
    func setUpConnection(sourceNode: Connectable, targetNode: Connectable) -> Connection? {
        let connection = Connection(to: targetNode, from: sourceNode, type: .modelParameter)
        return connection
    }
    
    
    func addEdgeToModel(connection: Connection){
        if let model = self.model {
            model.edges.append(connection)
            addArrowView(connection: connection)
        }
    }
    
    override func toolViewController() -> CanvasObjectViewController? {
        return NSStoryboard.loadVC(.modelCanvasItem) as? ModelCanvasItemViewController
    }
    
    override func resizableObjectViewController() -> ResizableCanvasObjectViewController? {
        return ModelCanvasPlateViewController()
    }
    
    func addVariableToModel(frame: NSRect, item: PaletteVariable, type: PaletteVariable.VariableType) {
        guard let model = self.model, model.analysis.allowsChange() else { return }
        let node = ModelNode(name: item.type, frameOnCanvas: frame, analysis: model.analysis, node: item)
        node.nodeType = type
        node.defaultParameterName = getParameterName()
        model.nodes.append(node)
        addToolView(tool: node)
    }
    
    func addPlateToModel(frame: NSRect) {
        guard let model = self.model, model.analysis.allowsChange() else { return }
        if let index = generateActiveIndex() {
            let plate = Plate(frameOnCanvas: frame, analysis: model.analysis, index: index)
            model.plates.append(plate)
            addLoopView(loop: plate)
        }
    }
    
    
    
    
    // MARK: - Copy and Paste

    /// How many times the parts copied last have been pasted here: each paste is put a little
    /// further from where the parts were, so that it does not cover the one before.
    private var pastesOfCopy = 0
    private var changeCountOfCopy = -1

    /// Where copied parts are put and taken from. (The tests use one of their own.)
    var pasteboard = NSPasteboard.general

    /// The variables and plates that are selected.
    var selectedParts: (nodes: [ModelNode], plates: [Plate]) {
        let selected = canvasObjects.filter { $0.viewSelected }
        return (selected.compactMap { $0.tool as? ModelNode }, selected.compactMap { $0.tool as? Plate })
    }

    var canCopy: Bool {
        let parts = selectedParts
        return !parts.nodes.isEmpty || !parts.plates.isEmpty
    }

    var canPaste: Bool {
        return model != nil && pasteboard.data(forType: ModelClipboard.pasteboardType) != nil
    }

    /// Edit > Copy: the selected variables and plates, with the variables on those plates and
    /// the arrows among them, are put on the pasteboard.
    @discardableResult
    func copySelection() -> Bool {
        guard let model = self.model else { return false }
        let parts = selectedParts
        guard let data = ModelClipboard.archive(nodes: parts.nodes, plates: parts.plates, of: model) else { return false }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: ModelClipboard.pasteboardType)
        return true
    }

    /// Edit > Cut: the selection is copied and then removed.
    func cutSelection() {
        if model?.analysis.allowsChange() == false { return }
        guard copySelection() else { return }
        deleteSelectedCanvasObjects()
    }

    /// Edit > Paste: the parts on the pasteboard are added to the model and selected.
    @discardableResult
    func pasteParts() -> PastedModelParts {
        guard let model = self.model, model.analysis.allowsChange(), let data = pasteboard.data(forType: ModelClipboard.pasteboardType) else { return PastedModelParts() }
        if changeCountOfCopy != pasteboard.changeCount {
            changeCountOfCopy = pasteboard.changeCount
            pastesOfCopy = 0
        }
        pastesOfCopy += 1
        let step = CGFloat(20 * pastesOfCopy)
        let pasted = ModelClipboard.paste(data, into: model, offset: NSPoint(x: step, y: -step))
        guard !pasted.isEmpty else { return pasted }
        keepOnCanvas(pasted)
        resetCanvasView()
        for canvasObject in canvasObjects {
            let isPasted = pasted.nodes.contains { $0 === canvasObject.tool } || pasted.plates.contains { $0 === canvasObject.tool }
            canvasObject.isPartOfMultipleSelection = isPasted
            canvasObject.viewSelected = isPasted
        }
        if let window = canvasView.window { window.makeFirstResponder(canvasView) }
        return pasted
    }

    /// Move pasted parts, together, so that none of them is off the canvas.
    private func keepOnCanvas(_ pasted: PastedModelParts) {
        let tools: [ToolObject] = pasted.nodes + pasted.plates
        guard let first = tools.first else { return }
        let box = tools.dropFirst().reduce(first.frameOnCanvas) { $0.union($1.frameOnCanvas) }
        let bounds = canvasView.bounds
        var dx: CGFloat = 0, dy: CGFloat = 0
        if box.maxX > bounds.maxX { dx = bounds.maxX - box.maxX }
        if box.minX + dx < bounds.minX { dx = bounds.minX - box.minX }
        if box.maxY > bounds.maxY { dy = bounds.maxY - box.maxY }
        if box.minY + dy < bounds.minY { dy = bounds.minY - box.minY }
        guard dx != 0 || dy != 0 else { return }
        for tool in tools { tool.frameOnCanvas = tool.frameOnCanvas.offsetBy(dx: dx, dy: dy) }
    }

    func resetCanvasView(){
        
        resettingCanvasView = true
        
        guard let model = self.model
            else { return }
        
        for subview in canvasView.subviews{
            if subview.isKind(of: CanvasObjectView.self) {
                subview.removeFromSuperview()
            }
        }
        for child in children {
            if child.isKind(of: CanvasObjectViewController.self) {
                child.removeFromParent()
            }
        }
        // Arrows go under the variables and plates under both, each placed
        // relative to what is on the canvas already. What was on it before is
        // gone, and must not be used to place the new views: an arrow placed
        // "below" a view that is no longer there lands on top of everything.
        bottomMostNonResizableObject = nil
        topMostLoop = nil
        for node in model.nodes {
           addToolView(tool: node)
        }
        for plate in model.plates {
            addLoopView(loop: plate)
      
        }
        model.restoreMissingEdges()
        for edge in model.edges {
            addArrowView(connection: edge)
        }
        
        resettingCanvasView = false
    }
    
    /// Arrange the graph tidily: each variable below those it depends on,
    /// evenly spaced, with as few crossing arrows as can be found, and the
    /// plates redrawn around their members.
    @discardableResult
    func neatenGraph() -> ModelGraphLayout.Result? {
        guard let model = self.model, !model.nodes.isEmpty else { return nil }
        let result = model.applyTidyLayout(canvas: canvasView.bounds.size)
        resetCanvasView()
        return result
    }
    
    func getPalettVariableWithName(_ name: String, dimension: Int) -> PaletteVariable? {
        if let model = self.model {
            for item in model.palettItems {
                guard let item = item as? PaletteVariable else { continue }
                if item.type == name, item.dimension == dimension {
                    return item
                }
            }
        }
        return nil
    }
    
}

extension ModelCanvasViewController: ModelCanvasViewDelegate {
    
    func insertPaletteItem(center: NSPoint, item: String) {
        addCanvasItem(center: center, data: item)
        if let window = self.view.window {
            window.makeFirstResponder(canvasView)
        }
    }
    
    func addCanvasItem(center: NSPoint, data: String ){
        guard let view = self.canvasView as? ModelCanvasView else { return }
        
        let variableData = data.split(separator: ":")
        let paletteItemType = variableData[0]
        switch paletteItemType {
        case PalettItem.plateType:
            guard let plateDimension = view.canvasLoopDimension else { return }
            addPlateToModel(frame: canvasItemFrame(center: center, dimension: plateDimension))
        default:
            guard let nodeDimension = self.canvasView.canvasObjectDimension else { return }
            guard let variableDimension = Int(variableData[2]) else { return }
            guard let variableName = getPalettVariableWithName(String(variableData[0]), dimension: variableDimension) else { return }
            guard let variableType = PaletteVariable.VariableType(rawValue: String(variableData[1])) else { return }
            addVariableToModel(frame: canvasItemFrame(center: center, dimension: nodeDimension), item: variableName, type: variableType)
        }
    }
    
    func canvasItemFrame(center: NSPoint, dimension: CGFloat) -> NSRect {
        return NSRect(x: center.x - dimension/2, y: center.y - dimension/2, width: dimension, height: dimension)
    }

    
    
}

extension ModelCanvasViewController: ModelVariableControllerDelegate {
   
    func getFunctionsForParameter(_ modelNode: ModelNode) -> [Distribution] {
        
        guard let functions = self.model?.functions else {
            return []
        }
        var resultList: [Distribution] = []
        for function in functions {
            if function.canDefine(modelNode.node) {
                resultList.append(function)
            }
        }
       return resultList
    }
    
    
    func getDistributionsForParameter(_ modelNode: ModelNode) -> [Distribution] {
        
        guard let distributions = self.model?.distributions else {
            return []
        }
        var resultList: [Distribution] = []
        for distribution in distributions {
            if distribution.canDefine(modelNode.node) {
                resultList.append(distribution)
            }
        }
       return resultList
    }
    
    
}

