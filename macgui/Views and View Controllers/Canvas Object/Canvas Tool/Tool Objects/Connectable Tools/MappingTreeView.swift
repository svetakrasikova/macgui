//
//  MappingTreeView.swift
//  macgui
//
//  A stochastic mapping drawn on its tree, for the window of the Stochastic Mapping Tool. For one
//  site of the alignment the branches have the color of the state of the site, with a mark at each
//  insertion, deletion and substitution of the site. For all sites there is a mark at every event.
//
//  The branches below a node are always drawn in the same order (the one with fewer tips first, and
//  of two with as many tips the one that has the taxon that is earlier in the alignment), so that
//  the tree of one sample is drawn as much like the tree of the next as it can be.
//

import Cocoa

/// A mapping laid out on its tree: where each branch is, and what of the mapping is on it.
struct MappedTree: Equatable {

    /// What is shown of the mapping.
    enum Selection: Equatable {
        /// Every event of every residue.
        case all
        /// The residue of one site (character) of the alignment, counted from 1.
        case site(Int)
        /// The residues that are in no site of the alignment: they were deleted on the way to every tip.
        case unaligned
    }

    /// An event on a branch.
    struct Mark: Equatable {
        var kind: SampledHistories.Event.Kind
        /// The distance from the upper end of the branch.
        var time: Double
        /// The site of the alignment the residue is in, if it is in one.
        var column: Int?
        var from: String
        var to: String

        /// What the event did, in a few characters: "3→7" for a substitution, "+7" for an insertion, "−3" for a deletion.
        var change: String {
            switch kind {
            case .substitution: return "\(from)\u{2192}\(to)"
            case .insertion: return "+\(to)"
            case .deletion: return "\u{2212}\(from)"
            case .start: return to
            }
        }
    }

    /// A part of a branch over which the site has one state (nil: there is no residue).
    struct Stretch: Equatable {
        var from: Double
        var to: Double
        var state: String?
    }

    struct Branch: Equatable {
        /// The index of the node below the branch.
        var node: Int
        var parent: Int?
        /// The name of the taxon, for a tip.
        var name = ""
        var isTip = false
        /// The distance of the upper end of the branch from the root.
        var top = 0.0
        var length = 0.0
        /// The row the branch is drawn in: the tips are in rows 0, 1, 2, ..., a node above them in the middle of its branches.
        var row = 0.0
        /// Whether the branch is below the node the history starts at. The others have no events.
        var isInHistory = false
        /// For one site: the states of the site along the branch.
        var stretches: [Stretch] = []
        /// For one site: the state at the lower end of the branch (nil: no residue).
        var endState: String?
        var marks: [Mark] = []
        /// For a tip: what the alignment has for the taxon (the state of the site, or the whole row). Nil if the taxon has no sequence.
        var tipText: String?
    }

    /// The branches, from the root down (the first is the root, which has no branch of its own).
    var branches: [Branch] = []
    var selection: Selection
    /// The node the history starts at, and for one site the state there (nil: no residue).
    var startNode: Int?
    var startState: String?
    /// For one site: the states the site has anywhere on the tree. If each state of the model has
    /// its own color they are in the order of the model, and otherwise in the order they are met.
    var states: [String] = []
    /// The states of the model, in their order, if they are known ([] if not). With fewer than
    /// `MappedTree.fewestStatesWithoutOwnColors` of them, each state has a color of its own.
    var modelStates: [String] = []
    /// The distance from the root to the lowest tip.
    var depth = 0.0
    var tipCount = 0

    /// The most sites of a row of the alignment that are written at a tip when all sites are shown.
    /// (The row of a long alignment would leave no room for the tree. The Text view has all of it.)
    static let mostSitesAtATip = 60

    /// A model with this many states or more has no color for each state: the states of a site
    /// are then colored by their place among the states of that site.
    static let fewestStatesWithoutOwnColors = 25

