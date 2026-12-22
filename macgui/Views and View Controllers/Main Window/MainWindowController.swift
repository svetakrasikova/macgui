//
//  MainWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/5/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class MainWindowController: NSWindowController, NSWindowDelegate, NSUserInterfaceValidations {
    

    @IBOutlet weak var zoom: NSPopUpButton?
    var notebooks: [NotebookWindowController]? = []
    
    override var document: AnyObject? {
        didSet {
            if let document = self.document as? Document {
                self.contentViewController?.representedObject = document
            }
        }
    }
    
    var activeAnalysis: Analysis {
        if let analysis = (self.contentViewController as! MainSplitViewController).detailViewController.canvasViewController?.analysis {
            return analysis
        }
        else {return Analysis()}
    }
    
  
    
    @IBAction func openNotebook(_ sender: Any) {
        showNotebookWindow()
    }
    
    /// The lab notebook of the analysis, in the bar above the workspace.
    var notebookButton: NSButton? {
        return (contentViewController as? MainSplitViewController)?.detailViewController.notebookButton
    }
    
    // MARK: - Checking and running the analysis
    
    /// The run in progress, if there is one.
    private(set) var runner: AnalysisRunner?
    
    var canvasViewController: CanvasViewController? {
        return (self.contentViewController as? MainSplitViewController)?.detailViewController.canvasViewController
    }
    
    /// Select the tools the issues are about, so that they can be found on the canvas.
    private func select(toolsOf issues: [AnalysisIssue]) {
        guard let canvas = canvasViewController else { return }
        for child in canvas.children {
            guard let toolVC = child as? CanvasObjectViewController, let view = toolVC.view as? CanvasObjectView else { continue }
            view.isSelected = issues.contains { $0.tool === toolVC.tool }
        }
    }
    
    private func show(title: String, text: String, style: NSAlert.Style) {
        guard let window = self.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = style
        alert.beginSheetModal(for: window, completionHandler: nil)
    }
    
    /// The list of issues that is showing, if one is.
    private(set) var issuesWindowController: AnalysisIssuesWindowController?
    
    /// Show the issues of a check as a list; clicking one selects its tool on the canvas.
    func showIssues(of check: AnalysisCheck) {
        guard let window = self.window else { return }
        let controller = AnalysisIssuesWindowController(
            title: check.canRun ? "The check passed, with warnings: the analysis can run." : "The check failed: the analysis is not ready to run.",
            explanation: "Click an issue to select the tool it is about on the canvas.",
            issues: check.issues)
        controller.onSelect = { [weak self] tool in
            self?.select(toolsOf: check.issues.filter { $0.tool === tool && tool != nil })
        }
        issuesWindowController = controller
        if let sheet = controller.window {
            window.beginSheet(sheet) { [weak self] _ in self?.issuesWindowController = nil }
        }
    }
    
    private var analysisViewController: AnalysisViewController? {
        return (contentViewController as? MainSplitViewController)?.detailViewController
    }
    
    /// Report whether the analysis is ready to be run, and if not, why not:
    /// in the bar above the workspace, where it stays, and in a sheet with the particulars.
    @IBAction func checkAnalysis(_ sender: Any?) {
        let check = AnalysisCheck(analysis: activeAnalysis)
        select(toolsOf: check.errors)
        analysisViewController?.showCheckResult(errors: check.errors.count, warnings: check.issues.count - check.errors.count)
        if check.issues.isEmpty {
            let order = check.executionOrder.map { $0.descriptiveName }.joined(separator: " \u{2192} ")
            show(title: "The check passed: the analysis is ready to run.", text: "The tools will be run in this order:\n\(order)", style: .informational)
        } else {
            showIssues(of: check)
        }
    }
    
    /// The question that is being asked before a run that would replace results, if one is.
    private(set) var overwriteAlert: NSAlert?
    
    /// The question that is being asked before a run that would start from a tree without some of its taxa, if one is.
    private(set) var pruneAlert: NSAlert?

    /// Check the analysis and run it, tool by tool. If a tree a chain starts from has taxa
    /// no alignment has, the user is asked whether to start from the tree without them; and
    /// if tools hold results the run would replace, the user is asked that, before any tool is run.
    @IBAction func runAnalysis(_ sender: Any?) {
        guard runner?.isRunning != true, overwriteAlert == nil, pruneAlert == nil else { return }
        let analysis = activeAnalysis
        guard analysis.allowsChange() else { return }
        // one analysis at a time: say so before anything else is asked or done
        if let other = AnalysisRunner.runningAnalysis, other !== analysis {
            show(title: "Another analysis is running.",
                 text: "“\(other.name)” is running in another window. RevBayes can run one analysis at a time. Wait for it to finish, or stop it there, and then run this one.",
                 style: .informational)
            return
        }
        let check = AnalysisCheck(analysis: analysis)
        let pruned = check.canRun ? AnalysisCheck.prunedStartingTrees(in: analysis) : []
        guard !pruned.isEmpty, let window = self.window else {
            askAboutResults(of: check)
            return
        }
        let removed = pruned.flatMap { $0.removed }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = removed.count == 1 ? "The starting tree has a taxon that no alignment has." : "The starting tree has taxa that no alignment has."
        let lines = pruned.map { "\u{2022} \($0.variable): \(ModelRevGenerator.listed($0.removed))" }.joined(separator: "\n")
        alert.informativeText = "The tree a chain starts from must have the taxa of the alignments, and no others. \(removed.count == 1 ? "This taxon is" : "These taxa are") in the tree and in no alignment:\n\n\(lines)\n\nThe analysis can start from the tree without \(removed.count == 1 ? "it" : "them"): the other taxa keep their places and the distances between them. The tree that was read is not changed."
        alert.addButton(withTitle: removed.count == 1 ? "Run Without It" : "Run Without Them")
        alert.addButton(withTitle: "Cancel")
        pruneAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.pruneAlert = nil
            if response == .alertFirstButtonReturn {
                // (after the sheet is gone: the next question is a sheet of the same window)
                DispatchQueue.main.async { self?.askAboutResults(of: check) }
            }
        }
    }

    /// Runs an analysis that was checked, after asking if the run would replace results.
    private func askAboutResults(of check: AnalysisCheck) {
        guard runner?.isRunning != true, overwriteAlert == nil else { return }
        let analysis = check.analysis
        let replaced = check.canRun ? check.resultsToBeReplaced : []
        guard !replaced.isEmpty, let window = self.window else {
            startRun(of: analysis)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Running the analysis will replace the results it holds."
        let lines = replaced.map { "\u{2022} \($0.tool.descriptiveName): \($0.holds)" }.joined(separator: "\n")
        alert.informativeText = "These tools hold results of an earlier run, which will be replaced:\n\n\(lines)\n\nTo keep them, cancel and use File \u{25B8} Duplicate first: the copy keeps the results, and this window can then be run again."
        alert.addButton(withTitle: "Run and Replace")
        alert.addButton(withTitle: "Cancel")
        overwriteAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.overwriteAlert = nil
            if response == .alertFirstButtonReturn {
                self?.startRun(of: analysis)
            }
        }
    }
    
    private func startRun(of analysis: Analysis) {
        guard runner?.isRunning != true else { return }
        let runner = AnalysisRunner(analysis: analysis)
        self.runner = runner
        runner.start { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .finished, .stopped:
                break
            case .notReady:
                let check = AnalysisCheck(analysis: analysis)
                self.select(toolsOf: check.errors)
                self.showIssues(of: check)
            case .failed(let message):
                self.show(title: "The analysis stopped with an error.", text: message, style: .critical)
            }
            self.window?.toolbar?.validateVisibleItems()
        }
    }
    
    /// The question that is being asked before the results are cleared, if one is.
    private(set) var clearAlert: NSAlert?

    /// Empty the tools of the results of a run, after asking. What was read from files stays.
    @IBAction func clearResults(_ sender: Any?) {
        guard runner?.isRunning != true, clearAlert == nil, overwriteAlert == nil, let window = self.window else { return }
        let analysis = activeAnalysis
        guard analysis.allowsChange() else { return }
        let held = AnalysisCheck.resultsToClear(in: analysis)
        guard !held.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear the results of the analysis?"
        let lines = held.map { "\u{2022} \($0.tool.descriptiveName): \($0.holds)" }.joined(separator: "\n")
        alert.informativeText = "These tools will lose their contents:\n\n\(lines)\n\nData, trees and numbers that were read from files are kept. You cannot undo this. To keep the results, cancel and use File \u{25B8} Duplicate first."
        alert.addButton(withTitle: "Clear Results")
        alert.addButton(withTitle: "Cancel")
        clearAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.clearAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            AnalysisCheck.clearResults(in: analysis)
            (self?.document as? NSDocument)?.updateChangeCount(.changeDone)
        }
    }

    /// The question that is being asked before an analysis is unlocked, if one is.
    private(set) var unlockAlert: NSAlert?

    /// Analysis > Lock Analysis, and the padlock of the bar. A locked analysis is not run and its
    /// workspace is not changed, so that its results stay those of what it shows. Locking is
    /// done at once; unlocking is asked about first.
    @IBAction func toggleLock(_ sender: Any?) {
        guard runner?.isRunning != true, unlockAlert == nil else { return }
        let analysis = activeAnalysis
        guard analysis.isLocked, let window = self.window else {
            analysis.isLocked = !analysis.isLocked
            (document as? NSDocument)?.updateChangeCount(.changeDone)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unlock this analysis?"
        alert.informativeText = "The results in this document go with the tools and settings it shows. When it is unlocked, it can be run again and its workspace can be changed, and the results may then no longer go with them.\n\nTo try something else and keep this analysis as it is, cancel, save a copy of the document under another name, and unlock the copy."
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")
        unlockAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.unlockAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            analysis.isLocked = false
            (self?.document as? NSDocument)?.updateChangeCount(.changeDone)
        }
    }

    /// The window with the citations of an analysis, if one is open.
    private(set) var citationsWindowController: CitationsWindowController?

    /// Citations of the Analysis menu: what to cite for the analysis that is shown, each
    /// citation with a button that copies it.
    @IBAction func showCitations(_ sender: Any?) {
        let analysis = activeAnalysis
        citationsWindowController?.close()
        let controller = CitationsWindowController(citations: Citation.of(analysis), analysisName: analysis.name)
        citationsWindowController = controller
        controller.showWindow(sender)
    }

    /// The canvas of the analysis that is shown.
    var activeCanvas: GenericCanvasViewController? {
        return (contentViewController as? MainSplitViewController)?.detailViewController.canvasViewController
    }

    /// View > Home, and the Home button: the middle of the tools of the analysis is shown.
    @IBAction func goHome(_ sender: Any?) {
        activeCanvas?.goHome()
    }

    /// Analysis > Neaten Workspace: the tools are arranged in columns, in the order the data goes through them.
    @IBAction func neatenWorkspace(_ sender: Any?) {
        guard runner?.isRunning != true else { return }
        (activeCanvas as? CanvasViewController)?.neatenWorkspace()
    }

    /// Edit > Select All, when nothing in the window that has a Select All of its own (a text
    /// field, a list) has the keyboard: everything on the workspace is selected.
    @IBAction override func selectAll(_ sender: Any?) {
        activeCanvas?.selectAll(sender)
    }

    private var toolCanvas: CanvasViewController? { return activeCanvas as? CanvasViewController }

    /// Edit > Copy, Cut, Paste and Duplicate, when no text is being edited: the selected tools of
    /// the workspace are copied, with everything they hold, and pasted into this analysis or another.
    @IBAction func copy(_ sender: Any?) { toolCanvas?.copySelectedTools() }
    @IBAction func cut(_ sender: Any?) {
        guard runner?.isRunning != true else { return }
        toolCanvas?.cutSelectedTools()
    }
    @IBAction func paste(_ sender: Any?) {
        guard runner?.isRunning != true else { return }
        toolCanvas?.pasteTools()
    }
    @IBAction func duplicate(_ sender: Any?) {
        guard runner?.isRunning != true else { return }
        toolCanvas?.duplicateSelectedTools()
    }

    /// Stop a running analysis after the step it is on.
    @IBAction func stopAnalysis(_ sender: Any?) {
        runner?.stop()
    }
    
    /// Run is offered when nothing is running, and Stop when something is.
    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let isRunning = runner?.isRunning == true
        let isLocked = activeAnalysis.isLocked
        switch item.action {
        case #selector(runAnalysis(_:)): return !isRunning && !isLocked
        case #selector(checkAnalysis(_:)): return !isRunning
        case #selector(toggleLock(_:)):
            (item as? NSMenuItem)?.title = isLocked ? "Unlock Analysis\u{2026}" : "Lock Analysis"
            return !isRunning
        case #selector(clearResults(_:)): return !isRunning && !isLocked && !AnalysisCheck.resultsToClear(in: activeAnalysis).isEmpty
        case #selector(copy(_:)): return toolCanvas?.canCopyTools ?? false
        case #selector(cut(_:)), #selector(duplicate(_:)): return !isRunning && !isLocked && (toolCanvas?.canCopyTools ?? false)
        case #selector(paste(_:)): return !isRunning && (toolCanvas?.canPasteTools ?? false)
        case #selector(selectAll(_:)): return !(activeCanvas?.canvasObjects.isEmpty ?? true)
        case #selector(goHome(_:)): return activeCanvas?.graphFrame != nil
        case #selector(neatenWorkspace(_:)): return !isRunning && ((activeCanvas as? CanvasViewController)?.canNeaten ?? false)
        case #selector(stopAnalysis(_:)): return isRunning
        case #selector(zoomIn(_:)): return canvasViewController?.canZoom(#selector(GenericCanvasViewController.zoomIn(_:))) ?? false
        case #selector(zoomOut(_:)): return canvasViewController?.canZoom(#selector(GenericCanvasViewController.zoomOut(_:))) ?? false
        case #selector(actualSize(_:)): return canvasViewController?.canZoom(#selector(GenericCanvasViewController.actualSize(_:))) ?? false
        default: return true
        }
    }
    
    
    
    // MARK: - Zoom In, Zoom Out and Actual Size of the View menu

    @IBAction func zoomIn(_ sender: Any?) { canvasViewController?.zoomIn(sender) }
    @IBAction func zoomOut(_ sender: Any?) { canvasViewController?.zoomOut(sender) }
    @IBAction func actualSize(_ sender: Any?) { canvasViewController?.actualSize(sender) }

    @objc func changeZoomTitle(notification: Notification){
        // (of the workspace of this window, not of another window's)
        if let canvas = notification.object as? NSViewController, canvas.isViewLoaded, let other = canvas.view.window, other !== window { return }
        let userInfo = notification.userInfo! as! [String : Float]
        let magnification = userInfo["magnification"]!/0.015
        let title = String(format:"%.0f", magnification)
        (contentViewController as? MainSplitViewController)?.detailViewController.zoomPopUp?.setTitle("\(title)%")
    }
    
    /// Show the notebook of the analysis on the canvas. An analysis has one
    /// notebook; if its window is already open it is brought to the front.
    func showNotebookWindow() {
        let analysis = self.activeAnalysis
        if let open = notebooks?.first(where: { ($0.contentViewController as? NotebookViewController)?.analysis === analysis }) {
            open.showWindow(self)
            return
        }
        let notebookWC = NSStoryboard.loadWC(StoryBoardName.notebook) as! NotebookWindowController
        let notebookVC = notebookWC.contentViewController as! NotebookViewController
        notebookVC.analysis = analysis
        notebooks?.append(notebookWC)
        notebookWC.showWindow(self)
    }
    
    @objc func closeNotebookWindow(notification: Notification) {
        let closedWC = (notification.object as! NSWindow).windowController
        guard  closedWC != nil && closedWC!.isKind(of: NotebookWindowController.self)
        else { return }
        (closedWC?.contentViewController as! NotebookViewController).saveText()
        notebooks?.removeAll{$0 == closedWC}
    }
    

    
    
    override func windowDidLoad() {
        super.windowDidLoad()
        self.window?.delegate = self
        // The controls of the window are all in the bar above the workspace,
        // which can be as tall as the picture of the lab notebook needs; the
        // window has no toolbar of its own.
        self.window?.toolbar = nil
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(changeZoomTitle(notification:)),
                                               name: .didChangeMagnification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(closeNotebookWindow(notification:)),
                                               name: NSWindow.willCloseNotification,
                                               object: nil)
        widenAsFirstShown()
    }

    /// How many times wider the window is when it is first shown than the storyboard makes it.
    static let firstWidthFactor: CGFloat = 2.5

    /// The width the storyboard gave the window, before it was widened.
    private(set) var widthAsLoaded: CGFloat = 0

    /// A window is first shown wide, so that a whole analysis fits side by side on the canvas:
    /// as wide as the screen has room for, at most. Its height and its top left corner stay,
    /// unless it would then run off the screen, in which case it is moved left.
    private func widenAsFirstShown() {
        guard let window = self.window else { return }
        var frame = window.frame
        widthAsLoaded = frame.width
        var width = (frame.width * MainWindowController.firstWidthFactor).rounded()
        let room = (window.screen ?? NSScreen.main)?.visibleFrame
        if let room = room { width = min(width, room.width) }
        frame.size.width = width
        if let room = room {
            if frame.maxX > room.maxX { frame.origin.x = room.maxX - width }
            if frame.minX < room.minX { frame.origin.x = room.minX }
        }
        // (the workspace shows the top left corner of its paper, as it does in a window of the first size:
        // where it shows the paper is taken before the window is widened, and put back after)
        let canvas = canvasViewController
        let scroll = canvas?.canvasView.enclosingScrollView
        var fromTop: CGFloat?
        if let canvas = canvas, let scroll = scroll {
            contentViewController?.view.layoutSubtreeIfNeeded()
            fromTop = canvas.canvasView.bounds.height - scroll.documentVisibleRect.maxY
        }
        window.setFrame(frame, display: false)
        if let canvas = canvas, let scroll = scroll, let fromTop = fromTop {
            contentViewController?.view.layoutSubtreeIfNeeded()
            let seen = scroll.documentVisibleRect
            canvas.canvasView.scroll(NSPoint(x: seen.minX, y: max(canvas.canvasView.bounds.height - fromTop - seen.height, 0)))
            scroll.reflectScrolledClipView(scroll.contentView)
            canvas.fitCanvasToVisibleArea()
        }
    }
    
    func windowWillClose(_ notification: Notification) {
        guard var notebooks = self.notebooks else { return  }
        for nbController in notebooks {
            nbController.window?.close()
        }
        notebooks.removeAll()
    }
  
}
