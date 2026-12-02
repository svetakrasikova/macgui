//
//  ReadNumbersViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/14/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ReadNumbersViewController: NSSplitViewController, ReadNumbersNavigatorViewControllerDelegate{
    

    weak var numberData: NumberData?
    
    var minNavigatorWidth: CGFloat {
        let margin: CGFloat = 60.0
        if let numberData = self.numberData {
            let listNames = numberData.numberLists.map {$0.name}
            return margin + String.lengthOfLongestString(listNames)
        }
        return margin
    }
    
    @IBOutlet weak var inspectorSplitView: NSSplitView!
    

    var navigator: ReadNumbersNavigatorViewController? {
        for item in splitViewItems {
            if let navigator = item.viewController as? ReadNumbersNavigatorViewController {
                return navigator
            }
        }
        return nil
    }
    
    var readNumbersViewer: ReadNumbersViewerViewController? {
        for item in splitViewItems {
            if let viewer = item.viewController as? ReadNumbersViewerViewController {
                return viewer
            }
        }
        return nil
    }
    
    func readNumbersNavigatorViewController(selectedListIndex: Int) {
        readNumbersViewer?.showSelectedNumberData(listIndex: selectedListIndex)
    }
    
    
    
    override func viewDidLoad() {
        super.viewDidLoad()
    }

    
    override func viewWillAppear() {
        super.viewWillAppear()
        guard let navigator = self.navigator else { return }
        navigator.delegate = self
        readNumbersViewer?.delegate = self
        if let inspectorWC = view.window?.windowController as? InspectorWindowController {
            self.numberData = inspectorWC.numberData
        }

        NSLayoutConstraint(item: navigator.view as Any, attribute: NSLayoutConstraint.Attribute.width, relatedBy: NSLayoutConstraint.Relation.equal, toItem: nil, attribute: NSLayoutConstraint.Attribute.notAnAttribute, multiplier: 1, constant: minNavigatorWidth).isActive = true
        
    }
    
   
    
}


// MARK: - The tables of a Read Numbers tool

/// The viewer of the tables of numbers a Read Numbers tool has read: the
/// tables by the names of their files, and the rows of the one that is
/// chosen. Built in code.
class NumberTablesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    let tables: [NumberTable]
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let tableView = NSTableView()
    private let summary = NSTextField(labelWithString: "")

    /// The table that is shown.
    var shown: NumberTable? {
        let index = popup.indexOfSelectedItem
        return index >= 0 && index < tables.count ? tables[index] : nil
    }

    init(tables: [NumberTable], toolName: String) {
        self.tables = tables
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Tables of \(toolName)"
        window.minSize = NSSize(width: 320, height: 200)
        super.init(window: window)

        popup.addItems(withTitles: tables.map { $0.fileName })
        popup.target = self
        popup.action = #selector(tableChosen(_:))
        summary.textColor = .labelColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.allowsColumnReordering = false
        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        let top = NSStackView(views: [NSTextField(labelWithString: "Table:"), popup, summary, NSView()])
        top.orientation = .horizontal
        top.spacing = 8
        let stack = NSStackView(views: [top, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [top, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        }
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()
        showTable()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tableChosen(_ sender: Any?) {
        showTable()
    }

    /// The titles of the columns of a table: those of its file, or their numbers.
    static func titles(of table: NumberTable) -> [String] {
        let width = table.rows.map { $0.count }.max() ?? 0
        return (0..<width).map { $0 < table.header.count ? table.header[$0] : String($0 + 1) }
    }

    /// A number as it is shown: whole numbers without a point, others as they are.
    static func text(_ value: Double) -> String {
        return value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    private func showTable() {
        for column in tableView.tableColumns { tableView.removeTableColumn(column) }
        guard let table = shown else {
            summary.stringValue = "No table has been read."
            tableView.reloadData()
            return
        }
        let row = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        row.title = "Row"
        row.width = 44
        tableView.addTableColumn(row)
        for (index, title) in NumberTablesWindowController.titles(of: table).enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(index)))
            column.title = title
            column.width = 90
            tableView.addTableColumn(column)
        }
        let columns = table.rows.map { $0.count }.max() ?? 0
        summary.stringValue = table.cellTexts != nil
            ? "\(table.rows.count) \(table.rows.count == 1 ? "line" : "lines"), kept as written for RevBayes to read"
            : "\(table.rows.count) \(table.rows.count == 1 ? "row" : "rows") of \(columns) \(columns == 1 ? "number" : "numbers")"
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return shown?.rows.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let table = shown, let column = tableColumn, row < table.rows.count else { return nil }
        var text = ""
        if column.identifier.rawValue == "row" {
            text = String(row + 1)
        } else if let index = Int(column.identifier.rawValue), index < table.rows[row].count {
            if let words = table.cellTexts, row < words.count, index < words[row].count {
                text = words[row][index]
            } else {
                text = NumberTablesWindowController.text(table.rows[row][index])
            }
        }
        let field = NSTextField(labelWithString: text)
        field.alignment = table.cellTexts == nil || column.identifier.rawValue == "row" ? .right : .left
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        if column.identifier.rawValue == "row" { field.textColor = .labelColor }
        return field
    }
}
