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
            return tool.distancesSource != nil
                ? "The tree is made from the distance matrix of the Distance Matrix tool joined to this one."
                : "No distance matrix is joined to this tool. Join the green diamond outlet of a Distance Matrix tool to the green diamond inlet of this tool."
        }
        guard let criterion = tool.criterion else {
            return "No Criterion tool is before this one. Join the pink square outlet of one to the pink square inlet of this tool."
        }
        return "Criterion: \(PaupOptions.getCriteria()[min(max(criterion, 0), 2)]), as the Criterion tool before this one sets it."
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
                parsimony.resetSearchSettings()
                searchMethodPopup.selectItem(at: options.searchMethod)
            } else {
                // (the settings go back to what they were at first; the criterion too, where it can be changed)
                let criterion = parsimony.options.criterion
                parsimony.options.revertCriterionToFactorySettings()
                if parsimony.task == .distanceMatrix { parsimony.options.criterion = PaupOptions.Criteria.distance.rawValue }
                if parsimony.task == .assumptions {
                    let now = parsimony.options.criterion
                    parsimony.options.criterion = criterion
                    if parsimony.canSetCriterion(now) { parsimony.options.criterion = now }
                }
                criterionPopup.selectItem(at: options.criterion)
                showWhichCriteriaCanBeChosen()
            }
            
        }
        summaryViewController?.updateSummary()
        showWhetherThereAreOptions()

    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        addStartFromMemoryCheckbox()
        // (an arrow that is added or removed changes which criteria can be chosen)
        NotificationCenter.default.addObserver(self, selector: #selector(arrowsMayHaveChanged(_:)), name: .didUpdateDocument, object: nil)
        preferredContentSize =  NSSize(width: 450, height: view.fittingSize.height)
        
    }
    
    /// A Distance Matrix tool is of the distance criterion, and of no other: its page has no
    /// criterion to choose. (Before the page is seen, so that the menu is never shown.)
    func hideCriterionChoiceOfADistanceMatrixTool() {
        // (only the page of the criterion has the menu of the criteria)
        guard paupToolOfWindow?.task == .distanceMatrix, isViewLoaded, let popup = criterionPopup else { return }
        popup.superview?.isHidden = true
    }

    @objc private func arrowsMayHaveChanged(_ notification: Notification) {
        showWhichCriteriaCanBeChosen()
    }

    /// What is said under the menu of the criteria when some cannot be chosen.
    private(set) var criterionLockLabel: NSTextField?

    /// The distance criterion works on a distance matrix, and parsimony and likelihood on an
    /// alignment. A criterion can be chosen when an arrow brings the Criterion tool what it
    /// works on. The menu is blank when the criterion of the tool is not one of those.
    func showWhichCriteriaCanBeChosen() {
        guard isViewLoaded, let popup = criterionPopup, let tool = paupToolOfWindow, tool.task == .assumptions else { return }
        popup.autoenablesItems = false
        for (index, item) in popup.itemArray.enumerated() { item.isEnabled = tool.canSetCriterion(index) }
        if tool.canSetCriterion(tool.options.criterion) {
            if popup.indexOfSelectedItem != tool.options.criterion { popup.selectItem(at: tool.options.criterion) }
        } else {
            popup.select(nil)
        }
        if criterionLockLabel == nil, let rows = popup.superview?.superview as? NSStackView {
            let label = NSTextField(wrappingLabelWithString: "")
            label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            rows.insertArrangedSubview(label, at: 1)
            criterionLockLabel = label
        }
        let note = PaupOverviewViewController.criterionNote(for: tool)
        criterionLockLabel?.stringValue = note
        criterionLockLabel?.isHidden = note.isEmpty
    }

    /// What is said under the menu of the criteria when some cannot be chosen.
    static func criterionNote(for tool: Parsimony) -> String {
        if tool.distancesSource != nil && !tool.hasDistancesToWorkOn {
            return "No alignment is joined to the Distance Matrix tool, so it has no distances to give. To choose the distance criterion, join the green triangle outlet of a tool that has an alignment to the green triangle inlet of the Distance Matrix tool."
                + (tool.alignmentSource != nil ? "" : " To choose parsimony or likelihood, join an alignment to the green triangle inlet of this tool.")
        }
        switch (tool.alignmentSource != nil, tool.distancesSource != nil) {
        case (true, true): return ""
        case (true, false): return "An alignment is joined to the tool, and no distance matrix. To choose the distance criterion, join the green diamond outlet of a Distance Matrix tool to the green diamond inlet of this tool."
        case (false, true): return "A distance matrix is joined to the tool, and no alignment. To choose parsimony or likelihood, join the green triangle outlet of a tool that has an alignment to the green triangle inlet of this tool."
        case (false, false): return "Nothing is joined to the tool. Join an alignment to its green triangle inlet to choose parsimony or likelihood, and a distance matrix to its green diamond inlet to choose distance."
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        hideCriterionChoiceOfADistanceMatrixTool()
        showWhichCriteriaCanBeChosen()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        self.summaryViewController?.delegate = self
        if let tablessWindowController = view.window?.windowController as? TablessWindowController, let parsimony = tablessWindowController.tool as? Parsimony {
            self.options = parsimony.options
        }
        hideCriterionChoiceOfADistanceMatrixTool()
        self.summaryViewController?.updateSummary()
        showWhichCriteriaCanBeChosen()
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
              !overview.tabViewItems.contains(where: { $0.viewController is PaupDataViewController }) else { return }
        // (the distances of a Distance Matrix tool are looked at with its magnifying glass)
        // (the page of the data says which alignment the tool is given)
        if let place = overview.tabViewItems.firstIndex(where: { ($0.identifier as? String) == PaupDataViewController.tabIdentifier }) {
            let data = PaupDataViewController()
            data.tool = tool
            let item = NSTabViewItem(viewController: data)
            item.identifier = PaupDataViewController.tabIdentifier
            item.label = "Data"
            overview.removeTabViewItem(overview.tabViewItems[place])
            overview.insertTabViewItem(item, at: place)
        }
        // (what PAUP* printed is not shown in the window: a tool shows what came of its task)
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
        // (a Distance Matrix tool chooses no criterion: its settings are the model of the distances)
        if task == .distanceMatrix {
            overview.tabViewItems.first { ($0.identifier as? String) == PaupTablessViewItems.PaupCriterion.rawValue }?.label = "Model"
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
        if tool.paupOutput.isEmpty && tool.wasReached { return ("PAUP* output: nothing was printed for this tool.", false) }
        if tool.paupOutput.isEmpty { return (tool.wasNotReached ? notReached : nothingYet, tool.wasNotReached) }
        let results = PaupOutput.results(in: tool.paupOutput)
        return (results.isEmpty ? "PAUP* output" : results.joined(separator: "\n"), false)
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
        return paupToolOfWindow?.distancePart ?? .all
    }

    /// A Criterion tool that comes after a Distance Matrix tool says whose the distances are.
    func distanceNote() -> String? {
        guard let tool = paupToolOfWindow, tool.distancePart == .tree else { return nil }
        guard let distances = tool.distanceMatrixTool else { return "Distances: those of a Distance Matrix tool (none is before this tool)" }
        let measure = String(describing: PaupOptions.DSDistance(rawValue: distances.options.dsDistance) ?? .JC)
        return "Distances: \(measure) (set in the Distance Matrix tool)"
    }

    func getSummaryData() -> Any? {
        return options
    }
    
    
}


/// The page of a PAUP* Tool's window that says which data the tool works on: the alignment
/// joined to it, or the alignment PAUP* was given at the start of the session.
class PaupDataViewController: NSViewController {

    static let tabIdentifier = "Data"

    weak var tool: Parsimony?

    let text = NSTextField(wrappingLabelWithString: "")

    /// A line for each alignment: its name, and how many taxa and characters it has.
    static func lines(for tool: Parsimony) -> [String] {
        // (the alignment joined to the tool; or, for a tool that has none of its own, the one
        // PAUP* was given at the start of the session)
        guard let first = tool.session.first else { return [] }
        let matrices = tool.takesAlignment && !tool.alignedDataMatrices.isEmpty ? tool.alignedDataMatrices : first.alignedDataMatrices
        return matrices.map { matrix in
            let (_, characters) = matrix.getNumCharacters()
            let name = matrix.matrixName.isEmpty ? matrix.dataFileName : matrix.matrixName
            return "\(name) (\(matrix.numTaxa) taxa, \(characters) characters, \(matrix.getDataType()))"
        }
    }

    /// What the page says of the data of the tool.
    static func text(for tool: Parsimony) -> String {
        let lines = PaupDataViewController.lines(for: tool)
        let isFirst = tool.session.first === tool || (tool.takesAlignment && tool.alignmentSource != nil)
        // the distance criterion works on distances: its data are the distance matrix, not the alignment
        if tool.task == .assumptions && tool.options.criterion == PaupOptions.Criteria.distance.rawValue {
            guard tool.distanceMatrixTool != nil else {
                return "The distance criterion judges trees by a distance matrix, and no distance matrix is joined to this tool. Join the green diamond outlet of a Distance Matrix tool to the green diamond inlet of this tool."
            }
            return "The score for each tree is calculated from the distance matrix contained in the upstream Distance Matrix Tool."
        }
        if lines.isEmpty {
            return isFirst
                ? "No alignment is joined to the tool. Join the outlet of a tool that has an alignment (a Read Data tool, for one) to the inlet of this tool."
                : "No alignment is joined to the first tool of the session. PAUP* is given the data there, and this tool works on the same data."
        }
        // what the tool does with the data, and where the data are
        let use = tool.task == .distanceMatrix ? "The distances are calculated from" : "The tool works on"
        let place = isFirst ? "found upstream of this tool" : "given to PAUP* at the start of the session, upstream of this tool"
        if lines.count == 1 { return "\(use) the alignment, \(lines[0]), \(place)." }
        return "\(use) each of the alignments \(place):\n\n" + lines.joined(separator: "\n")
    }

    override func loadView() {
        text.isSelectable = true
        let rows = NSStackView(views: [text])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        text.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        rows.frame = NSRect(x: 0, y: 0, width: 450, height: 300)
        view = rows
        preferredContentSize = NSSize(width: 450, height: 300)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(documentChanged(_:)), name: .didUpdateDocument, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if tool == nil { tool = paupToolOfWindow }
        refresh()
    }

    @objc private func documentChanged(_ notification: Notification) { refresh() }

    func refresh() {
        guard isViewLoaded, let tool = tool else { return }
        text.stringValue = PaupDataViewController.text(for: tool)
    }
}


/// The page of a Distance Matrix tool's window that shows the distances PAUP* worked out when
/// the tool was last run, as a table: a row and a column for each taxon.
class PaupDistancesViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    static let tabIdentifier = "PaupDistances"
    static let nothingYet = "The tool has no distances. Run the analysis to calculate them."

    weak var tool: Parsimony?

    let headline = NSTextField(wrappingLabelWithString: "")
    /// Which matrix of data the table is of, when the tool has more than one.
    let matrixPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let table = NSTableView()
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    let exportButton = NSButton(title: "Export…", target: nil, action: nil)
    private(set) var shown: PaupDistanceMatrix?

    override func loadView() {
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel("Distances between the taxa")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        headline.isSelectable = true
        matrixPopUp.target = self
        matrixPopUp.action = #selector(matrixChosen(_:))
        copyButton.target = self
        copyButton.action = #selector(copyDistances(_:))
        copyButton.toolTip = "Copy the table, to paste into a spreadsheet or a document"
        exportButton.target = self
        exportButton.action = #selector(exportDistances(_:))
        exportButton.toolTip = "Save the table as a text file with tabs between its columns"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [matrixPopUp, spacer, copyButton, exportButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let rows = NSStackView(views: [headline, scroll, buttons])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 10
        rows.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        scroll.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        buttons.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        rows.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        view = rows
        preferredContentSize = NSSize(width: 640, height: 420)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(distancesChanged(_:)), name: .paupOutputDidChange, object: nil)
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func distancesChanged(_ notification: Notification) {
        guard (notification.object as AnyObject?) === tool else { return }
        reload()
    }

    @objc func matrixChosen(_ sender: Any?) {
        show(matrixPopUp.indexOfSelectedItem)
    }

    /// Show the distances of the tool as they are now.
    func reload() {
        let matrices = tool?.distanceMatrices ?? []
        let chosen = min(max(matrixPopUp.indexOfSelectedItem, 0), max(matrices.count - 1, 0))
        matrixPopUp.removeAllItems()
        matrixPopUp.addItems(withTitles: matrices.map { $0.title })
        matrixPopUp.isHidden = matrices.count < 2
        show(chosen)
    }

    private func show(_ index: Int) {
        let matrices = tool?.distanceMatrices ?? []
        shown = index < matrices.count ? matrices[index] : nil
        if index < matrices.count { matrixPopUp.selectItem(at: index) }
        let wanted = shown.map { ["taxon"] + $0.names.indices.map { String($0) } } ?? []
        if table.tableColumns.map({ $0.identifier.rawValue }) != wanted {
            for column in table.tableColumns { table.removeTableColumn(column) }
            for id in wanted {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
                column.title = id == "taxon" ? "Taxon" : String((Int(id) ?? 0) + 1)
                column.width = id == "taxon" ? 180 : 66
                column.minWidth = id == "taxon" ? 60 : 40
                if id != "taxon" { column.headerCell.alignment = .right }
                table.addTableColumn(column)
            }
        }
        for column in table.tableColumns {
            if let number = Int(column.identifier.rawValue), let names = shown?.names, number < names.count { column.headerToolTip = names[number] }
        }
        table.reloadData()
        if let matrix = shown {
            let measure = tool.map { String(describing: PaupOptions.DSDistance(rawValue: $0.options.dsDistance) ?? .JC) } ?? ""
            headline.stringValue = "\(measure) distances between the \(matrix.names.count) taxa of \(matrix.title)."
                + (matrix.hasUndefined ? " A dash is a distance PAUP* could not work out: the two sequences have no sites in common." : "")
        } else {
            headline.stringValue = PaupDistancesViewController.nothingYet
        }
        copyButton.isEnabled = shown != nil
        exportButton.isEnabled = shown != nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return shown?.names.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let matrix = shown, let id = tableColumn?.identifier.rawValue, row < matrix.names.count else { return nil }
        guard let column = Int(id) else {
            let field = NSTextField(labelWithString: "\(row + 1)  \(matrix.names[row])")
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = matrix.names[row]
            return field
        }
        guard column < matrix.names.count else { return nil }
        let value = matrix.values[row][column]
        let field = NSTextField(labelWithString: row == column ? "–" : PaupDistanceMatrix.text(value))
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        if row == column || value == nil { field.textColor = .tertiaryLabelColor }
        field.toolTip = "\(matrix.names[row]) and \(matrix.names[column])"
        return field
    }

    @objc func copyDistances(_ sender: Any?) {
        guard let text = shown?.tabText else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc func exportDistances(_ sender: Any?) {
        guard let window = view.window, let text = shown?.tabText else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "distances.tsv"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert.runInfoAlert(message: "The table could not be saved.", infoText: error.localizedDescription)
            }
        }
    }
}

