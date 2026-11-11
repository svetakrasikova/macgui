//
//  ModelRevGenerator.swift
//  macgui
//
//  Turns the graph built in the Model Tool into Rev code.
//

import Cocoa

/// Why a model could not be turned into Rev code.
enum ModelRevError: Error, LocalizedError {

    case emptyModel
    case problems([String])

    var errorDescription: String? {
        switch self {
        case .emptyModel:
            return "The model is empty."
        case .problems(let list):
            return list.joined(separator: "\n")
        }
    }
}

/// The Rev code for a model, with what an analysis needs to know about it.
struct ModelRevScript {

    /// Reads the data, declares the variables and, if asked for, their moves.
    var lines: [String] = []

    /// The Rev name of a variable of the model, to hand to `model()`.
    var anyVariable: String = ""

    /// The Rev name of the tree to sample, if the model has a tree.
    var treeVariable: String?

    /// Random variables for which no move is known, so they will not be sampled.
    var variablesWithoutMoves: [String] = []

    /// The alignments the script reads, with the file each has to be written to.
    var dataFiles: [(matrix: DataMatrix, url: URL)] = []

    /// The random variables that are not observed, and so are sampled.
    var sampledVariables: [SampledVariable] = []

    /// The Rev name and the type of every variable of the model.
    var variables: [(name: String, type: String)] = []

    /// The random variables that hold character data (alignments).
    var dataVariables: [String] = []

    /// The Rev name given to each variable of the graph.
    var nodeNames: [ObjectIdentifier: String] = [:]

    var text: String {
        return lines.joined(separator: "\n") + "\n"
    }
}

/// A random variable of the model whose value is sampled during MCMC.
struct SampledVariable {
    /// Its Rev name. A variable on a plate is named once, for all its elements.
    var name: String
    var type: String
    var dimension: Int
    /// The moves proposed for it when the user has not chosen any.
    var defaultMoves: [(revName: String, weight: Double)]
}

class ModelRevGenerator {

    let model: Model

    /// The directory the alignments are written to for RevBayes to read.
    let dataDirectory: URL

    /// Whether to propose a move for every random variable that is not observed.
    let includeMoves: Bool

    /// For simulation: observed variables are not clamped to their data, so
    /// that RevBayes draws a value for them from the model.
    var ignoreObservations: Bool = false

    /// The moves to use for a variable, by its Rev name, in place of the
    /// defaults. A variable that is missing here gets its default moves.
    var chosenMoves: [String: [(revName: String, weight: Double)]]?

    private var names: [ObjectIdentifier: String] = [:]
    private var dataNames: [ObjectIdentifier: String] = [:]
    private var problems: [String] = []
    private var script = ModelRevScript()

    static let treeTypes: Set<String> = ["Tree", "BranchLengthTree", "TimeTree"]

    init(model: Model, dataDirectory: URL, includeMoves: Bool = true) {
        self.model = model
        self.dataDirectory = dataDirectory
        self.includeMoves = includeMoves
    }

    // MARK: - Generating

    func generate() throws -> ModelRevScript {

        guard !model.nodes.isEmpty else { throw ModelRevError.emptyModel }

        script = ModelRevScript()
        problems = []
        assignNames()
        let ordered = nodesInDependencyOrder()

        // data first, so that taxa and observed values can refer to it
        var dataLines: [String] = []
        for node in ordered {
            for matrix in matrices(usedBy: node) where dataNames[ObjectIdentifier(matrix)] == nil {
                let index = dataNames.count + 1
                let dataName = "data_\(index)"
                dataNames[ObjectIdentifier(matrix)] = dataName
                let url = dataDirectory.appendingPathComponent("\(dataName).nex")
                script.dataFiles.append((matrix, url))
                dataLines.append("\(dataName) <- readDiscreteCharacterData(\(ModelRevGenerator.quoted(url.path)))")
                dataLines.append("taxa_\(index) <- \(dataName).taxa()")
            }
        }

        var body: [String] = []
        for node in ordered {
            body.append(contentsOf: declaration(of: node))
        }

        if !problems.isEmpty {
            throw ModelRevError.problems(problems)
        }

        script.lines = dataLines
        if !dataLines.isEmpty { script.lines.append("") }
        if includeMoves {
            script.lines.append("moves = VectorMoves()")
            script.lines.append("")
        }
        script.lines.append(contentsOf: body)
        // any variable identifies the model; a random variable reads best
        let representative = ordered.first { $0.nodeType == .randomVariable } ?? ordered[0]
        script.anyVariable = names[ObjectIdentifier(representative)] ?? ""
        script.treeVariable = treeToSample(ordered)
        script.nodeNames = names
        script.variables = ordered.map { (names[ObjectIdentifier($0)] ?? "", $0.node.type) }
        return script
    }

