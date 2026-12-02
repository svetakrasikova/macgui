//
//  TreeViewerTests.swift
//  macguiTests
//
//  The tree viewer scrolls with trackpad swipes and the mouse wheel, and a
//  double-click opens a close-up of a tree that can be zoomed.
//

import XCTest
@testable import macgui

class TreeViewerTests: XCTestCase {

    var windowController: TreeInspectorWindowController!
    var viewer: TreeInspectorViewController!
    var carousel: iCarousel { return viewer.Carousel }

    override func setUpWithError() throws {
        let newicks = ["((A:1,B:1):1,(C:1,D:1):1);", "((A:1,C:1):1,(B:1,D:1):1);", "((A:1,D:1):1,(B:1,C:1):1);",
                       "(A:1,(B:1,(C:1,D:1):1):1);", "(B:1,(A:1,(C:1,D:1):1):1);", "(C:1,(A:1,(B:1,D:1):1):1);"]
        windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController)
        windowController.trees = try newicks.map { try Tree(newickString: $0) }
        windowController.showWindow(nil)
        viewer = try XCTUnwrap(windowController.contentViewController as? TreeInspectorViewController)
        XCTAssertEqual(carousel.numberOfItems, 6)
    }

    override func tearDown() {
        windowController.close()
    }

    /// The close-up is a sheet. It has its help button among its own controls, and is not
    /// rearranged to be given one when it comes to the front (which left it blank).
    func testTheCloseUpHasItsOwnHelpButtonAndIsLeftAsItIs() throws {
        let closeUp = viewer.showCloseUp(of: try XCTUnwrap(windowController.trees?.first))
        let sheet = try XCTUnwrap(closeUp.window)
        let content = try XCTUnwrap(sheet.contentView)
        XCTAssertEqual(HelpButton.button(in: sheet)?.anchor, "tree-viewer")
        XCTAssertTrue(HelpButton.anchorsInBook.contains("tree-viewer"))
        HelpButton.giveButton(to: sheet)
        XCTAssertTrue(sheet.contentView === content, "what the sheet shows was moved")
        XCTAssertTrue(closeUp.printButton.window === sheet)
        XCTAssertGreaterThan(closeUp.printButton.frame.width, 0)

        // and no sheet is rearranged, whatever it shows
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        let otherContent = other.contentView
        HelpButton.install(in: other, anchor: "tree-viewer")
        XCTAssertFalse(other.contentView === otherContent, "a window that is no sheet is given a strip")
        closeUp.dismiss(nil)
    }

    /// A scroll event as a trackpad sends it during a two-finger swipe.
    func swipe(deltaX: Int32, phase: Int64) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: deltaX, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func letTheCarouselSettle() {
        let deadline = Date().addingTimeInterval(4)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while (carousel.isScrolling || carousel.isDecelerating || carousel.isDragging) && Date() < deadline
        // the tree that comes to the front finishes turning to face the viewer a moment later
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
    }

    func testSwipingScrollsThroughTheTrees() throws {
        XCTAssertEqual(carousel.currentItemIndex, 0)
        let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

        // swipe to the left: the trees move left and later trees come into view
        carousel.scrollWheel(with: try swipe(deltaX: -20, phase: began))
        for _ in 0..<12 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            carousel.scrollWheel(with: try swipe(deltaX: -40, phase: changed))
        }
        XCTAssertTrue(carousel.isDragging)
        XCTAssertGreaterThan(carousel.scrollOffset, 0.5, "the trees follow the fingers")
        let offsetWhenLifted = carousel.scrollOffset
        carousel.scrollWheel(with: try swipe(deltaX: 0, phase: ended))
        XCTAssertFalse(carousel.isDragging)

        letTheCarouselSettle()
        XCTAssertGreaterThanOrEqual(carousel.scrollOffset, offsetWhenLifted - 0.5, "it does not jump back")
        XCTAssertEqual(carousel.scrollOffset, carousel.scrollOffset.rounded(), accuracy: 0.01, "it comes to rest on a tree")
        XCTAssertGreaterThan(carousel.currentItemIndex, 0)
        XCTAssertLessThanOrEqual(carousel.currentItemIndex, 5)
    }

    func testSwipingPastTheEndBouncesBack() throws {
        let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
        // swipe to the right at the first tree: there is nothing before it
        carousel.scrollWheel(with: try swipe(deltaX: 20, phase: began))
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            carousel.scrollWheel(with: try swipe(deltaX: 60, phase: changed))
        }
        XCTAssertLessThan(carousel.scrollOffset, 0, "it can be pulled a little past the end")
        XCTAssertGreaterThan(carousel.scrollOffset, -1.5, "but not far")
        carousel.scrollWheel(with: try swipe(deltaX: 0, phase: ended))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.scrollOffset, 0, accuracy: 0.01, "and it returns to the first tree")
    }

    func testVerticalSwipesAreIgnored() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -50, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        XCTAssertFalse(carousel.isDragging)
        XCTAssertEqual(carousel.scrollOffset, 0)
    }

    func testTheNumberOfTheTreeInTheMiddleIsShown() throws {
        letTheCarouselSettle()
        let label = viewer.positionLabel
        XCTAssertEqual(label.stringValue, "1/6")
        XCTAssertFalse(label.isHidden)
        XCTAssertEqual(label.textColor, .white)
        // its right edge is over the right edge of the tree in the middle, and it is above the tree:
        // in the window as it opens, and when the window has its help button, which puts a holder
        // around the carousel (the label is then in another view than the carousel is)
        // (the page is smaller than the picture it is on: 148 of 625 points are clear or shadow above it, 25 of 300 beside it)
        XCTAssertEqual(viewer.pageMargins.top * 625, 148, accuracy: 1.5)
        XCTAssertEqual(viewer.pageMargins.right * 300, 25, accuracy: 1.5)
        func checkPlace(_ when: String) throws {
            let tree = try XCTUnwrap(carousel.currentItemView)
            let host = try XCTUnwrap(label.superview)
            XCTAssertTrue(host === carousel || host === viewer.view, when)
            let centre = host.convert(NSPoint(x: carousel.bounds.midX, y: carousel.bounds.midY), from: carousel)
            let pageRight = centre.x + tree.frame.width / 2 - 25
            let pageTop = centre.y + tree.frame.height / 2 - 148
            XCTAssertEqual(label.frame.maxX, pageRight, accuracy: 2, when)
            XCTAssertEqual(label.frame.minY - pageTop, label.frame.height, accuracy: 2, "one line of the label's font above the page, \(when)")
            XCTAssertTrue(host.bounds.contains(label.frame), "\(label.frame) in \(host.bounds), \(when)")
        }
        let window = try XCTUnwrap(windowController.window)
        try checkPlace(HelpButton.button(in: window) == nil ? "as the window opens" : "with the help button")
        HelpButton.giveButton(to: window)
        XCTAssertNotNil(HelpButton.button(in: window))
        window.layoutIfNeeded()
        letTheCarouselSettle()
        viewer.updatePositionLabel()
        try checkPlace("with the help button")

        // and it follows the carousel
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        letTheCarouselSettle()
        XCTAssertEqual(label.stringValue, "\(carousel.currentItemIndex + 1)/6")
        XCTAssertNotEqual(label.stringValue, "1/6")
    }

    /// A tree can be gone to by its number: typed, or chosen from the list in the top right corner.
    func testGoingToATreeByItsNumber() throws {
        letTheCarouselSettle()
        let selector = viewer.treeSelector
        XCTAssertTrue(selector.superview === viewer.view)
        XCTAssertFalse(selector.isHidden)
        XCTAssertEqual(selector.stringValue, "1")
        XCTAssertEqual(selector.numberOfItems, 6)
        XCTAssertEqual(viewer.comboBox(selector, objectValueForItemAt: 5) as? String, "6")

        // in the top right corner of the window
        viewer.view.layoutSubtreeIfNeeded()
        let bounds = viewer.view.bounds
        XCTAssertEqual(selector.frame.maxX, bounds.maxX - 14, accuracy: 1)
        XCTAssertEqual(viewer.view.isFlipped ? selector.frame.minY : bounds.maxY - selector.frame.maxY, 12, accuracy: 1)
        XCTAssertLessThan(viewer.treeSelectorLabel.frame.maxX, selector.frame.minX)

        // typing a number and pressing Return
        selector.stringValue = "5"
        viewer.treeNumberEntered(selector)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 4)
        XCTAssertEqual(viewer.positionLabel.stringValue, "5/6")

        // choosing from the list
        selector.selectItem(at: 1)
        viewer.comboBoxSelectionDidChange(Notification(name: NSComboBox.selectionDidChangeNotification, object: selector))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 1)
        XCTAssertEqual(selector.stringValue, "2")

        // a number past the end goes to the end; something that is not a number changes nothing
        selector.stringValue = "99"
        viewer.treeNumberEntered(selector)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 5)
        XCTAssertEqual(selector.stringValue, "6")
        selector.stringValue = "the last one"
        viewer.treeNumberEntered(selector)
        XCTAssertEqual(carousel.currentItemIndex, 5)
        XCTAssertEqual(selector.stringValue, "6")
        XCTAssertEqual(viewer.goToTree(number: 0), 1)
        letTheCarouselSettle()

        // trees of two runs of three are named by run and by their number in it
        XCTAssertEqual(viewer.treeLabel(at: 4), "5", "one run: the number alone")
        windowController.runPlace = { index in (index / 3 + 1, index % 3 + 1, 3) }
        windowController.indexOfRunPlace = { run, place in run >= 1 && run <= 2 ? (run - 1) * 3 + min(max(place, 1), 3) - 1 : nil }
        XCTAssertEqual((0..<6).map { viewer.comboBox(selector, objectValueForItemAt: $0) as? String }, ["1:1", "1:2", "1:3", "2:1", "2:2", "2:3"])
        XCTAssertEqual(viewer.comboBox(selector, indexOfItemWithStringValue: "2:2"), 4)
        selector.stringValue = "2:2"
        viewer.treeNumberEntered(selector)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 4)
        XCTAssertEqual(selector.stringValue, "2:2")
        selector.stringValue = "1:99"
        viewer.treeNumberEntered(selector)
        letTheCarouselSettle()
        XCTAssertEqual(selector.stringValue, "1:3", "past the end of the run: its last tree")
        selector.stringValue = "3:1"
        viewer.treeNumberEntered(selector)
        XCTAssertEqual(selector.stringValue, "1:3", "there is no such run")
        selector.stringValue = "4"
        viewer.treeNumberEntered(selector)
        letTheCarouselSettle()
        XCTAssertEqual(selector.stringValue, "2:1", "a number alone still counts through all the trees")
        windowController.runPlace = nil
        windowController.indexOfRunPlace = nil
        XCTAssertEqual(viewer.goToTree(number: 0), 1)
        letTheCarouselSettle()

        // scrolling shows in the selector too
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        letTheCarouselSettle()
        XCTAssertEqual(selector.stringValue, "\(carousel.currentItemIndex + 1)")
        XCTAssertNotEqual(selector.stringValue, "1")

        // a picture to look at
        if let view = windowController.window?.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tree-viewer.png"))
        }
    }

    /// Jumping a long way (to the last of many trees, say) shows that tree with its neighbours beside it.
    /// While a chain runs the viewer is given more trees. The tree in the middle stays in the
    /// middle, whether the new trees come after it or (as those of an earlier run do) before it.
    func testTheViewerKeepsItsTreeWhenMoreTreesArrive() throws {
        windowController.close()
        func made(_ count: Int) throws -> [Tree] {
            return try (0..<count).map { try Tree(newickString: $0 % 2 == 0 ? "((A:1,B:1):1,(C:1,D:1):1);" : "(A:1,(B:1,(C:1,D:1):1):1);") }
        }
        let firstRun = try made(40), secondRun = try made(40)
        windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController)
        windowController.trees = firstRun + secondRun
        windowController.showWindow(nil)
        viewer = try XCTUnwrap(windowController.contentViewController as? TreeInspectorViewController)
        letTheCarouselSettle()
        viewer.goToTree(number: 10)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 9)
        let inTheMiddle = try XCTUnwrap(carousel.currentItemView)

        // more trees at the end, far out of sight: the viewer knows of them, and nothing is drawn again
        let more = try made(25)
        viewer.show(moreTrees: firstRun + secondRun + more)
        XCTAssertEqual(carousel.numberOfItems, 105)
        XCTAssertEqual(carousel.currentItemIndex, 9)
        XCTAssertTrue(carousel.currentItemView === inTheMiddle, "the tree in the middle was not loaded anew")
        XCTAssertEqual(viewer.positionText, "10/105")
        // and they can be gone to
        viewer.goToTree(number: 105)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 104)
        XCTAssertTrue((carousel.currentItemView as? TreeSetView) != nil)

        // on a tree of the second run; the first run is given more trees, which come before it
        viewer.goToTree(number: 50)
        letTheCarouselSettle()
        let watched = viewer.trees[49]
        XCTAssertTrue(watched === secondRun[9])
        let moreOfFirst = try made(7)
        viewer.show(moreTrees: firstRun + moreOfFirst + secondRun + more)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.numberOfItems, 112)
        XCTAssertEqual(carousel.currentItemIndex, 56, "the same tree, seven places further on")
        XCTAssertTrue(viewer.trees[carousel.currentItemIndex] === watched)
        XCTAssertEqual(viewer.positionText, "57/112")
        // the trees are back in the window, the neighbours too
        let shown = (carousel.indexesForVisibleItems as? [NSNumber])?.map { $0.intValue } ?? []
        XCTAssertTrue(shown.contains(56) && shown.contains(55) && shown.contains(57), "\(shown)")
        XCTAssertNotNil(carousel.itemView(at: 56)?.window)

        // at the last tree, with more arriving right after it: it stays, and the new ones are beside it
        viewer.goToTree(number: 112)
        letTheCarouselSettle()
        let last = viewer.trees[111]
        viewer.show(moreTrees: viewer.trees + (try made(3)))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.numberOfItems, 115)
        XCTAssertTrue(viewer.trees[carousel.currentItemIndex] === last)
        XCTAssertNotNil(carousel.itemView(at: 112), "the tree that came after the last one is loaded")

        // the analysis is run again: other trees altogether, from the first
        viewer.show(moreTrees: try made(5))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.numberOfItems, 5)
        XCTAssertEqual(carousel.currentItemIndex, 0)
        XCTAssertEqual(viewer.positionText, "1/5")
    }

    /// The viewer of a Tree Set follows the tool: when the tool is given more trees, the viewer shows them.
    func testTheViewerOfATreeSetFollowsTheTool() throws {
        windowController.close()
        let analysis = Analysis(name: "following")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [chain, treeSet]
        analysis.arrows = [try XCTUnwrap(Connection(to: treeSet, from: chain, type: .treedata))]
        func made(_ count: Int) throws -> [Tree] {
            return try (0..<count).map { _ in try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1);") }
        }
        var sampled = try made(30)
        treeSet.burninFraction = 0.1
        treeSet.replaceTrees(from: chain, with: sampled, runLengths: [30])
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = treeSet
        _ = controller.view
        windowController = controller.treeInspectorWindowController
        windowController.showWindow(nil)
        viewer = try XCTUnwrap(windowController.contentViewController as? TreeInspectorViewController)
        letTheCarouselSettle()
        XCTAssertEqual(carousel.numberOfItems, 30)
        viewer.goToTree(number: 4)
        letTheCarouselSettle()
        XCTAssertFalse(viewer.currentTreeIsBurnin, "the first three of thirty are burn-in")

        // the chain has sampled more
        sampled += try made(40)
        treeSet.replaceTrees(from: chain, with: sampled, runLengths: [70])
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.numberOfItems, 70)
        XCTAssertEqual(carousel.currentItemIndex, 3)
        XCTAssertEqual(viewer.positionText, "4/70")
        XCTAssertTrue(viewer.currentTreeIsBurnin, "of seventy, the first seven are burn-in: the fourth is now among them")
    }

    func testJumpingFarShowsTheNeighboursToo() throws {
        windowController.close()
        var newicks: [String] = []
        for i in 0..<60 { newicks.append(i % 2 == 0 ? "((A:1,B:1):1,(C:1,D:1):1);" : "(A:1,(B:1,(C:1,D:1):1):1);") }
        windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.treeInspector) as? TreeInspectorWindowController)
        windowController.trees = try newicks.map { try Tree(newickString: $0) }
        windowController.showWindow(nil)
        viewer = try XCTUnwrap(windowController.contentViewController as? TreeInspectorViewController)
        letTheCarouselSettle()

        func describe(_ when: String) -> [Int: (x: CGFloat, hidden: Bool, opacity: Float, inWindow: Bool)] {
            var found: [Int: (x: CGFloat, hidden: Bool, opacity: Float, inWindow: Bool)] = [:]
            for case let number as NSNumber in carousel.indexesForVisibleItems {
                guard let view = carousel.itemView(at: number.intValue), let holder = view.superview else { continue }
                let transform = holder.layer?.transform ?? CATransform3DIdentity
                found[number.intValue] = (transform.m41, holder.isHidden || view.isHidden, holder.layer?.opacity ?? -1, view.window != nil)
            }
            return found
        }
        viewer.goToTree(number: 60)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        _ = describe("just after the jump")
        letTheCarouselSettle()
        let after = describe("settled")
        XCTAssertEqual(carousel.currentItemIndex, 59)
        for neighbour in [58, 57] {
            let found = try XCTUnwrap(after[neighbour], "tree \(neighbour + 1) is not loaded")
            XCTAssertFalse(found.hidden, "tree \(neighbour + 1) is hidden")
            XCTAssertTrue(found.inWindow)
            XCTAssertLessThan(found.x, try XCTUnwrap(after[59]).x - 20, "tree \(neighbour + 1) is not to the left of the last tree")
        }

        // the same from the other end, to a tree in the middle
        viewer.goToTree(number: 30)
        letTheCarouselSettle()
        let middle = describe("middle")
        XCTAssertLessThan(try XCTUnwrap(middle[28]).x, try XCTUnwrap(middle[29]).x - 20)
        XCTAssertGreaterThan(try XCTUnwrap(middle[30]).x, try XCTUnwrap(middle[29]).x + 20)
    }

    /// The number of a tree that is in the burn-in is grey, not white.
    func testTheNumberOfABurninTreeIsGrey() throws {
        windowController.isBurnin = { $0 < 2 }      // the first two of the six
        letTheCarouselSettle()
        viewer.updatePositionLabel()
        XCTAssertEqual(viewer.positionLabel.stringValue, "1/6")
        XCTAssertEqual(viewer.positionLabel.textColor, TreeInspectorViewController.burninColor)
        XCTAssertNotNil(viewer.positionLabel.toolTip)
        viewer.goToTree(number: 2)
        letTheCarouselSettle()
        XCTAssertEqual(viewer.positionLabel.textColor, TreeInspectorViewController.burninColor)
        viewer.goToTree(number: 3)
        letTheCarouselSettle()
        XCTAssertEqual(viewer.positionLabel.stringValue, "3/6")
        XCTAssertEqual(viewer.positionLabel.textColor, .white, "past the burn-in")
        XCTAssertNil(viewer.positionLabel.toolTip)
        // without a burn-in every number is white
        windowController.isBurnin = nil
        viewer.goToTree(number: 1)
        letTheCarouselSettle()
        XCTAssertEqual(viewer.positionLabel.textColor, .white)
    }

    func testMouseWheelMovesOneTreeAtATime() throws {
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 1)
    }

    func testDoubleClickOpensAZoomableCloseUp() throws {
        let tree = viewer.trees[2]
        let closeUp = viewer.showCloseUp(of: tree)
        defer { closeUp.dismiss(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(closeUp.window?.title, "Tree 3 of 6")
        XCTAssertEqual(closeUp.window?.isVisible, true)
        XCTAssertTrue(closeUp.window?.sheetParent === windowController.window, "it is a sheet on the viewer, to be dismissed before going on")
        XCTAssertTrue(closeUp.tree === tree)
        XCTAssertTrue(closeUp.treeView.isCloseUp)
        XCTAssertTrue(closeUp.scrollView.allowsMagnification)

        // the tree fills the window from the moment it appears, on white
        XCTAssertEqual(closeUp.magnification, 1.0, accuracy: 0.001)
        XCTAssertEqual(closeUp.treeView.frame.size, closeUp.scrollView.frame.size)
        XCTAssertGreaterThan(closeUp.treeView.frame.width, 400)
        XCTAssertEqual(closeUp.scrollView.backgroundColor, .white)
        XCTAssertEqual(closeUp.window?.backgroundColor, .white)

        // zooming magnifies the drawing; Fit shows the whole tree again
        closeUp.zoomIn(nil)
        XCTAssertEqual(closeUp.magnification, 1.25, accuracy: 0.001)
        closeUp.zoomOut(nil)
        closeUp.zoomOut(nil)
        XCTAssertEqual(closeUp.magnification, 1.0, accuracy: 0.001, "it does not zoom out past the whole tree")
        closeUp.zoomIn(nil)
        closeUp.zoomToFit(nil)
        XCTAssertEqual(closeUp.magnification, 1.0, accuracy: 0.001)

        // the tree is drawn in the middle of the white page
        let bitmap = try XCTUnwrap(closeUp.treeView.bitmapImageRepForCachingDisplay(in: closeUp.treeView.bounds))
        closeUp.treeView.cacheDisplay(in: closeUp.treeView.bounds, to: bitmap)
        var minX = bitmap.pixelsWide, maxX = 0, minY = bitmap.pixelsHigh, maxY = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if colour.redComponent < 0.5 && colour.alphaComponent > 0.5 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        let corner = try XCTUnwrap(bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(corner.redComponent, 1.0, accuracy: 0.02, "the page is white")
        XCTAssertLessThan(maxX, bitmap.pixelsWide, "something was drawn")
        let width = Double(bitmap.pixelsWide), height = Double(bitmap.pixelsHigh)
        XCTAssertEqual(Double(minX + maxX) / 2 / width, 0.5, accuracy: 0.08, "the tree is centred left to right")
        XCTAssertEqual(Double(minY + maxY) / 2 / height, 0.5, accuracy: 0.08, "and top to bottom")
        XCTAssertGreaterThan(Double(maxX - minX) / width, 0.7, "and fills most of the width")
        XCTAssertGreaterThan(Double(maxY - minY) / height, 0.7, "and most of the height")

        // the tree draws at that size without the page picture of the carousel
        let image = NSImage(size: closeUp.treeView.bounds.size)
        image.lockFocus()
        closeUp.treeView.draw(closeUp.treeView.bounds)
        image.unlockFocus()
    }

    func testTheApplicationIsNamedRevBayes() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, "RevBayes")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "RevBayes")
        let applicationMenu = try XCTUnwrap(NSApp.mainMenu?.items.first?.submenu)
        let titles = applicationMenu.items.map { $0.title }
        XCTAssertTrue(titles.contains("About RevBayes") && titles.contains("Quit RevBayes"), "\(titles)")
        XCTAssertFalse(titles.contains { $0.contains("macgui") })
    }

    /// A tree that comes into view is in its place at once: its container has
    /// a layer to carry the position and the perspective from the start.
    func testATreeScrollingIntoViewIsPositionedImmediately() throws {
        carousel.scrollToItem(at: 5, animated: false)
        for case let view as NSView in carousel.visibleItemViews {
            let container = try XCTUnwrap(view.superview)
            let layer = try XCTUnwrap(container.layer, "a tree's container has no layer when it is first shown")
            XCTAssertEqual(layer.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        }
        let side = try XCTUnwrap(carousel.itemView(at: 3)?.superview?.layer)
        XCTAssertFalse(CATransform3DIsIdentity(side.transform), "a tree at the side is drawn in perspective")
    }

    /// Trees that were displayed and then saved are drawn the same after reopening.
    func testTreeLayoutSurvivesSaving() throws {
        let tree = try Tree(newickString: "((A:1,B:1):1,(C:1,(D:1,E:1):1):1);")
        tree.layOutIfNeeded()
        let before = tree.tSequence.map { $0.point }
        XCTAssertEqual(Set(before.map { "\($0.x),\($0.y)" }).count, before.count, "every node has its own place")

        let data = try NSKeyedArchiver.archivedData(withRootObject: tree, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Tree)
        restored.layOutIfNeeded()
        XCTAssertEqual(restored.tSequence.map { $0.point }, before)
        XCTAssertEqual(restored.tSequence.map { $0.name }, tree.tSequence.map { $0.name })

        // laying out again changes nothing
        tree.setCoordinates()
        XCTAssertEqual(tree.tSequence.map { $0.point }, before)
        XCTAssertEqual(tree.nodeCoordinates.count, tree.tSequence.count)
    }

    /// A real double-click: the mouse events go to the carousel, which finds
    /// the tree under the pointer and tells the viewer.
    func testDoubleClickingATreeInTheCarouselOpensItsCloseUp() throws {
        letTheCarouselSettle()
        let window = try XCTUnwrap(carousel.window)
        let centre = carousel.convert(NSPoint(x: carousel.bounds.midX, y: carousel.bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType, clicks: Int) throws -> NSEvent {
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: centre, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        // the tree in front faces the viewer, in the middle of the carousel
        let front = try XCTUnwrap(carousel.itemView(at: carousel.currentItemIndex)?.superview?.layer)
        XCTAssertEqual(front.frame.width, front.bounds.width, accuracy: 3.0, "it is not turned to the side")
        XCTAssertEqual(front.frame.midX, carousel.bounds.midX, accuracy: 0.5)

        // one click selects and opens nothing
        carousel.mouseDown(with: try mouse(.leftMouseDown, clicks: 1))
        carousel.mouseUp(with: try mouse(.leftMouseUp, clicks: 1))
        XCTAssertNil(viewer.closeUpWindowController)

        // as the window delivers them: to the view under the pointer, which
        // may be the tree itself now that the trees are where they are drawn
        var closeUpsOpened = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: window, queue: nil) { _ in closeUpsOpened += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let target = window.contentView?.hitTest(centre) ?? carousel
        target.mouseDown(with: try mouse(.leftMouseDown, clicks: 2))
        target.mouseUp(with: try mouse(.leftMouseUp, clicks: 2))
        let closeUp = try XCTUnwrap(viewer.closeUpWindowController, "a double-click on the tree in front opens its close-up (click count seen by the carousel: \(carousel.lastClickCount))")
        XCTAssertTrue(closeUp.tree === viewer.trees[carousel.currentItemIndex])
        XCTAssertEqual(closeUpsOpened, 1, "the double-click opens the close-up once, not once for each of two routes")

        // Done ends the sheet
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        closeUp.dismiss(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertNil(viewer.closeUpWindowController)
        XCTAssertNil(window.attachedSheet)
    }

    /// AppKit lays the views of the carousel out when it sees fit, and used to
    /// move each tree's anchor point to its corner as it did. The trees have
    /// to stay where the carousel put them, in perspective, afterwards.
    func testTreesStayInPlaceAfterAppKitLaysThemOut() throws {
        carousel.scrollToItem(at: 2, animated: false)
        letTheCarouselSettle()
        carousel.window?.contentView?.needsLayout = true
        carousel.window?.contentView?.layoutSubtreeIfNeeded()
        carousel.window?.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        for case let view as NSView in carousel.visibleItemViews {
            let layer = try XCTUnwrap(view.superview?.layer)
            XCTAssertEqual(layer.anchorPoint, CGPoint(x: 0.5, y: 0.5), "a tree is anchored at its centre")
            XCTAssertEqual(layer.position.x, carousel.bounds.midX, accuracy: 0.5, "and placed from the centre of the carousel")
        }
        let front = try XCTUnwrap(carousel.itemView(at: 2)?.superview?.layer)
        XCTAssertNotNil(front.hitTest(NSPoint(x: carousel.bounds.midX, y: carousel.bounds.midY)), "the tree in front is under the middle of the carousel")
        let side = try XCTUnwrap(carousel.itemView(at: 4)?.superview?.layer)
        XCTAssertFalse(CATransform3DIsIdentity(side.transform), "a tree at the side is still in perspective")
    }

    /// NEXUS names use an underscore for a space; the tree shows the space.
    func testUnderscoresInTaxonNamesAreShownAsSpaces() throws {
        XCTAssertEqual(TreeSetView.displayName("Homo_sapiens"), "Homo sapiens")
        XCTAssertEqual(TreeSetView.displayName("Pan_troglodytes_verus"), "Pan troglodytes verus")
        XCTAssertEqual(TreeSetView.displayName("Gorilla"), "Gorilla")

        // the names of the tree itself are not changed, only how they are drawn
        let tree = try Tree(newickString: "((Homo_sapiens:1,Pan_troglodytes:1):1,Gorilla_gorilla:1);")
        let view = TreeSetView(closeUpOf: tree, frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let image = NSImage(size: view.bounds.size)
        image.lockFocus()
        view.draw(view.bounds)
        image.unlockFocus()
        XCTAssertEqual(tree.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted(), ["Gorilla_gorilla", "Homo_sapiens", "Pan_troglodytes"])
    }

    // MARK: - Printing a tree

    /// The look of a printed tree is kept for the application, and can be put back as it was.
    func testTheLookOfAPrintedTreeIsKeptAndReset() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "macgui-tree-print-tests"))
        defaults.removePersistentDomain(forName: "macgui-tree-print-tests")
        defer { defaults.removePersistentDomain(forName: "macgui-tree-print-tests") }
        XCTAssertEqual(TreePrintStyle.load(from: defaults), TreePrintStyle())
        XCTAssertTrue(TreePrintStyle().rotatesNames, "names are written along their branches to begin with")
        let tree = try Tree(newickString: "((A_a:0.1,B_b:0.2):0.1,C:0.3,(D:0.1,E:0.1):0.2);")
        // (a tree that sums up others has the support of each group as the name of its node)
        tree.root.descendants.first?.name = "90"
        tree.root.descendants.last?.name = "40"
        let controller = TreePrintWindowController(tree: tree, title: "A tree", defaults: defaults)
        defer { controller.window?.close() }
        XCTAssertEqual(controller.layoutPopUp.itemTitles, ["Rectangular", "Slanted", "Circular", "Unrooted"])
        XCTAssertTrue(controller.alignBox.isEnabled)
        XCTAssertFalse(controller.rotateBox.isEnabled, "for the layouts with the tips around the tree")

        // chosen in the controls
        controller.layoutPopUp.selectItem(withTitle: "Unrooted")
        controller.widthSlider.doubleValue = 2.5
        controller.sizeField.stringValue = "14"
        controller.italicBox.state = .on
        controller.thresholdField.stringValue = "50"
        controller.pagePopUp.selectItem(at: 1)
        controller.controlChanged(nil)
        XCTAssertEqual(controller.style.layout, .unrooted)
        XCTAssertEqual(controller.style.lineWidth, 2.5)
        XCTAssertEqual(controller.style.fontSize, 14)
        XCTAssertTrue(controller.style.italic)
        XCTAssertTrue(controller.style.landscape)
        XCTAssertTrue(controller.rotateBox.isEnabled)
        XCTAssertFalse(controller.rootPopUp.isEnabled)
        XCTAssertEqual(controller.preview.style, controller.style, "and drawn so")
        XCTAssertGreaterThan(controller.preview.pageSize.width, controller.preview.pageSize.height, "the page is turned")
        XCTAssertNil(controller.preview.label(of: try XCTUnwrap(tree.root.descendants.last)), "a support of 40 is below 50")
        XCTAssertEqual(controller.preview.label(of: try XCTUnwrap(tree.root.descendants.first)), "90")
        XCTAssertEqual(controller.preview.name(of: try XCTUnwrap(tree.root.descendants.first?.descendants.first)), "A a")

        // the root at the left, at the bottom (as trees are drawn elsewhere in the program) or at the top
        XCTAssertEqual(controller.rootPopUp.itemTitles, ["Root at the left", "Root at the bottom", "Root at the top"])
        controller.layoutPopUp.selectItem(withTitle: "Rectangular")
        controller.rootPopUp.selectItem(withTitle: "Root at the bottom")
        controller.controlChanged(nil)
        XCTAssertEqual(controller.style.root, .bottom)
        XCTAssertTrue(controller.rootRemark.isHidden)
        controller.rootPopUp.selectItem(withTitle: "Root at the top")
        controller.controlChanged(nil)
        XCTAssertEqual(controller.style.root, .top)
        XCTAssertFalse(controller.rootRemark.isHidden, "a word for those who put the root at the top")
        XCTAssertTrue(controller.rootRemark.stringValue.contains("which way its branches point"))
        controller.layoutPopUp.selectItem(withTitle: "Unrooted")
        controller.controlChanged(nil)
        XCTAssertTrue(controller.rootRemark.isHidden, "a tree without a root has none to put at the top")

        // a style kept before the root could be at the bottom is read, with what it has
        let old = try XCTUnwrap(#"{"layout":"slanted","rootAtTop":true,"lineWidth":3,"fontSize":15}"#.data(using: .utf8))
        let read = try JSONDecoder().decode(TreePrintStyle.self, from: old)
        XCTAssertEqual(read.layout, .slanted)
        XCTAssertEqual(read.root, .top)
        XCTAssertEqual(read.lineWidth, 3)
        XCTAssertEqual(read.fontSize, 15)
        XCTAssertEqual(read.margin, TreePrintStyle().margin, "what it lacks is as it is to begin with")

        // the next tree is drawn the same way
        XCTAssertEqual(TreePrintStyle.load(from: defaults), controller.style)
        let next = TreePrintWindowController(tree: tree, title: "", defaults: defaults)
        XCTAssertEqual(next.style.layout, .unrooted)
        XCTAssertEqual(next.layoutPopUp.titleOfSelectedItem, "Unrooted")
        next.window?.close()

        // back to how it was to begin with
        controller.resetToDefaults(nil)
        XCTAssertEqual(controller.style, TreePrintStyle())
        XCTAssertEqual(TreePrintStyle.load(from: defaults), TreePrintStyle())
        XCTAssertEqual(controller.layoutPopUp.titleOfSelectedItem, "Rectangular")

        // what is printed is the page; and a PDF of it can be made
        let operation = controller.printOperation()
        XCTAssertEqual(operation.view?.frame.size, controller.preview.pageSize)
        XCTAssertTrue(controller.preview.pdfData().starts(with: Array("%PDF".utf8)))

        // a tree without lengths has none to draw
        let bare = TreePrintWindowController(tree: try Tree(newickString: "((A,B),C,(D,E));"), title: "", defaults: defaults)
        XCTAssertFalse(bare.proportionalBox.isEnabled)
        bare.window?.close()
    }

    /// Where the layouts put the nodes of a tree.
    func testTheLayoutsOfAPrintedTree() throws {
        let tree = try Tree(newickString: "((A:1,B:3):1,C:2,(D:1,E:1):2);")
        let nodes = TreePrintGeometry.nodes(of: tree)
        XCTAssertEqual(nodes.filter { $0.isLeaf }.map { $0.name }, ["A", "B", "C", "D", "E"])
        func node(_ name: String) throws -> Node { return try XCTUnwrap(nodes.first { $0.name == name }) }

        // by the lengths of the branches; or by steps, with the tips in a line
        let long = TreePrintGeometry.depths(of: tree, proportional: true)
        XCTAssertEqual(long.greatest, 4)
        XCTAssertEqual(long.depth[ObjectIdentifier(try node("B"))], 4)
        XCTAssertEqual(long.depth[ObjectIdentifier(try node("C"))], 2)
        let level = TreePrintGeometry.depths(of: tree, proportional: false)
        XCTAssertEqual(level.greatest, 2)
        XCTAssertEqual(Set(try ["A", "B", "C", "D", "E"].map { level.depth[ObjectIdentifier(try node($0))] }), [2])

        // across the tree: the tips in turn, a node between the first and last of its own
        let places = TreePrintGeometry.tipPlaces(of: tree)
        XCTAssertEqual(places.tips.map { $0.name }, ["A", "B", "C", "D", "E"])
        XCTAssertEqual(places.place[ObjectIdentifier(try XCTUnwrap(try node("D").ancestor))], 3.5)
        XCTAssertEqual(places.place[ObjectIdentifier(tree.root)], 2.0, "between the first group (0.5) and the last (3.5)")

        // without a root: each group has a share of the circle as large as its share of the tips
        let splayed = TreePrintGeometry.unrooted(tree, proportional: true)
        let c = try XCTUnwrap(splayed[ObjectIdentifier(try node("C"))])
        XCTAssertEqual(c.angle, 2 * .pi * 2.5 / 5, accuracy: 1e-9, "C has the third fifth of the circle, and points down its middle")
        XCTAssertEqual(hypot(c.point.x, c.point.y), 2, accuracy: 1e-9, "as far from the root as its branch is long")
        let b = try XCTUnwrap(splayed[ObjectIdentifier(try node("B"))])
        let ab = try XCTUnwrap(splayed[ObjectIdentifier(try XCTUnwrap(try node("B").ancestor))])
        XCTAssertEqual(hypot(b.point.x - ab.point.x, b.point.y - ab.point.y), 3, accuracy: 1e-9)
        XCTAssertEqual(Set(splayed.values.map { "\(($0.point.x * 1000).rounded()),\(($0.point.y * 1000).rounded())" }).count, nodes.count, "no two nodes in one place")
        let even = TreePrintGeometry.unrooted(tree, proportional: false)
        XCTAssertEqual(hypot(try XCTUnwrap(even[ObjectIdentifier(try node("C"))]).point.x, try XCTUnwrap(even[ObjectIdentifier(try node("C"))]).point.y), 1, accuracy: 1e-9)

        // the window that shows one tree has the Print button
        let closeUp = TreeCloseUpWindowController(tree: tree, title: "A tree")
        XCTAssertEqual(closeUp.printButton.title, "Print\u{2026}")
        XCTAssertNotNil(closeUp.printButton.image)
    }
}
