//
//  NotebookViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/30/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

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
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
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
    }
    
    /// Keep what is in the editor on the analysis, so that it is saved with the document.
    @objc func saveText() {
        guard hasLoaded, let storage = textView.textStorage else { return }
        analysis?.setNotebookContents(storage)
    }
    
    func textDidChange(_ notification: Notification) {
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
        let picture = NSAttributedString(attachment: attachment)
        let range = textView.selectedRange()
        guard textView.shouldChangeText(in: range, replacementString: picture.string) else { return false }
        textView.textStorage?.replaceCharacters(in: range, with: picture)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + picture.length, length: 0))
        saveText()
        return true
    }
}
