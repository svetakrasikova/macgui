//
//  AlignmentSetSummary.swift
//  macgui
//
//  The Alignment Summary Tool: summarizes the alignments an Alignment Set Tool holds. For each
//  alignment variable it counts how often each alignment was sampled, and gives the credible
//  set: the most probable alignments that together have a chosen probability.
//

import Cocoa

/// The summary of the sampled alignments of one alignment variable.
struct AlignmentSummary: Equatable {

    /// One alignment and how often it was sampled.
    struct Entry: Equatable {
        /// The number of samples with this alignment, and that as a part of the samples.
        var count: Int
        var probability: Double
        /// The probability of this alignment and of those before it.
        var cumulative: Double
        /// Whether the alignment is in the credible set.
        var inSet: Bool
        /// The alignment, with its columns in the standard order (see `standard(_:)`).
        var sample: SampledAlignments.Sample
    }

    /// The Rev name of the variable, and its name as it is listed.
    var name = ""
    var listedName = ""
    /// The samples that were counted, and those that were left out as burn-in.
    var used = 0
    var burnin = 0
    /// The alignments, from the one sampled most often to the one sampled least often.
    var entries: [Entry] = []
    /// The number of alignments in the credible set (the first so many of `entries`).
    var setSize = 0

    /// The columns of an alignment as statements of homology, in a standard order.
    ///
    /// A column says which residue of each taxon it holds (the first, the second, ...), or that it
    /// holds none. Two alignments that have the same columns say the same about homology, in
    /// whatever order the columns are written: a column with a residue of one taxon only can be
    /// written before or after a neighbor with a residue of another taxon only. The standard
    /// order writes the columns from the left, and takes each time the column with the next
    /// residue of the first taxon that can be written (every residue before its residues has been).
    ///
    /// Returns the columns in that order (for each, the number of the residue of each taxon, from 0,
    /// or -1) and the rows of the alignment written in that order. A column without a residue is left out.
    static func standard(_ sample: SampledAlignments.Sample) -> (columns: [[Int]], rows: [[String]]) {
        let taxa = sample.rows.count
        let width = sample.siteCount
        var residues = [[String]](repeating: [], count: taxa)
        var columns: [[Int]] = []
        for site in 0..<width {
            var column = [Int](repeating: -1, count: taxa)
            var any = false
            for taxon in 0..<taxa where site < sample.rows[taxon].count && sample.rows[taxon][site] != "-" {
                column[taxon] = residues[taxon].count
                residues[taxon].append(sample.rows[taxon][site])
                any = true
            }
            if any { columns.append(column) }
        }
        // the column of each residue
        var columnOf = residues.map { [Int](repeating: -1, count: $0.count) }
        for (index, column) in columns.enumerated() {
            for taxon in 0..<taxa where column[taxon] >= 0 { columnOf[taxon][column[taxon]] = index }
        }
        var next = [Int](repeating: 0, count: taxa)
        var order: [Int] = []
        order.reserveCapacity(columns.count)
        while order.count < columns.count {
            var taken = -1
            for taxon in 0..<taxa where next[taxon] < residues[taxon].count {
                let candidate = columnOf[taxon][next[taxon]]
                if (0..<taxa).allSatisfy({ columns[candidate][$0] < 0 || columns[candidate][$0] == next[$0] }) {
                    taken = candidate
                    break
                }
            }
            // (an alignment always has such a column; if this is not one, it is left as it was written)
            guard taken >= 0 else { return (columns, rows(of: columns, residues: residues)) }
            order.append(taken)
            for taxon in 0..<taxa where columns[taken][taxon] >= 0 { next[taxon] += 1 }
        }
        let ordered = order.map { columns[$0] }
        return (ordered, rows(of: ordered, residues: residues))
    }

    private static func rows(of columns: [[Int]], residues: [[String]]) -> [[String]] {
        return residues.indices.map { taxon in columns.map { $0[taxon] >= 0 ? residues[taxon][$0[taxon]] : "-" } }
    }

