//
//  TreeSetSummary.swift
//  macgui
//
//  The Tree Set Summary tool: shows the majority-rule consensus of the trees
//  of the Tree Set tool connected to it.
//
//  Its information button sets how the consensus is made (how many of the
//  trees a group has to be in); its inspector shows the consensus tree.
//

import Cocoa

@objcMembers
class TreeSetSummary: Connectable {

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.treesetsummary.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treeSummary)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: "threshold") {
            threshold = TreeSetSummary.acceptable(aDecoder.decodeDouble(forKey: "threshold"))
        }
        drawsBranchLengths = aDecoder.decodeBool(forKey: "drawsBranchLengths")
    }

    /// Whether the consensus tree is drawn with its branches as long as their mean lengths.
    var drawsBranchLengths: Bool = false {
        didSet { if drawsBranchLengths != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(threshold, forKey: "threshold")
        coder.encode(drawsBranchLengths, forKey: "drawsBranchLengths")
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
        alert.informativeText = "The consensus tree has the groups of taxa that are found in more than a given share of the trees: more than half for the majority-rule consensus, or more for a stricter one. The tree itself is shown by the magnifying glass on the tool.\n\n\(about)"
        let label = NSTextField(labelWithString: "Keep groups found in more than")
        label.frame = NSRect(x: 0, y: 3, width: 205, height: 17)
        label.alignment = .right
        let field = NSTextField(string: String(format: "%.0f", threshold * 100))
        field.alignment = .right
        field.frame = NSRect(x: 210, y: 0, width: 46, height: 22)
        let percent = NSTextField(labelWithString: "% of the trees")
        percent.frame = NSRect(x: 261, y: 3, width: 100, height: 17)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 365, height: 24))
        accessory.addSubview(label)
        accessory.addSubview(field)
        accessory.addSubview(percent)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.threshold = TreeSetSummary.acceptable(field.doubleValue / 100.0)
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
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
        var counts: [Set<String>: Int] = [:]
        // The lengths of the branches, added up over the trees, by the taxa a
        // branch has on its far side: for the mean length of each branch of
        // the consensus over the trees that have that branch.
        var lengths: [Set<String>: Double] = [:]
        var used = 0
        for tree in trees {
            var below: [ObjectIdentifier: Set<String>] = [:]
            var divisions = Set<Set<String>>()
            let nodes = tree.tSequence          // descendants before ancestors
            guard Set(nodes.filter { $0.isLeaf }.map { $0.name }) == all else { continue }     // a tree on other taxa
            used += 1
            for node in nodes {
                if node.isLeaf {
                    below[ObjectIdentifier(node)] = [node.name]
                    if node.ancestor != nil {
                        // (without roots, the branch to the reference taxon is known by all the others)
                        let key: Set<String> = (!rooted && node.name == reference) ? all.subtracting([reference]) : [node.name]
                        lengths[key, default: 0] += max(node.branchLength, 0)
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
                    lengths[key, default: 0] += max(node.branchLength, 0)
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
                counts[division, default: 0] += 1
            }
        }
        guard used > 0 else { return nil }

        // those in more than half of the trees (or more than the share asked for); any two of them fit in one tree
        let majority = counts.filter { Double($0.value) > Double(used) * threshold }
            .sorted { $0.value == $1.value ? $0.key.count > $1.key.count : $0.value > $1.value }
        groups = majority.map { ($0.key.sorted(), Double($0.value) / Double(used)) }
        treeCount = used

        // build the tree: each group hangs from the smallest group that contains it
        let root = Node()
        let everything = rooted ? all : all.subtracting([reference])
        var nodes: [(group: Set<String>, node: Node)] = [(everything, root)]
        for (group, count) in majority.sorted(by: { $0.key.count > $1.key.count }) {
            let node = Node()
            node.name = String(format: "%.0f", 100.0 * Double(count) / Double(used))
            node.branchLength = (lengths[group] ?? 0) / Double(count)       // the mean over the trees that have the group
            let parent = nodes.filter { group.isSubset(of: $0.group) }.min { $0.group.count < $1.group.count }!.node
            node.ancestor = parent
            parent.descendants.append(node)
            nodes.append((group, node))
        }
        for taxon in taxa where rooted || taxon != reference {
            let leaf = Node()
            leaf.name = taxon
            leaf.branchLength = (lengths[[taxon]] ?? 0) / Double(used)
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
