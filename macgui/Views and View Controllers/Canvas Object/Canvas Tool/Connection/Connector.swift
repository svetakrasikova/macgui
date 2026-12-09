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

    /// The inlets or outlets of a tool for trees to be checked, as they are now: a tool saved
    /// when they had the color of those for parameters (gray) is given them in their own.
    static func withTreeDiagnosis(_ connectors: [Connector]) -> [Connector] {
        for connector in connectors where connector.type == .diagnosis { connector.type = .treeDiagnosis }
        return connectors
    }

    /// What goes through a connector of a type, in a few words, and the name of its color.
    static func describe(type: ConnectorType) -> (carries: String, color: String) {
        switch type {
        case .alignedData: return ("aligned data", "green")
        case .unalignedData: return ("unaligned sequences", "blue")
        case .treedata: return ("trees", "red")
        case .paupDistances: return ("a distance matrix", "yellow")
        case .treeDistances: return ("the distances between trees", "olive")
        case .paupSession: return ("the criterion and its settings, with the trees and the estimates PAUP* holds", "indigo")
        case .purple: return ("the model", "purple")
        case .magenta: return ("sampled parameters", "magenta")
        case .orange: return ("sampled trees, to sum up", "orange")
        case .readnumbers: return ("tables of numbers", "cyan")
        case .numberSummary: return ("sampled parameters, to sum up", "brown")
        case .taxa: return ("taxa and their ages", "teal")
        case .diagnosis: return ("sampled parameters, to check for convergence", "gray")
        case .treeDiagnosis: return ("sampled trees, to check for convergence", "maroon")
        case .modelParameter: return ("a variable of the model", "black")
        case .generic: return ("anything", "clear")
        }
    }

    /// What is shown when the mouse rests on an inlet or outlet of a tool: which it is, what it
    /// carries, and what it goes with (an arrow joins an outlet to an inlet of the same color).
    static func toolTip(type: ConnectorType, isOutlet: Bool) -> String {
        let (carries, color) = describe(type: type)
        return isOutlet
            ? "Outlet: \(carries)\nDrag from here to a \(color) inlet of another tool."
            : "Inlet: \(carries)\nDrag an arrow here from a \(color) outlet of another tool."
    }

    static func getColor(type: ConnectorType) -> NSColor {
        switch type {
        case .alignedData: return NSColor.green
        case .unalignedData: return NSColor.blue
        case .orange: return NSColor.orange
        case .treedata: return NSColor.red
        case .paupDistances: return NSColor.systemYellow
        case .treeDistances: return NSColor(calibratedRed: 0.55, green: 0.55, blue: 0.05, alpha: 1)
        case .paupSession: return NSColor.systemIndigo
        case .magenta: return NSColor.magenta
        case .purple: return NSColor.purple
        case .modelParameter: return NSColor.black
        case .readnumbers: return Color.cyan.rawValue
        case .numberSummary: return NSColor.brown
        case .taxa: return NSColor.systemTeal
        case .diagnosis: return NSColor.darkGray
        case .treeDiagnosis: return NSColor(calibratedRed: 0.50, green: 0.0, blue: 0.15, alpha: 1)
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
    /// From a Number Set tool (or the tool that summarizes it) to a Number Set Diagnostic Tool.
    case diagnosis = "gray"
    /// From a Tree Set tool (or the tool that summarizes it) to a Tree Set Diagnostic Tool.
    case treeDiagnosis
    /// From a PAUP* Tool to the PAUP* Tool that goes on in the same session of PAUP*: the
    /// criterion, and the trees and the estimates PAUP* holds in memory, are still there for it.
    /// (It is saved by the name of the color it had when it also carried the distances.)
    case paupSession = "yellow"
    /// From a Distance Matrix tool to a tool that works on distances: the distance matrix.
    case paupDistances = "distances"
    /// From a Compare Trees tool to an MDS Tool: the distances between the trees.
    case treeDistances
    case generic = "clear"
}

enum ConnectionError: Error {
    case noData
    case noAlignedData
    case noUnalignedData
    case typeError
}
