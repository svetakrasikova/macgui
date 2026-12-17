//
//  HistorySetSummary.swift
//  macgui
//
//  The Stochastic Mapping Summary Tool: summarizes, in numbers, the stochastic mappings held by
//  the Stochastic Mapping Tool it is connected to.
//
//  What can be summarized depends on the alignment. When the alignment is sampled (the TKF91
//  model), a site of one mapping is not the same site of another: the mappings are summarized
//  over all sites of one alignment, or over all alignments. When the alignment of a variable is
//  the same in every mapping, the mappings of one site can be summarized too.
//

import Cocoa

/// A summary of stochastic mappings, in numbers.
struct MappingSummary: Equatable {

    /// What is summarized: the mappings of every alignment together, or those of one (by its place, from 0).
    enum Scope: Equatable {
        case all
        case alignment(Int)
    }

    /// The numbers of one kind of event in a mapping, over the mappings.
    struct Statistic: Equatable {
        var name: String
        var mean: Double
        /// The standard deviation (not a number, if there is one mapping).
        var sd: Double
        var median: Double
        /// The 2.5% and 97.5% points of the numbers.
        var lower: Double
        var upper: Double
        var least: Int
        var most: Int
    }

    /// One change (a substitution from a state to another, the insertion or the deletion of a state).
    struct Change: Equatable {
        /// "a→c", "+d", "−b".
        var change: String
        var kind: SampledHistories.Event.Kind
        /// The mean number of the change in a mapping.
        var mean: Double
        /// The share of the mappings that have the change at least once.
        var share: Double
    }

    /// A share of the mappings, by name.
    struct Share: Equatable {
        var name: String
        var share: Double
    }

    var scope: Scope = .all
    /// How many alignments the numbers are of.
    var alignments = 0
    /// How many mappings are summarized: the samples after the burn-in of each run. (For all
    /// alignments, a mapping here is the mappings of one sample, one of each alignment.)
    var mappings = 0
    /// How many samples were left out as burn-in.
    var burnin = 0
    var statistics: [Statistic] = []
    /// The changes, from the one with the largest mean number.
    var changes: [Change] = []
    /// For one alignment: the number of its sites, if it is one and the same alignment in every
    /// mapping that is summarized. Nil if the alignment differs among them (or was not recorded).
    var fixedSites: Int?
    /// The site that is summarized (from 1). Nil if all sites are.
    var site: Int?
    /// For one site: the state the history has at the site where it starts, or that the site was
    /// inserted later, with the share of the mappings.
    var beginnings: [Share] = []
    /// For one site: the share of the mappings with no substitution at the site, with one, and so on.
    var substitutionNumbers: [Share] = []

    static let insertions = "Insertions", deletions = "Deletions", substitutions = "Substitutions", allEvents = "All events"
    static let sites = "Sites of the alignment"
    static let insertedLater = "inserted later"

    /// A number of the summary, as it is shown.
    /// (Four figures; a number of 10,000 or more is written out, and not with an exponent.)
    static func text(_ value: Double) -> String {
        if value.isNaN { return "–" }
        return abs(value) >= 9999.5 ? String(format: "%.0f", value) : String(format: "%.4g", value)
    }

    static func percent(_ share: Double) -> String {
        return String(format: "%.1f%%", share * 100.0)
    }

    /// The point of sorted numbers below which a share of them lies (between two of them, in proportion).
    static func quantile(_ sorted: [Double], _ share: Double) -> Double {
        guard let first = sorted.first else { return .nan }
        if sorted.count == 1 { return first }
        let place = min(max(share, 0.0), 1.0) * Double(sorted.count - 1)
        let below = Int(place.rounded(.down)), above = min(below + 1, sorted.count - 1)
        return sorted[below] + (sorted[above] - sorted[below]) * (place - Double(below))
    }