    /// The number of the most probable alignments that together have at least the probability
    /// `level`, for the numbers of samples of the alignments (from the most to the least) of `total` samples.
    static func setSize(counts: [Int], total: Int, level: Double) -> Int {
        guard total > 0 else { return 0 }
        // (the least number of samples that is the level or more; a number that is the level but for rounding counts)
        let needed = max(Int((min(max(level, 0.0), 1.0) * Double(total) - 1e-9).rounded(.up)), 1)
        var sum = 0
        for (index, count) in counts.enumerated() {
            sum += count
            if sum >= needed { return index + 1 }
        }
        return counts.count
    }

    /// Summarizes the samples of one variable: those after the burn-in of each run are counted.
    /// Alignments that were sampled equally often stay in the order in which they were first sampled.
    init(of record: SampledAlignments, burninFraction: Double, level: Double) {
        name = record.name
        listedName = record.listedName
        let samples = record.samples()
        let (places, sizes) = HistorySet.places(ofRuns: samples.map { $0.run })
        struct Key: Hashable { var taxa: [String]; var columns: [[Int]] }
        var found: [Key: Int] = [:]
        var counted: [(count: Int, sample: SampledAlignments.Sample)] = []
        for (index, sample) in samples.enumerated() {
            if places[index] < HistorySet.burninCount(of: sizes[sample.run] ?? 0, fraction: burninFraction) {
                burnin += 1
                continue
            }
            used += 1
            let made = AlignmentSummary.standard(sample)
            let key = Key(taxa: sample.taxa, columns: made.columns)
            if let place = found[key] {
                counted[place].count += 1
            } else {
                found[key] = counted.count
                counted.append((1, SampledAlignments.Sample(run: sample.run, iteration: sample.iteration, taxa: sample.taxa, rows: made.rows)))
            }
        }
        // (a stable sort: the order of the first samples is kept among alignments sampled equally often)
        let sorted = counted.enumerated().sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }.map { $0.element }
        setSize = AlignmentSummary.setSize(counts: sorted.map { $0.count }, total: used, level: level)
        var sum = 0
        for (index, one) in sorted.enumerated() {
            sum += one.count
            entries.append(Entry(count: one.count, probability: Double(one.count) / Double(used), cumulative: Double(sum) / Double(used), inSet: index < setSize, sample: one.sample))
        }
    }

    init() {}

    /// A probability as it is shown.
    static func text(_ probability: Double) -> String {
        return String(format: "%.3f", probability)
    }

    /// A level as a percentage, without digits that say nothing ("95", "97.5").
    static func percent(_ level: Double) -> String {
        let text = String(format: "%.1f", level * 100)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}

@objcMembers
class AlignmentSetSummary: Connectable {

    /// The probability of the credible set: from 0.5 to 1.
    dynamic var level: Double = 0.95 {
        didSet { if level != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The Alignment Set Tool whose alignments are summarized.
    var source: AlignmentSet? {
        return analysis.arrows.first { $0.to === self && $0.from is AlignmentSet }?.from as? AlignmentSet
    }

    /// Whether there are alignments to summarize.
    var hasAlignments: Bool { return !(source?.alignments.isEmpty ?? true) }

    var burninDescription: String {
        guard let source = source else { return "No Alignment Set Tool is connected." }
        return String(format: "Burn-in: %.0f%% of each run, set in the Alignment Set Tool.", source.burninFraction * 100)
    }

    /// The summary of each alignment variable of the Alignment Set Tool, in its order.
    func summaries() -> [AlignmentSummary] {
        guard let source = source else { return [] }
        return source.alignments.map { AlignmentSummary(of: $0, burninFraction: source.burninFraction, level: level) }
    }

    /// A level that was typed as a percentage, kept within its bounds; nil if it is not a number.
    static func level(typed text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "%")))
        guard let percent = Double(trimmed), percent.isFinite else { return nil }
        return min(max(percent / 100.0, 0.5), 1.0)
    }

    /// Ask for the setting of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Alignment Summary Tool"
        alert.informativeText = "The tool summarizes the alignments of the Alignment Set Tool it is connected to. For each alignment variable it counts how often each alignment was sampled, and gives the credible set: the most probable alignments that together have the probability you set here. Alignments that differ only in the order in which their columns are written are counted as one. The summary is shown by the magnifying glass on the tool.\n\n" + burninDescription
        let label = NSTextField(labelWithString: "Probability of the credible set:")
        label.frame = NSRect(x: 0, y: 3, width: 200, height: 17)
        label.alignment = .right
        let field = NSTextField(string: AlignmentSummary.percent(level))
        field.alignment = .right
        field.frame = NSRect(x: 205, y: 0, width: 60, height: 22)
        let unit = NSTextField(labelWithString: "%")
        unit.frame = NSRect(x: 270, y: 3, width: 40, height: 17)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        for view in [label, field, unit] { accessory.addSubview(view) }
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            // (what is not a number leaves the setting as it was)
            if let typed = AlignmentSetSummary.level(typed: field.stringValue) { self?.level = typed }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.alignmentsetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .alignmentSummary)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: "level") { level = min(max(aDecoder.decodeDouble(forKey: "level"), 0.5), 1.0) }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(level, forKey: "level")
    }
}

