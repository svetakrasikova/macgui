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

    // MARK: - Copy and Paste

    func select(_ tools: [ToolObject]) {
        for canvasObject in canvas.canvasObjects {
            let chosen = tools.contains { $0 === canvasObject.tool }
            canvasObject.isPartOfMultipleSelection = chosen
            canvasObject.viewSelected = chosen
        }
    }

    /// A prior and the variable it is the parameter of.
    func priorAndVariable() throws -> (rate: ModelNode, x: ModelNode) {
        let rate = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        let x = try XCTUnwrap(drop("RealPos:randomVariable:0", at: NSPoint(x: 400, y: 300)))
        rate.parameterName = "rate"
        x.parameterName = "x"
        try connect(rate, to: x)
        x.distribution = try XCTUnwrap(RevBayesCatalog.shared.distributions.first { $0.revName == "dnExponential" })
        x.distributionParameters = [rate, 0]
        return (rate, x)
    }

    /// Variables copied together are pasted as variables of their own: with other names, and
    /// with the copy of the one as the parameter of the copy of the other.
    func testCopiedVariablesArePastedWithTheArrowBetweenThem() throws {
        canvas.pasteboard = NSPasteboard.withUniqueName()
        defer { canvas.pasteboard.releaseGlobally() }
        let (rate, x) = try priorAndVariable()
        XCTAssertFalse(canvas.canCopy, "nothing is selected")
        XCTAssertFalse(canvas.canPaste, "nothing was copied")

        select([rate, x])
        XCTAssertTrue(canvas.canCopy)
        XCTAssertTrue(canvas.copySelection())
        XCTAssertTrue(canvas.canPaste)
        let pasted = canvas.pasteParts()

        XCTAssertEqual(model.nodes.count, 4)
        XCTAssertEqual(pasted.nodes.compactMap { $0.parameterName }, ["rate_2", "x_2"])
        let rate2 = pasted.nodes[0], x2 = pasted.nodes[1]
        XCTAssertFalse(rate2 === rate || x2 === x, "they are other variables")
        XCTAssertTrue(x2.distributionParameters.first as? ModelNode === rate2, "the copy of the rate is the parameter of the copy of x")
        XCTAssertTrue(x.distributionParameters.first as? ModelNode === rate, "what was copied is as it was")
        XCTAssertEqual(x2.distribution?.revName, "dnExponential")
        XCTAssertEqual(model.edges.count, 2)
        XCTAssertTrue(model.edges.contains { $0.from === rate2 && $0.to === x2 })
        XCTAssertEqual(x2.frameOnCanvas.origin.x, x.frameOnCanvas.origin.x + 20, "pasted beside what was copied")
        XCTAssertEqual(canvas.children.compactMap { $0 as? ArrowViewController }.count, 2, "both arrows are drawn")
        XCTAssertEqual(Set(canvas.selectedParts.nodes.compactMap { $0.parameterName }), ["rate_2", "x_2"], "what was pasted is selected")

        // pasted again: other names again, a little further on
        let again = canvas.pasteParts()
        XCTAssertEqual(again.nodes.compactMap { $0.parameterName }, ["rate_3", "x_3"])
        XCTAssertEqual(again.nodes[1].frameOnCanvas.origin.x, x.frameOnCanvas.origin.x + 40)
        XCTAssertEqual(model.edges.count, 3)
    }

    /// A variable copied without its parameter keeps the parameter in the model it was copied
    /// from, and is left without it in another model.
    func testAVariableCopiedWithoutItsParameter() throws {
        let (rate, x) = try priorAndVariable()
        let data = try XCTUnwrap(ModelClipboard.archive(nodes: [x], plates: [], of: model))

        let here = ModelClipboard.paste(data, into: model, offset: NSPoint(x: 20, y: -20))
        XCTAssertEqual(here.nodes.count, 1)
        XCTAssertEqual(here.nodes[0].parameterName, "x_2")
        XCTAssertTrue(here.nodes[0].distributionParameters.first as? ModelNode === rate, "the same rate is its parameter")
        XCTAssertEqual(model.nodes.count, 3, "the rate was not copied")
        XCTAssertTrue(model.edges.contains { $0.from === rate && $0.to === here.nodes[0] }, "with an arrow from it")
        XCTAssertEqual(model.edges.count, 2)

        let other = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let there = ModelClipboard.paste(data, into: other)
        XCTAssertEqual(other.nodes.count, 1)
        XCTAssertEqual(there.nodes[0].parameterName, "x", "the name is free in the other model")
        XCTAssertFalse(there.nodes[0].distributionParameters.contains { $0 is ModelNode }, "the parameter is left to be chosen")
        XCTAssertEqual(there.nodes[0].distributionParameters.count, 2)
        XCTAssertEqual(there.nodes[0].distribution?.revName, "dnExponential")
        XCTAssertTrue(other.edges.isEmpty)
        XCTAssertTrue(there.nodes[0].analysis === analysis)
        XCTAssertFalse((there.nodes[0].inlets + there.nodes[0].outlets).contains { $0.isConnected }, "no connector is taken")
    }

    /// A plate is copied with the variables on it, and pasted with an index of its own.
    func testAPlateIsCopiedWithTheVariablesOnIt() throws {
        drop("Plate:Plate", at: NSPoint(x: 200, y: 200))
        let alpha = try XCTUnwrap(drop("RealPos:constant:0", at: NSPoint(x: 200, y: 200)))
        alpha.parameterName = "alpha"
        let plate = model.plates[0]
        XCTAssertTrue(plate.contains(node: alpha))

        let data = try XCTUnwrap(ModelClipboard.archive(nodes: [], plates: [plate], of: model))
        let pasted = ModelClipboard.paste(data, into: model, offset: NSPoint(x: 20, y: -20))
        XCTAssertEqual(pasted.plates.count, 1)
        XCTAssertEqual(pasted.nodes.compactMap { $0.parameterName }, ["alpha_2"], "the variable on the plate came with it")
        XCTAssertTrue(pasted.plates[0].contains(node: pasted.nodes[0]))
        XCTAssertFalse(pasted.plates[0].contains(node: alpha))
        XCTAssertFalse(plate.contains(node: pasted.nodes[0]))
        XCTAssertNotEqual(pasted.plates[0].index, plate.index, "two plates of a model do not have the same index")
        XCTAssertEqual(pasted.plates[0].upperRange, plate.upperRange)
        XCTAssertEqual(pasted.nodes[0].loopEmbedLevel, alpha.loopEmbedLevel)

        // the variable alone, without its plate, is not on a plate
        let alone = ModelClipboard.paste(try XCTUnwrap(ModelClipboard.archive(nodes: [alpha], plates: [], of: model)), into: model)
        XCTAssertEqual(alone.nodes.count, 1)
        XCTAssertTrue(alone.plates.isEmpty)
        XCTAssertFalse(model.plates.contains { $0.contains(node: alone.nodes[0]) })
        XCTAssertEqual(alone.nodes[0].loopEmbedLevel, 0)
    }

    /// Cut copies the selection and removes it; Paste puts it back.
    func testCutRemovesWhatItCopies() throws {
        canvas.pasteboard = NSPasteboard.withUniqueName()
        defer { canvas.pasteboard.releaseGlobally() }
        let (rate, x) = try priorAndVariable()
        select([rate, x])
        canvas.cutSelection()
        XCTAssertTrue(model.nodes.isEmpty)
        XCTAssertTrue(model.edges.isEmpty)

        let pasted = canvas.pasteParts()
        XCTAssertEqual(pasted.nodes.compactMap { $0.parameterName }, ["rate", "x"], "the names are free again")
        XCTAssertEqual(model.edges.count, 1)
        XCTAssertTrue(pasted.nodes[1].distributionParameters.first as? ModelNode === pasted.nodes[0])
    }

    /// Pasting gives the variables it makes the analysis of the model. The analysis is neither
    /// let go of by that (pasting twice once stopped the program) nor kept when it is done with.
    func testPastingNeitherLetsGoOfTheAnalysisNorKeepsIt() throws {
        let (_, x) = try priorAndVariable()
        let data = try XCTUnwrap(ModelClipboard.archive(nodes: [x], plates: [], of: model))
        weak var gone: Analysis?
        autoreleasepool {
            let other = Analysis(name: "other")
            let model = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: other)
            other.tools = [model]
            for _ in 1...5 { ModelClipboard.paste(data, into: model) }
            XCTAssertEqual(model.nodes.count, 5)
            XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }), ["x", "x_2", "x_3", "x_4", "x_5"])
            XCTAssertTrue(model.nodes.allSatisfy { $0.analysis === other })
            gone = other
        }
        XCTAssertNil(gone, "the analysis is not kept by the pasting")
    }

    /// Rev text kept with a variable names other variables: a name that is changed on pasting
    /// is changed there too, and only where it is the whole name.
    func testNamesInRevTextFollowAVariableThatIsRenamed() {
        let renamed = [(from: "rate", to: "rate_2"), (from: "x", to: "x_2")]
        XCTAssertEqual(ModelClipboard.rename("dnExponential(rate) + x[i] * rates.size() - max_rate", renamed),
                       "dnExponential(rate_2) + x_2[i] * rates.size() - max_rate")
        XCTAssertEqual(ModelClipboard.rename("tree.rate(x)", renamed), "tree.rate(x_2)", "a method of the same name is not a variable")
        XCTAssertEqual(ModelClipboard.freeName(like: "x_2", taken: ["x", "x_2"]), "x_3")
        XCTAssertEqual(ModelClipboard.freeName(like: "Parameter 1", taken: ["Parameter 1", "Parameter 2"]), "Parameter 3")
    }
}
