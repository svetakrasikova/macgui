//
//  MovingCanvasObjectView.swift
//  macgui
//
//  Created by Svetlana Krasikova on 3/3/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class MovingCanvasObjectView: CanvasObjectView {

    
    var firstMouseDownPoint: NSPoint?
    
    var isMouseDragged = false
    var isMouseDown = false
    
//   MARK: - Mouse and Key Events
    
    /// What is done about the selection when the mouse comes up without a drag. A press on an
    /// object that is selected leaves the selection as it is, so that a drag moves all of the
    /// selected objects; a click without a drag then does what the press would have done.
    private enum AfterClick { case nothing, selectAlone, deselect }
    private var afterClick = AfterClick.nothing

    /// The other selected objects of the canvas that can be moved: they go with this one in a drag.
    var selectedCompanions: [MovingCanvasObjectView] {
        guard isSelected, let canvas = superview else { return [] }
        return canvas.subviews.compactMap { $0 as? MovingCanvasObjectView }.filter { $0 !== self && $0.isSelected }
    }

    /// Whether the drag that is going on moves this object (it does not when a loop or a plate
    /// is being resized).
    var isMovingDrag: Bool { return true }

    override func mouseDown(with event: NSEvent) {
        let addsToSelection = !event.modifierFlags.intersection([.shift, .command]).isEmpty
        afterClick = .nothing
        if isSelected && addsToSelection {
            afterClick = .deselect
        } else if isSelected && !selectedCompanions.isEmpty {
            afterClick = .selectAlone
        } else {
            super.mouseDown(with: event)
        }
        firstMouseDownPoint = (self.window?.contentView?.convert(event.locationInWindow, to: self))!
        isMouseDown = true

    }
    
    override func resetCursorRects() {
        super.resetCursorRects()
        if isMouseDragged {
            addCursorRect(self.visibleRect, cursor: NSCursor.closedHand)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        isMouseDragged = true
        if let newPoint = self.window?.contentView?.convert(event.locationInWindow, to: self), let firstMouseDownPoint = firstMouseDownPoint, let canvas = self.superview as? GenericCanvasView{
            let offset = NSPoint(x: newPoint.x - firstMouseDownPoint.x, y: newPoint.y - firstMouseDownPoint.y)
            move(by: offset, on: canvas)
        }
        self.autoscroll(with: event)
        window?.invalidateCursorRects(for: self)
    }

    /// Moves the object, and the other selected objects with it, by the same amount. They stay
    /// on the canvas: when one of them is at an edge, none goes further that way, so that they
    /// keep their places with respect to one another.
    func move(by offset: NSPoint, on canvas: GenericCanvasView) {
        let moved = [self] + selectedCompanions
        let dimension = canvas.canvasObjectDimension ?? 50.0
        var low = NSPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        var high = NSPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude)
        for view in moved {
            let origin = view.frame.origin
            low.x = max(low.x, -origin.x)
            low.y = max(low.y, -origin.y)
            high.x = min(high.x, canvas.frame.width - dimension - origin.x)
            high.y = min(high.y, canvas.frame.height - dimension - origin.y)
        }
        var step = offset
        if low.x <= high.x { step.x = min(max(step.x, low.x), high.x) } else { step.x = 0 }
        if low.y <= high.y { step.y = min(max(step.y, low.y), high.y) } else { step.y = 0 }
        for view in moved {
            view.setFrameOrigin(NSPoint(x: view.frame.origin.x + step.x, y: view.frame.origin.y + step.y))
            view.delegate?.updateFrame()
        }
    }
      
      override func mouseUp(with event: NSEvent) {
        let wasDragged = isMouseDragged
        let movedWithThis = wasDragged && isMovingDrag ? selectedCompanions : []
        isMouseDragged = false
        isMouseDown = false
        window?.invalidateCursorRects(for: self)
        delegate?.updateFrame()
        // the objects that were moved with this one may have gone into a loop or out of one
        for view in movedWithThis {
            view.delegate?.updateFrame()
            view.delegate?.checkForLoopInclusion()
        }
        if !wasDragged {
            switch afterClick {
            case .selectAlone: delegate?.setObjectViewSelected(flag: false)
            case .deselect: delegate?.viewSelected = false
            case .nothing: break
            }
        }
        afterClick = .nothing
      }
      
      override func viewDidEndLiveResize() {
          super.viewDidEndLiveResize()
          delegate?.updateFrame()
      }
    
    override func updateTrackingAreas() {
        let trackingArea = NSTrackingArea(rect: bounds,
                                          options: [NSTrackingArea.Options.activeInKeyWindow,
                                                    NSTrackingArea.Options.mouseEnteredAndExited],
                                          owner: self,
                                          userInfo: nil)
        addTrackingArea(trackingArea)
    }
}

//   MARK: - CanvasObjectViewDelegate Protocol

protocol CanvasObjectViewDelegate: AnyObject {
    func setObjectViewSelected(flag: Bool)
    func updateFrame()
}
