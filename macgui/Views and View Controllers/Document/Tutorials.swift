//
//  Tutorials.swift
//  macgui
//
//  The documents of the RevBayes tutorials that come with the application, and the window that
//  lists them (Open Tutorial in the File menu). A tutorial is opened as a new document that has
//  no file yet: the document in the application is never written to, and what the user does
//  with it is saved wherever the user chooses.
//

import Cocoa

/// One document of a tutorial.
struct Tutorial: Equatable {

    /// The file of the document.
    let file: URL
    /// The tutorial it is from ("ctmc"), which is the part of its file's name before "__".
    let topic: String
    /// What it is called within that tutorial ("mcmc_GTR"): the rest of the name, without ".revgui".
    let name: String
    /// The files it reads, in words. Empty if that is not known.
    let reads: String

    /// The name of its file without ".revgui": what the new document is called.
    var documentName: String { return file.deletingPathExtension().lastPathComponent }
}

enum Tutorials {

    enum Problem: LocalizedError {
        case notRead(String)
        var errorDescription: String? {
            switch self {
            case .notRead(let name): return "The tutorial \u{201C}\(name)\u{201D} could not be read."
            }
        }
    }

    /// The folder of the tutorials in the application.
    static var folder: URL? {
        return Bundle.main.resourceURL?.appendingPathComponent("Tutorials", isDirectory: true)
    }

