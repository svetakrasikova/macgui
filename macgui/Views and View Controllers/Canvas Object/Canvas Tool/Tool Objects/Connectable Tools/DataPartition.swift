//
//  DataPartition.swift
//  macgui
//

import Cocoa

/// Cuts the alignments that arrive at its inlet into subsets of their sites, and passes each
/// subset on as an alignment of its own (the parts of a partitioned analysis: a Statistical
/// Model Tool takes every alignment it is given as a part). The subsets are made in the window
/// of the tool.
///
/// A tool that has not been set changes nothing: the alignments are passed on as they came.
/// What the tool passes on is worked out when it is connected and whenever its settings are
/// changed, as a Data Filter tool does.
class DataPartition: DataTool {

    /// A subset of the sites of an alignment.
    struct Subset: Equatable {
        /// The name of the subset, which is the name of the alignment that is passed on for it.
        var name: String
        /// The numbers of its sites, counted from 1, in order.
        var sites: [Int]
    }

    struct Settings: Equatable {
        /// The subsets of each alignment (by its name), in the order they are passed on.
        var subsets: [String: [Subset]] = [:]

        /// Whether there are no subsets at all.
        var changesNothing: Bool { return subsets.values.allSatisfy { $0.isEmpty } }
    }

    /// What was made of one of the alignments.
    struct Outcome {
        /// The alignment as it came.
        var source: DataMatrix
        var siteCount: Int
        /// The alignments that are passed on: `source` itself if it has no subset with sites.
        var matrices: [DataMatrix]
        /// The sites (counted from 1) that are in no subset.
        var unassigned: [Int]
        /// How many subsets have no sites (they are not passed on).
        var emptySubsets: Int
        /// Whether the tool cuts alignments of this kind of data.
        var isCut: Bool

