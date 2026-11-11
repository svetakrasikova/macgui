//
//  AnalysisViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/4/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class AnalysisViewController: NSViewController {
    
    let tools: [ToolType]  = ToolType.allCases
    
    var canvasViewController: CanvasViewController? {
        return children[0] as? CanvasViewController
    }
    
    @IBOutlet weak var toolView: NSCollectionView!
    
    
    
    /// The bar above the Analysis Workspace, with the controls that act on the analysis.
    private(set) var analysisBar: NSView?
    private(set) var checkButton: NSButton?
    private(set) var runButton: NSButton?
    private(set) var stopButton: NSButton?
    private let runStatusLabel = NSTextField(labelWithString: "")
    
    static let analysisBarHeight: CGFloat = 96
    
    /// The side of the picture of the lab notebook in the bar.
    static let notebookIconSize: CGFloat = 84
    
    /// The lab notebook of the analysis, in the bar.
    private(set) var notebookButton: NSButton?
    
    /// The selector of the size the workspace is shown at, at the right end of the bar.
    private(set) var zoomPopUp: NSPopUpButton?
    
    /// What the bar says: the state of a run, or the outcome of a check. At its left end.
    var statusLabel: NSTextField { return runStatusLabel }
    
    /// The side of a tool in the strip of tools below the workspace.
    static let toolIconSize: CGFloat = 60
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerForDragAndDrop()
        addAnalysisBar()
        layOutToolStrip()
        NotificationCenter.default.addObserver(self, selector: #selector(analysisRunDidChange(notification:)), name: .analysisRunDidChange, object: nil)
    }
    
    private func barButton(_ title: String, symbol: String, action: Selector, toolTip: String) -> NSButton {
        // the action goes up the responder chain to the window controller
        let button = NSButton(title: title, target: nil, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.bezelStyle = .texturedRounded
        button.toolTip = toolTip
        return button
    }
    
    /// Put a bar between the window's toolbar and the workspace, and move the workspace down to make room.
    private func addAnalysisBar() {
        guard let content = view.subviews.first else { return }
        
        let bar = NSVisualEffectView()
        bar.material = .headerView
        bar.blendingMode = .withinWindow
        bar.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        
        let check = barButton("Check", symbol: "checkmark.circle", action: #selector(MainWindowController.checkAnalysis(_:)), toolTip: "Check Analysis: is every tool ready to run?")
        let run = barButton("Run", symbol: "play.fill", action: #selector(MainWindowController.runAnalysis(_:)), toolTip: "Run Analysis: run the tools in order")
        let stop = barButton("Stop", symbol: "stop.fill", action: #selector(MainWindowController.stopAnalysis(_:)), toolTip: "Stop Analysis")
        stop.isEnabled = false
        runStatusLabel.textColor = .secondaryLabelColor
        runStatusLabel.lineBreakMode = .byTruncatingTail
        runStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        // the lab notebook of the analysis, large enough for its picture to be made out
        let notebook = NSButton(image: NSImage(named: "Notebook") ?? NSImage(), target: self, action: #selector(notebookClicked(_:)))
        notebook.isBordered = false
        notebook.imageScaling = .scaleProportionallyUpOrDown
        notebook.toolTip = "Open the lab notebook of this analysis"
        notebook.setAccessibilityLabel("Lab Notebook")
        notebook.translatesAutoresizingMaskIntoConstraints = false
        
        // the size the workspace is shown at
        let zoom = NSPopUpButton(frame: .zero, pullsDown: true)
        zoom.bezelStyle = .texturedRounded
        // the first item is what the button reads; the sizes follow. (Made as
        // menu items, because a pop-up button will not hold a title twice.)
        let sizes = NSMenu()
        for title in ["100%", "25%", "50%", "75%", "100%", "125%", "150%", "200%", "300%", "400%"] {
            sizes.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
        zoom.menu = sizes
        zoom.target = self
        zoom.action = #selector(zoomChosen(_:))
        zoom.toolTip = "The size the workspace is shown at"
        zoom.translatesAutoresizingMaskIntoConstraints = false
        zoom.widthAnchor.constraint(equalToConstant: 76).isActive = true
        
        // What the bar has to say is at the left; the controls are together
        // at the right, in the middle of the height of the bar.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [runStatusLabel, spacer, check, run, stop, notebook, zoom])
        stack.setCustomSpacing(14, after: stop)
        stack.setCustomSpacing(14, after: notebook)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        bar.addSubview(separator)
        view.addSubview(bar)
        
        // the workspace used to start at the top of the view
        for constraint in view.constraints where constraint.firstAttribute == .top && constraint.secondAttribute == .top {
            if (constraint.firstItem === content && constraint.secondItem === view) || (constraint.firstItem === view && constraint.secondItem === content) {
                constraint.isActive = false
            }
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: AnalysisViewController.analysisBarHeight),
            content.topAnchor.constraint(equalTo: bar.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            notebook.widthAnchor.constraint(equalToConstant: AnalysisViewController.notebookIconSize),
            notebook.heightAnchor.constraint(equalToConstant: AnalysisViewController.notebookIconSize),
        ])
        notebookButton = notebook
        zoomPopUp = zoom
        analysisBar = bar
        checkButton = check
        runButton = run
        stopButton = stop
    }
    
    // MARK: - The outcome of a check
    
    /// Say in the bar how a check came out. It stays until the analysis is run or checked again.
    func showCheckResult(errors: Int, warnings: Int) {
        func count(_ n: Int, _ one: String, _ many: String) -> String { return n == 1 ? "1 \(one)" : "\(n) \(many)" }
        let symbol: String, text: String, color: NSColor
        if errors > 0 {
            symbol = "xmark.circle.fill"
            text = "Check failed: " + count(errors, "problem", "problems")
            color = .systemRed
        } else if warnings > 0 {
            symbol = "exclamationmark.triangle.fill"
            text = "Check passed, with " + count(warnings, "warning", "warnings")
            color = .systemOrange
        } else {
            symbol = "checkmark.circle.fill"
            text = "Check passed: ready to run"
            color = .systemGreen
        }
        let result = NSMutableAttributedString()
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [color])) {
            let attachment = NSTextAttachment()
            attachment.image = image
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " "))
        }
        result.append(NSAttributedString(string: text, attributes: [.foregroundColor: errors > 0 ? color : NSColor.labelColor,
                                                                    .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]))
        runStatusLabel.attributedStringValue = result
        checkResultText = text
    }
    
    /// What the bar says about the last check, if it is showing.
    private(set) var checkResultText: String?
    
    // MARK: - The strip of tools
    
    /// The tools are in one row, from the left, in the middle of the height of their strip.
    func layOutToolStrip() {
        guard let toolView = toolView, let scrollView = toolView.enclosingScrollView,
              let layout = toolView.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        let side = AnalysisViewController.toolIconSize
        let height = scrollView.contentView.bounds.height
        let above = max(((height - side) / 2).rounded(.down), 0)
        let insets = NSEdgeInsets(top: above, left: 14, bottom: max(height - side - above, 0), right: 14)
        let current = layout.sectionInset
        if layout.scrollDirection != .horizontal || layout.itemSize != NSSize(width: side, height: side)
            || current.top != insets.top || current.bottom != insets.bottom || current.left != insets.left {
            layout.scrollDirection = .horizontal
            layout.itemSize = NSSize(width: side, height: side)
            layout.minimumLineSpacing = 12          // between one tool and the next
            layout.minimumInteritemSpacing = 0
            layout.sectionInset = insets
            layout.invalidateLayout()
        }
    }
    
    override func viewDidLayout() {
        super.viewDidLayout()
        layOutToolStrip()
    }
    
    /// Run and Check are offered when nothing is running, Stop when something is.
    @objc func analysisRunDidChange(notification: Notification) {
        guard let runner = notification.object as? AnalysisRunner, runner.analysis === canvasViewController?.analysis else { return }
        runButton?.isEnabled = !runner.isRunning
        checkButton?.isEnabled = !runner.isRunning
        stopButton?.isEnabled = runner.isRunning
        checkResultText = nil
        runStatusLabel.textColor = .secondaryLabelColor
        if runner.isRunning, let tool = runner.currentTool {
            let pass = runner.currentPass.map { " (pass \($0.pass) of \($0.of) of the loop)" } ?? ""
            runStatusLabel.stringValue = "Running: \(tool.descriptiveName)\(pass)"
        } else {
            runStatusLabel.stringValue = ""
        }
    }
    
    /// A size was chosen for the workspace.
    @objc func zoomChosen(_ sender: NSPopUpButton) {
        canvasViewController?.magnify(sender)
    }
    
    @objc func notebookClicked(_ sender: Any?) {
        (view.window?.windowController as? MainWindowController)?.showNotebookWindow()
    }

    func registerForDragAndDrop() {
        toolView.registerForDraggedTypes([NSPasteboard.PasteboardType.URL])
        toolView.setDraggingSourceOperationMask(.every, forLocal: true)
    }
    
// Putting an analysis on the canvas
    func setCanvasToDefault() {
        canvasViewController?.analysis = nil
    }
    func addAnalysisToCanvas(analysis: Analysis){
        canvasViewController?.analysis = analysis
    }
    
  
}

// MARK: - NSCollectionViewDelegate methods for handling drag from the collection view

extension AnalysisViewController: NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexes: IndexSet, with event: NSEvent) -> Bool {
        return true
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let name = tools[indexPath.item].rawValue
        return name as NSString
    }
        
}


// MARK: - NSCollectionViewDataSource methods

extension AnalysisViewController: NSCollectionViewDataSource {
    
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return ToolType.allCases.count
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tool = toolView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "Tool"), for: indexPath) as! Tool
        tool.name = tools[indexPath.item].rawValue
        tool.image = NSImage(named: tools[indexPath.item].rawValue)
        return tool
    }
    
    
}


