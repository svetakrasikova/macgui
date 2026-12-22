//
//  HistorySet.swift
//  macgui
//
//  The Stochastic Mapping Tool (in the code: History Set): collects the histories an MCMC Tool
//  samples for the alignments of a model that has them (stochastic mappings of the insertions,
//  deletions and substitutions of an alignment under dnPhyloTKF91, and of the substitutions at
//  every site of a fixed alignment under dnPhyloCTMC), with the alignment and the tree of each
//  sample, and shows them.
//

import Cocoa

// MARK: - What was sampled

/// The histories sampled for one alignment of the model (one variable, or one element of a
/// variable on a plate), as RevBayes wrote them: for each run of the chain the text of the file
/// of the histories (mnTKF91StochasticMap, or mnCTMCStochasticMap for a fixed alignment, which
/// writes the same columns) and of the file of the alignments (mnAlignment).
struct SampledHistories: Codable, Equatable {

    /// The Rev name of the variable: "seq", or "word[7]" for an element.
    var name: String
    /// The name of the data the variable is observed to be ("word_7"), if that is known.
    var label: String
    /// The Rev name of the tree of the variable, if its trees were written ("" if not).
    var treeName: String = ""
    var maps: [String]
    var alignments: [String]
    /// The states of the model of the alignment, in their order, as the model had them when the
    /// chain ran: A, C, G, T for nucleotides. Nil if they were not recorded (a document of before
    /// they were): `statesSeen(in:)` then gives them from the histories.
    var states: [String]? = nil
    /// The names of the states, if the states are numbers that have names (see DataMatrix.stateNames).
    /// They are those of the data upstream, and are not saved with the samples.
    var stateNames: [String]? = nil

    private enum CodingKeys: String, CodingKey { case name, label, treeName, maps, alignments, states }

    /// The names that are shown: none if the numbers were asked for.
    private var namesShown: [String]? { return MatrixViewController.showsStateNumbers ? nil : stateNames }

    /// The states of the model as they are shown: by their names, if they have names.
    var shownStates: [String]? {
        guard let names = namesShown else { return states }
        return states?.map { DataMatrix.shown($0, names: names) }
    }

    /// The twenty amino acids, in the order RevBayes has them.
    static let aminoAcids = ["A", "R", "N", "D", "C", "Q", "E", "G", "H", "I", "L", "K", "M", "F", "P", "S", "T", "W", "Y", "V"]

    /// The states of the characters of data matrices of one kind, in the order RevBayes has
    /// them: the four nucleotides, the twenty amino acids, the labels of standard characters, or
    /// the numbers from 0 of counts (as many as the matrix with the most states has). Empty if
    /// they are not known.
    static func states(of matrices: [DataMatrix]) -> [String] {
        guard let first = matrices.first else { return [] }
        switch first.dataType {
        case .DNA: return ["A", "C", "G", "T"]
        case .RNA: return ["A", "C", "G", "U"]
        case .Protein: return aminoAcids
        case .Standard: return first.stateLabels.filter { !$0.isWhitespace }.map { String($0) }
        case .NaturalNumbers: return (0..<(matrices.map { $0.numberOfCountStates }.max() ?? 0)).map { String($0) }
        case .Continuous, .Unknown: return []
        }
    }

    /// The states of the model as far as the histories show them, for histories that were
    /// recorded without them: the four nucleotides or the twenty amino acids if the histories
    /// have no other state, the numbers from 0 to the greatest if every state is a number, and
    /// otherwise the states that are met, in the order of their names.
    static func statesSeen(in samples: [Sample]) -> [String] {
        var seen: Set<String> = []
        for sample in samples {
            for event in sample.events {
                if !event.to.isEmpty { seen.insert(event.to) }
                if !event.from.isEmpty { seen.insert(event.from) }
            }
        }
        guard !seen.isEmpty else { return [] }
        if seen.isSubset(of: ["A", "C", "G", "T"]) { return ["A", "C", "G", "T"] }
        if seen.isSubset(of: ["A", "C", "G", "U"]) { return ["A", "C", "G", "U"] }
        let numbers = seen.compactMap { Int($0) }
        if numbers.count == seen.count, let greatest = numbers.max(), (numbers.min() ?? 0) >= 0 { return (0...greatest).map { String($0) } }
        if seen.isSubset(of: Set(aminoAcids)) { return aminoAcids }
        return seen.sorted()
    }

    /// What it is listed as.
    var listedName: String { return label.isEmpty || label == name ? name : "\(label) (\(name))" }

    /// One line of a history.
    struct Event: Equatable {
        enum Kind: String { case start, insertion, deletion, substitution }
        var kind: Kind
        /// The index of the node below the branch of the event (of the node the history starts at, for a start).
        var node: Int
        /// The distance from the upper end of the branch.
        var time: Double?
        var link: Int
        /// The link directly to the left (0 for the first), for a start or an insertion. Nil under
        /// the Poisson Indel Process, in which the links of a sequence have no order.
        var after: Int?
        /// The column of the link in the alignment of the history, if it is at a tip. Every link
        /// has a column of its own: the residues of a column are the same link, so they are
        /// homologous. (Files of before RevBayes wrote it so can have two links in a column,
        /// where a link stands in the place of a link that was deleted on the same branch.)
        var column: Int?
        var from: String
        var to: String
    }

    /// One sample: a history and the alignment it is of.
    struct Sample: Equatable {
        /// The run of the chain, from 1.
        var run: Int
        var iteration: Int
        var events: [Event]
        /// The taxa of the alignment and the row of each (a gap is "-"). Empty if no alignment was written for the sample.
        var taxa: [String] = []
        var rows: [[String]] = []

        var insertions: Int { return events.filter { $0.kind == .insertion }.count }
        var deletions: Int { return events.filter { $0.kind == .deletion }.count }
        var substitutions: Int { return events.filter { $0.kind == .substitution }.count }
        /// The sequence the history starts with, in its order.
        var startSequence: [String] { return events.filter { $0.kind == .start }.map { $0.to } }
        /// The node the history starts at.
        var startNode: Int? { return events.first { $0.kind == .start }?.node }
        /// The number of columns of the alignment of the history: the columns its links have, or
        /// those of the alignment that was written if no link has one.
        var columnCount: Int {
            let columns = Set(events.compactMap { $0.column }).count
            return columns > 0 ? columns : (rows.map { $0.count }.max() ?? 0)
        }
        /// Whether the alignment that was written with the sample has the columns of the
        /// history. It does not where a link stands in the place of a deleted link: mnAlignment
        /// writes the two in one column, and the history gives each a column of its own.
        var alignmentHasTheColumnsOfTheHistory: Bool {
            return columnCount == (rows.map { $0.count }.max() ?? 0)
        }
    }

