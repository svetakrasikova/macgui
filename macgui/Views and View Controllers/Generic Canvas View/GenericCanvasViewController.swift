//
//  GenericCanvasViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/5/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class GenericCanvasViewController: NSViewController, NSWindowDelegate {

    /// The objects the box being dragged has selected: those it lets go of again as it is made smaller.
    var takenByBox = Set<ObjectIdentifier>()
    
//    MARK: -- Loop/Plate Handling
    
    weak var bottomMostNonResizableObject: NSViewController?
    weak var topMostLoop: ResizableCanvasObjectViewController?
    let loopIndices: [String] = ["i","j","k","l","m","n","u","v","w","x","y","z", "a","b","c","d","e","f","g","h","o","p","q","r","s","t"]
    
    var activeLoopIndices: [Int] {
        return []
    }
    
    func generateActiveIndex() -> String? {
        var index: String?
        for i in 0..<loopIndices.count {
            if let _ = activeLoopIndices.firstIndex(of: i) {
                continue
            } else {
                index = loopIndices[i]
                break
            }
        }
        return index
    }

// MARK: - IB Outlets
    
    @IBOutlet weak var scrollView: NSScrollView!
    @IBOutlet weak var canvasView: GenericCanvasView!
    @IBOutlet weak var canvasViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var canvasViewWidthConstraint: NSLayoutConstraint!
    
    

// MARK: - Life cycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
       
        canvasView.delegate = self
        
        scrollView.magnification = 1.5
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(didChangeMagnification(_ :)),
                                               name: NSScrollView.didEndLiveMagnifyNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                                      selector: #selector(changeCanvasObjectControllersSelection(notification:)),
                                                      name: .didSelectCanvasObjectController,
                                                      object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateAppearance), name: UserDefaults.didChangeNotification, object: nil)
        
        // the sheet of the canvas follows the size of what can be seen of it
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .white
        scrollView.contentView.postsFrameChangedNotifications = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(visibleAreaDidChange(_:)), name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(visibleAreaDidChange(_:)), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        fitCanvasToVisibleArea()
    }
    
    // MARK: - The size of the canvas
    
    /// The point of the canvas at the bottom left corner of what is seen of it.
    private var scrolledTo = NSPoint.zero
    private var isFittingCanvas = false
    
    /// The canvas is never smaller than this, however small the window.
    static let minimumCanvasSide: CGFloat = 800
    
    @objc private func visibleAreaDidChange(_ notification: Notification) {
        fitCanvasToVisibleArea()
    }
    
    override func viewDidLayout() {
        super.viewDidLayout()
        fitCanvasToVisibleArea()
    }
    
    private func sizeConstraint(_ attribute: NSLayoutConstraint.Attribute) -> NSLayoutConstraint? {
        if attribute == .width, let outlet = canvasViewWidthConstraint { return outlet }
        if attribute == .height, let outlet = canvasViewHeightConstraint { return outlet }
        return canvasView.constraints.first { $0.firstItem === canvasView && $0.firstAttribute == attribute && $0.secondItem == nil && $0.relation == .equal }
    }
    
    /// Make the sheet of the canvas (its graph paper) cover all that the
    /// window shows of it. The sheet used to be of one size; in a window
    /// larger than the sheet, the part beside it was never painted, and showed
    /// what was last drawn there: smeared copies of the grid. The sheet is
    /// never smaller than its first size, nor than what holds everything on it.
    func fitCanvasToVisibleArea() {
        guard isViewLoaded, let scrollView = scrollView, let canvasView = canvasView,
              let width = sizeConstraint(.width), let height = sizeConstraint(.height) else { return }
        // the bounds of the clip view are in the measure of the canvas, whatever the magnification
        let visible = scrollView.contentView.bounds.size
        var needed = NSSize(width: GenericCanvasViewController.minimumCanvasSide, height: GenericCanvasViewController.minimumCanvasSide)
        for child in children where !(child is ArrowViewController) {
            guard child is CanvasObjectViewController, child.isViewLoaded, child.view.superview === canvasView else { continue }
            needed.width = max(needed.width, child.view.frame.maxX + 20)
            needed.height = max(needed.height, child.view.frame.maxY + 20)
        }
        // exactly what is seen, so that a sheet that fits the window does not scroll by a sliver
        needed.width = max(needed.width, visible.width)
        needed.height = max(needed.height, visible.height)
        guard abs(width.constant - needed.width) > 0.01 || abs(height.constant - needed.height) > 0.01 else {
            // the sheet is as it should be: where it is scrolled to is where the user (or the window) left it
            if !isFittingCanvas { scrolledTo = scrollView.documentVisibleRect.origin }
            return
        }
        // The part of the canvas that was in view stays in view. (Laying the
        // canvas out again moves it about under the clip view, so where it
        // was scrolled to is remembered from before, not read back now.)
        isFittingCanvas = true
        width.constant = needed.width
        height.constant = needed.height
        canvasView.layoutSubtreeIfNeeded()
        canvasView.scroll(scrolledTo)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        isFittingCanvas = false
        // the arrows are drawn in views that cover the canvas
        for child in children {
            if let arrow = child as? ArrowViewController, arrow.isViewLoaded {
                arrow.view.frame = canvasView.bounds
                arrow.view.needsDisplay = true
            }
        }
        canvasView.needsDisplay = true
    }
    @objc func updateAppearance(){
           canvasView.needsDisplay = true
       }
       
    
    override func viewDidAppear() {
         if let window = view.window  {
                   window.delegate = self
               }

    }
   
    