    static func statistic(_ name: String, _ numbers: [Int]) -> Statistic {
        let values = numbers.map(Double.init).sorted()
        let count = Double(values.count)
        let mean = values.isEmpty ? Double.nan : values.reduce(0, +) / count
        let sd = values.count < 2 ? Double.nan : (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (count - 1)).squareRoot()
        return Statistic(name: name, mean: mean, sd: sd, median: quantile(values, 0.5), lower: quantile(values, 0.025), upper: quantile(values, 0.975),
                         least: numbers.min() ?? 0, most: numbers.max() ?? 0)
    }

    /// The change of an event, as it is listed.
    static func change(of event: SampledHistories.Event) -> String? {
        switch event.kind {
        case .substitution: return "\(event.from)\u{2192}\(event.to)"
        case .insertion: return "+\(event.to)"
        case .deletion: return "\u{2212}\(event.from)"
        case .start: return nil
        }
    }
}

/// Makes summaries of the mappings of a Stochastic Mapping Tool as it held them at one time.
/// The samples of the alignment that was summarized last are kept as they were taken apart, so
/// that a second summary of the same alignment (of another site) takes little time. Of all
/// alignments together only the summary is kept: their samples, taken apart, would fill the
/// memory of a model with hundreds of alignments. (It is used from one thread at a time.)
final class MappingSummarizer {

    let histories: [SampledHistories]
    let burninFraction: Double
    private var kept: [Int: (used: [SampledHistories.Sample], burnin: Int)] = [:]
    private var summaryOfAll: MappingSummary?

    init(histories: [SampledHistories], burninFraction: Double) {
        self.histories = histories
        self.burninFraction = burninFraction
    }

    /// The samples of one alignment after the burn-in of each run, and how many were left out.
    /// (They are kept, in place of those of another alignment, unless `keeping` is false.)
    func samples(of index: Int, keeping: Bool = true) -> (used: [SampledHistories.Sample], burnin: Int) {
        if let known = kept[index] { return known }
        guard index >= 0, index < histories.count else { return ([], 0) }
        let all = histories[index].samples()
        var used: [SampledHistories.Sample] = [], burnin = 0
        for run in Set(all.map { $0.run }).sorted() {
            let ofRun = all.filter { $0.run == run }
            let left = HistorySet.burninCount(of: ofRun.count, fraction: burninFraction)
            burnin += left
            used.append(contentsOf: ofRun.dropFirst(left))
        }
        if keeping { kept = [index: (used, burnin)] }
        return (used, burnin)
    }

    /// The number of sites of an alignment, if it is the same alignment in every sample that is used.
    func fixedSites(of index: Int) -> Int? {
        let used = samples(of: index).used
        guard let first = used.first, !first.rows.isEmpty else { return nil }
        for sample in used.dropFirst() where sample.rows != first.rows || sample.taxa != first.taxa { return nil }
        // (the columns of a history are numbered in the alignment of that history, which has a
        // column more wherever a link stands in the place of a deleted link: a site is the same
        // site in every mapping only if no mapping has such a column)
        for sample in used where !sample.alignmentHasTheColumnsOfTheHistory { return nil }
        return first.rows.map { $0.count }.max()
    }

