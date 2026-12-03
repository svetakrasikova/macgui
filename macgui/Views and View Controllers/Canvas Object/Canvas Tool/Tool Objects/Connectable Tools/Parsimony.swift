//
//  Parsimony.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/10/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Parsimony: DataTool, ResolveStateOnExecution {
    
    
    var options: PaupOptions = PaupOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    
    enum Key: String {
        case options
    }
        
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.parsimony.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        let green = Connector(type: .alignedData)
        let treedata = Connector(type: .treedata)
        self.inlets = [green]
        self.outlets = [treedata]
    }
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        options = aDecoder.decodeObject(forKey: Key.options.rawValue) as? PaupOptions ?? PaupOptions()
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(options, forKey: Key.options.rawValue)
    }
    
    
    func createTreesWithPaup (_ data: [DataMatrix], options: PaupOptions, finished: ((Bool) -> Void)? = nil) throws {

        // PAUP* is the user's own copy: until it has been chosen (in Settings), the tool is locked
        guard PaupLocation.isAvailable else { throw RunBinaryError.launchPathError }

        let paup = RunPaup()
        runningPaup = paup
        
        self.delegate?.startProgressIndicator()
        
        let completionHandler = {
            
            [unowned self] in
            
            // a search that was stopped gives no trees: what PAUP* left is of an earlier search, or unfinished
            let wasStopped = paup.wasStopped
            if self.runningPaup === paup { self.runningPaup = nil }
            DispatchQueue.global(qos: .background).async {
                // (a search that found nothing leaves no file of trees)
                let trees = wasStopped ? [] : ((try? TreeFileReader.trees(at: paup.exeDirURL)) ?? [])
                DispatchQueue.main.async {
                    if !trees.isEmpty { self.take(trees) }
                    self.delegate?.endProgressIndicator()
                    if trees.isEmpty, finished == nil, !wasStopped {
                        self.runReadDataAlert(informativeText: "Tree data output from paup could not be read")
                    }
                    finished?(!trees.isEmpty)
                }
            }
            
        }
        
        try paup.runPaupOnDirectory(dataMatrices: data, options: options, completion: completionHandler)
    }
    

    
    /// Holds the trees PAUP* found, and gives them to the Tree Sets connected to the tool, in
    /// place of those of an earlier search.
    ///
    /// The trees of one search stand for one result, and share a weight of 1: a search that
    /// finds three equally parsimonious trees gives each a weight of a third. In a loop (a
    /// search of each bootstrap replicate), the trees of every pass are kept, and each pass
    /// counts the same however many trees it found.
    func take(_ newTrees: [Tree]) {
        for tree in newTrees { tree.weight = 1 / Double(newTrees.count) }
        if addsToEarlierSearches {
            searchSizes = (searchSizes.reduce(0, +) == trees.count ? searchSizes : [trees.count]) + [newTrees.count]
            trees += newTrees
        } else {
            searchSizes = [newTrees.count]
            trees = newTrees
        }
        for connection in analysis.arrows where connection.from === self {
            (connection.to as? TreeSet)?.replaceTrees(from: self, with: trees)
        }
    }

    /// The search that is being made, if one is.
    private var runningPaup: RunPaup?

    /// Whether PAUP* is searching for this tool now.
    var isSearching: Bool { return runningPaup != nil }

    /// Stop the search that is being made, by ending PAUP*. The tool keeps the trees it held.
    func cancel() {
        runningPaup?.stop()
    }

    /// Whether the trees of the next search are added to those the tool holds: from the second
    /// pass of a loop on. Otherwise they take their place.
    var addsToEarlierSearches = false

    /// Forget the trees of an earlier run, here and in the Tree Sets the tool gives them to.
    func clearResults() {
        trees = []
        searchSizes = []
        addsToEarlierSearches = false
    }

    /// How many trees each search gave, in order.
    private(set) var searchSizes: [Int] = []

//    MARK: -- Resolve State on Execution
    
    func execute() {
        do {
            try createTreesWithPaup(self.alignedDataMatrices, options: options)
        } catch  {
            self.delegate?.endProgressIndicator()
            if !PaupLocation.isAvailable { PaupLocation.showLockedAlert() }
        }
    }

}


