//
//  Concatenate.swift
//  macgui
//

import Cocoa

/// Joins the alignments that arrive at its inlet, end to end, into one alignment: the genes
/// of a number of files as one matrix. Alignments of different kinds of data (DNA, RNA,
/// protein) are not joined to one another: there is one alignment for each kind.
///
/// The taxa of the alignments need not be the same. Either every taxon is kept, with missing
/// data (?) where an alignment does not have it, or only the taxa that every alignment has.
class Concatenate: DataTool {

    /// Which taxa the joined alignment has.
    enum TaxaRule: Int, CaseIterable {
        /// Every taxon of any of the alignments: missing data where an alignment lacks it.
        case union
        /// Only the taxa that all of the alignments have.
        case intersection

        var title: String {
            switch self {
            case .union: return "All taxa (missing data where a taxon is not in an alignment)"
            case .intersection: return "Only taxa that are in every alignment"
            }
        }
    }

    /// Where one of the alignments lies in the alignment it was joined into.
    struct Part: Equatable {
        var name: String
        var firstSite: Int
        var lastSite: Int
        /// How many of the taxa of the joined alignment the part has data for.
        var taxa: Int
    }

    /// What was made of the alignments of one kind of data.
    struct Outcome {
        var matrix: DataMatrix
        var parts: [Part]
        /// The taxa that were left out (those not in every alignment), if any were.
        var leftOut: [String]
    }

