//
//  AlignmentSet.swift
//  macgui
//
//  The Alignment Set Tool: collects the alignments an MCMC Tool samples for the alignment
//  variables of a model whose alignment changes during the chain (a variable with the
//  distribution dnPhyloTKF91 or dnPhyloPIP, with a move such as mvTKF91Alignment), and shows them.
//

import Cocoa

/// The alignments sampled for one alignment variable of a model: the text RevBayes wrote
/// (mnAlignment), for each run of the chain.
struct SampledAlignments: Codable, Equatable {

    /// The Rev name of the variable ("word[3]").
    var name: String
    /// The name of its data ("word_3"), if it has one.
    var label: String
    /// For each run: a line of titles (Iteration, then the taxa) and a line for each sample, with the row of each taxon.
    var runs: [String]
    /// The names of the states, if the states are numbers that have names (see DataMatrix.stateNames).
    /// They are those of the data upstream, and are not saved with the samples.
    var stateNames: [String]? = nil

    private enum CodingKeys: String, CodingKey { case name, label, runs }

    var listedName: String { return label.isEmpty || label == name ? name : "\(label) (\(name))" }

    /// One sampled alignment.
    struct Sample: Equatable {
        /// The run of the chain, from 1.
        var run: Int
        var iteration: Int
        var taxa: [String]
        /// The row of each taxon, state by state (a gap is "-").
        var rows: [[String]]

        var siteCount: Int { return rows.map { $0.count }.max() ?? 0 }

        /// The alignment as text to read: the numbers of the sites, then a row for each taxon.
        var text: String {
            guard !rows.isEmpty else { return "" }
            func pad(_ text: String, _ width: Int) -> String { return text + String(repeating: " ", count: max(width - text.count, 0)) }
            func right(_ text: String, _ width: Int) -> String { return String(repeating: " ", count: max(width - text.count, 0)) + text }
            let nameWidth = (taxa.map { $0.count }.max() ?? 0) + 2
            let cellWidth = max(rows.flatMap { $0 }.map { $0.count }.max() ?? 1, String(siteCount).count) + 1
            var lines = [pad("", nameWidth) + (1...max(siteCount, 1)).map { right(String($0), cellWidth) }.joined()]
            for (taxon, row) in zip(taxa, rows) {
                lines.append(pad(taxon, nameWidth) + row.map { right($0, cellWidth) }.joined())
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    /// The samples, run by run, in the order they were taken.
    func samples() -> [Sample] {
        var all: [Sample] = []
        for (index, text) in runs.enumerated() {
            var taxa: [String] = []
            var lines: [(iteration: Int, rows: [String])] = []
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 2 else { continue }
                if let iteration = Int(fields[0]) {
                    lines.append((iteration, Array(fields.dropFirst())))
                } else {
                    taxa = Array(fields.dropFirst())
                }
            }
            // States of more than one character (the numbers of NaturalNumbers) are written with spaces
            // between them. An alignment of one site has no space to show it: its rows then differ in length.
            // (The length of a row is its number of characters: one that can have several states,
            // written "(0,1)", is one of them.)
            let wide = lines.contains { $0.rows.contains { $0.contains(" ") }
                || Set($0.rows.map { SampledHistories.cells(of: $0, wide: false).count }).count > 1 }
            // (states that have names are shown by them, unless the numbers were asked for)
            let names = MatrixViewController.showsStateNumbers ? nil : stateNames
            for line in lines {
                var rows = line.rows.map { SampledHistories.cells(of: $0, wide: wide) }
                if let names = names { rows = rows.map { $0.map { DataMatrix.shown($0, names: names) } } }
                all.append(Sample(run: index + 1, iteration: line.iteration, taxa: taxa, rows: rows))
            }
        }
        return all
    }

    /// How many samples there are, without taking them apart.
    /// Whether there is a sample at all (the first is looked for, and no further).
    var hasSamples: Bool {
        for text in runs {
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                if let end = line.firstIndex(of: "\t"), Int(line[..<end]) != nil { return true }
            }
        }
        return false
    }

