//
//  CanvasLoopViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/8/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class CanvasLoopViewController: ResizableCanvasObjectViewController {
   
    lazy var loopController: LoopController = {
        let loopController = NSStoryboard.loadVC(StoryBoardName.loopController) as! LoopController
        if let loop = self.tool as? Loop {
            loopController.loop = loop
        }
        if let canvasVC = self.parent as? GenericCanvasViewController {
            loopController.delegate = canvasVC
        }
        return loopController
    }()
  
    override func loadView() {
        if let loop = self.tool as? Loop {
            view = CanvasLoopView(frame: loop.frameOnCanvas)
        }
        
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setPopOver()
    }
    
    override func viewWillDisappear() {
        endEditingCount(commit: true)
        closePopover()
        invalidatePopoverTimers()
    }
    
    override func  setBackgroundColor() {
        guard let view = view as? CanvasLoopView else { return }
        let preferencesManager = (NSApp.delegate as! AppDelegate).preferencesManager
        view.backgroundColor = preferencesManager.canvasLoopBackgroundColor?.withAlphaComponent(0.2)
        
    }
    
    override func actionButtonClicked(_ button: ActionButton) {
        endEditingCount(commit: true)
        self.presentAsModalWindow(loopController)
    }

    // MARK: - The pass a run is on

    private var runStateObserver: NSObjectProtocol?

    override func observeLabelChange() {
        super.observeLabelChange()
        runStateObserver = NotificationCenter.default.addObserver(forName: .loopRunStateDidChange, object: tool, queue: .main) { [weak self] _ in
            self?.view.needsDisplay = true
        }
    }

    deinit {
        if let observer = runStateObserver { NotificationCenter.default.removeObserver(observer) }
    }

    /// The range of the loop, or, during a run, the pass it is on.
    override func setLabelText() {
        guard let range = upperRangeString() else { return }
        let label = loop.canvasLabel(range: range)
        resizableView.labelText = label.text
        resizableView.labelItalicIndices = [label.italic]
        // (in the same type as the range: the size, the weight and the colour)
        resizableView.labelColor = NSColor.black
        resizableView.labelIsBold = false
        resizableView.progress = loop.runProgress.map { CGFloat($0) }
    }

    // MARK: - Typing the count in the label

    private var countField: NSTextField?

    /// A click on the label lets the number of passes be typed there. Not during a run.
    override func labelClicked() {
        guard countField == nil, !isRunning, let label = resizableView.labelFrame else { return }
        let width = max(label.width, 26)
        let field = NSTextField(frame: NSRect(x: label.maxX - width, y: label.minY - 1, width: width, height: label.height + 2))
        field.font = resizableView.labelFont
        field.integerValue = loop.upperRange
        field.alignment = .right
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.white
        field.textColor = NSColor.black
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.toolTip = "The number of passes through the loop"
        field.delegate = self
        view.addSubview(field)
        countField = field
        resizableView.hidesLabel = true
        view.needsDisplay = true
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// Whether the analysis of the loop is being run.
    private var isRunning: Bool {
        guard let analysis = tool?.analysisIfStillThere else { return false }
        return AnalysisRunner.runningAnalysis === analysis
    }

    /// The number of passes that a text gives, if it gives one: a whole number, 1 or more.
    static func count(from text: String) -> Int? {
        guard let count = Int(text.trimmingCharacters(in: .whitespaces)), count >= 1 else { return nil }
        return count
    }

    /// Take the field away, and with `commit` give the loop the count that was typed.
    func endEditingCount(commit: Bool) {
        guard let field = countField else { return }
        countField = nil
        if commit, !isRunning {
            if let count = CanvasLoopViewController.count(from: field.stringValue) {
                if count != loop.upperRange { loop.upperRange = count }
            } else {
                NSSound.beep()
            }
        }
        field.delegate = nil
        let hadFocus = field.currentEditor() != nil
        field.removeFromSuperview()
        resizableView.hidesLabel = false
        view.needsDisplay = true
        if hadFocus { view.window?.makeFirstResponder(view) }
    }
    
    
}

extension CanvasLoopViewController: NSTextFieldDelegate {

    /// Return, Tab or a click elsewhere takes the count that was typed.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard (notification.object as? NSTextField) === countField else { return }
        // (after this turn of the run loop: the field is still ending its editing)
        DispatchQueue.main.async { [weak self] in self?.endEditingCount(commit: true) }
    }

    /// Escape leaves the count as it was.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endEditingCount(commit: false)
            return true
        }
        return false
    }
}