    /// Whether each state of the model has a color of its own.
    var statesHaveOwnColors: Bool { return MappedTree.haveOwnColors(modelStates) }
    static func haveOwnColors(_ modelStates: [String]) -> Bool {
        return !modelStates.isEmpty && modelStates.count < fewestStatesWithoutOwnColors
    }

    /// The order the nodes of a tree are drawn in, from the root down: a node, then the nodes
    /// below it. The branches below a node are in the order of how many tips they lead to, the
    /// one with the fewest first, so that the tree leans to one side (the larger group is always
    /// the lower one). Of two that lead to as many tips, the first is the one with the taxon that
    /// comes first in `taxa` (the rows of the alignment; a taxon that is not among them comes
    /// after those that are, in the order of the names). The order depends only on which taxa
    /// are grouped together, not on how the tree was written.
    static func drawingOrder(of tree: IndexedTree, taxa: [String]) -> [Int] {
        var children: [Int: [Int]] = [:]
        for node in tree.order {
            if let parent = tree.parents[node] { children[parent, default: []].append(node) }
        }
        var place: [String: Int] = [:]
        for (index, taxon) in taxa.enumerated() where place[taxon] == nil { place[taxon] = index }
        let others = Set(tree.order.flatMap { tree.tips[$0] ?? [] }).filter { place[$0] == nil }.sorted()
        for (index, taxon) in others.enumerated() { place[taxon] = taxa.count + index }
        // (the nodes are from the root down, so in reverse a node comes after those below it)
        var tipCount: [Int: Int] = [:], firstTaxon: [Int: Int] = [:]
        for node in tree.order.reversed() {
            let below = children[node] ?? []
            if below.isEmpty {
                tipCount[node] = 1
                firstTaxon[node] = (tree.tips[node] ?? []).compactMap { place[$0] }.min() ?? Int.max
            } else {
                tipCount[node] = below.reduce(0) { $0 + (tipCount[$1] ?? 0) }
                firstTaxon[node] = below.compactMap { firstTaxon[$0] }.min() ?? Int.max
            }
        }
        func comesFirst(_ a: Int, _ b: Int) -> Bool {
            let (countA, countB) = (tipCount[a] ?? 0, tipCount[b] ?? 0)
            if countA != countB { return countA < countB }
            let (firstA, firstB) = (firstTaxon[a] ?? Int.max, firstTaxon[b] ?? Int.max)
            return firstA != firstB ? firstA < firstB : a < b
        }
        var order: [Int] = []
        var waiting = tree.order.filter { tree.parents[$0] == nil }.reversed().map { $0 }
        while let node = waiting.popLast() {
            order.append(node)
            waiting.append(contentsOf: (children[node] ?? []).sorted(by: comesFirst).reversed())
        }
        return order
    }

    /// How many sites the alignment of a sample has.
    static func siteCount(of sample: SampledHistories.Sample) -> Int {
        return max(sample.rows.map { $0.count }.max() ?? 0, sample.events.compactMap { $0.column }.max() ?? 0, sample.columnCount)
    }