    /// The samples of every run, in the order they were written.
    func samples() -> [Sample] {
        var all: [Sample] = []
        for (index, text) in maps.enumerated() {
            let alignmentsOfRun = index < alignments.count ? SampledHistories.alignments(in: alignments[index]) : [:]
            for var sample in SampledHistories.histories(in: text, run: index + 1) {
                if let (taxa, rows) = alignmentsOfRun[sample.iteration] {
                    // (states of more than one character, the numbers of NaturalNumbers, are written with spaces between them)
                    let wide = sample.events.contains { $0.to.count > 1 || $0.from.count > 1 }
                    sample.taxa = taxa
                    sample.rows = rows.map { SampledHistories.cells(of: $0, wide: wide) }
                }
                if let names = namesShown {
                    sample.rows = sample.rows.map { $0.map { DataMatrix.shown($0, names: names) } }
                    for index in sample.events.indices {
                        sample.events[index].from = DataMatrix.shown(sample.events[index].from, names: names)
                        sample.events[index].to = DataMatrix.shown(sample.events[index].to, names: names)
                    }
                }
                all.append(sample)
            }
        }
        return all
    }

    /// The histories of a file of mnTKF91StochasticMap: the lines of each iteration are one sample.
    /// (Columns: Iteration, Node, Time, Event, Link, After, Column, From, To; NA where one does not apply.)
    static func histories(in text: String, run: Int) -> [Sample] {
        var samples: [Sample] = []
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 4, let iteration = Int(fields[0]) else { continue }
            if samples.last?.iteration != iteration { samples.append(Sample(run: run, iteration: iteration, events: [])) }
            guard fields.count >= 9, let kind = Event.Kind(rawValue: String(fields[3])), let node = Int(fields[1]), let link = Int(fields[4]) else { continue }
            func text(_ field: Substring) -> String { return field == "NA" ? "" : String(field) }
            samples[samples.count - 1].events.append(Event(kind: kind, node: node, time: Double(fields[2]), link: link, after: Int(fields[5]),
                                                           column: Int(fields[6]), from: text(fields[7]), to: text(fields[8])))
        }
        return samples
    }

    /// The characters of a row of an alignment as mnAlignment writes it: with spaces between
    /// them if the states are numbers, and without if each is one character. (A row without a
    /// space is one number if the states of the sample are known to be longer than a character.)
    /// A character that can have several states is written in parentheses, with commas between
    /// the states ("(0,1)"): it is one cell, as it is written.
    static func cells(of row: String, wide: Bool) -> [String] {
        if row.contains(" ") { return row.split(separator: " ").map(String.init) }
        if row.isEmpty { return [] }
        if wide { return [row] }
        guard row.contains("(") else { return row.map { String($0) } }
        var cells: [String] = [], group: String? = nil
        for character in row {
            if var open = group {
                open.append(character)
                if character == ")" { cells.append(open); group = nil } else { group = open }
            } else if character == "(" {
                group = "("
            } else {
                cells.append(String(character))
            }
        }
        if let open = group { cells.append(open) }   // (a row that was cut off in the group)
        return cells
    }

    /// The alignments of a file of mnAlignment, by iteration: a column for each taxon, and in it
    /// the row of the taxon.
    static func alignments(in text: String) -> [Int: (taxa: [String], rows: [String])] {
        var taxa: [String] = []
        var found: [Int: (taxa: [String], rows: [String])] = [:]
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            if let iteration = Int(fields[0]) {
                found[iteration] = (taxa, Array(fields.dropFirst()))
            } else {
                taxa = Array(fields.dropFirst())
            }
        }
        return found
    }

    /// Whether there is a sample at all (the first line of a sample is looked for, and no further).
    var hasSamples: Bool {
        for text in maps {
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                if let end = line.firstIndex(of: "\t"), Int(line[..<end]) != nil { return true }
            }
        }
        return false
    }

    /// What is counted of the lines of a file of mappings: the samples, and the iteration of the last line.
    struct Counted {
        var samples = 0
        var last: Substring?

        func adding(_ lines: Substring) -> Counted {
            var counted = self
            for line in lines.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                guard let end = line.firstIndex(of: "\t") else { continue }
                let iteration = line[..<end]
                if iteration != counted.last, Int(iteration) != nil { counted.samples += 1; counted.last = iteration }
            }
            return counted
        }
    }

    /// How many samples there are, without reading the events (the iteration changes from line to line).
    var sampleCount: Int {
        var count = 0
        for text in maps {
            var last: Substring?
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                guard let end = line.firstIndex(of: "\t") else { continue }
                let iteration = line[..<end]
                if iteration != last, Int(iteration) != nil { count += 1; last = iteration }
            }
        }
        return count
    }
}

/// What was read of texts that grow while a chain runs (the files RevBayes writes, one for each
/// run): each time, only the whole lines that were added are read. A text that is not the one
/// read before with lines added (it is shorter, it does not have what was read last where that
/// was, or there is another number of texts) is read anew.
struct GrowingTexts<Found> {

    private var ends: [Int] = []
    /// The end of what was read of each text (up to 256 bytes of it), to know the text by.
    private var tails: [[UInt8]] = []
    private(set) var found: [Found] = []

    private func isGrown(_ text: String, from end: Int, tail: [UInt8]) -> Bool {
        let utf8 = text.utf8
        guard utf8.count >= end else { return false }
        let last = utf8.index(utf8.startIndex, offsetBy: end), first = utf8.index(last, offsetBy: -tail.count)
        return utf8[first..<last].elementsEqual(tail)
    }

    /// Reads what was added to the texts: `read` is given, for a text, what was found in it so
    /// far and the lines that were added, and gives what is found with them. A last line that
    /// is not ended yet is read each time, and what is found with it is not kept.
    mutating func read(_ texts: [String], empty: Found, _ read: (Found, Substring) -> Found) -> [Found] {
        if texts.count != ends.count || texts.indices.contains(where: { !isGrown(texts[$0], from: ends[$0], tail: tails[$0]) }) {
            ends = Array(repeating: 0, count: texts.count)
            tails = Array(repeating: [], count: texts.count)
            found = Array(repeating: empty, count: texts.count)
        }
        var all: [Found] = []
        for (index, text) in texts.enumerated() {
            let utf8 = text.utf8
            let start = utf8.index(utf8.startIndex, offsetBy: ends[index])
            let added = text[start...]
            if let last = added.utf8.lastIndex(where: { $0 == 10 || $0 == 13 }) {
                let after = added.utf8.index(after: last)
                found[index] = read(found[index], added[..<after])
                ends[index] = utf8.distance(from: utf8.startIndex, to: after)
                tails[index] = Array(utf8[utf8.index(after, offsetBy: -min(ends[index], 256))..<after])
                all.append(after < added.endIndex ? read(found[index], added[after...]) : found[index])
            } else {
                all.append(added.isEmpty ? found[index] : read(found[index], added))
            }
        }
        return all
    }
}

/// A text that grows while a chain runs, as it is saved: compressed, in pieces that follow one
/// another. When the text has grown, only what was added is compressed, as a new piece, so
/// that saving long samples again and again during a run takes time by what was added and not
/// by all of it. Pieces are put together now and then (a piece with the one before it when it
/// is as long), so that there are few of them; how much is put together in one go is limited.
/// A text that is not the one packed before with more at its end is packed anew.
struct PackedText {

    private(set) var pieces: [Data] = []
    /// How many bytes of the text each piece holds.
    private(set) var lengths: [Int] = []
    /// The end of what was packed (up to 256 bytes of it), to know the text by.
    private var tail: [UInt8] = []

    /// How many bytes were compressed, in all (for the tests).
    static var bytesPacked = 0

    /// With more pieces than this, the last two are put together whatever their lengths.
    static let mostPieces = 24

