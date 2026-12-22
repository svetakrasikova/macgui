//
//  AnalysisViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/4/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class AnalysisViewController: NSViewController {
    
    /// The tools of the strip are in groups, in the order they are used in an analysis. Each
    /// group has a name, shown above it, and its tools in two rows.
    static let toolGroups: [(name: String, rows: [[ToolType]])] = [
        ("Data", [[.readdata, .readtree, .readtaxa, .readnumbers], [.align, .concatenate, .datafilter, .partition]]),
        ("Model", [[.model], [.simulate]]),
        ("Inference", [[.mcmc, .bootstrap], [.parsimony, .loop]]),
        ("Results", [[.treeset, .treesetsummary, .treesetdiagnose, .root, .mds, .treecompare], [.numberset, .numbersetsummary, .numbersetdiagnose, .historyset, .historysetsummary, .alignmentset, .alignmentsetsummary, .alignmentcompare]]),
    ]

    /// The tools of a group, in the order the strip is given them: it fills a column at a time,
    /// from the top, so they are given a column at a time.
    static func tools(ofGroup group: Int) -> [ToolType] {
        let rows = toolGroups[group].rows
        let columns = rows.map { $0.count }.max() ?? 0
        return (0..<columns).flatMap { column in rows.compactMap { column < $0.count ? $0[column] : nil } }
    }

    /// Every tool of the strip, group after group.
    let tools: [ToolType] = AnalysisViewController.toolGroups.indices.flatMap { AnalysisViewController.tools(ofGroup: $0) }

    /// The names of the groups, above them in the strip, and the lines between one group and the next.
    private(set) var groupLabels: [NSTextField] = []
    private var groupDividers: [NSBox] = []
    /// The line from the name of each group to the right edge of the group.
    private(set) var groupLines: [NSBox] = []

    /// The height of the name of a group, and the room between two groups (a line is in the middle of it).
    static let groupNameHeight: CGFloat = 16
    static let groupGap: CGFloat = 22
    
    var canvasViewController: CanvasViewController? {
        return children[0] as? CanvasViewController
    }
    
    @IBOutlet weak var toolView: NSCollectionView!
    
    
    
    /// The bar above the Analysis Workspace, with the controls that act on the analysis.
    private(set) var analysisBar: NSView?
    private(set) var checkButton: NSButton?
    private(set) var runButton: NSButton?
    private(set) var stopButton: NSButton?
    /// The padlock: closed when the analysis is locked.
    private(set) var lockButton: NSButton?
    private let runStatusLabel = NSTextField(labelWithString: "")
    
    static let analysisBarHeight: CGFloat = 46
    
    /// The tools are in this many rows in their strip.
    static let toolRows = 2
    
    /// The room between one row of tools and the next.
    static let toolRowGap: CGFloat = 8
    
    /// The side of the picture of the lab notebook: as high as the rows of tools beside it.
    static let notebookIconSize: CGFloat = CGFloat(toolRows) * toolIconSize + CGFloat(toolRows - 1) * toolRowGap
    
    /// The height of the strip of tools below the workspace.
    static let toolStripHeight: CGFloat = notebookIconSize + 20 + groupNameHeight
    
    /// The tool at a place in the strip: of a group (a section of the strip), and in it.
    func tool(at indexPath: IndexPath) -> ToolType {
        let group = AnalysisViewController.tools(ofGroup: min(max(indexPath.section, 0), AnalysisViewController.toolGroups.count - 1))
        return group[min(max(indexPath.item, 0), group.count - 1)]
    }
    
    /// The lab notebook of the analysis: the first thing in the strip of tools.
    private(set) var notebookButton: NSButton?
    
    /// The selector of the size the workspace is shown at, at the right end of the bar.
    private(set) var zoomPopUp: NSPopUpButton?
    private(set) var homeButton: NSButton?

    /// Shows the key to the colors and shapes of the inlets and outlets.
    private(set) var keyButton: NSButton?
    private(set) var keyPopover: NSPopover?

    /// Show the key below its button; pressing the button again, or clicking elsewhere, closes it.
    @objc func showConnectorKey(_ sender: Any?) {
        if let popover = keyPopover, popover.isShown {
            popover.close()
            return
        }
        guard let button = keyButton else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = ConnectorKeyViewController()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        keyPopover = popover
    }

    /// Home is offered when there is something on the workspace.
    @objc func canvasObjectsDidChange(_ notification: Notification) {
        guard let canvas = canvasViewController, notification.object as AnyObject? === canvas else { return }
        homeButton?.isEnabled = !canvas.canvasObjects.isEmpty
    }
    
    /// What the bar says: the state of a run, or the outcome of a check. At its left end.
    var statusLabel: NSTextField { return runStatusLabel }
    
    /// The side of a tool in the strip of tools below the workspace.
    static let toolIconSize: CGFloat = 64
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerForDragAndDrop()
        addAnalysisBar()
        layOutToolStrip()
        NotificationCenter.default.addObserver(self, selector: #selector(analysisRunDidChange(notification:)), name: .analysisRunDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(paupLocationDidChange(notification:)), name: .paupLocationDidChange, object: nil)
    }

    /// PAUP* was chosen or forgotten: the PAUP* Tool is shown unlocked or locked.
    @objc private func paupLocationDidChange(notification: Notification) {
        for item in toolView.visibleItems() { (item as? Tool)?.showLockedState() }
    }
    
    private func barButton(_ title: String, symbol: String, action: Selector, toolTip: String) -> NSButton {
        // the action goes up the responder chain to the window controller
        let button = BarButton(title: title, target: nil, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        button.imagePosition = .imageLeading
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.toolTip = toolTip
        button.showEnabledState()
        return button
    }
    
    /// Put a bar between the window's toolbar and the workspace, and move the workspace down to make room.
    private func addAnalysisBar() {
        guard let content = view.subviews.first else { return }
        
        let bar = WindowDragBar()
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
        let lock = barButton("Lock", symbol: "lock.open", action: #selector(MainWindowController.toggleLock(_:)), toolTip: "")
        runStatusLabel.textColor = .labelColor
        runStatusLabel.lineBreakMode = .byTruncatingTail
        runStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        // the lab notebook of the analysis; it is put at the head of the strip of tools (see layOutToolStrip)
        let notebook = NSButton(image: NSImage(named: "Notebook") ?? NSImage(), target: self, action: #selector(notebookClicked(_:)))
        notebook.isBordered = false
        notebook.imageScaling = .scaleProportionallyUpOrDown
        notebook.toolTip = "Open the lab notebook of this analysis"
        notebook.setAccessibilityLabel("Lab Notebook")
        
        // the size the workspace is shown at
        let zoom = NSPopUpButton(frame: .zero, pullsDown: true)
        zoom.bezelStyle = .texturedRounded
        // the first item is what the button reads; the sizes follow. (Made as
        // menu items, because a pop-up button will not hold a title twice.)
        let sizes = NSMenu()
        for title in ["100%"] + GenericCanvasViewController.sizes.map({ "\($0)%" }) {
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
        // (the main window's help button is in its bar, at the right: its foot is the strip of tools)
        let help = HelpButton(anchor: "workspace")
        // Home: back to the tools, from wherever the workspace has been scrolled to
        let home = barButton("Home", symbol: "house", action: #selector(MainWindowController.goHome(_:)), toolTip: "Home: show the middle of the tools of the analysis")
        home.isEnabled = false
        // Key: what the colors and the shapes of the inlets and outlets mean
        let key = barButton("Key", symbol: "list.bullet", action: #selector(showConnectorKey(_:)), toolTip: "Key: what the colors and shapes of the inlets and outlets mean")
        key.target = self
        let stack = NSStackView(views: [runStatusLabel, spacer, check, run, stop, lock, home, key, zoom, help])
        stack.setCustomSpacing(16, after: stop)
        stack.setCustomSpacing(16, after: lock)
        stack.setCustomSpacing(12, after: zoom)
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
        ])
        notebookButton = notebook
        zoomPopUp = zoom
        analysisBar = bar
        homeButton = home
        keyButton = key
        NotificationCenter.default.addObserver(self, selector: #selector(canvasObjectsDidChange(_:)), name: GenericCanvasViewController.objectsDidChange, object: nil)
        checkButton = check
        runButton = run
        stopButton = stop
        lockButton = lock
        NotificationCenter.default.addObserver(self, selector: #selector(analysisLockDidChange(notification:)), name: .analysisLockDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(analysisLockRefusedChange(notification:)), name: .analysisLockRefusedChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(analysisLockDidChange(notification:)), name: .didUpdateAnalysis, object: nil)
        showLockState()
    }

    // MARK: - The lock of the analysis

    /// The padlock and the Run button show whether the analysis is locked.
    func showLockState() {
        // (the bar is made before the workspace is: there may be no canvas yet)
        let analysis = (children.first as? CanvasViewController)?.analysis
        let isLocked = analysis?.isLocked == true
        let isRunning = AnalysisRunner.runningAnalysis != nil && AnalysisRunner.runningAnalysis === analysis
        lockButton?.title = isLocked ? "Locked" : "Lock"
        lockButton?.image = NSImage(systemSymbolName: isLocked ? "lock.fill" : "lock.open", accessibilityDescription: isLocked ? "Locked" : "Lock")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        lockButton?.toolTip = isLocked ? "This analysis is locked: it cannot be run, and tools cannot be added, deleted, joined or unjoined. Click to unlock it."
                                       : "Lock Analysis: keep the analysis from being run or its workspace from being changed, so that its results stay those of what it shows"
        lockButton?.isEnabled = !isRunning
        runButton?.isEnabled = !isRunning && !isLocked
        runButton?.toolTip = isLocked ? "The analysis is locked. Unlock it to run it." : "Run Analysis: run the tools in order"
        for button in [runButton, lockButton] { (button as? BarButton)?.showEnabledState() }
        if !isLocked, runStatusLabel.stringValue == Analysis.lockedNote { runStatusLabel.stringValue = "" }
    }

    @objc func analysisLockDidChange(notification: Notification) {
        if let analysis = notification.object as? Analysis, analysis !== (children.first as? CanvasViewController)?.analysis { return }
        showLockState()
    }

    /// Something was tried that a locked analysis does not allow: the bar says why nothing happened.
    @objc func analysisLockRefusedChange(notification: Notification) {
        guard let analysis = notification.object as? Analysis, analysis === (children.first as? CanvasViewController)?.analysis else { return }
        NSSound.beep()
        runStatusLabel.textColor = .labelColor
        runStatusLabel.stringValue = Analysis.lockedNote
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
    
    /// The tools are in two rows, from the left, in their groups; the name of each group is above it.
    func layOutToolStrip() {
        guard let toolView = toolView, let scrollView = toolView.enclosingScrollView,
              let layout = toolView.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        // the strip is high enough for the tools at their size
        for constraint in scrollView.constraints where constraint.firstAttribute == .height && constraint.secondItem == nil {
            if constraint.constant != AnalysisViewController.toolStripHeight { constraint.constant = AnalysisViewController.toolStripHeight }
        }
        let side = AnalysisViewController.toolIconSize
        let height = scrollView.contentView.bounds.height
        let rowGap = AnalysisViewController.toolRowGap
        let rowsHeight = AnalysisViewController.notebookIconSize
        let nameHeight = AnalysisViewController.groupNameHeight
        // the rows, with the names of the groups over them, are in the middle of the height of the strip
        let above = max(((height - rowsHeight - nameHeight) / 2).rounded(.down), 0) + nameHeight
        // The lab notebook is the first thing in the strip, as high as the rows of
        // tools; the tools follow it. It is in the strip itself, and scrolls with them.
        let margin: CGFloat = 14, gap: CGFloat = 10
        var left = margin
        if let notebook = notebookButton {
            if notebook.superview !== toolView {
                notebook.removeFromSuperview()
                toolView.addSubview(notebook)
            }
            let size = AnalysisViewController.notebookIconSize
            let y = toolView.isFlipped ? above : max(toolView.bounds.height - above - size, 0)
            let frame = NSRect(x: margin, y: y, width: size, height: size)
            if notebook.frame != frame { notebook.frame = frame }
            left += size + gap + 6      // a little more than between two tools: it is not one of them
        }
        let insets = NSEdgeInsets(top: above, left: left, bottom: max(height - rowsHeight - above, 0), right: margin)
        let current = layout.sectionInset
        if layout.scrollDirection != .horizontal || layout.itemSize != NSSize(width: side, height: side)
            || current.top != insets.top || current.bottom != insets.bottom || current.left != insets.left
            || layout.minimumInteritemSpacing != rowGap {
            layout.scrollDirection = .horizontal
            layout.itemSize = NSSize(width: side, height: side)
            layout.minimumLineSpacing = gap         // between one tool and the next in its row
            layout.minimumInteritemSpacing = rowGap // between the rows
            layout.sectionInset = insets
            layout.invalidateLayout()
        }
        stripInsets = insets
        layOutGroupNames()
        // level with the first row of tools, wherever the strip has put them
        if let notebook = notebookButton, toolView.numberOfSections > 0, toolView.numberOfItems(inSection: 0) > 0,
           let first = toolView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame, first.height > 0,
           notebook.frame.minY != first.minY {
            notebook.setFrameOrigin(NSPoint(x: notebook.frame.minX, y: first.minY))
        }
    }
    
    /// The room around the first group of tools. The groups after it have the room between two
    /// groups at their left, in place of that for the notebook.
    private var stripInsets = NSEdgeInsets()

    func insets(ofGroup group: Int) -> NSEdgeInsets {
        var insets = stripInsets
        let last = AnalysisViewController.toolGroups.count - 1
        if group > 0 { insets.left = AnalysisViewController.groupGap / 2 }
        if group < last { insets.right = AnalysisViewController.groupGap / 2 }
        return insets
    }

    /// The name of each group is above its first tool, and a line is between one group and the next.
    private func layOutGroupNames() {
        guard let toolView = toolView else { return }
        let groups = AnalysisViewController.toolGroups
        if groupLabels.count != groups.count {
            groupLabels.forEach { $0.removeFromSuperview() }
            groupDividers.forEach { $0.removeFromSuperview() }
            groupLines.forEach { $0.removeFromSuperview() }
            groupLabels = groups.map { group in
                let label = NSTextField(labelWithString: group.name)
                label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                label.textColor = .secondaryLabelColor
                label.setAccessibilityLabel("\(group.name) tools")
                toolView.addSubview(label)
                return label
            }
            groupLines = groups.map { _ in
                // in the color of the name it follows
                let line = NSBox()
                line.boxType = .custom
                line.borderWidth = 0
                line.fillColor = .secondaryLabelColor
                toolView.addSubview(line)
                return line
            }
            groupDividers = groups.dropFirst().map { _ in
                let line = NSBox()
                line.boxType = .separator
                toolView.addSubview(line)
                return line
            }
        }
        guard toolView.numberOfSections == groups.count else { return }
        let nameHeight = AnalysisViewController.groupNameHeight
        for (index, label) in groupLabels.enumerated() {
            guard toolView.numberOfItems(inSection: index) > 0,
                  let first = toolView.layoutAttributesForItem(at: IndexPath(item: 0, section: index))?.frame, first.height > 0 else { continue }
            let count = toolView.numberOfItems(inSection: index)
            let right = (0..<count).compactMap { toolView.layoutAttributesForItem(at: IndexPath(item: $0, section: index))?.frame.maxX }.max() ?? first.maxX
            // the rows of the group: the first tool is in the upper one
            let top = toolView.isFlipped ? first.minY : first.maxY
            label.sizeToFit()
            let y = toolView.isFlipped ? top - nameHeight : top + nameHeight - label.frame.height
            label.setFrameOrigin(NSPoint(x: first.minX, y: y))
            // a line from the name to the right edge of the group, level with the middle of the name
            let start = label.frame.maxX + 6
            groupLines[index].frame = NSRect(x: start, y: label.frame.midY.rounded(.down), width: max(right - start, 0), height: 1)
            if index > 0 {
                let rows = AnalysisViewController.notebookIconSize
                let lineY = toolView.isFlipped ? top - nameHeight : top - rows
                groupDividers[index - 1].frame = NSRect(x: first.minX - AnalysisViewController.groupGap / 2, y: lineY, width: 1, height: rows + nameHeight)
            }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layOutToolStrip()
    }
    
    /// Run and Check are offered when nothing is running, Stop when something is.
    @objc func analysisRunDidChange(notification: Notification) {
        guard let runner = notification.object as? AnalysisRunner, runner.analysis === canvasViewController?.analysis else { return }
        runButton?.isEnabled = !runner.isRunning && !runner.analysis.isLocked
        checkButton?.isEnabled = !runner.isRunning
        stopButton?.isEnabled = runner.isRunning
        lockButton?.isEnabled = !runner.isRunning
        for button in [runButton, checkButton, stopButton, lockButton] { (button as? BarButton)?.showEnabledState() }
        checkResultText = nil
        runStatusLabel.textColor = .labelColor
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

/// A button of the bar above the workspace. Its title is written in the full
/// color of text when the button can be used, so that it is plainly there,
/// and grayed when it cannot.
final class BarButton: NSButton {

    static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)

    override var isEnabled: Bool {
        didSet { showEnabledState() }
    }

    func showEnabledState() {
        let color: NSColor = isEnabled ? .labelColor : .tertiaryLabelColor
        attributedTitle = NSAttributedString(string: title, attributes: [.font: BarButton.titleFont, .foregroundColor: color])
        contentTintColor = color
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        showEnabledState()
    }
}

// MARK: - The key to the connectors

/// A connector as the key shows it: its shape, filled with its color.
final class ConnectorKeyMark: NSView {

    let shape: Connector.Shape
    let color: NSColor

    static let side: CGFloat = 14

    init(shape: Connector.Shape, color: NSColor) {
        self.shape = shape
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: ConnectorKeyMark.side, height: ConnectorKeyMark.side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: ConnectorKeyMark.side).isActive = true
        heightAnchor.constraint(equalToConstant: ConnectorKeyMark.side).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(Connector.path(of: shape, in: bounds.insetBy(dx: 1, dy: 1)))
        context.setFillColor(color.cgColor)
        // (a black mark has a lighter outline, to be seen where the key is dark)
        context.setStrokeColor((color == NSColor.black ? NSColor.gray : NSColor.darkGray).cgColor)
        context.setLineWidth(0.7)
        context.drawPath(using: .fillStroke)
    }
}

/// What the Key button of the bar shows: each kind of inlet and outlet with what it means,
/// and what each shape is for.
final class ConnectorKeyViewController: NSViewController {

    static let heading = "Inlet/Outlet Key"
    static let lead = "The shape and color of an inlet or outlet indicate what is passed into or from a tool."

    /// The name of a kind of connector as the key writes it: "Green triangle".
    static func name(of type: ConnectorType) -> String {
        let mark = Connector.mark(of: type)
        return mark.prefix(1).uppercased() + mark.dropFirst()
    }

    private(set) var rows: [(mark: ConnectorKeyMark, name: String, meaning: String)] = []

    private func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: size, weight: weight)
        label.textColor = color
        return label
    }

    private func row(_ mark: ConnectorKeyMark, _ name: String, _ meaning: String) -> NSView {
        // the mark says which it is; its name is for VoiceOver
        mark.setAccessibilityElement(true)
        mark.setAccessibilityRole(.image)
        mark.setAccessibilityLabel(name)
        let row = NSStackView(views: [mark, label(meaning)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        rows.append((mark, name, meaning))
        return row
    }

    override func loadView() {
        let width: CGFloat = 340
        let lead = NSTextField(wrappingLabelWithString: ConnectorKeyViewController.lead)
        lead.font = NSFont.systemFont(ofSize: 12)
        lead.textColor = .secondaryLabelColor
        lead.preferredMaxLayoutWidth = width
        var views: [NSView] = [label(ConnectorKeyViewController.heading, size: 13, weight: .semibold), lead]
        for entry in Connector.key {
            views.append(row(ConnectorKeyMark(shape: Connector.describe(type: entry.type).shape, color: Connector.getColor(type: entry.type)),
                             ConnectorKeyViewController.name(of: entry.type), entry.meaning))
        }
        let line = NSBox()
        line.boxType = .separator
        views.append(line)
        for entry in Connector.shapeKey {
            let name = entry.shape.rawValue
            views.append(row(ConnectorKeyMark(shape: entry.shape, color: .tertiaryLabelColor), name.prefix(1).uppercased() + name.dropFirst(), entry.meaning))
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.setCustomSpacing(10, after: lead)
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: width + 32),
        ])
        view = content
    }
}

// MARK: - NSCollectionViewDelegate methods for handling drag from the collection view

extension AnalysisViewController: NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        // a tool that is locked (the PAUP* Tool, until PAUP* has been chosen) cannot be put in the workspace
        return !indexPaths.contains { tool(at: $0) == .parsimony && !PaupLocation.isAvailable }
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let name = tool(at: indexPath).rawValue
        return name as NSString
    }
        
}


// MARK: - The room around each group of tools

extension AnalysisViewController: NSCollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, insetForSectionAt section: Int) -> NSEdgeInsets {
        return insets(ofGroup: section)
    }
}

// MARK: - NSCollectionViewDataSource methods

extension AnalysisViewController: NSCollectionViewDataSource {
    
    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        return AnalysisViewController.toolGroups.count
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return AnalysisViewController.tools(ofGroup: section).count
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tool = toolView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "Tool"), for: indexPath) as! Tool
        tool.name = self.tool(at: indexPath).rawValue
        tool.image = NSImage(named: self.tool(at: indexPath).rawValue)
        return tool
    }
    
    
}




/// The bar under the title bar of the window. It looks of a piece with the title bar, so the
/// window is moved by it as it is by the title bar: by dragging any part of it that is not a control.
final class WindowDragBar: NSVisualEffectView {

    override var mouseDownCanMoveWindow: Bool { return true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            // as in a title bar: what a double click does is set in System Settings
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window?.performMiniaturize(nil)
            case "None": break
            default: window?.performZoom(nil)
            }
            return
        }
        window?.performDrag(with: event)
    }
}
