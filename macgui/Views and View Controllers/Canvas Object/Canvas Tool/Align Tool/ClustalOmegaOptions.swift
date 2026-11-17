//
//  ClustalOmegaOptions.swift
//  macgui
//
//  Created by Svetlana Krasikova on 7/7/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

@objcMembers
class ClustalOmegaOptions: NSObject, NSCoding {
   
    // MARK: - Coding Keys
    
    private enum CodingKeys: String {
        
        case dealign
        case mbedClusteringGuideTree
        case mbedClusteringIteration
        case numberCombinedIter
        case maxGuideTreeIter
        case maxHMMIter
        case order
    }
    
    // MARK: - Errors
       
    enum ClustalOmegaOptionsError: Error {
           case encodingError
           case decodingError
       }
       
       // MARK: - Clustal Command Options
       
    enum Dealign: Int { case yes, no }
    enum Order: String { case aligned = "tree-order", input = "input-order" }
    enum MBEDClusteringGuideTree: Int { case yes, no }
    enum MBEDClusteringIteration: Int { case yes, no }
    enum NumberCombinedIter: Int { case integerValue }
    enum MAXGuideTreeIter: Int { case integerValue }
    enum MAXHMMIter: Int { case integerValue }
       
       // MARK: - Clustal Command Variables
       
    var dealign = Dealign.no.rawValue
    var order = Order.aligned
    var mbedClusteringGuideTree = MBEDClusteringGuideTree.yes.rawValue
    var mbedClusteringIteration = MBEDClusteringIteration.yes.rawValue
    var numberCombinedIter = 0
    var maxGuideTreeIter = 0
    var maxHMMIter = 0
    /// The kind of sequences: 0 lets Clustal tell, or protein, DNA, RNA.
    var sequenceType = 0
    static let sequenceTypes: [(title: String, argument: String?)] = [("Auto", nil), ("Protein", "Protein"), ("DNA", "DNA"), ("RNA", "RNA")]
    /// The most sequences in a cluster of the mBed guide tree. 0 leaves it to Clustal (100).
    var clusterSize = 0
    /// Whether the distances of aligned sequences are corrected (Kimura), in iterations.
    var usesKimura = false
    /// The number of processors. 0 leaves it to Clustal.
    var threads = 0
    /// Arguments typed by hand, which are given to Clustal after those of the options.
    var extraArguments = ""

       
    let dealignArg = "--dealign"
    let infileArg = "--infile="
    let outfileArg = "--outfile="
    let orderArg =  "--output-order="
    let mbedClusteringGuideTreeArg = "--full"
    let mbedClusteringIterationArg  = "--full-iter"
    let numberCombinedIterArg = "--iter="
    let maxGuideTreeIterArg = "--max-guidetree-iterations="
    let maxHMMIterArg = "--max-hmm-iterations="
    let forceOverwritingArg = "--force"

    
    
    var args: [String] = []
       
    
    // MARK: -
    
    override init() {
        
        super.init()
    }
    
    
    func encode(with coder: NSCoder) {
        
        coder.encode(dealign, forKey: CodingKeys.dealign.rawValue)
        coder.encode(order.rawValue, forKey: CodingKeys.order.rawValue)
        coder.encode(mbedClusteringGuideTree, forKey: CodingKeys.mbedClusteringGuideTree.rawValue)
        coder.encode(mbedClusteringIteration, forKey: CodingKeys.mbedClusteringIteration.rawValue)
        coder.encode(numberCombinedIter, forKey: CodingKeys.numberCombinedIter.rawValue)
        coder.encode(maxGuideTreeIter, forKey: CodingKeys.maxGuideTreeIter.rawValue)
        coder.encode(maxHMMIter, forKey: CodingKeys.maxHMMIter.rawValue)
        coder.encode(sequenceType, forKey: "sequenceType")
        coder.encode(clusterSize, forKey: "clusterSize")
        coder.encode(usesKimura, forKey: "usesKimura")
        coder.encode(threads, forKey: "threads")
        coder.encode(extraArguments, forKey: "extraArguments")
    }
    
