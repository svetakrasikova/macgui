//
//  CanvasTool.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/12/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class CanvasToolViewController: CanvasObjectViewController, CanvasToolViewDelegate, ActionButtonDelegate, ToolObjectDelegate {

    
    @IBOutlet weak var inspectorButton: ActionButton!
    @IBOutlet weak var infoButton: ActionButton!
    @IBOutlet weak var inletsScrollView: NSScrollView!
    @IBOutlet weak var outletsScrollView: NSScrollView!
    @IBOutlet weak var inlets: NSCollectionView!
    @IBOutlet weak var outlets: NSCollectionView!
    @IBOutlet weak var imageView: NSImageView!

    
    var image: NSImage {
        guard let tool = self.tool else {
            return NSImage(named: "AppIcon")!
        }
        let plain = NSImage(named: tool.name)!
        // a PAUP* Tool shows what it does
        if let search = tool as? Parsimony { return PaupTaskIcon.image(base: plain, tool: search) }
        return plain
    }

    /// What the tool was last drawn for: its task and its criterion.
    private var drawnTask: String?

    /// Draw a PAUP* Tool anew if what it does has changed. (What the tool does is said in its
    /// tool tip: see `PaupTaskIcon.toolTip(for:)`.)
    func updateTaskOfPaupTool() {
        guard isViewLoaded, let search = tool as? Parsimony else { return }
        // (the menu of a PAUP* Tool, on a click with the right button: its task can be changed)
        if view.menu == nil {
            let menu = NSMenu(title: "PAUP* Tool")
            menu.autoenablesItems = false
            menu.delegate = self
            view.menu = menu
            // (the icon covers the tool: the menu is its menu too, so that a click on it need
            // not be passed on to the view under it)
            imageView?.menu = menu
        }
        let task = "\(PaupTaskIcon.imageName(for: search) ?? PaupTaskIcon.symbolName(for: search) ?? "") \(PaupTaskIcon.caption(for: search))"
        guard task != drawnTask else { return }
        drawnTask = task
        imageView?.image = image
    }

    /// The tool tip of a PAUP* Tool says what the tool does.
    override func getDescriptiveToolName() -> String {
        if let search = tool as? Parsimony { return PaupTaskIcon.toolTip(for: search) }
        return super.getDescriptiveToolName()
    }

    var frame: NSRect {
        guard let tool = self.tool else {
                   return NSZeroRect
               }
        return tool.frameOnCanvas
    }
    
   
    var progressSpinner: ToolSpinner?
    
    /// A bar across the middle of the tool, shown while it works on a task
    /// whose progress is known.
    var progressBar: ToolProgressBar?
    
    /// A warning mark in the corner of a tool whose state is not resolved.
    var stateBadge: NSImageView?
    /// The mark of a tool whose results are of a run of the analysis as it was (see `MCMC.resultsAreOutOfDate`).
    var outOfDateBadge: NSImageView?
    /// The windows that show what the tool holds: they say it too.
    private var viewerWindows = NSHashTable<NSWindow>.weakObjects()

    /// Whether the tool holds results that are out of date.
    var holdsResultsOutOfDate: Bool {
        guard let tool = self.tool, tool is MCMC || hasContentsToInspect else { return false }
        return tool.outOfDateRun != nil
    }

    private func updateOutOfDateBadge() {
        let isOutOfDate = holdsResultsOutOfDate
        if isOutOfDate, outOfDateBadge == nil {
            let size: CGFloat = max(min(view.bounds.width, view.bounds.height) * 0.3, 12)
            // at the bottom, in the middle: clear of the magnifying glass, the inlets and the outlets
            let badge = NSImageView(frame: NSRect(x: ((view.bounds.width - size) / 2).rounded(), y: 1, width: size, height: size))
            badge.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "Out of date")
            badge.contentTintColor = .systemOrange
            badge.imageScaling = .scaleProportionallyUpOrDown
            badge.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
            badge.toolTip = MCMC.outOfDateNote
            view.addSubview(badge, positioned: .above, relativeTo: imageView)
            outOfDateBadge = badge
        }
        outOfDateBadge?.isHidden = !isOutOfDate
        // (only the line that was put there is taken away again)
        for window in viewerWindows.allObjects where isOutOfDate || window.subtitle == CanvasToolViewController.outOfDateSubtitle {
            window.subtitle = isOutOfDate ? CanvasToolViewController.outOfDateSubtitle : ""
        }
    }

    static let outOfDateSubtitle = "Out of date: the analysis has changed since this run"
    
    // MARK: - Tool Controller
    
    lazy var sheetViewController: SheetViewController = {
        let vc = NSStoryboard.loadVC(StoryBoardName.modalSheet)  as! SheetViewController
        vc.tool = self.tool
        return vc
    }()

    
    // MARK: - Matrix Inspector Window
    
    private var _matrixInspectorWindowController: InspectorWindowController? = nil
    
    func resetMatrixInspectorWindowController(){
        _matrixInspectorWindowController = nil
    }
    
    var matrixInspectorWindowController: InspectorWindowController {
        if _matrixInspectorWindowController == nil {
            _matrixInspectorWindowController = NSStoryboard.loadWC(StoryBoardName.matrixInspector) as? InspectorWindowController
            _matrixInspectorWindowController!.dataMatrices = (self.tool as! DataTool).dataMatrices
            _matrixInspectorWindowController!.toolType = self.tool?.descriptiveName
            _matrixInspectorWindowController!.tool = self.tool as? Connectable
            // the window opens with the size it was given for this tool, or wide enough to read a matrix in
            if let window = _matrixInspectorWindowController!.window, let tool = self.tool as? DataTool {
                var size = DataTool.matrixWindowDefaultSize
                if tool.matrixWindowSize.count == 2 { size = NSSize(width: tool.matrixWindowSize[0], height: tool.matrixWindowSize[1]) }
                if let screen = (self.view.window?.screen ?? NSScreen.main)?.visibleFrame.size {
                    size = NSSize(width: min(size.width, screen.width), height: min(size.height, screen.height))
                }
                window.setContentSize(NSSize(width: max(size.width, 480), height: max(size.height, 270)))
                window.center()
                NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak tool, weak window] _ in
                    guard let tool = tool, let size = window?.contentView?.frame.size else { return }
                    tool.matrixWindowSize = [Double(size.width), Double(size.height)]
                }
            }
        }
        return _matrixInspectorWindowController!
    }
    
    
    // MARK: - Read Numbers Window

    /// The window that shows the tables of numbers of a Read Numbers tool.
    private(set) var numberTablesWindowController: NumberTablesWindowController?
    
    private var _readNumbersWindowController: InspectorWindowController? = nil
    
    func resetReadNumbersWindowController(){
        _readNumbersWindowController = nil
    }
    
    var readNumbersWindowController: InspectorWindowController {
        if _readNumbersWindowController == nil {
            _readNumbersWindowController = NSStoryboard.loadWC(StoryBoardName.readNumbersInspector) as? InspectorWindowController
            _readNumbersWindowController!.numberData = (self.tool as! DataTool).numberData
            _readNumbersWindowController!.toolType = self.tool?.descriptiveName
        }
        return _readNumbersWindowController!
    }
    
    
    
    // MARK: - Parsimony Tool Window
    
    private var _parsimonyWindowController: TablessWindowController? = nil
    
    func resetParsimonyWindowController(){
        _parsimonyWindowController = nil
    }
    
    var parsimonyWindowController: TablessWindowController {
        if _parsimonyWindowController == nil {
            _parsimonyWindowController = NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController
            _parsimonyWindowController?.tool = self.tool as? Parsimony
            _parsimonyWindowController!.toolType = self.tool?.descriptiveName
            // (the page of what PAUP* printed, after those of the settings)
            _ = _parsimonyWindowController!.window
            PaupOutputViewController.add(to: _parsimonyWindowController!, tool: self.tool as? Parsimony)
            PaupOutputViewController.showPages(of: _parsimonyWindowController!, for: (self.tool as? Parsimony)?.task)
        }
        return _parsimonyWindowController!
    }
    
    
    // MARK: - MCMC Tool Window
    
    private var _mcmcWindowController: MCMCWindowController? = nil
    
    /// Kept while the tool exists, so that a running analysis stays in view
    /// when the window is closed and opened again.
    var mcmcWindowController: MCMCWindowController? {
        if _mcmcWindowController == nil, let mcmc = self.tool as? MCMC {
            _mcmcWindowController = MCMCWindowController(tool: mcmc)
        }
        return _mcmcWindowController
    }
    
    // MARK: - Numbers Tool Window
    
    private var _numberSetWindowController: NumberSetWindowController? = nil
    
    var numberSetWindowController: NumberSetWindowController? {
        if _numberSetWindowController == nil, let numberSet = self.tool as? NumberSet {
            _numberSetWindowController = NumberSetWindowController(tool: numberSet)
        }
        return _numberSetWindowController
    }
    
    // MARK: - History Set Window

    private var _historySetWindowController: HistorySetWindowController? = nil

    var historySetWindowController: HistorySetWindowController? {
        if _historySetWindowController == nil, let historySet = self.tool as? HistorySet {
            _historySetWindowController = HistorySetWindowController(tool: historySet)
        }
        return _historySetWindowController
    }

    // MARK: - Alignment Set Window

    private var _alignmentSetWindowController: AlignmentSetWindowController? = nil

    var alignmentSetWindowController: AlignmentSetWindowController? {
        if _alignmentSetWindowController == nil, let alignmentSet = self.tool as? AlignmentSet {
            _alignmentSetWindowController = AlignmentSetWindowController(tool: alignmentSet)
        }
        return _alignmentSetWindowController
    }

    // MARK: - Summary Tool Windows
    
    private var _numberSetSummaryWindowController: NumberSetSummaryWindowController? = nil
    
    var numberSetSummaryWindowController: NumberSetSummaryWindowController? {
        if _numberSetSummaryWindowController == nil, let summary = self.tool as? NumberSetSummary {
            _numberSetSummaryWindowController = NumberSetSummaryWindowController(tool: summary)
        }
        return _numberSetSummaryWindowController
    }
    
    private var _historySetSummaryWindowController: HistorySetSummaryWindowController? = nil

    var historySetSummaryWindowController: HistorySetSummaryWindowController? {
        if _historySetSummaryWindowController == nil, let summary = self.tool as? HistorySetSummary {
            _historySetSummaryWindowController = HistorySetSummaryWindowController(tool: summary)
        }
        return _historySetSummaryWindowController
    }

    private var _alignmentSetSummaryWindowController: AlignmentSetSummaryWindowController? = nil

    var alignmentSetSummaryWindowController: AlignmentSetSummaryWindowController? {
        if _alignmentSetSummaryWindowController == nil, let summary = self.tool as? AlignmentSetSummary {
            _alignmentSetSummaryWindowController = AlignmentSetSummaryWindowController(tool: summary)
        }
        return _alignmentSetSummaryWindowController
    }

    private var _diagnosisWindowController: DiagnosisWindowController? = nil

    /// The window that shows what a Diagnose tool finds.
    var diagnosisWindowController: DiagnosisWindowController? {
        if _diagnosisWindowController == nil, let diagnose = self.tool as? Diagnose {
            _diagnosisWindowController = DiagnosisWindowController(tool: diagnose)
        }
        return _diagnosisWindowController
    }

    /// The window of the distances of a Distance Matrix tool, opened with its magnifying glass.
    private(set) var paupDistancesWindowController: NSWindowController?

    func showDistancesOfPaupTool() {
        guard let tool = self.tool as? Parsimony else { return }
        if paupDistancesWindowController == nil {
            let page = PaupDistancesViewController()
            page.tool = tool
            let window = NSWindow(contentViewController: page)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = "Distances"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 640, height: 420))
            paupDistancesWindowController = NSWindowController(window: window)
        }
        paupDistancesWindowController?.showWindow(self)
    }

    /// The window of the results of a PAUP* Tool that works on trees, opened with its magnifying glass.
    private(set) var paupResultsWindowController: NSWindowController?

    func showResultsOfPaupTool() {
        guard let tool = self.tool as? Parsimony else { return }
        if paupResultsWindowController == nil {
            let page = PaupResultsViewController()
            page.tool = tool
            let window = NSWindow(contentViewController: page)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = "Results"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 520, height: 380))
            paupResultsWindowController = NSWindowController(window: window)
        }
        paupResultsWindowController?.showWindow(self)
    }

    private var _compareTreesWindowController: CompareTreesWindowController? = nil
    /// The window of a Compare Alignments tool, once it has been opened.
    private(set) var compareAlignmentsWindowController: CompareAlignmentsWindowController?

    /// The window of a Compare Trees tool: the distances between its trees.
    var compareTreesWindowController: CompareTreesWindowController? {
        if _compareTreesWindowController == nil, let compare = self.tool as? CompareTrees {
            _compareTreesWindowController = CompareTreesWindowController(tool: compare)
        }
        return _compareTreesWindowController
    }

    private var _mdsWindowController: MDSWindowController? = nil

    /// The window of an MDS Tool: the plot of the trees.
    var mdsWindowController: MDSWindowController? {
        if _mdsWindowController == nil, let mds = self.tool as? MDSTool {
            _mdsWindowController = MDSWindowController(tool: mds)
        }
        return _mdsWindowController
    }

    /// The window that shows the consensus tree of a Tree Set Summary tool.
    private(set) var consensusWindowController: TreeCloseUpWindowController?
    
    // MARK: - A consensus that follows a chain that is running

    private var consensusObservation: NSKeyValueObservation?
    /// How many trees the consensus that is showing is of.
    private(set) var consensusTreeCount = 0

    /// Works the consensus out again, away from the main thread, as the Tree Set is given more trees.
    private(set) lazy var consensusRefresher: BackgroundRefresher = {
        let refresher = BackgroundRefresher()
        refresher.minimumInterval = 2.0
        refresher.makeJob = { [weak self] in
            guard let self = self, let summary = self.tool as? TreeSetSummary, summary.kind == .consensus, let source = summary.source,
                  let controller = self.consensusWindowController, controller.window?.isVisible == true else { return nil }
            // what the consensus is of, and how it is made, as they are now
            let trees = summary.trees
            guard trees.count != self.consensusTreeCount, !trees.isEmpty else { return nil }
            let threshold = summary.threshold, outgroup = source.outgroup, rooted = source.keepsRootOfTrees
            let dates = summary.showsNodeAges && rooted
            return {
                let made = MajorityRuleConsensus(trees: trees, threshold: threshold, outgroup: outgroup, rooted: rooted)
                // (the ages of its nodes, with their intervals, if the trees have times)
                if dates, let tree = made?.tree { NodeAges.date(tree, from: trees, setsHeights: true) }
                return { [weak self] in
                    guard let self = self, let made = made, let controller = self.consensusWindowController, controller.window?.isVisible == true else { return }
                    self.consensusTreeCount = made.treeCount
                    controller.show(tree: made.tree, title: threshold <= 0.5 ? "Majority-Rule Consensus of \(made.treeCount) Trees"
                        : String(format: "Consensus of %d trees: groups in more than %.0f%% of them", made.treeCount, threshold * 100))
                }
            }
        }
        return refresher
    }()

    /// While the window of a consensus is open, it follows the Tree Set: a chain that is running
    /// gives the set more trees, and the consensus is made of them, in the background. (The MAP
    /// and MCC trees are made by RevBayes, which is busy while a chain runs.)
    private func followTreesForConsensus(of summary: TreeSetSummary) {
        consensusObservation = nil
        guard summary.kind == .consensus, let source = summary.source else { return }
        consensusTreeCount = summary.trees.count
        consensusObservation = source.observe(\.trees) { [weak self] _, _ in
            self?.consensusRefresher.request()
        }
    }

    /// Work out the tree that sums up the trees (the consensus, or the MAP or MCC tree) and show it.
    /// The window that shows the trees of a credible set.
    private var credibleSetWindowController: TreeInspectorWindowController?

    /// The bar of the window that shows the summary, where the kind of summary is chosen.
    private(set) var summaryBar: TreeSummaryBar?
    /// The window that shows the summary.
    private(set) weak var summaryWindow: NSWindow?

    /// Give the window that shows a summary its bar, and put it where the window before it was.
    private func setUpSummaryWindow(_ window: NSWindow?, of summary: TreeSetSummary, inPlaceOf frame: NSRect?) {
        guard let window = window else { return }
        let bar = TreeSummaryBar(summary: summary)
        bar.onChange = { [weak self] choice in self?.summaryChosen(choice) }
        window.addTitlebarAccessoryViewController(bar)
        summaryBar = bar
        summaryWindow = window
        if let frame = frame { window.setFrame(frame, display: true) }
    }

    /// Something else was chosen in the bar of the window: show that summary. If it cannot be
    /// shown, the tool and the bar keep what they had.
    func summaryChosen(_ choice: TreeSetSummary.Choice) {
        guard let summary = self.tool as? TreeSetSummary else { return }
        let before = summary.choice
        guard choice != before else { return }
        summary.choice = choice
        if !showConsensusTree() {
            summary.choice = before
            summaryBar?.showSettingsOfTool()
        }
    }

    /// Show the summary of the trees in its window. Says why if it cannot be shown.
    /// - Returns: whether the summary is shown.
    @discardableResult
    func showConsensusTree() -> Bool {
        guard let summary = self.tool as? TreeSetSummary else { return false }
        func say(_ message: String, _ detail: String = "") -> Bool {
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            alert.runModal()
            return false
        }
        if summary.source == nil { return say("Connect a Tree Set tool to this tool.") }
        if !summary.kind.isOfStates && summary.trees.isEmpty {
            // without sampled trees there is no window to choose the kind in: the states can be chosen here
            let kinds = summary.stateKindsRecorded
            guard !kinds.isEmpty else { return say("The Tree Set tool has no trees yet.") }
            let alert = NSAlert()
            alert.messageText = "The Tree Set tool has no trees yet."
            alert.informativeText = "The MCMC Tool records the states of a character. You can summarize those on the tree of the model."
            for kind in kinds { alert.addButton(withTitle: kind.title) }
            alert.addButton(withTitle: "Cancel")
            let place = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard kinds.indices.contains(place) else { return false }
            let before = summary.kind
            summary.kind = kinds[place]
            if showConsensusTree() { return true }
            summary.kind = before
            return false
        }
        // RevBayes makes the MAP and MCC trees, and does one thing at a time
        if summary.kind != .consensus, summary.kind != .credibleSet, summary.analysis.tools.contains(where: { ($0 as? MCMC)?.isRunning ?? false }) {
            return say("RevBayes is running an analysis.", "The \(summary.kind.title) can be made when the analysis is done.")
        }
        // the window takes the place of the one that shows a summary now
        let place = summaryWindow?.isVisible == true ? summaryWindow?.frame : nil
        func viewerOptions() -> TreeViewOptions {
            return TreeViewOptions(drawsBranchLengths: summary.drawsBranchLengths) { [weak summary] options in
                summary?.drawsBranchLengths = options.drawsBranchLengths
            }
        }
        if summary.kind == .credibleSet {
            // the trees of the set, most probable first, in the viewer of trees (the weight of each is its probability)
            guard let set = summary.credibleSet() else { return say("The tree could not be made.", "There are no trees to make a credible set of.") }
            guard let viewer = NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController else { return false }
            credibleSetWindowController?.close()
            consensusWindowController?.close()
            viewer.trees = set.members.map { $0.tree }
            viewer.options = viewerOptions()
            credibleSetWindowController = viewer
            viewer.showWindow(self)
            viewer.window?.title = String(format: "%.4g%% Credible Set: %d of %d Distinct Trees", set.level * 100, set.members.count, set.distinct)
            setUpSummaryWindow(viewer.window, of: summary, inPlaceOf: place)
            return true
        }
        do {
            if let runs = try summary.summaryTreesOfRuns() {
                // the tree of all the runs first, and then that of each run, in the viewer of trees
                let all = try summary.summaryTree()
                guard let viewer = NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController else { return false }
                credibleSetWindowController?.close()
                consensusWindowController?.close()
                viewer.trees = [all.tree] + runs.map { $0.tree }
                viewer.options = viewerOptions()
                credibleSetWindowController = viewer
                viewer.showWindow(self)
                let name = ["consensus": "Consensus", "map": "MAP Tree", "mcc": "MCC Tree"][summary.kind.rawValue] ?? "Summary"
                viewer.window?.title = "\(name) of All Runs (Tree 1), and of Each of \(runs.count) Runs (Trees 2 to \(runs.count + 1))"
                setUpSummaryWindow(viewer.window, of: summary, inPlaceOf: place)
                return true
            }
            let made = try summary.summaryTree()
            consensusWindowController?.close()
            credibleSetWindowController?.close()
            // (the bars of the ages are drawn along the tree when it is drawn by its branch lengths)
            if made.tree.hasNodeAges && !summary.drawsBranchLengths { summary.drawsBranchLengths = true }
            let controller = TreeCloseUpWindowController(tree: made.tree, title: made.title, options: viewerOptions())
            if summary.kind == .consensus && summary.threshold <= 0.5 { controller.window?.title = "Majority-Rule Consensus of \(made.treeCount) Trees" }
            consensusWindowController = controller
            setUpSummaryWindow(controller.window, of: summary, inPlaceOf: place)
            summaryBar?.agesText = { [weak controller] in controller.map { NodeAges.text(of: $0.tree) } ?? "" }
            controller.showWindow(self)
            controller.fillWindow()
            followTreesForConsensus(of: summary)
            return true
        } catch {
            return say("The tree could not be made.", error.localizedDescription)
        }
    }
    
    // MARK: - Tree Inspector Window
    
    /// The window that lists the taxa of a Read Taxa tool.
    private var taxaViewer: NSWindowController?

    private var _treeInspectorWindowController: TreeInspectorWindowController? = nil
    
    func resetTreeInspectorWindowController(){
        _treeInspectorWindowController = nil
    }
    
    var treeInspectorWindowController: TreeInspectorWindowController {
        if _treeInspectorWindowController == nil {
            _treeInspectorWindowController = NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController
            _treeInspectorWindowController!.trees = (self.tool as! DataTool).trees
            if let holder = self.tool as? DataTool {
                // how the trees are drawn is kept by the tool
                _treeInspectorWindowController!.options = TreeViewOptions(drawsBranchLengths: holder.drawsBranchLengths) { [weak holder] options in
                    holder?.drawsBranchLengths = options.drawsBranchLengths
                }
            }
            if let treeSet = self.tool as? TreeSet {
                // worked out once for the viewer, which asks for every tree it comes to
                let flags = treeSet.burninFlags
                _treeInspectorWindowController!.isBurnin = { index in index >= 0 && index < flags.count && flags[index] }
                // (as are which run each tree is of, and whether that run is passed on)
                let leftOut = treeSet.leftOutFlags
                _treeInspectorWindowController!.isLeftOut = { index in index >= 0 && index < leftOut.count && leftOut[index] }
                _treeInspectorWindowController!.runPlace = treeSet.runPlaces
                _treeInspectorWindowController!.indexOfRunPlace = treeSet.indexOfRunPlace
                // each tree is shown rooted as the Tree Set says
                _treeInspectorWindowController!.displayTree = { [weak treeSet] tree in treeSet?.displayTree(tree) ?? tree }
                // the viewer follows the Tree Set while a chain is filling it
                let viewer = _treeInspectorWindowController!
                viewer.treesObservation = treeSet.observe(\.trees) { [weak viewer, weak treeSet] _, _ in
                    viewer?.treesMayHaveChanged {
                        guard let treeSet = treeSet else { return ([], nil) }
                        let flags = treeSet.burninFlags
                        let leftOut = treeSet.leftOutFlags
                        viewer?.isLeftOut = { index in index >= 0 && index < leftOut.count && leftOut[index] }
                        viewer?.runPlace = treeSet.runPlaces
                        viewer?.indexOfRunPlace = treeSet.indexOfRunPlace
                        return (treeSet.trees, { index in index >= 0 && index < flags.count && flags[index] })
                    }
                }
            }
            _treeInspectorWindowController!.toolType = self.tool?.descriptiveName
        }
        return _treeInspectorWindowController!
    }
    
    
    // MARK: - Model Tool Window
    
    private var _modelToolWindowController: ModelToolWindowController? = nil
    
    func resetModelToolWindowController (){
        _modelToolWindowController = nil
    }
    
    var modelToolWindowController: ModelToolWindowController {
        if _modelToolWindowController == nil, let model = self.tool as? Model {
            _modelToolWindowController = NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController
            _modelToolWindowController!.tool = model
            _modelToolWindowController!.parameters = PaletteCategory.paletteCategoryList(palettItemsList: model.palettItems)
        }
        return _modelToolWindowController!
    }

    /// The inlets and outlets the tool shows, as views.
    var connectorViews: [NSView] {
        return (inlets?.visibleItems() ?? []).map { $0.view } + (outlets?.visibleItems() ?? []).map { $0.view }
    }

    /// Whether a point of the window is on an inlet or outlet of the tool.
    func isOnConnector(_ pointInWindow: NSPoint) -> Bool {
        return connectorViews.contains { $0.convert($0.bounds, to: nil).contains(pointInWindow) }
    }

    /// Over an inlet or outlet, its own tip says what it is: the tool's tip stays away.
    override var isMouseOverPartWithOwnTip: Bool {
        guard let window = view.window else { return false }
        return isOnConnector(window.mouseLocationOutsideOfEventStream)
    }

    // MARK: - Mouse Events
    
    // The information and inspector buttons track the pointer themselves, so
    // that each is highlighted only while the pointer is over it, not
    // whenever it is somewhere over the tool.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        infoButton.pointerLeftTool()
        inspectorButton.pointerLeftTool()
    }
    
    
    // MARK: - Controller Life Cycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        infoButton.delegate = self
        inspectorButton.delegate = self
        inspectorButton.observeDataChange()
        (self.view as! CanvasToolView).concreteDelegate = self
        tool?.delegate = self
        NotificationCenter.default.addObserver(self,
                                                     selector: #selector(didAddNewArrow(notification:)),
                                                     name: .didAddNewArrow,
                                                     object: nil)
        setUp()
        NotificationCenter.default.addObserver(self, selector: #selector(toolStateMayHaveChanged(notification:)), name: .didUpdateDocument, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(toolStateMayHaveChanged(notification:)), name: .didAddNewArrow, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(toolStateMayHaveChanged(notification:)), name: .analysisRunDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(toolStateMayHaveChanged(notification:)), name: .paupLocationDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(paupTaskDidChange(notification:)), name: .paupTaskDidChange, object: nil)
    }

    // MARK: - The task of a PAUP* Tool

    /// The task of the tool was chosen: it has the inlets and outlets of that task, and its icon.
    @objc func paupTaskDidChange(notification: Notification) {
        guard isViewLoaded, let tool = self.tool, (notification.object as AnyObject?) === tool else { return }
        inlets.reloadData()
        outlets.reloadData()
        updateStateBadge()
    }

    /// The menu of the tasks a PAUP* Tool can be given.
    func paupTaskMenu() -> NSMenu {
        let menu = NSMenu(title: "Task")
        menu.autoenablesItems = false
        let heading = NSMenuItem(title: "What the PAUP* Tool does", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        for task in PaupTask.offered {
            let item = NSMenuItem(title: task.title, action: #selector(paupTaskChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = task.rawValue
            menu.addItem(item)
        }
        return menu
    }

    /// Let the user choose the task of a PAUP* Tool that has none, from a menu at the tool.
    func chooseTaskOfPaupTool() {
        guard isViewLoaded, view.window != nil, let search = tool as? Parsimony, search.task == nil else { return }
        paupTaskMenu().popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
    }

    @objc func paupTaskChosen(_ sender: NSMenuItem) {
        guard let search = tool as? Parsimony, let task = PaupTask(rawValue: sender.tag), task != search.task else { return }
        // (the window of the tool has the pages of the task it had: it is made anew when next opened)
        _parsimonyWindowController?.close()
        resetParsimonyWindowController()
        search.chooseTask(task)
    }

    /// The items of the menu of a PAUP* Tool: the tasks, with a mark at the one the tool has.
    /// The task can be changed only while no arrow goes to or from the tool; the menu says so.
    func fillPaupToolMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let search = tool as? Parsimony else { return }
        let can = search.canChooseTask
        let heading = NSMenuItem(title: search.task == nil ? "Choose Task" : "Change Task", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        for task in PaupTask.offered {
            let item = NSMenuItem(title: task.title, action: #selector(paupTaskChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = task.rawValue
            item.indentationLevel = 1
            item.state = task == search.task ? .on : .off
            item.isEnabled = can
            menu.addItem(item)
        }
        if !can {
            menu.addItem(.separator())
            let why = NSMenuItem(title: "Remove the arrows of the tool to change its task", action: nil, keyEquivalent: "")
            why.isEnabled = false
            menu.addItem(why)
        }
    }
    
    // MARK: - State of the tool
    
    @objc func toolStateMayHaveChanged(notification: Notification) {
        // many changes arrive together (every edit of a model posts one), so
        // the state is worked out once they have settled
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(updateStateBadge), object: nil)
        perform(#selector(updateStateBadge), with: nil, afterDelay: 0.25)
    }
    
    /// Whether the tool holds something that its inspector (the magnifying
    /// glass in its bottom left corner) can show.
    var hasContentsToInspect: Bool {
        switch self.tool {
        case is MCMC:
            return false    // its samples are looked at in the Tree Set and Numbers tools
        case let numbers as NumberSet:
            return !numbers.traces.isEmpty
        case let histories as HistorySet:
            return !histories.histories.isEmpty
        case let alignments as AlignmentSet:
            return !alignments.alignments.isEmpty
        case let summary as HistorySetSummary:
            return summary.hasMappings
        case let summary as AlignmentSetSummary:
            return summary.hasAlignments
        case let summary as NumberSetSummary:
            return !summary.traces.isEmpty
        case let summary as TreeSetSummary:
            return !summary.trees.isEmpty || summary.kind.isOfStates || !summary.stateKindsRecorded.isEmpty
        case let diagnose as Diagnose:
            return diagnose.hasSamples
        case let compare as CompareTrees:
            return compare.hasTrees
        case let compare as CompareAlignments:
            return compare.hasAlignments
        case let mds as MDSTool:
            return mds.hasDistances
        case let taxa as ReadTaxa:
            return !taxa.taxa.isEmpty
        case let paup as Parsimony where paup.task == .distanceMatrix:
            return !paup.distanceMatrices.isEmpty    // the distances, once they are calculated
        case let paup as Parsimony where paup.task?.makesTrees == true:
            return PaupResultsViewController.hasResults(paup)    // the score and the estimates, once it has run
        case let tool as DataTool:
            switch tool.dataToolType {
            case .matrixData: return isDisplayDataTool() && !tool.dataMatrices.isEmpty
            case .treeData: return !tool.trees.isEmpty
            case .numberData: return !tool.numberData.isEmpty || !tool.numberData.tables.isEmpty || !tool.numberData.keptFiles.isEmpty
            default: return false
            }
        default:
            return false
        }
    }
    
    /// Show the warning mark if the tool is not ready to be run, with the reasons as its tooltip.
    @objc func updateStateBadge() {
        // (a view that is still about after its analysis has gone has nothing to say)
        guard isViewLoaded, let tool = self.tool, tool.analysisIfStillThere != nil else { return }
        updateTaskOfPaupTool()
        let showInspector = hasContentsToInspect
        if inspectorButton.isHidden == showInspector {
            inspectorButton.isHidden = !showInspector
            inspectorButton.needsLayout = true
        }
        inspectorButton.toolTip = "Inspect what the tool holds"
        let reasons = tool.unresolvedReasons
        if stateBadge == nil {
            let size: CGFloat = max(min(view.bounds.width, view.bounds.height) * 0.3, 12)
            // at the top, in the middle: clear of the inlets down the left side and the outlets down the right
            let badge = NSImageView(frame: NSRect(x: ((view.bounds.width - size) / 2).rounded(), y: view.bounds.maxY - size - 1, width: size, height: size))
            badge.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Not ready")
            badge.contentTintColor = .systemYellow
            badge.imageScaling = .scaleProportionallyUpOrDown
            badge.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
            view.addSubview(badge, positioned: .above, relativeTo: imageView)
            stateBadge = badge
        }
        stateBadge?.isHidden = reasons.isEmpty
        // a PAUP* Tool is shown faded while it is locked (until PAUP* has been chosen in Settings)
        imageView?.alphaValue = tool is Parsimony && !PaupLocation.isAvailable ? Tool.lockedOpacity : 1
        stateBadge?.toolTip = reasons.isEmpty ? nil : "Not ready to run:\n" + reasons.map { "• " + $0 }.joined(separator: "\n")
        updateOutOfDateBadge()
    }
    
    func showProgress(_ fraction: Double?) {
        showProgress(fraction, burnin: false)
    }

    /// The bar across the tool: dark blue for the work of a tool, and orange while a chain is in its burn-in.
    func showProgress(_ fraction: Double?, burnin: Bool) {
        showProgress(fraction, burnin: burnin, note: nil)
    }

    /// `note`: what the tool tip of the bar says, when it is not the percentage done.
    func showProgress(_ fraction: Double?, burnin: Bool, note: String?) {
        guard isViewLoaded else { return }
        if progressBar == nil {
            // square, dark blue overtaking white, to be seen against any tool
            // across the middle of the tool, in front of the spinner
            let height: CGFloat = 6
            let y = ((view.bounds.height - height) / 2).rounded()
            let bar = ToolProgressBar(frame: NSRect(x: 3, y: y, width: max(view.bounds.width - 6, 10), height: height))
            bar.autoresizingMask = [.width, .minYMargin, .maxYMargin]
            bar.isHidden = true
            view.addSubview(bar, positioned: .above, relativeTo: progressSpinner ?? imageView)
            progressBar = bar
        }
        if let fraction = fraction {
            progressBar?.fillColor = burnin ? .toolBurnin : .toolProgress
            progressBar?.doubleValue = fraction
            progressBar?.isHidden = false
            progressBar?.toolTip = note ?? String(format: burnin ? "Burn-in: %.0f%% done" : "%.0f%% done", fraction * 100)
        } else {
            progressBar?.isHidden = true
        }
    }
    
    override func viewWillDisappear() {
      
        if let matrixViewer = _matrixInspectorWindowController, let matrixViewerWindow = matrixViewer.window {
            matrixViewerWindow.close()
        }
        
        if let modelToolCanvas = _modelToolWindowController, let modelToolCanvasWindow = modelToolCanvas.window {
            modelToolCanvasWindow.close()
        }
        
        _mcmcWindowController?.window?.close()
        _numberSetWindowController?.window?.close()
        _numberSetSummaryWindowController?.window?.close()
        consensusWindowController?.window?.close()
        
        closePopover()
        invalidatePopoverTimers()
        
    }
   
    
    func setUp(){
        setFrame()
        setImage()
        setPopOver()
        if tool!.isKind(of: Connectable.self){ unhideConnectors()}
        addProgressSpinner()
        updateStateBadge()
        // A Simulate tool of a document from before, which has not simulated yet, stands for the
        // data it will make (once every tool and arrow of the document is there).
        if let simulate = tool as? Simulate {
            DispatchQueue.main.async { [weak simulate] in simulate?.showPlaceholderIfNeeded() }
        }
    }
   
    
    // MARK: - View Setup
   
    func unhideConnectors(){
        inletsScrollView.isHidden = false
        outletsScrollView.isHidden = false
    }
    
    
    func setFrame () {
        view.frame = self.frame
    }
    
    func setImage(){
        imageView.image = image
        updateTaskOfPaupTool()
    }

    
    // MARK: - Canvas Tool View Delegate
    
    func getConnectorItemArrowView(_ sender: NSDraggingInfo) -> ConnectorItemArrowView? {
        if let connectionDragController = sender.draggingSource as? ConnectionDragController, let source = connectionDragController.sourceEndpoint as? ConnectorItemView, let kind = source.connectorType {
            for item in self.inlets.visibleItems() as! [ConnectorItemArrow] {
                if let itemView = item.view as? ConnectorItemArrowView, itemView.connectorType == kind, item.connector?.isConnected != true {
                    return itemView
                }
            }
        }
        return nil
    }
    
    //   MARK: - Progress Indicator
    
    func addProgressSpinner() {
        let center = self.view.bounds.center()
        let side = max(min(view.bounds.width, view.bounds.height) * 0.4, 12)
        let indicator = ToolSpinner(frame: NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        indicator.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        indicator.isHidden = true
        self.view.addSubview(indicator, positioned: .above, relativeTo: imageView)
        progressSpinner = indicator
    }
    
    // MARK: - Tool Object Delegate
    
    func startProgressIndicator() {
        guard let progressSpinner = self.progressSpinner else {
            return
        }
        progressSpinner.start()
    }
    
    func endProgressIndicator() {
        guard let progressSpinner = self.progressSpinner else {
            return
        }
        progressSpinner.stop()
    }
    
    // MARK: - Action Button Delegate
    func actionButtonClicked(_ button: ActionButton) {
        
        switch button.buttonType {
            
        case .Info:
            if let toolName = tool?.name {
                let toolType = ToolType(rawValue: toolName)
                // A locked analysis: what a tool has read is not read again or removed, and the
                // tools that filter, join or divide the data are not opened to be set. The
                // settings of the other tools can be looked at, and not changed: the windows
                // and sheets that are opened here are guarded (see `LockShield`).
                let refused: [ToolType?] = [.readdata, .readnumbers, .readtree, .readtaxa, .datafilter, .concatenate, .partition]
                if let tool = tool, tool.analysis.isLocked, refused.contains(toolType) {
                    _ = tool.analysis.allowsChange()
                    return
                }
                let before = Set(NSApp.windows.filter { $0.isVisible }.map { ObjectIdentifier($0) })
                defer {
                    if let analysis = tool?.analysis {
                        let main = view.window
                        let guardNew = {
                            for window in NSApp.windows where window.isVisible && window !== main && !before.contains(ObjectIdentifier(window)) {
                                LockShield.shared.guardWindow(window, of: analysis)
                            }
                            if let sheet = main?.attachedSheet { LockShield.shared.guardWindow(sheet, of: analysis) }
                        }
                        guardNew()
                        DispatchQueue.main.async(execute: guardNew)
                    }
                }
                switch toolType {
                case  .readdata?:
                    (tool as! ReadData).readOrRemoveData()
                case .readnumbers:
                    (tool as! ReadNumbers).openFileBrowser()
                case .readtree?:
                    (tool as? ReadTree)?.openFileBrowser()
                case .readtaxa?:
                    (tool as? ReadTaxa)?.openFileBrowser()
                case .model?:
                    // one window for the model, however often it is opened:
                    // a second window on the same model would hold its own
                    // selection and act on the model behind the first one's back
                    modelToolWindowController.showWindow(self)
                case .parsimony?:
                    // (a tool without a task has nothing to set yet: its task is chosen first)
                    if let search = tool as? Parsimony, search.task == nil, !search.isCombined {
                        chooseTaskOfPaupTool()
                    } else {
                        resetParsimonyWindowController()
                        parsimonyWindowController.showWindow(self)
                    }
                case .mcmc?:
                    mcmcWindowController?.showWindow(self)
                case .numberset?:
                    (tool as? NumberSet)?.editSettings(in: view.window)
                case .historyset?:
                    (tool as? HistorySet)?.editSettings(in: view.window)
                case .alignmentset?:
                    (tool as? AlignmentSet)?.editSettings(in: view.window)
                case .historysetsummary?:
                    (tool as? HistorySetSummary)?.editSettings(in: view.window)
                case .alignmentsetsummary?:
                    (tool as? AlignmentSetSummary)?.editSettings(in: view.window)
                case .numbersetsummary?:
                    // the information button sets how the summary is made; the magnifying glass shows it
                    (tool as? NumberSetSummary)?.editSettings(in: view.window)
                case .treesetsummary?:
                    (tool as? TreeSetSummary)?.editSettings(in: view.window)
                case .concatenate?:
                    (tool as? Concatenate)?.editSettings(in: view.window)
                case .datafilter?:
                    // the information button chooses the taxa and sites to delete; the magnifying glass shows what is left
                    (tool as? DataFilter)?.editSettings(in: view.window)
                case .partition?:
                    // the information button makes the subsets; the magnifying glass shows the alignments they are passed on as
                    (tool as? DataPartition)?.editSettings(in: view.window)
                case .numbersetdiagnose?, .treesetdiagnose?:
                    (tool as? Diagnose)?.editSettings(in: view.window)
                case .treecompare?:
                    // the information button sets the kind of distance; the magnifying glass shows the distances
                    (tool as? CompareTrees)?.editSettings(in: view.window)
                case .alignmentcompare?:
                    (tool as? CompareAlignments)?.editSettings(in: view.window)
                case .mds?:
                    // the information button sets how the plot is made; the magnifying glass shows it
                    (tool as? MDSTool)?.editSettings(in: view.window)
                case .simulate?:
                    (tool as? Simulate)?.editSettings(in: view.window)
                case .root?:
                    // the information button sets how the trees are rooted; the magnifying glass shows them
                    (tool as? RootTool)?.editSettings(in: view.window)
                default:
                    self.presentAsModalWindow(sheetViewController)
                }
            }
            
        case .Inspector:
            inspectorButtonClicked()
            
        default:
            print("No default action button implemented.")
        }

        
    }
    
    /// Shows what the tool holds, in its window. A window of results that are out of date says so under its title.
    func inspectorButtonClicked() {
        let before = Set(NSApp.windows.filter { $0.isVisible }.map { ObjectIdentifier($0) })
        showWhatTheToolHolds()
        var shown = NSApp.windows.filter { $0.isVisible && !before.contains(ObjectIdentifier($0)) }
        if shown.isEmpty, let key = NSApp.keyWindow, key !== view.window { shown = [key] }
        let isOutOfDate = holdsResultsOutOfDate
        for window in shown where window !== view.window {
            viewerWindows.add(window)
            if isOutOfDate { window.subtitle = CanvasToolViewController.outOfDateSubtitle }
        }
    }

    private func showWhatTheToolHolds() {
        if self.tool is MCMC { return }
        // (samples of states that are numbers are shown by the names the data have now)
        (self.tool as? AlignmentSet)?.refreshStateNames()
        (self.tool as? HistorySet)?.refreshStateNames()
        (self.tool as? AlignmentSetSummary)?.source?.refreshStateNames()
        (self.tool as? HistorySetSummary)?.source?.refreshStateNames()
        if (self.tool as? NumberSet)?.refreshStateLabels() == true { _numberSetWindowController?.close(); _numberSetWindowController = nil }
        (self.tool as? NumberSetSummary)?.source?.refreshStateLabels()
        if self.tool is NumberSet {
            numberSetWindowController?.showWindow(self)
            return
        }
        if self.tool is HistorySet {
            historySetWindowController?.showWindow(self)
            return
        }
        if self.tool is AlignmentSet {
            alignmentSetWindowController?.showWindow(self)
            return
        }
        if self.tool is HistorySetSummary {
            historySetSummaryWindowController?.showWindow(self)
            return
        }
        if self.tool is AlignmentSetSummary {
            alignmentSetSummaryWindowController?.showWindow(self)
            return
        }
        if self.tool is NumberSetSummary {
            numberSetSummaryWindowController?.showWindow(self)
            return
        }
        if self.tool is TreeSetSummary {
            showConsensusTree()
            return
        }
        if self.tool is Diagnose {
            diagnosisWindowController?.showWindow(self)
            return
        }
        if self.tool is CompareTrees {
            compareTreesWindowController?.showWindow(self)
            return
        }
        if let compare = self.tool as? CompareAlignments {
            if compareAlignmentsWindowController == nil { compareAlignmentsWindowController = CompareAlignmentsWindowController(tool: compare) }
            compareAlignmentsWindowController?.showWindow(self)
            return
        }
        if self.tool is MDSTool {
            mdsWindowController?.showWindow(self)
            return
        }
        if let paup = self.tool as? Parsimony, paup.task == .distanceMatrix {
            showDistancesOfPaupTool()
            return
        }
        if let paup = self.tool as? Parsimony, paup.task?.makesTrees == true {
            showResultsOfPaupTool()
            return
        }
        if let taxa = self.tool as? ReadTaxa {
            taxaViewer?.close()
            taxaViewer = taxa.makeViewer()
            taxaViewer?.showWindow(self)
            return
        }
        guard let tool = self.tool as? DataTool else { return }
        switch tool.dataToolType {
        case .treeData:
            resetTreeInspectorWindowController()
            treeInspectorWindowController.showWindow(self)
        case .matrixData:
            resetMatrixInspectorWindowController()
            matrixInspectorWindowController.showWindow(self)
        case .numberData:
            guard let numbers = (self.tool as? DataTool)?.numberData else { break }
            // tables of numbers, read by the names of their files, have a viewer of their own
            // (and so have the files kept as they are for RevBayes to read)
            if !numbers.tables.isEmpty || !numbers.keptFiles.isEmpty {
                numberTablesWindowController?.close()
                numberTablesWindowController = NumberTablesWindowController(tables: numbers.tables + numbers.keptFiles.map { $0.tableToShow }, toolName: self.tool?.descriptiveName ?? "Read Numbers")
                numberTablesWindowController?.showWindow(self)
            }
            if !numbers.isEmpty {
                resetReadNumbersWindowController()
                readNumbersWindowController.showWindow(self)
            }
        default: break
        }
    }
    
    func isDisplayDataTool() -> Bool {
        if let tool = self.tool, tool.isKind(of: DataTool.self) {
            let toolType = ToolType(rawValue: tool.name)!
            switch toolType {
            case .readdata:
                return true
            case .readnumbers:
                return true
            case .align:
                return true
            case .treeset, .readtree, .root:
                return true
            case .mcmc:
                return false
            case .bootstrap, .simulate, .concatenate, .datafilter, .partition:
                return true
            case .parsimony:
                return false
            case .model:
                return false
            default:
                return false
            }
        } else {
            return false
            
        }
    }
    
    // MARK: - Selectors for Observed Notifications
    
    
    @objc func didAddNewArrow(notification: Notification){
        
        let tools = notification.userInfo as! [String:ToolObject]
        if tool == tools["sourceTool"]{
            outlets.reloadData()
        }
        if tool == tools["targetTool"] {
            inlets.reloadData()
        }
    }      

}

// MARK: - Inlets and Outlets
extension CanvasToolViewController: NSCollectionViewDataSource {
    
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        NSAnimationContext.current.duration = 0
        guard let connectable = tool as? Connectable else {return 0}
        if collectionView == self.inlets {
            let count = connectable.shownInlets.count
            return count
        } else {
            let count = connectable.shownOutlets.count
            return count
        }
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier("ConnectorItemArrow"), for: indexPath) as! ConnectorItemArrow
        item.parentTool = self.tool as? Connectable
        if collectionView == self.inlets {
            item.connector = (self.tool as! Connectable).shownInlets[indexPath.item]
        } else {
            item.connector = (self.tool as! Connectable).shownOutlets[indexPath.item]
        }
        // what it is, when the mouse rests on it
        if let connector = item.connector {
            item.view.toolTip = Connector.toolTip(type: connector.type, isOutlet: collectionView != self.inlets, isTaken: connector.isConnected)
        }
        return item
    }
    
}

extension CanvasToolViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === view.menu { fillPaupToolMenu(menu) }
    }
}


