//
//  TreeRooting.swift
//  macgui
//
//  Rooting a tree on an outgroup, and finding the outgroup a tool is to use.
//

import Cocoa

extension Tree {

    /// Whether the tree has a root of its own: one that divides it in two, as
    /// the trees of a model with a molecular clock have. A tree without a
    /// root is written with three or more branches at its base.
    var isRooted: Bool {
        return root.descendants.count == 2
    }

    /// The names of the taxa of the tree.
    var taxonNames: [String] {
        return tSequence.filter { $0.isLeaf }.map { $0.name }
    }

    /// A node of the tree taken without a root: what it is joined to, each way.
    private final class Vertex {
        var name = ""
        var isLeaf = false
        /// The label of the branch to each neighbor (the support of the
        /// group the branch stands for), and its length.
        var edges: [(to: Vertex, length: Double, label: String)] = []
    }

    /// The tree without its root: the vertices, joined both ways.
    private func unrootedGraph() -> [Vertex] {
        var vertexOf: [ObjectIdentifier: Vertex] = [:]
        var vertices: [Vertex] = []
        let nodes = tSequence
        let skipRoot = root.descendants.count == 2     // a root that only divides a branch in two is not a vertex
        for node in nodes where !(skipRoot && node === root) {
            let vertex = Vertex()
            vertex.isLeaf = node.isLeaf
            if node.isLeaf { vertex.name = node.name }
            vertexOf[ObjectIdentifier(node)] = vertex
            vertices.append(vertex)
        }
        func join(_ a: Vertex, _ b: Vertex, _ length: Double, _ label: String) {
            a.edges.append((b, length, label))
            b.edges.append((a, length, label))
        }
        for node in nodes where node !== root {
            guard let parent = node.ancestor, let vertex = vertexOf[ObjectIdentifier(node)] else { continue }
            // the name of a node within the tree is the label of the branch above it
            let label = node.isLeaf ? "" : node.name
            if skipRoot && parent === root {
                continue    // joined to its sister below
            }
            if let above = vertexOf[ObjectIdentifier(parent)] {
                join(vertex, above, node.branchLength, label)
            }
        }
        if skipRoot, let left = vertexOf[ObjectIdentifier(root.descendants[0])], let right = vertexOf[ObjectIdentifier(root.descendants[1])] {
            let label = !root.descendants[0].isLeaf ? root.descendants[0].name : (!root.descendants[1].isLeaf ? root.descendants[1].name : "")
            join(left, right, root.descendants[0].branchLength + root.descendants[1].branchLength, label)
        }
        return vertices
    }

    /// The tree rooted on an outgroup: a copy with a root that has the
    /// outgroup on one side and the other taxa on the other.
    ///
    /// With several taxa in the outgroup, the root is put on the branch that
    /// separates them from the rest. If the tree has no such branch (the
    /// outgroup is not a group of this tree), it is rooted on the first of
    /// them that is in the tree. Taxa that are not in the tree are passed
    /// over; if none is, the tree is returned as it is.
    func rooted(onOutgroup outgroup: [String]) -> Tree {
        let vertices = unrootedGraph()
        let leaves = vertices.filter { $0.isLeaf }
        let all = Set(leaves.map { $0.name })
        let wanted = outgroup.filter { all.contains($0) }
        guard let first = wanted.first, all.count >= 3 else { return self }

        // the taxa on the far side of each branch, seen from one leaf
        var beyond: [ObjectIdentifier: Set<String>] = [:]      // keyed by the vertex at the far end
        var parentOf: [ObjectIdentifier: Vertex] = [:]
        guard let start = leaves.first else { return self }
        func collect(_ vertex: Vertex, from: Vertex?) -> Set<String> {
            var names: Set<String> = vertex.isLeaf ? [vertex.name] : []
            for edge in vertex.edges where edge.to !== from {
                parentOf[ObjectIdentifier(edge.to)] = vertex
                names.formUnion(collect(edge.to, from: vertex))
            }
            beyond[ObjectIdentifier(vertex)] = names
            return names
        }
        _ = collect(start, from: nil)

        // the branch with the outgroup on one side
        func branch(separating group: Set<String>) -> (near: Vertex, far: Vertex, groupIsFar: Bool)? {
            for vertex in vertices {
                guard let parent = parentOf[ObjectIdentifier(vertex)], let side = beyond[ObjectIdentifier(vertex)] else { continue }
                if side == group { return (parent, vertex, true) }
                if all.subtracting(side) == group { return (parent, vertex, false) }
            }
            return nil
        }
        var target = Set(wanted)
        if target.count >= all.count { target = [first] }
        guard let found = branch(separating: target) ?? branch(separating: [first]) else { return self }
        let outgroupEnd = found.groupIsFar ? found.far : found.near
        let ingroupEnd = found.groupIsFar ? found.near : found.far
        guard let rootEdge = outgroupEnd.edges.first(where: { $0.to === ingroupEnd }) else { return self }

        return tree(rootedBetween: outgroupEnd, and: ingroupEnd, lengths: (rootEdge.length / 2, rootEdge.length / 2), label: rootEdge.label)
    }

    /// A node of a new tree for a vertex, with all that is beyond it coming from another.
    private func node(for vertex: Vertex, from: Vertex?, length: Double, label: String) -> Node {
        let node = Node()
        node.name = vertex.isLeaf ? vertex.name : label
        node.branchLength = length
        for edge in vertex.edges where edge.to !== from {
            let child = self.node(for: edge.to, from: vertex, length: edge.length, label: edge.label)
            child.ancestor = node
            node.descendants.append(child)
        }
        return node
    }

