//
//  TaxonDataContinuous.swift
//  data-model-sveta
//
//  Created by Svetlana Krasikova on 10/17/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Foundation

class TaxonDataContinuous: TaxonData {
    
    internal var variables : [Double]

    /// A gap in a row of counts ("-" in a table): the taxon has no character here. It is not a
    /// number, as a missing value ("?", Double.nan) is not, so everything that passes over missing
    /// values passes over gaps too; isGap tells the two apart. RevBayes treats a gap and a missing
    /// value alike under most models, but not under a model of insertion and deletion
    /// (dnPhyloTKF91), where "?" is a residue whose state is not known.
    static let gap = Double(nan: 0x67, signaling: false)

    /// Whether a value is a gap (and not a missing value or a number).
    static func isGap(_ value: Double) -> Bool {
        return value.isNaN && value.bitPattern == gap.bitPattern
    }

    // MARK: -
    
    private enum CodingKeys: String, CodingKey {
        
        case variables
        case gaps
    }
    
    // MARK: - Initializers

      init() {
        self.variables = []
        super.init(numStates: 0, numFlags: 0)
      }

      init(name: String, characterDataVector: [Double]) throws {

          self.variables = []
          for x in characterDataVector {
              self.variables.append(x)
          }
          super.init(numStates: 0, numFlags: 0, taxonName: name)
            self.numCharacters = self.variables.count
      }
      
    required init(from decoder: Decoder) throws {
        
        do {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.variables = try container.decode([Double].self, forKey: .variables)
            try super.init(from: container.superDecoder())
        }
        catch {
            throw TaxonDataError.decodingError
        }
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(variables, forKey: CodingKeys.variables.rawValue)
        // (the places of the gaps are saved by themselves: an archive need not keep which value that is not a number it was)
        let gaps = variables.indices.filter { TaxonDataContinuous.isGap(variables[$0]) }
        if !gaps.isEmpty { coder.encode(gaps, forKey: CodingKeys.gaps.rawValue) }
    }
    
    required init?(coder: NSCoder) {
        variables = coder.decodeObject(forKey: CodingKeys.variables.rawValue) as! [Double]
        for place in (coder.decodeObject(forKey: CodingKeys.gaps.rawValue) as? [Int]) ?? [] where variables.indices.contains(place) {
            variables[place] = TaxonDataContinuous.gap
        }
        super.init(coder: coder)
    }
    
      override func encode(to encoder: Encoder) throws {

          do {
              var container = encoder.container(keyedBy: CodingKeys.self)
              try container.encode(variables, forKey: .variables)
              try super.encode(to:container.superEncoder())
          }
          catch {
              throw TaxonDataError.encodingError
          }
      }
      
      override func copy(with zone: NSZone? = nil) -> Any {
      
          do {
              let copy = try TaxonDataContinuous(name: taxonName, characterDataVector: self.variables)
              copy.dataType = dataType
              return copy
          }
          catch {
              return TaxonDataContinuous()
          }
      }
    
    /// The values of the characters, with spaces between them; "?" for one that is missing and "-" for a gap.
    override func characterDataString() -> String {
        // counts are whole numbers
        if dataType == .NaturalNumbers { return variables.map { TaxonDataContinuous.isGap($0) ? "-" : ($0.isNaN ? "?" : String(Int($0))) }.joined(separator: " ") }
        return variables.map { TaxonDataContinuous.isGap($0) ? "-" : ($0.isNaN ? "?" : "\($0)") }.joined(separator: " ")
    }

    // MARK: - Operators
    
    
    /// Override the `+=` operator allowing concatenation of two taxon data.
    static func +=(lhs: TaxonDataContinuous, rhs: TaxonDataContinuous) throws {
        
        // check that they have the same name
        guard lhs.taxonName == rhs.taxonName else {
            print("Cannot concatenate taxon information if the names differ (\(lhs.taxonName) and \(rhs.taxonName))")
            throw TaxonDataError.concatenationError
        }
        
        for x in rhs.variables {
            lhs.variables.append(x)
        }
        lhs.numCharacters += rhs.numCharacters
    }
    
    static func +(firstTd: TaxonDataContinuous, secondTd: TaxonDataContinuous) throws -> Any?   {
        let result = firstTd.copy() as! TaxonData
        result += secondTd
        return result
        
    }
    

    static func +=(lhs: TaxonDataContinuous, newVal: Double) throws {
    
        lhs.variables.append(newVal)
        lhs.numCharacters += 1
    }
    
}
