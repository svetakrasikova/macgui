//
//  ModelGraphLayout.swift
//  macgui
//
//  Arranges the graph of a model tidily: every variable below the variables
//  it depends on, the variables of a row evenly spaced, as few crossing
//  arrows as can be found, and each plate drawn around its members.
//
//  The method is the usual one for directed graphs without cycles: put the
//  nodes in layers, order each layer to reduce crossings, then give the nodes
//  their places.
//

import Cocoa

struct ModelGraphLayout {

    // MARK: - Input

    /// A node of the graph: its size, and where it is now (used to keep the user's left-to-right order where nothing else decides).
    struct NodeInput {
        var size: NSSize
        var currentCenter: NSPoint
    }

    /// A plate: the nodes directly on it and the plates directly inside it, by index.
    struct PlateInput {
        var members: [Int]
        var innerPlates: [Int]
    }

    var nodes: [NodeInput]
    /// Arrows, as (from, to) indices into `nodes`.
    var edges: [(from: Int, to: Int)]
    var plates: [PlateInput]
    /// The area to arrange the graph in.
    var canvas: NSSize

    // MARK: - Spacing

    /// The space between neighbouring nodes of a row.
    var horizontalGap: CGFloat = 45
    /// The space between rows.
    var verticalGap: CGFloat = 55
    /// The space between a plate's border and what is on it.
    var platePadding: CGFloat = 25
    var margin: CGFloat = 30

    // MARK: - Output

    struct Result {
        var nodeFrames: [NSRect]
        var plateFrames: [NSRect]
        /// The row of each node, counted from the top.
        var layers: [Int]
        /// The number of pairs of arrows that cross.
        var crossings: Int
    }

    // MARK: - Layout

    func arrange() -> Result {

        let count = nodes.count
        guard count > 0 else { return Result(nodeFrames: [], plateFrames: plates.map { _ in .zero }, layers: [], crossings: 0) }

        // parents and children, without arrows that are repeated or that would make a cycle
        var parents = Array(repeating: [Int](), count: count)
        var children = Array(repeating: [Int](), count: count)
        var seen = Set<[Int]>()
        for edge in edges where edge.from != edge.to && edge.from < count && edge.to < count {
            if seen.insert([edge.from, edge.to]).inserted {
                parents[edge.to].append(edge.from)
                children[edge.from].append(edge.to)
            }
        }

        let layers = assignLayers(parents: parents, children: children)
        let layerCount = (layers.max() ?? 0) + 1
        let plateOf = innermostPlates()

        // the nodes of each row, to begin with in the order they are in now
        var rows = Array(repeating: [Int](), count: layerCount)
        for node in (0..<count).sorted(by: { nodes[$0].currentCenter.x < nodes[$1].currentCenter.x }) {
            rows[layers[node]].append(node)
        }

        rows = reduceCrossings(rows: rows, layers: layers, parents: parents, children: children, plateOf: plateOf)
        var centers = assignCoordinates(rows: rows, parents: parents, children: children, plateOf: plateOf)
        var plateFrames = self.plateFrames(centers: centers)
        separateNonMembers(rows: rows, centers: &centers, plateFrames: &plateFrames)
        // A graph too large for the canvas is drawn closer together, but only if that leaves every
        // node clear of the plates it is not on: in the Model Tool a variable that is drawn inside
        // a plate is on it. Otherwise the graph keeps its size, and the canvas grows to hold it.
        let (spread, spreadFrames) = (centers, plateFrames)
        fit(centers: &centers, plateFrames: &plateFrames)
        if hasNodeInsideAPlateItIsNotOn(centers: centers, plateFrames: plateFrames) {
            (centers, plateFrames) = (spread, spreadFrames)
            fit(centers: &centers, plateFrames: &plateFrames, scales: false)
        }

        let frames = (0..<count).map { node in
            NSRect(x: centers[node].x - nodes[node].size.width / 2, y: centers[node].y - nodes[node].size.height / 2,
                   width: nodes[node].size.width, height: nodes[node].size.height)
        }
        return Result(nodeFrames: frames, plateFrames: plateFrames, layers: layers,
                      crossings: ModelGraphLayout.crossings(rows: rows, layers: layers, children: children))
    }

    // MARK: - Layers

