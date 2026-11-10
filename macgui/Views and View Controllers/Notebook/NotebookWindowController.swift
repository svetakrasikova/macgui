//
//  NotebookWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/30/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class NotebookWindowController: NSWindowController {
    
    override func windowDidLoad() {
        super.windowDidLoad()
        addPictureButton()
    }
    
    /// A button in the title bar for adding pictures. Pictures can also be
    /// pasted or dragged into the text.
    private func addPictureButton() {
        guard let window = self.window, let notebook = contentViewController as? NotebookViewController else { return }
        let button = NSButton(title: "Add Picture\u{2026}", target: notebook, action: #selector(NotebookViewController.addPicture(_:)))
        button.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "Add Picture")
        button.imagePosition = .imageLeading
        button.bezelStyle = .texturedRounded
        button.sizeToFit()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: button.frame.width + 12, height: button.frame.height + 4))
        button.setFrameOrigin(NSPoint(x: 0, y: 2))
        container.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = container
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
        window.minSize = NSSize(width: 380, height: 260)
    }

}
