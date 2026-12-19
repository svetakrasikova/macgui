//
//  RevModelReader.swift
//  macgui
//
//  Builds the graph of a model from a Rev script: the reverse of
//  ModelRevGenerator.
//
//  A graph holds less than the Rev language can say. What can be shown is:
//
//      x <- 1.0                   a constant
//      x ~ dnSomething(...)       a random variable
//      x := fnSomething(...)      a variable defined by a function
//      for (i in 1:n) { x[i] ... } a plate
//      x.clamp(data)              an observed variable
//
//  Statements about the analysis (moves, monitors, running the MCMC) belong
//  to the MCMC Tool and are passed over. Whatever else cannot be placed is
//  reported, with its line, so that nothing is lost without the user knowing.
//

import Cocoa

/// What was made of a Rev script.
struct RevModelImport {

    /// A statement of the script that is not in the graph.
    struct Note {
        var line: Int
        var text: String
        var reason: String
        /// True if all that is missing is an alignment connected to the Model Tool.
        var needsData = false
    }

    /// The variables the script clamps to data, when no alignment was connected to clamp them to.
    var unclampedVariables: [String] = []

    /// How the script reads regional features, as Rev lines for the model to keep; empty if it reads none.
    var featureLines: [String] = []

    /// What the model takes that RevBayes reads from files with readers of its own.
    var fileInputs: [ModelFileInput] = []

    /// The statements that could not be placed for a reason other than missing data.
    var problems: [Note] {
        return notes.filter { !$0.needsData }
    }

    var nodes: [ModelNode] = []
    var plates: [Plate] = []
    var edges: [Connection] = []

    /// The statements that could not be placed in the graph.
    var notes: [Note] = []

    /// The seed of the random number generator, if the script sets one: seed(3).
    var seed: Int?

    /// Whether the script gives each alignment the taxa of the others (alignments of different taxa, in one model).
    var unitesTaxa = false
    /// The number of the tree whose taxa the script brings every alignment to; zero if it does not.
    var matchesTaxaToTree = 0

    /// What the script says of the analysis, besides the model.
    var analysis = RevAnalysisSettings()

    /// The number of statements about the analysis (moves, monitors, MCMC) that were passed over.
    var analysisStatements = 0

    /// The number of other statements that say nothing about the model (handling files, printing, values the model does not use).
    var otherStatements = 0

    /// A few lines telling the user what was read and what was not.
    var summary: String {
        var lines: [String] = []
        let variables = nodes.count == 1 ? "1 variable" : "\(nodes.count) variables"
        let platesText = plates.isEmpty ? "" : (plates.count == 1 ? " and 1 plate" : " and \(plates.count) plates")
        lines.append("Read \(variables)\(platesText).")
        if analysisStatements > 0 {
            lines.append("\(analysisStatements) statement\(analysisStatements == 1 ? "" : "s") about moves, monitors and running the analysis \(analysisStatements == 1 ? "was" : "were") passed over: those are set in the MCMC Tool.")
        }
        if otherStatements > 0 {
            lines.append("\(otherStatements) other statement\(otherStatements == 1 ? "" : "s") that the model does not depend on \(otherStatements == 1 ? "was" : "were") passed over.")
        }
        if !notes.isEmpty {
            lines.append("\(notes.count) statement\(notes.count == 1 ? "" : "s") could not be placed in the graph.")
        }
        return lines.joined(separator: "\n")
    }

    /// The statements that were not placed, one to a paragraph.
    var notesText: String {
        return notes.map { "Line \($0.line):  \($0.text)\n    \($0.reason)" }.joined(separator: "\n\n")
    }
}

class RevModelReader {

    // MARK: - What the script has defined so far

    /// A value the script has worked out that is not (or not yet) a variable of the model.
    private enum Value {
        case number(Double, isInteger: Bool)
        case vector([Double], isInteger: Bool, isSimplex: Bool)
        case string(String)
        case bool(Bool)
        /// An alignment that was read; nil if no alignment is connected to stand for it.
        case data(DataMatrix?)
        case taxa(DataMatrix?)
        /// A group of taxa, by name: an outgroup.
        case clade([String])
        /// A number that depends on the number of taxa n of an alignment that
        /// is not connected yet: a * n + b.
        case taxaLinear(Double, Double)
        /// Data made from matrices that were read: how (with @0@, @1@ where
        /// the matrices are named), and the matrices, nil for one that is not connected.
        case derivedData(String, [DataMatrix?])
        /// Several words: the names of the files of a partitioned analysis.
        case strings([String])
        /// Several matrices, one for each part of a partitioned analysis; nil for one that is not connected.
        case dataVector([DataMatrix?])
        /// The matrix of each part in turn, in a loop over the parts: data[i].
        /// (A part can be several matrices put together, concatenate(data[3], data[4]): how, by the number
        /// of the part from 0, with the matrices it is made of. The part's own matrix is then the first of them.)
        case dataElement([DataMatrix?], [[String]], [Int: (String, [DataMatrix?])])
        /// A matrix with something done to it in place once it was taken: its codon positions, say.
        case modifiedData(DataMatrix?, [String])
        /// A number for each part in turn, in a loop over the parts: data[i].nchar().
        case perElement([Double])
        /// A table of numbers that is read from a file, row by row.
        case table([[Double]])
        /// The taxa of a table that is read, with their ages.
        case taxonTable
        /// One of the taxa of a table that is read, by its number (from 1): taxon_map[i].
        case taxon(Int)
        /// Taxa the script makes by name (the species of a table of individuals): taxa[k] = taxon(name).
        case taxonList([String])
        /// The trees of a file that is read.
        case trees
        /// The trees of a file that is not the first Read Tree tool's: they come after this many trees of the tools before it.
        case treesAfter(Int)
        /// Several trees of a file that is read (the trees of a trace, without its burn-in): the number
        /// of the first, how many they are taken from, and that every step-th is taken. Nil if the file is not connected.
        case treeSet((first: Int, count: Int, step: Int)?)
        /// One of the trees of a file that is read, by its number (from 1).
        case tree(Int)
        /// The taxa of a tree that is read.
        case treeTaxa(Int)
        /// Several groups of taxa: the groups a tree is held to (constraints).
        case clades([[String]])
        /// The fossils of a tree of the model (tree.getFossils()), by the name of the tree.
        case fossils(String)
        /// Something RevBayes works out from variables of the model, kept as
        /// Rev text: one of the fossils of a tree, or its age. The variables by name.
        case modelLiteral(String, [String])
        /// A constant RevBayes makes with a function of numbers, kept as Rev text: diagonalMatrix(3).
        case revText(String)
    }

    /// A `for` loop being read. Its plate is made when the first variable is put on it.
    private class LoopFrame {
        let index: String
        let upper: Int
        /// The first value of the index (1, as a rule).
        var lower = 1
        /// Whether the script counts down (n:1): it matters where an element is worked out from another.
        var countsDown = false
        let outer: LoopFrame?
        var plate: Plate?
        /// Set if the loop runs over the branches of a tree of the taxa of an alignment.
        var branchesOf: (matrix: DataMatrix?, rooted: Bool)?
        init(index: String, upper: Int, outer: LoopFrame?) {
            self.index = index
            self.upper = upper
            self.outer = outer
        }
    }

    /// A number or vector that was assigned with `<-`. It becomes a constant
    /// of the model when a variable uses it, and takes its type from that use.
    private struct Pending {
        var value: Value
        var frames: [LoopFrame]
        var line: Int
    }

    private let analysis: Analysis
    private let matrices: [DataMatrix]
    /// The trees given to the model by the Read Tree tools connected to it.
    private let trees: [Tree]
    private var treeSourceName: String?
    /// The taxa with ages given to the model by the Read Taxa tool connected to it.
    private let taxaTable: [TaxonAge]
    private let catalog = RevBayesCatalog.shared

    private var result = RevModelImport()
    private var values: [String: Value] = [:]
    private var pending: [String: Pending] = [:]
    /// The numbers of constants that are in the graph by now: the script may
    /// still count with them (the size of a loop, a number worked out from them).
    private var constants: [String: Value] = [:]
    /// The index of a loop at one of its passes, while a number is worked out for each pass.
    private var indexValues: [String: Double] = [:]
    private var nodes: [String: ModelNode] = [:]
    private var framesOfNode: [ObjectIdentifier: [LoopFrame]] = [:]
    private var lineOfNode: [ObjectIdentifier: Int] = [:]
    /// The order in which the nodes were made: several can be made by one line (a variable and
    /// the plain numbers its distribution is given), and they are then kept in this order.
    private var orderOfNode: [ObjectIdentifier: Int] = [:]
    /// Names whose definition was reported as not placed; uses of them are not reported again.
    private var failedNames = Set<String>()
    /// A value that could not be held is reported only if the model turns out to need it.
    private var deferred: [String: RevModelImport.Note] = [:]
    private var frames: [LoopFrame] = []
    private var dataRead = 0
    private var usedIndices = Set<String>()

    private var currentLine = 0
    private var currentText = ""

    static let nodeSize = NSSize(width: 50, height: 50)

    /// - Parameter matrices: the alignments connected to the Model Tool; the
    ///   data the script reads is taken to be these.
    init(analysis: Analysis, matrices: [DataMatrix], trees: [Tree] = [], treeFileName: String? = nil, taxa: [TaxonAge] = [],
         treeFiles: [(name: String?, count: Int)] = [], treesWithoutBurnin: Set<Int> = [], tables: [NumberTable] = [],
         features: RegionalFeatures? = nil, keptFiles: [KeptFile] = []) {
        self.keptFiles = keptFiles
        self.features = features
        self.tables = tables
        self.taxaTable = taxa
        self.analysis = analysis
        self.matrices = matrices
        self.trees = trees
        self.treeSourceName = treeFileName
        self.treeFiles = treeFiles
        self.treesWithoutBurnin = treesWithoutBurnin
    }

    /// The tables of numbers of the Read Numbers tools connected to the Model Tool, each by the name of its file.
    private let tables: [NumberTable]

    /// The table a script reads with readDataDelimitedFile: the one connected under the name of the file.
    /// Nil if none is; the script is then waiting for it.
    private func tableRead(_ arguments: [RevArgument]) -> Value? {
        let file = arguments.first(where: { $0.label == "file" })?.value ?? arguments.first(where: { $0.label == nil })?.value
        guard let given = file, case .string(let path)? = evaluate(given) else { return nil }
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard let table = tables.first(where: { $0.fileName == name }) else {
            // (a table read once the chain has run is one the analysis wrote: it is not an input of the model)
            if !chainHasRun, !tablesMissing.contains(name) {
                tablesMissing.append(name)
                note("Connect a Read Numbers tool that has read \(name) to the Model Tool, and read the script again: the script reads that table.", needsData: true)
            }
            return nil
        }
        var rows = table.rows
        // a first line of titles that are themselves numbers was read as a row
        if table.header.isEmpty, rows.count > 1, let header = arguments.first(where: { $0.label == "header" })?.value, case .bool(true)? = evaluate(header) {
            rows.removeFirst()
        }
        return .table(rows)
    }

    private var tablesMissing: [String] = []
    /// The names RevBayes has for the function that reads a table: one function, three names.
    private static let tableReaders: Set<String> = ["readDataDelimitedFile", "readDelimitedDataFile", "readTable"]

    // MARK: - Files RevBayes reads with readers of its own

    /// The files the Read Numbers tools connected to the Model Tool keep for RevBayes to read.
    private let keptFiles: [KeptFile]
    /// The functions that read them.
    private static let fileReaders: Set<String> = [KeptFile.Kind.nodeAgeConstraints.rawValue, KeptFile.Kind.weightedNodeAgeConstraints.rawValue,
                                                   KeptFile.Kind.distanceMatrix.rawValue]
    /// What the script has read with them, by the names it gave: taken by the model where a
    /// distribution or function is given the name.
    private var fileInputs: [String: ModelFileInput] = [:]
    private var fileInputsUsed: [String] = []

    /// Takes a statement that reads such a file (constraints <- readRelativeNodeAgeConstraints(file="data/constraints.txt")); false if it is not one.
    private func fileInputStatement(_ statement: RevStatement) -> Bool {
        guard case .assignment(.name(let name), let op, .call(.name(let reader), let arguments)) = statement.kind, op == "<-" || op == "=",
              RevModelReader.fileReaders.contains(reader) else { return false }
        let given = arguments.first(where: { $0.label == "file" || $0.label == "filename" })?.value ?? arguments.first(where: { $0.label == nil })?.value
        guard let file = given, case .string(let path)? = evaluate(file) else {
            note("The name of the file that is read could not be worked out.")
            return true
        }
        var options: [String] = []
        for argument in arguments {
            guard let label = argument.label, label != "file", label != "filename", let text = literalText(argument.value) else { continue }
            options.append("\(label)=\(text)")
        }
        let fileName = URL(fileURLWithPath: path).lastPathComponent
        fileInputs[name] = ModelFileInput(name: name, reader: reader, options: options.joined(separator: ", "), fileName: fileName)
        if !keptFiles.contains(where: { $0.fileName == fileName && $0.kind.rawValue == reader }) {
            dataDependent.insert(name)
            note("Connect a Read Numbers tool that has read \(fileName) to the Model Tool, and read the script again: the script reads that file.", needsData: true)
        }
        return true
    }

    // MARK: - Regional features

    /// The regional features of the Read Numbers tool connected to the Model Tool; nil if none are.
    private let features: RegionalFeatures?
    /// What the script reads regional features into, with what else it tells readRegionalFeatures.
    private var featureObjects: [String: String] = [:]
    /// What it does to them once read: geo_features.normalize("within").
    private var featureSteps: [String] = []
    /// The features of a kind the script takes from them, by the name it gives them: of one time slice
    /// (`time`), or of each in turn in a loop over the time slices (`time` 0).
    private var featureLists: [(name: String, object: String, relationship: String, type: String, time: Int)] = []
    /// The values of the features of a list, by the name the script gives them (layer_CW): what a function of the model takes.
    private var featureLayers: [(name: String, list: String)] = []

    private static func rootName(_ expression: RevExpr) -> String? {
        var base = expression
        while case .index(let inner, _) = base { base = inner }
        if case .name(let name) = base { return name }
        return nil
    }

    /// Whether a statement only reads regional features or takes them apart, so that it is kept
    /// for RevBayes to do as it is and is no part of the graph. `taken`: the names given so far
    /// to features in the statements around it.
    private func isFeatureStatement(_ statement: RevStatement, taken: inout Set<String>) -> Bool {
        switch statement.kind {
        case .assignment(let target, let op, .call(.name("readRegionalFeatures"), _)) where op == "<-" || op == "=":
            if case .name = target { return true }
            return false
        case .expression(.call(.member(.name(let object), "normalize"), _)):
            return featureObjects[object] != nil
        case .assignment(let target, let op, .call(.member(let base, "get"), let arguments)) where op == "<-" || op == "=":
            guard let name = RevModelReader.rootName(target), let from = RevModelReader.rootName(base) else { return false }
            if featureObjects[from] != nil, arguments.count == 3 { taken.insert(name); return true }
            if arguments.isEmpty, taken.contains(from) || featureLists.contains(where: { $0.name == from }) { return true }
            return false
        case .loop(_, _, let body):
            guard !body.isEmpty else { return false }
            return body.allSatisfy { isFeatureStatement($0, taken: &taken) }
        default:
            return false
        }
    }

    /// Takes a statement that reads regional features or takes them apart; false if it is not one.
    private func featureStatement(_ statement: RevStatement, loopIndices: [String] = []) -> Bool {
        var taken = Set<String>()
        guard isFeatureStatement(statement, taken: &taken) else { return false }
        switch statement.kind {
        case .assignment(.name(let name), _, .call(.name("readRegionalFeatures"), let arguments)):
            // (what else it is told, beside the file: how the files are separated, how a region that is not there is written)
            var options: [String] = []
            for argument in arguments.dropFirst() {
                guard let label = argument.label, label != "filename", label != "file", let text = literalText(argument.value) else { continue }
                options.append("\(label)=\(text)")
            }
            featureObjects[name] = options.joined(separator: ", ")
            if features == nil {
                dataDependent.insert(name)
                note("Connect a Read Numbers tool that has read the summary of the regional features (and the files it names) to the Model Tool, and read the script again: the script reads regional features.", needsData: true)
            }
        case .expression(.call(.member(.name(let object), "normalize"), let arguments)):
            let texts = arguments.compactMap { literalText($0.value) }
            featureSteps.append("\(object).normalize(\(texts.joined(separator: ", ")))")
        case .assignment(let target, _, .call(.member(let base, "get"), let arguments)):
            guard let name = RevModelReader.rootName(target), let from = RevModelReader.rootName(base) else { return true }
            if arguments.count == 3 {
                guard case .string(let relationship)? = evaluate(arguments[0].value), case .string(let type)? = evaluate(arguments[1].value) else {
                    note("Which regional features are taken could not be worked out.")
                    return true
                }
                // of each time slice in turn, by the index of a loop; or of one
                var time = 0
                if case .name(let index) = arguments[2].value, loopIndices.contains(index) { time = 0 }
                else if case .number(let number, _)? = evaluate(arguments[2].value), number >= 1, number == number.rounded() { time = RevModelReader.index(number) }
                else {
                    note("The time slice the regional features are taken of could not be worked out.")
                    return true
                }
                featureLists.removeAll { $0.name == name }
                featureLists.append((name, from, relationship.lowercased(), type.lowercased(), time))
                if features == nil { dataDependent.insert(name) }
            } else if featureLists.contains(where: { $0.name == from }) {
                featureLayers.removeAll { $0.name == name }
                featureLayers.append((name, from))
                if features == nil { dataDependent.insert(name) }
            }
        case .loop(let index, _, let body):
            for inner in body { _ = featureStatement(inner, loopIndices: loopIndices + [index]) }
        default:
            break
        }
        return true
    }

    /// How many there are of something of the regional features: the features of a list, or of
    /// one of its time slices. Nil if it is not of them, or none are connected.
    private func featureCount(_ expression: RevExpr) -> Int? {
        guard let features = features, let name = RevModelReader.rootName(expression) else { return nil }
        let listName = featureLayers.first(where: { $0.name == name })?.list ?? name
        guard let list = featureLists.first(where: { $0.name == listName }) else { return nil }
        switch expression {
        case .name:
            return list.time == 0 ? features.times : features.count(relationship: list.relationship, type: list.type, time: list.time)
        case .index(.name, let position) where list.time == 0:
            // of one time slice: of that one by its number, of the first in a loop over them
            var time = 1
            if case .number(let number, _)? = evaluate(position), number >= 1, number == number.rounded() { time = RevModelReader.index(number) }
            return features.count(relationship: list.relationship, type: list.type, time: time)
        default:
            return nil
        }
    }

    /// The values of regional features as a function of the model takes them, kept as the script
    /// names them (layer_CW; layer_CW[t] for each pass of a plate over the time slices); nil if the
    /// expression is not of them.
    private func featureLayerText(_ expression: RevExpr, frames ownerFrames: [LoopFrame]) -> String? {
        guard !featureLayers.isEmpty else { return nil }
        switch expression {
        case .name(let name) where featureLayers.contains(where: { $0.name == name }):
            return name
        case .index(.name(let name), let position) where featureLayers.contains(where: { $0.name == name }):
            if case .name(let index) = position, let level = ownerFrames.firstIndex(where: { $0.index == index }) {
                return level == ownerFrames.count - 1 ? "\(name)[\(RevLiteral.platePlaceholder)]" : "\(name)[@index\(level + 1)@]"
            }
            if case .number(let number, _)? = evaluate(position), number >= 1, number == number.rounded() { return "\(name)[\(RevModelReader.index(number))]" }
            return nil
        default:
            return nil
        }
    }

    /// The lines that read the regional features as the script does, for the model to keep.
    private var featureLines: [String] {
        guard !featureLayers.isEmpty else { return [] }
        var lines: [String] = []
        for (object, options) in featureObjects.sorted(by: { $0.key < $1.key }) {
            lines.append("\(object) <- readRegionalFeatures(\"\(RegionalFeatures.pathPlaceholder)\"\(options.isEmpty ? "" : ", " + options))")
            lines.append(contentsOf: featureSteps.filter { $0.hasPrefix(object + ".") })
        }
        for list in featureLists {
            let layers = featureLayers.filter { $0.list == list.name }.map { $0.name }
            let taken = "\(list.object).get(\"\(list.relationship)\", \"\(list.type)\", \(list.time == 0 ? "i" : String(list.time)))"
            if list.time == 0 {
                lines.append("for (i in 1:\(RegionalFeatures.timesPlaceholder)) {")
                lines.append("    \(list.name)[i] <- \(taken)")
                for layer in layers { lines.append("    for (j in 1:\(list.name)[i].size()) { \(layer)[i][j] <- \(list.name)[i][j].get() }") }
                lines.append("}")
            } else {
                lines.append("\(list.name) <- \(taken)")
                for layer in layers { lines.append("for (i in 1:\(list.name).size()) { \(layer)[i] <- \(list.name)[i].get() }") }
            }
        }
        return lines
    }

    /// The names each name the script gave a value was worked out from.
    private var madeFrom: [String: [String]] = [:]

    /// Whether a name stands for something that waits for data that is not connected: itself, or what it was worked out from.
    private func comesFromData(_ name: String, seen: Set<String> = []) -> Bool {
        if waitingForData.contains(name) || dataDependent.contains(name) { return true }
        // (only a name that has no value: one that was worked out is not waiting)
        guard values[name] == nil, constants[name] == nil, pending[name] == nil, !seen.contains(name) else { return false }
        return (madeFrom[name] ?? []).contains { comesFromData($0, seen: seen.union([name])) }
    }

    /// The Read Tree tools connected to the Model Tool, in order: the file each read, and how many trees it holds.
    private let treeFiles: [(name: String?, count: Int)]

    /// Which of those tools (by their places in order) hold the trees an earlier analysis of the
    /// document sampled, already without their burn-in: none are left out again as the burn-in of a trace.
    private let treesWithoutBurnin: Set<Int>

    /// The files of trees the script has read so far, in order.
    private var treeFilesRead: [String] = []

    /// The traces of trees the script has taken the trees of so far, by their files, in order.
    private var traceFilesRead: [String] = []

    /// How many of the trees given to the model come before those of the file a script reads: the
    /// trees of the Read Tree tool that holds that file (by its name), or else of the tool in the
    /// same place in order (the second file the script reads is the second tool's).
    private func treesBefore(file: RevExpr?) -> Int {
        guard treeFiles.count > 1, let file = file, case .string(let path)? = evaluate(file) else { return 0 }
        if !treeFilesRead.contains(path) { treeFilesRead.append(path) }
        let wanted = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased()
        let which = treeFiles.firstIndex { source in
            guard let name = source.name?.lowercased() else { return false }
            return name == wanted || URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent == stem
        } ?? {
            // (a file of trees is not the sampled trees of an earlier analysis, if other tools give trees too)
            let others = treeFiles.indices.filter { !treesWithoutBurnin.contains($0) }
            let among = others.isEmpty ? Array(treeFiles.indices) : others
            return among[min(treeFilesRead.firstIndex(of: path) ?? 0, among.count - 1)]
        }()
        return treeFiles[..<which].reduce(0) { $0 + $1.count }
    }

    /// The files (by how many trees come before theirs) the script read as trees without a clock: readBranchLengthTrees.
    private var readWithoutClock = Set<Int>()

    /// Whether the script read a tree, by its number, as one without a clock.
    private func wasReadWithoutClock(_ number: Int) -> Bool {
        var before = 0
        for source in treeFiles {
            if number <= before + source.count { return readWithoutClock.contains(before) }
            before += source.count
        }
        return readWithoutClock.contains(0)
    }

    /// The name of the file a tree given to the model was read from, by the number of the tree.
    private func treeFileName(of number: Int) -> String? {
        guard !treeFiles.isEmpty else { return number <= trees.count ? treeSourceName : nil }
        var before = 0
        for source in treeFiles {
            if number <= before + source.count { return source.name }
            before += source.count
        }
        return nil
    }

    private static let treeReaders: Set<String> = ["readTrees", "readBranchLengthTrees"]
    /// Functions that sum up the trees an analysis sampled as one tree.
    private static let treeSummaries: Set<String> = ["mapTree", "mccTree", "consensusTree"]
    /// Functions that sum up the states an analysis sampled for the nodes of a tree, as a tree.
    private static let stateSummaries: Set<String> = ["ancestralStateTree", "characterMapTree"]

    /// Methods of data that give data made from it, and functions that put data together.
    private static let dataTransforms: Set<String> = ["expandCharacters", "translateCharacters"]
    private static let dataCombiners: Set<String> = ["combineCharacter", "concatenate", "formatDiscreteCharacterData"]
    /// Things done to a matrix in place once it is taken as a part: which of its sites the part is.
    private static let dataModifiers: Set<String> = ["setCodonPartition", "setNumStatesPartition"]

    /// The matrices that were read (or taken) one statement at a time under
    /// the numbered elements of a name (data[1], data[2], ...), with what was
    /// done to each in place; nil if the name has no such elements.
    private func listedParts(of whole: String) -> ([DataMatrix?], [[String]], [Int: (String, [DataMatrix?])])? {
        var parts: [DataMatrix?] = []
        var modifiers: [[String]] = []
        var joined: [Int: (String, [DataMatrix?])] = [:]
        while true {
            switch values["\(whole)[\(parts.count + 1)]"] {
            case .derivedData(let template, let used)? where !used.isEmpty:
                // a part that is several matrices put together: concatenate(data[3], data[4])
                joined[parts.count] = (template, used)
                parts.append(used[0])
                modifiers.append([])
                continue
            case .data(let matrix)?:
                parts.append(matrix)
                modifiers.append([])
                continue
            case .modifiedData(let matrix, let done)?:
                parts.append(matrix)
                modifiers.append(done)
                continue
            default:
                break
            }
            break
        }
        // (a single matrix made from others is not a list of parts)
        if parts.count == 1, joined.count == 1 { return nil }
        return parts.isEmpty ? nil : (parts, modifiers, joined)
    }

    /// The matrices of the parts of a partitioned analysis, for a statement
    /// that reads one in each pass of a loop: those connected to the Model
    /// Tool, matched to the files the script names if it names them.
    private func matricesOfParts(count: Int, read: RevExpr) -> [DataMatrix?] {
        var parts: [DataMatrix?] = Array(repeating: nil, count: max(count, 0))
        var files: [String] = []
        if case .call(_, let arguments) = read, let first = arguments.first?.value, case .index(.name(let list), _) = first,
           case .strings(let words)? = values[list] {
            files = words
        }
        var unused = matrices
        // A matrix the script has read on its own, under a name of its own (the ranges of the taxa,
        // beside the genes that are read in the loop), is not one of the parts: unless there would
        // then be too few for the parts.
        let readAlone = values.values.compactMap { value -> DataMatrix? in
            switch value {
            case .data(let matrix?), .modifiedData(let matrix?, _): return matrix
            default: return nil
            }
        }
        let others = unused.filter { matrix in !readAlone.contains { $0 === matrix } }
        if others.count >= parts.count, others.count < unused.count { unused = others }
        // by the name of the file, where the script gives it
        for (index, file) in files.enumerated() where index < parts.count {
            let stem = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent.lowercased()
            if let found = unused.firstIndex(where: { $0.matrixName.lowercased() == stem }) {
                parts[index] = unused.remove(at: found)
            }
        }
        // the others in the order they are connected
        for index in parts.indices where parts[index] == nil && !unused.isEmpty {
            parts[index] = unused.removeFirst()
        }
        return parts
    }

    /// Data as a way of making it from matrices: a matrix as it was read is "@0@".
    private func dataTemplate(_ value: Value?) -> (String, [DataMatrix?])? {
        switch value {
        case .data(let matrix)?: return ("@0@", [matrix])
        case .derivedData(let template, let used)?: return (template, used)
        default: return nil
        }
    }

    /// A way of making data with its matrices numbered from `start`, to be put after others.
    private static func renumbered(_ template: String, from start: Int) -> String {
        guard start > 0 else { return template }
        var text = template
        var count = 0
        while text.contains("@\(count)@") { count += 1 }
        for index in (0..<count).reversed() {
            text = text.replacingOccurrences(of: "@\(index)@", with: "@\(index + start)@")
        }
        return text
    }

    /// Distributions the script gave names to, to draw variables from later: `rate_dist = dnExponential(10)`.
    private var namedDistributions: [String: RevExpr] = [:]

    /// Things the script made from variables of the model with a function the
    /// graph has no variable for, and gave names to, to use further on: the
    /// way a population changes in size (`dem = dfLinear(N0=pop_size[1], ...)`).
    /// They are written where they are used.
    private var namedExpressions: [String: RevExpr] = [:]

    /// The variables of the graph an expression is made from, through the things it names.
    private func literalNodes(in expression: RevExpr) -> [ModelNode] {
        var found: [ModelNode] = []
        func add(_ node: ModelNode) { if !found.contains(node) { found.append(node) } }
        func walk(_ expression: RevExpr) {
            switch expression {
            case .name(let name):
                if let named = namedExpressions[name] ?? namedDistributions[name] { walk(named) } else if let node = nodes[name], pending[name] == nil { add(node) }
            case .index(let base, let index):
                if let named = distributionOfThePass(expression) { walk(named); return }
                if let key = elementKey(expression), let node = nodes[key] { add(node); return }
                // (an element reckoned from the index of a loop: the first elements, which are variables of their own)
                if case .name(let name) = base, nodes[name] == nil {
                    for element in elementNames(of: name) { if let node = nodes[element] { add(node) } }
                }
                walk(base)
                walk(index)
            case .binary(_, let a, let b): walk(a); walk(b)
            case .member(let a, _), .unary(_, let a): walk(a)
            case .call(let callee, let arguments): walk(callee); arguments.forEach { walk($0.value) }
            case .vector(let elements): elements.forEach { walk($0) }
            default: break
            }
        }
        walk(expression)
        return found
    }

    /// Every loop that was read, so that a later loop over the same things is put on the same plate.
    private var loopFrames: [LoopFrame] = []

    /// A number as a whole number; one that is too large to be one (or is no number) is brought within what a whole number can be.
    /// A number of a script as a place in a list, or a count: a whole number that sums and
    /// products of places can be made with. A number that is too large for that (1e30, say)
    /// is as large as such a number can be, which is past the end of any list.
    fileprivate static func index(_ value: Double) -> Int {
        guard value.isFinite else { return value.isNaN ? 0 : (value > 0 ? 1_000_000_000_000_000 : -1_000_000_000_000_000) }
        return Int(min(max(value, -1e15), 1e15))
    }

    fileprivate static func whole(_ value: Double) -> Int {
        guard value.isFinite else { return value.isNaN ? 0 : (value > 0 ? Int.max : Int.min) }
        if value >= 9.2e18 { return Int.max }
        if value <= -9.2e18 { return Int.min }
        return Int(value)
    }

    /// Taxa made by name, as Rev text.
    private static func taxaText(_ names: [String]) -> String {
        return "v(" + names.map { "taxon(\(ModelRevGenerator.quoted($0)))" }.joined(separator: ", ") + ")"
    }

