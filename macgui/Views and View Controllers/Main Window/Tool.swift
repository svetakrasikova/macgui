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
            view.toolTip = tip
        }
    }

    /// What is shown when the pointer rests on the tool: its name as it is shown elsewhere
    /// ("Read Data Tool"), not the name it is kept by ("readdata").
    var tip: String? {
        return name.map { ToolType(rawValue: $0)?.descriptiveName ?? $0 }
    }
    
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
        self.view.toolTip = tip
    }
    
    
}

