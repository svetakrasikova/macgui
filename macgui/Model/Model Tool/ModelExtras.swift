//
//  ModelExtras.swift
//  macgui
//
//  Parts of a model that a Rev script can say and the graph could not hold
//  before: a value written as Rev text (a distribution given to another
//  distribution), the methods of a variable (tree.treeLength()), and the moves
//  a script proposes for a variable.
//

import Foundation

/// A function that holds only under a condition, with what the variable is
/// otherwise: `if (tree.isRoot(tree.parent(i))) { x[i] := a * m[i] } else { x[i] := x[tree.parent(i)] * m[i] }`.
/// The function for the condition is the variable's own; the condition and
/// the alternative are kept as the Rev text that makes them.
@objc(RevAlternative)
class RevAlternative: NSObject, NSCoding {

    /// The condition, as Rev text, under which the variable is worked out by its function.
    let condition: String

    /// What the variable is worked out as otherwise, as Rev text.
    let otherwise: String

    /// The variables of the model the condition and the alternative mention.
    let nodes: [ModelNode]

    /// Whether the loop of the plate has to count down (an element is worked
    /// out from one with a higher number: a branch from the branch below it).
    let countsDown: Bool

    init(condition: String, otherwise: String, nodes: [ModelNode], countsDown: Bool) {
        self.condition = condition
        self.otherwise = otherwise
        self.nodes = nodes
        self.countsDown = countsDown
    }

    func encode(with coder: NSCoder) {
        coder.encode(condition, forKey: "condition")
        coder.encode(otherwise, forKey: "otherwise")
        coder.encode(nodes, forKey: "nodes")
        coder.encode(countsDown, forKey: "countsDown")
    }

    required init?(coder: NSCoder) {
        condition = coder.decodeObject(forKey: "condition") as? String ?? ""
        otherwise = coder.decodeObject(forKey: "otherwise") as? String ?? ""
        nodes = coder.decodeObject(forKey: "nodes") as? [ModelNode] ?? []
        countsDown = coder.decodeBool(forKey: "countsDown")
    }

    /// The condition and the alternative as they are shown, with the index of the plate.
    func summary(index: String) -> String {
        let shown = { (text: String) in text.replacingOccurrences(of: RevLiteral.platePlaceholder, with: index) }
        return "if \(shown(condition)); otherwise \(shown(otherwise))"
    }
}

/// A variable that a script fills element by element in loops with conditions (a matrix of rates
/// put together from other matrices): the lines of Rev that make it, kept as they are written,
/// with the variables of the model they mention.
@objc(RevBlock)
class RevBlock: NSObject, NSCoding {

    /// The lines of Rev that make the variable, in order.
    let lines: [String]

    /// The variables of the model the lines mention.
    let nodes: [ModelNode]

    init(lines: [String], nodes: [ModelNode]) {
        self.lines = lines
        self.nodes = nodes
    }

    func encode(with coder: NSCoder) {
        coder.encode(lines, forKey: "lines")
        coder.encode(nodes, forKey: "nodes")
    }

    required init?(coder: NSCoder) {
        lines = coder.decodeObject(forKey: "lines") as? [String] ?? []
        nodes = coder.decodeObject(forKey: "nodes") as? [ModelNode] ?? []
    }
}

/// A value of a parameter that is kept as the Rev text that makes it, such as
/// `dnExponential(10.0)` for a parameter that takes a distribution.
@objc(RevLiteral)
class RevLiteral: NSObject, NSCoding {

    let text: String

    /// The variables of the model the text mentions: what it depends on.
    let nodes: [ModelNode]

    /// Where the text says this, the generator writes the name it gives the
    /// data connected to the Model Tool.
    static let dataPlaceholder = "@data@"

    /// Where the text says this, the generator writes the index of the plate
    /// the variable is on: `part_rate[@plate@]` is the element for each pass.
    static let platePlaceholder = "@plate@"

    /// Where the text of a constant says this, the generator writes how many states the
    /// characters of the data have: `fnJC(@states@)` is a rate matrix of the size of the data.
    static let statesPlaceholder = "@states@"

    var usesData: Bool { return text.contains(RevLiteral.dataPlaceholder) }

