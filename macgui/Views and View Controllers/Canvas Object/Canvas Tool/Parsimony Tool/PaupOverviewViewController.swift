//
//  PaupSearchOverviewViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/12/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class PaupOverviewViewController: NSViewController {
    
    
    @IBOutlet var criterionPopup: NSPopUpButton!
    
    @IBOutlet var searchMethodPopup: NSPopUpButton!
    
    @objc dynamic var options: PaupOptions?
    
    var summaryViewController: SummaryViewConroller?
    
    override func prepare(for segue: NSStoryboardSegue, sender: Any?) {
        if segue.identifier == "SummaryViewController" {
            if let vc = segue.destinationController as? SummaryViewConroller {
                self.summaryViewController = vc
            }
        }
    }
    
    var tablessViewController: NSTabViewController? {
        if let tablessWindowController = view.window?.windowController as? TablessWindowController {
            return tablessWindowController.contentVC
        }
        return nil
    }
    
    
    var type: String? {
        
        if let tabless = self.tablessViewController {
            
            if let overviewTab = tabless.tabViewItems[tabless.selectedTabViewItemIndex].viewController as? NSTabViewController {
                
                let selectedOverviewTabID =  overviewTab.tabViewItems[overviewTab.selectedTabViewItemIndex].identifier
                
                if selectedOverviewTabID as! String == PaupTablessViewItems.PaupSearch.rawValue {
                    
                    return PaupTablessViewItems.PaupSearch.rawValue
                    
                } else if selectedOverviewTabID as! String == PaupTablessViewItems.PaupCriterion.rawValue {
                    return PaupTablessViewItems.PaupCriterion.rawValue
                    
                }
            }
        }
        return nil
    }
    
    
    var selectedOptionsViewController: NSTabViewController? {
        
        if let tabless = self.tablessViewController, let type = self.type {
            
            if type == PaupTablessViewItems.PaupSearch.rawValue {
                
                return tabless.tabViewItems.filter {$0.identifier as! String ==  PaupTablessViewItems.PaupSearch.rawValue  }.first?.viewController as? NSTabViewController
                
            } else if type == PaupTablessViewItems.PaupCriterion.rawValue {
                
                return tabless.tabViewItems.filter {$0.identifier as! String ==  PaupTablessViewItems.PaupCriterion.rawValue  }.first?.viewController as? NSTabViewController
            }
        }
        return nil
    }
    
    
    
    @IBAction func selectKeyOption(_ sender: NSPopUpButton) {
        summaryViewController?.updateSummary()
        showWhetherThereAreOptions()
        if let tool = (view.window?.windowController as? TablessWindowController)?.tool {
            NotificationCenter.default.post(name: .didUpdateDocument, object: tool)
        }
    }

    /// The button that opens the options of what is chosen in the menu.
    var editOptionsButton: NSButton? {
        return view.subviews.compactMap { $0 as? NSButton }.first { $0.action == #selector(openOptionsTab(_:)) }
    }

    /// A tool that does not search (it makes a tree to start from, or scores the trees in
    /// memory) has no options of a search to edit.
    func showWhetherThereAreOptions() {
        guard type == PaupTablessViewItems.PaupSearch.rawValue, let options = options else { return }
        editOptionsButton?.isEnabled = options.isSearch
        // only a heuristic search can start from trees, and only where there are trees to start from
        let tool = (view.window?.windowController as? TablessWindowController)?.tool as? Parsimony
        let hasTrees = tool?.hasTreesInMemory ?? false
        startFromMemoryCheckbox?.isHidden = options.searchMethod != PaupOptions.SearchMethod.heuristic.rawValue
        startFromMemoryCheckbox?.isEnabled = hasTrees
        startFromMemoryCheckbox?.state = options.hsStartFromMemory && hasTrees ? .on : .off
        startFromMemoryCheckbox?.toolTip = hasTrees
            ? "The search starts from the trees of the PAUP* Tool before this one, or from the trees the tool is given."
            : "There are no trees to start from: the tool does not go on from another PAUP* Tool, and is given no trees."
    }

    /// Whether a heuristic search starts from the trees PAUP* holds in memory. (On the page of
    /// the task only.)
    private(set) var startFromMemoryCheckbox: NSButton?

    private func addStartFromMemoryCheckbox() {
        guard let popup = searchMethodPopup, popup !== criterionPopup,
              let rows = popup.superview?.superview as? NSStackView else { return }
        let checkbox = NSButton(checkboxWithTitle: "Start from the trees in memory", target: self, action: #selector(startFromMemoryChanged(_:)))
        rows.insertArrangedSubview(checkbox, at: 1)
        startFromMemoryCheckbox = checkbox
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        rows.insertArrangedSubview(label, at: 2)
        criterionLabel = label
    }

    /// The criterion the tool works by: that of the Assumptions tool before it. (On the page
    /// of the task only.)
    private(set) var criterionLabel: NSTextField?

    /// What is said of the criterion of a tool that works on trees.
    static func criterionText(for tool: Parsimony) -> String {
        guard let task = tool.task, task.makesTrees else { return "" }
        if task == .neighborJoining {
            return tool.earlierTools.contains { $0.task == .distanceMatrix }
                ? "The distances are those of the Distance Matrix tool before this one."
                : "No Distance Matrix tool is before this one. Join the yellow outlet of one to the yellow inlet of this tool."
        }
        guard let criterion = tool.criterion else {
            return "No Assumptions tool is before this one. Join the yellow outlet of one to the yellow inlet of this tool."
        }
        return "Criterion: \(PaupOptions.getCriteria()[min(max(criterion, 0), 2)]), as the Assumptions tool before this one sets it."
    }

    /// A Tree Search tool chooses among the three searches. A tool of another task does the
    /// one thing its task is.
    private func fitMenuToTask() {
        guard let popup = searchMethodPopup, popup !== criterionPopup,
              let tool = (view.window?.windowController as? TablessWindowController)?.tool as? Parsimony, let task = tool.task else { return }
        if task == .search {
            while popup.numberOfItems > 3 { popup.removeItem(at: popup.numberOfItems - 1) }
        } else {
            popup.isEnabled = false
        }
        criterionLabel?.stringValue = PaupOverviewViewController.criterionText(for: tool)
        criterionLabel?.isHidden = criterionLabel?.stringValue.isEmpty ?? true
    }

    @objc func startFromMemoryChanged(_ sender: NSButton) {
        options?.hsStartFromMemory = sender.state == .on
        if let tool = (view.window?.windowController as? TablessWindowController)?.tool {
            NotificationCenter.default.post(name: .didUpdateDocument, object: tool)
        }
    }
    
    @IBAction func openOptionsTab(_ sender: NSButton){

        if let selectedOptionsViewController = self.selectedOptionsViewController, let options = self.options {
            
            switch self.type {
            
            case PaupTablessViewItems.PaupSearch.rawValue:

                guard options.isSearch else { return }
                selectedOptionsViewController.selectedTabViewItemIndex = options.searchMethod
                
                if let index = self.tablessViewController?.findTabIndexBy(identifierString: PaupTablessViewItems.PaupSearch.rawValue) {
                    tablessViewController?.selectedTabViewItemIndex = index
                }
                
            case PaupTablessViewItems.PaupCriterion.rawValue:
                
                selectedOptionsViewController.selectedTabViewItemIndex = options.criterion
                
                if let index = tablessViewController?.findTabIndexBy(identifierString: PaupTablessViewItems.PaupCriterion.rawValue) {
                    tablessViewController?.selectedTabViewItemIndex = index
                    
                }
            default: break
                
            }
        }
        
    }
    
    
    @IBAction func reset(_ sender: NSButton) {
        if let tablessWindowController = view.window?.windowController as? TablessWindowController, let parsimony = tablessWindowController.tool as? Parsimony, let options = self.options {
            
            if self.type == PaupTablessViewItems.PaupSearch.rawValue {
                parsimony.options.revertSearchToFactorySettings()
                searchMethodPopup.selectItem(at: options.searchMethod)
            } else {
                parsimony.options.revertCriterionToFactorySettings()
                if parsimony.task == .distanceMatrix { parsimony.options.criterion = PaupOptions.Criteria.distance.rawValue }
                criterionPopup.selectItem(at: options.criterion)
            }
            
        }
        summaryViewController?.updateSummary()
        showWhetherThereAreOptions()

    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        addStartFromMemoryCheckbox()
        preferredContentSize =  NSSize(width: 450, height: view.fittingSize.height)
        
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        self.summaryViewController?.delegate = self
        if let tablessWindowController = view.window?.windowController as? TablessWindowController, let parsimony = tablessWindowController.tool as? Parsimony {
            self.options = parsimony.options
        }
        // (a Distance Matrix tool is of the distance criterion, and of no other)
        if let tool = (view.window?.windowController as? TablessWindowController)?.tool as? Parsimony, tool.task == .distanceMatrix, criterionPopup !== searchMethodPopup {
            criterionPopup?.isEnabled = false
        }
        self.summaryViewController?.updateSummary()
        fitMenuToTask()
        showWhetherThereAreOptions()

    }

}


/// The page of the PAUP* Tool's window that shows what PAUP* printed when it last did what
/// the tool asks: what came of it at the top, and all that PAUP* printed under it.
class PaupOutputViewController: NSViewController {

    static let tabIdentifier = "PaupOutput"
    static let nothingYet = "The tool has not been run."
    static let notReached = "PAUP* did not get to this tool: a tool before it in the session failed."

    weak var tool: Parsimony?

    let headline = NSTextField(wrappingLabelWithString: "")
    let textView = NSTextView()

    /// Add the page to the window of a PAUP* Tool, after the pages of its settings.
    static func add(to window: TablessWindowController, tool: Parsimony?) {
        guard let overview = window.contentVC?.tabViewItems.first(where: { ($0.identifier as? String) == PaupTablessViewItems.Overview.rawValue })?
                .viewController as? NSTabViewController,
              !overview.tabViewItems.contains(where: { ($0.identifier as? String) == tabIdentifier }) else { return }
        let page = PaupOutputViewController()
        page.tool = tool
        let item = NSTabViewItem(viewController: page)
        item.identifier = tabIdentifier
        item.label = "Output"
        overview.addTabViewItem(item)
    }

    /// Leave the window of a tool with the pages of its task: the criterion for a tool that
    /// sets the assumptions, and what it has PAUP* do for a tool that works on trees. (The
    /// tool of an older document, which did both, keeps every page.)
    static func showPages(of window: TablessWindowController, for task: PaupTask?) {
        guard let task = task,
              let overview = window.contentVC?.tabViewItems.first(where: { ($0.identifier as? String) == PaupTablessViewItems.Overview.rawValue })?
                .viewController as? NSTabViewController else { return }
        let unwanted = task.takesData ? [PaupTablessViewItems.PaupSearch.rawValue] : [PaupTablessViewItems.PaupCriterion.rawValue, "Data"]
        for item in overview.tabViewItems where unwanted.contains((item.identifier as? String) ?? "") {
            overview.removeTabViewItem(item)
        }
    }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityLabel("What PAUP* printed")
        scroll.documentView = textView
        headline.isSelectable = true
        let rows = NSStackView(views: [headline, scroll])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 10
        rows.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        scroll.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        rows.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        view = rows
        preferredContentSize = NSSize(width: 640, height: 420)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(outputChanged(_:)), name: .paupOutputDidChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if tool == nil { tool = (view.window?.windowController as? TablessWindowController)?.tool as? Parsimony }
        refresh()
    }

    @objc private func outputChanged(_ notification: Notification) {
        if (notification.object as? Parsimony) === tool { refresh() }
    }

    /// What is said at the top of the page: that PAUP* stopped, and at what; or what came of
    /// the tool's part.
    static func headlineText(for tool: Parsimony) -> (text: String, isProblem: Bool) {
        if let problem = tool.paupProblem { return ("PAUP* stopped: " + problem, true) }
        if tool.paupOutput.isEmpty && tool.wasReached { return ("PAUP* did what the tool asks. It printed nothing for it.", false) }
        if tool.paupOutput.isEmpty { return (tool.wasNotReached ? notReached : nothingYet, tool.wasNotReached) }
        let results = PaupOutput.results(in: tool.paupOutput)
        return (results.isEmpty ? "PAUP* did what the tool asks." : results.joined(separator: "\n"), false)
    }

    func refresh() {
        guard isViewLoaded, let tool = tool else { return }
        let (text, isProblem) = PaupOutputViewController.headlineText(for: tool)
        headline.stringValue = text
        headline.textColor = isProblem ? .systemRed : .labelColor
        textView.string = tool.paupOutput
    }
}

