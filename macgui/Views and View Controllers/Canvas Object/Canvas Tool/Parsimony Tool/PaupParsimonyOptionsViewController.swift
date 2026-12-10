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

    // A step matrix is used with DNA data only: its rows and columns are the four bases. While
    // the tool has no DNA data (other data, or none connected yet) the menu cannot be changed,
    // the costs are not shown, and the label says why.

    /// Whether a step matrix can be used. Set from the data of the tool when the page is shown.
    private(set) var dataIsDNA = true

    static let stepMatrixLabel = "Allow for step matrix:"
    static let stepMatrixLabelWithoutDNA = "Step matrix (DNA data only):"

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

    private func hidesGrid(_ options: PaupOptions) -> Bool {
        return !dataIsDNA || options.psStepMatrix == PaupOptions.PSStepMatrix.no.rawValue
    }

    /// Set the menu and its label by the data of the tool. (`isDNA` is given by a test; in the
    /// window it is asked of the tool. A page that is in no window of a tool is left as it is.)
    func showWhetherAStepMatrixCanBeUsed(isDNA: Bool? = nil) {
        guard let isDNA = isDNA ?? paupToolOfWindow?.dataIsDNA else { return }
        dataIsDNA = isDNA
        stepMatrixPopUp?.isEnabled = isDNA
        stepMatrixLabel?.stringValue = isDNA ? PaupParsimonyOptionsViewController.stepMatrixLabel : PaupParsimonyOptionsViewController.stepMatrixLabelWithoutDNA
        if let options = options { toggleGrid(hide: hidesGrid(options)) }
    }
    
    @IBAction func stepMatrixToggle(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 0: toggleGrid(hide: true)
        case 1: toggleGrid(hide: !dataIsDNA)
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