    /// The samples among lines of a file of alignments.
    static func samples(among lines: Substring) -> Int {
        var count = 0
        for line in lines.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            if let end = line.firstIndex(of: "\t"), Int(line[..<end]) != nil { count += 1 }
        }
        return count
    }

    var sampleCount: Int {
        var count = 0
        for text in runs {
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                if let end = line.firstIndex(of: "\t"), Int(line[..<end]) != nil { count += 1 }
            }
        }
        return count
    }
}

/// Files that are read while they are written: what is added to each is read when it is asked
/// for, whole lines only.
final class FollowedFiles {

    private let directory: URL
    /// The files of each monitor, once they are there, and how far each has been read.
    private var files: [String: [URL]] = [:]
    private var read: [URL: (offset: UInt64, text: String)] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    /// The text of the files of one monitor so far, of each run of the chain in turn, and whether
    /// anything was added since the last time.
    func texts(_ stem: String, _ ext: String) -> (texts: [String], grew: Bool) {
        let key = stem + "." + ext
        if files[key, default: []].isEmpty { files[key] = MCMC.runFiles(stem: stem, extension: ext, in: directory) }
        var grew = false
        var found: [String] = []
        for file in files[key] ?? [] {
            var state = read[file] ?? (0, "")
            if let handle = try? FileHandle(forReadingFrom: file) {
                if (try? handle.seek(toOffset: state.offset)) != nil, let data = try? handle.readToEnd(), let lastBreak = data.lastIndex(of: 0x0A) {
                    let whole = data[data.startIndex...lastBreak]
                    if let added = String(data: whole, encoding: .utf8) {
                        state.text += added
                        state.offset += UInt64(whole.count)
                        read[file] = state
                        grew = true
                    }
                }
                try? handle.close()
            }
            found.append(state.text)
        }
        return (found, grew)
    }
}

/// Follows the files of the sampled alignments of a run while its chain runs.
final class AlignmentReader {

    private let records: [HistoryRecord]
    private let followed: FollowedFiles

    init(directory: URL, records: [HistoryRecord]) {
        self.records = records
        followed = FollowedFiles(directory: directory)
    }

    /// Reads what was added to the files. Returns the alignments sampled so far, or nil if
    /// nothing was added since the last time.
    func poll() -> [SampledAlignments]? {
        var grew = false
        var found: [SampledAlignments] = []
        for record in records {
            let runs = followed.texts(record.stem, MCMC.alignmentSetExtension)
            grew = grew || runs.grew
            if !runs.texts.isEmpty { found.append(SampledAlignments(name: record.name, label: record.label, runs: runs.texts)) }
        }
        return grew ? found : nil
    }
}

extension Notification.Name {
    /// The alignments an Alignment Set holds were replaced.
    static let alignmentSetDidChange = Notification.Name("alignmentSetDidChange")
}

@objcMembers
class AlignmentSet: Connectable {

