//
//  DataFilter.swift
//  macgui
//

import Cocoa

/// Takes taxa (rows) and sites (columns) out of the alignments that arrive at its inlet, and
/// passes on what is left. The taxa and sites to delete are chosen in the window of the tool
/// (where those with much missing data can be picked out together).
///
/// A tool that has not been set changes nothing: the alignments are passed on as they came.
/// What the tool passes on is worked out when it is connected and whenever its settings are
/// changed, as a Concatenate tool does, so that the tools after it have their data at once.
class DataFilter: DataTool {

    /// What is deleted.
    struct Settings: Equatable {
        /// The taxa that were chosen to be deleted, by name: from every alignment that has them.
        var deletedTaxa: Set<String> = []
        /// The sites that were chosen to be deleted, for each alignment (by its name): their
        /// numbers, counted from 1, in order.
        var deletedSites: [String: [Int]] = [:]
        /// The alignments that were chosen to be left out, by name: they are not passed on.
        var deletedMatrices: Set<String> = []

        /// Whether nothing is deleted.
        var changesNothing: Bool {
            return deletedTaxa.isEmpty && deletedMatrices.isEmpty && deletedSites.values.allSatisfy { $0.isEmpty }
        }
    }

    /// What was made of one of the alignments.
    struct Outcome {
        /// The alignment as it came.
        var source: DataMatrix
        /// The alignment that is passed on: `source` itself if nothing was deleted from it, and
        /// nil if no taxon or no site is left.
        var matrix: DataMatrix?
        var taxa: [String]
        var siteCount: Int
        /// The taxa that are left, and the sites that are left (counted from 0), in order.
        var keptTaxa: [String]
        var keptSites: [Int]
        /// Whether the tool deletes from alignments of this kind of data.
        var isFiltered: Bool
        /// Whether the whole alignment was chosen to be left out (`matrix` is then nil).
        var isExcluded = false

        var isChanged: Bool { return matrix !== source }
    }

    /// The kinds of data the tool deletes taxa and sites from.
    static let kinds: [DataType] = [.DNA, .RNA, .Protein]

    /// Whether the tool deletes taxa from an alignment that is not of those kinds: a table of
    /// counts (the words of a TKF91 analysis, for one). Sites are not deleted from such a table,
    /// but a column in which no taxon that is left has a count is taken out with the taxa.
    /// An alignment of any other kind is passed on as it came.
    static func deletesTaxaOnly(from matrix: DataMatrix) -> Bool {
        guard !kinds.contains(matrix.dataType) else { return false }
        let names = matrix.getActiveTaxaNames()
        return !names.isEmpty && names.allSatisfy { matrix.getTaxonData(name: $0) is TaxonDataContinuous }
    }

    /// The counts of a table, by taxon, each row as long as the longest (a row that is short has
    /// gaps to its end).
    static func counts(of matrix: DataMatrix) -> (taxa: [String], rows: [[Double]], siteCount: Int) {
        let taxa = matrix.getActiveTaxaNames()
        var rows = taxa.map { (matrix.getTaxonData(name: $0) as? TaxonDataContinuous)?.variables ?? [] }
        let length = rows.map { $0.count }.max() ?? 0
        for index in rows.indices where rows[index].count < length {
            rows[index] += Array(repeating: TaxonDataContinuous.gap, count: length - rows[index].count)
        }
        return (taxa, rows, length)
    }