    /// Each node goes in the row below its lowest parent. A node without
    /// parents (a constant, say) then moves down to sit just above the first
    /// node that uses it, so that its arrow is short.
    private func assignLayers(parents: [[Int]], children: [[Int]]) -> [Int] {
        let count = nodes.count
        var layer = Array(repeating: -1, count: count)
        var visiting = Set<Int>()
        func depth(_ node: Int) -> Int {
            if layer[node] >= 0 { return layer[node] }
            if visiting.contains(node) { return 0 }     // a cycle: break it here
            visiting.insert(node)
            let value = (parents[node].map { depth($0) + 1 }.max() ?? 0)
            visiting.remove(node)
            layer[node] = value
            return value
        }
        for node in 0..<count { _ = depth(node) }
        for node in 0..<count where parents[node].isEmpty && !children[node].isEmpty {
            layer[node] = max((children[node].map { layer[$0] }.min() ?? 1) - 1, 0)
        }
        return layer
    }

    // MARK: - Plates

    /// The innermost plate each node is on, or -1.
    private func innermostPlates() -> [Int] {
        var plateOf = Array(repeating: -1, count: nodes.count)
        for (index, plate) in plates.enumerated() {
            for member in plate.members where member < nodes.count {
                plateOf[member] = index
            }
        }
        return plateOf
    }

    /// Every node on a plate or on a plate inside it.
    private func allMembers(of plate: Int, visited: inout Set<Int>) -> [Int] {
        guard visited.insert(plate).inserted else { return [] }
        var members = plates[plate].members.filter { $0 < nodes.count }
        for inner in plates[plate].innerPlates where inner < plates.count {
            members.append(contentsOf: allMembers(of: inner, visited: &visited))
        }
        return members
    }

    private func allMembers(of plate: Int) -> [Int] {
        var visited = Set<Int>()
        return allMembers(of: plate, visited: &visited)
    }

    /// How many plates lie between this plate and the innermost plate inside it.
    private func nestingHeight(of plate: Int, visited: Set<Int> = []) -> Int {
        guard !visited.contains(plate) else { return 0 }
        let inner = plates[plate].innerPlates.filter { $0 < plates.count }
        return inner.isEmpty ? 0 : 1 + (inner.map { nestingHeight(of: $0, visited: visited.union([plate])) }.max() ?? 0)
    }

    // MARK: - Crossings

    /// The number of pairs of arrows between neighbouring rows that cross.
    /// (An arrow that skips a row is counted where it leaves and arrives.)
    static func crossings(rows: [[Int]], layers: [Int], children: [[Int]]) -> Int {
        var position = Array(repeating: 0, count: layers.count)
        for row in rows {
            for (index, node) in row.enumerated() { position[node] = index }
        }
        var segments: [(upper: Int, lower: Int, x1: Int, x2: Int)] = []
        for from in 0..<children.count {
            for to in children[from] where layers[to] > layers[from] {
                segments.append((layers[from], layers[to], position[from], position[to]))
            }
        }
        var count = 0
        for a in 0..<segments.count {
            for b in (a + 1)..<max(segments.count, a + 1) {
                let s = segments[a], t = segments[b]
                // only arrows that share the space between the same rows can be compared by position
                guard s.upper == t.upper && s.lower == t.lower else { continue }
                if (s.x1 - t.x1) * (s.x2 - t.x2) < 0 { count += 1 }
            }
        }
        return count
    }