    init(text: String, nodes: [ModelNode] = []) {
        self.text = text
        self.nodes = nodes
    }

    func encode(with coder: NSCoder) {
        coder.encode(text, forKey: "text")
        coder.encode(nodes, forKey: "nodes")
    }

    required init?(coder: NSCoder) {
        text = coder.decodeObject(forKey: "text") as? String ?? ""
        nodes = coder.decodeObject(forKey: "nodes") as? [ModelNode] ?? []
    }

    override func isEqual(_ object: Any?) -> Bool {
        return (object as? RevLiteral)?.text == text
    }

    override var hash: Int {
        return text.hashValue
    }
}

/// Data as a variable is clamped to it when it is not a matrix as it was read
/// but something made from one or more: characters translated into codons,
/// expanded with hidden states, two characters combined into one.
@objc(DataExpression)
class DataExpression: NSObject, NSCoding {

    /// How the data is made, in Rev, with @0@, @1@, ... where the matrices
    /// are named: "@0@.expandCharacters(2)", "combineCharacter(@0@, @1@)".
    let template: String

    /// The template of a variable on a plate over the parts of a partitioned
    /// analysis: each element is observed to be the matrix of its part.
    static let eachPart = "@each@"
    var isEachPart: Bool { return template == DataExpression.eachPart }

    /// The matrices, in the order of their numbers. Fewer than the template
    /// names if they were not connected when the script was read.
    let matrices: [DataMatrix]

    /// For one matrix for each part: which of the matrices each part is of
    /// (two parts can be of one matrix: its first two codon positions, and
    /// its third), and what is done to each part once it is taken
    /// (".setCodonPartition(3)"). Empty if each part is simply a matrix.
    let partIndices: [Int]
    let partModifiers: [[String]]

    /// For one matrix for each part, where a part is several matrices put
    /// together: how the part is made, with the matrices by their numbers
    /// ("concatenate(@2@, @3@)"), and "" for a part that is simply a matrix.
    /// Empty if no part is put together.
    let partTemplates: [String]

    /// How part `index` is written, given the name of each matrix; nil if the part is simply a matrix.
    func joinedPart(_ index: Int, names: [String]) -> String? {
        guard index < partTemplates.count, !partTemplates[index].isEmpty else { return nil }
        var text = partTemplates[index]
        for number in names.indices.reversed() { text = text.replacingOccurrences(of: "@\(number)@", with: names[number]) }
        return text
    }

    init(template: String, matrices: [DataMatrix], partIndices: [Int] = [], partModifiers: [[String]] = [], partTemplates: [String] = []) {
        self.partTemplates = partTemplates
        self.template = template
        self.matrices = matrices
        self.partIndices = partIndices
        self.partModifiers = partModifiers
    }

    /// How many matrices the template names.
    var matrixCount: Int {
        var count = 0
        while template.contains("@\(count)@") { count += 1 }
        return count
    }

    /// What is done to the data, for a person to read.
    var summary: String {
        if isEachPart, !partTemplates.isEmpty, !matrices.isEmpty {
            let names = matrices.map { $0.matrixName }
            return partTemplates.indices.map { joinedPart($0, names: names) ?? names[$0 < partIndices.count ? partIndices[$0] : min($0, names.count - 1)] }.joined(separator: ", ")
        }
        if isEachPart { return matrices.isEmpty ? "one matrix for each part" : matrices.map { $0.matrixName }.joined(separator: ", ") }
        var text = template
        for index in 0..<matrixCount {
            text = text.replacingOccurrences(of: "@\(index)@", with: index < matrices.count ? matrices[index].matrixName : "data")
        }
        return text
    }

    func encode(with coder: NSCoder) {
        coder.encode(template, forKey: "template")
        coder.encode(matrices, forKey: "matrices")
        coder.encode(partIndices, forKey: "partIndices")
        coder.encode(partModifiers, forKey: "partModifiers")
        coder.encode(partTemplates, forKey: "partTemplates")
    }

