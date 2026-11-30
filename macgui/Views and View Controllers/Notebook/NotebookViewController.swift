//
//  NotebookViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/30/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa
import ImageIO
import SwiftMath

/// The notebook of an analysis: a place for notes, as in a laboratory
/// notebook. The text can be formatted, and pictures can be pasted, dragged
/// in or added with the Add Picture button.
class NotebookViewController: NSViewController, NSTextViewDelegate {
    
    @IBOutlet var textView: NSTextView!
    weak var analysis: Analysis?
    
    private var hasLoaded = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        textView.isRichText = true
        textView.importsGraphics = true
        textView.allowsImageEditing = true
        textView.allowsUndo = true
        textView.usesInspectorBar = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.textContainerInset = NSSize(width: 12, height: 12)
        // the text is as wide as the window
        // The text is set on a page of a fixed width, whatever the width of the window: its lines
        // are broken at the same places on every screen and on paper. (A window wider than the
        // page shows blank room at its right; a narrower one is scrolled sideways.)
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: NotebookViewController.textWidth, height: CGFloat.greatestFiniteMagnitude)
        textView.enclosingScrollView?.hasHorizontalScroller = true
        textView.enclosingScrollView?.autohidesScrollers = true
        textView.delegate = self
        // the page can be shown larger or smaller (the zoom button, or a pinch)
        if let scroll = textView.enclosingScrollView {
            scroll.allowsMagnification = true
            scroll.minMagnification = NotebookViewController.zoomRange.lowerBound
            scroll.maxMagnification = NotebookViewController.zoomRange.upperBound
            scroll.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(zoomDidChange(_:)), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
            NotificationCenter.default.addObserver(self, selector: #selector(zoomDidChange(_:)), name: NSView.frameDidChangeNotification, object: scroll)
            let kept = UserDefaults.standard.double(forKey: NotebookViewController.zoomKey)
            if kept > 0 { setZoom(CGFloat(kept)) }
        }
    }

    /// The width of the text of the notebook: seven inches.
    static let textWidth: CGFloat = 7 * 72

    // MARK: - Printing

    /// What prints the notebook: its text, pictures and equations at the width of its page,
    /// centred on the paper, on as many sheets as it takes. (How large the window shows it does not matter.)
    func printOperation() -> NSPrintOperation {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        // (as wide as the text is in the window, so that its lines are broken at the same places)
        let width = NotebookViewController.textWidth
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        page.isVerticallyResizable = true
        page.isHorizontallyResizable = false
        page.textContainerInset = .zero
        page.textContainer?.widthTracksTextView = true
        page.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        page.drawsBackground = false
        page.appearance = NSAppearance(named: .aqua)      // (on paper: black on white)
        if let storage = textView.textStorage { page.textStorage?.setAttributedString(storage) }
        if let layout = page.layoutManager, let container = page.textContainer {
            layout.ensureLayout(for: container)
            page.setFrameSize(NSSize(width: width, height: max(layout.usedRect(for: container).height, 1)))
        }
        let operation = NSPrintOperation(view: page, printInfo: info)
        operation.jobTitle = view.window?.title ?? "RevBayes Notebook"
        return operation
    }

    /// Print the notebook (the Print button of the window, or Print in the File menu).
    @IBAction func printNotebook(_ sender: Any?) {
        let operation = printOperation()
        if let window = view.window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    // MARK: - Zoom

    static let zoomKey = "notebookZoom"
    static let zoomRange: ClosedRange<CGFloat> = 0.5...4
    /// The sizes offered, as percentages.
    static let zoomSteps = [75, 100, 125, 150, 200, 300]
    static let zoomInTag = -1, zoomOutTag = -2

    /// The button in the title bar with the sizes of the page; it reads the size it is shown at.
    weak var zoomButton: NSPopUpButton?

    /// How large the page is shown: 1 for its own size.
    var zoom: CGFloat {
        return textView.enclosingScrollView?.magnification ?? 1
    }

    /// Show the page larger or smaller. The page is as wide as it was: its lines stay as they are.
    func setZoom(_ zoom: CGFloat) {
        guard let scroll = textView.enclosingScrollView else { return }
        let zoom = min(max((zoom * 100).rounded() / 100, NotebookViewController.zoomRange.lowerBound), NotebookViewController.zoomRange.upperBound)
        if abs(scroll.magnification - zoom) > 0.001 { scroll.magnification = zoom }
        UserDefaults.standard.set(Double(zoom), forKey: NotebookViewController.zoomKey)
        fitTextToWindow()
    }

    @objc private func zoomDidChange(_ notification: Notification) {
        if notification.name == NSScrollView.didEndLiveMagnifyNotification { UserDefaults.standard.set(Double(zoom), forKey: NotebookViewController.zoomKey) }
        fitTextToWindow()
    }

    private func fitTextToWindow() {
        guard let scroll = textView.enclosingScrollView else { return }
        // the view of the text is as wide as its page, or as the window if that is wider (in the
        // measure of the page: the window shows less of it the larger the page is shown)
        let page = NotebookViewController.textWidth + 2 * textView.textContainerInset.width
        let width = max(scroll.contentView.bounds.width, page)
        if abs(textView.frame.width - width) > 0.5 { textView.setFrameSize(NSSize(width: width, height: textView.frame.height)) }
        if scroll.contentView.bounds.width >= page - 0.5, scroll.contentView.bounds.origin.x != 0 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.origin.y))
        }
        if let title = zoomButton?.menu?.items.first {
            title.attributedTitle = NSAttributedString(string: String(format: "%.0f%%", zoom * 100), attributes: [
                .foregroundColor: NSColor.plainText, .font: zoomButton?.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        }
    }

    /// A size was chosen from the zoom button.
    @objc func zoomChosen(_ sender: NSMenuItem) {
        switch sender.tag {
        case NotebookViewController.zoomInTag: setZoom(zoom * 1.25)
        case NotebookViewController.zoomOutTag: setZoom(zoom / 1.25)
        default: setZoom(CGFloat(sender.tag) / 100)
        }
    }

    /// The items of the zoom button.
    func zoomItems() -> [NSMenuItem] {
        func item(_ title: String, _ tag: Int, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(zoomChosen(_:)), keyEquivalent: key)
            item.target = self
            item.tag = tag
            return item
        }
        return [item("Zoom In", NotebookViewController.zoomInTag), item("Zoom Out", NotebookViewController.zoomOutTag), NSMenuItem.separator()]
            + NotebookViewController.zoomSteps.map { item("\($0)%", $0) }
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        if let analysis = analysis {
            self.view.window?.title = "RevBayes Notebook for \"" + analysis.name + "\""
        }
        loadText()
        view.window?.makeFirstResponder(textView)
    }
    
    /// Show the notebook of the analysis. Done once, so that reopening the
    /// window's view does not discard what is being typed.
    func loadText() {
        guard !hasLoaded, let analysis = analysis else { return }
        hasLoaded = true
        textView.textStorage?.setAttributedString(analysis.notebookContents)
        dressEquations()
    }
    
    /// Keep what is in the editor on the analysis, so that it is saved with the document.
    @objc func saveText() {
        guard hasLoaded, let storage = textView.textStorage else { return }
        analysis?.setNotebookContents(storage)
    }
    
    func textDidChange(_ notification: Notification) {
        // (what was pasted may hold equations and pictures)
        dressEquations()
        // typing arrives a key at a time; the notebook is stored once it pauses
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(saveText), object: nil)
        perform(#selector(saveText), with: nil, afterDelay: 0.5)
    }
    
    // MARK: - Pictures
    
    /// Choose an image file and put it in the notebook at the insertion point.
    @IBAction func addPicture(_ sender: Any?) {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        panel.message = "Choose pictures to add to the notebook."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            for url in panel.urls {
                self?.insertPicture(at: url)
            }
        }
    }
    
    /// Put the picture in a file into the notebook at the insertion point.
    /// Returns whether the file could be read.
    @discardableResult
    func insertPicture(at url: URL) -> Bool {
        guard let wrapper = try? FileWrapper(url: url, options: .immediate) else { return false }
        wrapper.preferredFilename = url.lastPathComponent
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        // a large picture is shown no wider than the page
        if let image = NSImage(contentsOf: url), image.size.width > 0 {
            let available = max((textView.textContainer?.size.width ?? 480) - 2 * (textView.textContainer?.lineFragmentPadding ?? 5), 100)
            let scale = min(1, available / image.size.width)
            attachment.bounds = NSRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        }
        NotebookEquation.dress(attachment)
        let picture = NSAttributedString(attachment: attachment)
        let range = textView.selectedRange()
        guard textView.shouldChangeText(in: range, replacementString: picture.string) else { return false }
        textView.textStorage?.replaceCharacters(in: range, with: picture)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + picture.length, length: 0))
        saveText()
        return true
    }

    // MARK: - The size of a picture

    /// The sizes offered for a picture, as percentages of its own size.
    static let pictureScales = [25, 50, 75, 100, 150, 200]
    /// Tags of the other items of the menu of sizes.
    static let fitTag = 0, smallerTag = -1, largerTag = -2

    /// The button in the title bar with the sizes; it can be used while a picture is selected.
    weak var pictureSizeButton: NSPopUpButton?

    /// The picture that is selected (not an equation: that goes by the size of its text).
    var selectedPicture: (attachment: NSTextAttachment, range: NSRange)? {
        guard let selected = selectedAttachment, NotebookEquation.source(of: selected.attachment) == nil else { return nil }
        return selected
    }

    /// The picture or equation that is selected: the one the selection is, or the one just before the insertion point.
    var selectedAttachment: (attachment: NSTextAttachment, range: NSRange)? {
        guard let storage = textView.textStorage else { return nil }
        let selection = textView.selectedRange()
        var range = selection
        if selection.length == 0, selection.location > 0 { range = NSRange(location: selection.location - 1, length: 1) }
        guard range.length == 1, range.location < storage.length,
              let attachment = storage.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment else { return nil }
        return (attachment, range)
    }

    /// The size a picture has of its own.
    func naturalSize(of attachment: NSTextAttachment) -> NSSize? {
        let image = attachment.image ?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0) }
        guard let size = image?.size, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    /// The size a picture is shown at.
    func shownSize(of attachment: NSTextAttachment) -> NSSize? {
        if attachment.bounds.width > 0, attachment.bounds.height > 0 { return attachment.bounds.size }
        return naturalSize(of: attachment)
    }

    /// The width of the page: a picture that is as wide fills a line.
    var pageWidth: CGFloat {
        return max((textView.textContainer?.size.width ?? 480) - 2 * (textView.textContainer?.lineFragmentPadding ?? 5), 100)
    }

    /// Show the selected picture at a share of its own size (1 for its own size). Returns whether there was one.
    @discardableResult
    func scaleSelectedPicture(to scale: CGFloat) -> Bool {
        guard let picture = selectedPicture, let natural = naturalSize(of: picture.attachment) else { return false }
        return resizeSelectedPicture(toWidth: natural.width * scale)
    }

    /// Show the selected picture at a width, keeping its shape. Returns whether there was one.
    @discardableResult
    func resizeSelectedPicture(toWidth width: CGFloat) -> Bool {
        guard let picture = selectedPicture, let natural = naturalSize(of: picture.attachment), let storage = textView.textStorage else { return false }
        let width = min(max(width, 16), 8000)
        let before = picture.attachment.bounds
        let bounds = NSRect(x: 0, y: 0, width: width.rounded(), height: (width * natural.height / natural.width).rounded())
        guard bounds != before else { return true }
        setBounds(bounds, of: picture.attachment, at: picture.range, in: storage)
        return true
    }

    private func setBounds(_ bounds: NSRect, of attachment: NSTextAttachment, at range: NSRange, in storage: NSTextStorage) {
        let before = attachment.bounds
        textView.undoManager?.registerUndo(withTarget: self) { [weak attachment] controller in
            guard let attachment = attachment, let storage = controller.textView.textStorage else { return }
            // (wherever the picture is by then)
            var place: NSRange?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                if value as AnyObject === attachment { place = range; stop.pointee = true }
            }
            if let place = place { controller.setBounds(before, of: attachment, at: place, in: storage) }
        }
        textView.undoManager?.setActionName("Picture Size")
        attachment.bounds = bounds
        NotebookEquation.dress(attachment)
        // the text is laid out again around the picture
        storage.edited(.editedAttributes, range: range, changeInLength: 0)
        textView.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        textView.needsDisplay = true
        saveText()
    }

    /// A size was chosen from the menu of sizes (in the title bar, or the menu of a picture).
    @objc func pictureSizeChosen(_ sender: NSMenuItem) {
        guard let picture = selectedPicture, let shown = shownSize(of: picture.attachment) else { return NSSound.beep() }
        switch sender.tag {
        case NotebookViewController.fitTag: resizeSelectedPicture(toWidth: pageWidth)
        case NotebookViewController.smallerTag: resizeSelectedPicture(toWidth: shown.width / 1.25)
        case NotebookViewController.largerTag: resizeSelectedPicture(toWidth: shown.width * 1.25)
        default: scaleSelectedPicture(to: CGFloat(sender.tag) / 100)
        }
    }

    /// The items of the menu of sizes.
    func pictureSizeItems() -> [NSMenuItem] {
        func item(_ title: String, _ tag: Int, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(pictureSizeChosen(_:)), keyEquivalent: key)
            item.target = self
            item.tag = tag
            return item
        }
        var items = [item("Smaller", NotebookViewController.smallerTag), item("Larger", NotebookViewController.largerTag), NSMenuItem.separator()]
        items += NotebookViewController.pictureScales.map { item($0 == 100 ? "100% (its own size)" : "\($0)%", $0) }
        items += [NSMenuItem.separator(), item("Fit the Width of the Page", NotebookViewController.fitTag)]
        return items
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        showPictureSizeButton()
    }

    /// The button of sizes can be used while a picture is selected: its title is then drawn as
    /// other text is, and dimmed when no picture is.
    func showPictureSizeButton() {
        guard let button = pictureSizeButton else { return }
        let usable = selectedPicture != nil     // (not an equation: that goes by the size of its font)
        button.isEnabled = usable
        if let title = button.menu?.items.first {
            title.attributedTitle = NSAttributedString(string: title.title, attributes: [
                .foregroundColor: usable ? NSColor.plainText : NSColor.disabledControlTextColor,
                .font: button.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        }
    }

    /// The menu of a picture (a right click on it) has its sizes.
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard let storage = view.textStorage, charIndex < storage.length,
              storage.attribute(.attachment, at: charIndex, effectiveRange: nil) is NSTextAttachment else { return menu }
        view.setSelectedRange(NSRange(location: charIndex, length: 1))
        if selectedEquation != nil {
            // (an equation is as large as its text: its size is that of the font)
            let edit = NSMenuItem(title: "Edit Equation\u{2026}", action: #selector(addEquation(_:)), keyEquivalent: "")
            edit.target = self
            menu.insertItem(edit, at: 0)
        } else {
            let sizes = NSMenuItem(title: "Picture Size", action: nil, keyEquivalent: "")
            sizes.submenu = NSMenu(title: "Picture Size")
            pictureSizeItems().forEach { sizes.submenu?.addItem($0) }
            menu.insertItem(sizes, at: 0)
        }
        menu.insertItem(NSMenuItem.separator(), at: 1)
        return menu
    }

    // MARK: - Equations

    /// The equation that is selected, with what it was written as.
    var selectedEquation: (source: NotebookEquation.Source, range: NSRange)? {
        guard let picture = selectedAttachment, let source = NotebookEquation.source(of: picture.attachment) else { return nil }
        return (source, picture.range)
    }

    /// The equations of the notebook are drawn in the colour of its text, light or dark as the
    /// window is. (What is kept in the document is a picture of each, in black, that says what
    /// it was written as.)
    func dressEquations() {
        guard let storage = textView.textStorage else { return }
        // Those that come into the text some other way than by the buttons (pasted, dragged in,
        // brought back by Undo) are found here: until it has its cell, an equation is drawn as
        // the picture that is kept of it, at the size it was first written and not that of its text.
        var changed: [NSRange] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment, NotebookEquation.dress(attachment) { changed.append(range) }
        }
        for range in changed {
            textView.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            textView.layoutManager?.invalidateDisplay(forCharacterRange: range)
        }
    }

    /// Put an equation, written in LaTeX, in the notebook in place of the selection. Returns
    /// what is wrong with it, if it could not be made.
    @discardableResult
    func insertEquation(latex: String, replacing range: NSRange? = nil) -> String? {
        // (the picture that is kept is drawn for the text it is put in)
        var textSize: CGFloat = 13
        if let storage = textView.textStorage, storage.length > 0 {
            let at = min((range ?? textView.selectedRange()).location, storage.length - 1)
            if let font = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont { textSize = font.pointSize }
        }
        let made = NotebookEquation.attachment(latex: latex, fontSize: NotebookEquation.mathSize(forTextOfSize: textSize))
        guard let attachment = made.attachment else { return made.error ?? "The equation could not be drawn." }
        let range = range ?? textView.selectedRange()
        let equation = NSMutableAttributedString(attachment: attachment)
        // (it takes the look of the text it is put in, so that what is typed after it does)
        if let storage = textView.textStorage, storage.length > 0 {
            var attributes = range.location < storage.length ? storage.attributes(at: range.location, effectiveRange: nil)
                                                             : storage.attributes(at: storage.length - 1, effectiveRange: nil)
            attributes[.attachment] = nil
            equation.addAttributes(attributes, range: NSRange(location: 0, length: equation.length))
        } else {
            equation.addAttributes(textView.typingAttributes, range: NSRange(location: 0, length: equation.length))
        }
        guard textView.shouldChangeText(in: range, replacementString: equation.string) else { return "The notebook cannot be changed now." }
        textView.textStorage?.replaceCharacters(in: range, with: equation)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + equation.length, length: 0))
        saveText()
        return nil
    }

    private var equationEditor: EquationEditor?

    /// Ask for an equation (the Add Equation button), or for the one that is selected to be changed.
    @IBAction func addEquation(_ sender: Any?) {
        guard let window = view.window else { return }
        let editing = selectedEquation
        let editor = EquationEditor(latex: editing?.source.latex ?? "", isNew: editing == nil)
        equationEditor = editor
        editor.begin(on: window) { [weak self] latex in
            self?.equationEditor = nil
            guard let self = self, let latex = latex else { return }
            if let problem = self.insertEquation(latex: latex, replacing: editing?.range) {
                let alert = NSAlert()
                alert.messageText = "The equation could not be added."
                alert.informativeText = problem
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    /// A double click on an equation opens it to be changed.
    func textView(_ textView: NSTextView, doubleClickedOn cell: NSTextAttachmentCellProtocol, in cellFrame: NSRect, at charIndex: Int) {
        textView.setSelectedRange(NSRange(location: charIndex, length: 1))
        if selectedEquation != nil { addEquation(nil) }
    }
}

/// An equation of the notebook: LaTeX, drawn by SwiftMath.
enum NotebookEquation {

    struct Source: Equatable {
        var latex: String
        var fontSize: CGFloat
    }

    /// The size an equation is drawn at in text of a size: a little larger, as the letters of
    /// the font of equations are smaller for their size than those of the text.
    static func mathSize(forTextOfSize size: CGFloat) -> CGFloat {
        return min(max(size * 1.2, 6), 400)
    }

    /// What the description of the picture of an equation starts with.
    static let marker = "RevBayes notebook equation, size "

    /// The equation as a drawing (not a grid of points: it is sharp at any size), in a colour;
    /// with how far it reaches below the line of the text. Or what is wrong with the LaTeX.
    static func drawing(latex: String, fontSize: CGFloat, color: NSColor) -> (image: NSImage?, descent: CGFloat, error: String?) {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, 0, "Nothing has been written.") }
        var math = MathImage(latex: trimmed, fontSize: fontSize, textColor: color, labelMode: .display, textAlignment: .left)
        let (error, image, layout) = math.asImage()
        guard let made = image, made.size.width > 0, made.size.height > 0 else {
            return (nil, 0, error?.localizedDescription ?? "The LaTeX could not be read.")
        }
        return (made, layout?.descent ?? 0, nil)
    }

    /// The picture of an equation that is kept in the document: in black, at three points to
    /// the point, and saying in its description what the equation was written as.
    static func pictureData(of image: NSImage, source: Source) -> Data? {
        let scale: CGFloat = 3
        let width = Int((image.size.width * scale).rounded(.up)), height = Int((image.size.height * scale).rounded(.up))
        guard width > 0, height > 0, width < 20000, height < 20000,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = bitmap.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
            kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: "\(marker)\(Double(source.fontSize)): \(source.latex)"],
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// What an equation was written as, read from its picture; nil for a picture that is not an equation.
    static func source(in data: Data) -> Source? {
        // (the picture of an equation is a PNG: anything else, a PDF say, is not looked into)
        guard data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any],
              let description = png[kCGImagePropertyPNGDescription] as? String, description.hasPrefix(marker) else { return nil }
        let rest = description.dropFirst(marker.count)
        guard let colon = rest.range(of: ": "), let size = Double(rest[..<colon.lowerBound]), size > 0 else { return nil }
        return Source(latex: String(rest[colon.upperBound...]), fontSize: CGFloat(size))
    }

    static func source(of attachment: NSTextAttachment) -> Source? {
        guard let data = attachment.fileWrapper?.regularFileContents else { return nil }
        return source(in: data)
    }

    /// An equation to put in the text, or what is wrong with its LaTeX.
    static func attachment(latex: String, fontSize: CGFloat) -> (attachment: NSTextAttachment?, error: String?) {
        let fontSize = min(max(fontSize, 6), 200)
        let source = Source(latex: latex.trimmingCharacters(in: .whitespacesAndNewlines), fontSize: fontSize)
        let made = drawing(latex: source.latex, fontSize: fontSize, color: .black)
        guard let image = made.image else { return (nil, made.error) }
        guard let data = pictureData(of: image, source: source) else { return (nil, "The equation could not be drawn.") }
        let wrapper = FileWrapper(regularFileWithContents: data)
        wrapper.preferredFilename = "equation.png"
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        _ = image
        dress(attachment)
        return (attachment, nil)
    }

    /// Have what is in the text drawn by a cell of the notebook's own: an equation in the
    /// colour of the text and at the size of the text it is in; a picture at the size it was
    /// given. (The cell AppKit gives a picture draws it at its own size, whatever it was given.)
    /// Returns whether the attachment was given such a cell now (false if it had one already).
    @discardableResult
    static func dress(_ attachment: NSTextAttachment) -> Bool {
        // (one that has its cell is left alone, without its picture being read again)
        if attachment.attachmentCell is EquationCell || attachment.attachmentCell is PictureCell { return false }
        if let source = source(of: attachment) {
            // (an equation that was given a size, before it went by its text, goes by its text now)
            if attachment.bounds != .zero { attachment.bounds = .zero }
            let cell = EquationCell(source: source)
            cell.attachment = attachment
            attachment.attachmentCell = cell
            return true
        } else if let data = attachment.fileWrapper?.regularFileContents, let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 {
            let cell = PictureCell(picture: image)
            cell.attachment = attachment
            attachment.attachmentCell = cell
            return true
        }
        return false
    }
}

