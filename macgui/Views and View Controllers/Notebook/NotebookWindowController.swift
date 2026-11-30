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
    
    /// The Print button of the window (and Print in the File menu, while the notebook is in
    /// front) prints the notebook.
    @IBAction func printDocument(_ sender: Any?) {
        (contentViewController as? NotebookViewController)?.printNotebook(sender)
    }

    /// A button in the title bar for adding pictures. Pictures can also be
    /// pasted or dragged into the text.
    private func addPictureButton() {
        guard let window = self.window, let notebook = contentViewController as? NotebookViewController else { return }
        let button = PlainBarButton(title: "Add Picture\u{2026}", symbol: "photo", target: notebook, action: #selector(NotebookViewController.addPicture(_:)))
        button.toolTip = "Add pictures from files. A picture can also be pasted or dragged into the text."
        // the size of the picture that is selected
        let sizes = NSPopUpButton(frame: .zero, pullsDown: true)
        sizes.bezelStyle = .texturedRounded
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Picture Size", action: nil, keyEquivalent: ""))     // what the button reads
        notebook.pictureSizeItems().forEach { menu.addItem($0) }
        sizes.menu = menu
        sizes.autoenablesItems = false
        sizes.toolTip = "The size of the picture that is selected: click a picture, then choose a size"
        sizes.isEnabled = false
        sizes.sizeToFit()
        notebook.pictureSizeButton = sizes
        notebook.showPictureSizeButton()
        // an equation, written in LaTeX
        let equation = PlainBarButton(title: "Add Equation\u{2026}", symbol: "function", target: notebook, action: #selector(NotebookViewController.addEquation(_:)))
        equation.toolTip = "Add an equation written in LaTeX. A double click on an equation opens it to be changed."
        // how large the page is shown
        let zoom = NSPopUpButton(frame: .zero, pullsDown: true)
        zoom.bezelStyle = .texturedRounded
        let zoomMenu = NSMenu()
        zoomMenu.addItem(NSMenuItem(title: "100%", action: nil, keyEquivalent: ""))     // what the button reads
        notebook.zoomItems().forEach { zoomMenu.addItem($0) }
        zoom.menu = zoomMenu
        zoom.autoenablesItems = false
        zoom.toolTip = "How large the page is shown. A pinch on the trackpad does the same."
        zoom.sizeToFit()
        zoom.setFrameSize(NSSize(width: max(zoom.frame.width, 78), height: zoom.frame.height))
        notebook.zoomButton = zoom
        notebook.setZoom(notebook.zoom)
        // (in a row of their own under the title, which they would crowd out of the title bar)
        var x: CGFloat = 10
        let controls: [NSView] = [zoom, sizes, equation, button]
        let height = (controls.map { $0.frame.height }.max() ?? 22) + 8
        let container = NSView(frame: NSRect(x: 0, y: 0, width: controls.map { $0.frame.width + 8 }.reduce(0, +) + 14, height: height))
        for control in controls {
            control.setFrameOrigin(NSPoint(x: x, y: ((height - control.frame.height) / 2).rounded()))
            container.addSubview(control)
            x += control.frame.width + 8
        }
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = container
        accessory.layoutAttribute = .bottom
        window.addTitlebarAccessoryViewController(accessory)
        window.minSize = NSSize(width: max(container.frame.width, 380), height: 260)
        // (a window that was narrower than its row of controls is made as wide)
        if window.frame.width < window.minSize.width {
            var frame = window.frame
            frame.size.width = window.minSize.width
            window.setFrame(frame, display: false)
        }
    }

}

/// A button of the bar of the notebook, drawn here: its title and picture in full white in a
/// dark window (black in a light one). A button the system draws in a title bar is dimmed, as
/// if it could not be used.
final class PlainBarButton: NSButton {

    private var symbol: NSImage?
    private static let titleFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    convenience init(title: String, symbol: String, target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        isBordered = false
        setButtonType(.momentaryChange)
        setAccessibilityLabel(title)
        let text = (title as NSString).size(withAttributes: [.font: PlainBarButton.titleFont])
        let picture = self.symbol?.size ?? .zero
        setFrameSize(NSSize(width: (10 + (picture.width > 0 ? picture.width + 5 : 0) + text.width + 10).rounded(.up), height: 24))
    }

    override var intrinsicContentSize: NSSize { return frame.size }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor = isEnabled ? .plainText : .disabledControlTextColor
        NSColor.plainText.withAlphaComponent(isHighlighted ? 0.28 : 0.13).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).fill()
        var x: CGFloat = 10
        if let picture = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color])) {
            let size = picture.size
            picture.draw(in: NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height),
                         from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += size.width + 5
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: PlainBarButton.titleFont, .foregroundColor: color]
        let text = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: x, y: ((bounds.height - text.height) / 2).rounded()), withAttributes: attributes)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

extension NSColor {
    /// Text at its full strength: white in a dark window, black in a light one. (The colour
    /// the system gives labels is a little fainter than that.)
    static let plainText = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
    }
}
