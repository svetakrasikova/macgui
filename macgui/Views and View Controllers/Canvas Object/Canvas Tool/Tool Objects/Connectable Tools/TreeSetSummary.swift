//
//  TreeSetSummary.swift
//  macgui
//
//  The Tree Set Summary tool: shows one tree that sums up the trees of the
//  Tree Set tool connected to it: their majority-rule consensus, or the MAP
//  or MCC tree that RevBayes makes of them.
//
//  Its information button sets which tree that is, and how it is made; its
//  inspector shows the tree.
//

import Cocoa

@objcMembers
class TreeSetSummary: Connectable {

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.treesetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treeSummary), Connector(type: .treedata)]
        self.outlets = [Connector(type: .treedata), Connector(type: .parameterSamples), Connector(type: .treeDiagnosis)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: "threshold") {
            threshold = TreeSetSummary.acceptable(aDecoder.decodeDouble(forKey: "threshold"))
        }
        drawsBranchLengths = aDecoder.decodeBool(forKey: "drawsBranchLengths")
        showsNodeAges = !aDecoder.decodeBool(forKey: "hidesNodeAges")
        kind = (aDecoder.decodeObject(forKey: "kind") as? String).flatMap { Kind(rawValue: $0) } ?? .consensus
        options = aDecoder.decodeObject(forKey: "options") as? String ?? ""
        givenTree = aDecoder.decodeObject(forKey: "givenTree") as? Tree
        // (a tool saved before its tree could be given to a Model Tool has no outlet for it)
        if !outlets.contains(where: { $0.type == .treedata }) { outlets.append(Connector(type: .treedata)) }
        // (nor an inlet for a tree to look for among the trees: the tree data were simulated on, say)
        if !inlets.contains(where: { $0.type == .treedata }) { inlets.append(Connector(type: .treedata)) }
        // (nor an outlet for whether the tree that is looked for is in the credible set)
        if !outlets.contains(where: { $0.type == .parameterSamples }) { outlets.append(Connector(type: .parameterSamples)) }
        outlets = Connector.withTreeDiagnosis(outlets)
        if !outlets.contains(where: { $0.type == .treeDiagnosis }) { outlets.append(Connector(type: .treeDiagnosis)) }
        runsSeparately = aDecoder.decodeBool(forKey: "runsSeparately")
        if let name = aDecoder.decodeObject(forKey: "treeForStates") as? String, let choice = TreeForStates(rawValue: name) { treeForStates = choice }
        if aDecoder.containsValue(forKey: "level") { level = TreeSetSummary.acceptableLevel(aDecoder.decodeDouble(forKey: "level")) }
    }

    /// The tree the tool gives to a Model Tool connected to its outlet: the summary tree as it was
    /// last made for that. (RevBayes makes the MAP and MCC trees, and cannot be asked for one while
    /// it runs a chain; so the tree is made when the model is about to be run, and kept.)
    private(set) var givenTree: Tree?

    /// Make the tree that is given to a Model Tool anew. The tree it gave before is kept if no tree
    /// can be made now. Trees of the states of a character are not given: they are the tree of the
    /// model they came from.
    func makeGivenTree() {
        guard !kind.isOfStates, let made = try? summaryTree() else { return }
        givenFrom = whatTheTreeIsMadeFrom
        if givenTree !== made.tree {
            givenTree = made.tree
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// What the tree that is given was made from: the settings of the tool and the trees it
    /// had. (Not kept with the document: the tree of a document that is opened is made again
    /// when it is next asked for, if there are trees to make it from.)
    private var givenFrom: String?

    /// The settings and the trees a summary tree is made from now, as a text to compare.
    var whatTheTreeIsMadeFrom: String {
        let trees = self.trees
        let last = trees.last.map { String(ObjectIdentifier($0).hashValue) } ?? "none"
        let outgroup = source?.outgroup.joined(separator: ",") ?? ""
        return [kind.rawValue, String(threshold), String(level), options, treeForStates.rawValue, String(trees.count), last, outgroup,
                String(source?.keepsRootOfTrees ?? false)].joined(separator: "|")
    }

    /// The tree that is given, made again if the settings of the tool or the trees it sums up
    /// have changed since it was made: a Root Tool or a Compare Trees tool behind this one
    /// works on the tree the tool shows. (RevBayes makes some of these trees: it is not asked
    /// while it is running a chain, and the tree is then the one made last.)
    func currentGivenTree() -> Tree? {
        if AnalysisRunner.runningAnalysis == nil, givenTree == nil || givenFrom != whatTheTreeIsMadeFrom { makeGivenTree() }
        return givenTree
    }

    /// Which tree sums up the trees.
    enum Kind: String, CaseIterable {
        /// The groups found in more than a share of the trees, worked out here.
        case consensus
        /// The tree that was sampled most often (RevBayes' mapTree).
        case map
        /// The sampled tree whose groups are the best supported (RevBayes' mccTree).
        case mcc
        /// The tree of the model with the states sampled for its nodes summed up on it (RevBayes' ancestralStateTree).
        case ancestralStates
        /// The tree of the model with the sampled histories of the character summed up along its branches (RevBayes' characterMapTree).
        case characterMap
        /// The trees that were sampled most often, which together hold a share (95%, say) of the probability: worked out here.
        case credibleSet

        var title: String {
            switch self {
            case .consensus: return "Consensus tree"
            case .map: return "Maximum a posteriori (MAP) tree"
            case .mcc: return "Maximum clade credibility (MCC) tree"
            case .ancestralStates: return "Ancestral states on the tree"
            case .characterMap: return "Character histories on the tree"
            case .credibleSet: return "Credible set of trees"
            }
        }

        /// The function of RevBayes that makes the tree.
        var revName: String {
            switch self {
            case .consensus: return "consensusTree"
            case .map: return "mapTree"
            case .mcc: return "mccTree"
            case .ancestralStates: return "ancestralStateTree"
            case .characterMap: return "characterMapTree"
            case .credibleSet: return "credibleSet"      // (not a function of RevBayes)
            }
        }

        /// Whether the tree is made of the states an analysis sampled (not of its trees).
        var isOfStates: Bool { return self == .ancestralStates || self == .characterMap }

        /// The monitor of RevBayes that records what the tree is made of.
        var monitor: String? {
            switch self {
            case .ancestralStates: return "mnJointConditionalAncestralState"
            case .characterMap: return "mnStochasticCharacterMap"
            default: return nil
            }
        }

        init?(revName: String) {
            guard let kind = Kind.allCases.first(where: { $0.revName == revName }) else { return nil }
            self = kind
        }
    }

    var kind: Kind = .consensus {
        didSet { if kind != oldValue { cached = nil; NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// Further arguments for RevBayes' mapTree or mccTree, as they are written
    /// in Rev: "conditionalAges=TRUE, mean=FALSE". Empty for RevBayes' own choices.
    var options: String = "" {
        didSet { if options != oldValue { cached = nil; NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// Whether the consensus tree is drawn with its branches as long as their mean lengths.
    var drawsBranchLengths: Bool = false {
        didSet { if drawsBranchLengths != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// Whether the nodes of the summary are given their ages, with the interval that holds 95% of
    /// the ages each has in the sampled trees, if those are trees with times (see NodeAges).
    var showsNodeAges: Bool = true {
        didSet { if showsNodeAges != oldValue { cached = nil; NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// Whether the trees that are summed up are trees with times, so that their nodes have ages.
    var treesHaveTimes: Bool {
        guard !kind.isOfStates, source?.keepsRootOfTrees == true else { return false }
        return NodeAges.tipAges(of: trees) != nil
    }

    /// Give the summary tree the ages of its nodes, if that is asked for and the trees have times.
    private func dated(_ tree: Tree, setsHeights: Bool) -> Tree {
        tree.hasNodeAges = false
        if showsNodeAges, source?.keepsRootOfTrees == true { NodeAges.date(tree, from: trees, setsHeights: setsHeights) }
        return tree
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(threshold, forKey: "threshold")
        coder.encode(drawsBranchLengths, forKey: "drawsBranchLengths")
        coder.encode(!showsNodeAges, forKey: "hidesNodeAges")
        coder.encode(kind.rawValue, forKey: "kind")
        coder.encode(options, forKey: "options")
        coder.encode(givenTree, forKey: "givenTree")
        coder.encode(level, forKey: "level")
        coder.encode(runsSeparately, forKey: "runsSeparately")
        coder.encode(treeForStates.rawValue as NSString, forKey: "treeForStates")
    }

    /// The tree that the states or the histories of a character are drawn on, if the tree of the
    /// model was sampled too: there is then no one tree of the model, and the states are summed
    /// up over the sampled trees on a tree that sums those up.
    enum TreeForStates: String, CaseIterable {
        case mcc, map

        var title: String { return self == .mcc ? "MCC tree" : "MAP tree" }

        /// The function of RevBayes that makes the tree.
        var revName: String { return self == .mcc ? "mccTree" : "mapTree" }
    }

    var treeForStates: TreeForStates = .mcc {
        didSet { if treeForStates != oldValue { cached = nil; NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    // MARK: - Each run on its own

    /// Whether each run of the chain is summed up on its own, as well as all of them together:
    /// a tree for each run, to see whether the runs agree. (The tree given to a Model Tool is
    /// always that of all the runs.)
    var runsSeparately: Bool = false {
        didSet { if runsSeparately != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The trees of each run the Tree Set passes on, without its burn-in, if each run is summed
    /// up on its own and there are several; nil otherwise.
    var treesOfRuns: [[Tree]]? {
        guard runsSeparately, !kind.isOfStates, let runs = source?.summarizedRuns.filter({ !$0.isEmpty }), runs.count > 1 else { return nil }
        return runs
    }

    /// The summary tree of each run, in the order of the runs; nil if the runs are not summed
    /// up on their own. For a credible set it is the most probable tree of each run, whose
    /// weight is its probability in that run.
    func summaryTreesOfRuns() throws -> [(tree: Tree, treeCount: Int, title: String)]? {
        guard let runs = treesOfRuns, let source = source else { return nil }
        let rooted = source.keepsRootOfTrees, outgroup = source.outgroup
        var made: [(tree: Tree, treeCount: Int, title: String)] = []
        for (index, trees) in runs.enumerated() {
            let run = "Run \(index + 1)"
            switch kind {
            case .consensus:
                guard let consensus = MajorityRuleConsensus(trees: trees, threshold: threshold, outgroup: outgroup, rooted: rooted) else { throw SummaryError.noTrees }
                made.append((consensus.tree, consensus.treeCount, "\(run): consensus of \(consensus.treeCount) trees"))
            case .credibleSet:
                guard let set = CredibleSetOfTrees(trees: trees, level: level, outgroup: outgroup, rooted: rooted), let first = set.members.first else { throw SummaryError.noTrees }
                made.append((first.tree, set.treeCount, String(format: "%@: most probable tree (probability %.3g) of %d trees", run, first.probability, set.treeCount)))
            case .map, .mcc:
                var tree: Tree?
                var said = ""
                for outgroup in (rooted ? [[]] : [outgroup, []]) where tree == nil {
                    (tree, said) = TreeSetSummary.revSummary(of: trees, function: kind.revName, options: options, rooted: rooted, outgroup: outgroup)
                }
                guard let summed = tree else { throw SummaryError.failed(said) }
                made.append((summed, trees.count, "\(run): \(kind == .map ? "MAP" : "MCC") tree of \(trees.count) trees"))
            case .ancestralStates, .characterMap:
                return nil
            }
        }
        return made
    }

    /// What the credible set of each run is, and whether it holds the tree that is looked for: a line for each run.
    var credibleSetReportOfRuns: [String] {
        guard let runs = treesOfRuns, let source = source else { return [] }
        let reference = referenceTree
        return runs.enumerated().compactMap { index, trees in
            guard let set = CredibleSetOfTrees(trees: trees, level: level, outgroup: source.outgroup, rooted: source.keepsRootOfTrees) else { return nil }
            var line = "Run \(index + 1): \(set.members.count) of \(set.distinct) distinct \(set.distinct == 1 ? "tree" : "trees") (in \(set.treeCount))"
            if let reference = reference, let place = set.place(of: reference.tree) {
                line += String(format: "; the tree of the %@ is %@ the set (probability %.3g)", reference.from, place.inSet ? "in" : "not in", place.probability)
            }
            return line + "."
        }
    }

    // MARK: - The credible set of trees

    /// The share of the probability the credible set holds: 0.95 for the 95% credible set.
    var level: Double = 0.95 {
        didSet { if level != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    static func acceptableLevel(_ level: Double) -> Double {
        return min(max(level, 0.01), 1.0)
    }

    /// The credible set of the trees of the Tree Set tool: compared with their roots if the
    /// Tree Set keeps the roots the trees have of their own, and without them otherwise.
    func credibleSet() -> CredibleSetOfTrees? {
        guard let source = source else { return nil }
        return CredibleSetOfTrees(trees: trees, level: level, outgroup: source.outgroup, rooted: source.keepsRootOfTrees)
    }

    /// A tree to look for among the trees: the first tree of a tool connected to the second
    /// inlet (the tree data were simulated on, or a tree read from a file).
    var referenceTree: (tree: Tree, from: String)? {
        if inletsAreCrossed {
            guard let tool = treeSet(byInlet: false), let tree = tool.trees.first else { return nil }
            return (tree, tool.descriptiveName)
        }
        for connection in analysis.arrows where connection.to === self && connection.type == .treedata {
            if let tool = connection.from as? DataTool, let tree = tool.trees.first {
                return (tree, tool.descriptiveName)
            }
        }
        return nil
    }

    static let coverageName = "true_tree_in_credible_set"
    static let probabilityName = "true_tree_probability"
    static let sizeName = "credible_set_size"

    /// What is said of the tree that is looked for, as numbers: whether it is in the credible
    /// set (1 or 0), its probability among the trees, and how many trees the set has. Nil
    /// unless the tool makes a credible set, has trees, and has a tree of the same taxa to look for.
    func coverageValues() -> [(name: String, value: Double)]? {
        guard kind == .credibleSet, let set = credibleSet(), let reference = referenceTree,
              let place = set.place(of: reference.tree) else { return nil }
        return [(TreeSetSummary.coverageName, place.inSet ? 1 : 0), (TreeSetSummary.probabilityName, place.probability),
                (TreeSetSummary.sizeName, Double(set.members.count))]
    }

    /// Give those numbers to the Number Set tools connected to the outlet, adding them to the
    /// numbers given before: one of each for every time the analysis reaches the tool. In a
    /// loop (data simulated, analyzed, and the credible set made, on each pass) the Number Set
    /// comes to hold a 1 or a 0 for each pass, whose mean is how often the tree was in the set.
    func recordCoverage() {
        guard let values = coverageValues() else { return }
        for connection in analysis.arrows where connection.from === self && connection.type == .parameterSamples {
            guard let numbers = connection.to as? NumberSet else { continue }
            var traces = numbers.traces
            for (name, value) in values {
                if let index = traces.firstIndex(where: { $0.name == name }) {
                    traces[index] = ParameterTrace(name: name, runs: [traces[index].values + [value]])
                } else {
                    traces.append(ParameterTrace(name: name, runs: [[value]]))
                }
            }
            // (these are not the samples of a chain: none of them is burn-in)
            let fedByChain = analysis.arrows.contains { $0.to === numbers && $0.from is MCMC }
            if !fedByChain && numbers.burninFraction != 0 { numbers.burninFraction = 0 }
            numbers.traces = traces
        }
    }

    /// What the credible set is, and whether it holds the tree that is looked for, in words.
    var credibleSetReport: String {
        guard let set = credibleSet() else { return "There are no trees to make a credible set of." }
        func count(_ number: Int, _ one: String, _ many: String) -> String { return number == 1 ? "1 \(one)" : "\(number) \(many)" }
        func share(_ value: Double) -> String { return String(format: "%.3g", value) }
        var lines = [String(format: "The %.4g%% credible set has %@ of the %@ sampled (in %@); the most probable has probability %@.",
                            set.level * 100, count(set.members.count, "tree", "trees"), count(set.distinct, "distinct tree", "distinct trees"),
                            count(set.treeCount, "tree", "trees"), share(set.members.first?.probability ?? 0))]
        lines.append(set.isRooted ? "The trees are compared with their roots." : "The trees are compared without their roots.")
        if let reference = referenceTree {
            switch set.place(of: reference.tree) {
            case .none:
                lines.append("The tree of the \(reference.from) is of other taxa than these trees, and cannot be looked for among them.")
            case .some(let place) where place.rank == nil:
                lines.append("The tree of the \(reference.from) is not in the credible set: it was not sampled at all.")
            case .some(let place):
                let rank = place.rank ?? 0
                let ordinal = rank == 1 ? "the most probable tree" : "tree \(rank) in order of probability"
                lines.append("The tree of the \(reference.from) is \(place.inSet ? "in" : "not in") the credible set: it is \(ordinal) (probability \(share(place.probability))).")
            }
        }
        lines.append(contentsOf: credibleSetReportOfRuns)
        return lines.joined(separator: " ")
    }

    /// A group is in the consensus if it is in more than this share of the
    /// trees: a half for the majority-rule consensus, more for a stricter one.
    /// With less than a half the groups need not fit in one tree: they are taken in the order
    /// of how many trees have them, and a group is kept if it fits with those kept before it.
    var threshold: Double = 0.5 {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    static func acceptable(_ threshold: Double) -> Double {
        return min(max(threshold, 0), 0.9999)
    }

    /// What the consensus is, in a few words.
    var consensusName: String {
        if threshold == 0.5 { return "Majority-rule consensus" }
        return "Consensus of the \(threshold < 0.5 ? "compatible " : "")groups in more than \(TypedNumber.percent(threshold))% of the trees"
    }

    /// The settings of the sheet. Each is used by some kinds of summary only.
    enum SheetSetting: CaseIterable { case threshold, level, options, treeForStates, runsSeparately }

    /// Whether a setting is used by a kind of summary: the sheet lets it be changed only then.
    static func uses(_ setting: SheetSetting, kind: Kind) -> Bool {
        switch setting {
        case .threshold: return kind == .consensus
        case .level: return kind == .credibleSet
        case .options: return kind == .map || kind == .mcc || kind.isOfStates
        case .treeForStates: return kind.isOfStates
        case .runsSeparately: return !kind.isOfStates
        }
    }

    /// What the menu of the kinds does when a kind is chosen.
    // MARK: - What is chosen in the window of the summary

    /// The settings that are chosen in the bar of the window that shows the summary.
    struct Choice: Equatable {
        var kind: Kind
        var threshold: Double
        var level: Double
        var treeForStates: TreeForStates
        var runsSeparately: Bool
        var nodeAges: Bool = true
    }

    var choice: Choice {
        get { return Choice(kind: kind, threshold: threshold, level: level, treeForStates: treeForStates, runsSeparately: runsSeparately, nodeAges: showsNodeAges) }
        set {
            kind = newValue.kind
            threshold = TreeSetSummary.acceptable(newValue.threshold)
            level = TreeSetSummary.acceptableLevel(newValue.level)
            treeForStates = newValue.treeForStates
            runsSeparately = newValue.runsSeparately
            // (the bars of the ages are drawn along the tree when it is drawn by its branch lengths)
            if newValue.nodeAges && !showsNodeAges { drawsBranchLengths = true }
            showsNodeAges = newValue.nodeAges
        }
    }

    /// Whether the chain was run several times, so that each run can be summed up on its own.
    var hasSeveralRuns: Bool {
        return (source?.summarizedRuns.filter { !$0.isEmpty }.count ?? 0) > 1
    }

    /// The summaries of states that the MCMC Tool records the samples for.
    var stateKindsRecorded: [Kind] {
        guard let mcmc = sampler else { return [] }
        return Kind.allCases.filter { kind in
            guard let monitor = kind.monitor else { return false }
            return mcmc.customMonitors.contains { $0.revName == monitor && $0.isEnabled }
        }
    }

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Tree Set Summary"
        let count = trees.count
        let about = source == nil ? "No Tree Set tool is connected." : (count == 1 ? "The Tree Set tool gives 1 tree, after its burn-in." : "The Tree Set tool gives \(count) trees, after its burn-in.")
        alert.informativeText = "This tool summarizes the trees of a Tree Set tool as a single tree or as a credible set of trees. Press the magnifying glass on the tool to see the summary. You choose the kind of summary from the menu at the top of that window, where the settings of each kind are too.\n\nConsensus tree: the tree with the groups of taxa that are found in more than a given percentage of the trees. More than 50% gives the majority-rule consensus; a higher percentage gives a stricter one. With a lower percentage, the groups are taken from the most frequent to the least, and a group is kept only if it fits on the tree with the groups already kept; 0% gives the most resolved tree.\n\nMAP and MCC trees: the MAP tree is the tree that was sampled most often. The MCC tree is the sampled tree whose groups have the highest support. RevBayes makes these two trees, and the options for RevBayes below apply to them and to the summaries of states.\n\nAncestral states and character histories: the states or histories of a character that the MCMC Tool recorded in its last run (with the monitor mnJoint\u{00AD}Conditional\u{00AD}Ancestral\u{00AD}State or mnStochastic\u{00AD}Character\u{00AD}Map), summarized on the tree of the model. If the tree was also sampled, they are summarized over the sampled trees and drawn on their MCC or MAP tree. The trees and the states must then be recorded at the same interval of generations.\n\nCredible set: the most frequently sampled trees that together hold a given percentage of the probability. To see whether the set holds a tree of your own (the tree the data were simulated on, for example), connect the tool that has that tree to the second inlet.\n\nIf the chain was run several times, you can also summarize each run on its own to see whether the runs agree. The window then shows a tree for each run.\n\n\(about)\(kind == .credibleSet && count > 0 ? "\n\n" + credibleSetReport : "")"
        let optionsLabel = NSTextField(labelWithString: "Options for RevBayes:")
        optionsLabel.frame = NSRect(x: 0, y: 3, width: 140, height: 17)
        let optionsField = NSTextField(string: options)
        optionsField.placeholderString = "conditionalAges=TRUE"
        optionsField.frame = NSRect(x: 145, y: 0, width: 220, height: 22)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 395, height: 26))
        accessory.addSubview(optionsLabel)
        accessory.addSubview(optionsField)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if count > 0 || sampler != nil { alert.addButton(withTitle: "Save Tree…") }
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response != .alertSecondButtonReturn else { return }
            self?.options = optionsField.stringValue.trimmingCharacters(in: .whitespaces)
            if response == .alertThirdButtonReturn { self?.saveTree() }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    /// The summary tree as a NEXUS file. A tree RevBayes made is written as
    /// RevBayes wrote it, with what it worked out for each node: the support
    /// of the group, the range of its age, and the mean and range of any
    /// value the sampled trees carry on their branches (rates, say).
    func treeFileText() throws -> String {
        if kind == .credibleSet {
            // every tree of the set, most probable first, each with its probability
            guard let set = credibleSet(), let first = set.members.first else { throw SummaryError.noTrees }
            let taxa = first.tree.taxonNames
            var text = "#NEXUS\n\n[\(credibleSetReport)]\n\nBegin taxa;\n\tDimensions ntax=\(taxa.count);\n\tTaxlabels\n"
                + taxa.map { "\t\t\($0)\n" }.joined() + "\t\t;\nEnd;\n\nBegin trees;\n"
            for (index, member) in set.members.enumerated() {
                text += String(format: "\ttree tree_%d [p = %.6f, cumulative = %.6f] = [&%@]%@\n", index + 1, member.probability, member.cumulative,
                               set.isRooted ? "R" : "U", member.tree.newick)
            }
            return text + "End;\n"
        }
        let made = try summaryTree()
        let taxa = made.tree.taxonNames
        let newick = made.tree.annotatedNewick ?? made.tree.newick
        if let runs = try summaryTreesOfRuns() {
            // the tree of all the runs, and then that of each run
            var text = "#NEXUS\n\nBegin taxa;\n\tDimensions ntax=\(taxa.count);\n\tTaxlabels\n"
                + taxa.map { "\t\t\($0)\n" }.joined() + "\t\t;\nEnd;\n\nBegin trees;\n\ttree summary = [&\(made.tree.isRooted ? "R" : "U")]\(newick)\n"
            for (index, run) in runs.enumerated() {
                text += "\ttree run_\(index + 1) = [&\(run.tree.isRooted ? "R" : "U")]\(run.tree.annotatedNewick ?? run.tree.newick)\n"
            }
            return text + "End;\n"
        }
        return "#NEXUS\n\nBegin taxa;\n\tDimensions ntax=\(taxa.count);\n\tTaxlabels\n"
            + taxa.map { "\t\t\($0)\n" }.joined() + "\t\t;\nEnd;\n\nBegin trees;\n\ttree summary = [&\(made.tree.isRooted ? "R" : "U")]\(newick)\nEnd;\n"
    }

    /// Ask where to save the summary tree, and write it there.
    func saveTree() {
        do {
            if kind == .characterMap {
                // two trees, as RevBayes writes them: the histories, and how sure each stretch is
                _ = try summaryTree()
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.prompt = "Save Here"
                panel.message = "Choose a folder for character.tree and posterior.tree."
                guard panel.runModal() == .OK, let folder = panel.url else { return }
                for file in stateFiles { try file.text.write(to: folder.appendingPathComponent(file.name), atomically: true, encoding: .utf8) }
                return
            }
            let text = try treeFileText()
            let panel = NSSavePanel()
            panel.nameFieldStringValue = ["consensus": "consensus.tre", "map": "map.tre", "mcc": "mcc.tre"][kind.rawValue] ?? (kind == .credibleSet ? "credible_set.trees" : "ancestral_states.tre")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            let alert = NSAlert()
            alert.messageText = "The tree could not be saved."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// The Tree Set tool connected to the inlet.
    var source: TreeSet? {
        // (by the inlet for the trees to sum up: a Tree Set connected to the other inlet gives a tree to look for)
        if inletsAreCrossed, let sampled = treeSet(byInlet: true) { return sampled }
        return treeSet(byInlet: false)
    }

    /// The Tree Set connected to the inlet for the trees to sum up, or to the inlet for a tree to look for.
    private func treeSet(byInlet forTreeToLookFor: Bool) -> TreeSet? {
        for connection in analysis.arrows where connection.to === self && (connection.type == .treedata) == forTreeToLookFor {
            if let treeSet = connection.from as? TreeSet { return treeSet }
        }
        return nil
    }

    /// Whether a tool is given the trees of an analysis: those an MCMC, a parsimony search or a bootstrap makes.
    private func holdsSampledTrees(_ treeSet: TreeSet) -> Bool {
        return analysis.arrows.contains { $0.to === treeSet && ($0.from is MCMC || $0.from is Parsimony || $0.from is Bootstrap) }
    }

    /// Whether the two inlets were connected the other way about: the trees of an analysis to
    /// the inlet for a tree to look for, and a Tree Set that is given no such trees (the tree
    /// data were simulated on) to the inlet for the trees to sum up. The tool then takes each
    /// for what it is, whichever inlet it came by: the two inlets are easily mistaken.
    var inletsAreCrossed: Bool {
        guard let summed = treeSet(byInlet: false), let lookedFor = treeSet(byInlet: true) else { return false }
        return holdsSampledTrees(lookedFor) && !holdsSampledTrees(summed)
    }

    /// The trees that are summarized: those of the Tree Set tool, without their burn-in.
    var trees: [Tree] {
        return source?.summarizedTrees ?? []
    }

    // MARK: - The MAP and MCC trees, made by RevBayes

    /// The title of the first column that has no value in one of the samples of a file of
    /// recorded states, if there is one.
    class func columnWithoutState(in contents: String) -> String? {
        let lines = contents.split(separator: "\n").filter { !$0.hasPrefix("#") }
        guard let titles = lines.first?.split(separator: "\t", omittingEmptySubsequences: false) else { return nil }
        for line in lines.dropFirst() {
            let values = line.split(separator: "\t", omittingEmptySubsequences: false)
            for (column, title) in titles.enumerated() where !title.isEmpty {
                if column >= values.count || values[column].trimmingCharacters(in: .whitespaces).isEmpty { return String(title) }
            }
        }
        return nil
    }

    enum SummaryError: LocalizedError {
        case noTrees
        case failed(String)
        case noStates(String)

        var errorDescription: String? {
            switch self {
            case .noTrees: return "There are no trees to sum up."
            case .noStates(let why): return why
            case .failed(let output): return "RevBayes could not make the tree.\n\n\(output)"
            }
        }
    }

    /// The tree last made by RevBayes, with what it was made of.
    private var cached: (count: Int, last: ObjectIdentifier, rooting: String, tree: Tree, treeCount: Int)?

    /// The summary tree the tool is set to, with the number of trees it is of
    /// and a title for it. The MAP and MCC trees are made by RevBayes (which
    /// takes a moment for many trees, and must not be asked while it is
    /// running an analysis); the consensus is worked out here.
    func summaryTree() throws -> (tree: Tree, treeCount: Int, title: String) {
        if kind == .consensus {
            guard let consensus = consensus() else { throw SummaryError.noTrees }
            let title = threshold == 0.5 ? "Majority-rule consensus of \(consensus.treeCount) trees"
                : "Consensus of \(consensus.treeCount) trees: \(threshold < 0.5 ? "compatible " : "")groups in more than \(TypedNumber.percent(threshold))% of them"
            return (dated(consensus.tree, setsHeights: true), consensus.treeCount, title)
        }
        if kind.isOfStates { return try stateTree() }
        if kind == .credibleSet {
            // (the most probable tree stands for the set where one tree is asked for)
            guard let set = credibleSet(), let first = set.members.first else { throw SummaryError.noTrees }
            return (first.tree, set.treeCount, String(format: "Most probable tree (probability %.3g) of the %.4g%% credible set of %d trees", first.probability, set.level * 100, set.members.count))
        }
        let trees = self.trees
        guard let source = source, let last = trees.last else { throw SummaryError.noTrees }
        let name = kind == .map ? "MAP tree" : "MCC tree"
        // (the tree is made again when the trees change, and when they are rooted another way)
        let rooted = source.keepsRootOfTrees
        let rooting = "\(rooted)|" + source.outgroup.joined(separator: ",")
        if let cached = cached, cached.count == trees.count, cached.last == ObjectIdentifier(last), cached.rooting == rooting {
            return (dated(cached.tree, setsHeights: false), cached.treeCount, "\(name) of \(cached.treeCount) trees")
        }
        var made: Tree?
        var said = ""
        // (trees without a root are drawn rooted on the outgroup; if RevBayes cannot root them so, they are left as they are)
        for outgroup in (rooted ? [[]] : [source.outgroup, []]) where made == nil {
            (made, said) = TreeSetSummary.revSummary(of: trees, function: kind.revName, options: options, rooted: rooted, outgroup: outgroup)
        }
        guard let tree = made else { throw SummaryError.failed(said) }
        cached = (trees.count, ObjectIdentifier(last), rooting, tree, trees.count)
        return (dated(tree, setsHeights: false), trees.count, "\(name) of \(trees.count) trees")
    }

    // MARK: - Ancestral states and character histories, summed up by RevBayes

    /// The MCMC Tool whose samples reach this tool: the one connected to the Tree Set.
    var sampler: MCMC? {
        guard let source = source else { return nil }
        for connection in analysis.arrows where connection.to === source {
            if let mcmc = connection.from as? MCMC { return mcmc }
        }
        return nil
    }

    /// The tree of the model with the sampled states of its nodes, or the
    /// sampled histories of the character, summed up on it. The samples are
    /// those the MCMC Tool's monitor wrote in its last run (mnJointConditionalAncestralState
    /// or mnStochasticCharacterMap): they are in the files of that run, not in the document.
    /// - Parameter folder: the folder of the run, if it is not that of the MCMC Tool's last run.
    func stateTree(in folder: URL? = nil) throws -> (tree: Tree, treeCount: Int, title: String) {
        guard let monitor = kind.monitor else { throw SummaryError.noTrees }
        guard let mcmc = sampler else { throw SummaryError.noStates("Connect the Tree Set tool to an MCMC Tool: the states are those its analysis samples.") }
        let files = mcmc.outputFiles(withExtension: "txt", in: folder)
        guard let samples = files.first(where: { $0.lastPathComponent.hasPrefix("\(MCMC.outputPrefix)_\(monitor)_") }) else {
            let has = mcmc.customMonitors.contains { $0.revName == monitor && $0.isEnabled }
            throw SummaryError.noStates(has ? "Run the analysis first. The sampled states are kept in the files of a run, which are gone when the document is closed."
                                            : "The MCMC Tool does not record the states: add the monitor \(monitor) to it, and run the analysis.")
        }
        // The tree of the model, if it is not sampled. If it is, the states are summed up over the
        // trees the chain sampled, which are in the file of the same run as the states.
        let treeFile = files.first(where: { $0.lastPathComponent == MCMC.stateTreeFileName })
        var sampledTrees: URL?
        if treeFile == nil {
            let wanted = TreeSetSummary.treesFileName(forStatesFile: samples.lastPathComponent)
            sampledTrees = mcmc.outputFiles(withExtension: "trees", in: folder).first { $0.lastPathComponent == wanted }
            guard let trees = sampledTrees else {
                throw SummaryError.noStates("The tree of this model is sampled too, and the states are summed up over the sampled trees. The trees were not recorded: switch on the monitor of the trees in the MCMC Tool, and run the analysis.")
            }
            let treeCount = TreeSetSummary.sampleCount(inFile: trees), stateCount = TreeSetSummary.sampleCount(inFile: samples)
            guard treeCount == stateCount else {
                throw SummaryError.noStates("The tree of this model is sampled too, and the states are summed up over the sampled trees. For that there has to be a tree for each sample of the states, but \(treeCount) trees and \(stateCount) samples of the states were recorded. In the MCMC Tool, set the monitor of the trees and the monitor \(monitor) to record every same number of generations, and run the analysis.")
            }
        }
        // A sample without a state for one of the nodes: RevBayes does not check for this, and the
        // application would stop. (It happens with the distribution dnGLHBDSP.)
        if let missing = TreeSetSummary.columnWithoutState(in: (try? String(contentsOf: samples, encoding: .utf8)) ?? "") {
            throw SummaryError.noStates("RevBayes recorded no state for one of the nodes (\(missing)) in at least one sample, so the tree cannot be made. This is a fault of RevBayes with the distribution of this tree, not of your analysis.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("summary.tree"), second = directory.appendingPathComponent("posterior.tree")
        let drawnOn = directory.appendingPathComponent("drawn_on.tree")
        var arguments = ["tree=summary_tree_read", "ancestral_state_trace_vector=summary_states"]
        if sampledTrees != nil { arguments.append("tree_trace=summary_tree_trace") }
        arguments.append(kind == .ancestralStates ? "file=\(ModelRevGenerator.quoted(output.path))"
                         : "character_file=\(ModelRevGenerator.quoted(output.path)), posterior_file=\(ModelRevGenerator.quoted(second.path))")
        let burnin = min(max(source?.burninFraction ?? 0.25, 0), 0.99)
        arguments.append("burnin=\(burnin)")
        let options = self.options.trimmingCharacters(in: .whitespaces)
        if !options.isEmpty { arguments.append(options) }
        var treeLines: [String] = []
        if let treeFile = treeFile {
            treeLines.append("summary_tree_read = readTrees(\(ModelRevGenerator.quoted(treeFile.path)))[1]")
        } else if let trees = sampledTrees {
            // (the trees are read twice: once to make the tree the states are drawn on, and once with the
            // numbers RevBayes gave their nodes, by which it knows which state is of which node)
            let type = "treetype=\"\(TreeSetSummary.firstTreeIsRooted(inFile: trees) ? "clock" : "non-clock")\""
            treeLines.append("summary_trees = readTreeTrace(\(ModelRevGenerator.quoted(trees.path)), \(type), burnin=\(burnin))")
            treeLines.append("summary_tree_read = \(treeForStates.revName)(summary_trees, file=\(ModelRevGenerator.quoted(drawnOn.path)))")
            treeLines.append("summary_tree_trace = readAncestralStateTreeTrace(\(ModelRevGenerator.quoted(trees.path)), \(type))")
        }
        let script = (treeLines + [
            "summary_states = readAncestralStateTrace(\(ModelRevGenerator.quoted(samples.path)))",
            "summary_tree = \(kind.revName)(\(arguments.joined(separator: ", ")))",
        ]).joined(separator: "\n") + "\n"
        let scriptFile = directory.appendingPathComponent("summary.Rev")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
        } catch {
            throw SummaryError.failed(error.localizedDescription)
        }
        let bridge = (NSApp.delegate as! AppDelegate).coreBridge
        _ = bridge.takeOutput()
        let outcome = bridge.sourceFile(scriptFile.path)
        let printed = bridge.takeOutput() ?? ""
        guard outcome == 0, let text = try? String(contentsOf: output, encoding: .utf8) else { throw SummaryError.failed(MCMC.errorReport(in: printed)) }
        let sampleCount = TreeSetSummary.sampleCount(inFile: samples)
        // (what the title says the states are drawn on, if it is not the tree of the model)
        let over = sampledTrees == nil ? "" : ", on the \(treeForStates.title) of the sampled trees"
        if kind == .characterMap {
            // histories are written along the branches ({state,time:state,time}); the tree shown is the tree itself
            guard let shown = (try? String(contentsOf: treeFile ?? drawnOn, encoding: .utf8)).flatMap({ TreeFileReader.trees(in: $0).first }) else { throw SummaryError.failed(printed) }
            shown.annotatedNewick = nil
            stateFiles = [("character.tree", text)] + ((try? String(contentsOf: second, encoding: .utf8)).map { [("posterior.tree", $0)] } ?? [])
            return (shown, sampleCount, "Character histories of \(sampleCount) samples\(over) (the histories are in the saved files)")
        }
        guard let tree = TreeFileReader.trees(in: text).first else { throw SummaryError.failed(MCMC.errorReport(in: printed)) }
        if let range = text.range(of: #"(?m)^\s*tree [^=]*=\s*(\[&[RU]\])?\s*"#, options: .regularExpression) {
            tree.annotatedNewick = text[range.upperBound...].prefix { $0 != "\n" && $0 != "\r" }.trimmingCharacters(in: .whitespaces)
        }
        // each inner node is named by its most probable state, with how probable it is
        let states = TreeSetSummary.values(of: "anc_state_1", inAnnotatedNewick: text)
        let supports = TreeSetSummary.values(of: "anc_state_1_pp", inAnnotatedNewick: text)
        var inner: [Node] = []
        func visit(_ node: Node) {
            node.descendants.forEach(visit)
            if !node.isLeaf { inner.append(node) }
        }
        visit(tree.root)
        if states.count == inner.count && supports.count == inner.count {
            for (index, node) in inner.enumerated() {
                guard let state = states[index] else { continue }
                node.name = supports[index].flatMap { Double($0) }.map { "\(state) (\(String(format: "%.0f", 100.0 * $0))%)" } ?? state
            }
        }
        stateFiles = []
        return (tree, sampleCount, "Ancestral states of \(sampleCount) samples\(over)")
    }

    /// The number of samples in a file a monitor of RevBayes wrote: its lines, without the comments and the titles.
    class func sampleCount(inFile file: URL) -> Int {
        return max(((try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").filter { !$0.hasPrefix("#") }.count ?? 1) - 1, 0)
    }

    /// Whether the first tree in a file of sampled trees has a root: two branches at its base, not three or more.
    class func firstTreeIsRooted(inFile file: URL) -> Bool {
        guard let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").filter({ !$0.hasPrefix("#") }), lines.count > 1,
              let newick = lines[1].split(separator: "\t").last else { return true }
        var depth = 0, branches = 1, inComment = false
        for character in newick {
            if inComment { inComment = character != "]"; continue }
            switch character {
            case "[": inComment = true
            case "(": depth += 1
            case ")": depth -= 1
            case "," where depth == 1: branches += 1
            default: break
            }
        }
        return branches == 2
    }

    /// The name of the file of sampled trees that is of the same run as a file of sampled states:
    /// "samples_run_2.trees" for "samples_mnJointConditionalAncestralState_1_run_2.txt", and
    /// "samples.trees" if the chain was run once.
    class func treesFileName(forStatesFile name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        if let range = stem.range(of: #"_run_[0-9]+$"#, options: .regularExpression) {
            return "\(MCMC.outputPrefix)\(stem[range]).trees"
        }
        return "\(MCMC.outputPrefix).trees"
    }

    /// The files RevBayes wrote of the character histories, when they were last summed up.
    private var stateFiles: [(name: String, text: String)] = []

    /// The value written under a name after each closing bracket of a tree as
    /// RevBayes annotates it (")[&index=6,anc_state_1=2]:0.05"), in the order
    /// of the brackets; nil where none is written.
    class func values(of key: String, inAnnotatedNewick text: String) -> [String?] {
        var start = text.startIndex
        if let range = text.range(of: #"(?m)^\s*tree [^=]*=\s*(\[&[RU]\])?\s*"#, options: .regularExpression) { start = range.upperBound }
        guard let first = text[start...].firstIndex(of: "(") else { return [] }
        var result: [String?] = []
        var comment: String?
        var open = false        // a closing bracket has been met, and what follows it is of its group
        for character in text[first...] {
            if comment != nil {
                if character == "]" {
                    if open, !result.isEmpty, result[result.count - 1] == nil {
                        for part in comment!.dropFirst(comment!.hasPrefix("&") ? 1 : 0).split(separator: ",") where part.hasPrefix(key + "=") {
                            result[result.count - 1] = String(part.dropFirst(key.count + 1))
                        }
                    }
                    comment = nil
                } else {
                    comment!.append(character)
                }
                continue
            }
            switch character {
            case "[": comment = ""
            case ")":
                result.append(nil)
                open = true
            case "(", ",": open = false
            case ";": return result
            default: break
            }
        }
        return result
    }

    /// The Rev script that sums up the trees of a trace as one tree.
    class func revSummaryScript(trace: URL, output: URL, function: String, options: String, rooted: Bool, outgroup: [String]) -> String {
        var read = "summary_trace = readTreeTrace(\(ModelRevGenerator.quoted(trace.path)), treetype=\"\(rooted ? "clock" : "non-clock")\", burnin=0"
        if !rooted && !outgroup.isEmpty {
            read += ", outgroup=clade(\(outgroup.map { ModelRevGenerator.quoted($0) }.joined(separator: ", ")))"
        }
        read += ")"
        var call = "summary_tree = \(function)(summary_trace, file=\(ModelRevGenerator.quoted(output.path))"
        let options = options.trimmingCharacters(in: .whitespaces)
        if !options.isEmpty { call += ", \(options)" }
        call += ")"
        return read + "\n" + call + "\n"
    }

    /// Have RevBayes sum up trees as one: they are written as a trace of
    /// trees, read by RevBayes and summed up, and the tree it writes is read.
    /// Each group of the tree gets the percentage of the trees that have it as its name.
    /// - Returns: the tree, or nil with what RevBayes printed.
    class func revSummary(of trees: [Tree], function: String, options: String, rooted: Bool, outgroup: [String]) -> (Tree?, String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let trace = directory.appendingPathComponent("trees.trees"), output = directory.appendingPathComponent("summary.tree")
        var table = "Iteration\ttree\n"
        // (a tree RevBayes wrote values on, such as the rates of its branches, is given back as it was written)
        for (index, tree) in trees.enumerated() { table += "\(index)\t\(tree.annotatedNewick ?? tree.newick)\n" }
        let script = revSummaryScript(trace: trace, output: output, function: function, options: options, rooted: rooted, outgroup: outgroup)
        let scriptFile = directory.appendingPathComponent("summary.Rev")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try table.write(to: trace, atomically: true, encoding: .utf8)
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
        } catch {
            return (nil, error.localizedDescription)
        }
        let bridge = (NSApp.delegate as! AppDelegate).coreBridge
        _ = bridge.takeOutput()
        let outcome = bridge.sourceFile(scriptFile.path)
        let printed = bridge.takeOutput() ?? ""
        guard outcome == 0, let text = try? String(contentsOf: output, encoding: .utf8), let tree = TreeFileReader.trees(in: text).first else {
            return (nil, MCMC.errorReport(in: printed))
        }
        // the support of each group, which RevBayes writes as a comment after it
        let supports = TreeSetSummary.posteriors(inAnnotatedNewick: text)
        var inner: [Node] = []
        func visit(_ node: Node) {
            node.descendants.forEach(visit)
            if !node.isLeaf { inner.append(node) }       // in the order their closing brackets are written
        }
        visit(tree.root)
        // the tree as RevBayes wrote it, with what it worked out for each node (ages, rates and their ranges)
        if let range = text.range(of: #"(?m)^\s*tree [^=]*=\s*(\[&[RU]\])?\s*"#, options: .regularExpression) {
            tree.annotatedNewick = text[range.upperBound...].prefix { $0 != "\n" && $0 != "\r" }.trimmingCharacters(in: .whitespaces)
        }
        if supports.count == inner.count {
            for (node, support) in zip(inner, supports) where node.ancestor != nil {
                node.name = support.map { String(format: "%.0f", 100.0 * $0) } ?? ""
            }
        }
        return (tree, printed)
    }

    /// The posterior probability written after each closing bracket of a tree
    /// as RevBayes annotates it (")[&index=6]:0.05[&posterior=0.75]"), in the
    /// order of the brackets; nil where none is written.
    class func posteriors(inAnnotatedNewick text: String) -> [Double?] {
        return values(of: "posterior", inAnnotatedNewick: text).map { $0.flatMap { Double($0) } }
    }

    /// The majority-rule consensus of the trees, or nil if there are none.
    func consensusTree() -> Tree? {
        return consensus()?.tree
    }

    /// The consensus of the trees, rooted as the Tree Set tool says: with
    /// the root the trees have of their own, if they have one and it has not
    /// been set aside there, and otherwise on the outgroup.
    func consensus() -> MajorityRuleConsensus? {
        guard let source = source else { return nil }
        return MajorityRuleConsensus(trees: trees, threshold: threshold, outgroup: source.outgroup, rooted: source.keepsRootOfTrees)
    }
}

/// The ages of the nodes of a tree that sums up sampled trees with times (the trees of a
/// molecular clock, with or without tips of different ages), and how well those ages are known.
///
/// The age of a node is its time before the youngest tip of its tree. A sampled tree has the
/// ages of its nodes in the lengths of its branches, so nothing else is needed to date the
/// summary: no clock rate and no root age (the root age is the age of the root of each tree).
/// For each group of the summary, the ages are those the group has in the sampled trees that
/// have it; the interval is the shortest that holds the given share of them.
enum NodeAges {

    /// The depth of each node below the root, and the taxa of each tip and group.
    private static func measure(_ tree: Tree) -> (depth: [ObjectIdentifier: Double], height: Double, nodes: [Node]) {
        let nodes = tree.tSequence                       // descendants before ancestors
        var depth: [ObjectIdentifier: Double] = [:]
        var height = 0.0
        for node in nodes.reversed() {
            let above = node.ancestor.flatMap { depth[ObjectIdentifier($0)] }
            let own = above.map { $0 + max(node.branchLength, 0) } ?? 0
            depth[ObjectIdentifier(node)] = own
            if node.isLeaf { height = max(height, own) }
        }
        return (depth, height, nodes)
    }

    /// The ages of the tips, by name, if the trees are trees with times: each tip has the same
    /// age in every tree (zero for all of them, if the tips are all of now). Nil otherwise: the
    /// branches of the trees are not times, and their nodes have no ages.
    static func tipAges(of trees: [Tree]) -> [String: Double]? {
        var ages: [String: Double] = [:]
        var tallest = 0.0
        var measured = 0
        for tree in trees {
            let made = measure(tree)
            guard made.height > 0 else { return nil }
            tallest = max(tallest, made.height)
            measured += 1
            for node in made.nodes where node.isLeaf {
                let age = made.height - (made.depth[ObjectIdentifier(node)] ?? 0)
                if let known = ages[node.name] {
                    // (the lengths are written with a few digits, and add up along a path)
                    if abs(known - age) > 1e-3 * tallest + 1e-9 { return nil }
                } else if measured == 1 {
                    ages[node.name] = age
                } else {
                    return nil          // a tree on other taxa
                }
            }
        }
        return ages.isEmpty ? nil : ages
    }

    /// Give the nodes of a summary tree their ages and intervals, from the sampled trees.
    /// - Parameter setsHeights: the nodes of the tree are put at their mean ages (the consensus,
    ///   whose branches are otherwise mean lengths, which do not add up to the same time along
    ///   every path). Without it the tree keeps its branches, and its nodes are where they are.
    /// - Returns: whether the trees are trees with times, so that the tree was dated.
    @discardableResult
    static func date(_ tree: Tree, from trees: [Tree], level: Double = 0.95, setsHeights: Bool) -> Bool {
        tree.hasNodeAges = false
        guard !trees.isEmpty, let tipAges = tipAges(of: trees) else { return false }
        let summaryNodes = tree.tSequence
        guard Set(summaryNodes.filter { $0.isLeaf }.map { $0.name }) == Set(tipAges.keys) else { return false }

        // the groups of the summary
        var groupOf: [ObjectIdentifier: Set<String>] = [:]
        for node in summaryNodes {
            groupOf[ObjectIdentifier(node)] = node.isLeaf ? [node.name] : node.descendants.reduce(into: Set<String>()) { $0.formUnion(groupOf[ObjectIdentifier($1)] ?? []) }
        }
        var sampled: [Set<String>: [Double]] = [:]
        for node in summaryNodes where !node.isLeaf { sampled[groupOf[ObjectIdentifier(node)] ?? []] = [] }

        // the ages those groups have in the sampled trees
        for sample in trees {
            let made = measure(sample)
            var below: [ObjectIdentifier: Set<String>] = [:]
            for node in made.nodes {
                if node.isLeaf { below[ObjectIdentifier(node)] = [node.name]; continue }
                let group = node.descendants.reduce(into: Set<String>()) { $0.formUnion(below[ObjectIdentifier($1)] ?? []) }
                below[ObjectIdentifier(node)] = group
                if sampled[group] != nil { sampled[group]?.append(made.height - (made.depth[ObjectIdentifier(node)] ?? 0)) }
            }
        }

        let own = measure(tree)
        for node in summaryNodes {
            if node.isLeaf {
                node.age = tipAges[node.name]
                node.ageInterval = nil
                node.ageMedian = nil
                node.ageCount = 0
                continue
            }
            let ages = (sampled[groupOf[ObjectIdentifier(node)] ?? []] ?? []).sorted()
            node.ageCount = ages.count
            guard !ages.isEmpty else {
                // (a group none of the sampled trees has: the tree was not made of these trees)
                node.age = own.height - (own.depth[ObjectIdentifier(node)] ?? 0)
                node.ageInterval = nil
                node.ageMedian = nil
                continue
            }
            node.ageInterval = shortestInterval(ofSorted: ages, level: level)
            node.ageMedian = ages.count % 2 == 1 ? ages[ages.count / 2] : (ages[ages.count / 2 - 1] + ages[ages.count / 2]) / 2
            node.age = setsHeights ? ages.reduce(0, +) / Double(ages.count) : own.height - (own.depth[ObjectIdentifier(node)] ?? 0)
        }
        if setsHeights {
            // (the mean age of a group is taken over the trees that have it, so a group can come
            // out a little younger than one inside it: no node is younger than what is below it)
            for node in summaryNodes where !node.isLeaf {
                let oldestBelow = node.descendants.compactMap { $0.age }.max() ?? 0
                node.age = max(node.age ?? oldestBelow, oldestBelow)
            }
            for node in summaryNodes {
                guard let ancestor = node.ancestor, let above = ancestor.age, let age = node.age else { continue }
                node.branchLength = max(above - age, 0)
            }
            tree.drawsBranchLengths.toggle()        // (the tree is laid out again)
            tree.drawsBranchLengths.toggle()
        }
        tree.hasNodeAges = true
        tree.nodeAgeLevel = level
        return true
    }

    /// The shortest interval that holds the given share of the values.
    static func shortestInterval(ofSorted v: [Double], level: Double) -> (lower: Double, upper: Double) {
        guard let first = v.first, let last = v.last else { return (.nan, .nan) }
        let inside = max(Int((min(max(level, 0.0), 1.0) * Double(v.count)).rounded(.up)), 1)
        guard inside < v.count else { return (first, last) }
        var best = 0
        for start in 0...(v.count - inside) where v[start + inside - 1] - v[start] < v[best + inside - 1] - v[best] {
            best = start
        }
        return (v[best], v[best + inside - 1])
    }

    /// The ages of the groups of a dated tree as a table, the oldest first: to copy.
    static func text(of tree: Tree) -> String {
        guard tree.hasNodeAges else { return "" }
        var groupOf: [ObjectIdentifier: [String]] = [:]
        var rows: [(age: Double, line: String)] = []
        let percent = String(format: "%g%%", tree.nodeAgeLevel * 100)
        for node in tree.tSequence {
            if node.isLeaf { groupOf[ObjectIdentifier(node)] = [node.name]; continue }
            let group = node.descendants.flatMap { groupOf[ObjectIdentifier($0)] ?? [] }.sorted()
            groupOf[ObjectIdentifier(node)] = group
            guard let age = node.age else { continue }
            func show(_ value: Double?) -> String { return value.map { String(format: "%.5g", $0) } ?? "" }
            let support = node.isRoot ? "" : node.name
            rows.append((age, [group.joined(separator: " "), support, show(age), show(node.ageMedian), show(node.ageInterval?.lower), show(node.ageInterval?.upper), String(node.ageCount)].joined(separator: "\t")))
        }
        let titles = ["Group", "Support", "Age", "Median age", "\(percent) HPD lower", "\(percent) HPD upper", "Trees"].joined(separator: "\t")
        return titles + "\n" + rows.sorted { $0.age > $1.age }.map { $0.line }.joined(separator: "\n") + "\n"
    }
}

/// The majority-rule consensus of a set of trees on the same taxa: the tree
/// of the groups that are found in more than half of the trees.
///
/// The trees are compared as unrooted trees. A branch of an unrooted tree
/// divides the taxa in two; the division is identified by the side that does
/// not hold the first taxon (in alphabetical order), so that the same branch
/// is recognized however a tree happens to be rooted. The consensus is drawn
/// rooted at that first taxon.
struct MajorityRuleConsensus {

    /// The consensus tree. Each group carries, as the name of its node, the
    /// percentage of the trees that have it.
    let tree: Tree

    /// The groups of the consensus with the proportion of trees that have each, most frequent first.
    let groups: [(taxa: [String], frequency: Double)]

    /// The number of trees that were summarized.
    let treeCount: Int

    /// Whether the trees were compared with their roots (as the trees of a
    /// molecular clock are), so that the groups are those below a branch.
    let isRooted: Bool

    /// - Parameter threshold: a group is kept if it is in more than this
    ///   share of the trees. With a half or more, any two such groups fit in one tree. With less,
    ///   the groups are taken from the most frequent to the least, and a group is kept if it
    ///   fits with those kept before it (it is within one of them, holds it, or shares no taxon).
    /// - Parameter outgroup: the taxa the consensus of trees without a root
    ///   is drawn rooted on; the first taxon in alphabetical order if none.
    /// - Parameter rooted: the trees have roots of their own, which are kept:
    ///   the groups counted are those below each branch, and the consensus
    ///   has its root where the trees have theirs.
    init?(trees: [Tree], threshold: Double = 0.5, outgroup: [String] = [], rooted: Bool = false) {
        let threshold = max(threshold, 0)
        isRooted = rooted
        guard let first = trees.first else { return nil }
        let taxa = first.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted()
        guard taxa.count >= 2 else { return nil }
        let all = Set(taxa)
        let reference = taxa[0]

        // count the divisions of the taxa over the trees
        // (a tree counts by its weight: the equally parsimonious trees of one search count as one)
        var counts: [Set<String>: Double] = [:]
        // The lengths of the branches, added up over the trees, by the taxa a
        // branch has on its far side: for the mean length of each branch of
        // the consensus over the trees that have that branch.
        var lengths: [Set<String>: Double] = [:]
        var used = 0
        var total = 0.0
        for tree in trees {
            var below: [ObjectIdentifier: Set<String>] = [:]
            var divisions = Set<Set<String>>()
            let nodes = tree.tSequence          // descendants before ancestors
            guard Set(nodes.filter { $0.isLeaf }.map { $0.name }) == all else { continue }     // a tree on other taxa
            used += 1
            let weight = max(tree.weight, 0)
            total += weight
            for node in nodes {
                if node.isLeaf {
                    below[ObjectIdentifier(node)] = [node.name]
                    if node.ancestor != nil {
                        // (without roots, the branch to the reference taxon is known by all the others)
                        let key: Set<String> = (!rooted && node.name == reference) ? all.subtracting([reference]) : [node.name]
                        lengths[key, default: 0] += weight * max(node.branchLength, 0)
                    }
                    continue
                }
                var group = Set<String>()
                for descendant in node.descendants {
                    group.formUnion(below[ObjectIdentifier(descendant)] ?? [])
                }
                below[ObjectIdentifier(node)] = group
                if node.ancestor != nil {
                    // (the two branches at a root that only divides a branch are one branch, and add up)
                    let key = rooted ? group : (group.contains(reference) ? all.subtracting(group) : group)
                    lengths[key, default: 0] += weight * max(node.branchLength, 0)
                }
                if rooted {
                    // the taxa below the branch; single taxa and the whole set say nothing
                    if group.count >= 2 && group.count < all.count {
                        divisions.insert(group)
                    }
                    continue
                }
                // the side without the reference taxon; single taxa and the whole set say nothing
                let side = group.contains(reference) ? all.subtracting(group) : group
                if side.count >= 2 && side.count <= all.count - 2 {
                    divisions.insert(side)
                }
            }
            for division in divisions {
                counts[division, default: 0] += weight
            }
        }
        guard used > 0, total > 0 else { return nil }

        // those in more than half of the trees (or more than the share asked for); any two of them fit in one tree
        // (groups in as many trees are taken in an order that is the same every time: the larger
        // first, then by the names of their taxa)
        let frequent = counts.filter { $0.value > total * threshold * (1 + 1e-12) }
            .map { (key: $0.key, value: $0.value, names: $0.key.sorted()) }
            .sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                if a.key.count != b.key.count { return a.key.count > b.key.count }
                return a.names.lexicographicallyPrecedes(b.names)
            }
        // With less than half, two groups may not fit in one tree: a group is kept if, with each
        // group kept before it, it shares no taxon or one is within the other. (Without roots a
        // group is the side of its branch without the reference taxon, so the same holds.)
        var majority: [(key: Set<String>, value: Double)] = []
        for group in frequent {
            let fits = threshold >= 0.5 || majority.allSatisfy { kept in
                kept.key.isDisjoint(with: group.key) || kept.key.isSubset(of: group.key) || group.key.isSubset(of: kept.key)
            }
            if fits { majority.append((group.key, group.value)) }
        }
        groups = majority.map { ($0.key.sorted(), $0.value / total) }
        treeCount = used

        // build the tree: each group hangs from the smallest group that contains it
        let root = Node()
        let everything = rooted ? all : all.subtracting([reference])
        var nodes: [(group: Set<String>, node: Node)] = [(everything, root)]
        for (group, count) in majority.sorted(by: { $0.key.count > $1.key.count }) {
            let node = Node()
            node.name = String(format: "%.0f", 100.0 * count / total)
            node.branchLength = (lengths[group] ?? 0) / count       // the mean over the trees that have the group
            let parent = nodes.filter { group.isSubset(of: $0.group) }.min { $0.group.count < $1.group.count }!.node
            node.ancestor = parent
            parent.descendants.append(node)
            nodes.append((group, node))
        }
        for taxon in taxa where rooted || taxon != reference {
            let leaf = Node()
            leaf.name = taxon
            leaf.branchLength = (lengths[[taxon]] ?? 0) / total
            let parent = nodes.filter { $0.group.contains(taxon) }.min { $0.group.count < $1.group.count }!.node
            leaf.ancestor = parent
            parent.descendants.append(leaf)
        }
        if !rooted {
            // the reference taxon joins at the root
            let referenceLeaf = Node()
            referenceLeaf.name = reference
            referenceLeaf.branchLength = (lengths[all.subtracting([reference])] ?? 0) / Double(used)
            referenceLeaf.ancestor = root
            root.descendants.insert(referenceLeaf, at: 0)
        }
        for (index, node) in root.passDown().enumerated() {
            node.index = index
        }
        let built = Tree(root: root)
        // a consensus of trees without roots is drawn rooted on the outgroup
        tree = (rooted || outgroup.isEmpty) ? built : built.rooted(onOutgroup: outgroup)
    }
}

/// The credible set of a set of trees on the same taxa: the trees that were sampled most
/// often, as few as together hold a given share of the probability.
///
/// Two trees are the same tree if they have the same groups of taxa, whatever the lengths of
/// their branches. Without roots, a group is known by the side of its branch that does not
/// hold the first taxon (as for the consensus), so that a tree is recognized however it is
/// rooted. A tree counts by its weight.
struct CredibleSetOfTrees {

    struct Member {
        /// The tree, with the mean lengths of its branches over the trees that are it. Its weight is its probability.
        let tree: Tree
        /// The share of the trees (by weight) that are this tree.
        let probability: Double
        /// That share, added to those of the more probable trees.
        let cumulative: Double
        /// How many of the trees are this tree.
        let sampled: Int
    }

    /// The trees of the set, most probable first.
    let members: [Member]
    /// How many distinct trees there are among those that were sampled.
    let distinct: Int
    /// The number of trees that were summarized.
    let treeCount: Int
    let level: Double
    let isRooted: Bool

    /// Every distinct tree, by its groups, with its probability: most probable first.
    private let ranking: [(groups: Set<Set<String>>, probability: Double)]
    private let all: Set<String>
    private let reference: String

    /// The groups of a tree that tell it from other trees on the same taxa. Nil for a tree on other taxa.
    static func groups(of tree: Tree, all: Set<String>, reference: String, rooted: Bool) -> Set<Set<String>>? {
        let nodes = tree.tSequence          // descendants before ancestors
        guard Set(nodes.filter { $0.isLeaf }.map { $0.name }) == all else { return nil }
        var below: [ObjectIdentifier: Set<String>] = [:]
        var groups = Set<Set<String>>()
        for node in nodes {
            if node.isLeaf {
                below[ObjectIdentifier(node)] = [node.name]
                continue
            }
            var group = Set<String>()
            for descendant in node.descendants { group.formUnion(below[ObjectIdentifier(descendant)] ?? []) }
            below[ObjectIdentifier(node)] = group
            guard node.ancestor != nil else { continue }
            if rooted {
                if group.count >= 2 && group.count < all.count { groups.insert(group) }
            } else {
                let side = group.contains(reference) ? all.subtracting(group) : group
                if side.count >= 2 && side.count <= all.count - 2 { groups.insert(side) }
            }
        }
        return groups
    }

    init?(trees: [Tree], level: Double = 0.95, outgroup: [String] = [], rooted: Bool = false) {
        guard let first = trees.first else { return nil }
        let taxa = first.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted()
        guard taxa.count >= 2 else { return nil }
        all = Set(taxa)
        reference = taxa[0]
        isRooted = rooted
        self.level = min(max(level, 0), 1)

        // the trees, gathered by their groups, in the order each was first met
        var order: [Set<Set<String>>] = []
        var weights: [Set<Set<String>>: Double] = [:]
        var sampled: [Set<Set<String>>: [Tree]] = [:]
        var used = 0
        var total = 0.0
        for tree in trees {
            guard let groups = CredibleSetOfTrees.groups(of: tree, all: all, reference: reference, rooted: rooted) else { continue }
            used += 1
            let weight = max(tree.weight, 0)
            total += weight
            if weights[groups] == nil { order.append(groups) }
            weights[groups, default: 0] += weight
            sampled[groups, default: []].append(tree)
        }
        guard used > 0, total > 0 else { return nil }
        treeCount = used
        distinct = order.count

        // most probable first; trees that are as probable, in the order they were met
        let place = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let ranked = order.sorted { one, other in
            let a = weights[one] ?? 0, b = weights[other] ?? 0
            return a == b ? (place[one] ?? 0) < (place[other] ?? 0) : a > b
        }
        ranking = ranked.map { ($0, (weights[$0] ?? 0) / total) }

        // as few as hold the share that is asked for
        var chosen: [Member] = []
        var cumulative = 0.0
        for (groups, probability) in ranking {
            guard cumulative < self.level - 1e-12 || chosen.isEmpty else { break }
            cumulative += probability
            let those = sampled[groups] ?? []
            // the tree, with the mean lengths of its branches: the consensus of the trees that are it
            // (every group of which is in all of them)
            // (a tree made here, so that giving it its probability does not touch the trees that were sampled)
            let made = MajorityRuleConsensus(trees: those, threshold: 0.5, outgroup: outgroup, rooted: rooted)?.tree
            made?.weight = probability
            chosen.append(Member(tree: made ?? those[0], probability: probability, cumulative: min(cumulative, 1), sampled: those.count))
        }
        members = chosen
    }

    /// Where a tree is among the trees that were sampled: its place in order of probability
    /// (nil if it was not sampled), its probability, and whether it is in the set. Nil for a
    /// tree on other taxa.
    func place(of tree: Tree) -> (rank: Int?, probability: Double, inSet: Bool)? {
        guard let groups = CredibleSetOfTrees.groups(of: tree, all: all, reference: reference, rooted: isRooted) else { return nil }
        guard let index = ranking.firstIndex(where: { $0.groups == groups }) else { return (nil, 0, false) }
        return (index + 1, ranking[index].probability, index < members.count)
    }
}



// MARK: - The bar of the window that shows the summary

/// The bar across the top of the window that shows a summary: the kind of summary, and the
/// settings that go with that kind.
final class TreeSummaryBar: NSTitlebarAccessoryViewController {

    private(set) weak var summary: TreeSetSummary?
    /// What is chosen in the bar.
    private(set) var choice: TreeSetSummary.Choice
    /// Called when something else is chosen.
    var onChange: ((TreeSetSummary.Choice) -> Void)?

    let kinds = NSPopUpButton(frame: .zero, pullsDown: false)
    let before = NSTextField(labelWithString: "")
    let field = NSTextField(string: "")
    let after = NSTextField(labelWithString: "")
    let drawnLabel = NSTextField(labelWithString: "Drawn on the")
    let drawn = NSPopUpButton(frame: .zero, pullsDown: false)
    let separately = NSButton(checkboxWithTitle: "Each run on its own", target: nil, action: nil)
    let ages = NSButton(checkboxWithTitle: "Node ages", target: nil, action: nil)
    let copyAges = NSButton(title: "Copy Ages", target: nil, action: nil)
    /// The table of the ages of the tree that is shown, to copy (set by what shows the tree).
    var agesText: (() -> String)?

    init(summary: TreeSetSummary) {
        self.summary = summary
        self.choice = summary.choice
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .bottom
    }

    required init?(coder: NSCoder) {
        fatalError("TreeSummaryBar is created in code")
    }

    override func loadView() {
        kinds.addItems(withTitles: TreeSetSummary.Kind.allCases.map { $0.title })
        kinds.target = self
        kinds.action = #selector(kindChosen(_:))
        kinds.toolTip = "The kind of summary that is shown"
        field.alignment = .right
        field.target = self
        field.action = #selector(numberTyped(_:))
        field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        drawn.addItems(withTitles: TreeSetSummary.TreeForStates.allCases.map { $0.title })
        drawn.target = self
        drawn.action = #selector(treeChosen(_:))
        drawn.toolTip = "If the tree was sampled too, the states are summarized over the sampled trees and drawn on this tree"
        separately.target = self
        separately.action = #selector(separatelyToggled(_:))
        separately.toolTip = "Show a tree for each run of the chain after the tree of all the runs, to see whether the runs agree"
        ages.target = self
        ages.action = #selector(agesToggled(_:))
        ages.toolTip = "Draw a bar at each node for the 95% credible interval of its age (the shortest interval that holds 95% of the ages the node has in the sampled trees), along a scale of time"
        copyAges.target = self
        copyAges.action = #selector(copyAgesPressed(_:))
        copyAges.bezelStyle = .rounded
        copyAges.controlSize = .small
        copyAges.toolTip = "Copy the ages of the nodes and their intervals as a table, to paste into a spreadsheet or a text"
        let stack = NSStackView(views: [NSTextField(labelWithString: "Summary:"), kinds, before, field, after, drawnLabel, drawn, separately, ages, copyAges])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.setCustomSpacing(14, after: kinds)
        stack.setCustomSpacing(14, after: after)
        stack.setCustomSpacing(14, after: drawn)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 36))
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        view = bar
        show()
    }

    /// Show the settings of the tool as they are (after a choice that could not be shown).
    func showSettingsOfTool() {
        if let summary = summary { choice = summary.choice }
        show()
    }

    private func show() {
        typealias S = TreeSetSummary
        let kind = choice.kind
        kinds.selectItem(at: S.Kind.allCases.firstIndex(of: kind) ?? 0)
        let hasNumber = S.uses(.threshold, kind: kind) || S.uses(.level, kind: kind)
        for view in [before, field, after] { view.isHidden = !hasNumber }
        if S.uses(.threshold, kind: kind) {
            before.stringValue = "Groups in more than"
            field.stringValue = TypedNumber.percent(choice.threshold)
            after.stringValue = "% of the trees"
            field.toolTip = "More than 50% gives the majority-rule consensus. 0% gives the most resolved tree."
        } else if S.uses(.level, kind: kind) {
            before.stringValue = "The set holds"
            field.stringValue = TypedNumber.percent(choice.level)
            after.stringValue = "% of the probability"
            field.toolTip = "The most frequently sampled trees that together hold this percentage of the probability"
        }
        let hasTree = S.uses(.treeForStates, kind: kind)
        drawnLabel.isHidden = !hasTree
        drawn.isHidden = !hasTree
        drawn.selectItem(at: S.TreeForStates.allCases.firstIndex(of: choice.treeForStates) ?? 0)
        separately.isHidden = !(S.uses(.runsSeparately, kind: kind) && (summary?.hasSeveralRuns ?? false))
        separately.state = choice.runsSeparately ? .on : .off
        // the ages of the nodes: for trees with times, on one tree
        let canDate = !kind.isOfStates && kind != .credibleSet && (summary?.treesHaveTimes ?? false)
        ages.isHidden = !canDate
        ages.state = choice.nodeAges ? .on : .off
        copyAges.isHidden = !(canDate && choice.nodeAges)
    }

    /// Take the number that is typed for the kind that is showing. (What is not a number leaves it as it was.)
    private func takeNumber() {
        guard let typed = field.typedNumber else { return }
        if TreeSetSummary.uses(.threshold, kind: choice.kind) { choice.threshold = TreeSetSummary.acceptable(typed / 100.0) }
        if TreeSetSummary.uses(.level, kind: choice.kind) { choice.level = TreeSetSummary.acceptableLevel(typed / 100.0) }
    }

    /// The window of the bar may be replaced by another when the summary is shown, so that is
    /// done when the control is done with the click.
    private func tell() {
        show()
        let choice = self.choice
        DispatchQueue.main.async { [weak self] in self?.onChange?(choice) }
    }

    @objc func kindChosen(_ sender: Any?) {
        takeNumber()
        choice.kind = TreeSetSummary.Kind.allCases[max(kinds.indexOfSelectedItem, 0)]
        tell()
    }

    @objc func numberTyped(_ sender: Any?) {
        takeNumber()
        tell()
    }

    @objc func treeChosen(_ sender: Any?) {
        choice.treeForStates = TreeSetSummary.TreeForStates.allCases[max(drawn.indexOfSelectedItem, 0)]
        tell()
    }

    @objc func agesToggled(_ sender: Any?) {
        choice.nodeAges = ages.state == .on
        tell()
    }

    @objc func copyAgesPressed(_ sender: Any?) {
        guard let text = agesText?(), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func separatelyToggled(_ sender: Any?) {
        choice.runsSeparately = separately.state == .on
        tell()
    }
}