extension PaupOverviewViewController: SummaryViewControllerDelegate {
    
    func searchSummaryType() -> SummaryType {
        switch options?.searchMethod {
        case PaupOptions.SearchMethod.heuristic.rawValue:
            return .heuristicSearch
        case PaupOptions.SearchMethod.exhaustive.rawValue:
            return .exhaustiveSearch
        case PaupOptions.SearchMethod.branchAndBound.rawValue:
            return .branchAndBoundSearch
        default:
            break
        }
        if let options = options, !options.isSearch { return .task }
        return .heuristicSearch
    }
    func criterionSummaryType() -> SummaryType {
        switch options?.criterion {
        case PaupOptions.Criteria.parsimony.rawValue:
            return .parsimony
        case PaupOptions.Criteria.likelihood.rawValue:
            return .likelihood
        case PaupOptions.Criteria.distance.rawValue:
            return .distance
        default:
            break
        }
        return .parsimony
    }
    
    
    func summaryType() -> SummaryType {
        if let type = self.type {
            if type == PaupTablessViewItems.PaupCriterion.rawValue {
                return criterionSummaryType()
            } else {
                return searchSummaryType()
            }
        }
        return .data
    }
    
    func distancePart() -> PaupOptions.DistancePart {
        return ((view.window?.windowController as? TablessWindowController)?.tool as? Parsimony)?.distancePart ?? .all
    }

    func getSummaryData() -> Any? {
        return options
    }
    
    
}
