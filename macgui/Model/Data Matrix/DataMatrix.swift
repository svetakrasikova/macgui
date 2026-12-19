//
//  DataMatrix.swift
//  data-model-sveta
//
//  Created by Svetlana Krasikova on 10/18/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Foundation


enum DataType: String, Codable, CaseIterable {
    
    case DNA = "DNA"
    case RNA = "RNA"
    case Protein = "Protein"
    case Standard = "Standard"
    case Continuous = "Continuous"
    /// Counts (chromosome numbers, numbered areas): whole numbers from 0, read from a table.
    case NaturalNumbers = "NaturalNumbers"
    case Unknown = "Unknown"

    /// Whether the states are the four bases: DNA or RNA. (A step matrix of parsimony is for such data.)
    var hasFourBases: Bool { return self == .DNA || self == .RNA }
}

enum MatrixDataType: String {
    case AbstractHomologousDiscreteCharacterData
}

@objcMembers
class DataMatrix : NSObject,Codable, NSCoding {
    
    
    /// The number of taxa.
    public var numTaxa : Int
    /// An array containing the taxon names.
    public var taxonNames : [String]
    /// An array containing the taxon data.
    public var taxonData : [String: TaxonData]
    /// A name for the character data matrix.
    public var matrixName : String
    /// The file name from which the data originated.
    public var dataFileName : String
    /// Is the homology of the character data established.
    var homologyEstablished : Bool
    /// A vector of bits indicating whether the taxon is deleted.
    private var deletedTaxa : [String]
    /// A vector of bits indicating whether the character is deleted.
    var isCharacterDeleted = Bitvector()
    /// The type of data contained by the matrix.
    public var dataType : DataType = DataType.Unknown
    /// The valid character states.
    public var stateLabels : String

    // MARK: - Codable  protocol
    
    private enum CodingKeys: String, CodingKey {
        
        case numTaxa
        case taxonNames
        case taxonData
        case matrixName
        case dataFileName
        case homologyEstablished
        case deletedTaxa
        case isCharacterDeleted
        case dataType
        case stateLabels
        case outgroupTaxa
        case alleleCountsText
        case virtualPopulationSize
        case stateNames
    }
    
    // MARK: - Outgroup
    
    /// The taxa chosen as the outgroup, by name. Empty if none was chosen,
    /// in which case the first taxon of the alignment is the outgroup.
    var outgroupTaxa: [String] = []
    
    /// The outgroup of the alignment: the taxa that were chosen (those of
    /// them that are in the alignment and not excluded), or else its first taxon.
    var outgroup: [String] {
        let active = getActiveTaxaNames()
        let chosen = outgroupTaxa.filter { active.contains($0) }
        // an outgroup of all the taxa leaves no ingroup: it says nothing
        if !chosen.isEmpty && chosen.count < active.count { return chosen }
        return active.first.map { [$0] } ?? []
    }
    
    /// Whether the outgroup is the one the alignment has by default, not one that was chosen.
    var hasDefaultOutgroup: Bool {
        let active = getActiveTaxaNames()
        let chosen = outgroupTaxa.filter { active.contains($0) }
        return chosen.isEmpty || chosen.count >= active.count
    }
    
    enum DataMatrixError: Error {
        
        case incompatibleDataTypes
        case encodingError
        case decodingError
        case writeError
        case concatenationError
        case accessError
    }
    
    // MARK: - Intializers
    
    /// Initialize an empty character data matrix.
    override init() {
        
        self.numTaxa = 0
        self.taxonNames = []
        self.taxonData = [:]
        self.deletedTaxa = []
        self.matrixName = ""
        self.dataFileName = ""
        self.homologyEstablished = true
        self.stateLabels = ""
    }
    
    /// Initialzie only the name of the character data matrix.
    init(name: String) {
        
        self.numTaxa = 0
        self.taxonNames = []
        self.taxonData = [:]
        self.deletedTaxa = []
        self.matrixName = name
        self.dataFileName = ""
        self.homologyEstablished = true
        self.stateLabels = ""
    }
    
    init(jsonStr: String) {
    
        print("Initializing with JSON string, \(jsonStr)")
        self.numTaxa = 0
        self.taxonNames = []
        self.taxonData = [:]
        self.deletedTaxa = []
        self.matrixName = ""
        self.dataFileName = ""
        self.homologyEstablished = true
        self.stateLabels = ""
    }
    