    required init?(coder: NSCoder) {
        dealign =  coder.decodeInteger(forKey: CodingKeys.dealign.rawValue)
        order =  Order(rawValue: coder.decodeObject(forKey: CodingKeys.order.rawValue) as! String) ?? Order.aligned
        mbedClusteringGuideTree =  coder.decodeInteger(forKey: CodingKeys.mbedClusteringGuideTree.rawValue)
        mbedClusteringIteration =  coder.decodeInteger(forKey: CodingKeys.mbedClusteringIteration.rawValue)
        numberCombinedIter = coder.decodeInteger(forKey: CodingKeys.numberCombinedIter.rawValue)
        maxHMMIter = coder.decodeInteger(forKey: CodingKeys.maxHMMIter.rawValue)
        maxGuideTreeIter = coder.decodeInteger(forKey: CodingKeys.maxGuideTreeIter.rawValue)
        // (a document from before has none of these)
        sequenceType = coder.decodeInteger(forKey: "sequenceType")
        clusterSize = coder.decodeInteger(forKey: "clusterSize")
        usesKimura = coder.decodeBool(forKey: "usesKimura")
        threads = coder.decodeInteger(forKey: "threads")
        extraArguments = coder.decodeObject(forKey: "extraArguments") as? String ?? ""
    }
    
       
    
    func revertToFactorySettings() {
        
        dealign = Dealign.no.rawValue
        order = Order.aligned
        mbedClusteringGuideTree = MBEDClusteringGuideTree.yes.rawValue
        mbedClusteringIteration = MBEDClusteringIteration.yes.rawValue
        numberCombinedIter = 0
        maxGuideTreeIter = 0
        maxHMMIter = 0
        sequenceType = 0
        clusterSize = 0
        usesKimura = false
        threads = 0
        extraArguments = ""
    }
    
    func addArg(_ prefix: String, value: String = "") {
            self.args.append(prefix)
            self.args.append(value)
        }
        
        func addArgs(inFile: String, outFile: String) {
            args = []
            args.append(infileArg + inFile)
            args.append(outfileArg + outFile)
            args.append(orderArg + order.rawValue)
            // 0 is "not set". (A maximum of 0, given to Clustal, lets it make no
            // iterations at all, whatever the number of combined iterations.)
            if numberCombinedIter > 0 { args.append(numberCombinedIterArg + String(describing: numberCombinedIter)) }
            if maxGuideTreeIter > 0 { args.append(maxGuideTreeIterArg + String(describing: maxGuideTreeIter)) }
            if maxHMMIter > 0 { args.append(maxHMMIterArg + String(describing: maxHMMIter)) }
            args.append(forceOverwritingArg)
            
            if dealign == Dealign.yes.rawValue { args.append(dealignArg) }
            // mBed clustering is what Clustal does unless it is told to use the full
            // matrix of distances: the arguments turn it off
            if mbedClusteringIteration == MBEDClusteringIteration.no.rawValue { args.append(mbedClusteringIterationArg) }
            if mbedClusteringGuideTree == MBEDClusteringGuideTree.no.rawValue { args.append(mbedClusteringGuideTreeArg) }
            if ClustalOmegaOptions.sequenceTypes.indices.contains(sequenceType), let type = ClustalOmegaOptions.sequenceTypes[sequenceType].argument {
                args.append("--seqtype=" + type)
            }
            if clusterSize > 0 { args.append("--cluster-size=" + String(clusterSize)) }
            if usesKimura { args.append("--use-kimura") }
            if threads > 0 { args.append("--threads=" + String(threads)) }
            args += splitArguments(extraArguments)
        }

    /// Options with the same settings, for an editor to change without changing these.
    func copyOfOptions() -> ClustalOmegaOptions {
        let copy = ClustalOmegaOptions()
        copy.dealign = dealign
        copy.order = order
        copy.mbedClusteringGuideTree = mbedClusteringGuideTree
        copy.mbedClusteringIteration = mbedClusteringIteration
        copy.numberCombinedIter = numberCombinedIter
        copy.maxGuideTreeIter = maxGuideTreeIter
        copy.maxHMMIter = maxHMMIter
        copy.sequenceType = sequenceType
        copy.clusterSize = clusterSize
        copy.usesKimura = usesKimura
        copy.threads = threads
        copy.extraArguments = extraArguments
        return copy
    }

