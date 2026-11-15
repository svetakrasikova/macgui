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
        // the window is first shown two and a half times as wide as the storyboard makes it (or as wide as the screen allows)
        if let window = windowController.window, windowController.widthAsLoaded > 0 {
            let wanted = (windowController.widthAsLoaded * MainWindowController.firstWidthFactor).rounded()
            let room = (window.screen ?? NSScreen.main)?.visibleFrame.width ?? wanted
            XCTAssertEqual(MainWindowController.firstWidthFactor, 2.5)
            XCTAssertEqual(window.frame.width, min(wanted, room), accuracy: 1)
        } else {
            XCTFail("the window was not widened")
        }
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
        XCTAssertEqual(stripFrame.height, AnalysisViewController.toolStripHeight, accuracy: 1)
        XCTAssertEqual(canvasFrame.minY, stripFrame.maxY, accuracy: 1, "the workspace ends where the strip of tools begins")
        XCTAssertEqual(canvasFrame.maxY, barFrame.minY, accuracy: 1, "and begins under the bar")
        // every tool is in the strip; in a window this wide most are in sight, and the rest are scrolled to
        XCTAssertEqual(analysisView.toolView.numberOfItems(inSection: 0), ToolType.allCases.count, "the tools are in the strip")
        XCTAssertGreaterThanOrEqual(analysisView.toolView.visibleItems().count, 11)

        // a picture of the window, to look at
        if let view = windowController.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("main-window.png"))
        }

        // a large window, as on a big display
        windowController.window?.setContentSize(NSSize(width: 1700, height: 1000))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        if let view = windowController.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("main-window-large.png"))
        }
        // the graph paper covers all of the workspace that the window shows, also when the window is larger than the sheet first was
        let canvasVC = try XCTUnwrap(analysisView.canvasViewController)
        let scroll = try XCTUnwrap(canvasVC.canvasView.enclosingScrollView)
        func assertThePaperCoversWhatIsSeen(_ when: String) {
            let seen = scroll.contentView.bounds, paper = canvasVC.canvasView.frame
            XCTAssertGreaterThanOrEqual(paper.width, seen.width - 0.5, "\(when): the paper is narrower than what is shown (\(paper) in \(seen))")
            XCTAssertGreaterThanOrEqual(paper.height, seen.height - 0.5, "\(when): the paper is shorter than what is shown")
            XCTAssertGreaterThanOrEqual(paper.width, 800)
            XCTAssertGreaterThanOrEqual(paper.height, 800)
        }
        assertThePaperCoversWhatIsSeen("in a large window")
        XCTAssertEqual(scroll.contentView.bounds.minX, canvasVC.canvasView.frame.minX, accuracy: 0.5, "the left edge of the paper is at the left edge of the window")
        XCTAssertEqual(canvasVC.canvasView.frame.width, scroll.contentView.bounds.width, accuracy: 0.5, "a sheet as wide as the window does not scroll sideways")
        XCTAssertEqual(scroll.documentVisibleRect.maxY, canvasVC.canvasView.bounds.height, accuracy: 1, "the top of the paper stays at the top of the window, as in a new document")
        XCTAssertGreaterThan(canvasVC.canvasView.frame.width, 1100, "wider than the 800 points it started with")
        // where the user has scrolled to is kept when the window changes size
        windowController.window?.setContentSize(NSSize(width: 900, height: 700))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        canvasVC.canvasView.scroll(NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(scroll.documentVisibleRect.minY, 120, accuracy: 1)
        windowController.window?.setContentSize(NSSize(width: 1500, height: 700))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        assertThePaperCoversWhatIsSeen("made wider after scrolling")
        XCTAssertEqual(scroll.documentVisibleRect.minY, 120, accuracy: 1, "still scrolled to where it was")
        canvasVC.canvasView.scroll(.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        // zoomed out, more of it is seen
        scroll.magnification = 0.75
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        assertThePaperCoversWhatIsSeen("zoomed out")
        XCTAssertGreaterThan(canvasVC.canvasView.frame.width, 1900)
        scroll.magnification = 1.5
        // in a small window it is as it first was
        windowController.window?.setContentSize(NSSize(width: 700, height: 600))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        assertThePaperCoversWhatIsSeen("in a small window")
        XCTAssertEqual(canvasVC.canvasView.frame.width, 800, accuracy: 0.5)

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

    // MARK: - Which document a change is to

    func testAChangeIsToTheDocumentItIsIn() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let blank = makeDocument(), other = makeDocument()
        for document in [blank, other] {
            NSDocumentController.shared.addDocument(document)
            addTeardownBlock { NSDocumentController.shared.removeDocument(document) }
        }
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: other.analysis)
        other.analysis.tools.append(treeSet)
        XCTAssertTrue(other.isDocumentEdited, "a tool was put in it")
        XCTAssertFalse(blank.isDocumentEdited, "nothing was done to the other document")

        other.updateChangeCount(.changeCleared)
        treeSet.burninFraction = 0.25
        treeSet.frameOnCanvas = NSRect(x: 10, y: 10, width: 50, height: 50)
        other.analysis.notes = "a note"
        XCTAssertTrue(other.isDocumentEdited)
        XCTAssertFalse(blank.isDocumentEdited)

        // a variable of a model is in the document its model is in
        other.updateChangeCount(.changeCleared)
        let model = Model(frameOnCanvas: frame, analysis: other.analysis)
        other.analysis.tools.append(model)
        model.readRev("x ~ dnExponential(1.0)")
        other.updateChangeCount(.changeCleared)
        model.nodes[0].parameterName = "renamed"
        XCTAssertTrue(other.isDocumentEdited)
        XCTAssertFalse(blank.isDocumentEdited)
        XCTAssertTrue(other.holds(model.nodes[0]))
        XCTAssertFalse(blank.holds(model.nodes[0]))
    }

    /// Opening a saved analysis used to mark every other open document as changed,
    /// so that closing an untouched blank window asked whether to save it.
    func testOpeningADocumentDoesNotChangeTheOthers() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let saved = makeDocument()
        saved.analysis.tools.append(TreeSet(frameOnCanvas: frame, analysis: saved.analysis))
        let model = Model(frameOnCanvas: frame, analysis: saved.analysis)
        saved.analysis.tools.append(model)
        model.readRev("x ~ dnExponential(1.0)")
        let data = try saved.data(ofType: "revgui")

        let blank = makeDocument()
        NSDocumentController.shared.addDocument(blank)
        addTeardownBlock { NSDocumentController.shared.removeDocument(blank) }
        _ = blank.analysis
        XCTAssertFalse(blank.isDocumentEdited)

        let opened = makeDocument()
        NSDocumentController.shared.addDocument(opened)
        addTeardownBlock { NSDocumentController.shared.removeDocument(opened) }
        try opened.read(from: data, ofType: "revgui")
        XCTAssertEqual(opened.analysis.tools.count, 2)
        XCTAssertFalse(blank.isDocumentEdited, "opening another document is not a change to this one")
        XCTAssertFalse(opened.isDocumentEdited, "a document that was just read has not been changed")

        // and work in the opened document leaves the blank one alone
        (opened.analysis.tools[0] as? TreeSet)?.burninFraction = 0.5
        XCTAssertTrue(opened.isDocumentEdited)
        XCTAssertFalse(blank.isDocumentEdited)
    }
}