// MARK: - The settings of the tools of a locked analysis

/// Keeps the settings of the tools of a locked analysis from being changed. The windows and
/// sheets in which a tool is set are noted when they are opened; while the analysis of one is
/// locked, a click or a key that would change something in it is not passed on. What only
/// shows or leaves (scrolling, tabs, the rows of a table, Cancel, Help, Copy, Show) is let through.
final class LockShield {

    static let shared = LockShield()

    static let subtitle = "Locked: the settings cannot be changed"

    private let analyses = NSMapTable<NSWindow, Analysis>.weakToWeakObjects()
    private var monitor: Any?

    private init() {
        NotificationCenter.default.addObserver(forName: .analysisLockDidChange, object: nil, queue: .main) { [weak self] _ in self?.showSubtitles() }
    }

    /// Note a window in which a tool of `analysis` is set.
    func guardWindow(_ window: NSWindow, of analysis: Analysis) {
        analyses.setObject(analysis, forKey: window)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                guard let self = self, let window = event.window, self.isLocked(window) else { return event }
                let refused = event.type == .keyDown
                    ? self.refusesKey(event.charactersIgnoringModifiers ?? "", command: event.modifierFlags.contains(.command), in: window)
                    : self.refusesClick(at: event.locationInWindow, in: window)
                if refused { NSSound.beep() }
                return refused ? nil : event
            }
        }
        showSubtitles()
    }

    /// The analysis whose tool is set in a window, or in the window a sheet or a popover belongs to.
    func analysis(guarding window: NSWindow) -> Analysis? {
        var next: NSWindow? = window
        var steps = 0
        while let current = next, steps < 8 {
            if let analysis = analyses.object(forKey: current) { return analysis }
            next = current.sheetParent ?? current.parent
            steps += 1
        }
        return nil
    }

    func isLocked(_ window: NSWindow) -> Bool {
        return analysis(guarding: window)?.isLocked == true
    }

    private func showSubtitles() {
        for window in (analyses.keyEnumerator().allObjects as? [NSWindow]) ?? [] {
            let locked = analyses.object(forKey: window)?.isLocked == true
            if locked, window.subtitle.isEmpty { window.subtitle = LockShield.subtitle }
            if !locked, window.subtitle == LockShield.subtitle { window.subtitle = "" }
        }
    }

    /// The buttons that change nothing: they leave the window, or show, copy or save what is there.
    static func allows(_ button: NSButton) -> Bool {
        if button is NSPopUpButton { return false }
        if button is HelpButton || button.identifier?.rawValue == "lock-allowed" { return true }
        if button.keyEquivalent == "\u{1b}" { return true }
        if button.bezelStyle == .disclosure || button.bezelStyle == .pushDisclosure { return true }
        let words = [button.title, button.toolTip ?? ""]
        for word in ["Cancel", "Close", "Done", "Show", "Copy", "Reveal", "Export", "Save", "Print", "Help"] {
            if words.contains(where: { $0.hasPrefix(word) }) { return true }
        }
        return false
    }

    /// Whether a click on `view` (the view the click falls on) would change a setting.
    static func refusesClick(on view: NSView) -> Bool {
        var next: NSView? = view
        while let current = next {
            if current is NSScroller || current is NSTableView { return false }
            if let text = current as? NSTextView { return text.isEditable }
            if let button = current as? NSButton { return !allows(button) }
            if let field = current as? NSTextField {
                // (in a table the click chooses the row; what is typed is refused)
                return field.isEditable && field.enclosingTable == nil
            }
            if current is NSControl { return true }
            next = current.superview
        }
        return false
    }

    func refusesClick(at point: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView, let frame = content.superview, let hit = frame.hitTest(point) else { return false }
        // (the title bar and the toolbar are not the settings)
        guard hit === content || hit.isDescendant(of: content) else { return false }
        if let button = LockShield.button(at: hit), LockShield.isOnlyWayOut(button, of: window) { return false }
        return LockShield.refusesClick(on: hit)
    }

    private static func button(at view: NSView) -> NSButton? {
        var next: NSView? = view
        while let current = next {
            if let button = current as? NSButton { return button }
            next = current.superview
        }
        return nil
    }

    private static func leaves(_ button: NSButton) -> Bool {
        return button.keyEquivalent == "\u{1b}" || ["Cancel", "Close", "Done"].contains(button.title)
    }

    /// A window that has an OK button and no button to leave by otherwise (a sheet that only
    /// says something, a window with OK alone): OK is then let through, or the window could
    /// not be left. Nothing in it could be changed, so OK accepts what was there.
    static func isOnlyWayOut(_ button: NSButton, of window: NSWindow) -> Bool {
        guard button.keyEquivalent == "\r" || button.title == "OK", !(button is NSPopUpButton) else { return false }
        var views: [NSView] = window.contentView.map { [$0] } ?? []
        while let view = views.popLast() {
            if let other = view as? NSButton, other !== button, !other.isHidden, leaves(other) { return false }
            views.append(contentsOf: view.subviews)
        }
        return true
    }

    /// Whether a key would change a setting: typing into a field, Return for the button that
    /// accepts, the space bar on a control.
    func refusesKey(_ characters: String, command: Bool, in window: NSWindow) -> Bool {
        let editing = (window.firstResponder as? NSTextView)?.isEditable == true
        if command { return editing && ["v", "x", "z", "Z"].contains(characters) }
        guard let scalar = characters.unicodeScalars.first else { return false }
        // (Escape, Tab, and the arrow and function keys)
        if scalar.value == 0x1b || scalar.value == 0x09 || scalar.value == 0x19 || (0xF700...0xF8FF).contains(scalar.value) { return false }
        if editing { return true }
        if scalar.value == 0x0d || scalar.value == 0x03 {
            if let button = window.defaultButtonCell?.controlView as? NSButton {
                return !LockShield.allows(button) && !LockShield.isOnlyWayOut(button, of: window)
            }
            return false
        }
        if characters == " ", let view = window.firstResponder as? NSView { return LockShield.refusesClick(on: view) }
        return false
    }
}

private extension NSView {
    var enclosingTable: NSTableView? {
        var next = superview
        while let current = next {
            if let table = current as? NSTableView { return table }
            next = current.superview
        }
        return nil
    }
}
