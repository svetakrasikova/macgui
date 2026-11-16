//
//  Align.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/6/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Align: DataTool {
    
    enum Method: Int {
        case clustal = 0
        case mafft = 1
        case dialign = 2
        case muscle = 3
        case tcoffee = 4
        case dca = 5
        case probcons = 6
    }
    
    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    
    var selectedAlignMethod: Int = Method.clustal.rawValue {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var clustalOptions: ClustalOmegaOptions? = ClustalOmegaOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    enum Key: String {
        case clustalOptions, selectedAlignMethod
    }
    
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.align.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
        let green = Connector(type: ConnectorType.alignedData)
        let blue = Connector(type: ConnectorType.unalignedData)
        inlets = [blue]
        outlets = [green]
    }
    
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        clustalOptions = aDecoder.decodeObject(forKey: Key.clustalOptions.rawValue) as? ClustalOmegaOptions ?? ClustalOmegaOptions()
        selectedAlignMethod = aDecoder.decodeInteger(forKey: Key.selectedAlignMethod.rawValue)
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(clustalOptions, forKey: Key.clustalOptions.rawValue)
        coder.encode(selectedAlignMethod, forKey: Key.selectedAlignMethod.rawValue)
    }
    
    
    /// The alignment that is being made, if one is.
    private var runningClustal: RunClustal?

    /// Stop the alignment that is being made, by ending Clustal. The tool keeps what it held.
    func cancel() {
        runningClustal?.stop()
    }

    func alignMatricesWithClustal (_ data: [DataMatrix], options: ClustalOmegaOptions, finished: ((Bool) -> Void)? = nil) throws {
        
        let clustal = RunClustal()
        runningClustal = clustal
        
        self.delegate?.startProgressIndicator()
        
        let completionHandler = {
            
            [unowned self] in
            
            var successfullyReadData: Bool = true
            // an alignment that was stopped is not read: what Clustal left is unfinished
            let wasStopped = clustal.wasStopped
            if self.runningClustal === clustal { self.runningClustal = nil }
            
            DispatchQueue.global(qos: .background).async {
                do {
                    if wasStopped { throw RunBinaryError.noData }
                    let readMatrices = try self.readMatrixDataTask(clustal.exeDirURL)
                    // the outgroup comes with the data: the alignment of sequences has the outgroup of the sequences
                    let before = self.unalignedDataMatrices
                    for (index, matrix) in readMatrices.enumerated() {
                        let source = before.first { $0.matrixName == matrix.matrixName } ?? (index < before.count ? before[index] : before.first)
                        matrix.outgroupTaxa = source?.outgroupTaxa ?? []
                    }
                    if !readMatrices.isEmpty {
                        DispatchQueue.main.async {
                            self.alignedDataMatrices = readMatrices
                            self.propagateAlignedData(data: readMatrices)
                        }
                        
                    }
                } catch {
                   successfullyReadData = false
                }
                DispatchQueue.main.async {
                    self.delegate?.endProgressIndicator()
                    if !successfullyReadData, finished == nil, !wasStopped {
                        self.runReadDataAlert(informativeText: "Data could not be read")
                    }
                    finished?(successfullyReadData)
                }
            }
            
        }
        
        try clustal.align(dataMatrices: data, options: options, completion: completionHandler)
    }
    
}
