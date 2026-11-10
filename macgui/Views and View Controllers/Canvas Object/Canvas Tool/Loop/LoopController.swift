//
//  LoopController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/21/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

@objcMembers

class LoopController: NSViewController {
    
    weak var loop: Loop?
    weak var delegate: LoopControllerDelegate?
    
    @IBOutlet weak var indexPopup: NSPopUpButton!
    
    override func viewDidLoad() {
        super.viewDidLoad()
        self.title = "Loop Controller"
        setUpIndexPopup()
    }
    
    
    func setUpIndexPopup() {
        indexPopup.removeAllItems()
        indexPopup.addItems(withTitles: delegate?.allIndices() ?? [])
        setDataForIndexpopup()
    }
    
    func setDataForIndexpopup() {
        guard let delegate = self.delegate else { return }
        let all = delegate.allIndices()
        let active = delegate.activeIndices()
        if let index = loop?.index, let loopIndex = all.firstIndex(of: index) {
            indexPopup.selectItem(at: loopIndex)
            for title in active {
                indexPopup.item(withTitle: title)?.isEnabled = title != index ? false : true
            }
        }
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: fittingSize.width, height: fittingSize.height)
        setDataForIndexpopup()
        rememberValues()
        // the Cancel button of these editors only closed the window
        changeTracker.begin(saveAction: #selector(saveClicked(_:)), discardActions: [NSSelectorFromString("dismissController:"), #selector(cancelClicked(_:))])
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        changeTracker.attachToWindow()
    }
    
    override func viewWillDisappear() {
        super.viewWillDisappear()
        changeTracker.end()
    }
    
    // MARK: - Changes: Done, or Discard and Save
    
    /// What the loop held when its editor was opened. The controls of the
    /// editor change the loop as they are used; Discard puts this back.
    private var valuesWhenOpened: (index: String, upperRange: Int, rangeType: Int, assignedMatrix: DataMatrix?, numBranchesFunc: Int)?
    
    private(set) lazy var changeTracker = EditorChangeTracker(
        controller: self,
        differsFromSnapshot: { [weak self] in self?.hasChanges ?? false },
        apply: { true },
        restore: { [weak self] in self?.restoreRememberedValues() })
    
    func rememberValues() {
        guard let loop = loop else { return }
        let plate = loop as? Plate
        valuesWhenOpened = (loop.index, loop.upperRange, plate?.rangeType ?? 0, plate?.assignedMatrix, plate?.numBranchesFunc ?? 0)
    }
    
    func restoreRememberedValues() {
        guard let loop = loop, let saved = valuesWhenOpened else { return }
        if let plate = loop as? Plate {
            // the kind of range first: changing it resets the range itself
            plate.rangeType = saved.rangeType
            plate.assignedMatrix = saved.assignedMatrix
            plate.numBranchesFunc = saved.numBranchesFunc
        }
        loop.upperRange = saved.upperRange
        loop.index = saved.index
    }
    
    var hasChanges: Bool {
        guard let loop = loop, let saved = valuesWhenOpened else { return false }
        if loop.index != saved.index || loop.upperRange != saved.upperRange { return true }
        if let plate = loop as? Plate {
            return plate.rangeType != saved.rangeType || plate.assignedMatrix !== saved.assignedMatrix || plate.numBranchesFunc != saved.numBranchesFunc
        }
        return false
    }
    
    /// Save, or Done when there is nothing to save.
    @IBAction func saveClicked(_ sender: NSButton) {
        changeTracker.saveOrDone(sender)
    }
    
    /// Discard: the loop goes back to what it was when the editor was opened.
    @IBAction func cancelClicked(_ sender: NSButton) {
        changeTracker.discard(sender)
    }
    
    override func cancelOperation(_ sender: Any?) {
        changeTracker.escape()
    }
}

protocol LoopControllerDelegate: AnyObject {
    func activeIndices() -> [String]
    func allIndices() -> [String]
}
