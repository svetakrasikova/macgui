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
    
    
    /// The lab notebook of the analysis, in the top right corner of its workspace.
    private(set) var notebookButton: NSButton?
    
    /// The bar above the Analysis Workspace, with the controls that act on the analysis.
    private(set) var analysisBar: NSView?
    private(set) var checkButton: NSButton?
    private(set) var runButton: NSButton?
    private(set) var stopButton: NSButton?
    private let runStatusLabel = NSTextField(labelWithString: "")
    
    static let analysisBarHeight: CGFloat = 44
    
    /// The side of the lab-notebook icon on the workspace.
    static let notebookIconSize: CGFloat = 84
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerForDragAndDrop()
        addAnalysisBar()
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
        
        // The notebook belongs to the analysis, so it lies on the workspace of
        // the analysis (each analysis has its own), not among the controls.
        let notebook = NSButton(image: NSImage(named: "Notebook") ?? NSImage(), target: self, action: #selector(notebookClicked(_:)))
        notebook.isBordered = false
        notebook.imageScaling = .scaleProportionallyUpOrDown
        notebook.toolTip = "Open the notebook of this analysis"
        notebook.setAccessibilityLabel("Notebook")
        notebook.translatesAutoresizingMaskIntoConstraints = false
        notebook.wantsLayer = true
        notebook.shadow = {
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            return shadow
        }()
        
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [check, run, stop, runStatusLabel, spacer])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        bar.addSubview(separator)
        view.addSubview(bar)
        view.addSubview(notebook, positioned: .above, relativeTo: nil)
        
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
            notebook.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            notebook.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 12),
        ])
        analysisBar = bar
        checkButton = check
        runButton = run
        stopButton = stop
        notebookButton = notebook
    }
    
    /// Run and Check are offered when nothing is running, Stop when something is.
    @objc func analysisRunDidChange(notification: Notification) {
        guard let runner = notification.object as? AnalysisRunner, runner.analysis === canvasViewController?.analysis else { return }
        runButton?.isEnabled = !runner.isRunning
        checkButton?.isEnabled = !runner.isRunning
        stopButton?.isEnabled = runner.isRunning
        if runner.isRunning, let tool = runner.currentTool {
            let pass = runner.currentPass.map { " (pass \($0.pass) of \($0.of) of the loop)" } ?? ""
            runStatusLabel.stringValue = "Running: \(tool.descriptiveName)\(pass)"
        } else {
            runStatusLabel.stringValue = ""
        }
    }
    
    @objc func notebookClicked(_ sender: Any?) {
        (view.window?.windowController as? MainWindowController)?.showNotebookWindow()
    }

    func registerForDragAndDrop() {
        toolView.registerForDraggedTypes([NSPasteboard.PasteboardType.URL])
        toolView.setDraggingSourceOperationMask(.every, forLocal: true)
    }
    
// Setting up the canvas according to the selected analysis in the navigator view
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