    /// Initialize from serialized data.
    required init(from decoder: Decoder) throws {
        
        do {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.numTaxa             = try values.decode(Int.self,         forKey: .numTaxa)
            self.taxonNames          = try values.decode([String].self,    forKey: .taxonNames)
            self.matrixName          = try values.decode(String.self,      forKey: .matrixName)
            self.dataFileName        = try values.decode(String.self,      forKey: .dataFileName)
            self.homologyEstablished = try values.decode(Bool.self,        forKey: .homologyEstablished)
            self.deletedTaxa         = try values.decode([String].self,    forKey: .deletedTaxa)
            self.isCharacterDeleted  = try values.decode(Bitvector.self,   forKey: .isCharacterDeleted)
            self.dataType            = try values.decode(DataType.self,    forKey: .dataType)
            self.stateLabels         = try values.decode(String.self,      forKey: .stateLabels)
            self.outgroupTaxa        = (try? values.decodeIfPresent([String].self, forKey: .outgroupTaxa)) ?? []
            self.alleleCountsText    = (try? values.decodeIfPresent(String.self, forKey: .alleleCountsText)) ?? nil
            self.virtualPopulationSize = (try? values.decodeIfPresent(Int.self, forKey: .virtualPopulationSize)) ?? DataMatrix.defaultVirtualPopulationSize
            self.stateNames          = (try? values.decodeIfPresent([String].self, forKey: .stateNames)) ?? []
            
            switch self.dataType {
            case .DNA:
                self.taxonData = try values.decode([String:TaxonDataDNA].self, forKey: .taxonData)
            case .RNA:
                self.taxonData = try values.decode([String:TaxonDataRNA].self, forKey: .taxonData)
            case .Protein:
                self.taxonData = try values.decode([String:TaxonDataProtein].self, forKey: .taxonData)
            case . Standard:
                self.taxonData = try values.decode([String:TaxonDataStandard].self, forKey: .taxonData)
            case .Continuous, .NaturalNumbers:
                self.taxonData = try values.decode([String:TaxonDataContinuous].self, forKey: .taxonData)
            default:
                throw DataMatrixError.decodingError
            }
        }
        catch {
            throw DataMatrixError.decodingError
        }
    }
    
    /// Encode the object for serialization.
    func encode(to encoder: Encoder) throws {
        do {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(numTaxa,             forKey: .numTaxa)
            try container.encode(taxonNames,          forKey: .taxonNames)
            try container.encode(taxonData,           forKey: .taxonData)
            try container.encode(matrixName,          forKey: .matrixName)
            try container.encode(dataFileName,        forKey: .dataFileName)
            try container.encode(homologyEstablished, forKey: .homologyEstablished)
            try container.encode(deletedTaxa,         forKey: .deletedTaxa)
            try container.encode(isCharacterDeleted,  forKey: .isCharacterDeleted)
            try container.encode(dataType,            forKey: .dataType)
            try container.encode(stateLabels,         forKey: .stateLabels)
            try container.encode(outgroupTaxa,        forKey: .outgroupTaxa)
            if !stateNames.isEmpty { try container.encode(stateNames, forKey: .stateNames) }
            try container.encodeIfPresent(alleleCountsText, forKey: .alleleCountsText)
            if alleleCountsText != nil { try container.encode(virtualPopulationSize, forKey: .virtualPopulationSize) }
        }
        catch {
            throw DataMatrixError.encodingError
        }
    }
    
//    MARK: - NSCoding
    
    func encode(with coder: NSCoder) {
        coder.encode(numTaxa, forKey: CodingKeys.numTaxa.rawValue)
        coder.encode(taxonNames, forKey: CodingKeys.taxonNames.rawValue)
        coder.encode(taxonData, forKey: CodingKeys.taxonData.rawValue)
        coder.encode(matrixName, forKey: CodingKeys.matrixName.rawValue)
        coder.encode(dataFileName, forKey: CodingKeys.dataFileName.rawValue)
        coder.encode(homologyEstablished, forKey: CodingKeys.homologyEstablished.rawValue)
        coder.encode(deletedTaxa, forKey: CodingKeys.deletedTaxa.rawValue)
        coder.encode(isCharacterDeleted, forKey: CodingKeys.isCharacterDeleted.rawValue)
        coder.encode(dataType.rawValue, forKey: CodingKeys.dataType.rawValue)
        coder.encode(stateLabels, forKey: CodingKeys.stateLabels.rawValue)
        coder.encode(outgroupTaxa, forKey: CodingKeys.outgroupTaxa.rawValue)
        if !stateNames.isEmpty { coder.encode(stateNames, forKey: CodingKeys.stateNames.rawValue) }
        
    }
    required init?(coder: NSCoder) {
        numTaxa = coder.decodeInteger(forKey: CodingKeys.numTaxa.rawValue)
        taxonNames = coder.decodeObject(forKey: CodingKeys.taxonNames.rawValue) as! [String]
        taxonData = coder.decodeObject(forKey: CodingKeys.taxonData.rawValue) as! [String: TaxonData]
        matrixName = coder.decodeObject(forKey: CodingKeys.matrixName.rawValue) as! String
        dataFileName = coder.decodeObject(forKey: CodingKeys.dataFileName.rawValue) as! String
        homologyEstablished = coder.decodeBool(forKey: CodingKeys.homologyEstablished.rawValue)
        deletedTaxa = coder.decodeObject(forKey: CodingKeys.deletedTaxa.rawValue) as! [String]
        isCharacterDeleted = coder.decodeObject(forKey: CodingKeys.isCharacterDeleted.rawValue) as! Bitvector
        dataType = DataType(rawValue: coder.decodeObject(forKey: CodingKeys.dataType.rawValue) as! String)!
        stateLabels = coder.decodeObject(forKey: CodingKeys.stateLabels.rawValue) as! String
        outgroupTaxa = coder.decodeObject(forKey: CodingKeys.outgroupTaxa.rawValue) as? [String] ?? []
        stateNames = coder.decodeObject(forKey: CodingKeys.stateNames.rawValue) as? [String] ?? []
        
    }
    