    /// Order each row by the average position of the nodes its nodes are
    /// connected to in the row above, then below, and so on, keeping the best
    /// order found. Nodes of one plate are kept side by side.
    private func reduceCrossings(rows: [[Int]], layers: [Int], parents: [[Int]], children: [[Int]], plateOf: [Int]) -> [[Int]] {
        var rows = rows
        var best = rows
        var bestCount = ModelGraphLayout.crossings(rows: rows, layers: layers, children: children)
        guard rows.count > 1 else { return rows }

        func sweep(_ order: [Int], neighbours: [[Int]]) {
            for row in order {
                var position = Array(repeating: 0.0, count: nodes.count)
                for other in rows {
                    for (index, node) in other.enumerated() { position[node] = Double(index) }
                }
                var key: [Int: Double] = [:]
                for (index, node) in rows[row].enumerated() {
                    let linked = neighbours[node].filter { layers[$0] != row }
                    key[node] = linked.isEmpty ? Double(index) : linked.reduce(0.0) { $0 + position[$1] } / Double(linked.count)
                }
                // a plate's nodes move together, at the average of their keys
                var groupKey: [Int: Double] = [:]
                for plate in Set(rows[row].map { plateOf[$0] }) where plate >= 0 {
                    let members = rows[row].filter { plateOf[$0] == plate }
                    groupKey[plate] = members.reduce(0.0) { $0 + key[$1]! } / Double(members.count)
                }
                let original = Dictionary(uniqueKeysWithValues: rows[row].enumerated().map { ($1, $0) })
                rows[row].sort { a, b in
                    let ga = plateOf[a] >= 0 ? groupKey[plateOf[a]]! : key[a]!
                    let gb = plateOf[b] >= 0 ? groupKey[plateOf[b]]! : key[b]!
                    if ga != gb { return ga < gb }
                    if plateOf[a] != plateOf[b] { return plateOf[a] < plateOf[b] }
                    if key[a]! != key[b]! { return key[a]! < key[b]! }
                    return original[a]! < original[b]!
                }
            }
        }

        for _ in 0..<12 {
            sweep(Array(1..<rows.count), neighbours: parents)
            sweep(Array((0..<(rows.count - 1)).reversed()), neighbours: children)
            let count = ModelGraphLayout.crossings(rows: rows, layers: layers, children: children)
            if count < bestCount {
                bestCount = count
                best = rows
            }
            if bestCount == 0 { break }
        }
        return best
    }

    // MARK: - Coordinates

    /// The space needed between two neighbours of a row: more where one is on a plate the other is not on.
    private func gap(between a: Int, and b: Int, plateOf: [Int]) -> CGFloat {
        var gap = horizontalGap
        if plateOf[a] != plateOf[b] {
            let depthA = plateOf[a] >= 0 ? 1 : 0, depthB = plateOf[b] >= 0 ? 1 : 0
            gap += CGFloat(depthA + depthB) * (platePadding + 6)
        }
        return gap
    }

    /// Rows from the top down; in a row the nodes evenly spaced, then drawn
    /// towards the nodes they are connected to without changing their order.
    private func assignCoordinates(rows: [[Int]], parents: [[Int]], children: [[Int]], plateOf: [Int]) -> [NSPoint] {
        var centers = Array(repeating: NSPoint.zero, count: nodes.count)
        let rowHeight = (nodes.map { $0.size.height }.max() ?? 50) + verticalGap + 2 * platePadding

        // evenly spaced, each row centred on the same vertical line
        for (rowIndex, row) in rows.enumerated() {
            var x: CGFloat = 0
            for (index, node) in row.enumerated() {
                if index > 0 {
                    x += nodes[row[index - 1]].size.width / 2 + gap(between: row[index - 1], and: node, plateOf: plateOf) + nodes[node].size.width / 2
                }
                centers[node] = NSPoint(x: x, y: -CGFloat(rowIndex) * rowHeight)
            }
            let shift = x / 2
            for node in row { centers[node].x -= shift }
        }

        // pull each node towards the middle of its neighbours, keeping order and spacing
        func relax(_ row: [Int]) {
            guard !row.isEmpty else { return }
            var wanted = row.map { node -> CGFloat in
                let linked = parents[node] + children[node]
                return linked.isEmpty ? centers[node].x : linked.reduce(CGFloat(0)) { $0 + centers[$1].x } / CGFloat(linked.count)
            }
            // left to right: no closer than allowed to the node before
            for index in 1..<max(row.count, 1) {
                let least = wanted[index - 1] + nodes[row[index - 1]].size.width / 2 + gap(between: row[index - 1], and: row[index], plateOf: plateOf) + nodes[row[index]].size.width / 2
                if wanted[index] < least { wanted[index] = least }
            }
            // the pass above only pushes right; shift the row back so that it moves as little as it can overall
            let original = row.map { node -> CGFloat in
                let linked = parents[node] + children[node]
                return linked.isEmpty ? centers[node].x : linked.reduce(CGFloat(0)) { $0 + centers[$1].x } / CGFloat(linked.count)
            }
            let drift = zip(wanted, original).reduce(CGFloat(0)) { $0 + ($1.0 - $1.1) } / CGFloat(row.count)
            for (index, node) in row.enumerated() {
                centers[node].x = wanted[index] - drift
            }
        }
        for _ in 0..<6 {
            for row in rows { relax(row) }
            for row in rows.reversed() { relax(row) }
        }
        return centers
    }

