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

    /// For a variable on one plate, by its Rev name: the first and last pass of the plate, and its index.
    var elementRanges: [String: (first: Int, last: Int, index: String)] = [:]

    /// The seed of the random number generator the model asks for, if any. It is not among the
    /// lines: an analysis sets it before them, unless it has a seed of its own.
    var seed: Int?

    /// The Rev name of the tree to sample, if the model has a tree.
    var treeVariable: String?

    /// The trees on a plate that are sampled (a tree for each gene, say), by their Rev names, with
    /// the first and last pass of the plate: the trees of each element are recorded on their own.
    var treeVectors: [(name: String, first: Int, last: Int)] = []

    /// Random variables for which no move is known, so they will not be sampled.
    var variablesWithoutMoves: [String] = []

    /// What the user should know about the trees the chain starts from: a tree that was given
    /// lengths for the branches that had none.
    var startingTreeNotes: [String] = []

    /// The starting trees that have taxa no alignment has, with those taxa: the chain
    /// starts from each without them (see `Tree.pruned(to:)`). The user is asked before a run.
    var prunedStartingTrees: [(variable: String, removed: [String])] = []

    /// The taxa the model names one by one (taxa <- v(taxon("A"), ...)) for a tree that is given
    /// no tree to start from, that no alignment given to the model has: taxa of the tree that
    /// have no data. Empty if the model has no alignments. (A tree with a tree to start from has
    /// the taxa of that tree, which is held to the alignments.)
    var namedTaxaWithoutData: [String] = []

    /// The alignments the script reads, with the file each has to be written to.
    var dataFiles: [(matrix: DataMatrix, url: URL)] = []

    /// The trees the script reads, in Newick format, with the file each has to be written to.
    var treeFiles: [(newick: String, url: URL)] = []

    /// The files the script reads with readers of RevBayes' own, as they are, with where each has to be written.
    var keptFiles: [(text: String, url: URL)] = []

    /// The regional features the script reads, with the folder their files have to be written to.
    var featureFiles: (features: RegionalFeatures, folder: URL)?

    /// Write the trees the script reads to their files (and the regional features it reads to theirs).
    func writeTreeFiles() throws {
        for (newick, url) in treeFiles {
            try (newick + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        if let (features, folder) = featureFiles { try features.write(into: folder) }
        for (text, url) in keptFiles { try text.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// The random variables that are not observed, and so are sampled.
    var sampledVariables: [SampledVariable] = []

    /// The Rev name and the type of every variable of the model.
    var variables: [(name: String, type: String)] = []

    /// The random variables that hold character data (alignments).
    var dataVariables: [String] = []

    /// The distributions of an alignment that is sampled, of which histories can be sampled
    /// (mnTKF91StochasticMap): the TKF91 model and the Poisson Indel Process.
    static let historyDistributions: Set<String> = ["dnPhyloTKF91", "dnPhyloPIP"]

    /// The distributions of an alignment that is fixed, of which the substitutions at every site
    /// can be sampled (mnCTMCStochasticMap).
    static let fixedHistoryDistributions: Set<String> = ["dnPhyloCTMC"]

    /// The alignments of which histories can be sampled: the Rev name of each, the Rev text of its
    /// tree, the names of the alignments it is observed to be (one, or one for each pass of its
    /// plate; empty if that is not known), the number of plates it is on, whether its alignment
    /// is fixed (an ordinary substitution model) and not sampled (the TKF91 model or the Poisson
    /// Indel Process), and the states
    /// of its data in the order RevBayes has them (empty if they are not known).
    var historyVariables: [(name: String, tree: String, labels: [String], plates: Int, fixed: Bool, states: [String])] = []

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
    var defaultMoves: [MoveChoice]
}

class ModelRevGenerator {

    let model: Model

    /// The directory the alignments are written to for RevBayes to read.
    let dataDirectory: URL

    /// Whether to propose a move for every random variable that is not observed.
    let includeMoves: Bool

    /// For simulation: the variables of character data are not clamped to their data, so
    /// that RevBayes draws a value for them from the model. A tree or a parameter that is
    /// clamped stays clamped: the data are drawn with the value it is given.
    var ignoreObservations: Bool = false

    /// Whether what a variable is observed to be is set aside, for simulation: its data are
    /// what is drawn.
    func setsAsideObservation(of node: ModelNode) -> Bool {
        guard ignoreObservations, let observed = node.observedValue as? TypeBundle else { return false }
        return observed.value is DataMatrix || ModelRevGenerator.isCharacterData(node)
    }

    /// For simulation: the number of sites of the data that are drawn, in place of what the
    /// model says. Nil to simulate as many as the model says.
    var simulatedSites: Int?

    /// The moves to use for a variable, by its Rev name, in place of the
    /// defaults. A variable that is missing here gets its default moves.
    var chosenMoves: [String: [MoveChoice]]?

    /// For a script that is written out without the moves of an analysis: the
    /// moves the model itself proposes for its variables are written all the
    /// same, so that they are there when the script is read again.
    var includePreferredMoves: Bool = false

    private var names: [ObjectIdentifier: String] = [:]
    private var dataNames: [ObjectIdentifier: String] = [:]
    /// The number of states a table of counts is read with, if it is more than its own: the
    /// greatest of the tables one variable on a plate is observed to be.
    private var statesOfCounts: [ObjectIdentifier: Int] = [:]
    /// The Rev names of the trees that are read, by the number of the tree
    /// among those given to the model and the kind it is read as.
    private var treeNames: [String: String] = [:]
    private var problems: [String] = []
    private var script = ModelRevScript()

    static let treeTypes: Set<String> = ["Tree", "BranchLengthTree", "TimeTree"]

    /// Where the text of a starting value says this, the alignment of the pass of the plate is written.
    static let partPlaceholder = "@part@"
    /// In the text of a value: the taxa of one of the trees given to the model, "@treetaxa:3@" for those of the third.
    static let treeTaxaPrefix = "@treetaxa:"

    init(model: Model, dataDirectory: URL, includeMoves: Bool = true) {
        self.model = model
        self.dataDirectory = dataDirectory
        self.includeMoves = includeMoves
    }

    // MARK: - Generating

    func generate() throws -> ModelRevScript {

        guard !model.nodes.isEmpty else { throw ModelRevError.emptyModel }

        script = ModelRevScript()
        script.seed = model.seed
        problems = []
        assignNames()
        let ordered = nodesInDependencyOrder()
        // a plate of one pass for each alignment the model was made with has fewer passes when
        // some of those alignments no longer arrive (a Data Filter tool leaves them out, say)
        shrunkPlates = [:]
        for node in ordered {
            guard let expression = node.observedDataExpression, arriving(expression) != nil,
                  let plate = plates(of: node).last as? Plate, plate.rangeType == Plate.IteratorRange.number.rawValue, plate.lowerRange <= 1,
                  plate.upperRange == (expression.partIndices.isEmpty ? expression.matrices.count : expression.partIndices.count) else { continue }
            shrunkPlates[ObjectIdentifier(plate)] = observedMatrices(of: node).count
        }
        if !model.dataMatrices.isEmpty {
            let withData = Set(model.dataMatrices.flatMap { $0.taxonNames }.map(TreeFileReader.plainName))
            var seen = Set<String>()
            script.namedTaxaWithoutData = ordered.filter { $0.startingValue?.inputTreeNumber == nil }.flatMap { namedTaxa(of: $0) ?? [] }
                .filter { !withData.contains(TreeFileReader.plainName($0)) && seen.insert($0).inserted }
        }

        // data first, so that taxa and observed values can refer to it
        var dataLines: [String] = []
        // the taxa of the analysis with their ages, if a Read Taxa tool gives them
        let inputTaxa = model.inputTaxa
        if !inputTaxa.isEmpty {
            let url = dataDirectory.appendingPathComponent("taxa.tsv")
            script.treeFiles.append((TaxonAge.tableText(of: inputTaxa).trimmingCharacters(in: .newlines), url))
            dataLines.append("\(ModelRevGenerator.taxaTableName) <- readTaxonData(\(ModelRevGenerator.quoted(url.path)))")
            usesTaxaTable = true
        }
        // Tables of counts that one variable on a plate is observed to be, one after the other, are read
        // with the same number of states, the greatest of theirs: the variable has one model for them all
        // (the words of a language under dnPhyloTKF91, each of which has some of the segments only).
        statesOfCounts = [:]
        for node in ordered {
            let tables = matricesOfThePasses(of: node).filter { $0.dataType == .NaturalNumbers && !$0.isAlleleCounts }
            guard let greatest = tables.map({ $0.numberOfCountStates }).max() else { continue }
            for table in tables { statesOfCounts[ObjectIdentifier(table)] = max(statesOfCounts[ObjectIdentifier(table)] ?? 0, greatest) }
        }
        for node in ordered {
            for matrix in matrices(usedBy: node) where dataNames[ObjectIdentifier(matrix)] == nil {
                let index = dataNames.count + 1
                let dataName = "data_\(index)"
                dataNames[ObjectIdentifier(matrix)] = dataName
                let url = dataDirectory.appendingPathComponent("\(dataName).\(matrix.revFileExtension)")
                script.dataFiles.append((matrix, url))
                if matrix.isAlleleCounts {
                    // counts of alleles in populations: read with the size of the virtual population of the models
                    dataLines.append("\(dataName) <- readPoMoCountFile(\(ModelRevGenerator.quoted(url.path)), virtualPopulationSize=\(max(matrix.virtualPopulationSize, 2)))")
                } else if matrix.dataType == .NaturalNumbers {
                    // counts, from a table
                    // (with the names of the states, if there is a name for every state the model allows for)
                    let states = max(matrix.numberOfCountStates, statesOfCounts[ObjectIdentifier(matrix)] ?? 0)
                    let names = matrix.stateNames.count == states ? ", stateNames=\(ModelRevGenerator.quoted(DataMatrix.stateNamesURL(beside: url).path))" : ""
                    dataLines.append("\(dataName) <- readCharacterDataDelimited(\(ModelRevGenerator.quoted(url.path)), stateLabels=\(states), type=\"NaturalNumbers\", delimiter=\"\\t\", header=FALSE\(names))")
                } else {
                    let reader = matrix.dataType == .Continuous ? "readContinuousCharacterData" : "readDiscreteCharacterData"
                    dataLines.append("\(dataName) <- \(reader)(\(ModelRevGenerator.quoted(url.path)))")
                }
                // taxa of the table that the matrix has no characters for (fossils without sequences) are added, all unknown
                if usesTaxaTable, inputTaxa.contains(where: { !matrix.taxonNames.contains($0.name) }) {
                    dataLines.append("\(dataName).addMissingTaxa(\(ModelRevGenerator.taxaTableName))")
                }
                // characters that are set aside in the data are left out of the analysis
                let total = matrix.getNumCharacters().1
                let active = Set(matrix.getActiveCharacters())
                let kept = (0..<total).filter { active.contains($0) }
                if matrix.homologyEstablished, total > 0, kept.count < total, !kept.isEmpty {
                    let excluded = (0..<total).filter { !active.contains($0) }.map { String($0 + 1) }
                    dataLines.append("\(dataName).excludeCharacter(v(\(excluded.joined(separator: ", "))))")
                }
                dataLines.append("taxa_\(index) <- \(dataName).taxa()")
            }
        }

        // Alignments of different taxa: each is given the taxa of the others, as unknown, before
        // the taxa of any is asked for, so that the model is of all the taxa together.
        if model.unitesTaxa, dataNames.count > 1 {
            let read = dataNames.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let taxaLines = dataLines.filter { $0.hasPrefix("taxa_") && $0.hasSuffix(".taxa()") }
            dataLines.removeAll { taxaLines.contains($0) }
            dataLines.append("taxa_all <- concatenate(\(read.joined(separator: ", ")), merge=\"union\").taxa()")
            dataLines.append(contentsOf: read.map { "\($0).addMissingTaxa(taxa_all)" })
            dataLines.append(contentsOf: taxaLines)
        }

        // the trees that are given to the model, likewise (known to its variables by their numbers, as the trees are now)
        model.rebaseTreeReferences()
        let inputTrees = model.inputTrees
        // Alignments brought to the taxa of one of those trees: taxa the tree lacks are left out, and
        // taxa an alignment lacks are added as unknown, before the taxa of any alignment is asked for.
        if model.matchesTaxaToTree >= 1, model.matchesTaxaToTree <= inputTrees.count, !dataNames.isEmpty {
            let tree = inputTrees[model.matchesTaxaToTree - 1]
            let url = dataDirectory.appendingPathComponent("taxa_tree.tre")
            script.treeFiles.append((tree.newick, url))
            let read = dataNames.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let taxaLines = dataLines.filter { $0.hasPrefix("taxa_") && $0.hasSuffix(".taxa()") }
            dataLines.removeAll { taxaLines.contains($0) }
            dataLines.append("taxa_tree <- \(tree.isRooted ? "readTrees" : "readBranchLengthTrees")(\(ModelRevGenerator.quoted(url.path)))[1]")
            dataLines.append("for (i in 1:taxa_tree.taxa().size()) {\n    taxa_tree_names[i] = taxa_tree.taxa()[i].getName()\n}")
            for name in read {
                dataLines.append("\(name).excludeTaxa(\(name).taxa())")
                dataLines.append("\(name).includeTaxa(taxa_tree_names)")
                dataLines.append("\(name).addMissingTaxa(taxa_tree_names)")
            }
            dataLines.append(contentsOf: taxaLines)
        } else if model.matchesTaxaToTree >= 1, !dataNames.isEmpty {
            problems.append("The alignments are brought to the taxa of a tree that was read from a file. Connect a Read Tree tool holding the tree to the Model Tool.")
        }
        for node in ordered {
            var wanted: [Int] = []
            for bundle in [node.constantValue, node.observedValue, node.startingValue as Any?] {
                // several trees (those an earlier analysis sampled), read as a vector of trees
                if let numbers = (bundle as? TypeBundle)?.inputTreeNumbers {
                    guard treeSetNames[ObjectIdentifier(node)] == nil else { continue }
                    guard let last = numbers.last, last <= inputTrees.count else {
                        problems.append("\(node.descriptiveName): its value is trees that were read from a file\(inputTrees.isEmpty ? "" : ", more than the \(inputTrees.count) that are connected"). Connect a Read Tree tool holding them to the Model Tool.")
                        continue
                    }
                    let name = "trees_\(treeSetNames.count + 1)"
                    treeSetNames[ObjectIdentifier(node)] = name
                    let url = dataDirectory.appendingPathComponent("\(name).trees")
                    // (sampled trees without a root are written tip first: see Tree.newickTipFirst)
                        script.treeFiles.append((numbers.map { inputTrees[$0 - 1].isRooted ? inputTrees[$0 - 1].newick : inputTrees[$0 - 1].newickTipFirst }.joined(separator: "\n"), url))
                    let reader = inputTrees[numbers[0] - 1].isRooted ? "readTrees" : "readBranchLengthTrees"
                    dataLines.append("\(name) <- \(reader)(\(ModelRevGenerator.quoted(url.path)))")
                    continue
                }
                // trees for each element of a variable on a plate: a file for each, read in its pass
                if let sets = (bundle as? TypeBundle)?.inputTreeNumbersByElement {
                    guard treeSetNames[ObjectIdentifier(node)] == nil else { continue }
                    guard !sets.isEmpty, !sets.contains(where: { $0.isEmpty }), let last = sets.compactMap({ $0.last }).max(), last <= inputTrees.count else {
                        problems.append("\(node.descriptiveName): its value is the trees an earlier analysis sampled for each of its elements, which are not there. Connect the Tree Set tool holding them to the Model Tool.")
                        continue
                    }
                    let name = "trees_\(treeSetNames.count + 1)"
                    treeSetNames[ObjectIdentifier(node)] = name
                    for (element, numbers) in sets.enumerated() {
                        let url = dataDirectory.appendingPathComponent("\(name)_\(element + 1).trees")
                        // (sampled trees without a root are written tip first: see Tree.newickTipFirst)
                        script.treeFiles.append((numbers.map { inputTrees[$0 - 1].isRooted ? inputTrees[$0 - 1].newick : inputTrees[$0 - 1].newickTipFirst }.joined(separator: "\n"), url))
                    }
                    let reader = inputTrees[sets[0][0] - 1].isRooted ? "readTrees" : "readBranchLengthTrees"
                    treeSetReaders[ObjectIdentifier(node)] = "\(reader)(\(ModelRevGenerator.quoted(dataDirectory.appendingPathComponent("\(name)_").path)) + @index@ + \".trees\")"
                    continue
                }
                guard let number = (bundle as? TypeBundle)?.inputTreeNumber else { continue }
                wanted.append(number)
            }
            // a tree whose taxa a distribution written out as text is given (the taxa of the first of the trees that are observed)
            for case let literal as RevLiteral in node.distributionParameters {
                var rest = Substring(literal.text)
                while let found = rest.range(of: ModelRevGenerator.treeTaxaPrefix) {
                    rest = rest[found.upperBound...]
                    if let number = Int(rest.prefix { $0.isNumber }) { wanted.append(number) }
                }
            }
            // (a tree that is made ready before the chain starts from it is read as the script read it)
            var kinds = wanted.map { _ in treeKind(for: node) }
            if let first = node.startingTreeSteps.first, let number = node.startingValue?.inputTreeNumber {
                let kind = first.contains("@tree:non-clock@") ? "non-clock" : "clock"
                if kind != treeKind(for: node) { wanted.append(number); kinds.append(kind) }
            }
            for (number, kind) in zip(wanted, kinds) {
                let key = "\(number) \(kind)"
                guard treeNames[key] == nil else { continue }
                guard number >= 1 && number <= inputTrees.count else {
                    problems.append(inputTrees.isEmpty
                        ? "\(node.descriptiveName): its value is a tree that was read from a file. Connect a Read Tree tool holding the tree to the Model Tool."
                        : "\(node.descriptiveName): its value is tree \(number) of those given to the model, but only \(inputTrees.count) are connected.")
                    continue
                }
                let treeName = "tree_\(treeNames.count + 1)"
                treeNames[key] = treeName
                let url = dataDirectory.appendingPathComponent("\(treeName).tre")
                script.treeFiles.append((inputTrees[number - 1].newick, url))
                // a tree measured in time is read as such; any other with the branch lengths it has
                let reader = kind == "clock" ? "readTrees" : "readBranchLengthTrees"
                dataLines.append("\(treeName) <- \(reader)(\(ModelRevGenerator.quoted(url.path)))[1]")
            }
        }

        // Taxa that are left open, with no alignment to take them from and no
        // tree read yet: they are those of the first tree given to the model.
        if treeNames.isEmpty, model.dataMatrices.isEmpty, !inputTrees.isEmpty, !usesTaxaTable,
           let needing = ordered.first(where: { node in
               guard let distribution = node.distribution else { return false }
               return distribution.parameters.enumerated().contains { index, parameter in
                   let value: Any? = index < node.distributionParameters.count ? node.distributionParameters[index] : nil
                   return ModelRevGenerator.isTaxa(parameter) && !parameter.isOptional && !(value is ModelNode) && !(value is MatrixTaxaPair)
               }
           }) {
            let treeName = "tree_1"
            treeNames[treeKey(1, for: needing)] = treeName
            let url = dataDirectory.appendingPathComponent("\(treeName).tre")
            script.treeFiles.append((inputTrees[0].newick, url))
            let reader = treeKind(for: needing) == "clock" ? "readTrees" : "readBranchLengthTrees"
            dataLines.append("\(treeName) <- \(reader)(\(ModelRevGenerator.quoted(url.path)))[1]")
        }

        var body: [String] = []
        movesAfterModel = []
        for group in groups {
            body.append(contentsOf: group.count == 1 ? declaration(of: group[0]) : declaration(together: group))
        }
        if !movesAfterModel.isEmpty {
            body.append(contentsOf: movesAfterModel + [""])
        }

        if !problems.isEmpty {
            throw ModelRevError.problems(problems)
        }

        // what the model takes that RevBayes reads from files with readers of its own
        for input in model.fileInputs {
            guard let kept = model.inputKeptFiles.first(where: { $0.fileName == input.fileName }) else {
                throw ModelRevError.problems(["The model takes \(input.name), which is read from \(input.fileName), but that file is not connected. Connect a Read Numbers tool that has read it to the Model Tool."])
            }
            let url = dataDirectory.appendingPathComponent(input.fileName)
            script.keptFiles.append((kept.text, url))
            dataLines.append("\(input.name) <- \(input.reader)(\(ModelRevGenerator.quoted(url.path))\(input.options.isEmpty ? "" : ", " + input.options))")
        }
        // the regional features the model takes: read as the script it came from reads them
        if !model.featureLines.isEmpty {
            if let features = model.inputFeatures {
                let folder = dataDirectory.appendingPathComponent(RegionalFeatures.folderName)
                script.featureFiles = (features, folder)
                let summary = folder.appendingPathComponent(RegionalFeatures.summaryName).path
                dataLines.append(contentsOf: model.featureLines.map {
                    $0.replacingOccurrences(of: RegionalFeatures.pathPlaceholder, with: summary)
                        .replacingOccurrences(of: RegionalFeatures.timesPlaceholder, with: String(features.times))
                })
            } else {
                throw ModelRevError.problems(["The model takes regional features, but none are connected. Connect a Read Numbers tool that has read the summary of the features and the files it names to the Model Tool."])
            }
        }
        script.lines = dataLines + partsLines
        if !dataLines.isEmpty { script.lines.append("") }
        if includeMoves || body.contains(where: { $0.contains("moves.append(") }) {
            script.lines.append("moves = VectorMoves()")
            script.lines.append("")
        }
        script.lines.append(contentsOf: body)
        // a distribution that is in the TensorPhylo plugin: the plugin is loaded before anything else
        if ModelRevGenerator.usesTensorPhylo(script.lines) {
            script.lines.insert(contentsOf: ModelRevGenerator.tensorPhyloLines + [""], at: 0)
        }
        // any variable identifies the model; a random variable reads best
        // (not one element of a vector or matrix that is only partly filled in: RevBayes cannot take hold of the model by that)
        func isElement(_ node: ModelNode) -> Bool {
            return (node.parameterName ?? "").range(of: "(\\[[0-9]+\\])+$", options: .regularExpression) != nil
        }
        let representative = ordered.first { $0.nodeType == .randomVariable && !isElement($0) }
            ?? ordered.first { $0.nodeType != .constant && !isElement($0) }
            ?? ordered.first { $0.nodeType == .randomVariable } ?? ordered[0]
        script.anyVariable = names[ObjectIdentifier(representative)] ?? ""
        // A model in several pieces that nothing connects (priors side by side) is all of them:
        // a variable of each piece that has something to sample names the model.
        var piece: [ObjectIdentifier: Int] = [:]
        for (number, node) in ordered.enumerated() { piece[ObjectIdentifier(node)] = number }
        func pieceOf(_ node: ModelNode) -> Int {
            var at = piece[ObjectIdentifier(node)] ?? -1
            while at >= 0, let next = piece[ObjectIdentifier(ordered[at])], next != at { at = next }
            return at
        }
        for node in ordered {
            for parent in parents(of: node) where piece[ObjectIdentifier(parent)] != nil {
                let a = pieceOf(node), b = pieceOf(parent)
                if a != b { piece[ObjectIdentifier(ordered[max(a, b)])] = min(a, b) }
            }
        }
        var named = Set<Int>()
        var representatives: [String] = []
        for node in [representative] + ordered.filter({ !isElement($0) }) + ordered where node.nodeType == .randomVariable || node === representative {
            guard named.insert(pieceOf(node)).inserted, let name = names[ObjectIdentifier(node)] else { continue }
            representatives.append(name)
        }
        if representatives.count > 1 { script.anyVariable = representatives.joined(separator: ", ") }
        script.treeVariable = treeToSample(ordered)
        script.nodeNames = names
        script.variables = ordered.map { (names[ObjectIdentifier($0)] ?? "", $0.node.type) }
        // (the passes of the plate of each variable that is on one plate: its elements are named one by one)
        for node in ordered {
            let own = plates(of: node)
            guard own.count == 1, node.elementIndex == nil, let name = names[ObjectIdentifier(node)] else { continue }
            script.elementRanges[name] = (max(own[0].lowerRange, 1), size(of: own[0]), own[0].index)
            let dimension = (node.node as? PaletteVariable)?.dimension ?? 0
            if ModelRevGenerator.treeTypes.contains(node.node.type), dimension == 0, node.nodeType == .randomVariable, node.observedValue == nil {
                script.treeVectors.append((name, max(own[0].lowerRange, 1), size(of: own[0])))
            }
        }
        return script
    }

    // MARK: - The TensorPhylo plugin

    /// The distributions that are in the TensorPhylo plugin of RevBayes and not in RevBayes itself
    /// (one distribution, by its three names).
    static let tensorPhyloDistributions = ["dnGLHBDSP", "dnGeneralizedLineageHeterogeneousBirthDeathProcess",
                                           "dnTimeHeterogeneousLineageHeterogeneousBirthDeathSamplingProcess"]

    /// The name of the file of the plugin.
    static let tensorPhyloFileName = "libTensorPhylo.dylib"

    /// The folder of the application that the plugin is in, if it is there.
    static var tensorPhyloFolder: URL? {
        guard let folder = Bundle.main.privateFrameworksURL,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(tensorPhyloFileName).path) else { return nil }
        return folder
    }

    /// Whether any of the lines uses a distribution of the plugin.
    static func usesTensorPhylo(_ lines: [String]) -> Bool {
        return lines.contains { line in
            tensorPhyloDistributions.contains { name in
                guard let found = line.range(of: name + "(") else { return false }
                // (not the end of a longer name)
                guard found.lowerBound > line.startIndex else { return true }
                let before = line[line.index(before: found.lowerBound)]
                return !(before.isLetter || before.isNumber || before == "_")
            }
        }
    }

    /// The lines that load the plugin: the one that comes with the application or, if that is not
    /// there, one the user has put where RevBayes looks by default (.plugins in the home folder).
    static var tensorPhyloLines: [String] {
        let comment = "# The TensorPhylo plugin, which has the distribution dnGLHBDSP"
        if let folder = tensorPhyloFolder {
            return [comment, "loadPlugin(\"TensorPhylo\", \(quoted(folder.path)))"]
        }
        return [comment, "loadPlugin(\"TensorPhylo\")"]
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
        // (a value kept as Rev text depends on the variables the text mentions)
        var list = node.distributionParameters.flatMap { value -> [ModelNode] in
            if let parent = value as? ModelNode { return [parent] }
            return (value as? RevLiteral)?.nodes ?? []
        }
        // (and a distribution that is moved by other variables depends on them)
        for other in node.distributionTransform?.nodes ?? [] where other !== node && !list.contains(other) { list.append(other) }
        // (and so does what the variable is when its condition does not hold)
        for other in node.alternative?.nodes ?? [] where other !== node && !list.contains(other) { list.append(other) }
        // (and what a variable made by lines of Rev is made from)
        for other in node.revBlock?.nodes ?? [] where other !== node && !list.contains(other) { list.append(other) }
        // One element given a value of its own (x[4][3]) comes after the
        // variable that gives all the elements theirs (x, on a plate), so
        // that it is the element's own value that stands.
        if let name = node.parameterName, let bracket = name.firstIndex(of: "["),
           name.range(of: "(\\[[0-9]+\\])+$", options: .regularExpression) != nil {
            let base = String(name[..<bracket])
            // (unless the loop goes on from the element: x[i] from x[i-1], from 2 on)
            // (or the loop numbers its elements by a formula, from the one after this on: x[i + 1])
            if let whole = model.nodes.first(where: { $0.parameterName == base }), whole !== node, !list.contains(whole),
               (plates(of: whole).last?.lowerRange ?? 1) <= 1, whole.elementIndex == nil {
                list.append(whole)
            }
        }
        return list
    }

    /// The nodes in the order they are written, in groups. A group is one variable, as a rule. It is
    /// several where variables on one plate go on from one another (a[i] from b[i], and b[i + 1]
    /// from a[i]): those are written together, in one loop.
    private var groups: [[ModelNode]] = []

    /// Parents before children.
    private func nodesInDependencyOrder() -> [ModelNode] {
        // strongly connected components, each after those it depends on (Tarjan)
        var number: [ObjectIdentifier: Int] = [:]
        var low: [ObjectIdentifier: Int] = [:]
        var onStack = Set<ObjectIdentifier>()
        var stack: [ModelNode] = []
        var counter = 0
        var found: [[ModelNode]] = []
        func visit(_ node: ModelNode) {
            let id = ObjectIdentifier(node)
            number[id] = counter
            low[id] = counter
            counter += 1
            stack.append(node)
            onStack.insert(id)
            for parent in parents(of: node) where parent !== node && model.nodes.contains(parent) {
                let other = ObjectIdentifier(parent)
                if number[other] == nil {
                    visit(parent)
                    low[id] = min(low[id]!, low[other]!)
                } else if onStack.contains(other) {
                    low[id] = min(low[id]!, number[other]!)
                }
            }
            if low[id] == number[id] {
                var members: [ModelNode] = []
                while let last = stack.popLast() {
                    onStack.remove(ObjectIdentifier(last))
                    members.append(last)
                    if last === node { break }
                }
                found.append(members)
            }
        }
        for node in model.nodes where number[ObjectIdentifier(node)] == nil {
            visit(node)
        }
        groups = found.map { members in
            guard members.count > 1 else { return members }
            // Variables that depend on one another: on one plate, where each pass goes on from the
            // one before, they are written in one loop. Within a pass, what a variable is given as
            // it stands (not as text that names an element) comes before it.
            let position = { (node: ModelNode) in self.model.nodes.firstIndex(of: node) ?? 0 }
            var left = members.sorted { position($0) < position($1) }
            let shared = plates(of: left[0])
            let onOnePlate = !shared.isEmpty && left.allSatisfy { node in
                let own = plates(of: node)
                return own.count == shared.count && zip(own, shared).allSatisfy { $0 === $1 }
            }
            var inOrder: [ModelNode] = []
            while onOnePlate, let next = left.first(where: { node in
                !node.distributionParameters.contains { value in
                    guard let parent = value as? ModelNode, parent !== node else { return false }
                    return left.contains { $0 === parent }
                }
            }) {
                inOrder.append(next)
                left.removeAll { $0 === next }
            }
            if !left.isEmpty {
                problems.append("\(left[0].descriptiveName): the model has a cycle through this variable.")
                return inOrder + left
            }
            return inOrder
        }
        return groups.flatMap { $0 }
    }

    /// Set while variables that go on from one another are written, each without the loop around it.
    private var writingTogether = false
    private var afterTogether: [String] = []

    /// Variables on one plate that go on from one another, in one loop.
    private func declaration(together members: [ModelNode]) -> [String] {
        let plates = self.plates(of: members[0])
        writingTogether = true
        afterTogether = []
        var lines: [String] = []
        for node in members {
            lines.append(contentsOf: declaration(of: node))
        }
        writingTogether = false
        guard !lines.isEmpty else { return [] }
        for plate in plates.reversed() {
            lines = ["for (\(plate.index) in \(max(plate.lowerRange, 1)):\(size(of: plate))) {"] + lines.map { "    " + $0 } + ["}"]
        }
        return lines + afterTogether + [""]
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

    /// "(a + b)" as "a + b", if the brackets at its ends are a pair.
    static func withoutOuterBrackets(_ text: String) -> String {
        guard text.hasPrefix("("), text.hasSuffix(")") else { return text }
        var depth = 0
        for (offset, character) in text.enumerated() {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if depth == 0 && offset < text.count - 1 { return text }
        }
        return String(text.dropFirst().dropLast())
    }

    /// How `node` is referred to from a statement inside `plates`: with an
    /// index for every plate they share, and as a whole container otherwise.
    private func reference(to node: ModelNode, from plates: [Loop]) -> String {
        var text = names[ObjectIdentifier(node)] ?? "?"
        if let formula = node.elementIndex {
            // numbered by a formula of the indices of its plates: one vector, filled from all of them
            let own = self.plates(of: node)
            guard own.allSatisfy({ plate in plates.contains { $0 === plate } }) else { return text }
            var position = formula
            for (level, plate) in own.enumerated() {
                position = position.replacingOccurrences(of: "@index\(level + 1)@", with: plate.index)
            }
            return "\(text)[\(ModelRevGenerator.withoutOuterBrackets(position))]"
        }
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
        return model.matrix(named: matrix.matrixName) ?? matrix
    }

    /// The sizes of the plates that have fewer passes than they were made with, because some of
    /// the alignments of their passes no longer arrive at the model.
    private var shrunkPlates: [ObjectIdentifier: Int] = [:]

    /// Which of the alignments a variable was made with, one for each pass of its plate, arrive at
    /// the model now. Nil if all of them do, or none (other data then stand in for them, or
    /// nothing is connected), or the parts are cut down or put together from several.
    private func arriving(_ expression: DataExpression) -> [Bool]? {
        guard expression.isEachPart, !expression.matrices.isEmpty, !model.dataMatrices.isEmpty,
              expression.partModifiers.isEmpty, expression.partTemplates.isEmpty else { return nil }
        let flags = expression.matrices.map { model.matrix(named: $0.matrixName) != nil }
        return flags.contains(true) && flags.contains(false) ? flags : nil
    }

    /// The matrices the data a variable is observed to be is made from, in the
    /// order the way of making it names them: those it was read with, and for
    /// any that were not connected then, the matrix the variable is clamped
    /// to and the others connected to the model, in order.
    private func observedMatrices(of node: ModelNode) -> [DataMatrix] {
        guard let expression = node.observedDataExpression else { return [] }
        if expression.isEachPart {
            // one for each pass of the plate: those it was read with, or those connected now, in order
            let distinct = expression.matrices.isEmpty ? model.dataMatrices : expression.matrices.map { current($0) }
            // (an alignment that no longer arrives is left out: the model is of those that do)
            let flags = arriving(expression)
            if expression.partIndices.isEmpty { return distinct.indices.filter { flags?[$0] ?? true }.map { distinct[$0] } }
            // (several parts can be of one matrix)
            guard expression.partIndices.allSatisfy({ $0 < distinct.count }) else { return [] }
            return expression.partIndices.filter { flags?[$0] ?? true }.map { distinct[$0] }
        }
        var list = expression.matrices.map { current($0) }
        let clamped = ((node.observedValue as? TypeBundle)?.value as? DataMatrix).map { current($0) }
        var spare = ([clamped].compactMap { $0 } + model.dataMatrices).filter { candidate in !list.contains { $0 === candidate } }
        while list.count < expression.matrixCount, !spare.isEmpty {
            let next = spare.removeFirst()
            if !list.contains(where: { $0 === next }) { list.append(next) }
        }
        return list
    }

    /// The Rev names of vectors of matrices, one matrix for each part of a
    /// partitioned analysis, by the names of the matrices in them; and the
    /// lines that put them together.
    /// The Rev name of the taxa read from a Read Taxa tool's table, and whether there is one.
    static let taxaTableName = "taxa_read"

    /// The moves that are written after the whole model.
    private var movesAfterModel: [String] = []

    /// Whether the options of a move give it a variable by name (origin=origin_time), not just numbers and words.
    static func namesAVariable(_ options: String) -> Bool {
        for option in options.components(separatedBy: ",") {
            let parts = option.components(separatedBy: "=")
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard let first = value.unicodeScalars.first, CharacterSet.letters.contains(first) || first == "_" else { continue }
            if ["TRUE", "FALSE", "true", "false", "NULL"].contains(value) { continue }
            if value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) { return true }
        }
        return false
    }
    private var usesTaxaTable = false

    private var partsVectors: [String: String] = [:]
    private var partsLines: [String] = []

    private func partsVector(for parts: [DataMatrix], modifiers: [[String]] = [], joinedBy expression: DataExpression? = nil) -> String {
        var members = parts.map { dataNames[ObjectIdentifier($0)] ?? "?" }
        // a part that is several matrices put together: concatenate(data_3, data_4)
        if let expression = expression, !expression.partTemplates.isEmpty {
            let names = expression.matrices.map { dataNames[ObjectIdentifier(current($0))] ?? "?" }
            for index in members.indices { if let joined = expression.joinedPart(index, names: names) { members[index] = joined } }
        }
        let key = members.joined(separator: ",") + "|" + modifiers.map { $0.joined() }.joined(separator: ",")
        if let known = partsVectors[key] { return known }
        let name = partsVectors.isEmpty ? "data_parts" : "data_parts_\(partsVectors.count + 1)"
        partsVectors[key] = name
        for (index, member) in members.enumerated() {
            partsLines.append("\(name)[\(index + 1)] <- \(member)")
            // what is done to the part once it is taken: its codon positions, say
            for modifier in (index < modifiers.count ? modifiers[index] : []) {
                partsLines.append("\(name)[\(index + 1)]\(modifier)")
            }
        }
        return name
    }

    /// The matrices the character a tree carries is observed to be made from: those it was read with,
    /// or, if they were not connected then, those connected now, in order.
    private func characterMatrices(of node: ModelNode) -> [DataMatrix] {
        guard let expression = node.observedCharacters else { return [] }
        if expression.matrices.count >= expression.matrixCount { return expression.matrices.map { current($0) } }
        return Array(model.dataMatrices.prefix(expression.matrixCount))
    }

    /// The matrices connected to the model that a text names, as "@data:name@".
    private func namedMatrices(in text: String) -> [DataMatrix] {
        guard text.contains("@data:") else { return [] }
        return model.dataMatrices.filter { text.contains("@data:\($0.matrixName)@") }
    }

    /// The plate over the alignments that a variable is on, if the variable is observed to be
    /// an alignment and more than one is connected: each pass of the plate is then observed
    /// to be the alignment of its number. (A variable whose data is made by a way of its own,
    /// as a script that was read sets it, is observed as that way says.)
    private func alignmentsPlate(of node: ModelNode) -> Plate? {
        guard node.observedDataExpression == nil, (node.observedValue as? TypeBundle)?.value is DataMatrix, model.dataMatrices.count > 1 else { return nil }
        return plates(of: node).compactMap { $0 as? Plate }.last { $0.rangeType == Plate.IteratorRange.numberMatrices.rawValue }
    }

    /// The matrices a variable on a plate is observed to be, one for each pass of the plate; none for any other variable.
    private func matricesOfThePasses(of node: ModelNode) -> [DataMatrix] {
        if alignmentsPlate(of: node) != nil { return model.dataMatrices }
        if let expression = node.observedDataExpression, expression.isEachPart { return observedMatrices(of: node) }
        return []
    }

    private func matrices(usedBy node: ModelNode) -> [DataMatrix] {
        var list: [DataMatrix] = []
        // (a variable on a plate over the alignments is observed to be each of them in turn)
        if alignmentsPlate(of: node) != nil { list.append(contentsOf: model.dataMatrices) }
        // (not the alignment the variable was made with, if that one is among those that no longer arrive)
        let leavesSomeOut = node.observedDataExpression.flatMap { arriving($0) } != nil
        if !leavesSomeOut, let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix, !list.contains(where: { $0 === current(matrix) }) { list.append(current(matrix)) }
        if let matrix = (node.constantValue as? TypeBundle)?.value as? DataMatrix { list.append(current(matrix)) }
        if let matrix = node.startingValue?.value as? DataMatrix, !list.contains(where: { $0 === current(matrix) }) { list.append(current(matrix)) }
        for matrix in observedMatrices(of: node) where !list.contains(where: { $0 === matrix }) { list.append(matrix) }
        // (and every matrix of a part that is several put together)
        if let expression = node.observedDataExpression, !expression.partTemplates.isEmpty {
            for matrix in expression.matrices.map({ current($0) }) where !list.contains(where: { $0 === matrix }) { list.append(matrix) }
        }
        for matrix in characterMatrices(of: node) where !list.contains(where: { $0 === matrix }) { list.append(matrix) }
        for case let pair as MatrixTaxaPair in node.distributionParameters {
            if let matrix = model.matrix(named: pair.matrixName) {
                list.append(matrix)
            } else if !model.usesOwnTaxa {
                // (a model with taxa of its own takes those in place of the alignment's)
                problems.append("\(node.descriptiveName): the alignment \(pair.matrixName) is no longer connected to the model.")
            }
        }
        // something worked out from one of several matrices, which the text names
        for case let literal as RevLiteral in node.distributionParameters {
            for matrix in namedMatrices(in: literal.text) where !list.contains(where: { $0 === matrix }) { list.append(matrix) }
        }
        // something worked out from the data, kept as Rev text
        if node.distributionParameters.contains(where: { ($0 as? RevLiteral)?.usesData == true }), let matrix = onlyMatrix,
           !list.contains(where: { $0 === matrix }) {
            list.append(matrix)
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

    // MARK: - Trees that are read

    /// The taxa a tree variable has by the data, if it has them by the data: those of the
    /// alignments the model is given (of all of them, if the taxa are written out by name or the
    /// alignments are brought together; or else of the alignment the variable takes its taxa
    /// from). Nil if the model has no alignment, the taxa are taken from a tree or a table, or
    /// the alignments are brought to the taxa of a tree.
    ///
    /// (Taxa written out by name do not hold a tree to them: RevBayes gives a variable the taxa
    /// of the tree it is set to, whatever taxa its distribution was given.)
    private func statedTaxa(of node: ModelNode) -> [String]? {
        guard let distribution = node.distribution, model.matchesTaxaToTree < 1, !usesTaxaTable, !model.usesOwnTaxa, !model.dataMatrices.isEmpty else { return nil }
        var seen = Set<String>()
        let ofAll = model.dataMatrices.flatMap { $0.taxonNames }.filter { seen.insert($0).inserted }
        if namedTaxa(of: node) != nil { return ofAll }
        for (index, parameter) in distribution.parameters.enumerated() where ModelRevGenerator.isTaxa(parameter) && !parameter.isOptional {
            let value: Any? = index < node.distributionParameters.count ? node.distributionParameters[index] : nil
            if value is RevLiteral || value is ModelNode || value is String { return nil }
            if model.unitesTaxa, model.dataMatrices.count > 1 { return ofAll }
            if let pair = value as? MatrixTaxaPair { return model.matrix(named: pair.matrixName)?.taxonNames }
            return onlyMatrix?.taxonNames
        }
        return nil
    }

    /// The root age a tree starts with, if its distribution takes one (rootAge) from a constant
    /// or from a variable that is given a value to start from.
    private func startingRootAge(of node: ModelNode) -> Double? {
        guard let distribution = node.distribution, let index = distribution.parameters.firstIndex(where: { $0.name == "rootAge" }),
              index < node.distributionParameters.count else { return nil }
        let value: Any? = node.distributionParameters[index]
        if let literal = value as? RevLiteral { return Double(literal.text.trimmingCharacters(in: .whitespaces)) }
        guard let parent = value as? ModelNode else { return nil }
        if let start = parent.startingValue, !start.valueString.isEmpty { return Double(start.valueString.trimmingCharacters(in: .whitespaces)) }
        if let bundle = parent.constantValue as? TypeBundle { return Double(bundle.valueString.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// How far the farthest tip of a tree is from its root, by the lengths of the branches. Nil if a branch has no length.
    static func height(of tree: Tree) -> Double? {
        var height: [ObjectIdentifier: Double] = [ObjectIdentifier(tree.root): 0]
        for node in tree.tSequence.reversed() where node !== tree.root {      // ancestors before descendants
            guard node.branchLength.isFinite, node.branchLength >= 0, let above = node.ancestor.flatMap({ height[ObjectIdentifier($0)] }) else { return nil }
            height[ObjectIdentifier(node)] = above + node.branchLength
        }
        return height.values.max()
    }

    /// The taxa of a variable, if they are written out by name, for the variable or for a constant it takes them from.
    private func namedTaxa(of node: ModelNode) -> [String]? {
        guard let distribution = node.distribution else { return nil }
        for (index, parameter) in distribution.parameters.enumerated() where ModelRevGenerator.isTaxa(parameter) && !parameter.isOptional {
            let value: Any? = index < node.distributionParameters.count ? node.distributionParameters[index] : nil
            var text: String? = (value as? RevLiteral)?.text
            if let parent = value as? ModelNode, let bundle = parent.constantValue as? TypeBundle { text = bundle.valueString }
            if let text = text {
                let names = ModelRevGenerator.taxaNamed(in: text)
                return names.isEmpty ? nil : names
            }
        }
        return nil
    }

    /// The choice, in the menu of the taxa of a variable, of the taxa of all the alignments together.
    static let allAlignmentsTitle = "All Alignments"

    /// The taxa of all the alignments together, each once, in the order they are met.
    static func taxaOfAll(_ matrices: [DataMatrix]) -> [String] {
        var seen = Set<String>()
        return matrices.flatMap { $0.taxonNames }.filter { seen.insert($0).inserted }
    }

    /// Taxa written out one by one, as Rev makes them: v(taxon("A"), taxon("B")).
    static func taxaText(_ names: [String]) -> String {
        return "v(" + names.map { "taxon(\(quoted($0)))" }.joined(separator: ", ") + ")"
    }

    /// The names of taxa that a text makes one by one: v(taxon("A"), taxon("B")). Empty if the text is not only that.
    static func taxaNamed(in text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("v("), trimmed.hasSuffix(")"), let made = try? NSRegularExpression(pattern: "taxon\\(\\s*(?:taxonName\\s*=\\s*)?\"([^\"]*)\"\\s*\\)") else { return [] }
        let whole = NSRange(trimmed.startIndex..., in: trimmed)
        let found = made.matches(in: trimmed, range: whole)
        // (nothing besides the taxa, the commas between them and the v( ) around them)
        let rest = made.stringByReplacingMatches(in: trimmed, range: whole, withTemplate: "").dropFirst(2).dropLast()
        guard rest.allSatisfy({ $0 == "," || $0.isWhitespace }) else { return [] }
        return found.compactMap { Range($0.range(at: 1), in: trimmed).map { String(trimmed[$0]) } }
    }

    /// Names in a sentence: A, B and C.
    static func listed(_ names: [String]) -> String {
        return names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// How RevBayes is to read a tree for a variable: with a clock, for a
    /// tree whose branches are measured in time, or without.
    private func treeKind(for node: ModelNode) -> String {
        return node.node.type == "TimeTree" ? "clock" : "non-clock"
    }

    private func treeKey(_ number: Int, for node: ModelNode) -> String {
        return "\(number) \(treeKind(for: node))"
    }

    /// The Rev name of the tree a value stands for, as it is read for a variable.
    /// The name the script reads the trees a variable is observed to be under, by the variable.
    private var treeSetNames: [ObjectIdentifier: String] = [:]
    /// For a variable whose elements each have trees of their own: how the trees of an element are read, in its pass (with @index@ for the index of the plate).
    private var treeSetReaders: [ObjectIdentifier: String] = [:]

    private func treeName(_ bundle: TypeBundle?, for node: ModelNode) -> String? {
        guard let number = bundle?.inputTreeNumber else { return nil }
        return treeNames[treeKey(number, for: node)]
    }

    /// The names of the alignments a variable is observed to be: one, or one for each pass of
    /// its plate. Empty if it is observed to be something made of them, or to be nothing.
    private func observedAlignmentNames(of node: ModelNode) -> [String] {
        guard let observed = node.observedValue as? TypeBundle, observed.value is DataMatrix else { return [] }
        if let expression = node.observedDataExpression {
            return expression.isEachPart ? observedMatrices(of: node).map { $0.matrixName } : []
        }
        if alignmentsPlate(of: node) != nil { return model.dataMatrices.map { $0.matrixName } }
        return (observed.value as? DataMatrix).map { [current($0).matrixName] } ?? []
    }

    /// The states of the data a variable is observed to be, in the order RevBayes has them
    /// (A, C, G, T for nucleotides): the Stochastic Mapping Tool gives each its own color.
    /// Empty if the variable has no data or the states are not known.
    private func observedStates(of node: ModelNode) -> [String] {
        guard let observed = node.observedValue as? TypeBundle, let clamped = observed.value as? DataMatrix else { return [] }
        var matrices = node.observedDataExpression != nil ? observedMatrices(of: node) : []
        if matrices.isEmpty { matrices = alignmentsPlate(of: node) != nil ? model.dataMatrices : [current(clamped)] }
        return SampledHistories.states(of: matrices)
    }

    // MARK: - Statements

    private func declaration(of node: ModelNode) -> [String] {

        let plates = self.plates(of: node)
        let target = reference(to: node, from: plates)
        var statements: [String] = []
        var characterClamp: String?
        var afterLoops: [String] = []
        // a variable filled element by element in loops: the lines that make it, as they are written
        if let block = node.revBlock { return block.lines }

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
            if distribution.isAlias {
                // another name for a variable
                if let operand = arguments.first.map({ String($0[$0.index(after: $0.firstIndex(of: "=") ?? $0.startIndex)...]) }) {
                    statements.append("\(target) := \(operand)")
                }
            } else if let method = distribution.methodName {
                // a method of a variable: the variable first, then what the method is given
                let operands = arguments.map { String($0[$0.index(after: $0.firstIndex(of: "=") ?? $0.startIndex)...]) }
                if let base = operands.first {
                    statements.append("\(target) := \(base).\(method)(\(operands.dropFirst().joined(separator: ", ")))")
                }
            } else if let symbol = distribution.operatorSymbol {
                // an operator is written between its operands, which are given without their names
                let operands = arguments.map { String($0[$0.index(after: $0.firstIndex(of: "=") ?? $0.startIndex)...]) }
                if operands.count == distribution.parameters.count, symbol == "[]", operands.count == 2 {
                    statements.append("\(target) := \(operands[0])[\(operands[1])]")
                } else if operands.count == distribution.parameters.count {
                    statements.append(operands.count == 1 ? "\(target) := \(symbol)\(operands[0])" : "\(target) := \(operands[0]) \(symbol) \(operands[1])")
                }
            } else {
            let written = arguments.map { $0.hasPrefix("=") ? String($0.dropFirst()) : $0 }
            var drawn = "\(distribution.revName)(\(written.joined(separator: ", ")))"
            if isRandom, let transform = node.distributionTransform {
                // the distribution, moved or scaled by other variables: age - dnExponential(1.0)
                drawn = transform.text.replacingOccurrences(of: "@dist@", with: drawn)
                for (level, plate) in plates.enumerated() { drawn = drawn.replacingOccurrences(of: "@index\(level + 1)@", with: plate.index) }
                drawn = drawn.replacingOccurrences(of: RevLiteral.platePlaceholder, with: plates.last?.index ?? "1")
            }
            statements.append("\(target) \(isRandom ? "~" : ":=") \(drawn)")
            }

            // a function that holds under a condition, with what the variable is otherwise
            if !isRandom, let alternative = node.alternative, statements.count == 1 {
                let index = plates.last?.index ?? "i"
                let condition = alternative.condition.replacingOccurrences(of: RevLiteral.platePlaceholder, with: index)
                let otherwise = alternative.otherwise.replacingOccurrences(of: RevLiteral.platePlaceholder, with: index)
                statements = ["if ( \(condition) ) {", "    " + statements[0], "} else {", "    \(target) := \(otherwise)", "}"]
            }

            if isRandom, ModelRevGenerator.isCharacterData(node) {
                script.dataVariables.append(names[ObjectIdentifier(node)] ?? target)
            }
            let isFixedHistory = ModelRevScript.fixedHistoryDistributions.contains(distribution.revName)
            if isRandom, isFixedHistory || ModelRevScript.historyDistributions.contains(distribution.revName) {
                let tree = arguments.first { $0.hasPrefix("tree=") }.map { String($0.dropFirst(5)) } ?? ""
                script.historyVariables.append((names[ObjectIdentifier(node)] ?? target, tree, observedAlignmentNames(of: node), plates.count, isFixedHistory, observedStates(of: node)))
            }
            if isRandom, !ignoreObservations, let expression = node.observedCharacters {
                // the character the tree carries, observed at its tips
                let used = characterMatrices(of: node)
                if used.count >= expression.matrixCount, expression.matrixCount > 0 {
                    var text = expression.template
                    for index in 0..<expression.matrixCount {
                        text = text.replacingOccurrences(of: "@\(index)@", with: dataNames[ObjectIdentifier(used[index])] ?? "?")
                    }
                    characterClamp = "\(target).clampCharData(\(text))"
                } else {
                    problems.append("\(node.descriptiveName): its character is observed to be \(expression.summary). Connect the data to the Model Tool.")
                }
            }
            if isRandom, !setsAsideObservation(of: node) {
                if let observed = node.observedValue as? TypeBundle {
                    if let expression = node.observedDataExpression, expression.isEachPart, observed.value is DataMatrix, plates.isEmpty,
                       expression.partModifiers.count == 1, let part = observedMatrices(of: node).first {
                        // one variable, observed to be a matrix that is cut down in place before it is used
                        let vector = partsVector(for: [part], modifiers: expression.partModifiers)
                        statements.append("\(target).clamp(\(vector)[1])")
                    } else if let expression = node.observedDataExpression, expression.isEachPart, observed.value is DataMatrix {
                        // each element of the variable is observed to be the matrix of its part
                        let parts = observedMatrices(of: node)
                        if let plate = plates.last, parts.count == size(of: plate), !parts.isEmpty {
                            let vector = partsVector(for: parts, modifiers: expression.partModifiers, joinedBy: expression)
                            statements.append("\(target).clamp(\(vector)[\(plate.index)])")
                        } else {
                            let wanted = plates.last.map { size(of: $0) } ?? 0
                            problems.append("\(node.descriptiveName): it is observed to be one matrix for each of its \(wanted) parts, but \(parts.count) \(parts.count == 1 ? "matrix is" : "matrices are") connected to the Model Tool.")
                        }
                    } else if let expression = node.observedDataExpression, observed.value is DataMatrix {
                        // data made from what was read: the matrices are named where the way of making it says
                        let used = observedMatrices(of: node)
                        if used.count >= expression.matrixCount {
                            var text = expression.template
                            for index in 0..<expression.matrixCount {
                                text = text.replacingOccurrences(of: "@\(index)@", with: dataNames[ObjectIdentifier(used[index])] ?? "?")
                            }
                            statements.append("\(target).clamp(\(text))")
                        } else {
                            problems.append("\(node.descriptiveName): it is observed to be \(expression.summary), which takes \(expression.matrixCount) matrices. Connect them to the Model Tool.")
                        }
                    } else if observed.value is DataMatrix, let plate = alignmentsPlate(of: node) {
                        // on a plate over the alignments: each pass is observed to be the alignment of its number
                        let lower = max(plate.lowerRange, 1)
                        let index = lower == 1 ? plate.index : "(\(plate.index) - \(lower - 1))"
                        statements.append("\(target).clamp(\(partsVector(for: model.dataMatrices))[\(index)])")
                    } else if let matrix = observed.value as? DataMatrix, let dataName = dataNames[ObjectIdentifier(current(matrix))] {
                        statements.append("\(target).clamp(\(dataName))")
                    } else if observed.inputTreeNumbersByElement != nil {
                        // (trees that are not there have been reported already; the first pass of the plate reads the first file)
                        if let name = treeSetNames[ObjectIdentifier(node)], let reader = treeSetReaders[ObjectIdentifier(node)], let plate = plates.last {
                            let lower = max(plate.lowerRange, 1)
                            let index = lower == 1 ? plate.index : "(\(plate.index) - \(lower - 1))"
                            statements.append("\(name) = \(reader.replacingOccurrences(of: "@index@", with: index))")
                            statements.append("\(target).clamp(\(name))")
                        }
                    } else if observed.inputTreeNumbers != nil {
                        // (trees that are not there have been reported already)
                        if let name = treeSetNames[ObjectIdentifier(node)] { statements.append("\(target).clamp(\(name))") }
                    } else if observed.inputTreeNumber != nil {
                        // (a tree that is not there has been reported already)
                        if let treeName = treeName(observed, for: node) { statements.append("\(target).clamp(\(treeName))") }
                    } else {
                        // (numbers, one for each pass of the plate, are taken by its index)
                        statements.append("\(target).clamp(\(observed.valueString.replacingOccurrences(of: RevLiteral.platePlaceholder, with: plates.last?.index ?? "1")))")
                    }
                    // A variable that is observed at the tips and has histories along the branches that are
                    // sampled (data augmentation) keeps the moves the script gave it for those histories.
                    // (on a plate, each element has the moves: the alignment of each word, under dnPhyloTKF91)
                    if includeMoves || includePreferredMoves, let kept = node.preferredMoves {
                        for move in kept {
                            let text = "moves.append( \(move.revName)(\(target), weight=\(ModelRevGenerator.number(move.weight))\(move.options.isEmpty ? "" : ", " + move.options)) )"
                            if plates.isEmpty && ModelRevGenerator.namesAVariable(move.options) { movesAfterModel.append(text) } else { statements.append(text) }
                        }
                    }
                } else {
                    // the value the chain starts from, if the model gives one
                    if let start = node.startingValue {
                        if start.inputTreeNumber != nil, !node.startingTreeSteps.isEmpty {
                            // the tree is made ready first, as the script that was read does it
                            let kind = node.startingTreeSteps[0].contains("@tree:non-clock@") ? "non-clock" : "clock"
                            if let number = start.inputTreeNumber, let treeName = treeNames["\(number) \(kind)"] {
                                let file = ModelRevGenerator.quoted(dataDirectory.appendingPathComponent("start_\(target).tre").path)
                                for step in node.startingTreeSteps {
                                    statements.append(step.replacingOccurrences(of: "@tree:\(kind)@", with: treeName).replacingOccurrences(of: "@target@", with: target)
                                        .replacingOccurrences(of: "@file@", with: file))
                                }
                            }
                        } else if start.inputTreeNumber != nil {
                            if let treeName = treeName(start, for: node) {
                                // The tree the chain starts from has the taxa of the data. A tree with all of them
                                // and others besides is taken without the others; a tree that lacks one cannot be used.
                                var startTree: Tree? = nil
                                if let number = start.inputTreeNumber, number >= 1, number <= model.inputTrees.count { startTree = model.inputTrees[number - 1] }
                                var isPruned = false
                                if let tree = startTree, plates.isEmpty, let stated = statedTaxa(of: node) {
                                    let inTree = Set(tree.taxonNames.map(TreeFileReader.plainName)), inModel = Set(stated.map(TreeFileReader.plainName))
                                    let lacking = stated.filter { !inTree.contains(TreeFileReader.plainName($0)) }
                                    let extra = tree.taxonNames.filter { !inModel.contains(TreeFileReader.plainName($0)) }
                                    if !lacking.isEmpty {
                                        problems.append("\(node.descriptiveName): the tree it starts from lacks \(ModelRevGenerator.listed(lacking)), which the data \(lacking.count == 1 ? "has" : "have"). A starting tree must have every taxon of the alignments.")
                                    } else if !extra.isEmpty, let pruned = tree.pruned(to: inModel) {
                                        startTree = pruned
                                        isPruned = true
                                        script.prunedStartingTrees.append((target, extra))
                                        script.startingTreeNotes.append("The tree that \(target) starts from has \(extra.count == 1 ? "a taxon" : "\(extra.count) taxa") that no alignment has: \(ModelRevGenerator.listed(extra)). The chain starts from the tree without \(extra.count == 1 ? "it" : "them").")
                                    }
                                }
                                // A tree that the model takes as rooted is not started from a tree without a root.
                                if let tree = startTree, !tree.isRooted,
                                   node.node.type == "TimeTree" || (node.distribution.map { isRooted(node, $0) } ?? false) {
                                    script.startingTreeNotes.append("The model takes \(target) as a rooted tree, and the tree it starts from has no root. Put a Root Tool before the Statistical Model Tool to root the tree.")
                                }
                                // A tree with a root age starts from a tree of that age, or RevBayes finds no state to start from.
                                if let tree = startTree, let age = startingRootAge(of: node), let height = ModelRevGenerator.height(of: tree), height > 0,
                                   abs(height - age) > 1e-6 * max(height, age) {
                                    script.startingTreeNotes.append("The tree that \(target) starts from is \(ModelRevGenerator.number(height)) from its root to its farthest tip, and the root age of the model starts at \(ModelRevGenerator.number(age)). RevBayes cannot start from a tree whose age is not the root age: the analysis stops with \u{201C}Unable to find a starting state\u{201D}. Give the tree branch lengths that put its farthest tip \(ModelRevGenerator.number(age)) from the root, or start the root age at \(ModelRevGenerator.number(height)), or take the starting tree away from the model.")
                                }
                                // A tree with branch lengths cannot start from a tree that has none, or has a
                                // branch of length zero or less: such a tree is given lengths first.
                                if treeKind(for: node) == "non-clock", node.distribution?.revName != "dnUniformTopology", plates.isEmpty,
                                   let tree = startTree, let mended = tree.newickWithStartingLengths {
                                    let startName = "start_\(target)"
                                    let url = dataDirectory.appendingPathComponent("\(startName).tre")
                                    script.treeFiles.append((mended.newick, url))
                                    statements.append("\(startName) <- readBranchLengthTrees(\(ModelRevGenerator.quoted(url.path)))[1]")
                                    statements.append("\(target).setValue(\(startName))")
                                    let all = mended.mended == tree.tSequence.filter({ $0.ancestor != nil }).count
                                    script.startingTreeNotes.append(all
                                        ? "The tree that \(target) starts from has no branch lengths. Every branch is given a length of \(ModelRevGenerator.number(mended.length)) to start from."
                                        : "The tree that \(target) starts from has \(mended.mended == 1 ? "a branch" : "\(mended.mended) branches") with no length, or a length of zero or less. \(mended.mended == 1 ? "It is" : "They are") given a length of \(ModelRevGenerator.number(mended.length)) to start from.")
                                } else if isPruned, let tree = startTree {
                                    let startName = "start_\(target)"
                                    let url = dataDirectory.appendingPathComponent("\(startName).tre")
                                    script.treeFiles.append((tree.newick, url))
                                    statements.append("\(startName) <- \(treeKind(for: node) == "clock" ? "readTrees" : "readBranchLengthTrees")(\(ModelRevGenerator.quoted(url.path)))[1]")
                                    statements.append("\(target).setValue(\(startName))")
                                } else {
                                    statements.append("\(target).setValue(\(treeName))")
                                }
                            }
                        } else if let matrix = start.value as? DataMatrix {
                            if let dataName = dataNames[ObjectIdentifier(current(matrix))] { statements.append("\(target).setValue(\(dataName))") }
                        } else if !start.valueString.isEmpty {
                            // (worked out from an element of another variable on the plate: by the index of its loop)
                            var text = start.valueString.replacingOccurrences(of: RevLiteral.platePlaceholder, with: plates.last?.index ?? "1")
                            if text.contains(ModelRevGenerator.partPlaceholder) {
                                // worked out from the alignment of each part: one alignment for each pass of the plate
                                let parts = model.dataMatrices
                                if let plate = plates.last, parts.count == size(of: plate), !parts.isEmpty {
                                    text = text.replacingOccurrences(of: ModelRevGenerator.partPlaceholder, with: "\(partsVector(for: parts))[\(plate.index)]")
                                } else {
                                    problems.append("\(node.descriptiveName): its starting value is worked out from the alignment of each part, but the alignments connected to the Model Tool are not one for each pass of its plate.")
                                }
                            }
                            statements.append("\(target).setValue(\(text))")
                        }
                    }
                    let name = names[ObjectIdentifier(node)] ?? target
                    let defaults = ModelRevGenerator.defaultMoves(for: node)
                    script.sampledVariables.append(SampledVariable(name: name, type: node.node.type,
                                                                   dimension: (node.node as? PaletteVariable)?.dimension ?? 0,
                                                                   defaultMoves: defaults))
                    if includeMoves || (includePreferredMoves && node.preferredMoves != nil) {
                        let proposed = includeMoves ? (chosenMoves?[name] ?? defaults) : defaults
                        if proposed.isEmpty {
                            script.variablesWithoutMoves.append(name)
                        }
                        func line(_ move: MoveChoice, on variable: String) -> String {
                            return "moves.append( \(move.revName)(\(variable), weight=\(ModelRevGenerator.number(move.weight))\(move.options.isEmpty ? "" : ", " + move.options)) )"
                        }
                        // a move that is told of another variable (the origin, the rates of the branches) comes
                        // after the whole model, where that variable is sure to be defined
                        let late = proposed.filter { plates.isEmpty && ModelRevGenerator.namesAVariable($0.options) }
                        movesAfterModel.append(contentsOf: late.map { line($0, on: target) })
                        statements.append(contentsOf: proposed.filter { (!$0.onWhole || plates.isEmpty) && !(plates.isEmpty && ModelRevGenerator.namesAVariable($0.options)) }
                            .map { line($0, on: target) })
                        // moves on all the elements of a variable on a plate together come after its loop
                        afterLoops = proposed.filter { $0.onWhole && !plates.isEmpty }.map { line($0, on: name) }
                    }
                }
            }

        default:
            problems.append("\(node.descriptiveName): the kind of variable is unknown.")
            return []
        }

        // wrap in the loops of the plates, innermost last
        if let line = characterClamp { statements.append(line) }
        if writingTogether {
            // (the loop is written once, around all the variables that go on from one another)
            afterTogether.append(contentsOf: afterLoops)
            return statements
        }
        var lines = statements
        for plate in plates.reversed() {
            // (counting down where an element is worked out from one with a higher number)
            let down = plate === plates.last && node.alternative?.countsDown == true
            let first = max(plate.lowerRange, 1)
            let range = down ? "\(size(of: plate)):\(first)" : "\(first):\(size(of: plate))"
            lines = ["for (\(plate.index) in \(range)) {"] + lines.map { "    " + $0 } + ["}"]
        }
        return lines + afterLoops + [""]
    }

    /// The alignment a part of the model that names none is about: the one
    /// connected to the Model Tool, if there is just one.
    private var onlyMatrix: DataMatrix? {
        return model.dataMatrices.count == 1 ? model.dataMatrices[0] : nil
    }

    /// How many times a plate is repeated. A plate over the branches of a
    /// tree takes its size from its alignment as that is now.
    private func size(of plate: Loop) -> Int {
        if let size = shrunkPlates[ObjectIdentifier(plate)] { return size }
        guard let plate = plate as? Plate, plate.rangeType == Plate.IteratorRange.numberBranches.rawValue else {
            // a plate over the alignments, the characters or the taxa takes its size from the data as that is now
            if let plate = plate as? Plate, plate.takesSizeFromData {
                if let size = plate.sizeFromData(model.dataMatrices), size >= 1 { return size }
                if plate.rangeType == Plate.IteratorRange.numberTaxa.rawValue, model.usesOwnTaxa, model.ownTaxa.count >= 1 { return model.ownTaxa.count }
                let over = plate.rangeType == Plate.IteratorRange.numberMatrices.rawValue ? "the alignments: connect an alignment to the Model Tool"
                    : "the \(plate.rangeType == Plate.IteratorRange.numberTaxa.rawValue ? "taxa" : "characters") of an alignment: connect one alignment to the Model Tool"
                let reason = "The plate with index \(plate.index) is over \(over) so that their number is known."
                if !problems.contains(reason) { problems.append(reason) }
            }
            return max(plate.upperRange, 1)
        }
        guard let matrix = plate.assignedMatrix.map({ current($0) }) ?? onlyMatrix else {
            // a model that stands by itself: the branches of a tree of its own taxa
            if model.usesOwnTaxa {
                return Tree.numBranches(numLeaves: model.ownTaxa.count, rooted: plate.numBranchesFunc == Plate.NumBrFunction.rooted.rawValue)
            }
            let reason = "The plate with index \(plate.index) is over the branches of a tree: connect an alignment to the Model Tool so that their number is known."
            if !problems.contains(reason) { problems.append(reason) }
            return max(plate.upperRange, 1)
        }
        return Tree.numBranches(numLeaves: matrix.numTaxa, rooted: plate.numBranchesFunc == Plate.NumBrFunction.rooted.rawValue)
    }

    /// Whether a parameter is for the taxa of the tree.
    static func isTaxa(_ parameter: Parameter) -> Bool {
        return parameter.type == "Taxon" && parameter.dimension == 1
    }

    /// Whether a distribution on trees is a fossilized birth-death process, which is
    /// about taxa of different ages.
    static func needsAges(_ distribution: Distribution) -> Bool {
        return distribution.revName.contains("FBD") || distribution.revName.contains("FossilizedBirthDeath")
    }

    /// Whether a parameter is for the outgroup of a tree.
    private static func isOutgroup(_ parameter: Parameter) -> Bool {
        return parameter.name == "outgroup" && parameter.type == "Clade"
    }

    /// The alignment whose taxa a variable's tree is of: the one its taxa
    /// were taken from, or the only one connected.
    private func matrixOfTaxa(of node: ModelNode) -> DataMatrix? {
        for case let pair as MatrixTaxaPair in node.distributionParameters {
            if let matrix = model.matrix(named: pair.matrixName) { return matrix }
        }
        return onlyMatrix
    }

    /// Whether a tree prior is told that its tree is rooted. Such a tree has a
    /// root of its own, and is not given an outgroup.
    private func isRooted(_ node: ModelNode, _ distribution: Distribution) -> Bool {
        guard let index = distribution.parameters.firstIndex(where: { $0.name == "rooted" && $0.type == "Bool" }),
              index < node.distributionParameters.count,
              let flag = (node.distributionParameters[index] as? ModelNode)?.constantValue as? NSNumber else { return false }
        return flag.boolValue
    }

    /// The outgroup of an alignment as Rev writes a group of taxa.
    class func clade(_ taxa: [String]) -> String {
        return "clade(" + taxa.map { quoted($0) }.joined(separator: ", ") + ")"
    }

    /// How many states the characters have in the data a constant is used for: the alignment
    /// a variable that takes the constant is observed to be, or the only one connected.
    private func numberOfStates(for node: ModelNode) -> Int? {
        let observed = model.nodes.filter { user in user.distributionParameters.contains { ($0 as? ModelNode) === node } }
            .compactMap { ($0.observedValue as? TypeBundle)?.value as? DataMatrix }.first.map { current($0) }
        guard let matrix = observed ?? onlyMatrix else { return nil }
        // (as many as the table is read with: one of the tables of a plate has the states of them all)
        if matrix.dataType == .NaturalNumbers { return max(matrix.numberOfCountStates, statesOfCounts[ObjectIdentifier(matrix)] ?? 0) }
        let states = matrix.stateLabels.filter { $0 != "?" && $0 != " " && $0 != "-" }.count
        return states > 0 ? states : nil
    }

    private func constantValue(of node: ModelNode) -> String? {
        if let bundle = node.constantValue as? TypeBundle {
            if let matrix = bundle.value as? DataMatrix {
                return dataNames[ObjectIdentifier(current(matrix))]
            }
            if bundle.inputTreeNumber != nil {
                // (a tree that is not there has been reported already; the name stands in for it)
                return treeName(bundle, for: node) ?? "tree_missing"
            }
            if bundle.valueString.contains(RevLiteral.statesPlaceholder) {
                // the number of states of the data the constant is used for
                guard let states = numberOfStates(for: node) else {
                    problems.append("\(node.descriptiveName): the number of states comes from the data. Connect the data to the Model Tool.")
                    return nil
                }
                return bundle.valueString.replacingOccurrences(of: RevLiteral.statesPlaceholder, with: String(states))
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
            } else if let literal = value as? RevLiteral {
                text = literal.text
                if literal.text.contains(RevLiteral.platePlaceholder) {
                    // the element that goes with each pass of the plate the variable is on
                    text = plates.last.map { literal.text.replacingOccurrences(of: RevLiteral.platePlaceholder, with: $0.index) }
                    if text == nil {
                        problems.append("\(node.descriptiveName): \(parameter.name) is one element for each pass of a plate, but the variable is on no plate.")
                    }
                }
                // the element that goes with each pass of a plate further out: by the index of that plate
                for (level, plate) in plates.enumerated() {
                    text = text?.replacingOccurrences(of: "@index\(level + 1)@", with: plate.index)
                }
                // one of several matrices, which the text names: by the name it is read under
                for matrix in namedMatrices(in: literal.text) {
                    if let dataName = dataNames[ObjectIdentifier(matrix)] {
                        text = text?.replacingOccurrences(of: "@data:\(matrix.matrixName)@", with: dataName)
                    }
                }
                // worked out from the alignment of each part (its taxa): one alignment for each pass of the plate
                if let current = text, current.contains(ModelRevGenerator.partPlaceholder) {
                    let parts = model.dataMatrices
                    if let plate = plates.last, parts.count == size(of: plate), !parts.isEmpty {
                        text = current.replacingOccurrences(of: ModelRevGenerator.partPlaceholder, with: "\(partsVector(for: parts))[\(plate.index)]")
                    } else {
                        text = nil
                        problems.append("\(node.descriptiveName): \(parameter.name) is worked out from the alignment of each part, but the alignments connected to the Model Tool are not one for each pass of its plate.")
                    }
                }
                // the taxa of one of the trees given to the model, by the name the tree is read under
                while let current = text, let found = current.range(of: ModelRevGenerator.treeTaxaPrefix) {
                    let digits = current[found.upperBound...].prefix { $0.isNumber }
                    let whole = ModelRevGenerator.treeTaxaPrefix + digits + "@"
                    if let number = Int(digits), let treeName = treeNames[treeKey(number, for: node)] {
                        text = current.replacingOccurrences(of: whole, with: "\(treeName).taxa()")
                    } else {
                        text = nil
                        problems.append("\(node.descriptiveName): \(parameter.name) uses the taxa of a tree that is no longer connected to the Model Tool.")
                    }
                }
                if text?.contains("@data:") == true {
                    text = nil
                    problems.append("\(node.descriptiveName): \(parameter.name) is worked out from data that is no longer connected to the Model Tool.")
                }
                if literal.usesData {
                    // the data connected to the Model Tool, by the name it is read under
                    if let matrix = matrixOfTaxa(of: node), let dataName = dataNames[ObjectIdentifier(matrix)] {
                        text = literal.text.replacingOccurrences(of: RevLiteral.dataPlaceholder, with: dataName)
                    } else {
                        text = nil
                        problems.append("\(node.descriptiveName): \(parameter.name) is worked out from the data. Connect the data to the Model Tool.")
                    }
                }
            } else if let pair = value as? MatrixTaxaPair {
                if let matrix = model.matrix(named: pair.matrixName), let dataName = dataNames[ObjectIdentifier(matrix)] {
                    text = "taxa_" + dataName.dropFirst("data_".count)
                } else if model.usesOwnTaxa, usesTaxaTable {
                    // the alignment the taxa were of is no longer connected, and the model has taxa of its own
                    text = ModelRevGenerator.taxaTableName
                }
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isTaxa(parameter), usesTaxaTable {
                // the taxa of the analysis are those of the table, which has the fossils too
                text = ModelRevGenerator.taxaTableName
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isTaxa(parameter), !parameter.isOptional,
                      let matrix = onlyMatrix, let dataName = dataNames[ObjectIdentifier(matrix)] {
                text = "taxa_" + dataName.dropFirst("data_".count)
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isTaxa(parameter), !parameter.isOptional,
                      let treeName = treeName(node.observedValue as? TypeBundle, for: node)
                        ?? (model.dataMatrices.isEmpty && treeNames.count == 1 ? treeNames.values.first : nil) {
                // without an alignment, the taxa are those of the tree the variable is observed to be, or of the only tree that is read
                text = "\(treeName).taxa()"
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isTaxa(parameter), !parameter.isOptional,
                      let treeName = treeName(node.startingValue as? TypeBundle, for: node) ?? (treeNames.count == 1 ? treeNames.values.first : nil) {
                // with several alignments and no one of them to take the taxa from: those of the tree the
                // variable starts from, or of the only tree that is read
                text = "\(treeName).taxa()"
            } else if value as? ModelNode == nil, value as? String == nil, ModelRevGenerator.isOutgroup(parameter),
                      !isRooted(node, distribution),
                      let outgroup = matrixOfTaxa(of: node)?.outgroup, !outgroup.isEmpty {
                // the outgroup is kept with the data, and given to a tree that can be told its outgroup
                text = ModelRevGenerator.clade(outgroup)
            } else if let string = value as? String {
                text = ModelRevGenerator.quoted(string)
            } else if parameter.name == "type", parameter.type == "String",
                      let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix {
                // the data type of the alignment the variable is clamped to
                text = ModelRevGenerator.quoted(ModelRevGenerator.revDataType(of: current(matrix)))
            }
            // A fossilized birth-death process is about taxa sampled in the past: it is not
            // written for taxa that all have age 0, which is what the taxa of an alignment have.
            if let taxa = text, ModelRevGenerator.isTaxa(parameter), ModelRevGenerator.needsAges(distribution),
               !(value is ModelNode), !(value is String) {
                let fromTable = taxa == ModelRevGenerator.taxaTableName
                if fromTable && !model.taxaSources.isEmpty {
                    if !model.inputTaxa.contains(where: { $0.maxAge > 0 }) {
                        problems.append("\(node.descriptiveName): \(distribution.revName) needs taxa that were sampled in the past, but every taxon in the table of the Read Taxa tool has age 0. Read a table that gives the ages of the fossils.")
                    }
                } else if fromTable || taxa.hasPrefix("taxa_") {
                    problems.append("\(node.descriptiveName): \(distribution.revName) needs the ages of the taxa. Connect a Read Taxa tool holding a table of the taxa and their ages to the Model Tool.")
                }
            }
            if text == nil, ignoreObservations, parameter.name == "nSites",
               let matrix = (node.observedValue as? TypeBundle)?.value as? DataMatrix {
                // simulate as many sites as the alignment the variable was clamped to
                let sites = current(matrix).getNumCharacters().1
                if sites > 0 { text = String(sites) }
            }
            // A variable of character data that is not observed (it is drawn from the model)
            // has the number of sites and the kind of data the model has for itself, where
            // the variable does not say.
            let isUnobservedData = ModelRevGenerator.isCharacterData(node) && ((node.observedValue as? TypeBundle)?.value as? DataMatrix) == nil
            if text == nil, isUnobservedData, parameter.name == "nSites" {
                text = String(max(model.ownSites, 1))
            }
            if text == nil, isUnobservedData, parameter.name == "type", parameter.type == "String" {
                text = ModelRevGenerator.quoted(model.ownDataType)
            }
            if ignoreObservations, parameter.name == "nSites", ModelRevGenerator.isCharacterData(node), let sites = simulatedSites, sites > 0 {
                // (the Simulate tool asks for another length)
                text = String(sites)
            }
            if let text = text {
                // (one of any number of values is written without a name)
                arguments.append(parameter.isEllipsis ? "=\(text)" : "\(parameter.name)=\(text)")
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
        if matrix.isAlleleCounts { return "PoMo" }
        switch matrix.dataType {
        case .Protein: return "AA"
        case .RNA: return "RNA"
        case .Standard: return "Standard"
        case .NaturalNumbers: return "NaturalNumbers"
        default: return "DNA"
        }
    }

    // MARK: - Moves

    class func number(_ value: Double) -> String {
        return value == value.rounded() && abs(value) < 1e15 ? String(format: "%.1f", value) : "\(value)"
    }

    /// Default proposals for a random variable, chosen from its type.
    class func defaultMoves(for node: ModelNode) -> [MoveChoice] {
        // the moves of the script the model was read from, if it gave any
        if let preferred = node.preferredMoves {
            return preferred.map { ($0.revName, $0.weight, $0.options, $0.onWhole) }
        }
        return standardMoves(for: node).map { ($0.revName, $0.weight, "", false) }
    }

    /// The moves that are proposed for a variable of a type when the model says nothing.
    class func standardMoves(for node: ModelNode) -> [(revName: String, weight: Double)] {

        let type = node.node.type
        let dimension = (node.node as? PaletteVariable)?.dimension ?? 0

        // drawn from a prior that is sometimes a fixed value: the move that switches between the two
        if ["dnReversibleJumpMixture", "dnRJMixture"].contains(node.distribution?.revName ?? "") {
            return [("mvRJSwitch", 1.0)]
        }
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
        // (a tree that is fixed, or observed, is not sampled: there is nothing of it to record)
        for node in ordered where node.observedValue != nil {
            if let tree = parents(of: node).first(where: { isTree($0) && $0.nodeType != .constant && $0.observedValue == nil }) {
                return names[ObjectIdentifier(tree)]
            }
        }
        if let tree = ordered.last(where: { isTree($0) && $0.nodeType != .constant && $0.observedValue == nil }) {
            return names[ObjectIdentifier(tree)]
        }
        return nil
    }
}
