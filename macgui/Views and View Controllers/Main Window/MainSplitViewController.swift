//
//  MainSplitViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/21/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// The content of a document window: the workspace of the document's
/// analysis. A window shows one analysis; to work on several, open several
/// windows.
class MainSplitViewController: NSSplitViewController {

    var detailViewController: AnalysisViewController {
        for item in splitViewItems {
            if let controller = item.viewController as? AnalysisViewController { return controller }
        }
        fatalError("The document window has no workspace.")
    }
    
    override var representedObject: Any? {
        didSet {
            for viewController in self.children {
                viewController.representedObject = representedObject
            }
            showAnalysis()
        }
    }
    
    /// Put the analysis of the document on the workspace.
    func showAnalysis() {
        guard isViewLoaded, let document = representedObject as? Document else { return }
        let detail = detailViewController
        guard detail.isViewLoaded, detail.canvasViewController != nil else { return }
        if detail.canvasViewController?.analysis !== document.analysis {
            detail.addAnalysisToCanvas(analysis: document.analysis)
        }
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        showAnalysis()
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        showAnalysis()
    }
    
}