    /// The frame of each plate: around its members and the plates inside it.
    private func plateFrames(centers: [NSPoint]) -> [NSRect] {
        var frames = Array(repeating: NSRect.zero, count: plates.count)
        for plate in 0..<plates.count {
            let members = allMembers(of: plate)
            guard !members.isEmpty else { continue }
            var box = NSRect.null
            for member in members {
                box = box.union(NSRect(x: centers[member].x - nodes[member].size.width / 2, y: centers[member].y - nodes[member].size.height / 2,
                                       width: nodes[member].size.width, height: nodes[member].size.height))
            }
            // an outer plate stands clear of the plates inside it
            let padding = platePadding * CGFloat(1 + nestingHeight(of: plate))
            frames[plate] = box.insetBy(dx: -padding, dy: -padding)
        }
        return frames
    }

    /// A node that is not on a plate must not lie inside it. Where one does, it is put beside the
    /// plate, on whichever side is nearer, clear of everything that is on the plate; the nodes of
    /// its row that are already on that side make room for it. (The members of the plate stay
    /// where they are: if they moved with it, a node between two of them would never get out.)
    private func separateNonMembers(rows: [[Int]], centers: inout [NSPoint], plateFrames: inout [NSRect]) {
        guard !plates.isEmpty else { return }
        func frame(_ node: Int) -> NSRect {
            return NSRect(x: centers[node].x - nodes[node].size.width / 2, y: centers[node].y - nodes[node].size.height / 2,
                          width: nodes[node].size.width, height: nodes[node].size.height)
        }
        let clearance: CGFloat = 8
        for _ in 0..<(4 * plates.count + 20) {
            var moved = false
            for plate in 0..<plates.count where !plateFrames[plate].isEmpty {
                let members = Set(allMembers(of: plate))
                let area = plateFrames[plate].insetBy(dx: -clearance, dy: -clearance)
                for row in rows {
                    let inside = row.filter { !members.contains($0) && frame($0).intersects(area) }
                    guard !inside.isEmpty else { continue }
                    moved = true
                    let goingRight = inside.filter { centers[$0].x >= area.midX }.sorted { centers[$0].x < centers[$1].x }
                    let goingLeft = inside.filter { centers[$0].x < area.midX }.sorted { centers[$0].x > centers[$1].x }
                    // to the right of the plate, one after another
                    var edge = area.maxX + 1
                    for node in goingRight {
                        centers[node].x = edge + nodes[node].size.width / 2
                        edge += nodes[node].size.width + horizontalGap
                    }
                    if !goingRight.isEmpty {
                        let beyond = row.filter { !members.contains($0) && !inside.contains($0) && centers[$0].x >= area.midX }
                        if let nearest = beyond.map({ frame($0).minX }).min(), nearest < edge {
                            for node in beyond { centers[node].x += edge - nearest }
                        }
                    }
                    // and to the left
                    edge = area.minX - 1
                    for node in goingLeft {
                        centers[node].x = edge - nodes[node].size.width / 2
                        edge -= nodes[node].size.width + horizontalGap
                    }
                    if !goingLeft.isEmpty {
                        let beyond = row.filter { !members.contains($0) && !inside.contains($0) && centers[$0].x < area.midX }
                        if let nearest = beyond.map({ frame($0).maxX }).max(), nearest > edge {
                            for node in beyond { centers[node].x -= nearest - edge }
                        }
                    }
                }
                if moved { plateFrames = self.plateFrames(centers: centers) }
            }
            guard moved else { break }
        }
    }

    /// Whether a node lies on a plate's area without being on the plate.
    private func hasNodeInsideAPlateItIsNotOn(centers: [NSPoint], plateFrames: [NSRect]) -> Bool {
        for plate in 0..<plates.count where !plateFrames[plate].isEmpty {
            let members = Set(allMembers(of: plate))
            for node in 0..<nodes.count where !members.contains(node) {
                let frame = NSRect(x: centers[node].x - nodes[node].size.width / 2, y: centers[node].y - nodes[node].size.height / 2,
                                   width: nodes[node].size.width, height: nodes[node].size.height)
                if frame.intersects(plateFrames[plate]) { return true }
            }
        }
        return false
    }