    /// A distribution made anew in each pass of a loop and named by the index of the loop
    /// (prior[i] = dnCoalescent(...); tree[i] ~ dnEmpiricalSample(prior[i])): the one of this pass.
    private func distributionOfThePass(_ expression: RevExpr) -> RevExpr? {
        guard case .index(.name(let name), .name(let index)) = expression, frames.last?.index == index else { return nil }
        return namedDistributions[name + "[]"]
    }

    /// The distribution an expression stands for, if it is one written out or one that was given a name.
    private func distributionCall(_ expression: RevExpr) -> RevExpr? {
        if case .name(let name) = expression { return namedDistributions[name] }
        if let named = distributionOfThePass(expression) { return named }
        if case .call(.name(let name), _) = expression, !candidates(named: name, in: catalog.distributions).isEmpty { return expression }
        return nil
    }

    /// The value that stands for a tree that is read, with a note if the tree is not there yet.
    private func treeBundle(_ number: Int, name: String) -> TypeBundle {
        if number > trees.count {
            note(trees.isEmpty
                 ? "\(name) is a tree that is read from a file. Connect a Read Tree tool holding that file to the Model Tool."
                 : "\(name) is tree \(number) of a file, but the Read Tree tool connected to the Model Tool holds \(trees.count).", needsData: true)
        }
        return TypeBundle(inputTree: number, fileName: treeFileName(of: number))
    }

    // MARK: - Reading

    func read(_ text: String) -> RevModelImport {
        result = RevModelImport()
        process(RevParser.parse(text))
        // (a tree that was changed in place and then not taken as the tree a chain starts from)
        for step in treeSteps where step.changes != nil && !step.used {
            currentLine = step.line
            currentText = step.text
            note("The tree is changed after it is read, which the Model Tool keeps only for the tree a chain starts from.")
        }
        completeVectorsGivenByElement()
        holdVariablesWithoutMoves()
        // in the order of the script
        // (the nodes are kept by name, in no order of their own: those of one line are put in the
        // order they were made, so that a script is read the same way each time)
        func place(_ node: ModelNode) -> (line: Int, made: Int) {
            return (lineOfNode[ObjectIdentifier(node)] ?? 0, orderOfNode[ObjectIdentifier(node)] ?? Int.max)
        }
        let ordered = nodes.values.sorted { place($0) < place($1) }
        for (index, node) in ordered.enumerated() {
            node.frameOnCanvas = NSRect(origin: NSPoint(x: 40 + CGFloat(index) * 60, y: 400), size: RevModelReader.nodeSize)
        }
        result.nodes = ordered
        result.edges = result.edges.filter { edge in ordered.contains { $0 === edge.from } && ordered.contains { $0 === edge.to } }
        let allPlates = result.plates
        result.plates = allPlates.filter { plate in !plate.embeddedNodes.isEmpty || allPlates.contains { $0.outerLoop === plate } }
        result.notes.sort { $0.line < $1.line }
        result.featureLines = featureLines
        result.fileInputs = fileInputsUsed.compactMap { fileInputs[$0] }
        return result
    }

    private func note(_ reason: String, needsData: Bool = false) {
        if !result.notes.contains(where: { $0.line == currentLine && $0.reason == reason }) {
            result.notes.append(RevModelImport.Note(line: currentLine, text: currentText, reason: reason, needsData: needsData))
        }
    }

    // MARK: - A variable filled in loops, kept as it is written

    /// Names the script gives to things worked out from variables of the model, outside the model
    /// (s = Q_0[1].size()): the statement, as written.
    private var helperTexts: [String: (text: String, value: RevExpr)] = [:]

    /// The names an expression uses as variables (not the names of the functions it calls).
    private static func variables(in expression: RevExpr) -> [String] {
        switch expression {
        case .name(let name): return [name]
        case .index(let a, let b), .binary(_, let a, let b): return variables(in: a) + variables(in: b)
        case .member(let a, _), .unary(_, let a): return variables(in: a)
        case .call(.name, let arguments): return arguments.flatMap { variables(in: $0.value) }
        case .call(let callee, let arguments): return variables(in: callee) + arguments.flatMap { variables(in: $0.value) }
        case .vector(let elements): return elements.flatMap { variables(in: $0) }
        default: return []
        }
    }

    /// Keep the loop at hand (its first line is the statement being read) as lines of Rev that make
    /// one variable, if that is all it does: every statement in it gives a value to an element of
    /// that variable, or to a counter of its own, and everything else it names is a variable of
    /// the model, a number, or something the script worked out from the model just before.
    /// Returns whether it was kept.
    private func keepAsWritten(_ body: [RevStatement]) -> Bool {
        guard frames.isEmpty, passDepth == 0 else { return false }
        let header = currentText.trimmingCharacters(in: .whitespaces)
        guard header.hasSuffix("{"), case .loop(let index, let range, _)? = RevParser.parse(header + "\n}").first?.kind else { return false }
        var lines = [header]
        var targets = Set<String>(), locals: Set<String> = [index], used = RevModelReader.variables(in: range)
        var isMatrix = 0
        var signs: [RevExpr] = []
        var fits = true
        func walk(_ statements: [RevStatement], depth: Int) {
            let indent = String(repeating: "    ", count: depth)
            for statement in statements {
                let text = statement.text.trimmingCharacters(in: .whitespaces)
                switch statement.kind {
                case .assignment(let target, let op, let value):
                    used += RevModelReader.variables(in: value)
                    if case .name(let counter) = target, op == "=" || op == "<-" {
                        locals.insert(counter)
                    } else if op == ":=" || op == "<-" || op == "=" {
                        var base = target, depthOfIndex = 0
                        while case .index(let inner, let position) = base { used += RevModelReader.variables(in: position); base = inner; depthOfIndex += 1 }
                        guard case .name(let name) = base, depthOfIndex >= 1 else { fits = false; return }
                        targets.insert(name)
                        isMatrix = max(isMatrix, depthOfIndex)
                        signs.append(value)
                    } else {
                        fits = false
                    }
                    lines.append(indent + text)
                case .loop(let inner, let innerRange, let innerBody):
                    guard text.hasSuffix("{") else { fits = false; return }
                    locals.insert(inner)
                    used += RevModelReader.variables(in: innerRange)
                    lines.append(indent + text)
                    walk(innerBody, depth: depth + 1)
                    lines.append(indent + "}")
                case .conditional(let condition, let then, let otherwise):
                    guard text.hasSuffix("{") else { fits = false; return }
                    used += RevModelReader.variables(in: condition)
                    lines.append(indent + text)
                    walk(then, depth: depth + 1)
                    if !otherwise.isEmpty {
                        lines.append(indent + "} else {")
                        walk(otherwise, depth: depth + 1)
                    }
                    lines.append(indent + "}")
                default:
                    fits = false
                }
                if !fits { return }
            }
        }
        walk(body, depth: 1)
        lines.append("}")
        guard fits, targets.count == 1, let made = targets.first else { return false }
        let earlier = nodes[made]
        guard earlier == nil || earlier?.revBlock != nil else { return false }
        // what the lines name: variables of the model, numbers the script gave, or what it worked out just before
        var parents: [ModelNode] = earlier?.revBlock?.nodes ?? []
        var before: [String] = []
        var seen = Set<String>()
        func take(_ name: String) -> Bool {
            guard name != made, !locals.contains(name), seen.insert(name).inserted else { return true }
            if let node = nodes[name] ?? materialize(name, for: Parameter(name: "x", type: "Real", dimension: 0, description: "")) {
                if !parents.contains(node) { parents.append(node) }
                return true
            }
            guard let helper = helperTexts[name] else { return false }
            for other in RevModelReader.variables(in: helper.value) where !take(other) { return false }
            before.append(helper.text)
            return true
        }
        let notesBefore = result.notes.count
        for name in used where !take(name) {
            result.notes.removeSubrange(notesBefore...)
            return false
        }
        result.notes.removeSubrange(notesBefore...)
        // (what is already among the lines of the variable is not said again)
        let known = earlier?.revBlock?.lines ?? []
        let block = RevBlock(lines: known + before.filter { !known.contains($0) } + lines, nodes: parents)
        if let node = earlier {
            node.revBlock = block
            for parent in parents where !result.edges.contains(where: { $0.to === node && $0.from === parent }) {
                if let edge = Connection(to: node, from: parent, type: .modelParameter) { result.edges.append(edge) }
            }
            return true
        }
        // numbers that cannot be less than nothing, if every value given is plainly one: a rate, the size of a rate
        func isPositive(_ value: RevExpr) -> Bool {
            switch value {
            case .number(let number, _): return number >= 0
            case .call(.name("abs"), _), .call(.name("exp"), _): return true
            case .name(let name): return ["RealPos", "Probability", "Natural"].contains(nodes[name]?.node.type ?? "")
            default: return false
            }
        }
        let type = signs.allSatisfy(isPositive) ? "RealPos" : "Real"
        guard let variable = self.variable(type: type, dimension: isMatrix) ?? self.variable(type: "Real", dimension: isMatrix) else { return false }
        let node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
        node.nodeType = .function
        node.revBlock = block
        register(node, name: made, frames: [], line: currentLine)
        for parent in parents {
            if let edge = Connection(to: node, from: parent, type: .modelParameter) { result.edges.append(edge) }
        }
        return true
    }

    // MARK: - A tree that is made ready before the chain starts from it

    /// The trees that are read and given names, by name: the number of each.
    private var treeRoots: [String: Int] = [:]
    /// Where each was read, and whether as a tree without a clock (readBranchLengthTrees).
    private var treeRootsRead: [String: (line: Int, withoutClock: Bool)] = [:]
    /// The names of things the script works out from such a tree (the tree made ultrametric, the taxa of one of its groups).
    private var treeDerived = Set<String>()
    /// What the script does with such trees, in order: a name that is given a value worked out from one,
    /// or something done to one in place (it is given another root). `used` once a starting value takes it.
    private var treeSteps: [(line: Int, text: String, assigns: String?, changes: String?, names: [String], used: Bool)] = []
    /// The files the script writes variables of the model to, by their paths.
    private var filesWritten: [String: String] = [:]

    /// Note what a statement does with a tree that is read. Returns whether the statement is one
    /// that changes such a tree in place, which is all it does.
    private func noteTreeStep(assigned name: String?, value: RevExpr) -> Bool {
        guard frames.isEmpty, passDepth == 0 else { return false }
        func known(_ name: String) -> Bool { return treeRoots[name] != nil || treeDerived.contains(name) }
        if let name = name {
            // (only what reads trees, or names trees that were read, is worked out here: reading data a second time would take the next matrix)
            var readsTrees = false
            func search(_ expression: RevExpr) {
                switch expression {
                case .call(.name(let function), _): if RevModelReader.treeReaders.contains(function) { readsTrees = true }
                case .index(let inner, _): search(inner)
                case .name(let other):
                    switch values[other] {
                    case .trees?, .treesAfter?, .tree?: readsTrees = true
                    default: break
                    }
                default: break
                }
            }
            search(value)
            if readsTrees, case .tree(let number)? = evaluate(value), number >= 1 {
                treeRoots[name] = number
                var withoutClock = false
                func look(_ expression: RevExpr) {
                    switch expression {
                    case .call(.name(let function), _): if function == "readBranchLengthTrees" { withoutClock = true }
                    case .index(let inner, _): look(inner)
                    default: break
                    }
                }
                look(value)
                treeRootsRead[name] = (currentLine, withoutClock)
                treeDerived.remove(name)
                return false
            }
            let used = RevModelReader.names(in: value).filter(known)
            guard !used.isEmpty, nodes[name] == nil else { return false }
            treeRoots[name] = nil
            treeDerived.insert(name)
            treeSteps.append((currentLine, currentText.trimmingCharacters(in: .whitespaces), name, nil, RevModelReader.names(in: value), false))
            return false
        }
        guard case .call(.member(.name(let tree), let method), _) = value, known(tree),
              ["reroot", "rescale", "makeUltrametric", "makeBifurcating", "dropTip", "renumberNodes", "removeDuplicateTaxa", "collapseNegativeBranches", "setNegativeConstraint"].contains(method) else { return false }
        treeSteps.append((currentLine, currentText.trimmingCharacters(in: .whitespaces), nil, tree, RevModelReader.names(in: value), false))
        return true
    }

    /// What is done to make the tree of the given name, from the tree that is read: the lines of the
    /// script, in order, with the tree that is read named by @tree@. Nil if the name is no such tree,
    /// or the tree is taken as it was read.
    private func treePreparation(of name: String) -> (tree: Int, lines: [String], names: Set<String>, at: Set<Int>)? {
        guard treeRoots[name] != nil || treeDerived.contains(name) else { return nil }
        var needed: Set<String> = [name]
        var chosen: [Int] = []
        for index in treeSteps.indices.reversed() {
            let step = treeSteps[index]
            guard (step.assigns.map { needed.contains($0) } ?? false) || (step.changes.map { needed.contains($0) } ?? false) else { continue }
            chosen.append(index)
            needed.formUnion(step.names.filter { treeRoots[$0] != nil || treeDerived.contains($0) })
        }
        let roots = needed.filter { treeRoots[$0] != nil }
        guard !chosen.isEmpty, roots.count == 1, let root = roots.first, let number = treeRoots[root] else { return nil }
        for index in chosen { treeSteps[index].used = true }
        let kind = treeRootsRead[root]?.withoutClock == true ? "@tree:non-clock@" : "@tree:clock@"
        return (number, ["\(root) = \(kind)"] + chosen.reversed().map { treeSteps[$0].text },
                needed, Set(chosen.map { treeSteps[$0].line } + [treeRootsRead[root]?.line ?? -1]))
    }

    /// Take out of the graph the variables that were made for the lines of the script that make a
    /// starting tree ready, now that those lines are kept with the starting value: those nothing else uses.
    private func dropVariables(named names: Set<String>, madeAt lines: Set<Int>) {
        var changed = true
        while changed {
            changed = false
            for (name, node) in nodes {
                let made = lineOfNode[ObjectIdentifier(node)].map { lines.contains($0) } ?? false
                guard names.contains(name) || made, !result.edges.contains(where: { $0.from === node }) else { continue }
                for (known, value) in nodes where value === node { nodes[known] = nil }
                result.edges.removeAll { $0.to === node }
                result.nodes.removeAll { $0 === node }
                changed = true
                break
            }
        }
    }

    /// How many loops that are being read pass by pass the statement at hand is inside.
    private var passDepth = 0
    /// More than 0 while a loop that only puts numbers into chosen places of vectors is followed pass by pass.
    private var fillingPlaces = 0

    /// A loop that is read pass by pass has been left with "break".
    private var breakRequested = false

    /// A value given to an element, and straight after it another under a condition with nothing
    /// said for otherwise (mu[i] <- abs(0); if (i <= n) mu[i] := r_e[i]): the same as the condition
    /// with the first value as what the element is otherwise.
    private static func joiningDefaults(_ statements: [RevStatement]) -> [RevStatement] {
        var joined: [RevStatement] = []
        var position = 0
        while position < statements.count {
            let statement = statements[position]
            if position + 1 < statements.count,
               case .assignment(let target, let op, _) = statement.kind, op == "<-" || op == "=", case .index = target,
               case .conditional(let condition, let then, let otherwise) = statements[position + 1].kind, otherwise.isEmpty, then.count == 1,
               case .assignment(let conditionalTarget, ":=", _) = then[0].kind,
               String(describing: target) == String(describing: conditionalTarget) {
                var both = statements[position + 1]
                both.kind = .conditional(condition: condition, then: then, otherwise: [statement])
                joined.append(both)
                position += 2
                continue
            }
            joined.append(statement)
            position += 1
        }
        return joined
    }

    /// Whether a statement makes one element a function of the model if a condition holds and something else otherwise.
    private static func isElementEitherWay(_ statement: RevStatement) -> Bool {
        guard case .conditional(_, let then, let otherwise) = statement.kind, then.count == 1, otherwise.count == 1,
              case .assignment(let target, ":=", _) = then[0].kind, case .index = target,
              case .assignment(let other, _, _) = otherwise[0].kind else { return false }
        return String(describing: target) == String(describing: other)
    }

    private func process(_ statements: [RevStatement]) {
        let statements = frames.isEmpty && passDepth == 0 ? statements : RevModelReader.joiningDefaults(statements)
        for statement in statements {
            currentLine = statement.line
            currentText = statement.text
            // (regional features are read, and taken apart, by RevBayes when the model is run)
            if featureStatement(statement) { continue }
            if fileInputStatement(statement) { continue }
            switch statement.kind {
            case .other(let reason):
                note(reason)
            case .loop(let index, let range, let body):
                loop(index: index, range: range, body: body)
            case .conditional(let condition, let then, let otherwise):
                conditional(condition: condition, then: then, otherwise: otherwise)
            case .assignment(let target, let op, let value):
                assignment(target: target, op: op, value: value)
            case .expression(.name("break")):
                // out of the loop that is being read pass by pass
                breakRequested = true
            case .expression(let expression):
                self.expression(withoutCounters(expression))
            }
            if breakRequested { return }
        }
    }

    // MARK: - Loops

    private func loop(index: String, range: RevExpr, body: [RevStatement]) {
        // Over the trees an earlier analysis sampled (for (T in trees): the age of the oldest of them):
        // read once for each tree, which the index stands for.
        if frames.isEmpty, case .treeSet(let found)? = evaluate(range) {
            guard let set = found else {
                for statement in body { RevModelReader.assigned(in: statement).forEach { waitingForData.insert($0) } }
                note("The loop is over the trees of a file that an earlier analysis wrote. Connect a Read Tree tool holding that file to the Model Tool, then read the script again.", needsData: true)
                return
            }
            let before = values[index]
            for number in stride(from: set.first, to: set.first + set.count, by: set.step) where number <= trees.count {
                values[index] = .tree(number)
                process(body)
            }
            values[index] = before
            return
        }
        var upper: Int?
        var lower = 1
        var countsDown = false
        if case .binary(":", let low, let high) = range,
           case .number(let first, _)? = evaluate(low), case .number(let last, _)? = evaluate(high),
           first == first.rounded(), last == last.rounded(), abs(first) < 1e9, abs(last) < 1e9 {
            // a plate has no order, so n:1 is the same plate as 1:n
            if first == 1 && last >= 1 { upper = RevModelReader.index(last) } else if last == 1 && first >= 1 { upper = RevModelReader.index(first); countsDown = first > 1 }
            // from a later element on, the first ones being given on their own: x[i] from x[i-1]
            else if first > 1 && last >= first && first <= 1000 { upper = RevModelReader.index(last); lower = RevModelReader.index(first) }
        }
        // Over the branches of a tree of taxa that are not known yet (2n - 3
        // without a root, 2n - 2 with one): a plate that takes its size from
        // the alignment when one is connected.
        var branchesLater: Bool?
        if upper == nil, case .binary(":", let low, let high) = range {
            for (one, other) in [(low, high), (high, low)] {
                if case .number(1, _)? = evaluate(one), case .taxaLinear(let a, let b)? = evaluate(other), a == 2, b == -3 || b == -2 {
                    branchesLater = (b == -2)
                    upper = 1
                }
            }
        }
        // A loop that counts something up as it goes (which characters have two states, three, ...;
        // idx = idx + 1; n_states += choose(n, k)) is no plate: each of its passes is read on its own,
        // with the index a number.
        // So is a short loop with a condition on its index alone (if (i != j)): what each pass defines
        // depends on which pass it is.
        if frames.isEmpty, branchesLater == nil, case .binary(":", let low, let high) = range,
           case .number(let first, _)? = evaluate(low), case .number(let last, _)? = evaluate(high),
           first == first.rounded(), last == last.rounded(), first >= 0, last >= first, last - first < 64,
           RevModelReader.countsAsItGoes(body) || (last - first < 16 && (hasConditionOnIndices(body, indices: [index])
                || RevModelReader.readsTables(body) || RevModelReader.givesElementsTwoWays(body))) {
            let before = values[index]
            passDepth += 1
            for pass in RevModelReader.index(first)...RevModelReader.index(last) {
                values[index] = .number(Double(pass), isInteger: true)
                process(body)
                if breakRequested { breakRequested = false; break }
            }
            passDepth -= 1
            values[index] = before
            return
        }
        // A loop that only puts numbers into chosen places of vectors of numbers (the ranges that are
        // allowed at the root, by their numbers: j = allowed[i]; pi[j] <- 1; a row of a matrix, number by
        // number: rho[1][i] <- p) is the script's own reckoning: it is followed pass by pass. So is any
        // such loop over the numbers of a vector (for (i in poorly_sampled)).
        if frames.isEmpty, branchesLater == nil, fillsChosenPlaces(body, index: index, range: range) {
            var passes: [Double] = []
            if case .vector(let numbers, _, _)? = evaluate(range) {
                passes = numbers
            } else if case .binary(":", let low, let high) = range, case .number(let first, _)? = evaluate(low), case .number(let last, _)? = evaluate(high),
                      first == first.rounded(), last == last.rounded(), first >= 0, last >= first, last - first < 5000 {
                passes = (RevModelReader.index(first)...RevModelReader.index(last)).map { Double($0) }
            }
            if !passes.isEmpty, passes.count <= 5000 {
                let before = values[index]
                passDepth += 1
                fillingPlaces += 1
                for pass in passes {
                    values[index] = .number(pass, isInteger: pass == pass.rounded())
                    process(body)
                }
                fillingPlaces -= 1
                passDepth -= 1
                values[index] = before
                return
            }
        }
        // A loop that defines nothing of the model but sorts things out with conditions (which taxa are
        // not of the outgroup: the ingroup) is the script's own reckoning: it is followed pass by pass.
        if frames.isEmpty, branchesLater == nil, case .binary(":", let low, let high) = range,
           case .number(let first, _)? = evaluate(low), case .number(let last, _)? = evaluate(high),
           first == first.rounded(), last == last.rounded(), first >= 0, last >= first, last - first < 5000,
           !RevModelReader.definesVariables(body), RevModelReader.hasCondition(body) || RevModelReader.listsNames(body) {
            let before = values[index]
            passDepth += 1
            for pass in RevModelReader.index(first)...RevModelReader.index(last) {
                values[index] = .number(Double(pass), isInteger: true)
                process(body)
                if breakRequested { breakRequested = false; break }
            }
            passDepth -= 1
            values[index] = before
            return
        }
        // A loop that only says something of the elements of a variable (x[i].clamp(data[i])), where an
        // earlier loop that was read pass by pass made each element a variable of its own (x[1], x[2], ...):
        // followed pass by pass too, so that each statement finds its element. (Read as a plate, the
        // statements would find no variable called x, and what the elements are observed to be would be lost.)
        if frames.isEmpty, branchesLater == nil, case .binary(":", let low, let high) = range,
           case .number(let first, _)? = evaluate(low), case .number(let last, _)? = evaluate(high),
           first == first.rounded(), last == last.rounded(), first >= 1, last >= first, last - first < 5000,
           saysOnlyOfElementsThatAreVariables(body, index: index, first: RevModelReader.index(first)) {
            let before = values[index]
            passDepth += 1
            for pass in RevModelReader.index(first)...RevModelReader.index(last) {
                values[index] = .number(Double(pass), isInteger: true)
                process(body)
            }
            passDepth -= 1
            values[index] = before
            return
        }
        // A loop that fills a variable element by element, with conditions on the indices, from
        // variables of the model (a matrix of rates put together from other matrices): kept as it is written.
        if upper == nil, keepAsWritten(body) { return }
        guard let size = upper else {
            // what the loop would have defined is not there; say so once, here
            for statement in body {
                if case .assignment(let target, _, _) = statement.kind {
                    var base = target
                    while case .index(let inner, _) = base { base = inner }
                    if case .name(let name) = base { failedNames.insert(name) }
                }
            }
            if RevModelReader.mentionsOnlyAnalysis(body) {
                result.analysisStatements += 1
            } else if needsData(range) || RevModelReader.names(in: range).contains(where: { dataDependent.contains($0) || waitingForData.contains($0) }) {
                for statement in body { RevModelReader.assigned(in: statement).forEach { waitingForData.insert($0) } }
                note("The size of the loop comes from the data or the tree. Connect them to the Model Tool, then read the script again.", needsData: true)
            } else if !RevModelReader.definesVariables(body) {
                // nothing of the model is defined in it (files are read, tables put together): the script's own business
                result.otherStatements += 1
            } else {
                note("The loop does not run from 1 to a number that is known, so it cannot be drawn as a plate.")
            }
            return
        }
        // A loop over the same things as an earlier one (the same index, as
        // many passes, inside the same loop) is the same plate: what the two
        // define goes together, element by element.
        let earlier = loopFrames.first { $0.index == index && $0.upper == size && $0.lower == lower && $0.outer === frames.last && ($0.branchesOf == nil) == (branchesLater == nil) }
        let frame = earlier ?? LoopFrame(index: index, upper: size, outer: frames.last)
        frame.lower = lower
        if earlier == nil { loopFrames.append(frame) }
        if countsDown { frame.countsDown = true }
        if let rooted = branchesLater {
            frame.branchesOf = (nil, rooted)
        }
        // a loop over the branches of the data's tree is a plate that says so
        if let matrix = boundMatrix, RevModelReader.names(in: range).contains(where: { dataDerived.contains($0) }) {
            if size == Tree.numBranches(numLeaves: matrix.numTaxa, rooted: false) {
                frame.branchesOf = (matrix, false)
            } else if size == Tree.numBranches(numLeaves: matrix.numTaxa, rooted: true) {
                frame.branchesOf = (matrix, true)
            }
        }
        frames.append(frame)
        values[index] = nil
        process(body)
        joinVariablesThatGoOnFromOneAnother(in: frame)
        frames.removeLast()
    }

    /// Whether every statement of the body of a loop is a method asked of the element of a variable
    /// that goes with the pass (x[i].clamp(...)), where the graph has no variable called x but has
    /// the elements as variables of their own (x[1] for the first pass).
    private func saysOnlyOfElementsThatAreVariables(_ body: [RevStatement], index: String, first: Int) -> Bool {
        guard !body.isEmpty else { return false }
        return body.allSatisfy { statement in
            guard case .expression(.call(.member(.index(.name(let whole), .name(let used)), let method), _)) = statement.kind,
                  used == index, ["clamp", "setValue"].contains(method) else { return false }
            return nodes[whole] == nil && nodes["\(whole)[\(first)]"] != nil
        }
    }

    // MARK: - Conditions

    private static let conditionReason = "Conditions (if) cannot be shown in a model graph."

    /// A condition is kept in one shape: in a loop, each element of a variable
    /// worked out one way if the condition holds and another way otherwise,
    ///
    ///     if ( tree.isRoot( tree.parent(i) ) ) { x[i] := a * m[i] } else { x[i] := x[tree.parent(i)] * m[i] }
    ///
    /// The variable is drawn with the function of the first way; the condition
    /// and the other way are kept with it as they are written.
    /// Whether a condition holds, if that can be told while reading: one about numbers the script has given.
    private func truth(_ condition: RevExpr) -> Bool? {
        switch condition {
        case .bool(let flag):
            return flag
        case .name:
            if case .bool(let flag)? = evaluate(condition) { return flag }
            return nil
        case .unary("!", let inner):
            return truth(inner).map { !$0 }
        case .binary(let op, let left, let right) where op == "&&" || op == "||":
            guard let a = truth(left), let b = truth(right) else { return nil }
            return op == "&&" ? (a && b) : (a || b)
        case .binary(let op, let left, let right) where ["<", "<=", "==", "!=", ">=", ">"].contains(op):
            if case .bool(let a)? = evaluate(left), case .bool(let b)? = evaluate(right), op == "==" || op == "!=" { return (a == b) == (op == "==") }
            if case .string(let a)? = evaluate(left), case .string(let b)? = evaluate(right), op == "==" || op == "!=" { return (a == b) == (op == "==") }
            guard case .number(let a, _)? = evaluate(left), case .number(let b, _)? = evaluate(right) else { return nil }
            switch op {
            case "<": return a < b
            case "<=": return a <= b
            case "==": return a == b
            case "!=": return a != b
            case ">=": return a >= b
            default: return a > b
            }
        default:
            return nil
        }
    }

    /// Whether statements define variables of a model: something drawn from a distribution, or worked out by a function.
    private static func definesVariables(_ body: [RevStatement]) -> Bool {
        return body.contains { statement in
            switch statement.kind {
            case .assignment(_, let op, let value): return (op == "~" || op == ":=") && !isAnalysis(value)
            case .loop(_, _, let inner): return definesVariables(inner)
            case .conditional(_, let then, let otherwise): return definesVariables(then + otherwise)
            case .expression(let expression):
                // (or say what a variable is observed to be)
                if case .call(.member(_, let method), _) = expression { return ["clamp", "clampCharData", "setValue"].contains(method) }
                return false
            case .other: return false
            }
        }
    }

    /// Whether the statements of a loop do nothing but give numbers to names and to places of vectors
    /// of numbers, at least one of them a place the loop could not be a plate for: one chosen by a name
    /// the loop itself gives a number (j = allowed[i]; x[j] <- 1), one in a row of a matrix (x[1][i] <- p),
    /// or any place at all in a loop over the numbers of a vector, not from 1 to n.
    private func fillsChosenPlaces(_ body: [RevStatement], index: String, range: RevExpr) -> Bool {
        guard !body.isEmpty, !RevModelReader.definesVariables(body) else { return false }
        var overVector = false
        if case .binary(":", _, _) = range {} else if case .vector? = evaluate(range) { overVector = true } else { return false }
        var given = Set<String>()
        var chosen = overVector
        for statement in body {
            guard case .assignment(let target, let op, let value) = statement.kind, op == "<-" || op == "=" else { return false }
            // (numbers only: nothing of the model, nothing that is read)
            guard RevModelReader.variables(in: value).allSatisfy({ nodes[$0] == nil }), !RevModelReader.isAnalysis(value) else { return false }
            if case .call = value, !{ if case .call(.name(let function), _) = value { return ["Probability", "RealPos", "Real", "Natural", "Integer", "abs"].contains(function) } else { return false } }() { return false }
            switch target {
            case .name(let name):
                guard nodes[name] == nil else { return false }
                given.insert(name)
            case .index(let base, let position):
                guard let root = RevModelReader.rootName(base), nodes[root] == nil else { return false }
                if case .name(let place) = position, given.contains(place) { chosen = true }
                if case .index(_, let row) = base {
                    guard case .number = row, case .name(let place) = position, place == index else { return false }
                    chosen = true
                } else if case .name(let place) = position, place != index, !given.contains(place) {
                    return false
                } else if case .name = position {} else { return false }
            default:
                return false
            }
        }
        return chosen
    }

    /// Whether statements put the names of taxa into a list, one for each pass: names[i] = taxa[i].getName()
    private static func listsNames(_ body: [RevStatement]) -> Bool {
        return body.contains { statement in
            guard case .assignment(.index, let op, .call(.member(_, let method), let none)) = statement.kind else { return false }
            return (op == "=" || op == "<-") && none.isEmpty && ["getName", "getSpeciesName"].contains(method)
        }
    }

    /// Whether statements hold a condition, at any depth.
    private static func hasCondition(_ body: [RevStatement]) -> Bool {
        return body.contains { statement in
            switch statement.kind {
            case .conditional: return true
            case .loop(_, _, let inner): return hasCondition(inner)
            default: return false
            }
        }
    }