// MARK: Selection of Objects on Canvas
    
    //    deselect all child controllers except the one that sent the notification
    @objc func changeCanvasObjectControllersSelection(notification: Notification){
        let sender = notification.object as! CanvasObjectViewController
        guard sender.parent == self
            else { return }
        for childController in children {
            if childController .isKind(of: CanvasObjectViewController.self) &&
                childController !== sender {
                    (childController as! CanvasObjectViewController).viewSelected = false
                }
            }
        }
    
    
// MARK: - Locating Objects on Canvas
    
    func findArrowControllersByTool(tool: ToolObject) -> [ArrowViewController] {
        var arrowControllers: [ArrowViewController] = []
        for child in children {
            if child.isKind(of: ArrowViewController.self){
                if (child as! ArrowViewController).ownedBy(tool: tool) {
                    arrowControllers.append(child as! ArrowViewController)
                }
            }
        }
        return arrowControllers
    }
    
    func findVCByTool(_ tool: ToolObject) -> CanvasObjectViewController? {
        for vc in self.children {
            if let canvasObjectVC = vc as? CanvasObjectViewController{
                let node = canvasObjectVC.tool
                if node === tool {
                    return canvasObjectVC
                }
            }
        }
        return nil
    }
    
//    MARK: -- Removing Objects from Canvas
   
    func removeCanvasObjectView(canvasObjectViewController: CanvasObjectViewController) {
        
        if let arrowViewController = canvasObjectViewController as? ArrowViewController {
            removeConnection(arrowViewController: arrowViewController)
        } else if let resizableViewController = canvasObjectViewController as? ResizableCanvasObjectViewController {
            removeResizable(viewController: resizableViewController)
        } else {
            removeConnectable(viewController: canvasObjectViewController)
        }
    }
    
    func removeConnection(arrowViewController: ArrowViewController){
        arrowViewController.willDeleteView()
        arrowViewController.view.removeFromSuperview()
        arrowViewController.removeFromParent()
    }
    
    func removeConnectable(viewController: CanvasObjectViewController){
        
        guard let connectable = viewController.tool as? Connectable else { return }
        
        if bottomMostNonResizableObject == viewController {
            if let toolVC = self.children.filter({ $0.isKind(of: CanvasObjectViewController.self)}).first as? CanvasObjectViewController {
                bottomMostNonResizableObject = toolVC
            } else { bottomMostNonResizableObject = nil }
        }
        
        let arrowViewControllers = findArrowControllersByTool(tool: connectable)
        for arrowViewController in arrowViewControllers {
            removeCanvasObjectView(canvasObjectViewController: arrowViewController)
        }
        
        if let outerLoopVC = viewController.outerLoopViewController, let loop = outerLoopVC.tool as? Loop {
            loop.removeEmbeddedNode(connectable)
        }
        
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
    }
    
    func removeResizable(viewController: ResizableCanvasObjectViewController) {
        guard let loop = viewController.tool as? Loop else { return }
        
        if topMostLoop == viewController {
            if let loopVC = self.children.filter({ $0.isKind(of: ResizableCanvasObjectViewController.self)}).first as? ResizableCanvasObjectViewController {
                topMostLoop = loopVC
            } else {  topMostLoop = nil }
        }
        loop.embeddedNodes.forEach { findVCByTool($0)?.checkForLoopInclusion()}
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
        
    }
    
    func deleteSelectedCanvasObjects() {
        for childController in children {
            if let canvasObject = childController as? CanvasObjectViewController, canvasObject.viewSelected == true {
                // (a tool goes in a puff, so that it is seen to go; an arrow is simply gone)
                if !(canvasObject is ArrowViewController) { showPuff(inPlaceOf: canvasObject.view) }
                removeCanvasObjectView(canvasObjectViewController: canvasObject)
            }
        }
    }

    static let puffLayerName = "puff of a deleted object"
    /// How long the puff gives off its cloud, and how long until the last of it has faded.
    static let puffBurst: TimeInterval = 0.08
    static let puffDuration: TimeInterval = 0.6

    /// A soft round wisp of cloud, grey so that it shows on the white of the paper: dense in the
    /// middle and fading to nothing at its edge.
    static let puffWisp: CGImage? = {
        let size = NSSize(width: 32, height: 32)
        let image = NSImage(size: size, flipped: false) { rect in
            let gradient = NSGradient(colorsAndLocations: (NSColor(white: 0.55, alpha: 0.9), 0), (NSColor(white: 0.7, alpha: 0.5), 0.5), (NSColor(white: 0.8, alpha: 0), 1))
            gradient?.draw(in: rect, relativeCenterPosition: .zero)
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()

    /// A puff of cloud where an object on the canvas was, as when something is dragged off the Dock:
    /// a short burst of soft wisps that spread out, grow and fade. It says that the object was
    /// deleted, and where it was.
    func showPuff(inPlaceOf view: NSView) {
        guard let host = canvasView.layer, view.superview === canvasView else { return }
        let frame = view.frame
        let size = max(frame.width, frame.height)

        // for someone who has asked for less motion: the object fades where it stands
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let ghost = CALayer()
            ghost.name = GenericCanvasViewController.puffLayerName
            ghost.frame = frame
            ghost.zPosition = 1000
            ghost.contents = bitmap.cgImage
            ghost.opacity = 0
            host.addSublayer(ghost)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.8
            fade.toValue = 0.0
            fade.duration = GenericCanvasViewController.puffDuration * 0.6
            ghost.add(fade, forKey: "going")
            DispatchQueue.main.asyncAfter(deadline: .now() + GenericCanvasViewController.puffDuration) { ghost.removeFromSuperlayer() }
            return
        }

        let emitter = CAEmitterLayer()
        emitter.name = GenericCanvasViewController.puffLayerName
        emitter.frame = frame
        emitter.zPosition = 1000
        emitter.emitterPosition = CGPoint(x: frame.width / 2, y: frame.height / 2)
        emitter.emitterShape = .circle
        emitter.emitterSize = CGSize(width: size * 0.25, height: size * 0.25)
        emitter.renderMode = .unordered

        // (sized for the object: a tool is 50 points across)
        let scale = size / 50
        let cell = CAEmitterCell()
        cell.contents = GenericCanvasViewController.puffWisp
        cell.birthRate = 180
        cell.lifetime = 0.45
        cell.velocity = 55 * scale
        cell.velocityRange = 25 * scale
        cell.emissionRange = .pi * 2
        cell.scale = 0.35 * scale
        cell.scaleSpeed = 0.8 * scale
        cell.alphaSpeed = -2.2
        emitter.emitterCells = [cell]
        host.addSublayer(emitter)

        // a short burst, then the wisps already out fade away, and the puff is cleared up
        DispatchQueue.main.asyncAfter(deadline: .now() + GenericCanvasViewController.puffBurst) { emitter.birthRate = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + GenericCanvasViewController.puffDuration) { emitter.removeFromSuperlayer() }
    }

    /// Whether a press of the Delete key was made in this canvas: on the
    /// canvas itself or on one of the objects on it. The notification of the
    /// key reaches every canvas that is open (the main one and each Model
    /// Tool's), and only the one it was pressed in may delete its selection.
    func isDeleteKeyPressedHere(_ notification: NSNotification) -> Bool {
        guard let sender = notification.object as? NSViewController else { return false }
        return sender === self || children.contains { $0 === sender }
    }
    
    @objc func deleteSelectedCanvasObjects(notification: NSNotification){
        
        guard isDeleteKeyPressedHere(notification) else { return }
        
        var numConnectionsToDelete = 0
        for childController in children {
            if let childController = childController as? ArrowViewController,
               childController.viewSelected == true {
                numConnectionsToDelete = numConnectionsToDelete + 1
            }
        }
        
        if numConnectionsToDelete > 0 {
            let alert = NSAlert()
            if numConnectionsToDelete > 1 {
                alert.messageText = "Warning: Removing connections between tools"
                alert.informativeText = "Removing connections can lead to loss of information in downstream tools"
            } else {
                alert.messageText = "Warning: Removing a connection between tools"
                alert.informativeText = "Removing a connection can lead to loss of information in downstream tools"
            }
            
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            
            let result = alert.runModal()
            switch result {
            case NSApplication.ModalResponse.alertFirstButtonReturn:
                deleteSelectedCanvasObjects()
            default: break
            }
        }  else { deleteSelectedCanvasObjects() }
    }
    
//    MARK: -- Adding objects to Canvas
    
    func addLoopView(loop: Loop) {
        guard let canvasLoopViewController = resizableObjectViewController() else { return }
        canvasLoopViewController.tool = loop
        addChild(canvasLoopViewController)
        if let bottomMostNode = self.bottomMostNonResizableObject {
            canvasView.addSubview(canvasLoopViewController.view, positioned: .below, relativeTo: bottomMostNode.view)
        } else {
            canvasView.addSubview(canvasLoopViewController.view)
        }
        topMostLoop = canvasLoopViewController
        canvasLoopViewController.checkForLoopInclusion()
    }
    
    func setUpArrowViewController(connection: Connection) -> ArrowViewController {
        return ArrowViewController(connection: connection, frame: canvasView.bounds)
    }
    
    
    func addArrowView(connection: Connection) {
        let arrowController = setUpArrowViewController(connection: connection)
        addChild(arrowController)
        if let topMostLoop = topMostLoop {
            canvasView.addSubview(arrowController.view, positioned: .above, relativeTo: topMostLoop.view)
        } else {
            canvasView.addSubview(arrowController.view, positioned: .below, relativeTo: bottomMostNonResizableObject?.view)
        }
        bottomMostNonResizableObject = arrowController
    }
    
    
    func addToolView(tool: ToolObject) {
        guard let viewController = toolViewController() else { return }
        viewController.tool = tool
        addChild(viewController)
        if let bottomMostNode = self.bottomMostNonResizableObject {
            canvasView.addSubview(viewController.view, positioned: .above, relativeTo: bottomMostNode.view)
        } else {
            bottomMostNonResizableObject = viewController
            if let topMostLoop = topMostLoop {
                canvasView.addSubview(viewController.view, positioned: .above, relativeTo: topMostLoop.view)
            } else {
                canvasView.addSubview(viewController.view)
            }
        }
        
        viewController.checkForLoopInclusion()
    }
    
    func toolViewController() -> CanvasObjectViewController? {
        return nil
    }
    
    func resizableObjectViewController() -> ResizableCanvasObjectViewController? {
        return nil
    }
 
    // MARK: -- Key Events
    
    override func keyDown(with event: NSEvent) {
          if event.charactersIgnoringModifiers == String(Character(UnicodeScalar(NSDeleteCharacter)!)) {
              NotificationCenter.default.post(name: .didSelectDeleteKey, object: self)
          }
      }

    
    // MARK: -- Magnification
    
    @IBAction func magnify(_ sender: NSPopUpButton) {
           switch sender.indexOfSelectedItem {
           case 1:
               scrollView.magnification = 0.375
               sender.setTitle("25%")
           case 2:
               scrollView.magnification = 0.75
               sender.setTitle("50%")
           case 3:
               scrollView.magnification = 1.125
               sender.setTitle("75%")
           case 4:
               scrollView.magnification = 1.5
               sender.setTitle("100%")
           case 5:
               scrollView.magnification = 1.875
               sender.setTitle("125%")
           case 6:
               scrollView.magnification = 2.25
               sender.setTitle("150%")
           case 7:
               scrollView.magnification = 3.0
               sender.setTitle("200%")
           case 8:
               scrollView.magnification = 4.5
               sender.setTitle("300%")
           case 9:
               scrollView.magnification = 6.0
               sender.setTitle("400%")
           default:
               print("Switch case error!")
           }
       }
    
    @objc func didChangeMagnification(_ notification: Notification){
              NotificationCenter.default.post(name: .didChangeMagnification,
                                              object: self,
                                              userInfo: ["magnification": Float(scrollView.magnification)])
          }
    
}