    static let defaultName = "concatenated"
    static let missing: Character = "?"

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }

    var taxaRule: TaxaRule = .union {
        didSet {
            guard taxaRule != oldValue else { return }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            combine()
        }
    }

    /// The name of the joined alignment. With more than one kind of data, the kind is added to it.
    var matrixName: String = Concatenate.defaultName {
        didSet {
            guard matrixName != oldValue else { return }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            combine()
        }
    }

    /// The alignments that arrive at the inlet, from every tool connected to it.
    private(set) var sourceMatrices: [DataMatrix] = []

    /// What was joined, for each alignment the tool passes on that it made.
    private(set) var outcomes: [Outcome] = []

    /// The alignments that were passed on as they came: of a kind the tool does not join, or the only one of their kind.
    private(set) var passedOn: [DataMatrix] = []

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.concatenate.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: ConnectorType.alignedData)]
        self.outlets = [Connector(type: ConnectorType.alignedData)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        sourceMatrices = aDecoder.decodeObject(forKey: "sourceMatrices") as? [DataMatrix] ?? []
        taxaRule = TaxaRule(rawValue: aDecoder.decodeInteger(forKey: "taxaRule")) ?? .union
        matrixName = aDecoder.decodeObject(forKey: "matrixName") as? String ?? Concatenate.defaultName
        // (what was joined is worked out again: it is not saved)
        let made = Concatenate.concatenate(sourceMatrices, rule: taxaRule, name: matrixName)
        outcomes = made.outcomes
        passedOn = made.passedOn
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(sourceMatrices, forKey: "sourceMatrices")
        coder.encode(taxaRule.rawValue, forKey: "taxaRule")
        coder.encode(matrixName, forKey: "matrixName")
    }

    /// Data arriving from a tool before this one. The tool joins the alignments of every tool
    /// that is connected to it.
    override func propagateAlignedData(data: [DataMatrix] = []) {
        sourceMatrices = data
        combine()
    }

    /// Join the alignments the tool holds, and pass the result on.
    func combine() {
        let made = Concatenate.concatenate(sourceMatrices, rule: taxaRule, name: matrixName)
        outcomes = made.outcomes
        passedOn = made.passedOn
        super.propagateAlignedData(data: made.matrices)
    }

    // MARK: - Joining

    /// The kinds of data whose alignments are joined, in the order their alignments are given.
    static let kinds: [DataType] = [.DNA, .RNA, .Protein]

    /// Join alignments, those of each kind of data with one another. `matrices` is what is
    /// passed on, in the order the kinds first appear: an alignment for each kind (made
    /// here if there was more than one of the kind), and after them the alignments of kinds
    /// that are not joined.
    static func concatenate(_ sources: [DataMatrix], rule: TaxaRule, name: String) -> (matrices: [DataMatrix], outcomes: [Outcome], passedOn: [DataMatrix]) {
        var kindsFound: [DataType] = []
        for matrix in sources where kinds.contains(matrix.dataType) && !kindsFound.contains(matrix.dataType) { kindsFound.append(matrix.dataType) }
        var matrices: [DataMatrix] = []
        var outcomes: [Outcome] = []
        var passedOn: [DataMatrix] = []
        let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName : name.trimmingCharacters(in: .whitespaces)
        for kind in kindsFound {
            let ofKind = sources.filter { $0.dataType == kind }
            // one alignment of a kind has nothing to be joined to
            if ofKind.count == 1 {
                matrices.append(ofKind[0])
                passedOn.append(ofKind[0])
                continue
            }
            let joinedName = kindsFound.count > 1 ? "\(base)_\(kind.rawValue)" : base
            if let outcome = join(ofKind, rule: rule, name: joinedName) {
                matrices.append(outcome.matrix)
                outcomes.append(outcome)
            }
        }
        for matrix in sources where !kinds.contains(matrix.dataType) {
            matrices.append(matrix)
            passedOn.append(matrix)
        }
        return (matrices, outcomes, passedOn)
    }

    /// Join alignments of one kind of data. Nil if no taxon is left (none is in every alignment).
    static func join(_ sources: [DataMatrix], rule: TaxaRule, name: String) -> Outcome? {
        guard let first = sources.first else { return nil }
        // the sequences of each alignment, by taxon, and its number of sites
        var rows: [[String: [Character]]] = []
        var lengths: [Int] = []
        var all: [String] = []
        for matrix in sources {
            var ofMatrix: [String: [Character]] = [:]
            for taxon in matrix.getActiveTaxaNames() {
                ofMatrix[taxon] = Array(matrix.getTaxonData(name: taxon)?.characterDataString() ?? "")
                if !all.contains(taxon) { all.append(taxon) }
            }
            rows.append(ofMatrix)
            lengths.append(ofMatrix.values.map { $0.count }.max() ?? 0)
        }
        let taxa: [String]
        switch rule {
        case .union: taxa = all
        case .intersection: taxa = all.filter { taxon in rows.allSatisfy { $0[taxon] != nil } }
        }
        guard !taxa.isEmpty else { return nil }

        let joined = DataMatrix(name: name)
        joined.dataFileName = name
        joined.stateLabels = first.stateLabels
        for taxon in taxa {
            var sequence: [Character] = []
            for (index, ofMatrix) in rows.enumerated() {
                var part = ofMatrix[taxon] ?? []
                // (missing data for a taxon the alignment does not have, and to the end of a row that is short)
                if part.count < lengths[index] { part += Array(repeating: missing, count: lengths[index] - part.count) }
                sequence += part
            }
            let text = String(sequence)
            let taxonData: TaxonData?
            switch first.dataType {
            case .DNA: taxonData = try? TaxonDataDNA(taxonName: taxon, nucleotideString: text)
            case .RNA: taxonData = try? TaxonDataRNA(taxonName: taxon, nucleotideString: text)
            case .Protein: taxonData = try? TaxonDataProtein(taxonName: taxon, aminoAcidString: text)
            default: taxonData = nil
            }
            guard let data = taxonData, (try? joined.addTaxonData(taxonData: data)) != nil else { return nil }
        }
        // the outgroup of the first alignment that has one of its own, of the taxa that are left
        if let chosen = sources.first(where: { !$0.hasDefaultOutgroup }) {
            joined.outgroupTaxa = chosen.outgroup.filter { taxa.contains($0) }
        }
        var parts: [Part] = []
        var site = 1
        for (index, matrix) in sources.enumerated() {
            parts.append(Part(name: matrix.matrixName, firstSite: site, lastSite: site + lengths[index] - 1,
                              taxa: taxa.filter { rows[index][$0] != nil }.count))
            site += lengths[index]
        }
        return Outcome(matrix: joined, parts: parts, leftOut: all.filter { !taxa.contains($0) })
    }

    // MARK: - What the tool has done, in words

    /// What the tool made of the alignments it was given.
    var summary: String {
        guard !sourceMatrices.isEmpty else { return "No alignments have arrived at the tool yet." }
        var lines: [String] = []
        func count(_ number: Int, _ one: String, _ many: String) -> String { return number == 1 ? "1 \(one)" : "\(number) \(many)" }
        for outcome in outcomes {
            let matrix = outcome.matrix
            let sites = outcome.parts.last?.lastSite ?? 0
            var line = "\(matrix.matrixName): \(count(outcome.parts.count, "alignment", "alignments")) of \(matrix.dataType.rawValue), \(count(matrix.getTaxaNames().count, "taxon", "taxa")), \(count(sites, "site", "sites"))."
            if !outcome.leftOut.isEmpty { line += " \(count(outcome.leftOut.count, "taxon was", "taxa were")) left out as not in every alignment." }
            let incomplete = outcome.parts.filter { $0.taxa < matrix.getTaxaNames().count }.count
            if incomplete > 0 { line += " \(count(incomplete, "alignment lacks", "alignments lack")) some of the taxa, which have missing data there." }
            lines.append(line)
        }
        let kindsWithNone = Concatenate.kinds.filter { kind in
            sourceMatrices.filter { $0.dataType == kind }.count > 1 && !outcomes.contains { $0.matrix.dataType == kind }
        }
        for kind in kindsWithNone {
            lines.append("The alignments of \(kind.rawValue) have no taxon in common, so there is nothing to join.")
        }
        if !passedOn.isEmpty {
            lines.append("Passed on as \(passedOn.count == 1 ? "it" : "they") came (the only one of its kind, or of a kind that is not joined): " + passedOn.map { $0.matrixName }.joined(separator: ", ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    /// Where each alignment lies in the alignment it was joined into, a line for each.
    var partsText: String {
        return outcomes.map { outcome in
            outcome.parts.map { "\(outcome.matrix.matrixName)\t\($0.name)\t\($0.firstSite)-\($0.lastSite)" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    // MARK: - Settings

    /// Choose which taxa the joined alignment has, and its name.
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Concatenate"
        alert.informativeText = "The alignments that arrive at the tool are joined end to end into one alignment. Those of different kinds of data (DNA, RNA, protein) are kept apart: there is one alignment for each kind.\n\n\(summary)"
        let rules = NSPopUpButton(frame: NSRect(x: 0, y: 32, width: 440, height: 26), pullsDown: false)
        rules.addItems(withTitles: TaxaRule.allCases.map { $0.title })
        rules.selectItem(at: TaxaRule.allCases.firstIndex(of: taxaRule) ?? 0)
        let label = NSTextField(labelWithString: "Name of the alignment:")
        label.frame = NSRect(x: 0, y: 3, width: 150, height: 17)
        let field = NSTextField(string: matrixName)
        field.placeholderString = Concatenate.defaultName
        field.frame = NSRect(x: 155, y: 0, width: 285, height: 22)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 60))
        accessory.addSubview(rules)
        accessory.addSubview(label)
        accessory.addSubview(field)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self = self else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            self.matrixName = name.isEmpty ? Concatenate.defaultName : name
            self.taxaRule = TaxaRule.allCases[max(rules.indexOfSelectedItem, 0)]
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }
}
