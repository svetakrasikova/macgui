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
    
    /// Where copied tools are put (the tests use one of their own).
    var toolPasteboard = NSPasteboard.general
    var pastesOfToolCopy = 0
    var changeCountOfToolCopy = -1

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


// MARK: - Copy and paste of tools

/// Copy and paste of the tools of a workspace, with the arrows among them.
///
/// What is copied is an archive of the tools themselves, as a document saves them: a pasted
/// tool has everything the copied one had (its settings, its data, its results). What the
/// tools refer to outside the copy (the analysis, a tool that was not copied) is not put in
/// the archive: a mark is put in its place, and when the tools are pasted the mark of the
/// analysis is replaced by the analysis pasted into.
class ToolClipboard: NSObject, NSKeyedArchiverDelegate, NSKeyedUnarchiverDelegate {

    /// The kind of thing copied tools are on the pasteboard.
    static let pasteboardType = NSPasteboard.PasteboardType("ucb.macgui.tools")

    private var copied: [ToolObject] = []
    private var others: [ToolObject] = []
    private var target: Analysis?

    /// An archive of the tools, with the arrows that join two of them.
    static func archive(_ chosen: [ToolObject], of analysis: Analysis) -> Data? {
        let tools = analysis.tools.filter { tool in chosen.contains { $0 === tool } }
        guard !tools.isEmpty else { return nil }
        func place(_ tool: ToolObject?) -> Int { return tool.flatMap { tool in tools.firstIndex { $0 === tool } } ?? -1 }
        let arrows = analysis.arrows.filter { place($0.to) >= 0 && place($0.from) >= 0 }
        // a loop: its place, the place of the loop it is in, and the places of the tools in it
        var loops: [[Int]] = []
        for (index, tool) in tools.enumerated() {
            guard let loop = tool as? Loop else { continue }
            loops.append([index, place(loop.outerLoop)] + loop.embeddedNodes.map { place($0) }.filter { $0 >= 0 })
        }

        let clipboard = ToolClipboard()
        clipboard.copied = tools
        clipboard.others = analysis.tools.filter { tool in !tools.contains { $0 === tool } }
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.delegate = clipboard
        archiver.encode(tools, forKey: "tools")
        archiver.encode(arrows, forKey: "arrows")
        archiver.encode(loops, forKey: "loops")
        // the tools that lose an arrow: one of theirs goes to a tool that is not copied
        let cut = analysis.arrows.filter { (place($0.to) >= 0) != (place($0.from) >= 0) }
        archiver.encode(tools.indices.filter { index in cut.contains { $0.to === tools[index] || $0.from === tools[index] } }, forKey: "cut")
        archiver.finishEncoding()
        return archiver.encodedData
    }

    func archiver(_ archiver: NSKeyedArchiver, willEncode object: Any) -> Any? {
        if object is Analysis { return ModelClipMark(kind: .analysis) }
        if let tool = object as? ToolObject, others.contains(where: { $0 === tool }) { return ModelClipMark(kind: .other) }
        return object
    }

    func unarchiver(_ unarchiver: NSKeyedUnarchiver, didDecode object: Any?) -> Any? {
        guard let mark = object as? ModelClipMark, mark.kind == .analysis, let target = target else { return object }
        // (the unarchiver lets go of what it is given in place of what it read: see ModelClipboard.inPlace)
        _ = Unmanaged.passRetained(target)
        return target
    }

    /// Add the tools of an archive to an analysis, and the arrows among them. `offset` is asked
    /// how far to move them, given the box around all of them.
    @discardableResult
    static func paste(_ data: Data, into analysis: Analysis, offset: (NSRect) -> NSPoint = { _ in .zero }) -> [ToolObject] {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return [] }
        unarchiver.requiresSecureCoding = false
        let clipboard = ToolClipboard()
        clipboard.target = analysis
        unarchiver.delegate = clipboard
        let tools = unarchiver.decodeObject(forKey: "tools") as? [ToolObject] ?? []
        let arrows = unarchiver.decodeObject(forKey: "arrows") as? [Connection] ?? []
        let loops = unarchiver.decodeObject(forKey: "loops") as? [[Int]] ?? []
        let cut = unarchiver.decodeObject(forKey: "cut") as? [Int] ?? []
        unarchiver.finishDecoding()
        guard !tools.isEmpty else { return [] }

        // loops: what is in them, of what was copied, and a letter the analysis does not use yet
        var usedIndices = Set(analysis.tools.compactMap { ($0 as? Loop)?.index })
        for entry in loops where entry.count >= 2 {
            guard tools.indices.contains(entry[0]), let loop = tools[entry[0]] as? Loop else { continue }
            loop.outerLoop = tools.indices.contains(entry[1]) ? tools[entry[1]] as? Loop : nil
            loop.embeddedNodes = entry.dropFirst(2).compactMap { tools.indices.contains($0) ? tools[$0] as? Connectable : nil }
            if usedIndices.contains(loop.index), let free = ModelClipboard.plateIndices.first(where: { !usedIndices.contains($0) }) {
                loop.index = free
            }
            usedIndices.insert(loop.index)
        }