    /// The tree with the given node as its root.
    private func tree(withRoot newRoot: Node) -> Tree {
        for (index, node) in newRoot.passDown().enumerated() {
            node.index = index
        }
        let made = Tree(root: newRoot)
        made.weight = weight
        return made
    }

    /// The tree with a root on the branch between two vertices, at the given lengths from them.
    /// The label of the branch (the support of its group) goes to the second, or to the first
    /// if the second is a tip.
    private func tree(rootedBetween first: Vertex, and second: Vertex, lengths: (Double, Double), label: String) -> Tree {
        let newRoot = Node()
        let firstSide = node(for: first, from: second, length: lengths.0, label: second.isLeaf ? label : "")
        let secondSide = node(for: second, from: first, length: lengths.1, label: label)
        for side in [firstSide, secondSide] {
            side.ancestor = newRoot
            newRoot.descendants.append(side)
        }
        return tree(withRoot: newRoot)
    }

    /// The tree rooted at its midpoint: a copy with a root halfway between the two taxa that
    /// are farthest apart, measured along the branches.
    ///
    /// A branch with no length, or a length below zero, counts as zero. If no branch of the
    /// tree has a length, every branch counts the same, and the root is put halfway along the
    /// path with the most branches. A tree of fewer than three taxa is returned as it is.
    func rootedAtMidpoint() -> Tree {
        let vertices = unrootedGraph()
        let leaves = vertices.filter { $0.isLeaf }
        guard leaves.count >= 3, let start = leaves.first else { return self }
        let hasLengths = vertices.contains { $0.edges.contains { $0.length > 0 && $0.length.isFinite } }
        func span(_ length: Double) -> Double {
            return hasLengths ? (length.isFinite && length > 0 ? length : 0) : 1
        }
        /// The tip farthest from a vertex, with the vertices on the way to it.
        func farthest(from origin: Vertex) -> (distance: Double, path: [Vertex]) {
            var best: (distance: Double, path: [Vertex]) = (-1, [])
            var stack: [(vertex: Vertex, from: Vertex?, distance: Double, path: [Vertex])] = [(origin, nil, 0, [origin])]
            while let (vertex, from, distance, path) = stack.popLast() {
                if vertex.isLeaf && vertex !== origin && distance > best.distance { best = (distance, path) }
                for edge in vertex.edges where edge.to !== from {
                    stack.append((edge.to, vertex, distance + span(edge.length), path + [edge.to]))
                }
            }
            return best
        }
        // (the tip farthest from any tip is one end of the longest path; the tip farthest from it is the other)
        guard let end = farthest(from: start).path.last else { return self }
        let longest = farthest(from: end)
        guard longest.path.count >= 2 else { return self }
        let half = longest.distance / 2
        var covered = 0.0
        for (near, far) in zip(longest.path, longest.path.dropFirst()) {
            guard let edge = near.edges.first(where: { $0.to === far }) else { return self }
            let length = span(edge.length)
            if covered + length >= half || far === longest.path.last {
                let toNear = min(max(half - covered, 0), length)
                // (a tree without lengths is given none)
                let lengths = hasLengths ? (toNear, length - toNear) : (0.0, 0.0)
                return tree(rootedBetween: near, and: far, lengths: lengths, label: edge.label)
            }
            covered += length
        }
        return self
    }

    /// The tree without its root: a copy in which the two branches at the root are one branch,
    /// as long as the two together, and the tree is written from a node within it. A tree that
    /// has no root, or fewer than three taxa, is returned as it is.
    func unrooted() -> Tree {
        guard isRooted else { return self }
        let vertices = unrootedGraph()
        guard vertices.filter({ $0.isLeaf }).count >= 3, let base = vertices.first(where: { !$0.isLeaf }) else { return self }
        return tree(withRoot: node(for: base, from: nil, length: 0, label: ""))
    }
}

extension Analysis {

    /// The alignment a tool's results are of: that of the tool itself, or of
    /// the nearest tool before it in the analysis that has one.
    func upstreamMatrix(of tool: ToolObject) -> DataMatrix? {
        var visited = Set<ObjectIdentifier>()
        var queue: [ToolObject] = [tool]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            guard visited.insert(ObjectIdentifier(current)).inserted else { continue }
            if let data = current as? DataTool, !(current is TreeSet), let matrix = data.dataMatrices.first {
                return matrix
            }
            for arrow in arrows where arrow.to === current {
                queue.append(arrow.from)
            }
        }
        return nil
    }

    /// The outgroup that comes to a tool from the tools before it, if any of them has data.
    func upstreamOutgroup(of tool: ToolObject) -> [String]? {
        // a Tree Set before this tool may have changed the outgroup, and what it says goes
        var visited = Set<ObjectIdentifier>()
        var queue: [ToolObject] = arrows.filter { $0.to === tool }.map { $0.from }
        while !queue.isEmpty {
            let current = queue.removeFirst()
            guard visited.insert(ObjectIdentifier(current)).inserted else { continue }
            if let treeSet = current as? TreeSet {
                return treeSet.outgroup
            }
            // (so may a Root Tool that roots the trees on an outgroup)
            if let root = current as? RootTool, root.method == .outgroup {
                return root.outgroup
            }
            if let data = current as? DataTool, let matrix = data.dataMatrices.first {
                return matrix.outgroup
            }
            for arrow in arrows where arrow.to === current {
                queue.append(arrow.from)
            }
        }
        return nil
    }
}
