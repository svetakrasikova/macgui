//
//  Analysis.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/14/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Analysis: NSObject, NSCoding, NSCopying {

    
    enum Key: String {
        case name, tools, arrows, notes, notebook
    }
    @objc dynamic var name: String = "" {
        didSet{
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    @objc dynamic var tools: [ToolObject] = [] {
        didSet{
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    @objc dynamic var arrows: [Connection] = []

    /// The text of the notebook, without its formatting and pictures.
    var notes: String? {
        didSet {
             NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    /// The notebook of the analysis: formatted text with pictures, as RTFD data.
    var notebook: Data? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    /// The contents of the notebook. A notebook written before pictures and
    /// formatting were kept is read from its plain text.
    var notebookContents: NSAttributedString {
        if let data = notebook, let contents = NSAttributedString(rtfd: data, documentAttributes: nil) {
            return contents
        }
        return NSAttributedString(string: notes ?? "", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.textColor])
    }
    
    func setNotebookContents(_ contents: NSAttributedString) {
        let data = contents.rtfd(from: NSRange(location: 0, length: contents.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        if data != notebook {
            notebook = data
        }
        if contents.string != (notes ?? "") {
            notes = contents.string
        }
    }
    
    override init(){
        super.init()
    }
    
    init(name: String){
        self.name = name
        super.init()
    }
    
    required init?(coder aDecoder: NSCoder) {
        name = aDecoder.decodeObject(forKey: Key.name.rawValue) as! String
        tools = aDecoder.decodeObject(forKey: Key.tools.rawValue) as! [ToolObject]
        arrows = aDecoder.decodeObject(forKey: Key.arrows.rawValue) as! [Connection]
        notes = aDecoder.decodeObject(forKey: Key.notes.rawValue) as? String
        notebook = aDecoder.decodeObject(forKey: Key.notebook.rawValue) as? Data
    }
    
    func encode(with aCoder: NSCoder) {
        aCoder.encode(name, forKey: Key.name.rawValue)
        aCoder.encode(tools, forKey: Key.tools.rawValue)
        aCoder.encode(arrows, forKey: Key.arrows.rawValue)
        if let notes = notes {
            aCoder.encode(notes, forKey: Key.notes.rawValue)
        }
        if let notebook = notebook {
            aCoder.encode(notebook, forKey: Key.notebook.rawValue)
        }
    }
    
    func isEmpty() -> Bool {
        return arrows.isEmpty && tools.isEmpty
    }
    
    
    func copy(with zone: NSZone? = nil) -> Any {
        let copy = Analysis()
        copy.tools = tools
        copy.arrows = arrows
        copy.notes = notes
        copy.notebook = notebook
        return copy
    }

}


