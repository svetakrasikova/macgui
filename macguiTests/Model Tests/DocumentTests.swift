//
//  DocumentTests.swift
//  macguiTests
//
//  A document is one analysis in one window, named after its file.
//

import XCTest
@testable import macgui

class DocumentTests: XCTestCase {

    var directory: URL!
    let frame = NSRect(x: 0, y: 0, width: 50, height: 50)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("document-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A document for a test, closed when the test ends: a document that is
    /// left open with changes goes on trying to save itself.
    func makeDocument() -> Document {
        let document = Document()
        addTeardownBlock {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        return document
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheWindowShowsTheAnalysisOfTheDocumentAndNothingElse() throws {
        let document = makeDocument()
        document.analysis.tools = [ReadData(frameOnCanvas: frame, analysis: document.analysis)]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        // the list of analyses is gone: the window is the workspace
        let content = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        XCTAssertEqual(content.splitViewItems.count, 1)
        XCTAssertTrue(content.splitViewItems[0].viewController is AnalysisViewController)
        let workspace = try XCTUnwrap(windowController.window?.contentView)
        XCTAssertEqual(content.detailViewController.view.frame.width, workspace.bounds.width, accuracy: 1, "the workspace has the whole width of the window")

        // the workspace (the graph paper) takes the room between the bar and the strip of tools
        windowController.window?.setContentSize(NSSize(width: 1000, height: 700))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let analysisView = content.detailViewController
        let canvas = try XCTUnwrap(analysisView.canvasViewController?.view)
        let strip = try XCTUnwrap(analysisView.toolView.enclosingScrollView)
        let bar = try XCTUnwrap(analysisView.analysisBar)
        let canvasFrame = canvas.convert(canvas.bounds, to: nil), stripFrame = strip.convert(strip.bounds, to: nil), barFrame = bar.convert(bar.bounds, to: nil)
        XCTAssertGreaterThan(canvasFrame.height, 400, "the workspace has no height: \(canvasFrame)")
        XCTAssertEqual(canvasFrame.width, 1000, accuracy: 1)
        XCTAssertEqual(stripFrame.height, 80, accuracy: 1)
        XCTAssertEqual(canvasFrame.minY, stripFrame.maxY, accuracy: 1, "the workspace ends where the strip of tools begins")
        XCTAssertEqual(canvasFrame.maxY, barFrame.minY, accuracy: 1, "and begins under the bar")
        XCTAssertEqual(analysisView.toolView.visibleItems().count, ToolType.allCases.count, "the tools are in the strip")

        // a picture of the window, to look at
        if let view = windowController.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("main-window.png"))
        }

        // and it shows the document's analysis
        XCTAssertTrue(windowController.canvasViewController?.analysis === document.analysis)
        XCTAssertTrue(windowController.activeAnalysis === document.analysis)
        XCTAssertEqual(windowController.canvasViewController?.children.compactMap { ($0 as? CanvasObjectViewController)?.tool }.count, 1)

        // nothing in the toolbar adds, copies or deletes analyses any more
        let identifiers = windowController.window?.toolbar?.items.map { $0.itemIdentifier.rawValue } ?? []
        let labels = windowController.window?.toolbar?.items.map { $0.label } ?? []
        XCTAssertFalse(labels.contains("Add") || labels.contains("Copy") || labels.contains("Delete") || labels.contains("Sidebar"), "\(labels) \(identifiers)")
    }

    func testTheAnalysisIsNamedAfterItsDocument() throws {
        let document = makeDocument()
        document.fileURL = directory.appendingPathComponent("Primates GTR.revgui")
        XCTAssertEqual(document.analysis.name, "Primates GTR")
        XCTAssertFalse(document.isDocumentEdited, "naming the analysis after its file is not an edit")

        // saving under another name renames it
        document.fileURL = directory.appendingPathComponent("Primates HKY.revgui")
        XCTAssertEqual(document.analysis.name, "Primates HKY")

        // a file keeps one analysis
        let data = try document.data(ofType: "ucb.macgui.analysis")
        let reopened = makeDocument()
        reopened.fileURL = directory.appendingPathComponent("Somewhere else.revgui")
        try reopened.read(from: data, ofType: "ucb.macgui.analysis")
        XCTAssertEqual(reopened.dataSource?.analyses.count, 1)
        XCTAssertEqual(reopened.analysis.name, "Somewhere else", "whatever the file was called when it was written")
    }

    /// A file written when a window could hold several analyses: the first is the document's.
    func testAFileWithSeveralAnalysesGivesItsFirst() throws {
        let first = Analysis(name: "first"), second = Analysis(name: "second")
        first.tools = [ReadData(frameOnCanvas: frame, analysis: first)]
        let data = NSKeyedArchiver.archivedData(withRootObject: DataSource(analyses: [first, second]))
        let document = makeDocument()
        document.fileURL = directory.appendingPathComponent("Old work.revgui")
        try document.read(from: data, ofType: "ucb.macgui.analysis")
        XCTAssertEqual(document.dataSource?.analyses.count, 1)
        XCTAssertEqual(document.analysis.tools.count, 1)
        XCTAssertEqual(document.analysis.name, "Old work")
    }
}
