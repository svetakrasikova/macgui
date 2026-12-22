//
//  Connection.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/5/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Foundation
import Cocoa


class Connection: NSObject, NSCoding {
    
    var to: Connectable
    var from: Connectable
    var type: ConnectorType
    
    enum Key: String {
        case to, from, type
    }
    
    enum ConnectionError: Error {
        case NoAlignedData, NoUnalignedData
    }
    
    init?(to: Connectable, from: Connectable, type: ConnectorType) {
        to.addNeighbor(connectionType: type, linkType: LinkType.inlet)
        from.addNeighbor(connectionType: type, linkType: LinkType.outlet)
        self.to = to
        self.from = from
        self.type = type
        do {
        switch self.type {
        case .alignedData:
            guard let to = to as? DataTool, let from = from as? DataTool else { return }
            try to.connectAlignedData(from: from)
        case .unalignedData:
            guard let to = to as? DataTool, let from = from as? DataTool else { return }
            try to.connectUnalignedData(from: from)
        case .readnumbers:
            guard let to = to as? DataTool, let from = from as? DataTool else { return }
            to.connectNumberData(from: from)
        case .treedata:
            // The tree a Tree Set Summary makes is given to a Model Tool. (It is made now if RevBayes
            // is free; and again whenever that model is about to be run.)
            if let model = to as? Model {
                if let summary = from as? TreeSetSummary, AnalysisRunner.runningAnalysis == nil { summary.makeGivenTree() }
                _ = model
                return
            }
            // A Root Tool gives the trees on to the Tree Sets after it. (After this turn of the run loop:
            // the arrow is not among those of the analysis yet.)
            if let root = to as? RootTool {
                DispatchQueue.main.async { [weak root] in root?.passOn() }
                return
            }
            // (a PAUP* Tool reads the trees it is given when it is run)
            guard let to = to as? TreeSet, let from = from as? DataTool else { return }
            to.connectTreeData(from: from)
        case .parameterSamples:
            break   // the Number Set is filled when the chain is run
        case .histories:
            // (the History Set is filled when the chain is run. A script the settings of the MCMC Tool were
            // read from says how often it records a mapping: a tool whose number is still the one a new
            // tool has takes that of the script.)
            if let mcmc = from as? MCMC, let set = to as? HistorySet, let every = mcmc.scriptMappingsEvery, set.every == HistorySet.everyOfANewTool { set.every = every }
        case .sampledAlignments:
            if let mcmc = from as? MCMC, let set = to as? AlignmentSet, let every = mcmc.scriptAlignmentsEvery, set.every == HistorySet.everyOfANewTool { set.every = every }
        case .paupSession, .paupCriterion, .paupDistances:
            break   // the tools are run as one session of PAUP* when the analysis is run
        case .purple:
            // An MCMC Tool that is as it was made takes up what the script of the model says of the analysis.
            if let sampler = to as? MCMC, let model = from as? Model, let settings = model.scriptAnalysis, sampler.hasDefaultSettings {
                sampler.adopt(settings)
            }
            // A Simulate tool stands for the data it will make of the model, for the tools after it.
            // (After this turn of the run loop: the arrow is not among those of the analysis yet.)
            if let simulate = to as? Simulate {
                DispatchQueue.main.async { [weak simulate] in simulate?.showPlaceholderIfNeeded() }
            }
        case .numberSummary, .treeSummary, .historySummary, .alignmentSummary, .taxa, .diagnosis, .treeDiagnosis, .treeDistances, .alignmentDistances:
            break   // the tool at the end reads from the tool at the start when it needs to
        case .modelParameter:
            break   // an arrow of a model's graph: the variable holds its parameter itself
        default:
            print("No action defined for connection type", self.type)
        }
        } catch ConnectionError.NoAlignedData {
            Connection.unmark(to: to, from: from, type: type)
            Connection.runConnectionErrorAlert(message: "No aligned data on the source tool.")
            return nil
        } catch ConnectionError.NoUnalignedData {
            Connection.unmark(to: to, from: from, type: type)
            Connection.runConnectionErrorAlert(message: "No unaligned data on the source tool.")
            return nil
        } catch {
            Connection.unmark(to: to, from: from, type: type)
            print("Connection error.")
            return nil
        }
    }
    
    /// An arrow that was refused: the inlet and the outlet it would have taken are free again.
    /// (They were left taken, and so were not drawn, though no arrow was there.)
    private static func unmark(to: Connectable, from: Connectable, type: ConnectorType) {
        to.removeNeighbor(connectionType: type, linkType: .inlet)
        from.removeNeighbor(connectionType: type, linkType: .outlet)
    }

    /// An arrow that is put where the tools already have what it carries: nothing is passed on,
    /// and nothing is asked. (For the arrows a document of an older version is given.)
    init(to: Connectable, from: Connectable, type: ConnectorType, checked: Bool) {
        self.to = to
        self.from = from
        self.type = type
        super.init()
    }

    /// Whether a refused arrow is told of in an alert. (Not when the tests refuse one.)
    static var showsAlerts = true

    class func runConnectionErrorAlert(message: String) {
        guard showsAlerts else { return }
        let alert = NSAlert()
        alert.messageText = "The tools could not be connected."
        alert.informativeText = message
        alert.runModal()
    }
    
    func encode(with aCoder: NSCoder) {
        aCoder.encode(to, forKey: Key.to.rawValue)
        aCoder.encode(from, forKey: Key.from.rawValue)
        aCoder.encode(type.rawValue, forKey: Key.type.rawValue)
    }
    
    
    
    required init?(coder aDecoder: NSCoder) {
        to = aDecoder.decodeObject(forKey: Key.to.rawValue) as! Connectable
        from = aDecoder.decodeObject(forKey: Key.from.rawValue ) as! Connectable
        type = ConnectorType(rawValue: aDecoder.decodeObject(forKey: Key.type.rawValue) as! String) ?? .generic
    }
    

    
}
