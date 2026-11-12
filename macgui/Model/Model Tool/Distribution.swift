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
        case aliases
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
    
    /// Other names RevBayes knows the distribution or function by (treeAssembly for fnTreeAssembly, say).
    var aliases: [String] = []
    
    /// The operators that RevBayes keeps as functions under an internal name.
    static let operatorSymbols: [String: String] = ["_add": "+", "_sub": "-", "_mul": "*", "_div": "/", "_uminus": "-",
                                                    "_lt": "<", "_le": "<=", "_eq": "==", "_ne": "!=", "_ge": ">=", "_gt": ">", "[]": "[]"]
    
    /// The symbol, if this is an operator rather than a function called by name.
    var operatorSymbol: String? {
        return Distribution.operatorSymbols[revName]
    }
    
    /// What the user reads for the function: its Rev name, or for an operator how it is written.
    var displayName: String {
        if isAlias { return "a (the same value, under another name)" }
        if let method = methodName { return "a.\(method)()" }
        guard let symbol = operatorSymbol else { return revName }
        if symbol == "[]" { return "a[i]  (one element)" }
        return parameters.count == 1 ? "\(symbol) a" : "a \(symbol) b"
    }
    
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
        coder.encode(aliases, forKey: "aliases")

    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: Key.name.rawValue) as! String
        domain = coder.decodeObject(forKey: Key.domain.rawValue) as! String
        descriptiveString = coder.decodeObject(forKey: Key.descriptiveString.rawValue) as! String
        parameters = coder.decodeObject(forKey: Key.parameters.rawValue) as! [Parameter]
        revName = coder.decodeObject(forKey: Key.revName.rawValue) as? String ?? name
        domainDimension = (coder.decodeObject(forKey: Key.domainDimension.rawValue) as? NSNumber)?.intValue
        aliases = coder.decodeObject(forKey: "aliases") as? [String] ?? []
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
            self.aliases = (try? container.decodeIfPresent([String].self, forKey: .aliases)) ?? []
            
        }
        catch {
            throw DistributionError.decodingError
        }
    }
    

    /// A copy whose parameters go by other names of theirs (originAge for
    /// rootAge), as a script gave them. The same distribution if none differs.
    func naming(_ names: [Int: String]) -> Distribution {
        let changed = names.filter { $0.key < parameters.count && parameters[$0.key].name != $0.value }
        guard !changed.isEmpty,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: false),
              let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return self }
        unarchiver.requiresSecureCoding = false
        guard let made = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Distribution else { return self }
        for (index, name) in changed { made.parameters[index].name = name }
        return made
    }

    /// A copy with the "..." parameter written out as so many parameters, for
    /// a variable defined by a function that was given that many values there.
    func expandingEllipsis(to count: Int) -> Distribution? {
        guard let index = parameters.firstIndex(where: { $0.isEllipsis }),
              let data = try? NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: false),
              let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = false
        guard let made = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Distribution else { return nil }
        let pattern = made.parameters[index]
        made.parameters.replaceSubrange(index...index, with: (0..<max(count, 0)).map { _ in pattern.copy() })
        return made
    }
}
