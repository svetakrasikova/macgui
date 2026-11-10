//
//  TreeCloseUpWindowController.swift
//  macgui
//
//  A large view of one tree, opened by double-clicking a tree in the tree
//  viewer. It can be scrolled, and zoomed by pinching or with the buttons.
//

import Cocoa

class TreeCloseUpWindowController: NSWindowController {

    let tree: Tree
    let scrollView = NSScrollView()
    private(set) var treeView: TreeSetView!
    private let zoomLabel = NSTextField(labelWithString: "100%")

    /// The size of the drawing at 100%: wide enough for every tip to have a readable label.
    class func naturalSize(for tree: Tree) -> NSSize {
        let tips = max(tree.numberOfTaxa, 2)
        let width = min(max(CGFloat(tips) * 22.0, 700.0), 12000.0)
        return NSSize(width: width, height: max(600.0, min(width * 0.6, 1400.0)))
    }

    init(tree: Tree, title: String) {
        self.tree = tree
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 360, height: 300)
        super.init(window: window)

        treeView = TreeSetView(closeUpOf: tree, frame: NSRect(origin: .zero, size: TreeCloseUpWindowController.naturalSize(for: tree)))
        scrollView.documentView = treeView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 16.0
        scrollView.backgroundColor = .windowBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NotificationCenter.default.addObserver(self, selector: #selector(magnificationChanged(_:)),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)

        let zoomOut = NSButton(title: "\u{2212}", target: self, action: #selector(zoomOut(_:)))
        let zoomIn = NSButton(title: "+", target: self, action: #selector(zoomIn(_:)))
        let fit = NSButton(title: "Fit", target: self, action: #selector(zoomToFit(_:)))
        let actual = NSButton(title: "100%", target: self, action: #selector(zoomToActualSize(_:)))
        zoomOut.keyEquivalent = "-"
        zoomIn.keyEquivalent = "="
        zoomOut.keyEquivalentModifierMask = .command
        zoomIn.keyEquivalentModifierMask = .command
        zoomLabel.textColor = .secondaryLabelColor
        let hint = NSTextField(labelWithString: "Pinch to zoom, or use the buttons.")
        hint.textColor = .secondaryLabelColor
        let controls = NSStackView(views: [zoomOut, zoomIn, fit, actual, zoomLabel, NSView(), hint])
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
        window.layoutIfNeeded()
        zoomToFit(nil)
    }

    required init?(coder: NSCoder) {
        fatalError("TreeCloseUpWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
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

    @objc func zoomToActualSize(_ sender: Any?) {
        magnification = 1.0
    }

    /// Show the whole tree.
    @objc func zoomToFit(_ sender: Any?) {
        let available = scrollView.contentSize
        let size = treeView.frame.size
        guard size.width > 0, size.height > 0, available.width > 0, available.height > 0 else { return }
        magnification = min(available.width / size.width, available.height / size.height)
    }

    @objc private func magnificationChanged(_ notification: Notification) {
        zoomLabel.stringValue = String(format: "%.0f%%", scrollView.magnification * 100)
    }
}