    /// The tutorials in a folder, in the order of their names. What each reads is taken from the
    /// list in the folder (index.tsv: on each line the name of a file, a tab, and the files it reads).
    static func tutorials(in folder: URL?) -> [Tutorial] {
        guard let folder = folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var reads: [String: String] = [:]
        if let list = try? String(contentsOf: folder.appendingPathComponent("index.tsv"), encoding: .utf8) {
            for line in list.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: "\t")
                if parts.count >= 2 { reads[parts[0]] = parts[1].trimmingCharacters(in: .whitespaces) }
            }
        }
        return files.filter { $0.pathExtension.lowercased() == "revgui" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { file in
                let whole = file.deletingPathExtension().lastPathComponent
                let topic: String, name: String
                if let cut = whole.range(of: "__") {
                    topic = String(whole[..<cut.lowerBound])
                    name = String(whole[cut.upperBound...])
                } else {
                    topic = whole
                    name = whole
                }
                return Tutorial(file: file, topic: topic, name: name, reads: reads[file.lastPathComponent] ?? "")
            }
    }

    /// The tutorials by topic, the topics in the order of their names.
    static func byTopic(_ tutorials: [Tutorial]) -> [(topic: String, tutorials: [Tutorial])] {
        var order: [String] = [], groups: [String: [Tutorial]] = [:]
        for tutorial in tutorials {
            if groups[tutorial.topic] == nil { order.append(tutorial.topic) }
            groups[tutorial.topic, default: []].append(tutorial)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// A topic as it is shown: its name with spaces for the underscores.
    static func title(ofTopic topic: String) -> String {
        return topic.replacingOccurrences(of: "_", with: " ")
    }

    /// A new document with what the tutorial's document holds. It has no file, and is called
    /// what the tutorial's document is called, so that its analysis keeps its name. The
    /// document is not shown yet.
    static func makeDocument(of tutorial: Tutorial) throws -> Document {
        let controller = NSDocumentController.shared
        guard let data = try? Data(contentsOf: tutorial.file),
              let type = controller.defaultType,
              let document = try controller.makeUntitledDocument(ofType: type) as? Document else {
            throw Problem.notRead(tutorial.documentName)
        }
        do {
            try document.read(from: data, ofType: type)
        } catch {
            throw Problem.notRead(tutorial.documentName)
        }
        document.displayName = tutorial.documentName
        document.nameAnalysisAfterDocument()
        // A tool brings itself up to date when the workspace first asks whether it is ready (an
        // MCMC Tool lists the moves of its model then). That is done here, before the document
        // is shown, and is not an edit: a tutorial that was only looked at closes without a
        // question about saving it.
        for tool in document.analysis.tools { _ = tool.unresolvedReasons }
        document.updateChangeCount(.changeCleared)
        return document
    }

    /// Opens a tutorial as a new document, in a window.
    @discardableResult
    static func open(_ tutorial: Tutorial) throws -> Document {
        let document = try makeDocument(of: tutorial)
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        return document
    }
}

// MARK: - The window

/// The list of the tutorials: the topics, and under each its documents with the files they read.
final class TutorialsWindowController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    static let shared = TutorialsWindowController(tutorials: Tutorials.tutorials(in: Tutorials.folder))

    /// A topic in the list. (The outline keeps its rows by identity, so a topic is an object.)
    final class Topic: NSObject {
        let name: String
        let rows: [Row]
        init(name: String, tutorials: [Tutorial]) {
            self.name = name
            self.rows = tutorials.map { Row($0) }
        }
    }

    /// A tutorial in the list.
    final class Row: NSObject {
        let tutorial: Tutorial
        init(_ tutorial: Tutorial) { self.tutorial = tutorial }
    }

    let topics: [Topic]
    let outline = NSOutlineView()
    private(set) var openButton: NSButton!

    init(tutorials: [Tutorial]) {
        topics = Tutorials.byTopic(tutorials).map { Topic(name: $0.topic, tutorials: $0.tutorials) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Open Tutorial"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 300)
        super.init(window: window)

        let count = tutorials.count
        let explanation = NSTextField(wrappingLabelWithString: count == 0
            ? "This copy of the program has no tutorials in it."
            : "These are the analyses of the RevBayes tutorials, set up and ready to run. Choose one and press Open. It opens as a new document, which you can change and save as you like.")
        explanation.textColor = .labelColor

        for (id, title, width) in [("name", "Tutorial", CGFloat(280)), ("reads", "Reads", CGFloat(420))] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 120
            outline.addTableColumn(column)
        }
        outline.outlineTableColumn = outline.tableColumns.first
        outline.dataSource = self
        outline.delegate = self
        outline.rowHeight = 20
        outline.allowsMultipleSelection = false
        outline.usesAlternatingRowBackgroundColors = true
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.target = self
        outline.doubleAction = #selector(rowDoubleClicked(_:))
        let scrollView = NSScrollView()
        scrollView.documentView = outline
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPushed(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let open = NSButton(title: "Open", target: self, action: #selector(openPushed(_:)))
        open.keyEquivalent = "\r"
        open.isEnabled = false
        openButton = open
        let buttons = NSStackView(views: [NSView(), cancel, open])
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [explanation, scrollView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [explanation, scrollView, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 760, height: 520))
        window.center()
        outline.reloadData()
    }

    required init?(coder: NSCoder) {
        fatalError("TutorialsWindowController is created in code")
    }

    /// Brings the window to the front.
    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(outline)
    }

    /// The tutorial that is selected, if a tutorial and not a topic is.
    var selectedTutorial: Tutorial? {
        return (outline.item(atRow: outline.selectedRow) as? Row)?.tutorial
    }

    @objc func cancelPushed(_ sender: Any?) {
        window?.close()
    }

    override func cancelOperation(_ sender: Any?) {
        window?.close()
    }

    @objc func openPushed(_ sender: Any?) {
        guard let tutorial = selectedTutorial else { return }
        do {
            try Tutorials.open(tutorial)
            window?.close()
        } catch {
            let alert = NSAlert()
            alert.messageText = error.localizedDescription
            alert.runModal()
        }
    }

    /// A double click opens a tutorial, and opens or closes a topic.
    @objc func rowDoubleClicked(_ sender: Any?) {
        let item = outline.item(atRow: outline.clickedRow)
        if let topic = item as? Topic {
            if outline.isItemExpanded(topic) { outline.collapseItem(topic) } else { outline.expandItem(topic) }
        } else if item is Row {
            openPushed(sender)
        }
    }

    // MARK: The list

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return topics.count }
        return (item as? Topic)?.rows.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let topic = item as? Topic { return topic.rows[index] }
        return topics[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        return item is Topic
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue else { return nil }
        var text = ""
        var bold = false
        if let topic = item as? Topic {
            bold = true
            if id == "name" { text = Tutorials.title(ofTopic: topic.name) }
            if id == "reads" { text = topic.rows.count == 1 ? "1 analysis" : "\(topic.rows.count) analyses" }
        } else if let row = item as? Row {
            text = id == "name" ? row.tutorial.name : row.tutorial.reads
        }
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        field.font = bold && id == "name" ? NSFont.boldSystemFont(ofSize: NSFont.systemFontSize) : NSFont.systemFont(ofSize: NSFont.systemFontSize)
        field.textColor = bold && id == "reads" ? .secondaryLabelColor : .labelColor
        field.toolTip = text
        let cell = NSTableCellView()
        cell.textField = field
        cell.addSubview(field)
        field.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        openButton.isEnabled = selectedTutorial != nil
    }
}
