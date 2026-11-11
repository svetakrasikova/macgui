//
//  AnalysisArchivingTests.swift
//  macguiTests
//
//  Checks that an analysis survives being saved to a document and read back.
//

import XCTest
@testable import macgui

class AnalysisArchivingTests: XCTestCase {

    static let documentType = "ucb.macgui.analysis"
    static let fileExtension = "revgui"

    let frame = NSRect(x: 10, y: 20, width: 50, height: 50)

    /// Save through the document, as File > Save does, and read the result back.
    func roundTrip(_ analysis: Analysis) throws -> Analysis {
        let document = Document()
        document.dataSource = DataSource(analyses: [analysis])
        let data = try document.data(ofType: AnalysisArchivingTests.documentType)
        let reopened = Document()
        try reopened.read(from: data, ofType: AnalysisArchivingTests.documentType)
        return try XCTUnwrap(reopened.dataSource?.analyses.first)
    }

    func testEveryToolTypeIsSavedAndRestored() throws {

        let analysis = Analysis(name: "all tools")
        analysis.tools = [
            ReadData(frameOnCanvas: frame, analysis: analysis),
            ReadNumbers(frameOnCanvas: frame, analysis: analysis),
            Align(frameOnCanvas: frame, analysis: analysis),
            Parsimony(frameOnCanvas: frame, analysis: analysis),
            TreeSet(frameOnCanvas: frame, analysis: analysis),
            Model(frameOnCanvas: frame, analysis: analysis),
            Bootstrap(frameOnCanvas: frame, analysis: analysis),
            Simulate(frameOnCanvas: frame, analysis: analysis),
            Loop(frameOnCanvas: frame, analysis: analysis, index: "i"),
        ]
        analysis.notes = "some notes"

        let restored = try roundTrip(analysis)

        XCTAssertFalse(restored.name.isEmpty)    // (an analysis is named after its document, not by what was saved)
        XCTAssertEqual(restored.notes, "some notes")
        XCTAssertEqual(restored.tools.map { String(describing: type(of: $0)) },
                       analysis.tools.map { String(describing: type(of: $0)) })
        for tool in restored.tools {
            XCTAssertEqual(tool.frameOnCanvas, frame)
            XCTAssertTrue(tool.analysis === restored, "\(tool.name) lost its analysis")
        }
    }

    func testDataAndConnectionsAreSavedAndRestored() throws {

        let analysis = Analysis(name: "connected")
        let readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        let matrix = try JSONDecoder().decode(DataMatrix.self, from: TestDataConstants.matrixJson)
        readData.alignedDataMatrices = [matrix]
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let connection = try XCTUnwrap(Connection(to: model, from: readData, type: .alignedData))
        analysis.tools = [readData, model]
        analysis.arrows = [connection]
        XCTAssertEqual(model.alignedDataMatrices.count, 1, "connecting the tools passes the alignment on")

        let restored = try roundTrip(analysis)

        let restoredReadData = try XCTUnwrap(restored.tools.first as? ReadData)
        let restoredModel = try XCTUnwrap(restored.tools.last as? Model)
        let restoredMatrix = try XCTUnwrap(restoredReadData.alignedDataMatrices.first)
        XCTAssertEqual(restoredMatrix.matrixName, matrix.matrixName)
        XCTAssertEqual(restoredMatrix.numTaxa, matrix.numTaxa)
        XCTAssertEqual(restoredMatrix.getTaxaNames(), matrix.getTaxaNames())
        XCTAssertEqual(restoredModel.alignedDataMatrices.count, 1)

        let arrow = try XCTUnwrap(restored.arrows.first)
        XCTAssertTrue(arrow.from === restoredReadData, "the arrow starts at the restored tool, not a copy")
        XCTAssertTrue(arrow.to === restoredModel)
        XCTAssertEqual(arrow.type, .alignedData)
        XCTAssertEqual(restoredReadData.connectedOutlets.count, readData.connectedOutlets.count)
    }