        var isChanged: Bool { return !(matrices.count == 1 && matrices[0] === source) }
    }

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }

    var settings = Settings() {
        didSet {
            guard settings != oldValue else { return }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            partition()
        }
    }

    /// The alignments that arrive at the inlet.
    private(set) var sourceMatrices: [DataMatrix] = []

    /// What was made of each alignment, in the order they came.
    private(set) var outcomes: [Outcome] = []

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.partition.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: ConnectorType.alignedData)]
        self.outlets = [Connector(type: ConnectorType.alignedData)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        sourceMatrices = aDecoder.decodeObject(forKey: "sourceMatrices") as? [DataMatrix] ?? []
        var read = Settings()
        let names = aDecoder.decodeObject(forKey: "subsetNames") as? [String: [String]] ?? [:]
        let sites = aDecoder.decodeObject(forKey: "subsetSites") as? [String: [[Int]]] ?? [:]
        for (matrix, list) in names {
            let ofMatrix = sites[matrix] ?? []
            read.subsets[matrix] = list.enumerated().map { index, name in
                Subset(name: name, sites: ofMatrix.indices.contains(index) ? Array(Set(ofMatrix[index].filter { $0 >= 1 })).sorted() : [])
            }
        }
        settings = read
        outcomes = sourceMatrices.map { DataPartition.parts(of: $0, settings: settings) }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(sourceMatrices, forKey: "sourceMatrices")
        coder.encode(settings.subsets.mapValues { $0.map { $0.name } }, forKey: "subsetNames")
        coder.encode(settings.subsets.mapValues { $0.map { $0.sites } }, forKey: "subsetSites")
    }

    /// Data arriving from the tool before this one.
    override func propagateAlignedData(data: [DataMatrix] = []) {
        sourceMatrices = data
        partition()
    }

    /// Cut the alignments the tool holds into their subsets, and pass them on.
    func partition() {
        outcomes = sourceMatrices.map { DataPartition.parts(of: $0, settings: settings) }
        super.propagateAlignedData(data: outcomes.flatMap { $0.matrices })
    }

    // MARK: - Cutting

    /// The name of the alignment that holds the sites of an alignment that are in no subset.
    static func unassignedName(of matrixName: String) -> String {
        return matrixName + "_unassigned"
    }

    /// The subsets of an alignment as they are used: only sites the alignment has, and a site
    /// that is in two subsets only in the first.
    static func subsets(of matrixName: String, siteCount: Int, in settings: Settings) -> [Subset] {
        var taken = Set<Int>()
        return (settings.subsets[matrixName] ?? []).map { subset in
            let sites = Array(Set(subset.sites)).sorted().filter { $0 >= 1 && $0 <= siteCount && !taken.contains($0) }
            taken.formUnion(sites)
            return Subset(name: subset.name, sites: sites)
        }
    }

    /// The alignments an alignment is cut into: one for each subset that has sites, in order, and
    /// one more for the sites that are in no subset.
    static func parts(of matrix: DataMatrix, settings: Settings) -> Outcome {
        let (taxa, rows, length) = DataFilter.rows(of: matrix)
        let subsets = DataPartition.subsets(of: matrix.matrixName, siteCount: length, in: settings)
        let assigned = Set(subsets.flatMap { $0.sites })
        var outcome = Outcome(source: matrix, siteCount: length, matrices: [matrix],
                              unassigned: (1...max(length, 1)).filter { $0 <= length && !assigned.contains($0) },
                              emptySubsets: subsets.filter { $0.sites.isEmpty }.count,
                              isCut: DataFilter.kinds.contains(matrix.dataType))
        guard outcome.isCut, !assigned.isEmpty else { return outcome }
        var pieces = subsets.filter { !$0.sites.isEmpty }
        if !outcome.unassigned.isEmpty { pieces.append(Subset(name: unassignedName(of: matrix.matrixName), sites: outcome.unassigned)) }
        var made: [DataMatrix] = []
        for piece in pieces {
            guard let part = DataFilter.cut(matrix, named: piece.name, taxa: taxa, rows: rows, keptTaxa: Array(taxa.indices), keptSites: piece.sites.map { $0 - 1 }) else {
                // (a sequence that could not be written again: the alignment is passed on as it came)
                return outcome
            }
            made.append(part)
        }
        outcome.matrices = made
        return outcome
    }

    // MARK: - For PAUP*

    /// The name of the character partition PAUP* is given when it reads an alignment that this
    /// tool has cut: the name to type as the model partition, or for the site-specific rates.
    static let paupPartitionName = "subsets"

    /// A name as it is written in a NEXUS file: between quotes if it has punctuation in it.
    static func nexusName(_ name: String) -> String {
        if name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) { return name }
        return "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// The pieces an alignment is cut into, with their sites (counted from 1): the subsets that
    /// have sites, and the sites that are in no subset. Empty if the alignment is passed on as it came.
    static func pieces(of matrix: DataMatrix, settings: Settings) -> [Subset] {
        let outcome = parts(of: matrix, settings: settings)
        guard outcome.isChanged else { return [] }
        var pieces = subsets(of: matrix.matrixName, siteCount: outcome.siteCount, in: settings).filter { !$0.sites.isEmpty }
        if !outcome.unassigned.isEmpty { pieces.append(Subset(name: unassignedName(of: matrix.matrixName), sites: outcome.unassigned)) }
        return pieces
    }

    /// The block of a NEXUS file that tells PAUP* of the subsets of an alignment: a character set
    /// for each, and a character partition (named `paupPartitionName`) of all of them. Every
    /// site is in one of them: PAUP* does not take a partition that leaves a site out.
    static func setsBlock(for pieces: [Subset]) -> String {
        var text = "begin sets;\n"
        for piece in pieces { text += "   charset \(nexusName(piece.name)) = \(DataFilter.text(ofSites: piece.sites));\n" }
        text += "   charpartition \(paupPartitionName) = " + pieces.map { "\(nexusName($0.name)):\(nexusName($0.name))" }.joined(separator: ", ") + ";\n"
        return text + "end;\n"
    }

    /// The alignments PAUP* reads in place of those the tool passes on: an alignment that was
    /// cut is read whole, with its subsets as a character partition, so that one analysis is of
    /// all of its sites. (A model of RevBayes takes each subset as an alignment; PAUP* takes one
    /// alignment and a partition of it.)
    /// - Parameter data: the alignments a PAUP* tool has, some of them the subsets this tool passes on.
    /// - Returns: the alignments to read, and for each that was cut (by its name) its block of sets
    ///   and the names of its subsets as they are written there.
    func wholeAlignments(inPlaceOf data: [DataMatrix]) -> (data: [DataMatrix], sets: [String: String], subsets: [String: [String]]) {
        var data = data
        var sets: [String: String] = [:]
        var subsets: [String: [String]] = [:]
        for outcome in outcomes where outcome.isChanged {
            let names = outcome.matrices.map { $0.matrixName }
            let places = data.indices.filter { names.contains(data[$0].matrixName) }
            // (only if the tool has every subset of the alignment, and no other alignment of the same name)
            guard places.count == names.count, let first = places.first, !data.contains(where: { $0.matrixName == outcome.source.matrixName }) else { continue }
            let pieces = DataPartition.pieces(of: outcome.source, settings: settings)
            guard !pieces.isEmpty else { continue }
            data[first] = outcome.source
            for place in places.dropFirst().reversed() { data.remove(at: place) }
            sets[outcome.source.matrixName] = DataPartition.setsBlock(for: pieces)
            subsets[outcome.source.matrixName] = pieces.map { DataPartition.nexusName($0.name) }
        }
        return (data, sets, subsets)
    }

    /// The sites of one codon position (1, 2 or 3) among a list of sites: the first site of the
    /// list is at position 1, the second at 2, the third at 3, the fourth at 1 again, and so on.
    static func sites(atCodonPosition position: Int, among sites: [Int]) -> [Int] {
        return sites.enumerated().filter { $0.offset % 3 == position - 1 }.map { $0.element }
    }

    /// Why a name cannot be given to a subset of an alignment; nil if it can.
    /// - Parameter place: the place of the subset among those of its alignment, which may keep its own name.
    static func problem(withName name: String, forSubset place: Int?, of matrixName: String, in settings: Settings, sources: [String]) -> String? {
        if name.isEmpty { return "A subset has to have a name." }
        if name.contains(where: { $0 == " " || $0 == "\t" }) { return "The name of a subset cannot have a space in it. Use _ in its place." }
        for (matrix, subsets) in settings.subsets {
            for (index, subset) in subsets.enumerated() where subset.name == name && !(matrix == matrixName && index == place) {
                return "There is a subset named \(name) already."
            }
        }
        if sources.contains(where: { unassignedName(of: $0) == name }) { return "The name \(name) is used for the sites that are in no subset." }
        return nil
    }

    /// A name for a new subset of an alignment that no subset has yet: gene_1, gene_2, ...
    static func newName(for matrixName: String, in settings: Settings, sources: [String]) -> String {
        var number = (settings.subsets[matrixName] ?? []).count + 1
        while problem(withName: "\(matrixName)_\(number)", forSubset: nil, of: matrixName, in: settings, sources: sources) != nil { number += 1 }
        return "\(matrixName)_\(number)"
    }

    // MARK: - What the tool has done, in words

    private static func count(_ number: Int, _ one: String, _ many: String) -> String {
        return number == 1 ? "1 \(one)" : "\(number) \(many)"
    }

    /// What an alignment is cut into, in a line.
    static func line(of outcome: Outcome) -> String {
        let name = outcome.source.matrixName
        if !outcome.isCut { return "\(name): passed on as it came (the tool cuts DNA, RNA and protein alignments only)." }
        if !outcome.isChanged { return "\(name): \(count(outcome.siteCount, "site", "sites")) in no subset, passed on as it came." }
        let own = outcome.matrices.count - (outcome.unassigned.isEmpty ? 0 : 1)
        var line = "\(name): \(count(own, "subset", "subsets")) of \(count(outcome.siteCount, "site", "sites"))"
        if outcome.unassigned.isEmpty {
            line += "; every site is in a subset."
        } else {
            line += "; \(count(outcome.unassigned.count, "site is", "sites are")) in no subset, and passed on as \(unassignedName(of: name))."
        }
        if outcome.emptySubsets == 1 { line += " 1 subset has no sites, and is not passed on." }
        if outcome.emptySubsets > 1 { line += " \(outcome.emptySubsets) subsets have no sites, and are not passed on." }
        return line
    }

    /// What the tool made of the alignments it was given.
    var summary: String {
        guard !sourceMatrices.isEmpty else { return "No alignments have arrived at the tool yet." }
        return outcomes.map { DataPartition.line(of: $0) }.joined(separator: "\n")
    }

    // MARK: - Settings

    private var sheet: DataPartitionSheet?

    /// Make the subsets.
    func editSettings(in window: NSWindow?) {
        let sheet = DataPartitionSheet(tool: self)
        self.sheet = sheet
        sheet.run(in: window) { [weak self] chosen in
            if let chosen = chosen { self?.settings = chosen }
            self?.sheet = nil
        }
    }
}