    // MARK: - Names

    /// Rev identifiers for the nodes: the names the user gave, made legal and unique.
    private func assignNames() {
        names = [:]
        dataNames = [:]
        var used = Set<String>(["moves", "monitors", "mymodel", "mymcmc"])
        for node in model.nodes {
            var name = ModelRevGenerator.identifier(from: node.parameterName ?? node.name)
            let base = name
            var n = 2
            while used.contains(name) {
                name = "\(base)_\(n)"
                n += 1
            }
            used.insert(name)
            names[ObjectIdentifier(node)] = name
        }
    }

    class func identifier(from whole: String) -> String {
        // a variable can be one element of a vector: x[1] keeps its index
        var string = whole
        var element = ""
        while let range = string.range(of: "\\[[0-9]+\\]$", options: .regularExpression), range.lowerBound > string.startIndex {
            element = string[range] + element
            string.removeSubrange(range)
        }
        return plainIdentifier(from: string) + element
    }

    private class func plainIdentifier(from string: String) -> String {
        var result = ""
        for scalar in string.unicodeScalars {
            if scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == ".") {
                result.unicodeScalars.append(scalar)
            } else {
                result += "_"
            }
        }
        if result.isEmpty { result = "x" }
        if let first = result.unicodeScalars.first, !(CharacterSet.letters.contains(first) && first.isASCII) {
            result = "x_" + result
        }
        return result
    }

    class func quoted(_ string: String) -> String {
        return "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: - Graph

    /// The nodes whose value a node is defined from.
    private func parents(of node: ModelNode) -> [ModelNode] {
        return node.distributionParameters.compactMap { $0 as? ModelNode }
    }

    /// Parents before children.
    private func nodesInDependencyOrder() -> [ModelNode] {
        var ordered: [ModelNode] = []
        var state: [ObjectIdentifier: Int] = [:]    // 1 = being visited, 2 = done
        func visit(_ node: ModelNode) {
            let id = ObjectIdentifier(node)
            if state[id] == 2 { return }
            if state[id] == 1 {
                problems.append("\(node.descriptiveName): the model has a cycle through this variable.")
                return
            }
            state[id] = 1
            for parent in parents(of: node) where model.nodes.contains(parent) {
                visit(parent)
            }
            state[id] = 2
            ordered.append(node)
        }
        for node in model.nodes {
            visit(node)
        }
        return ordered
    }

    /// The plates a node is on, outermost first.
    private func plates(of node: ModelNode) -> [Loop] {
        guard let innermost = model.plates.first(where: { $0.contains(node: node) }) else { return [] }
        var chain: [Loop] = [innermost]
        while let outer = chain[0].outerLoop {
            chain.insert(outer, at: 0)
        }
        return chain
    }

    /// How `node` is referred to from a statement inside `plates`: with an
    /// index for every plate they share, and as a whole container otherwise.
    private func reference(to node: ModelNode, from plates: [Loop]) -> String {
        var text = names[ObjectIdentifier(node)] ?? "?"
        for plate in self.plates(of: node) where plates.contains(where: { $0 === plate }) {
            text += "[\(plate.index)]"
        }
        return text
    }

    /// The alignment the model works with in place of `matrix`: the one of the
    /// same name that is connected to the model now. This is how a bootstrap
    /// replicate, or data that was read in again, takes the place of the
    /// alignment a variable was clamped to.
    private func current(_ matrix: DataMatrix) -> DataMatrix {
        return model.dataMatrices.first { $0.matrixName == matrix.matrixName } ?? matrix
    }

    private func matrices(usedBy node: ModelNode) -> [DataMatrix] {
        var list: [DataMatrix] = []
        if let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix { list.append(current(matrix)) }
        if let matrix = (node.constantValue as? TypeBundle)?.value as? DataMatrix { list.append(current(matrix)) }
        for case let pair as MatrixTaxaPair in node.distributionParameters {
            if let matrix = model.dataMatrices.first(where: { $0.matrixName == pair.matrixName }) {
                list.append(matrix)
            } else {
                problems.append("\(node.descriptiveName): the alignment \(pair.matrixName) is no longer connected to the model.")
            }
        }
        // taxa that were left open are those of the alignment that is connected
        if let distribution = node.distribution, let matrix = onlyMatrix {
            for (index, parameter) in distribution.parameters.enumerated() where ModelRevGenerator.isTaxa(parameter) && !parameter.isOptional {
                let value: Any? = index < node.distributionParameters.count ? node.distributionParameters[index] : nil
                if !(value is MatrixTaxaPair) && !(value is ModelNode) && !list.contains(where: { $0 === matrix }) {
                    list.append(matrix)
                }
            }
        }
        return list
    }

    // MARK: - Statements

    private func declaration(of node: ModelNode) -> [String] {

        let plates = self.plates(of: node)
        let target = reference(to: node, from: plates)
        var statements: [String] = []

        switch node.nodeType {
        case .constant?:
            guard let value = constantValue(of: node) else {
                problems.append("\(node.descriptiveName): the constant has no value.")
                return []
            }
            statements.append("\(target) <- \(value)")

        case .randomVariable?, .function?:
            let isRandom = node.nodeType == .randomVariable
            guard let distribution = node.distribution else {
                problems.append("\(node.descriptiveName): no \(isRandom ? "distribution" : "function") has been chosen.")
                return []
            }
            let arguments = self.arguments(of: node, distribution: distribution, plates: plates)
            if let symbol = distribution.operatorSymbol {
                // an operator is written between its operands, which are given without their names
                let operands = arguments.map { String($0[$0.index(after: $0.firstIndex(of: "=") ?? $0.startIndex)...]) }
                if operands.count == distribution.parameters.count, symbol == "[]", operands.count == 2 {
                    statements.append("\(target) := \(operands[0])[\(operands[1])]")
                } else if operands.count == distribution.parameters.count {
                    statements.append(operands.count == 1 ? "\(target) := \(symbol)\(operands[0])" : "\(target) := \(operands[0]) \(symbol) \(operands[1])")
                }
            } else {
            statements.append("\(target) \(isRandom ? "~" : ":=") \(distribution.revName)(\(arguments.joined(separator: ", ")))")
            }

            if isRandom, ModelRevGenerator.isCharacterData(node) {
                script.dataVariables.append(names[ObjectIdentifier(node)] ?? target)
            }
            if isRandom, !ignoreObservations || node.observedValue == nil {
                if let observed = node.observedValue as? TypeBundle {
                    if let matrix = observed.value as? DataMatrix, let dataName = dataNames[ObjectIdentifier(current(matrix))] {
                        statements.append("\(target).clamp(\(dataName))")
                    } else {
                        statements.append("\(target).clamp(\(observed.valueString))")
                    }
                } else {
                    let name = names[ObjectIdentifier(node)] ?? target
                    let defaults = ModelRevGenerator.defaultMoves(for: node)
                    script.sampledVariables.append(SampledVariable(name: name, type: node.node.type,
                                                                   dimension: (node.node as? PaletteVariable)?.dimension ?? 0,
                                                                   defaultMoves: defaults))
                    if includeMoves {
                        let proposed = chosenMoves?[name] ?? defaults
                        if proposed.isEmpty {
                            script.variablesWithoutMoves.append(name)
                        }
                        statements.append(contentsOf: proposed.map {
                            "moves.append( \($0.revName)(\(target), weight=\(ModelRevGenerator.number($0.weight))) )"
                        })
                    }
                }
            }

        default:
            problems.append("\(node.descriptiveName): the kind of variable is unknown.")
            return []
        }

        // wrap in the loops of the plates, innermost last
        var lines = statements
        for plate in plates.reversed() {
            lines = ["for (\(plate.index) in 1:\(size(of: plate))) {"] + lines.map { "    " + $0 } + ["}"]
        }
        return lines + [""]
    }

    /// The alignment a part of the model that names none is about: the one
    /// connected to the Model Tool, if there is just one.
    private var onlyMatrix: DataMatrix? {
        return model.dataMatrices.count == 1 ? model.dataMatrices[0] : nil
    }

    /// How many times a plate is repeated. A plate over the branches of a
    /// tree takes its size from its alignment as that is now.
    private func size(of plate: Loop) -> Int {
        guard let plate = plate as? Plate, plate.rangeType == Plate.IteratorRange.numberBranches.rawValue else {
            return max(plate.upperRange, 1)
        }
        guard let matrix = plate.assignedMatrix.map({ current($0) }) ?? onlyMatrix else {
            let reason = "The plate with index \(plate.index) is over the branches of a tree: connect an alignment to the Model Tool so that their number is known."
            if !problems.contains(reason) { problems.append(reason) }
            return max(plate.upperRange, 1)
        }
        return Tree.numBranches(numLeaves: matrix.numTaxa, rooted: plate.numBranchesFunc == Plate.NumBrFunction.rooted.rawValue)
    }

    /// Whether a parameter is for the taxa of the tree.
    private static func isTaxa(_ parameter: Parameter) -> Bool {
        return parameter.type == "Taxon" && parameter.dimension == 1
    }

    private func constantValue(of node: ModelNode) -> String? {
        if let bundle = node.constantValue as? TypeBundle {
            if let matrix = bundle.value as? DataMatrix {
                return dataNames[ObjectIdentifier(current(matrix))]
            }
            return bundle.valueString.isEmpty ? nil : bundle.valueString
        }
        guard let number = node.constantValue as? NSNumber else { return nil }
        switch node.node.type {
        case "Integer", "Natural", "IntegerPos":
            return String(number.intValue)
        case "Bool":
            return number.boolValue ? "TRUE" : "FALSE"
        default:
            // written with a decimal point so that Rev reads a real number
            let value = number.doubleValue
            return value == value.rounded() && abs(value) < 1e15 ? String(format: "%.1f", value) : "\(value)"
        }
    }

    private func arguments(of node: ModelNode, distribution: Distribution, plates: [Loop]) -> [String] {

        var arguments: [String] = []
        var missing: [String] = []
        for (index, parameter) in distribution.parameters.enumerated() {
            let value: Any? = index < node.distributionParameters.count ? node.distributionParameters[index] : nil
            var text: String?
            if let parent = value as? ModelNode {
                text = reference(to: parent, from: plates)
            } else if let pair = value as? MatrixTaxaPair {
                if let matrix = model.dataMatrices.first(where: { $0.matrixName == pair.matrixName }), let dataName = dataNames[ObjectIdentifier(matrix)] {
                    text = "taxa_" + dataName.dropFirst("data_".count)
                }
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isTaxa(parameter), !parameter.isOptional,
                      let matrix = onlyMatrix, let dataName = dataNames[ObjectIdentifier(matrix)] {
                text = "taxa_" + dataName.dropFirst("data_".count)
            } else if let string = value as? String {
                text = ModelRevGenerator.quoted(string)
            } else if parameter.name == "type", parameter.type == "String",
                      let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix {
                // the data type of the alignment the variable is clamped to
                text = ModelRevGenerator.quoted(ModelRevGenerator.revDataType(of: current(matrix)))
            }
            if text == nil, ignoreObservations, parameter.name == "nSites",
               let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix {
                // simulate as many sites as the alignment the variable was clamped to
                let sites = current(matrix).getNumCharacters().1
                if sites > 0 { text = String(sites) }
            }
            if let text = text {
                arguments.append("\(parameter.name)=\(text)")
            } else if !parameter.isOptional {
                missing.append(parameter.name)
            }
        }
        if !missing.isEmpty {
            problems.append("\(node.descriptiveName): \(distribution.revName) needs a value for \(missing.joined(separator: ", ")).")
        }
        return arguments
    }

    class func isCharacterData(_ node: ModelNode) -> Bool {
        let type = "AbstractHomologousDiscreteCharacterData"
        return node.node.type == type || node.node.superclasses.contains(type)
    }

    class func revDataType(of matrix: DataMatrix) -> String {
        switch matrix.dataType {
        case .Protein: return "AA"
        case .RNA: return "RNA"
        case .Standard: return "Standard"
        default: return "DNA"
        }
    }

    // MARK: - Moves

    class func number(_ value: Double) -> String {
        return value == value.rounded() && abs(value) < 1e15 ? String(format: "%.1f", value) : "\(value)"
    }

    /// Default proposals for a random variable, chosen from its type.
    class func defaultMoves(for node: ModelNode) -> [(revName: String, weight: Double)] {

        let type = node.node.type
        let dimension = (node.node as? PaletteVariable)?.dimension ?? 0

        if treeTypes.contains(type) {
            guard dimension == 0 else { return [] }
            if type == "TimeTree" {
                return [("mvNarrow", 10.0), ("mvFNPR", 5.0), ("mvNodeTimeSlideUniform", 10.0), ("mvSubtreeScale", 2.0)]
            }
            var list: [(revName: String, weight: Double)] = [("mvNNI", 10.0), ("mvSPR", 5.0)]
            if node.distribution?.revName != "dnUniformTopology" {
                list.append(("mvBranchLengthScale", 10.0))
            }
            return list
        }

        switch (type, dimension) {
        case ("RealPos", 0): return [("mvScale", 1.0)]
        case ("Real", 0): return [("mvSlide", 1.0)]
        case ("Probability", 0): return [("mvBetaProbability", 1.0)]
        case ("Simplex", 0): return [("mvBetaSimplex", 2.0), ("mvDirichletSimplex", 1.0)]
        case ("Natural", 0), ("Integer", 0): return [("mvRandomIntegerWalk", 1.0)]
        case ("RealPos", 1): return [("mvVectorScale", 1.0)]
        case ("Real", 1): return [("mvVectorSlide", 1.0)]
        default: return []
        }
    }

    // MARK: - The tree to sample

    /// The tree that the observed data evolved on, or failing that any tree.
    private func treeToSample(_ ordered: [ModelNode]) -> String? {

        func isTree(_ node: ModelNode) -> Bool {
            let dimension = (node.node as? PaletteVariable)?.dimension ?? 0
            return ModelRevGenerator.treeTypes.contains(node.node.type) && dimension == 0 && plates(of: node).isEmpty
        }
        for node in ordered where node.observedValue != nil {
            if let tree = parents(of: node).first(where: isTree) {
                return names[ObjectIdentifier(tree)]
            }
        }
        if let tree = ordered.last(where: { isTree($0) && $0.nodeType != .constant }) {
            return names[ObjectIdentifier(tree)]
        }
        return nil
    }
}
