//
//  Tool.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/4/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Tool: NSCollectionViewItem {
    
    var name: String? {
        didSet {
            guard isViewLoaded else { return }
            if let name = name {
                textField?.stringValue = name
            } else {
                textField?.stringValue = ""
            }
            showLockedState()
        }
    }

    /// What is shown when the pointer rests on the tool: its name as it is shown elsewhere
    /// ("Read Data Tool"), not the name it is kept by ("readdata").
    var tip: String? {
        guard let title = name.map({ ToolType(rawValue: $0)?.descriptiveName ?? $0 }) else { return nil }
        return isLocked ? title + ": locked. To unlock this tool, " + PaupLocation.advice.prefix(1).lowercased() + PaupLocation.advice.dropFirst() : title
    }

    /// Whether the tool cannot be used yet: the PAUP* Tool, until the user's copy of PAUP* has
    /// been chosen in Settings.
    var isLocked: Bool {
        return name == ToolType.parsimony.rawValue && !PaupLocation.isAvailable
    }

    /// A tool that is locked is shown faded, and its tip says how to unlock it.
    func showLockedState() {
        guard isViewLoaded else { return }
        imageView?.alphaValue = isLocked ? Tool.lockedOpacity : 1
        textField?.alphaValue = isLocked ? Tool.lockedOpacity : 1
        view.toolTip = tip
    }

    static let lockedOpacity: CGFloat = 0.3
    
    var image: NSImage? {
        didSet {
            guard isViewLoaded else { return }
            if let image = image {
                imageView?.image = image
            } else {
                imageView?.image = nil
            }
        }
    }
    
    override func viewWillAppear() {
        showLockedState()
    }
    
    
}

