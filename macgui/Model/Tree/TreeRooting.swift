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
        /// The label of the branch to each neighbour (the support of the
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

        // build the rooted tree outwards from the new root
        func build(_ vertex: Vertex, from: Vertex, length: Double, label: String) -> Node {
            let node = Node()
            node.name = vertex.isLeaf ? vertex.name : label
            node.branchLength = length
            for edge in vertex.edges where edge.to !== from {
                let child = build(edge.to, from: vertex, length: edge.length, label: edge.label)
                child.ancestor = node
                node.descendants.append(child)
            }
            return node
        }
        let newRoot = Node()
        let outgroupSide = build(outgroupEnd, from: ingroupEnd, length: rootEdge.length / 2, label: "")
        let ingroupSide = build(ingroupEnd, from: outgroupEnd, length: rootEdge.length / 2, label: rootEdge.label)
        for side in [outgroupSide, ingroupSide] {
            side.ancestor = newRoot
            newRoot.descendants.append(side)
        }
        for (index, node) in newRoot.passDown().enumerated() {
            node.index = index
        }
        let rooted = Tree(root: newRoot)
        rooted.weight = weight
        return rooted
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
