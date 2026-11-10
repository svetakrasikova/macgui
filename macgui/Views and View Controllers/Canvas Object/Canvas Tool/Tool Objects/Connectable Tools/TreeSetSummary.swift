//
//  TreeSetSummary.swift
//  macgui
//
//  The Tree Set Summary tool: shows the majority-rule consensus of the trees
//  of the Tree Set tool connected to it.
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

    /// The trees that are summarized.
    var trees: [Tree] {
        return source?.trees ?? []
    }

    /// The majority-rule consensus of the trees, or nil if there are none.
    func consensusTree() -> Tree? {
        return MajorityRuleConsensus(trees: trees)?.tree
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

    init?(trees: [Tree]) {
        guard let first = trees.first else { return nil }
        let taxa = first.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted()
        guard taxa.count >= 2 else { return nil }
        let all = Set(taxa)
        let reference = taxa[0]

        // count the divisions of the taxa over the trees
        var counts: [Set<String>: Int] = [:]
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
                    continue
                }
                var group = Set<String>()
                for descendant in node.descendants {
                    group.formUnion(below[ObjectIdentifier(descendant)] ?? [])
                }
                below[ObjectIdentifier(node)] = group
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

        // those in more than half of the trees; any two of them fit in one tree
        let majority = counts.filter { Double($0.value) > Double(used) / 2.0 }
            .sorted { $0.value == $1.value ? $0.key.count > $1.key.count : $0.value > $1.value }
        groups = majority.map { ($0.key.sorted(), Double($0.value) / Double(used)) }
        treeCount = used

        // build the tree: each group hangs from the smallest group that contains it
        let root = Node()
        let everything = all.subtracting([reference])
        var nodes: [(group: Set<String>, node: Node)] = [(everything, root)]
        for (group, count) in majority.sorted(by: { $0.key.count > $1.key.count }) {
            let node = Node()
            node.name = String(format: "%.0f", 100.0 * Double(count) / Double(used))
            let parent = nodes.filter { group.isSubset(of: $0.group) }.min { $0.group.count < $1.group.count }!.node
            node.ancestor = parent
            parent.descendants.append(node)
            nodes.append((group, node))
        }
        for taxon in taxa where taxon != reference {
            let leaf = Node()
            leaf.name = taxon
            let parent = nodes.filter { $0.group.contains(taxon) }.min { $0.group.count < $1.group.count }!.node
            leaf.ancestor = parent
            parent.descendants.append(leaf)
        }
        // the reference taxon joins at the root
        let referenceLeaf = Node()
        referenceLeaf.name = reference
        referenceLeaf.ancestor = root
        root.descendants.insert(referenceLeaf, at: 0)
        for (index, node) in root.passDown().enumerated() {
            node.index = index
        }
        tree = Tree(root: root)
    }
}