/// The window of a Partition tool. It is taller than it is wide. The sites of an alignment are
/// in a list on the left, each with the subset it is in. The subsets are in a list on the
/// right. An arrow between the lists puts the sites that are selected into the subset that is
/// selected. Under the lists, sites can be picked out by their numbers and by codon position.
/// Nothing is changed in the tool until OK.
final class DataPartitionSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    private(set) var settings: DataPartition.Settings
    let sources: [DataMatrix]
    private var siteCounts: [Int] = []

    /// The alignment whose sites and subsets are shown.
    private(set) var shown = 0

    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 530, height: 660), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    let matrixPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let sitesTable = NSTableView()
    let subsetsTable = NSTableView()
    let sitesHeading = NSTextField(labelWithString: "")
    let subsetsHeading = NSTextField(labelWithString: "")
    let assignButton = NSButton(title: "", target: nil, action: nil)
    let unassignButton = NSButton(title: "", target: nil, action: nil)
    let addButton = NSButton(title: "+", target: nil, action: nil)
    let removeButton = NSButton(title: "−", target: nil, action: nil)
    /// The ways of picking sites out, under the lists.
    let selectors = NSTabView()
    let rangeField = NSTextField(string: "")
    let rangeButton = NSButton(title: "Select", target: nil, action: nil)
    let codonPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let codonField = NSTextField(string: "")
    let codonButton = NSButton(title: "Select", target: nil, action: nil)
    let note = NSTextField(labelWithString: "")
    let summaryLabel = NSTextField(wrappingLabelWithString: "")
    let okButton = NSButton(title: "OK", target: nil, action: nil)
    let resetButton = NSButton(title: "Remove All Subsets", target: nil, action: nil)

    private var finished: ((DataPartition.Settings?) -> Void)?
    private weak var parent: NSWindow?
    private static let rowKind = NSPasteboard.PasteboardType("edu.revbayes.macgui.subset-row")

    convenience init(tool: DataPartition) {
        self.init(sources: tool.sourceMatrices, settings: tool.settings)
        _ = HelpButton.install(in: panel, anchor: HelpTopics.anchor(of: tool) ?? "partition")
    }

    init(sources: [DataMatrix], settings: DataPartition.Settings) {
        self.sources = sources
        self.settings = settings
        super.init()
        siteCounts = sources.map { DataFilter.rows(of: $0).siteCount }
        // (the subsets as they are used: no site the alignment does not have, and none in two subsets)
        for (index, source) in sources.enumerated() where settings.subsets[source.matrixName] != nil {
            self.settings.subsets[source.matrixName] = DataPartition.subsets(of: source.matrixName, siteCount: siteCounts[index], in: settings)
        }
        build()
        show()
    }

    // MARK: Building

    private func build() {
        panel.title = "Partition"
        // (wide enough for the row of the Codon Position tab, so that the window is one width on both tabs)
        panel.minSize = NSSize(width: 530, height: 540)

        matrixPopUp.addItems(withTitles: sources.map { $0.matrixName })
        matrixPopUp.target = self
        matrixPopUp.action = #selector(matrixChosen(_:))
        let matrixRow = NSStackView(views: [NSTextField(labelWithString: "Alignment:"), matrixPopUp])
        matrixRow.isHidden = sources.count < 2

        func list(_ table: NSTableView, columns: [(String, String, Double)]) -> NSScrollView {
            for (identifier, title, width) in columns {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
                column.title = title
                column.width = CGFloat(width)
                column.minWidth = 36
                table.addTableColumn(column)
            }
            table.dataSource = self
            table.delegate = self
            table.usesAlternatingRowBackgroundColors = true
            table.rowHeight = 18
            table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            let scroll = NSScrollView()
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
            return scroll
        }
        let left = list(sitesTable, columns: [("site", "Site", 52), ("subset", "Subset", 110)])
        sitesTable.allowsMultipleSelection = true
        let right = list(subsetsTable, columns: [("name", "Name", 110), ("count", "Sites", 46)])
        subsetsTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        subsetsTable.allowsMultipleSelection = false
        subsetsTable.allowsEmptySelection = true
        subsetsTable.registerForDraggedTypes([DataPartitionSheet.rowKind])
        subsetsTable.toolTip = "The subsets, in the order they are passed on. Double-click a name to change it. Drag a row to change the order."

        func arrow(_ button: NSButton, symbol: String, fallback: String, action: Selector, tip: String) {
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) {
                button.image = image
                button.imagePosition = .imageOnly
            } else {
                button.title = fallback
            }
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
            button.toolTip = tip
        }
        arrow(assignButton, symbol: "arrow.right", fallback: "→", action: #selector(assignSelected(_:)),
              tip: "Put the sites that are selected into the subset that is selected. A site that is in another subset is taken out of it.")
        arrow(unassignButton, symbol: "arrow.left", fallback: "←", action: #selector(unassignSelected(_:)),
              tip: "Take the sites that are selected out of their subsets.")
        let arrows = NSStackView(views: [assignButton, unassignButton])
        arrows.orientation = .vertical
        arrows.spacing = 10

        for (button, action, tip) in [(addButton, #selector(addSubset(_:)), "Add a subset."),
                                      (removeButton, #selector(removeSubset(_:)), "Remove the subset that is selected. Its sites are then in no subset.")] {
            button.bezelStyle = .smallSquare
            button.target = self
            button.action = action
            button.toolTip = tip
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        }
        let plusMinus = NSStackView(views: [addButton, removeButton])
        plusMinus.spacing = 0

        for heading in [sitesHeading, subsetsHeading] { heading.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize) }
        let leftColumn = NSStackView(views: [sitesHeading, left])
        let rightColumn = NSStackView(views: [subsetsHeading, right, plusMinus])
        for column in [leftColumn, rightColumn] {
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 5
        }
        left.widthAnchor.constraint(equalTo: leftColumn.widthAnchor).isActive = true
        right.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true
        let lists = NSStackView(views: [leftColumn, arrows, rightColumn])
        lists.orientation = .horizontal
        lists.alignment = .centerY
        lists.spacing = 8
        lists.distribution = .fill
        leftColumn.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true
        leftColumn.leadingAnchor.constraint(equalTo: lists.leadingAnchor).isActive = true
        rightColumn.trailingAnchor.constraint(equalTo: lists.trailingAnchor).isActive = true
        // (the two lists take the width; the arrows keep theirs)
        for wide in [left, right, leftColumn, rightColumn] as [NSView] { wide.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal) }
        arrows.setHuggingPriority(.required, for: .horizontal)
        for button in [assignButton, unassignButton] { button.setContentHuggingPriority(.required, for: .horizontal) }
        leftColumn.heightAnchor.constraint(equalTo: lists.heightAnchor).isActive = true
        rightColumn.heightAnchor.constraint(equalTo: lists.heightAnchor).isActive = true

        // picking sites out by their numbers
        rangeField.placeholderString = "for example: 1-500 720-900"
        rangeField.delegate = self
        rangeField.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        rangeField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        rangeButton.bezelStyle = .rounded
        rangeButton.target = self
        rangeButton.action = #selector(selectByRange(_:))
        let rangeTip = "Select the sites with these numbers: numbers and ranges of numbers. The first site is 1. Then select a subset and click the arrow."
        for control in [rangeField, rangeButton] as [NSControl] { control.toolTip = rangeTip }
        let rangeRow = NSStackView(views: [NSTextField(labelWithString: "Select sites:"), rangeField, rangeButton])
        let rangeItem = NSTabViewItem(identifier: "range")
        rangeItem.label = "Range"
        rangeItem.view = DataPartitionSheet.padded(rangeRow, filling: true)
        selectors.addTabViewItem(rangeItem)
        // and by codon position
        codonPopUp.addItems(withTitles: ["1st", "2nd", "3rd", "1st and 2nd"])
        codonField.placeholderString = "all"
        codonPopUp.setContentHuggingPriority(.required, for: .horizontal)
        codonField.translatesAutoresizingMaskIntoConstraints = false
        codonField.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        codonField.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        codonField.delegate = self
        codonButton.bezelStyle = .rounded
        codonButton.target = self
        codonButton.action = #selector(selectByCodonPosition(_:))
        let codonTip = "Select the sites at a codon position. The positions are counted along the sites you type (all of the sites, if you type none): the first of them is a first position, the next a second position, the next a third position, and so on."
        for control in [codonPopUp, codonField, codonButton] as [NSControl] { control.toolTip = codonTip }
        let codonRow = NSStackView(views: [NSTextField(labelWithString: "Select"), codonPopUp, NSTextField(labelWithString: "positions of sites"), codonField, codonButton])
        let codonItem = NSTabViewItem(identifier: "codon")
        codonItem.label = "Codon Position"
        codonItem.view = DataPartitionSheet.padded(codonRow, filling: true)
        selectors.addTabViewItem(codonItem)
        selectors.translatesAutoresizingMaskIntoConstraints = false
        selectors.heightAnchor.constraint(equalToConstant: 84).isActive = true
        note.textColor = .secondaryLabelColor
        note.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        note.lineBreakMode = .byTruncatingTail

        okButton.target = self
        okButton.action = #selector(ok(_:))
        okButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        resetButton.target = self
        resetButton.action = #selector(reset(_:))
        resetButton.toolTip = "Remove the subsets of every alignment: the tool then passes the data on as it came."
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [resetButton, spacer, cancel, okButton])

        let stack = NSStackView(views: [matrixRow, lists, selectors, note, summaryLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        panel.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            note.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -32),
        ])
        for wide in [lists, selectors, buttons, summaryLabel] as [NSView] {
            wide.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        lists.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
    }

    private static func padded(_ row: NSStackView, filling: Bool = false) -> NSView {
        let holder = NSView()
        if filling { row.distribution = .fill }
        row.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 10),
            // (a row that fills is as wide as the tab: the text field in it takes the room that is left)
            filling ? row.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -10)
                    : row.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        ])
        return holder
    }

    // MARK: What is shown

    private var source: DataMatrix? { return sources.indices.contains(shown) ? sources[shown] : nil }
    private var isUsable: Bool { return source.map { DataFilter.kinds.contains($0.dataType) } ?? false }

    /// How many sites the alignment that is shown has.
    var siteCount: Int { return siteCounts.indices.contains(shown) ? siteCounts[shown] : 0 }

    /// The subsets of the alignment that is shown.
    var subsets: [DataPartition.Subset] {
        get { return source.flatMap { settings.subsets[$0.matrixName] } ?? [] }
        set { if let source = source { settings.subsets[source.matrixName] = newValue.isEmpty ? nil : newValue } }
    }

    /// The name of the subset each site is in (by the number of the site, less 1); nil if it is in none.
    private var subsetOfSite: [String?] = []

    /// The subset a site (counted from 1) is in.
    func subset(ofSite site: Int) -> String? {
        return subsetOfSite.indices.contains(site - 1) ? subsetOfSite[site - 1] : nil
    }

    /// Fill the lists from the settings, for the alignment that is shown.
    func show() {
        if sources.indices.contains(shown) { matrixPopUp.selectItem(at: shown) }
        note.stringValue = ""
        reload()
    }

    private func reload() {
        var names = [String?](repeating: nil, count: siteCount)
        for subset in subsets {
            for site in subset.sites where names.indices.contains(site - 1) { names[site - 1] = subset.name }
        }
        subsetOfSite = names
        let chosenSites = sitesTable.selectedRowIndexes
        let chosenSubset = subsetsTable.selectedRow
        sitesTable.reloadData()
        subsetsTable.reloadData()
        sitesTable.selectRowIndexes(chosenSites.filteredIndexSet { $0 < siteCount }, byExtendingSelection: false)
        if chosenSubset >= 0, chosenSubset < subsets.count { subsetsTable.selectRowIndexes(IndexSet(integer: chosenSubset), byExtendingSelection: false) }
        let free = names.filter { $0 == nil }.count
        sitesHeading.stringValue = "Sites (\(siteCount))"
        subsetsHeading.stringValue = "Subsets (\(subsets.count))"
        if let source = source {
            summaryLabel.stringValue = DataPartition.line(of: DataPartition.parts(of: source, settings: settings))
            if isUsable, !subsets.isEmpty, subsets.allSatisfy({ $0.sites.isEmpty }) {
                summaryLabel.stringValue = "\(source.matrixName): no subset has sites yet (\(free) of \(siteCount) sites are in no subset), so it is passed on as it came."
            }
        } else {
            summaryLabel.stringValue = "No alignment has arrived at the tool yet. Connect a tool that has aligned data to its inlet."
        }
        for control in [sitesTable, subsetsTable, addButton, rangeField, rangeButton, codonPopUp, codonField, codonButton] as [NSControl] { control.isEnabled = isUsable }
        resetButton.isEnabled = !settings.changesNothing
        showWhatCanBeDone()
    }

    private func showWhatCanBeDone() {
        let sites = selectedSites
        assignButton.isEnabled = isUsable && !sites.isEmpty && subsetsTable.selectedRow >= 0
        unassignButton.isEnabled = isUsable && sites.contains { subset(ofSite: $0) != nil }
        removeButton.isEnabled = isUsable && subsetsTable.selectedRow >= 0
    }

    /// The sites that are selected in the left list, counted from 1.
    var selectedSites: [Int] { return sitesTable.selectedRowIndexes.map { $0 + 1 } }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === sitesTable ? siteCount : subsets.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn else { return nil }
        let label: NSTextField
        switch column.identifier.rawValue {
        case "site":
            label = NSTextField(labelWithString: String(row + 1))
        case "subset":
            label = NSTextField(labelWithString: subset(ofSite: row + 1) ?? "")
            label.textColor = .secondaryLabelColor
        case "name":
            guard subsets.indices.contains(row) else { return nil }
            label = NSTextField(string: subsets[row].name)
            label.isBordered = false
            label.drawsBackground = false
            label.isEditable = true
            label.delegate = self
            label.identifier = NSUserInterfaceItemIdentifier("subsetName")
            label.tag = row
        default:
            guard subsets.indices.contains(row) else { return nil }
            label = NSTextField(labelWithString: String(subsets[row].sites.count))
            label.alignment = .right
            label.textColor = .secondaryLabelColor
        }
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showWhatCanBeDone()
    }

    // MARK: Subsets

    @objc func addSubset(_ sender: Any?) {
        guard let source = source, isUsable else { return }
        var list = subsets
        list.append(DataPartition.Subset(name: DataPartition.newName(for: source.matrixName, in: settings, sources: sources.map { $0.matrixName }), sites: []))
        subsets = list
        note.stringValue = ""
        reload()
        subsetsTable.selectRowIndexes(IndexSet(integer: list.count - 1), byExtendingSelection: false)
        subsetsTable.scrollRowToVisible(list.count - 1)
        showWhatCanBeDone()
    }

    @objc func removeSubset(_ sender: Any?) {
        let row = subsetsTable.selectedRow
        var list = subsets
        guard list.indices.contains(row) else { return }
        list.remove(at: row)
        subsets = list
        note.stringValue = ""
        subsetsTable.deselectAll(nil)
        reload()
    }

    /// Give a subset another name. The name is refused if it cannot be used.
    @discardableResult
    func rename(subset row: Int, to typed: String) -> Bool {
        guard let source = source, subsets.indices.contains(row) else { return false }
        let name = typed.trimmingCharacters(in: .whitespaces)
        if name == subsets[row].name { return true }
        if let problem = DataPartition.problem(withName: name, forSubset: row, of: source.matrixName, in: settings, sources: sources.map { $0.matrixName }) {
            refuse(problem)
            reload()
            return false
        }
        var list = subsets
        list[row].name = name
        subsets = list
        note.stringValue = ""
        reload()
        return true
    }

    /// Put a subset at another place in the order.
    func moveSubset(from: Int, to: Int) {
        var list = subsets
        guard list.indices.contains(from), to >= 0, to <= list.count else { return }
        let moved = list.remove(at: from)
        let place = to > from ? to - 1 : to
        list.insert(moved, at: place)
        subsets = list
        reload()
        subsetsTable.selectRowIndexes(IndexSet(integer: place), byExtendingSelection: false)
        showWhatCanBeDone()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field.identifier?.rawValue == "subsetName" else { return }
        let row = subsetsTable.row(for: field)
        rename(subset: row >= 0 ? row : field.tag, to: field.stringValue)
    }

    // (dragging a subset to another place in the list)
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard tableView === subsetsTable, isUsable else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(row), forType: DataPartitionSheet.rowKind)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard tableView === subsetsTable, dropOperation == .above, info.draggingSource as? NSTableView === subsetsTable else { return [] }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard tableView === subsetsTable, let text = info.draggingPasteboard.pasteboardItems?.first?.string(forType: DataPartitionSheet.rowKind), let from = Int(text) else { return false }
        moveSubset(from: from, to: row)
        return true
    }

    // MARK: Putting sites into subsets

    /// Put sites (counted from 1) into a subset. They are taken out of the subsets they were in.
    func assign(sites: [Int], toSubset row: Int) {
        var list = subsets
        let moved = Set(sites.filter { $0 >= 1 && $0 <= siteCount })
        guard isUsable, list.indices.contains(row), !moved.isEmpty else { return }
        for index in list.indices { list[index].sites.removeAll { moved.contains($0) } }
        list[row].sites = Array(Set(list[row].sites).union(moved)).sorted()
        subsets = list
        note.textColor = .secondaryLabelColor
        note.stringValue = moved.count == 1 ? "1 site put into \(list[row].name)." : "\(moved.count) sites put into \(list[row].name)."
        reload()
    }

    /// Take sites out of the subsets they are in.
    func unassign(sites: [Int]) {
        var list = subsets
        let moved = Set(sites)
        guard isUsable, !moved.isEmpty else { return }
        for index in list.indices { list[index].sites.removeAll { moved.contains($0) } }
        subsets = list
        note.stringValue = ""
        reload()
    }

    @objc func assignSelected(_ sender: Any?) { assign(sites: selectedSites, toSubset: subsetsTable.selectedRow) }
    @objc func unassignSelected(_ sender: Any?) { unassign(sites: selectedSites) }

    // MARK: Picking sites out

    private func select(sites: [Int], none: String) {
        let rows = IndexSet(sites.filter { $0 >= 1 && $0 <= siteCount }.map { $0 - 1 })
        sitesTable.selectRowIndexes(rows, byExtendingSelection: false)
        if let first = rows.first { sitesTable.scrollRowToVisible(first) }
        note.textColor = .secondaryLabelColor
        note.stringValue = rows.isEmpty ? none : (rows.count == 1 ? "1 site selected." : "\(rows.count) sites selected.") + " Select a subset and click the arrow."
        showWhatCanBeDone()
    }

    private func refuse(_ message: String) {
        note.textColor = .systemRed
        note.stringValue = message
    }

    /// Select the sites whose numbers are typed.
    @objc func selectByRange(_ sender: Any?) {
        guard let sites = DataFilter.sites(in: rangeField.stringValue, of: siteCount) else {
            refuse("Type numbers and ranges from 1 to \(siteCount), such as 1-30 45.")
            return
        }
        select(sites: sites, none: "Type the numbers of the sites to select.")
    }

    /// Select the sites at a codon position, counted along the sites that are typed (all of them, if none are).
    @objc func selectByCodonPosition(_ sender: Any?) {
        let typed = codonField.stringValue.trimmingCharacters(in: .whitespaces)
        guard let among = typed.isEmpty ? Array(1...max(siteCount, 1)).filter({ $0 <= siteCount }) : DataFilter.sites(in: typed, of: siteCount) else {
            refuse("Type numbers and ranges from 1 to \(siteCount), such as 1-900, or nothing for all of the sites.")
            return
        }
        let choice = codonPopUp.indexOfSelectedItem
        let positions = choice == 3 ? [1, 2] : [max(choice, 0) + 1]
        let sites = positions.flatMap { DataPartition.sites(atCodonPosition: $0, among: among) }.sorted()
        select(sites: sites, none: "There are no sites at that position.")
    }

    /// (Return in a field does what its button does.)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if control === rangeField { selectByRange(nil); return true }
        if control === codonField { selectByCodonPosition(nil); return true }
        return false
    }

    @objc func matrixChosen(_ sender: NSPopUpButton) {
        shown = max(sender.indexOfSelectedItem, 0)
        sitesTable.deselectAll(nil)
        subsetsTable.deselectAll(nil)
        show()
    }

    @objc func reset(_ sender: Any?) {
        settings = DataPartition.Settings()
        subsetsTable.deselectAll(nil)
        show()
    }

    // MARK: Opening and closing

    func run(in window: NSWindow?, finished: @escaping (DataPartition.Settings?) -> Void) {
        self.finished = finished
        parent = window
        if let window = window {
            window.beginSheet(panel, completionHandler: nil)
        } else {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func close(with chosen: DataPartition.Settings?) {
        if let parent = parent, panel.sheetParent === parent { parent.endSheet(panel) }
        panel.orderOut(nil)
        let done = finished
        finished = nil
        done?(chosen)
    }

    @objc func ok(_ sender: Any?) {
        // (a name that is being typed is taken first)
        panel.makeFirstResponder(nil)
        close(with: settings)
    }

    @objc func cancel(_ sender: Any?) {
        close(with: nil)
    }
}