    required init?(coder: NSCoder) {
        template = coder.decodeObject(forKey: "template") as? String ?? ""
        matrices = coder.decodeObject(forKey: "matrices") as? [DataMatrix] ?? []
        partIndices = coder.decodeObject(forKey: "partIndices") as? [Int] ?? []
        partModifiers = coder.decodeObject(forKey: "partModifiers") as? [[String]] ?? []
        partTemplates = coder.decodeObject(forKey: "partTemplates") as? [String] ?? []
    }
}

/// A move for a variable: its Rev name, how often it is tried, and any other
/// arguments it is given, as Rev text ("tune=TRUE, tuneModelPrior=TRUE").
///
/// `onWhole` says that the move is on the whole of a variable that is on a
/// plate (mvVectorScale on all the rates of the branches together), not one
/// on each of its elements.
typealias MoveChoice = (revName: String, weight: Double, options: String, onWhole: Bool)

extension RevBayesCatalog {

    /// The methods of variables that can be shown in a model graph, written
    /// as functions whose first parameter is the variable the method is of.
    /// A method `x.treeLength()` is the function `.treeLength` of `x`.
    ///
    /// RevBayes does not list the methods of its types, so those that models
    /// use are listed here.
    static let methods: [Distribution] = {
        // (name, type the method is of, type it gives, dimension it gives, what it is)
        let list: [(String, String, String, Int, String)] = [
            ("treeLength", "Tree", "RealPos", 0, "The sum of the lengths of the branches of a tree."),
            ("rootAge", "TimeTree", "RealPos", 0, "The age of the root of a tree."),
            ("ntips", "Tree", "Natural", 0, "The number of tips of a tree."),
            ("isReversible", "RateGenerator", "Bool", 0, "Whether a rate matrix that is drawn from the time-reversible and non-reversible models is time reversible now."),
            ("getPi", "RateGenerator", "Simplex", 0, "The stationary frequencies of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("getRates", "RateGenerator", "RealPos", 1, "The rates of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("getU", "RateGenerator", "Probability", 1, "The point in the polyhedron of a rate matrix drawn from dnNucleotideRateMatrixMixture."),
            ("lnPriorOdds", "RateGenerator", "Real", 0, "The log of the prior odds of the time-reversible over the non-reversible model."),
            ("lnRhoReversible", "RateGenerator", "Real", 0, "The log of the prior probability of the time-reversible model."),
            ("lnRhoNonReversible", "RateGenerator", "Real", 0, "The log of the prior probability of the non-reversible model."),
        ]
        let entries: [[String: Any]] = list.map { name, of, gives, dimension, description in
            ["name": "." + name, "revName": "." + name, "domain": gives, "domainDimension": dimension, "descriptiveString": description,
             "parameters": [["name": "of", "type": of, "dimension": 0, "descriptiveString": "The variable the method is of."]]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: entries),
              let methods = try? JSONDecoder().decode([Distribution].self, from: data) else { return [] }
        return methods
    }()
}

extension RevBayesCatalog {

    /// The name, in a model, of a variable that is another variable under
    /// another name: `y := x`. It is kept as a function of that variable.
    static let aliasName = "_alias"

    /// The "function" that makes a variable another name for a variable of the given type.
    static func alias(type: String, dimension: Int) -> Distribution? {
        let entry: [String: Any] = ["name": "a (the same value, under another name)", "revName": aliasName, "domain": type, "domainDimension": dimension,
                                    "descriptiveString": "The variable is another name for the variable it is given.",
                                    "parameters": [["name": "of", "type": type, "dimension": dimension, "descriptiveString": "The variable this is another name for."]]]
        guard let data = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
        return try? JSONDecoder().decode(Distribution.self, from: data)
    }
}

extension Distribution {

    /// Whether this makes a variable another name for the variable it is given.
    var isAlias: Bool { return revName == RevBayesCatalog.aliasName }

    /// The name of the method, if this stands for a method of a variable
    /// (see `RevBayesCatalog.methods`) and not a function called by name.
    var methodName: String? {
        return revName.hasPrefix(".") ? String(revName.dropFirst()) : nil
    }
}


/// Something a model takes that RevBayes reads from a file with a reader of its own (the
/// constraints on the order of node ages): the name the model calls it by, the function that
/// reads it with what else that function is told, and the name of the file, which a Read Numbers
/// tool connected to the Model Tool keeps.
@objc(ModelFileInput)
class ModelFileInput: NSObject, NSCoding {
    let name: String
    let reader: String
    let options: String
    let fileName: String

    init(name: String, reader: String, options: String, fileName: String) {
        self.name = name
        self.reader = reader
        self.options = options
        self.fileName = fileName
    }

    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: "name")
        coder.encode(reader, forKey: "reader")
        coder.encode(options, forKey: "options")
        coder.encode(fileName, forKey: "fileName")
    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: "name") as? String ?? ""
        reader = coder.decodeObject(forKey: "reader") as? String ?? ""
        options = coder.decodeObject(forKey: "options") as? String ?? ""
        fileName = coder.decodeObject(forKey: "fileName") as? String ?? ""
    }
}