    init(sample: SampledHistories.Sample, tree: IndexedTree, selection: Selection, modelStates: [String] = []) {
        self.selection = selection
        self.modelStates = modelStates
        startNode = sample.startNode
        var children: [Int: [Int]] = [:]
        for node in tree.order {
            if let parent = tree.parents[node] { children[parent, default: []].append(node) }
        }
        // (a tree without branch lengths is drawn with branches of one length)
        let hasLengths = tree.order.contains { tree.parents[$0] != nil && (tree.lengths[$0] ?? 0) > 0 }
        func length(of node: Int) -> Double {
            guard tree.parents[node] != nil else { return 0 }
            return hasLengths ? max(tree.lengths[node] ?? 0, 0) : 1
        }

        // the events that are shown, branch by branch
        var shown: [SampledHistories.Event] = []
        /// For one site: the residues of the site at the start (the link of each and its state).
        var startOfSite: [(link: Int, state: String)] = []
        switch selection {
        case .all:
            shown = sample.events.filter { $0.kind != .start }
        case .unaligned:
            shown = sample.events.filter { $0.kind != .start && $0.column == nil }
        case .site(let site):
            // (the residues of the site: each is at the start, or it is inserted on a branch. Mostly
            // there is one. There are two where a history has a residue deleted and another
            // inserted on the same branch, and the alignment has both in the one site.)
            let links = Set(sample.events.filter { $0.column == site && ($0.kind == .start || $0.kind == .insertion) }.map { $0.link })
            shown = sample.events.filter { $0.kind != .start && links.contains($0.link) }
            startOfSite = sample.events.filter { $0.kind == .start && links.contains($0.link) }.map { ($0.link, $0.to) }
        }
        let startStateOfSite = startOfSite.last?.state
        startState = startStateOfSite
        var eventsOf: [Int: [SampledHistories.Event]] = [:]
        for event in shown { eventsOf[event.node, default: []].append(event) }

        var top: [Int: Double] = [:]
        var inHistory: Set<Int> = []
        /// For one site: the residues of the site at the lower end of the branch of each node, in
        /// the order they came. The state that is drawn is that of the last.
        var residuesAt: [Int: [(link: Int, state: String)]] = [:]
        if let start = startNode {
            inHistory.insert(start)
            residuesAt[start] = startOfSite
        }
        var seen: [String] = startStateOfSite.map { [$0] } ?? []
        let isSite: Bool
        if case .site = selection { isSite = true } else { isSite = false }
        // (the history has nothing on the branches that lead only to taxa without a sequence; if no
        // alignment was written for the sample, every taxon is taken to have one)
        let withSequence = Set(sample.taxa)
        func leadsToASequence(_ node: Int) -> Bool {
            return withSequence.isEmpty || (tree.tips[node] ?? []).contains { withSequence.contains($0) }
        }
        let widestState = sample.rows.flatMap { $0 }.map { $0.count }.max() ?? 1
        var nextRow = 0.0
        for node in MappedTree.drawingOrder(of: tree, taxa: sample.taxa) {
            var branch = Branch(node: node, parent: tree.parents[node])
            branch.length = length(of: node)
            if let parent = branch.parent {
                branch.top = top[parent] ?? 0
                if inHistory.contains(parent), leadsToASequence(node) { inHistory.insert(node) }
            }
            top[node] = branch.top + branch.length
            depth = max(depth, branch.top + branch.length)
            branch.isInHistory = inHistory.contains(node) && node != startNode
            if (children[node] ?? []).isEmpty {
                branch.isTip = true
                branch.name = tree.tips[node]?.first ?? ""
                branch.row = nextRow
                nextRow += 1
                if let place = sample.taxa.firstIndex(of: branch.name), place < sample.rows.count {
                    let cells = sample.rows[place]
                    switch selection {
                    case .all:
                        // (states of more than one character anywhere in the alignment: every state takes the
                        // same room, with a space between two, so that the sites are one below the other)
                        let first = Array(cells.prefix(MappedTree.mostSitesAtATip))
                        branch.tipText = (widestState > 1
                            ? first.map { String(repeating: " ", count: max(widestState - $0.count, 0)) + $0 }.joined(separator: " ")
                            : first.joined()) + (cells.count > first.count ? " \u{2026}" : "")
                    case .site(let site): branch.tipText = site >= 1 && site <= cells.count ? cells[site - 1] : ""
                    case .unaligned: branch.tipText = ""
                    }
                }
            }
            // the events of the branch, in the order of their times
            let events = (eventsOf[node] ?? []).sorted { ($0.time ?? 0) < ($1.time ?? 0) }
            for (place, event) in events.enumerated() {
                let time = hasLengths ? min(max(event.time ?? 0, 0), branch.length) : Double(place + 1) / Double(events.count + 1)
                branch.marks.append(Mark(kind: event.kind, time: time, column: event.column, from: event.from, to: event.to))
            }
            if isSite, branch.isInHistory, let parent = branch.parent {
                var residues = residuesAt[parent] ?? []
                var from = 0.0
                for (mark, event) in zip(branch.marks, events) {
                    branch.stretches.append(Stretch(from: from, to: mark.time, state: residues.last?.state))
                    from = mark.time
                    switch mark.kind {
                    case .insertion:
                        residues.append((event.link, mark.to))
                    case .substitution:
                        if let place = residues.firstIndex(where: { $0.link == event.link }) { residues[place].state = mark.to }
                    case .deletion:
                        residues.removeAll { $0.link == event.link }
                    case .start: break
                    }
                    if let state = residues.last?.state, !seen.contains(state) { seen.append(state) }
                }
                branch.stretches.append(Stretch(from: from, to: branch.length, state: residues.last?.state))
                branch.endState = residues.last?.state
                residuesAt[node] = residues
            } else if isSite, node == startNode {
                branch.endState = startStateOfSite
            }
            branches.append(branch)
        }
        tipCount = Int(nextRow)
        // (with a color for each state of the model, the states of the site are listed in the order of the model)
        states = statesHaveOwnColors
            ? seen.sorted { (modelStates.firstIndex(of: $0) ?? Int.max, $0) < (modelStates.firstIndex(of: $1) ?? Int.max, $1) }
            : seen
        // a node above tips is drawn in the middle of the branches below it
        var rows: [Int: Double] = [:]
        for branch in branches where branch.isTip { rows[branch.node] = branch.row }
        for index in branches.indices.reversed() where !branches[index].isTip {
            let below = (children[branches[index].node] ?? []).compactMap { rows[$0] }
            let row = below.isEmpty ? 0 : ((below.min() ?? 0) + (below.max() ?? 0)) / 2
            branches[index].row = row
            rows[branches[index].node] = row
        }
    }
}

