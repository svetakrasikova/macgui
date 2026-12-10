//
//  PaupDistanceOptionsViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 1/6/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class PaupDistanceOptionsViewController: NSViewController {
    
    @objc dynamic var options: PaupOptions?
    
    @IBOutlet var DistanceOptionsBox: NSBox!
    @IBOutlet var Shape: NSStackView!
    @IBOutlet var RemoveFreq: NSStackView!
    @IBOutlet var EstimFreq: NSStackView!
    
    @IBOutlet var ShapeTopConstraint: NSLayoutConstraint!
    @IBOutlet var RemoveFreqTopConstraint: NSLayoutConstraint!
    @IBOutlet var EstimFreqTopConstraint: NSLayoutConstraint!
    
    var BoxHeightConstraint = NSLayoutConstraint()
    
    var isDistanceWithoutShape: Bool {
        return options?.distanceAllowsGamma == false
    }

    /// The menu of a setting of the distances, found by the setting it is bound to.
    func popUp(of setting: String) -> NSPopUpButton? {
        func find(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton, PaupDistanceOptionsViewController.settingName(of: button) == setting { return button }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return isViewLoaded ? find(in: view) : nil
    }

    /// The menus of the rates and of the substitutions can be changed only with a distance
    /// that takes more than one of their choices. With another distance PAUP* is told equal
    /// rates and all substitutions, and the menus show that.
    func enableByDistance() {
        guard let options = options else { return }
        if let rates = popUp(of: "dsRates") {
            rates.isEnabled = options.distanceAllowsGamma
            if !options.distanceAllowsGamma { rates.selectItem(at: PaupOptions.DSRates.equal.rawValue) } else { rates.selectItem(at: options.dsRates) }
        }
        if let substitutions = popUp(of: "dsSubst") {
            substitutions.isEnabled = options.distanceSeparatesSubstitutions
            if !options.distanceSeparatesSubstitutions { substitutions.selectItem(at: PaupOptions.DSSubst.all.rawValue) } else { substitutions.selectItem(at: options.dsSubst) }
        }
        setRates(options.dsRates)
    }
    
    var isRemoveFreqEqual: Bool {
        return options?.dsRemoveFreq == PaupOptions.DSRemoveFreq.equal.rawValue
    }
   
    override func viewDidLoad() {
        super.viewDidLoad()
        PaupOptions.addCriterionToolTips(in: view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let windowController = view.window?.windowController as? TablessWindowController,  let parsimonyTool = windowController.tool as? Parsimony {
            self.options = parsimonyTool.options
            
        }
    }
    
    
    override func viewWillAppear() {
        super.viewWillAppear()
        // (before the page is seen: the settings that are not the tool's are never shown)
        if options == nil { options = paupToolOfWindow?.options }
        enableSettingsOfThePart()
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: 450, height: fittingSize.height)
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        if let options = self.options {
            enableByDistance()
            setPinvar(isPinvarNone: options.typed("dsPinvar") == PaupOptions.DSPinvar.none.rawValue)
        }
        enableSettingsOfThePart()
    }

    /// The part of the distance settings that is the tool's to set: the others are not shown.
    var part: PaupOptions.DistancePart {
        return paupToolOfWindow?.distancePart ?? .all
    }

    /// The name of the setting a control shows, as the options hold it.
    static func settingName(of control: NSControl) -> String? {
        for binding in [NSBindingName.selectedIndex, .value, .selectedValue, .selectedTag] {
            if let path = control.infoForBinding(binding)?[.observedKeyPath] as? String, let name = path.components(separatedBy: ".").last, name.hasPrefix("ds") {
                return name
            }
        }
        return nil
    }

    /// The row a control is in: the view, among those of the box, that holds it and its label.
    private func row(of control: NSView) -> NSView? {
        guard let content = DistanceOptionsBox.contentView else { return nil }
        var view: NSView? = control
        while let current = view, current.superview !== content { view = current.superview }
        return view
    }

    /// Show only the settings that are the tool's to set. A Distance Matrix tool sets how the
    /// distances are worked out; a Criterion tool that comes after one sets how a tree is judged
    /// by them, and has no settings for the distances themselves. (A row that is hidden is
    /// given no room: the rows are one under the other, each a fixed way below the last.)
    func enableSettingsOfThePart() {
        let part = self.part
        let own = PaupOptions.distanceKeys(of: part)
        guard part != .all, let content = DistanceOptionsBox.contentView else { return }
        func visit(_ view: NSView) {
            if let control = view as? NSControl, !(view is NSTextField) || (view as? NSTextField)?.isEditable == true,
               let name = PaupDistanceOptionsViewController.settingName(of: control), !own.contains(name),
               let row = row(of: control), !row.isHidden || hiddenForPart.contains(ObjectIdentifier(row)) {
                hide(row, in: content)
            }
            for sub in view.subviews { visit(sub) }
        }
        // (rows the settings themselves hide, such as the shape of equal rates, are hidden already)
        for row in content.subviews where row.isHidden { hide(row, in: content) }
        visit(content)
        DistanceOptionsBox.title = part == .tree ? "Distance Criterion Options (the distances are set in the Distance Matrix tool)"
                                                 : "Distance Options (how a tree is judged is set in a Criterion tool)"
        DistanceOptionsBox.removeConstraint(BoxHeightConstraint)
        addHeightConstraintToBox()
        preferredContentSize = NSSize(width: 450, height: view.fittingSize.height)
    }

    /// The rows that are hidden because their settings are not the tool's to set.
    private(set) var hiddenForPart = Set<ObjectIdentifier>()

    private func hide(_ row: NSView, in content: NSView) {
        hiddenForPart.insert(ObjectIdentifier(row))
        row.isHidden = true
        let height = row.frame.height > 0 ? row.frame.height : row.fittingSize.height
        for constraint in content.constraints where constraint.firstItem === row && constraint.firstAttribute == .top {
            constraint.constant = -height
        }
    }

    /// The names of the settings that can be seen and set.
    var visibleSettings: Set<String> {
        var names = Set<String>()
        func visit(_ view: NSView) {
            guard !view.isHidden else { return }
            if let control = view as? NSControl, let name = PaupDistanceOptionsViewController.settingName(of: control) { names.insert(name) }
            for sub in view.subviews { visit(sub) }
        }
        visit(view)
        return names
    }

    @IBAction func selectDistance(_ sender: NSPopUpButton) {
        // (the binding has set the distance, or sets it now)
        options?.dsDistance = sender.indexOfSelectedItem
        enableByDistance()
    }
    
   
    @IBAction func setPropotionInvar(_ sender: NSComboBox) {
        // (by what the box says: "none" can also be typed, and what cannot be taken is not a proportion)
        let checked = PaupOptions.checked(sender.stringValue, forKey: "dsPinvar")
        setPinvar(isPinvarNone: checked?.problem != nil || checked?.value == PaupOptions.DSPinvar.none.rawValue)
    }
    
    func setPinvar(isPinvarNone: Bool) {
        toggleRemoveFreq(hide: isPinvarNone)
        toggleEstFreq(hide: isPinvarNone || isRemoveFreqEqual)
    }
    
    
    func toggleRemoveFreq(hide: Bool) {
        DistanceOptionsBox.removeConstraint(BoxHeightConstraint)
        RemoveFreq.isHidden = hide
        RemoveFreqTopConstraint.constant = hide ? -20 : 15
        addHeightConstraintToBox()
      
        
    }
    
    @IBAction func selectRemoveFreq(_ sender: NSPopUpButton) {
        let hideEstFreqStack = sender.indexOfSelectedItem == PaupOptions.DSRemoveFreq.equal.rawValue
        toggleEstFreq(hide: hideEstFreqStack)
        
    }
    
    func toggleEstFreq(hide: Bool) {
        DistanceOptionsBox.removeConstraint(BoxHeightConstraint)
        EstimFreq.isHidden = hide
        EstimFreqTopConstraint.constant = hide ? -20 : 15
        addHeightConstraintToBox()
    }
    
    @IBAction func selectRates(_ sender: NSPopUpButton) {
        setRates(sender.indexOfSelectedItem)
    }
    
    func setRates(_ rates: Int) {
        toggleShape(hide: isDistanceWithoutShape || rates == PaupOptions.DSRates.equal.rawValue)
    }
    
    func toggleShape(hide: Bool) {
        DistanceOptionsBox.removeConstraint(BoxHeightConstraint)
        Shape.isHidden = hide
        ShapeTopConstraint.constant = hide ? -20 : 15
        addHeightConstraintToBox()
       
    }
    
    
    func addHeightConstraintToBox() {
        BoxHeightConstraint    = NSLayoutConstraint(item: DistanceOptionsBox as Any,
                                                    attribute: NSLayoutConstraint.Attribute.height,
                                                    relatedBy: NSLayoutConstraint.Relation.equal,
                                                    toItem: nil,
                                                    attribute: NSLayoutConstraint.Attribute.notAnAttribute,
                                                    multiplier: 1,
                                                    constant: DistanceOptionsBox.fittingSize.height)
        DistanceOptionsBox.addConstraint(BoxHeightConstraint)
    }
    
    
}

extension NSViewController {

    /// The PAUP* Tool whose window this page is in. (A page that is about to be shown is not
    /// in the window yet: the window is then that of the page at the top, which holds it.)
    var paupToolOfWindow: Parsimony? {
        var top: NSViewController = self
        while let parent = top.parent { top = parent }
        let window = (isViewLoaded ? view.window : nil) ?? (top.isViewLoaded ? top.view.window : nil)
        return (window?.windowController as? TablessWindowController)?.tool as? Parsimony
    }
}
