//
//  ToolImageView.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/15/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ToolImageView: NSImageView {
    
    override var needsPanelToBecomeKey: Bool {return true}
    override var acceptsFirstResponder: Bool {return true }
    override func becomeFirstResponder() -> Bool { return true }
    override func resignFirstResponder() -> Bool { return true }
   
    override func keyDown(with event: NSEvent) {
        super.keyDown(with: event)
    }

    /// Edit > Cut, Copy, Paste and Delete are not for the picture of the tool. An image view
    /// answers them itself (Copy puts the picture on the pasteboard), and the picture of a tool
    /// that was clicked has the keyboard: the commands are passed over here, and go on to the
    /// window, which copies and pastes the tools that are selected.
    static let commandsPassedOn: [Selector] = [#selector(NSText.cut(_:)), #selector(NSText.copy(_:)), #selector(NSText.paste(_:)), #selector(NSText.delete(_:))]

    override func responds(to aSelector: Selector!) -> Bool {
        if let selector = aSelector, ToolImageView.commandsPassedOn.contains(selector) { return false }
        return super.responds(to: aSelector)
    }
    
    
}
