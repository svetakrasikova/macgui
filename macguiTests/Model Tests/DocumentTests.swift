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

    func testInletsAndOutletsSayWhatTheyAre() throws {
        XCTAssertEqual(Connector.toolTip(type: .alignedData, isOutlet: true), "Outlet: aligned data\nDrag from here to a green inlet of another tool.")
        XCTAssertEqual(Connector.toolTip(type: .treedata, isOutlet: false), "Inlet: trees\nDrag an arrow here from a red outlet of another tool.")
        // every kind says something of its own
        let kinds: [ConnectorType] = [.alignedData, .unalignedData, .treedata, .purple, .magenta, .orange, .readnumbers, .numberSummary, .taxa, .diagnosis]
        XCTAssertEqual(Set(kinds.map { Connector.describe(type: $0).carries }).count, kinds.count)
        XCTAssertEqual(Set(kinds.map { Connector.describe(type: $0).colour }).count, kinds.count)

        // on the canvas: each inlet and outlet of a tool has its tip
        let document = makeDocument()
        let analysis = document.analysis
        let model = Model(frameOnCanvas: NSRect(x: 300, y: 60, width: 50, height: 50), analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: NSRect(x: 300, y: 400, width: 50, height: 50), analysis: analysis)
        analysis.tools = [model, mcmc]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let canvas = try XCTUnwrap(windowController.canvasViewController)
        func tips(of tool: ToolObject) throws -> [String] {
            let controller = try XCTUnwrap(canvas.children.compactMap { $0 as? CanvasToolViewController }.first { $0.tool === tool })
            func items(in view: NSView) -> [NSView] {
                return view.subviews.flatMap { ($0 is ConnectorItemArrowView ? [$0] : []) + items(in: $0) }
            }
            return items(in: controller.view).compactMap { $0.toolTip }.sorted()
        }
        let ofModel = try tips(of: model)
        XCTAssertTrue(ofModel.contains("Outlet: the model\nDrag from here to a purple inlet of another tool."), "\(ofModel)")
        XCTAssertTrue(ofModel.contains("Inlet: aligned data\nDrag an arrow here from a green outlet of another tool."), "\(ofModel)")
        XCTAssertTrue(ofModel.contains { $0.hasPrefix("Inlet: taxa and their ages") }, "\(ofModel)")
        let ofChain = try tips(of: mcmc)
        XCTAssertTrue(ofChain.contains("Inlet: the model\nDrag an arrow here from a purple outlet of another tool."), "\(ofChain)")
        XCTAssertTrue(ofChain.contains { $0.hasPrefix("Outlet: sampled parameters") } && ofChain.contains { $0.hasPrefix("Outlet: trees") }, "\(ofChain)")
    }

    func testADeletedToolGoesInAPuffAndTheToolsTipKeepsOffItsConnectors() throws {
        let document = makeDocument()
        let analysis = document.analysis
        let model = Model(frameOnCanvas: NSRect(x: 300, y: 200, width: 50, height: 50), analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: NSRect(x: 300, y: 400, width: 50, height: 50), analysis: analysis)
        analysis.tools = [model, mcmc]
        analysis.arrows = [try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple))]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let canvas = try XCTUnwrap(windowController.canvasViewController)
        func controller(of tool: ToolObject) throws -> CanvasToolViewController {
            return try XCTUnwrap(canvas.children.compactMap { $0 as? CanvasToolViewController }.first { $0.tool === tool })
        }

        // a point on an inlet or outlet is known to be on one, a point in the middle of the tool is not
        let chain = try controller(of: mcmc)
        let connector = try XCTUnwrap(chain.connectorViews.first)
        let onConnector = connector.convert(NSPoint(x: connector.bounds.midX, y: connector.bounds.midY), to: nil)
        XCTAssertTrue(chain.isOnConnector(onConnector))
        XCTAssertFalse(chain.isOnConnector(chain.view.convert(NSPoint(x: chain.view.bounds.midX, y: chain.view.bounds.midY), to: nil)))

        // deleted, the tool goes in a puff where it was, and the puff clears itself away
        func puffs() -> [CALayer] { return (canvas.canvasView.layer?.sublayers ?? []).filter { $0.name == GenericCanvasViewController.puffLayerName } }
        XCTAssertTrue(puffs().isEmpty)
        let where_ = try controller(of: model).view.frame
        try controller(of: model).viewSelected = true
        canvas.deleteSelectedCanvasObjects()
        XCTAssertEqual(puffs().map { $0.frame }, [where_])
        // a burst of wisps of cloud from the middle of where it stood (or, with less motion asked for, the tool fading)
        if let emitter = puffs().first as? CAEmitterLayer {
            XCTAssertEqual(emitter.emitterPosition, CGPoint(x: where_.width / 2, y: where_.height / 2))
            XCTAssertEqual(emitter.birthRate, 1)
            XCTAssertNotNil(emitter.emitterCells?.first?.contents)
            XCTAssertNotNil(GenericCanvasViewController.puffWisp)
            // the burst is short: after it no more wisps are given off, and those that are out fade
            RunLoop.current.run(until: Date().addingTimeInterval(GenericCanvasViewController.puffBurst + 0.1))
            XCTAssertEqual(emitter.birthRate, 0)
        } else {
            XCTAssertTrue(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        XCTAssertFalse(analysis.tools.contains { $0 === model })
        RunLoop.current.run(until: Date().addingTimeInterval(GenericCanvasViewController.puffDuration + 0.4))
        XCTAssertTrue(puffs().isEmpty)
    }

    func testDraggingABoxSelectsWhatIsInIt() throws {
        let document = makeDocument()
        let analysis = document.analysis
        let reader = ReadTree(frameOnCanvas: NSRect(x: 60, y: 60, width: 50, height: 50), analysis: analysis)
        let model = Model(frameOnCanvas: NSRect(x: 300, y: 60, width: 50, height: 50), analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: NSRect(x: 300, y: 400, width: 50, height: 50), analysis: analysis)
        analysis.tools = [reader, model, mcmc]
        analysis.arrows = [try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)), try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple))]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.setContentSize(NSSize(width: 1000, height: 800))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let canvas = try XCTUnwrap(windowController.canvasViewController)
        func selected() -> [String] {
            return canvas.children.compactMap { $0 as? CanvasObjectViewController }.filter { $0.viewSelected }.map { controller in
                if let arrow = controller as? ArrowViewController { return "arrow to \(arrow.targetTool.name)" }
                return controller.tool?.name ?? "?"
            }.sorted()
        }
        func drag(_ box: NSRect) {
            canvas.mouseDownOnCanvasView()
            canvas.selectBySelectionBox(selectedArea: box)
        }
        // (an arrow's view is as large as the canvas: what counts is the arrow drawn in it)
        XCTAssertEqual(canvas.children.compactMap { ($0 as? ArrowViewController)?.view.frame.size }.first, canvas.canvasView.frame.size)
        // a box on the first tool alone takes that tool, and not the arrow that starts under it
        drag(NSRect(x: 62, y: 62, width: 46, height: 46))
        XCTAssertEqual(selected(), ["readtree"])
        // a looser box, which reaches the arrow where it comes out from under the tool, takes the arrow too
        drag(NSRect(x: 40, y: 40, width: 90, height: 90))
        XCTAssertEqual(selected(), ["arrow to model", "readtree"])
        // a box across the middle of the first arrow, touching no tool, takes that arrow and no other
        drag(NSRect(x: 180, y: 60, width: 40, height: 50))
        XCTAssertEqual(selected(), ["arrow to model"])
        // a box beside the arrow, not on it, takes nothing; nor does one on empty paper
        drag(NSRect(x: 180, y: 120, width: 40, height: 50))
        XCTAssertEqual(selected(), [])
        drag(NSRect(x: 600, y: 600, width: 50, height: 50))
        XCTAssertEqual(selected(), [])
        // the arrow that runs upwards is taken by a thin box across it
        drag(NSRect(x: 310, y: 240, width: 30, height: 4))
        XCTAssertEqual(selected(), ["arrow to mcmc"])
        // a box over two tools takes them and the arrow between them
        drag(NSRect(x: 62, y: 62, width: 286, height: 46))
        XCTAssertEqual(selected(), ["arrow to model", "model", "readtree"])
        // as the box is made smaller, what it no longer touches is let go
        canvas.selectBySelectionBox(selectedArea: NSRect(x: 62, y: 62, width: 46, height: 46))
        XCTAssertEqual(selected(), ["readtree"])
        // and everything is taken only by a box over everything
        drag(NSRect(x: 0, y: 0, width: 700, height: 700))
        XCTAssertEqual(selected().count, 5)

        // the line of an arrow in a box: where it comes in and goes out
        let part = try XCTUnwrap(ArrowViewController.part(ofLineFrom: NSPoint(x: 0, y: 0), to: NSPoint(x: 10, y: 0), in: NSRect(x: 2, y: -1, width: 3, height: 2)))
        XCTAssertEqual(part.from, 0.2, accuracy: 1e-9)
        XCTAssertEqual(part.to, 0.5, accuracy: 1e-9)
        XCTAssertNil(ArrowViewController.part(ofLineFrom: NSPoint(x: 0, y: 0), to: NSPoint(x: 10, y: 0), in: NSRect(x: 2, y: 1, width: 3, height: 2)))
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
