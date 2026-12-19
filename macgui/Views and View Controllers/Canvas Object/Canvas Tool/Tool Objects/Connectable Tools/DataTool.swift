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
        if !matrixColumnWidths.isEmpty { aCoder.encode(matrixColumnWidths, forKey: "matrixColumnWidths") }
        if matrixWindowSize.count == 2 { aCoder.encode(matrixWindowSize, forKey: "matrixWindowSize") }
    }

    // MARK: - How the data inspector of the tool is shown

    /// The width of the columns of the data inspector, where it was set: for matrices of numbers
    /// ("numbers") and for matrices of letters ("letters"). Otherwise the width is fitted.
    var matrixColumnWidths: [String: Double] = [:] {
        didSet { if matrixColumnWidths != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The size of the window of the data inspector (width, height), where it was changed.
    var matrixWindowSize: [Double] = [] {
        didSet { if matrixWindowSize != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The size the window of the data inspector opens with, if none was set.
    static let matrixWindowDefaultSize = NSSize(width: 1100, height: 600)
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        alignedDataMatrices = aDecoder.decodeObject(forKey: Key.alignedDataMatrices.rawValue) as? [DataMatrix] ?? []
        unalignedDataMatrices = aDecoder.decodeObject(forKey: Key.unalignedDataMatrices.rawValue) as? [DataMatrix] ?? []
        trees = aDecoder.decodeObject(forKey: Key.trees.rawValue) as? [Tree] ?? []
        numberData = aDecoder.decodeObject(forKey: Key.numberData.rawValue) as? NumberData ?? NumberData()
        drawsBranchLengths = aDecoder.decodeBool(forKey: "drawsBranchLengths")
        matrixColumnWidths = aDecoder.decodeObject(forKey: "matrixColumnWidths") as? [String: Double] ?? [:]
        matrixWindowSize = aDecoder.decodeObject(forKey: "matrixWindowSize") as? [Double] ?? []
    }
    
    
    func propagateAlignedData(data: [DataMatrix] = []){
        self.alignedDataMatrices = data
        if !self.connectedOutlets.isEmpty  {
            for connection in self.analysis.arrows {
                if connection.type == .alignedData, connection.from === self, let neighbor = connection.to as? DataTool {
                    neighbor.propagateAlignedData(data: neighbor.takesDataOfEveryConnectedTool ? neighbor.alignedDataComingIn() : data)
                }
            }
            
        }
    }
    
    /// Give the alignments the tool holds to the tools after it again. This is done when
    /// something of an alignment is changed that is not in its sequences (its outgroup): a
    /// tool after this one that makes alignments of its own from these (a Data Filter, a
    /// Partition Tool, a Concatenate Tool) then makes them again, and they have the change.
    func passOnAlignedDataAgain() {
        let aligned = alignedDataMatrices + unalignedDataMatrices.filter { $0.homologyEstablished }
        for connection in analysis.arrows where connection.type == .alignedData && connection.from === self {
            guard let neighbor = connection.to as? DataTool else { continue }
            neighbor.propagateAlignedData(data: neighbor.takesDataOfEveryConnectedTool ? neighbor.alignedDataComingIn() : aligned)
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
        return self is Simulate || self is Align || self is Bootstrap || self is Concatenate || self is DataFilter || self is DataPartition
    }

    /// Whether the tool may be connected to the tool after it while it has no data: it makes
    /// its data when the analysis is run, or (a Read Data tool) is given it when files are
    /// read. An analysis can so be passed on without data, for others to read theirs into.
    var mayBeGivenDataLater: Bool {
        return producesDataWhenRun || self is ReadData
    }

    /// Whether the tool takes the data of every tool connected to its inlet, together (the
    /// genes of a partitioned analysis, the alignments to be joined), and not that of one.
    var takesDataOfEveryConnectedTool: Bool {
        return self is Model || self is Concatenate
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
        // a Simulate tool that has not simulated yet gives alignments that stand for the data it will make
        (from as? Simulate)?.showPlaceholderIfNeeded()
        let alignedMatrices =  from.dataMatrices.filter{$0.homologyEstablished == true}
        if !alignedMatrices.isEmpty, takesDataOfEveryConnectedTool {
            // (with what the tools connected before it give)
            propagateAlignedData(data: alignedDataComingIn(adding: from))
        } else if !alignedMatrices.isEmpty {
            propagateAlignedData(data: alignedMatrices)
        } else if !from.mayBeGivenDataLater {
            throw Connection.ConnectionError.NoAlignedData
        }
    }
    
    func connectUnalignedData(from: DataTool) throws {
        let unalignedMatrices =  from.dataMatrices.filter{$0.homologyEstablished == false}
        if !unalignedMatrices.isEmpty {
            propagateUnalignedData(data: unalignedMatrices)
        } else if !(from is ReadData) {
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
                neighbor.propagateAlignedData(data: neighbor.takesDataOfEveryConnectedTool ? neighbor.alignedDataComingIn() : alignedData)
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
    
    /// The files of a folder that were not read when the folder was: they hold no data the
    /// program can read. Set by `readMatrixDataTask` when it is given a folder.
    private(set) var skippedFiles: [String] = []

    /// Whether a file looks as if it holds a matrix of data, from how it begins: a NEXUS file
    /// with a block of data or characters (and not only trees, or the output of a program),
    /// a FASTA or PHYLIP file, or a table. Little of the file is read, however long it is.
    static func looksLikeMatrixData(_ fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 1 << 20)
        guard !data.isEmpty, !data.prefix(4096).contains(0) else { return false }      // (empty, or not text)
        let text = String(decoding: data, as: UTF8.self)
        let start = text.drop { $0.isWhitespace }
        // (a block of data, whether or not the file begins #NEXUS as it should: some do not)
        if text.range(of: #"begin\s+(data|characters)\s*;"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if start.lowercased().hasPrefix("#nexus") { return false }
        if start.hasPrefix(">") { return true }
        let firstLine = start.prefix { !$0.isNewline }.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if firstLine.count == 2, Int(firstLine[0]) != nil, Int(firstLine[1]) != nil { return true }      // PHYLIP
        return ["tsv", "csv"].contains(fileURL.pathExtension.lowercased())
    }

    /// The files of a folder (not those in the folders inside it, nor hidden ones), by name.
    static func files(inFolder folderURL: URL) throws -> [URL] {
        let contents = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey],
                                                                   options: [.skipsHiddenFiles])
        return contents.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Read every file of data in a folder (not those in the folders inside it). Each matrix
    /// is known by the name of its file. A file that does not look like data, or cannot be
    /// read, is passed over, and named in `skippedFiles`.
    func readMatrixData(inFolder folderURL: URL) throws -> [DataMatrix] {
        return try readMatrixData(from: [folderURL])
    }

    /// Read a number of files, and the files of folders among them. Each matrix is known by
    /// the name of its file. A file that cannot be read is passed over and named in
    /// `skippedFiles`, as is a file of a folder that does not look like data (a file that
    /// was chosen by itself is always tried).
    func readMatrixData(from urls: [URL]) throws -> [DataMatrix] {
        var files: [(file: URL, chosen: Bool)] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                files += try DataTool.files(inFolder: url).map { ($0, false) }
            } else if !files.contains(where: { $0.file == url }) {
                files.append((url, true))
            }
        }
        var skipped: [String] = []
        var readFiles: [(file: URL, matrices: [DataMatrix])] = []
        for (file, chosen) in files {
            guard chosen || DataTool.looksLikeMatrixData(file), let read = try? readMatrixDataTask(file), !read.isEmpty else {
                skipped.append(file.lastPathComponent)
                continue
            }
            readFiles.append((file, read))
        }
        // A matrix is known by the name of its file without the extension, unless two of
        // the files that were read have that name: then by the whole name of its file.
        var matrices: [DataMatrix] = []
        var stems: [String: Int] = [:]
        for entry in readFiles { stems[entry.file.deletingPathExtension().lastPathComponent, default: 0] += 1 }
        for entry in readFiles {
            let stem = entry.file.deletingPathExtension().lastPathComponent
            let name = stems[stem] == 1 ? stem : entry.file.lastPathComponent
            for (index, matrix) in entry.matrices.enumerated() {
                matrix.matrixName = index == 0 ? name : "\(name)_\(index + 1)"
            }
            matrices.append(contentsOf: entry.matrices)
        }
        skippedFiles = skipped
        if matrices.isEmpty { throw ReadDataError.fetchDataError(fileURL: urls.first ?? URL(fileURLWithPath: "/")) }
        return matrices
    }

    func readMatrixDataTask(_ fileURL: URL) throws -> [DataMatrix] {
        var readMatrices: [DataMatrix] = []
        // a folder: each of its files is read by itself
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isFolder), isFolder.boolValue {
            return try readMatrixData(inFolder: fileURL)
        }
        skippedFiles = []
        // a table of counts (chromosome numbers, numbered areas), a taxon on each line
        // A file of variants (VCF): RevBayes reads it (readVCF) and writes what it makes of it as an
        // alignment, which is then read as any other. Each sample gives two sequences, one for each
        // of its chromosomes, of 0 for the reference allele and 1 for the other.
        if DataMatrix.isVariantFile(fileURL) {
            let made = FileManager.default.temporaryDirectory.appendingPathComponent("vcf-\(UUID().uuidString).nex")
            defer { try? FileManager.default.removeItem(at: made) }
            _ = revbayesBridge.takeOutput()
            revbayesBridge.sendParser("gui_variants_read <- readVCF(\(ModelRevGenerator.quoted(fileURL.path)), type=\"binary\")")
            revbayesBridge.sendParser("writeNexus(filename=\(ModelRevGenerator.quoted(made.path)), gui_variants_read)")
            revbayesBridge.sendParser("clear(gui_variants_read)")
            _ = revbayesBridge.takeOutput()
            guard FileManager.default.fileExists(atPath: made.path) else { throw ReadDataError.fetchDataError(fileURL: fileURL) }
            let matrices = try readMatrixDataTask(made)
            let stem = fileURL.deletingPathExtension().lastPathComponent
            for (index, matrix) in matrices.enumerated() {
                matrix.matrixName = index == 0 ? stem : "\(stem)_\(index + 1)"
                matrix.dataFileName = fileURL.path
            }
            return matrices
        }
        // (or the counts of alleles in populations, which RevBayes reads itself when a model is run)
        if let alleles = DataMatrix.alleleCounts(at: fileURL) { return [alleles] }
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