    /// The part of each run, from its start, that is burn-in: from 0 to 0.9.
    dynamic var burninFraction: Double = 0.1 {
        didSet { if burninFraction != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// An alignment is recorded every so many generations of the chain.
    dynamic var every: Int = HistorySet.everyOfANewTool {
        didSet { if every != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The sampled alignments of each alignment variable of the model, in the order of the model.
    private(set) var alignments: [SampledAlignments] = []

    /// Counts how often the alignments were replaced (a window that shows them watches this).
    dynamic private(set) var version: Int = 0

    /// Takes the alignments of a run, in place of those it held.
    func take(alignments: [SampledAlignments]) {
        let names = DataMatrix.stateNames(upstreamOf: self)
        let alignments = alignments.map { record -> SampledAlignments in var named = record; named.stateNames = names.isEmpty ? nil : names; return named }
        guard alignments != self.alignments else { return }
        self.alignments = alignments
        if alignments.isEmpty { counted = GrowingTexts(); packedTexts = [] }
        knownCount = nil
        version += 1
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        NotificationCenter.default.post(name: .alignmentSetDidChange, object: self)
    }

    /// The names of the states as they were when the tool was saved or copied. They are used
    /// only when no data is upstream of the tool: when it was pasted without the rest of its analysis.
    private var carriedStateNames: [String]?

    /// The names of the states are those of the data upstream as they are now (they can have
    /// been read after the samples were taken, or the document can have been opened since).
    func refreshStateNames() {
        var found = DataMatrix.stateNames(upstreamOf: self)
        // (a tool that was copied without the data it came from keeps the names it had)
        if found.isEmpty, let carried = carriedStateNames, !DataMatrix.tools(upstreamOf: self).contains(where: { $0 is DataTool }) { found = carried }
        let names: [String]? = found.isEmpty ? nil : found
        guard alignments.contains(where: { $0.stateNames != names }) else { return }
        // (the names are not saved with the samples: the document is as it was)
        alignments = alignments.map { record -> SampledAlignments in var named = record; named.stateNames = names; return named }
        version += 1
        NotificationCenter.default.post(name: .alignmentSetDidChange, object: self)
    }

    /// Empties the tool, as the start of a run does.
    func clear() {
        take(alignments: [])
    }

    /// The number of samples of the first variable (every variable has as many). As a chain
    /// runs the tool is given the same files again with lines added: only those are counted.
    var sampleCount: Int {
        if let known = knownCount { return known }
        let count = counted.read(alignments.first?.runs ?? [], empty: 0) { $0 + SampledAlignments.samples(among: $1) }.reduce(0, +)
        knownCount = count
        return count
    }
    private var counted = GrowingTexts<Int>()
    private var knownCount: Int?

    /// The MCMC Tool the alignments come from.
    var source: MCMC? {
        return analysis.arrows.first { $0.to === self && $0.from is MCMC }?.from as? MCMC
    }

    /// What the tool holds, in words.
    var holds: String {
        let samples = sampleCount
        return "\(samples) sampled \(samples == 1 ? "alignment" : "alignments") of \(alignments.count == 1 ? "1 variable" : "each of \(alignments.count) variables")"
    }

    /// The papers to cite for the models whose alignments are sampled.
    static let citations: [Citation] = [.tkf91, .tkf91Algorithm, .pip]

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Alignment Set Tool"
        alert.informativeText = "The MCMC Tool this tool is connected to records the alignment of each alignment variable of the model whose alignment is sampled (a variable with the distribution dnPhyloTKF91 or dnPhyloPIP), every so many generations. The first part of each run is burn-in: its samples are marked as burn-in in the window of the tool. The samples themselves are kept."
        if !alignments.isEmpty { alert.informativeText += "\n\nThe set holds \(holds)." }
        let everyLabel = NSTextField(labelWithString: "Record an alignment every:")
        everyLabel.frame = NSRect(x: 0, y: 35, width: 175, height: 17)
        everyLabel.alignment = .right
        let everyField = NSTextField(string: String(every))
        everyField.alignment = .right
        everyField.frame = NSRect(x: 180, y: 32, width: 60, height: 22)
        let everyUnit = NSTextField(labelWithString: "generations")
        everyUnit.frame = NSRect(x: 245, y: 35, width: 100, height: 17)
        let burninLabel = NSTextField(labelWithString: "Burn-in:")
        burninLabel.frame = NSRect(x: 0, y: 3, width: 175, height: 17)
        burninLabel.alignment = .right
        let burninField = NSTextField(string: TypedNumber.percent(burninFraction))
        burninField.alignment = .right
        burninField.frame = NSRect(x: 180, y: 0, width: 60, height: 22)
        let burninUnit = NSTextField(labelWithString: "% of each run")
        burninUnit.frame = NSRect(x: 245, y: 3, width: 100, height: 17)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 56))
        for view in [everyLabel, everyField, everyUnit, burninLabel, burninField, burninUnit] { accessory.addSubview(view) }
        alert.accessoryView = Citation.accessory(AlignmentSet.citations, introduction: "If you publish alignments that were sampled under one of these models, cite the paper of the model (and, for the TKF91 model on a tree, the paper of the algorithm):", below: accessory)
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            // (what is not a number leaves a setting as it was)
            if let typed = Int(everyField.stringValue.trimmingCharacters(in: .whitespaces)), typed >= 1 { self?.every = typed }
            if let typed = burninField.typedNumber { self?.burninFraction = min(max(typed / 100.0, 0.0), 0.9) }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    // MARK: Life cycle

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.alignmentset.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .sampledAlignments)]
        self.outlets = [Connector(type: .alignmentSummary)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // (a tool saved before there was a tool that summarizes the alignments has no outlet for it)
        if !outlets.contains(where: { $0.type == .alignmentSummary }) { outlets.append(Connector(type: .alignmentSummary)) }
        if aDecoder.containsValue(forKey: "burninFraction") { burninFraction = aDecoder.decodeDouble(forKey: "burninFraction") }
        if aDecoder.containsValue(forKey: "every") { every = max(aDecoder.decodeInteger(forKey: "every"), 1) }
        carriedStateNames = aDecoder.decodeObject(forKey: "stateNames") as? [String]
        // (in documents of before the texts were saved in pieces, all of it was saved as one piece, under "alignments")
        if let frame = aDecoder.decodeObject(forKey: "alignmentsFrame") as? Data, var saved = try? JSONDecoder().decode([SampledAlignments].self, from: frame),
           let pieces = aDecoder.decodeObject(forKey: "alignmentsPieces") as? [[Data]], pieces.count == saved.reduce(0, { $0 + $1.runs.count }) {
            let read = pieces.map { PackedText.read($0) }
            if !read.contains(where: { $0 == nil }) {
                var next = read.makeIterator()
                for index in saved.indices { saved[index].runs = saved[index].runs.map { _ in (next.next() ?? nil)?.text ?? "" } }
                alignments = saved
                packedTexts = read.compactMap { $0?.packed }
            }
        } else if let stored = aDecoder.decodeObject(forKey: "alignments") as? Data,
           let data = try? (stored as NSData).decompressed(using: .zlib) as Data,
           let saved = try? JSONDecoder().decode([SampledAlignments].self, from: data) {
            alignments = saved
        }
    }

