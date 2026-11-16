//
//  ResizableCanvasObjectViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/12/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ResizableCanvasObjectViewController: CanvasObjectViewController, ActionButtonDelegate {
    
    var actionButton: ActionButton?
    
    var resizableView: ResizableCanvasObjectView { return self.view as! ResizableCanvasObjectView}
    
    var loop: Loop { return self.tool as! Loop }
    
    var observers = [NSKeyValueObservation]()
    
   func observeLabelChange(){
        
        if let loop = tool as? Loop {
            
            self.observers = [
                loop.observe(\Loop.upperRange, options: [.initial]) {_,_  in
                    self.view.self.needsDisplay = true },
                loop.observe(\Loop.index, options: [.initial]) {_,_  in
                    self.view.self.needsDisplay = true },
            ]
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.unregisterDraggedTypes()
        view.wantsLayer = true
        if let backgroundColor = resizableView.backgroundColor {
            resizableView.drawLayerContents(fillcolor: backgroundColor, strokeColor: NSColor.systemGray, dash: false, anchors: false)
        }
        setUp()
        observeLabelChange()
    }
    
    func setUp() {
        setBackgroundColor()
        setLabel()
        addActionButton()
    }

    
   
    
//    MARK: -- Background and Label
    
    func  setBackgroundColor() {}
    
    func setLabel() {
        setLabelText()
        setLabelFrameOrigin()
    }
    
    func setLabelText() {
        guard let upperRange = upperRangeString() else { return }
        resizableView.labelText = "\(loop.index) \(Symbol.element.rawValue) \(upperRange)"
    }

    /// Open the editor of the loop: what its information button does.
    func openEditor() {
        guard let button = actionButton else { return }
        actionButtonClicked(button)
    }

    /// The label was clicked. A loop of the analysis lets its count be typed there.
    func labelClicked() {}
    
    func upperRangeString() -> String? {
        let range: String = loop.upperRange == 1 ?
            "\(loop.upperRange)" : "(1,...,\(loop.upperRange))"
        return range
    }
    
    
    func setLabelFrameOrigin() {
        guard let attributedString = resizableView.attributedLabel else { return }
        let frame = attributedString.boundingRect(with: NSMakeSize(1e10, 1e10), options: [.usesLineFragmentOrigin], context: nil)
        let origin = NSPoint(x: resizableView.insetFrame.maxX - frame.width - 2.0, y: resizableView.insetFrame.minY + 2.0 )
        resizableView.labelFrame = frame
        resizableView.labelFrame?.origin = origin
        
    }
    
//    MARK: -- Action Button
    
    func addActionButton(){
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        guard let fillColor = view.backgroundColor else { return }
        let infoButton = ActionButton()
        // a little larger than the buttons of a tool, and shown whether or not the pointer is over it
        let buttonWidth: CGFloat = 10.0
        let buttonHeight: CGFloat = 10.0
        infoButton.isAlwaysVisible = true
        infoButton.toolTip = "Edit the loop"
        if fillColor.isLight() ?? true { infoButton.labelColor = NSColor.black }
        infoButton.frame = CGRect(origin: .zero, size: CGSize(width: buttonWidth, height: buttonHeight))
        infoButton.tag = 0
        infoButton.isTransparent = true
        infoButton.setButtonType(.momentaryPushIn)
        self.view.addSubview(infoButton)
        infoButton.delegate = self
        actionButton = infoButton
        setActionButtonOrigin()
        actionButton?.needsLayout = true
    }
    
    func updateActionButton() {
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        guard let fillColor = view.backgroundColor else { return }
        if let button = self.actionButton {
            if fillColor.isLight() ?? true {
                button.labelColor = NSColor.black
            } else {
                button.labelColor = NSColor.white
            }
            setActionButtonOrigin()
            if button.superview !== view { view.addSubview(button) }
            button.needsLayout = true
        }
    }
    
    func setActionButtonOrigin() {
        guard let button = self.actionButton else { return }
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        let width = button.frame.width
        let height = button.frame.height
        button.frame.origin = CGPoint(x: view.insetFrame.maxX - width - 2.0, y: view.insetFrame.maxY - height - 2.0)
    }
    
    func addActionButtonView() {
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        guard let fillColor = view.backgroundColor else { return }
        if let button = self.actionButton {
            if fillColor.isLight() ?? true {
                button.labelColor = NSColor.black
            } else {
                button.labelColor = NSColor.white
            }
            view.addSubview(button)
            button.needsLayout = true
        }
    }
    
    func actionButtonClicked(_ button: ActionButton) {
        
    }
    
    // MARK: -- Key Events
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        if !view.isMouseDown {
            actionButton?.mouseEntered(with: event)
        }
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard let view = self.view as? ResizableCanvasObjectView else { return }
        if !view.isMouseDown {
            actionButton?.mouseExited(with: event)
        }
       
    }
    
    
//    MARK: -- Inclusion
    
    override func checkForLoopInclusion(){
        guard let loop = self.tool as? Loop else { return }
        guard let canvasVC = self.parent as? GenericCanvasViewController else { return }
        let loopViewControllers = canvasVC.children.filter {$0.isKind(of: ResizableCanvasObjectViewController.self) && $0 !== self} as! [ResizableCanvasObjectViewController]
        if let smallestOuterLoop = findSmallestOuterLoopFrom(loopViewControllers) {
            loop.updateOuterLoop(smallestOuterLoop.tool as? Loop)
        } else {
            loop.updateOuterLoop(nil)
        }
        // Placing, moving or resizing a loop can take nodes in as well as leave
        // them behind, so every node on the canvas is checked, not only the
        // ones that were inside before.
        for child in canvasVC.children {
            guard let toolVC = child as? CanvasObjectViewController, !(toolVC is ResizableCanvasObjectViewController) else { continue }
            guard toolVC.tool is Connectable else { continue }
            toolVC.checkForLoopInclusion()
        }
    }

}