    /// The summary of the mappings of all alignments, of one alignment, or of one site of one
    /// alignment. (A site is summarized only if the alignment is the same in every mapping: if
    /// it is not, the summary is of all sites, and its `site` is nil.)
    func summary(scope: MappingSummary.Scope, site: Int? = nil) -> MappingSummary {
        if scope == .all, let known = summaryOfAll { return known }
        var summary = MappingSummary()
        summary.scope = scope
        var indexes = Array(histories.indices)
        if case .alignment(let index) = scope {
            guard index >= 0, index < histories.count else { return summary }
            indexes = [index]
            summary.fixedSites = fixedSites(of: index)
            // (a site before the first is the first, and one past the last is the last)
            if let wanted = site, let count = summary.fixedSites, count >= 1 { summary.site = min(max(wanted, 1), count) }
        }
        summary.alignments = indexes.count
        guard !indexes.isEmpty else { return summary }

        // What is counted of one mapping (for all alignments: of the mappings of one sample, added up).
        struct Counted {
            var insertions = 0, deletions = 0, substitutions = 0, sites = 0
            var hasSites = true
            var changes: [String: Int] = [:]
            var beginning: String?
        }
        struct Key: Hashable { var run: Int; var iteration: Int }
        var counted: [Key: Counted] = [:]
        var order: [Key] = []
        var kinds: [String: SampledHistories.Event.Kind] = [:]
        var burnin = 0
        for (place, index) in indexes.enumerated() {
            let (used, left) = samples(of: index, keeping: scope != .all)
            burnin = max(burnin, left)
            var present = Set<Key>()
            for sample in used {
                let key = Key(run: sample.run, iteration: sample.iteration)
                // (the first alignment says which samples there are; one that another alignment lacks is dropped below)
                if place == 0 { order.append(key); counted[key] = Counted() }
                guard var counts = counted[key] else { continue }
                present.insert(key)
                for event in sample.events {
                    if let wanted = summary.site {
                        guard event.column == wanted else { continue }
                        if event.kind == .start { counts.beginning = event.to }
                    }
                    switch event.kind {
                    case .insertion: counts.insertions += 1
                    case .deletion: counts.deletions += 1
                    case .substitution: counts.substitutions += 1
                    case .start: break
                    }
                    if let change = MappingSummary.change(of: event) {
                        counts.changes[change, default: 0] += 1
                        kinds[change] = event.kind
                    }
                }
                if sample.rows.isEmpty { counts.hasSites = false } else { counts.sites += sample.columnCount }
                counted[key] = counts
            }
            if place > 0 {
                order.removeAll { !present.contains($0) }
                for key in counted.keys where !present.contains(key) { counted[key] = nil }
            }
        }
        let mappings = order.compactMap { counted[$0] }
        summary.mappings = mappings.count
        summary.burnin = burnin
        defer { if scope == .all { summaryOfAll = summary } }
        guard !mappings.isEmpty else { return summary }

        summary.statistics = [
            MappingSummary.statistic(MappingSummary.insertions, mappings.map { $0.insertions }),
            MappingSummary.statistic(MappingSummary.deletions, mappings.map { $0.deletions }),
            MappingSummary.statistic(MappingSummary.substitutions, mappings.map { $0.substitutions }),
            MappingSummary.statistic(MappingSummary.allEvents, mappings.map { $0.insertions + $0.deletions + $0.substitutions }),
        ]
        if summary.site == nil, mappings.allSatisfy({ $0.hasSites }) {
            summary.statistics.append(MappingSummary.statistic(MappingSummary.sites, mappings.map { $0.sites }))
        }
        let count = Double(mappings.count)
        var totals: [String: (number: Int, mappings: Int)] = [:]
        for mapping in mappings {
            for (change, number) in mapping.changes {
                let known = totals[change] ?? (0, 0)
                totals[change] = (known.number + number, known.mappings + 1)
            }
        }
        summary.changes = totals.map { MappingSummary.Change(change: $0.key, kind: kinds[$0.key] ?? .substitution, mean: Double($0.value.number) / count, share: Double($0.value.mappings) / count) }
            .sorted { $0.mean != $1.mean ? $0.mean > $1.mean : $0.change.localizedStandardCompare($1.change) == .orderedAscending }
        if summary.site != nil {
            var beginnings: [String: Int] = [:]
            var numbers: [Int: Int] = [:]
            for mapping in mappings {
                beginnings[mapping.beginning ?? MappingSummary.insertedLater, default: 0] += 1
                numbers[mapping.substitutions, default: 0] += 1
            }
            summary.beginnings = beginnings.map { MappingSummary.Share(name: $0.key, share: Double($0.value) / count) }
                .sorted { $0.share != $1.share ? $0.share > $1.share : $0.name < $1.name }
            summary.substitutionNumbers = numbers.keys.sorted().map { MappingSummary.Share(name: String($0), share: Double(numbers[$0] ?? 0) / count) }
        }
        return summary
    }
}

