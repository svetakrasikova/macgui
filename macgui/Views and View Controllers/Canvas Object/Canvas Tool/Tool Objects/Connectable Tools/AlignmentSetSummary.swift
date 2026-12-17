//
//  AlignmentSetSummary.swift
//  macgui
//
//  The Alignment Summary Tool: summarizes the alignments an Alignment Set Tool holds. For each
//  alignment variable it counts how often each alignment was sampled, and gives the credible
//  set: the most probable alignments that together have a chosen probability. It colors an
//  alignment by how certain each of its residues is aligned (an alignment uncertainty plot), and
//  finds the mean alignment: the sampled alignment that is nearest to the samples.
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
        /// Its columns in that order: for each, the number of the residue of each taxon (from 0), or -1.
        var columns: [[Int]]
        /// The mean distance from the alignment to the samples (see `distance`); nil if it was not computed.
        var distance: Double? = nil
    }

    /// How certain an alignment is, residue by residue and column by column, over the samples.
    struct Certainty: Equatable {
        /// For each taxon and each of its residues, in the order of the sequence: see `certainty(of:)`.
        var residues: [[Double]] = []
        /// For each column of the alignment: the part of the samples that have the column.
        var columns: [Double] = []
        /// The mean over the residues (nil for an alignment without residues).
        var mean: Double? {
            let all = residues.flatMap { $0 }
            return all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
        }
    }

    /// How certain one of the alignments is (by its place in `entries`), as in the alignment
    /// uncertainty plot of Redelings and Suchard (2005).
    ///
    /// An alignment says, of each residue and each other taxon, which residue of that taxon the
    /// residue is homologous to, or that it is homologous to none. The certainty of a residue is
    /// the part of these statements, over the other taxa and the samples, that the samples make
    /// as the alignment does. It is 1 if every sample aligns the residue as this alignment does.
    /// (With one taxon there is nothing to align, and it is 1.)
    ///
    /// The certainty of a column is the part of the samples that have exactly that column.
    func certainty(of index: Int) -> Certainty {
        guard index >= 0, index < entries.count, used > 0 else { return Certainty() }
        let reference = entries[index]
        let taxa = reference.sample.taxa.count
        func columnOf(_ columns: [[Int]]) -> [[Int]] { return AlignmentSummary.places(of: columns, taxa: taxa) }
        let own = columnOf(reference.columns)
        var agree = own.map { [Int](repeating: 0, count: $0.count) }
        var columnCounts = [Int](repeating: 0, count: reference.columns.count)
        for entry in entries where entry.sample.taxa == reference.sample.taxa {
            let other = columnOf(entry.columns)
            for taxon in 0..<taxa where other[taxon].count == own[taxon].count {
                for residue in own[taxon].indices where own[taxon][residue] >= 0 && other[taxon][residue] >= 0 {
                    let mine = reference.columns[own[taxon][residue]], theirs = entry.columns[other[taxon][residue]]
                    var same = 0
                    for partner in 0..<taxa where partner != taxon && mine[partner] == theirs[partner] { same += 1 }
                    agree[taxon][residue] += same * entry.count
                    // (a column is counted once, at its first residue)
                    if same == taxa - 1, mine.firstIndex(where: { $0 >= 0 }) == taxon { columnCounts[own[taxon][residue]] += entry.count }
                }
            }
        }
        let statements = Double(max(taxa - 1, 1) * used)
        return Certainty(residues: agree.map { $0.map { taxa > 1 ? Double($0) / statements : 1.0 } },
                         columns: columnCounts.map { Double($0) / Double(used) })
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
    /// The mean alignment: the place in `entries` of the alignment with the smallest mean distance
    /// to the samples (of those sampled equally near, the most probable). Nil without samples.
    var meanIndex: Int?
    /// The number of alignments, from the most probable, among which the mean alignment was looked
    /// for: all of them, unless there are so many that the distances would take too long.
    var meanCandidates = 0
    /// The number of statements of homology an alignment of these sequences makes: one for each
    /// residue and each other taxon. It is the largest distance two alignments can have.
    var statements = 0

    /// The mean distance from the mean alignment to the samples.
    var meanDistance: Double? { return meanIndex.flatMap { entries[$0].distance } }

    /// The most distances that are computed to find the mean alignment, counted in statements.
    static var mostCompared = 200_000_000

    /// The column of each residue of an alignment: for each taxon, the place in `columns` of the
    /// column of each of its residues.
    static func places(of columns: [[Int]], taxa: Int) -> [[Int]] {
        var found = [[Int]](repeating: [], count: taxa)
        for (place, column) in columns.enumerated() {
            for taxon in 0..<min(taxa, column.count) where column[taxon] >= 0 {
                if found[taxon].count <= column[taxon] { found[taxon] += [Int](repeating: -1, count: column[taxon] + 1 - found[taxon].count) }
                found[taxon][column[taxon]] = place
            }
        }
        return found
    }

    /// The distance between two alignments of the same sequences (Schwartz, Myers and Pachter 2005).
    ///
    /// An alignment says, of each residue and each other taxon, which residue of that taxon the
    /// residue is homologous to, or that it is homologous to none. The distance is the number of
    /// these statements on which the two alignments differ. It is 0 for alignments that say the same,
    /// and it is a metric. The alignments are given by their columns (see `standard(_:)`).
    static func distance(_ first: [[Int]], _ second: [[Int]], taxa: Int) -> Int {
        let one = places(of: first, taxa: taxa), two = places(of: second, taxa: taxa)
        return differences(first, one, second, two, taxa: taxa)
    }

    private static func differences(_ first: [[Int]], _ one: [[Int]], _ second: [[Int]], _ two: [[Int]], taxa: Int) -> Int {
        var different = 0
        for taxon in 0..<taxa {
            // (sequences that are not the same have nothing to compare: every statement differs)
            guard one[taxon].count == two[taxon].count else { different += max(one[taxon].count, two[taxon].count) * (taxa - 1); continue }
            for residue in one[taxon].indices {
                let mine = first[one[taxon][residue]], theirs = second[two[taxon][residue]]
                for partner in 0..<taxa where partner != taxon && mine[partner] != theirs[partner] { different += 1 }
            }
        }
        return different
    }

    /// Finds the mean alignment among the alignments that were sampled, and the mean distance of
    /// each alignment it looks at to the samples.
    private mutating func findMean() {
        guard let first = entries.first, used > 0 else { return }
        let taxa = first.sample.taxa.count
        let placed = entries.map { AlignmentSummary.places(of: $0.columns, taxa: taxa) }
        statements = placed[0].reduce(0) { $0 + $1.count } * max(taxa - 1, 0)
        // (each distance costs about as many steps as there are statements)
        let affordable = AlignmentSummary.mostCompared / max(statements * entries.count, 1)
        meanCandidates = min(entries.count, max(affordable, 1))
        for candidate in 0..<meanCandidates {
            var sum = 0
            for (other, entry) in entries.enumerated() where other != candidate {
                sum += entry.count * AlignmentSummary.differences(entries[candidate].columns, placed[candidate], entry.columns, placed[other], taxa: taxa)
            }
            let distance = Double(sum) / Double(used)
            entries[candidate].distance = distance
            if meanIndex == nil || distance < (entries[meanIndex!].distance ?? .infinity) { meanIndex = candidate }
        }
    }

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
        var counted: [(count: Int, sample: SampledAlignments.Sample, columns: [[Int]])] = []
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
                counted.append((1, SampledAlignments.Sample(run: sample.run, iteration: sample.iteration, taxa: sample.taxa, rows: made.rows), made.columns))
            }
        }
        // (a stable sort: the order of the first samples is kept among alignments sampled equally often)
        let sorted = counted.enumerated().sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }.map { $0.element }
        setSize = AlignmentSummary.setSize(counts: sorted.map { $0.count }, total: used, level: level)
        var sum = 0
        for (index, one) in sorted.enumerated() {
            sum += one.count
            entries.append(Entry(count: one.count, probability: Double(one.count) / Double(used), cumulative: Double(sum) / Double(used), inSet: index < setSize, sample: one.sample, columns: one.columns))
        }
        findMean()
    }

    init() {}

    /// A probability as it is shown.
    static func text(_ probability: Double) -> String {
        return String(format: "%.3f", probability)
    }

    /// The colors of the scale of certainty, at 0, 0.25, 0.5, 0.75 and 1: those of the scale
    /// "viridis", which goes from dark to light evenly and can be read by people who do not see every color.
    private static let scale: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [
        (0.267, 0.005, 0.329), (0.229, 0.322, 0.546), (0.128, 0.567, 0.551), (0.369, 0.789, 0.383), (0.993, 0.906, 0.144)]

    private static func parts(ofCertainty value: Double) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let place = CGFloat(min(max(value, 0.0), 1.0)) * CGFloat(scale.count - 1)
        let low = min(Int(place), scale.count - 2), part = place - CGFloat(low)
        let from = scale[low], to = scale[low + 1]
        return (from.red + (to.red - from.red) * part, from.green + (to.green - from.green) * part, from.blue + (to.blue - from.blue) * part)
    }

    /// The color of a certainty, from 0 (dark purple) through blue and green to 1 (yellow).
    static func color(ofCertainty value: Double) -> NSColor {
        let parts = AlignmentSummary.parts(ofCertainty: value)
        return NSColor(srgbRed: parts.red, green: parts.green, blue: parts.blue, alpha: 1)
    }

    /// The color of text that can be read on the color of a certainty: white on the dark colors, black on the light.
    static func textColor(onCertainty value: Double) -> NSColor {
        let parts = AlignmentSummary.parts(ofCertainty: value)
        return 0.299 * parts.red + 0.587 * parts.green + 0.114 * parts.blue < 0.5 ? .white : .black
    }

    /// An alignment as text to read, as `SampledAlignments.Sample.text`, with each residue on the
    /// color of its certainty, and below it the probability of each column.
    static func coloredText(of sample: SampledAlignments.Sample, certainty: Certainty) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let result = NSMutableAttributedString()
        guard !sample.rows.isEmpty else { return result }
        func pad(_ text: String, _ width: Int) -> String { return text + String(repeating: " ", count: max(width - text.count, 0)) }
        func right(_ text: String, _ width: Int) -> String { return String(repeating: " ", count: max(width - text.count, 0)) + text }
        let sites = sample.siteCount
        let nameWidth = (sample.taxa.map { $0.count }.max() ?? 0) + 2
        let cellWidth = max(sample.rows.flatMap { $0 }.map { $0.count }.max() ?? 1, String(sites).count) + 1
        result.append(NSAttributedString(string: pad("", nameWidth) + (1...max(sites, 1)).map { right(String($0), cellWidth) }.joined() + "\n", attributes: plain))
        for (taxon, row) in sample.rows.enumerated() {
            result.append(NSAttributedString(string: pad(taxon < sample.taxa.count ? sample.taxa[taxon] : "", nameWidth), attributes: plain))
            var residue = 0
            for cell in row {
                var attributes = plain
                if cell != "-" {
                    if taxon < certainty.residues.count, residue < certainty.residues[taxon].count {
                        attributes[.backgroundColor] = color(ofCertainty: certainty.residues[taxon][residue])
                        attributes[.foregroundColor] = textColor(onCertainty: certainty.residues[taxon][residue])
                    }
                    residue += 1
                }
                // (the color is under the residue and not under the space before it)
                result.append(NSAttributedString(string: String(repeating: " ", count: max(cellWidth - cell.count, 0)), attributes: plain))
                result.append(NSAttributedString(string: cell, attributes: attributes))
            }
            result.append(NSAttributedString(string: "\n", attributes: plain))
        }
        if !certainty.columns.isEmpty {
            result.append(NSAttributedString(string: "\nProbability of each column:\n" + certainty.columns.enumerated().map { "\(right(String($0.offset + 1), String(sites).count))  \(text($0.element))" }.joined(separator: "\n") + "\n", attributes: plain))
        }
        return result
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

    /// The papers to cite for the summaries.
    static let citations: [Citation] = [.alignmentUncertainty, .alignmentMetric]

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
        alert.accessoryView = Citation.accessory(AlignmentSetSummary.citations, introduction: "If you publish the alignment uncertainty plot or the mean alignment, cite:", below: accessory)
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
    /// What the colors of the alignment mean.
    let legendLabel = NSTextField(labelWithString: "")
    /// The certainty of the alignment that is shown.
    private(set) var certainty = AlignmentSummary.Certainty()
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
        ("name", "Alignment", 220), ("samples", "Samples", 80), ("different", "Different alignments", 150), ("inSet", "In the credible set", 130), ("best", "Most probable", 100), ("mean", "Mean alignment", 110), ("distance", "Its distance", 90)]
    private static let alignmentColumns: [(id: String, title: String, width: CGFloat)] = [
        ("rank", "Alignment", 90), ("samples", "Samples", 80), ("probability", "Probability", 100), ("cumulative", "Cumulative", 100), ("inSet", "In the credible set", 130), ("distance", "Mean distance", 110), ("mean", "Mean alignment", 110)]

    init(tool: AlignmentSetSummary) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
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
        textView.isRichText = true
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

        // the key of the colors: a patch for 0, 0.25, 0.5, 0.75 and 1
        let legend = NSMutableAttributedString(string: "The color of a residue shows how certain its place is, from 0 to 1:  ", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
        for step in 0...4 {
            let value = Double(step) / 4
            legend.append(NSAttributedString(string: " \(step == 0 ? "0" : step == 4 ? "1" : String(value)) ", attributes: [.backgroundColor: AlignmentSummary.color(ofCertainty: value), .foregroundColor: AlignmentSummary.textColor(onCertainty: value)]))
        }
        legendLabel.attributedStringValue = legend
        legendLabel.lineBreakMode = .byTruncatingTail
        legendLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        legendLabel.toolTip = "The certainty of a residue is the part of the samples that align it as this alignment does, taken over the other taxa."

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        guard let content = window?.contentView else { return }
        let margin: CGFloat = 14
        for view in [levelRow, noteLabel, variablesScroll, alignmentsScroll, alignmentLabel, textScroll, legendLabel, statusLabel] as [NSView] {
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
            textScroll.bottomAnchor.constraint(equalTo: legendLabel.topAnchor, constant: -6),
            legendLabel.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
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
        noteLabel.stringValue = "The credible set of an alignment variable has the most probable alignments that together have a probability of \(level)% or more. Alignments that differ only in the order in which their columns are written are counted as one. The mean alignment is the sampled alignment with the smallest mean distance to the samples."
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
            certainty = AlignmentSummary.Certainty()
            legendLabel.isHidden = true
            return
        }
        let row = alignmentsTable.selectedRow
        let entry = variable.entries[row]
        alignmentLabel.stringValue = "\(variable.listedName), alignment \(row + 1) of \(variable.entries.count): \(entry.count) of \(variable.used) samples (probability \(AlignmentSummary.text(entry.probability)))"
            + (entry.inSet ? ", in the credible set" : ", not in the credible set") + (variable.meanIndex == row ? ", the mean alignment" : "")
        certainty = variable.certainty(of: row)
        if let mean = certainty.mean { alignmentLabel.stringValue += ". Mean certainty of its residues: \(AlignmentSummary.text(mean))" }
        textView.textStorage?.setAttributedString(AlignmentSummary.coloredText(of: entry.sample, certainty: certainty))
        legendLabel.isHidden = false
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
            case "mean": return summary.meanIndex.map { String($0 + 1) } ?? ""
            case "distance": return summary.meanDistance.map { AlignmentSummary.text($0) } ?? ""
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
        case "distance": return entry.distance.map { AlignmentSummary.text($0) } ?? ""
        case "mean": return chosen?.meanIndex == row ? "Yes" : "No"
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