    /// Whether statements read tables of numbers from files (one for each pass, by a name made from the index).
    private static func readsTables(_ body: [RevStatement]) -> Bool {
        return body.contains { statement in
            switch statement.kind {
            case .assignment(_, _, let value):
                var found = false
                func look(_ expression: RevExpr) {
                    switch expression {
                    case .call(.name(let reader), _) where RevModelReader.tableReaders.contains(reader): found = true
                    case .call(let callee, let arguments): look(callee); arguments.forEach { look($0.value) }
                    case .index(let a, let b), .binary(_, let a, let b): look(a); look(b)
                    case .member(let a, _), .unary(_, let a): look(a)
                    default: break
                    }
                }
                look(value)
                return found
            case .loop(_, _, let inner): return readsTables(inner)
            case .conditional(_, let then, let otherwise): return readsTables(then + otherwise)
            default: return false
            }
        }
    }

    /// Whether statements give the elements of one variable in two ways (all of them one value, x[i][j] <- 0,
    /// and then some of them another, x[i][i] := rate): which element gets which depends on the pass.
    private static func givesElementsTwoWays(_ body: [RevStatement]) -> Bool {
        var ways: [String: Set<String>] = [:]
        func look(_ statements: [RevStatement]) {
            for statement in statements {
                switch statement.kind {
                case .assignment(let target, _, _):
                    var base = target
                    var indices: [String] = []
                    while case .index(let inner, let index) = base {
                        if case .name(let name) = index { indices.insert(name, at: 0) } else { indices.insert("?", at: 0) }
                        base = inner
                    }
                    // (with two indices, the one statement that differs is read pass by pass where it stands; deeper than that, the whole loop is)
                    if case .name(let name) = base, indices.count >= 3, !indices.contains("?") { ways[name, default: []].insert(indices.joined(separator: ",")) }
                case .loop(_, _, let inner): look(inner)
                case .conditional(_, let then, let otherwise): look(then + otherwise)
                default: break
                }
            }
        }
        look(body)
        return ways.values.contains { $0.count >= 2 }
    }

    /// Whether statements hold a condition that is about the indices of their loops and numbers the
    /// script has given, and nothing else (if (i != j)): one that is decided for each pass.
    private func hasConditionOnIndices(_ body: [RevStatement], indices: [String]) -> Bool {
        return body.contains { statement in
            switch statement.kind {
            case .conditional(let condition, let then, let otherwise):
                let named = RevModelReader.names(in: condition)
                if named.contains(where: { indices.contains($0) }),
                   named.allSatisfy({ name in
                       if indices.contains(name) { return true }
                       // numbers the script has given, on their own or in a vector or a table that is read
                       switch self.evaluate(.name(name)) {
                       case .number?, .vector?, .table?: return true
                       default: return self.values.keys.contains { key in
                           if key.hasPrefix(name + "["), case .table? = self.values[key] { return true }
                           return false
                       }
                       }
                   }) {
                    return true
                }
                return hasConditionOnIndices(then + otherwise, indices: indices)
            case .loop(let inner, let range, let statements):
                // (in a long loop further in, an element that is one thing under a condition on the index and
                // another otherwise is drawn on the plate of that loop, with its condition: no reason to go pass by pass)
                if case .binary(":", let low, let high) = range, case .number(let first, _)? = self.evaluate(low),
                   case .number(let last, _)? = self.evaluate(high), last - first >= 16 {
                    let rest = RevModelReader.joiningDefaults(statements).filter { !RevModelReader.isElementEitherWay($0) }
                    return hasConditionOnIndices(rest, indices: indices + [inner])
                }
                return hasConditionOnIndices(statements, indices: indices + [inner])
            default:
                return false
            }
        }
    }

    /// Whether the statements of a loop count something up as they go (idx = idx + 1): such a loop
    /// cannot be a plate, but with a size that is known each of its passes can be read on its own.
    private static func countsAsItGoes(_ body: [RevStatement]) -> Bool {
        return body.contains { statement in
            switch statement.kind {
            case .assignment(.name(let name), let op, let value):
                return (op == "=" || op == "<-") && names(in: value).contains(name)
            case .conditional(_, let then, let otherwise):
                return countsAsItGoes(then + otherwise)
            case .loop(_, _, let inner):
                return countsAsItGoes(inner)
            default:
                return false
            }
        }
    }

    private func conditional(condition: RevExpr, then: [RevStatement], otherwise: [RevStatement]) {
        let line = currentLine, text = currentText
        // A condition about numbers the script has given is decided here: the statements of the side that holds are read.
        if !RevModelReader.names(in: condition).contains(where: { name in frames.contains { $0.index == name } }), let holds = truth(condition) {
            process(holds ? then : otherwise)
            return
        }
        if RevModelReader.mentionsOnlyAnalysis(then + otherwise) || (then + otherwise).isEmpty {
            result.analysisStatements += 1
            return
        }
        // In a loop, for one pass only (if (i == 30) { ... }): what the statements define that is not an
        // element of the loop is defined once, as if it stood before the loop; what is left is the
        // element of each pass, one way if the condition holds and another way otherwise.
        var then = then, otherwise = otherwise
        if !frames.isEmpty, case .binary("==", let a, let b) = condition,
           { if case .name(let n) = a { return frames.last?.index == n } else { return false } }(), case .number? = evaluate(b) {
            func plain(_ statement: RevStatement) -> Bool {
                if case .assignment(.name, _, _) = statement.kind { return true }
                return false
            }
            let lifted = then.filter(plain)
            if !lifted.isEmpty, lifted.count < then.count {
                let inside = frames
                frames = []
                process(lifted)
                frames = inside
                then = then.filter { !plain($0) }
                currentLine = line
                currentText = text
            }
        }
        func giveUp() {
            currentLine = line
            currentText = text
            for statement in then + otherwise {
                if case .assignment(let target, _, _) = statement.kind {
                    var base = target
                    while case .index(let inner, _) = base { base = inner }
                    if case .name(let name) = base, nodes[name] == nil { failedNames.insert(name) }
                }
            }
            // (about numbers that come from data that is not connected yet: it waits for the data)
            if needsData(condition) || RevModelReader.names(in: condition).contains(where: { dataDependent.contains($0) || waitingForData.contains($0) }) {
                for statement in then + otherwise { RevModelReader.assigned(in: statement).forEach { waitingForData.insert($0) } }
                note("The condition is about the data. Connect the data to the Model Tool, then read the script again.", needsData: true)
                return
            }
            note(RevModelReader.conditionReason)
        }
        guard let frame = frames.last, then.count == 1, otherwise.count == 1,
              case .assignment(let target, ":=", let first) = then[0].kind,
              case .assignment(let otherTarget, let otherOp, let second) = otherwise[0].kind, [":=", "<-", "="].contains(otherOp),
              let (name, targetFrames) = self.target(target), let (otherName, _) = self.target(otherTarget),
              name == otherName, targetFrames.last === frame else {
            giveUp()
            return
        }
        // A tree that is read and is asked about (which branch is at the root)
        // is a constant of the graph: a tree with a root, which is what can be asked that.
        for mentioned in RevModelReader.names(in: condition) + RevModelReader.names(in: second) {
            if case .tree? = pending[mentioned]?.value {
                _ = materialize(mentioned, for: Parameter(name: "tree", type: "TimeTree", dimension: 0, description: ""))
            }
            // (one that is in the graph already, as a tree of any kind, becomes one with a root)
            if let known = nodes[mentioned] { takeAsRooted(known) }
        }
        guard let conditionText = modelText(condition) else {
            giveUp()
            return
        }
        // the first way, as the function of the variable
        currentLine = then[0].line
        currentText = then[0].text
        let notesBefore = result.notes.count
        assignment(target: target, op: ":=", value: first)
        guard let node = nodes[name], node.nodeType == .function, result.notes.count == notesBefore,
              (framesOfNode[ObjectIdentifier(node)] ?? []).last === frame else { return }
        // the other way, as it is written (it may use other elements of the variable itself)
        currentLine = otherwise[0].line
        currentText = otherwise[0].text
        guard let otherText = modelText(second) ?? literalText(second) else {
            note("What the variable is when the condition does not hold is an expression the Model Tool cannot keep.")
            failedNames.insert(name)
            return
        }
        var mentioned: [ModelNode] = []
        for other in modelNodes(in: condition) + modelNodes(in: second) where other !== node && !mentioned.contains(other) {
            mentioned.append(other)
        }
        node.alternative = RevAlternative(condition: conditionText, otherwise: otherText, nodes: mentioned, countsDown: frame.countsDown)
        for parent in mentioned where !result.edges.contains(where: { $0.to === node && $0.from === parent }) {
            if let edge = Connection(to: node, from: parent, type: .modelParameter) {
                result.edges.append(edge)
            }
        }
    }

    /// Names that were not defined because their loop waits for the data or the tree to give its size.
    private var waitingForData = Set<String>()

    /// The names a statement assigns to, in the conditions and loops inside it as well.
    private static func assigned(in statement: RevStatement) -> [String] {
        switch statement.kind {
        case .assignment(let target, _, _):
            var base = target
            while case .index(let inner, _) = base { base = inner }
            if case .name(let name) = base { return [name] }
            return []
        case .loop(_, _, let body): return body.flatMap { assigned(in: $0) }
        case .conditional(_, let then, let otherwise): return (then + otherwise).flatMap { assigned(in: $0) }
        default: return []
        }
    }

    /// A tree that is read, and is a constant of the graph, is taken to be one
    /// with a root (it is then read with its clock): for what can only be
    /// asked of, or done on, a tree with a root.
    private func takeAsRooted(_ node: ModelNode) {
        guard node.nodeType == .constant, (node.constantValue as? TypeBundle)?.inputTreeNumber != nil,
              node.node.type != "TimeTree", let rooted = variable(type: "TimeTree", dimension: 0) else { return }
        node.node = rooted
        node.name = rooted.type
    }

    /// Whether a loop holds nothing but statements about the analysis.
    private static func mentionsOnlyAnalysis(_ body: [RevStatement]) -> Bool {
        // (a move the statements make and give a name to is of the analysis too: what is done to it, and where it is put)
        var made = Set<String>()
        for statement in body {
            if case .assignment(let target, _, let value) = statement.kind, isAnalysis(value) {
                var base = target
                while case .index(let inner, _) = base { base = inner }
                if case .name(let name) = base { made.insert(name) }
            }
        }
        func ofTheAnalysis(_ expression: RevExpr) -> Bool {
            if isAnalysis(expression) { return true }
            var base = expression
            while true {
                if case .call(let callee, _) = base { base = callee } else if case .member(let inner, _) = base { base = inner }
                else if case .index(let inner, _) = base { base = inner } else { break }
            }
            if case .name(let name) = base { return made.contains(name) }
            return false
        }
        return !body.isEmpty && body.allSatisfy { statement in
            switch statement.kind {
            case .expression(let expression): return ofTheAnalysis(expression)
            case .assignment(_, _, let value): return isAnalysis(value)
            case .loop(_, _, let inner): return mentionsOnlyAnalysis(inner)
            case .conditional(_, let then, let otherwise): return mentionsOnlyAnalysis(then + otherwise)
            case .other: return false
            }
        }
    }

    /// Whether a value is a tree (or its taxa) of a file that no Read Tree tool connected to the Model Tool holds.
    private func isTreeNotConnected(_ value: Value?) -> Bool {
        switch value {
        case .tree(let number)?, .treeTaxa(let number)?: return number > trees.count
        case .trees?, .treesAfter?: return trees.isEmpty
        default: return false
        }
    }

    private func needsData(_ expression: RevExpr) -> Bool {
        switch expression {
        case .name(let name):
            if isTreeNotConnected(values[name] ?? constants[name]) { return true }
            if case .taxonTable? = values[name], taxaTable.isEmpty { return true }
            if case .taxaLinear? = values[name] { return true }     // a number that waits for the number of taxa
            if case .dataVector(let parts)? = values[name], parts.isEmpty || parts.contains(where: { $0 == nil }) { return true }
            // data made from data that is not connected, or a matrix that something was done to
            if case .derivedData(_, let used)? = values[name], used.isEmpty || used.contains(where: { $0 == nil }) { return true }
            if case .modifiedData(nil, _)? = values[name] { return true }
            if case .data(nil)? = values[name] { return true }
            // matrices taken one statement at a time, of which some are not connected
            if values[name] == nil, let (parts, _, joined) = listedParts(of: name),
               parts.contains(where: { $0 == nil }) || joined.values.contains(where: { $0.1.contains { $0 == nil } }) { return true }
            return values[name] == nil && pending[name] == nil && dataDependent.contains(name)
        case .binary(_, let a, let b): return needsData(a) || needsData(b)
        case .index(let a, let b):
            if let key = elementKey(expression) {
                if case .data(nil)? = values[key] { return true }
                if case .modifiedData(nil, _)? = values[key] { return true }
            }
            return needsData(a) || needsData(b)
        case .unary(_, let a): return needsData(a)
        case .call(.name(let reader), let arguments) where RevModelReader.tableReaders.contains(reader):
            // a table of numbers that no Read Numbers tool connected to the Model Tool has read
            let file = arguments.first(where: { $0.label == "file" })?.value ?? arguments.first(where: { $0.label == nil })?.value
            guard !chainHasRun, let given = file, case .string(let path)? = evaluate(given) else { return false }
            return !tables.contains { $0.fileName == URL(fileURLWithPath: path).lastPathComponent }
        case .call(let callee, let arguments): return needsData(callee) || arguments.contains { needsData($0.value) }
        case .member(let base, _):
            if case .name(let name) = base, let value = values[name] ?? constants[name] {
                if case .data(nil) = value { return true }
                if case .taxa(nil) = value { return true }
                if case .taxonTable = value, taxaTable.isEmpty { return true }
                if case .fossils = value, taxaTable.isEmpty { return true }
                if isTreeNotConnected(value) { return true }
            }
            return needsData(base)
        default: return false
        }
    }

    /// Names that could not be worked out because no alignment is connected.
    private var dataDependent = Set<String>()

    /// Names whose value was worked out from an alignment (the alignment itself, its taxa, their number, ...).
    private var dataDerived = Set<String>()
    /// The alignment the script's data was last matched to.
    private var boundMatrix: DataMatrix?

    /// Every name an expression mentions.
    private static func names(in expression: RevExpr) -> [String] {
        switch expression {
        case .name(let name): return [name]
        case .index(let a, let b), .binary(_, let a, let b): return names(in: a) + names(in: b)
        case .member(let a, _), .unary(_, let a): return names(in: a)
        case .call(let callee, let arguments): return names(in: callee) + arguments.flatMap { names(in: $0.value) }
        case .vector(let elements): return elements.flatMap { names(in: $0) }
        default: return []
        }
    }

    /// The name of one element of a vector, x[1], if that is what the expression is.
    private func elementKey(_ expression: RevExpr) -> String? {
        var suffix = ""
        var base = expression
        while case .index(let inner, let index) = base {
            guard case .number(let value, _)? = evaluate(index), value == value.rounded(), value >= 1 else { return nil }
            suffix = "[\(RevModelReader.index(value))]" + suffix
            base = inner
        }
        guard case .name(let name) = base, !suffix.isEmpty else { return nil }
        return name + suffix
    }

    /// The plate of a loop, made when it is first needed.
    private func plate(for frame: LoopFrame) -> Plate {
        if let plate = frame.plate { return plate }
        // an index is a single letter, and no two plates share one
        var index = frame.index
        if index.count != 1 || usedIndices.contains(index) {
            index = ["i", "j", "k", "l", "m", "n", "u", "v", "w", "x", "y", "z", "a", "b", "c", "d", "e", "f", "g", "h", "o", "p", "q", "r", "s", "t"]
                .first { !usedIndices.contains($0) } ?? frame.index
        }
        usedIndices.insert(index)
        let plate = Plate(frameOnCanvas: NSRect(x: 0, y: 0, width: 100, height: 100), analysis: analysis, index: index)
        if let outer = frame.outer {
            plate.outerLoop = self.plate(for: outer)
        }
        if let (matrix, rooted) = frame.branchesOf {
            plate.rangeType = Plate.IteratorRange.numberBranches.rawValue
            if let matrix = matrix { plate.assignedMatrix = matrix }
            plate.numBranchesFunc = (rooted ? Plate.NumBrFunction.rooted : Plate.NumBrFunction.unrooted).rawValue
        }
        plate.upperRange = frame.upper
        plate.lowerRange = frame.lower
        frame.plate = plate
        result.plates.append(plate)
        return plate
    }

    // MARK: - Values

    private static let dataReaders: Set<String> = ["readDiscreteCharacterData", "readCharacterData", "readContinuousCharacterData", "readCharacterDataDelimited", "readPoMoCountFile", "readVCF"]

