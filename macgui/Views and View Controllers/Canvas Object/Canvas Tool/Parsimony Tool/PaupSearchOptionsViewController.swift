//
//  PaupSearchOptionsViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 11/10/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class PaupSearchOptionsViewController: NSViewController {
    

    @objc dynamic var options: PaupOptions?

    
    override func viewDidLoad() {
        super.viewDidLoad()
        PaupOptions.addCriterionToolTips(in: view)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // (before the page is seen, so that it never shows settings that are not the tool's)
        if options == nil { options = paupToolOfWindow?.options }
        enableSettingsOfStartingTrees(!(paupToolOfWindow?.searchStartsFromMemory ?? false))
        let fittingSize =  self.view.fittingSize
        preferredContentSize =  NSSize(width: 450, height: fittingSize.height)
    }
    
    
    /// The controls of the settings of how starting trees are made (the number of replicates,
    /// what is random, the order of the taxa, the trees held).
    var controlsOfStartingTrees: [NSControl] {
        func name(of control: NSControl) -> String? {
            for binding in [NSBindingName.selectedIndex, .value, .selectedValue, .selectedTag] {
                if let path = control.infoForBinding(binding)?[.observedKeyPath] as? String { return path.components(separatedBy: ".").last }
            }
            return nil
        }
        func find(in view: NSView) -> [NSControl] {
            var found: [NSControl] = []
            if let control = view as? NSControl, let setting = name(of: control), PaupOptions.settingsOfStartingTrees.contains(setting) { found.append(control) }
            return found + view.subviews.flatMap { find(in: $0) }
        }
        return isViewLoaded ? find(in: view) : []
    }

    /// A search that starts from the trees in memory makes no starting trees: the settings of
    /// how they are made cannot be changed then, and say why.
    func enableSettingsOfStartingTrees(_ enabled: Bool) {
        for control in controlsOfStartingTrees {
            control.isEnabled = enabled
        }
        // (the tips of the settings, and in their place why they cannot be changed)
        PaupOptions.addCriterionToolTips(in: view)
        if !enabled {
            for control in controlsOfStartingTrees { control.toolTip = "Not used: the search starts from the trees in memory (set on the page of the task)." }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let windowController = view.window?.windowController as? TablessWindowController,  let parsimonyTool = windowController.tool as? Parsimony {
            self.options = parsimonyTool.options
        }
        
    }
    
    
    




    
    
    
    
}