    func testModelGraphIsSavedAndRestored() throws {

        let catalog = RevBayesCatalog.shared
        let realPos = try XCTUnwrap(catalog.variables.first { $0.type == "RealPos" && $0.dimension == 0 })
        let exponential = try XCTUnwrap(catalog.distributions.first { $0.revName == "dnExponential" && $0.domain == "RealPos" })

        let analysis = Analysis(name: "model")
        let model = Model(frameOnCanvas: frame, analysis: analysis)

        let rate = ModelNode(name: realPos.type, frameOnCanvas: frame, analysis: analysis, node: realPos)
        rate.nodeType = .constant
        rate.parameterName = "rate"
        rate.constantValue = 10.0

        let x = ModelNode(name: realPos.type, frameOnCanvas: frame, analysis: analysis, node: realPos)
        x.nodeType = .randomVariable
        x.parameterName = "x"
        x.distribution = exponential
        x.distributionParameters = [rate, 0]

        let edge = try XCTUnwrap(Connection(to: x, from: rate, type: .modelParameter))
        let plate = Plate(frameOnCanvas: frame, analysis: analysis, index: "i")
        model.nodes = [rate, x]
        model.edges = [edge]
        model.plates = [plate]
        analysis.tools = [model]

        let restored = try roundTrip(analysis)
        let restoredModel = try XCTUnwrap(restored.tools.first as? Model)

        XCTAssertEqual(restoredModel.nodes.count, 2)
        XCTAssertEqual(restoredModel.plates.count, 1)
        let restoredRate = try XCTUnwrap(restoredModel.nodes.first { $0.parameterName == "rate" })
        let restoredX = try XCTUnwrap(restoredModel.nodes.first { $0.parameterName == "x" })
        XCTAssertEqual(restoredRate.nodeType, .constant)
        XCTAssertEqual(restoredRate.constantValue as? Double, 10.0)
        XCTAssertEqual(restoredRate.node.type, "RealPos")
        XCTAssertEqual(restoredRate.node.superclasses, ["Real"])
        XCTAssertEqual(restoredX.nodeType, .randomVariable)
        XCTAssertEqual(restoredX.distribution?.revName, "dnExponential")
        XCTAssertEqual(restoredX.distribution?.parameters.count, exponential.parameters.count)
        XCTAssertTrue(restoredX.distributionParameters.first as? ModelNode === restoredRate, "the parameter is the restored node, not a copy")

        let restoredEdge = try XCTUnwrap(restoredModel.edges.first)
        XCTAssertTrue(restoredEdge.from === restoredRate)
        XCTAssertTrue(restoredEdge.to === restoredX)

        // the palette and the lists of distributions and functions come from the core, not the file
        XCTAssertEqual(restoredModel.palettItems.count, catalog.variables.count)
        XCTAssertEqual(restoredModel.distributions.count, catalog.distributions.count)
    }

    /// The app declares its document type: a plain file (not a package) with its own extension.
    func testDocumentTypeIsDeclared() {
        let controller = NSDocumentController.shared
        XCTAssertEqual(controller.defaultType, AnalysisArchivingTests.documentType)
        XCTAssertTrue(controller.documentClass(forType: AnalysisArchivingTests.documentType) == Document.self)
        XCTAssertEqual(Document().fileNameExtension(forType: AnalysisArchivingTests.documentType, saveOperation: .saveOperation),
                       AnalysisArchivingTests.fileExtension)
    }

    /// Write an analysis to disk and open the file again, as Save and Open do.
    func testAnalysisIsSavedToAndOpenedFromAFile() throws {

        let analysis = Analysis(name: "on disk")
        analysis.tools = [ReadData(frameOnCanvas: frame, analysis: analysis), Model(frameOnCanvas: frame, analysis: analysis)]
        let document = Document()
        document.dataSource = DataSource(analyses: [analysis])

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("macgui-test-\(UUID().uuidString)")
            .appendingPathExtension(AnalysisArchivingTests.fileExtension)
        defer { try? FileManager.default.removeItem(at: url) }

        try document.write(to: url, ofType: AnalysisArchivingTests.documentType)

        var isDirectory: ObjCBool = true
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory))
        XCTAssertFalse(isDirectory.boolValue, "an analysis is saved as a single file")
        XCTAssertEqual(try NSDocumentController.shared.typeForContents(of: url), AnalysisArchivingTests.documentType)

        let reopened = try Document(contentsOf: url, ofType: AnalysisArchivingTests.documentType)
        let restored = try XCTUnwrap(reopened.dataSource?.analyses.first)
        XCTAssertEqual(restored.name, url.deletingPathExtension().lastPathComponent, "the analysis is named after its file")
        XCTAssertEqual(restored.tools.count, 2)
        XCTAssertTrue(restored.tools.last is Model)
    }
}