    /// Centre the graph in the canvas; if it is too large for the canvas, draw its rows and columns closer together
    /// (or, if it is not to be drawn closer, start it at the top left of the canvas, which grows to hold it).
    private func fit(centers: inout [NSPoint], plateFrames: inout [NSRect], scales: Bool = true) {
        func bounds() -> NSRect {
            var box = NSRect.null
            for (index, center) in centers.enumerated() {
                box = box.union(NSRect(x: center.x - nodes[index].size.width / 2, y: center.y - nodes[index].size.height / 2,
                                       width: nodes[index].size.width, height: nodes[index].size.height))
            }
            for frame in plateFrames where !frame.isEmpty { box = box.union(frame) }
            return box
        }
        var box = bounds()
        let available = NSSize(width: max(canvas.width - 2 * margin, 100), height: max(canvas.height - 2 * margin, 100))
        let scaleX = scales && box.width > available.width ? available.width / box.width : 1
        let scaleY = scales && box.height > available.height ? available.height / box.height : 1
        if scaleX < 1 || scaleY < 1 {
            for index in centers.indices {
                centers[index].x *= scaleX
                centers[index].y *= scaleY
            }
            plateFrames = self.plateFrames(centers: centers)
            box = bounds()
        }
        var dx = canvas.width / 2 - box.midX, dy = canvas.height / 2 - box.midY
        if box.width > available.width { dx = margin - box.minX }
        if box.height > available.height { dy = margin - box.minY }
        for index in centers.indices {
            centers[index].x = (centers[index].x + dx).rounded()
            centers[index].y = (centers[index].y + dy).rounded()
        }
        plateFrames = self.plateFrames(centers: centers)
    }
}

// MARK: - Applying a layout to a model

extension Model {

    /// The arrows of the model as the layout needs them: an arrow for each
    /// edge, and for each variable that is a parameter of another.
    func layoutEdges() -> [(from: Int, to: Int)] {
        var list: [(from: Int, to: Int)] = []
        func index(_ tool: AnyObject) -> Int? {
            return nodes.firstIndex { $0 === tool }
        }
        for edge in edges {
            if let from = index(edge.from), let to = index(edge.to) { list.append((from, to)) }
        }
        for (to, node) in nodes.enumerated() {
            for case let parent as ModelNode in node.distributionParameters {
                if let from = index(parent) { list.append((from, to)) }
            }
        }
        return list
    }

    /// Work out a tidy arrangement of the model's graph for a canvas of the given size.
    func tidyLayout(canvas: NSSize) -> ModelGraphLayout.Result {
        let nodeInputs = nodes.map { ModelGraphLayout.NodeInput(size: $0.frameOnCanvas.size, currentCenter: $0.frameOnCanvas.center()) }
        let plateInputs = plates.map { plate -> ModelGraphLayout.PlateInput in
            let members = plate.embeddedNodes.compactMap { member in nodes.firstIndex { $0 === member } }
            let inner = plates.enumerated().filter { $0.element.outerLoop === plate }.map { $0.offset }
            return ModelGraphLayout.PlateInput(members: members, innerPlates: inner)
        }
        return ModelGraphLayout(nodes: nodeInputs, edges: layoutEdges(), plates: plateInputs, canvas: canvas).arrange()
    }

    /// Move the nodes and plates of the model to a tidy arrangement.
    @discardableResult
    func applyTidyLayout(canvas: NSSize) -> ModelGraphLayout.Result {
        let result = tidyLayout(canvas: canvas)
        for (index, node) in nodes.enumerated() where index < result.nodeFrames.count {
            node.frameOnCanvas = result.nodeFrames[index]
        }
        for (index, plate) in plates.enumerated() where index < result.plateFrames.count && !result.plateFrames[index].isEmpty {
            plate.frameOnCanvas = result.plateFrames[index]
        }
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        return result
    }
}

// MARK: - Applying a layout to the tools of an analysis

extension Analysis {