    /// The texts as they are saved, each in its pieces: what was added to them since they were
    /// last saved is packed, and no more (see PackedText).
    private var packedTexts: [PackedText] = []
    private var savedPieces: (frame: Data, pieces: [[Data]])? {
        if alignments.isEmpty { return nil }
        let pieces = PackedText.pack(alignments.flatMap { $0.runs }, into: &packedTexts, budget: PackedText.budget)
        let empty = alignments.map { SampledAlignments(name: $0.name, label: $0.label, runs: $0.runs.map { _ in "" }) }
        // (the keys in one order every time, so that a document that did not change is saved the same)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let frame = try? encoder.encode(empty) else { return nil }
        return (frame, pieces)
    }

    /// How many bytes the alignments take as they are saved.
    var savedSize: Int { return savedPieces?.pieces.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } } ?? 0 }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(burninFraction, forKey: "burninFraction")
        coder.encode(every, forKey: "every")
        if let names = alignments.first(where: { $0.stateNames != nil })?.stateNames ?? carriedStateNames { coder.encode(names, forKey: "stateNames") }
        if let saved = savedPieces {
            coder.encode(saved.frame, forKey: "alignmentsFrame")
            coder.encode(saved.pieces, forKey: "alignmentsPieces")
        }
    }
}

// MARK: - The window

/// The viewer of an Alignment Set: a menu of the alignment variables, a chooser of the sample,
/// and the alignment of that sample. The alignment takes the rest of the window.
final class AlignmentSetWindowController: NSWindowController {

    let tool: AlignmentSet
    /// The variable whose sampled alignments are shown.
    let alignmentPopup = NSPopUpButton()
    let textView = NSTextView()
    let textScroll = NSScrollView()
    let slider = NSSlider()
    let stepper = NSStepper()
    let sampleLabel = NSTextField(labelWithString: "")
    let sizeLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var observers: [NSKeyValueObservation] = []