/// The window that shows what came of a PAUP* Tool that works on trees: the score, the number
/// of trees and the time, and, when PAUP* scored trees, the table of the scores and of the
/// estimates of the parameters of the model, with a column for each tree.
class PaupResultsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    static let nothingYet = "The tool has no results. Run the analysis to make them."

    weak var tool: Parsimony?

    let headline = NSTextField(wrappingLabelWithString: "")
    let table = NSTableView()
    let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private(set) var scores = PaupScores(in: "")
    private var scroll = NSScrollView()

    /// Whether a tool has results to show.
    static func hasResults(_ tool: Parsimony) -> Bool {
        guard let task = tool.task, task.makesTrees, !tool.paupOutput.isEmpty else { return false }
        return !PaupOutput.results(in: tool.paupOutput).isEmpty || !PaupScores(in: tool.paupOutput).isEmpty
    }

    /// What is said above the table.
    static func headlineText(for tool: Parsimony) -> String {
        if let problem = tool.paupProblem { return "PAUP* stopped: " + problem }
        // (the lines of a table of scores are in the table)
        let lines = PaupOutput.results(in: tool.paupOutput).filter { !$0.hasPrefix("-ln L") && !$0.hasPrefix("Length ") }
        return lines.isEmpty && PaupScores(in: tool.paupOutput).isEmpty ? nothingYet : lines.joined(separator: "\n")
    }

    override func loadView() {
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel("Scores and estimates for each tree")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        headline.isSelectable = true
        copyButton.target = self
        copyButton.action = #selector(copyScores(_:))
        copyButton.toolTip = "Copy the table, to paste into a spreadsheet or a document"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, copyButton])
        buttons.orientation = .horizontal
        let rows = NSStackView(views: [headline, scroll, buttons])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 10
        rows.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        scroll.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        buttons.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        rows.frame = NSRect(x: 0, y: 0, width: 520, height: 380)
        view = rows
        preferredContentSize = NSSize(width: 520, height: 380)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(outputChanged(_:)), name: .paupOutputDidChange, object: nil)
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func outputChanged(_ notification: Notification) {
        guard (notification.object as AnyObject?) === tool else { return }
        reload()
    }

    func reload() {
        guard isViewLoaded, let tool = tool else { return }
        headline.stringValue = PaupResultsViewController.headlineText(for: tool)
        headline.textColor = tool.paupProblem != nil ? .systemRed : .labelColor
        headline.isHidden = headline.stringValue.isEmpty
        scores = PaupScores(in: tool.paupOutput)
        for column in table.tableColumns { table.removeTableColumn(column) }
        let first = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        first.title = ""
        first.width = 190
        table.addTableColumn(first)
        for (index, tree) in scores.trees.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tree\(index)"))
            column.title = "Tree \(tree)"
            column.width = 100
            table.addTableColumn(column)
        }
        table.reloadData()
        scroll.isHidden = scores.isEmpty
        copyButton.isHidden = scores.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return scores.rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, scores.rows.indices.contains(row) else { return nil }
        let index = tableView.tableColumns.firstIndex(of: column) ?? 0
        let values = scores.rows[row].values
        let text = index == 0 ? scores.rows[row].name : (values.indices.contains(index - 1) ? values[index - 1] : "")
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        field.alignment = index == 0 ? .left : .right
        if index > 0 { field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) }
        return field
    }

    @objc func copyScores(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(scores.tabText, forType: .string)
    }
}
