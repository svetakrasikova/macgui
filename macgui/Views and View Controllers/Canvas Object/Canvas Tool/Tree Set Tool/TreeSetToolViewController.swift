//
//  TreeSetToolViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 10/8/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TreeSetToolViewController: InfoToolViewController, NSTableViewDelegate, NSTableViewDataSource {
    
    enum Columns: String {
        case name, count
    }
    
    @IBOutlet weak var inletsTableView: NSTableView!
    
    weak var treeset: TreeSet? {
        return self.tool as? TreeSet
    }
    
    var widthConstraint = NSLayoutConstraint()
    /// The least width of the rows under the box: the burn-in and the outgroup.
    static let leastWidthOfRows: CGFloat = 330
    
    @IBOutlet weak var boxView: NSBox!
    
    
    
    func addWidthConstraintToBox(width: CGFloat) {
        removeWidthConstraintFromBox()
        widthConstraint = NSLayoutConstraint(item: boxView as Any,
                                             attribute: NSLayoutConstraint.Attribute.width,
                                             relatedBy: NSLayoutConstraint.Relation.equal,
                                             toItem: nil,
                                             attribute: NSLayoutConstraint.Attribute.notAnAttribute,
                                             multiplier: 1,
                                             constant: width)
        boxView.addConstraint(widthConstraint)
    }
    
    func removeWidthConstraintFromBox() {
        boxView.removeConstraint(widthConstraint)
    }
    
    @objc dynamic var sources: [TreeSource] {
        var sources: [TreeSource] = []
        if let treeset = self.treeset {
            sources = treeset.sources
        }
        return sources
    }
    
    @IBAction func controlSources(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment{
        case 0:
            addInlet()
        case 1:
            removeInlet()
        default:
            break
        }
        inletsTableView.reloadData()
        resizeColumnsToFitContent()
    }
    
    func addInlet(){
        self.treeset?.inlets.append(Connector(type: .treedata))
        self.treeset?.sources.append(TreeSource())
        NotificationCenter.default.post(name: .didUpdateAnalysis, object: self)
    }
    
    func removeInlet() {
        
        guard let treeset = self.treeset else { return }
        let row = inletsTableView.selectedRow
        if row >= 0  && inletsTableView.selectedRowIndexes.count == 1  {
            
            if sources[row].key  == "unconnected inlet" {
                var indexToRemove: Int = -1
                for (i,v) in treeset.inlets.enumerated() {
                    if !v.isConnected {
                        indexToRemove = i
                        break
                    }
                }
                if indexToRemove >= 0 {
                    treeset.inlets.remove(at: indexToRemove)
                }
                self.treeset?.sources.remove(at: row)
                
            } else if let tool = sources[row].tool  {
                for connection in self.treeset!.analysis.arrows {
                    if connection.from == tool {
                        if let index = treeset.analysis.arrows.firstIndex(of: connection) {
                            treeset.analysis.arrows.remove(at: index)
                            treeset.removeNeighbor(connectionType: .treedata, linkType: .inlet)
                            tool.removeNeighbor(connectionType: .treedata, linkType: .outlet)
                        }
                        break
                    }
                }
                treeset.removeTreeSource(hash: tool.description.hashValue)
                
            } else {
                treeset.removeTreeSource(hash: sources[row].hashVal)
                
            }
            inletsTableView.removeRows(at: IndexSet(integer: row))
            NotificationCenter.default.post(name: .didUpdateAnalysis, object: self)
        }
    }
    
    // MARK: - NSTableViewDataSource
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        return sources.count
    }
    
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        
        if tableColumn?.identifier.rawValue == Columns.name.rawValue {
            if let tool = sources[row].tool {
                return tool.name
            } else {
                return sources[row].key
            }
        } else {
            return sources[row].count
        }
    }
    
    
    func resizeColumn(columnName: String) {
        var longest:CGFloat = 0
        let columnNumber = inletsTableView.column(withIdentifier: NSUserInterfaceItemIdentifier(columnName))
        let column = inletsTableView.tableColumns[columnNumber]
        for row in  0..<inletsTableView.numberOfRows {
            let view = inletsTableView.view(atColumn: columnNumber, row: row, makeIfNecessary: true) as! NSTableCellView
            let width = String.lengthOfLongestString([view.textField!.stringValue])
            if (longest < width) {
                longest = width
            }
        }
        
        column.width = longest
        column.minWidth = longest
    }
    
    func resizeColumnsToFitContent() {
        inletsTableView.resizeColumnToFit(columnName: Columns.name.rawValue)
        inletsTableView.resizeColumnToFit(columnName: Columns.count.rawValue)
    }
    
    
    // MARK: - Burn-in
    
    let burninField = NSTextField(string: "")
    let burninCountLabel = NSTextField(labelWithString: "")
    /// Which run of a chain is passed on to the tools after the Tree Set.
    let runsPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    
    // MARK: - Outgroup and rooting
    
    let outgroupLabel = NSTextField(labelWithString: "")
    let chooseOutgroupButton = NSButton(title: "Choose…", target: nil, action: nil)
    let useDataOutgroupButton = NSButton(title: "Use the Data's", target: nil, action: nil)
    let ignoreRootCheckbox = NSButton(checkboxWithTitle: "Set aside the root the trees have, and root them on the outgroup", target: nil, action: nil)
    private var outgroupChooser: OutgroupChooser?
    
    private func showRooting() {
        guard let treeset = self.treeset else { return }
        let names = treeset.outgroup.map { $0.replacingOccurrences(of: "_", with: " ") }
        let list = names.isEmpty ? "none" : (names.count <= 3 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more")
        let chosenHere = !treeset.outgroupOverride.isEmpty
        let source = chosenHere ? "chosen here" : (treeset.upstreamOutgroup != nil ? "from the data" : "the first taxon")
        outgroupLabel.stringValue = "Outgroup: \(list) (\(source))"
        useDataOutgroupButton.isEnabled = chosenHere
        chooseOutgroupButton.isEnabled = !treeset.trees.isEmpty
        ignoreRootCheckbox.state = treeset.ignoresRootOfTrees ? .on : .off
        // only trees with a root of their own have one to set aside
        let rooted = treeset.trees.first?.isRooted ?? false
        ignoreRootCheckbox.isEnabled = rooted || treeset.ignoresRootOfTrees
        ignoreRootCheckbox.toolTip = rooted
            ? "These trees have a root of their own (as the trees of a molecular clock do), which is kept. Tick this to show and summarize them rooted on the outgroup instead."
            : "These trees have no root of their own: they are rooted on the outgroup."
    }
    
    @objc func chooseOutgroup(_ sender: Any?) {
        guard let treeset = self.treeset, let window = view.window, let taxa = treeset.trees.first?.taxonNames else { return }
        let fallback = (treeset.upstreamOutgroup ?? []).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
        let chooser = OutgroupChooser(taxa: taxa.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, outgroup: treeset.outgroupOverride,
                                      explanation: "Tick the taxa to root these trees on, in place of the outgroup that comes with the data. The choice is also used by the tools that follow this one.",
                                      fallback: fallback.isEmpty ? "the first taxon" : "the one of the data, \(fallback)")
        outgroupChooser = chooser
        chooser.begin(on: window) { [weak self] in
            treeset.outgroupOverride = chooser.chosen
            self?.outgroupChooser = nil
            self?.showRooting()
            return true
        }
    }
    
    @objc func useDataOutgroup(_ sender: Any?) {
        treeset?.outgroupOverride = []
        showRooting()
    }
    
    @objc func ignoreRootChanged(_ sender: Any?) {
        treeset?.ignoresRootOfTrees = ignoreRootCheckbox.state == .on
        showRooting()
    }
    private var burninRow: NSStackView?
    
    /// Put a line for the burn-in between the list of sources and the buttons.
    private func addBurninRow() {
        guard burninRow == nil, let box = boxView else { return }
        let label = NSTextField(labelWithString: "Burn-in to discard:")
        burninField.alignment = .right
        burninField.target = self
        burninField.action = #selector(burninEntered(_:))
        burninField.translatesAutoresizingMaskIntoConstraints = false
        burninField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let percent = NSTextField(labelWithString: "% of each run")
        burninCountLabel.textColor = .labelColor
        burninCountLabel.lineBreakMode = .byTruncatingTail
        let line = NSStackView(views: [label, burninField, percent])
        line.orientation = .horizontal
        line.spacing = 6
        // the outgroup the trees are rooted on, and whether a root of their own is kept
        outgroupLabel.lineBreakMode = .byTruncatingTail
        outgroupLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for (button, action) in [(chooseOutgroupButton, #selector(chooseOutgroup(_:))), (useDataOutgroupButton, #selector(useDataOutgroup(_:)))] {
            button.target = self
            button.action = action
            button.controlSize = .small
            button.bezelStyle = .rounded
        }
        ignoreRootCheckbox.target = self
        ignoreRootCheckbox.action = #selector(ignoreRootChanged(_:))
        ignoreRootCheckbox.lineBreakMode = .byWordWrapping
        let outgroupButtons = NSStackView(views: [chooseOutgroupButton, useDataOutgroupButton])
        outgroupButtons.spacing = 6
        let divider = NSBox()
        divider.boxType = .separator
        runsPopUp.target = self
        runsPopUp.action = #selector(runChosen(_:))
        runsPopUp.toolTip = "The tools after this one (a Tree Set Summary, a Tree Set Diagnostic Tool, a Model Tool) are given the trees of all the runs of the chain, or of one run only. The trees of the other runs are kept."
        let runsLine = NSStackView(views: [NSTextField(labelWithString: "Pass on:"), runsPopUp])
        runsLine.orientation = .horizontal
        runsLine.spacing = 6
        let row = NSStackView(views: [line, runsLine, burninCountLabel, divider, outgroupLabel, outgroupButtons, ignoreRootCheckbox])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 6
        row.setCustomSpacing(10, after: burninCountLabel)
        row.setCustomSpacing(10, after: divider)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        row.translatesAutoresizingMaskIntoConstraints = false
        row.toolTip = "The first part of each run is burn-in: it is not passed on to a Tree Set Summary tool. The trees themselves are kept; in the viewer their number is shown in gray."
        view.addSubview(row)
        // the buttons used to follow the box directly
        var buttons: NSView?
        for constraint in view.constraints where constraint.firstAttribute == .top && constraint.secondAttribute == .bottom && constraint.secondItem === box {
            buttons = constraint.firstItem as? NSView
            constraint.isActive = false
        }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: box.bottomAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            row.widthAnchor.constraint(greaterThanOrEqualToConstant: TreeSetToolViewController.leastWidthOfRows),
        ])
        if let buttons = buttons {
            buttons.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 12).isActive = true
        } else {
            row.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20).isActive = true
        }
        burninRow = row
    }
    
    private func showBurnin() {
        guard let treeset = self.treeset else { return }
        burninField.stringValue = TypedNumber.percent(treeset.burninFraction)
        let total = treeset.trees.count, discarded = treeset.burninFlags.filter { $0 }.count
        var said = total == 0 ? "No trees yet." : "\(discarded) of \(total) \(total == 1 ? "tree" : "trees") \(discarded == 1 ? "is" : "are") burn-in."
        if let described = treeset.runsDescription { said = "\(described). " + said }
        // the runs there are (and the one that was chosen, should there be fewer runs now)
        let runs = treeset.runStretches.count
        runsPopUp.removeAllItems()
        runsPopUp.addItem(withTitle: runs > 1 ? "All \(runs) runs" : "All runs")
        for run in 1...max(runs > 1 ? runs : 0, treeset.passedRun, 1) where runs > 1 || treeset.passedRun >= 1 {
            runsPopUp.addItem(withTitle: run <= runs ? "Run \(run) only" : "Run \(run) only (there is no such run now: all are passed on)")
        }
        runsPopUp.selectItem(at: min(max(treeset.passedRun, 0), runsPopUp.numberOfItems - 1))
        runsPopUp.isEnabled = runsPopUp.numberOfItems > 1
        if treeset.chosenRun != nil {
            let passed = treeset.summarizedTrees.count
            said += " \(passed) \(passed == 1 ? "tree is" : "trees are") passed on."
        }
        burninCountLabel.stringValue = said
    }

    /// Take the run that was chosen.
    @objc func runChosen(_ sender: Any?) {
        guard let treeset = self.treeset else { return }
        treeset.passedRun = max(runsPopUp.indexOfSelectedItem, 0)
        showBurnin()
    }
    
    /// Take the burn-in that was typed.
    @objc func burninEntered(_ sender: Any?) {
        guard let treeset = self.treeset else { return }
        // (what is not a number leaves the burn-in as it was, and the field says so again)
        guard let typed = burninField.typedNumber else { showBurnin(); return }
        let fraction = min(max(typed / 100.0, 0.0), 0.9)
        if abs(fraction - treeset.burninFraction) > 1e-9 { treeset.burninFraction = fraction }
        showBurnin()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        addBurninRow()
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        addBurninRow()
        showBurnin()
        showRooting()
        inletsTableView.reloadData()
        resizeColumnsToFitContent()
        // as wide as its table needs, and no narrower than the rows under it (which are 2 points in from it)
        addWidthConstraintToBox(width: max(boxView.fittingSize.width, TreeSetToolViewController.leastWidthOfRows + 2))
        
    }
    @IBAction func okClicked(_ sender: NSButton) {
        burninEntered(sender)
        postDismissNotification()
    }
    
    @IBAction func importTrees(_ sender: NSButton) {
        
        if let treeset = self.treeset {
            postDismissNotification()
            treeset.delegate?.startProgressIndicator()
            let panel = NSOpenPanel()
            let textType : UInt32 = UInt32(NSHFSTypeCodeFromFileType("TEXT"))
            panel.allowedFileTypes = ["nex", NSFileTypeForHFSTypeCode(textType)]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = true
            panel.canChooseFiles = true
            panel.begin {
                result in
                if result == .OK {
                    // (every file that was chosen, in the order of the panel)
                    treeset.runBackgroundImportTask(urls: panel.urls)
                }
            }
        }
        
    }
    
}