    /// Allow manipulation of the matrix through the subscript operator, e.g. `M[i,j]`
    subscript(rowIdx: Int, columnIdx: Int) -> Character {
        
        get {
            if validIndex(rowIdx: rowIdx, columnIdx: columnIdx) {
                let tn : String = getTaxonIndexed(index: rowIdx)
                if let td = getTaxonData(name:tn) {
                    return td[columnIdx]
                }
                else {
                    return " "
                }
            }
            else {
                return " "
            }
        }
        
        set(newValue) {
            if validIndex(rowIdx: rowIdx, columnIdx: columnIdx) {
                let tn : String = getTaxonIndexed(index: rowIdx)
                if let td = getTaxonData(name:tn) {
                    if td.isValidCharacterState(potentialCharacterState: newValue) {
                        td.setCharacterState(characterIdx: columnIdx, characterState: newValue)
                    }
                    else {
                        print("Invalid character state \(newValue)")
                    }
                }
                else {
                    print("Could not find data for taxon \(tn)")
                }
            }
        }
    }
    
    // MARK: - Operators
        
    // concatenate matrices
    static func +=(lhs: DataMatrix, rhs: DataMatrix) throws {
        
        // check to see if it's OK to concatenate the two matrices
        if lhs.homologyEstablished == false || lhs.dataType != rhs.dataType {
            print("Concatenation failure because left- and right-hand sides are of incompatible types")
            throw DataMatrixError.concatenationError
        }
        
        // number of characters
        let (_, ncL) = lhs.getNumCharacters()
        let (_, ncR) = lhs.getNumCharacters()
        
        // concatenate to all taxon data found in lhs
        for (nameL, tdL) in lhs.taxonData {
            let tdR = rhs.getTaxonData(name: nameL)
            if tdR == nil {
                var missingStr : String = ""
                for _ in 0..<ncR {
                    missingStr += "?"
                }
                do {
                    if tdL.dataType != .Continuous {
                        try (tdL as! TaxonDataDiscrete) += missingStr
                    }
                }
                catch {
                    print("Concatenation error for taxon \(nameL)")
                    throw DataMatrixError.concatenationError
                }
            }
            else {
                do {
                    if tdL.dataType != .Continuous {
                        try (tdL as! TaxonDataDiscrete) += (tdR as! TaxonDataDiscrete)
                    }
                    else {
                        try (tdL as! TaxonDataContinuous) += (tdR as! TaxonDataContinuous)
                    }
                }
                catch {
                    print("Concatenation failure for taxon \(nameL)")
                    throw DataMatrixError.concatenationError
                }
            }
        }
        
        // concatenate for all taxa unique to rhs
        for (nameR, tdR) in rhs.taxonData {
            let tdL = lhs.getTaxonData(name: nameR)
            if tdL == nil {
                var missingStr : String = ""
                for _ in 0..<ncL {
                    missingStr += "?"
                }
                if tdR.dataType != .Continuous {
                    switch rhs.dataType {
                    case DataType.DNA:
                        do {
                            let newTd = try TaxonDataDNA(taxonName: nameR, nucleotideString: missingStr)
                            try newTd += (tdR as! TaxonDataDiscrete)
                            try lhs.addTaxonData(taxonData: newTd)
                        }
                        catch {
                            print("Concatenation failure for taxon \(nameR)")
                            throw DataMatrixError.concatenationError
                        }
                        
                    case DataType.RNA:
                        do {
                            let newTd = try TaxonDataRNA(taxonName: nameR, nucleotideString: missingStr)
                            try newTd += (tdR as! TaxonDataDiscrete)
                            try lhs.addTaxonData(taxonData: newTd)
                        }
                        catch {
                            print("Concatenation failure for taxon \(nameR)")
                            throw DataMatrixError.concatenationError
                        }
                        
                    case DataType.Protein:
                        do {
                            let newTd = try TaxonDataProtein(taxonName: nameR, aminoAcidString: missingStr)
                            try newTd += (tdR as! TaxonDataDiscrete)
                            try lhs.addTaxonData(taxonData: newTd)
                        }
                        catch {
                            print("Concatenation failure for taxon \(nameR)")
                            throw DataMatrixError.concatenationError
                        }
                        
                    case DataType.Standard:
                        do {
                            let castTdR = tdR as! TaxonDataStandard
                            let newTd = try TaxonDataStandard(taxonName: nameR, charcterDataString: missingStr, possibleStates: castTdR.possibleCharacterStates, missingCharacter: castTdR.missingCharacter)
                            try newTd += (tdR as! TaxonDataDiscrete)
                            try lhs.addTaxonData(taxonData: newTd)
                        }
                        catch {
                            print("Concatenation failure for taxon \(nameR)")
                            throw DataMatrixError.concatenationError
                        }
                        
                    default:
                        print("Concatenation failure for taxon \(nameR)")
                        throw DataMatrixError.concatenationError
                    }
                }
                else {
                    do {
                        let missingVec : [Double] = Array(repeating: 0.0, count: ncL)
                        let newTd = try TaxonDataContinuous(name: nameR, characterDataVector: missingVec)
                        try newTd += (tdR as! TaxonDataContinuous)
                        try lhs.addTaxonData(taxonData: newTd)
                    }
                    catch {
                        print("Concatenation failure for taxon \(nameR)")
                        throw DataMatrixError.concatenationError
                    }
                }
            }
        }
        
    }
    
    
    // append taxon data
    func addTaxonData(taxonData:TaxonData) throws {
        
        // check that the new taxon data is compatible with any
        // existing taxon data
        if self.taxonData.count == 0 {
            self.dataType = taxonData.dataType
        }
        else {
            guard taxonData.dataType == self.dataType else {
                throw DataMatrixError.incompatibleDataTypes
            }
        }
        
        // check that the states are the same
        if self.taxonData.count > 0 {
            if let td = getTaxonData(name: getTaxonIndexed(index:0) ) {
                guard taxonData.isSameStateSpace(taxonData: td) == true else {
                    throw DataMatrixError.incompatibleDataTypes
                }
            }
            else {
                throw DataMatrixError.accessError
            }
        }
        
        // check the homology
        if self.taxonData.count > 0 {
            if let td = getTaxonData(name: getTaxonIndexed(index:0) ) {
                if td.numCharacters != taxonData.numCharacters {
                    homologyEstablished = false
                }
            }
        }
        else {
            homologyEstablished = true
        }
        
        // potentially increase the size of the bitvector indicating whether a character is deleted
        if self.taxonData.count == 0 {
            for _ in 0..<taxonData.numCharacters {
                self.isCharacterDeleted += false
            }
        }
        else {
            if taxonData.numCharacters > self.isCharacterDeleted.size() {
                let n : Int = taxonData.numCharacters - self.isCharacterDeleted.size()
                for _ in 0..<n {
                    self.isCharacterDeleted += false
                }
            }
        }
        
        // add the information
        self.taxonData[taxonData.taxonName] = taxonData
        self.taxonNames.append(taxonData.taxonName)
        self.numTaxa += 1
    }
    
