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

    // MARK: - What a connector looks like
    //
    // The color of a connector says what goes through it: an alignment, trees, sampled
    // parameters, the model. Its shape says what that is for: a triangle passes it on, a square
    // gives it to be summed up, a circle gives it to be checked for convergence, and a diamond
    // is for distances made of it. A star is what one PAUP* Tool hands to the next in a session
    // of PAUP*: a distance matrix (green), the criterion (pink), the trees PAUP* holds (vermilion). There are too many kinds of connector for each to have a
    // color that people who do not see every color can tell from the others, so there are
    // seven colors (those of Okabe and Ito, made to be told apart by them) and five shapes.
    // Black, the eighth of their colors, is for stochastic mappings: a triangle from the MCMC
    // Tool, a square to the tool that sums them up. (An arrow of the graph of a model is black
    // too, but that is not on the workspace.) The one square that is not to be summed up is the
    // blue one of sampled alignments: no color has a triangle left for them.
    // An outlet is joined to an inlet of the same color and the same shape.

    /// The shapes of a connector.
    enum Shape: String {
        case triangle, square, circle, diamond, star
    }

    /// What goes through a connector of a type, in a few words; the name of its color; and its shape.
    static func describe(type: ConnectorType) -> (carries: String, color: String, shape: Shape) {
        switch type {
        case .alignedData: return ("aligned data", "green", .triangle)
        case .unalignedData: return ("unaligned sequences", "blue", .triangle)
        case .treedata: return ("trees", "vermilion", .triangle)
        case .paupDistances: return ("a distance matrix", "green", .star)
        case .treeDistances: return ("the distances between trees", "vermilion", .diamond)
        case .alignmentDistances: return ("the distances between sampled alignments", "green", .diamond)
        case .paupSession: return ("the trees and the estimates PAUP* holds", "vermilion", .star)
        case .paupCriterion: return ("the criterion and its settings", "pink", .star)
        case .purple: return ("the model", "pink", .triangle)
        case .magenta: return ("sampled parameters", "sky blue", .triangle)
        case .histories: return ("stochastic mappings of alignments", "black", .triangle)
        case .sampledAlignments: return ("sampled alignments", "blue", .square)
        case .historySummary: return ("stochastic mappings, to sum up", "black", .square)
        case .alignmentSummary: return ("sampled alignments, to sum up", "green", .square)
        case .orange: return ("sampled trees, to sum up", "vermilion", .square)
        case .readnumbers: return ("tables of numbers", "yellow", .triangle)
        case .numberSummary: return ("sampled parameters, to sum up", "sky blue", .square)
        case .taxa: return ("taxa and their ages", "orange", .triangle)
        case .diagnosis: return ("sampled parameters, to check for convergence", "sky blue", .circle)
        case .treeDiagnosis: return ("sampled trees, to check for convergence", "vermilion", .circle)
        case .modelParameter: return ("a variable of the model", "black", .triangle)
        case .generic: return ("anything", "clear", .triangle)
        }
    }

    /// The key to the connectors, as the bar above the workspace shows it: each kind a tool
    /// of the workspace can have, with what it means.
    static let key: [(type: ConnectorType, meaning: String)] = [
        (.alignedData, "Alignment (character matrix)"),
        (.unalignedData, "Unaligned sequences"),
        (.paupDistances, "Distance matrix"),
        (.treedata, "Tree(s)"),
        (.orange, "Set of trees to be summarized"),
        (.treeDiagnosis, "Sample of trees to be checked for convergence"),
        (.treeDistances, "Distance matrix of tree-to-tree distances"),
        (.alignmentDistances, "Distance matrix of alignment-to-alignment distances"),
        (.purple, "Model"),
        (.paupCriterion, "Criterion and settings"),
        (.paupSession, "Trees held by PAUP*"),
        (.magenta, "Set of parameter values"),
        (.numberSummary, "Set of parameter values to be summarized"),
        (.diagnosis, "Set of parameter values to be checked for convergence"),
        (.histories, "Stochastic mappings of alignments (insertions, deletions, substitutions)"),
        (.historySummary, "Stochastic mappings to be summarized"),
        (.sampledAlignments, "Sampled alignments"),
        (.alignmentSummary, "Sampled alignments to be summarized"),
        (.readnumbers, "Tables of numbers read by the Read Numbers Tool"),
        (.taxa, "Taxa and their ages"),
    ]

    /// What each shape is for, as the key says it.
    static let shapeKey: [(shape: Shape, meaning: String)] = [
        (.triangle, "Input"),
        (.square, "Summarize"),
        (.circle, "Check convergence"),
        (.diamond, "Distances"),
        (.star, "Between PAUP* tools"),
    ]

    /// What a connector of a type is called where one is named: its color and its shape ("green triangle").
    static func mark(of type: ConnectorType) -> String {
        let (_, color, shape) = describe(type: type)
        return color + " " + shape.rawValue
    }

    /// What is shown when the mouse rests on an inlet or outlet of a tool: which it is, what it
    /// carries, and what it goes with (an arrow joins an outlet to an inlet of the same color and shape).
    static func toolTip(type: ConnectorType, isOutlet: Bool, isTaken: Bool = false) -> String {
        let carries = describe(type: type).carries, mark = Connector.mark(of: type)
        if isTaken {
            return (isOutlet ? "Outlet" : "Inlet") + ": \(carries)\nAn arrow is joined to it. To join another tool, remove the arrow first."
        }
        return isOutlet
            ? "Outlet: \(carries)\nDrag from here to a \(mark) inlet of another tool."
            : "Inlet: \(carries)\nDrag an arrow here from \(mark.hasPrefix("o") ? "an" : "a") \(mark) outlet of another tool."
    }

    /// The colors of the connectors and of the arrows: those of Okabe and Ito.
    static let green = NSColor(srgbRed: 0.0, green: 158.0 / 255, blue: 115.0 / 255, alpha: 1)
    static let blue = NSColor(srgbRed: 0.0, green: 114.0 / 255, blue: 178.0 / 255, alpha: 1)
    static let vermilion = NSColor(srgbRed: 213.0 / 255, green: 94.0 / 255, blue: 0.0, alpha: 1)
    static let pink = NSColor(srgbRed: 204.0 / 255, green: 121.0 / 255, blue: 167.0 / 255, alpha: 1)
    static let skyBlue = NSColor(srgbRed: 86.0 / 255, green: 180.0 / 255, blue: 233.0 / 255, alpha: 1)
    static let yellow = NSColor(srgbRed: 240.0 / 255, green: 228.0 / 255, blue: 66.0 / 255, alpha: 1)
    static let orange = NSColor(srgbRed: 230.0 / 255, green: 159.0 / 255, blue: 0.0, alpha: 1)

    static func getColor(type: ConnectorType) -> NSColor {
        switch describe(type: type).color {
        case "green": return green
        case "blue": return blue
        case "vermilion": return vermilion
        case "pink": return pink
        case "sky blue": return skyBlue
        case "yellow": return yellow
        case "orange": return orange
        case "black": return NSColor.black
        default: return NSColor.clear
        }
    }

    /// The outline of a connector of a shape, in a rectangle. (A triangle points to the right.)
    static func path(of shape: Shape, in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case .triangle:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.closeSubpath()
        case .square:
            path.addRect(rect.insetBy(dx: rect.width * 0.08, dy: rect.height * 0.08))
        case .circle:
            path.addEllipse(in: rect)
        case .star:
            // five points, the first straight up where y goes up (as it does where connectors are drawn)
            let outer = min(rect.width, rect.height) / 2, inner = outer * 0.42
            for i in 0..<10 {
                let angle = CGFloat(i) * .pi / 5 + .pi / 2, radius = i % 2 == 0 ? outer : inner
                let point = CGPoint(x: rect.midX + radius * cos(angle), y: rect.midY + radius * sin(angle))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        case .diamond:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
        }
        return path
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
    /// From a PAUP* Tool that works on trees to the PAUP* Tool that goes on in the same session
    /// of PAUP*: the trees and the estimates PAUP* holds in memory are still there for it.
    /// (It is saved by the name of the color it had when it also carried the distances.)
    case paupSession = "yellow"
    /// From a Criterion tool of PAUP* to the tool that searches for or evaluates trees by it.
    case paupCriterion
    /// From a Distance Matrix tool to a tool that works on distances: the distance matrix.
    case paupDistances = "distances"
    /// From a Compare Trees tool to an MDS Tool: the distances between the trees.
    case treeDistances
    case alignmentDistances
    /// From an MCMC Tool to a History Set tool: the histories sampled for the alignments of the model.
    case histories
    /// From an MCMC Tool to an Alignment Set tool: the alignments sampled for the alignment variables of the model.
    case sampledAlignments
    /// From a History Set tool (the Stochastic Mapping Tool) to the tool that summarizes its mappings.
    case historySummary
    /// From an Alignment Set tool to the tool that summarizes its alignments.
    case alignmentSummary
    case generic = "clear"
}

extension ConnectorType {
    /// Whether an arrow of this type says which PAUP* Tool another goes on from, in a session.
    var joinsPaupSession: Bool { return self == .paupSession || self == .paupCriterion }
}

enum ConnectionError: Error {
    case noData
    case noAlignedData
    case noUnalignedData
    case typeError
}
