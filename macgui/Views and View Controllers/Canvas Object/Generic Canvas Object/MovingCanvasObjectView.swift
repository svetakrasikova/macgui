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
        lastDragEvent = event
        followMouse(of: event)
        startScrollingWhileHeld()
        window?.invalidateCursorRects(for: self)
    }

    /// Puts the object where the mouse of a drag is, and scrolls the canvas when the mouse is
    /// outside what is seen of it.
    private func followMouse(of event: NSEvent) {
        if let newPoint = self.window?.contentView?.convert(event.locationInWindow, to: self), let firstMouseDownPoint = firstMouseDownPoint, let canvas = self.superview as? GenericCanvasView{
            let offset = NSPoint(x: newPoint.x - firstMouseDownPoint.x, y: newPoint.y - firstMouseDownPoint.y)
            move(by: offset, on: canvas)
        }
        if self.autoscroll(with: event) {
            (self.superview as? GenericCanvasView)?.delegate?.userScrolledCanvas()
        }
    }

    /// The last event of the drag that is going on, and the timer that keeps the canvas
    /// scrolling while the mouse is held still outside what is seen of the canvas. (Without
    /// it the canvas would scroll only while the mouse moves.)
    private var lastDragEvent: NSEvent?
    private var scrollTimer: Timer?

    private func startScrollingWhileHeld() {
        guard scrollTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self, self.isMouseDragged, self.isMovingDrag, let event = self.lastDragEvent,
                  let canvas = self.superview as? GenericCanvasView else { return }
            let mouse = canvas.convert(event.locationInWindow, from: nil)
            if !canvas.visibleRect.contains(mouse) { self.followMouse(of: event) }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrollTimer = timer
    }

    private func stopScrollingWhileHeld() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        lastDragEvent = nil
    }

    /// Moves the object, and the other selected objects with it, by the same amount. They can
    /// go past what is seen of the canvas, which is made larger for them, as far as the largest
    /// canvas there can be. When one of them is at an edge of that, none goes further that way,
    /// so that they keep their places with respect to one another.
    func move(by offset: NSPoint, on canvas: GenericCanvasView) {
        let moved = [self] + selectedCompanions
        let limit = canvas.largestSize
        var low = NSPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        var high = NSPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude)
        for view in moved {
            let origin = view.frame.origin
            low.x = max(low.x, -origin.x)
            low.y = max(low.y, -origin.y)
            high.x = min(high.x, limit.width - view.frame.width - origin.x)
            high.y = min(high.y, limit.height - view.frame.height - origin.y)
        }
        var step = offset
        // with Snap to Grid, the object that is dragged goes to the nearest place on the grid
        // (the others that are selected go with it by as much, and keep their places with respect to it)
        if canvas.snapsObjectsToGrid {
            let snapped = GenericCanvasView.snappedToGrid(NSPoint(x: frame.origin.x + offset.x, y: frame.origin.y + offset.y))
            step = NSPoint(x: snapped.x - frame.origin.x, y: snapped.y - frame.origin.y)
        }
        if low.x <= high.x { step.x = min(max(step.x, low.x), high.x) } else { step.x = 0 }
        if low.y <= high.y { step.y = min(max(step.y, low.y), high.y) } else { step.y = 0 }
        for view in moved {
            view.setFrameOrigin(NSPoint(x: view.frame.origin.x + step.x, y: view.frame.origin.y + step.y))
            view.delegate?.updateFrame()
        }
        // the sheet of the canvas covers everything on it
        canvas.delegate?.fitCanvasToVisibleArea()
    }
      
      override func mouseUp(with event: NSEvent) {
        stopScrollingWhileHeld()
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
