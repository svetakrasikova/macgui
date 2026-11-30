//
//  File.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/11/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Foundation
import Cocoa

class Connector: NSObject, NSCoding {
    
    var type: ConnectorType
    var isConnected: Bool = false
    
    enum Key: String {
        case type, isConnected
    }
    
    init(type: ConnectorType) {
        self.type = type
    }
    
    func encode(with aCoder: NSCoder) {
        aCoder.encode(type.rawValue, forKey: Key.type.rawValue)
        aCoder.encode(isConnected, forKey: Key.isConnected.rawValue)
    }
    
    required init?(coder aDecoder: NSCoder) {
        type = ConnectorType(rawValue: aDecoder.decodeObject(forKey: Key.type.rawValue) as! String) ?? .generic
        isConnected = aDecoder.decodeBool(forKey: Key.isConnected.rawValue)
    }

    static func getColor(type: ConnectorType) -> NSColor {
        switch type {
        case .alignedData: return NSColor.green
        case .unalignedData: return NSColor.blue
        case .orange: return NSColor.orange
        case .treedata: return NSColor.red
        case .magenta: return NSColor.magenta
        case .purple: return NSColor.purple
        case .modelParameter: return NSColor.black
        case .readnumbers: return Color.cyan.rawValue
        case .numberSummary: return NSColor.brown
        case .taxa: return NSColor.systemTeal
        case .diagnosis: return NSColor.darkGray
        case .generic: return NSColor.clear
        }
    }
    
}

enum ConnectorType: String {
    case treedata
    case orange
    case magenta
    case purple
    case alignedData = "green"
    case unalignedData = "blue"
    case modelParameter = "black"
    case readnumbers = "cyan"
    /// From a Number Set tool to the tool that summarizes its samples.
    case numberSummary = "brown"
    /// From a Read Taxa tool to the Model Tool: the taxa of the analysis, with their ages.
    case taxa = "teal"
    /// From a Number Set or Tree Set tool (or the tool that summarizes it) to a Diagnose tool.
    case diagnosis = "gray"
    case generic = "clear"
}

enum ConnectionError: Error {
    case noData
    case noAlignedData
    case noUnalignedData
    case typeError
}