/// Draws a picture in the text of the notebook at the size it was given there.
final class PictureCell: NSTextAttachmentCell {

    let picture: NSImage

    init(picture: NSImage) {
        self.picture = picture
        super.init(imageCell: picture)
    }

    required init(coder: NSCoder) {
        picture = NSImage()
        super.init(coder: coder)
    }

    override func cellSize() -> NSSize {
        if let bounds = attachment?.bounds, bounds.width > 0, bounds.height > 0 { return bounds.size }
        return picture.size
    }

    override func cellBaselineOffset() -> NSPoint {
        return .zero
    }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect, glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        return NSRect(origin: .zero, size: cellSize())
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        picture.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}

/// Draws an equation in the text of the notebook, in the colour of the text and at the size
/// of the text it is in: a larger font makes a larger equation.
final class EquationCell: NSTextAttachmentCell {

    let source: NotebookEquation.Source
    /// The equation as it was last measured, for a size of text.
    private var measured: (textSize: CGFloat, size: NSSize, descent: CGFloat)?

    init(source: NotebookEquation.Source) {
        self.source = source
        super.init(textCell: "")
    }

    required init(coder: NSCoder) {
        source = NotebookEquation.Source(latex: "", fontSize: 16)
        super.init(coder: coder)
    }

    /// The size of the text an equation is in: that of the font of its place in the text.
    static func textSize(at charIndex: Int, in storage: NSTextStorage?) -> CGFloat {
        guard let storage = storage, charIndex >= 0, charIndex < storage.length,
              let font = storage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont else { return 13 }
        return font.pointSize
    }