    /// Whether other options have the same settings.
    func hasSameSettings(as other: ClustalOmegaOptions) -> Bool {
        return dealign == other.dealign && order == other.order
            && mbedClusteringGuideTree == other.mbedClusteringGuideTree && mbedClusteringIteration == other.mbedClusteringIteration
            && numberCombinedIter == other.numberCombinedIter && maxGuideTreeIter == other.maxGuideTreeIter && maxHMMIter == other.maxHMMIter
            && sequenceType == other.sequenceType && clusterSize == other.clusterSize && usesKimura == other.usesKimura
            && threads == other.threads && extraArguments == other.extraArguments
    }
    
    override func validateValue(_ ioValue: AutoreleasingUnsafeMutablePointer<AnyObject?>, forKey inKey: String) throws {
        
        let domain = "UserInputValidationErrorDomain"
        let code = 0
        
        switch inKey {
            
        case CodingKeys.numberCombinedIter.rawValue:
            if let s = ioValue.pointee as? String {
                if Int(s) == nil || Int(s)! > 5 || Int(s)! < 0 {
                    let userInfo = [NSLocalizedDescriptionKey: "Number of combined iterations must be an number between 0 and 5"]
                    throw NSError(domain: domain,
                                  code: code,
                                  userInfo: userInfo)
                }
            }
        case CodingKeys.maxGuideTreeIter.rawValue:
            if let s = ioValue.pointee as? String {
                if Int(s) == nil || Int(s)! > 5 || Int(s)! < 0 {
                    let userInfo = [NSLocalizedDescriptionKey: "Max Guide Tree Iterations value must be an integer between 0 and 5"]
                    throw NSError(domain: domain,
                                  code: code,
                                  userInfo: userInfo)
                }
            }
        case CodingKeys.maxHMMIter.rawValue:
            if let s = ioValue.pointee as? String {
                if Int(s) == nil || Int(s)! > 5 || Int(s)! < 0 {
                    let userInfo = [NSLocalizedDescriptionKey: "Max HMM Iterations value must be an integer between 0 and 5"]
                    throw NSError(domain: domain,
                                  code: code,
                                  userInfo: userInfo)
                }
            }
            
        default: break
        }
    }
    

}

// The options by name, for the form of the window of the tool.
extension ClustalOmegaOptions: AlignmentOptionSet {

    func optionValue(_ key: String) -> Any? {
        switch key {
        case "order": return order == .input ? 1 : 0
        case "dealign": return dealign == Dealign.yes.rawValue
        case "mbedClusteringGuideTree": return mbedClusteringGuideTree == MBEDClusteringGuideTree.yes.rawValue
        case "mbedClusteringIteration": return mbedClusteringIteration == MBEDClusteringIteration.yes.rawValue
        case "numberCombinedIter": return numberCombinedIter
        case "maxGuideTreeIter": return maxGuideTreeIter
        case "maxHMMIter": return maxHMMIter
        case "sequenceType": return sequenceType
        case "clusterSize": return clusterSize
        case "usesKimura": return usesKimura
        case "threads": return threads
        case "extraArguments": return extraArguments
        default: return nil
        }
    }

    func setOptionValue(_ value: Any, for key: String) {
        let whole = (value as? Int) ?? 0, yes = (value as? Bool) ?? false
        switch key {
        case "order": order = whole == 1 ? .input : .aligned
        case "dealign": dealign = yes ? Dealign.yes.rawValue : Dealign.no.rawValue
        case "mbedClusteringGuideTree": mbedClusteringGuideTree = yes ? MBEDClusteringGuideTree.yes.rawValue : MBEDClusteringGuideTree.no.rawValue
        case "mbedClusteringIteration": mbedClusteringIteration = yes ? MBEDClusteringIteration.yes.rawValue : MBEDClusteringIteration.no.rawValue
        case "numberCombinedIter": numberCombinedIter = whole
        case "maxGuideTreeIter": maxGuideTreeIter = whole
        case "maxHMMIter": maxHMMIter = whole
        case "sequenceType": sequenceType = whole
        case "clusterSize": clusterSize = whole
        case "usesKimura": usesKimura = yes
        case "threads": threads = whole
        case "extraArguments": extraArguments = (value as? String) ?? ""
        default: break
        }
    }

    func copiedOptions() -> AlignmentOptionSet { return copyOfOptions() }

    func sameSettings(as other: AlignmentOptionSet) -> Bool {
        return (other as? ClustalOmegaOptions).map { hasSameSettings(as: $0) } ?? false
    }
}