        // inlets and outlets: a tool that lost an arrow has only the arrows that were copied
        // joined to them (a tool that lost none has them as they were)
        let lost = cut.compactMap { tools.indices.contains($0) ? tools[$0] as? Connectable : nil }
        for tool in lost {
            for connector in tool.inlets + tool.outlets { connector.isConnected = false }
        }
        for arrow in arrows {
            if lost.contains(where: { $0 === arrow.to }) { arrow.to.addNeighbor(connectionType: arrow.type, linkType: .inlet) }
            if lost.contains(where: { $0 === arrow.from }) { arrow.from.addNeighbor(connectionType: arrow.type, linkType: .outlet) }
        }
        for tool in lost {
            for type in Set(tool.outlets.map { $0.type }) { tool.keepOneFreeOutlet(of: type) }
            for type in Set(tool.inlets.map { $0.type }) { tool.keepOneFreeInlet(of: type) }
        }

        let box = tools.dropFirst().reduce(tools[0].frameOnCanvas) { $0.union($1.frameOnCanvas) }
        let move = offset(box)
        for tool in tools { tool.frameOnCanvas = tool.frameOnCanvas.offsetBy(dx: move.x, dy: move.y) }

        analysis.tools.append(contentsOf: tools)
        analysis.arrows.append(contentsOf: arrows)
        return tools
    }
}

extension CanvasViewController {

    /// The tools that are selected.
    var selectedTools: [ToolObject] {
        guard let analysis = analysis else { return [] }
        let selected = canvasObjects.filter { $0.viewSelected }.compactMap { $0.tool }
        return analysis.tools.filter { tool in selected.contains { $0 === tool } }
    }

    var canCopyTools: Bool { return !selectedTools.isEmpty }

    var canPasteTools: Bool {
        return analysis != nil && analysis?.isLocked == false && toolPasteboard.data(forType: ToolClipboard.pasteboardType) != nil
    }

    /// Edit > Copy: the selected tools, with the arrows among them, are put on the pasteboard.
    @discardableResult
    func copySelectedTools() -> Bool {
        guard let analysis = analysis, let data = ToolClipboard.archive(selectedTools, of: analysis) else { return false }
        toolPasteboard.clearContents()
        toolPasteboard.setData(data, forType: ToolClipboard.pasteboardType)
        return true
    }

    /// Edit > Cut: the selected tools are copied and then removed.
    func cutSelectedTools() {
        guard let analysis = analysis, analysis.allowsChange(), copySelectedTools() else { return }
        for canvasObject in canvasObjects where canvasObject is ArrowViewController { canvasObject.viewSelected = false }
        deleteSelectedCanvasObjects()
        reset()
    }

    /// Edit > Paste: the tools on the pasteboard are added to the analysis, in the part of the
    /// workspace that is seen, and selected.
    @discardableResult
    func pasteTools() -> [ToolObject] {
        guard let analysis = analysis, analysis.allowsChange(), let data = toolPasteboard.data(forType: ToolClipboard.pasteboardType) else { return [] }
        if changeCountOfToolCopy != toolPasteboard.changeCount {
            changeCountOfToolCopy = toolPasteboard.changeCount
            pastesOfToolCopy = 0
        }
        pastesOfToolCopy += 1
        let step = CGFloat(20 * (pastesOfToolCopy - 1))
        let seen = canvasView.visibleRect
        return add(data, to: analysis) { box in
            // (in the middle of what is seen; each further paste of the same copy a little off the last)
            if seen.isEmpty { return NSPoint(x: step + 20, y: -(step + 20)) }
            return NSPoint(x: seen.midX - box.midX + step, y: seen.midY - box.midY - step)
        }
    }

    /// Edit > Duplicate: copies of the selected tools are put beside them, and selected. The
    /// pasteboard is left as it is.
    @discardableResult
    func duplicateSelectedTools() -> [ToolObject] {
        guard let analysis = analysis, !selectedTools.isEmpty, analysis.allowsChange(),
              let data = ToolClipboard.archive(selectedTools, of: analysis) else { return [] }
        return add(data, to: analysis) { _ in NSPoint(x: 20, y: -20) }
    }

    private func add(_ data: Data, to analysis: Analysis, offset: @escaping (NSRect) -> NSPoint) -> [ToolObject] {
        let bounds = canvasView.bounds
        let snaps = canvasView.snapsObjectsToGrid
        let pasted = ToolClipboard.paste(data, into: analysis) { box in
            var move = offset(box)
            if snaps {
                let corner = GenericCanvasView.snappedToGrid(NSPoint(x: box.minX + move.x, y: box.minY + move.y))
                move = NSPoint(x: corner.x - box.minX, y: corner.y - box.minY)
            }
            // (none of them off the workspace)
            if !bounds.isEmpty {
                if box.maxX + move.x > bounds.maxX { move.x = bounds.maxX - box.maxX }
                if box.minX + move.x < bounds.minX { move.x = bounds.minX - box.minX }
                if box.maxY + move.y > bounds.maxY { move.y = bounds.maxY - box.maxY }
                if box.minY + move.y < bounds.minY { move.y = bounds.minY - box.minY }
            }
            return move
        }
        guard !pasted.isEmpty else { return [] }
        reset()
        takenByBox.removeAll()
        for canvasObject in canvasObjects {
            let isPasted = pasted.contains { $0 === canvasObject.tool }
            canvasObject.isPartOfMultipleSelection = isPasted
            canvasObject.viewSelected = isPasted
        }
        if let window = canvasView.window { window.makeFirstResponder(canvasView) }
        return pasted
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






