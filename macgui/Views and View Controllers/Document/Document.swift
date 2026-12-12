//
//  Document.swift
//  test-document-based
//
//  Created by Svetlana Krasikova on 9/20/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// A document is one analysis, shown in one window and named after its file.
///
/// The file holds a list of analyses, as it did when a window could show
/// several. A document writes a list of one, and reads the first of a list.
class Document: NSDocument {
    
    @objc dynamic var dataSource: DataSource? = DataSource()
    
    /// Set while the document changes its own analysis's name, which is not an edit by the user.
    private var isNamingAnalysis = false
    
    override init() {
        super.init()
        Document.all.add(self)
        NotificationCenter.default.addObserver(self, selector: #selector(didUpdateDocument(notification:)), name: .didUpdateDocument, object: nil)
    }
    
    override class var autosavesInPlace: Bool {
        return true
    }
    
    /// How many documents are being read from their files just now. Reading
    /// one sets a great many values, none of which is an edit.
    private static var documentsBeingRead = 0

    @objc func didUpdateDocument(notification: Notification) {
        guard !isNamingAnalysis, Document.documentsBeingRead == 0 else { return }
        guard concerns(notification.object) else { return }
        self.updateChangeCount(.changeDone)
    }

    /// Whether something is part of this document: its analysis, one of its
    /// tools, or a variable or plate of one of its models. Only what is
    /// compared is looked at; nothing of the thing itself is touched.
    func holds(_ object: AnyObject) -> Bool {
        guard let source = dataSource else { return false }
        if object === source { return true }
        for analysis in source.analyses {
            if object === analysis { return true }
            for tool in analysis.tools {
                if object === tool { return true }
                if let model = tool as? Model {
                    if model.nodes.contains(where: { $0 === object }) || model.plates.contains(where: { $0 === object }) { return true }
                }
            }
        }
        return false
    }

    /// Whether a change that was announced is a change to this document.
    /// Most changes say what was changed; that is in one document, and only
    /// that document is changed. A change that does not say, or to something
    /// no open document holds yet (a tool that is being put on the canvas),
    /// is taken to be to the document the user is working in.
    private func concerns(_ changed: Any?) -> Bool {
        // every document there is, including one that is being opened and is
        // not yet among the documents the application lists
        let documents = Document.all.allObjects
        if let object = changed as AnyObject?, !(changed is NSNull) {
            if holds(object) {
                Document.lastWorkedIn = self
                return true
            }
            if documents.contains(where: { $0 !== self && $0.holds(object) }) { return false }
        }
        guard documents.filter({ $0 !== self }).isEmpty == false else { return true }
        // the document whose window is in front; or, with a window of a tool in
        // front (which is no document's window), the one last worked in
        if let current = NSDocumentController.shared.currentDocument as? Document {
            Document.lastWorkedIn = current
            return current === self
        }
        if let last = Document.lastWorkedIn, documents.contains(where: { $0 === last }) || last === self {
            return last === self
        }
        return true
    }

    /// The documents that exist, whether or not the application lists them yet.
    private static let all = NSHashTable<Document>.weakObjects()

    /// The document in which a change was last known to be made.
    private static weak var lastWorkedIn: Document?
    
    // MARK: - The analysis
    
    /// The analysis of the document.
    var analysis: Analysis {
        let source: DataSource
        if let present = dataSource {
            source = present
        } else {
            source = DataSource()
            dataSource = source
        }
        if source.analyses.isEmpty {
            isNamingAnalysis = true
            source.analyses = [Analysis(name: analysisName)]
            isNamingAnalysis = false
        }
        return source.analyses[0]
    }
    
    /// The name of the analysis: that of the document, without the extension of its file.
    var analysisName: String {
        let name = (displayName ?? "") as NSString
        return name.pathExtension.lowercased() == "revgui" ? name.deletingPathExtension : (name as String)
    }
    
    /// The analysis is called what its document is called.
    func nameAnalysisAfterDocument() {
        guard let first = dataSource?.analyses.first else { return }
        let name = analysisName
        guard !name.isEmpty, first.name != name else { return }
        isNamingAnalysis = true
        first.name = name
        isNamingAnalysis = false
    }
    
    override var fileURL: URL? {
        didSet { nameAnalysisAfterDocument() }
    }
    
    override func makeWindowControllers() {
        // Returns the Storyboard that contains your Document window.
        nameAnalysisAfterDocument()
        let storyboard = NSStoryboard(name: NSStoryboard.Name("Main"), bundle: nil)
        let windowController = storyboard.instantiateController(withIdentifier: NSStoryboard.SceneIdentifier("Document Window Controller")) as! NSWindowController
        self.addWindowController(windowController)
        // a document that was saved is shown in a window of the size it had, where it was
        if let saved = dataSource?.analyses.first?.windowFrame, let window = windowController.window {
            windowController.shouldCascadeWindows = false
            window.setFrame(Document.fitted(saved, to: NSScreen.screens.map { $0.visibleFrame }), display: false)
        }
    }

    /// A frame a window had, made to fit on the screens there are now: on the screen it was
    /// mostly on, if that is still there, and on the first if not; no larger than that screen,
    /// and moved no more than is needed to be wholly on it.
    static func fitted(_ frame: NSRect, to screens: [NSRect]) -> NSRect {
        guard frame.width >= 100, frame.height >= 100, !screens.isEmpty else { return frame }
        func shared(_ screen: NSRect) -> CGFloat { let both = screen.intersection(frame); return both.isNull ? 0 : both.width * both.height }
        let screen = screens.max { shared($0) < shared($1) }.flatMap { shared($0) > 0 ? $0 : nil } ?? screens[0]
        var fitted = frame
        fitted.size.width = min(frame.width, screen.width)
        fitted.size.height = min(frame.height, screen.height)
        fitted.origin.x = min(max(frame.minX, screen.minX), screen.maxX - fitted.width)
        // (the top of a window stays where it was when its height is cut)
        fitted.origin.y = min(max(frame.maxY - fitted.height, screen.minY), screen.maxY - fitted.height)
        return fitted
    }
    
    // MARK: - Reading and writing
    
    override func data(ofType typeName: String) throws -> Data {
        if let dataSource = self.dataSource {
            // (where its window is, and how large: saved with the analysis)
            if let frame = windowControllers.first(where: { $0 is MainWindowController })?.window?.frame { dataSource.analyses.first?.windowFrame = frame }
            return NSKeyedArchiver.archivedData(withRootObject: dataSource)
        } else {
            throw NSError(domain: "Document", code: 0, userInfo: nil)
        }
    }
    
    override func read(from data: Data, ofType typeName: String) throws {
        
        Document.documentsBeingRead += 1
        defer { Document.documentsBeingRead -= 1 }
        if let dataSource = NSKeyedUnarchiver.unarchiveObject(with: data) as? DataSource {
            // a document is one analysis
            if dataSource.analyses.count > 1 {
                dataSource.analyses = [dataSource.analyses[0]]
            }
            self.dataSource = dataSource
            nameAnalysisAfterDocument()
            // a PAUP* Tool that set the criterion and searched is made into two tools
            for analysis in dataSource.analyses { analysis.dividePaupToolsOfAnOlderDocument() }
            // A tool brings itself up to date when the workspace first asks whether it is ready
            // (an MCMC Tool lists the moves of its model then). That is done here, while the
            // document is being read, so that it is not taken for an edit: a document that was
            // only opened closes without a question about saving it.
            for analysis in dataSource.analyses {
                for tool in analysis.tools { _ = tool.unresolvedReasons }
            }
        } else {
            throw NSError(domain: "Document", code: 0, userInfo: nil)
        }
    }
    
}
