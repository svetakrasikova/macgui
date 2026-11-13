//
//  DataTool.swift
//  macgui
//
//  Created by Svetlana Krasikova on 10/25/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class DataTool: Connectable {
    
    enum DataToolError: Error {
        
        case readError
        case jsonError
    }
    
    enum Key: String {
        case alignedDataMatrices
        case unalignedDataMatrices
        case trees
        case numberData
    }
    
    enum DataToolType: String {
        case treeData, matrixData, numberData, genericData
    }
    
    let revbayesBridge =  (NSApp.delegate as! AppDelegate).coreBridge
    
    @objc dynamic var trees: [Tree]  = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    /// Whether the viewer of the tool's trees draws their branches as long as their lengths say.
    var drawsBranchLengths: Bool = false {
        didSet { if drawsBranchLengths != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    var dataToolType: DataToolType {
        return .genericData
    }
    
    @objc dynamic var alignedDataMatrices: [DataMatrix]  = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    @objc dynamic var unalignedDataMatrices: [DataMatrix]  = []  {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    @objc dynamic var dataMatrices: [DataMatrix]  {
        return !alignedDataMatrices.isEmpty ? alignedDataMatrices : unalignedDataMatrices
    }
    
    @objc dynamic var numberData: NumberData = NumberData() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    
    var taxaDict: [String: [String]] {
        var matrixTaxaDict: [String: [String]]  = [:]
        for dm in dataMatrices {
            matrixTaxaDict[dm.matrixName] = dm.taxonNames
        }
        return matrixTaxaDict
    }
    
    
    override init(name: String, frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: name, frameOnCanvas: frameOnCanvas, analysis: analysis)
    }
    
    override func encode(with aCoder: NSCoder) {
        super.encode(with: aCoder)
        aCoder.encode(alignedDataMatrices, forKey: Key.alignedDataMatrices.rawValue)
        aCoder.encode(unalignedDataMatrices, forKey: Key.unalignedDataMatrices.rawValue)
        aCoder.encode(trees, forKey: Key.trees.rawValue)
        aCoder.encode(numberData, forKey: Key.numberData.rawValue)
        aCoder.encode(drawsBranchLengths, forKey: "drawsBranchLengths")
    }
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        alignedDataMatrices = aDecoder.decodeObject(forKey: Key.alignedDataMatrices.rawValue) as? [DataMatrix] ?? []
        unalignedDataMatrices = aDecoder.decodeObject(forKey: Key.unalignedDataMatrices.rawValue) as? [DataMatrix] ?? []
        trees = aDecoder.decodeObject(forKey: Key.trees.rawValue) as? [Tree] ?? []
        numberData = aDecoder.decodeObject(forKey: Key.numberData.rawValue) as? NumberData ?? NumberData()
        drawsBranchLengths = aDecoder.decodeBool(forKey: "drawsBranchLengths")
    }
    
    
    func propagateAlignedData(data: [DataMatrix] = []){
        self.alignedDataMatrices = data
        if !self.connectedOutlets.isEmpty  {
            for connection in self.analysis.arrows {
                if connection.type == .alignedData, connection.from === self, let neighbor = connection.to as? DataTool {
                    neighbor.propagateAlignedData(data: data)
                }
            }
            
        }
    }
    
    func propagateUnalignedData(data: [DataMatrix] = []){
        self.unalignedDataMatrices = data
        if !self.connectedOutlets.isEmpty  {
            for connection in self.analysis.arrows {
                if connection.type == .alignedData, connection.from === self, let neighbor = connection.to as? DataTool {
                    neighbor.propagateUnalignedData(data: data)
                }
            }
        }
    }
    
    
    func propagateNumberData(data: NumberData = NumberData()){
        self.numberData = data
        if !self.connectedOutlets.isEmpty  {
            for connection in self.analysis.arrows {
                if connection.type == .readnumbers, connection.from === self, let neighbor = connection.to as? DataTool {
                    neighbor.propagateNumberData(data: data)
                }
            }
        }
    }
    
    func propagateTreeData(data: [Tree] = [], source: DataTool, removeSource: Bool) {
        
        if data.isEmpty, let treeset = self as? TreeSet {
            let hash = source.description.hashValue
            if removeSource {
                treeset.removeTreeSource(hash: hash)
            } else {
                treeset.emptyTreeSource(hash: hash)
            }
        } else if !data.isEmpty, let treeset = self as? TreeSet {
//            TODO: write the trees to the trees on the treeset tool

        }  else {
            
            self.trees = data
            if !self.connectedOutlets.isEmpty  {
                for connection in self.analysis.arrows {
                    if connection.from === self, let neighbor = connection.to as? DataTool {
                        neighbor.propagateTreeData(data: data, source: self, removeSource: removeSource)
                    }
                }
            }
        }
        
    }
    
   
    
    
    /// Whether the tool makes its data when the analysis is run, so that it
    /// may have none yet when it is connected to the tool after it.
    var producesDataWhenRun: Bool {
        return self is Simulate || self is Align || self is Bootstrap
    }
    
    /// The aligned matrices that come in to this tool from every tool connected to it, in the order
    /// the tools were connected. A Model Tool takes the data of all of them (the genes of a
    /// partitioned analysis, each read by a Read Data tool of its own).
    func alignedDataComingIn(adding added: DataTool? = nil, without removed: DataTool? = nil) -> [DataMatrix] {
        var sources = analysis.arrows.filter { $0.type == .alignedData && $0.to === self }.compactMap { $0.from as? DataTool }
        sources.removeAll { $0 === removed }
        if let added = added, !sources.contains(where: { $0 === added }) { sources.append(added) }
        var all: [DataMatrix] = []
        for source in sources {
            for matrix in source.dataMatrices where matrix.homologyEstablished && !all.contains(where: { $0 === matrix }) { all.append(matrix) }
        }
        return all
    }

    func connectAlignedData(from: DataTool) throws {
        let alignedMatrices =  from.dataMatrices.filter{$0.homologyEstablished == true}
        if !alignedMatrices.isEmpty, self is Model {
            // (with what the tools connected before it give)
            propagateAlignedData(data: alignedDataComingIn(adding: from))
        } else if !alignedMatrices.isEmpty {
            propagateAlignedData(data: alignedMatrices)
        } else if !from.producesDataWhenRun {
            throw Connection.ConnectionError.NoAlignedData
        }
    }
    
    func connectUnalignedData(from: DataTool) throws {
        let unalignedMatrices =  from.dataMatrices.filter{$0.homologyEstablished == false}
        if !unalignedMatrices.isEmpty {
            propagateUnalignedData(data: unalignedMatrices)
        } else {
            throw Connection.ConnectionError.NoUnalignedData
        }
    }
    
    func connectNumberData(from: DataTool) {
        let numberData = from.numberData
        if !numberData.isEmpty {
            propagateNumberData(data: numberData)
        }
    }
    
    
    
    func propagateData() {
        let unalignedData = self.unalignedDataMatrices.filter{$0.homologyEstablished == false}
        let alignedData = self.alignedDataMatrices + unalignedDataMatrices.filter{$0.homologyEstablished == true}
        for connection in self.analysis.arrows {
            if connection.type == .alignedData, connection.from === self, let neighbor = connection.to as? DataTool {
                // (a Model Tool keeps what its other Read Data tools give it)
                neighbor.propagateAlignedData(data: neighbor is Model ? neighbor.alignedDataComingIn() : alignedData)
                neighbor.propagateTreeData(source: self, removeSource: false)
            } else if connection.type == .unalignedData, connection.from === self, let neighbor = connection.to as? DataTool {
                neighbor.propagateUnalignedData(data: unalignedData)
                neighbor.propagateTreeData(source: self, removeSource: false)
            } else if connection.type == .readnumbers,connection.from === self, let neighbor = connection.to as? DataTool {
                neighbor.propagateNumberData(data: self.numberData)
                neighbor.propagateTreeData(source: self, removeSource: false)
            }
        }
    }
    
    func readMatrixDataTask(_ fileURL: URL) throws -> [DataMatrix] {
        var readMatrices: [DataMatrix] = []
        // a table of counts (chromosome numbers, numbered areas), a taxon on each line
        if let counts = DataMatrix.countsTable(at: fileURL) { return [counts] }
        guard let jsonStringArray: [String] = revbayesBridge.readMatrix(from: fileURL.path) as? [String], jsonStringArray.count != 0 else {
            throw ReadDataError.fetchDataError(fileURL: fileURL)
        }
        do {
            let matricesData: [Data] = try JsonCoreBridge(jsonArray: jsonStringArray).encodeMatrixJsonStringArray()
            for data in matricesData {
                do {
                    let decoder = JSONDecoder()
                    decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
                    let newMatrix = try decoder.decode(DataMatrix.self, from: data)
                    // A matrix is known by the name of its file. (RevBayes gives
                    // the folder, which is the same for every file in it.)
                    let stem = fileURL.deletingPathExtension().lastPathComponent
                    newMatrix.matrixName = readMatrices.isEmpty ? stem : "\(stem)_\(readMatrices.count + 1)"
                    readMatrices.append(newMatrix)
                } catch  {
                    throw ReadDataError.dataDecodingError
                }
            }
        } catch ReadDataError.coreJsonError {
            print("JSON data is not well-formatted.")
        }
        return readMatrices
    }
    
    func readTreeFile(_ fileURL: URL) throws -> [Tree] {
        var trees: [Tree] = []
        do {
            let newickStrings: [String] = try NewickString.parseNewickStrings(fileURL: fileURL)
            for newickString in newickStrings {
                do {
                    let readTree = try Tree(newickString: newickString)
                    trees.append(readTree)
                } catch {
                    print("Error while creating a tree from a newick string: \(error)")
                    throw Tree.TreeError.badNewickString
                }
            }
        } catch {
            print("Error while parsing a newick string formated file: \(error)")
            throw NewickString.NewickError.fileParsingError
        }
        return trees
    }
    
    func readTreeDataTask(_ url: URL) throws -> [Tree] {
        var readTrees: [Tree] = []
        if url.hasDirectoryPath {
            for fileURL in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil){
                readTrees += try readTreeFile(fileURL)
            }
        } else {
            readTrees += try readTreeFile(url)
        }
        return readTrees
    }
    
    
    func runReadDataAlert(informativeText: String) {
        NSAlert.runInfoAlert(message: "Problem Reading Data", infoText: informativeText)
    }
    
}