    // return a string with the data type
    func getDataType() -> String {
        
        return dataType.rawValue
    }
    
    // sensibly print the object's information
   override var description: String {
        
        let (ntR, nt) = getNumCharacters()
        
        var str: String = ""
        str += "DataMatrix: \(matrixName)\n"
        str += "   Data type = \(dataType)\n"
        str += "   File name = \(dataFileName)\n"
        str += "   Number of taxa = \(numTaxa)\n"
  	str += "   Number of characters = \(numberOfCharactersToString(numberOfCharacters:(ntR, nt)))\n"
        str += "   State labels = \(stateLabels)\n"
        str += "   Taxon names = \(taxonNames)\n"
        str += "   Homology established = \(homologyEstablished)\n"
        for i in 0..<taxonNames.count {
            if let td = getTaxonData(name:taxonNames[i]) {
                str += "   \(paddedTaxonName(index: i, underscore: false))   \(td.characterDataString())\n"
            }
            else {
                str += "   Could not find taxon in taxon map\n"
            }
        }
#if false
        for i in 0..<taxonData.count {
            if let td = getTaxonData(type:taxonNames[i]) {
                str += "   \(paddedTaxonName(index: i, underscore: false))   \(td.bitString())\n"
            }
            else {
                str += "   Could not find taxon in taxon map\n"
            }
        }
#endif
        str += "   Deleted taxa: \(self.getDeletedTaxaNames())\n"
        str += "   Deleted characters: \(self.getDeletedCharacters())\n"
        
        return str
    }
    
    func numberOfCharactersToString(numberOfCharacters: (ClosedRange<Int>, Int)) -> String {
              var numberCharactersString: String = ""
              let (ntR, nt) = numberOfCharacters
              if ntR.min() != ntR.max() {
                  numberCharactersString += "\(ntR)"
              }
              else {
                  numberCharactersString += "\(nt)"
              }
              return numberCharactersString
          }
    
    func numberOfCharactersToInt(numberOfCharacters: (ClosedRange<Int>, Int)) -> Int{
        let (ntR, nt) = numberOfCharacters
        return  ntR.min() != ntR.max() ? ntR.max()! : nt
    }
    
    // check to see if the index is valid
    func validIndex(rowIdx: Int, columnIdx: Int) -> Bool {
        
        if rowIdx < 0 || columnIdx < 0 {
            return false
        }
        
        if rowIdx >= self.taxonData.count {
            return false
        }
        else {
            if let td = getTaxonData(name:taxonNames[rowIdx]) {
                if columnIdx >= td.numCharacters {
                    return false
                }
            }
            else {
                return false
            }
        }
        return true
    }
    
    func getFastaString() -> String {
        var fastaString: String  = ""
        let activeTaxonNames: [String] = self.getActiveTaxaNames()
        for name in activeTaxonNames  {
            fastaString += ">\(name)\n"
            if let taxonData = self.getTaxonData(name: name) {
                fastaString += "\(taxonData.characterDataString())\n"
            }
        }
        return fastaString
    }
    
    func writeFastaFile(dataFileURL: URL) throws
      {
          let fastaString: String  = self.getFastaString()
          do {
              try fastaString.write(to: dataFileURL, atomically: false, encoding: .utf8)
          } catch  {
              throw DataMatrixError.writeError
          }
      }
      
    
    // MARK: - Counts of alleles in populations

    /// For a matrix read from a file of allele counts (a "counts file", for the polymorphism-aware
    /// models): the file as it was written. RevBayes reads it itself when a model is run
    /// (readPoMoCountFile), since what its counts become depends on the size of the virtual
    /// population the model is given. The matrix then holds, for each population and site, how
    /// many chromosomes were sampled: something to look at, and the names of the populations.
    var alleleCountsText: String?

    /// The size of the virtual population the counts are read with (the N of the PoMo models).
    var virtualPopulationSize: Int = DataMatrix.defaultVirtualPopulationSize
    static let defaultVirtualPopulationSize = 10

    var isAlleleCounts: Bool { return alleleCountsText != nil }

