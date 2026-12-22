//
//  Connectable.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/9/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa


class Connectable: ToolObject {
    
    var inlets: [Connector] = []
    var outlets: [Connector] = []
    
    enum Key: String {
        case inlets = "inlets"
        case outlets = "outlets"
    }
    
    override init(name: String, frameOnCanvas: NSRect, analysis: Analysis){
        super.init(name: name, frameOnCanvas: frameOnCanvas, analysis: analysis)
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(inlets, forKey: Key.inlets.rawValue)
        coder.encode(outlets, forKey: Key.outlets.rawValue)
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        inlets = aDecoder.decodeObject(forKey: Key.inlets.rawValue) as! [Connector]
        outlets = aDecoder.decodeObject(forKey: Key.outlets.rawValue) as! [Connector]
        // (a tool saved before an outlet could be joined to several tools)
        for type in Connectable.sharedOutletTypes { keepOneFreeOutlet(of: type) }
        for type in sharedInletTypes { keepOneFreeInlet(of: type) }
    }

    /// What can be given to several tools at once: an alignment, and a distance matrix. A tool
    /// that gives one always has a free outlet for it, so that another tool can be joined.
    static let sharedOutletTypes: [ConnectorType] = [.alignedData, .paupDistances, .treeDistances, .alignmentSummary, .alignmentDistances]

    /// Keep one outlet of the type free, and no more than one: a new one is added when the
    /// last is taken, and one is removed when an arrow is.
    func keepOneFreeOutlet(of type: ConnectorType) {
        guard Connectable.sharedOutletTypes.contains(type), let last = outlets.lastIndex(where: { $0.type == type }) else { return }
        let free = outlets.filter { $0.type == type && !$0.isConnected }
        if free.isEmpty {
            outlets.insert(Connector(type: type), at: last + 1)
        } else if free.count > 1 {
            let surplus = free.dropFirst()
            outlets.removeAll { connector in surplus.contains { $0 === connector } }
        }
    }

    /// What the tool takes from several tools at once: a Model Tool and a Concatenate Tool
    /// take the alignments of every tool that is connected to them. Such a tool always has a
    /// free inlet for it, so that another tool can be joined.
    var sharedInletTypes: [ConnectorType] {
        // (a Compare Alignments tool takes the samples of every Alignment Set tool that is connected to it)
        if self is CompareAlignments { return [.alignmentSummary] }
        return (self as? DataTool)?.takesDataOfEveryConnectedTool == true ? [.alignedData] : []
    }

    /// Keep one inlet of the type free, and no more than one, as `keepOneFreeOutlet` does for outlets.
    func keepOneFreeInlet(of type: ConnectorType) {
        guard sharedInletTypes.contains(type), let last = inlets.lastIndex(where: { $0.type == type }) else { return }
        let free = inlets.filter { $0.type == type && !$0.isConnected }
        if free.isEmpty {
            inlets.insert(Connector(type: type), at: last + 1)
        } else if free.count > 1 {
            let surplus = free.dropFirst()
            inlets.removeAll { connector in surplus.contains { $0 === connector } }
        }
    }

    /// The connectors that are drawn on the tool, of a list of its inlets or outlets: those
    /// that can still be joined, one of each kind. An inlet or outlet that has its arrow is not
    /// drawn. Where another arrow of the kind can be joined (an alignment given to several
    /// tools, say), the tool has a free one of that kind, and that one is drawn.
    static func shown(of connectors: [Connector]) -> [Connector] {
        var shown: [Connector] = []
        for connector in connectors where !connector.isConnected && !shown.contains(where: { $0.type == connector.type }) {
            shown.append(connector)
        }
        return shown
    }
    var shownInlets: [Connector] { return Connectable.shown(of: inlets) }
    var shownOutlets: [Connector] { return Connectable.shown(of: outlets) }

    var unconnectedInlets: [Connector] {
        get {
            return inlets.filter{!$0.isConnected}
        }
        
    }
    
    var unconnectedOutlets: [Connector] {
        get {
            return outlets.filter{!$0.isConnected}
        }
    }
    
    var connectedInlets: [Connector] {
        get {
            return inlets.filter{$0.isConnected}
        }
    }
    
    var connectedOutlets: [Connector] {
        get {
            return outlets.filter{$0.isConnected}
        }
    }
    
    var isConnected: Bool {
        get {
            for link in outlets {
                // (the free outlet a tool keeps for another arrow is not one that is missing an arrow)
                if !link.isConnected && Connectable.sharedOutletTypes.contains(link.type)
                    && outlets.contains(where: { $0.type == link.type && $0.isConnected }) { continue }
                if !link.isConnected {return false}
            }
            for link in inlets {
                // (nor is the free inlet a tool keeps for another arrow)
                if !link.isConnected && sharedInletTypes.contains(link.type)
                    && inlets.contains(where: { $0.type == link.type && $0.isConnected }) { continue }
                if !link.isConnected {return false}
            }
            return true
        }
    }
    
    func addNeighbor(connectionType: ConnectorType, linkType: LinkType){
        switch linkType {
        case .inlet:
             for connector in inlets {
                if connector.type == connectionType && !connector.isConnected {
                    connector.isConnected = true
                    break
                }
            }
            keepOneFreeInlet(of: connectionType)
        case .outlet:
            for connector in outlets{
                if connector.type == connectionType && !connector.isConnected {
                    connector.isConnected = true
                    break
                }
            }
            keepOneFreeOutlet(of: connectionType)
        }

    }
    
    func removeNeighbor(connectionType: ConnectorType, linkType: LinkType){
        switch linkType {
        case .inlet:
            for connector in inlets {
                if connector.type == connectionType && connector.isConnected {
                    connector.isConnected = false
                    break
                }
            }
            keepOneFreeInlet(of: connectionType)
        case .outlet:
            for connector in outlets {
                if connector.type == connectionType && connector.isConnected {
                    connector.isConnected = false
                    break
                }
            }
            keepOneFreeOutlet(of: connectionType)
        }
        
    }
    
    
    
}

enum LinkType {
    case inlet, outlet
}

protocol ResolveStateOnExecution: AnyObject {
    func execute()
}


