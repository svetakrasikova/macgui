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

    /// A picture can be made larger and smaller, and keeps its size with the document.
    func testAPictureOfTheNotebookCanBeResized() throws {
        let analysis = Analysis(name: "pictures")
        let (windowController, notebook) = try openNotebook(for: analysis)
        let sizes = try XCTUnwrap(notebook.pictureSizeButton, "the Picture Size button in the title bar")
        XCTAssertFalse(sizes.isEnabled, "no picture is selected")
        XCTAssertFalse(notebook.scaleSelectedPicture(to: 2))
        let storage = try XCTUnwrap(notebook.textView.textStorage)
        storage.setAttributedString(NSAttributedString(string: "A picture: ", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        notebook.textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        XCTAssertTrue(notebook.insertPicture(at: pictureFile))
        let picture = try XCTUnwrap(notebook.selectedPicture, "the picture just added is the one that is selected")
        let natural = try XCTUnwrap(notebook.naturalSize(of: picture.attachment))
        XCTAssertTrue(sizes.isEnabled)

        // twice its own size; then a step smaller; then as wide as the page
        XCTAssertTrue(notebook.scaleSelectedPicture(to: 2))
        XCTAssertEqual(picture.attachment.bounds.size, NSSize(width: natural.width * 2, height: natural.height * 2))
        // and is drawn so in the text (the cell AppKit gives a picture goes by the picture's own size)
        let layout = try XCTUnwrap(notebook.textView.layoutManager)
        layout.ensureLayout(for: try XCTUnwrap(notebook.textView.textContainer))
        XCTAssertEqual(layout.attachmentSize(forGlyphAt: layout.glyphIndexForCharacter(at: picture.range.location)), NSSize(width: natural.width * 2, height: natural.height * 2))
        let smaller = try XCTUnwrap(notebook.pictureSizeItems().first { $0.title == "Smaller" })
        notebook.pictureSizeChosen(smaller)
        XCTAssertEqual(picture.attachment.bounds.width, (natural.width * 2 / 1.25).rounded())
        notebook.textView.undoManager?.removeAllActions()      // (what is undone together is what one event did: here, all of the test so far)
        let fit = try XCTUnwrap(notebook.pictureSizeItems().first { $0.title == "Fit the Width of the Page" })
        notebook.pictureSizeChosen(fit)
        XCTAssertEqual(picture.attachment.bounds.width, notebook.pageWidth.rounded())
        XCTAssertEqual(picture.attachment.bounds.height / picture.attachment.bounds.width, natural.height / natural.width, accuracy: 0.02, "its shape is kept")
        notebook.textView.undoManager?.undo()
        XCTAssertEqual(picture.attachment.bounds.width, (natural.width * 2 / 1.25).rounded(), "undone")
        XCTAssertTrue(notebook.scaleSelectedPicture(to: 3))

        // selected by a click on it (the selection is the picture), not only by the insertion point after it
        notebook.textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(notebook.selectedPicture)
        XCTAssertFalse(sizes.isEnabled)
        notebook.textView.setSelectedRange(picture.range)
        XCTAssertTrue(notebook.selectedPicture?.attachment === picture.attachment)
        windowController.close()

        // the size is kept with the document (the RTFD data of the notebook do not hold it)
        XCTAssertEqual(analysis.notebookPictureSizes, [[Double(natural.width * 3), Double(natural.height * 3)]])
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let contents = restored.notebookContents
        var found: [NSSize] = []
        contents.enumerateAttribute(.attachment, in: NSRange(location: 0, length: contents.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { found.append(attachment.bounds.size) }
        }
        XCTAssertEqual(found, [NSSize(width: natural.width * 3, height: natural.height * 3)])
    }

    /// An equation is written in LaTeX; the notebook keeps what it was written as, so that it can
    /// be changed. It is as large as the text it is in.
    func testAnEquationWrittenInLaTeXIsKeptWithTheNotebook() throws {
        let quadratic = "x = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}"
        let analysis = Analysis(name: "equations")
        let (windowController, notebook) = try openNotebook(for: analysis)
        let titleBarButtons = (windowController.window?.titlebarAccessoryViewControllers ?? []).flatMap { $0.view.subviews }.compactMap { $0 as? NSButton }
        XCTAssertTrue(titleBarButtons.contains { $0.title.hasPrefix("Add Equation") })
        let storage = try XCTUnwrap(notebook.textView.textStorage)
        let layout = try XCTUnwrap(notebook.textView.layoutManager)
        storage.setAttributedString(NSAttributedString(string: "The roots: ", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        notebook.textView.setSelectedRange(NSRange(location: storage.length, length: 0))

        // LaTeX that cannot be read is said to be so, and nothing is added
        XCTAssertNotNil(notebook.insertEquation(latex: "\\frac{1}{"))
        XCTAssertNotNil(notebook.insertEquation(latex: "   "))
        XCTAssertEqual(attachmentCount(storage), 0)

        XCTAssertNil(notebook.insertEquation(latex: quadratic))
        XCTAssertEqual(attachmentCount(storage), 1)
        let added = try XCTUnwrap(notebook.selectedEquation, "the equation just added is selected")
        XCTAssertEqual(added.source.latex, quadratic)
        XCTAssertNil(notebook.selectedPicture, "an equation is not a picture to be given a size")
        XCTAssertFalse(notebook.scaleSelectedPicture(to: 2))
        XCTAssertEqual(notebook.pictureSizeButton?.isEnabled, false)
        let attachment = try XCTUnwrap(notebook.selectedAttachment?.attachment)
        XCTAssertTrue(attachment.attachmentCell is EquationCell, "drawn in the colour of the text")
        XCTAssertEqual(attachment.bounds, .zero)

        // it is as large as its text: a larger font makes a larger equation
        func drawnSize() -> NSSize {
            layout.ensureLayout(for: try! XCTUnwrap(notebook.textView.textContainer))
            return layout.attachmentSize(forGlyphAt: layout.glyphIndexForCharacter(at: added.range.location))
        }
        let small = drawnSize()
        XCTAssertGreaterThan(small.width, 60)
        XCTAssertGreaterThan(small.height, 20)
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 26), range: added.range)
        let large = drawnSize()
        XCTAssertEqual(large.width / small.width, 2, accuracy: 0.1)
        XCTAssertEqual(large.height / small.height, 2, accuracy: 0.1)

        // copied and pasted, it is the same equation, as large as the one it was copied from
        // (as the pasteboard carries it: as RTFD, in which it is a picture again)
        let copied = try XCTUnwrap(storage.rtfd(from: added.range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]))
        storage.append(try XCTUnwrap(NSAttributedString(rtfd: copied, documentAttributes: nil)))
        notebook.textDidChange(Notification(name: NSText.didChangeNotification, object: notebook.textView))
        XCTAssertEqual(attachmentCount(storage), 2)
        let pasted = try XCTUnwrap(storage.attribute(.attachment, at: storage.length - 1, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertFalse(pasted === attachment)
        XCTAssertTrue(pasted.attachmentCell is EquationCell, "drawn as an equation, not as the picture that is kept of it")
        XCTAssertEqual(NotebookEquation.source(of: pasted)?.latex, quadratic)
        layout.ensureLayout(for: try XCTUnwrap(notebook.textView.textContainer))
        let pastedSize = layout.attachmentSize(forGlyphAt: layout.glyphIndexForCharacter(at: storage.length - 1))
        XCTAssertEqual(pastedSize.width, large.width, accuracy: 1)
        XCTAssertEqual(pastedSize.height, large.height, accuracy: 1)
        storage.deleteCharacters(in: NSRange(location: storage.length - 1, length: 1))

        // changed: another equation in its place
        XCTAssertNil(notebook.insertEquation(latex: "e^{i\\pi} + 1 = 0", replacing: added.range))
        XCTAssertEqual(attachmentCount(storage), 1)
        XCTAssertEqual(notebook.selectedEquation?.source.latex, "e^{i\\pi} + 1 = 0")
        XCTAssertEqual((storage.attribute(.font, at: added.range.location, effectiveRange: nil) as? NSFont)?.pointSize, 26, "at the size of the one it took the place of")
        XCTAssertNil(notebook.insertEquation(latex: quadratic, replacing: try XCTUnwrap(notebook.selectedEquation).range))
        windowController.close()

        // saved with the document, and still an equation that can be changed when it is opened again
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let (reopened, reopenedNotebook) = try openNotebook(for: restored)
        defer { reopened.close() }
        let reopenedStorage = try XCTUnwrap(reopenedNotebook.textView.textStorage)
        XCTAssertEqual(attachmentCount(reopenedStorage), 1)
        reopenedNotebook.textView.setSelectedRange(NSRange(location: reopenedStorage.length, length: 0))
        XCTAssertEqual(try XCTUnwrap(reopenedNotebook.selectedEquation).source.latex, quadratic)
        let keptAttachment = try XCTUnwrap(reopenedNotebook.selectedAttachment?.attachment)
        XCTAssertTrue(keptAttachment.attachmentCell is EquationCell)
        let reopenedLayout = try XCTUnwrap(reopenedNotebook.textView.layoutManager)
        reopenedLayout.ensureLayout(for: try XCTUnwrap(reopenedNotebook.textView.textContainer))
        XCTAssertEqual(reopenedLayout.attachmentSize(forGlyphAt: reopenedLayout.glyphIndexForCharacter(at: reopenedStorage.length - 1)).width, large.width, accuracy: 1)

        // a picture that is not an equation is not taken for one
        XCTAssertNil(NotebookEquation.source(in: try Data(contentsOf: pictureFile)))
    }

    /// The page of the notebook can be shown larger or smaller.
    func testTheNotebookCanBeZoomed() throws {
        UserDefaults.standard.removeObject(forKey: NotebookViewController.zoomKey)
        defer { UserDefaults.standard.removeObject(forKey: NotebookViewController.zoomKey) }
        let (windowController, notebook) = try openNotebook(for: Analysis(name: "zoom"))
        let button = try XCTUnwrap(notebook.zoomButton, "the zoom button in the title bar")
        XCTAssertEqual(notebook.zoom, 1)
        XCTAssertEqual(button.menu?.items.first?.attributedTitle?.string, "100%")
        notebook.textView.string = String(repeating: "A line of the notebook that is long enough to be broken. ", count: 20)
        let scroll = try XCTUnwrap(notebook.textView.enclosingScrollView)

        // the text is on a page seven inches wide, however wide the window is
        XCTAssertEqual(notebook.textView.textContainer?.size.width, 504)
        var frame = try XCTUnwrap(windowController.window).frame
        frame.size.width = 1400
        windowController.window?.setFrame(frame, display: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(notebook.textView.textContainer?.size.width, 504, "a wider window does not stretch the lines")
        let layout = try XCTUnwrap(notebook.textView.layoutManager)
        layout.ensureLayout(for: try XCTUnwrap(notebook.textView.textContainer))
        XCTAssertLessThanOrEqual(layout.usedRect(for: try XCTUnwrap(notebook.textView.textContainer)).width, 504)
        XCTAssertGreaterThan(layout.numberOfGlyphs, 0)
        let window = scroll.contentView.bounds.width

        notebook.zoomChosen(try XCTUnwrap(notebook.zoomItems().first { $0.title == "200%" }))
        XCTAssertEqual(notebook.zoom, 2)
        XCTAssertEqual(button.menu?.items.first?.attributedTitle?.string, "200%")
        XCTAssertEqual(scroll.contentView.bounds.width, window / 2, accuracy: 1)
        XCTAssertEqual(notebook.textView.textContainer?.size.width, 504, "the page is as wide as it was: seven inches")
        XCTAssertGreaterThanOrEqual(notebook.textView.frame.width, 504)
        notebook.zoomChosen(try XCTUnwrap(notebook.zoomItems().first { $0.title == "Zoom Out" }))
        XCTAssertEqual(notebook.zoom, 1.6)
        notebook.setZoom(100)
        XCTAssertEqual(notebook.zoom, 4, "no larger than four times")
        notebook.setZoom(1.5)
        windowController.close()

        // the next notebook that is opened is shown as large
        let (again, other) = try openNotebook(for: Analysis(name: "another"))
        defer { again.close() }
        XCTAssertEqual(other.zoom, 1.5)
        XCTAssertEqual(other.zoomButton?.menu?.items.first?.attributedTitle?.string, "150%")
    }

    /// The Print button of the notebook prints it, laid out for the paper.
    func testTheNotebookIsPrinted() throws {
        let (windowController, notebook) = try openNotebook(for: Analysis(name: "printed"))
        defer { windowController.close() }
        XCTAssertTrue(windowController.responds(to: Selector(("printDocument:"))), "what the Print button of the window asks for")
        let storage = try XCTUnwrap(notebook.textView.textStorage)
        storage.setAttributedString(NSAttributedString(string: String(repeating: "A line of the notebook.\n", count: 200), attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        notebook.textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        XCTAssertTrue(notebook.insertPicture(at: pictureFile))
        XCTAssertNil(notebook.insertEquation(latex: "x^2"))
        notebook.setZoom(2)
        let operation = notebook.printOperation()
        let page = try XCTUnwrap(operation.view as? NSTextView)
        XCTAssertEqual(page.string, notebook.textView.string)
        XCTAssertEqual(attachmentCount(try XCTUnwrap(page.textStorage)), 2)
        let info = operation.printInfo
        XCTAssertEqual(page.frame.width, 504, accuracy: 1, "as wide as the page of the notebook, however the window is")
        XCTAssertGreaterThan(page.frame.height, info.paperSize.height, "more than one page of it")
        XCTAssertEqual(info.verticalPagination, .automatic)
        notebook.setZoom(1)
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
        let button = try XCTUnwrap(windowController.notebookButton)
        XCTAssertNotNil(button.image)

        // a click opens the notebook; a second click brings the same one forward
        button.performClick(nil)
        XCTAssertEqual(windowController.notebooks?.count, 1)
        button.performClick(nil)
        XCTAssertEqual(windowController.notebooks?.count, 1, "an analysis has one notebook")
        windowController.notebooks?.forEach { $0.close() }
    }
}
