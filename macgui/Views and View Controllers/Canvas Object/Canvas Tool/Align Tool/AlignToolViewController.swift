//
//  AlignToolViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/15/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class AlignToolViewController: InfoToolViewController {
    
    var alignTool: Align? {
        return tool as? Align
    }
    
    /// The form of each method, in the order of `Align.methods`: the tabs of the window.
    private(set) var forms: [OptionsFormViewController] = []

    func form(of method: Align.Method) -> OptionsFormViewController? {
        return forms.first { $0.method == method }
    }

    /// The method whose tab is shown.
    var shownMethod: Align.Method {
        let index = tabViewController?.selectedTabViewItemIndex ?? 0
        return index >= 0 && index < forms.count ? forms[index].method : .clustal
    }

    /// The names on the tabs.
    var tabTitles: [String] {
        return tabViewController?.tabViewItems.map { $0.label } ?? []
    }
    
    /// Cancel: the options stay as they were when the window was opened.
    @IBAction func cancelPushed(_ sender: NSButton) {
        postDismissNotification()
    }
    
    /// OK: the tool takes the options. The alignment is made when the analysis is run.
    @IBAction func okPushed(_ sender: NSButton) {
        // (a number that is being typed is taken first)
        view.window?.makeFirstResponder(nil)
        writeOptionsToTool()
        postDismissNotification()
    }
    
    /// The tabs are those of the tab view controller in the window, which the storyboard
    /// hands over when it embeds it: after the view of this controller has loaded.
    override func prepare(for segue: NSStoryboardSegue, sender: Any?) {
        super.prepare(for: segue, sender: sender)
        setUpTabs()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setUpTabs()
    }

    /// A tab for each method there is a program for, and no other. The tabs of the storyboard
    /// (one of which is for a method, DCA, there is no program for) are taken away, and a
    /// form of the options of each method is put in their place. Done once.
    private func setUpTabs() {
        guard forms.isEmpty, let tabs = tabViewController else { return }
        for item in tabs.tabViewItems { tabs.removeTabViewItem(item) }
        forms = Align.methods.map { OptionsFormViewController(method: $0) }
        for form in forms {
            let item = NSTabViewItem(viewController: form)
            item.label = form.method == .clustal ? "Clustal" : Align.title(of: form.method)
            tabs.addTabViewItem(item)
        }
    }

    /// Make the window as tall as the longest form needs.
    private func fitHeightToForms() {
        guard let box = tabViewController?.view.superview else { return }
        let needed = (forms.map { $0.neededHeight }.max() ?? 0) + 50
        for constraint in box.constraints where constraint.firstAttribute == .height && constraint.secondItem == nil {
            constraint.constant = max(constraint.constant, needed)
        }
    }

    /// The height of the part of the window that holds the tabs.
    var heightOfTabs: CGFloat? {
        return tabViewController?.view.superview?.constraints.first { $0.firstAttribute == .height && $0.secondItem == nil }?.constant
    }
    
     @IBAction func resetPushed(_ sender: NSButton) {
         runResetAlert()
     }
    
    func runResetAlert(){
        let alert = NSAlert()
        alert.messageText = "Warning: you are about to remove aligned data and reset selected options to default."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        let result = alert.runModal()
        switch result {
        case NSApplication.ModalResponse.alertFirstButtonReturn:
            self.alignTool?.alignedDataMatrices.removeAll()
            // the options of the method that is shown go back to what they are when nothing is chosen
            if let form = form(of: shownMethod) {
                form.options = Align.defaultOptionSet(of: form.method)
            }
            view.needsDisplay = true
        default: break
        }
    }
     
    
    func runAlignmentAlert(tool: String, informativeText: String) {
        let alert = NSAlert()
        alert.messageText = "Problem running alignment with \(tool)"
        alert.informativeText =  informativeText
        alert.runModal()
    }
   
    /// Give the tool the options of the window, and the method whose tab is shown, where
    /// they differ from those it has.
    func writeOptionsToTool(){
        guard let alignTool = alignTool else { return }
        for form in forms {
            guard let options = form.options else { continue }
            form.changed(nil)
            if !alignTool.optionSet(of: form.method).sameSettings(as: options) {
                alignTool.setOptionSet(options.copiedOptions(), of: form.method)
            }
        }
        if alignTool.selectedAlignMethod != shownMethod.rawValue {
            alignTool.selectedAlignMethod = shownMethod.rawValue
        }
    }
    
    /// The window works on copies of the options of the tool, which OK gives back to it, and
    /// opens on the tab of the method the tool aligns with.
    func readOptionsFromTool() {
        guard let alignTool = alignTool else { return }
        for form in forms {
            form.options = alignTool.optionSet(of: form.method).copiedOptions()
        }
        tabViewController?.selectedTabViewItemIndex = forms.firstIndex { $0.method == alignTool.method } ?? 0
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        setUpTabs()
        fitHeightToForms()
        readOptionsFromTool()
    }

}
