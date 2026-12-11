//
//  TreeCloseUpWindowController.swift
//  macgui
//
//  A large view of one tree, opened by double-clicking a tree in the tree
//  viewer. The tree fills the window; it can be zoomed in on by pinching or
//  with the buttons, and then scrolled.
//

import Cocoa

class TreeCloseUpWindowController: NSWindowController {

    private(set) var tree: Tree

    /// Show another tree in the window (the summary of more trees than before), with the zoom and
    /// the place the window is scrolled to kept.
    func show(tree new: Tree, title: String) {
        tree = new
        new.drawsBranchLengths = options.drawsBranchLengths
        treeView.tree = new
        treeView.needsDisplay = true
        window?.title = title
    }
    let scrollView = NSScrollView()
    private(set) var treeView: TreeSetView!
    private let zoomLabel = NSTextField(labelWithString: "100%")
    /// How the tree is drawn; shared with the viewer the close-up was opened from, if any.
    let options: TreeViewOptions
    private(set) var branchLengthBox: NSButton!
    private(set) var printButton: NSButton!

    init(tree: Tree, title: String, options: TreeViewOptions = TreeViewOptions()) {
        self.tree = tree
        self.options = options
        tree.drawsBranchLengths = options.drawsBranchLengths
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 360, height: 300)
        super.init(window: window)

        // The tree is drawn to fill the window, on white. Zooming in magnifies
        // that drawing, which can then be scrolled.
        window.backgroundColor = .white
        // (and its controls are drawn for a white window, also when the system is in its dark appearance)
        window.appearance = NSAppearance(named: .aqua)
        treeView = TreeSetView(closeUpOf: tree, frame: NSRect(x: 0, y: 0, width: 900, height: 650))
        scrollView.documentView = treeView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 1.0
        scrollView.maxMagnification = 16.0
        scrollView.backgroundColor = .white
        scrollView.drawsBackground = true
        scrollView.contentView.backgroundColor = .white
        scrollView.contentView.drawsBackground = true
        scrollView.autohidesScrollers = true
        scrollView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollViewDidResize(_:)),
                                               name: NSView.frameDidChangeNotification, object: scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NotificationCenter.default.addObserver(self, selector: #selector(magnificationChanged(_:)),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)

        let zoomOut = NSButton(title: "\u{2212}", target: self, action: #selector(zoomOut(_:)))
        let zoomIn = NSButton(title: "+", target: self, action: #selector(zoomIn(_:)))
        let fit = NSButton(title: "Fit", target: self, action: #selector(zoomToFit(_:)))
        zoomOut.keyEquivalent = "-"
        zoomIn.keyEquivalent = "="
        zoomOut.keyEquivalentModifierMask = .command
        zoomIn.keyEquivalentModifierMask = .command
        zoomLabel.textColor = .labelColor
        let hint = NSTextField(labelWithString: title)
        hint.textColor = .labelColor
        hint.lineBreakMode = .byTruncatingTail
        let done = NSButton(title: "Done", target: self, action: #selector(dismiss(_:)))
        done.keyEquivalent = "\r"
        branchLengthBox = TreeViewOptions.branchLengthCheckbox(target: self, action: #selector(branchLengthsToggled(_:)), onDark: false)
        branchLengthBox.state = options.drawsBranchLengths ? .on : .off
        if !tree.hasBranchLengths {
            branchLengthBox.isEnabled = false
            branchLengthBox.toolTip = "This tree has no branch lengths."
        }
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // the tree on a page, with its look to choose, to be printed
        let print = NSButton(title: "Print\u{2026}", target: self, action: #selector(printTree(_:)))
        print.image = NSImage(systemSymbolName: "printer", accessibilityDescription: "Print")
        print.imagePosition = .imageLeading
        print.toolTip = "Print this tree, or save it as a PDF: choose how it is laid out, its lines and the look of its names"
        printButton = print
        // (the help button is one of the close-up's own controls: the close-up is a sheet, and what a
        // sheet shows is not to be rearranged once it is up, as is done to give other windows their button)
        let help = HelpButton(anchor: "tree-viewer")
        let controls = NSStackView(views: [help, zoomOut, zoomIn, fit, zoomLabel, branchLengthBox, hint, NSView(), print, done])
        controls.orientation = .horizontal
        controls.spacing = 8
        controls.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        controls.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(scrollView)
        content.addSubview(controls)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: content.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: controls.topAnchor),
            controls.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()
        fillWindow()
    }

    /// Give the drawing the size of the window, so that the tree fills it.
    /// Called before the close-up is shown, so that it appears at its final size.
    func fillWindow() {
        window?.layoutIfNeeded()
        let size = scrollView.frame.size
        guard size.width > 0, size.height > 0 else { return }
        scrollView.magnification = 1.0
        treeView.frame = NSRect(origin: .zero, size: size)
        treeView.needsDisplay = true
        zoomLabel.stringValue = "100%"
    }

    /// The window was resized: the drawing follows it, keeping the zoom.
    @objc private func scrollViewDidResize(_ notification: Notification) {
        let size = scrollView.frame.size
        guard size.width > 0, size.height > 0, treeView.frame.size != size else { return }
        treeView.setFrameSize(size)
        treeView.needsDisplay = true
    }

    required init?(coder: NSCoder) {
        fatalError("TreeCloseUpWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Close the close-up, ending the sheet if it is shown as one.
    @objc func dismiss(_ sender: Any?) {
        guard let window = self.window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
    }

    /// Escape dismisses the close-up, as it does any sheet.
    override func cancelOperation(_ sender: Any?) {
        dismiss(sender)
    }

    // MARK: - Printing

    /// Open the window the tree is printed from. (It is a window of its own, which stays when this one is dismissed.)
    @objc func printTree(_ sender: Any?) {
        TreePrintWindowController.show(tree: tree, title: window?.title ?? "")
    }

    // MARK: - Options

    @objc func branchLengthsToggled(_ sender: NSButton) {
        setDrawsBranchLengths(sender.state == .on)
        onDrawsBranchLengthsChosen?(sender.state == .on)
    }

    /// Called when the option is changed here, in the close-up: the viewer the close-up was
    /// opened from draws its trees the same way at once.
    var onDrawsBranchLengthsChosen: ((Bool) -> Void)?

    /// Draw the branches by their lengths, or all tips at one height; the choice is kept.
    func setDrawsBranchLengths(_ flag: Bool) {
        options.drawsBranchLengths = flag
        tree.drawsBranchLengths = flag
        branchLengthBox.state = flag ? .on : .off
        treeView.needsDisplay = true
    }

    // MARK: - Zooming

    var magnification: CGFloat {
        get {
            return scrollView.magnification
        }
        set {
            let clamped = min(max(newValue, scrollView.minMagnification), scrollView.maxMagnification)
            let visible = scrollView.documentVisibleRect
            scrollView.setMagnification(clamped, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
            zoomLabel.stringValue = String(format: "%.0f%%", scrollView.magnification * 100)
        }
    }

    @objc func zoomIn(_ sender: Any?) {
        magnification *= 1.25
    }

    @objc func zoomOut(_ sender: Any?) {
        magnification /= 1.25
    }

    /// Show the whole tree again.
    @objc func zoomToFit(_ sender: Any?) {
        magnification = 1.0
    }

    @objc private func magnificationChanged(_ notification: Notification) {
        zoomLabel.stringValue = String(format: "%.0f%%", scrollView.magnification * 100)
    }
}