@objcMembers
class HistorySetSummary: Connectable {

    /// The Stochastic Mapping Tool whose mappings are summarized.
    var source: HistorySet? {
        return analysis.arrows.first { $0.to === self && $0.from is HistorySet }?.from as? HistorySet
    }

    /// Whether there are mappings to summarize.
    var hasMappings: Bool { return !(source?.histories.isEmpty ?? true) }

    var burninDescription: String {
        guard let source = source else { return "No Stochastic Mapping Tool is connected." }
        return String(format: "Burn-in: %.0f%% of each run, set in the Stochastic Mapping Tool.", source.burninFraction * 100)
    }

    /// What the tool is (the information button): it has no settings of its own.
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Stochastic Mapping Summary Tool"
        alert.informativeText = "The tool summarizes, in numbers, the stochastic mappings of the Stochastic Mapping Tool it is connected to: the numbers of insertions, deletions and substitutions in a mapping, and the changes. The summary is shown by the magnifying glass on the tool. The tool has no settings of its own.\n\n" + burninDescription
        alert.accessoryView = Citation.accessory(HistorySet.citations, introduction: "If you publish stochastic mappings, cite:")
        alert.addButton(withTitle: "OK")
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.historysetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .historySummary)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }
}

// MARK: - The window

/// The window of a Stochastic Mapping Summary Tool: a menu of what is summarized (all alignments,
/// or one), a chooser of all sites or one site, and two tables of numbers: the numbers of events
/// in a mapping, and the changes.
final class HistorySetSummaryWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    /// Whether a summary is made off the main thread (a test makes it at once).
    static var summarizesInBackground = true

    let tool: HistorySetSummary
    let scopePopup = NSPopUpButton()
    let sitesPopup = NSPopUpButton()
    let siteField = NSTextField(string: "1")
    let siteStepper = NSStepper()
    let siteCountLabel = NSTextField(labelWithString: "")
    /// What is summarized, and why one site can or cannot be.
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let statisticsTable = NSTableView()
    let changesTable = NSTableView()
    /// For one site: how the site begins and how many substitutions it has.
    let siteLabel = NSTextField(wrappingLabelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    private let statisticsScroll = NSScrollView()
    private let changesScroll = NSScrollView()

    /// The summary that is shown.
    private(set) var summary = MappingSummary()
    private var summarizer: MappingSummarizer?
    private var summarizerVersion = -1
    private let queue = DispatchQueue(label: "mapping summary", qos: .userInitiated)
    private var request = 0
    /// True while a summary is being made in the background: one is made at a time, and what
    /// is asked for meanwhile is made when it is done (only the last that was asked for).
    private var isSummarizing = false
    private var observers: [NSObjectProtocol] = []
    /// The Rev name of the alignment that is chosen (nil: all alignments).
    private var chosenName: String?
    private var site = 1

    private static let statisticColumns: [(id: String, title: String, width: CGFloat)] = [
        ("name", "In a mapping", 170), ("mean", "Mean", 80), ("sd", "SD", 80), ("median", "Median", 80), ("interval", "95% interval", 130), ("least", "Least", 60), ("most", "Most", 60)]
    private static let changeColumns: [(id: String, title: String, width: CGFloat)] = [
        ("change", "Change", 150), ("kind", "Kind", 110), ("mean", "Mean number in a mapping", 190), ("share", "Mappings with the change", 180)]

    init(tool: HistorySetSummary) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 400)
        super.init(window: window)
        buildContent()
        // (the mappings change as a chain runs, the burn-in when it is set, the source when an arrow is drawn)
        for name in [Notification.Name.historySetDidChange, .didUpdateDocument] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if Thread.isMainThread { self?.sourceMayHaveChanged() } else { DispatchQueue.main.async { self?.sourceMayHaveChanged() } }
            })
        }
        reload()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("HistorySetSummaryWindowController is created in code")
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Makes the summary again if the mappings, the burn-in or the tool they come from changed.
    /// (A window that is not on screen is brought up to date when it is shown.)
    private func sourceMayHaveChanged() {
        guard window?.isVisible ?? false || !HistorySetSummaryWindowController.summarizesInBackground else { return }
        let source = tool.source
        if source !== shownSource || (source?.version ?? -1) != summarizerVersion || (source?.burninFraction ?? 0) != shownBurnin {
            reload()
        }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        reload()
    }

    private weak var shownSource: HistorySet?
    private var shownBurnin = -1.0

    private func table(_ table: NSTableView, in scroll: NSScrollView, columns: [(id: String, title: String, width: CGFloat)]) {
        for (index, column) in columns.enumerated() {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.minWidth = 50
            if index > 0, column.id != "kind" { tableColumn.headerCell.alignment = .right }
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsColumnReordering = false
        table.selectionHighlightStyle = .none
        table.rowHeight = 20
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
    }

    private func buildContent() {
        scopePopup.target = self
        scopePopup.action = #selector(scopeChosen(_:))
        scopePopup.toolTip = "The mappings that are summarized: those of every alignment together, or those of one alignment."
        scopePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sitesPopup.addItems(withTitles: ["All sites", "One site"])
        sitesPopup.target = self
        sitesPopup.action = #selector(sitesChosen(_:))
        sitesPopup.autoenablesItems = false
        siteField.alignment = .right
        siteField.delegate = self
        siteField.target = self
        siteField.action = #selector(siteTyped(_:))
        siteField.widthAnchor.constraint(equalToConstant: 52).isActive = true
        siteStepper.minValue = 1
        siteStepper.maxValue = 1
        siteStepper.increment = 1
        siteStepper.valueWraps = false
        siteStepper.target = self
        siteStepper.action = #selector(siteStepped(_:))
        siteCountLabel.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let chooserRow = NSStackView(views: [NSTextField(labelWithString: "Summarize:"), scopePopup, NSTextField(labelWithString: "Sites:"), sitesPopup, siteField, siteStepper, siteCountLabel, spacer])
        chooserRow.orientation = .horizontal
        chooserRow.distribution = .fill
        chooserRow.spacing = 8
        chooserRow.setCustomSpacing(18, after: scopePopup)

        noteLabel.textColor = .secondaryLabelColor
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        siteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        table(statisticsTable, in: statisticsScroll, columns: HistorySetSummaryWindowController.statisticColumns)
        table(changesTable, in: changesScroll, columns: HistorySetSummaryWindowController.changeColumns)

        guard let content = window?.contentView else { return }
        let margin: CGFloat = 14
        for view in [chooserRow, noteLabel, statisticsScroll, siteLabel, changesScroll, statusLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
            ])
        }
        NSLayoutConstraint.activate([
            chooserRow.topAnchor.constraint(equalTo: content.topAnchor, constant: margin),
            noteLabel.topAnchor.constraint(equalTo: chooserRow.bottomAnchor, constant: 8),
            statisticsScroll.topAnchor.constraint(equalTo: noteLabel.bottomAnchor, constant: 8),
            // (five rows and the titles)
            statisticsScroll.heightAnchor.constraint(equalToConstant: 5 * 22 + 30),
            siteLabel.topAnchor.constraint(equalTo: statisticsScroll.bottomAnchor, constant: 8),
            changesScroll.topAnchor.constraint(equalTo: siteLabel.bottomAnchor, constant: 8),
            changesScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            changesScroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            scopePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
    }

    // MARK: What is chosen

    /// The names in the menu of what is summarized.
    var scopeNames: [String] { return scopePopup.itemTitles }

    /// What is chosen in the menu.
    var scope: MappingSummary.Scope {
        let histories = tool.source?.histories ?? []
        if let name = chosenName, let index = histories.firstIndex(where: { $0.name == name }) { return .alignment(index) }
        return histories.count == 1 ? .alignment(0) : .all
    }

    /// Whether one site is asked for.
    var wantsOneSite: Bool { return sitesPopup.indexOfSelectedItem == 1 }

    /// Chooses what is summarized: all alignments, or one (by its place among the alignments, from 0).
    func choose(_ scope: MappingSummary.Scope) {
        let histories = tool.source?.histories ?? []
        if case .alignment(let index) = scope, index >= 0, index < histories.count { chosenName = histories[index].name } else { chosenName = nil }
        reload()
    }

    /// Chooses all sites (nil) or one site.
    func choose(site wanted: Int?) {
        if let wanted = wanted {
            site = max(wanted, 1)
            sitesPopup.selectItem(at: 1)
        } else {
            sitesPopup.selectItem(at: 0)
        }
        summarize()
    }

    @objc func scopeChosen(_ sender: Any?) {
        let histories = tool.source?.histories ?? []
        // (with more than one alignment, the first item is that of all of them)
        let index = scopePopup.indexOfSelectedItem - (histories.count > 1 ? 1 : 0)
        chosenName = index >= 0 && index < histories.count ? histories[index].name : nil
        summarize()
    }

    @objc func sitesChosen(_ sender: Any?) {
        summarize()
    }

    @objc func siteTyped(_ sender: Any?) {
        if let typed = Int(siteField.stringValue.trimmingCharacters(in: .whitespaces)), typed >= 1 { site = typed }
        summarize()
    }

    @objc func siteStepped(_ sender: Any?) {
        site = max(siteStepper.integerValue, 1)
        summarize()
    }

    // MARK: The summary

    /// Lists what the Stochastic Mapping Tool holds now, and summarizes it.
    func reload() {
        let histories = tool.source?.histories ?? []
        scopePopup.removeAllItems()
        if histories.count > 1 { scopePopup.menu?.addItem(NSMenuItem(title: "All \(histories.count) alignments", action: nil, keyEquivalent: "")) }
        for alignment in histories { scopePopup.menu?.addItem(NSMenuItem(title: alignment.listedName, action: nil, keyEquivalent: "")) }
        if let name = chosenName, let index = histories.firstIndex(where: { $0.name == name }) {
            scopePopup.selectItem(at: index + (histories.count > 1 ? 1 : 0))
        } else {
            chosenName = nil
            if !histories.isEmpty { scopePopup.selectItem(at: 0) }
        }
        scopePopup.isEnabled = !histories.isEmpty
        summarize()
    }

    /// Makes the summary of what is chosen and shows it. (Off the main thread, unless a test asks otherwise:
    /// the mappings of many alignments take a while to take apart.)
    private func summarize() {
        let source = tool.source
        let version = source?.version ?? -1, burnin = source?.burninFraction ?? 0
        if summarizer == nil || shownSource !== source || summarizerVersion != version || shownBurnin != burnin {
            summarizer = MappingSummarizer(histories: source?.histories ?? [], burninFraction: burnin)
            shownSource = source
            summarizerVersion = version
            shownBurnin = burnin
        }
        guard let summarizer = summarizer else { return }
        let scope = self.scope, wanted = wantsOneSite ? site : nil
        request += 1
        let asked = request
        if HistorySetSummaryWindowController.summarizesInBackground {
            statusLabel.stringValue = summarizer.histories.isEmpty ? "" : "Summarizing…"
            guard !isSummarizing else { return }
            isSummarizing = true
            queue.async { [weak self] in
                let made = summarizer.summary(scope: scope, site: wanted)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isSummarizing = false
                    if self.request == asked { self.show(made) } else { self.summarize() }
                }
            }
        } else {
            show(queue.sync { summarizer.summary(scope: scope, site: wanted) })
        }
    }

    private func show(_ made: MappingSummary) {
        summary = made
        let source = tool.source
        let histories = source?.histories ?? []
        // one site can be chosen for one alignment that is the same in every mapping
        let canChooseSite = made.fixedSites != nil
        sitesPopup.item(at: 1)?.isEnabled = canChooseSite
        if !canChooseSite { sitesPopup.selectItem(at: 0) }
        sitesPopup.isEnabled = !histories.isEmpty
        let oneSite = made.site != nil
        if let shown = made.site { site = shown }
        siteField.isHidden = !oneSite
        siteStepper.isHidden = !oneSite
        siteCountLabel.isHidden = !oneSite
        if let count = made.fixedSites {
            siteStepper.maxValue = Double(count)
            siteCountLabel.stringValue = "of \(count) \(count == 1 ? "site" : "sites")"
        }
        siteField.stringValue = String(site)
        siteStepper.integerValue = site

        let mappings = "\(made.mappings) \(made.mappings == 1 ? "mapping" : "mappings")"
        if histories.isEmpty {
            noteLabel.stringValue = source == nil
                ? "No Stochastic Mapping Tool is connected to the tool."
                : "The Stochastic Mapping Tool holds no mappings. Run the analysis to sample them."
        } else if case .all = made.scope {
            noteLabel.stringValue = "The numbers are of the mappings of all \(made.alignments) alignments together: for each sample, the events of its mapping of every alignment are added up. To summarize one site, choose one alignment."
        } else if let count = made.fixedSites {
            noteLabel.stringValue = "The alignment is the same in \(made.mappings == 1 ? "the one mapping" : "all " + mappings) (\(count) \(count == 1 ? "site" : "sites")), so the mappings of one site can be summarized too."
        } else {
            noteLabel.stringValue = "The alignment differs among the mappings, so a site of one mapping is not the same site of another. The mappings are summarized over all sites."
        }
        if oneSite {
            func list(_ shares: [MappingSummary.Share]) -> String {
                return shares.map { "\($0.name) (\(MappingSummary.percent($0.share)))" }.joined(separator: ", ")
            }
            siteLabel.stringValue = "State of site \(site) at the history origin: \(list(made.beginnings)).\nNumber of substitutions at the site: \(list(made.substitutionNumbers))."
        } else {
            siteLabel.stringValue = ""
        }
        statisticsTable.tableColumns.first?.title = oneSite ? "At site \(site), in a mapping" : "In a mapping"
        statisticsTable.headerView?.needsDisplay = true
        statisticsTable.reloadData()
        changesTable.reloadData()
        if histories.isEmpty {
            statusLabel.stringValue = ""
        } else {
            statusLabel.stringValue = "\(mappings) summarized" + (made.burnin > 0 ? "; \(made.burnin) left out as burn-in" : "") + ". " + tool.burninDescription
        }
    }

    // MARK: The tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === statisticsTable ? summary.statistics.count : summary.changes.count
    }

    /// The text of a cell of one of the tables.
    func text(in tableView: NSTableView, column: String, row: Int) -> String {
        if tableView === statisticsTable {
            guard row >= 0, row < summary.statistics.count else { return "" }
            let statistic = summary.statistics[row]
            switch column {
            case "name": return statistic.name
            case "mean": return MappingSummary.text(statistic.mean)
            case "sd": return MappingSummary.text(statistic.sd)
            case "median": return MappingSummary.text(statistic.median)
            case "interval": return "\(MappingSummary.text(statistic.lower)) to \(MappingSummary.text(statistic.upper))"
            case "least": return String(statistic.least)
            case "most": return String(statistic.most)
            default: return ""
            }
        }
        guard row >= 0, row < summary.changes.count else { return "" }
        let change = summary.changes[row]
        switch column {
        case "change": return change.change
        case "kind": return change.kind.rawValue
        case "mean": return MappingSummary.text(change.mean)
        case "share": return MappingSummary.percent(change.share)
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
        let isFirst = tableView.tableColumns.first === column || column.identifier.rawValue == "kind"
        cell.alignment = isFirst ? .left : .right
        cell.font = isFirst ? NSFont.systemFont(ofSize: NSFont.systemFontSize) : NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        cell.stringValue = text(in: tableView, column: column.identifier.rawValue, row: row)
        return cell
    }
}