    /// Whether the RevBayes this application is built with can read a file of allele counts. It
    /// cannot: readPoMoCountFile ends the whole program on any counts file (in
    /// PoMoCountFileReader, a PoMoState4 is put where a PoMoState is kept; with other than four
    /// alleles PoMoState::populateWeightedStatesForMonoallelicState reads what is not there). Seen
    /// with RevBayes at fd807d10b (10 November 2026). Until that is mended in RevBayes, a model
    /// with allele counts is written as a script but not run here: running it would take the
    /// application down with it. Set this to true when the reader works again.
    static let revBayesReadsAlleleCounts = false

    /// A matrix from a file of allele counts: a first line "COUNTSFILE NPOP n NSITES m", a line of
    /// titles (CHROM POS and the names of the populations), then for each site its chromosome, its
    /// position and, for each population, the counts of the alleles with commas between them
    /// ("6,0,0,0"). Nil if the file is not one.
    class func alleleCounts(at url: URL) -> DataMatrix? {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return nil }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
        guard lines.count >= 3, lines[0].uppercased().hasPrefix("COUNTSFILE") else { return nil }
        func fields(_ line: String) -> [String] {
            return line.components(separatedBy: CharacterSet(charactersIn: " \t")).filter { !$0.isEmpty }
        }
        let titles = fields(lines[1])
        guard titles.count >= 3, titles[0].uppercased() == "CHROM", titles[1].uppercased() == "POS" else { return nil }
        let populations = Array(titles.dropFirst(2))
        guard Set(populations).count == populations.count else { return nil }
        var sampled: [[Double]] = Array(repeating: [], count: populations.count)
        for line in lines.dropFirst(2) {
            let parts = fields(line)
            guard parts.count == populations.count + 2 else { return nil }
            for (index, counts) in parts.dropFirst(2).enumerated() {
                let numbers = counts.components(separatedBy: ",").map { Int($0) }
                guard numbers.count >= 2, !numbers.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
                sampled[index].append(Double(numbers.compactMap { $0 }.reduce(0, +)))
            }
        }
        let matrix = DataMatrix(name: url.deletingPathExtension().lastPathComponent)
        for (index, population) in populations.enumerated() {
            guard let data = try? TaxonDataContinuous(name: population, characterDataVector: sampled[index]) else { return nil }
            data.dataType = .NaturalNumbers
            guard (try? matrix.addTaxonData(taxonData: data)) != nil else { return nil }
        }
        matrix.dataFileName = url.path
        matrix.alleleCountsText = text
        return matrix
    }

    // MARK: - Variants

    /// Whether a file is one of variants (VCF): by its name, or by its first line.
    class func isVariantFile(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "vcf" { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = String(data: handle.readData(ofLength: 64), encoding: .utf8) ?? ""
        return start.hasPrefix("##fileformat=VCF")
    }

    // MARK: - Counts read from a table

    /// The extension of the file the matrix is written to for RevBayes.
    var revFileExtension: String { return isAlleleCounts ? "cf" : (dataType == .NaturalNumbers ? "tsv" : "nex") }

    /// How many states a character of counts can take: 0 up to the greatest count the model allows for.
    /// It is at least one more than the greatest count in the data.
    var numberOfCountStates: Int {
        get {
            var greatest = 0.0
            for (_, data) in taxonData {
                for value in (data as? TaxonDataContinuous)?.variables ?? [] where !value.isNaN { greatest = max(greatest, value) }
            }
            return max(Int(stateLabels) ?? 0, Int(greatest) + 1, stateNames.count)
        }
        set { stateLabels = String(newValue) }
    }

    // MARK: - The names of the states

    /// What is wrong with a file of state names, or with the names for a matrix.
    struct StateNamesError: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { return message }
    }

    /// The names of the states of a matrix of counts, by state (state 0 first): the phonemes of
    /// cognate data, for example. Empty if the states have no names. The states stay numbers in
    /// the data and in the files RevBayes reads and writes; the names are for showing them.
    var stateNames: [String] = []

    /// The name of a state, or its number if the states have no names.
    func stateName(_ state: Int) -> String {
        return state >= 0 && state < stateNames.count ? stateNames[state] : String(state)
    }

    /// The file of the names of the states that is written beside a table of counts.
    static func stateNamesURL(beside dataFileURL: URL) -> URL {
        return dataFileURL.deletingLastPathComponent().appendingPathComponent(dataFileURL.deletingPathExtension().lastPathComponent + "_states.tsv")
    }

    /// A state as a sample of a run writes it, by its name: "4" is the name of state 4, and a
    /// character that can have several states, "(0,1)", is those names in parentheses. Anything
    /// else (a gap, "?", a state without a name) is left as it is.
    static func shown(_ written: String, names: [String]) -> String {
        if let state = Int(written) { return state >= 0 && state < names.count ? names[state] : written }
        guard written.hasPrefix("("), written.hasSuffix(")"), written.count > 2 else { return written }
        return "(" + written.dropFirst().dropLast().split(separator: ",").map { shown(String($0), names: names) }.joined(separator: ",") + ")"
    }

    /// The names of the states of the data that reach a tool through the arrows of its analysis
    /// (the data a model was given, for the samples of its run): those of the first matrix met
    /// that has names. Empty if there are none.
    static func stateNames(upstreamOf tool: ToolObject) -> [String] {
        for current in tools(upstreamOf: tool) {
            if let data = current as? DataTool, let names = (data.alignedDataMatrices + data.unalignedDataMatrices).first(where: { !$0.stateNames.isEmpty })?.stateNames {
                return names
            }
        }
        return []
    }

    /// A tool and the tools whose arrows lead to it, the nearest first.
    static func tools(upstreamOf tool: ToolObject) -> [ToolObject] {
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(tool)]
        var found: [ToolObject] = [tool]
        var place = 0
        while place < found.count {
            let current = found[place]
            place += 1
            for arrow in tool.analysis.arrows where arrow.to === current {
                if seen.insert(ObjectIdentifier(arrow.from)).inserted { found.append(arrow.from) }
            }
        }
        return found
    }

    /// Read a file of state names as RevBayes reads it (readCharacterDataDelimited, stateNames):
    /// on each line the number of a state, a tab, and its name. Columns after the second are
    /// passed over, and the lines can be in any order. The names are kept as they are written:
    /// a symbol written in two ways is two names.
    class func readStateNames(at url: URL) throws -> [String] {
        guard var text = try? String(contentsOf: url, encoding: .utf8) else {
            throw StateNamesError(message: "The file “\(url.lastPathComponent)” could not be read as text (UTF-8).")
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var named: [Int: String] = [:]
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        for (number, line) in lines.enumerated() where !line.isEmpty {
            let columns = line.components(separatedBy: "\t")
            guard columns.count >= 2, !columns[0].isEmpty, columns[0].count <= 9, columns[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let state = Int(columns[0]), !columns[1].isEmpty else {
                throw StateNamesError(message: "Line \(number + 1) of “\(url.lastPathComponent)” is not the number of a state, a tab, and a name.")
            }
            guard named[state] == nil else {
                throw StateNamesError(message: "State \(state) is named more than once in “\(url.lastPathComponent)”.")
            }
            named[state] = columns[1]
        }
        guard !named.isEmpty else { throw StateNamesError(message: "The file “\(url.lastPathComponent)” has no state names.") }
        var names: [String] = []
        for state in 0..<named.count {
            guard let name = named[state] else {
                throw StateNamesError(message: "State \(state) has no name in “\(url.lastPathComponent)”.")
            }
            names.append(name)
        }
        // (compared as they are written, as RevBayes compares them)
        var seen = Set<[UInt8]>()
        for name in names where !seen.insert(Array(name.utf8)).inserted {
            throw StateNamesError(message: "The state name “\(name)” is given more than once in “\(url.lastPathComponent)”.")
        }
        return names
    }

    /// Give the states of a matrix of counts their names. There has to be a name for every state
    /// that is met in the data; the model then allows for as many states as there are names.
    func setStateNames(_ names: [String]) throws {
        guard dataType == .NaturalNumbers, !isAlleleCounts else {
            throw StateNamesError(message: "“\(matrixName)” is not a matrix of states that are numbers.")
        }
        if names.isEmpty { stateNames = []; return }
        var greatest = 0.0
        for (_, data) in taxonData {
            for value in (data as? TaxonDataContinuous)?.variables ?? [] where !value.isNaN && !TaxonDataContinuous.isGap(value) { greatest = max(greatest, value) }
        }
        guard Int(greatest) < names.count else {
            throw StateNamesError(message: "“\(matrixName)” has state \(Int(greatest)), but there are only \(names.count) names (for states 0 to \(names.count - 1)).")
        }
        stateNames = names
        stateLabels = String(names.count)
    }

    /// A matrix of counts from a table: a taxon on each line, then its counts, with tabs, spaces or
    /// commas between them. A first line that holds no numbers is taken to be a heading. "?" stands
    /// for a count that is not known and "-" for a gap (see TaxonDataContinuous.gap). Nil if the file
    /// is not such a table.
    class func countsTable(at url: URL) -> DataMatrix? {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return nil }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty, !lines[0].hasPrefix("#NEXUS"), !lines[0].hasPrefix(">") else { return nil }
        let matrix = DataMatrix(name: url.deletingPathExtension().lastPathComponent)
        var width: Int?
        for (number, line) in lines.enumerated() {
            let fields: [String]
            if line.contains("\t") {
                fields = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            } else {
                fields = line.components(separatedBy: CharacterSet(charactersIn: " ,")).filter { !$0.isEmpty }
            }
            guard fields.count >= 2, !fields[0].isEmpty else { return nil }
            var counts: [Double] = []
            for field in fields.dropFirst() {
                if field == "?" { counts.append(Double.nan); continue }
                if field == "-" { counts.append(TaxonDataContinuous.gap); continue }
                guard let count = Int(field), count >= 0 else { counts = []; break }
                counts.append(Double(count))
            }
            if counts.isEmpty {
                // a heading, on the first line only
                if number == 0 && lines.count > 1 { continue }
                return nil
            }
            if let width = width, width != counts.count { return nil }
            width = counts.count
            guard matrix.taxonData[fields[0]] == nil, let data = try? TaxonDataContinuous(name: fields[0], characterDataVector: counts) else { return nil }
            data.dataType = .NaturalNumbers
            guard (try? matrix.addTaxonData(taxonData: data)) != nil else { return nil }
        }
        guard matrix.numTaxa > 0 else { return nil }
        matrix.dataFileName = url.path
        matrix.numberOfCountStates = matrix.numberOfCountStates
        return matrix
    }

    /// The matrix as a table of counts, a taxon on each line: "?" for a count that is not known, "-" for a gap.
    func writeCountsTable(dataFileURL: URL) throws {
        var text = ""
        for name in taxonNames {
            guard let data = getTaxonData(name: name) as? TaxonDataContinuous else { throw DataMatrixError.writeError }
            text += name.replacingOccurrences(of: " ", with: "_") + "\t"
                + data.variables.map { TaxonDataContinuous.isGap($0) ? "-" : ($0.isNaN ? "?" : String(Int($0))) }.joined(separator: "\t") + "\n"
        }
        do { try text.write(to: dataFileURL, atomically: true, encoding: .utf8) } catch { throw DataMatrixError.writeError }
    }

    /// Write the matrix where RevBayes will read it: counts as a table, anything else as a Nexus file.
    func writeDataFile(dataFileURL: URL) throws {
        if let counts = alleleCountsText {
            // (the file of allele counts as it was read)
            do { try counts.write(to: dataFileURL, atomically: true, encoding: .utf8) } catch { throw DataMatrixError.writeError }
        } else if dataType == .NaturalNumbers {
            try writeCountsTable(dataFileURL: dataFileURL)
            // (the names of the states, in a file beside the table)
            if !stateNames.isEmpty {
                let text = stateNames.enumerated().map { "\($0.offset)\t\($0.element)\n" }.joined()
                do { try text.write(to: DataMatrix.stateNamesURL(beside: dataFileURL), atomically: true, encoding: .utf8) } catch { throw DataMatrixError.writeError }
            }
        } else {
            try writeNexusFile(dataFileURL: dataFileURL)
        }
    }

    // write the data matrix to a file in NEXUS format
    func writeNexusFile(dataFileURL: URL) throws {
        
        // get the number of characters
        let (ntR, nt) = getNumCharacters()
        if ntR.min() != ntR.max() {
            print("The sequence lengths must be the same")
            throw DataMatrixError.writeError
        }
        
        // write the information to the file
        var str : String = ""
        str = "#NEXUS\n\n"
        str += "begin data;\n"
        str += "   dimensions ntax=\(numTaxa) nchar=\(nt);\n"
        if dataType == DataType.Standard {
            if let td = getTaxonData(name: taxonNames[0]) {
                let tds = td as! TaxonDataStandard
                str += "   format datatype=\(getDataType()) symbols=\"\(stateLabels)\" missing=\(tds.missingCharacter);\n"
            }
        }
        else {
            str += "   format datatype=\(getDataType()) missing=? gap=-;\n"
        }
        str += "   matrix\n"
        for i in 0..<taxonNames.count {
            if let td = getTaxonData(name: taxonNames[i]) {
                // A name with punctuation that means something in a Nexus file (a slash, an at-sign)
                // is written between quotes, or the file is not read back.
                var written = paddedTaxonName(index: i, underscore: true)
                if written.contains(where: { "/@()[]{};:,=*'\"`+<>\\".contains($0) }) {
                    let bare = written.trimmingCharacters(in: .whitespaces)
                    let padding = String(repeating: " ", count: max(written.count - bare.count, 0))
                    written = "'" + bare.replacingOccurrences(of: "'", with: "''") + "'" + padding
                }
                str += "   \(written)   \(td.characterDataString())\n"
            }
            else {
            str += "   \(paddedTaxonName(index: i, underscore: true))   Could not find data!!!)\n"
            }
        }
        str += "   ;\n"
        str += "end;\n\n"
        
        let data = NSData(data: str.data(using: String.Encoding.utf8, allowLossyConversion: false)!)
        do {
            try data.write(to: dataFileURL, options: .atomic)
        }
        catch {
            throw DataMatrixError.writeError
        }
        
    }
    
    // MARK: -
    
    // delete the taxon by index
    func deleteTaxon(taxonIdx: Int) {
    
        // check the index
        if taxonIdx < 0 || taxonIdx >= taxonNames.count {
            print("Deleted taxon index is out-of-range")
            return
        }
        
        // find the taxon name
        let tn : String = taxonNames[taxonIdx]
        
        // check that the taxon is not already deleted
        if isTaxonDeleted(taxon:tn) == true {
            print("Taxon \(tn) is already deleted")
            return
        }
        
        // add the taxon to the list of deleted taxa
        deletedTaxa.append(tn)
    }
    
    // delete the taxon by name
    func deleteTaxon(taxonId: String) {
    
        // check that the name is in the list of names
        if taxonNames.contains(taxonId) == false {
            print("Could not find taxon \(taxonId) in the list of taxa for this matrix")
            return
        }
        
        // check that the taxon isn't already deleted
        if deletedTaxa.contains(taxonId) == true {
            print("The taxon \(taxonId) has already been deleted")
            return
        }
        
        // delete the taxon
        deletedTaxa.append(taxonId)
    }
    
    // delete all the taxa
    func deleteAllTaxa() {
        
        for tn in taxonNames {
            deleteTaxon(taxonId:tn)
        }
    }
    
    // get the list of included taxa
    func getActiveTaxaNames() -> [String] {
        
        var activeTaxa : [String] = []
        for tn in taxonNames {
            if isTaxonDeleted(taxon: tn) == false {
                activeTaxa.append(tn)
            }
        }
        return activeTaxa
    }
    
    // get the list of deleted taxa
    func getDeletedTaxaNames() -> [String] {
        
        var delTaxa : [String] = []
        for tn in taxonNames {
            if self.isTaxonDeleted(taxon:tn) == true {
                delTaxa.append(tn)
            }
        }
        return delTaxa
    }
    
    // get taxon data
    func getTaxonData(name: String) -> TaxonData? {
        
        if let val = taxonData[name] {
            return val
        }
        else {
            print("Could not find taxon name \(name) in the data matrix")
            return nil
        }
    }
    
    // get taxon name by index
    func getTaxonIndexed(index: Int) -> String {
    
        if index < 0 || index >= taxonNames.count {
            return String()
        }
        return taxonNames[index]
    }
    
    // get all taxa, active and deleted
    func getTaxaNames() -> [String] {
        
        return taxonNames
    }
    
    // is the taxon deleted?
    func isTaxonDeleted(taxonIdx: Int) -> Bool {
    
        // check the index
        if taxonIdx < 0 || taxonIdx >= taxonNames.count {
            print("Taxon index, \(taxonIdx), is out of range")
            return false
        }
        
        // get the taxon name for that index
        let tn : String = taxonNames[taxonIdx]
        
        return isTaxonDeleted(taxon:tn)
    }
    
    // is the taxon deleted?
    func isTaxonDeleted(taxon: String) -> Bool {
    
        // check that the taxon is in the list of taxa
        if taxonNames.contains(taxon) == false {
            print("The taxon \(taxon) could not be found in the list of taxa for this matrix")
            return false
        }
        
        // check to see if the taxon is in the list of deleted taxa
        if deletedTaxa.contains(taxon) == false {
            return false
        }
        return true
    }
    
    // check for presence of taxon
    func isTaxonPresent(name: String) -> Bool {
        
        for n in taxonNames {
            if n == name {
                return true
            }
        }
        return false
    }
    
    // find the length of the longest taxon name
    func lengthOfLonestName() -> Int {
        
        var len : Int = 0
        for n in taxonNames {
            if n.count > len {
                len = n.count
            }
        }
        return len
    }
    
    // return the taxon name, padded with spaces
    func paddedTaxonName(index: Int, underscore: Bool) -> String {
        
        let maxNameLength : Int = lengthOfLonestName()
        var str : String = taxonNames[index]
        if underscore == true {
            str = str.replacingOccurrences(of: " ", with: "_")
        }
        for _ in 0..<maxNameLength-taxonNames[index].count {
            str += " "
        }
        return str
    }
    
    // restore all taxa
    func restoreAllTaxa() {
        
        deletedTaxa.removeAll()
    }
    
    // restore the taxon by index
    func restoreTaxon(taxonIdx: Int) {
        
        // check the index
        if taxonIdx < 0 || taxonIdx >= taxonNames.count {
            print("Index is out of range")
            return
        }
        
        // get the taxon name
        let tn : String = taxonNames[taxonIdx]
        
        // check to see if the taxon is deleted, and if so, delete it
        restoreTaxon(taxonId: tn)
    }
    
    // restore the taxon by name
    func restoreTaxon(taxonId: String) {
        
        // check to see if the taxon is deleted, and if so, delete it
        if isTaxonDeleted(taxon: taxonId) == true {
            if let idx = deletedTaxa.firstIndex(of: taxonId) {
                deletedTaxa.remove(at: idx)
            }
        }
        else {
            print("Taxon \(taxonId) is already restored")
        }
    }
    
    // MARK: -
    
    // delete a particular character by its index
    func deleteCharacter(characterIdx: Int) {
        
        if homologyEstablished == false {
            print("Character cannot be deleted for a matrix in which homology has not been established")
            return
        }
        
        if characterIdx >= 0 && characterIdx < self.isCharacterDeleted.size() {
            if self.isCharacterDeleted[characterIdx] == true {
                print("Character \(characterIdx) is already deleted")
            }
            else {
                self.isCharacterDeleted[characterIdx] = true
            }
        }
    }
    
    // get a list of the active (included) characters
    func getActiveCharacters() -> [Int] {
        
        var activeCharacters : [Int] = []
        if homologyEstablished == true {
            for i in 0..<self.isCharacterDeleted.size() {
                if self.isCharacterDeleted[i] == false {
                    activeCharacters.append(i)
                }
            }
        }
        return activeCharacters;
    }
    
    func getDeletedCharacters() -> [Int] {
        
        var deletedCharacters : [Int] = []
        if homologyEstablished == true {
            for i in 0..<self.isCharacterDeleted.size() {
                if self.isCharacterDeleted[i] == true {
                    deletedCharacters.append(i)
                }
            }
        }
        return deletedCharacters;
    }
    
    // get the number of characters
    func getNumCharacters() -> (ClosedRange<Int>, Int) {
        
        var r : ClosedRange<Int>
        if taxonData.count > 0 {
            var minV : Int = 0
            var maxV : Int = 0
            if let td = getTaxonData(name: taxonNames[0]) {
                minV = td.numCharacters
                maxV = td.numCharacters
            }
            for (_,td) in taxonData {
                let x : Int = td.numCharacters
                if x < minV {
                    minV = x
                }
                if x > maxV {
                    maxV = x
                }
            }
            r = minV...maxV
            return (r, minV)
        }
        else {
            let r : ClosedRange = 0...0
            return (r, 0)
        }
    }
    
    
    // restore all characters
    func restoreAllCharacters() {
        
        for i in 0..<self.isCharacterDeleted.size() {
            self.isCharacterDeleted[i] = false
        }
    }
    
    // restore a particular character by its index
    func restoreCharacter(characterIdx: Int) {
        
        if characterIdx >= 0 && characterIdx < self.isCharacterDeleted.size() {
            if self.isCharacterDeleted[characterIdx] == false {
                print("Character \(characterIdx) is already included")
            }
            else {
                self.isCharacterDeleted[characterIdx] = false
            }
        }
    }
    
}