/// Draws a mapping on its tree. It is the document of a scroll view, and is as wide as that view
/// shows and at least as high.
final class MappingTreeView: NSView {

    var mapped: MappedTree? {
        didSet {
            fitToClipView()
            needsDisplay = true
        }
    }

    /// What is said in place of the tree when there is none to draw.
    var message = "" {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { return true }

    // The colors of the states: 24, one for each state of a model with fewer than 25 states.
    // The first six are colors of Okabe and Ito (blue, orange, bluish green, reddish purple, sky
    // blue, vermilion), which people with the common kinds of color blindness tell apart: the
    // four nucleotides have the first four. The other eighteen were chosen one at a time, each
    // as far in the OKLab color space from those before it as a color can be that is seen on
    // a light and on a dark background. Twenty-four colors cannot all be far apart, and some
    // pairs of the later ones are not told apart by people with a color vision deficiency. The
    // legend and the words at the marks name the states too.
    static let stateColorValues: [Int] = [
        0x0072B2, 0xE69F00, 0x009E73, 0xCC79A7, 0x56B4E9, 0xD55E00,
        0x9900FF, 0xFF11FF, 0xBB0066, 0x776600, 0x77CC55, 0x8877EE,
        0xFF88FF, 0xFF2266, 0x885599, 0xEEAAAA, 0xCC00BB, 0x999900,
        0x5555DD, 0xCC0000, 0x00CCBB, 0xFF55BB, 0x007744, 0x995555,
    ]
    static let stateColors: [NSColor] = stateColorValues.map {
        NSColor(srgbRed: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)
    }
    static let insertionColor = stateColors[2]
    static let deletionColor = stateColors[5]
    static let substitutionColor = stateColors[0]

    /// The color a state is drawn in. If the states of the model are known and are fewer than
    /// 25, each state has its own color, by its place among the states of the model: the same
    /// color at every site and in every sample. Otherwise the color is by the place of the state
    /// among the states of the site.
    static func color(ofState state: String, among states: [String], of modelStates: [String] = []) -> NSColor {
        if MappedTree.haveOwnColors(modelStates), let place = modelStates.firstIndex(of: state) {
            return stateColors[place % stateColors.count]
        }
        let place = states.firstIndex(of: state) ?? 0
        return stateColors[place % stateColors.count]
    }

    private let nameFont = NSFont.systemFont(ofSize: 12)
    private let stateFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
    private let markFont = NSFont.systemFont(ofSize: 9)
    private let legendFont = NSFont.systemFont(ofSize: 11)
    private let legendHeight: CGFloat = 50

    /// The height the tree needs to be read: a row of 24 points for each tip.
    var neededHeight: CGFloat {
        guard let mapped = mapped else { return 0 }
        return 14 + CGFloat(mapped.tipCount) * 24 + legendHeight
    }

    /// Takes the width of the scroll view the tree is in, and its height or more.
    func fitToClipView() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let size = NSSize(width: clip.bounds.width, height: max(clip.bounds.height, neededHeight))
        if frame.size != size { setFrameSize(size) }
    }

