//
//  Plate.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/2/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

@objcMembers

class Plate: Loop {
    
    enum IteratorRange: Int {
        case number
        case numberMatrices
        case numberChar
        case numberTaxa
        case numberBranches
    }
    
    enum NumBrFunction: Int {
        case rooted, unrooted
    }
    
    
    enum CodingKeys: String {
        case rangeType, assignedMatrix, numBranchesFunc
    }
    
    override var outerLoop: Loop? {
        didSet {
            guard self.rangeType !=  Plate.IteratorRange.numberBranches.rawValue else { return }
            self.rangeType = Plate.IteratorRange.number.rawValue
        }
    }
    
    dynamic var rangeType: Int = IteratorRange.number.rawValue {
        didSet {
            let rangeType = rangeType
            if rangeType != IteratorRange.numberBranches.rawValue {
                assignedMatrix = nil
            }
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    dynamic var assignedMatrix: DataMatrix? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var assignedNumTaxa: Int? {
        return assignedMatrix?.numTaxa
    }
    
    dynamic var numBranchesFunc: Int = NumBrFunction.rooted.rawValue {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    
    override init(frameOnCanvas: NSRect, analysis: Analysis, index: String){
        super.init(frameOnCanvas: frameOnCanvas, analysis: analysis, index: index)
    }
    
    override func encode(with coder: NSCoder) {
        coder.encode(rangeType, forKey: CodingKeys.rangeType.rawValue)
        coder.encode(assignedMatrix, forKey: CodingKeys.assignedMatrix.rawValue)
        coder.encode(numBranchesFunc, forKey: CodingKeys.numBranchesFunc.rawValue)
        super.encode(with: coder)
    }
    
    required init?(coder decoder: NSCoder) {
        rangeType = decoder.decodeInteger(forKey: CodingKeys.rangeType.rawValue)
        assignedMatrix = decoder.decodeObject(forKey: CodingKeys.assignedMatrix.rawValue) as? DataMatrix
        numBranchesFunc = decoder.decodeInteger(forKey: CodingKeys.numBranchesFunc.rawValue)
        super.init(coder: decoder)
    }
    
    
    /// The size of a plate over the alignments, the characters or the taxa, as the data of the
    /// model is now. Nothing for a plate of another kind, and nothing while the data does not
    /// give one number: no alignment, or, for the characters and the taxa, more than one.
    func sizeFromData(_ matrices: [DataMatrix]) -> Int? {
        switch rangeType {
        case IteratorRange.numberMatrices.rawValue:
            return matrices.isEmpty ? nil : matrices.count
        case IteratorRange.numberChar.rawValue:
            guard matrices.count == 1 else { return nil }
            return matrices[0].numberOfCharactersToInt(numberOfCharacters: matrices[0].getNumCharacters())
        case IteratorRange.numberTaxa.rawValue:
            guard matrices.count == 1 else { return nil }
            return matrices[0].numTaxa
        default:
            return nil
        }
    }

    /// Whether the size of the plate comes from the alignments, the characters or the taxa.
    var takesSizeFromData: Bool {
        return [IteratorRange.numberMatrices, .numberChar, .numberTaxa].map { $0.rawValue }.contains(rangeType)
    }

    /// Set the size of such a plate from the data, so that what the plate shows, prints and
    /// loops over is the same number.
    func followData(_ matrices: [DataMatrix]) {
        if let size = sizeFromData(matrices), size >= 1, size != upperRange { upperRange = size }
    }

    func setNumBranchesUpperRange() {
        guard let numTaxa = self.assignedNumTaxa else { return }
        let rooted = self.numBranchesFunc == Plate.NumBrFunction.rooted.rawValue
        upperRange = Tree.numBranches(numLeaves: numTaxa, rooted: rooted)
    }
}