/// What a Rev script says of the analysis, besides its model: how long the chain is, how many
/// chains, what is recorded and how often, and the moves that act on several variables together.
/// Read with the model and kept with the Model Tool; an MCMC Tool connected to it takes them up.
@objc(RevAnalysisSettings)
class RevAnalysisSettings: NSObject, NSCoding {

    var generations: Int?
    var burnin: Int?
    var tuningInterval: Int?
    var runs: Int?
    /// For a Metropolis-coupled analysis (mcmcmc): the chains in each run, every how many generations
    /// two of them are asked to swap, and how much hotter each is than the one before (deltaHeat).
    var chains: Int?
    var swapEvery: Int?
    var heatStep: Double?
    /// The rules the script gives its chain to stop by: the effective sample size to reach (srMinESS),
    /// the potential scale reduction factor to fall to (srGelmanRubin), the minutes allowed (srMaxTime),
    /// and every how many generations RevBayes is to look.
    var stopAtESS: Double?
    var stopAtPSRF: Double?
    var stopAfterMinutes: Double?
    var checkEvery: Int?
    /// Whether the script leaves the data out, to sample the priors alone (mymodel.ignoreAllData()).
    var ignoresData: Bool?
    /// Every how many generations the script has the state of its chain written (checkpointInterval).
    var checkpointEvery: Int?
    /// How often the parameters (mnModel), the tree (mnFile) and the progress line (mnScreen) are recorded.
    var parametersEvery: Int?
    /// The variables the script leaves out of the file of the parameters (the "exclude" of mnModel).
    var parametersExclude: [String] = []
    /// How many threads the script has RevBayes calculate on (setOption("numThreads", n)).
    var threads: Int?
    var treesEvery: Int?
    var screenEvery: Int?
    /// How often the script records a stochastic mapping of an alignment (mnTKF91StochasticMap):
    /// the mappings go to a Stochastic Mapping Tool.
    var mappingsEvery: Int?
    /// How often the script records the alignment of a variable whose alignment is sampled
    /// (mnAlignment of a variable with dnPhyloTKF91): the alignments go to an Alignment Set tool.
    var alignmentsEvery: Int?
    /// Other monitors of RevBayes' list, with their arguments.
    var customMonitors: [CustomMonitorSetting] = []
    /// Moves on several variables together.
    var jointMoves: [JointMoveSetting] = []
    /// The trees that sum up the sampled trees after the chain, each with its "kind" (mapTree, mccTree
    /// or consensusTree), the "burnin" its trace was read with, and its further "options" as written in Rev.
    var treeSummaries: [[String: String]] = []
    /// The power posterior analysis that estimates the marginal likelihood, if the script has one: its
    /// "cats", "alpha" and "sampleFreq", and the "burnin" and "generations" it is run with. Empty if none.
    var marginal: [String: String] = [:]
    /// Every how many samples data are simulated from the posterior after the chain, if the script does that.
    var predictiveThinning: Int?

    var isEmpty: Bool {
        return generations == nil && burnin == nil && runs == nil && parametersEvery == nil && treesEvery == nil
            && screenEvery == nil && mappingsEvery == nil && alignmentsEvery == nil && customMonitors.isEmpty && jointMoves.isEmpty && treeSummaries.isEmpty && marginal.isEmpty && predictiveThinning == nil
            && (chains ?? 1) <= 1 && stopAtESS == nil && stopAtPSRF == nil && stopAfterMinutes == nil && ignoresData != true && checkpointEvery == nil
            && parametersExclude.isEmpty && threads == nil
    }

