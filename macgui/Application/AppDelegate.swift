//
//  AppDelegate.swift
//  macgui
//
//  Created by Svetlana Krasikova on 1/31/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa
import UserNotifications

@NSApplicationMain

class AppDelegate: NSObject, NSApplicationDelegate {

    let coreBridge: CoreBridge = CoreBridge()
    let preferencesManager = PreferencesManager()

    // MARK: - About RevBayes

    /// The text under the version in the About window: what is in Credits.rtf (the description
    /// of the program, the web site, the license and the paper to cite), and after it the
    /// version of the RevBayes core, which is known only to the core itself.
    func aboutCredits() -> NSAttributedString {
        let credits = NSMutableAttributedString()
        if let url = Bundle.main.url(forResource: "Credits", withExtension: "rtf"),
           let text = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            credits.append(text)
        }
        // (the file has no colors of its own; this one is right on a light and on a dark window)
        credits.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: credits.length))

        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let core = NSAttributedString(string: "RevBayes core \(coreBridge.coreVersion() ?? "")",
                                      attributes: [.font: NSFont.systemFont(ofSize: 10),
                                                   .foregroundColor: NSColor.secondaryLabelColor,
                                                   .paragraphStyle: centered])
        credits.append(core)
        return credits
    }

    @IBAction func showAboutPanel(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutCredits()])
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The windows of this app are not put together as tabs. (With this off, the system does
        // not add Show Tab Bar, Show All Tabs and the other tab items to the View and Window menus.)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // (the help book is made known to the system's help service, for the search field of the Help menu)
        HelpButton.registerBook()
        HelpButton.takeOverHelpMenu()
        HelpButton.watchWindows()
        addAnalysisMenu()
        addOpenTutorialItem()
        watchWindowsForTheFormatMenu()
        coreBridge.startCore()
        // read what RevBayes offers for building models now, so that the first
        // Model Tool opens without a pause
        let catalog = RevBayesCatalog.shared
        NSLog("Model catalog: %d variable types, %d distributions, %d functions%@", catalog.variables.count, catalog.distributions.count, catalog.functions.count, catalog.isFromCore ? " (from the RevBayes core)" : " (built-in examples; the core could not be queried)")
        // new models of the library are fetched in the background
        ModelLibrary.shared.refreshAtStartupIfWanted()
    }

    func applicationWillTerminate(_ aNotification: Notification) {}

    /// Check, Run and Stop act on the analysis of the front document window.
    func addAnalysisMenu() {
        guard let mainMenu = NSApp.mainMenu, mainMenu.item(withTitle: "Analysis") == nil else { return }
        let menu = NSMenu(title: "Analysis")
        menu.addItem(withTitle: "Check Analysis", action: #selector(MainWindowController.checkAnalysis(_:)), keyEquivalent: "k")
        menu.addItem(withTitle: "Run Analysis", action: #selector(MainWindowController.runAnalysis(_:)), keyEquivalent: "r")
        menu.addItem(withTitle: "Stop Analysis", action: #selector(MainWindowController.stopAnalysis(_:)), keyEquivalent: ".")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Neaten Workspace", action: #selector(MainWindowController.neatenWorkspace(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Clear Results\u{2026}", action: #selector(MainWindowController.clearResults(_:)), keyEquivalent: "")
        let item = NSMenuItem(title: "Analysis", action: nil, keyEquivalent: "")
        item.submenu = menu
        // before the Window and Help menus
        mainMenu.insertItem(item, at: max(mainMenu.numberOfItems - 2, 1))
        // Home is at the head of the View menu: it shows the middle of what is on the canvas of the front window
        if let view = mainMenu.item(withTitle: "View")?.submenu, !view.items.contains(where: { $0.action == #selector(MainWindowController.goHome(_:)) }) {
            view.insertItem(NSMenuItem(title: "Home", action: #selector(MainWindowController.goHome(_:)), keyEquivalent: ""), at: 0)
            view.insertItem(NSMenuItem.separator(), at: 1)
        }
    }

    // MARK: - The tutorials

    /// Open Tutorial is in the File menu, below Open Recent.
    func addOpenTutorialItem() {
        guard let file = NSApp.mainMenu?.item(withTitle: "File")?.submenu,
              !file.items.contains(where: { $0.action == #selector(openTutorial(_:)) }) else { return }
        let item = NSMenuItem(title: "Open Tutorial\u{2026}", action: #selector(openTutorial(_:)), keyEquivalent: "")
        item.target = self
        let recent = file.items.firstIndex { $0.submenu?.title == "Open Recent" } ?? file.items.firstIndex { $0.action == #selector(NSDocumentController.openDocument(_:)) } ?? 0
        file.insertItem(item, at: min(recent + 1, file.numberOfItems))
    }

    /// Shows the list of the tutorials, to open one of them.
    @IBAction func openTutorial(_ sender: Any?) {
        TutorialsWindowController.shared.show()
    }

    // MARK: - The Format menu

    /// The Format menu (fonts, alignment and so on) is for the text of the Notebook, which is the
    /// only place where text with styles is written. It is enabled while a Notebook window is the
    /// key window and disabled otherwise.
    func watchWindowsForTheFormatMenu() {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            center.addObserver(self, selector: #selector(keyWindowChanged(_:)), name: name, object: nil)
        }
        updateFormatMenu()
    }

    /// (After the turn of the run loop, since the new key window is not known yet when the old one resigns.)
    @objc func keyWindowChanged(_ notification: Notification) {
        DispatchQueue.main.async { self.updateFormatMenu() }
    }

    func updateFormatMenu() {
        guard let item = NSApp.mainMenu?.item(withTitle: "Format") else { return }
        AppDelegate.setFormatMenu(item, enabled: AppDelegate.formatMenuIsFor(NSApp.keyWindow))
    }

    /// True for a Notebook window.
    static func formatMenuIsFor(_ window: NSWindow?) -> Bool {
        return window?.windowController is NotebookWindowController
    }

    /// Enables or disables the Format menu and every item in it. When it is enabled, each item is
    /// again enabled or not by what the text view can do; when it is disabled, no item is, so
    /// that the key equivalents (Command-B and the others) do nothing either.
    static func setFormatMenu(_ item: NSMenuItem, enabled: Bool) {
        item.isEnabled = enabled
        guard let menu = item.submenu else { return }
        menu.autoenablesItems = enabled
        for inner in menu.items where !inner.isSeparatorItem {
            if inner.submenu != nil {
                setFormatMenu(inner, enabled: enabled)
            } else {
                inner.isEnabled = enabled
            }
        }
    }


}

extension AppDelegate: UNUserNotificationCenterDelegate {
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        
        if response.notification.request.content.categoryIdentifier == ModelToolWindowController.NotificationID.ValidityCheckErrors.rawValue {
            
            switch response.actionIdentifier {
            case ModelToolWindowController.NotificationID.ShowIssues.rawValue:
                ModelNotificationActionHandler.sharedNotificationActionHandler.showIssues()                
            default:
                break
            }
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        return completionHandler([.list, .sound])
    }
}
