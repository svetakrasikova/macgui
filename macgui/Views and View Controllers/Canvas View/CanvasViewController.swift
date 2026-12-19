//
//  DestinationViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/22/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class CanvasViewController: GenericCanvasViewController {
    
    
    override var activeLoopIndices: [Int] {
        var indexTable = [Int]()
        var activeIndicesList = [String]()
       
        if let analysis = analysis {
            for tool in analysis.tools {
                if let loop = tool as? Loop {
                    activeIndicesList.append(loop.index)
                }
            }
            
            for index in activeIndicesList {
                if let i = loopIndices.firstIndex(of: index) {
                    indexTable.append(i)
                }
            }
        }
        return indexTable
    }
    
    weak var analysis: Analysis? {
        
        didSet{
            reset()
            // (the bar of the window shows whether this analysis is locked)
            NotificationCenter.default.post(name: .analysisLockDidChange, object: analysis)
            // A window first shows the tools of its analysis, with the bottom left corner of
            // them at the bottom left of the window. (Where they are when the analysis is
            // shown: the view does not follow tools that are put on the workspace later.)
            var box = NSRect.null
            for tool in analysis?.tools ?? [] { box = box.union(tool.frameOnCanvas) }
            showFirstPlace(at: box.isNull ? nil : NSPoint(x: max(box.minX - Analysis.tidyMargin, 0), y: max(box.minY - Analysis.tidyMargin, 0)))
        }
    }
    
    
// MARK: - Controller Life Cycle
    override func viewDidLoad() {
        super.viewDidLoad()
       
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(deleteSelectedCanvasObjects(notification:)),
                                               name: .didSelectDeleteKey,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(didConnectTools(notification:)),
                                               name: .didConnectTools,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reset), name: .didUpdateAnalysis, object: nil)
    }

    
    //   MARK: - Connect Tools on Canvas
    
    @objc func didConnectTools(notification: Notification){
        guard let userInfo = notification.userInfo as? [String: ConnectorItemArrowView]
        else {return}
        // (a locked analysis: its tools are not joined)
        if userInfo["target"]?.window == self.view.window, analysis?.allowsChange() == false { return }
        if userInfo["target"]?.window == self.view.window, let targetTool = userInfo["target"]?.concreteDelegate?.getTool() as? Connectable, let sourceTool = userInfo["source"]?.concreteDelegate?.getTool() as? Connectable {
            let toConnector = userInfo["target"]?.concreteDelegate?.getConnector() as! Connector
            if let connection = Connection(to: targetTool, from: sourceTool, type: toConnector.type) {
                addConnectionToAnalysis(connection: connection)
                // An MCMC Tool connected to a model that was read from a script: the tools that sum up the
                // sampled trees as the script does after its chain are added after it.
                if let sampler = targetTool as? MCMC, let settings = (sourceTool as? Model)?.scriptAnalysis,
                   !sampler.addTreeSummaryTools(for: settings).isEmpty {
                    reset()
                }
                let userInfo  = ["sourceTool" : sourceTool, "targetTool" : targetTool]
                NotificationCenter.default.post(name: .didAddNewArrow, object: self, userInfo: userInfo)
            }
        }
    }
    
    func runNoDataAlert(toolType: String){
        let alert = NSAlert()
        alert.messageText = "No Data on \(toolType)"
        alert.informativeText = "To establish a data connection between two tools, the source tool needs to have data."
        alert.runModal()
    }
    
    func runNoAlignedDataAlert(toolType: String){
        let alert = NSAlert()
        alert.messageText = "No aligned data on \(toolType)."
        alert.informativeText = "To establish an aligned data connection between two tools, the source tool needs to have aligned data."
        alert.runModal()
    }
    
    func runNoUnalignedDataAlert(toolType: String){
        let alert = NSAlert()
        alert.messageText = "No unaligned data on \(toolType)."
        alert.informativeText = "To establish an unaligned data connection between two tools, the source tool needs to have unaligned data."
        alert.runModal()
    }

    
    func addConnectionToAnalysis(connection: Connection) {
        analysis?.arrows.append(connection)
        addArrowView(connection: connection)
    }
    
    
