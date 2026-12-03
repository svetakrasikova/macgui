//
//  PreferencesViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/10/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class PreferencesViewController: NSViewController {
    
    let preferencesManager = (NSApp.delegate as! AppDelegate).preferencesManager


    /// The settings as they are when the window opens are noted, for Cancel.
    override func viewDidLoad() {
        super.viewDidLoad()
        preferencesManager.noteSettingsForCancel()
        paupBookmarkAtOpen = PaupLocation.bookmark
    }

    /// Where PAUP* was when the window opened, for Cancel.
    private var paupBookmarkAtOpen: Data?

    /// Cancel puts the settings back as they were when the window was opened, and closes it.
    @IBAction func cancelPushed(_ sender: NSButton) {
        preferencesManager.resetToCachedPreferences()
        PaupLocation.bookmark = paupBookmarkAtOpen
        self.view.window?.close()
    }

    /// Restore sets every setting to its original value. The window stays open, so that you
    /// see the values and can change them, keep them (Save) or go back (Cancel).
    @IBAction func restorePreferencesPushed(_ sender: NSButton) {
        preferencesManager.resetDefaults()
    }

    /// Save keeps the settings as they are now, and closes the window.
    @IBAction func savePushed(_ sender: NSButton) {
        preferencesManager.cachedPreferences = [:]
        self.view.window?.close()
    }

}
