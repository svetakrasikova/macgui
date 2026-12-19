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

    /// A locked analysis cannot be run, and its tools cannot be added, deleted, joined or
    /// unjoined: its results go with what is on the workspace. It is saved with the document.
    /// (It guards against a mistake: anyone can unlock it.)
    @objc dynamic var isLocked = false {
        didSet {
            guard isLocked != oldValue else { return }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
            NotificationCenter.default.post(name: .analysisLockDidChange, object: self)
        }
    }

    static let lockedNote = "This analysis is locked. Unlock it to run it or to change it."

    /// Whether the analysis can be changed. If it is locked, the window is told, so that it can say why not.
    func allowsChange() -> Bool {
        if isLocked { NotificationCenter.default.post(name: .analysisLockRefusedChange, object: self) }
        return !isLocked
    }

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
            // each picture at the size it was given in the notebook
            var index = 0
            contents.enumerateAttribute(.attachment, in: NSRange(location: 0, length: contents.length)) { value, _, _ in
                guard let attachment = value as? NSTextAttachment else { return }
                if index < notebookPictureSizes.count, notebookPictureSizes[index].count >= 2, notebookPictureSizes[index][0] > 0, notebookPictureSizes[index][1] > 0 {
                    let size = notebookPictureSizes[index]
                    attachment.bounds = NSRect(x: 0, y: size.count > 2 ? size[2] : 0, width: size[0], height: size[1])
                }
                index += 1
            }
            return contents
        }
        return NSAttributedString(string: notes ?? "", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.textColor])
    }
    
    /// The size each picture of the notebook is shown at (its width and height, and how far it
    /// sits above the line of the text if it does not sit on it), in the order of the pictures;
    /// nothing for a picture that is shown at its own size. They are kept
    /// beside the notebook, whose RTFD data do not hold them.
    /// Where the window of the analysis was on the screen, and how large, when the document was
    /// last saved: the window is shown so again when the document is opened. Nil if never saved with one.
    var windowFrame: NSRect?

    var notebookPictureSizes: [[Double]] = [] {
        didSet { if notebookPictureSizes != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    func setNotebookContents(_ contents: NSAttributedString) {
        var sizes: [[Double]] = []
        contents.enumerateAttribute(.attachment, in: NSRange(location: 0, length: contents.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            sizes.append(attachment.bounds.width > 0 && attachment.bounds.height > 0 ? [Double(attachment.bounds.width), Double(attachment.bounds.height)] + (attachment.bounds.origin.y != 0 ? [Double(attachment.bounds.origin.y)] : []) : [])
        }
        notebookPictureSizes = sizes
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
        isLocked = aDecoder.containsValue(forKey: "isLocked") && aDecoder.decodeBool(forKey: "isLocked")
        // The arrows that carry trees to be checked were gray once, as those for parameters are.
        // One between a tool of trees and a tool that checks trees is given its own color. A
        // sky blue circle arrow could also join a tool of trees to a tool that checks parameters (or the
        // other way about), which checks nothing: such an arrow is removed.
        arrows.removeAll { arrow in
            guard arrow.type == .diagnosis else { return false }
            let fromTrees = arrow.from is TreeSet || arrow.from is TreeSetSummary
            let toTrees = arrow.to is TreeSetDiagnose
            if fromTrees && toTrees {
                arrow.type = .treeDiagnosis
                return false
            }
            guard fromTrees || toTrees else { return false }
            arrow.from.outlets.first { $0.isConnected && ($0.type == .diagnosis || $0.type == .treeDiagnosis) }?.isConnected = false
            arrow.to.inlets.first { $0.isConnected && ($0.type == .diagnosis || $0.type == .treeDiagnosis) }?.isConnected = false
            return true
        }
        notes = aDecoder.decodeObject(forKey: Key.notes.rawValue) as? String
        notebook = aDecoder.decodeObject(forKey: Key.notebook.rawValue) as? Data
        notebookPictureSizes = aDecoder.decodeObject(forKey: "notebookPictureSizes") as? [[Double]] ?? []
        if let frame = aDecoder.decodeObject(forKey: "windowFrame") as? String { windowFrame = NSRectFromString(frame) }
    }
    
    func encode(with aCoder: NSCoder) {
        if let frame = windowFrame { aCoder.encode(NSStringFromRect(frame), forKey: "windowFrame") }
        aCoder.encode(name, forKey: Key.name.rawValue)
        aCoder.encode(tools, forKey: Key.tools.rawValue)
        aCoder.encode(arrows, forKey: Key.arrows.rawValue)
        if isLocked { aCoder.encode(true, forKey: "isLocked") }
        if let notes = notes {
            aCoder.encode(notes, forKey: Key.notes.rawValue)
        }
        if let notebook = notebook {
            aCoder.encode(notebook, forKey: Key.notebook.rawValue)
        }
        if !notebookPictureSizes.isEmpty { aCoder.encode(notebookPictureSizes, forKey: "notebookPictureSizes") }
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
        copy.notebookPictureSizes = notebookPictureSizes
        return copy
    }

}


