//
//  ModelPlateTests.swift
//  macguiTests
//
//  A node on a plate is a vector when seen from outside the plate, so it can
//  be the vector parameter of a node that is not on the plate.
//

import XCTest
@testable import macgui

class ModelPlateTests: XCTestCase {

    var analysis: Analysis!
    var model: Model!
    var windowController: ModelToolWindowController!
    var canvas: ModelCanvasViewController!

    override func setUpWithError() throws {
        analysis = Analysis(name: "plates")
        model = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools = [model]
        windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        windowController.tool = model
        windowController.parameters = PaletteCategory.paletteCategoryList(palettItemsList: model.palettItems)
        windowController.showWindow(nil)
        let splitViewController = try XCTUnwrap(windowController.contentViewController as? ModelToolViewController)
        splitViewController.tool = model
        canvas = try XCTUnwrap(splitViewController.canvasViewController)
        _ = canvas.view
    }

    override func tearDown() {
        windowController.close()
    }

    /// Drop a palette item on the canvas, as dragging from the palette does.
    @discardableResult
    func drop(_ item: String, at center: NSPoint) -> ModelNode? {
        let count = model.nodes.count
        canvas.addCanvasItem(center: center, data: item)
        return model.nodes.count > count ? model.nodes.last : nil
    }

    func connect(_ source: ModelNode, to target: ModelNode) throws {
        canvas.addEdgeToModel(connection: try XCTUnwrap(canvas.setUpConnection(sourceNode: source, targetNode: target)))
    }

    func alphaCandidates(for target: ModelNode) throws -> [ModelNode] {
        let dirichlet = try XCTUnwrap(RevBayesCatalog.shared.distributions.first { $0.revName == "dnDirichlet" })
        let alpha = try XCTUnwrap(dirichlet.parameters.first { $0.name == "alpha" })
        return model.incomingNodesWithMatchingTypeAndDimension(targetNode: target, parameter: alpha)
    }

    func testNodeDroppedOnAPlateIsAVectorParameter() throws {
        drop("Plate:Plate", at: NSPoint(x: 200, y: 200))
        let alpha = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let pi = try XCTUnwrap(drop("Simplex:randomVariable:0", at: NSPoint(x: 400, y: 200)))
        try connect(alpha, to: pi)

        XCTAssertEqual(model.plates.count, 1)
        XCTAssertTrue(model.plates[0].contains(node: alpha), "the node is on the plate")
        XCTAssertEqual(try alphaCandidates(for: pi), [alpha])
    }

    func testPlateDroppedOverANodeMakesItAVectorParameter() throws {
        let alpha = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let pi = try XCTUnwrap(drop("Simplex:randomVariable:0", at: NSPoint(x: 400, y: 200)))
        try connect(alpha, to: pi)
        XCTAssertEqual(try alphaCandidates(for: pi), [], "a scalar is not a vector")

        drop("Plate:Plate", at: NSPoint(x: 200, y: 200))
        XCTAssertTrue(model.plates[0].contains(node: alpha), "the node is on the plate")
        XCTAssertEqual(try alphaCandidates(for: pi), [alpha])
    }

    func testScalarParameterOfANodeOnTheSamePlate() throws {
        drop("Plate:Plate", at: NSPoint(x: 200, y: 200))
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 400, y: 200)))
        let branchLength = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 200, y: 200)))
        try connect(rate, to: branchLength)

        let exponential = try XCTUnwrap(RevBayesCatalog.shared.distributions.first { $0.revName == "dnExponential" && $0.domain == "RealPos" })
        let lambda = try XCTUnwrap(exponential.parameters.first { $0.name == "lambda" })
        XCTAssertEqual(model.incomingNodesWithMatchingTypeAndDimension(targetNode: branchLength, parameter: lambda), [rate])
    }

    /// Moving a plate onto a node takes the node in; moving it away lets it go.
    func testMovingAPlateOverANodeAndAway() throws {
        let alpha = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let pi = try XCTUnwrap(drop("Simplex:randomVariable:0", at: NSPoint(x: 400, y: 200)))
        try connect(alpha, to: pi)
        drop("Plate:Plate", at: NSPoint(x: 200, y: 500))
        let plate = model.plates[0]
        let plateViewController = try XCTUnwrap(canvas.findVCByTool(plate))
        XCTAssertFalse(plate.contains(node: alpha))

        plateViewController.view.setFrameOrigin(NSPoint(x: 150, y: 150))
        plateViewController.checkForLoopInclusion()
        XCTAssertTrue(plate.contains(node: alpha))
        XCTAssertEqual(try alphaCandidates(for: pi), [alpha])

        plateViewController.view.setFrameOrigin(NSPoint(x: 150, y: 450))
        plateViewController.checkForLoopInclusion()
        XCTAssertFalse(plate.contains(node: alpha))
        XCTAssertEqual(try alphaCandidates(for: pi), [])
    }
}
