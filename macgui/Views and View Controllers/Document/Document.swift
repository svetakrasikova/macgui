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
        NotificationCenter.default.addObserver(self, selector: #selector(didUpdateDocument(notification:)), name: .didUpdateDocument, object: nil)
    }
    
    override class var autosavesInPlace: Bool {
        return true
    }
    
    @objc func didUpdateDocument(notification: Notification) {
        guard !isNamingAnalysis else { return }
        self.updateChangeCount(.changeDone)
    }
    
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
    }
    
    // MARK: - Reading and writing
    
    override func data(ofType typeName: String) throws -> Data {
        if let dataSource = self.dataSource {
            return NSKeyedArchiver.archivedData(withRootObject: dataSource)
        } else {
            throw NSError(domain: "Document", code: 0, userInfo: nil)
        }
    }
    
    override func read(from data: Data, ofType typeName: String) throws {
        
        if let dataSource = NSKeyedUnarchiver.unarchiveObject(with: data) as? DataSource {
            // a document is one analysis
            if dataSource.analyses.count > 1 {
                dataSource.analyses = [dataSource.analyses[0]]
            }
            self.dataSource = dataSource
            nameAnalysisAfterDocument()
        } else {
            throw NSError(domain: "Document", code: 0, userInfo: nil)
        }
    }
    
}
