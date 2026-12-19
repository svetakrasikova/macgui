//
//  ToolObject.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/11/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ToolObject: NSObject, NSCoding {
    
    @objc dynamic var frameOnCanvas: NSRect
    var name: String
    var descriptiveName: String {
        return getDescriptiveNameString(name: name)
    }
    unowned let analysis: Analysis
    /// The analysis, if it is still there. A tool can outlive its analysis for a moment (a view of
    /// it is still about when the document has gone): asking `analysis` then would stop the program.
    private(set) weak var analysisIfStillThere: Analysis?
    weak var delegate: ToolObjectDelegate?
    
    enum Key: String {
        case name, frameOnCanvas, descriptiveName, analysis
    }
    
    init(name: String, frameOnCanvas: NSRect, analysis: Analysis) {
        self.name = name
        self.frameOnCanvas = frameOnCanvas
        self.analysis = analysis
        self.analysisIfStillThere = analysis
    }
    
    func encode(with aCoder: NSCoder) {
        aCoder.encode(name, forKey: Key.name.rawValue)
        aCoder.encode(frameOnCanvas, forKey: Key.frameOnCanvas.rawValue)
        aCoder.encode(analysis, forKey: Key.analysis.rawValue)
    }
    
    required init?(coder aDecoder: NSCoder) {
        analysis = aDecoder.decodeObject(forKey: Key.analysis.rawValue) as! Analysis
        analysisIfStillThere = analysis
        frameOnCanvas = aDecoder.decodeRect(forKey: Key.frameOnCanvas.rawValue)
        name = aDecoder.decodeObject(forKey: Key.name.rawValue) as! String
    }
}


protocol ToolObjectDelegate: AnyObject {
    func startProgressIndicator()
    func endProgressIndicator()
    /// How far the tool has got with its work, from 0 to 1, or nil when it is not working.
    func showProgress(_ fraction: Double?)
    /// The same, for a chain: whether what it has got on with is its burn-in (shown in another color).
    func showProgress(_ fraction: Double?, burnin: Bool)
    /// The same, with what the tool tip of the bar says (nil for the percentage done).
    func showProgress(_ fraction: Double?, burnin: Bool, note: String?)
}

extension ToolObjectDelegate {
    func showProgress(_ fraction: Double?) {}
    func showProgress(_ fraction: Double?, burnin: Bool) { showProgress(fraction) }
    func showProgress(_ fraction: Double?, burnin: Bool, note: String?) { showProgress(fraction, burnin: burnin) }
}