    /// How large the equation is in text of a size, and how far it reaches below the line.
    func measure(forTextOfSize textSize: CGFloat) -> (size: NSSize, descent: CGFloat) {
        if let known = measured, known.textSize == textSize { return (known.size, known.descent) }
        let made = NotebookEquation.drawing(latex: source.latex, fontSize: NotebookEquation.mathSize(forTextOfSize: textSize), color: .black)
        let size = made.image?.size ?? NSSize(width: textSize, height: textSize)
        measured = (textSize, size, made.descent)
        return (size, made.descent)
    }

    override func cellSize() -> NSSize {
        return measure(forTextOfSize: measured?.textSize ?? 13).size
    }

    override func cellBaselineOffset() -> NSPoint {
        return NSPoint(x: 0, y: -measure(forTextOfSize: measured?.textSize ?? 13).descent)
    }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect, glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        let made = measure(forTextOfSize: EquationCell.textSize(at: charIndex, in: textContainer.layoutManager?.textStorage))
        // on the line of the text, reaching as far below it as the equation does
        return NSRect(x: 0, y: -made.descent, width: made.size.width, height: made.size.height)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        let size = NotebookEquation.mathSize(forTextOfSize: EquationCell.textSize(at: charIndex, in: layoutManager.textStorage))
        guard let image = NotebookEquation.drawing(latex: source.latex, fontSize: size, color: NSColor.textColor).image else { return }
        image.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        guard let image = NotebookEquation.drawing(latex: source.latex, fontSize: NotebookEquation.mathSize(forTextOfSize: measured?.textSize ?? 13), color: NSColor.textColor).image else { return }
        image.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// The sheet an equation is written in: LaTeX, with the equation shown as it is typed.
final class EquationEditor: NSObject, NSTextViewDelegate {