    private static func packed(_ data: Data) -> Data? {
        bytesPacked += data.count
        return try? (data as NSData).compressed(using: .zlib) as Data
    }

    private static func unpacked(_ piece: Data) -> Data? {
        return piece.isEmpty ? Data() : try? (piece as NSData).decompressed(using: .zlib) as Data
    }

    /// Packs what was added to the text since it was last packed. `budget` is how many bytes
    /// may still be compressed again to put pieces together; what that costs is taken from it.
    mutating func pack(_ text: String, budget: inout Int) {
        let utf8 = text.utf8
        var total = lengths.reduce(0, +)
        var isGrown = utf8.count >= total
        if isGrown, !tail.isEmpty {
            let end = utf8.index(utf8.startIndex, offsetBy: total)
            isGrown = utf8[utf8.index(end, offsetBy: -tail.count)..<end].elementsEqual(tail)
        }
        if !isGrown { pieces = []; lengths = []; tail = []; total = 0 }
        if utf8.count > total {
            let added = Data(utf8[utf8.index(utf8.startIndex, offsetBy: total)...])
            guard let piece = PackedText.packed(added) else { return }
            pieces.append(piece)
            lengths.append(added.count)
            tail = Array(utf8.suffix(256))
        }
        while pieces.count >= 2, lengths[lengths.count - 1] >= lengths[lengths.count - 2] || pieces.count > PackedText.mostPieces {
            let last = pieces.count - 1, cost = lengths[last] + lengths[last - 1]
            guard cost <= budget, let first = PackedText.unpacked(pieces[last - 1]), let second = PackedText.unpacked(pieces[last]),
                  let together = PackedText.packed(first + second) else { break }
            budget -= cost
            pieces.replaceSubrange((last - 1)...last, with: [together])
            lengths.replaceSubrange((last - 1)...last, with: [cost])
        }
    }

    /// The text of pieces that were saved, and the pieces as they are kept on (nil if a piece cannot be read).
    static func read(_ pieces: [Data]) -> (text: String, packed: PackedText)? {
        var all = Data(), kept = PackedText()
        for piece in pieces {
            guard let part = unpacked(piece) else { return nil }
            all.append(part)
            kept.lengths.append(part.count)
        }
        kept.pieces = pieces
        kept.tail = Array(all.suffix(256))
        return (String(decoding: all, as: UTF8.self), kept)
    }

    /// Packs texts (as many as there were, or they are all packed anew), and gives the pieces of each.
    static func pack(_ texts: [String], into packed: inout [PackedText], budget: Int) -> [[Data]] {
        if packed.count != texts.count { packed = Array(repeating: PackedText(), count: texts.count) }
        var left = budget
        for index in texts.indices { packed[index].pack(texts[index], budget: &left) }
        return packed.map { $0.pieces }
    }

    /// How many bytes of text may be compressed again in one saving, to put pieces together.
    static let budget = 32 * 1024 * 1024
}

/// The trees of the samples of one tree of the model: for each run of the chain, the text of the
/// file RevBayes wrote them to (mnFile), with the index of each node.
struct SampledTrees: Codable, Equatable {
    /// The Rev name of the tree.
    var name: String
    var runs: [String]
}

/// A variable of the model whose histories a run records, and the files they are written to.
struct HistoryRecord: Equatable {
    /// The Rev name of the variable ("seq"), or of its element ("word[7]").
    var name: String
    /// The name of the alignment it is observed to be, if that is known.
    var label: String
    /// The Rev name of its tree, if the trees of the samples are written.
    var tree: String
    /// The name of its files in the folder of the run, without the extension.
    var stem: String
    /// The states of the model of the variable, in their order ([] if they are not known).
    var states: [String] = []
}

/// Follows the files of the histories of a run while its chain runs: what is added to each
/// file is read as it is written, and the samples that are whole are handed on.
final class HistoryReader {

    private let records: [HistoryRecord]
    private let trees: [(name: String, stem: String)]
    private let followed: FollowedFiles

    init(directory: URL, records: [HistoryRecord], trees: [(name: String, stem: String)]) {
        followed = FollowedFiles(directory: directory)
        self.records = records
        self.trees = trees
    }

    private func texts(_ stem: String, _ ext: String) -> (texts: [String], grew: Bool) {
        return followed.texts(stem, ext)
    }

    /// Reads what was added to the files. Returns the histories of the samples that are whole
    /// (the last sample of a file may still be being written, and is left out), or nil if
    /// nothing was added since the last time.
    func poll() -> (histories: [SampledHistories], trees: [SampledTrees])? {
        var grew = false
        var found: [SampledHistories] = []
        for record in records {
            let maps = texts(record.stem, MCMC.historyMapExtension), alignments = texts(record.stem, MCMC.historyAlignmentExtension)
            grew = grew || maps.grew || alignments.grew
            guard !maps.texts.isEmpty else { continue }
            found.append(SampledHistories(name: record.name, label: record.label, treeName: record.tree,
                                          maps: maps.texts.map { HistoryReader.withoutLastSample($0) }, alignments: alignments.texts,
                                          states: record.states.isEmpty ? nil : record.states))
        }
        var sampledTrees: [SampledTrees] = []
        for tree in trees {
            let runs = texts(tree.stem, MCMC.historyTreesExtension)
            grew = grew || runs.grew
            if !runs.texts.isEmpty { sampledTrees.append(SampledTrees(name: tree.name, runs: runs.texts)) }
        }
        return grew ? (found, sampledTrees) : nil
    }

    /// The text of a file of histories without the lines of its last sample.
    static func withoutLastSample(_ map: String) -> String {
        var end = map.endIndex
        var last: Substring?
        while end > map.startIndex {
            // the line that ends at `end`
            var lineEnd = end
            if map[map.index(before: lineEnd)] == "\n" { lineEnd = map.index(before: lineEnd) }
            let start = map[..<lineEnd].lastIndex(of: "\n").map { map.index(after: $0) } ?? map.startIndex
            let iteration = map[start..<lineEnd].prefix { $0 != "\t" }
            if last == nil {
                guard Int(iteration) != nil else { return map }     // (only the line of titles so far)
                last = iteration
            } else if iteration != last {
                return String(map[..<end])
            }
            end = start
        }
        return ""
    }
}

/// A tree as RevBayes writes it for a sample, with the index of each node ("[&index=7]"): for
/// each node, the taxa below it and the length of the branch above it.
struct IndexedTree {

    /// The names of the tips below each node, by the index of the node.
    private(set) var tips: [Int: [String]] = [:]
    /// The length of the branch above each node.
    private(set) var lengths: [Int: Double] = [:]
    /// The indices of the nodes from the root down (a node before those below it).
    private(set) var order: [Int] = []
    /// The node above each node.
    private(set) var parents: [Int: Int] = [:]
    /// The index of the root.
    var root: Int? { return order.first }

