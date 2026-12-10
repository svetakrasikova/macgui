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

    /// The color of the canvas where an arrow from (200, 200) to (400, 300) passes, and beside it.
    func pixels(of canvas: ModelCanvasViewController) throws -> (onArrow: NSColor, beside: NSColor) {
        let size = canvas.canvasView.bounds.size
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        canvas.canvasView.layer?.render(in: try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext)
        return (try XCTUnwrap(rep.colorAt(x: 300, y: Int(size.height) - 1 - 250)), try XCTUnwrap(rep.colorAt(x: 300, y: Int(size.height) - 1 - 350)))
    }

    /// The arrow between two connected nodes is drawn, when it is made and
    /// when the Model Tool is opened again on a model that has it.
    func testArrowsBetweenNodesAreDrawn() throws {
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let x = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 400, y: 300)))
        try connect(rate, to: x)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(canvas.children.compactMap { $0 as? ArrowViewController }.count, 1)
        var colors = try pixels(of: canvas)
        // (the arrow has the "Arrow Color" of the settings: gray, unless it has been changed)
        let arrow = try XCTUnwrap(canvas.children.compactMap { $0 as? ArrowViewController }.first)
        let drawn = try XCTUnwrap(arrow.color.usingColorSpace(.deviceRGB)).redComponent
        XCTAssertEqual(colors.onArrow.redComponent, drawn, accuracy: 0.1, "the arrow is drawn in its color")
        XCTAssertGreaterThan(colors.beside.redComponent, 0.7, "on a light canvas")
        XCTAssertGreaterThan(abs(colors.beside.redComponent - colors.onArrow.redComponent), 0.15, "and is seen on it")

        windowController.close()
        let reopened = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        reopened.tool = model
        reopened.parameters = PaletteCategory.paletteCategoryList(palettItemsList: model.palettItems)
        reopened.showWindow(nil)
        defer { reopened.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let reopenedCanvas = try XCTUnwrap((reopened.contentViewController as? ModelToolViewController)?.canvasViewController)
        XCTAssertEqual(reopenedCanvas.children.compactMap { $0 as? ArrowViewController }.count, 1)
        colors = try pixels(of: reopenedCanvas)
        XCTAssertEqual(colors.onArrow.redComponent, drawn, accuracy: 0.1, "the arrow is drawn again when the window is reopened")
    }

    /// A model built on the canvas, with a plate, keeps its edges and the
    /// parameters chosen for its variables when the document is saved and
    /// opened again and the Model Tool is opened on it.
    func testEdgesAndParametersSurviveSavingAndReopening() throws {
        drop("Plate:Plate", at: NSPoint(x: 200, y: 200))
        let alpha = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let pi = try XCTUnwrap(drop("Simplex:randomVariable:0", at: NSPoint(x: 400, y: 200)))
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 400, y: 400)))
        let x = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 600, y: 400)))
        try connect(alpha, to: pi)
        try connect(rate, to: x)
        pi.distributionParameters = [alpha]
        x.distributionParameters = [rate, 0]

        let document = Document()
        document.dataSource = DataSource(analyses: [analysis])
        let reopened = Document()
        try reopened.read(from: try document.data(ofType: "ucb.macgui.analysis"), ofType: "ucb.macgui.analysis")
        let restored = try XCTUnwrap(reopened.dataSource?.analyses.first?.tools.first as? Model)
        XCTAssertEqual(restored.edges.count, 2)

        windowController.close()
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        window.tool = restored
        window.showWindow(nil)
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let restoredCanvas = try XCTUnwrap((window.contentViewController as? ModelToolViewController)?.canvasViewController)
        XCTAssertEqual(restoredCanvas.children.compactMap { $0 as? ArrowViewController }.count, 2, "both arrows are drawn")
        XCTAssertEqual(restored.edges.count, 2)
        XCTAssertEqual(restored.nodes.map { $0.distributionParameters.filter { $0 is ModelNode }.count }, [0, 1, 0, 1])
    }

    /// Pressing Delete in one window does not delete what happens to be selected in another.
    func testDeleteKeyActsOnlyOnTheCanvasItWasPressedIn() throws {
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let x = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 400, y: 300)))
        try connect(rate, to: x)
        x.distributionParameters = [rate, 0]
        let nodeController = try XCTUnwrap(canvas.findVCByTool(x))
        nodeController.viewSelected = true

        // Delete pressed on some other canvas, such as the main window's
        let elsewhere = NSViewController()
        NotificationCenter.default.post(name: .didSelectDeleteKey, object: elsewhere)
        XCTAssertEqual(model.nodes.count, 2, "the selected node of this window is untouched")
        XCTAssertEqual(model.edges.count, 1)
        XCTAssertTrue(x.distributionParameters.first is ModelNode)

        // Delete pressed on the node itself
        NotificationCenter.default.post(name: .didSelectDeleteKey, object: nodeController)
        XCTAssertEqual(model.nodes.count, 1)
        XCTAssertEqual(model.edges.count, 0)
    }

    /// If an edge has gone missing while the parameter is still chosen, the edge is put back.
    func testAMissingEdgeIsRestoredFromTheParameters() throws {
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let x = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 400, y: 300)))
        try connect(rate, to: x)
        x.distributionParameters = [rate, 0]
        model.edges.removeAll()

        canvas.resetCanvasView()
        XCTAssertEqual(model.edges.count, 1)
        XCTAssertTrue(model.edges[0].from === rate && model.edges[0].to === x)
        XCTAssertEqual(canvas.children.compactMap { $0 as? ArrowViewController }.count, 1)
        canvas.resetCanvasView()
        XCTAssertEqual(model.edges.count, 1, "and only once")
    }
}