    /// The samples of the variable that is chosen.
    private(set) var samples: [SampledAlignments.Sample] = []
    /// The Rev name of the variable whose samples are shown.
    private var shownName: String?
    /// What the samples that are shown were read from.
    private var shownRecord: SampledAlignments?
    /// The place of each sample in its run, the number of samples of each run, and how many of
    /// the samples have the same alignment as each.
    private var places: [Int] = [], runSizes: [Int: Int] = [:], sameCounts: [Int] = []

    /// The samples of a variable, taken apart, with what is shown of each.
    private struct Read {
        var samples: [SampledAlignments.Sample]
        var places: [Int]
        var runSizes: [Int: Int]
        var sameCounts: [Int]

        init(_ record: SampledAlignments?) {
            let samples = record?.samples() ?? []
            self.samples = samples
            (places, runSizes) = HistorySet.places(ofRuns: samples.map { $0.run })
            var counts: [[[String]]: Int] = [:]
            let keys = samples.map { [$0.taxa] + $0.rows }
            for key in keys { counts[key, default: 0] += 1 }
            sameCounts = keys.map { counts[$0] ?? 1 }
        }
    }

    /// Long samples are taken apart here, not on the main thread.
    private let readQueue = DispatchQueue(label: "macgui.alignmentset.read", qos: .userInitiated)
    /// Counts what was asked to be shown; true while samples are being taken apart.
    private var asked = 0, isReading = false

