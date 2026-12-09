//
//  ModelGraphLayoutTests.swift
//  macguiTests
//
//  The Neaten button of the Model Tool arranges the graph of a model tidily.
//

import XCTest
@testable import macgui

class ModelGraphLayoutTests: XCTestCase {

    let size = NSSize(width: 50, height: 50)
    let canvas = NSSize(width: 800, height: 800)

    /// A layout problem with the nodes scattered in a given order.
    func layout(nodes count: Int, edges: [(Int, Int)], plates: [ModelGraphLayout.PlateInput] = [], order: [Int]? = nil) -> ModelGraphLayout {
        let order = order ?? Array(0..<count)
        let inputs = (0..<count).map { node in
            ModelGraphLayout.NodeInput(size: size, currentCenter: NSPoint(x: CGFloat(order.firstIndex(of: node)!) * 70 + 40, y: 100))
        }
        return ModelGraphLayout(nodes: inputs, edges: edges.map { (from: $0.0, to: $0.1) }, plates: plates, canvas: canvas)
    }

    /// The checks every arrangement has to pass.
    func assertTidy(_ result: ModelGraphLayout.Result, edges: [(Int, Int)], plates: [ModelGraphLayout.PlateInput] = [], file: StaticString = #filePath, line: UInt = #line) {
        let frames = result.nodeFrames
        for a in 0..<frames.count {
            XCTAssertTrue(NSRect(origin: .zero, size: canvas).contains(frames[a]), "node \(a) is off the canvas: \(frames[a])", file: file, line: line)
            for b in (a + 1)..<max(frames.count, a + 1) {
                XCTAssertFalse(frames[a].insetBy(dx: -8, dy: -8).intersects(frames[b]), "nodes \(a) and \(b) overlap or touch", file: file, line: line)
            }
        }
        for (from, to) in edges {
            XCTAssertGreaterThan(frames[from].midY, frames[to].midY, "node \(from) is not above node \(to), which depends on it", file: file, line: line)
        }
        // a row is a straight line
        for a in 0..<frames.count {
            for b in 0..<frames.count where result.layers[a] == result.layers[b] {
                XCTAssertEqual(frames[a].midY, frames[b].midY, accuracy: 0.5, file: file, line: line)
            }
        }
        // each plate holds its members and nothing else
        for (index, plate) in plates.enumerated() {
            let frame = result.plateFrames[index]
            for node in 0..<frames.count {
                if plate.members.contains(node) {
                    XCTAssertTrue(frame.contains(frames[node]), "node \(node) is not inside its plate", file: file, line: line)
                } else if plate.innerPlates.isEmpty {
                    XCTAssertFalse(frame.intersects(frames[node]), "node \(node) lies on a plate it does not belong to", file: file, line: line)
                }
            }
        }
    }

    func testAChainIsDrawnTopToBottom() {
        let edges = [(0, 1), (1, 2), (2, 3)]
        let result = layout(nodes: 4, edges: edges).arrange()
        assertTidy(result, edges: edges)
        XCTAssertEqual(result.layers, [0, 1, 2, 3])
        XCTAssertEqual(Set(result.nodeFrames.map { $0.midX }).count, 1, "one below the other")
        XCTAssertEqual(result.crossings, 0)
    }

    func testCrossingArrowsAreUntangled() {
        // two parents and two children, each parent connected to the child on the other side
        let edges = [(0, 3), (1, 2)]
        let tangled = layout(nodes: 4, edges: edges, order: [0, 1, 2, 3])
        let result = tangled.arrange()
        assertTidy(result, edges: edges)
        XCTAssertEqual(result.crossings, 0)
        // each child ends up under its own parent
        XCTAssertEqual(result.nodeFrames[0].midX < result.nodeFrames[1].midX, result.nodeFrames[3].midX < result.nodeFrames[2].midX)

        // a larger tangle: three parents, each feeding the opposite child
        let more = [(0, 5), (1, 4), (2, 3), (0, 4)]
        let untangled = layout(nodes: 6, edges: more).arrange()
        assertTidy(untangled, edges: more)
        XCTAssertEqual(untangled.crossings, 0)
    }

    func testNodesOfARowAreEvenlySpacedAndCenteredOverTheirChildren() {
        // three parameters of one variable
        let edges = [(0, 3), (1, 3), (2, 3)]
        let result = layout(nodes: 4, edges: edges).arrange()
        assertTidy(result, edges: edges)
        let xs = [0, 1, 2].map { result.nodeFrames[$0].midX }.sorted()
        XCTAssertEqual(xs[1] - xs[0], xs[2] - xs[1], accuracy: 1.0, "evenly spaced")
        XCTAssertEqual(result.nodeFrames[3].midX, xs[1], accuracy: 1.0, "the child is centered under its parents")
    }

    func testAConstantSitsJustAboveWhatUsesIt() {
        // 0 -> 1 -> 2, and a constant 3 used only by 2: it belongs in the row above 2, not at the top
        let edges = [(0, 1), (1, 2), (3, 2)]
        let result = layout(nodes: 4, edges: edges).arrange()
        assertTidy(result, edges: edges)
        XCTAssertEqual(result.layers[3], 1)
    }

    func testPlatesAreDrawnAroundTheirMembers() {
        // a constant on a plate feeding a variable; another variable beside it that is not on the plate
        let edges = [(0, 2), (1, 2)]
        let plates = [ModelGraphLayout.PlateInput(members: [0], innerPlates: [])]
        let result = layout(nodes: 3, edges: edges, plates: plates).arrange()
        assertTidy(result, edges: edges, plates: plates)
        XCTAssertGreaterThan(result.plateFrames[0].width, size.width, "the plate has room around its node")

        // a plate inside a plate
        let nested = [ModelGraphLayout.PlateInput(members: [0], innerPlates: [1]), ModelGraphLayout.PlateInput(members: [1], innerPlates: [])]
        let nestedResult = layout(nodes: 3, edges: edges, plates: nested).arrange()
        XCTAssertTrue(nestedResult.plateFrames[0].contains(nestedResult.plateFrames[1]), "the outer plate is around the inner one")
        XCTAssertTrue(nestedResult.plateFrames[0].contains(nestedResult.nodeFrames[1]))
        XCTAssertFalse(nestedResult.plateFrames[0].intersects(nestedResult.nodeFrames[2]))
    }

    func testALargeGraphIsFittedToTheCanvas() {
        // a row of twenty parameters of one variable is wider than the canvas at the usual spacing
        let edges = (0..<20).map { ($0, 20) }
        let result = layout(nodes: 21, edges: edges).arrange()
        for frame in result.nodeFrames {
            XCTAssertTrue(NSRect(origin: .zero, size: canvas).contains(frame))
        }
        XCTAssertEqual(result.crossings, 0)
    }

    func testAnEmptyGraphAndUnconnectedNodes() {
        XCTAssertTrue(layout(nodes: 0, edges: []).arrange().nodeFrames.isEmpty)
        let result = layout(nodes: 3, edges: []).arrange()
        assertTidy(result, edges: [])
        XCTAssertEqual(Set(result.layers), [0], "nodes with no arrows share a row")
    }
}
