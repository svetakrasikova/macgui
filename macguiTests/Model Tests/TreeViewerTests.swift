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
        XCTAssertTrue(label.superview === viewer.view)

        // its right edge is over the right edge of the tree in the middle, and it is above the tree
        let tree = try XCTUnwrap(carousel.currentItemView)
        // (the page is smaller than the picture it is on: 148 of 625 points are clear or shadow above it, 25 of 300 beside it)
        XCTAssertEqual(viewer.pageMargins.top * 625, 148, accuracy: 1.5)
        XCTAssertEqual(viewer.pageMargins.right * 300, 25, accuracy: 1.5)
        let pageRight = carousel.frame.midX + tree.frame.width / 2 - 25
        let pageTop = carousel.frame.midY + tree.frame.height / 2 - 148
        XCTAssertEqual(label.frame.maxX, pageRight, accuracy: 2)
        XCTAssertEqual(label.frame.minY - pageTop, label.frame.height, accuracy: 2, "one line of the label's font above the page")
        XCTAssertTrue(viewer.view.bounds.contains(label.frame), "\(label.frame) in \(viewer.view.bounds)")
        print("POSITION label \(label.frame) tree \(tree.frame.size) carousel \(carousel.frame) view \(viewer.view.bounds) flipped \(viewer.view.isFlipped)")

        // and it follows the carousel
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        letTheCarouselSettle()
        XCTAssertEqual(label.stringValue, "\(carousel.currentItemIndex + 1)/6")
        XCTAssertNotEqual(label.stringValue, "1/6")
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
}
