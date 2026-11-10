//
//  NotebookTests.swift
//  macguiTests
//
//  Every analysis has a notebook for formatted notes and pictures.
//

import XCTest
@testable import macgui

class NotebookTests: XCTestCase {

    var pictureFile: URL!

    override func setUpWithError() throws {
        // a small picture to put in a notebook
        let image = NSImage(size: NSSize(width: 40, height: 30))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 30).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        pictureFile = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-notebook-\(UUID().uuidString).png")
        try png.write(to: pictureFile)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: pictureFile)
    }

    func attachmentCount(_ text: NSAttributedString) -> Int {
        var count = 0
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value is NSTextAttachment { count += 1 }
        }
        return count
    }

    func openNotebook(for analysis: Analysis) throws -> (NotebookWindowController, NotebookViewController) {
        let windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.notebook) as? NotebookWindowController)
        let notebook = try XCTUnwrap(windowController.contentViewController as? NotebookViewController)
        notebook.analysis = analysis
        windowController.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        return (windowController, notebook)
    }

    func testNotesWithFormattingAndAPictureAreKeptWithTheAnalysis() throws {
        let analysis = Analysis(name: "primates")
        let (windowController, notebook) = try openNotebook(for: analysis)
        XCTAssertEqual(windowController.window?.title, "RevBayes Notebook for \"primates\"")
        XCTAssertTrue(notebook.textView.isRichText)
        XCTAssertTrue(notebook.textView.importsGraphics, "pictures can be pasted and dragged in")
        let titleBarButtons = (windowController.window?.titlebarAccessoryViewControllers ?? []).flatMap { $0.view.subviews }.compactMap { $0 as? NSButton }
        XCTAssertTrue(titleBarButtons.contains { $0.title.hasPrefix("Add Picture") }, "the Add Picture button")

        // type a line, make a word bold, and add a picture
        let storage = try XCTUnwrap(notebook.textView.textStorage)
        storage.setAttributedString(NSAttributedString(string: "Run 1: GTR+Gamma, important.\n", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: (storage.string as NSString).range(of: "important"))
        notebook.textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        XCTAssertTrue(notebook.insertPicture(at: pictureFile))
        XCTAssertEqual(attachmentCount(storage), 1)
        windowController.close()

        XCTAssertEqual(analysis.notes?.hasPrefix("Run 1: GTR+Gamma, important."), true, "the plain text is kept too")
        XCTAssertNotNil(analysis.notebook)

        // saved with the document and read back
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let contents = restored.notebookContents
        XCTAssertTrue(contents.string.hasPrefix("Run 1: GTR+Gamma, important."))
        XCTAssertEqual(attachmentCount(contents), 1, "the picture is in the saved notebook")
        let boldRange = (contents.string as NSString).range(of: "important")
        let font = try XCTUnwrap(contents.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold), "the formatting is kept")

        // and shown again when the notebook is reopened
        let (reopened, reopenedNotebook) = try openNotebook(for: restored)
        defer { reopened.close() }
        XCTAssertEqual(attachmentCount(try XCTUnwrap(reopenedNotebook.textView.textStorage)), 1)
    }

    func testANotebookWrittenAsPlainTextIsStillRead() throws {
        let analysis = Analysis(name: "old")
        analysis.notes = "notes from an earlier version"
        XCTAssertEqual(analysis.notebookContents.string, "notes from an earlier version")
        let (windowController, notebook) = try openNotebook(for: analysis)
        defer { windowController.close() }
        XCTAssertEqual(notebook.textView.string, "notes from an earlier version")
    }

    func testTheNotebookIconIsOnTheAnalysisAndOpensItsNotebook() throws {
        XCTAssertNotNil(NSImage(named: "Notebook"), "the lab notebook picture")
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        let analysis = Analysis(name: "with a notebook")
        split.detailViewController.addAnalysisToCanvas(analysis: analysis)
        let button = try XCTUnwrap(split.detailViewController.notebookButton)
        XCTAssertNotNil(button.image)
        XCTAssertTrue(button.isDescendant(of: split.detailViewController.view))

        // a click opens the notebook; a second click brings the same one forward
        button.performClick(nil)
        XCTAssertEqual(windowController.notebooks?.count, 1)
        button.performClick(nil)
        XCTAssertEqual(windowController.notebooks?.count, 1, "an analysis has one notebook")
        windowController.notebooks?.forEach { $0.close() }
    }
}