    init(tool: AlignmentSet) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 300)
        super.init(window: window)
        buildContent()
        observers = [
            tool.observe(\AlignmentSet.version, options: [.new]) { [weak self] _, _ in self?.reload() },
            // (the burn-in changes only how the sample that is shown is marked)
            tool.observe(\AlignmentSet.burninFraction, options: [.new]) { [weak self] _, _ in
                guard let self = self else { return }
                self.show(sample: self.slider.integerValue)
            },
        ]
        reload()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("AlignmentSetWindowController is created in code")
    }

    private func buildContent() {
        alignmentPopup.target = self
        alignmentPopup.action = #selector(alignmentChosen(_:))
        alignmentPopup.toolTip = "The alignment variable whose sampled alignments are shown."
        alignmentPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        slider.minValue = 1
        slider.maxValue = 1
        slider.target = self
        slider.action = #selector(sampleChosen(_:))
        slider.isContinuous = true
        slider.toolTip = "The sample that is shown, from the first to the last."
        slider.setContentHuggingPriority(.init(1), for: .horizontal)
        stepper.minValue = 1
        stepper.maxValue = 1
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(sampleChosen(_:))
        sampleLabel.lineBreakMode = .byTruncatingTail
        sampleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let sampleRow = NSStackView(views: [NSTextField(labelWithString: "Alignment:"), alignmentPopup, NSTextField(labelWithString: "Sample:"), slider, stepper, sampleLabel])
        sampleRow.orientation = .horizontal
        sampleRow.distribution = .fill
        sampleRow.spacing = 8
        sampleRow.setCustomSpacing(18, after: alignmentPopup)
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.lineBreakMode = .byTruncatingTail
        sizeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        for view in [sampleRow, sizeLabel, textScroll, statusLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
            ])
        }
        NSLayoutConstraint.activate([
            sampleRow.topAnchor.constraint(equalTo: content.topAnchor, constant: margin),
            sizeLabel.topAnchor.constraint(equalTo: sampleRow.bottomAnchor, constant: 8),
            textScroll.topAnchor.constraint(equalTo: sizeLabel.bottomAnchor, constant: 8),
            textScroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            alignmentPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
    }

    /// Shows what the tool holds now: the menu lists its variables, and the one that was shown
    /// stays chosen if the tool still has it.
    func reload() {
        let chosen = shownName.flatMap { name in tool.alignments.firstIndex { $0.name == name } } ?? max(alignmentPopup.indexOfSelectedItem, 0)
        alignmentPopup.removeAllItems()
        for alignments in tool.alignments {
            alignmentPopup.menu?.addItem(NSMenuItem(title: alignments.listedName, action: nil, keyEquivalent: ""))
        }
        alignmentPopup.isEnabled = !tool.alignments.isEmpty
        if !tool.alignments.isEmpty { alignmentPopup.selectItem(at: min(chosen, tool.alignments.count - 1)) }
        statusLabel.stringValue = tool.alignments.isEmpty
            ? "No alignments have been sampled. Connect the tool to an MCMC Tool whose model has an alignment with the distribution dnPhyloTKF91 or dnPhyloPIP, and run the analysis."
            : "The set holds \(tool.holds)."
        showAlignment()
    }

    /// The names of the variables in the menu.
    var alignmentNames: [String] { return alignmentPopup.itemTitles }

    /// Chooses the variable whose alignments are shown, by its place in the menu (from 0).
    func choose(alignment index: Int) {
        guard index >= 0, index < alignmentPopup.numberOfItems else { return }
        alignmentPopup.selectItem(at: index)
        showAlignment()
    }

    @objc func alignmentChosen(_ sender: Any?) {
        showAlignment()
    }

    /// The variable that is chosen: its samples are read, and the last of them is shown. As a chain
    /// runs, samples are added: someone who is looking at an earlier sample of the same variable stays on it.
    /// (Samples that are long are taken apart in the background; what was shown stays until they are.)
    private func showAlignment() {
        let row = alignmentPopup.indexOfSelectedItem
        let record = row >= 0 && row < tool.alignments.count ? tool.alignments[row] : nil
        asked += 1
        if record == shownRecord, record != nil { return }   // nothing new of this variable
        let size = record?.runs.reduce(0) { $0 + $1.utf8.count } ?? 0
        if size <= HistorySet.mostReadAtOnce {
            take(Read(record), of: record)
            return
        }
        if record?.name != shownName { sizeLabel.stringValue = "Reading the samples…" }
        guard !isReading else { return }   // (what is asked meanwhile is read when this is done)
        isReading = true
        let request = asked
        readQueue.async { [weak self] in
            let read = Read(record)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isReading = false
                if request == self.asked { self.take(read, of: record) } else { self.showAlignment() }
            }
        }
    }

    /// Shows samples that were taken apart.
    private func take(_ read: Read, of record: SampledAlignments?) {
        let name = record?.name
        let stays = name != nil && name == shownName && !samples.isEmpty && slider.integerValue < samples.count
        let shown = slider.integerValue
        shownName = name
        shownRecord = record
        samples = read.samples
        (places, runSizes, sameCounts) = (read.places, read.runSizes, read.sameCounts)
        let count = max(samples.count, 1)
        slider.maxValue = Double(count)
        stepper.maxValue = Double(count)
        slider.isEnabled = samples.count > 1
        stepper.isEnabled = samples.count > 1
        show(sample: stays ? shown : samples.count)
    }

    /// Shows one sample of the variable that is chosen (counted from 1).
    func show(sample number: Int) {
        guard !samples.isEmpty else {
            slider.integerValue = 1
            stepper.integerValue = 1
            sampleLabel.stringValue = ""
            sizeLabel.stringValue = ""
            textView.string = ""
            return
        }
        let index = min(max(number, 1), samples.count) - 1
        slider.integerValue = index + 1
        stepper.integerValue = index + 1
        let sample = samples[index]
        let isBurnin = places[index] < HistorySet.burninCount(of: runSizes[sample.run] ?? 0, fraction: tool.burninFraction)
        let runs = runSizes.count
        sampleLabel.stringValue = "\(index + 1) of \(samples.count): generation \(sample.iteration)" + (runs > 1 ? " of run \(sample.run)" : "") + (isBurnin ? " (burn-in)" : "")
        // how many of the samples have this same alignment
        let same = sameCounts[index]
        sizeLabel.stringValue = "\(sample.taxa.count) \(sample.taxa.count == 1 ? "taxon" : "taxa"), \(sample.siteCount) \(sample.siteCount == 1 ? "site" : "sites"). "
            + (same == 1 ? "No other sample has this alignment." : "\(same) of the \(samples.count) samples have this alignment.")
        textView.string = sample.text
        textView.scroll(.zero)
    }

    @objc func sampleChosen(_ sender: NSControl) {
        show(sample: sender.integerValue)
    }
}
