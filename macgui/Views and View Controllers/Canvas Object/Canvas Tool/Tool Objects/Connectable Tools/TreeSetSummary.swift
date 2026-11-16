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
        self.inlets = [Connector(type: .treeSummary)]
        self.outlets = [Connector(type: .treedata)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: "threshold") {
            threshold = TreeSetSummary.acceptable(aDecoder.decodeDouble(forKey: "threshold"))
        }
        drawsBranchLengths = aDecoder.decodeBool(forKey: "drawsBranchLengths")
        kind = (aDecoder.decodeObject(forKey: "kind") as? String).flatMap { Kind(rawValue: $0) } ?? .consensus
        options = aDecoder.decodeObject(forKey: "options") as? String ?? ""
        givenTree = aDecoder.decodeObject(forKey: "givenTree") as? Tree
        // (a tool saved before its tree could be given to a Model Tool has no outlet for it)
        if !outlets.contains(where: { $0.type == .treedata }) { outlets.append(Connector(type: .treedata)) }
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
        if givenTree !== made.tree {
            givenTree = made.tree
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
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

        var title: String {
            switch self {
            case .consensus: return "Consensus tree"
            case .map: return "Maximum a posteriori (MAP) tree"
            case .mcc: return "Maximum clade credibility (MCC) tree"
            case .ancestralStates: return "Ancestral states on the tree"
            case .characterMap: return "Character histories on the tree"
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

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(threshold, forKey: "threshold")
        coder.encode(drawsBranchLengths, forKey: "drawsBranchLengths")
        coder.encode(kind.rawValue, forKey: "kind")
        coder.encode(options, forKey: "options")
        coder.encode(givenTree, forKey: "givenTree")
    }

    /// A group is in the consensus if it is in more than this share of the
    /// trees: a half for the majority-rule consensus, more for a stricter one.
    /// (With less than a half, the groups need not fit in one tree.)
    var threshold: Double = 0.5 {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    static func acceptable(_ threshold: Double) -> Double {
        return min(max(threshold, 0.5), 0.9999)
    }

    /// What the consensus is, in a few words.
    var consensusName: String {
        return threshold <= 0.5 ? "Majority-rule consensus" : String(format: "Consensus of the groups in more than %.0f%% of the trees", threshold * 100)
    }

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "Tree Set Summary"
        let count = trees.count
        let about = source == nil ? "No Tree Set tool is connected." : (count == 1 ? "The Tree Set tool gives 1 tree, after its burn-in." : "The Tree Set tool gives \(count) trees, after its burn-in.")
        alert.informativeText = "The consensus tree has the groups of taxa that are found in more than a given share of the trees: more than half for the majority-rule consensus, or more for a stricter one. The MAP tree is the tree that was sampled most often, and the MCC tree the sampled tree whose groups are the best supported; RevBayes makes those two. It also sums up, on the tree of the model, the states or the histories of a character that the MCMC Tool recorded in its last run (with the monitor mnJointConditionalAncestralState or mnStochasticCharacterMap). The share of the trees is for the consensus; the options are for the trees RevBayes makes. The tree itself is shown by the magnifying glass on the tool.\n\n\(about)"
        let label = NSTextField(labelWithString: "Keep groups found in more than")
        label.frame = NSRect(x: 0, y: 3, width: 205, height: 17)
        label.alignment = .right
        let field = NSTextField(string: String(format: "%.0f", threshold * 100))
        field.alignment = .right
        field.frame = NSRect(x: 210, y: 0, width: 46, height: 22)
        let percent = NSTextField(labelWithString: "% of the trees")
        percent.frame = NSRect(x: 261, y: 3, width: 100, height: 17)
        let kinds = NSPopUpButton(frame: NSRect(x: 0, y: 58, width: 365, height: 26), pullsDown: false)
        kinds.addItems(withTitles: Kind.allCases.map { $0.title })
        kinds.selectItem(at: Kind.allCases.firstIndex(of: kind) ?? 0)
        let optionsLabel = NSTextField(labelWithString: "Options for RevBayes:")
        optionsLabel.frame = NSRect(x: 0, y: 3, width: 140, height: 17)
        let optionsField = NSTextField(string: options)
        optionsField.placeholderString = "conditionalAges=TRUE"
        optionsField.frame = NSRect(x: 145, y: 0, width: 220, height: 22)
        for view in [label, field, percent] { view.frame.origin.y += 29 }
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 365, height: 86))
        accessory.addSubview(kinds)
        accessory.addSubview(label)
        accessory.addSubview(field)
        accessory.addSubview(percent)
        accessory.addSubview(optionsLabel)
        accessory.addSubview(optionsField)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if count > 0 || sampler != nil { alert.addButton(withTitle: "Save Tree…") }
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response != .alertSecondButtonReturn else { return }
            self?.threshold = TreeSetSummary.acceptable(field.doubleValue / 100.0)
            self?.kind = Kind.allCases[max(kinds.indexOfSelectedItem, 0)]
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
        let made = try summaryTree()
        let taxa = made.tree.taxonNames
        let newick = made.tree.annotatedNewick ?? made.tree.newick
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
            panel.nameFieldStringValue = ["consensus": "consensus.tre", "map": "map.tre", "mcc": "mcc.tre"][kind.rawValue] ?? "ancestral_states.tre"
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
        for connection in analysis.arrows where connection.to === self {
            if let treeSet = connection.from as? TreeSet {
                return treeSet
            }
        }
        return nil
    }

    /// The trees that are summarized: those of the Tree Set tool, without their burn-in.
    var trees: [Tree] {
        return source?.summarizedTrees ?? []
    }

    // MARK: - The MAP and MCC trees, made by RevBayes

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
    private var cached: (count: Int, last: ObjectIdentifier, tree: Tree, treeCount: Int)?

    /// The summary tree the tool is set to, with the number of trees it is of
    /// and a title for it. The MAP and MCC trees are made by RevBayes (which
    /// takes a moment for many trees, and must not be asked while it is
    /// running an analysis); the consensus is worked out here.
    func summaryTree() throws -> (tree: Tree, treeCount: Int, title: String) {
        if kind == .consensus {
            guard let consensus = consensus() else { throw SummaryError.noTrees }
            let title = threshold <= 0.5 ? "Majority-rule consensus of \(consensus.treeCount) trees"
                : String(format: "Consensus of %d trees: groups in more than %.0f%% of them", consensus.treeCount, threshold * 100)
            return (consensus.tree, consensus.treeCount, title)
        }
        if kind.isOfStates { return try stateTree() }
        let trees = self.trees
        guard let source = source, let last = trees.last else { throw SummaryError.noTrees }
        let name = kind == .map ? "MAP tree" : "MCC tree"
        if let cached = cached, cached.count == trees.count, cached.last == ObjectIdentifier(last) {
            return (cached.tree, cached.treeCount, "\(name) of \(cached.treeCount) trees")
        }
        let rooted = source.keepsRootOfTrees
        var made: Tree?
        var said = ""
        // (trees without a root are drawn rooted on the outgroup; if RevBayes cannot root them so, they are left as they are)
        for outgroup in (rooted ? [[]] : [source.outgroup, []]) where made == nil {
            (made, said) = TreeSetSummary.revSummary(of: trees, function: kind.revName, options: options, rooted: rooted, outgroup: outgroup)
        }
        guard let tree = made else { throw SummaryError.failed(said) }
        cached = (trees.count, ObjectIdentifier(last), tree, trees.count)
        return (tree, trees.count, "\(name) of \(trees.count) trees")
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
        guard let treeFile = files.first(where: { $0.lastPathComponent == MCMC.stateTreeFileName }) else {
            throw SummaryError.noStates("The tree of this model is sampled too. Summing up the states over sampled trees is not offered yet; it can be done for a tree that is read.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("summary.tree"), second = directory.appendingPathComponent("posterior.tree")
        var arguments = ["tree=summary_tree_read", "ancestral_state_trace_vector=summary_states"]
        arguments.append(kind == .ancestralStates ? "file=\(ModelRevGenerator.quoted(output.path))"
                         : "character_file=\(ModelRevGenerator.quoted(output.path)), posterior_file=\(ModelRevGenerator.quoted(second.path))")
        arguments.append("burnin=\(min(max(source?.burninFraction ?? 0.25, 0), 0.99))")
        let options = self.options.trimmingCharacters(in: .whitespaces)
        if !options.isEmpty { arguments.append(options) }
        let script = """
        summary_tree_read = readTrees(\(ModelRevGenerator.quoted(treeFile.path)))[1]
        summary_states = readAncestralStateTrace(\(ModelRevGenerator.quoted(samples.path)))
        summary_tree = \(kind.revName)(\(arguments.joined(separator: ", ")))

        """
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
        let sampleCount = max(((try? String(contentsOf: samples, encoding: .utf8))?.split(separator: "\n").filter { !$0.hasPrefix("#") }.count ?? 1) - 1, 0)
        if kind == .characterMap {
            // histories are written along the branches ({state,time:state,time}); the tree shown is the tree itself
            guard let shown = (try? String(contentsOf: treeFile, encoding: .utf8)).flatMap({ TreeFileReader.trees(in: $0).first }) else { throw SummaryError.failed(printed) }
            shown.annotatedNewick = nil
            stateFiles = [("character.tree", text)] + ((try? String(contentsOf: second, encoding: .utf8)).map { [("posterior.tree", $0)] } ?? [])
            return (shown, sampleCount, "Character histories of \(sampleCount) samples (the histories are in the saved files)")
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
        return (tree, sampleCount, "Ancestral states of \(sampleCount) samples")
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

/// The majority-rule consensus of a set of trees on the same taxa: the tree
/// of the groups that are found in more than half of the trees.
///
/// The trees are compared as unrooted trees. A branch of an unrooted tree
/// divides the taxa in two; the division is identified by the side that does
/// not hold the first taxon (in alphabetical order), so that the same branch
/// is recognised however a tree happens to be rooted. The consensus is drawn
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
    ///   share of the trees; a half or more.
    /// - Parameter outgroup: the taxa the consensus of trees without a root
    ///   is drawn rooted on; the first taxon in alphabetical order if none.
    /// - Parameter rooted: the trees have roots of their own, which are kept:
    ///   the groups counted are those below each branch, and the consensus
    ///   has its root where the trees have theirs.
    init?(trees: [Tree], threshold: Double = 0.5, outgroup: [String] = [], rooted: Bool = false) {
        let threshold = max(threshold, 0.5)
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
        let majority = counts.filter { $0.value > total * threshold * (1 + 1e-12) }
            .sorted { $0.value == $1.value ? $0.key.count > $1.key.count : $0.value > $1.value }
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
