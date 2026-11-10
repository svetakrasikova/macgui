//
//  ModelPaletteItemController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/6/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ModelPaletteItemController: NSViewController {
    
    @IBOutlet weak var nameTextField: NSTextField!
    
    @objc dynamic weak var modelNode: ModelNode?
    
    private var observers = [NSKeyValueObservation]()
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setUpTitle()
    }
    
    weak var delegate: ModelVariableControllerDelegate?
   
    
    func setUpTitle() {
        if let name = modelNode?.parameterName {
            self.title = name
            nameTextField.stringValue = name
        }
        addNodeNameChangeObservation()
    }
    
    func addNodeNameChangeObservation() {
        if let model = self.modelNode {
            observers = [
                model.observe(\ModelNode.parameterName, options: [.old, .new]) {(_, change) in
                    if let newTitle = change.newValue {
                        self.title = newTitle
                        self.view.needsDisplay = true
                    }
                }
            ]
        }
    }
    
    // MARK: - Changes: Done, or Discard and Save

    /// What the node held when its editor was opened.
    private var valuesWhenOpened: (name: String?, constant: Any?, distribution: Distribution?, parameters: [Any], observed: Any?)?
    
    private(set) lazy var changeTracker = EditorChangeTracker(
        controller: self,
        differsFromSnapshot: { [weak self] in self?.hasChanges ?? false },
        apply: { [weak self] in self?.applyPendingChanges() ?? true },
        restore: { [weak self] in self?.restoreRememberedValues() })
    
    /// Remember the state of the node, to compare with and to return to.
    func rememberValues() {
        guard let node = modelNode else { return }
        valuesWhenOpened = (node.parameterName, node.constantValue, node.distribution, node.distributionParameters, node.observedValue)
    }
    
    /// Put the node back as it was when the editor was opened.
    func restoreRememberedValues() {
        guard let node = modelNode, let saved = valuesWhenOpened else { return }
        node.parameterName = saved.name
        node.constantValue = saved.constant
        node.distribution = saved.distribution
        node.distributionParameters = saved.parameters
        node.observedValue = saved.observed
    }
    
    /// Whether the node itself differs from what it held when the editor was opened.
    var nodeDiffersFromSnapshot: Bool {
        guard let node = modelNode, let saved = valuesWhenOpened else { return false }
        if node.parameterName != saved.name { return true }
        if !EditorChangeTracker.same(node.constantValue, saved.constant) { return true }
        if node.distribution !== saved.distribution && node.distribution?.name != saved.distribution?.name { return true }
        if !EditorChangeTracker.same(node.observedValue, saved.observed) { return true }
        if node.distributionParameters.count != saved.parameters.count { return true }
        return zip(node.distributionParameters, saved.parameters).contains { !EditorChangeTracker.same($0, $1) }
    }
    
    /// Whether the editor shows something that has not been put on the node
    /// yet (a choice in a menu, values typed into a field). Editors with such
    /// controls say so here.
    var hasPendingEdits: Bool {
        guard let node = modelNode, isViewLoaded else { return false }
        return nameTextField.stringValue != (node.parameterName ?? "")
    }
    
    /// Whether there is anything to save or discard.
    var hasChanges: Bool {
        return nodeDiffersFromSnapshot || hasPendingEdits
    }
    
    /// Put what the editor shows on the node. Returns false, having said why, if it cannot be.
    func applyPendingChanges() -> Bool {
        return true
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        rememberValues()
        changeTracker.begin(saveAction: #selector(saveClicked(_:)), discardActions: [#selector(cancelClicked(_:))])
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: 450, height: fittingSize.height)
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        changeTracker.attachToWindow()
    }
    
    override func viewWillDisappear() {
        super.viewWillDisappear()
        changeTracker.end()
    }
    
    /// Save, or Done when there is nothing to save.
    @IBAction func saveClicked(_ sender: NSButton) {
        changeTracker.saveOrDone(sender)
    }
    
    /// Discard: the node goes back to what it was when the editor was opened.
    @IBAction func cancelClicked(_ sender: NSButton) {
        changeTracker.discard(sender)
    }
    
    override func cancelOperation(_ sender: Any?) {
        changeTracker.escape()
    }
}
