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
        coreBridge.startCore()
        // read what RevBayes offers for building models now, so that the first
        // Model Tool opens without a pause
        let catalog = RevBayesCatalog.shared
        NSLog("Model catalog: %d variable types, %d distributions, %d functions%@", catalog.variables.count, catalog.distributions.count, catalog.functions.count, catalog.isFromCore ? " (from the RevBayes core)" : " (built-in examples; the core could not be queried)")
    }

    func applicationWillTerminate(_ aNotification: Notification) {}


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