    /// What is left of a table of counts when the taxa that were chosen are deleted.
    private static func filterCounts(_ matrix: DataMatrix, settings: Settings) -> Outcome {
        let (taxa, rows, length) = counts(of: matrix)
        var outcome = Outcome(source: matrix, matrix: matrix, taxa: taxa, siteCount: length, keptTaxa: taxa, keptSites: Array(0..<length), isFiltered: true)
        let keptTaxa = taxa.indices.filter { !settings.deletedTaxa.contains(taxa[$0]) }
        if keptTaxa.count == taxa.count { return outcome }
        // (a column that only the deleted taxa had a count in: no taxon that is left has a character there)
        let keptSites = (0..<length).filter { site in keptTaxa.contains { !TaxonDataContinuous.isGap(rows[$0][site]) } }
        outcome.keptTaxa = keptTaxa.map { taxa[$0] }
        outcome.keptSites = keptSites
        guard !keptTaxa.isEmpty, !keptSites.isEmpty else {
            outcome.matrix = nil
            return outcome
        }
        let made = DataMatrix(name: matrix.matrixName)
        made.dataFileName = matrix.dataFileName
        made.outgroupTaxa = matrix.outgroupTaxa.filter { outcome.keptTaxa.contains($0) }
        for taxon in keptTaxa {
            guard let data = try? TaxonDataContinuous(name: taxa[taxon], characterDataVector: keptSites.map { rows[taxon][$0] }) else { return Outcome(source: matrix, matrix: matrix, taxa: taxa, siteCount: length, keptTaxa: taxa, keptSites: Array(0..<length), isFiltered: true) }
            data.dataType = matrix.dataType
            guard (try? made.addTaxonData(taxonData: data)) != nil else { return Outcome(source: matrix, matrix: matrix, taxa: taxa, siteCount: length, keptTaxa: taxa, keptSites: Array(0..<length), isFiltered: true) }
        }
        // (the states are those of the whole table, also when a state is no longer met in what is left)
        made.stateLabels = matrix.stateLabels
        if matrix.dataType == .NaturalNumbers { made.numberOfCountStates = matrix.numberOfCountStates }
        made.stateNames = matrix.stateNames
        outcome.matrix = made
        return outcome
    }

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }

    var settings = Settings() {
        didSet {
            guard settings != oldValue else { return }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            filter()
        }
    }

    /// The alignments that arrive at the inlet.
    private(set) var sourceMatrices: [DataMatrix] = []

    /// What was made of each alignment, in the order they came.
    private(set) var outcomes: [Outcome] = []

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.datafilter.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: ConnectorType.alignedData)]
        self.outlets = [Connector(type: ConnectorType.alignedData)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        sourceMatrices = aDecoder.decodeObject(forKey: "sourceMatrices") as? [DataMatrix] ?? []
        var read = Settings()
        read.deletedTaxa = Set(aDecoder.decodeObject(forKey: "deletedTaxa") as? [String] ?? [])
        if let sites = aDecoder.decodeObject(forKey: "deletedSites") as? [String: [Int]] {
            read.deletedSites = sites.mapValues { Array(Set($0.filter { $0 >= 1 })).sorted() }.filter { !$0.value.isEmpty }
        }
        read.deletedMatrices = Set(aDecoder.decodeObject(forKey: "deletedMatrices") as? [String] ?? [])
        settings = read
        // (what is left of the alignments is worked out again: it is not saved apart from what the tool passes on)
        outcomes = sourceMatrices.map { DataFilter.filter($0, settings: settings) }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(sourceMatrices, forKey: "sourceMatrices")
        coder.encode(settings.deletedTaxa.sorted(), forKey: "deletedTaxa")
        coder.encode(settings.deletedSites, forKey: "deletedSites")
        coder.encode(settings.deletedMatrices.sorted(), forKey: "deletedMatrices")
    }

    /// Data arriving from the tool before this one.
    override func propagateAlignedData(data: [DataMatrix] = []) {
        sourceMatrices = data
        filter()
    }

    /// Delete from the alignments the tool holds, and pass on what is left.
    func filter() {
        outcomes = sourceMatrices.map { DataFilter.filter($0, settings: settings) }
        super.propagateAlignedData(data: outcomes.compactMap { $0.matrix })
    }

    // MARK: - Deleting

    /// The share of missing data the window first offers to pick taxa or sites out by.
    static let defaultShare = 0.5

    /// Which of a list of shares of missing data are more than a share.
    static func places(in shares: [Double], over share: Double) -> [Int] {
        return shares.indices.filter { shares[$0] > share * (1 + 1e-12) + 1e-15 }
    }

    /// Whether a character of an alignment stands for no data: missing (?), a gap (-), or any
    /// state at all (N for DNA and RNA, X for protein).
    static func isMissing(_ character: Character, in kind: DataType) -> Bool {
        if character == "?" || character == "-" { return true }
        switch kind {
        case .DNA, .RNA: return character == "N" || character == "n"
        case .Protein: return character == "X" || character == "x"
        default: return false
        }
    }

    /// The sequences of an alignment, by taxon, each as long as the longest (a row that is
    /// short has missing data to its end).
    static func rows(of matrix: DataMatrix) -> (taxa: [String], rows: [[Character]], siteCount: Int) {
        let taxa = matrix.getActiveTaxaNames()
        var rows = taxa.map { Array(matrix.getTaxonData(name: $0)?.characterDataString() ?? "") }
        let length = rows.map { $0.count }.max() ?? 0
        for index in rows.indices where rows[index].count < length {
            rows[index] += Array(repeating: Character("?"), count: length - rows[index].count)
        }
        return (taxa, rows, length)
    }

    /// The share of the sites at which each taxon has no data, and the share of the taxa
    /// that have no data at each site.
    static func missingShares(of matrix: DataMatrix) -> (taxa: [Double], sites: [Double]) {
        if deletesTaxaOnly(from: matrix) {
            // (of a table of counts: a count that is not known, or a gap)
            let (taxa, rows, length) = counts(of: matrix)
            return (rows.map { row in length == 0 ? 0 : Double(row.filter { $0.isNaN }.count) / Double(length) },
                    (0..<length).map { site in taxa.isEmpty ? 0 : Double(rows.filter { $0[site].isNaN }.count) / Double(taxa.count) })
        }
        let (taxa, rows, length) = DataFilter.rows(of: matrix)
        let kind = matrix.dataType
        let ofTaxa = rows.map { row in length == 0 ? 0 : Double(row.filter { isMissing($0, in: kind) }.count) / Double(length) }
        let ofSites = (0..<length).map { site in
            taxa.isEmpty ? 0 : Double(rows.filter { isMissing($0[site], in: kind) }.count) / Double(taxa.count)
        }
        return (ofTaxa, ofSites)
    }

    /// How complete an alignment is, as it came: the number of its taxa that have any data, and
    /// the share of all its characters that are missing data.
    static func completeness(of matrix: DataMatrix) -> (taxa: Int, missing: Double) {
        let missing: [[Bool]]
        if deletesTaxaOnly(from: matrix) {
            missing = counts(of: matrix).rows.map { $0.map { $0.isNaN } }
        } else {
            let kind = matrix.dataType
            missing = rows(of: matrix).rows.map { $0.map { isMissing($0, in: kind) } }
        }
        let all = missing.reduce(0) { $0 + $1.count }
        let none = missing.reduce(0) { $0 + $1.filter { $0 }.count }
        return (missing.filter { $0.contains(false) }.count, all == 0 ? 0 : Double(none) / Double(all))
    }

    /// Which of a list of numbers of taxa are fewer than a number.
    static func places(in counts: [Int], under count: Int) -> [Int] {
        return counts.indices.filter { counts[$0] < count }
    }

    /// A new alignment of some of the taxa and some of the sites (counted from 0) of an alignment,
    /// whose sequences are given as `rows(of:)` gives them. Nil if a sequence cannot be written again.
    static func cut(_ matrix: DataMatrix, named name: String, taxa: [String], rows: [[Character]], keptTaxa: [Int], keptSites: [Int]) -> DataMatrix? {
        let made = DataMatrix(name: name)
        made.dataFileName = matrix.dataFileName
        made.stateLabels = matrix.stateLabels
        let names = keptTaxa.map { taxa[$0] }
        made.outgroupTaxa = matrix.outgroupTaxa.filter { names.contains($0) }
        for taxon in keptTaxa {
            let text = String(keptSites.map { rows[taxon][$0] })
            let taxonData: TaxonData?
            switch matrix.dataType {
            case .DNA: taxonData = try? TaxonDataDNA(taxonName: taxa[taxon], nucleotideString: text)
            case .RNA: taxonData = try? TaxonDataRNA(taxonName: taxa[taxon], nucleotideString: text)
            case .Protein: taxonData = try? TaxonDataProtein(taxonName: taxa[taxon], aminoAcidString: text)
            default: taxonData = nil
            }
            guard let data = taxonData, (try? made.addTaxonData(taxonData: data)) != nil else { return nil }
        }
        return made
    }

    /// What is left of an alignment when the taxa and the sites that were chosen are deleted.
    static func filter(_ matrix: DataMatrix, settings: Settings) -> Outcome {
        if settings.deletedMatrices.contains(matrix.matrixName) {
            var rest = settings
            rest.deletedMatrices = []
            var outcome = filter(matrix, settings: rest)
            outcome.matrix = nil
            outcome.isExcluded = true
            return outcome
        }
        if deletesTaxaOnly(from: matrix) { return filterCounts(matrix, settings: settings) }
        let (taxa, rows, length) = DataFilter.rows(of: matrix)
        var outcome = Outcome(source: matrix, matrix: matrix, taxa: taxa, siteCount: length, keptTaxa: taxa, keptSites: Array(0..<length),
                              isFiltered: kinds.contains(matrix.dataType))
        guard outcome.isFiltered, !settings.changesNothing else { return outcome }
        let chosenSites = Set((settings.deletedSites[matrix.matrixName] ?? []).map { $0 - 1 })
        let keptTaxa = taxa.indices.filter { !settings.deletedTaxa.contains(taxa[$0]) }
        let keptSites = (0..<length).filter { !chosenSites.contains($0) }
        outcome.keptTaxa = keptTaxa.map { taxa[$0] }
        outcome.keptSites = keptSites
        // nothing of this alignment is deleted: it is passed on as it came
        if keptTaxa.count == taxa.count && keptSites.count == length { return outcome }
        guard !keptTaxa.isEmpty, !keptSites.isEmpty else {
            outcome.matrix = nil
            return outcome
        }

        // (the alignment keeps its name, so that a model that refers to the alignment by name
        // takes what is left of it in its place)
        guard let made = DataFilter.cut(matrix, named: matrix.matrixName, taxa: taxa, rows: rows, keptTaxa: keptTaxa, keptSites: keptSites) else {
            // (a sequence that could not be written again: the alignment is passed on as it came)
            outcome.keptTaxa = taxa
            outcome.keptSites = Array(0..<length)
            return outcome
        }
        outcome.matrix = made
        return outcome
    }

    // MARK: - Sites, as they are typed

    /// The numbers of the sites of a text such as "1-30 45, 100-120", in order, each once.
    /// Nil if the text is not numbers and ranges of numbers, or a number is not a site of an
    /// alignment with `count` sites.
    static func sites(in text: String, of count: Int) -> [Int]? {
        var found = Set<Int>()
        let words = text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" || $0 == "\n" || $0 == "\t" })
        for word in words {
            let ends = word.replacingOccurrences(of: "–", with: "-").split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count == 1 || ends.count == 2, let first = Int(ends[0]), let last = Int(ends[ends.count - 1]) else { return nil }
            guard first >= 1, last >= first, last <= count else { return nil }
            for site in first...last { found.insert(site) }
        }
        return found.sorted()
    }

    /// Sites written as numbers and ranges: "1-30 45 100-120".
    static func text(ofSites sites: [Int]) -> String {
        var pieces: [String] = []
        var start: Int?, last: Int?
        func close() {
            if let start = start, let last = last { pieces.append(start == last ? "\(start)" : "\(start)-\(last)") }
        }
        for site in sites.sorted() {
            if let end = last, site == end + 1 { last = site; continue }
            if last == site { continue }
            close()
            start = site
            last = site
        }
        close()
        return pieces.joined(separator: " ")
    }

    // MARK: - What the tool has done, in words

    private static func count(_ number: Int, _ one: String, _ many: String) -> String {
        return number == 1 ? "1 \(one)" : "\(number) \(many)"
    }

    /// What is left of an alignment, in a line.
    static func line(of outcome: Outcome) -> String {
        let name = outcome.source.matrixName
        if !outcome.isFiltered { return "\(name): passed on as it came (the tool deletes from DNA, RNA and protein alignments, and taxa from tables of counts)." }
        if outcome.isExcluded { return "\(name): excluded, so the alignment is not passed on." }
        if outcome.matrix == nil {
            return outcome.keptTaxa.isEmpty ? "\(name): no taxon is left, so the alignment is not passed on." : "\(name): no site is left, so the alignment is not passed on."
        }
        if !outcome.isChanged { return "\(name): \(count(outcome.taxa.count, "taxon", "taxa")) and \(count(outcome.siteCount, "site", "sites")), passed on as it came." }
        return "\(name): \(outcome.keptTaxa.count) of \(count(outcome.taxa.count, "taxon", "taxa")) and \(outcome.keptSites.count) of \(count(outcome.siteCount, "site", "sites")) are kept."
    }

    /// What the tool made of the alignments it was given.
    var summary: String {
        guard !sourceMatrices.isEmpty else { return "No alignments have arrived at the tool yet." }
        return outcomes.map { DataFilter.line(of: $0) }.joined(separator: "\n")
    }

    /// What is left of several alignments, in a line: how many of them the taxa that were chosen are deleted from.
    static func line(ofAll outcomes: [Outcome], deleting taxa: Set<String>) -> String {
        let excluded = outcomes.filter { $0.isExcluded }.count, passed = outcomes.filter { !$0.isExcluded }
        let changed = passed.filter { $0.isChanged }.count, emptied = passed.filter { $0.matrix == nil }.count
        // (the alignments that are left out whole)
        let leftOut = excluded == 0 ? "" : " \(excluded) of the \(outcomes.count) alignments \(excluded == 1 ? "is" : "are") excluded."
        if taxa.isEmpty && changed == 0 {
            if excluded > 0 { return "\(passed.count) of \(outcomes.count) alignments are passed on as they came." + leftOut }
            return "\(outcomes.count) alignments, passed on as they came. A taxon that is excluded here is deleted from every alignment that has it."
        }
        // (how many are deleted is written in words up to ten, and it begins the sentence)
        let number = ParameterComparison.written(taxa.count)
        var text = "\(number.prefix(1).uppercased() + number.dropFirst()) \(taxa.count == 1 ? "taxon is" : "taxa are") deleted from every alignment that has \(taxa.count == 1 ? "it" : "them"): \(changed) of \(outcomes.count) alignments are changed."
        if emptied > 0 { text += " Nothing is left of \(emptied) of them." }
        return text + leftOut
    }

    /// Why the tool cannot pass its data on: an alignment of which nothing is left.
    var filterProblems: [String] {
        if !outcomes.isEmpty && outcomes.allSatisfy({ $0.isExcluded }) {
            return ["Every alignment is excluded, so the tool has nothing to pass on. Click its information button, and include an alignment."]
        }
        return outcomes.filter { $0.matrix == nil && !$0.isExcluded }.map {
            "Nothing is left of the alignment \($0.source.matrixName): " + ($0.keptTaxa.isEmpty ? "every taxon is deleted." : "every site is deleted.")
                + " Click its information button, and delete less."
        }
    }

    // MARK: - Settings

    private var sheet: DataFilterSheet?

    /// Choose the taxa and the sites to delete.
    func editSettings(in window: NSWindow?) {
        let sheet = DataFilterSheet(tool: self)
        self.sheet = sheet
        sheet.run(in: window) { [weak self] chosen in
            if let chosen = chosen { self?.settings = chosen }
            self?.sheet = nil
        }
    }
}

