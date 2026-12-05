//
//  TablessWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 11/10/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TablessWindowController: NSWindowController {

    var tool: Connectable?
    
    var toolType: String? {
        didSet {
            self.window?.title = (toolType ?? "Tool") + " Settings"
        }
    }
    
    var contentVC: NSTabViewController? {
        var tabViewController: NSTabViewController?
        if let contentVC = contentViewController as? InfoToolViewController {
            tabViewController =  contentVC.tabViewController
        }
        return tabViewController
    }
    
    /// The button of the toolbar that goes back to the overview.
    var backButton: NSButton? {
        return window?.toolbar?.items.compactMap { $0.view as? NSButton }.first { $0.action == #selector(switchToOverview(_:)) }
    }

    private var pageObserver: NSKeyValueObservation?

    override func windowDidLoad() {
        super.windowDidLoad()
        // (the pages are there once the view of the window is loaded)
        _ = contentViewController?.view
        pageObserver = contentVC?.observe(\.selectedTabViewItemIndex, options: [.initial, .new]) { [weak self] _, _ in
            self?.showBackButtonOnSettingsPages()
        }
        showBackButtonOnSettingsPages()
    }

    /// (When the window is loaded its toolbar may not have its buttons yet: the button is
    /// looked at again when the window is shown.)
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        showBackButtonOnSettingsPages()
    }

    @objc func windowDidBecomeKey(_ notification: Notification) {
        showBackButtonOnSettingsPages()
    }

    /// The back button is there only while a page of settings is open: on the overview there
    /// is nowhere to go back to.
    func showBackButtonOnSettingsPages() {
        guard let pages = contentVC else { return }
        let overview = pages.findTabIndexBy(identifierString: "Overview")
        // (the toolbar may not have made its buttons when the window is loaded)
        backButton?.toolTip = "Back to the overview"
        backButton?.isHidden = overview == nil || pages.selectedTabViewItemIndex == overview
    }
    
    @IBAction func switchToOverview(_ sender: NSButton) {
        if let index = contentVC?.findTabIndexBy(identifierString: "Overview") {
            contentVC?.selectedTabViewItemIndex = index
            showBackButtonOnSettingsPages()
        }
    }

}
