//
//  Parameter.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/30/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Parameter: NSObject, NSCoding, Codable {
    
    enum Key: String {
        case name = "name"
        case type = "type"
        case dimension = "dimension"
        case descriptiveString = "descriptiveString"
        case isOptional = "isOptional"
        case acceptedTypes = "acceptedTypes"
        case isEllipsis = "isEllipsis"
    }
    
    private enum CodingKeys: String, CodingKey {
        case name
        case type
        case dimension
        case descriptiveString
        case isOptional
        case acceptedTypes
        case isEllipsis
        case aliases
    }
    
    /// A type that RevBayes accepts for the parameter.
    private struct AcceptedType: Codable {
        let type: String
        let dimension: Int
    }
    
    enum ParameterError: Error {
        case decodingError
        case encodingError
    }
    
    var name: String
    var type: String
    var dimension: Int
    var descriptiveString: String
    
    /// Whether RevBayes has a default value for the parameter.
    var isOptional: Bool = false
    
    /// The types RevBayes accepts besides the primary one, in Rev notation
    /// (e.g. "RealPos[]"). Empty if only `type` and `dimension` are accepted.
    var acceptedTypes: [String] = []

    /// Whether the parameter stands for any number of further values ("..."),
    /// which are written without a name: v(a, b, c).
    var isEllipsis: Bool = false

    /// Every name RevBayes takes the parameter by, the first being its usual
    /// one. Which is used can matter: a tree's "rootAge" or its "originAge".
    var aliases: [String] = []

    /// A copy, for a function that is given several values where it says "...".
    func copy() -> Parameter {
        let made = Parameter(name: name, type: type, dimension: dimension, description: descriptiveString)
        made.isOptional = isOptional
        made.acceptedTypes = acceptedTypes
        made.isEllipsis = isEllipsis
        made.aliases = aliases
        return made
    }
    
    /// Whether a variable of the given type and dimension can be used for the parameter.
    func accepts(type variableType: String, superclasses: [String], dimension variableDimension: Int) -> Bool {
        var candidates = acceptedTypes
        if candidates.isEmpty {
            candidates = [type + String(repeating: "[]", count: dimension)]
        }
        let suffix = String(repeating: "[]", count: variableDimension)
        for candidate in candidates {
            if candidate == variableType + suffix {
                return true
            }
            if superclasses.contains(where: { candidate == $0 + suffix }) {
                return true
            }
        }
        return false
    }
    
    init(name: String, type: String, dimension: Int, description: String) {
        
        self.name = name
        self.type = type
        self.dimension = dimension
        self.descriptiveString = description
    }
  
//    MARK: -- NSCoding
    
    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: Key.name.rawValue)
        coder.encode(type, forKey: Key.type.rawValue)
        coder.encode(dimension, forKey: Key.dimension.rawValue)
        coder.encode(descriptiveString, forKey: Key.descriptiveString.rawValue)
        coder.encode(isOptional, forKey: Key.isOptional.rawValue)
        coder.encode(acceptedTypes, forKey: Key.acceptedTypes.rawValue)
        coder.encode(isEllipsis, forKey: Key.isEllipsis.rawValue)
        coder.encode(aliases, forKey: "aliases")
    }
    
    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: Key.name.rawValue) as! String
        type = coder.decodeObject(forKey: Key.type.rawValue) as! String
        dimension = coder.decodeInteger(forKey: Key.dimension.rawValue)
        descriptiveString = coder.decodeObject(forKey: Key.descriptiveString.rawValue) as! String
        isOptional = coder.decodeBool(forKey: Key.isOptional.rawValue)
        acceptedTypes = coder.decodeObject(forKey: Key.acceptedTypes.rawValue) as? [String] ?? []
        isEllipsis = coder.decodeBool(forKey: Key.isEllipsis.rawValue)
        aliases = coder.decodeObject(forKey: "aliases") as? [String] ?? []
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(type, forKey: .type)
        try container.encode(dimension, forKey: .dimension)
        try container.encode(descriptiveString, forKey: .descriptiveString)
        try container.encode(isOptional, forKey: .isOptional)
    }
    
    required init (from decoder: Decoder) throws {
           do {
               let container = try decoder.container(keyedBy: CodingKeys.self)
               self.name = try container.decode(String.self,    forKey: .name)
               self.type = try container.decode(String.self,    forKey: .type)
               self.dimension = try container.decode(Int.self,  forKey: .dimension)
               self.descriptiveString  = try container.decode(String.self,    forKey: .descriptiveString)
               self.isOptional = try container.decodeIfPresent(Bool.self, forKey: .isOptional) ?? false
               let accepted = try container.decodeIfPresent([AcceptedType].self, forKey: .acceptedTypes) ?? []
               self.acceptedTypes = accepted.map { $0.type + String(repeating: "[]", count: $0.dimension) }
               self.isEllipsis = try container.decodeIfPresent(Bool.self, forKey: .isEllipsis) ?? false
               self.aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
               
           }
           catch {
               throw ParameterError.decodingError
           }
       }
    
    
}