    init?(newick: String) {
        var characters = Array(newick.trimmingCharacters(in: .whitespacesAndNewlines))
        if characters.last == ";" { characters.removeLast() }
        var position = 0
        var unnamed = -1
        /// Reads a node and what is below it; returns its index and its tips.
        func node() -> (index: Int, tips: [String])? {
            var below: [String] = []
            var children: [Int] = []
            let place = order.count
            order.append(0)
            if position < characters.count, characters[position] == "(" {
                repeat {
                    position += 1
                    guard let child = node() else { return nil }
                    below += child.tips
                    children.append(child.index)
                } while position < characters.count && characters[position] == ","
                guard position < characters.count, characters[position] == ")" else { return nil }
                position += 1
            }
            var name = "", index: Int?, length: Double?
            while position < characters.count, !",()".contains(characters[position]) {
                if characters[position] == "[" {
                    let end = characters[position...].firstIndex(of: "]") ?? characters.count - 1
                    let note = String(characters[position...end])
                    if let found = note.range(of: "index=") {
                        index = Int(note[found.upperBound...].prefix { $0.isNumber })
                    }
                    position = end + 1
                } else if characters[position] == ":" {
                    var end = position + 1
                    while end < characters.count, !",()[".contains(characters[end]) { end += 1 }
                    length = Double(String(characters[(position + 1)..<end]))
                    position = end
                } else {
                    name.append(characters[position])
                    position += 1
                }
            }
            if children.isEmpty {
                guard !name.isEmpty else { return nil }
                below = [name]
            }
            let own = index ?? unnamed
            if index == nil { unnamed -= 1 }
            order[place] = own
            for child in children { parents[child] = own }
            tips[own] = below
            if let length = length { lengths[own] = length }
            return (own, below)
        }
        guard node() != nil, position == characters.count else { return nil }
    }

    /// What the branch above a node is called: the taxon it leads to, or the taxa below it.
    func branchName(of node: Int) -> String {
        guard let below = tips[node], !below.isEmpty else { return "node \(node)" }
        if below.count == 1 { return below[0] }
        if node == root { return "the ancestor of all \(below.count) taxa" }
        if below.count <= 3 { return "the ancestor of " + below.dropLast().joined(separator: ", ") + " and " + below[below.count - 1] }
        return "the ancestor of \(below[0]), \(below[1]) and \(below.count - 2) more"
    }

    /// The trees of a file written by mnFile, by iteration: the tree is the last column.
    static func trees(in text: String) -> [Int: String] {
        var found: [Int: String] = [:]
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 2, let iteration = Int(fields[0]), let tree = fields.last, tree.hasPrefix("(") else { continue }
            found[iteration] = String(tree)
        }
        return found
    }
}

extension SampledHistories.Sample {

    /// The sequence at the node the history starts at and at each node below it, by the index of
    /// the node: its links in their order, with the state of each. It is made by going down the
    /// tree from the start and applying the events of each branch in turn. Nil if the history
    /// does not fit the tree (an event for a link that is not there).
    ///
    /// Under the Poisson Indel Process the links of a sequence have no order (RevBayes writes
    /// no link to the left of a link). They are then in the order of their columns in the
    /// alignment, with the links that are at no tip after them.
    func sequences(in tree: IndexedTree) -> [Int: [(link: Int, state: String)]]? {
        guard let start = startNode else { return nil }
        let placed = events.filter { $0.kind == .start || $0.kind == .insertion }
        let unordered = !placed.isEmpty && !placed.contains { $0.after != nil }
        var columnOf: [Int: Int] = [:]
        if unordered { for event in placed { if let column = event.column { columnOf[event.link] = column } } }
        func inOrder(_ sequence: [(link: Int, state: String)]) -> [(link: Int, state: String)] {
            guard unordered else { return sequence }
            return sequence.sorted { (columnOf[$0.link] ?? Int.max, $0.link) < (columnOf[$1.link] ?? Int.max, $1.link) }
        }
        var found: [Int: [(link: Int, state: String)]] = [start: inOrder(events.filter { $0.kind == .start }.map { ($0.link, $0.to) })]
        var byNode: [Int: [SampledHistories.Event]] = [:]
        for event in events where event.kind != .start { byNode[event.node, default: []].append(event) }
        for node in tree.order where node != start {
            guard let parent = tree.parents[node], var sequence = found[parent] else { continue }
            for event in byNode[node] ?? [] {
                switch event.kind {
                case .insertion:
                    var place = 0
                    if let after = event.after, after != 0 {
                        guard let left = sequence.firstIndex(where: { $0.link == after }) else { return nil }
                        place = left + 1
                    }
                    sequence.insert((event.link, event.to), at: place)
                case .deletion:
                    guard let place = sequence.firstIndex(where: { $0.link == event.link }) else { return nil }
                    sequence.remove(at: place)
                case .substitution:
                    guard let place = sequence.firstIndex(where: { $0.link == event.link }) else { return nil }
                    sequence[place].state = event.to
                case .start:
                    break
                }
            }
            found[node] = inOrder(sequence)
        }
        return found
    }

    /// The sample with the alignment its history gives on its tree, in which every column is one
    /// link. The alignment RevBayes writes with a sample (mnAlignment) is the same except where a
    /// link was deleted on a branch and a link inserted to its right on that branch is there at
    /// the lower end: there it has the two links in one column, though they are not homologous.
    /// In the alignment of the history the inserted link has a column of its own, directly to
    /// the right, and the taxa that have it have a gap in the column of the deleted link.
    ///
    /// The characters are those of the alignment that was written (so an ambiguity code stays as
    /// it is); a taxon keeps the order of its residues. The sample is returned as it is if it
    /// has no alignment, if its alignment has the columns of the history already (always so for
    /// an alignment that is fixed), or if the history does not fit the tree.
    func withAlignmentOfHistory(on tree: IndexedTree) -> SampledHistories.Sample {
        guard !taxa.isEmpty, rows.count == taxa.count, !alignmentHasTheColumnsOfTheHistory, let sequences = sequences(in: tree) else { return self }
        var columnOf: [Int: Int] = [:]
        for event in events { if let column = event.column, event.kind == .start || event.kind == .insertion { columnOf[event.link] = column } }
        let internalNodes = Set(tree.parents.values)
        var tipOf: [String: Int] = [:]
        for (node, names) in tree.tips where !internalNodes.contains(node) { if let name = names.first { tipOf[name] = node } }
        let width = columnOf.values.max() ?? 0
        let oldWidth = rows.map { $0.count }.max() ?? 0
        var newRows: [[String]] = []
        for (taxon, row) in zip(taxa, rows) {
            let residues = row.filter { $0 != "-" }
            // (a taxon that does not have the sequence is written as unknown in every column)
            if !residues.isEmpty, residues.count == oldWidth, residues.allSatisfy({ $0 == "?" }) {
                newRows.append(Array(repeating: "?", count: width))
                continue
            }
            guard let node = tipOf[taxon], let links = sequences[node], links.count == residues.count else { return self }
            var newRow = Array(repeating: "-", count: width)
            var last = 0
            for (link, residue) in zip(links, residues) {
                guard let column = columnOf[link.link], column > last, column <= width else { return self }
                newRow[column - 1] = residue
                last = column
            }
            newRows.append(newRow)
        }
        var sample = self
        sample.rows = newRows
        return sample
    }