// MARK: - Add and Delete Canvas Objects
    
    @objc override func deleteSelectedCanvasObjects(notification: NSNotification){
        guard isDeleteKeyPressedHere(notification) else { return }
        // (a locked analysis: nothing is deleted from it)
        if analysis?.allowsChange() == false { return }
        super.deleteSelectedCanvasObjects(notification: notification)
        reset()

    }

    // MARK: - Neaten

    /// Whether there is something to arrange: two tools or more.
    var canNeaten: Bool { return (analysis?.tools.count ?? 0) >= 2 }

    /// Arranges the tools of the analysis in columns from left to right, in the order the data
    /// goes through them, and shows the middle of the result. It can be undone.
    @discardableResult
    func neatenWorkspace() -> Bool {
        guard let analysis = analysis, canNeaten else { return false }
        setToolFrames(analysis.tidyToolFrames(), actionName: "Neaten Workspace")
        goHome()
        return true
    }

    /// Puts tools where the list says. Undo puts them back where they were, and Redo here again.
    func setToolFrames(_ frames: [(tool: ToolObject, frame: NSRect)], actionName: String) {
        let before = frames.map { (tool: $0.tool, frame: $0.tool.frameOnCanvas) }
        if let undoManager = undoManager {
            undoManager.registerUndo(withTarget: self) { canvas in
                canvas.setToolFrames(before, actionName: actionName)
            }
            undoManager.setActionName(actionName)
        }
        for (tool, frame) in frames { tool.frameOnCanvas = frame }
        reset()
        fitCanvasToVisibleArea()
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    @objc func reset(){
        guard let analysis = self.analysis else {
            return
        }
        for subview in canvasView.subviews{
            if subview.isKind(of: CanvasObjectView.self) {
                subview.removeFromSuperview()
            }
        }
        for child in children{
            if child.isKind(of: CanvasObjectViewController.self) {
                child.removeFromParent()
            }
        }
        
        for tool in analysis.tools {
            if let loop = tool as? Loop {
                addLoopView(loop: loop)
            } else {
                addToolView(tool: tool)
            }
        }
        for connection in analysis.arrows {
            addArrowView(connection: connection)
        }
    }
    override func toolViewController() -> CanvasObjectViewController? {
        return NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController
    }
    
    override func resizableObjectViewController() -> ResizableCanvasObjectViewController? {
        return CanvasLoopViewController()
    }
    
    func addCanvasTool(center: NSPoint, name: String){
        guard let analysis = analysis, analysis.allowsChange() else { return }
        switch name {
        case ToolType.loop.rawValue:
            guard let loopDimension = self.canvasView.canvasLoopDimension else { return }
            let newLoopIndex = generateActiveIndex()
            if let newLoop = createToolFromCenter(center, dimension: loopDimension, name: name, index: newLoopIndex) as? Loop {
                addLoopView(loop: newLoop)
                analysis.tools.append(newLoop)
            }
            
        default:
            guard let toolDimension = self.canvasView.canvasObjectDimension else { return }
            if let newTool = createToolFromCenter(center, dimension: toolDimension, name: name, index: nil) {
                addToolView(tool: newTool)
                analysis.tools.append(newTool)
                // a PAUP* Tool is asked what it does, when the drop is over
                if newTool is Parsimony {
                    DispatchQueue.main.async { [weak self] in
                        (self?.children.first { ($0 as? CanvasToolViewController)?.tool === newTool } as? CanvasToolViewController)?.chooseTaskOfPaupTool()
                    }
                }
            }
        }
        
    }
    func createToolFromCenter(_ center: NSPoint, dimension: CGFloat, name: String, index: String?) -> ToolObject? {
        guard let analysis = analysis else { return nil }
        let size = NSSize(width: dimension, height: dimension)
        let origin = NSPoint(x: center.x - size.width/2, y: center.y - size.height/2)
        var adjustedOrigin = origin.adjustOriginToFitContentSize(content: self.canvasView.frame.size, dimension: dimension)
        // (with Snap to Grid, a tool that is dropped is put on the grid)
        if canvasView.snapsObjectsToGrid { adjustedOrigin = GenericCanvasView.snappedToGrid(adjustedOrigin) }
        let frame = NSRect(origin: adjustedOrigin, size: size)
        return initToolObjectWithName(name, frame: frame, analysis: analysis, index: index)
    }
    
    
    override func removeConnectable(viewController: CanvasObjectViewController){
        
        super.removeConnectable(viewController: viewController)
        
        guard let tool = viewController.tool as? Connectable else { return }
        
        if let analysis = analysis, let index = analysis.tools.firstIndex(of: tool) {
            analysis.tools.remove(at: index)
        }
    }
    
    override func removeConnection(arrowViewController: ArrowViewController){
        super.removeConnection(arrowViewController: arrowViewController)
        if let analysis = analysis, let index = analysis.arrows.firstIndex(of: arrowViewController.connection) {
            analysis.arrows.remove(at: index)
        }
    }
    
    override func removeResizable(viewController: ResizableCanvasObjectViewController) {
        guard let loop = viewController.tool as? Loop else { return }
        if let analysis = analysis, let index = analysis.tools.firstIndex(of: loop) {
            analysis.tools.remove(at: index)
        }
    }
    
}


// MARK: - CanvasViewDelegate
extension CanvasViewController: CanvasViewDelegate {
    
    
    func processImage(center: NSPoint, name: String) {
        addCanvasTool(center: center, name: name)
        if let window = self.view.window {
            window.makeFirstResponder(canvasView)
        }
    }
    
}