    private var isOneSite: Bool {
        if case .site? = mapped?.selection { return true }
        return false
    }

    /// The name of a tip with what the alignment has for it.
    private func tipLabel(of branch: MappedTree.Branch, in mapped: MappedTree) -> NSAttributedString {
        let text = NSMutableAttributedString(string: branch.name, attributes: [.font: nameFont, .foregroundColor: branch.tipText == nil ? NSColor.tertiaryLabelColor : NSColor.labelColor])
        guard let state = branch.tipText, !state.isEmpty else { return text }
        text.append(NSAttributedString(string: "   ", attributes: [.font: nameFont]))
        if isOneSite, state != "-", state != "?" {
            text.append(NSAttributedString(string: "\u{25A0} ", attributes: [.font: stateFont, .foregroundColor: MappingTreeView.color(ofState: state, among: mapped.states, of: mapped.modelStates)]))
        }
        text.append(NSAttributedString(string: state, attributes: [.font: stateFont, .foregroundColor: NSColor.labelColor]))
        return text
    }

    private func line(from: NSPoint, to: NSPoint, color: NSColor, width: CGFloat, dashed: Bool = false) {
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        path.lineWidth = width
        path.lineCapStyle = dashed ? .butt : .round
        if dashed { path.setLineDash([3, 3], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }

    /// The mark of an event, centered at a point.
    private func drawMark(_ kind: SampledHistories.Event.Kind, at point: NSPoint, color: NSColor) {
        switch kind {
        case .substitution:
            line(from: NSPoint(x: point.x, y: point.y - 6), to: NSPoint(x: point.x, y: point.y + 6), color: color, width: 2)
        case .insertion:
            let path = NSBezierPath()
            path.move(to: NSPoint(x: point.x, y: point.y - 6))
            path.line(to: NSPoint(x: point.x + 5, y: point.y + 4))
            path.line(to: NSPoint(x: point.x - 5, y: point.y + 4))
            path.close()
            color.setFill()
            path.fill()
        case .deletion:
            line(from: NSPoint(x: point.x - 4, y: point.y - 4), to: NSPoint(x: point.x + 4, y: point.y + 4), color: color, width: 2)
            line(from: NSPoint(x: point.x - 4, y: point.y + 4), to: NSPoint(x: point.x + 4, y: point.y - 4), color: color, width: 2)
        case .start:
            let square = NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            color.setFill()
            square.fill()
            NSColor.labelColor.setStroke()
            NSBezierPath(rect: square).stroke()
        }
    }

    private func markColor(_ kind: SampledHistories.Event.Kind) -> NSColor {
        // (for one site the color says the state, so the marks are told apart by their shapes alone)
        if isOneSite { return .labelColor }
        switch kind {
        case .insertion: return MappingTreeView.insertionColor
        case .deletion: return MappingTreeView.deletionColor
        case .substitution: return MappingTreeView.substitutionColor
        case .start: return .labelColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        guard let mapped = mapped, mapped.tipCount > 0 else {
            let text = NSAttributedString(string: message, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
            text.draw(at: NSPoint(x: 14, y: 14))
            return
        }
        let left: CGFloat = 26, top: CGFloat = 14
        let labels = Dictionary(uniqueKeysWithValues: mapped.branches.filter { $0.isTip }.map { ($0.node, tipLabel(of: $0, in: mapped)) })
        // (for one site the room for the names is that of the longest name and a state of four characters,
        // whatever the states of this site are: the tree then keeps its size from one site to the next)
        var labelWidth = labels.values.map { $0.size().width }.max() ?? 0
        if isOneSite {
            let longestName = mapped.branches.filter { $0.isTip }.map { NSAttributedString(string: $0.name, attributes: [.font: nameFont]).size().width }.max() ?? 0
            let state = NSAttributedString(string: "   ", attributes: [.font: nameFont]).size().width + NSAttributedString(string: "\u{25A0} 0000", attributes: [.font: stateFont]).size().width
            labelWidth = max(labelWidth, longestName + state)
        }
        let plotWidth = max(bounds.width - left - labelWidth - 30, 60)
        // (the tree takes the height there is, up to rows of 80 points)
        let rowHeight = min(max((bounds.height - top - legendHeight) / CGFloat(mapped.tipCount), 20), 80)
        func x(_ depth: Double) -> CGFloat { return left + (mapped.depth > 0 ? CGFloat(depth / mapped.depth) : 0) * plotWidth }
        func y(_ row: Double) -> CGFloat { return top + (CGFloat(row) + 0.5) * rowHeight }
        let plain = NSColor.tertiaryLabelColor
        let oneSite = isOneSite
        func stateColor(_ state: String) -> NSColor { return MappingTreeView.color(ofState: state, among: mapped.states, of: mapped.modelStates) }

        // the lines that join the branches below a node
        var rowsBelow: [Int: [Double]] = [:]
        var rowsWithHistory: [Int: [Double]] = [:]
        for branch in mapped.branches {
            guard let parent = branch.parent else { continue }
            rowsBelow[parent, default: []].append(branch.row)
            if branch.isInHistory { rowsWithHistory[parent, default: []].append(branch.row) }
        }
        for branch in mapped.branches {
            guard let rows = rowsBelow[branch.node], let first = rows.min(), let last = rows.max() else { continue }
            let at = x(branch.top + branch.length)
            let inHistory = branch.isInHistory || branch.node == mapped.startNode
            if oneSite, let state = branch.endState {
                // (the color of the state goes to the branches that have the history; the line to a
                // branch without it is plain)
                let colored = (rowsWithHistory[branch.node] ?? []) + [branch.row]
                line(from: NSPoint(x: at, y: y(first)), to: NSPoint(x: at, y: y(last)), color: plain, width: 1)
                line(from: NSPoint(x: at, y: y(colored.min() ?? first)), to: NSPoint(x: at, y: y(colored.max() ?? last)), color: stateColor(state), width: 3.5)
            } else {
                line(from: NSPoint(x: at, y: y(first)), to: NSPoint(x: at, y: y(last)), color: inHistory && !oneSite ? .labelColor : plain, width: inHistory && !oneSite ? 1.5 : 1)
            }
        }
        // the branches
        for branch in mapped.branches {
            let height = y(branch.row)
            guard branch.parent != nil else {
                // (the root: a short line to its left, so that it is seen)
                line(from: NSPoint(x: x(0) - 10, y: height), to: NSPoint(x: x(0), y: height), color: plain, width: 1)
                continue
            }
            if oneSite, branch.isInHistory {
                for stretch in branch.stretches where stretch.to > stretch.from || branch.length == 0 {
                    let from = NSPoint(x: x(branch.top + stretch.from), y: height), to = NSPoint(x: x(branch.top + stretch.to), y: height)
                    if let state = stretch.state {
                        line(from: from, to: to, color: stateColor(state), width: 3.5)
                    } else {
                        line(from: from, to: to, color: plain, width: 1, dashed: true)
                    }
                }
            } else {
                line(from: NSPoint(x: x(branch.top), y: height), to: NSPoint(x: x(branch.top + branch.length), y: height),
                     color: branch.isInHistory ? .labelColor : plain, width: branch.isInHistory ? 1.5 : 1)
            }
        }
        // the events, each with what it did (for all sites: the site it is in, or a dot if it is in none)
        for branch in mapped.branches {
            let height = y(branch.row)
            var lastAbove: CGFloat = -.greatestFiniteMagnitude
            var lastBelow: CGFloat = -.greatestFiniteMagnitude
            for mark in branch.marks {
                let point = NSPoint(x: x(branch.top + mark.time), y: height)
                drawMark(mark.kind, at: point, color: markColor(mark.kind))
                let words = oneSite || mapped.selection == .unaligned ? mark.change : (mark.column.map { String($0) } ?? "\u{00B7}")
                let text = NSAttributedString(string: words, attributes: [.font: markFont, .foregroundColor: NSColor.secondaryLabelColor])
                let size = text.size()
                // (a label that would run into the one before it goes below the branch; one that has
                // no room there either is left out, as on the branches of a long alignment with many
                // substitutions: the mark is still drawn)
                let start = point.x - size.width / 2
                if start >= lastAbove + 2 {
                    text.draw(at: NSPoint(x: start, y: height - 8 - size.height))
                    lastAbove = start + size.width
                } else if start >= lastBelow + 2 {
                    text.draw(at: NSPoint(x: start, y: height + 7))
                    lastBelow = start + size.width
                }
            }
        }
        // where the history starts
        if let start = mapped.startNode, let branch = mapped.branches.first(where: { $0.node == start }) {
            let color = oneSite ? (mapped.startState.map { stateColor($0) } ?? NSColor.textBackgroundColor) : NSColor.labelColor
            drawMark(.start, at: NSPoint(x: x(branch.top + branch.length), y: y(branch.row)), color: color)
        }
        // the tips
        for branch in mapped.branches where branch.isTip {
            guard let label = labels[branch.node] else { continue }
            label.draw(at: NSPoint(x: x(branch.top + branch.length) + 8, y: y(branch.row) - label.size().height / 2))
        }
        drawLegend(of: mapped, from: NSPoint(x: left - 10, y: top + CGFloat(mapped.tipCount) * rowHeight + 10))
    }

    /// What the colors and the marks stand for, below the tree.
    private func drawLegend(of mapped: MappedTree, from origin: NSPoint) {
        var place = origin
        func word(_ text: String, color: NSColor = .secondaryLabelColor) -> NSAttributedString {
            return NSAttributedString(string: text, attributes: [.font: legendFont, .foregroundColor: color])
        }
        /// One entry: something drawn in a square of 16 points, and its words.
        func entry(_ words: String, drawing: (NSPoint) -> Void) {
            let text = word(words)
            let width = 20 + text.size().width + 16
            if place.x + width > bounds.width - 8, place.x > origin.x {
                place = NSPoint(x: origin.x, y: place.y + 18)
            }
            drawing(NSPoint(x: place.x + 8, y: place.y + 8))
            text.draw(at: NSPoint(x: place.x + 20, y: place.y + 8 - text.size().height / 2))
            place.x += width
        }
        if isOneSite {
            for state in mapped.states {
                entry("state \(state)") { center in
                    self.line(from: NSPoint(x: center.x - 7, y: center.y), to: NSPoint(x: center.x + 7, y: center.y),
                              color: MappingTreeView.color(ofState: state, among: mapped.states, of: mapped.modelStates), width: 3.5)
                }
            }
            entry("no residue") { center in
                self.line(from: NSPoint(x: center.x - 7, y: center.y), to: NSPoint(x: center.x + 7, y: center.y), color: .tertiaryLabelColor, width: 1, dashed: true)
            }
        }
        for (kind, words) in [(SampledHistories.Event.Kind.substitution, "substitution"), (.insertion, "insertion"), (.deletion, "deletion")] {
            entry(words) { center in self.drawMark(kind, at: center, color: self.markColor(kind)) }
        }
        entry("history origin") { center in self.drawMark(.start, at: center, color: .labelColor) }
        if mapped.selection == .all {
            entry("the number at a mark is its site (a dot: in no site)") { _ in }
        }
    }
}