/// One page of the window of a Data Filter tool: the taxa, or the sites, of an alignment in
/// two lists. Those on the left are kept and those on the right are deleted. An arrow between
/// the lists sends what is selected in one list to the other. Under the lists, rows of the
/// left list can be picked out by how much missing data they have (and sites by their numbers).
final class DataFilterPane: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    /// What the rows are: "taxa", "sites" or "characters".
    private(set) var noun: String
    /// The name of each row (a taxon, or the number of a site) and its share of missing data.
    private(set) var titles: [String] = []
    private(set) var shares: [Double] = []
    /// The number of taxa of each row (of a page of alignments only).
    private(set) var counts: [Int] = []
    /// The rows that are deleted, by their places in `titles`.
    private(set) var excluded = Set<Int>()
    /// Whether anything can be deleted (not from an alignment of a kind the tool passes on as it came).
    private(set) var isUsable = true

    /// The rows of each list, in the order of the alignment.
    var includedPlaces: [Int] { return titles.indices.filter { !excluded.contains($0) } }
    var excludedPlaces: [Int] { return titles.indices.filter { excluded.contains($0) } }

    /// Called when a row has gone from one list to the other.
    var onChange: (() -> Void)?

    let view = NSView()
    let includedTable = NSTableView()
    let excludedTable = NSTableView()
    let includedHeading = NSTextField(labelWithString: "")
    let excludedHeading = NSTextField(labelWithString: "")
    let excludeButton = NSButton(title: "", target: nil, action: nil)
    let includeButton = NSButton(title: "", target: nil, action: nil)
    /// The ways of picking rows out, under the lists.
    let selectors = NSTabView()
    let missingField = NSTextField(string: "")
    let missingButton = NSButton(title: "Select", target: nil, action: nil)
    let missingLabel = NSTextField(labelWithString: "")
    let rangeField = NSTextField(string: "")
    let rangeButton = NSButton(title: "Select", target: nil, action: nil)
    let countField = NSTextField(string: "4")
    let countButton = NSButton(title: "Select", target: nil, action: nil)
    let note = NSTextField(labelWithString: "")
    private let withRange: Bool
    private let withCounts: Bool

    init(noun: String, withRange: Bool, withCounts: Bool = false) {
        self.noun = noun
        self.withRange = withRange
        self.withCounts = withCounts
        super.init()
        build()
    }

    private func build() {
        func list(_ table: NSTableView) -> NSScrollView {
            for (identifier, title, width) in [("name", "", 96.0)] + (withCounts ? [("count", "Taxa", 44.0)] : []) + [("missing", "Missing", 58.0)] {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
                column.title = title
                column.width = CGFloat(width)
                column.minWidth = 40
                table.addTableColumn(column)
            }
            table.dataSource = self
            table.delegate = self
            table.allowsMultipleSelection = true
            table.usesAlternatingRowBackgroundColors = true
            table.rowHeight = 18
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            table.target = self
            table.doubleAction = #selector(rowDoubleClicked(_:))
            let scroll = NSScrollView()
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
            return scroll
        }
        let left = list(includedTable), right = list(excludedTable)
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
        arrow(excludeButton, symbol: "arrow.right", fallback: "→", action: #selector(excludeSelected(_:)), tip: "Delete what is selected in the left list.")
        arrow(includeButton, symbol: "arrow.left", fallback: "←", action: #selector(includeSelected(_:)), tip: "Keep what is selected in the right list.")
        let arrows = NSStackView(views: [excludeButton, includeButton])
        arrows.orientation = .vertical
        arrows.spacing = 10

        for heading in [includedHeading, excludedHeading] { heading.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize) }
        let leftColumn = NSStackView(views: [includedHeading, left])
        let rightColumn = NSStackView(views: [excludedHeading, right])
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
        leftColumn.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true
        leftColumn.heightAnchor.constraint(equalTo: lists.heightAnchor).isActive = true
        rightColumn.heightAnchor.constraint(equalTo: lists.heightAnchor).isActive = true

        // picking rows out by their missing data
        missingField.stringValue = TypedNumber.percent(DataFilter.defaultShare)
        missingField.alignment = .right
        missingField.delegate = self
        missingField.translatesAutoresizingMaskIntoConstraints = false
        missingField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        missingButton.bezelStyle = .rounded
        missingButton.target = self
        missingButton.action = #selector(selectByMissingData(_:))
        let missingTip = "Select, in the left list, the \(noun) with more than this percentage of missing data. A gap (-), missing data (?), and N (X for amino acids) count as missing data. With 0, every one with any missing data is selected. Click the arrow to delete what is selected."
        for control in [missingField, missingButton] as [NSControl] { control.toolTip = missingTip }
        let missingRow = NSStackView(views: [missingLabel, missingField, NSTextField(labelWithString: "% missing data"), missingButton])
        let missingItem = NSTabViewItem(identifier: "missing")
        missingItem.label = "Missing Data"
        missingItem.view = DataFilterPane.padded(missingRow)
        selectors.addTabViewItem(missingItem)
        if withRange {
            rangeField.placeholderString = "for example: 1-30 45 100-120"
            rangeField.delegate = self
            rangeField.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
            rangeField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            rangeButton.bezelStyle = .rounded
            rangeButton.target = self
            rangeButton.action = #selector(selectByRange(_:))
            let rangeTip = "Select, in the left list, the \(noun) with these numbers: numbers and ranges of numbers. The first is 1. Click the arrow to delete what is selected."
            for control in [rangeField, rangeButton] as [NSControl] { control.toolTip = rangeTip }
            let rangeRow = NSStackView(views: [NSTextField(labelWithString: "Select numbers:"), rangeField, rangeButton])
            let rangeItem = NSTabViewItem(identifier: "range")
            rangeItem.label = "Range"
            rangeItem.view = DataFilterPane.padded(rangeRow, filling: true)
            selectors.addTabViewItem(rangeItem)
        }
        if withCounts {
            // picking alignments out by how many taxa they have
            countField.alignment = .right
            countField.delegate = self
            countField.translatesAutoresizingMaskIntoConstraints = false
            countField.widthAnchor.constraint(equalToConstant: 48).isActive = true
            countButton.bezelStyle = .rounded
            countButton.target = self
            countButton.action = #selector(selectByCount(_:))
            let countTip = "Select, in the left list, the \(noun) with fewer than this number of taxa. A taxon with no data in an alignment is not counted. Click the arrow to exclude what is selected."
            for control in [countField, countButton] as [NSControl] { control.toolTip = countTip }
            let countRow = NSStackView(views: [NSTextField(labelWithString: "Select \(noun) with fewer than"), countField, NSTextField(labelWithString: "taxa"), countButton])
            let countItem = NSTabViewItem(identifier: "count")
            countItem.label = "Taxa"
            countItem.view = DataFilterPane.padded(countRow)
            selectors.insertTabViewItem(countItem, at: 0)
            selectors.selectTabViewItem(at: 0)
        }
        selectors.translatesAutoresizingMaskIntoConstraints = false
        selectors.heightAnchor.constraint(equalToConstant: 84).isActive = true
        note.textColor = .secondaryLabelColor
        note.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        note.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [lists, selectors, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 8, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            lists.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20),
            selectors.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20),
            note.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -20),
        ])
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

    // MARK: Rows

    /// Give the page its rows, and which of them are deleted.
    func set(noun: String, titles: [String], shares: [Double], counts: [Int] = [], excluded: Set<Int>, isUsable: Bool) {
        self.noun = noun
        self.titles = titles
        self.shares = shares
        self.counts = counts
        self.excluded = excluded.filter { titles.indices.contains($0) }
        self.isUsable = isUsable
        note.stringValue = ""
        reload()
    }

    private func reload() {
        includedTable.reloadData()
        excludedTable.reloadData()
        // (the heading of the first column: one of what the rows are)
        let name = noun == "taxa" ? "Taxon" : (noun == "sites" ? "Site" : (noun == "alignments" ? "Alignment" : "Character"))
        includedTable.tableColumns.first?.title = name
        excludedTable.tableColumns.first?.title = name
        includedHeading.stringValue = "Included (\(includedPlaces.count))"
        excludedHeading.stringValue = "Excluded (\(excludedPlaces.count))"
        missingLabel.stringValue = "Select \(noun) with more than"
        for control in [includedTable, excludedTable, missingField, missingButton, rangeField, rangeButton, countField, countButton] as [NSControl] { control.isEnabled = isUsable }
        showWhatCanBeMoved()
    }

    private func showWhatCanBeMoved() {
        excludeButton.isEnabled = isUsable && !includedTable.selectedRowIndexes.isEmpty
        includeButton.isEnabled = isUsable && !excludedTable.selectedRowIndexes.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === includedTable ? includedPlaces.count : excludedPlaces.count
    }

    /// What a row of a list says.
    func row(_ row: Int, of table: NSTableView) -> (title: String, missing: String)? {
        let places = table === includedTable ? includedPlaces : excludedPlaces
        guard places.indices.contains(row) else { return nil }
        let place = places[row]
        return (titles[place], shares.indices.contains(place) ? String(format: "%.0f%%", 100 * shares[place]) : "")
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, let values = self.row(row, of: tableView) else { return nil }
        let isName = column.identifier.rawValue == "name"
        var text = isName ? values.title : values.missing
        if column.identifier.rawValue == "count" {
            let places = tableView === includedTable ? includedPlaces : excludedPlaces
            text = counts.indices.contains(places[row]) ? String(counts[places[row]]) : ""
        }
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingMiddle
        if !isName {
            label.alignment = .right
            label.textColor = .secondaryLabelColor
        }
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showWhatCanBeMoved()
    }

    // MARK: Moving rows between the lists

    /// Send rows of the left list (by their places in it) to the right list: they are deleted.
    func exclude(rows: IndexSet) {
        let places = includedPlaces
        let moved = rows.filter { places.indices.contains($0) }.map { places[$0] }
        guard isUsable, !moved.isEmpty else { return }
        excluded.formUnion(moved)
        finishMove(selecting: moved, in: excludedTable)
    }

    /// Send rows of the right list back to the left list: they are kept.
    func include(rows: IndexSet) {
        let places = excludedPlaces
        let moved = rows.filter { places.indices.contains($0) }.map { places[$0] }
        guard isUsable, !moved.isEmpty else { return }
        excluded.subtract(moved)
        finishMove(selecting: moved, in: includedTable)
    }

    /// (What was moved is selected where it went, so that it is seen and can be sent back.)
    private func finishMove(selecting moved: [Int], in table: NSTableView) {
        note.stringValue = ""
        reload()
        let places = table === includedTable ? includedPlaces : excludedPlaces
        let rows = IndexSet(moved.compactMap { places.firstIndex(of: $0) })
        includedTable.deselectAll(nil)
        excludedTable.deselectAll(nil)
        table.selectRowIndexes(rows, byExtendingSelection: false)
        if let first = rows.first { table.scrollRowToVisible(first) }
        showWhatCanBeMoved()
        onChange?()
    }

    @objc func excludeSelected(_ sender: Any?) { exclude(rows: includedTable.selectedRowIndexes) }
    @objc func includeSelected(_ sender: Any?) { include(rows: excludedTable.selectedRowIndexes) }

    @objc func rowDoubleClicked(_ sender: NSTableView) {
        guard sender.clickedRow >= 0 else { return }
        if sender === includedTable { exclude(rows: IndexSet(integer: sender.clickedRow)) } else { include(rows: IndexSet(integer: sender.clickedRow)) }
    }

    // MARK: Picking rows out

    /// Select the rows of the left list that are at these places of the alignment.
    private func select(places wanted: [Int], saying found: String, none: String) {
        let places = includedPlaces
        let rows = IndexSet(wanted.compactMap { places.firstIndex(of: $0) })
        excludedTable.deselectAll(nil)
        includedTable.selectRowIndexes(rows, byExtendingSelection: false)
        if let first = rows.first { includedTable.scrollRowToVisible(first) }
        note.textColor = .secondaryLabelColor
        note.stringValue = rows.isEmpty ? none : found.replacingOccurrences(of: "@", with: "\(rows.count)")
        showWhatCanBeMoved()
    }

    private func refuse(_ message: String) {
        note.textColor = .systemRed
        note.stringValue = message
    }

    /// Select the rows of the left list with more than the percentage of missing data that is typed.
    @objc func selectByMissingData(_ sender: Any?) {
        guard let typed = missingField.typedNumber, typed >= 0, typed <= 100 else {
            refuse("A percentage of missing data is a number from 0 to 100.")
            return
        }
        select(places: DataFilter.places(in: shares, over: typed / 100),
               saying: "@ of the included \(noun) selected. Click the arrow to delete them.",
               none: "None of the included \(noun) has more than \(TypedNumber.percent(typed / 100))% missing data.")
    }

    /// Select the alignments of the left list with fewer taxa than the number that is typed.
    @objc func selectByCount(_ sender: Any?) {
        guard let typed = Int(countField.stringValue.trimmingCharacters(in: .whitespaces)), typed >= 0 else {
            refuse("A number of taxa is a whole number, such as 4.")
            return
        }
        select(places: DataFilter.places(in: counts, under: typed),
               saying: "@ of the included \(noun) selected. Click the arrow to exclude them.",
               none: "None of the included \(noun) has fewer than \(typed) taxa.")
    }

    /// Select the rows of the left list whose numbers are typed.
    @objc func selectByRange(_ sender: Any?) {
        guard let sites = DataFilter.sites(in: rangeField.stringValue, of: titles.count) else {
            refuse("Type numbers and ranges from 1 to \(titles.count), such as 1-30 45.")
            return
        }
        select(places: sites.map { $0 - 1 },
               saying: "@ of the included \(noun) selected. Click the arrow to delete them.",
               none: sites.isEmpty ? "Type the numbers to select." : "None of those \(noun) is in the left list.")
    }

    /// (Return in a field does what its button does.)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if control === missingField { selectByMissingData(nil) } else if control === countField { selectByCount(nil) } else { selectByRange(nil) }
        return true
    }
}