    override init() {
        super.init()
    }

    private static func number(_ coder: NSCoder, _ key: String) -> Int? {
        return (coder.decodeObject(forKey: key) as? NSNumber)?.intValue
    }

    func encode(with coder: NSCoder) {
        for (key, value) in [("generations", generations), ("burnin", burnin), ("tuningInterval", tuningInterval), ("runs", runs),
                             ("chains", chains), ("swapEvery", swapEvery), ("checkEvery", checkEvery), ("checkpointEvery", checkpointEvery),
                             ("parametersEvery", parametersEvery), ("treesEvery", treesEvery), ("screenEvery", screenEvery), ("mappingsEvery", mappingsEvery), ("alignmentsEvery", alignmentsEvery), ("predictiveThinning", predictiveThinning),
                             ("threads", threads)] {
            coder.encode(value.map { NSNumber(value: $0) }, forKey: key)
        }
        coder.encode(parametersExclude, forKey: "parametersExclude")
        coder.encode(heatStep.map { NSNumber(value: $0) }, forKey: "heatStep")
        coder.encode(ignoresData.map { NSNumber(value: $0) }, forKey: "ignoresData")
        for (key, value) in [("stopAtESS", stopAtESS), ("stopAtPSRF", stopAtPSRF), ("stopAfterMinutes", stopAfterMinutes)] {
            coder.encode(value.map { NSNumber(value: $0) }, forKey: key)
        }
        coder.encode(customMonitors, forKey: "customMonitors")
        coder.encode(jointMoves, forKey: "jointMoves")
        coder.encode(treeSummaries, forKey: "treeSummaries")
        coder.encode(marginal, forKey: "marginal")
    }

    required init?(coder: NSCoder) {
        generations = RevAnalysisSettings.number(coder, "generations")
        burnin = RevAnalysisSettings.number(coder, "burnin")
        tuningInterval = RevAnalysisSettings.number(coder, "tuningInterval")
        runs = RevAnalysisSettings.number(coder, "runs")
        chains = RevAnalysisSettings.number(coder, "chains")
        swapEvery = RevAnalysisSettings.number(coder, "swapEvery")
        heatStep = (coder.decodeObject(forKey: "heatStep") as? NSNumber)?.doubleValue
        stopAtESS = (coder.decodeObject(forKey: "stopAtESS") as? NSNumber)?.doubleValue
        stopAtPSRF = (coder.decodeObject(forKey: "stopAtPSRF") as? NSNumber)?.doubleValue
        stopAfterMinutes = (coder.decodeObject(forKey: "stopAfterMinutes") as? NSNumber)?.doubleValue
        checkEvery = RevAnalysisSettings.number(coder, "checkEvery")
        ignoresData = (coder.decodeObject(forKey: "ignoresData") as? NSNumber)?.boolValue
        checkpointEvery = RevAnalysisSettings.number(coder, "checkpointEvery")
        parametersEvery = RevAnalysisSettings.number(coder, "parametersEvery")
        parametersExclude = coder.decodeObject(forKey: "parametersExclude") as? [String] ?? []
        threads = RevAnalysisSettings.number(coder, "threads")
        treesEvery = RevAnalysisSettings.number(coder, "treesEvery")
        screenEvery = RevAnalysisSettings.number(coder, "screenEvery")
        mappingsEvery = RevAnalysisSettings.number(coder, "mappingsEvery")
        alignmentsEvery = RevAnalysisSettings.number(coder, "alignmentsEvery")
        predictiveThinning = RevAnalysisSettings.number(coder, "predictiveThinning")
        customMonitors = coder.decodeObject(forKey: "customMonitors") as? [CustomMonitorSetting] ?? []
        jointMoves = coder.decodeObject(forKey: "jointMoves") as? [JointMoveSetting] ?? []
        treeSummaries = coder.decodeObject(forKey: "treeSummaries") as? [[String: String]] ?? []
        marginal = coder.decodeObject(forKey: "marginal") as? [String: String] ?? [:]
    }
}