    private let alert = NSAlert()
    private let sourceView = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 90))
    private let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 460, height: 110))
    private let problemLabel = NSTextField(labelWithString: "")

    init(latex: String, isNew: Bool) {
        super.init()
        alert.messageText = isNew ? "Add an Equation" : "Edit the Equation"
        alert.informativeText = "Write the equation in LaTeX, as in \\frac{a}{b}, x^2, \\sum_{i=1}^{n}, \\alpha. It is shown below as you type. In the notebook it is as large as the text it is in: to make it larger or smaller, select it and change the size of the font. A double click on an equation in the notebook opens it here again."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 122, width: 460, height: 90))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        sourceView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        sourceView.string = latex
        sourceView.isRichText = false
        sourceView.isAutomaticQuoteSubstitutionEnabled = false
        sourceView.isAutomaticDashSubstitutionEnabled = false
        sourceView.isAutomaticTextReplacementEnabled = false
        sourceView.isAutomaticSpellingCorrectionEnabled = false
        sourceView.autoresizingMask = [.width]
        sourceView.delegate = self
        scroll.documentView = sourceView
        preview.frame = NSRect(x: 0, y: 22, width: 460, height: 90)
        preview.imageScaling = .scaleProportionallyDown
        preview.imageFrameStyle = .grayBezel
        problemLabel.frame = NSRect(x: 0, y: 0, width: 460, height: 17)
        problemLabel.textColor = .systemRed
        problemLabel.lineBreakMode = .byTruncatingTail
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 212))
        for view in [scroll, preview, problemLabel] as [NSView] { accessory.addSubview(view) }
        alert.accessoryView = accessory
        alert.addButton(withTitle: isNew ? "Add" : "Change")
        alert.addButton(withTitle: "Cancel")
        showPreview()
    }

    var latex: String { return sourceView.string.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// (the size it is shown at here: in the notebook it is as large as its text)
    let fontSize: CGFloat = 20

    @objc func showPreview() {
        let made = NotebookEquation.drawing(latex: latex, fontSize: fontSize, color: NSColor.textColor)
        preview.image = made.image
        problemLabel.stringValue = made.image == nil && !latex.isEmpty ? (made.error ?? "") : ""
        alert.buttons.first?.isEnabled = made.image != nil
    }

    func textDidChange(_ notification: Notification) {
        showPreview()
    }

    /// Show the sheet; the completion is given the LaTeX, or nil if it was cancelled.
    func begin(on window: NSWindow, completion: @escaping (String?) -> Void) {
        alert.beginSheetModal(for: window) { [self] response in
            completion(response == .alertFirstButtonReturn ? latex : nil)
        }
        alert.window.makeFirstResponder(sourceView)
    }
}
