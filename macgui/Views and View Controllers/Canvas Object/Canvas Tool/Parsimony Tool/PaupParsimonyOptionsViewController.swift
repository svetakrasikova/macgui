//
//  PaupParsimonyOptionsViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 1/6/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class PaupParsimonyOptionsViewController: NSViewController {
    
    @objc dynamic var options: PaupOptions?
    
    
    @IBOutlet var OptionsBox: NSBox!
    @IBOutlet var StepMatrixGrid: NSGridView!
    @IBOutlet var StepMatrixTopConstraint: NSLayoutConstraint!
    
    var BoxHeightConstraint = NSLayoutConstraint()

    
    override func viewDidLoad() {
        super.viewDidLoad()
        PaupOptions.addCriterionToolTips(in: view)
        StepMatrixGrid.toolTip = PaupOptions.criterionToolTips["psStepMatrixVal"]
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let windowController = view.window?.windowController as? TablessWindowController,  let parsimonyTool = windowController.tool as? Parsimony {
            self.options = parsimonyTool.options
            
        }
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        // (before the page is seen, so that it never shows settings that are not the tool's)
        if options == nil { options = paupToolOfWindow?.options }
        showWhetherAStepMatrixCanBeUsed()
        if let options = options { toggleGrid(hide: hidesGrid(options)) }
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: 450, height: fittingSize.height)
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        showWhetherAStepMatrixCanBeUsed()
        if let options = self.options {
            toggleGrid(hide: hidesGrid(options))
        }
        
    }

    // A step matrix is used with DNA or RNA data only: its rows and columns are the four bases.
    // While the tool has no such data (other data, or none connected yet) the menu cannot be
    // changed, the costs are not shown, and the label says why.

    /// Whether a step matrix can be used. Set from the data of the tool when the page is shown.
    private(set) var dataHasFourBases = true

    static let stepMatrixLabel = "Allow for step matrix:"
    static let stepMatrixLabelWithoutBases = "Step matrix (DNA or RNA data only):"

    /// The menu that turns the step matrix on and off.
    var stepMatrixPopUp: NSPopUpButton? {
        func popUp(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton, button.action == #selector(stepMatrixToggle(_:)) { return button }
            return view.subviews.lazy.compactMap { popUp(in: $0) }.first
        }
        return isViewLoaded ? popUp(in: view) : nil
    }

    /// The label beside the menu.
    var stepMatrixLabel: NSTextField? {
        return stepMatrixPopUp?.superview?.subviews.compactMap { $0 as? NSTextField }.first
    }

    /// The labels of the fourth base, at the head of its row and of its column: T, or U for RNA.
    var fourthBaseLabels: [NSTextField] {
        guard isViewLoaded else { return [] }
        return StepMatrixGrid.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isEditable && ["T", "U"].contains($0.stringValue) }
    }

    private func hidesGrid(_ options: PaupOptions) -> Bool {
        return !dataHasFourBases || options.psStepMatrix == PaupOptions.PSStepMatrix.no.rawValue
    }

    /// Set the menu, its label and the names of the bases by the data of the tool. (`hasBases`
    /// and `isRNA` are given by a test; in the window they are asked of the tool. A page that
    /// is in no window of a tool is left as it is.)
    func showWhetherAStepMatrixCanBeUsed(hasBases: Bool? = nil, isRNA: Bool? = nil) {
        let tool = paupToolOfWindow
        guard let hasBases = hasBases ?? tool?.dataHasFourBases else { return }
        dataHasFourBases = hasBases
        stepMatrixPopUp?.isEnabled = hasBases
        stepMatrixLabel?.stringValue = hasBases ? PaupParsimonyOptionsViewController.stepMatrixLabel : PaupParsimonyOptionsViewController.stepMatrixLabelWithoutBases
        let fourth = (isRNA ?? tool?.dataIsRNA ?? false) ? "U" : "T"
        for label in fourthBaseLabels { label.stringValue = fourth }
        if let options = options { toggleGrid(hide: hidesGrid(options)) }
    }

    @IBAction func stepMatrixToggle(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 0: toggleGrid(hide: true)
        case 1: toggleGrid(hide: !dataHasFourBases)
        default: break
        }
    }
    
    func toggleGrid(hide: Bool){
        StepMatrixGrid.isHidden = hide
        StepMatrixTopConstraint.constant = hide ? 0 : 15
        addHeightConstraintToBox()
    }
    
    func addHeightConstraintToBox() {
        
        OptionsBox.removeConstraint(BoxHeightConstraint)
        BoxHeightConstraint    = NSLayoutConstraint(item: OptionsBox as Any,
                                                    attribute: NSLayoutConstraint.Attribute.height,
                                                    relatedBy: NSLayoutConstraint.Relation.equal,
                                                    toItem: nil,
                                                    attribute: NSLayoutConstraint.Attribute.notAnAttribute,
                                                    multiplier: 1,
                                                    constant: OptionsBox.fittingSize.height)
        OptionsBox.addConstraint(BoxHeightConstraint)
    }
    
    
}



