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

    /// The documents these tests leave are told of no further changes. (A document that is left
    /// takes what a chain of a later test does to be a change to itself, and the system saves it
    /// on the main thread: the chains of the tests after these took four times as long, and the
    /// tools were given no samples while they ran.)
    override class func tearDown() {
        for document in Document.all.allObjects {
            NotificationCenter.default.removeObserver(document, name: .didUpdateDocument, object: nil)
            document.updateChangeCount(.changeCleared)
        }
        super.tearDown()
    }

    /// A sheet has its help button among its own buttons, opening a page that is in the book.
    func testTheMenusHaveNoTabItemsAndTheFormatMenuIsForTheNotebook() throws {
        // windows are not put together as tabs, so the system adds no tab items to the menus
        XCTAssertFalse(NSWindow.allowsAutomaticWindowTabbing)
        let mainMenu = try XCTUnwrap(NSApp.mainMenu)
        func titles(_ menu: NSMenu) -> [String] {
            return menu.items.flatMap { [$0.title] + ($0.submenu.map(titles) ?? []) }
        }
        for title in titles(mainMenu) {
            let isOfTabs = title.contains("Tab Bar") || title.contains("Tabs") || title.hasSuffix(" Tab") || title.contains("Tab to")
            XCTAssertFalse(isOfTabs, "the menus have the item \(title)")
        }

        // the Format menu is for a Notebook window only
        XCTAssertFalse(AppDelegate.formatMenuIsFor(nil))
        XCTAssertFalse(AppDelegate.formatMenuIsFor(NSWindow()))
        let notebook = NotebookWindowController(window: NSWindow())
        XCTAssertTrue(AppDelegate.formatMenuIsFor(notebook.window))

        // disabled, no item of it can be chosen, at any depth; enabled, the items are again
        // enabled or not by what the text view can do
        let format = try XCTUnwrap(mainMenu.item(withTitle: "Format"))
        func items(_ menu: NSMenu) -> [NSMenuItem] {
            return menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
        }
        func menus(_ item: NSMenuItem) -> [NSMenu] {
            guard let menu = item.submenu else { return [] }
            return [menu] + menu.items.flatMap(menus)
        }
        let all = items(try XCTUnwrap(format.submenu)).filter { !$0.isSeparatorItem }
        XCTAssertGreaterThan(all.count, 30)
        AppDelegate.setFormatMenu(format, enabled: false)
        XCTAssertFalse(format.isEnabled)
        XCTAssertTrue(all.allSatisfy { !$0.isEnabled })
        XCTAssertTrue(menus(format).allSatisfy { !$0.autoenablesItems })
        AppDelegate.setFormatMenu(format, enabled: true)
        XCTAssertTrue(format.isEnabled)
        XCTAssertTrue(menus(format).allSatisfy { $0.autoenablesItems })
        // (as it is when no Notebook is open)
        (NSApp.delegate as? AppDelegate)?.updateFormatMenu()
    }

    func testRestoreInSettingsKeepsTheWindowOpenAndCancelUndoesIt() throws {
        let manager = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.preferencesManager)
        let before = manager.mainCanvasBackroundColor
        let gridBefore = manager.mainCanvasGridColor
        defer {
            manager.mainCanvasBackroundColor = before
            manager.mainCanvasGridColor = gridBefore
            manager.cachedPreferences = [:]
        }
        manager.mainCanvasBackroundColor = NSColor.red
        manager.mainCanvasGridColor = NSColor.blue

        let storyboard = NSStoryboard(name: "Preferences", bundle: Bundle(for: PreferencesViewController.self))
        let controller = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "Preferences") as? PreferencesViewController)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let button = NSButton()

        // Restore: the original values, and the window is still there
        controller.restorePreferencesPushed(button)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(manager.mainCanvasBackroundColor, NSColor.white)
        XCTAssertEqual(manager.mainCanvasGridColor, NSColor.systemGray)

        // a change after Restore, then Cancel: as it was when the window was opened
        manager.mainCanvasGridColor = NSColor.green
        controller.cancelPushed(button)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(manager.mainCanvasBackroundColor, NSColor.red)
        XCTAssertEqual(manager.mainCanvasGridColor, NSColor.blue)

        // Restore and then Save: the original values are kept, and the window closes
        let again = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "Preferences") as? PreferencesViewController)
        let second = NSWindow(contentViewController: again)
        second.isReleasedWhenClosed = false
        second.orderFront(nil)
        defer { second.close() }
        again.restorePreferencesPushed(button)
        again.savePushed(button)
        XCTAssertFalse(second.isVisible)
        XCTAssertEqual(manager.mainCanvasBackroundColor, NSColor.white)
        XCTAssertTrue(manager.cachedPreferences.isEmpty)

        // a color that was saved is kept when the application is opened again (when the settings
        // are made ready, as at launch); a color that has no value gets the original one
        manager.mainCanvasBackroundColor = NSColor.red
        UserDefaults.standard.removeObject(forKey: PreferenceKey.mainCanvasGridColor.rawValue)
        manager.registerDefaultPreferences()
        XCTAssertEqual(manager.mainCanvasBackroundColor, NSColor.red)
        XCTAssertEqual(manager.mainCanvasGridColor, NSColor.systemGray)
    }

    func testTheSheetsHaveHelpButtonsOfTheirOwn() throws {
        let inBook = HelpButton.anchorsInBook
        func anchor(_ controller: NSWindowController) throws -> String {
            let window = try XCTUnwrap(controller.window)
            let content = window.contentView
            let button = try XCTUnwrap(HelpButton.button(in: window), "\(type(of: controller)) has no help button")
            XCTAssertTrue(inBook.contains(button.anchor), "\(button.anchor) is not in the book")
            window.layoutIfNeeded()
            XCTAssertGreaterThan(button.frame.width, 0)
            // coming to the front changes nothing about it
            HelpButton.giveButton(to: window)
            XCTAssertTrue(window.contentView === content)
            return button.anchor
        }
        XCTAssertEqual(try anchor(JointMoveEditor(variables: [])), "mcmc-moves")
        XCTAssertEqual(try anchor(CustomMonitorEditor(modelVariables: [], every: 10)), "mcmc-monitors")
        XCTAssertEqual(try anchor(AnalysisIssuesWindowController(title: "The check failed", explanation: "", issues: [])), "workspace-issues")
        let chooser = OutgroupChooser(taxa: ["A", "B"], outgroup: [], explanation: "", fallback: "A")
        XCTAssertEqual(try anchor(chooser), "tree-set")
        let analysis = Analysis(name: "sheets")
        let summary = NumberSetSummary(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        XCTAssertEqual(try anchor(NumberSetSummarySettingsController(tool: summary)), "number-set-summary")
        withExtendedLifetime(analysis) {}
    }

    /// The help book shows the picture of each tool: beside its name in the list of pages,
    /// and at the head of its page. Each picture the pages name is in the book.
    func testTheHelpBookShowsThePictureOfEachTool() throws {
        let book = try XCTUnwrap(Bundle.main.url(forResource: "RevBayes", withExtension: "help")).appendingPathComponent("Contents/Resources/en.lproj")
        let index = try String(contentsOf: book.appendingPathComponent("index.html"), encoding: .utf8)
        for type in ToolType.allCases {
            let picture = "images/\(type.rawValue).png"
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.appendingPathComponent(picture).path), picture)
            XCTAssertTrue(index.contains("<img class=\"tool\" src=\"\(picture)\" alt=\"\">"), "the list of pages shows \(type.rawValue)")
        }
        // every picture a page shows is there
        let pages = try FileManager.default.contentsOfDirectory(at: book, includingPropertiesForKeys: nil).filter { $0.pathExtension == "html" }
        XCTAssertGreaterThan(pages.count, 20)
        var shown = 0
        for page in pages {
            let text = try String(contentsOf: page, encoding: .utf8)
            for piece in text.components(separatedBy: "src=\"").dropFirst() {
                let source = String(piece.prefix { $0 != "\"" })
                XCTAssertTrue(FileManager.default.fileExists(atPath: book.appendingPathComponent(source).path), "\(page.lastPathComponent): \(source)")
                shown += 1
            }
        }
        XCTAssertGreaterThanOrEqual(shown, 2 * ToolType.allCases.count)
    }

    func testEveryWindowHasAHelpButtonThatOpensAPageOfTheHelpBook() throws {
        // every page a window can open is in the help book
        let inBook = HelpButton.anchorsInBook
        XCTAssertTrue(HelpTopics.allAnchors.isSubset(of: inBook), "not in the book: \(HelpTopics.allAnchors.subtracting(inBook).sorted())")
        // and every kind of tool has its page
        for type in ToolType.allCases { XCTAssertNotNil(HelpTopics.ofTools[type], type.rawValue) }
        var pictures: [(String, NSWindow)] = []
        func picture(_ name: String, _ window: NSWindow) {
            guard FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("help-pictures").path),
                  let view = window.contentView?.superview ?? window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("help-\(name).png"))
        }
        _ = pictures

        // the main window: in its bar
        let document = makeDocument()
        let analysis = document.analysis
        let model = Model(frameOnCanvas: NSRect(x: 300, y: 200, width: 50, height: 50), analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: NSRect(x: 300, y: 400, width: 50, height: 50), analysis: analysis)
        analysis.tools = [model, treeSet]
        document.makeWindowControllers()
        let main = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        main.showWindow(nil)
        defer { main.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(HelpButton.button(in: try XCTUnwrap(main.window))?.anchor, "workspace")
        picture("main", try XCTUnwrap(main.window))

        // a window a storyboard makes, filled by a view controller: the Model Tool. It gets its button
        // in a strip at its foot, and is still the window of its controller, at the size it had.
        let modelWindow = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        modelWindow.tool = model
        modelWindow.parameters = PaletteCategory.paletteCategoryList(palettItemsList: model.palettItems)
        modelWindow.showWindow(nil)
        defer { modelWindow.close() }
        let split = try XCTUnwrap(modelWindow.contentViewController as? ModelToolViewController)
        split.tool = model
        _ = split.canvasViewController?.view
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let before = try XCTUnwrap(modelWindow.window).frame
        HelpButton.giveButton(to: try XCTUnwrap(modelWindow.window))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let modelButton = try XCTUnwrap(HelpButton.button(in: try XCTUnwrap(modelWindow.window)))
        XCTAssertEqual(modelButton.anchor, "model-tool")
        XCTAssertTrue(modelWindow.contentViewController === split, "the window keeps its controller")
        XCTAssertNotNil(split.canvasViewController)
        XCTAssertEqual(try XCTUnwrap(modelWindow.window).frame.size, before.size)
        XCTAssertLessThan(modelButton.convert(modelButton.bounds, to: nil).minY, 20, "at the foot of the window")
        XCTAssertLessThan(modelButton.convert(modelButton.bounds, to: nil).minX, 30, "at the left")
        // (asked again, it is not given a second one)
        HelpButton.giveButton(to: try XCTUnwrap(modelWindow.window))
        func count(_ view: NSView) -> Int { return (view is HelpButton ? 1 : 0) + view.subviews.reduce(0) { $0 + count($1) } }
        XCTAssertEqual(count(try XCTUnwrap(modelWindow.window?.contentView)), 1)
        picture("model-tool", try XCTUnwrap(modelWindow.window))

        // the notebook
        let notebookWindow = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.notebook) as? NotebookWindowController)
        let notebook = try XCTUnwrap(notebookWindow.contentViewController as? NotebookViewController)
        notebook.analysis = analysis
        notebookWindow.showWindow(nil)
        defer { notebookWindow.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        HelpButton.giveButton(to: try XCTUnwrap(notebookWindow.window))
        XCTAssertEqual(HelpButton.button(in: try XCTUnwrap(notebookWindow.window))?.anchor, "notebook")
        XCTAssertTrue(notebookWindow.contentViewController === notebook)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        picture("notebook", try XCTUnwrap(notebookWindow.window))

        // a dialog with the settings of a tool: made taller for the strip its button stands in, at the lower left, opening the page of that tool
        let sheet = try XCTUnwrap(NSStoryboard.loadVC(.modalSheet) as? SheetViewController)
        sheet.tool = treeSet
        let dialog = NSWindow(contentViewController: sheet)
        dialog.isReleasedWhenClosed = false
        dialog.orderFront(nil)
        defer { dialog.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let dialogHeight = dialog.frame.height
        HelpButton.giveButton(to: dialog)
        let dialogButton = try XCTUnwrap(HelpButton.button(in: dialog))
        XCTAssertEqual(dialog.frame.height, dialogHeight + HelpButton.stripHeight, accuracy: 1, "what the dialog shows keeps its size")
        XCTAssertEqual(dialogButton.anchor, "tree-set")
        XCTAssertTrue(dialog.contentViewController === sheet)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertLessThan(dialogButton.convert(dialogButton.bounds, to: nil).minX, 30)
        XCTAssertLessThan(dialogButton.convert(dialogButton.bounds, to: nil).minY, 30)
        // (it covers none of the dialog's own buttons: this dialog has one at its lower left)
        func buttons(in view: NSView) -> [NSButton] { return view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) } }
        let place = dialogButton.convert(dialogButton.bounds, to: nil)
        for other in buttons(in: try XCTUnwrap(dialog.contentView)) where other !== dialogButton && !other.isHidden {
            XCTAssertFalse(other.convert(other.bounds, to: nil).intersects(place), "the help button covers \(other.title)")
        }
        picture("dialog", dialog)

        // a window built in code
        let tables = NumberTablesWindowController(tables: [], toolName: "Read Numbers")
        tables.showWindow(nil)
        defer { tables.close() }
        HelpButton.giveButton(to: try XCTUnwrap(tables.window))
        XCTAssertEqual(HelpButton.button(in: try XCTUnwrap(tables.window))?.anchor, "read-numbers")

        // an alert that holds the settings of a tool has the help button of alerts
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: treeSet))
        XCTAssertTrue(alert.showsHelp)
        XCTAssertEqual(alert.helpAnchor, "tree-set")
        // (its button opens the page in the help window of the application)
        XCTAssertTrue(alert.delegate is AlertHelp)
        XCTAssertEqual((alert.delegate as? AlertHelp)?.anchor, "tree-set")

        // a window that is none of the application's own (an open panel, an alert) is left alone
        let other = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        HelpButton.giveButton(to: other)
        XCTAssertNil(HelpButton.button(in: other))
    }

    func testHelpIsShownInAWindowOfTheApplication() throws {
        // every page a window or an alert opens is found in the help book
        for anchor in HelpTopics.allAnchors.sorted() {
            XCTAssertEqual(HelpWindowController.page(of: anchor)?.fragment, anchor, "no page for \(anchor)")
        }
        XCTAssertEqual(HelpWindowController.page(of: "mcmc-moves")?.lastPathComponent, "mcmc-tool.html")
        XCTAssertNil(HelpWindowController.page(of: "no-such-place"))

        // a help button opens the page in the help window, and the page is there to read
        let help = HelpWindowController.shared
        defer { help.close() }
        HelpButton.openHelp(at: "mcmc-moves")
        XCTAssertEqual(help.window?.isVisible, true)
        XCTAssertEqual(help.shownURL?.lastPathComponent, "mcmc-tool.html")
        XCTAssertEqual(help.shownURL?.fragment, "mcmc-moves")
        let limit = Date().addingTimeInterval(10)
        while !help.isLoaded, Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(help.isLoaded, "the page did not load")
        var text: String?
        help.webView.evaluateJavaScript("document.body.innerText") { result, _ in text = (result as? String) ?? "" }
        while text == nil, Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertGreaterThan(text?.count ?? 0, 200, "the page is blank")
        XCTAssertEqual(help.window?.title.isEmpty, false)

        // the help window goes on working while an alert is up
        XCTAssertEqual(help.window?.worksWhenModal, true)

        // an anchor no page has opens the first page
        HelpButton.openHelp(at: "no-such-place")
        XCTAssertEqual(help.shownURL?.lastPathComponent, "index.html")
    }

    /// Zoom In, Zoom Out and Actual Size of the View menu (Command-plus, Command-minus,
    /// Command-0) step through the sizes of the size button, which go up to 500%.
    func testTheWorkspaceIsZoomedFromTheViewMenuUpTo500Percent() throws {
        let document = makeDocument()
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let canvas = try XCTUnwrap(windowController.canvasViewController)
        let button = try XCTUnwrap((windowController.contentViewController as? MainSplitViewController)?.detailViewController.zoomPopUp)
        XCTAssertEqual(GenericCanvasViewController.sizes, [25, 50, 75, 100, 125, 150, 200, 300, 400, 500])
        XCTAssertEqual(Array(button.itemTitles.dropFirst()), GenericCanvasViewController.sizes.map { "\($0)%" })
        XCTAssertEqual(canvas.size, 100)
        XCTAssertFalse(canvas.canZoom(#selector(GenericCanvasViewController.actualSize(_:))))

        windowController.zoomIn(nil)
        XCTAssertEqual(canvas.size, 125)
        XCTAssertEqual(button.title, "125%")
        windowController.zoomOut(nil)
        windowController.zoomOut(nil)
        XCTAssertEqual(canvas.size, 75)
        windowController.actualSize(nil)
        XCTAssertEqual(canvas.size, 100)
        XCTAssertEqual(button.title, "100%")
        // what is in the middle of the view stays in the middle
        func middle() -> NSPoint {
            let seen = canvas.scrollView.documentVisibleRect
            return NSPoint(x: seen.midX, y: seen.midY)
        }
        canvas.show(middle: NSPoint(x: 900, y: 700))
        let before = middle()
        windowController.zoomIn(nil)
        windowController.zoomIn(nil)
        windowController.zoomIn(nil)
        XCTAssertEqual(canvas.size, 200)
        XCTAssertEqual(middle().x, before.x, accuracy: 2)
        XCTAssertEqual(middle().y, before.y, accuracy: 2)
        windowController.zoomOut(nil)
        XCTAssertEqual(middle().x, before.x, accuracy: 2)
        XCTAssertEqual(middle().y, before.y, accuracy: 2)
        // to the largest size, and no further
        for _ in 0..<12 { windowController.zoomIn(nil) }
        XCTAssertEqual(canvas.size, 500)
        XCTAssertEqual(canvas.scrollView.magnification, 7.5, accuracy: 0.001)
        XCTAssertEqual(button.title, "500%")
        XCTAssertFalse(canvas.canZoom(#selector(GenericCanvasViewController.zoomIn(_:))))
        XCTAssertTrue(canvas.canZoom(#selector(GenericCanvasViewController.zoomOut(_:))))
        // to the smallest
        for _ in 0..<12 { windowController.zoomOut(nil) }
        XCTAssertEqual(canvas.size, 25)
        XCTAssertFalse(canvas.canZoom(#selector(GenericCanvasViewController.zoomOut(_:))))
        // the last item of the size button
        button.selectItem(at: button.numberOfItems - 1)
        canvas.magnify(button)
        XCTAssertEqual(canvas.size, 500)
        // between two sizes of the list (after a pinch): the next of the list
        canvas.scrollView.magnification = 2.0
        XCTAssertEqual(canvas.nextSizeUp, 150)
        XCTAssertEqual(canvas.nextSizeDown, 125)

        // the items of the View menu
        let view = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let items = view.items.filter { ["Zoom In", "Zoom Out", "Actual Size"].contains($0.title) }
        XCTAssertEqual(items.map { $0.title }, ["Zoom In", "Zoom Out", "Actual Size"])
        // Snap to Grid is below them, and is checked while it is on
        let snap = try XCTUnwrap(view.item(withTitle: "Snap to Grid"))
        XCTAssertGreaterThan(view.index(of: snap), view.index(of: items[2]))
        let wasSnapping = GenericCanvasView.snapsToGrid
        XCTAssertEqual(snap.state, wasSnapping ? .on : .off)
        _ = snap.target?.perform(snap.action, with: snap)
        XCTAssertEqual(GenericCanvasView.snapsToGrid, !wasSnapping)
        XCTAssertEqual(snap.state, wasSnapping ? .off : .on)
        _ = snap.target?.perform(snap.action, with: snap)
        XCTAssertEqual(GenericCanvasView.snapsToGrid, wasSnapping)
        AppDelegate.givePlusAndMinus(toTheNotebook: false)
        XCTAssertEqual(items.map { $0.keyEquivalent }, ["+", "-", "0"])
        XCTAssertTrue(items.allSatisfy { $0.keyEquivalentModifierMask == .command })
        // while a Notebook window is in front, the keys are those of Bigger and Smaller of the Format menu
        let font = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Format")?.submenu?.item(withTitle: "Font")?.submenu)
        XCTAssertEqual([font.item(withTitle: "Bigger")?.keyEquivalent, font.item(withTitle: "Smaller")?.keyEquivalent], ["", ""])
        AppDelegate.givePlusAndMinus(toTheNotebook: true)
        XCTAssertEqual(items.map { $0.keyEquivalent }, ["", "", "0"])
        XCTAssertEqual([font.item(withTitle: "Bigger")?.keyEquivalent, font.item(withTitle: "Smaller")?.keyEquivalent], ["+", "-"])
        AppDelegate.givePlusAndMinus(toTheNotebook: false)
        XCTAssertEqual(items.map { $0.keyEquivalent }, ["+", "-", "0"])
    }

    func testInletsAndOutletsSayWhatTheyAre() throws {
        XCTAssertEqual(Connector.toolTip(type: .alignedData, isOutlet: true), "Outlet: aligned data\nDrag from here to a green triangle inlet of another tool.")
        XCTAssertEqual(Connector.toolTip(type: .treedata, isOutlet: false), "Inlet: trees\nDrag an arrow here from a vermilion triangle outlet of another tool.")
        // every kind says something of its own
        let kinds: [ConnectorType] = [.alignedData, .unalignedData, .treedata, .purple, .magenta, .orange, .readnumbers, .numberSummary, .taxa, .diagnosis, .treeDiagnosis]
        XCTAssertEqual(Set(kinds.map { Connector.describe(type: $0).carries }).count, kinds.count)
        XCTAssertEqual(Set(kinds.map { Connector.mark(of: $0) }).count, kinds.count)
        // no two kinds look the same: each has its own color and shape
        let every: [ConnectorType] = kinds + [.paupDistances, .treeDistances, .paupSession, .paupCriterion, .modelParameter]
        XCTAssertEqual(Set(every.map { Connector.mark(of: $0) }).count, every.count)
        // seven colors and black, which people who do not see every color can tell apart; the shape says the rest
        XCTAssertEqual(Set(every.map { Connector.describe(type: $0).color }), ["green", "blue", "vermilion", "pink", "sky blue", "yellow", "orange", "black"])
        XCTAssertEqual(Set(every.map { Connector.getColor(type: $0) }).count, 8)
        XCTAssertEqual(Connector.mark(of: .alignedData), "green triangle")
        XCTAssertEqual(Connector.mark(of: .paupDistances), "green star")
        XCTAssertEqual(Connector.mark(of: .orange), "vermilion square")
        XCTAssertEqual(Connector.mark(of: .diagnosis), "sky blue circle")
        XCTAssertEqual(Connector.toolTip(type: .taxa, isOutlet: false), "Inlet: taxa and their ages\nDrag an arrow here from an orange triangle outlet of another tool.")
        // the outline of each shape fills the place of the connector
        for shape in [Connector.Shape.triangle, .square, .circle, .diamond, .star] {
            let box = Connector.path(of: shape, in: CGRect(x: 0, y: 0, width: 10, height: 10)).boundingBoxOfPath
            XCTAssertGreaterThan(box.width, 8, shape.rawValue)
            XCTAssertGreaterThan(box.height, 8, shape.rawValue)
        }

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
        XCTAssertTrue(ofModel.contains("Outlet: the model\nDrag from here to a pink triangle inlet of another tool."), "\(ofModel)")
        XCTAssertTrue(ofModel.contains("Inlet: aligned data\nDrag an arrow here from a green triangle outlet of another tool."), "\(ofModel)")
        XCTAssertTrue(ofModel.contains { $0.hasPrefix("Inlet: taxa and their ages") }, "\(ofModel)")
        let ofChain = try tips(of: mcmc)
        XCTAssertTrue(ofChain.contains("Inlet: the model\nDrag an arrow here from a pink triangle outlet of another tool."), "\(ofChain)")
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
        // (a flip-book of five drawings of a cloud, in a small window of its own over the place)
        XCTAssertEqual(PuffEffect.frames.count, PuffEffect.frameCount)
        XCTAssertTrue(PuffEffect.showing.isEmpty)
        // (the drawings side by side, on paper and on a dark ground, as a picture to look at)
        let sheet = NSImage(size: NSSize(width: 128 * PuffEffect.frames.count, height: 256), flipped: false) { rect in
            NSColor.white.setFill(); NSRect(x: 0, y: 128, width: rect.width, height: 128).fill()
            NSColor(white: 0.15, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: rect.width, height: 128).fill()
            for (index, frame) in PuffEffect.frames.enumerated() {
                for y in [0, 128] { NSImage(cgImage: frame, size: NSSize(width: 128, height: 128)).draw(in: NSRect(x: 128 * index, y: y, width: 128, height: 128)) }
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("puff-frames.png"))
        }
        let gone = try controller(of: model)
        let window = try XCTUnwrap(gone.view.window)
        let where_ = window.convertToScreen(gone.view.convert(gone.view.bounds, to: nil))
        gone.viewSelected = true
        canvas.deleteSelectedCanvasObjects()
        let puff = try XCTUnwrap(PuffEffect.showing.first)
        XCTAssertEqual(PuffEffect.showing.count, 1)
        XCTAssertEqual(puff.frame.midX, where_.midX, accuracy: 0.5)
        XCTAssertEqual(puff.frame.midY, where_.midY, accuracy: 0.5)
        XCTAssertEqual(puff.frame.width, max(where_.width, where_.height) * PuffEffect.spread, accuracy: 0.5)
        XCTAssertTrue(puff.parent === window, "it goes with the window of the canvas")
        XCTAssertTrue(puff.ignoresMouseEvents)
        XCTAssertFalse(puff.isOpaque)
        XCTAssertFalse(analysis.tools.contains { $0 === model })
        RunLoop.current.run(until: Date().addingTimeInterval(PuffEffect.duration + 0.4))
        XCTAssertTrue(PuffEffect.showing.isEmpty)
        XCTAssertFalse(puff.isVisible)
        XCTAssertNil(puff.parent)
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
        // the arrow that runs upward is taken by a thin box across it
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
        XCTAssertEqual((0..<analysisView.toolView.numberOfSections).map { analysisView.toolView.numberOfItems(inSection: $0) }.reduce(0, +), ToolType.allCases.count, "the tools are in the strip")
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
        // the paper goes on past what is seen by half of it, to the right and upward: there is empty canvas to scroll to both ways
        XCTAssertEqual(canvasVC.canvasView.frame.width, scroll.contentView.bounds.width * 1.5, accuracy: 1.5, "half a window more to the right")
        // A window first shows the tools of its analysis, the bottom left corner of them at the bottom left
        // of the window; with no tools, the top of the first sheet. Above what is seen there is half a window more.
        var toolsBox = NSRect.null
        for tool in document.analysis.tools { toolsBox = toolsBox.union(tool.frameOnCanvas) }
        let seenHeight = scroll.contentView.bounds.height
        let firstY = toolsBox.isNull ? max(800, seenHeight) - seenHeight : max(toolsBox.minY - 30, 0)
        XCTAssertEqual(scroll.documentVisibleRect.minY, firstY, accuracy: 1, "where the window first shows the workspace")
        XCTAssertGreaterThanOrEqual(canvasVC.canvasView.frame.height, firstY + seenHeight * 1.5 - 1.5, "half a window more above")
        XCTAssertTrue(canvasVC.showsFirstPlace)
        XCTAssertGreaterThan(canvasVC.canvasView.frame.width, 1100, "wider than the 800 points it started with")
        // where the user has scrolled to is kept when the window changes size
        windowController.window?.setContentSize(NSSize(width: 900, height: 700))
        content.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        canvasVC.userScrolledCanvas()
        XCTAssertFalse(canvasVC.showsFirstPlace)
        canvasVC.canvasView.scroll(NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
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
        XCTAssertGreaterThanOrEqual(canvasVC.canvasView.frame.width, max(800, scroll.contentView.bounds.width * 1.5) - 1.5)
        XCTAssertLessThan(canvasVC.canvasView.frame.width, 1000)
        // scrolled into the empty canvas at the right and the top, there is more of it
        let widthBefore = canvasVC.canvasView.frame.width, heightBefore = canvasVC.canvasView.frame.height
        canvasVC.canvasView.scroll(NSPoint(x: widthBefore - scroll.contentView.bounds.width, y: heightBefore - scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertGreaterThan(canvasVC.canvasView.frame.width, widthBefore + 100)
        XCTAssertGreaterThan(canvasVC.canvasView.frame.height, heightBefore + 100)
        XCTAssertEqual(scroll.documentVisibleRect.maxX, widthBefore, accuracy: 1.5, "and what is seen stays where it was")
        canvasVC.canvasView.scroll(.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)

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
    /// The window of an analysis is saved with it: where it was, and how large.
    func testTheWindowOfAnAnalysisIsShownAgainAsItWasSaved() throws {
        let document = makeDocument()
        document.makeWindowControllers()
        let main = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        let window = try XCTUnwrap(main.window)
        defer { main.close() }
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
        let wanted = NSRect(x: screen.minX + 40, y: screen.minY + 30, width: min(777, screen.width - 80), height: min(555, screen.height - 60))
        window.setFrame(wanted, display: false)
        let data = try document.data(ofType: "revgui")
        XCTAssertEqual(document.analysis.windowFrame, window.frame)

        let read = Document()
        try read.read(from: data, ofType: "revgui")
        XCTAssertEqual(read.dataSource?.analyses.first?.windowFrame, window.frame)
        read.makeWindowControllers()
        let again = try XCTUnwrap(read.windowControllers.first as? MainWindowController)
        defer { again.close() }
        XCTAssertEqual(again.window?.frame, window.frame, "the size it was saved with, not the first size of a new window")
        XCTAssertFalse(again.shouldCascadeWindows)

        // a document that was never saved with a window has the first size of a new one
        XCTAssertNil(makeDocument().analysis.windowFrame)
        // a frame that no longer fits (the screen is smaller, or gone) is made to fit
        let small = NSRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(Document.fitted(NSRect(x: 200, y: 100, width: 600, height: 400), to: [small]), NSRect(x: 200, y: 100, width: 600, height: 400))
        XCTAssertEqual(Document.fitted(NSRect(x: 800, y: 500, width: 600, height: 400), to: [small]), NSRect(x: 400, y: 300, width: 600, height: 400))
        XCTAssertEqual(Document.fitted(NSRect(x: 3000, y: 100, width: 1600, height: 900), to: [small]), NSRect(x: 0, y: 0, width: 1000, height: 700))
    }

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

    // MARK: - About RevBayes

    /// The About window says what the program is, where its web site is, what its license is,
    /// which paper to cite, and which RevBayes core it was built with.
    /// The bits of an alignment are written to a document as a block of bytes. A document that
    /// was written before, with the bits as an array of numbers, is read as it was; and what is
    /// read is the same whichever way it was written.
    func testAnAlignmentIsWrittenCompactlyAndTheOldFormIsStillRead() throws {
        let words: [UInt] = [0, 1, UInt.max, UInt(1) << 63, 0x0123_4567_89AB_CDEF, 255, 256]
        XCTAssertEqual(Bitvector.uints(of: Bitvector.bytes(of: words)), words)
        XCTAssertEqual(Bitvector.bytes(of: words).count, words.count * 8)
        XCTAssertEqual(Array(Bitvector.bytes(of: [0x0102])), [2, 1, 0, 0, 0, 0, 0, 0], "the low byte first")
        XCTAssertEqual(Bitvector.uints(of: Data()), [])

        let sequence = String(repeating: "ACGTRYMKSWHBVDN?-ACGTTGCAAC", count: 80)
        let taxon = try TaxonDataDNA(taxonName: "Human", nucleotideString: sequence)
        let bits = Bitvector(numElements: 131)
        for index in [0, 5, 63, 64, 100, 130] { bits[index] = true }

        func oldForm(_ object: Any) -> Data {
            let archiver = BitsAsNumbersArchiver(requiringSecureCoding: false)
            archiver.encode(object, forKey: NSKeyedArchiveRootObjectKey)
            archiver.finishEncoding()
            return archiver.encodedData
        }
        let new = NSKeyedArchiver.archivedData(withRootObject: taxon), old = oldForm(taxon)
        XCTAssertLessThan(new.count * 2, old.count, "the new form takes less than half the room")
        for (data, form) in [(new, "new"), (old, "old")] {
            let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? TaxonDataDNA, form)
            XCTAssertEqual(read.characterDataString(), taxon.characterDataString(), form)
            XCTAssertEqual(read.taxonName, "Human", form)
            // written again, it is what the original is when written
            XCTAssertEqual(NSKeyedArchiver.archivedData(withRootObject: read), new, form)
            XCTAssertEqual(oldForm(read), old, form)
        }
        for (data, form) in [(NSKeyedArchiver.archivedData(withRootObject: bits), "new"), (oldForm(bits), "old")] {
            let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Bitvector, form)
            XCTAssertEqual((0..<131).filter { read[$0] }, [0, 5, 63, 64, 100, 130], form)
        }
    }

    /// The tutorials in a folder are listed by topic (the part of a file's name before "__"), each
    /// with the files it reads, which a list in the folder says.
    func testTheTutorialsOfAFolderAreListedByTopic() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorials-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for name in ["ctmc__mcmc_JC.revgui", "ctmc__mcmc_GTR.revgui", "clocks__m_GTR.revgui", "alone.revgui", "notes.txt", "ctmc__mcmc_JC.Rev"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        try "ctmc__mcmc_JC.revgui\tdata primates.nex (DNA)\nclocks__m_GTR.revgui\t data bears.nex (DNA), taxa bears.tsv \n".write(to: folder.appendingPathComponent("index.tsv"), atomically: true, encoding: .utf8)
        let tutorials = Tutorials.tutorials(in: folder)
        XCTAssertEqual(tutorials.map { $0.documentName }, ["alone", "clocks__m_GTR", "ctmc__mcmc_GTR", "ctmc__mcmc_JC"], "only the documents, in the order of their names")
        XCTAssertEqual(tutorials.map { $0.topic }, ["alone", "clocks", "ctmc", "ctmc"])
        XCTAssertEqual(tutorials.map { $0.name }, ["alone", "m_GTR", "mcmc_GTR", "mcmc_JC"])
        XCTAssertEqual(tutorials.map { $0.reads }, ["", "data bears.nex (DNA), taxa bears.tsv", "", "data primates.nex (DNA)"])
        let topics = Tutorials.byTopic(tutorials)
        // (in the order of the headings; a topic without a heading is last)
        XCTAssertEqual(topics.map { $0.topic }, ["ctmc", "clocks", "alone"])
        XCTAssertEqual(topics.map { $0.tutorials.count }, [2, 1, 1])
        XCTAssertEqual(Tutorials.title(ofTopic: "model_selection_bayes_factors"), "Model Selection with Bayes Factors")
        // every topic that comes with the program has a heading, and none reads like the name of a file
        for topic in Tutorials.byTopic(Tutorials.tutorials(in: Tutorials.folder)) {
            XCTAssertTrue(Tutorials.headings.contains { $0.topic == topic.topic }, "no heading for \(topic.topic)")
            let title = Tutorials.title(ofTopic: topic.topic)
            XCTAssertFalse(title.contains("_"), title)
            XCTAssertEqual(title.first?.isUppercase, true, title)
        }
        // every analysis has a title, which does not read like the name of a file; the name of its script is kept beside it
        let bundled = Tutorials.tutorials(in: Tutorials.folder)
        XCTAssertGreaterThan(bundled.count, 150)
        for tutorial in bundled {
            XCTAssertFalse(tutorial.title.isEmpty, "no title for \(tutorial.documentName)")
            XCTAssertFalse(tutorial.title.contains("_"), tutorial.title)
            XCTAssertEqual(tutorial.listedTitle, tutorial.title)
        }
        for topic in Tutorials.byTopic(bundled) {
            XCTAssertEqual(Set(topic.tutorials.map { $0.title }).count, topic.tutorials.count, "two analyses of \(topic.topic) have the same title")
        }
        XCTAssertEqual(bundled.first { $0.documentName == "ctmc__mcmc_GTR_Gamma_Inv" }?.title, "GTR + Gamma + Invariant Sites")
        XCTAssertEqual(Tutorial(file: URL(fileURLWithPath: "/tmp/a__b_c.revgui"), topic: "a", name: "b_c", reads: "").listedTitle, "b_c", "without a title, the name of the script")
        XCTAssertEqual(TutorialsWindowController(tutorials: bundled).outline.tableColumns.map { $0.title }, ["Tutorial", "Script", "Reads"])
        XCTAssertEqual(Set(Tutorials.headings.map { $0.heading }).count, Tutorials.headings.count, "no two topics have the same heading")
        XCTAssertEqual(Tutorials.title(ofTopic: "something_new"), "Something New")
        // the topics are in the order of the headings: the introductions first
        let names = ["partition", "intro", "zzz_new", "biogeo", "mcmc"].map { Tutorial(file: URL(fileURLWithPath: "/tmp/\($0)__a.revgui"), topic: $0, name: "a", reads: "") }
        XCTAssertEqual(Tutorials.byTopic(names).map { $0.topic }, ["intro", "mcmc", "partition", "biogeo", "zzz_new"])
        XCTAssertEqual(Tutorials.tutorials(in: folder.appendingPathComponent("none")), [], "a folder that is not there has none")
        XCTAssertEqual(Tutorials.tutorials(in: nil), [])

        // the window: topics, and under each its tutorials; Open is for a tutorial, not for a topic
        let controller = TutorialsWindowController(tutorials: tutorials)
        XCTAssertEqual(controller.outline.numberOfRows, 3, "the topics, closed")
        XCTAssertFalse(controller.openButton.isEnabled)
        controller.outline.expandItem(controller.topics[0])
        XCTAssertEqual(controller.outline.numberOfRows, 5)
        controller.outline.selectRowIndexes([3], byExtendingSelection: false)
        XCTAssertNil(controller.selectedTutorial, "a topic")
        XCTAssertFalse(controller.openButton.isEnabled)
        controller.outline.selectRowIndexes([2], byExtendingSelection: false)
        XCTAssertEqual(controller.selectedTutorial?.documentName, "ctmc__mcmc_JC")
        XCTAssertTrue(controller.openButton.isEnabled)
        XCTAssertEqual(HelpTopics.ofWindowControllers["TutorialsWindowController"]?.anchor, "workspace-tutorials")
        XCTAssertTrue(HelpButton.anchorsInBook.contains("workspace-tutorials"))
    }

    /// A tutorial that needs something the RevBayes in the program does not have is not listed.
    /// A list in the folder (needs.tsv) says what a tutorial needs. The tutorials on the words
    /// of Europe4 need dnPhyloTKF91.
    func testATutorialIsListedOnlyIfRevBayesHasWhatItNeeds() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorials-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for name in ["a__one.revgui", "b__two.revgui", "b__three.revgui"] { try Data().write(to: folder.appendingPathComponent(name)) }
        XCTAssertEqual(Tutorials.tutorials(in: folder, has: { _ in false }).map { $0.documentName }, ["a__one", "b__three", "b__two"], "no list: nothing is left out")
        try "b__two.revgui\tdnSomething\nb__three.revgui\t dnOther \n".write(to: folder.appendingPathComponent("needs.tsv"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Tutorials.tutorials(in: folder, has: { _ in false }).map { $0.documentName }, ["a__one"])
        XCTAssertEqual(Tutorials.tutorials(in: folder, has: { $0 == "dnSomething" }).map { $0.documentName }, ["a__one", "b__two"])
        XCTAssertEqual(Tutorials.tutorials(in: folder, has: { _ in true }).map { $0.documentName }, ["a__one", "b__three", "b__two"])

        // what RevBayes has is asked of the RevBayes in the program
        XCTAssertTrue(Tutorials.coreHas("dnNormal"))
        XCTAssertTrue(Tutorials.coreHas("mvScale"))
        XCTAssertTrue(Tutorials.coreHas("mnModel"))
        XCTAssertTrue(Tutorials.coreHas("fnGTR"))
        XCTAssertFalse(Tutorials.coreHas("dnNoSuchDistribution"))

        // the tutorials on the words of Europe4
        let bundled = Tutorials.tutorials(in: Tutorials.folder)
        try XCTSkipIf(bundled.isEmpty, "The tutorials are not in this build.")
        XCTAssertEqual(bundled.contains { $0.topic == "tkf91" }, Tutorials.coreHas("dnPhyloTKF91"), "listed only with a RevBayes that has dnPhyloTKF91")
        let all = Tutorials.tutorials(in: Tutorials.folder, has: { _ in true })
        XCTAssertEqual(all.filter { $0.topic == "tkf91" }.map { $0.documentName }, ["tkf91__europe4_F81", "tkf91__europe4_GTR", "tkf91__europe4_NaturalClass"], "all are in the application")
        XCTAssertEqual(all.filter { $0.topic == "tkf91" }.map { $0.title }, ["Europe4 Words: F81 + Gamma", "Europe4 Words: GTR + Gamma", "Europe4 Words: Natural Classes + Gamma"])
        XCTAssertEqual(all.filter { $0.topic == "tkf91" }.map { $0.reads.isEmpty }, [false, false, false], "what they read is known")
        // the tutorial with stochastic mappings under a substitution model needs the monitor that draws them
        XCTAssertEqual(bundled.contains { $0.documentName == "ctmc__mcmc_GTR_Gamma_Inv_Mappings" }, Tutorials.coreHas("mnCTMCStochasticMap"), "listed only with a RevBayes that has mnCTMCStochasticMap")
        XCTAssertEqual(all.first { $0.documentName == "ctmc__mcmc_GTR_Gamma_Inv_Mappings" }?.title, "GTR + Gamma + Invariant Sites, with Stochastic Mappings")
        XCTAssertFalse(Tutorials.tutorials(in: Tutorials.folder, has: { $0 != "mnCTMCStochasticMap" }).contains { $0.documentName == "ctmc__mcmc_GTR_Gamma_Inv_Mappings" })
        XCTAssertEqual(all.count - Tutorials.tutorials(in: Tutorials.folder, has: { _ in false }).count, 4, "no other tutorial needs anything")
        XCTAssertEqual(Tutorials.title(ofTopic: "tkf91"), "Insertion and Deletion (TKF91)")
    }

    /// The application has the tutorials in it, and Open Tutorial is in the File menu. A tutorial
    /// is opened as a new document without a file, called what the tutorial is called, and with
    /// nothing to save yet.
    func testATutorialOpensAsANewDocumentWithoutAFile() throws {
        (NSApp.delegate as? AppDelegate)?.addOpenTutorialItem()
        let file = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "File")?.submenu)
        let titles = file.items.map { $0.title }
        let item = try XCTUnwrap(file.items.first { $0.action == #selector(AppDelegate.openTutorial(_:)) })
        XCTAssertEqual(item.title, "Open Tutorial\u{2026}")
        XCTAssertEqual(titles.firstIndex(of: "Open Tutorial\u{2026}"), (titles.firstIndex(of: "Open Recent") ?? -2) + 1, "below Open Recent")
        (NSApp.delegate as? AppDelegate)?.addOpenTutorialItem()
        XCTAssertEqual(file.items.filter { $0.action == #selector(AppDelegate.openTutorial(_:)) }.count, 1, "added once")

        let tutorials = Tutorials.tutorials(in: Tutorials.folder)
        XCTAssertGreaterThan(tutorials.count, 100, "the tutorials are in the application")
        // (a few read no files at all)
        XCTAssertGreaterThan(tutorials.filter { !$0.reads.isEmpty }.count, tutorials.count * 9 / 10, "what a tutorial reads is known")
        let tutorial = try XCTUnwrap(tutorials.first { $0.documentName == "ctmc__mcmc_JC" })
        XCTAssertEqual(tutorial.topic, "ctmc")
        XCTAssertEqual(tutorial.name, "mcmc_JC")

        let before = NSDocumentController.shared.documents.count
        let document = try Tutorials.open(tutorial)
        defer {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(NSDocumentController.shared.documents.count, before + 1)
        XCTAssertNil(document.fileURL, "it has no file: the tutorial in the application is not written to")
        XCTAssertEqual(document.displayName, "ctmc__mcmc_JC")
        XCTAssertEqual(document.analysis.name, "ctmc__mcmc_JC")
        XCTAssertFalse(document.analysis.tools.isEmpty)
        XCTAssertTrue(document.analysis.tools.contains { $0 is MCMC })
        XCTAssertFalse(document.isDocumentEdited, "opening it is not an edit")
        XCTAssertNotNil(document.windowControllers.first?.window)
        XCTAssertEqual(document.windowControllers.first?.window?.title, "ctmc__mcmc_JC")
    }

    /// The tutorials in the application are ready to run and hold no results of an earlier run,
    /// so that running one does not begin with a warning that tools will be emptied.
    func testTheTutorialsInTheApplicationHoldNoResults() throws {
        let tutorials = Tutorials.tutorials(in: Tutorials.folder)
        try XCTSkipIf(tutorials.isEmpty, "The tutorials are not in this build.")
        var holding: [String] = [], unread: [String] = []
        for tutorial in tutorials {
            autoreleasepool {
                guard let data = try? Data(contentsOf: tutorial.file), let source = NSKeyedUnarchiver.unarchiveObject(with: data) as? DataSource else {
                    unread.append(tutorial.documentName)
                    return
                }
                DocumentTests.readTutorials.append(source)
                let held = source.analyses.flatMap { AnalysisCheck.resultsToClear(in: $0).map { "\($0.tool.name): \($0.holds)" } }
                if !held.isEmpty { holding.append("\(tutorial.documentName) (\(held.joined(separator: "; ")))") }
            }
        }
        XCTAssertEqual(unread, [], "every tutorial is read")
        XCTAssertEqual(holding, [], "no tutorial holds results")
        // and every one is ready to run as it is opened
        var notReady: [String] = []
        for tutorial in tutorials {
            autoreleasepool {
                guard let document = try? Tutorials.makeDocument(of: tutorial) else { return }
                DocumentTests.madeTutorials.append(document)
                let errors = AnalysisCheck(analysis: document.analysis).errors
                if !errors.isEmpty { notReady.append("\(tutorial.documentName): \(errors.map { $0.message }.prefix(3).joined(separator: " "))") }
                document.updateChangeCount(.changeCleared)
            }
        }
        XCTAssertEqual(notReady, [], "every tutorial is ready to run")
    }

    /// (What was read from the tutorials is kept until the tests end: the tools of an analysis
    /// are not written to be thrown away while others still stand.)
    static var readTutorials: [DataSource] = []
    static var madeTutorials: [Document] = []

    func testCitationsAreCopiedByTheirButtons() throws {
        // a clipboard of the test's own: the user's is left alone
        let board = NSPasteboard.withUniqueName()
        let general = Citation.pasteboard
        Citation.pasteboard = board
        defer { Citation.pasteboard = general; board.releaseGlobally() }

        // the button copies its text, as plain text, and shows a check mark
        let button = CopyButton(text: Citation.pip.text)
        XCTAssertFalse(button.showsCheck)
        button.performClick(nil)
        XCTAssertEqual(board.string(forType: .string), Citation.pip.text)
        XCTAssertTrue(button.showsCheck)
        XCTAssertNotNil(button.image)

        // every citation is one line that ends with a period, and none is there twice
        for citation in Citation.all {
            XCTAssertFalse(citation.text.contains("\n"), citation.name)
            XCTAssertTrue(citation.text.hasSuffix("."), citation.name)
        }
        XCTAssertEqual(Set(Citation.all.map { $0.text }).count, Citation.all.count)

        // the About window: the citation of the program has a button; the text around it is kept
        let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let about = AboutWindowController(credits: delegate.aboutCredits())
        XCTAssertEqual(about.copyButton?.text, Citation.revBayes.text)
        XCTAssertTrue(about.aboveLabel.stringValue.contains("GNU General Public License, version 3"))
        XCTAssertTrue(about.aboveLabel.stringValue.hasSuffix("please cite:"))
        XCTAssertTrue(about.belowLabel.stringValue.contains("RevBayes core"))
        XCTAssertFalse(about.aboveLabel.stringValue.contains("Höhna"))
        about.copyButton?.performClick(nil)
        XCTAssertEqual(board.string(forType: .string), Citation.revBayes.text)

        // the notice of PAUP*
        let notice = PaupAttributionWindow()
        XCTAssertEqual(notice.copyButton?.text, PaupLocation.citation)

        // the form of each alignment program
        for method in Align.methods {
            let form = OptionsFormViewController(method: method)
            _ = form.view
            XCTAssertEqual(form.copyButton?.text, Citation.of(method)?.text)
            XCTAssertNotNil(form.copyButton, "\(method)")
        }

        // the information sheets of the tools
        let sheet = Citation.accessory(AlignmentSet.citations, introduction: "Cite:", below: NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 56)))
        XCTAssertEqual(Citation.copyButtons(in: sheet).map { $0.text }, [Citation.tkf91.text, Citation.tkf91Algorithm.text, Citation.pip.text])
        XCTAssertGreaterThan(sheet.frame.height, 56 + 3 * CopyButton.side)
        XCTAssertEqual(HistorySet.citations, [.stochasticMapping, .stochasticMappingOfCharacters])
        XCTAssertEqual(AlignmentSetSummary.citations, [.alignmentUncertainty, .alignmentMetric])

        // the citations of an analysis: the program, and what its tools use, each once
        let analysis = Analysis(name: "Uralic")
        XCTAssertEqual(Citation.of(analysis), [.revBayes])
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(align)
        analysis.tools.append(AlignmentSetSummary(frameOnCanvas: frame, analysis: analysis))
        analysis.tools.append(HistorySet(frameOnCanvas: frame, analysis: analysis))
        analysis.tools.append(HistorySetSummary(frameOnCanvas: frame, analysis: analysis))
        let expected: [Citation] = [.revBayes, Citation.of(align.method)!, .alignmentUncertainty, .alignmentMetric, .stochasticMapping, .stochasticMappingOfCharacters]
        XCTAssertEqual(Citation.of(analysis), expected)

        // a model: its script is searched for the models a paper is known for
        let gtrScript = """
            er ~ dnDirichlet(v(1,1,1,1,1,1))
            Q := fnGTR(er, pi)
            sr := fnDiscretizeGamma(alpha, alpha, 4)
            seq ~ dnPhyloCTMC(tree=psi, Q=Q, siteRates=sr, pInv = p_inv, type="DNA")
            """
        XCTAssertEqual(Citation.of(revScript: gtrScript), [.likelihood, .gtr, .gammaRates, .invariableSitesAndGamma])
        XCTAssertEqual(Citation.of(revScript: "Q := fnHKY(kappa, pi)\nseq ~ dnPhyloCTMC(tree=psi, Q=Q, pInv=p)"), [.likelihood, .hky])
        XCTAssertEqual(Citation.of(revScript: "Q <- fnJC(4)"), [.jukesCantor])
        XCTAssertEqual(Citation.of(revScript: "Q <- fnJC(3)\nm ~ dnPhyloCTMC(tree=psi, Q=Q, type=\"Standard\")"), [.likelihood, .jukesCantor, .mk])
        XCTAssertEqual(Citation.of(revScript: "Q := fnGTRx(er)\nx ~ dnNormal(0, 1)"), [])
        XCTAssertEqual(Citation.of(revScript: "psi ~ dnBDP(lambda, mu, rootAge=1, taxa=taxa)"), [.birthDeath])
        XCTAssertEqual(Citation.revNames(in: "x ~ dnNormal(0,1); moves.append(mvSlide(x))"), ["dnNormal", "mvSlide"])

        // the tutorial of the GTR + Gamma + Invariant Sites model, as it is in the repository
        let tutorial = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TutorialDocuments/runs/ctmc__mcmc_GTR_Gamma_Inv.revgui")
        if let data = try? Data(contentsOf: tutorial) {
            let opened = makeDocument()
            try opened.read(from: data, ofType: "revgui")
            let cited = (opened.dataSource?.analyses ?? []).flatMap { Citation.of($0) }
            for wanted in [Citation.revBayes, .graphicalModels, .likelihood, .gtr, .gammaRates, .invariableSitesAndGamma, .metropolis, .hastings] {
                XCTAssertTrue(cited.contains(wanted), wanted.name)
            }
        }

        // an MCMC Tool: how it samples
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        XCTAssertEqual(Citation.of(mcmc), [.metropolis, .hastings])
        mcmc.chains = 4
        XCTAssertEqual(Citation.of(mcmc), [.metropolis, .hastings, .metropolisCoupling, .metropolisCouplingInPhylogenetics])
        // (a model with nothing in it has nothing to cite)
        XCTAssertEqual(Citation.of(Model(frameOnCanvas: frame, analysis: analysis)), [])

        // its window: a button for each, and one for all (one to a line, in the order of the alphabet)
        let window = CitationsWindowController(citations: expected, analysisName: analysis.name)
        XCTAssertEqual(window.window?.title, "Citations for Uralic")
        XCTAssertEqual(window.rows.flatMap { Citation.copyButtons(in: $0) }.map { $0.text }, expected.map { $0.text })
        window.copyAll(nil)
        let all = try XCTUnwrap(board.string(forType: .string)).components(separatedBy: "\n")
        XCTAssertEqual(all.count, expected.count + 1)
        XCTAssertTrue(all[0].hasPrefix("Höhna"))
        XCTAssertTrue(all[1].hasPrefix("Huelsenbeck"))
        XCTAssertTrue(all[expected.count - 1].hasPrefix("Sievers") || all[expected.count - 1].hasPrefix("Schwartz"))
    }

    func testAboutWindowDescribesTheProgram() throws {
        let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let credits = delegate.aboutCredits()
        let text = credits.string
        XCTAssertTrue(text.contains("Bayesian inference of phylogeny"))
        XCTAssertTrue(text.contains("revbayes.github.io"))
        XCTAssertTrue(text.contains("GNU General Public License, version 3"))
        XCTAssertTrue(text.contains("Höhna"))
        XCTAssertTrue(text.contains("65:726–736"))

        // the web site is a link
        let site = (text as NSString).range(of: "revbayes.github.io")
        XCTAssertNotNil(credits.attribute(.link, at: site.location, effectiveRange: nil))

        // the version of the core is the last line, and it is filled in
        let version = try XCTUnwrap(delegate.coreBridge.coreVersion())
        XCTAssertTrue(text.hasSuffix("RevBayes core " + version))

        // before it, which build of the program this is, and the commit it was made from
        XCTAssertEqual(AppDelegate.buildDescription(info: ["CFBundleVersion": "726", "RBGitCommit": "e75f806+"]), "Build 726 (e75f806+)")
        XCTAssertNil(AppDelegate.buildDescription(info: ["CFBundleVersion": "1"]), "not built from a git checkout")
        let build = try XCTUnwrap(AppDelegate.buildDescription(), "the build stamps the application")
        XCTAssertNotNil(build.range(of: #"^Build [1-9]\d+ \([0-9a-f]{7,}\+?\)$"#, options: .regularExpression), build)
        XCTAssertTrue(text.hasSuffix(build + "\nRevBayes core " + version))
        XCTAssertNotNil(version.range(of: #"^\d+\.\d+\S* \(.+, .+, \d{4}-\d{2}-\d{2}\)$"#, options: .regularExpression), version)
    }

    /// A document that is opened from its file and only looked at is not edited: what its tools
    /// do to bring themselves up to date (an MCMC Tool lists the moves of its model) is done
    /// while it is read. It used to be done when the workspace was first shown, so that the
    /// window said "Edited" at once, and closing it asked whether to save.
    func testADocumentOpenedFromItsFileIsNotEdited() throws {
        let tutorials = Tutorials.tutorials(in: Tutorials.folder)
        for name in ["partition__mcmc_Partition_gene", "ctmc__mcmc_JC"] {
            let tutorial = try XCTUnwrap(tutorials.first { $0.documentName == name })
            let document = makeDocument()
            NSDocumentController.shared.addDocument(document)
            defer {
                document.updateChangeCount(.changeCleared)
                document.close()
            }
            try document.read(from: try Data(contentsOf: tutorial.file), ofType: "revgui")
            XCTAssertFalse(document.isDocumentEdited, name)
            // the workspace asks each tool whether it is ready, when it is shown
            XCTAssertTrue(document.analysis.tools.contains { $0 is MCMC })
            for tool in document.analysis.tools { _ = tool.unresolvedReasons }
            document.makeWindowControllers()
            document.showWindows()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertFalse(document.isDocumentEdited, "\(name): showing it is not an edit")
        }
    }

    // MARK: - The likelihood model of PAUP*

    /// Every option of the lset command of PAUP* is a setting, once.
    func testEveryOptionOfTheLikelihoodModelOfPaupIsASetting() {
        let keys = PaupLikelihoodSetting.all.map { $0.key }
        XCTAssertEqual(keys.count, 49)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(PaupLikelihoodSetting.groups.count, 9)
        for setting in PaupLikelihoodSetting.all {
            XCTAssertFalse(setting.label.isEmpty, setting.key)
            if !setting.choices.isEmpty {
                XCTAssertTrue(setting.choices.contains { $0.value == setting.factory }, "\(setting.key) starts with a value that is not a choice")
            }
            if setting.applies != nil { XCTAssertFalse(setting.usedWhen.isEmpty, setting.key) }
        }
    }

    /// PAUP* is told only the settings that differ from what it starts with, and only those
    /// that are used, given the others.
    func testTheLsetCommandHoldsTheSettingsThatWereChanged() throws {
        let options = PaupOptions()
        XCTAssertEqual(options.lsetString(), "")
        XCTAssertEqual(options.likelihoodSummary(), ["Every setting has its factory value"])

        options.setLikelihood("tratio", to: "estimate")
        XCTAssertEqual(options.lsetString(), "lset tratio=estimate;")
        options.setLikelihood("NST", to: "6")
        // the ratio is not used with six substitution types
        XCTAssertEqual(options.lsetString(), "lset NST=6;")
        options.setLikelihood("rmatrix", to: "estimate")
        options.setLikelihood("rates", to: "gamma")
        options.setLikelihood("shape", to: "estimate")
        options.setLikelihood("ncat", to: "8")
        options.setLikelihood("rclass", to: "abaaba")
        XCTAssertEqual(options.lsetString(), "lset NST=6 rmatrix=estimate rclass=(abaaba) rates=gamma shape=estimate ncat=8;")

        // a list of numbers is written in parentheses, and a single number is not
        options.setLikelihood("rmatrix", to: PaupLikelihoodSetting.typed)
        XCTAssertEqual(options.lsetString(), "lset NST=6 rates=gamma shape=estimate ncat=8;", "the rate classes are used when the rate matrix is estimated")
        options.setLikelihoodTyped("rmatrix", to: "1 2 1 1 2")
        options.setLikelihoodTyped("pinvar", to: "0.25")
        XCTAssertEqual(options.lsetString(), "lset NST=6 rmatrix=(1 2 1 1 2) rates=gamma shape=estimate ncat=8 pinvar=0.25;")

        // a name follows the word, and a list that was not typed yet is not sent
        options.lsSettings = [:]
        options.setLikelihood("rates", to: "siteSpec")
        options.setLikelihood("siteRates", to: "partition")
        options.setLikelihoodTyped("siteRates", to: "codons")
        options.setLikelihood("aaFreq", to: PaupLikelihoodSetting.typed)
        XCTAssertTrue(options.likelihoodIsIncomplete(PaupLikelihoodSetting.byKey["aaFreq"]!))
        options.setLikelihood("clock", to: "yes")
        XCTAssertEqual(options.lsetString(), "lset rates=siteSpec siteRates=partition:codons clock=yes;")
        XCTAssertEqual(options.likelihoodSummary(), ["rates: siteSpec", "siteRates: partition:codons", "clock: yes"])
        XCTAssertEqual(options.methodsAssumptionsString(), "pset opt=accTran;")
        options.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual(options.methodsAssumptionsString(), options.lsetString())

        // the settings are kept with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: options, requiringSecureCoding: false)
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? PaupOptions)
        XCTAssertEqual(read.lsSettings, options.lsSettings)
        XCTAssertEqual(read.lsetString(), options.lsetString())

        options.revertLikelihoodToFactorySettings()
        XCTAssertEqual(options.lsetString(), "")

        // what is typed is checked
        XCTAssertNil(PaupLikelihoodSetting.byKey["spToler"]!.problem(withTyped: "1e-08"))
        XCTAssertEqual(PaupLikelihoodSetting.byKey["spToler"]!.problem(withTyped: "small"), "Enter a number.")
        XCTAssertEqual(PaupLikelihoodSetting.byKey["ncat"]!.problem(withTyped: "4.5"), "Enter a whole number.")
        XCTAssertEqual(PaupLikelihoodSetting.byKey["rmatrix"]!.problem(withTyped: "1 2 x 1 1"), "Enter a number in each field.")

        // each number has its range, and is typed in digits
        func problem(_ key: String, _ text: String) -> String? { return PaupLikelihoodSetting.byKey[key]!.problem(withTyped: text) }
        for (key, text) in [("ncat", "1"), ("ncat", "8"), ("pinvar", "0"), ("pinvar", "0.999"), ("shape", "0.01"), ("shape", "1e2"), ("tratio", "2"),
                            ("rmatrix", "0 1 2.5 1 1"), ("baseFreq", "0.3 0.2 0.2"), ("maxPass", "1"), ("dpToler", "1e-10"), ("approxLim", "0"),
                            ("scoreDigits", "0"), ("nthreads", "4"), ("useBeagle", "0"), ("initBrLen", ".05"), ("gRateScale", "1")] {
            XCTAssertNil(problem(key, text), "\(key) \(text)")
        }
        XCTAssertEqual(problem("ncat", "0"), "Enter a whole number that is 1 or more.")
        XCTAssertEqual(problem("ncat", "-1"), "Enter a whole number that is 1 or more.")
        XCTAssertEqual(problem("maxPass", "0"), "Enter a whole number that is 1 or more.")
        XCTAssertEqual(problem("nthreads", "0"), "Enter a whole number that is 1 or more.")
        XCTAssertEqual(problem("scoreDigits", "-2"), "Enter a whole number that is 0 or more.")
        XCTAssertEqual(problem("pinvar", "1.5"), "Enter a number from 0 to less than 1.")
        XCTAssertEqual(problem("pinvar", "1"), "Enter a number from 0 to less than 1.")
        XCTAssertEqual(problem("pinvar", "-0.1"), "Enter a number from 0 to less than 1.")
        XCTAssertEqual(problem("shape", "0"), "Enter a number above 0.")
        XCTAssertEqual(problem("shape", "-1"), "Enter a number above 0.")
        XCTAssertEqual(problem("tratio", "0"), "Enter a number above 0.")
        XCTAssertEqual(problem("spToler", "0"), "Enter a number above 0.")
        XCTAssertEqual(problem("rmatrix", "1 -2 1 1 1"), "Enter a number that is 0 or more in each field.")
        XCTAssertEqual(problem("baseFreq", "0.3 0 0.2"), "Enter a number above 0 and less than 1 in each field.")
        XCTAssertEqual(problem("baseFreq", "0.3 1.2 0.2"), "Enter a number above 0 and less than 1 in each field.")
        XCTAssertEqual(problem("shape", "0x10"), "Enter a number.")
        XCTAssertEqual(problem("shape", "inf"), "Enter a number.")
        XCTAssertEqual(problem("shape", "nan"), "Enter a number.")
        XCTAssertEqual(problem("ncat", "99999999999999999999"), "Enter a whole number.")
        // every setting starts from a value it takes
        for setting in PaupLikelihoodSetting.all where PaupLikelihoodSetting.ranges[setting.key] != nil {
            XCTAssertNil(setting.problem(withTyped: setting.kind == .number ? setting.factory : setting.factoryTyped), setting.key)
        }
        XCTAssertEqual(Set(PaupLikelihoodSetting.ranges.keys).subtracting(PaupLikelihoodSetting.all.map { $0.key }), [])
        // frequencies are typed one at a time, so that they may add up to 1 or more for a while:
        // that is said in the window, and before a run; so is a number of an older document
        let frequencies = PaupLikelihoodSetting.byKey["baseFreq"]!
        XCTAssertTrue(frequencies.leavesNoRemainder("0.5 0.25 0.25"))
        XCTAssertTrue(frequencies.leavesNoRemainder("0.5 0.4 0.25"))
        XCTAssertFalse(frequencies.leavesNoRemainder("0.5 0.2 0.2"))
        let checkedOptions = PaupOptions()
        checkedOptions.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual(checkedOptions.likelihoodProblems(), [])
        checkedOptions.setLikelihood("baseFreq", to: PaupLikelihoodSetting.typed)
        checkedOptions.setLikelihoodTyped("baseFreq", to: "0.5 0.25 0.25")
        checkedOptions.setLikelihood("rates", to: "gamma")
        checkedOptions.setLikelihood("ncat", to: "0")
        XCTAssertEqual(Set(checkedOptions.likelihoodProblems()), ["Base frequencies: the values have to add up to less than 1.", "Rate categories: Enter a whole number that is 1 or more."])
        checkedOptions.criterion = PaupOptions.Criteria.parsimony.rawValue
        XCTAssertEqual(checkedOptions.likelihoodProblems(), [], "the settings are not used")
    }

    /// Every setting of the likelihood, distance and parsimony criteria says what it is for
    /// when the pointer rests on it.
    func testEverySettingOfTheCriteriaOfPaupHasAToolTip() throws {
        // likelihood: a tool tip for each setting, and none for a setting that is not there
        let keys = PaupLikelihoodSetting.all.map { $0.key }
        XCTAssertEqual(keys.filter { PaupLikelihoodSetting.toolTips[$0, default: ""].count < 20 }, [])
        XCTAssertEqual(Set(PaupLikelihoodSetting.toolTips.keys).subtracting(keys), [])
        let controller = PaupLikelihoodOptionsViewController()
        controller.options = PaupOptions()
        for group in PaupLikelihoodSetting.groups.indices {
            controller.show(group: group)
            for row in controller.rows {
                let tip = row.setting.toolTip
                XCTAssertEqual(row.view.toolTip, tip, row.setting.key)
                XCTAssertEqual(row.label.toolTip, tip, row.setting.key)
                let controls: [NSControl] = (row.popup.map { [$0] } ?? []) + (row.checkbox.map { [$0] } ?? []) + row.fields
                XCTAssertFalse(controls.isEmpty, row.setting.key)
                XCTAssertTrue(controls.allSatisfy { $0.toolTip == tip }, row.setting.key)
            }
        }

        // distance and parsimony: the controls of the storyboard that show a setting
        let tabs = try XCTUnwrap(NSStoryboard(name: "PaupCriterion", bundle: nil).instantiateInitialController() as? NSTabViewController)
        func tipped(in view: NSView, into found: inout [String: String]) {
            if let control = view as? NSControl {
                for binding in [NSBindingName.selectedIndex, .value, .selectedValue, .selectedTag] {
                    if let path = control.infoForBinding(binding)?[.observedKeyPath] as? String, let name = path.components(separatedBy: ".").last,
                       ["ds", "ps", "hs", "bb", "ex"].contains(where: { name.hasPrefix($0) }) {
                        found[name] = control.toolTip ?? ""
                    }
                }
            }
            for sub in view.subviews { tipped(in: sub, into: &found) }
        }
        let distance = try XCTUnwrap(tabs.tabViewItems.compactMap { $0.viewController as? PaupDistanceOptionsViewController }.first)
        var ofDistance: [String: String] = [:]
        tipped(in: distance.view, into: &ofDistance)
        XCTAssertEqual(Set(ofDistance.keys), ["dsDistance", "dsRates", "dsShape", "dsPinvar", "dsRemoveFreq", "dsEstFreq", "dsAllSitesMean",
                                             "dsObjective", "dsSubst", "dsMissDist", "dsNegBrLen", "dsDCollapse"])
        for (name, tip) in ofDistance { XCTAssertEqual(tip, PaupOptions.criterionToolTips[name], name) }
        let parsimony = try XCTUnwrap(tabs.tabViewItems.compactMap { $0.viewController as? PaupParsimonyOptionsViewController }.first)
        var ofParsimony: [String: String] = [:]
        tipped(in: parsimony.view, into: &ofParsimony)
        XCTAssertEqual(ofParsimony["psStepMatrix"], PaupOptions.criterionToolTips["psStepMatrix"])
        XCTAssertEqual(parsimony.StepMatrixGrid.toolTip, PaupOptions.criterionToolTips["psStepMatrixVal"])
        XCTAssertTrue(PaupOptions.criterionToolTips.values.allSatisfy { $0.count >= 20 })

        // the settings of a search: heuristic, branch and bound, and exhaustive
        let searches = try XCTUnwrap(NSStoryboard(name: "PaupSearch", bundle: nil).instantiateInitialController() as? NSTabViewController)
        var ofSearch: [String: String] = [:]
        for page in searches.tabViewItems.compactMap({ $0.viewController as? PaupSearchOptionsViewController }) { tipped(in: page.view, into: &ofSearch) }
        XCTAssertEqual(Set(ofSearch.keys), Set(PaupOptions.searchToolTips.keys))
        XCTAssertEqual(ofSearch.count, 22)
        for (name, tip) in ofSearch { XCTAssertEqual(tip, PaupOptions.searchToolTips[name], name) }
        XCTAssertTrue(PaupOptions.searchToolTips.values.allSatisfy { $0.count >= 20 })
    }

    /// The settings of the substitution model that can be changed follow the number of
    /// substitution types: none of the four with 1, the variant and the ratio with 2, and the
    /// rate matrix and the rate classes with 6.
    func testTheSubstitutionSettingsOfPaupFollowTheNumberOfSubstitutionTypes() throws {
        let controller = PaupLikelihoodOptionsViewController()
        let options = PaupOptions()
        controller.options = options
        controller.show(group: 0)
        func row(_ key: String) throws -> PaupLikelihoodOptionsViewController.Row {
            return try XCTUnwrap(controller.rows.first { $0.setting.key == key })
        }
        // (every control of the row: its menu and the fields that are typed into)
        func enabled(_ key: String) throws -> Bool {
            let found = try row(key)
            let controls: [NSControl] = (found.popup.map { [$0] } ?? []) + found.fields
            XCTAssertFalse(controls.isEmpty, key)
            XCTAssertEqual(Set(controls.map { $0.isEnabled }).count, 1, "the controls of \(key) are enabled together")
            return controls[0].isEnabled
        }
        let keys = ["variant", "tratio", "rmatrix", "rclass"]
        let wanted: [(item: Int, nst: String, enabled: [Bool])] = [
            (0, "1", [false, false, false, false]),
            (1, "2", [true, true, false, false]),
            (2, "6", [false, false, true, false]),
        ]
        for (item, nst, expected) in wanted + wanted.reversed() {
            let popup = try row("NST").popup!
            popup.selectItem(at: item)
            controller.choiceChanged(popup)
            XCTAssertEqual(options.likelihood("NST"), nst)
            XCTAssertEqual(try keys.map { try enabled($0) }, expected, "NST=\(nst)")
            XCTAssertTrue(try enabled("baseFreq"), "NST=\(nst)")
        }
        // with 6 substitution types, the rate classes are used when the rate matrix is estimated
        XCTAssertEqual(options.likelihood("NST"), "1")
        let types = try row("NST").popup!
        types.selectItem(at: 2)
        controller.choiceChanged(types)
        let matrix = try row("rmatrix").popup!
        XCTAssertFalse(try enabled("rclass"), "the rate matrix is typed")
        XCTAssertEqual(try row("rclass").note.stringValue, "Used with 6 substitution types, when the rate matrix is estimated.")
        matrix.selectItem(withTitle: "Estimate")
        controller.choiceChanged(matrix)
        XCTAssertTrue(try enabled("rclass"))
        matrix.selectItem(withTitle: "Values")
        controller.choiceChanged(matrix)
        XCTAssertFalse(try enabled("rclass"))
        types.selectItem(at: 1)
        controller.choiceChanged(types)
        matrix.selectItem(withTitle: "Estimate")
        XCTAssertFalse(try enabled("rclass"), "2 substitution types")
    }

    /// The window of the likelihood model shows a group of settings at a time, dims a setting
    /// that is not used, and shows the command that will be sent.
    func testTheLikelihoodWindowOfPaupShowsTheSettingsByGroup() throws {
        // the storyboard makes the window from the class
        let tabs = try XCTUnwrap(NSStoryboard(name: "PaupCriterion", bundle: nil).instantiateInitialController() as? NSTabViewController)
        XCTAssertTrue(tabs.tabViewItems.contains { $0.viewController is PaupLikelihoodOptionsViewController })

        let controller = PaupLikelihoodOptionsViewController()
        let options = PaupOptions()
        controller.options = options
        controller.show(group: 0)
        XCTAssertEqual(controller.groupList.numberOfRows, 9)
        XCTAssertEqual(controller.rows.map { $0.setting.key }, ["NST", "variant", "tratio", "rmatrix", "rclass", "baseFreq", "showQMatrix"])
        XCTAssertEqual(controller.commandField.stringValue, PaupLikelihoodOptionsViewController.noCommand)
        XCTAssertFalse(controller.factoryButton.isEnabled)

        func row(_ key: String) throws -> PaupLikelihoodOptionsViewController.Row {
            return try XCTUnwrap(controller.rows.first { $0.setting.key == key })
        }
        // with two substitution types the ratio is used and the rate matrix is not
        XCTAssertTrue(try row("tratio").popup!.isEnabled)
        XCTAssertEqual(try row("tratio").popup!.titleOfSelectedItem, "Value")
        XCTAssertEqual(try row("tratio").fields[0].stringValue, "2")
        XCTAssertFalse(try row("rmatrix").popup!.isEnabled)
        XCTAssertEqual(try row("rmatrix").note.stringValue, "Used with 6 substitution types.")
        // the base frequencies are a word, so their fields are hidden
        XCTAssertTrue(try row("baseFreq").fieldHolders.allSatisfy { $0.isHidden })

        // choose six substitution types
        let nst = try row("NST").popup!
        nst.selectItem(at: 2)
        controller.choiceChanged(nst)
        XCTAssertEqual(options.likelihood("NST"), "6")
        XCTAssertFalse(try row("tratio").popup!.isEnabled)
        XCTAssertTrue(try row("rmatrix").popup!.isEnabled)
        XCTAssertTrue(try row("rmatrix").note.isHidden)
        XCTAssertEqual(try row("rmatrix").fields.map { $0.stringValue }, ["1", "1", "1", "1", "1"])
        XCTAssertEqual(controller.commandField.stringValue, "lset NST=6;")
        XCTAssertEqual(controller.numberChanged(inGroup: 0), 1)
        XCTAssertTrue(controller.factoryButton.isEnabled)

        // type a rate, then something that is not a number
        let rate = try row("rmatrix").fields[1]
        rate.stringValue = "4.5"
        controller.fieldChanged(rate)
        XCTAssertEqual(controller.commandField.stringValue, "lset NST=6 rmatrix=(1 4.5 1 1 1);")
        rate.stringValue = "fast"
        controller.fieldChanged(rate)
        XCTAssertEqual(try row("rmatrix").note.stringValue, "Enter a number in each field.")
        XCTAssertEqual(rate.stringValue, "4.5")
        XCTAssertEqual(controller.commandField.stringValue, "lset NST=6 rmatrix=(1 4.5 1 1 1);")

        // choose base frequencies that are typed: the fields are shown
        let frequencies = try row("baseFreq").popup!
        frequencies.selectItem(withTitle: "Values")
        controller.choiceChanged(frequencies)
        XCTAssertTrue(try row("baseFreq").fieldHolders.allSatisfy { !$0.isHidden })
        XCTAssertEqual(controller.commandField.stringValue, "lset NST=6 rmatrix=(1 4.5 1 1 1) baseFreq=(0.25 0.25 0.25);")
        // the frequency of T is what is left of 1: it is shown, and is not typed
        let last = try XCTUnwrap(try row("baseFreq").remainderField)
        XCTAssertFalse(last.isEditable)
        XCTAssertEqual(last.stringValue, "0.25")
        XCTAssertEqual(try row("baseFreq").fields.count, 3)
        let ofC = try row("baseFreq").fields[1]
        ofC.stringValue = "0.1"
        controller.fieldChanged(ofC)
        XCTAssertEqual(last.stringValue, "0.4")
        XCTAssertEqual(controller.commandField.stringValue, "lset NST=6 rmatrix=(1 4.5 1 1 1) baseFreq=(0.25 0.1 0.25);")
        ofC.stringValue = "0.6"
        controller.fieldChanged(ofC)
        XCTAssertEqual(last.stringValue, "-0.1")
        XCTAssertEqual(try row("baseFreq").note.stringValue, "The values have to add up to less than 1.")
        ofC.stringValue = "0.25"
        controller.fieldChanged(ofC)
        XCTAssertTrue(try row("baseFreq").note.isHidden)
        XCTAssertNil(try row("rmatrix").remainderField)

        // another group
        controller.show(group: 5)
        XCTAssertEqual(controller.rows.first?.setting.key, "clock")
        let clock = try row("clock").checkbox!
        XCTAssertFalse(try row("paramClock").popup!.isEnabled)
        clock.state = .on
        controller.flagChanged(clock)
        XCTAssertTrue(try row("paramClock").popup!.isEnabled)
        XCTAssertTrue(controller.commandField.stringValue.hasSuffix(" clock=yes;"))

        controller.revertToFactorySettings(nil)
        XCTAssertEqual(options.lsSettings, [:])
        XCTAssertEqual(controller.commandField.stringValue, PaupLikelihoodOptionsViewController.noCommand)
        XCTAssertEqual(clock.state, .off)
    }

    // MARK: - Where PAUP* is

    /// PAUP* is the user's own copy. The program remembers the one that was chosen, and the
    /// PAUP* Tool is locked while none is chosen or the file is gone.
    func testThePaupToolIsLockedUntilPaupIsChosen() throws {
        let before = PaupLocation.bookmark
        let wasHidden = PaupLocation.isHidden
        defer {
            PaupLocation.isHidden = wasHidden
            PaupLocation.bookmark = before
        }
        PaupLocation.isHidden = false

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paup-location-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // a program is tried before it is taken: one that can be started, and a file that is not a program
        XCTAssertTrue(PaupLocation.isProgram(URL(fileURLWithPath: "/bin/ls")))
        XCTAssertNil(PaupLocation.problemStarting(URL(fileURLWithPath: "/bin/ls")))
        XCTAssertFalse(PaupLocation.isProgram(URL(fileURLWithPath: "/etc/hosts")))
        XCTAssertNotNil(PaupLocation.problemStarting(URL(fileURLWithPath: "/etc/hosts")))

        PaupLocation.forget()

        // nothing chosen: locked
        XCTAssertNil(PaupLocation.chosen)
        XCTAssertFalse(PaupLocation.isAvailable)

        // the tool in the tool strip is faded, cannot be dragged, and its tip says what to do
        let item = Tool(nibName: "Tool", bundle: nil)
        _ = item.view
        item.name = ToolType.parsimony.rawValue
        XCTAssertTrue(item.isLocked)
        XCTAssertEqual(item.imageView?.alphaValue, Tool.lockedOpacity)
        XCTAssertEqual(item.view.toolTip, "PAUP* Tool: locked. To unlock this tool, choose your copy of PAUP* in Settings, under the PAUP* tab.")
        let other = Tool(nibName: "Tool", bundle: nil)
        _ = other.view
        other.name = ToolType.align.rawValue
        XCTAssertFalse(other.isLocked)
        XCTAssertEqual(other.imageView?.alphaValue, 1)

        // a PAUP* Tool in a document is not ready to run, and a search with it is refused
        let analysis = Analysis()
        let search = Parsimony.combined(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(search)
        XCTAssertEqual(search.unresolvedReasons.first, "The tool is locked. Choose your copy of PAUP* in Settings, under the PAUP* tab.")
        XCTAssertThrowsError(try search.createTreesWithPaup([], options: search.options))

        // the Settings tab says so
        let settings = PaupPreferencesController()
        _ = settings.view
        XCTAssertEqual(settings.statusLabel.stringValue, "PAUP* has not been chosen. The PAUP* Tool is locked.")
        XCTAssertFalse(settings.forgetButton.isEnabled)

        // a file that cannot be run is not taken, and neither is a folder
        let text = folder.appendingPathComponent("paup.txt")
        try "not a program".write(to: text, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PaupLocation.remember(text))
        XCTAssertThrowsError(try PaupLocation.remember(folder))
        XCTAssertFalse(PaupLocation.isAvailable)

        // a program is taken: everything is unlocked, without being asked to look again
        let program = folder.appendingPathComponent("paup4a169")
        try "#!/bin/sh\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let told = expectation(forNotification: .paupLocationDidChange, object: nil)
        try PaupLocation.remember(program)
        wait(for: [told], timeout: 2)
        XCTAssertEqual(PaupLocation.url?.lastPathComponent, "paup4a169")
        XCTAssertTrue(PaupLocation.isAvailable)
        item.showLockedState()
        XCTAssertFalse(item.isLocked)
        XCTAssertEqual(item.imageView?.alphaValue, 1)
        XCTAssertEqual(item.view.toolTip, "PAUP* Tool")
        XCTAssertFalse(search.unresolvedReasons.contains { $0.contains("locked") })
        XCTAssertEqual(settings.statusLabel.stringValue, "PAUP* is chosen. The PAUP* Tool is unlocked.")
        XCTAssertTrue(settings.pathLabel.stringValue.hasSuffix("paup4a169"))
        XCTAssertTrue(settings.forgetButton.isEnabled)

        // how PAUP* is cited is what is shown when it has been chosen
        XCTAssertEqual(PaupLocation.attributionTitle, "Proper attribution of the PAUP* program")
        XCTAssertEqual(PaupLocation.attributionText, "PAUP* is a separate program written by Dr. David Swofford. If you publish any analysis that uses the PAUP* tool, make certain to properly cite the program:\n\nSwofford, D. L. 2003. PAUP*. Phylogenetic Analysis Using Parsimony (and Other Methods). Version 4. Sinauer Associates, Sunderland, Massachusetts.")

        // (it is shown under the mark of PAUP*)
        XCTAssertNotNil(NSImage(named: "PaupLogo"))
        let attribution = PaupAttributionWindow()
        XCTAssertEqual(attribution.okButton.keyEquivalent, "\r")

        // Forget in Settings locks it again
        settings.forgetPushed(nil)
        XCTAssertFalse(PaupLocation.isAvailable)
        XCTAssertEqual(settings.statusLabel.stringValue, "PAUP* has not been chosen. The PAUP* Tool is locked.")

        // and so does the file going away
        try PaupLocation.remember(program)
        XCTAssertTrue(PaupLocation.isAvailable)
        try FileManager.default.removeItem(at: program)
        XCTAssertNil(PaupLocation.chosen)
        XCTAssertFalse(PaupLocation.isAvailable)
    }
}

/// Writes the bits of an alignment as documents once had them, an array of numbers: for the
/// tests of reading such documents.
final class BitsAsNumbersArchiver: NSKeyedArchiver {
    override func encode(_ object: Any?, forKey key: String) {
        if key == Bitvector.vectorBytesKey, let bytes = object as? Data {
            super.encode(Bitvector.uints(of: bytes), forKey: "vector")
        } else {
            super.encode(object, forKey: key)
        }
    }
}