// MARK: - The window

/// The window of an Alignment Summary Tool: a table of the alignment variables, a table of the
/// alignments that were sampled for the variable that is chosen, and the alignment that is chosen.
final class AlignmentSetSummaryWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    /// Whether a summary is made off the main thread (a test makes it at once).
    static var summarizesInBackground = true

    let tool: AlignmentSetSummary
    let variablesTable = NSTableView()
    let alignmentsTable = NSTableView()
    let levelField = NSTextField(string: "95")
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let alignmentLabel = NSTextField(labelWithString: "")
    let textView = NSTextView()
    let statusLabel = NSTextField(labelWithString: "")
    private let variablesScroll = NSScrollView()
    private let alignmentsScroll = NSScrollView()
    private let textScroll = NSScrollView()

    /// The summaries that are shown.
    private(set) var summaries: [AlignmentSummary] = []
    private let queue = DispatchQueue(label: "alignment summary", qos: .userInitiated)
    private var request = 0
    /// True while a summary is being made in the background: one is made at a time, and what
    /// is asked for meanwhile is made when it is done.
    private var isSummarizing = false
    private var observers: [NSObjectProtocol] = []
    /// The Rev name of the variable that is chosen.
    private var chosenName: String?
    private weak var shownSource: AlignmentSet?
    private var shownVersion = -1, shownBurnin = -1.0, shownLevel = -1.0

    private static let variableColumns: [(id: String, title: String, width: CGFloat)] = [
        ("name", "Alignment", 220), ("samples", "Samples", 80), ("different", "Different alignments", 150), ("inSet", "In the credible set", 140), ("best", "Most probable", 110)]
    private static let alignmentColumns: [(id: String, title: String, width: CGFloat)] = [
        ("rank", "Alignment", 90), ("samples", "Samples", 80), ("probability", "Probability", 100), ("cumulative", "Cumulative", 100), ("inSet", "In the credible set", 140)]

    init(tool: AlignmentSetSummary) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 480)
        super.init(window: window)
        buildContent()
        // (the alignments change as a chain runs, the burn-in and the level when they are set, the source when an arrow is drawn)
        for name in [Notification.Name.alignmentSetDidChange, .didUpdateDocument] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if Thread.isMainThread { self?.sourceMayHaveChanged() } else { DispatchQueue.main.async { self?.sourceMayHaveChanged() } }
            })
        }
        reload()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("AlignmentSetSummaryWindowController is created in code")
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Makes the summary again if the alignments, the burn-in, the level or the tool they come from changed.
    /// (A window that is not on screen is brought up to date when it is shown.)
    private func sourceMayHaveChanged() {
        guard window?.isVisible ?? false || !AlignmentSetSummaryWindowController.summarizesInBackground else { return }
        let source = tool.source
        if source !== shownSource || (source?.version ?? -1) != shownVersion || (source?.burninFraction ?? 0) != shownBurnin || tool.level != shownLevel {
            reload()
        }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        reload()
    }

    private func table(_ table: NSTableView, in scroll: NSScrollView, columns: [(id: String, title: String, width: CGFloat)]) {
        for (index, column) in columns.enumerated() {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.minWidth = 50
            if index > 0 { tableColumn.headerCell.alignment = .right }
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.rowHeight = 20
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
    }

    private func buildContent() {
        table(variablesTable, in: variablesScroll, columns: AlignmentSetSummaryWindowController.variableColumns)
        table(alignmentsTable, in: alignmentsScroll, columns: AlignmentSetSummaryWindowController.alignmentColumns)
        variablesTable.toolTip = "The alignment variables. Click one to see the alignments that were sampled for it."
        alignmentsTable.toolTip = "The alignments that were sampled for the variable, from the most probable. Click one to see it."

        levelField.alignment = .right
        levelField.target = self
        levelField.action = #selector(levelTyped(_:))
        levelField.toolTip = "The probability of the credible set, from 50 to 100 percent."
        levelField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let levelRow = NSStackView(views: [NSTextField(labelWithString: "Probability of the credible set:"), levelField, NSTextField(labelWithString: "%")])
        levelRow.orientation = .horizontal
        levelRow.spacing = 6

        noteLabel.textColor = .secondaryLabelColor
        alignmentLabel.lineBreakMode = .byTruncatingTail
        alignmentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textView.isEditable = false
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textScroll.documentView = textView
        textScroll.hasVerticalScroller = true
        textScroll.hasHorizontalScroller = true
        textScroll.borderType = .bezelBorder

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        guard let content = window?.contentView else { return }
        let margin: CGFloat = 14
        for view in [levelRow, noteLabel, variablesScroll, alignmentsScroll, alignmentLabel, textScroll, statusLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin).isActive = true
            if view !== levelRow { view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin).isActive = true }
        }
        NSLayoutConstraint.activate([
            levelRow.topAnchor.constraint(equalTo: content.topAnchor, constant: margin),
            noteLabel.topAnchor.constraint(equalTo: levelRow.bottomAnchor, constant: 8),
            variablesScroll.topAnchor.constraint(equalTo: noteLabel.bottomAnchor, constant: 8),
            alignmentsScroll.topAnchor.constraint(equalTo: variablesScroll.bottomAnchor, constant: 10),
            alignmentsScroll.heightAnchor.constraint(equalTo: variablesScroll.heightAnchor),
            alignmentLabel.topAnchor.constraint(equalTo: alignmentsScroll.bottomAnchor, constant: 10),
            textScroll.topAnchor.constraint(equalTo: alignmentLabel.bottomAnchor, constant: 6),
            textScroll.heightAnchor.constraint(equalTo: variablesScroll.heightAnchor),
            textScroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    @objc func levelTyped(_ sender: Any?) {
        set(level: levelField.stringValue)
    }

    /// Sets the probability of the credible set from what was typed (a percentage).
    func set(level typed: String) {
        if let level = AlignmentSetSummary.level(typed: typed) { tool.level = level }
        levelField.stringValue = AlignmentSummary.percent(tool.level)
        reload()
    }

    /// Summarizes what the Alignment Set Tool holds now and shows it. (Off the main thread, unless
    /// a test asks otherwise: the alignments of many variables take a while to take apart.)
    func reload() {
        let source = tool.source
        shownSource = source
        shownVersion = source?.version ?? -1
        shownBurnin = source?.burninFraction ?? 0
        shownLevel = tool.level
        levelField.stringValue = AlignmentSummary.percent(tool.level)
        let records = source?.alignments ?? [], burnin = shownBurnin, level = shownLevel
        request += 1
        let asked = request
        let make = { records.map { AlignmentSummary(of: $0, burninFraction: burnin, level: level) } }
        if AlignmentSetSummaryWindowController.summarizesInBackground {
            statusLabel.stringValue = records.isEmpty ? "" : "Summarizing…"
            guard !isSummarizing else { return }
            isSummarizing = true
            queue.async { [weak self] in
                let made = make()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isSummarizing = false
                    if self.request == asked { self.show(made) } else { self.reload() }
                }
            }
        } else {
            show(make())
        }
    }

    private func show(_ made: [AlignmentSummary]) {
        summaries = made
        let row = chosenName.flatMap { name in made.firstIndex { $0.name == name } } ?? 0
        variablesTable.reloadData()
        if !made.isEmpty { variablesTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        let level = AlignmentSummary.percent(tool.level)
        noteLabel.stringValue = "The credible set of an alignment variable has the most probable alignments that together have a probability of \(level)% or more. Alignments that differ only in the order in which their columns are written are counted as one."
        if tool.source == nil {
            statusLabel.stringValue = "No Alignment Set Tool is connected to the tool."
        } else if made.isEmpty {
            statusLabel.stringValue = "The Alignment Set Tool holds no alignments."
        } else {
            statusLabel.stringValue = tool.burninDescription
        }
        showVariable()
    }

    /// The variable that is chosen (nil if there is none).
    var chosen: AlignmentSummary? {
        let row = variablesTable.selectedRow
        return row >= 0 && row < summaries.count ? summaries[row] : nil
    }

    /// Chooses a variable by its place in the table (from 0).
    func choose(variable row: Int) {
        guard row >= 0, row < summaries.count else { return }
        variablesTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        showVariable()
    }

    /// Chooses an alignment of the variable that is chosen by its place in the table (from 0).
    func choose(alignment row: Int) {
        guard let entries = chosen?.entries, row >= 0, row < entries.count else { return }
        alignmentsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        showAlignment()
    }

    /// Lists the alignments of the variable that is chosen, and shows the most probable.
    private func showVariable() {
        chosenName = chosen?.name ?? chosenName
        alignmentsTable.reloadData()
        if !(chosen?.entries.isEmpty ?? true) { alignmentsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        alignmentsTable.scrollRowToVisible(0)
        showAlignment()
    }

    /// Shows the alignment that is chosen.
    private func showAlignment() {
        guard let variable = chosen, alignmentsTable.selectedRow >= 0, alignmentsTable.selectedRow < variable.entries.count else {
            alignmentLabel.stringValue = chosen.map { $0.used == 0 ? "\($0.listedName): no samples after the burn-in." : "" } ?? ""
            textView.string = ""
            return
        }
        let row = alignmentsTable.selectedRow
        let entry = variable.entries[row]
        alignmentLabel.stringValue = "\(variable.listedName), alignment \(row + 1) of \(variable.entries.count): \(entry.count) of \(variable.used) samples (probability \(AlignmentSummary.text(entry.probability)))"
            + (entry.inSet ? ", in the credible set" : ", not in the credible set")
        textView.string = entry.sample.text
        textView.scroll(.zero)
    }

    // MARK: The tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === variablesTable ? summaries.count : (chosen?.entries.count ?? 0)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if (notification.object as? NSTableView) === variablesTable { showVariable() } else { showAlignment() }
    }

    /// The text of a cell of one of the tables.
    func text(in tableView: NSTableView, column: String, row: Int) -> String {
        if tableView === variablesTable {
            guard row >= 0, row < summaries.count else { return "" }
            let summary = summaries[row]
            switch column {
            case "name": return summary.listedName
            case "samples": return String(summary.used)
            case "different": return String(summary.entries.count)
            case "inSet": return String(summary.setSize)
            case "best": return summary.entries.first.map { AlignmentSummary.text($0.probability) } ?? ""
            default: return ""
            }
        }
        guard let entries = chosen?.entries, row >= 0, row < entries.count else { return "" }
        let entry = entries[row]
        switch column {
        case "rank": return String(row + 1)
        case "samples": return String(entry.count)
        case "probability": return AlignmentSummary.text(entry.probability)
        case "cumulative": return AlignmentSummary.text(entry.cumulative)
        case "inSet": return entry.inSet ? "Yes" : "No"
        default: return ""
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell-" + column.identifier.rawValue)
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? {
            let field = NSTextField(labelWithString: "")
            field.identifier = id
            field.lineBreakMode = .byTruncatingTail
            return field
        }()
        // (words on the left, numbers on the right)
        let isFirst = tableView.tableColumns.first === column
        cell.alignment = isFirst ? .left : .right
        cell.font = isFirst ? NSFont.systemFont(ofSize: NSFont.systemFontSize) : NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        cell.stringValue = text(in: tableView, column: column.identifier.rawValue, row: row)
        return cell
    }
}
