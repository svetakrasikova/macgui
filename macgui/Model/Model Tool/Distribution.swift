//
//  Distribution.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/30/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class Distribution: NSObject, Codable, NSCoding {
    
    
    enum Key: String {
        case name = "name"
        case domain = "domain"
        case descriptiveString = "descriptiveString"
        case parameters = "parameters"
        case revName = "revName"
        case domainDimension = "domainDimension"
    }
    
    private enum CodingKeys: String, CodingKey {
        case name
        case domain
        case descriptiveString
        case parameters
        case revName
        case domainDimension
    }
    
    enum DistributionError: Error {
        case decodingError
        case encodingError
    }
    
    
    var name: String
    var domain: String
    var descriptiveString: String
    var parameters: [Parameter]
    
    /// The name of the distribution or function in the Rev language, e.g. "dnExponential".
    var revName: String
    
    /// The dimension of the variable that is produced: 0 for a scalar, 1 for a
    /// vector, ... Nil if unknown, in which case any dimension is assumed to fit.
    var domainDimension: Int?
    
    /// Whether the distribution (or function) can define the given variable:
    /// it has to produce the variable's type, or a more specific one, in the
    /// variable's dimension.
    func canDefine(_ variable: PalettItem) -> Bool {
        guard let domainDimension = domainDimension else {
            return domain == variable.type || variable.superclasses.contains(domain)
        }
        if let variable = variable as? PaletteVariable, variable.dimension != domainDimension {
            return false
        }
        return RevBayesCatalog.shared.isType(domain, kindOf: variable.type)
    }
    
//    MARK:  -- NSCoding
    
    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: Key.name.rawValue)
        coder.encode(domain, forKey: Key.domain.rawValue)
        coder.encode(descriptiveString, forKey: Key.descriptiveString.rawValue)
        coder.encode(parameters, forKey: Key.parameters.rawValue)
        coder.encode(revName, forKey: Key.revName.rawValue)
        coder.encode(domainDimension as NSNumber?, forKey: Key.domainDimension.rawValue)

    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: Key.name.rawValue) as! String
        domain = coder.decodeObject(forKey: Key.domain.rawValue) as! String
        descriptiveString = coder.decodeObject(forKey: Key.descriptiveString.rawValue) as! String
        parameters = coder.decodeObject(forKey: Key.parameters.rawValue) as! [Parameter]
        revName = coder.decodeObject(forKey: Key.revName.rawValue) as? String ?? name
        domainDimension = (coder.decodeObject(forKey: Key.domainDimension.rawValue) as? NSNumber)?.intValue
    }
    
    required init (from decoder: Decoder) throws {
        do {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decode(String.self,    forKey: .name)
            self.domain = try container.decode(String.self,    forKey: .domain)
            self.descriptiveString  = try container.decode(String.self,    forKey: .descriptiveString)
            self.parameters = try container.decode([Parameter].self,    forKey: .parameters)
            self.revName = try container.decodeIfPresent(String.self, forKey: .revName) ?? self.name
            self.domainDimension = try container.decodeIfPresent(Int.self, forKey: .domainDimension)
            
        }
        catch {
            throw DistributionError.decodingError
        }
    }
    
}


