//
//  Notifications.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/16/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

extension NSNotification.Name {
    
    static let didChangeMagnification = Notification.Name("didChangeMagnification")
    static let didSelectCanvasObjectController = Notification.Name("didSelectCanvasObjectController")
    static let didSelectDeleteKey = Notification.Name("didSelectDeleteKey")
    static let didConnectTools = Notification.Name("didConnectTools")
    /// What PAUP* printed for a PAUP* Tool has changed: the tool was run, or its results were cleared.
    static let paupOutputDidChange = Notification.Name("paupOutputDidChange")
    static let didConnectNodes = Notification.Name("didConnectNodes")
    static let dismissToolSheet = Notification.Name("dismissToolSheet")
    static let didAddNewArrow = Notification.Name("didAddNewArrow")
    static let willChangePreferences = Notification.Name("willChangePreferences")
    static let didUpdateDocument = Notification.Name("didUpdateDocument")
    static let didChangeModelParameterName = Notification.Name("didChangeModelParameterName")
    static let didUpdateAnalysis = Notification.Name("didUpdateAnalysis")
    static let didMarkForDeletion = Notification.Name("didMarkForDeletion")
    /// An analysis was locked or unlocked (the object is the analysis).
    static let analysisLockDidChange = Notification.Name("analysisLockDidChange")
    /// A change to a locked analysis was refused (the object is the analysis).
    static let analysisLockRefusedChange = Notification.Name("analysisLockRefusedChange")
    
}
