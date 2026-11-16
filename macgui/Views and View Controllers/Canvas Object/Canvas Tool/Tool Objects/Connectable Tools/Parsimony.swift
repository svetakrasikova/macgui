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
        
        let paup = RunPaup()
        
        self.delegate?.startProgressIndicator()
        
        let completionHandler = {
            
            [unowned self] in
            
            DispatchQueue.global(qos: .background).async {
                // (a search that found nothing leaves no file of trees)
                let trees = (try? TreeFileReader.trees(at: paup.exeDirURL)) ?? []
                DispatchQueue.main.async {
                    if !trees.isEmpty { self.take(trees) }
                    self.delegate?.endProgressIndicator()
                    if trees.isEmpty, finished == nil {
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
    func take(_ newTrees: [Tree]) {
        trees = newTrees
        for connection in analysis.arrows where connection.from === self {
            (connection.to as? TreeSet)?.replaceTrees(from: self, with: newTrees)
        }
    }

//    MARK: -- Resolve State on Execution
    
    func execute() {
        do {
            try createTreesWithPaup(self.alignedDataMatrices, options: options)
        } catch  {
            self.delegate?.endProgressIndicator()
            print("Handling exceptions from PAUP not implemented")
        }
    }

}


