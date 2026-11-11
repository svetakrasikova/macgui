//
//  RevBayesCatalog.swift
//  macgui
//
//  The variable types, distributions and functions that RevBayes offers for
//  building models. Read once from the RevBayes core through the bridge.
//

import Cocoa

final class RevBayesCatalog {

    static let shared = RevBayesCatalog()

    /// The variable types offered on the Model Tool palette.
    private(set) var variables: [PaletteVariable] = []

    /// The distributions that can be assigned to a random variable.
    private(set) var distributions: [Distribution] = []

    /// The functions that can define a deterministic variable.
    private(set) var functions: [Distribution] = []

    /// The proposals RevBayes has for updating random variables during MCMC.
    private(set) var moves: [Distribution] = []

    /// The methods of variables, each as a function of the variable it is of (see `Distribution.methodName`).
    private(set) var methods: [Distribution] = []

    /// The monitors RevBayes has for recording an analysis.
    private(set) var monitors: [Distribution] = []

    /// False if the core could not be queried and the built-in examples are used instead.
    private(set) var isFromCore: Bool = false

    private var superclassesByType: [String: [String]] = [:]

    private struct CoreCatalog: Decodable {
        let types: [PaletteVariable]
        let distributions: [Distribution]
        let functions: [Distribution]
        let moves: [Distribution]?
        let monitors: [Distribution]?
        let methods: [Distribution]?
    }

    private init() {
        if !loadFromCore() {
            print("The model catalog could not be read from the RevBayes core. Using built-in examples.")
            loadExamples()
        }
        for variable in variables where superclassesByType[variable.type] == nil {
            superclassesByType[variable.type] = variable.superclasses
        }
    }

    // MARK: - Type hierarchy

    /// The types that `type` derives from, nearest first.
    func superclasses(of type: String) -> [String] {
        return superclassesByType[type] ?? []
    }

    /// Whether a value of type `type` can be used where `other` is expected.
    func isType(_ type: String, kindOf other: String) -> Bool {
        return type == other || superclasses(of: type).contains(other)
    }

    // MARK: - Moves

    /// The Rev names of the moves that can update a variable of the given type
    /// on their own: moves whose only required argument accepts the variable.
    func moveNames(forType type: String, dimension: Int) -> [String] {
        let superclasses = self.superclasses(of: type)
        var names: [String] = []
        for move in moves {
            let required = move.parameters.filter { !$0.isOptional }
            guard required.count == 1, let first = move.parameters.first, !first.isOptional else { continue }
            if first.accepts(type: type, superclasses: superclasses, dimension: dimension), !names.contains(move.revName) {
                names.append(move.revName)
            }
        }
        return names
    }

    // MARK: - Loading

    private func loadFromCore() -> Bool {

        guard let appDelegate = NSApp.delegate as? AppDelegate else { return false }
        let json = appDelegate.coreBridge.getModelCatalog() ?? ""
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return false }

        do {
            let catalog = try JSONDecoder().decode(CoreCatalog.self, from: data)
            guard !catalog.types.isEmpty, !catalog.distributions.isEmpty else { return false }
            variables = catalog.types.sorted {
                $0.type == $1.type ? $0.dimension < $1.dimension : $0.type.localizedStandardCompare($1.type) == .orderedAscending
            }
            distributions = RevBayesCatalog.sortedWithUniqueNames(catalog.distributions)
            // the methods RevBayes says its variables have; those written down here if it says none
            // together with those a distribution adds to its variable, which RevBayes cannot be asked for
            let listed = catalog.methods ?? []
            let names = Set(listed.map { $0.revName })
            // (named apart together with the functions: a menu of functions lists both)
            let all = RevBayesCatalog.sortedWithUniqueNames(catalog.functions + listed + RevBayesCatalog.methods.filter { !names.contains($0.revName) })
            methods = all.filter { $0.methodName != nil }
            functions = all.filter { $0.methodName == nil } + methods
            moves = (catalog.moves ?? []).sorted { $0.revName.localizedStandardCompare($1.revName) == .orderedAscending }
            monitors = (catalog.monitors ?? []).sorted { $0.revName.localizedStandardCompare($1.revName) == .orderedAscending }
            isFromCore = true
            return true
        } catch {
            return false
        }
    }

    /// RevBayes overloads some names (dnNormal with and without bounds, sum for
    /// each number type). The user picks by name, so overloads are told apart
    /// by their parameter lists and, if that is not enough, by what they produce.
    private static func sortedWithUniqueNames(_ list: [Distribution]) -> [Distribution] {

        func duplicated(_ list: [Distribution]) -> [Distribution] {
            var count: [String: Int] = [:]
            for d in list {
                count[d.name, default: 0] += 1
            }
            return list.filter { count[$0.name]! > 1 }
        }

        for d in list where d.operatorSymbol != nil || d.methodName != nil {
            d.name = d.displayName      // as it is written: "a + b", "a.treeLength()"
        }
        for d in duplicated(list) {
            let signature = d.parameters.map { $0.name + ": " + $0.type + String(repeating: "[]", count: $0.dimension) }.joined(separator: ", ")
            d.name = "\(d.displayName) (\(signature))"
        }
        for d in duplicated(list) {
            d.name += " \u{2192} " + d.domain + String(repeating: "[]", count: d.domainDimension ?? 0)
        }
        var used: [String: Int] = [:]
        for d in duplicated(list) {
            used[d.name, default: 0] += 1
            if used[d.name]! > 1 {
                d.name += " #\(used[d.name]!)"
            }
        }
        return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func loadExamples() {

        func decode<T: Decodable>(_ strings: [String]) -> [T] {
            return strings.compactMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
        }
        let list = PaletteVariableList()
        for variable: PaletteVariable in decode(TestDataConstants.mockPaletteItems) {
            list.addVariableToList(variable: variable)
        }
        variables = list.variables
        distributions = decode(TestDataConstants.mockDistributions)
        functions = decode(TestDataConstants.mockFunctions)
        isFromCore = false
    }
}