// MARK: - GenericCanvasViewDelegate

extension GenericCanvasViewController: GenericCanvasViewDelegate {
   
    func isMouseDownOnArrowView(event: NSEvent, point: NSPoint) -> Bool {
        for childController in children {
            if childController.isKind(of: ArrowViewController.self){
                let arrowViewController = childController as! ArrowViewController
                let arrowView = ((arrowViewController.view) as! ArrowView)
                if arrowView.clickAreaContains(point: point) {
                    arrowView.mouseDown(with: event)
                    return true
                }
            }
        }
        return false
    }
   
    func selectContentView(width: CGFloat) {
        NSColor.lightGray.set()
        let path = NSBezierPath(rect: scrollView.documentVisibleRect)
        path.lineWidth = width
        path.stroke()
    }

     func mouseDownOnCanvasView() {
           takenByBox.removeAll()
           for childController in children {
               if childController.isKind(of: CanvasObjectViewController.self){
                   if (childController as! CanvasObjectViewController).viewSelected {
                       (childController as! CanvasObjectViewController).viewSelected = false
                   }
               }
           }
       }
 
    /// Select what a box dragged on the canvas touches, and no more: an object the box has taken
    /// and then moved off is let go again.
    func selectBySelectionBox(selectedArea: NSRect) {
        for childController in children {
            guard let canvasObject = childController as? CanvasObjectViewController else { continue }
            let identifier = ObjectIdentifier(canvasObject)
            if canvasObject.isTouched(by: selectedArea) {
                if !canvasObject.viewSelected {
                    canvasObject.isPartOfMultipleSelection = true
                    canvasObject.viewSelected = true
                    takenByBox.insert(identifier)
                }
            } else if takenByBox.contains(identifier) {
                canvasObject.viewSelected = false
                takenByBox.remove(identifier)
            }
        }
    }
    
    
    
    
}

extension GenericCanvasViewController: LoopControllerDelegate {
    
    func activeIndices() -> [String] {
        var activeIndices = [String]()
        for i in activeLoopIndices {
            activeIndices.append(loopIndices[i])
        }
        return activeIndices
    }
    
    func allIndices() -> [String] {
        return loopIndices
    }
}
    
