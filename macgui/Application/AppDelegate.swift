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

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // (the help book is made known to the system's help service, for the search field of the Help menu)
        HelpButton.registerBook()
        HelpButton.takeOverHelpMenu()
        HelpButton.watchWindows()
        addAnalysisMenu()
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
        let item = NSMenuItem(title: "Analysis", action: nil, keyEquivalent: "")
        item.submenu = menu
        // before the Window and Help menus
        mainMenu.insertItem(item, at: max(mainMenu.numberOfItems - 2, 1))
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