    /// The sample as text to read: its alignment, then its history, branch by branch from the
    /// node it starts at. The branches are named by the taxa below them if the tree is known.
    func text(tree: IndexedTree?) -> String {
        var lines: [String] = []
        func pad(_ text: String, _ width: Int) -> String { return text + String(repeating: " ", count: max(width - text.count, 0)) }
        func right(_ text: String, _ width: Int) -> String { return String(repeating: " ", count: max(width - text.count, 0)) + text }

        lines.append("Alignment")
        if rows.isEmpty {
            lines.append("    (not written for this sample)")
        } else {
            let nameWidth = (taxa.map { $0.count }.max() ?? 0) + 2
            let cellWidth = (rows.flatMap { $0 }.map { $0.count }.max() ?? 1) + 1
            let length = rows.map { $0.count }.max() ?? 0
            lines.append("    " + pad("", nameWidth) + (1...max(length, 1)).map { right(String($0), cellWidth) }.joined())
            for (taxon, row) in zip(taxa, rows) {
                lines.append("    " + pad(taxon, nameWidth) + row.map { right($0, cellWidth) }.joined())
            }
        }
        lines.append("")
        lines.append("History: \(insertions) \(insertions == 1 ? "insertion" : "insertions"), \(deletions) \(deletions == 1 ? "deletion" : "deletions"), "
                     + "\(substitutions) \(substitutions == 1 ? "substitution" : "substitutions")")
        if let start = startNode {
            let place = tree?.branchName(of: start) ?? "node \(start)"
            let sequence = startSequence
            lines.append("    It starts at \(place) with " + (sequence.isEmpty ? "no residues." : "\(sequence.count) \(sequence.count == 1 ? "residue" : "residues"): " + sequence.joined(separator: " ")))
        } else if events.isEmpty {
            lines.append("    It has no residues and no events.")
        }
        // the events, branch by branch in the order of the tree (by the index of the node if the tree is not known)
        let sequences = tree.flatMap { self.sequences(in: $0) }
        var byNode: [Int: [SampledHistories.Event]] = [:]
        for event in events where event.kind != .start { byNode[event.node, default: []].append(event) }
        let known = tree?.order.filter { byNode[$0] != nil } ?? []
        let nodes = known + byNode.keys.filter { !known.contains($0) }.sorted()
        for node in nodes {
            let length = tree?.lengths[node].map { String(format: " (length %.6f)", $0) } ?? ""
            lines.append("")
            lines.append("    On the branch to \(tree?.branchName(of: node) ?? "node \(node)")\(length)")
            // (RevBayes writes the events of a branch in the order of their times)
            for event in byNode[node] ?? [] {
                let time = event.time.map { String(format: "%.6f", $0) } ?? ""
                let place = event.column.map { "column \($0)" } ?? "no column"
                let change: String
                switch event.kind {
                case .substitution: change = "\(event.from) to \(event.to)"
                case .insertion: change = event.to
                case .deletion: change = event.from
                case .start: change = ""
                }
                lines.append("        " + right(time, 10) + "  " + pad(event.kind.rawValue, 13) + pad(place, 11) + change)
            }
            if let sequence = sequences?[node] {
                lines.append("        The sequence at its end: " + (sequence.isEmpty ? "no residues" : sequence.map { $0.state }.joined(separator: " ")))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - The tool

extension Notification.Name {
    /// The histories a History Set holds were replaced.
    static let historySetDidChange = Notification.Name("historySetDidChange")
}

@objcMembers
class HistorySet: Connectable {

    /// The part of each run, from its start, that is left out of the means as burn-in: from 0 to 0.9.
    dynamic var burninFraction: Double = 0.1 {
        didSet { if burninFraction != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// How often a new Stochastic Mapping Tool or Alignment Set Tool records, in generations.
    static let everyOfANewTool = 100

    /// A history is recorded every so many generations of the chain.
    dynamic var every: Int = HistorySet.everyOfANewTool {
        didSet { if every != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The histories of each alignment of the model, in the order of the model.
    private(set) var histories: [SampledHistories] = []
    /// The trees of the samples, of each tree of the model that an alignment with histories is on.
    private(set) var trees: [SampledTrees] = []

    /// Counts how often the histories were replaced (a window that shows them watches this).
    dynamic private(set) var version: Int = 0

    /// Takes the histories of a run, in place of those it held.
    func take(histories: [SampledHistories], trees: [SampledTrees]) {
        let names = DataMatrix.stateNames(upstreamOf: self)
        let histories = histories.map { record -> SampledHistories in var named = record; named.stateNames = names.isEmpty ? nil : names; return named }
        guard histories != self.histories || trees != self.trees else { return }
        self.histories = histories
        self.trees = trees
        if histories.isEmpty { counted = GrowingTexts(); readTrees = [:]; packedTexts = [] }
        knownCount = nil
        version += 1
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        NotificationCenter.default.post(name: .historySetDidChange, object: self)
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
        guard histories.contains(where: { $0.stateNames != names }) else { return }
        // (the names are not saved with the samples: the document is as it was)
        histories = histories.map { record -> SampledHistories in var named = record; named.stateNames = names; return named }
        version += 1
        NotificationCenter.default.post(name: .historySetDidChange, object: self)
    }

    /// Empties the tool, as the start of a run does.
    func clear() {
        take(histories: [], trees: [])
    }

    /// The number of samples of the first alignment (every alignment has as many). As a chain
    /// runs the tool is given the same files again with lines added: only those are counted.
    var sampleCount: Int {
        if let known = knownCount { return known }
        let count = counted.read(histories.first?.maps ?? [], empty: SampledHistories.Counted()) { $0.adding($1) }.reduce(0) { $0 + $1.samples }
        knownCount = count
        return count
    }
    private var counted = GrowingTexts<SampledHistories.Counted>()
    private var knownCount: Int?

    /// What the tool holds, in words.
    var holds: String {
        let samples = sampleCount
        return "\(samples) \(samples == 1 ? "mapping" : "mappings") of \(histories.count == 1 ? "1 alignment" : "\(histories.count) alignments")"
    }

    /// The MCMC Tool the histories come from.
    var source: MCMC? {
        return analysis.arrows.first { $0.to === self && $0.from is MCMC }?.from as? MCMC
    }

    /// The trees that were read of each tree of the model, by the iteration, for each run. (As a
    /// chain runs, only the trees that were added are read.)
    private var readTrees: [String: (version: Int, texts: GrowingTexts<[Int: String]>, runs: [[Int: String]])] = [:]

    /// The tree of a sample of an alignment, if it was written.
    func tree(of histories: SampledHistories, run: Int, iteration: Int) -> IndexedTree? {
        let name = histories.treeName
        var known = readTrees[name] ?? (-1, GrowingTexts(), [])
        if known.version != version {
            let texts = trees.first { $0.name == name }?.runs ?? []
            known.runs = known.texts.read(texts, empty: [:]) { found, lines in found.merging(IndexedTree.trees(in: String(lines))) { _, new in new } }
            known.version = version
            readTrees[name] = known
        }
        guard run >= 1, run <= known.runs.count, let newick = known.runs[run - 1][iteration] else { return nil }
        return IndexedTree(newick: newick)
    }

    /// Samples larger than this, in bytes of the text RevBayes wrote, are taken apart in the
    /// background by a window that shows them, so that the window is not held up.
    static let mostReadAtOnce = 256 * 1024

    /// For samples in the order they were taken, run by run: the place of each in its run
    /// (from 0), and the number of samples of each run.
    static func places(ofRuns runs: [Int]) -> (place: [Int], sizes: [Int: Int]) {
        var sizes: [Int: Int] = [:], place: [Int] = []
        place.reserveCapacity(runs.count)
        for run in runs {
            place.append(sizes[run, default: 0])
            sizes[run, default: 0] += 1
        }
        return (place, sizes)
    }

    /// Whether a sample of a run is in the burn-in: the first part of the samples of its run.
    static func burninCount(of samples: Int, fraction: Double) -> Int {
        return Int((Double(samples) * min(max(fraction, 0.0), 0.9)).rounded(.down))
    }

    /// The mean numbers of insertions, deletions and substitutions of the histories of one
    /// alignment, over the samples after the burn-in of each run. Nil if there are none.
    func means(of histories: SampledHistories) -> (insertions: Double, deletions: Double, substitutions: Double, samples: Int)? {
        var sums = (0, 0, 0), count = 0
        let samples = histories.samples()
        for run in Set(samples.map { $0.run }) {
            let ofRun = samples.filter { $0.run == run }
            for sample in ofRun.dropFirst(HistorySet.burninCount(of: ofRun.count, fraction: burninFraction)) {
                sums.0 += sample.insertions
                sums.1 += sample.deletions
                sums.2 += sample.substitutions
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return (Double(sums.0) / Double(count), Double(sums.1) / Double(count), Double(sums.2) / Double(count), count)
    }

    /// Ask for the settings of the tool (the information button).
    /// The papers to cite for stochastic mappings.
    static let citations: [Citation] = [.stochasticMapping, .stochasticMappingOfCharacters]

    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Stochastic Mapping Tool"
        alert.informativeText = "The MCMC Tool this tool is connected to records a stochastic mapping of each alignment of the model (a history of its insertions, deletions and substitutions), with the alignment and the tree, every so many generations. The first part of each run is burn-in: its samples are marked as burn-in in the window of the tool. The samples themselves are kept."
        if !histories.isEmpty { alert.informativeText += "\n\nThe set holds \(holds)." }
        let everyLabel = NSTextField(labelWithString: "Record a mapping every:")
        everyLabel.frame = NSRect(x: 0, y: 35, width: 165, height: 17)
        everyLabel.alignment = .right
        let everyField = NSTextField(string: String(every))
        everyField.alignment = .right
        everyField.frame = NSRect(x: 170, y: 32, width: 60, height: 22)
        let everyUnit = NSTextField(labelWithString: "generations")
        everyUnit.frame = NSRect(x: 235, y: 35, width: 100, height: 17)
        let burninLabel = NSTextField(labelWithString: "Burn-in to discard:")
        burninLabel.frame = NSRect(x: 0, y: 3, width: 165, height: 17)
        burninLabel.alignment = .right
        let burninField = NSTextField(string: TypedNumber.percent(burninFraction))
        burninField.alignment = .right
        burninField.frame = NSRect(x: 170, y: 0, width: 60, height: 22)
        let burninUnit = NSTextField(labelWithString: "% of each run")
        burninUnit.frame = NSRect(x: 235, y: 3, width: 100, height: 17)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 56))
        for view in [everyLabel, everyField, everyUnit, burninLabel, burninField, burninUnit] { accessory.addSubview(view) }
        alert.accessoryView = Citation.accessory(HistorySet.citations, introduction: "If you publish stochastic mappings, cite:", below: accessory)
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
        super.init(name: ToolType.historyset.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .histories)]
        self.outlets = [Connector(type: .historySummary)]
    }

    /// What is saved of the histories: the text RevBayes wrote, compressed. (In documents of
    /// before the texts were saved in pieces, all of it was saved as one piece, under "histories".)
    private struct Saved: Codable {
        var histories: [SampledHistories]
        var trees: [SampledTrees]

        /// The texts, in one list: the maps and then the alignments of each variable, and then the trees.
        var texts: [String] {
            get { return histories.flatMap { $0.maps + $0.alignments } + trees.flatMap { $0.runs } }
            set {
                var next = newValue.makeIterator()
                for index in histories.indices {
                    histories[index].maps = histories[index].maps.map { _ in next.next() ?? "" }
                    histories[index].alignments = histories[index].alignments.map { _ in next.next() ?? "" }
                }
                for index in trees.indices { trees[index].runs = trees[index].runs.map { _ in next.next() ?? "" } }
            }
        }
        var textCount: Int { return histories.reduce(0) { $0 + $1.maps.count + $1.alignments.count } + trees.reduce(0) { $0 + $1.runs.count } }
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // (a tool saved before there was a tool that summarizes the mappings has no outlet for one)
        if !outlets.contains(where: { $0.type == .historySummary }) { outlets.append(Connector(type: .historySummary)) }
        if aDecoder.containsValue(forKey: "burninFraction") { burninFraction = aDecoder.decodeDouble(forKey: "burninFraction") }
        if aDecoder.containsValue(forKey: "every") { every = max(aDecoder.decodeInteger(forKey: "every"), 1) }
        carriedStateNames = aDecoder.decodeObject(forKey: "stateNames") as? [String]
        if let frame = aDecoder.decodeObject(forKey: "historiesFrame") as? Data, var saved = try? JSONDecoder().decode(Saved.self, from: frame),
           let pieces = aDecoder.decodeObject(forKey: "historiesPieces") as? [[Data]], pieces.count == saved.textCount {
            let read = pieces.map { PackedText.read($0) }
            if !read.contains(where: { $0 == nil }) {
                saved.texts = read.map { $0?.text ?? "" }
                histories = saved.histories
                trees = saved.trees
                packedTexts = read.compactMap { $0?.packed }
            }
        } else if let stored = aDecoder.decodeObject(forKey: "histories") as? Data,
           let data = try? (stored as NSData).decompressed(using: .zlib) as Data,
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            histories = saved.histories
            trees = saved.trees
        }
    }

    /// The texts as they are saved, each in its pieces: what was added to them since they were
    /// last saved is packed, and no more (see PackedText).
    private var packedTexts: [PackedText] = []
    private var savedPieces: (frame: Data, pieces: [[Data]])? {
        if histories.isEmpty { return nil }
        var saved = Saved(histories: histories, trees: trees)
        let pieces = PackedText.pack(saved.texts, into: &packedTexts, budget: PackedText.budget)
        saved.texts = []
        // (the keys in one order every time, so that a document that did not change is saved the same)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let frame = try? encoder.encode(saved) else { return nil }
        return (frame, pieces)
    }

    /// How many bytes the histories take as they are saved.
    var savedSize: Int { return savedPieces?.pieces.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } } ?? 0 }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(burninFraction, forKey: "burninFraction")
        coder.encode(every, forKey: "every")
        if let names = histories.first(where: { $0.stateNames != nil })?.stateNames ?? carriedStateNames { coder.encode(names, forKey: "stateNames") }
        if let saved = savedPieces {
            coder.encode(saved.frame, forKey: "historiesFrame")
            coder.encode(saved.pieces, forKey: "historiesPieces")
        }
    }
}

// MARK: - The window

/// The viewer of a History Set (the Stochastic Mapping Tool): a menu of the alignments, a chooser
/// of the sample, and the mapping of that sample drawn on its tree or written as text. The tree
/// or the text takes the rest of the window and follows its size.
final class HistorySetWindowController: NSWindowController {

    let tool: HistorySet
    /// The alignment whose mappings are shown.
    let alignmentPopup = NSPopUpButton()
    let textView = NSTextView()
    /// The mapping of the sample drawn on its tree, and what chooses between the tree and the text
    /// and between all sites and one.
    let treeView = MappingTreeView()
    let viewChoice = NSSegmentedControl(labels: ["Tree", "Text"], trackingMode: .selectOne, target: nil, action: nil)
    let showPopup = NSPopUpButton()
    let siteField = NSTextField(string: "1")
    let siteStepper = NSStepper()
    private let siteCountLabel = NSTextField(labelWithString: "")
    let treeScroll = NSScrollView()
    let textScroll = NSScrollView()
    /// The site that is shown when one site is (from 1).
    private(set) var site = 1
    /// The sample that is shown, with its tree if that was recorded.
    private var shownSample: (sample: SampledHistories.Sample, tree: IndexedTree?)?
    let slider = NSSlider()
    let stepper = NSStepper()
    let sampleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var observers: [NSKeyValueObservation] = []

    /// The samples of the alignment that is selected.
    private(set) var samples: [SampledHistories.Sample] = []
    /// The states of the model of that alignment, in their order: each has its own color if they are fewer than 25.
    private(set) var modelStates: [String] = []
    /// The Rev name of the alignment whose samples are shown.
    private var shownName: String?
    /// What the samples that are shown were read from.
    private var shownRecord: SampledHistories?
    /// The place of each sample in its run, and the number of samples of each run.
    private var places: [Int] = [], runSizes: [Int: Int] = [:]

    /// The samples of an alignment, taken apart, with what is shown of them.
    private struct Read {
        var samples: [SampledHistories.Sample]
        var modelStates: [String]
        var hasIndels: Bool
        var places: [Int]
        var runSizes: [Int: Int]

        init(_ record: SampledHistories?) {
            let samples = record?.samples() ?? []
            self.samples = samples
            modelStates = record.map { $0.shownStates ?? SampledHistories.statesSeen(in: samples) } ?? []
            // an alignment that is fixed (an ordinary substitution model) has substitutions only: no
            // character is inserted or deleted, so there are no hidden histories to show
            hasIndels = samples.isEmpty || samples.contains { $0.events.contains { $0.kind == .insertion || $0.kind == .deletion } }
            (places, runSizes) = HistorySet.places(ofRuns: samples.map { $0.run })
        }
    }

    /// Long samples are taken apart here, not on the main thread.
    private let readQueue = DispatchQueue(label: "macgui.historyset.read", qos: .userInitiated)
    /// Counts what was asked to be shown; true while samples are being taken apart.
    private var asked = 0, isReading = false

    init(tool: HistorySet) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 380)
        super.init(window: window)
        buildContent()
        observers = [
            tool.observe(\HistorySet.version, options: [.new]) { [weak self] _, _ in self?.reload() },
            // (the burn-in changes only how the sample that is shown is marked)
            tool.observe(\HistorySet.burninFraction, options: [.new]) { [weak self] _, _ in
                guard let self = self else { return }
                self.show(sample: self.slider.integerValue)
            },
        ]
        reload()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("HistorySetWindowController is created in code")
    }

