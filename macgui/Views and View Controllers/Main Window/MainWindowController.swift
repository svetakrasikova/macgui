//
//  MainWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/5/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class MainWindowController: NSWindowController, NSWindowDelegate, NSUserInterfaceValidations {
    

    @IBOutlet weak var zoom: NSPopUpButton!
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
    
    weak var navigator: NSSplitViewItem? {
        if let navigator = (contentViewController as? MainSplitViewController)?.splitViewItems[0] {
            return navigator
        }
        return nil
    }
  
    
    @IBAction func openNotebook(_ sender: Any) {
        showNotebookWindow()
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
            title: check.canRun ? "The analysis can run, with warnings." : "The analysis is not ready to run.",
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
    
    /// Report whether the analysis is ready to be run, and if not, why not.
    @IBAction func checkAnalysis(_ sender: Any?) {
        let check = AnalysisCheck(analysis: activeAnalysis)
        select(toolsOf: check.errors)
        if check.issues.isEmpty {
            let order = check.executionOrder.map { $0.descriptiveName }.joined(separator: " \u{2192} ")
            show(title: "The analysis is ready to run.", text: "The tools will be run in this order:\n\(order)", style: .informational)
        } else {
            showIssues(of: check)
        }
    }
    
    /// Check the analysis and run it, tool by tool.
    @IBAction func runAnalysis(_ sender: Any?) {
        guard runner?.isRunning != true else { return }
        let analysis = activeAnalysis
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
    
    /// Stop a running analysis after the step it is on.
    @IBAction func stopAnalysis(_ sender: Any?) {
        runner?.stop()
    }
    
    /// Run is offered when nothing is running, and Stop when something is.
    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let isRunning = runner?.isRunning == true
        switch item.action {
        case #selector(runAnalysis(_:)), #selector(checkAnalysis(_:)): return !isRunning
        case #selector(stopAnalysis(_:)): return isRunning
        default: return true
        }
    }
    
    
    
    @objc func changeZoomTitle(notification: Notification){
        let userInfo = notification.userInfo! as! [String : Float]
        let magnification = userInfo["magnification"]!/0.015
        let title = String(format:"%.0f", magnification)
        zoom.setTitle("\(title)%")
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
    

    
    @IBAction func collapseExpandSidebar(_ sender: NSButton) {
        guard let  navigator = self.navigator else {
            return
        }
        if navigator.isCollapsed {
            navigator.isCollapsed = false
        } else {
            navigator.isCollapsed = true
        }
    }
    
    override func windowDidLoad() {
        super.windowDidLoad()
        self.window?.delegate = self
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(changeZoomTitle(notification:)),
                                               name: .didChangeMagnification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(closeNotebookWindow(notification:)),
                                               name: NSWindow.willCloseNotification,
                                               object: nil)
        
    }
    
    func windowWillClose(_ notification: Notification) {
        guard var notebooks = self.notebooks else { return  }
        for nbController in notebooks {
            nbController.window?.close()
        }
        notebooks.removeAll()
    }
  
}