/// The window of a Data Filter tool. It is taller than it is wide. A page for the taxa and a
/// page for the sites (the characters, for data that is not sequences) each have two lists:
/// what is kept on the left, and what is deleted on the right. Nothing is changed in the tool
/// until OK.
final class DataFilterSheet: NSObject, NSTabViewDelegate {

    private(set) var settings: DataFilter.Settings
    let sources: [DataMatrix]

    /// The alignment whose taxa and sites are shown. With several alignments, the first row of
    /// the menu is all of them together: their taxa, each once, and no sites. A taxon that is
    /// excluded is deleted from every alignment that has it, whichever is shown.
    private(set) var shown = 0
    var showsAll: Bool { return sources.count > 1 && shown == 0 }
    /// The place of the alignment that is shown among the alignments.
    private var shownSource: Int { return sources.count > 1 ? shown - 1 : shown }
    static let allTitle = "All Alignments"

    /// The taxa of all the alignments, each once, in the order they are first met, and the
    /// share of missing data of each in the alignments that have it.
    private var allTaxa: (names: [String], shares: [Double]) {
        var names: [String] = [], sums: [String: (Double, Int)] = [:]
        for (index, source) in sources.enumerated() {
            for (place, taxon) in source.getActiveTaxaNames().enumerated() {
                if sums[taxon] == nil { names.append(taxon) }
                let share = shares[index].taxa.indices.contains(place) ? shares[index].taxa[place] : 0
                sums[taxon] = ((sums[taxon]?.0 ?? 0) + share, (sums[taxon]?.1 ?? 0) + 1)
            }
        }
        return (names, names.map { sums[$0].map { $0.0 / Double($0.1) } ?? 0 })
    }
    private var shares: [(taxa: [Double], sites: [Double])] = []
    /// The number of taxa and the share of missing data of each alignment, as it came.
    private var completeness: [(taxa: Int, missing: Double)] = []

    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 640), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    let matrixPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let tabs = NSTabView()
    let taxaPane = DataFilterPane(noun: "taxa", withRange: false)
    let sitesPane = DataFilterPane(noun: "sites", withRange: true)
    /// The page of the alignments, each a row: it is in the window when there are several.
    let alignmentsPane = DataFilterPane(noun: "alignments", withRange: false, withCounts: true)
    let summaryLabel = NSTextField(wrappingLabelWithString: "")
    let okButton = NSButton(title: "OK", target: nil, action: nil)
    let resetButton = NSButton(title: "Include All", target: nil, action: nil)

    private var finished: ((DataFilter.Settings?) -> Void)?
    private weak var parent: NSWindow?

    convenience init(tool: DataFilter) {
        self.init(sources: tool.sourceMatrices, settings: tool.settings)
        _ = HelpButton.install(in: panel, anchor: HelpTopics.anchor(of: tool) ?? "data-filter")
    }

    init(sources: [DataMatrix], settings: DataFilter.Settings) {
        self.sources = sources
        self.settings = settings
        super.init()
        shares = sources.map { DataFilter.missingShares(of: $0) }
        completeness = sources.map { DataFilter.completeness(of: $0) }
        build()
        show()
    }

    private func build() {
        panel.title = "Data Filter"
        panel.minSize = NSSize(width: 420, height: 520)

        // (titles are added one by one: a menu takes two alignments of one name to be one item otherwise)
        for title in (sources.count > 1 ? [DataFilterSheet.allTitle] : []) + sources.map({ $0.matrixName }) {
            matrixPopUp.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
        matrixPopUp.target = self
        matrixPopUp.action = #selector(matrixChosen(_:))
        let matrixRow = NSStackView(views: [NSTextField(labelWithString: "Alignment:"), matrixPopUp])
        matrixRow.isHidden = sources.count < 2

        for (identifier, label, pane) in [("taxa", "Taxa", taxaPane), ("sites", "Sites", sitesPane)] + (sources.count > 1 ? [("alignments", "Alignments", alignmentsPane)] : []) {
            let item = NSTabViewItem(identifier: identifier)
            item.label = label
            item.view = pane.view
            tabs.addTabViewItem(item)
            pane.onChange = { [weak self] in self?.takeLists() }
        }
        tabs.translatesAutoresizingMaskIntoConstraints = false

        okButton.target = self
        okButton.action = #selector(ok(_:))
        okButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        resetButton.target = self
        resetButton.action = #selector(reset(_:))
        resetButton.toolTip = "Keep every alignment, and every taxon and every site of each: the tool then passes the data on as it came."
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [resetButton, spacer, cancel, okButton])

        let stack = NSStackView(views: [matrixRow, tabs, summaryLabel, buttons])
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
        ])
        for wide in [tabs, buttons, summaryLabel] as [NSView] {
            wide.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabs.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
    }

    private var source: DataMatrix? { return sources.indices.contains(shownSource) ? sources[shownSource] : nil }

    /// What the page of the sites is called for an alignment: sites for sequences, characters otherwise.
    static func siteNoun(of kind: DataType) -> String {
        return DataFilter.kinds.contains(kind) ? "sites" : "characters"
    }

    /// Fill the two pages from the settings, for the alignment that is shown.
    func show() {
        if (0..<matrixPopUp.numberOfItems).contains(shown) { matrixPopUp.selectItem(at: shown) }
        showAlignments()
        if showsAll {
            let all = allTaxa
            taxaPane.set(noun: "taxa", titles: all.names, shares: all.shares,
                         excluded: Set(all.names.indices.filter { settings.deletedTaxa.contains(all.names[$0]) }), isUsable: true)
            sitesPane.set(noun: "sites", titles: [], shares: [], excluded: [], isUsable: false)
            say()
            return
        }
        guard let source = source else {
            taxaPane.set(noun: "taxa", titles: [], shares: [], excluded: [], isUsable: false)
            sitesPane.set(noun: "sites", titles: [], shares: [], excluded: [], isUsable: false)
            summaryLabel.stringValue = "No alignment has arrived at the tool yet. Connect a tool that has aligned data to its inlet."
            resetButton.isEnabled = !settings.changesNothing
            return
        }
        let taxaOnly = DataFilter.deletesTaxaOnly(from: source)
        let (taxa, length): ([String], Int)
        if taxaOnly { let counts = DataFilter.counts(of: source); (taxa, length) = (counts.taxa, counts.siteCount) }
        else { let rows = DataFilter.rows(of: source); (taxa, length) = (rows.taxa, rows.siteCount) }
        let usable = DataFilter.kinds.contains(source.dataType)
        let noun = DataFilterSheet.siteNoun(of: source.dataType)
        tabs.tabViewItems.first { ($0.identifier as? String) == "sites" }?.label = noun.prefix(1).uppercased() + noun.dropFirst()
        taxaPane.set(noun: "taxa", titles: taxa, shares: shares[shownSource].taxa,
                     excluded: Set(taxa.indices.filter { settings.deletedTaxa.contains(taxa[$0]) }), isUsable: usable || taxaOnly)
        let deleted = Set((settings.deletedSites[source.matrixName] ?? []).map { $0 - 1 })
        sitesPane.set(noun: noun, titles: (0..<length).map { String($0 + 1) }, shares: shares[shownSource].sites, excluded: deleted, isUsable: usable)
        say()
    }

    /// Fill the page of the alignments from the settings: it is the same whichever alignment is shown.
    private func showAlignments() {
        let names = sources.map { $0.matrixName }
        alignmentsPane.set(noun: "alignments", titles: names, shares: completeness.map { $0.missing }, counts: completeness.map { $0.taxa },
                           excluded: Set(names.indices.filter { settings.deletedMatrices.contains(names[$0]) }), isUsable: sources.count > 1)
    }

    /// Take what the two lists of each page hold into the settings.
    private func takeLists() {
        // (alignments are left out by name: two of one name go together, whichever of them was moved)
        let names = alignmentsPane.titles, before = settings.deletedMatrices
        for (place, name) in names.enumerated() {
            let isExcluded = alignmentsPane.excluded.contains(place)
            if isExcluded && !before.contains(name) { settings.deletedMatrices.insert(name) }
            if !isExcluded && before.contains(name) { settings.deletedMatrices.remove(name) }
        }
        if alignmentsPane.excluded != Set(names.indices.filter { settings.deletedMatrices.contains(names[$0]) }) { showAlignments() }
        for (place, taxon) in taxaPane.titles.enumerated() {
            if taxaPane.excluded.contains(place) { settings.deletedTaxa.insert(taxon) } else { settings.deletedTaxa.remove(taxon) }
        }
        guard let source = source, !showsAll, DataFilter.kinds.contains(source.dataType) else { say(); return }
        let sites = sitesPane.excluded.sorted().map { $0 + 1 }
        settings.deletedSites[source.matrixName] = sites.isEmpty ? nil : sites
        say()
    }

    /// Say what is left of the alignment that is shown.
    private func say() {
        if showsAll {
            summaryLabel.stringValue = DataFilter.line(ofAll: sources.map { DataFilter.filter($0, settings: settings) }, deleting: settings.deletedTaxa)
        } else if let source = source {
            summaryLabel.stringValue = DataFilter.line(of: DataFilter.filter(source, settings: settings))
        }
        resetButton.isEnabled = !settings.changesNothing
    }

    @objc func matrixChosen(_ sender: NSPopUpButton) {
        shown = max(sender.indexOfSelectedItem, 0)
        show()
    }

    @objc func reset(_ sender: Any?) {
        settings = DataFilter.Settings()
        show()
    }

    // MARK: Opening and closing

    func run(in window: NSWindow?, finished: @escaping (DataFilter.Settings?) -> Void) {
        self.finished = finished
        parent = window
        if let window = window {
            window.beginSheet(panel, completionHandler: nil)
        } else {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func close(with chosen: DataFilter.Settings?) {
        if let parent = parent, panel.sheetParent === parent { parent.endSheet(panel) }
        panel.orderOut(nil)
        let done = finished
        finished = nil
        done?(chosen)
    }

    @objc func ok(_ sender: Any?) {
        close(with: settings)
    }

    @objc func cancel(_ sender: Any?) {
        close(with: nil)
    }
}