    /// The value of an expression, if it can be worked out while reading.
    private func evaluate(_ expression: RevExpr) -> Value? {
        // how many regional features there are of a kind: feature_CW.size()
        if !featureLists.isEmpty, case .call(.member(let base, "size"), let none) = expression, none.isEmpty, let count = featureCount(base) {
            return .number(Double(count), isInteger: true)
        }
        switch expression {
        case .number(let value, let isInteger):
            return .number(value, isInteger: isInteger)
        case .string(let text):
            return .string(text)
        case .bool(let flag):
            return .bool(flag)
        case .name(let name):
            if let bound = indexValues[name] { return .number(bound, isInteger: true) }
            if frames.contains(where: { $0.index == name }) { return nil }
            return values[name] ?? constants[name]
        case .unary("-", let inner):
            if case .number(let value, let isInteger)? = evaluate(inner) { return .number(-value, isInteger: isInteger) }
            return nil
        case .binary(let op, let left, let right):
            // arithmetic on the number of taxa, while that is not known
            let l = evaluate(left), r = evaluate(right)
            // words joined into one: the name of a file put together from its parts
            if op == "+", case .string(let a)? = l, case .string(let b)? = r { return .string(a + b) }
            // (a word with a number put on its end: the text of a table that is written to a file)
            if op == "+", case .string(let a)? = l, case .number(let b, let whole)? = r { return .string(a + (whole ? String(RevModelReader.whole(b)) : String(b))) }
            if op == "+", case .number(let a, let whole)? = l, case .string(let b)? = r { return .string((whole ? String(RevModelReader.whole(a)) : String(a)) + b) }
            // the whole numbers from one to another, as a vector: 1:n
            if op == ":", case .number(let first, _)? = l, case .number(let last, _)? = r,
               first == first.rounded(), last == last.rounded(), last >= first, last - first <= 100000 {
                return .vector((RevModelReader.index(first)...RevModelReader.index(last)).map { Double($0) }, isInteger: true, isSimplex: false)
            }
            switch (l, r, op) {
            case (.taxaLinear(let a, let b)?, .number(let c, _)?, "+"): return .taxaLinear(a, b + c)
            case (.number(let c, _)?, .taxaLinear(let a, let b)?, "+"): return .taxaLinear(a, b + c)
            case (.taxaLinear(let a, let b)?, .number(let c, _)?, "-"): return .taxaLinear(a, b - c)
            case (.number(let c, _)?, .taxaLinear(let a, let b)?, "-"): return .taxaLinear(-a, c - b)
            case (.taxaLinear(let a, let b)?, .number(let c, _)?, "*"): return .taxaLinear(a * c, b * c)
            case (.number(let c, _)?, .taxaLinear(let a, let b)?, "*"): return .taxaLinear(a * c, b * c)
            case (.taxaLinear(let a, let b)?, .number(let c, _)?, "/") where c != 0: return .taxaLinear(a / c, b / c)
            case (.taxaLinear, _, _), (_, .taxaLinear, _): return nil
            default: break
            }
            func combine(_ a: Double, _ b: Double) -> Double? {
                switch op {
                case "+": return a + b
                case "-": return a - b
                case "*": return a * b
                case "/": return b == 0 ? nil : a / b
                case "^": return pow(a, b)
                default: return nil
                }
            }
            // every element of a vector with a number, or two vectors element by element
            var pairs: [(Double, Double)]?
            var wholeNumbers = false
            switch (l, r) {
            case (.vector(let a, let aInteger, _)?, .number(let b, let bInteger)?):
                pairs = a.map { ($0, b) }
                wholeNumbers = aInteger && bInteger
            case (.number(let a, let aInteger)?, .vector(let b, let bInteger, _)?):
                pairs = b.map { (a, $0) }
                wholeNumbers = aInteger && bInteger
            case (.vector(let a, let aInteger, _)?, .vector(let b, let bInteger, _)?) where a.count == b.count:
                pairs = Array(zip(a, b))
                wholeNumbers = aInteger && bInteger
            default:
                break
            }
            if let pairs = pairs {
                let combined = pairs.compactMap { combine($0.0, $0.1) }
                guard combined.count == pairs.count, !combined.isEmpty else { return nil }
                return .vector(combined, isInteger: wholeNumbers && op != "/" && combined.allSatisfy { $0 == $0.rounded() }, isSimplex: false)
            }
            guard case .number(let a, let aInteger)? = l, case .number(let b, let bInteger)? = r, let combined = combine(a, b) else { return nil }
            let integers = aInteger && bInteger
            switch op {
            case "/": return .number(combined, isInteger: false)
            case "^": return .number(combined, isInteger: integers && b >= 0)
            default: return .number(combined, isInteger: integers)
            }
        case .vector(let elements):
            return vector(elements, isSimplex: false)
        case .call(.name(let function), let arguments):
            let plain = arguments.map { $0.value }
            switch function {
            case "clade":
                var names: [String] = []
                if plain.count == 1, case .modelLiteral(let text, let variables)? = evaluate(plain[0]) {
                    return .modelLiteral("clade(\(text))", variables)
                }
                // of several words the script put together: clade(ingroup)
                if plain.count == 1, case .strings(let words)? = evaluate(plain[0]), !words.isEmpty { return .clade(words) }
                for argument in plain {
                    guard case .string(let name)? = evaluate(argument) else { return nil }
                    names.append(name)
                }
                return names.isEmpty ? nil : .clade(names)
            case "v":
                return vector(plain, isSimplex: false)
            case "simplex":
                // of numbers written out, or of a vector of numbers
                var whole: Value? = vector(plain, isSimplex: false)
                if plain.count == 1, case .vector? = evaluate(plain[0]) { whole = evaluate(plain[0]) }
                guard case .vector(let numbers, _, _)? = whole else { return nil }
                let total = numbers.reduce(0, +)
                guard total > 0 else { return nil }
                return .vector(numbers.map { $0 / total }, isInteger: false, isSimplex: true)
            case "rep":
                guard plain.count == 2, case .number(let value, let isInteger)? = evaluate(plain[0]),
                      case .number(let count, _)? = evaluate(plain[1]), count >= 1, count <= 100000, count == count.rounded() else { return nil }
                return .vector(Array(repeating: value, count: RevModelReader.index(count)), isInteger: isInteger, isSimplex: false)
            case "int":
                // a whole number, of a number or of a number written as a word: int("4")
                guard plain.count == 1 else { return nil }
                switch evaluate(plain[0]) {
                case .number(let value, _)?: return .number(value.rounded(.towardZero), isInteger: true)
                case .string(let word)?:
                    guard let value = Double(word.trimmingCharacters(in: .whitespaces)) else { return nil }
                    return .number(value.rounded(.towardZero), isInteger: true)
                default: return nil
                }
            case "Probability", "RealPos", "Real", "Natural", "Integer":
                // a number said to be of a kind is the same number
                guard plain.count == 1, case .number(let value, let isInteger)? = evaluate(plain[0]) else { return nil }
                if function == "Probability" && (value < 0 || value > 1) { return nil }
                return .number(value, isInteger: isInteger)
            case "choose":
                // how many ways there are to pick k of n
                guard plain.count == 2, case .number(let n, _)? = evaluate(plain[0]), case .number(let k, _)? = evaluate(plain[1]),
                      n == n.rounded(), k == k.rounded(), n >= 0, k >= 0, n <= 60 else { return nil }
                if k > n { return .number(0, isInteger: true) }
                var ways = 1.0
                for step in 0..<Int(min(k, n - k)) { ways = ways * (n - Double(step)) / Double(step + 1) }
                return .number(ways.rounded(), isInteger: true)
            case "seq":
                // numbers a step apart: seq(1, 9, 2)
                guard plain.count == 3, case .number(let first, let a)? = evaluate(plain[0]), case .number(let last, let b)? = evaluate(plain[1]),
                      case .number(let step, let c)? = evaluate(plain[2]), step != 0, (last - first) / step >= 0, (last - first) / step <= 100000 else { return nil }
                let count = Int(((last - first) / step + 1e-9).rounded(.down)) + 1
                return .vector((0..<count).map { first + Double($0) * step }, isInteger: a && b && c, isSimplex: false)
            case "max", "min":
                // the greatest or the least of several numbers, or of the numbers of a vector
                var numbers: [Double] = []
                var whole = true
                for argument in plain {
                    switch evaluate(argument) {
                    case .number(let value, let isInteger)?: numbers.append(value); whole = whole && isInteger
                    case .vector(let values, let isInteger, _)?: numbers.append(contentsOf: values); whole = whole && isInteger
                    default:
                        // (numbers written in brackets, some of them worked out: [a, tree.rootAge()])
                        guard case .vector(let elements) = argument else { return nil }
                        for element in elements {
                            guard case .number(let value, let isInteger)? = evaluate(element) else { return nil }
                            numbers.append(value)
                            whole = whole && isInteger
                        }
                    }
                }
                guard let result = function == "max" ? numbers.max() : numbers.min() else { return nil }
                return .number(result, isInteger: whole)
            case "abs", "sqrt", "ln", "log", "exp", "floor", "ceil", "round":
                // (of each of the numbers of a vector)
                if function == "abs", plain.count == 1, case .vector(let numbers, let isInteger, _)? = evaluate(plain[0]) {
                    return .vector(numbers.map { abs($0) }, isInteger: isInteger, isSimplex: false)
                }
                guard plain.count == 1, case .number(let value, let isInteger)? = evaluate(plain[0]) else { return nil }
                switch function {
                case "abs": return .number(abs(value), isInteger: isInteger)
                case "sqrt": return value < 0 ? nil : .number(value.squareRoot(), isInteger: false)
                case "ln", "log": return value <= 0 ? nil : .number(Foundation.log(value), isInteger: false)
                case "exp": return .number(Foundation.exp(value), isInteger: false)
                case "floor": return .number(value.rounded(.down), isInteger: true)
                case "ceil": return .number(value.rounded(.up), isInteger: true)
                default: return .number(value.rounded(), isInteger: true)
                }
            default:
                if RevModelReader.tableReaders.contains(function) { return tableRead(arguments) }
                if RevModelReader.dataReaders.contains(function) {
                    // a folder of alignments, read all at once: all the alignments connected to the Model Tool, in order
                    if function != "readCharacterDataDelimited", let file = plain.first, case .string(let path)? = evaluate(file),
                       path.hasSuffix("/") || URL(fileURLWithPath: path).pathExtension.isEmpty {
                        if boundMatrix == nil { boundMatrix = matrices.first }
                        return .dataVector(matrices.map { Optional($0) })
                    }
                    let matrix = matrixRead(file: plain.first)
                    // counts of alleles: the script says the size of the virtual population they are read with
                    if function == "readPoMoCountFile", let matrix = matrix, matrix.isAlleleCounts,
                       let asked = arguments.first(where: { $0.label == "virtualPopulationSize" })?.value ?? (plain.count > 1 ? plain[1] : nil),
                       case .number(let size, _)? = evaluate(asked), size == size.rounded(), size >= 2, size < 100000 {
                        matrix.virtualPopulationSize = RevModelReader.index(size)
                    }
                    // variants: the Read Data tool holds them as RevBayes reads them by itself, 0 and 1
                    if function == "readVCF", let asked = arguments.first(where: { $0.label == "type" })?.value ?? (plain.count > 1 ? plain[1] : nil),
                       case .string(let type)? = evaluate(asked), type != "binary" {
                        note("The script reads its variants as \(type). The Read Data tool reads a file of variants as RevBayes does unless told otherwise: 0 for the reference allele and 1 for the other.")
                    }
                    // counts: the script says how many states the model allows for
                    if function == "readCharacterDataDelimited", let matrix = matrix, matrix.dataType == .NaturalNumbers,
                       let asked = arguments.first(where: { $0.label == "stateLabels" })?.value {
                        switch evaluate(asked) {
                        case .number(let states, _)? where states == states.rounded() && states >= 1 && states < 100000:
                            if RevModelReader.index(states) > matrix.numberOfCountStates { matrix.numberOfCountStates = RevModelReader.index(states) }
                        case .string(let labels)?:
                            if labels.count > matrix.numberOfCountStates { matrix.numberOfCountStates = labels.count }
                        default: break
                        }
                    }
                    // counts: the script names the states from a file
                    if function == "readCharacterDataDelimited", let matrix = matrix, matrix.dataType == .NaturalNumbers, matrix.stateNames.isEmpty,
                       let asked = arguments.first(where: { $0.label == "stateNames" })?.value, case .string(let path)? = evaluate(asked), !path.isEmpty {
                        let names = try? DataMatrix.readStateNames(at: URL(fileURLWithPath: path))
                        if names == nil || (try? matrix.setStateNames(names ?? [])) == nil {
                            note("The script reads the names of the states from \(URL(fileURLWithPath: path).lastPathComponent). Read that file in the Read Data tool (the information button, then State Names) to see the states by their names.")
                        }
                    }
                    return .data(matrix)
                }
                if RevModelReader.treeReaders.contains(function) {
                    // (of the Read Tree tool that holds the file, where several are connected)
                    let before = treesBefore(file: plain.first)
                    if function == "readBranchLengthTrees" { readWithoutClock.insert(before) } else { readWithoutClock.remove(before) }
                    return before == 0 ? .trees : .treesAfter(before)
                }
                if function == "readTaxonData" {
                    return .taxonTable
                }
                // data put together from several matrices: combineCharacter(a, b)
                if RevModelReader.dataCombiners.contains(function), !plain.isEmpty {
                    var parts: [String] = []
                    var all: [DataMatrix?] = []
                    var options: [String] = []
                    for argument in arguments {
                        // how they are put together: merge="union"
                        if let label = argument.label, let text = literalText(argument.value) {
                            options.append("\(label)=\(text)")
                            continue
                        }
                        // all the alignments of a folder, one after another
                        if case .dataVector(let several)? = evaluate(argument.value) {
                            guard !several.isEmpty else { return .derivedData("\(function)(@0@)", [nil]) }
                            for matrix in several {
                                parts.append("@\(all.count)@")
                                all.append(matrix)
                            }
                            continue
                        }
                        // (a word or a number that says how: the format, "DEC")
                        if !parts.isEmpty, { if case .name = argument.value { return false } else { return true } }(), let text = literalText(argument.value) {
                            options.append(text)
                            continue
                        }
                        // (the same, by a name the script gave it: the number of states, n_states)
                        if !parts.isEmpty, case .name = argument.value {
                            switch evaluate(argument.value) {
                            case .number(let number, let whole)?:
                                options.append(whole && abs(number) < 1e15 ? String(RevModelReader.whole(number)) : ModelRevGenerator.number(number))
                                continue
                            case .string(let word)?:
                                options.append(ModelRevGenerator.quoted(word))
                                continue
                            case .bool(let flag)?:
                                options.append(flag ? "TRUE" : "FALSE")
                                continue
                            default: break
                            }
                        }
                        guard let (template, used) = dataTemplate(evaluate(argument.value)) else { return nil }
                        parts.append(RevModelReader.renumbered(template, from: all.count))
                        all.append(contentsOf: used)
                    }
                    guard !parts.isEmpty else { return nil }
                    return .derivedData("\(function)(\((parts + options).joined(separator: ", ")))", all)
                }
                return nil
            }
        case .index(let base, let index):
            if let key = elementKey(expression), let value = values[key] { return value }
            // a row of a table that is read, or a number of a row
            if case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1 {
                // one of the taxa of a table that is read
                if case .taxonTable? = evaluate(base), RevModelReader.index(position) <= taxaTable.count { return .taxon(RevModelReader.index(position)) }
                // the name of one of the taxa of the data, in the order of the data: taxa[i]
                if case .taxa(let matrix?)? = evaluate(base), RevModelReader.index(position) <= matrix.taxonNames.count {
                    return .string(matrix.taxonNames[RevModelReader.index(position) - 1])
                }
                // the name of one of the taxa of a tree that is read, in the order of the tree
                if case .treeTaxa(let number)? = evaluate(base), number >= 1, number <= trees.count {
                    let names = trees[number - 1].taxonNames
                    if RevModelReader.index(position) <= names.count { return .string(names[RevModelReader.index(position) - 1]) }
                }
                // one of the trees of a trace that is read: trees[1]
                if case .treeSet(let set)? = evaluate(base) {
                    guard let set = set else { return .tree(trees.count + 1) }      // (of a file that is not connected)
                    return .tree(set.first + (RevModelReader.index(position) - 1) * set.step)
                }
                if case .table(let rows)? = evaluate(base) {
                    guard RevModelReader.index(position) <= rows.count else { return nil }
                    let row = rows[RevModelReader.index(position) - 1]
                    return .vector(row, isInteger: row.allSatisfy { $0 == $0.rounded() && abs($0) < 1e15 }, isSimplex: false)
                }
                if case .index = base, case .vector(let numbers, let whole, _)? = evaluate(base), RevModelReader.index(position) <= numbers.count {
                    return .number(numbers[RevModelReader.index(position) - 1], isInteger: whole)
                }
            }
            // one of several matrices, or of several words, by its number; or each in turn, by the index of a loop
            if case .name(let whole) = base {
                var parts: [DataMatrix?]?
                if case .dataVector(let all)? = values[whole] { parts = all }
                if parts == nil {
                    // the matrices were read one statement at a time: data[1], data[2]
                    if let (listed, _, _) = listedParts(of: whole) { parts = listed }
                }
                if let parts = parts {
                    if case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1, RevModelReader.index(position) <= parts.count {
                        return .data(parts[RevModelReader.index(position) - 1])
                    }
                    if case .name(let loopIndex) = index, frames.contains(where: { $0.index == loopIndex }) {
                        return .dataElement(parts, listedParts(of: whole)?.1 ?? [], values[whole] == nil ? listedParts(of: whole)?.2 ?? [:] : [:])
                    }
                }
                if case .strings(let words)? = values[whole], case .number(let position, _)? = evaluate(index),
                   position == position.rounded(), position >= 1, RevModelReader.index(position) <= words.count {
                    return .string(words[RevModelReader.index(position) - 1])
                }
            }
            // one of the fossils of a tree of the model: each in turn in a loop, or one by its number
            if case .fossils(let tree)? = evaluate(base) {
                let all = ModelRevGenerator.identifier(from: tree) + ".getFossils()"
                if case .name(let loopIndex) = index, frames.contains(where: { $0.index == loopIndex }) {
                    return .modelLiteral("\(all)[\(RevLiteral.platePlaceholder)]", [tree])
                }
                if case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1 {
                    return .modelLiteral("\(all)[\(RevModelReader.index(position))]", [tree])
                }
                return nil
            }
            if case .trees? = evaluate(base), case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1 {
                return .tree(RevModelReader.index(position))
            }
            // one of the several matrices of a file, by its number: readContinuousCharacterData("traits.nex")[3]
            if case .call(.name(let function), let arguments) = base, RevModelReader.dataReaders.contains(function),
               let file = arguments.first?.value, case .string(let path)? = evaluate(file),
               case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1 {
                let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased()
                // (the Read Data tool calls them by the name of the file: traits, traits_1, traits_2, ...)
                let ofFile = matrices.filter { matrix in
                    let name = matrix.matrixName.lowercased()
                    return name == stem || (name.hasPrefix(stem + "_") && Int(name.dropFirst(stem.count + 1)) != nil)
                }
                if boundMatrix == nil, RevModelReader.index(position) <= ofFile.count { boundMatrix = ofFile[RevModelReader.index(position) - 1] }
                return .data(RevModelReader.index(position) <= ofFile.count ? ofFile[RevModelReader.index(position) - 1] : nil)
            }
            if case .treesAfter(let before)? = evaluate(base), case .number(let position, _)? = evaluate(index), position == position.rounded(), position >= 1 {
                return .tree(before + RevModelReader.index(position))
            }
            if case .vector(let numbers, let isInteger, _)? = evaluate(base), case .number(let position, _)? = evaluate(index),
               position == position.rounded(), position >= 1, RevModelReader.index(position) <= numbers.count {
                return .number(numbers[RevModelReader.index(position) - 1], isInteger: isInteger)
            }
            return nil
        case .call(.member(.name(let name), "getFossils"), let arguments) where arguments.isEmpty && nodes[name] != nil:
            return .fossils(name)
        case .call(.member(.name(let name), "size"), let arguments) where arguments.isEmpty && nodes[name] != nil:
            // the size of a variable of the graph: of its plate, or of a vector that was written out
            guard let node = nodes[name] else { return nil }
            let own = framesOfNode[ObjectIdentifier(node)] ?? []
            if own.count == 1 { return .number(Double(own[0].upper), isInteger: true) }
            if own.isEmpty, let bundle = node.constantValue as? TypeBundle, let list = bundle.value as? [Any], bundle.dimension == 1 {
                return .number(Double(list.count), isInteger: true)
            }
            // (or of a vector a function makes, where the function was told how many elements to make)
            if own.isEmpty, let count = vectorSizes[name] { return .number(Double(count), isInteger: true) }
            return nil
        case .call(.member(.name(let whole), "size"), let arguments) where arguments.isEmpty && values[whole] == nil && listedParts(of: whole) != nil:
            // how many matrices were read one statement at a time
            return .number(Double(listedParts(of: whole)?.0.count ?? 0), isInteger: true)
        case .call(.member(let base, "getStateDescriptions"), let arguments) where arguments.isEmpty:
            // the names of the states of a matrix: one for each state; for ranges of areas, one for each set of areas
            switch evaluate(base) {
            case .data(let found?)?, .modifiedData(let found?, _)?:
                let labels = found.dataType == .NaturalNumbers ? (0..<found.numberOfCountStates).map { String($0) }
                    : found.stateLabels.filter { $0 != "?" && $0 != " " && $0 != "-" }.map { String($0) }
                return labels.isEmpty ? nil : .strings(labels)
            case .derivedData(let template, let used)? where template.hasPrefix("formatDiscreteCharacterData(") && template.contains("\"DEC\""):
                guard let first = used.first, let matrix = first else { return nil }
                let areas = (0..<matrix.getNumCharacters().1).filter { !matrix.isCharacterDeleted[$0] }.count
                guard areas >= 1, areas <= 12 else { return nil }
                return .strings((0..<(1 << areas)).map { String($0, radix: 2) })
            default:
                return nil
            }
        case .call(.member(.call(.member(let base, "getStateDescriptions"), let none), "size"), let arguments) where none.isEmpty && arguments.isEmpty:
            // how many states the characters of a matrix have
            var matrix: DataMatrix?
            switch evaluate(base) {
            case .data(let found)?, .modifiedData(let found, _)?: matrix = found
            default: return nil
            }
            if let counts = matrix, counts.dataType == .NaturalNumbers { return .number(Double(counts.numberOfCountStates), isInteger: true) }
            guard let states = matrix?.stateLabels.filter({ $0 != "?" && $0 != " " && $0 != "-" }).count, states > 0 else { return nil }
            return .number(Double(states), isInteger: true)
        case .call(.member(let base, let method), let arguments):
            // whether a word is among several words: outgroup.contains(taxa[i].getSpeciesName())
            if method == "contains", arguments.count == 1, case .strings(let words)? = evaluate(base), case .string(let word)? = evaluate(arguments[0].value) {
                return .bool(words.contains(word))
            }
            // one of the trees of a trace that is read, by its place among those that are taken
            if method == "getTree", case .name(let trace) = base, arguments.count == 1, case .number(let place, _)? = evaluate(arguments[0].value),
               place == place.rounded(), place >= 1, case .treeSet(let set?)? = treesOfTrace(trace), (RevModelReader.index(place) - 1) * set.step < set.count {
                return .tree(set.first + (RevModelReader.index(place) - 1) * set.step)
            }
            // the name of a taxon of a table that is read, and of the species it is of (its own name, if the table names none)
            if ["getSpeciesName", "getName"].contains(method), arguments.isEmpty, case .taxon(let number)? = evaluate(base), number <= taxaTable.count {
                let taxon = taxaTable[number - 1]
                return .string(method == "getSpeciesName" ? taxon.species ?? taxon.name : taxon.name)
            }
            // the name of a taxon is the taxon, for telling taxa apart
            if ["getSpeciesName", "getName"].contains(method), arguments.isEmpty, case .string(let word)? = evaluate(base) { return .string(word) }
            guard let value = evaluate(base), arguments.isEmpty || RevModelReader.dataTransforms.contains(method) else { return nil }
            // data made from the data: translated, expanded with hidden states
            if RevModelReader.dataTransforms.contains(method), let (template, used) = dataTemplate(value) {
                var texts: [String] = []
                for argument in arguments {
                    guard let text = literalText(argument.value) else { return nil }
                    texts.append(argument.label.map { "\($0)=\(text)" } ?? text)
                }
                return .derivedData("\(template).\(method)(\(texts.joined(separator: ", ")))", used)
            }
            if case .derivedData(_, let used) = value, method == "taxa" || method == "names", let first = used.first {
                return .taxa(first)
            }
            // the trees of a trace that is read
            if method == "getTrees", case .name(let trace) = base, let set = treesOfTrace(trace) { return set }
            switch (value, method) {
            case (.fossils, "size") where !taxaTable.isEmpty:
                // the taxa of the table that are not sampled at the present
                return .number(Double(taxaTable.filter { $0.minAge > 0 }.count), isInteger: true)
            case (.modelLiteral(let text, let variables), "getMinAge"), (.modelLiteral(let text, let variables), "getMaxAge"),
                 (.modelLiteral(let text, let variables), "getAge"):
                return .modelLiteral("\(text).\(method)()", variables)
            case (.taxonTable, "size") where !taxaTable.isEmpty:
                return .number(Double(taxaTable.count), isInteger: true)
            case (.table(let rows), "size"), (.table(let rows), "nrows"):
                return .number(Double(rows.count), isInteger: true)
            case (.table(let rows), "ncolumns"), (.table(let rows), "ncols"):
                return .number(Double(rows.first?.count ?? 0), isInteger: true)
            case (.strings(let words), "size"), (.taxonList(let words), "size"):
                return .number(Double(words.count), isInteger: true)
            case (.dataVector(let parts), "size") where !parts.isEmpty:
                return .number(Double(parts.count), isInteger: true)
            case (.dataElement(let parts, let modifiers, let joined), "nchar"), (.dataElement(let parts, let modifiers, let joined), "ntaxa"):
                // a number for each part; known when every part is connected
                var numbers: [Double] = []
                for (index, matrix) in parts.enumerated() {
                    guard let matrix = matrix else { return nil }
                    var count = method == "nchar" ? matrix.getNumCharacters().1 : numberOfTaxa(matrix)
                    if method == "nchar", let (_, used) = joined[index] {
                        // (of several matrices put end to end: the sites of them all)
                        guard !used.contains(where: { $0 == nil }) else { return nil }
                        count = used.compactMap { $0 }.reduce(0) { $0 + $1.getNumCharacters().1 }
                    }
                    if method == "nchar", index < modifiers.count {
                        // the sites of the codon positions the part is cut down to
                        for modifier in modifiers[index] where modifier.hasPrefix(".setCodonPartition(") {
                            let positions = modifier.filter { "123".contains($0) }.count
                            if positions > 0 { count = (count / 3) * positions + min(count % 3, positions) }
                        }
                    }
                    numbers.append(Double(count))
                }
                return parts.isEmpty ? nil : .perElement(numbers)
            case (.modifiedData(let matrix, _), "taxa"), (.modifiedData(let matrix, _), "names"):
                return .taxa(matrix)
            case (.modifiedData(let matrix?, let done), "nchar"):
                // (the characters that are left once what the script did to the matrix is done)
                guard let kept = charactersLeft(of: matrix, after: done) else { return nil }
                return .number(Double(kept.count), isInteger: true)
            case (.modifiedData(let matrix?, _), "ntaxa"):
                return .number(Double(numberOfTaxa(matrix)), isInteger: true)
            case (.derivedData(_, let used), "ntaxa"):
                guard let first = used.first, let matrix = first else { return .taxaLinear(1, 0) }
                return .number(Double(numberOfTaxa(matrix)), isInteger: true)
            case (.data(let matrix), "taxa"), (.data(let matrix), "names"):
                return .taxa(matrix)
            case (.data(let matrix?), "ntaxa"), (.taxa(let matrix?), "size"), (.data(let matrix?), "size"):
                // (with the taxa of the table that the matrix has no characters for, if the script added them)
                if case .name(let dataName) = base, givenMissingTaxa.contains(dataName), !taxaTable.isEmpty {
                    return .number(Double(Set(matrix.taxonNames).union(taxaTable.map { $0.name }).count), isInteger: true)
                }
                return .number(Double(numberOfTaxa(matrix)), isInteger: true)
            case (.data(nil), "ntaxa"), (.taxa(nil), "size"), (.data(nil), "size"):
                return .taxaLinear(1, 0)
            case (.data(let matrix?), "nchar"):
                // (the characters the script has left in)
                let all = matrix.getNumCharacters().1
                let sites = (0..<all).filter { !matrix.isCharacterDeleted[$0] }.count
                return sites > 0 ? .number(Double(sites), isInteger: true) : nil
            case (.tree(let number), "taxa"), (.tree(let number), "names"):
                return .treeTaxa(number)
            case (.tree(let number), "ntips") where number <= trees.count:
                return .number(Double(trees[number - 1].taxonNames.count), isInteger: true)
            case (.tree(let number), "rootAge") where number <= trees.count:
                // the age of the root: the greatest distance from it to a tip, along the branches
                let tree = trees[number - 1]
                var height: [ObjectIdentifier: Double] = [ObjectIdentifier(tree.root): 0]
                for node in tree.tSequence.reversed() where node !== tree.root {      // ancestors before descendants
                    let above = node.ancestor.flatMap { height[ObjectIdentifier($0)] } ?? 0
                    height[ObjectIdentifier(node)] = above + max(node.branchLength, 0)
                }
                guard let tallest = height.values.max(), tallest > 0 else { return nil }
                return .number(tallest, isInteger: false)
            case (.treeTaxa(let number), "size") where number <= trees.count:
                return .number(Double(trees[number - 1].taxonNames.count), isInteger: true)
            case (.vector(let numbers, _, _), "size"):
                return .number(Double(numbers.count), isInteger: true)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private func vector(_ elements: [RevExpr], isSimplex: Bool) -> Value? {
        // several words (the names of files)
        let words = elements.compactMap { element -> String? in
            if case .string(let word)? = evaluate(element) { return word }
            return nil
        }
        if !elements.isEmpty && words.count == elements.count && !isSimplex { return .strings(words) }
        // several groups of taxa
        let groups = elements.compactMap { element -> [String]? in
            if case .clade(let names)? = evaluate(element) { return names }
            return nil
        }
        if !elements.isEmpty && groups.count == elements.count && !isSimplex { return .clades(groups) }
        // several taxa made by name: v(taxon("A"), taxon("B"))
        let taxa = elements.compactMap { element -> String? in
            guard case .call(.name("taxon"), let given) = element, given.count == 1, given[0].label == nil || given[0].label == "taxonName",
                  case .string(let name)? = evaluate(given[0].value) else { return nil }
            return name
        }
        if !elements.isEmpty && taxa.count == elements.count && !isSimplex { return .taxonList(taxa) }
        var numbers: [Double] = []
        var integers = true
        for element in elements {
            guard case .number(let value, let isInteger)? = evaluate(element) else { return nil }
            numbers.append(value)
            integers = integers && isInteger
        }
        return numbers.isEmpty ? nil : .vector(numbers, isInteger: integers, isSimplex: isSimplex)
    }

    /// The connected alignment that stands for one the script reads: the one
    /// named like the file, or else the next in order.
    private func matrixRead(file: RevExpr?) -> DataMatrix? {
        defer { dataRead += 1 }
        guard !matrices.isEmpty else { return nil }
        var found = dataRead < matrices.count ? matrices[dataRead] : matrices[0]
        // (by the name of the file, written out or put together by the script: bg_fn = dat_fp + "ranges.nex")
        if let file = file, case .string(let path)? = evaluate(file) {
            let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased()
            if let match = matrices.first(where: { $0.matrixName.lowercased() == stem || URL(fileURLWithPath: $0.matrixName).deletingPathExtension().lastPathComponent.lowercased() == stem }) {
                found = match
            }
        }
        if boundMatrix == nil { boundMatrix = found }
        return found
    }

    // MARK: - Statements about the analysis

    private static let analysisNames: Set<String> = ["moves", "monitors", "mymodel", "mymcmc", "mymcmcmc", "mcmc", "mcmcmc", "model",
                                                     "VectorMoves", "VectorMonitors", "source", "print", "q", "quit", "clear", "seed",
                                                     "setOption", "write", "readTreeTrace", "readTrace", "mapTree", "mccTree", "consensusTree",
                                                     "powerPosterior", "steppingStoneSampler", "pathSampler", "getwd", "setwd", "printSeed",
                                                     "readStochasticVariableTrace", "posteriorPredictiveSimulation", "readAncestralStateTrace",
                                                     "ancestralStateTree", "characterMapTree", "summarizeCharacterMaps", "readAncestralStateTreeTrace", "system", "ls", "str", "type", "structure", "license", "help", "exists"]

    /// Whether an expression is about running the analysis rather than about the model.
    /// Whether what a statement assigns to is a thing of the analysis: the list of moves, the model, the chain.
    /// (A variable may be called as a command is, q or type; it is the command only where it is called.)
    private static func isAnalysisTarget(_ expression: RevExpr) -> Bool {
        var base = expression
        while true {
            if case .index(let inner, _) = base { base = inner } else if case .member(let inner, _) = base { base = inner } else { break }
        }
        guard case .name(let name) = base else { return false }
        return ["moves", "monitors", "mymodel", "mymcmc", "mymcmcmc", "mcmc", "mcmcmc"].contains(name) || name.hasPrefix("mv") || name.hasPrefix("mn")
    }

    private static let stoppingRules: Set<String> = ["srMinESS", "srGelmanRubin", "srMaxTime", "srMaxIteration", "srGeweke", "srStationarity"]
    private static func isAnalysis(_ expression: RevExpr) -> Bool {
        switch expression {
        case .name(let name):
            // (and the rules a chain stops by: srMinESS, srGelmanRubin, ...)
            return analysisNames.contains(name) || name.hasPrefix("mv") || name.hasPrefix("mn") || stoppingRules.contains(name)
        case .call(let callee, _):
            return isAnalysis(callee)
        case .member(let base, _), .index(let base, _):
            return isAnalysis(base)
        default:
            return false
        }
    }

    // MARK: - Assignments

    /// The name a statement assigns to, and the loops whose index it is assigned by.
    // MARK: - Counters

    /// Numbers the script works out from the indices of its loops, to number elements by: index = i + 1.
    private var counters: [String: RevExpr] = [:]

    /// The formula the element being defined is numbered by, and the variable it is of, if it is not
    /// numbered by the indices of the loops alone.
    private var targetIndex: (name: String, text: String)?

    /// A formula of the indices of the loops, as Rev text with @index1@ for the outermost loop's index.
    private func indexText(_ expression: RevExpr) -> String? {
        switch expression {
        case .number(let value, _):
            return value == value.rounded() && abs(value) < 1e9 ? String(RevModelReader.whole(value)) : nil
        case .name(let name):
            if let level = frames.firstIndex(where: { $0.index == name }) { return "@index\(level + 1)@" }
            if let counter = counters[name] { return indexText(counter) }
            if case .number(let value, _)? = values[name] ?? constants[name], value == value.rounded() { return String(RevModelReader.whole(value)) }
            return nil
        case .unary("-", let inner):
            return indexText(inner).map { "-" + $0 }
        case .binary(let op, let left, let right) where ["+", "-", "*"].contains(op):
            guard let a = indexText(left), let b = indexText(right) else { return nil }
            return "(\(a) \(op) \(b))"
        default:
            return nil
        }
    }

    /// An expression with the counters in it written out: var[index] is var[i + 1].
    private func withoutCounters(_ expression: RevExpr) -> RevExpr {
        guard !frames.isEmpty, !counters.isEmpty else { return expression }
        switch expression {
        case .name(let name):
            if let counter = counters[name], nodes[name] == nil { return withoutCounters(counter) }
            return expression
        case .index(let base, let position): return .index(withoutCounters(base), withoutCounters(position))
        case .member(let base, let member): return .member(withoutCounters(base), member)
        case .call(let callee, let arguments):
            return .call(withoutCounters(callee), arguments.map { RevArgument(label: $0.label, value: withoutCounters($0.value)) })
        case .unary(let op, let inner): return .unary(op, withoutCounters(inner))
        case .binary(let op, let left, let right): return .binary(op, withoutCounters(left), withoutCounters(right))
        case .vector(let elements): return .vector(elements.map { withoutCounters($0) })
        default: return expression
        }
    }

    /// Variables of a loop that go on from one another: one is worked out from the element of another
    /// that the pass before drew (a[i] from b[i], and b[i + 1] from a[i]). When the first was read the
    /// other was not there yet; once the loop is read, the first is drawn as depending on it.
    private func joinVariablesThatGoOnFromOneAnother(in frame: LoopFrame) {
        for node in Array(nodes.values) where (framesOfNode[ObjectIdentifier(node)] ?? []).last === frame {
            for (position, value) in node.distributionParameters.enumerated() {
                guard let literal = value as? RevLiteral, literal.text.hasSuffix("[" + RevLiteral.platePlaceholder + "]") else { continue }
                let name = String(literal.text.dropLast(RevLiteral.platePlaceholder.count + 2))
                guard let other = nodes.first(where: { ModelRevGenerator.identifier(from: $0.key) == name })?.value, other !== node,
                      other.elementIndex != nil, (framesOfNode[ObjectIdentifier(other)] ?? []).last === frame,
                      !literal.nodes.contains(other) else { continue }
                node.distributionParameters[position] = RevLiteral(text: literal.text, nodes: literal.nodes + [other])
                if let edge = Connection(to: node, from: other, type: .modelParameter) { result.edges.append(edge) }
            }
        }
    }

    private func target(_ expression: RevExpr) -> (name: String, frames: [LoopFrame])? {
        // an element numbered by a formula of the indices of the loops: x[index], where index = i + 1
        targetIndex = nil
        if !frames.isEmpty, case .index(.name(let name), let position) = expression,
           !{ if case .name(let plain) = position { return frames.contains { $0.index == plain } } else { return false } }(),
           let text = indexText(position), (1...frames.count).allSatisfy({ text.contains("@index\($0)@") }) {
            targetIndex = (name, text)
            return (name, frames)
        }
        // one element, x[1]: a variable of its own
        if let key = elementKey(expression) { return (key, []) }
        var indices: [String] = []
        var base = expression
        while case .index(let inner, let index) = base {
            guard case .name(let name) = index, frames.contains(where: { $0.index == name }) else { return nil }
            indices.insert(name, at: 0)
            base = inner
        }
        guard case .name(let name) = base else { return nil }
        // the indices have to be those of the loops the statement is in, outermost first
        guard indices == frames.suffix(indices.count).map({ $0.index }), indices.count == frames.count || indices.isEmpty else { return nil }
        return (name, indices.isEmpty ? [] : frames)
    }

    /// A function that is given the number of states of the data (fnJC(morpho.getStateDescriptions().size())):
    /// the number is not taken now. It is taken from the data when the model is written, so that it
    /// is right for data that is connected later, or changed.
    private func statesFollowingTheData(_ expression: RevExpr) -> RevExpr {
        guard case .call(.name(let function), let arguments) = expression, function.hasPrefix("fn") else { return expression }
        var changed = false
        let followed: [RevArgument] = arguments.map { argument in
            if case .call(.member(.call(.member(.name(let data), "getStateDescriptions"), let none), "size"), let asked) = argument.value,
               none.isEmpty, asked.isEmpty, case .data? = values[data] {
                changed = true
                return RevArgument(label: argument.label, value: .name(RevLiteral.statesPlaceholder))
            }
            return argument
        }
        return changed ? .call(.name(function), followed) : expression
    }

    private func assignment(target expression: RevExpr, op: String, value written: RevExpr) {

        // A number worked out from the indices of the loops, to number elements by (index = i + 1).
        if frames.isEmpty { counters.removeAll() }
        if op == "=" || op == "<-", !frames.isEmpty, case .name(let counter) = expression, nodes[counter] == nil,
           RevModelReader.names(in: written).contains(where: { used in frames.contains { $0.index == used } }),
           indexText(written) != nil {
            counters[counter] = written
            return
        }
        let value = statesFollowingTheData(withoutCounters(written))
        // (something worked out from variables of the model and given a name outside the model: s = Q_0[1].size())
        if op == "=" || op == "<-", frames.isEmpty, case .name(let name) = expression,
           RevModelReader.variables(in: value).contains(where: { nodes[$0] != nil }) {
            helperTexts[name] = (currentText.trimmingCharacters(in: .whitespaces), value)
        }
        // (a tree that is read and given a name, and what is worked out from it)
        if op == "=" || op == "<-", case .name(let name) = expression { _ = noteTreeStep(assigned: name, value: value) }
        // (what each name is worked out from, to tell what waits for data that is not connected)
        if case .name(let made) = expression, op != "~" { madeFrom[made] = RevModelReader.names(in: value).filter { $0 != made } }

        // The script's own reckoning, outside the model: a flag that is set (found = true), and a word
        // put into a list of words (ingroup[i] = taxa[j].getSpeciesName(); ingroup[k++] = taxa[i]).
        if op == "=" || op == "<-", frames.isEmpty {
            // one of the taxa of a table that is read, to ask its name: t = taxon_map[i]
            if case .name(let name) = expression, nodes[name] == nil, case .taxon(let number)? = evaluate(value) {
                values[name] = .taxon(number)
                return
            }
            // a taxon made by name and put into a list of taxa: taxa[k] = taxon(species_names[k])
            if case .index(.name(let name), let position) = expression, nodes[name] == nil, case .call(.name("taxon"), let given) = value, given.count == 1,
               case .string(let word)? = evaluate(given[0].value), case .number(let at, _)? = evaluate(position), at == at.rounded(), at >= 1 {
                var words: [String] = []
                if case .taxonList(let before)? = values[name] { words = before }
                if RevModelReader.index(at) <= words.count + 1 {
                    if RevModelReader.index(at) == words.count + 1 { words.append(word) } else { words[RevModelReader.index(at) - 1] = word }
                    values[name] = .taxonList(words)
                    return
                }
            }
            // (only while a loop is followed pass by pass: a flag given once, outside, may be a constant of the model)
            if passDepth > 0, case .name(let name) = expression, nodes[name] == nil, pending[name] == nil, case .bool(let flag)? = evaluate(value) {
                values[name] = .bool(flag)
                return
            }
            if case .index(.name(let name), let position) = expression, nodes[name] == nil, case .string(let word)? = evaluate(value) {
                var words: [String] = []
                if case .strings(let before)? = values[name] { words = before } else if values[name] != nil { words = [] }
                if values[name] == nil || { if case .strings? = values[name] { return true } else { return false } }() {
                    // (counted up as it is used, k++, the word comes after those there are)
                    if currentText.contains("++]") {
                        words.append(word)
                        values[name] = .strings(words)
                        return
                    }
                    if case .number(let at, _)? = evaluate(position), at == at.rounded(), at >= 1, RevModelReader.index(at) <= words.count + 1 {
                        if RevModelReader.index(at) == words.count + 1 { words.append(word) } else { words[RevModelReader.index(at) - 1] = word }
                        values[name] = .strings(words)
                        return
                    }
                }
            }
        }

        // A table of numbers that is read into an element of its own, one for each pass of a loop
        // that is read pass by pass: connectivity[i] <- readDataDelimitedFile(file=epoch_fn)
        if op == "<-" || op == "=", case .index = expression, let key = elementKey(expression), case .table(let rows)? = evaluate(value) {
            values[key] = .table(rows)
            return
        }

        // A number worked out from data that is not connected, put into an element of a vector
        // (num_sites[1] = data_a.nchar()): the vector waits for the data.
        if op == "<-" || op == "=", frames.isEmpty, case .index(.name(let name), _) = expression, nodes[name] == nil,
           evaluate(value) == nil, needsData(value) {
            waitingForData.insert(name)
        }

        // A number put into a row of a matrix of numbers the script builds number by number
        // (rho[1][3] <- p, in a loop that is followed pass by pass): the row is a vector of numbers,
        // which grows as its numbers are given and is changed where one is given again.
        if fillingPlaces > 0, op == "<-" || op == "=", frames.isEmpty, case .index(let row, let position) = expression,
           case .index(.name(let whole), let rowNumber) = row, nodes[whole] == nil, values[whole] == nil,
           case .number(let rowAt, _)? = evaluate(rowNumber), rowAt == rowAt.rounded(), rowAt >= 1,
           case .number(let at, _)? = evaluate(position), at == at.rounded(), at >= 1,
           case .number(let number, let isWhole)? = evaluate(value) {
            let key = "\(whole)[\(RevModelReader.index(rowAt))]"
            if nodes[key] == nil {
                var numbers: [Double] = []
                var integers = true
                if case .vector(let old, let isInteger, _)? = values[key] { numbers = old; integers = isInteger }
                if values[key] == nil || !numbers.isEmpty, RevModelReader.index(at) <= numbers.count + 1 {
                    if RevModelReader.index(at) == numbers.count + 1 { numbers.append(number) } else { numbers[RevModelReader.index(at) - 1] = number }
                    let row = Value.vector(numbers, isInteger: integers && isWhole, isSimplex: false)
                    values[key] = row
                    pending[key] = Pending(value: row, frames: [], line: currentLine)
                    return
                }
            }
        }

        // One number of a vector of numbers that is so far only a value is changed
        // (freqs <- rep(0, n); freqs[2] <- 1): the vector is that vector with the number in its place.
        if op == "<-" || op == "=", frames.isEmpty, case .index(.name(let name), let position) = expression, nodes[name] == nil,
           case .number(let at, _)? = evaluate(position), at == at.rounded(), at >= 1,
           case .number(let number, let whole)? = evaluate(value) {
            func changed(_ old: Value?) -> Value? {
                guard case .vector(var numbers, let isInteger, _)? = old, RevModelReader.index(at) <= numbers.count else { return nil }
                numbers[RevModelReader.index(at) - 1] = number
                return .vector(numbers, isInteger: isInteger && whole, isSimplex: false)
            }
            var done = false
            if let waiting = pending[name], let new = changed(waiting.value) {
                pending[name] = Pending(value: new, frames: waiting.frames, line: waiting.line)
                done = true
            }
            if let new = changed(values[name]) { values[name] = new; done = true }
            if let new = changed(constants[name]) { constants[name] = new; done = true }
            if done { return }
        }

        // A tree that is read and is asked its age (root_age := tree.rootAge()) is a tree with a root.
        if case .call(.member(.name(let asked), let method), _) = value, ["rootAge", "nodeAge", "isRoot"].contains(method) {
            if op == ":=", case .tree? = pending[asked]?.value {
                _ = materialize(asked, for: Parameter(name: "tree", type: "TimeTree", dimension: 0, description: ""))
            }
            if let known = nodes[asked] { takeAsRooted(known) }
        }

        // The trees an earlier analysis sampled, and the tree that sums them up
        // (trees = readTreeTrace(...); maptree = mapTree(trees)): for the model
        // these are trees that are read, those of the Read Tree tool connected to it.
        if op == "<-" || op == "=", case .name(let name) = expression, case .call(.name(let function), _) = value, nodes[name] == nil {
            if function == "readTreeTrace" {
                values[name] = .trees
                if case .call(_, let given) = value { noteTreeTrace(name, given) }
            } else if chainHasRun, case .call(_, let given) = value,
                      RevModelReader.treeSummaries.contains(function) || RevModelReader.stateSummaries.contains(function) {
                // the trees this analysis sampled, summed up: for the Tree Set Summary tool
                noteTreeSummary(function, given)
                result.analysisStatements += 1
                return
            } else if RevModelReader.treeSummaries.contains(function) {
                values[name] = .tree(1)
                pending[name] = Pending(value: .tree(1), frames: [], line: currentLine)
            }
        }
        // The descriptions of the states of a rate matrix of the model: for the script to print or
        // write to a file. They cannot be a variable of the model (RevBayes refuses that).
        if op == "<-" || op == "=", case .call(.member(.name(let matrix), "getStateDescriptions"), let none) = value, none.isEmpty, nodes[matrix] != nil {
            result.analysisStatements += 1
            return
        }
        if (op == "<-" || op == "=") && (RevModelReader.isAnalysis(value) || RevModelReader.isAnalysisTarget(expression)) {
            // the chain, or a move on several variables that is given a name
            if noteAnalysis(target: expression, value: value) {
                result.analysisStatements += 1
                return
            }
            // something to record put into a list of monitors: mn[mni++] = mnModel(filename="...", printgen=10)
            if case .index = expression, case .call(.name(let monitor), let given) = value, monitor.hasPrefix("mn") {
                noteMonitor(monitor, given)
                result.analysisStatements += 1
                return
            }
            // a move put into a list of moves: moves[i++] = mvScale(x, weight=1)
            noteMove(call: value)
            result.analysisStatements += 1
            return
        }
        // a distribution that is given a name, to draw variables from further on
        if op == "<-" || op == "=", case .name(let name) = expression, case .call = value, let distribution = distributionCall(value) {
            namedDistributions[name] = distribution
            return
        }
        // (one made anew in each pass of a loop, named by the index of the loop)
        if op == "<-" || op == "=", case .index(.name(let name), .name(let index)) = expression, frames.last?.index == index, nodes[name] == nil,
           case .call = value, let distribution = distributionCall(value) {
            namedDistributions[name + "[]"] = distribution
            return
        }
        guard let (name, targetFrames) = target(expression) else {
            // In one loop, an element that is not simply the element of the pass (the diagonal, er[i][i]):
            // each pass gives one element a value of its own.
            if frames.count == 1, let frame = frames.last, frame.upper - frame.lower < 64, frame.upper >= frame.lower, frame.branchesOf == nil,
               case .index = expression, RevModelReader.names(in: expression).contains(frame.index) {
                let before = values[frame.index]
                frames = []
                for pass in frame.lower...frame.upper {
                    values[frame.index] = .number(Double(pass), isInteger: true)
                    assignment(target: expression, op: op, value: written)
                }
                values[frame.index] = before
                frames = [frame]
                return
            }
            // (an element whose place, or whose vector, comes from data that is not connected yet waits for the data)
            var root = expression
            while case .index(let inner, _) = root { root = inner }
            if needsData(expression) || RevModelReader.names(in: expression).contains(where: { dataDependent.contains($0) || waitingForData.contains($0) }) {
                if case .name(let whole) = root { dataDependent.insert(whole) }
                note("The element comes from the data. Connect the alignments to the Model Tool, then read the script again.", needsData: true)
                return
            }
            note("Only a whole variable, or the element of a variable in a loop over that element, can be shown in the graph.")
            return
        }
        // Defined in a loop, but the same in every pass (neither it nor what it is made from is by the
        // loop's index): defined once.
        if !frames.isEmpty && targetFrames.isEmpty && op != "<-" && op != "=",
           !RevModelReader.names(in: written).contains(where: { used in frames.contains { $0.index == used } }),
           !RevModelReader.names(in: expression).contains(where: { used in frames.contains { $0.index == used } }) {
            if nodes[name] == nil {
                let inside = frames
                frames = []
                assignment(target: expression, op: op, value: written)
                frames = inside
            }
            return
        }
        if !frames.isEmpty && targetFrames.isEmpty && op != "<-" && op != "=" {
            note("The variable is defined inside a loop but not by the loop's index.")
            failedNames.insert(name)
            return
        }

        if op == "<-" || op == "=", case .name(let source) = value, source != name, targetFrames.isEmpty {
            switch values[source] {
            case .data?, .modifiedData?: dataCopies.insert(name)
            default: break
            }
        }
        switch op {
        case "<-", "=":
            if var found = evaluate(value) {
                // In a loop over the parts of a partitioned analysis: the
                // matrix read for each part, and a number worked out for each.
                if targetFrames.count == 1, case .index(_, .name(let loopIndex)) = expression, targetFrames[0].index == loopIndex {
                    // (each taken in turn from the alignments of a folder: the same alignments, under another name)
                    if case .dataElement(let parts, _, let joined) = found, joined.isEmpty, parts.count == targetFrames[0].upper {
                        values[name] = .dataVector(parts)
                        dataDerived.insert(name)
                        return
                    }
                    if case .data = found {
                        found = .dataVector(matricesOfParts(count: targetFrames[0].upper, read: value))
                        values[name] = found
                        dataDerived.insert(name)
                        return
                    }
                    if case .perElement(let numbers) = found {
                        // not a variable on the plate: a vector with a value for each part
                        let whole = Value.vector(numbers, isInteger: numbers.allSatisfy { $0 == $0.rounded() }, isSimplex: false)
                        values[name] = whole
                        pending[name] = Pending(value: whole, frames: [], line: currentLine)
                        dataDerived.insert(name)
                        return
                    }
                }
                values[name] = found
                if RevModelReader.names(in: value).contains(where: { dataDerived.contains($0) }) { dataDerived.insert(name) }
                switch found {
                case .data, .taxa, .derivedData: dataDerived.insert(name)
                default: break
                }
                if case .call(.member(let base, _), _) = value, case .name(let source) = base, dataDerived.contains(source) { dataDerived.insert(name) }
                switch found {
                case .number, .vector, .bool, .tree:
                    pending[name] = Pending(value: found, frames: targetFrames, line: currentLine)
                default:
                    break
                }
                if case .data(nil) = found { dataDependent.insert(name) }
                if case .taxa(nil) = found { dataDependent.insert(name) }
                return
            }
            // A number worked out from the index of the loop for each pass
            // (times[i] <- i * step): a vector of numbers, not a variable on the plate.
            if targetFrames.count == 1, case .index(.name(let whole), .name(let loopIndex)) = expression, targetFrames[0].index == loopIndex,
               targetFrames[0].branchesOf == nil, targetFrames[0].upper <= 100000, RevModelReader.names(in: value).contains(loopIndex) {
                let frame = targetFrames[0]
                var numbers: [Double] = []
                var integers = true
                // (the elements before the loop starts, as they were given on their own)
                for position in 1..<frame.lower {
                    guard case .number(let given, let isInteger)? = values["\(whole)[\(position)]"] else { numbers = []; break }
                    numbers.append(given)
                    integers = integers && isInteger
                }
                if numbers.count == frame.lower - 1 {
                    for pass in frame.lower...frame.upper {
                        indexValues[loopIndex] = Double(pass)
                        let found = evaluate(value)
                        indexValues[loopIndex] = nil
                        guard case .number(let number, let isInteger)? = found else { numbers = []; break }
                        numbers.append(number)
                        integers = integers && isInteger
                    }
                }
                if numbers.count == frame.upper {
                    for position in 1..<frame.lower {
                        values["\(whole)[\(position)]"] = nil
                        pending["\(whole)[\(position)]"] = nil
                    }
                    let vector = Value.vector(numbers, isInteger: integers, isSimplex: false)
                    values[whole] = vector
                    pending[whole] = Pending(value: vector, frames: [], line: currentLine)
                    return
                }
            }
            if needsData(value) {
                dataDependent.insert(name)
                failedNames.insert(name)
                return      // reported where the value is needed
            }
            // something read off the data by a method (the variance of a character, cont.var(1)): a function of the data
            // Once a chain has run, what a script works out with "=" is its look at the results (the statistics
            // of the simulated data, say), not a variable of a model: a model is written with <-, := and ~.
            if chainEverRan, op == "=", targetFrames.isEmpty, frames.isEmpty, evaluate(value) == nil {
                result.otherStatements += 1
                return
            }
            if case .call(.member(.name(let dataName), _), let rest) = value, case .data(.some)? = values[dataName],
               rest.allSatisfy({ literalText($0.value) != nil }), let (function, arguments) = functionCall(value) {
                if define(name: name, frames: targetFrames, kind: .function, callee: function, arguments: arguments) == nil {
                    failedNames.insert(name)
                }
                return
            }
            // a function gives the same model whether assigned with <- or :=
            // (only when it is worked out from the model; arithmetic on other things is the script's own business)
            if let (function, arguments) = functionCall(value), arguments.allSatisfy({ dependsOnlyOnTheModel($0.value) }) {
                if define(name: name, frames: targetFrames, kind: .function, callee: function, arguments: arguments) == nil {
                    failedNames.insert(name)
                }
                return
            }
            // another variable of the graph: another name for it
            if defineAlias(name: name, frames: targetFrames, of: value) { return }
            // something made from variables of the model with a function the graph has no
            // variable for (the way a population changes in size): written where it is used
            if targetFrames.isEmpty, frames.isEmpty, case .call(.name(let function), _) = value, functionCall(value) == nil,
               function.hasPrefix("df"), !literalNodes(in: value).isEmpty {
                namedExpressions[name] = value
                return
            }
            // a distribution RevBayes does not have (a script written for another version of it)
            if case .call(.name(let function), _) = value, function.hasPrefix("dn"), !catalog.distributions.isEmpty,
               candidates(named: function, in: catalog.distributions).isEmpty {
                failedNames.insert(name)
                note("RevBayes offers no distribution called \(function) for models.")
                return
            }
            // something RevBayes makes from numbers with a function: kept as it is written
            if targetFrames.isEmpty, case .call(.name, _) = value, let text = literalText(value) {
                values[name] = .revText(text)
                pending[name] = Pending(value: .revText(text), frames: [], line: currentLine)
                return
            }
            failedNames.insert(name)
            // Worked out, once, from things of the model that never change (the variance of the data, twice
            // over): the same as a function of them, wherever in the script it stands.
            let used = RevModelReader.names(in: value).compactMap { nodes[$0] }
            if used.allSatisfy({ neverChanges($0) }), case .name = expression, case .binary = value,
               !RevModelReader.names(in: value).contains(where: { used in frames.contains { $0.index == used } }),
               RevModelReader.names(in: value).allSatisfy({ nodes[$0] != nil || pending[$0] != nil || values[$0] != nil || constants[$0] != nil }) {
                let inside = frames
                frames = []
                assignment(target: expression, op: ":=", value: written)
                frames = inside
                return
            }
            // (worked out from data that is not connected yet: it waits for the data, and so does what is worked out from it)
            let waits = needsData(value) || RevModelReader.names(in: value).contains(where: { comesFromData($0) })
            if waits {
                dataDependent.insert(name)
                // (a value it had before, a count that was being added to, is no longer its value)
                values[name] = nil
                constants[name] = nil
                pending[name] = nil
            }
            deferred[name] = waits
                ? RevModelImport.Note(line: currentLine, text: currentText,
                                      reason: "\(name) comes from the data. Connect the alignments to the Model Tool, then read the script again.", needsData: true)
                : RevModelImport.Note(line: currentLine, text: currentText,
                                      reason: "The model uses \(name), but its value is not one the Model Tool can hold as a constant.")
            result.otherStatements += 1

        case "~":
            // a distribution moved or scaled by other variables: x ~ age - dnExponential(1.0)
            var value = value
            var transform: RevLiteral?
            if case .binary(let op, let left, let right) = value, ["+", "-", "*", "/"].contains(op) {
                func isDrawn(_ side: RevExpr) -> Bool {
                    if case .call(.name(let called), _)? = distributionCall(side) { return called.hasPrefix("dn") }
                    return false
                }
                if isDrawn(right), !isDrawn(left), let text = modelText(left) {
                    transform = RevLiteral(text: "\(text) \(op) @dist@", nodes: literalNodes(in: left))
                    value = right
                } else if isDrawn(left), !isDrawn(right), let text = modelText(right) {
                    transform = RevLiteral(text: "@dist@ \(op) \(text)", nodes: literalNodes(in: right))
                    value = left
                }
            }
            guard case .call(.name(let distribution), let arguments)? = distributionCall(value) ?? value as RevExpr? else {
                failedNames.insert(name)
                note("A random variable has to be drawn from a distribution.")
                return
            }
            if let transform = transform, let node = define(name: name, frames: targetFrames, kind: .randomVariable, callee: distribution, arguments: arguments) {
                node.distributionTransform = transform
                // (moved about, it can be any number)
                if (node.node as? PaletteVariable)?.dimension == 0, let real = variable(type: "Real", dimension: 0) {
                    node.node = real
                    node.name = real.type
                }
                for parent in transform.nodes {
                    if let edge = Connection(to: node, from: parent, type: .modelParameter) { result.edges.append(edge) }
                }
                return
            }
            if transform != nil {
                failedNames.insert(name)
                return
            }
            if define(name: name, frames: targetFrames, kind: .randomVariable, callee: distribution, arguments: arguments) == nil {
                failedNames.insert(name)
            }

        default:    // :=
            // a count worked out from counts (n := m - 1) is a number, and may be the size of a loop
            if case .binary = value, case .number(_, isInteger: true)? = evaluate(value) {
                assignment(target: expression, op: "<-", value: value)
                return
            }
            if functionCall(value) == nil {
                // a number: the same as being assigned it
                if evaluate(value) != nil {
                    assignment(target: expression, op: "<-", value: value)
                    return
                }
                // another variable: another name for it
                if defineAlias(name: name, frames: targetFrames, of: value) { return }
                // another name for something that waits for the data or the tree: it waits with it
                if case .name(let other) = value, failedNames.contains(other) || dataDependent.contains(other) {
                    failedNames.insert(name)
                    if dataDependent.contains(other) { dataDependent.insert(name) }
                    return
                }
            }
            // another name for a variable, or for something that is written out where it is used
            // (interval_times := changePoints): written out as that, wherever the name is used
            if frames.isEmpty, case .name(let other) = value, nodes[name] == nil, namedExpressions[other] != nil || (nodes[other] != nil && pending[other] == nil) {
                namedExpressions[name] = namedExpressions[other] ?? value
                return
            }
            guard let (function, arguments) = functionCall(value) else {
                failedNames.insert(name)
                if case .call(.name("simplex"), _) = value, frames.isEmpty, !literalNodes(in: value).isEmpty, modelText(value) != nil {
                    // a simplex of variables of the model: written where it is used
                    namedExpressions[name] = value
                    failedNames.remove(name)
                } else if case .call(.name(let function), _) = value {
                    note("RevBayes offers no function called \(function) for models.")
                } else if case .call(.member(.name(let base), _), _) = value, nodes[base] != nil, frames.isEmpty, modelText(value) != nil {
                    // Something read off a variable by a method (the times of a tree's intervals): it is
                    // written where the model uses it, as it is written here, and is left out if only watched.
                    namedExpressions[name] = value
                    failedNames.remove(name)
                    result.otherStatements += 1
                } else if case .call(.member(.name(let base), _), _) = value, nodes[base] != nil, frames.isEmpty {
                    // Something read off a variable to be watched (the times of a tree's intervals):
                    // the model does without it, so it is said only if the model turns out to use it.
                    deferred[name] = RevModelImport.Note(line: currentLine, text: currentText,
                                                         reason: "The model uses \(name), which is read off \(base) by a method the Model Tool cannot show.")
                    result.otherStatements += 1
                } else {
                    note("The variable is worked out by an expression the Model Tool cannot show: it can show functions and arithmetic, but not the methods or single elements of other variables.")
                }
                return
            }
            if define(name: name, frames: targetFrames, kind: .function, callee: function, arguments: arguments) == nil {
                failedNames.insert(name)
            }
        }
    }

    // MARK: - Statements on their own

    /// The moves a script proposes for a variable are kept with the variable:
    /// `moves.append( mvScale(x, weight=2.0, tune=TRUE) )`.
    private func noteMove(_ expression: RevExpr) {
        guard case .call(.member(.name, "append"), let appended) = expression, appended.count == 1 else { return }
        noteMove(call: appended[0].value)
    }

    /// A vector or matrix some of whose elements are variables of the graph (rate[1][2] ~ ...) and
    /// the rest plain numbers the script gave (rate[1][1] <- 0.0) needs the numbers too, or RevBayes
    /// finds it with elements missing: they become constants of the graph, used or not.
    private func completeVectorsGivenByElement() {
        let pattern = "(\\[[0-9]+\\])+$"
        var kinds: [String: PaletteVariable] = [:]
        for (name, node) in nodes {
            guard let range = name.range(of: pattern, options: .regularExpression), let kind = node.node as? PaletteVariable, kind.dimension == 0 else { continue }
            kinds[String(name[..<range.lowerBound])] = kind
        }
        // (and what a loop gave all the elements first, before some were given values of their own)
        for (base, kind) in kinds where nodes[base] == nil && pending[base] != nil {
            _ = materialize(base, for: Parameter(name: base, type: kind.type, dimension: 0, description: ""))
        }
        for name in pending.keys.sorted() {
            guard let range = name.range(of: pattern, options: .regularExpression), let kind = kinds[String(name[..<range.lowerBound])],
                  nodes[String(name[..<range.lowerBound])] == nil, case .number? = pending[name]?.value else { continue }
            _ = materialize(name, for: Parameter(name: name, type: kind.type, dimension: 0, description: ""))
        }
    }

    // MARK: - The analysis

    /// Joint moves the script has made and given a name to, by that name, until they are put among the moves.
    private var jointMovesMade: [String: JointMoveSetting] = [:]

    /// A whole number an argument gives, by its name or its place.
    private func count(_ arguments: [RevArgument], named names: [String], place: Int? = nil) -> Int? {
        var found = arguments.first { argument in argument.label.map { names.contains($0) } ?? false }?.value
        if found == nil, let place = place {
            let unnamed = arguments.filter { $0.label == nil }
            if place < unnamed.count { found = unnamed[place].value }
        }
        guard let value = found, case .number(let number, _)? = evaluate(value), number == number.rounded(), number >= 0, number < 1e12 else { return nil }
        return RevModelReader.index(number)
    }

    /// The Rev name of a variable of the model a statement of the analysis names: a variable, or
    /// the element of one for each pass of the loop it is on (which is the whole of it).
    private func sampledName(_ expression: RevExpr) -> String? {
        var base = expression
        if case .index(let inner, .name(let index)) = expression, frames.contains(where: { $0.index == index }) { base = inner }
        if let key = elementKey(base), nodes[key] != nil { return ModelRevGenerator.identifier(from: key) }
        guard case .name(let name) = base, let node = nodes[name], node.nodeType == .randomVariable else { return nil }
        return ModelRevGenerator.identifier(from: name)
    }

    /// Take note of a statement about the analysis: the chain, a monitor, a joint move. True if it was one of these.
    private func noteAnalysis(target: RevExpr?, value: RevExpr) -> Bool {
        // a joint move, made and named: avmvn = mvAVMVN(weight=100)
        if case .name(let name)? = target, case .call(.name(let made), let arguments) = value,
           JointMoveSetting.kinds.contains(where: { $0.revName == made }), frames.isEmpty {
            var weight = 1.0
            if let given = arguments.first(where: { $0.label == "weight" })?.value, case .number(let number, _)? = evaluate(given), number > 0 { weight = number }
            jointMovesMade[name] = JointMoveSetting(revName: made, weight: weight, variables: [], directions: [])
            return true
        }
        // data simulated from the posterior: pps = posteriorPredictiveSimulation(mymodel, directory="output/sims", trace)
        if case .name(let name)? = target, case .call(.name("posteriorPredictiveSimulation"), _) = value {
            predictiveSimulations.insert(name)
            if result.analysis.predictiveThinning == nil { result.analysis.predictiveThinning = 1 }
            return true
        }
        // the marginal likelihood: pow_p = powerPosterior(mymodel, moves, monitors, "output/pow.out", cats=50, sampleFreq=10)
        if case .name(let name)? = target, case .call(.name("powerPosterior"), let arguments) = value {
            powerPosteriors.insert(name)
            result.analysis.marginal["cats"] = String(count(arguments, named: ["cats"]) ?? 100)       // (RevBayes' own number of stones)
            if let given = arguments.first(where: { $0.label == "alpha" })?.value, case .number(let number, _)? = evaluate(given), number > 0 {
                result.analysis.marginal["alpha"] = String(number)
            }
            if let every = count(arguments, named: ["sampleFreq"]), every >= 1 { result.analysis.marginal["sampleFreq"] = String(every) }
            return true
        }
        // a rule the chain is to stop by: stopping_rules[1] = srMinESS(250, file="output/x.log", freq=10000)
        if target != nil, case .call(.name(let rule), let arguments) = value,
           RevModelReader.stoppingRules.contains(rule) {
            func amount(_ names: [String]) -> Double? {
                let given = arguments.first(where: { argument in argument.label.map { names.contains($0) } ?? false })?.value ?? arguments.first(where: { $0.label == nil })?.value
                guard let value = given, case .number(let number, _)? = evaluate(value), number > 0 else { return nil }
                return number
            }
            switch rule {
            case "srMinESS": result.analysis.stopAtESS = amount(["minEss"])
            case "srGelmanRubin": result.analysis.stopAtPSRF = amount(["R"])
            case "srMaxTime":
                if let time = amount(["maxTime"]) {
                    var unit = "seconds"
                    if let given = arguments.first(where: { $0.label == "unit" })?.value, case .string(let word)? = evaluate(given) { unit = word }
                    result.analysis.stopAfterMinutes = unit == "hours" ? time * 60 : (unit == "minutes" ? time : time / 60)
                }
            case "srMaxIteration":
                // (the most generations: the length of the chain, if the run itself gives none)
                if result.analysis.generations == nil, let most = amount(["maxIteration"]), most < 1e12 { result.analysis.generations = RevModelReader.index(most) }
            default:
                note("The Model Tool does not take the stopping rule \(rule): the MCMC Tool has rules for the effective sample size, the potential scale reduction factor and the time.")
            }
            if let every = count(arguments, named: ["frequency", "freq"]), every >= 1 { result.analysis.checkEvery = every }
            return true
        }
        // the chain: mymcmc = mcmc(mymodel, monitors, moves, nruns=2)
        if target != nil, case .call(.name(let made), let arguments) = value, made == "mcmc" || made == "mcmcmc" {
            if let runs = count(arguments, named: ["nruns"]) , runs >= 1 { result.analysis.runs = runs }
            if made == "mcmcmc" {
                // several chains in each run, all but the first heated (RevBayes makes four if it is not told how many)
                result.analysis.chains = max(count(arguments, named: ["nchains"]) ?? 4, 1)
                if let every = count(arguments, named: ["swapInterval"]), every >= 1 { result.analysis.swapEvery = every }
                if let given = arguments.first(where: { $0.label == "deltaHeat" })?.value, case .number(let step, _)? = evaluate(given), step >= 0 {
                    result.analysis.heatStep = step
                }
            } else {
                result.analysis.chains = 1
            }
            return true
        }
        guard target == nil, case .call(.member(let base, let method), let arguments) = value else { return false }
        // the run of a simulation from the posterior: pps.run(thinning=2)
        if case .name(let name) = base, predictiveSimulations.contains(name), method == "run" {
            if let thinning = count(arguments, named: ["thinning"], place: 0), thinning >= 1 { result.analysis.predictiveThinning = thinning }
            return true
        }
        // the burn-in and the run of a power posterior analysis are not those of the chain
        if case .name(let name) = base, powerPosteriors.contains(name), method == "burnin" || method == "run" {
            if let generations = count(arguments, named: ["generations"], place: 0) { result.analysis.marginal[method == "run" ? "generations" : "burnin"] = String(generations) }
            return true
        }
        switch method {
        case "addVariable":
            // a variable given to a joint move: avmvn.addVariable(theta[k]); up_down.addVariable(rate, up=TRUE)
            guard case .name(let name) = base, let move = jointMovesMade[name], let first = arguments.first else { return false }
            if let variable = sampledName(first.value), !move.variables.contains(variable) {
                var up = true
                if let given = arguments.first(where: { $0.label == "up" })?.value, case .bool(let flag)? = evaluate(given) { up = flag }
                move.variables.append(variable)
                move.directions.append(up)
            }
            return true
        case "append":
            guard arguments.count == 1 else { return false }
            // a joint move put among the moves
            if case .name("moves") = base, case .name(let name) = arguments[0].value, let move = jointMovesMade[name] {
                if !result.analysis.jointMoves.contains(where: { $0 === move }) { result.analysis.jointMoves.append(move) }
                movesKept += 1
                return true
            }
            // something to record: monitors.append( mnModel(filename="...", printgen=10) )
            if case .name("monitors") = base, case .call(.name(let monitor), let given) = arguments[0].value, monitor.hasPrefix("mn") {
                noteMonitor(monitor, given)
                return true
            }
            return false
        case "burnin":
            if let generations = count(arguments, named: ["generations"], place: 0) { result.analysis.burnin = generations }
            if let interval = count(arguments, named: ["tuningInterval"], place: 1), interval > 0 { result.analysis.tuningInterval = interval }
            return true
        case "run":
            if let generations = count(arguments, named: ["generations"], place: 0), generations > 0 { result.analysis.generations = generations }
            // (the state of the chain written as it runs: checkpointFile="output/x.state", checkpointInterval=100)
            if let every = count(arguments, named: ["checkpointInterval"]), every >= 1 { result.analysis.checkpointEvery = every }
            // (how scripts for older versions of RevBayes left the data out)
            if let given = arguments.first(where: { $0.label == "underPrior" })?.value, case .bool(true)? = evaluate(given) { result.analysis.ignoresData = true }
            return generations(of: base)
        case "ignoreAllData":
            // the priors alone: mymodel.ignoreAllData()
            guard arguments.isEmpty, case .name(let name) = base, nodes[name] == nil else { return false }
            result.analysis.ignoresData = true
            return true
        case "ignoreData":
            guard case .name(let name) = base, nodes[name] == nil else { return false }
            note("The script leaves some of its data out (ignoreData). The MCMC Tool can leave all the data out, to sample the priors alone, but not part of it.")
            return true
        default:
            return false
        }
    }

    /// Whether what is run is a chain of the analysis (not something else that has a method called run).
    private func generations(of base: RevExpr) -> Bool {
        if case .name(let name) = base, nodes[name] != nil { return false }
        chainHasRun = true
        chainEverRan = true
        return true
    }

    /// Whether the chain of the script has been run: what is read and summed up after that is of its own samples.
    private var chainHasRun = false
    /// Whether a chain has run at any point before the statement at hand.
    private var chainEverRan = false
    /// The names the script gives its power posterior analyses.
    private var powerPosteriors: Set<String> = []
    /// The names the script gives its simulations from the posterior.
    private var predictiveSimulations: Set<String> = []
    /// The burn-in each trace of trees was read with, by the name the trace was given.
    private var treeTraceBurnin: [String: String] = [:]

    /// The traces of trees the script reads, by the name it gives each: the file, the burn-in and the thinning.
    private var treeTraces: [String: (file: RevExpr?, burnin: Double, thinning: Int)] = [:]

    /// The trees of a trace that is read (trace.getTrees()): those of the Read Tree tool that holds its
    /// file, without the burn-in the trace is read with. Nil inside if no such tool is connected.
    private func treesOfTrace(_ name: String) -> Value? {
        guard let trace = treeTraces[name] else { return nil }
        var wanted: String?
        if let file = trace.file, case .string(let path)? = evaluate(file) { wanted = URL(fileURLWithPath: path).lastPathComponent.lowercased() }
        // the tool that holds the file, by its name; the only tool, if there is one and the file has no name to go by
        var before = 0
        var found: (first: Int, count: Int)?
        var holder = 0
        for (index, source) in treeFiles.enumerated() {
            if let name = source.name?.lowercased(), name == wanted { found = (before + 1, source.count); holder = index }
            before += source.count
        }
        if found == nil, treeFiles.count <= 1, !trees.isEmpty, wanted == nil || treeFiles.first?.name == nil { found = (1, trees.count) }
        // (the sampled trees of several variables of an earlier analysis of the document, a tree for
        // each gene, say: the file "genes_3.trees" is that of the variable gene_tree[3]; failing
        // that, the files are taken in the order the script reads them)
        if found == nil, treesWithoutBurnin.count > 1, let wanted = wanted {
            func lastNumber(_ text: String) -> Int? {
                let stem = text.hasSuffix("]") ? String(text.dropLast()) : URL(fileURLWithPath: text).deletingPathExtension().lastPathComponent
                let digits = String(stem.reversed().prefix { $0.isNumber }.reversed())
                return Int(digits)
            }
            let held = treesWithoutBurnin.sorted().filter { $0 < treeFiles.count }
            var index: Int?
            if let number = lastNumber(wanted) {
                let same = held.filter { treeFiles[$0].name.flatMap(lastNumber) == number }
                if same.count == 1 { index = same[0] }
            }
            if index == nil {
                if !traceFilesRead.contains(wanted) { traceFilesRead.append(wanted) }
                if let place = traceFilesRead.firstIndex(of: wanted), place < held.count { index = held[place] }
            }
            if let index = index {
                found = (treeFiles[..<index].reduce(0) { $0 + $1.count } + 1, treeFiles[index].count)
                holder = index
            }
        }
        // (among several tools, the one that holds the sampled trees of an earlier analysis of the document)
        if found == nil, treesWithoutBurnin.count == 1, let index = treesWithoutBurnin.first, index < treeFiles.count {
            found = (treeFiles[..<index].reduce(0) { $0 + $1.count } + 1, treeFiles[index].count)
            holder = index
        }
        guard let all = found, all.count >= 1 else { return .treeSet(nil) }
        // RevBayes leaves out the first quarter of a trace unless told otherwise
        var dropped = trace.burnin < 1 ? RevModelReader.index((Double(all.count) * trace.burnin).rounded(.down)) : min(RevModelReader.index(trace.burnin), all.count - 1)
        // (the trees of an earlier analysis of the document come without their burn-in)
        if treesWithoutBurnin.contains(holder) { dropped = 0 }
        return .treeSet((all.first + dropped, all.count - dropped, max(trace.thinning, 1)))
    }

    /// A trace of trees that is read: readTreeTrace("output/x.trees", treetype="clock", burnin=0.25).
    private func noteTreeTrace(_ name: String, _ arguments: [RevArgument]) {
        var burnin = 0.25
        if let given = arguments.first(where: { $0.label == "burnin" })?.value, case .number(let number, _)? = evaluate(given), number >= 0 { burnin = number }
        treeTraces[name] = (arguments.first(where: { $0.label == "file" })?.value ?? arguments.first(where: { $0.label == nil })?.value,
                            burnin, count(arguments, named: ["thinning"]) ?? 1)
        guard let given = arguments.first(where: { $0.label == "burnin" })?.value,
              case .number(let number, _)? = evaluate(given), number >= 0 else { return }
        treeTraceBurnin[name] = number == number.rounded() && number >= 1 ? String(RevModelReader.whole(number)) : String(number)
    }

    /// A tree that sums up the sampled trees: mapTree(trace, file="output/x.tree", conditionalAges=TRUE).
    private func noteTreeSummary(_ function: String, _ arguments: [RevArgument]) {
        var summary = ["kind": function]
        let unnamed = arguments.filter { $0.label == nil }
        let trace = arguments.first(where: { $0.label == "trace" })?.value ?? unnamed.first?.value
        if case .name(let name)? = trace, let burnin = treeTraceBurnin[name] { summary["burnin"] = burnin }
        var options: [String] = []
        // (what is summed up, and the files it is written to, are the tool's own business)
        let passedOver: Set<String> = ["trace", "file", "tree", "ancestral_state_trace_vector", "tree_trace", "character_file", "posterior_file", "shift_prob_file", "verbose"]
        for argument in arguments {
            guard let label = argument.label, !passedOver.contains(label) else { continue }
            var written: String?
            switch evaluate(argument.value) {
            case .bool(let flag)?: written = flag ? "TRUE" : "FALSE"
            case .number(let number, _)?: written = number == number.rounded() && abs(number) < 1e12 ? String(RevModelReader.whole(number)) : String(number)
            case .string(let text)? where RevModelReader.stateSummaries.contains(function): written = ModelRevGenerator.quoted(text)
            default: break
            }
            guard let value = written else { continue }
            // (the states are summed up without the burn-in the function itself is given)
            if label == "burnin" && RevModelReader.stateSummaries.contains(function) { summary["burnin"] = value; continue }
            options.append("\(label)=\(value)")
        }
        if !options.isEmpty { summary["options"] = options.joined(separator: ", ") }
        if !result.analysis.treeSummaries.contains(summary) { result.analysis.treeSummaries.append(summary) }
    }

    /// A monitor of the script: how often the parameters, the tree and the progress line are
    /// recorded, or a further monitor of RevBayes' list with its arguments.
    private func noteMonitor(_ monitor: String, _ arguments: [RevArgument]) {
        let every = count(arguments, named: ["printgen"]) ?? 1
        // The alignment of a variable whose alignment is sampled (one with dnPhyloTKF91 or dnPhyloPIP) goes to an
        // Alignment Set tool, which has the MCMC Tool write this monitor: it is not kept as a further
        // monitor. (Of any other variable the alignment never changes, and the monitor is kept as it is.)
        if monitor == "mnAlignment", let first = arguments.first(where: { $0.label == nil || $0.label == "x" }) {
            var variable: String?
            if case .name(let name) = first.value { variable = name }
            if case .index(.name(let name), _) = first.value { variable = name }
            if let name = variable, let distribution = nodes[name]?.distribution?.revName, ModelRevScript.historyDistributions.contains(distribution) {
                result.analysis.alignmentsEvery = min(result.analysis.alignmentsEvery ?? max(every, 1), max(every, 1))
                return
            }
        }
        switch monitor {
        case "mnTKF91StochasticMap", "mnCTMCStochasticMap":
            // the stochastic mappings of an alignment go to a Stochastic Mapping Tool, which has the
            // MCMC Tool write this monitor for each alignment: it is not kept as a further monitor
            result.analysis.mappingsEvery = min(result.analysis.mappingsEvery ?? max(every, 1), max(every, 1))
        case "mnModel":
            result.analysis.parametersEvery = max(every, 1)
            // the variables that are left out of the file: exclude=["pi", "er"]
            if let given = arguments.first(where: { $0.label == "exclude" })?.value {
                switch evaluate(given) {
                case .strings(let names)?: result.analysis.parametersExclude = names.map { ModelRevGenerator.identifier(from: $0) }
                case .string(let name)?: result.analysis.parametersExclude = [ModelRevGenerator.identifier(from: name)]
                default: break
                }
            }
        case "mnScreen":
            result.analysis.screenEvery = max(every, 1)
        case "mnFile":
            // the tree, recorded to a file: that is the tree monitor of the MCMC Tool
            let recordsTree = arguments.contains { argument in
                guard case .name(let name) = argument.value, let node = nodes[name] else { return false }
                return ModelRevGenerator.treeTypes.contains(node.node.type)
            }
            if recordsTree {
                result.analysis.treesEvery = max(every, 1)
                return
            }
            // other variables recorded to a file of their own: a further monitor, as below
            fallthrough
        default:
            guard let definition = catalog.monitors.first(where: { $0.revName == monitor }) else { return }
            let all = definition.parameters
            let ellipsis = all.firstIndex { $0.isEllipsis }
            var written: [String: String] = [:]
            func text(_ argument: RevArgument) -> String? {
                if case .string(let text)? = evaluate(argument.value) { return text }
                if let text = literalText(argument.value) { return text }
                if case .name(let name) = argument.value, nodes[name] != nil { return ModelRevGenerator.identifier(from: name) }
                // The element of a variable on a plate, by the index of the loop the monitor is made in
                // (mnAlignment(word[i], ...)): the monitor is kept for the variable, and is made for each
                // of its elements when the analysis is written.
                if case .index(.name(let name), .name(let index)) = argument.value, let node = nodes[name], frames.last?.index == index,
                   (framesOfNode[ObjectIdentifier(node)] ?? []).last?.index == index {
                    return ModelRevGenerator.identifier(from: name)
                }
                if let text = modelText(argument.value), !text.contains("@") { return text }
                return nil
            }
            // those given by name
            for argument in arguments {
                guard let label = argument.label,
                      let known = all.first(where: { $0.name == label && !$0.isEllipsis }) ?? all.first(where: { $0.name.hasPrefix(label) && !$0.isEllipsis }),
                      !CustomMonitorSetting.managedArguments.contains(known.name) else { continue }
                if let value = text(argument) {
                    written[known.name] = value
                } else if known.name == "tree", let process = arguments.first(where: { $0.label == "cdbdp" || $0.label == "glhbdsp" }), let value = text(process) {
                    // the tree that was read is the observed value of the process: in the model, the tree is that variable
                    written[known.name] = value
                } else if !known.isOptional {
                    return
                }
            }
            // those given by place: the parameters before "..." that have no value yet, and then, without a name, the further variables to record
            var further: [String] = []
            var place = 0
            for argument in arguments where argument.label == nil {
                while place < (ellipsis ?? all.count), written[all[place].name] != nil || CustomMonitorSetting.managedArguments.contains(all[place].name) { place += 1 }
                if place < (ellipsis ?? all.count) {
                    if let value = text(argument) { written[all[place].name] = value } else if !all[place].isOptional { return }
                    place += 1
                } else if ellipsis != nil, let value = text(argument) {
                    // Something worked out from the model that the script gave a name and the graph does not
                    // hold (times := psi.getIntervalAges()) is recorded under that name: a monitor takes only variables.
                    if case .name(let name) = argument.value, nodes[name] == nil, value != name, value.range(of: #"^[A-Za-z_][A-Za-z0-9_.\[\]]*$"#, options: .regularExpression) == nil {
                        // (numbers the script gave, which no variable of the model goes into, never change: there is
                        // nothing to record, and RevBayes takes no monitor of what is not part of the model)
                        if literalNodes(in: argument.value).isEmpty && modelNodes(in: argument.value).isEmpty { continue }
                        further.append("\(ModelRevGenerator.identifier(from: name)) := \(value)")
                    } else if value.range(of: #"^[A-Za-z_][A-Za-z0-9_.\[\]]*$"#, options: .regularExpression) != nil {
                        further.append(value)
                    }
                }
            }
            if let at = ellipsis, !further.isEmpty { written[all[at].name] = further.joined(separator: ", ") }
            // (a file with nothing recorded in it is no use)
            if monitor == "mnFile" && further.isEmpty { return }
            let setting = CustomMonitorSetting(revName: definition.revName, every: max(every, 1), arguments: written)
            // (a loop that is followed pass by pass makes the same monitor in each pass: it is kept once)
            let isKept = result.analysis.customMonitors.contains { $0.revName == setting.revName && $0.every == setting.every && $0.arguments == setting.arguments }
            if setting.missingArguments.isEmpty && !isKept { result.analysis.customMonitors.append(setting) }
        }
    }

    /// How many moves of the script were kept with their variables, and whether there was one that was not.
    private var movesKept = 0
    private var movesNotKept = false

    /// A variable the script gives a value and no move stays at that value (a calibration:
    /// x ~ dnUniform(age - 28.5, age - 15); x.setValue(0)). It is given no move here either,
    /// provided every move of the script was understood: otherwise it may have one that was not.
    private func holdVariablesWithoutMoves() {
        guard movesKept > 0, !movesNotKept else { return }
        // (a variable that a joint move acts on has a move)
        let jointly = Set(jointMovesMade.values.flatMap { $0.variables })
        for (name, node) in nodes where node.nodeType == .randomVariable && node.preferredMoves == nil
            && node.observedValue == nil && node.startingValue != nil && !jointly.contains(ModelRevGenerator.identifier(from: name)) {
            node.preferredMoves = []
        }
    }

    private func noteMove(call: RevExpr) {
        guard case .call(.name(let written), let arguments) = call, written.hasPrefix("mv") else { return }
        var kept = false
        defer { if kept { movesKept += 1 } else { movesNotKept = true } }
        // (a move may be written by another name of its: it is kept by its own)
        let known = catalog.moves.first(where: { $0.revName == written }) ?? catalog.moves.first(where: { $0.aliases.contains(written) })
        guard catalog.moves.isEmpty || known != nil else { return }
        let move = known?.revName ?? written
        // the variable the move is for: the first argument that is a random variable of the graph
        var target: (index: Int, node: ModelNode)?
        var wholeOfTarget = false
        var targetIsWhole = false
        var others: [Int: String] = [:]
        for (index, argument) in arguments.enumerated() {
            var base = argument.value
            if case .name = base { targetIsWhole = true } else { targetIsWhole = false }
            while case .index(let inner, _) = base { base = inner }
            let key = elementKey(argument.value)
            guard case .name(let name) = base, let node = (key.flatMap { nodes[$0] }) ?? nodes[name], node.nodeType == .randomVariable else { continue }
            if target != nil {
                // A second variable the move is told of (the origin, for a move
                // of the ages of fossils) is kept with the options of the move.
                // A move that changes several variables alike is set in the MCMC Tool.
                let parameters = known?.parameters ?? []
                guard case .name(let other) = argument.value, pending[other] == nil,
                      let label = argument.label ?? (index < parameters.count ? parameters[index].name : nil),
                      ModelRevGenerator.treeTypes.contains(target!.node.node.type) else { return }
                others[index] = "\(label)=\(ModelRevGenerator.identifier(from: other))"
                continue
            }
            target = (index, node)
            wholeOfTarget = targetIsWhole && !(framesOfNode[ObjectIdentifier(node)] ?? []).isEmpty
        }
        guard let found = target else { return }
        var weight = 1.0
        var options: [String] = []
        for (index, argument) in arguments.enumerated() where index != found.index {
            if let other = others[index] {
                options.append(other)
                continue
            }
            guard let label = argument.label else { return }
            if label == "weight" {
                if case .number(let value, _)? = evaluate(argument.value), value > 0 { weight = value }
            } else if let text = literalText(argument.value) {
                options.append("\(label)=\(text)")
            } else if case .name(let other) = argument.value, pending[other] == nil, let told = nodes[other],
                      (framesOfNode[ObjectIdentifier(told)] ?? []).isEmpty {
                // a variable of the model the move is told of: the rate matrix the histories of a character are drawn with
                options.append("\(label)=\(ModelRevGenerator.identifier(from: other))")
            }
        }
        let setting = MoveSetting(variable: "", revName: move, weight: weight, options: options.joined(separator: ", "), onWhole: wholeOfTarget)
        found.node.preferredMoves = (found.node.preferredMoves ?? []) + [setting]
        kept = true
    }

    /// How many taxa an alignment has for the model: its own, or those of all the alignments
    /// together once the script has given each the taxa of the others.
    private func numberOfTaxa(_ matrix: DataMatrix) -> Int {
        guard result.unitesTaxa else { return matrix.numTaxa }
        return Set(matrices.flatMap { $0.taxonNames }).union(matrix.taxonNames).count
    }

    /// The characters of a matrix (numbered from 0) that are left once things were done to it in place:
    /// characters left out or put back by their numbers, or all but those of a number of states. Nil if
    /// something else was done.
    private func charactersLeft(of matrix: DataMatrix, after done: [String]) -> [Int]? {
        let all = Array(0..<matrix.getNumCharacters().1)
        var kept = Set(all.filter { !matrix.isCharacterDeleted[$0] })
        func numbers(in text: String) -> [Int] {
            return text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.map { $0 - 1 }
        }
        for modifier in done {
            if modifier == ".excludeAll()" {
                kept = []
            } else if modifier == ".includeAll()" {
                kept = Set(all)
            } else if modifier.hasPrefix(".excludeCharacter(") {
                kept.subtract(numbers(in: String(modifier.dropFirst(".excludeCharacter(".count))))
            } else if modifier.hasPrefix(".includeCharacter(") {
                kept.formUnion(numbers(in: String(modifier.dropFirst(".includeCharacter(".count))).filter { all.contains($0) })
            } else if modifier.hasPrefix(".setNumStatesPartition("), let states = Int(modifier.dropFirst(".setNumStatesPartition(".count).dropLast()) {
                // the characters of that many states: those whose highest state is one less
                let labels = Array(matrix.stateLabels.filter { $0 != " " })
                let rows = matrix.taxonNames.compactMap { matrix.getTaxonData(name: $0)?.characterDataString() }.map { Array($0) }
                kept = kept.filter { character in
                    let highest = rows.compactMap { row in character < row.count ? labels.firstIndex(of: row[character]) : nil }.max()
                    return highest.map { $0 + 1 == states } ?? false
                }
            } else {
                return nil
            }
        }
        return kept.sorted()
    }

    /// Whether a variable of the graph never changes while the chain runs: a constant, or a function of nothing but such.
    private func neverChanges(_ node: ModelNode, seen: [ModelNode] = []) -> Bool {
        if node.nodeType == .randomVariable { return false }
        if seen.contains(where: { $0 === node }) { return true }
        for value in node.distributionParameters {
            if let parent = value as? ModelNode, !neverChanges(parent, seen: seen + [node]) { return false }
            for parent in (value as? RevLiteral)?.nodes ?? [] where !neverChanges(parent, seen: seen + [node]) { return false }
        }
        return true
    }

    /// How many elements a vector of the model has, by its name, where the function that makes it was told.
    private var vectorSizes: [String: Int] = [:]

    /// Names the script gave to a copy of data it had read (morpho_ordered <- morpho): what is done
    /// to the copy (leaving characters out) is done to it alone.
    private var dataCopies = Set<String>()

    /// Data the script added the taxa of the table to (fossils without sequences): data.addMissingTaxa(taxa).
    private var givenMissingTaxa = Set<String>()

    private func expression(_ expression: RevExpr) {
        // something done in place to a tree that is read, before the chain starts from it: tree.reroot(...)
        if noteTreeStep(assigned: nil, value: expression) {
            result.otherStatements += 1
            return
        }
        // a variable of the model written to a file: write(file="start.tre", time_tree)
        if case .call(.name("write"), let given) = expression,
           let file = given.first(where: { $0.label == "file" || $0.label == "filename" })?.value, case .string(let path)? = evaluate(file),
           let written = given.first(where: { $0.label == nil })?.value, case .name(let variable) = written, nodes[variable] != nil {
            filesWritten[path] = variable
        }
        if case .call(.member(.name(let dataName), "addMissingTaxa"), let arguments) = expression, arguments.count == 1,
           case .data? = values[dataName], case .taxonTable? = evaluate(arguments[0].value) {
            givenMissingTaxa.insert(dataName)
        }
        // Alignments brought to the taxa of a tree that is read: those the tree lacks left out, those an
        // alignment lacks added as unknown (data[i].excludeTaxa(data[i].taxa()); data[i].includeTaxa(names);
        // data[i].addMissingTaxa(names), with the names those of the taxa of the tree).
        if case .call(.member(_, let method), let arguments) = expression, ["excludeTaxa", "includeTaxa", "addMissingTaxa"].contains(method), arguments.count == 1 {
            if method == "excludeTaxa", case .taxa? = evaluate(arguments[0].value) { return }       // (all of them, before those of the tree are put back)
            var names: [String]?
            switch evaluate(arguments[0].value) {
            case .strings(let words)?: names = words
            case .treeTaxa(let number)? where number >= 1 && number <= trees.count: names = trees[number - 1].taxonNames
            default: break
            }
            if let names = names, let which = trees.firstIndex(where: { Set($0.taxonNames) == Set(names) }) {
                result.matchesTaxaToTree = which + 1
                return
            }
        }
        // Alignments of different taxa, each given the taxa of the others (data[i].addMissingTaxa(all_taxa)):
        // the model is of all the taxa, and each alignment is unknown for those it lacks.
        if case .call(.member(_, "addMissingTaxa"), let arguments) = expression, arguments.count == 1,
           case .taxa? = evaluate(arguments[0].value) {
            result.unitesTaxa = true
            return
        }
        // the number of threads RevBayes calculates on is kept for the MCMC Tool: setOption("numThreads", 8)
        if case .call(.name("setOption"), let arguments) = expression, arguments.count >= 2,
           case .string("numThreads")? = evaluate(arguments[0].value) {
            switch evaluate(arguments[1].value) {
            case .number(let number, _)? where number == number.rounded() && number >= 1 && number <= 100000:
                result.analysis.threads = RevModelReader.index(number)
            case .string(let word)?:
                if let number = Int(word), number >= 1 { result.analysis.threads = number }
            default: break
            }
        }
        // the seed of the random number generator is kept with the model
        if case .call(.name("seed"), let arguments) = expression, arguments.count == 1,
           case .number(let number, _)? = evaluate(arguments[0].value), number == number.rounded(), number >= 0, number < 1e15 {
            result.seed = RevModelReader.index(number)
        }
        // the trees the chain sampled, summed up without the tree being given a name: mapTree(trace, file="...")
        if chainHasRun, case .call(.name(let function), let given) = expression,
           RevModelReader.treeSummaries.contains(function) || RevModelReader.stateSummaries.contains(function) {
            noteTreeSummary(function, given)
            result.analysisStatements += 1
            return
        }
        // of the analysis: the chain and its burn-in, what is recorded, a variable given to a joint move
        if noteAnalysis(target: nil, value: expression) {
            result.analysisStatements += 1
            return
        }
        if RevModelReader.isAnalysis(expression) {
            noteMove(expression)
            result.analysisStatements += 1
            return
        }
        guard case .call(.member(let base, let method), let arguments) = expression else {
            result.otherStatements += 1
            return
        }
        // something done in place to a matrix taken as a part: data[2].setCodonPartition(3)
        let choosesCharacters = ["excludeAll", "includeAll", "excludeCharacter", "includeCharacter"].contains(method)
        if let key = elementKey(base) ?? { if case .name(let plain) = base { return plain } else { return nil } }(),
           RevModelReader.dataModifiers.contains(method) || (choosesCharacters && (dataCopies.contains(key) || elementKey(base) != nil || { if case .modifiedData? = values[key] { return true } else { return false } }())) {
            var matrix: DataMatrix?
            var done: [String] = []
            var isData = false
            switch values[key] {
            case .data(let found)?: matrix = found; isData = true
            case .modifiedData(let found, let before)?: matrix = found; done = before; isData = true
            default: break
            }
            if isData {
                let texts = arguments.compactMap { argument -> String? in
                    // (the numbers of characters, given by the name of a vector, are written out)
                    if case .vector(let numbers, _, _)? = evaluate(argument.value) { return "v(" + numbers.map { String(RevModelReader.whole($0)) }.joined(separator: ", ") + ")" }
                    return literalText(argument.value)
                }
                if texts.count == arguments.count {
                    values[key] = .modifiedData(matrix, done + [".\(method)(\(texts.joined(separator: ", ")))"])
                    return
                }
            }
        }
        // which characters of the data are used is kept with the data
        if case .name(let dataName) = base, case .data(let matrix)? = values[dataName],
           ["excludeAll", "includeAll", "excludeCharacter", "includeCharacter"].contains(method) {
            guard let matrix = matrix else {
                note("The script uses only some of the characters of the data. Connect the data to the Model Tool, then read the script again.", needsData: true)
                return
            }
            let total = matrix.getNumCharacters().1
            var indices: [Int] = []
            for argument in arguments {
                switch evaluate(argument.value) {
                case .number(let value, _)?: indices.append(RevModelReader.index(value) - 1)
                case .vector(let values, _, _)?: indices.append(contentsOf: values.map { RevModelReader.index($0) - 1 })
                default: break
                }
            }
            switch method {
            case "excludeAll": for index in 0..<total where !matrix.isCharacterDeleted[index] { matrix.deleteCharacter(characterIdx: index) }
            case "includeAll": matrix.restoreAllCharacters()
            case "excludeCharacter": for index in indices where index >= 0 && index < total && !matrix.isCharacterDeleted[index] { matrix.deleteCharacter(characterIdx: index) }
            default: for index in indices where index >= 0 && index < total && matrix.isCharacterDeleted[index] { matrix.restoreCharacter(characterIdx: index) }
            }
            return
        }
        var baseName: String?
        if case .name(let plain) = base { baseName = plain } else { baseName = elementKey(base) }
        // each element of a variable on a plate, by the index of its loop: seq[i].clamp(data[i])
        if baseName == nil, case .index(.name(let plain), .name(let loopIndex)) = base, let onPlate = nodes[plain],
           frames.last?.index == loopIndex, (framesOfNode[ObjectIdentifier(onPlate)] ?? []).contains(where: { $0 === frames.last }) {
            baseName = plain
        }
        guard let name = baseName, let node = nodes[name] else {
            var root = base
            while true {
                if case .index(let inner, _) = root { root = inner } else if case .member(let inner, _) = root { root = inner } else { break }
            }
            if case .name(let name) = root, nodes[name] != nil {
                note("The statement is about a single element or a part of \(name), which the graph cannot show.")
            } else {
                result.otherStatements += 1
            }
            return
        }
        // a tree that is already a constant of the graph can still be what another variable is observed to be, or starts from
        if (method == "clamp" || method == "setValue"), arguments.count == 1, case .name(let other) = arguments[0].value,
           let bundle = nodes[other]?.constantValue as? TypeBundle, let number = bundle.inputTreeNumber {
            if method == "clamp" { node.observedValue = TypeBundle(inputTree: number, fileName: nil) }
            else { node.startingValue = TypeBundle(inputTree: number, fileName: nil) }
            return
        }
        // each element of a variable on a plate is observed to be the trees of a trace read in its
        // pass: trace = readTreeTrace("output/gene_" + i + ".trees"); trees[i].clamp(trace.getTrees())
        if method == "clamp", arguments.count == 1, case .call(.member(.name(let trace), "getTrees"), _) = arguments[0].value,
           let frame = frames.last, frame.branchesOf == nil, frame.upper - frame.lower < 10000, case .index(_, .name(let loopIndex)) = base, loopIndex == frame.index,
           let file = treeTraces[trace]?.file, RevModelReader.names(in: file).contains(loopIndex) {
            var sets: [(first: Int, count: Int, step: Int)] = []
            for pass in frame.lower...frame.upper {
                indexValues[loopIndex] = Double(pass)
                let found = treesOfTrace(trace)
                indexValues[loopIndex] = nil
                guard case .treeSet(let set?)? = found else { sets = []; break }
                sets.append(set)
            }
            if !sets.isEmpty {
                node.observedValue = TypeBundle(inputTreesByElement: sets)
            } else {
                result.unclampedVariables.append(name)
                note("Each element of the variable is observed to be the trees of a file that an earlier analysis wrote. Connect the Tree Set tool that holds the trees of that analysis to the Model Tool, then read the script again.", needsData: true)
            }
            return
        }
        // each element of a variable on a plate is observed to be the number of its pass, from a
        // vector of numbers (a row of a table that is read, say): y[i].clamp(y_obs[i])
        if method == "clamp", arguments.count == 1, case .index(let whole, .name(let loopIndex)) = arguments[0].value,
           frames.last?.index == loopIndex, case .vector(let numbers, let isInteger, _)? = evaluate(whole), !numbers.isEmpty {
            let written = numbers.map { isInteger && abs($0) < 1e15 ? String(RevModelReader.whole($0)) : ModelRevGenerator.number($0) }.joined(separator: ", ")
            node.observedValue = TypeBundle(value: (isInteger ? numbers.map { NSNumber(value: Int($0)) } : numbers.map { NSNumber(value: $0) }) as NSArray,
                                            type: node.node.type, dimension: 1, valueString: "v(\(written))[\(RevLiteral.platePlaceholder)]")
            return
        }
        switch method {
        case "clamp":
            // observed to be something RevBayes reads from a file with a reader of its own (a matrix of distances)
            if arguments.count == 1, case .name(let read) = arguments[0].value, let input = fileInputs[read] {
                guard keptFiles.contains(where: { $0.fileName == input.fileName }) else {
                    result.unclampedVariables.append(name)
                    note("The variable is observed to be \(read), which is read from \(input.fileName). Connect a Read Numbers tool that has read that file to the Model Tool, then read the script again.", needsData: true)
                    return
                }
                if !fileInputsUsed.contains(read) { fileInputsUsed.append(read) }
                node.observedValue = TypeBundle(value: read as NSString, type: node.node.type, dimension: 0, valueString: read)
                return
            }
            guard arguments.count == 1, let value = evaluate(arguments[0].value) else {
                note("The observed value could not be worked out.")
                return
            }
            switch value {
            case .data(let matrix?):
                node.observedValue = TypeBundle(dataMatrix: matrix)
            case .dataElement(let parts, let modifiers, let joined):
                // on a plate over the parts of the data: each element is observed to be the matrix of its part
                let connected = parts.compactMap { $0 }
                // (a part can be several matrices put together: all of them are needed)
                let ofJoined = joined.keys.sorted().flatMap { joined[$0]?.1 ?? [] }
                // (two parts can be of one matrix: which matrix each part is of, among those there are)
                var distinct: [DataMatrix] = []
                for index in parts.indices {
                    for matrix in (joined[index]?.1 ?? [parts[index]]).compactMap({ $0 }) where !distinct.contains(where: { $0 === matrix }) { distinct.append(matrix) }
                }
                let complete = connected.count == parts.count && !ofJoined.contains(where: { $0 == nil })
                let indices = complete ? connected.map { matrix in distinct.firstIndex { $0 === matrix } ?? 0 } : []
                // how each part that is put together is made, with the matrices by their numbers among those there are
                var templates: [String] = []
                if complete, !joined.isEmpty {
                    for index in parts.indices {
                        guard let (template, used) = joined[index] else { templates.append(""); continue }
                        var text = template
                        for (number, matrix) in used.enumerated() {
                            text = text.replacingOccurrences(of: "@\(number)@", with: "@#\(distinct.firstIndex { $0 === matrix } ?? 0)#@")
                        }
                        templates.append(text.replacingOccurrences(of: "@#", with: "@").replacingOccurrences(of: "#@", with: "@"))
                    }
                }
                node.observedDataExpression = DataExpression(template: DataExpression.eachPart, matrices: complete ? distinct : [],
                                                             partIndices: indices == Array(0..<indices.count) && templates.isEmpty ? [] : indices,
                                                             partModifiers: modifiers.contains { !$0.isEmpty } ? modifiers : [],
                                                             partTemplates: templates)
                if let first = connected.first, complete {
                    node.observedValue = TypeBundle(dataMatrix: first)
                } else {
                    result.unclampedVariables.append(name)
                    note("The variable is observed, one matrix for each part, but not every part of the data is connected to the Model Tool. Connect them, then read the script again.", needsData: true)
                }
            case .derivedData(let template, let used):
                // observed to be data made from what was read; how it is made is kept with the variable
                let connected = used.compactMap { $0 }
                node.observedDataExpression = DataExpression(template: template, matrices: connected.count == used.count ? connected : [])
                if let first = connected.first, connected.count == used.count {
                    node.observedValue = TypeBundle(dataMatrix: first)
                } else {
                    result.unclampedVariables.append(name)
                    note("The variable is observed, but the data is not connected to the Model Tool. Connect it, then set the observed value of \(name).", needsData: true)
                }
            case .modifiedData(let matrix?, let done):
                // a matrix cut down in place (to the characters of three states, say): how it is cut is kept with the variable
                node.observedDataExpression = DataExpression(template: DataExpression.eachPart, matrices: [matrix], partIndices: [0], partModifiers: [done])
                node.observedValue = TypeBundle(dataMatrix: matrix)
            case .modifiedData(nil, _):
                result.unclampedVariables.append(name)
                note("The variable is observed, but no alignment is connected to the Model Tool. Connect one, then set the observed value of \(name).", needsData: true)
            case .tree(let number):
                node.observedValue = treeBundle(number, name: "The observed value of \(name)")
            case .treeSet(let set?):
                // the trees an earlier analysis sampled
                node.observedValue = TypeBundle(inputTreesFrom: set.first, count: set.count, step: set.step, fileName: treeFileName(of: set.first))
            case .treeSet(nil):
                result.unclampedVariables.append(name)
                note("The variable is observed to be the trees of a file that an earlier analysis wrote. Connect a Read Tree tool holding that file to the Model Tool, then read the script again.", needsData: true)
            case .data(nil):
                result.unclampedVariables.append(name)
                note("The variable is observed, but no alignment is connected to the Model Tool. Connect one, then set the observed value of \(name).", needsData: true)
            case .number(let number, let isInteger):
                let text = isInteger ? String(RevModelReader.whole(number)) : ModelRevGenerator.number(number)
                node.observedValue = TypeBundle(value: isInteger ? NSNumber(value: RevModelReader.whole(number)) : NSNumber(value: number),
                                                type: node.node.type, dimension: 0, valueString: text)
            case .vector(let numbers, let isInteger, let isSimplex):
                // several numbers the script wrote out (counts of sites): kept as Rev writes them
                let written = numbers.map { isInteger && !isSimplex && abs($0) < 1e15 ? String(RevModelReader.whole($0)) : ModelRevGenerator.number($0) }.joined(separator: ", ")
                let text = isSimplex ? "simplex(\(written))" : "[\(written)]"
                node.observedValue = TypeBundle(value: (isInteger ? numbers.map { NSNumber(value: Int($0)) } : numbers.map { NSNumber(value: $0) }) as NSArray,
                                                type: node.node.type, dimension: 1, valueString: text)
            default:
                note("The observed value is not one the Model Tool can hold.")
            }
        case "clampCharData":
            // the character a tree carries, observed at its tips
            guard node.nodeType == .randomVariable, arguments.count == 1,
                  let (template, used) = dataTemplate(evaluate(arguments[0].value)) else {
                // (made from data that is not connected yet: it waits for the data)
                if arguments.count == 1, needsData(arguments[0].value)
                    || RevModelReader.names(in: arguments[0].value).contains(where: { dataDependent.contains($0) || waitingForData.contains($0) }) {
                    note("The character of \(name) is observed, but the data is not connected to the Model Tool. Connect it, then read the script again.", needsData: true)
                } else {
                    note("The observed characters could not be worked out.")
                }
                return
            }
            let connected = used.compactMap { $0 }
            node.observedCharacters = DataExpression(template: template, matrices: connected.count == used.count ? connected : [])
            if connected.count != used.count || used.isEmpty {
                note("The character of \(name) is observed, but the data is not connected to the Model Tool. Connect it, then read the script again.", needsData: true)
            }
        case "setValue":
            guard node.nodeType == .randomVariable, arguments.count == 1 else {
                note("The starting value could not be worked out.")
                return
            }
            // a tree that is read and made ready first (given a root, made ultrametric): what is done to it is kept as it is written
            // (only for a variable that is a tree: a number worked out from the tree that is read, its length
            // say, is no tree to start from)
            if ModelRevGenerator.treeTypes.contains(node.node.type), case .name(let made) = arguments[0].value, let ready = treePreparation(of: made) {
                node.startingValue = treeBundle(ready.tree, name: "The starting value of \(name)")
                node.startingTreeSteps = ready.lines + ["@target@.setValue(\(made))"]
                dropVariables(named: ready.names, madeAt: ready.at)
                return
            }
            // the variable read again from a file the script has just written it to (which numbers the nodes of a tree anew)
            if case .index(.call(.name(let reader), let given), let position) = arguments[0].value, RevModelReader.treeReaders.contains(reader),
               let file = given.first(where: { $0.label == nil || $0.label == "file" })?.value, case .string(let path)? = evaluate(file), filesWritten[path] == name,
               let positionText = literalText(position) {
                if !node.startingTreeSteps.isEmpty {
                    node.startingTreeSteps += ["write(@target@, filename=@file@)", "@target@.setValue(\(reader)(@file@)[\(positionText)])"]
                }
                return
            }
            guard let value = evaluate(arguments[0].value) else {
                // worked out from the model when the chain starts: kept as it is written
                if let text = modelText(arguments[0].value) {
                    node.startingValue = TypeBundle(value: text as NSString, type: "RevExpression", dimension: 0, valueString: text)
                } else if case .call(.member(let part, let method), let asked) = arguments[0].value, let innermost = frames.last,
                          case .dataElement(let parts, _, let joined)? = evaluate(part), joined.isEmpty, parts.count == innermost.upper, !parts.contains(where: { $0 == nil }),
                          asked.allSatisfy({ literalText($0.value) != nil }) {
                    // worked out from the alignment of each part: its base frequencies, say. Kept as it is written.
                    let texts = asked.map { argument in (argument.label.map { $0 + "=" } ?? "") + (literalText(argument.value) ?? "") }
                    let text = "\(ModelRevGenerator.partPlaceholder).\(method)(\(texts.joined(separator: ", ")))"
                    node.startingValue = TypeBundle(value: text as NSString, type: "RevExpression", dimension: 0, valueString: text)
                } else if needsData(arguments[0].value) {
                    // worked out from a tree or data that is not connected yet
                    note("The starting value of \(name) is worked out from the data or the tree. Connect them, then read the script again.", needsData: true)
                } else {
                    note("The starting value could not be worked out.")
                }
                return
            }
            switch value {
            case .number(let number, let isInteger):
                let text = isInteger ? String(RevModelReader.whole(number)) : ModelRevGenerator.number(number)
                node.startingValue = TypeBundle(value: isInteger ? NSNumber(value: RevModelReader.whole(number)) : NSNumber(value: number),
                                                type: node.node.type, dimension: 0, valueString: text)
            case .tree(let number):
                node.startingValue = treeBundle(number, name: "The starting value of \(name)")
            case .data(let matrix?):
                // the chain starts from the data: the histories of a character start from its states at the tips
                node.startingValue = TypeBundle(dataMatrix: matrix)
            case .data(nil):
                note("The chain starts from the data, but no alignment is connected to the Model Tool. Connect one, then read the script again.", needsData: true)
            case .vector(let numbers, let isInteger, let isSimplex):
                // several numbers written out: kept as Rev writes them
                let written = numbers.map { isInteger && !isSimplex ? String(RevModelReader.whole($0)) : ModelRevGenerator.number($0) }.joined(separator: ", ")
                let text = isSimplex ? "simplex(\(written))" : "v(\(written))"
                node.startingValue = TypeBundle(value: text as NSString, type: "RevExpression", dimension: 0, valueString: text)
            default:
                note("The starting value is not one the Model Tool can hold.")
            }
        case "redraw", "unclamp":
            note("Starting values are not part of the graph.")
        default:
            note("The statement does not define a variable of the model.")
        }
    }

    // MARK: - Variables

    private static let operatorFunctions: [String: String] = ["+": "_add", "-": "_sub", "*": "_mul", "/": "_div", "^": "power",
                                                              "<": "_lt", "<=": "_le", "==": "_eq", "!=": "_ne", ">=": "_ge", ">": "_gt"]

    /// The function an expression calls, and its arguments: a function by
    /// name, or an operator, which RevBayes keeps as a function of two values.
    private func functionCall(_ expression: RevExpr) -> (callee: String, arguments: [RevArgument])? {
        switch expression {
        case .call(.name(let function), let arguments):
            return candidates(named: function, in: catalog.functions).isEmpty ? nil : (function, arguments)
        case .binary(let op, let left, let right):
            guard let function = RevModelReader.operatorFunctions[op], !candidates(named: function, in: catalog.functions).isEmpty else { return nil }
            // joining text is not arithmetic
            for side in [left, right] {
                if case .string? = evaluate(side) { return nil }
            }
            return (function, [RevArgument(label: nil, value: left), RevArgument(label: nil, value: right)])
        case .index(let base, let index):
            return candidates(named: "[]", in: catalog.functions).isEmpty ? nil : ("[]", [RevArgument(label: nil, value: base), RevArgument(label: nil, value: index)])
        case .unary("-", let inner):
            return candidates(named: "_uminus", in: catalog.functions).isEmpty ? nil : ("_uminus", [RevArgument(label: nil, value: inner)])
        case .vector(let elements):
            // [a, b, c] of variables is v(a, b, c)
            return candidates(named: "v", in: catalog.functions).isEmpty ? nil : ("v", elements.map { RevArgument(label: nil, value: $0) })
        case .call(.member(let base, let method), let arguments):
            // a method of a variable is kept as a function of that variable
            let function = "." + method
            return candidates(named: function, in: catalog.functions).isEmpty ? nil : (function, [RevArgument(label: nil, value: base)] + arguments)
        default:
            return nil
        }
    }

    /// The variables of the graph an expression mentions.
    private func modelNodes(in expression: RevExpr) -> [ModelNode] {
        var found: [ModelNode] = []
        for name in RevModelReader.names(in: expression) {
            if let node = nodes[name], pending[name] == nil, !found.contains(node) { found.append(node) }
        }
        return found
    }

    /// An expression as Rev text, if it is made of numbers and of variables of
    /// the graph, and functions and methods of those: something RevBayes can
    /// work out once the model is built.
    private func modelText(_ expression: RevExpr) -> String? {
        if let text = literalText(expression) { return text }
        if let named = distributionOfThePass(expression) { return modelText(named) }
        switch expression {
        case .name(let name):
            // the taxa of the table of a Read Taxa tool, by the name the model reads them under
            if case .taxonTable? = values[name] { return taxaTable.isEmpty ? nil : ModelRevGenerator.taxaTableName }
            // the taxa of the data, by the name the data is read under when the model is written
            if case .taxa? = values[name] { return RevLiteral.dataPlaceholder + ".taxa()" }
            // the taxa of a tree that is read, by the name the tree is read under when the model is written
            if case .treeTaxa(let number)? = values[name], number >= 1, number <= trees.count { return "\(ModelRevGenerator.treeTaxaPrefix)\(number)@" }
            if case .clade(let names)? = values[name] { return ModelRevGenerator.clade(names) }
            if case .clades(let groups)? = values[name] { return "v(" + groups.map { ModelRevGenerator.clade($0) }.joined(separator: ", ") + ")" }
            if case .taxonList(let words)? = values[name] { return RevModelReader.taxaText(words) }
            // the index of the loop the statement is in: that of the plate, when the model is written
            if frames.last?.index == name { return RevLiteral.platePlaceholder }
            // something the script gave a name to, written out where it is used
            if let named = namedExpressions[name] { return modelText(named) }
            // a distribution the script gave a name to, given to another distribution
            if let named = namedDistributions[name] { return modelText(named) }
            if let waiting = pending[name] {
                // a constant that is not in the graph (yet): numbers the script gave are written out
                guard waiting.frames.isEmpty else { return nil }
                switch waiting.value {
                case .number(let value, let isInteger):
                    return isInteger && abs(value) < 1e15 ? String(RevModelReader.whole(value)) : ModelRevGenerator.number(value)
                case .vector(let numbers, let isInteger, let isSimplex):
                    let written = numbers.map { isInteger && !isSimplex && abs($0) < 1e15 ? String(RevModelReader.whole($0)) : ModelRevGenerator.number($0) }.joined(separator: ", ")
                    return isSimplex ? "simplex(\(written))" : "[\(written)]"
                default:
                    return nil
                }
            }
            return nodes[name] != nil ? ModelRevGenerator.identifier(from: name) : nil
        case .index(let base, let index):
            // one element that is a variable of its own
            if let key = elementKey(expression), nodes[key] != nil, pending[key] == nil { return ModelRevGenerator.identifier(from: key) }
            // an element of a variable whose first elements are variables of their own (the one before: x[i-1])
            if case .name(let name) = base, nodes[name] == nil, !elementNames(of: name).isEmpty, let position = modelText(index) {
                return "\(ModelRevGenerator.identifier(from: name))[\(position)]"
            }
            guard let whole = modelText(base), let position = modelText(index) else { return nil }
            return "\(whole)[\(position)]"
        case .vector(let elements):
            let texts = elements.compactMap { modelText($0) }
            return texts.count == elements.count ? "[" + texts.joined(separator: ", ") + "]" : nil
        case .unary(let op, let inner):
            return modelText(inner).map { op + $0 }
        case .binary(let op, let left, let right):
            guard let a = modelText(left), let b = modelText(right) else { return nil }
            return "(\(a) \(op) \(b))"
        case .call(let callee, let arguments):
            var texts: [String] = []
            for argument in arguments {
                guard let text = modelText(argument.value) else { return nil }
                texts.append(argument.label.map { "\($0)=\(text)" } ?? text)
            }
            switch callee {
            case .name(let function):
                return "\(function)(\(texts.joined(separator: ", ")))"
            case .member(let base, let method):
                return modelText(base).map { "\($0).\(method)(\(texts.joined(separator: ", ")))" }
            default:
                return nil
            }
        default:
            return nil
        }
    }

    /// An expression as Rev text, if it is made of nothing but numbers, words
    /// and the like: no variable of the model, nothing from the data.
    private func literalText(_ expression: RevExpr) -> String? {
        switch expression {
        case .number(let value, let isInteger):
            return isInteger && abs(value) < 1e15 ? String(RevModelReader.whole(value)) : ModelRevGenerator.number(value)
        case .string(let text):
            return ModelRevGenerator.quoted(text)
        case .bool(let flag):
            return flag ? "TRUE" : "FALSE"
        case .name(let name):
            // the number of states of the data, taken when the model is written
            if name == RevLiteral.statesPlaceholder { return name }
            // a name the script gave to a number
            if case .number(let value, let isInteger)? = values[name] ?? constants[name] {
                return isInteger && abs(value) < 1e15 ? String(RevModelReader.whole(value)) : ModelRevGenerator.number(value)
            }
            return nil
        case .unary("-", let inner):
            return literalText(inner).map { "-" + $0 }
        case .vector(let elements):
            let texts = elements.compactMap { literalText($0) }
            return texts.count == elements.count ? "[" + texts.joined(separator: ", ") + "]" : nil
        case .call(.name(let function), let arguments):
            var texts: [String] = []
            for argument in arguments {
                guard let text = literalText(argument.value) else { return nil }
                texts.append(argument.label.map { "\($0)=\(text)" } ?? text)
            }
            return "\(function)(\(texts.joined(separator: ", ")))"
        default:
            if case .number(let value, let isInteger)? = evaluate(expression) {
                return isInteger && abs(value) < 1e15 ? String(RevModelReader.whole(value)) : ModelRevGenerator.number(value)
            }
            return nil
        }
    }

    /// Whether everything an expression mentions is a variable of the graph,
    /// a number, or a function of those.
    private func dependsOnlyOnTheModel(_ expression: RevExpr) -> Bool {
        switch expression {
        case .number, .bool, .string:
            return true
        case .name(let name):
            if frames.contains(where: { $0.index == name }) { return false }
            return nodes[name] != nil || pending[name] != nil
        case .index(let base, let index):
            if let key = elementKey(expression), nodes[key] != nil || pending[key] != nil { return true }
            if case .name(let i) = index, frames.contains(where: { $0.index == i }) { return dependsOnlyOnTheModel(base) }
            if case .number? = evaluate(index) { return dependsOnlyOnTheModel(base) }
            return false
        case .unary(_, let inner):
            return dependsOnlyOnTheModel(inner)
        case .binary(_, let left, let right):
            return dependsOnlyOnTheModel(left) && dependsOnlyOnTheModel(right)
        case .vector(let elements):
            return elements.allSatisfy { dependsOnlyOnTheModel($0) }
        case .call(.name, let arguments):
            return arguments.allSatisfy { dependsOnlyOnTheModel($0.value) }
        case .call(.member(let base, _), let arguments):
            return dependsOnlyOnTheModel(base) && arguments.allSatisfy { dependsOnlyOnTheModel($0.value) }
        default:
            return false
        }
    }

    private func candidates(named name: String, in list: [Distribution]) -> [Distribution] {
        return list.filter { $0.revName == name || $0.aliases.contains(name) }
    }

    /// Which parameter each argument is for: those given by name, then the
    /// others in order. Nil if the arguments do not fit.
    private func bind(_ arguments: [RevArgument], to parameters: [Parameter], namesUsed: inout [Int: String]) -> [Int: RevExpr]? {
        var bound: [Int: RevExpr] = [:]
        namesUsed = [:]
        for argument in arguments {
            guard let label = argument.label else { continue }
            // (RevBayes takes a name that is cut short, if only one parameter starts that way)
            var index = parameters.firstIndex(where: { $0.name == label })
            if index == nil {
                // another name of the parameter (origin for rootAge), which may say something else about it
                func other(_ fits: (String) -> Bool) -> [(Int, String)] {
                    return parameters.indices.filter { !parameters[$0].isEllipsis }.compactMap { at in
                        parameters[at].aliases.first(where: fits).map { (at, $0) }
                    }
                }
                var found = other { $0 == label }
                if found.isEmpty {
                    let starting = parameters.indices.filter { parameters[$0].name.hasPrefix(label) && !parameters[$0].isEllipsis }
                    if starting.count == 1 { index = starting[0] } else if starting.isEmpty { found = other { $0.hasPrefix(label) } }
                }
                if index == nil, found.count == 1 {
                    index = found[0].0
                    namesUsed[found[0].0] = found[0].1
                }
            }
            guard let index = index, bound[index] == nil else { return nil }
            bound[index] = argument.value
        }
        var next = 0
        for argument in arguments where argument.label == nil {
            while bound[next] != nil { next += 1 }
            // A single number is not given to a vector that has a default while a parameter that takes
            // a number follows: fnChromosomesCladoEventsBD(rates, max_chromo) passes over rate_multipliers.
            if next < parameters.count, parameters[next].isOptional, parameters[next].dimension >= 1, !parameters[next].isEllipsis,
               parameters[next].acceptedTypes.allSatisfy({ $0.hasSuffix("]") }),
               case .number? = evaluate(argument.value),
               let later = parameters.indices.first(where: { $0 > next && bound[$0] == nil && parameters[$0].dimension == 0 && !parameters[$0].isEllipsis }) {
                bound[later] = argument.value
                continue
            }
            guard next < parameters.count else { return nil }
            bound[next] = argument.value
        }
        return bound
    }

    /// How well arguments suit a distribution or function, to choose among those of one name.
    /// The kind of number an expression written in place makes, as far as can be told without
    /// working it out: a difference can be negative; a sum or product of positive numbers is positive.
    private func kindOfNumber(_ expression: RevExpr) -> String? {
        switch expression {
        case .number(let value, _):
            return value < 0 ? "Real" : (value <= 1 ? "Probability" : "RealPos")
        case .name(let name):
            if let variable = nodes[name]?.node as? PaletteVariable, variable.dimension == 0 { return variable.type }
            if case .number(let value, _)? = values[name] ?? constants[name] ?? pending[name]?.value { return kindOfNumber(.number(value, isInteger: false)) }
            return nil
        case .index(let base, _):
            if case .name(let name) = base, let variable = nodes[name]?.node as? PaletteVariable { return variable.type }
            return nil
        case .unary("-", _):
            return "Real"
        case .binary(let op, let left, let right) where ["+", "-", "*", "/"].contains(op):
            guard let a = kindOfNumber(left), let b = kindOfNumber(right) else { return nil }
            let positive: Set<String> = ["Probability", "RealPos", "Natural", "IntegerPos"]
            return op != "-" && positive.contains(a) && positive.contains(b) ? "RealPos" : "Real"
        case .call(.name(let function), _):
            switch function {
            case "exp", "abs", "sqrt": return "RealPos"
            case "ln", "log": return "Real"
            default: return nil
            }
        default:
            return nil
        }
    }

    private func score(_ bound: [Int: RevExpr], _ candidate: Distribution, from here: [LoopFrame]) -> Int {
        var score = 0
        for (index, parameter) in candidate.parameters.enumerated() {
            guard let argument = bound[index] else {
                if !parameter.isOptional { score -= 3 }
                continue
            }
            var base = argument
            var indexCount = 0
            while case .index(let inner, _) = base { base = inner; indexCount += 1 }
            if case .name(let name) = base, let node = nodes[name], let variable = node.node as? PaletteVariable {
                let own = framesOfNode[ObjectIdentifier(node)] ?? []
                let shared = own.filter { frame in here.contains { $0 === frame } }.count
                // (indices beyond those of its plates pick out part of its value: a row of a matrix is a vector)
                let further = own.isEmpty ? 0 : max(0, indexCount - own.count)
                let dimension = max(0, variable.dimension + own.count - shared - further)
                if parameter.type == variable.type && parameter.dimension == dimension {
                    score += 3      // exactly the type asked for
                } else {
                    score += parameter.accepts(type: variable.type, superclasses: variable.superclasses, dimension: dimension) ? 2 : -2
                }
            } else if evaluate(argument) == nil, { if case .binary = argument { return true } else { return false } }(),
                      parameter.dimension == 0, let kind = kindOfNumber(argument) {
                // worked out from variables of the model (age - 28.5): the distribution has to take that kind of number
                let wider: [String: [String]] = ["Probability": ["RealPos", "Real"], "RealPos": ["Real"], "Natural": ["RealPos", "Real"], "IntegerPos": ["RealPos", "Real"]]
                if parameter.type == kind {
                    score += 3
                } else {
                    score += parameter.accepts(type: kind, superclasses: wider[kind] ?? [], dimension: 0) ? 2 : -2
                }
            } else if let value = evaluate(argument) {
                switch value {
                case .number(let number, let isInteger):
                    score += parameter.dimension == 0 && RevModelReader.fits(number, isInteger: isInteger, type: parameter.type) ? 1 : -1
                case .vector: score += parameter.dimension >= 1 || parameter.type == "Simplex" ? 1 : -1
                case .string: score += parameter.type == "String" ? 2 : -2
                case .bool: score += parameter.type == "Bool" ? 2 : -2
                default: break
                }
            }
        }
        return score
    }

    private func unusedName(_ wanted: String) -> String {
        var name = wanted
        var n = 2
        while nodes[name] != nil || pending[name] != nil || values[name] != nil {
            name = "\(wanted)_\(n)"
            n += 1
        }
        return name
    }

    private func variable(type: String, dimension: Int) -> PaletteVariable? {
        return catalog.variables.first { $0.type == type && $0.dimension == dimension }
    }

    private func register(_ node: ModelNode, name: String, frames nodeFrames: [LoopFrame], line: Int) {
        if let old = nodes[name] {
            // Defined again: the later definition stands, and what used the
            // variable before uses it still (a script may say the same thing twice).
            result.edges.removeAll { $0.to === old }
            for edge in result.edges where edge.from === old { edge.from = node }
            result.plates.forEach { $0.removeEmbeddedNode(old) }
            for other in nodes.values where other !== old {
                if other.distributionParameters.contains(where: { ($0 as? ModelNode) === old }) {
                    other.distributionParameters = other.distributionParameters.map { ($0 as? ModelNode) === old ? node : $0 }
                }
            }
        }
        node.parameterName = name
        nodes[name] = node
        pending[name] = nil
        values[name] = nil
        constants[name] = nil
        failedNames.remove(name)
        framesOfNode[ObjectIdentifier(node)] = nodeFrames
        lineOfNode[ObjectIdentifier(node)] = line
        if orderOfNode[ObjectIdentifier(node)] == nil { orderOfNode[ObjectIdentifier(node)] = orderOfNode.count }
        if let formula = targetIndex, formula.name == name, !nodeFrames.isEmpty { node.elementIndex = formula.text }
        // An element that was given on its own before the loop (x[1]) and that the loop defines again
        // is what the loop makes it: the one given before is left out, unless something uses it.
        if node.elementIndex == nil, nodeFrames.count == 1, let innermost = nodeFrames.last, innermost.upper >= innermost.lower {
            for position in innermost.lower...innermost.upper {
                let key = "\(name)[\(position)]"
                guard let earlier = nodes[key], !result.edges.contains(where: { $0.from === earlier }) else { continue }
                nodes[key] = nil
                result.nodes.removeAll { $0 === earlier }
                // (and with it the constants that were made for it alone)
                let givenToIt = result.edges.filter { $0.to === earlier }.compactMap { $0.from as? ModelNode }
                result.edges.removeAll { $0.to === earlier }
                for constant in givenToIt where constant.nodeType == .constant && !result.edges.contains(where: { $0.from === constant }) {
                    for (known, value) in nodes where value === constant { nodes[known] = nil }
                    result.nodes.removeAll { $0 === constant }
                }
            }
        }
        // Where the loop starts later, the elements before it that were given
        // as plain numbers (x[1] <- 1) are constants of the graph: the vector is not whole without them.
        if let innermost = nodeFrames.last, nodeFrames.count == 1, innermost.lower > 1, let kind = node.node as? PaletteVariable {
            for position in 1..<innermost.lower where pending["\(name)[\(position)]"] != nil {
                _ = materialize("\(name)[\(position)]", for: Parameter(name: name, type: kind.type, dimension: 0, description: ""))
            }
        }
        if let innermost = nodeFrames.last {
            let plate = self.plate(for: innermost)
            plate.addEmbeddedNode(node)
            node.updateLoopEmbedLevel(loopIndexPath: plate.indexPath())
        }
    }

    /// The elements of a vector or matrix that were given values one at a
    /// time, by number: x[1], x[2][3]. Sorted, so that they are always in the same order.
    private func elementNames(of name: String) -> [String] {
        let prefix = name + "["
        return Set(nodes.keys.filter { $0.hasPrefix(prefix) } + pending.keys.filter { $0.hasPrefix(prefix) })
            .filter { $0.dropFirst(name.count).range(of: "^(\\[[0-9]+\\])+$", options: .regularExpression) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Make a variable that is another variable of the graph under another
    /// name (`y := x`, `rates[1][2] := rate_gain`). False if the value is not a variable of the graph.
    private func defineAlias(name: String, frames nodeFrames: [LoopFrame], of value: RevExpr) -> Bool {
        var base = value
        while case .index(let inner, _) = base { base = inner }
        guard case .name(let sourceName) = base else { return false }
        let key = elementKey(value)
        if let key = key, pending[key] != nil { return false }
        guard let source = (key.flatMap { nodes[$0] }) ?? nodes[sourceName], let variable = source.node as? PaletteVariable,
              let alias = RevBayesCatalog.alias(type: variable.type, dimension: variable.dimension) else { return false }
        guard let resolved = resolve(value, for: alias.parameters[0], owner: name, frames: nodeFrames) as? ModelNode else { return false }
        let node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
        node.nodeType = .function
        node.distribution = alias
        register(node, name: name, frames: nodeFrames, line: currentLine)
        node.distributionParameters = [resolved]
        if let edge = Connection(to: node, from: resolved, type: .modelParameter) {
            result.edges.append(edge)
        }
        return true
    }

    /// Make the random variable or function variable a statement defines.
    private func define(name: String, frames nodeFrames: [LoopFrame], kind: PaletteVariable.VariableType, callee: String, arguments: [RevArgument]) -> ModelNode? {

        let list = kind == .function ? catalog.functions : catalog.distributions
        let named = candidates(named: callee, in: list)
        guard !named.isEmpty else {
            note("RevBayes offers no \(kind == .function ? "function" : "distribution") called \(callee) for models.")
            return nil
        }
        var best: (candidate: Distribution, bound: [Int: RevExpr], score: Int)?
        for original in named {
            // a function that takes any number of values ("...") is given as many parameters as it has values here
            var candidate = original
            if let ellipsis = original.parameters.firstIndex(where: { $0.isEllipsis }) {
                let labels = Set(arguments.compactMap { $0.label })
                let unnamed = arguments.filter { $0.label == nil }.count
                let before = original.parameters[..<ellipsis].filter { !labels.contains($0.name) }.count
                guard let expanded = original.expandingEllipsis(to: max(unnamed - before, 0)) else { continue }
                candidate = expanded
            }
            var names: [Int: String] = [:]
            guard let bound = bind(arguments, to: candidate.parameters, namesUsed: &names) else { continue }
            candidate = candidate.naming(names)
            let value = score(bound, candidate, from: nodeFrames)
            if best == nil || value > best!.score { best = (candidate, bound, value) }
        }
        guard let chosen = best else {
            note("The arguments do not fit \(callee).")
            return nil
        }
        let dimension = chosen.candidate.domainDimension ?? 0
        // A tree held to groups of taxa is a tree of the kind its prior gives: a time tree, if that is one.
        var domain = chosen.candidate.domain
        if callee == "dnConstrainedTopology" {
            for (index, parameter) in chosen.candidate.parameters.enumerated() where parameter.type.hasPrefix("Distribution") {
                if let argument = chosen.bound[index], let inner = distributionCall(argument), case .call(.name(let name), _) = inner,
                   let prior = candidates(named: name, in: catalog.distributions).first, ModelRevGenerator.treeTypes.contains(prior.domain) {
                    domain = prior.domain
                }
            }
        }
        guard let variable = self.variable(type: domain, dimension: dimension) else {
            note("The Model Tool has no variable of type \(chosen.candidate.domain)\(String(repeating: "[]", count: dimension)), which \(callee) gives.")
            return nil
        }

        let node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
        node.nodeType = kind
        node.distribution = chosen.candidate
        let line = currentLine

        var parameters: [Any] = Array(repeating: 0, count: chosen.candidate.parameters.count)
        var parents: [ModelNode] = []
        for (index, parameter) in chosen.candidate.parameters.enumerated() {
            guard let argument = chosen.bound[index] else { continue }
            if let value = resolve(argument, for: parameter, owner: name, frames: nodeFrames) {
                parameters[index] = value
                if let parent = value as? ModelNode, !parents.contains(parent) { parents.append(parent) }
                // (a value kept as Rev text is drawn as depending on the variables it mentions)
                for parent in (value as? RevLiteral)?.nodes ?? [] where !parents.contains(parent) { parents.append(parent) }
            }
        }
        register(node, name: name, frames: nodeFrames, line: line)
        node.distributionParameters = parameters
        // the histories of characters are drawn along a tree with a root (RevBayes does not come back from one without)
        if callee.hasPrefix("dnPhyloCTMCDA") { parents.forEach { takeAsRooted($0) } }
        // a vector a function cuts a distribution into has as many elements as it is asked for
        if callee.hasPrefix("fnDiscretize"), let asked = arguments.last, case .number(let count, _)? = evaluate(asked.value),
           count == count.rounded(), count >= 1 {
            vectorSizes[name] = RevModelReader.index(count)
        }
        for parent in parents {
            if let edge = Connection(to: node, from: parent, type: .modelParameter) {
                result.edges.append(edge)
            }
        }
        return node
    }

    /// What goes in a parameter for an argument: a variable of the graph, the
    /// taxa of an alignment, or a string. Numbers become constants.
    /// A variable on plates, taken by the indices of those plates and then by further indices into
    /// the value it has in each pass (the first row of a matrix of rates, m_e[k][1]; each of its rows
    /// in turn in a loop further in, m_d[k][i]): kept as it is written, by the indices of the plates
    /// of the variable that takes it. Nil if the indices are not those of its plates
    /// followed by more, each a number or the index of a loop the taker is in.
    private func partOfElementText(of node: ModelNode, named name: String, indices: [RevExpr], frames ownerFrames: [LoopFrame]) -> String? {
        let own = framesOfNode[ObjectIdentifier(node)] ?? []
        guard !own.isEmpty, indices.count > own.count else { return nil }
        func place(_ level: Int) -> String {
            return level == ownerFrames.count - 1 ? "[\(RevLiteral.platePlaceholder)]" : "[@index\(level + 1)@]"
        }
        var text = ModelRevGenerator.identifier(from: name)
        for (position, frame) in own.enumerated() {
            // (by the index of the plate itself, or of another loop of as many passes: the script may
            // define the variable in one loop over the time slices and take it in another)
            guard case .name(let index) = indices[position], let level = ownerFrames.firstIndex(where: { $0.index == index }),
                  ownerFrames[level] === frame || ownerFrames[level].upper == frame.upper else { return nil }
            text += place(level)
        }
        for index in indices[own.count...] {
            if case .name(let loopIndex) = index, let level = ownerFrames.firstIndex(where: { $0.index == loopIndex }) {
                text += place(level)
            } else if case .number(let number, _)? = evaluate(index), number >= 1, number == number.rounded(), number < 1e9 {
                text += "[\(RevModelReader.index(number))]"
            } else {
                return nil
            }
        }
        return text
    }

    private func resolve(_ argument: RevExpr, for parameter: Parameter, owner: String, frames ownerFrames: [LoopFrame]) -> Any? {

        if case .string(let text) = argument { return text }

        // the element of a vector that goes with each pass, as a function of its own: mu[i] := r_e[i]
        if parameter.name == "index", case .name(let index) = argument, values[index] == nil,
           let level = ownerFrames.firstIndex(where: { $0.index == index }) {
            return RevLiteral(text: level == ownerFrames.count - 1 ? RevLiteral.platePlaceholder : "@index\(level + 1)@")
        }

        // something RevBayes reads from a file with a reader of its own, by the name the script gives it
        if case .name(let name) = argument, let input = fileInputs[name] {
            guard keptFiles.contains(where: { $0.fileName == input.fileName }) else {
                note("\(name) is read from \(input.fileName). Connect a Read Numbers tool that has read that file to the Model Tool, then read the script again.", needsData: true)
                return nil
            }
            if !fileInputsUsed.contains(name) { fileInputsUsed.append(name) }
            return RevLiteral(text: name)
        }
        // ... or something asked of it (the names of the taxa of a matrix of distances: D.names())
        if case .call(.member(.name(let name), let method), let asked) = argument, let input = fileInputs[name],
           keptFiles.contains(where: { $0.fileName == input.fileName }), asked.allSatisfy({ literalText($0.value) != nil }) {
            if !fileInputsUsed.contains(name) { fileInputsUsed.append(name) }
            let texts = asked.map { argument in (argument.label.map { $0 + "=" } ?? "") + (literalText(argument.value) ?? "") }
            return RevLiteral(text: "\(name).\(method)(\(texts.joined(separator: ", ")))")
        }

        // the values of regional features, by the name the script gives them
        if let text = featureLayerText(argument, frames: ownerFrames) {
            if features == nil {
                note("The regional features are read from files. Connect a Read Numbers tool that has read them to the Model Tool, then read the script again.", needsData: true)
                return nil
            }
            return RevLiteral(text: text)
        }

        // a method of the data (data.var(1)): the data is written by the name it is read under
        if parameter.name == "of", case .name(let dataName) = argument, case .data(let which)? = values[dataName] {
            // (with several matrices connected, the one it is a method of is named)
            if let matrix = which, matrices.count > 1 { return RevLiteral(text: "@data:\(matrix.matrixName)@") }
            return RevLiteral(text: RevLiteral.dataPlaceholder)
        }

        // the taxa of the alignment of each part, on a plate over the parts: taxa=data[i].taxa()
        if ModelRevGenerator.isTaxa(parameter), case .call(.member(let part, let method), let none) = argument, none.isEmpty, method == "taxa" || method == "names",
           case .index(_, .name(let loopIndex)) = part, ownerFrames.last?.index == loopIndex,
           case .dataElement(let parts, _, _)? = evaluate(part), let innermost = ownerFrames.last, parts.count == innermost.upper {
            if parts.contains(where: { $0 == nil }) {
                note("The taxa come from the data. They are taken from the alignments once all of them are connected to the Model Tool.", needsData: true)
                return nil
            }
            return RevLiteral(text: "\(ModelRevGenerator.partPlaceholder).taxa()")
        }
        // several distributions given to a distribution (one for each kind of value of an event, say): kept as they are written
        if parameter.type.hasPrefix("Distribution"), case .vector(let elements) = argument, !elements.isEmpty,
           elements.allSatisfy({ distributionCall($0) != nil }) {
            var texts: [String] = []
            var mentioned: [ModelNode] = []
            for element in elements {
                guard let distribution = distributionCall(element), let text = literalText(distribution) ?? modelText(distribution) else {
                    // (worked out from data or a tree that is not connected yet: it waits for them)
                    if let distribution = distributionCall(element),
                       needsData(distribution) || RevModelReader.names(in: distribution).contains(where: { comesFromData($0) }) {
                        note("One of the distributions given for \(parameter.name) is worked out from the data or the tree. Connect them to the Model Tool, then read the script again.", needsData: true)
                        return nil
                    }
                    note("One of the distributions given for \(parameter.name) has parameters the Model Tool cannot hold: they have to be numbers, or variables of the model.")
                    return nil
                }
                texts.append(text)
                for node in modelNodes(in: distribution) + literalNodes(in: distribution) where !mentioned.contains(node) { mentioned.append(node) }
            }
            return RevLiteral(text: "[" + texts.joined(separator: ", ") + "]", nodes: mentioned)
        }
        // a distribution given to a distribution is kept as it is written
        if parameter.type.hasPrefix("Distribution") || parameter.type.hasSuffix("Distribution") {
            if let distribution = distributionCall(argument) {
                if let text = literalText(distribution) { return RevLiteral(text: text) }
                // its parameters are variables of the model (or elements that are): kept as written, and drawn as depending on them
                if let text = modelText(distribution) {
                    var mentioned = modelNodes(in: distribution)
                    for node in literalNodes(in: distribution) where !mentioned.contains(node) { mentioned.append(node) }
                    return RevLiteral(text: text, nodes: mentioned)
                }
                if needsData(distribution) {
                    // (the taxa of a table of taxa, or of a tree that is read)
                    let ofTree = RevModelReader.names(in: distribution).contains { name in
                        if case .treeTaxa? = values[name] { return true }
                        if case .tree? = values[name] { return true }
                        return false
                    }
                    note("The distribution given for \(parameter.name) uses taxa that are read from a file. Connect a \(ofTree ? "Read Tree" : "Read Taxa") tool holding them to the Model Tool, then read the script again.", needsData: true)
                } else {
                    note("The distribution given for \(parameter.name) has parameters the Model Tool cannot hold: they have to be numbers, or variables of the model.")
                }
                return nil
            }
        }

        // taxa picked out of the table that is read, by their numbers: v(taxa[17], taxa[20])
        if !taxaTable.isEmpty, { if case .name = argument { return false } else { return true } }(),
           RevModelReader.names(in: argument).contains(where: { if case .taxonTable? = values[$0] { return true } else { return false } }),
           let text = modelText(argument) {
            return RevLiteral(text: text, nodes: literalNodes(in: argument))
        }

        // something the script gave a name to (or several of them), written out here
        if RevModelReader.names(in: argument).contains(where: { namedExpressions[$0] != nil }) {
            if let text = modelText(argument) { return RevLiteral(text: text, nodes: literalNodes(in: argument)) }
            note(needsData(argument)
                 ? "What is given for \(parameter.name) uses taxa that are read from a file. Connect the tool that holds them to the Model Tool, then read the script again."
                 : "What is given for \(parameter.name) is made from things the Model Tool cannot hold.", needsData: needsData(argument))
            return nil
        }

        // A method asked of a variable for each pass of the loop (the age of each node of a tree,
        // tree.nodeAge(i)): kept as it is written, and drawn as depending on the variable.
        if case .call(.member, let asked) = argument, let innermost = ownerFrames.last,
           asked.contains(where: { RevModelReader.names(in: $0.value).contains(innermost.index) }), let text = modelText(argument) {
            return RevLiteral(text: text, nodes: literalNodes(in: argument).filter { $0.parameterName != owner })
        }

        // An element of a variable that is numbered by a formula of the loop's index (x[i + 1] is
        // defined in each pass): the element of this pass is the variable itself; any other (x[i],
        // the one the pass before defined) is kept as it is written.
        if case .index(.name(let whole), let position) = argument, let numbered = nodes[whole], let own = numbered.elementIndex {
            let ownFrames = framesOfNode[ObjectIdentifier(numbered)] ?? []
            if ownFrames.count == ownerFrames.count, zip(ownFrames, ownerFrames).allSatisfy({ $0 === $1 }), indexText(position) == own {
                return numbered
            }
            if let reckoned = modelText(position) {
                var mentioned: [ModelNode] = whole != owner ? [numbered] : []
                for element in elementNames(of: whole) {
                    if pending[element] != nil { _ = materialize(element, for: Parameter(name: parameter.name, type: parameter.type, dimension: 0, description: "")) }
                    if let node = nodes[element], !mentioned.contains(node) { mentioned.append(node) }
                }
                return RevLiteral(text: "\(ModelRevGenerator.identifier(from: whole))[\(reckoned)]", nodes: mentioned)
            }
        }
        // An element, by the index of the loop, of a variable of which only the first elements are
        // there so far (x[1] before the loop): the loop goes on from them. Kept as it is written.
        if case .index(.name(let whole), .name(let index)) = argument, ownerFrames.last?.index == index,
           nodes[whole] == nil, pending[whole] == nil, values[whole] == nil, !elementNames(of: whole).isEmpty {
            var mentioned: [ModelNode] = []
            for element in elementNames(of: whole) {
                if pending[element] != nil { _ = materialize(element, for: Parameter(name: parameter.name, type: parameter.type, dimension: 0, description: "")) }
                if let node = nodes[element], !mentioned.contains(node) { mentioned.append(node) }
            }
            if !mentioned.isEmpty {
                return RevLiteral(text: "\(ModelRevGenerator.identifier(from: whole))[\(RevLiteral.platePlaceholder)]", nodes: mentioned)
            }
        }

        // An element reckoned from the index of the loop (x[i-1], the one before):
        // kept as it is written, and drawn as depending on the variable, or on
        // the first elements of the variable itself where it goes on from them.
        if case .index(.name(let whole), let position) = argument, let innermost = ownerFrames.last,
           RevModelReader.names(in: position).contains(innermost.index), !{ if case .name = position { return true } else { return false } }(),
           let reckoned = modelText(position) {
            var mentioned: [ModelNode] = []
            // (a vector of numbers the script gave: a constant of the graph, of which this is an element)
            if whole != owner, nodes[whole] == nil, case .vector? = pending[whole]?.value {
                _ = materialize(whole, for: Parameter(name: parameter.name, type: parameter.type, dimension: 1, description: ""))
            }
            if whole != owner, let node = nodes[whole] { mentioned.append(node) }
            for element in elementNames(of: whole) {
                if pending[element] != nil { _ = materialize(element, for: Parameter(name: parameter.name, type: parameter.type, dimension: 0, description: "")) }
                if let node = nodes[element], !mentioned.contains(node) { mentioned.append(node) }
            }
            if whole == owner || !mentioned.isEmpty {
                return RevLiteral(text: "\(ModelRevGenerator.identifier(from: whole))[\(reckoned)]", nodes: mentioned)
            }
        }

        // one element that is a variable of its own
        if let key = elementKey(argument) {
            if pending[key] != nil, let node = materialize(key, for: parameter) { return node }
            if let node = nodes[key] { return node }
        }

        // a variable, perhaps by the index of a loop
        var base = argument
        var indices: [RevExpr] = []
        while case .index(let inner, let index) = base {
            indices.insert(index, at: 0)
            base = inner
        }
        let indexNames = indices.map { index -> String? in
            if case .name(let n) = index, ownerFrames.contains(where: { $0.index == n }) { return n }
            return nil
        }
        // (an element picked out by a number is dealt with below, as a function of the vector)
        let byNumber = indexNames.contains(where: { $0 == nil }) && !indices.contains { index in
            if case .name(let n) = index { return frames.contains { $0.index == n } }
            return false
        }
        if case .name(let name) = base, !byNumber, evaluate(argument) == nil || pending[name] != nil || nodes[name] != nil {
            if failedNames.contains(name) {
                if let waiting = deferred.removeValue(forKey: name) {
                    result.notes.append(waiting)
                    result.otherStatements -= 1
                }
                return nil
            }
            if frames.contains(where: { $0.index == name }) {
                note("The index of a loop cannot be used as a value for \(parameter.name).")
                return nil
            }
            // part of the value a variable has in each pass of a plate it shares: m_e[k][1], m_d[k][i]
            if let node = nodes[name], let text = partOfElementText(of: node, named: name, indices: indices, frames: ownerFrames) {
                return RevLiteral(text: text, nodes: [node])
            }
            guard !indexNames.contains(where: { $0 == nil }) else {
                note("A single element of \(name) is used for \(parameter.name). The graph can use a whole variable, or the element for the index of a shared plate.")
                return nil
            }
            // All of a vector or matrix whose elements (some or all of them)
            // were given values one at a time: Rev has put them together under
            // the name, so the name is written, and the variable is drawn as
            // depending on each of the elements.
            if indices.isEmpty {
                let elements = elementNames(of: name)
                if !elements.isEmpty {
                    let one = Parameter(name: parameter.name, type: parameter.type, dimension: 0, description: "")
                    var members: [ModelNode] = []
                    // (what a loop gave all the elements first, if anything: a constant on a plate)
                    if nodes[name] == nil, pending[name] != nil { _ = materialize(name, for: one) }
                    if let whole = nodes[name] { members.append(whole) }
                    for element in elements {
                        if pending[element] != nil { _ = materialize(element, for: one) }
                        if let node = nodes[element], !members.contains(node) { members.append(node) }
                    }
                    if !members.isEmpty {
                        return RevLiteral(text: ModelRevGenerator.identifier(from: name), nodes: members)
                    }
                }
            }
            if pending[name] != nil, let node = materialize(name, for: parameter) {
                // (taken by an index, it is looked at below: it may be a vector that is not on the plate)
                if indices.isEmpty { return node }
            }
            if let node = nodes[name] {
                let own = framesOfNode[ObjectIdentifier(node)] ?? []
                // an index has to be that of a plate both variables are on
                // (the loop itself, not another loop that calls its index the same)
                for case let index? in indexNames where !own.contains(where: { frame in frame.index == index && ownerFrames.contains { $0 === frame } }) {
                    // A vector that is not on the plate, by the index of the plate:
                    // the element that goes with each pass (the rate of each part).
                    if indices.count == 1, ownerFrames.last?.index == index {
                        return RevLiteral(text: ModelRevGenerator.identifier(from: name) + "[" + RevLiteral.platePlaceholder + "]", nodes: [node])
                    }
                    // (by the index of a loop further out: the element that goes with each pass of that one)
                    if indices.count == 1, own.isEmpty, let level = ownerFrames.firstIndex(where: { $0.index == index }) {
                        return RevLiteral(text: ModelRevGenerator.identifier(from: name) + "[@index\(level + 1)@]", nodes: [node])
                    }
                    note("\(name) is not on the plate with index \(index).")
                    return nil
                }
                return node
            }
            if let value = values[name] {
                return plainValue(value, for: parameter)
            }
            if dataDependent.contains(name) {
                note("\(name) comes from the data. Connect an alignment to the Model Tool, then read the script again.", needsData: true)
            } else if nodes.keys.contains(where: { $0.hasPrefix(name + "[") }) || pending.keys.contains(where: { $0.hasPrefix(name + "[") }) {
                note("\(name) is built one element at a time in the script. The graph can use its elements, but not all of them together as \(name).")
            } else if waitingForData.contains(name) {
                note("\(name) is defined in a loop whose size comes from the data or the tree. Connect them to the Model Tool, then read the script again.", needsData: true)
            } else {
                note("\(name), given for \(parameter.name), is not defined in the script before this line.")
            }
            return nil
        }

        if let value = evaluate(argument) {
            switch value {
            case .number, .vector, .bool, .tree:
                // a number written in place becomes a constant of its own
                let name = unusedName("\(owner)_\(parameter.name)")
                pending[name] = Pending(value: value, frames: [], line: currentLine)
                return materialize(name, for: parameter)
            default:
                return plainValue(value, for: parameter)
            }
        }

        // In a loop that starts later, something worked out in place is kept as
        // it is written: a variable of its own would be a vector without its
        // first elements, which RevBayes does not take.
        if let innermost = ownerFrames.last, innermost.lower > 1, functionCall(argument) != nil, let text = modelText(argument) {
            let mentioned = literalNodes(in: argument).filter { $0.parameterName != owner }
            return RevLiteral(text: text, nodes: mentioned)
        }

        // a function written in place becomes a variable of its own
        if let (function, arguments) = functionCall(argument) {
            return define(name: unusedName("\(owner)_\(parameter.name)"), frames: ownerFrames, kind: .function, callee: function, arguments: arguments)
        }
        // something RevBayes works out from variables of the model in a way the graph
        // has no function for (a method called with the index of the loop): kept as it is written
        if let text = modelText(argument) {
            let mentioned = modelNodes(in: argument)
            if !mentioned.isEmpty { return RevLiteral(text: text, nodes: mentioned) }
        }
        let waits = needsData(argument) || RevModelReader.names(in: argument).contains(where: { comesFromData($0) })
        note(waits
             ? "The value for \(parameter.name) comes from the data. Connect an alignment to the Model Tool, then read the script again."
             : "The value given for \(parameter.name) is an expression the Model Tool cannot hold.", needsData: waits)
        return nil
    }

    private func plainValue(_ value: Value, for parameter: Parameter) -> Any? {
        switch value {
        case .string(let text):
            return text
        case .taxa(let matrix?):
            return MatrixTaxaPair(matrixName: matrix.matrixName, taxaList: matrix.taxonNames)
        case .clade(let names):
            // An outgroup is kept with the data, not in the model: the
            // alignment takes it, and the model is given it from there.
            guard parameter.name == "outgroup" else {
                // a group of taxa a function is about (the age of their common ancestor, say): kept as it is written
                if parameter.type == "Clade" {
                    return RevLiteral(text: ModelRevGenerator.clade(names))
                }
                note("The group of taxa given for \(parameter.name) is not something the Model Tool can hold.")
                return nil
            }
            if let matrix = matrices.first(where: { matrix in names.allSatisfy { matrix.getActiveTaxaNames().contains($0) } }) {
                if matrix.outgroup != names { matrix.outgroupTaxa = names }
            } else if matrices.isEmpty {
                note("The outgroup (\(names.joined(separator: ", "))) is kept with the data. Connect an alignment to the Model Tool, then set its outgroup in the Read Data tool.", needsData: true)
            } else {
                note("The outgroup (\(names.joined(separator: ", "))) has taxa that are not in the alignment connected to the Model Tool.")
            }
            return nil
        case .trees, .treesAfter:
            note("The value given for \(parameter.name) is all the trees of a file. The Model Tool can use one of them, written as the first is: readTrees(...)[1].")
            return nil
        case .modelLiteral(let text, let variables):
            return RevLiteral(text: text, nodes: variables.compactMap { nodes[$0] })
        case .clades(let groups):
            // the groups of taxa a tree is held to: kept as they are written
            return RevLiteral(text: "v(" + groups.map { ModelRevGenerator.clade($0) }.joined(separator: ", ") + ")")
        case .taxonList(let words):
            // taxa made by name (the species of a table of individuals): kept as they are written
            return RevLiteral(text: RevModelReader.taxaText(words))
        case .strings(let words) where parameter.type == "String" && parameter.dimension >= 1 || parameter.acceptedTypes.contains("String[]"):
            // several names (the taxa to leave out of a tree): kept as they are written
            return RevLiteral(text: "v(" + words.map { ModelRevGenerator.quoted($0) }.joined(separator: ", ") + ")")
        case .taxonTable:
            // left empty: the taxa are those of the table when the model is written
            if taxaTable.isEmpty {
                note("The taxa come from a table of taxa and their ages. Connect a Read Taxa tool holding it to the Model Tool.", needsData: true)
            }
            return nil
        case .treeTaxa(let number):
            // left empty: the taxa are taken from the tree when the model is written
            if number > trees.count {
                note("The taxa come from a tree that is read from a file. They are taken from the tree once a Read Tree tool is connected to the Model Tool.", needsData: true)
            }
            return nil
        case .taxa(nil):
            // left empty: the taxa of the alignment are used once one is connected
            note("The taxa come from the data. They are taken from the alignment once one is connected to the Model Tool.", needsData: true)
            return nil
        case .data(nil):
            note("The value for \(parameter.name) comes from the data. Connect an alignment to the Model Tool, then read the script again.", needsData: true)
            return nil
        case .taxaLinear:
            // a number that depends on the number of taxa of an alignment that is not connected yet
            note("The value for \(parameter.name) comes from the data. Connect an alignment to the Model Tool, then read the script again.", needsData: true)
            return nil
        default:
            note("The value given for \(parameter.name) is not one the Model Tool can hold.")
            return nil
        }
    }

    // MARK: - Constants

    static let numericTypes: Set<String> = ["Real", "RealPos", "Probability", "Integer", "Natural", "IntegerPos"]

    private static func fits(_ value: Double, isInteger: Bool, type: String) -> Bool {
        switch type {
        case "Real": return true
        case "RealPos": return value >= 0
        case "Probability": return value >= 0 && value <= 1
        case "Integer": return isInteger
        case "Natural": return isInteger && value >= 0
        case "IntegerPos": return isInteger && value >= 1
        default: return false
        }
    }

    /// Make a constant of the model from a number or vector the script
    /// assigned, of the type the parameter it is used for asks for.
    private func materialize(_ name: String, for parameter: Parameter) -> ModelNode? {
        guard let waiting = pending[name] else { return nil }
        let node: ModelNode

        switch waiting.value {
        case .number(let value, let isInteger):
            var types = [parameter.type]
            types += isInteger ? ["Natural", "Integer"] : []
            types += ["RealPos", "Real"]
            guard let type = types.first(where: { RevModelReader.fits(value, isInteger: isInteger, type: $0) && variable(type: $0, dimension: 0) != nil }),
                  let variable = self.variable(type: type, dimension: 0) else {
                note("The Model Tool has no constant that can hold the value of \(name).")
                return nil
            }
            node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
            let integerType = ["Integer", "Natural", "IntegerPos"].contains(type)
            node.constantValue = integerType ? NSNumber(value: RevModelReader.whole(value)) : NSNumber(value: value)

        case .vector(let numbers, let isInteger, let isSimplex):
            if isSimplex || parameter.type == "Simplex", abs(numbers.reduce(0, +) - 1) < 1e-6, numbers.allSatisfy({ $0 >= 0 }),
               let variable = self.variable(type: "Simplex", dimension: 0) {
                node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
                let text = "simplex(" + numbers.map { ModelRevGenerator.number($0) }.joined(separator: ", ") + ")"
                node.constantValue = TypeBundle(value: numbers.map { NSNumber(value: $0) }, type: "Simplex", dimension: 1, valueString: text)
                break
            }
            var types = [parameter.type]
            types += isInteger ? ["Natural", "Integer"] : []
            types += ["RealPos", "Real"]
            let text = "[" + numbers.map { isInteger ? String(RevModelReader.whole($0)) : ModelRevGenerator.number($0) }.joined(separator: ", ") + "]"
            var made: (PaletteVariable, TypeBundle)?
            for type in types where numbers.allSatisfy({ RevModelReader.fits($0, isInteger: isInteger, type: type) }) {
                if let variable = self.variable(type: type, dimension: 1),
                   let bundle = try? ModelConstantController.parseTypedConstant(text, type: type, dimension: 1) {
                    made = (variable, bundle)
                    break
                }
            }
            guard let (variable, bundle) = made else {
                note("The Model Tool has no constant that can hold the values of \(name).")
                return nil
            }
            node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
            node.constantValue = bundle

        case .tree(let number):
            // a tree of the kind the parameter asks for; one measured in time if it does not say
            // (where any tree will do, it is the kind the script read it as: readTrees gives a tree measured in time)
            let asked = parameter.type == "Tree" && !wasReadWithoutClock(number) ? "TimeTree" : parameter.type
            let types = [asked, "TimeTree", "BranchLengthTree", "Tree"].filter { ModelRevGenerator.treeTypes.contains($0) }
            guard let variable = types.compactMap({ self.variable(type: $0, dimension: 0) }).first else {
                note("The Model Tool has no constant that can hold the tree \(name).")
                return nil
            }
            node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
            node.constantValue = treeBundle(number, name: name)

        case .revText(let text):
            guard let variable = self.variable(type: parameter.type, dimension: parameter.dimension) else {
                note("The Model Tool has no constant of the kind \(parameter.name) takes (\(parameter.type)) to hold \(name).")
                return nil
            }
            node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
            node.constantValue = TypeBundle(value: text as NSString, type: parameter.type, dimension: parameter.dimension, valueString: text)

        case .bool(let flag):
            guard let variable = self.variable(type: "Bool", dimension: 0) else {
                note("The Model Tool has no constant that can hold TRUE or FALSE, the value of \(name).")
                return nil
            }
            node = ModelNode(name: variable.type, frameOnCanvas: NSRect(origin: .zero, size: RevModelReader.nodeSize), analysis: analysis, node: variable)
            node.constantValue = NSNumber(value: flag)

        default:
            return nil
        }

        node.nodeType = .constant
        register(node, name: name, frames: waiting.frames, line: waiting.line)
        // the script may go on counting with the number
        if waiting.frames.isEmpty {
            switch waiting.value {
            // (and a tree that is read: how many tips it has, how old its root is, can still be asked)
            case .number, .vector, .tree: constants[name] = waiting.value
            default: break
            }
        }
        return node
    }
}

// MARK: - Reading and writing the model of a Model Tool

extension Model {

    /// Replace the graph by the one a Rev script describes, tidily arranged.
    @discardableResult
    func readRev(_ text: String, canvas: NSSize = NSSize(width: 800, height: 800)) -> RevModelImport {
        let imported = RevModelReader(analysis: analysis, matrices: dataMatrices, trees: inputTrees,
                                      treeFileName: treeSources.count == 1 ? treeSources[0].fileName : nil, taxa: inputTaxa,
                                      treeFiles: treeSources.map { ($0.fileName, $0.trees.count) },
                                      treesWithoutBurnin: Set(treeSources.indices.filter { treeSources[$0].tool is TreeSet }), tables: inputTables,
                                      features: inputFeatures, keptFiles: inputKeptFiles).read(text)
        guard !imported.nodes.isEmpty else { return imported }
        featureLines = imported.featureLines
        fileInputs = imported.fileInputs
        treeLayout = treeSources.map { $0.trees.count }
        seed = imported.seed
        unitesTaxa = imported.unitesTaxa
        matchesTaxaToTree = imported.matchesTaxaToTree
        scriptAnalysis = imported.analysis.isEmpty ? nil : imported.analysis
        edges = []
        plates = imported.plates
        nodes = imported.nodes
        edges = imported.edges
        applyTidyLayout(canvas: canvas)
        // a script that says where its variables are drawn is drawn that way
        let layout = RevLayout(text: text)
        if !layout.isEmpty { layout.apply(to: self) }
        // (kept only by a model that is given the trees of an earlier analysis: it is read again when they change)
        let followsTrees = treeSources.contains { $0.isResult }
        sourceScript = followsTrees ? text : nil
        signatureWhenRead = followsTrees && !awaitsTreesOfARun ? contentSignature : nil
        treesSignatureWhenRead = followsTrees ? treesSignature : nil
        return imported
    }

    /// The model as a Rev script that reads its alignments from `dataFolder`,
    /// a folder beside the script. The alignments still have to be written
    /// (see `exportRev`).
    func revScript(dataFolder: String = "data") throws -> (text: String, alignments: [(matrix: DataMatrix, fileName: String)], trees: [(newick: String, fileName: String)]) {
        let placeholder = URL(fileURLWithPath: "/__model_data__")
        let generator = ModelRevGenerator(model: self, dataDirectory: placeholder, includeMoves: false)
        generator.includePreferredMoves = true
        let script = try generator.generate()
        var lines = ["# Model written by the RevBayes Model Tool", ""]
        if let seed = script.seed { lines += ["seed(\(seed))", ""] }
        lines += script.lines.map { $0.replacingOccurrences(of: placeholder.path + "/", with: dataFolder + "/") }
        while lines.last == "" { lines.removeLast() }
        lines += ["", "mymodel = model(\(script.anyVariable))"]
        // where the variables are drawn, in lines that Rev passes over
        let layout = RevLayout(model: self, names: script.nodeNames).lines(nodeOrder: script.variables.map { $0.name })
        if !layout.isEmpty {
            lines += ["", "# Where the variables are drawn in the Model Tool"] + layout
        }
        return (lines.joined(separator: "\n") + "\n", script.dataFiles.map { ($0.matrix, $0.url.lastPathComponent) },
                script.treeFiles.map { ($0.newick, $0.url.lastPathComponent) })
    }

    /// The model as a folder ready to be written: the script, and beside it
    /// a folder with the alignments it reads.
    func revExportFolder(name: String) throws -> FileWrapper {
        let script = try revScript()
        var contents: [String: FileWrapper] = [:]
        contents["\(name).Rev"] = FileWrapper(regularFileWithContents: Data(script.text.utf8))
        if !script.alignments.isEmpty || !script.trees.isEmpty {
            // the alignments are written by the data matrix, to a file; collect them from a scratch folder
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("rev-export-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            var files: [String: FileWrapper] = [:]
            for (matrix, fileName) in script.alignments {
                let file = scratch.appendingPathComponent(fileName)
                try matrix.writeDataFile(dataFileURL: file)
                files[fileName] = FileWrapper(regularFileWithContents: try Data(contentsOf: file))
                // (and the names of its states, if it wrote them)
                let names = DataMatrix.stateNamesURL(beside: file)
                if let data = try? Data(contentsOf: names) { files[names.lastPathComponent] = FileWrapper(regularFileWithContents: data) }
            }
            for (newick, fileName) in script.trees {
                files[fileName] = FileWrapper(regularFileWithContents: Data((newick + "\n").utf8))
            }
            contents["data"] = FileWrapper(directoryWithFileWrappers: files)
        }
        // the regional features the model takes, in a folder of their own in the data folder
        if !featureLines.isEmpty, let features = inputFeatures {
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("rev-export-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: scratch) }
            try features.write(into: scratch, namedUnder: "data/" + RegionalFeatures.folderName)
            let data = contents["data"] ?? FileWrapper(directoryWithFileWrappers: [:])
            let wrapper = try FileWrapper(url: scratch, options: .immediate)
            wrapper.preferredFilename = RegionalFeatures.folderName
            data.addFileWrapper(wrapper)
            contents["data"] = data
        }
        return FileWrapper(directoryWithFileWrappers: contents)
    }

    /// Write the model as a folder at `folder`. Returns the script file.
    ///
    /// The folder is written in one piece, as a document is: in the sandbox
    /// the app may write the item the user named in a save panel, but may not
    /// make a folder there and fill it file by file.
    @discardableResult
    func exportRev(toFolder folder: URL, name: String) throws -> URL {
        let wrapper = try revExportFolder(name: name)
        try wrapper.write(to: folder, options: .atomic, originalContentsURL: nil)
        return folder.appendingPathComponent(name).appendingPathExtension("Rev")
    }
}