    private func buildContent() {
        alignmentPopup.target = self
        alignmentPopup.action = #selector(alignmentChosen(_:))
        alignmentPopup.toolTip = "The alignment whose mappings are shown."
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

        // the tree, and what it shows
        viewChoice.selectedSegment = 0
        viewChoice.target = self
        viewChoice.action = #selector(viewChosen(_:))
        viewChoice.toolTip = "Tree: the mapping drawn on the tree of the sample. Text: the alignment and the events, branch by branch."
        showPopup.addItems(withTitles: ["All sites", "One site", "Hidden histories"])
        // (Hidden histories is switched off for an alignment that has none: see showAlignment)
        showPopup.autoenablesItems = false
        showPopup.target = self
        showPopup.action = #selector(whatToShowChosen(_:))
        // (a tooltip for each item of the menu, and the three together for the menu when it is closed)
        let showTips = ["A mark at every insertion, deletion and substitution.",
                        "The branches in the color of the state of the site.",
                        "Under some models, a character can be lost in all lineages. This option shows these hidden histories."]
        for (item, tip) in zip(showPopup.itemArray, showTips) { item.toolTip = tip }
        showPopup.toolTip = zip(showPopup.itemTitles, showTips).map { "\($0): \($1)" }.joined(separator: "\n")
        siteField.alignment = .right
        siteField.target = self
        siteField.action = #selector(siteChosen(_:))
        siteField.toolTip = "The site (character) of the alignment of this sample that is shown."
        siteStepper.minValue = 1
        siteStepper.maxValue = 1
        siteStepper.increment = 1
        siteStepper.valueWraps = false
        siteStepper.target = self
        siteStepper.action = #selector(siteChosen(_:))
        siteCountLabel.textColor = .secondaryLabelColor
        let rest = NSView()
        rest.setContentHuggingPriority(.init(1), for: .horizontal)
        let viewRow = NSStackView(views: [viewChoice, showPopup, siteField, siteStepper, siteCountLabel, rest])
        viewRow.orientation = .horizontal
        viewRow.distribution = .fill
        viewRow.spacing = 8
        siteField.widthAnchor.constraint(equalToConstant: 52).isActive = true

        treeScroll.documentView = treeView
        treeScroll.hasVerticalScroller = true
        treeScroll.borderType = .bezelBorder
        treeScroll.drawsBackground = true
        treeScroll.backgroundColor = .textBackgroundColor
        treeScroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(treeAreaChanged(_:)), name: NSView.frameDidChangeNotification, object: treeScroll.contentView)

