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

    func testMouseWheelMovesOneTreeAtATime() throws {
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        carousel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: notch)))
        letTheCarouselSettle()
        XCTAssertEqual(carousel.currentItemIndex, 1)
    }

    func testDoubleClickOpensAZoomableCloseUp() throws {
        let tree = viewer.trees[2]
        let closeUp = viewer.showCloseUp(of: tree)
        defer { closeUp.close() }
        XCTAssertEqual(closeUp.window?.title, "Tree 3 of 6")
        XCTAssertEqual(closeUp.window?.isVisible, true)
        XCTAssertTrue(closeUp.tree === tree)
        XCTAssertTrue(closeUp.treeView.isCloseUp)
        XCTAssertTrue(closeUp.scrollView.allowsMagnification)
        XCTAssertGreaterThanOrEqual(closeUp.treeView.frame.width, 700)

        // it opens showing the whole tree, and zooms in and out from there
        let fitted = closeUp.magnification
        let visible = closeUp.scrollView.documentVisibleRect
        XCTAssertGreaterThanOrEqual(visible.width + 1, closeUp.treeView.frame.width)
        closeUp.zoomIn(nil)
        XCTAssertEqual(closeUp.magnification, fitted * 1.25, accuracy: 0.001)
        closeUp.zoomToActualSize(nil)
        XCTAssertEqual(closeUp.magnification, 1.0, accuracy: 0.001)
        closeUp.zoomOut(nil)
        XCTAssertEqual(closeUp.magnification, 0.8, accuracy: 0.001)

        // the tree draws at that size without the page picture of the carousel
        let image = NSImage(size: closeUp.treeView.bounds.size)
        image.lockFocus()
        closeUp.treeView.draw(closeUp.treeView.bounds)
        image.unlockFocus()

        // a double-click on a tree in the viewer is what opens it
        let treeView = TreeSetView(image: NSImage(size: NSSize(width: 100, height: 200)), tree: tree)
        final class Spy: TreeSetViewDelegate {
            var doubleClicked: TreeSetView?
            func biggestNameRect(attributes: [NSAttributedString.Key: Any], tree: Tree) -> NSRect { return .zero }
            func nodesWithCoordinates(tree: Tree) -> [Node]? { return nil }
            func treeSetViewWasDoubleClicked(_ view: TreeSetView) { doubleClicked = view }
        }
        let spy = Spy()
        treeView.delegate = spy
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        treeView.mouseDown(with: click)
        XCTAssertTrue(spy.doubleClicked === treeView)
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
}