    /// A tidy arrangement of the tools of the analysis: where each tool and loop goes.
    ///
    /// The tools that are connected are in columns from left to right, in the order the data
    /// goes through them, with as few crossing arrows as can be found; a loop is drawn around
    /// the tools that are in it. The tools that have no arrows are in a row below. The top left
    /// corner of it all is near the left edge of the canvas and near `top`, the top of what a
    /// window first shows of the canvas; if it is too tall for that, it starts at the bottom.
    func tidyToolFrames(top: CGFloat) -> [(tool: ToolObject, frame: NSRect)] {
        let gapInColumn: CGFloat = 45, gapBetweenColumns: CGFloat = 10, gapAboveLooseRow: CGFloat = 55, margin: CGFloat = 30
        let loops = tools.compactMap { $0 as? Loop }
        let boxes = tools.filter { !($0 is Loop) }
        func isInTheGraph(_ tool: ToolObject) -> Bool {
            return arrows.contains { $0.from === tool || $0.to === tool } || loops.contains { loop in loop.embeddedNodes.contains { $0 === tool } }
        }
        let graph = boxes.filter(isInTheGraph)
        var frames: [ObjectIdentifier: NSRect] = [:]

        // The layout puts its rows from the top down. Here the rows are the columns: what is
        // across for the layout is down on the canvas, and what is down for it is to the right.
        if !graph.isEmpty {
            func index(_ tool: AnyObject) -> Int? { return graph.firstIndex { $0 === tool } }
            let nodes = graph.map { tool -> ModelGraphLayout.NodeInput in
                let frame = tool.frameOnCanvas
                // (the order in a column is at first the order from the top that the tools are in now)
                return ModelGraphLayout.NodeInput(size: NSSize(width: frame.height, height: frame.width), currentCenter: NSPoint(x: -frame.midY, y: 0))
            }
            var edges: [(from: Int, to: Int)] = []
            for arrow in arrows {
                if let from = index(arrow.from), let to = index(arrow.to) { edges.append((from, to)) }
            }
            let plates = loops.map { loop -> ModelGraphLayout.PlateInput in
                let members = loop.embeddedNodes.compactMap { index($0) }
                let inner = loops.enumerated().filter { $0.element.outerLoop === loop }.map { $0.offset }
                return ModelGraphLayout.PlateInput(members: members, innerPlates: inner)
            }
            var layout = ModelGraphLayout(nodes: nodes, edges: edges, plates: plates, canvas: NSSize(width: 1_000_000, height: 1_000_000))
            layout.horizontalGap = gapInColumn
            layout.verticalGap = gapBetweenColumns
            let result = layout.arrange()
            for (place, tool) in graph.enumerated() where place < result.nodeFrames.count {
                let made = result.nodeFrames[place], size = tool.frameOnCanvas.size
                frames[ObjectIdentifier(tool)] = NSRect(x: -made.midY - size.width / 2, y: -made.midX - size.height / 2, width: size.width, height: size.height)
            }
            for (place, loop) in loops.enumerated() where place < result.plateFrames.count && !result.plateFrames[place].isEmpty {
                let made = result.plateFrames[place]
                frames[ObjectIdentifier(loop)] = NSRect(x: -made.maxY, y: -made.maxX, width: made.height, height: made.width)
            }
        }

        // what has no arrows (and a loop with nothing in it): in a row below, in the order from the left it is in now
        var graphBox = NSRect.null
        for frame in frames.values { graphBox = graphBox.union(frame) }
        let loose = tools.filter { frames[ObjectIdentifier($0)] == nil }.sorted { $0.frameOnCanvas.minX < $1.frameOnCanvas.minX }
        var x = graphBox.isNull ? 0 : graphBox.minX
        let rowTop = graphBox.isNull ? 0 : graphBox.minY - gapAboveLooseRow
        for tool in loose {
            let size = tool.frameOnCanvas.size
            frames[ObjectIdentifier(tool)] = NSRect(x: x, y: rowTop - size.height, width: size.width, height: size.height)
            x += size.width + gapInColumn
        }

        // all of it to its place on the canvas
        var box = NSRect.null
        for frame in frames.values { box = box.union(frame) }
        guard !box.isNull else { return [] }
        let dx = margin - box.minX
        var dy = (top - margin) - box.maxY
        if box.minY + dy < margin { dy = margin - box.minY }
        return tools.compactMap { tool in
            guard let frame = frames[ObjectIdentifier(tool)] else { return nil }
            return (tool, NSRect(x: (frame.minX + dx).rounded(), y: (frame.minY + dy).rounded(), width: frame.width, height: frame.height))
        }
    }
}