        textView.isEditable = false
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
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

        // The rows of controls are at the top, the line of status at the bottom. The tree and the
        // text are in the same place between them, one of the two hidden, and take all the room
        // that is left: they follow the size of the window.
        guard let content = window?.contentView else { return }
        let margin: CGFloat = 14
        for view in [sampleRow, viewRow, treeScroll, textScroll, statusLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
            ])
        }
        NSLayoutConstraint.activate([
            sampleRow.topAnchor.constraint(equalTo: content.topAnchor, constant: margin),
            viewRow.topAnchor.constraint(equalTo: sampleRow.bottomAnchor, constant: 8),
            treeScroll.topAnchor.constraint(equalTo: viewRow.bottomAnchor, constant: 8),
            textScroll.topAnchor.constraint(equalTo: treeScroll.topAnchor),
            treeScroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            textScroll.bottomAnchor.constraint(equalTo: treeScroll.bottomAnchor),
            // (room is left below the line of status for the help button of the window)
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            alignmentPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
        showChosenView()
    }

    /// Shows what the tool holds now: the menu lists its alignments, and the alignment that was
    /// shown stays chosen if the tool still has it.
    func reload() {
        let chosen = shownName.flatMap { name in tool.histories.firstIndex { $0.name == name } } ?? max(alignmentPopup.indexOfSelectedItem, 0)
        alignmentPopup.removeAllItems()
        // (the items are made one by one: two alignments may have the same name, and a pop-up menu
        // that is given titles keeps only one of each)
        for histories in tool.histories {
            alignmentPopup.menu?.addItem(NSMenuItem(title: histories.listedName, action: nil, keyEquivalent: ""))
        }
        alignmentPopup.isEnabled = !tool.histories.isEmpty
        if !tool.histories.isEmpty { alignmentPopup.selectItem(at: min(chosen, tool.histories.count - 1)) }
        statusLabel.stringValue = tool.histories.isEmpty
            ? "No mappings have been sampled. Connect the tool to an MCMC Tool whose model has an alignment with the distribution dnPhyloCTMC, dnPhyloTKF91 or dnPhyloPIP, and run the analysis."
            : "The set holds \(tool.holds)."
        showAlignment()
    }

    /// The names of the alignments in the menu.
    var alignmentNames: [String] { return alignmentPopup.itemTitles }

    /// Chooses the alignment whose mappings are shown, by its place in the menu (from 0).
    func choose(alignment index: Int) {
        guard index >= 0, index < alignmentPopup.numberOfItems else { return }
        alignmentPopup.selectItem(at: index)
        showAlignment()
    }

    @objc func alignmentChosen(_ sender: Any?) {
        showAlignment()
    }

    /// The alignment that is chosen: its samples are read, and the last of them is shown.
    /// (Samples that are long are taken apart in the background; what was shown stays until they are.)
    private func showAlignment() {
        let row = alignmentPopup.indexOfSelectedItem
        let record = row >= 0 && row < tool.histories.count ? tool.histories[row] : nil
        asked += 1
        if record == shownRecord, record != nil {
            show(sample: slider.integerValue)   // nothing new of this alignment (its trees may be)
            return
        }
        let size = record.map { ($0.maps + $0.alignments).reduce(0) { $0 + $1.utf8.count } } ?? 0
        if size <= HistorySet.mostReadAtOnce {
            take(Read(record), of: record)
            return
        }
        if record?.name != shownName { sampleLabel.stringValue = "Reading the samples…" }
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
    private func take(_ read: Read, of record: SampledHistories?) {
        // (as a chain runs, samples are added: someone who is looking at an earlier sample of the same
        // alignment stays on it; otherwise the last sample is shown)
        let name = record?.name
        let stays = name != nil && name == shownName && !samples.isEmpty && slider.integerValue < samples.count
        let shown = slider.integerValue
        shownName = name
        shownRecord = record
        samples = read.samples
        modelStates = read.modelStates
        (places, runSizes) = (read.places, read.runSizes)
        let count = max(samples.count, 1)
        slider.maxValue = Double(count)
        stepper.maxValue = Double(count)
        slider.isEnabled = samples.count > 1
        stepper.isEnabled = samples.count > 1
        let hasIndels = read.hasIndels
        showPopup.item(at: 2)?.isEnabled = hasIndels
        if !hasIndels, showPopup.indexOfSelectedItem == 2 { showPopup.selectItem(at: 0) }
        show(sample: stays ? shown : samples.count)
    }

    /// Shows one sample of the alignment that is chosen (counted from 1).
    func show(sample number: Int) {
        guard !samples.isEmpty else {
            slider.integerValue = 1
            stepper.integerValue = 1
            sampleLabel.stringValue = ""
            textView.string = ""
            shownSample = nil
            showTree()
            return
        }
        let index = min(max(number, 1), samples.count) - 1
        slider.integerValue = index + 1
        stepper.integerValue = index + 1
        var sample = samples[index]
        let isBurnin = places[index] < HistorySet.burninCount(of: runSizes[sample.run] ?? 0, fraction: tool.burninFraction)
        let runs = runSizes.count
        sampleLabel.stringValue = "\(index + 1) of \(samples.count): generation \(sample.iteration)" + (runs > 1 ? " of run \(sample.run)" : "") + (isBurnin ? " (burn-in)" : "")
        // (the alignment the samples are of, which is not the one in the menu while that one is being read)
        guard let histories = shownRecord else { return }
        let tree = tool.tree(of: histories, run: sample.run, iteration: sample.iteration)
        // (the alignment that is shown is that of the history: every column is one link)
        if let tree = tree { sample = sample.withAlignmentOfHistory(on: tree) }
        textView.string = "\(histories.listedName), generation \(sample.iteration)" + (runs > 1 ? " of run \(sample.run)" : "") + "\n\n"
            + sample.text(tree: tree)
        textView.scroll(.zero)
        shownSample = (sample, tree)
        showTree()
    }

    @objc func sampleChosen(_ sender: NSControl) {
        show(sample: sender.integerValue)
    }

    // MARK: The tree

    /// What of the mapping the tree shows: all sites, one site, or the hidden histories (the residues that are in no site).
    var selection: MappedTree.Selection {
        switch showPopup.indexOfSelectedItem {
        case 1: return .site(site)
        case 2: return .unaligned
        default: return .all
        }
    }

    /// Chooses what the tree shows.
    func choose(_ selection: MappedTree.Selection) {
        switch selection {
        case .all:
            showPopup.selectItem(at: 0)
        case .site(let number):
            showPopup.selectItem(at: 1)
            site = number
        case .unaligned:
            showPopup.selectItem(at: 2)
        }
        showTree()
    }

    /// Draws the sample that is shown on its tree. The alignment of each sample has its own number
    /// of sites: a site that the sample does not have becomes its last.
    private func showTree() {
        let count = shownSample.map { MappedTree.siteCount(of: $0.sample) } ?? 0
        site = min(max(site, 1), max(count, 1))
        let oneSite = showPopup.indexOfSelectedItem == 1
        siteStepper.maxValue = Double(max(count, 1))
        siteStepper.integerValue = site
        siteField.integerValue = site
        siteField.isEnabled = oneSite && count > 0
        siteStepper.isEnabled = oneSite && count > 1
        siteCountLabel.stringValue = count > 0 ? "of \(count) \(count == 1 ? "site" : "sites")" : ""
        guard let shown = shownSample else {
            treeView.mapped = nil
            treeView.message = ""
            return
        }
        guard let tree = shown.tree else {
            treeView.mapped = nil
            treeView.message = "The tree of this sample was not recorded, so the mapping cannot be drawn on it. Choose Text to read the mapping."
            return
        }
        treeView.mapped = MappedTree(sample: shown.sample, tree: tree, selection: selection, modelStates: modelStates)
    }

    private func showChosenView() {
        let isTree = viewChoice.selectedSegment == 0
        treeScroll.isHidden = !isTree
        textScroll.isHidden = isTree
        for view in [showPopup, siteField, siteStepper, siteCountLabel] as [NSView] { view.isHidden = !isTree }
        if isTree { treeView.fitToClipView() }
    }

    @objc func viewChosen(_ sender: Any?) {
        showChosenView()
    }

    @objc func whatToShowChosen(_ sender: Any?) {
        showTree()
    }

    @objc func siteChosen(_ sender: NSControl) {
        // (a site typed in the field shows that site, whatever was shown before)
        if sender === siteField { showPopup.selectItem(at: 1) }
        site = sender.integerValue
        showTree()
    }

    @objc private func treeAreaChanged(_ notification: Notification) {
        treeView.fitToClipView()
    }
}
