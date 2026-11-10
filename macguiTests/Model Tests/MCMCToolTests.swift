//
//  MCMCToolTests.swift
//  macguiTests
//
//  Builds a GTR+Gamma model as the Model Tool does, turns it into Rev code
//  and runs a short MCMC analysis in the RevBayes core.
//

import XCTest
@testable import macgui

class MCMCToolTests: XCTestCase {

    let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
    let catalog = RevBayesCatalog.shared
    var directory: URL!
    var analysis: Analysis!
    var readData: ReadData!
    var model: Model!
    var mcmc: MCMC!

    static let alignment = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=40;
       format datatype=dna missing=? gap=-;
       matrix
       Human      ACGTACGTAAGGCCTTACGTTGCAACGTACGAAGGCCTTA
       Chimp      ACGTACGTAAGGCCTTACGTTGCAACGTACGTAGGCCTTA
       Gorilla    ACGTACGAAAGGCCTTACGTTGCAACGTACGTAGGCATTA
       Orangutan  ACGAACGAAAGGCGTTACGTTGCTACGTACGTAGGCATTC
       Gibbon     TCGAACGAAAGGCGTTACCTTGCTACGTTCGTAGGCATTC
       ;
    end;
    """

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-mcmc-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dataFile = directory.appendingPathComponent("primates.nex")
        try MCMCToolTests.alignment.write(to: dataFile, atomically: true, encoding: .utf8)

        analysis = Analysis(name: "GTR+Gamma")
        readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        readData.alignedDataMatrices = try readData.readMatrixDataTask(dataFile)
        XCTAssertEqual(readData.alignedDataMatrices.first?.numTaxa, 5)

        model = Model(frameOnCanvas: frame, analysis: analysis)
        mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [readData, model, mcmc]
        analysis.arrows = [
            try XCTUnwrap(Connection(to: model, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)),
        ]
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        if let output = mcmc.outputDirectory {
            try? FileManager.default.removeItem(at: output)
        }
    }

    // MARK: - Building a model as the Model Tool does

    func node(_ name: String, _ type: String, dimension: Int = 0, _ kind: PaletteVariable.VariableType) throws -> ModelNode {
        let variable = try XCTUnwrap(catalog.variables.first { $0.type == type && $0.dimension == dimension }, "no \(type) in the palette")
        let node = ModelNode(name: variable.type, frameOnCanvas: frame, analysis: analysis, node: variable)
        node.nodeType = kind
        node.parameterName = name
        model.nodes.append(node)
        return node
    }

    func constant(_ name: String, _ type: String, _ value: Double) throws -> ModelNode {
        let node = try self.node(name, type, .constant)
        node.constantValue = value
        return node
    }

    /// Choose a distribution or function for a node and set parameters by name.
    func define(_ node: ModelNode, _ revName: String, _ values: [String: Any]) throws {
        let list = node.nodeType == .function ? catalog.functions : catalog.distributions
        let distribution = try XCTUnwrap(list.first { $0.revName == revName && $0.canDefine(node.node) }, "\(revName) is not offered for \(node.node.type)")
        node.distribution = distribution
        var parameters: [Any] = Array(repeating: 0, count: distribution.parameters.count)
        for (name, value) in values {
            let index = try XCTUnwrap(distribution.parameters.firstIndex { $0.name == name }, "\(revName) has no parameter \(name)")
            parameters[index] = value
            if let parent = value as? ModelNode {
                model.edges.append(try XCTUnwrap(Connection(to: node, from: parent, type: .modelParameter)))
            }
        }
        node.distributionParameters = parameters
    }

    func plate(_ index: String, size: Int, containing node: ModelNode) {
        let plate = Plate(frameOnCanvas: frame, analysis: analysis, index: index)
        plate.upperRange = size
        plate.addEmbeddedNode(node)
        model.plates.append(plate)
    }

    func buildGTRGamma() throws {
        let matrix = try XCTUnwrap(model.alignedDataMatrices.first)

        let piAlpha = try constant("pi alpha", "RealPos", 1)
        plate("i", size: 4, containing: piAlpha)
        let erAlpha = try constant("er alpha", "RealPos", 1)
        plate("j", size: 6, containing: erAlpha)
        let alphaRate = try constant("alpha_rate", "RealPos", 1)
        let blRate = try constant("bl_rate", "RealPos", 10)
        let numCats = try constant("num_cats", "Integer", 4)

        let pi = try node("pi", "Simplex", .randomVariable)
        try define(pi, "dnDirichlet", ["alpha": piAlpha])
        let er = try node("er", "Simplex", .randomVariable)
        try define(er, "dnDirichlet", ["alpha": erAlpha])
        let alpha = try node("alpha", "RealPos", .randomVariable)
        try define(alpha, "dnExponential", ["lambda": alphaRate])
        let topology = try node("topology", "BranchLengthTree", .randomVariable)
        try define(topology, "dnUniformTopology", ["taxa": MatrixTaxaPair(matrixName: matrix.matrixName, taxaList: matrix.taxonNames)])
        let bl = try node("bl", "RealPos", .randomVariable)
        try define(bl, "dnExponential", ["lambda": blRate])
        plate("k", size: Tree.numBranches(numLeaves: matrix.numTaxa, rooted: false), containing: bl)

        let q = try node("Q", "RateMatrix", .function)
        try define(q, "fnGTR", ["exchangeRates": er, "baseFrequencies": pi])
        let siteRates = try node("site_rates", "RealPos", dimension: 1, .function)
        try define(siteRates, "fnDiscretizeGamma", ["shape": alpha, "rate": alpha, "numCats": numCats])
        let psi = try node("psi", "Tree", .function)
        try define(psi, "fnTreeAssembly", ["topology": topology, "brlens": bl])

        let seq = try node("seq", "AbstractHomologousDiscreteCharacterData", .randomVariable)
        try define(seq, "dnPhyloCTMC", ["tree": psi, "Q": q, "siteRates": siteRates])
        seq.observedValue = TypeBundle(dataMatrix: matrix)
    }

    // MARK: - Tests

    func testRevCodeForGTRGamma() throws {
        try buildGTRGamma()
        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        let text = script.text
        print(text)

        for expected in [
            "data_1 <- readDiscreteCharacterData(",
            "taxa_1 <- data_1.taxa()",
            "for (i in 1:4) {",
            "    pi_alpha[i] <- 1.0",
            "pi ~ dnDirichlet(alpha=pi_alpha)",
            "er ~ dnDirichlet(alpha=er_alpha)",
            "Q := fnGTR(exchangeRates=er, baseFrequencies=pi)",
            "alpha ~ dnExponential(lambda=alpha_rate)",
            "num_cats <- 4",
            "site_rates := fnDiscretizeGamma(shape=alpha, rate=alpha, numCats=num_cats)",
            "topology ~ dnUniformTopology(taxa=taxa_1)",
            "for (k in 1:7) {",
            "    bl[k] ~ dnExponential(lambda=bl_rate)",
            "    moves.append( mvScale(bl[k], weight=1.0) )",
            "psi := fnTreeAssembly(topology=topology, brlens=bl)",
            "seq ~ dnPhyloCTMC(tree=psi, Q=Q, siteRates=site_rates, type=\"DNA\")",
            "seq.clamp(data_1)",
            "moves.append( mvNNI(topology, weight=10.0) )",
            "moves.append( mvBetaSimplex(pi, weight=2.0) )",
        ] {
            XCTAssertTrue(text.contains(expected), "missing: \(expected)")
        }
        XCTAssertEqual(script.treeVariable, "psi")
        XCTAssertEqual(script.variablesWithoutMoves, [])
        XCTAssertFalse(text.contains("mvScale(seq"), "observed variables are not moved")

        // every variable is declared before it is used
        let lines = script.lines
        func line(_ prefix: String) -> Int { return lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) } ?? -1 }
        XCTAssertLessThan(line("pi ~"), line("Q :="))
        XCTAssertLessThan(line("bl[k] ~"), line("psi :="))
        XCTAssertLessThan(line("psi :="), line("seq ~"))
    }

    func testIncompleteModelIsReported() throws {
        let alpha = try node("alpha", "RealPos", .randomVariable)
        _ = try node("shape", "RealPos", .randomVariable)
        try define(alpha, "dnGamma", [:])
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory).generate()) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("dnGamma needs a value for shape, rate"), message)
            XCTAssertTrue(message.contains("no distribution has been chosen"), message)
        }
    }

    func testMCMCToolNeedsAModel() {
        analysis.arrows.removeLast()
        XCTAssertThrowsError(try mcmc.script(outputDirectory: directory)) { error in
            XCTAssertEqual(error.localizedDescription, "Connect a Model Tool to the MCMC Tool first.")
        }
    }

    func testShortAnalysisRunsInTheCore() throws {
        try buildGTRGamma()
        mcmc.generations = 30
        mcmc.burnin = 10
        mcmc.sampleEvery = 5

        let prepared = try mcmc.prepareRun()
        let result = mcmc.runInCore(scriptFile: prepared.scriptFile)
        XCTAssertTrue(result.succeeded, "RevBayes reported:\n\(result.output)\nfor the script:\n\(prepared.script.text)")

        // generations 0, 5, ..., 30
        let trees = mcmc.readSampledTrees()
        XCTAssertEqual(trees.count, 7)
        XCTAssertEqual(mcmc.outputFiles(withExtension: "log").count, 1)
        let log = try String(contentsOf: try XCTUnwrap(mcmc.outputFiles(withExtension: "log").first), encoding: .utf8)
        let header = try XCTUnwrap(log.split(separator: "\n").first { !$0.hasPrefix("#") })
        for column in ["Posterior", "Likelihood", "alpha", "pi[1]", "er[6]", "bl[7]"] {
            XCTAssertTrue(header.split(separator: "\t").contains(Substring(column)), "the log has no column \(column): \(header)")
        }
    }

    func testAnErrorInRevBayesIsReported() throws {
        let scriptFile = directory.appendingPathComponent("bad.Rev")
        try "x <- 1\ny ~ dnNoSuchDistribution(x)\nz <- 2\n".write(to: scriptFile, atomically: true, encoding: .utf8)
        let result = mcmc.runInCore(scriptFile: scriptFile)
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.output.contains("dnNoSuchDistribution"), result.output)
    }

    func testRunSendsTreesToATreeSet() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(treeSet)
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10

        for _ in 1...2 {    // a second run replaces the trees of the first
            let finished = expectation(description: "the analysis finishes")
            var succeeded = false
            mcmc.run { result in
                succeeded = result == .finished
                finished.fulfill()
            }
            XCTAssertTrue(mcmc.isRunning)
            wait(for: [finished], timeout: 120)
            XCTAssertTrue(succeeded, mcmc.log)
            XCTAssertFalse(mcmc.isRunning)
            XCTAssertEqual(mcmc.progress, 1.0)
            XCTAssertEqual(mcmc.trees.count, 3)
            XCTAssertEqual(treeSet.trees.count, 3)
        }
    }

    func testSettingsAreSavedWithTheDocument() throws {
        mcmc.generations = 5000
        mcmc.burnin = 250
        mcmc.runs = 2
        mcmc.sampleEvery = 25
        mcmc.monitor(.screen).isEnabled = false
        mcmc.moves = [MoveSetting(variable: "alpha", revName: "mvScaleBactrian", weight: 2.5, isEnabled: false)]
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let restoredMCMC = try XCTUnwrap(restored.tools.last as? MCMC)
        XCTAssertEqual([restoredMCMC.generations, restoredMCMC.burnin, restoredMCMC.runs, restoredMCMC.sampleEvery], [5000, 250, 2, 25])
        XCTAssertFalse(restoredMCMC.monitor(.screen).isEnabled)
        XCTAssertEqual(restoredMCMC.monitor(.trees).every, 25)
        XCTAssertEqual(restoredMCMC.moves.map { "\($0.variable) \($0.revName) \($0.weight) \($0.isEnabled)" }, ["alpha mvScaleBactrian 2.5 false"])
        XCTAssertTrue(restoredMCMC.model === restored.tools[1], "the restored tool is still connected to the restored model")
    }

    func testTreeTraceParsing() {
        let trace = """
        Iteration\tPosterior\tLikelihood\tPrior\tpsi
        0\t-10.5\t-8.0\t-2.5\t((A[&index=1]:0.1,B[&index=2]:0.2)[&index=4]:0.05,C[&index=3]:0.3)[&index=5]:0.0;
        10\t-9.5\t-7.0\t-2.5\t((A[&index=1]:0.2,C[&index=3]:0.2)[&index=4]:0.05,B[&index=2]:0.3)[&index=5]:0.0;
        """
        XCTAssertEqual(MCMC.newickStrings(inTreeTrace: trace),
                       ["((A:0.1,B:0.2):0.05,C:0.3):0.0;", "((A:0.2,C:0.2):0.05,B:0.3):0.0;"])
    }

    /// The tool is offered on the tool palette with an icon, and its window opens.
    func testToolIsRegisteredAndItsWindowOpens() throws {
        XCTAssertTrue(ToolType.allCases.contains(.mcmc))
        XCTAssertNotNil(NSImage(named: ToolType.mcmc.rawValue))
        XCTAssertEqual(mcmc.descriptiveName, "MCMC Tool")
        XCTAssertEqual(mcmc.inlets.map { $0.type }, [.purple])
        XCTAssertTrue(ToolType.allCases.contains(.numberset))
        XCTAssertNotNil(NSImage(named: ToolType.numberset.rawValue))
        XCTAssertEqual(model.outlets.map { $0.type }, [.purple], "the Model Tool's outlet fits the MCMC Tool's inlet")

        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.layoutIfNeeded()
        XCTAssertEqual(windowController.window?.title, "MCMC Tool")
        windowController.commitSettings()
        XCTAssertEqual(mcmc.generations, 10000)
    }

    // MARK: - Moves

    func testDefaultMovesAreListedForEachSampledVariable() throws {
        try buildGTRGamma()
        let variables = mcmc.updateMoves()
        XCTAssertEqual(variables.map { $0.name }, ["pi", "er", "alpha", "topology", "bl"])
        XCTAssertEqual(mcmc.moves.map { "\($0.variable):\($0.revName)" },
                       ["pi:mvBetaSimplex", "pi:mvDirichletSimplex", "er:mvBetaSimplex", "er:mvDirichletSimplex",
                        "alpha:mvScale", "topology:mvNNI", "topology:mvSPR", "bl:mvScale"])
        XCTAssertFalse(mcmc.moves.contains { $0.variable == "seq" }, "an observed variable is not moved")
    }

    func testMovesOfferedForAVariableComeFromRevBayes() {
        let scale = catalog.moveNames(forType: "RealPos", dimension: 0)
        XCTAssertTrue(scale.contains("mvScale"))
        XCTAssertTrue(scale.contains("mvSlide"), "a move on Real also fits a RealPos")
        XCTAssertFalse(scale.contains("mvNNI"))
        XCTAssertFalse(scale.contains("mvVectorScale"), "a vector move does not fit a scalar")
        XCTAssertTrue(catalog.moveNames(forType: "Simplex", dimension: 0).contains("mvBetaSimplex"))
        XCTAssertTrue(catalog.moveNames(forType: "BranchLengthTree", dimension: 0).contains("mvNNI"))
        XCTAssertFalse(catalog.moveNames(forType: "Real", dimension: 0).contains("mvUpDownScale"), "moves that need more than one variable are not offered")
    }

    func testEditedMovesAreUsedInTheScript() throws {
        try buildGTRGamma()
        mcmc.updateMoves()
        let alphaMove = try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" })
        alphaMove.revName = "mvScaleBactrian"
        alphaMove.weight = 3
        try XCTUnwrap(mcmc.moves.first { $0.revName == "mvSPR" }).isEnabled = false
        mcmc.moves = mcmc.moves.filter { !($0.variable == "pi" && $0.revName == "mvDirichletSimplex") }

        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("moves.append( mvScaleBactrian(alpha, weight=3.0) )"))
        XCTAssertFalse(text.contains("mvScale(alpha"))
        XCTAssertFalse(text.contains("mvSPR("), "a move that is switched off is left out")
        XCTAssertFalse(text.contains("mvDirichletSimplex(pi"), "a removed move does not come back")
        XCTAssertTrue(text.contains("mvDirichletSimplex(er"))
    }

    func testMovesFollowTheModel() throws {
        try buildGTRGamma()
        mcmc.updateMoves()
        try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" }).weight = 7

        // a new random variable gets default moves; the edited move is kept
        let rate = try node("clock rate", "RealPos", .randomVariable)
        try define(rate, "dnExponential", ["lambda": try XCTUnwrap(model.nodes.first { $0.parameterName == "alpha_rate" })])
        mcmc.updateMoves()
        XCTAssertEqual(mcmc.moves.filter { $0.variable == "clock_rate" }.map { $0.revName }, ["mvScale"])
        XCTAssertEqual(mcmc.moves.first { $0.variable == "alpha" }?.weight, 7)

        // the moves of a variable that is removed go with it
        model.nodes.removeAll { $0 === rate }
        mcmc.updateMoves()
        XCTAssertFalse(mcmc.moves.contains { $0.variable == "clock_rate" })

        mcmc.resetMoves()
        XCTAssertEqual(mcmc.moves.first { $0.variable == "alpha" }?.weight, 1)
    }

    // MARK: - Monitors

    func testMonitorsCanBeSwitchedOffAndGivenTheirOwnInterval() throws {
        try buildGTRGamma()
        mcmc.monitor(.parameters).every = 20
        mcmc.monitor(.trees).every = 50
        mcmc.monitor(.screen).isEnabled = false
        var text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("samples.log\", printgen=20) )"))
        XCTAssertTrue(text.contains("samples.trees\", printgen=50, psi) )"))
        XCTAssertFalse(text.contains("mnScreen"))

        mcmc.monitor(.trees).isEnabled = false
        text = try mcmc.script(outputDirectory: directory).text
        XCTAssertFalse(text.contains("mnFile"))
    }

    // MARK: - Parameters and the Numbers tool

    func testParametersGoToTheNumbersTool() throws {
        try buildGTRGamma()
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(numbers)
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        XCTAssertEqual(mcmc.outlets.map { $0.type }, [.treedata, .parameterSamples])
        mcmc.generations = 40
        mcmc.burnin = 0
        mcmc.runs = 2
        mcmc.sampleEvery = 10

        let finished = expectation(description: "the analysis finishes")
        mcmc.run { _ in finished.fulfill() }
        wait(for: [finished], timeout: 120)

        let names = numbers.traces.map { $0.name }
        for expected in ["Posterior", "Likelihood", "Prior", "alpha", "pi[1]", "pi[4]", "er[6]", "bl[7]"] {
            XCTAssertTrue(names.contains(expected), "no samples of \(expected) in \(names)")
        }
        XCTAssertFalse(names.contains("Iteration"))
        let alpha = try XCTUnwrap(numbers.traces.first { $0.name == "alpha" })
        XCTAssertEqual(alpha.runs.count, 2, "one series of samples per run")
        XCTAssertEqual(alpha.runs.map { $0.count }, [5, 5], "generations 0, 10, ..., 40")
        XCTAssertTrue(alpha.values.allSatisfy { $0 > 0 })
        XCTAssertEqual(mcmc.trees.count, 10, "the trees of both runs")

        // the samples are saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let restoredNumbers = try XCTUnwrap(restored.tools.last as? NumberSet)
        XCTAssertEqual(restoredNumbers.traces.first { $0.name == "alpha" }?.values, alpha.values)

        // the window of the Numbers tool shows them
        let windowController = NumberSetWindowController(tool: numbers)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.layoutIfNeeded()
        XCTAssertEqual(windowController.numberOfRows(in: NSTableView()), numbers.traces.count)
    }

    func testParameterSummaries() {
        let trace = ParameterTrace(name: "x", runs: [[1, 2, 3, 4, 5], [6, 7, 8, 9, 10]])
        XCTAssertEqual(trace.mean, 5.5)
        XCTAssertEqual(trace.median, 5.5)
        XCTAssertEqual(trace.standardDeviation, 3.0277, accuracy: 0.0001)
        XCTAssertEqual(trace.hpd95.lower, 1)
        XCTAssertEqual(trace.hpd95.upper, 10)

        // the shortest interval with 95% of the samples leaves out the outlier
        let skewed = ParameterTrace(name: "y", runs: [Array(repeating: 1.0, count: 19) + [100.0]])
        XCTAssertEqual(skewed.hpd95.upper, 1)

        // independent samples are worth about their number; a slowly moving chain much less
        var state: UInt64 = 42
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        let independent = (0..<400).map { _ in random() }
        XCTAssertGreaterThan(ParameterTrace.effectiveSampleSize(of: independent), 250)
        var walk: [Double] = [0]
        for _ in 1..<400 { walk.append(0.98 * walk.last! + 0.02 * (random() - 0.5)) }
        XCTAssertLessThan(ParameterTrace.effectiveSampleSize(of: walk), 60)
    }

    func testLogFileParsing() {
        let log = "# comment\nIteration\tPosterior\talpha\tname\n0\t-10.5\t0.5\ta\n10\t-9.5\t0.75\tb\n"
        let columns = ParameterTrace.columns(inLog: log)
        XCTAssertEqual(columns.map { $0.name }, ["Posterior", "alpha"], "the iteration and columns that are not numbers are left out")
        XCTAssertEqual(columns[1].values, [0.5, 0.75])
    }

    func testMovesAndMonitorsTablesOfTheWindow() throws {
        try buildGTRGamma()
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.layoutIfNeeded()
        XCTAssertEqual(mcmc.moves.count, 8, "opening the window lists the default moves")
        let alphaMove = try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" })
        let choices = windowController.moveChoices(for: alphaMove)
        XCTAssertTrue(choices.contains("mvScale") && choices.contains("mvScaleBactrian"))
        XCTAssertFalse(choices.contains("mvNNI"))
    }

    // MARK: - Checking and running a whole analysis

    /// The log of the parameters, without the comment lines.
    func parameterLog() throws -> [Substring] {
        let file = try XCTUnwrap(mcmc.outputFiles(withExtension: "log").first)
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
    }

    /// The GUI runs the chain a segment at a time so that it can show progress
    /// and be stopped. Every generation must still be sampled once, in order.
    func testAChainRunInSegmentsGivesTheSamplesOfOneLongRun() throws {
        try buildGTRGamma()
        mcmc.generations = 400
        mcmc.burnin = 100
        mcmc.sampleEvery = 20
        mcmc.seed = 4711

        // one long run, as from the command line
        let prepared = try mcmc.prepareRun()
        let whole = mcmc.runInCore(scriptFile: prepared.scriptFile)
        XCTAssertTrue(whole.succeeded, whole.output)
        let oneLongRun = try parameterLog()
        XCTAssertEqual(oneLongRun.count, 22, "a header and generations 0, 20, ..., 400")

        // the same analysis as the GUI runs it
        mcmc.longestSegment = 60     // several segments, also on a fast machine
        let finished = expectation(description: "the analysis finishes")
        mcmc.run { outcome in
            XCTAssertEqual(outcome, .finished)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 120)
        let inSegments = try parameterLog()

        XCTAssertEqual(inSegments.count, oneLongRun.count, "no sample is repeated or missing where two segments meet")
        XCTAssertEqual(inSegments.map { $0.split(separator: "\t").first }, oneLongRun.map { $0.split(separator: "\t").first }, "the same generations are sampled")

        // The values are not the same draw for draw: RevBayes rebuilds its
        // random schedule of moves each time it is asked to continue, so the
        // random numbers are used differently. It is the same chain, continued
        // (RevBayes calls it "Appending to previous MCMC simulation"), and it
        // explores the same region as the single run.
        func posteriors(_ lines: [Substring]) -> [Double] {
            return lines.dropFirst().compactMap { Double($0.split(separator: "\t")[1]) }
        }
        let a = posteriors(inSegments), b = posteriors(oneLongRun)
        XCTAssertEqual(a.count, 21)
        XCTAssertEqual(a.reduce(0, +) / 21, b.reduce(0, +) / 21, accuracy: 6.0, "the two chains sample the same posterior")
        XCTAssertTrue(mcmc.log.contains("Sampling: generation 400 of 400"), "the log reports progress:\n\(mcmc.log.suffix(600))")
        XCTAssertEqual(mcmc.log.components(separatedBy: "Running MCMC simulation").count - 1, 1, "RevBayes describes the run once, not for every segment")
    }

    func testCheckReportsWhatIsMissing() throws {
        // nothing has been read in, the model is empty, and the MCMC Tool has nothing to sample
        readData.alignedDataMatrices = []
        var check = AnalysisCheck(analysis: analysis)
        XCTAssertFalse(check.canRun)
        XCTAssertTrue(check.errors.contains { $0.tool === readData && $0.message == "No data has been read in." })
        XCTAssertTrue(check.errors.contains { $0.tool === model && $0.message == "The model is empty." })
        XCTAssertFalse(readData.isResolved)

        // an incomplete model is reported node by node
        let alpha = try node("alpha", "RealPos", .randomVariable)
        check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.errors.contains { $0.tool === model && $0.message.contains("no distribution has been chosen") })
        model.nodes.removeAll { $0 === alpha }
    }

    func testCheckOfACompleteAnalysis() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers]

        // the collectors are not connected yet
        var check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.errors.contains { $0.tool === treeSet && $0.message.contains("not connected to the rest") })
        XCTAssertTrue(check.warnings.contains { $0.tool === mcmc }, "nothing collects the samples")

        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        XCTAssertTrue(check.issues.isEmpty, check.report)
        func position(_ tool: ToolObject) -> Int { return check.executionOrder.firstIndex { $0 === tool } ?? -1 }
        XCTAssertEqual(check.executionOrder.count, 5)
        XCTAssertLessThan(position(readData), position(model))
        XCTAssertLessThan(position(model), position(mcmc))
        XCTAssertLessThan(position(mcmc), position(treeSet))
        XCTAssertLessThan(position(mcmc), position(numbers))

        // a move that is switched off leaves its variable without one
        try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" }).isEnabled = false
        XCTAssertEqual(mcmc.unresolvedReasons, ["No move is switched on for alpha."])
        try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" }).isEnabled = true

        // tools that cannot be run yet
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        analysis.tools.append(loop)
        XCTAssertTrue(AnalysisCheck(analysis: analysis).errors.contains { $0.tool === loop && $0.message.contains("Loops are not supported") })
    }

    func testRunningAnAnalysisFillsTheCollectors() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        mcmc.generations = 60
        mcmc.burnin = 20
        mcmc.sampleEvery = 10

        let runner = AnalysisRunner(analysis: analysis)
        for _ in 1...2 {    // the second run starts from empty collectors
            var toolsRun: [String] = []
            let observer = NotificationCenter.default.addObserver(forName: .analysisRunDidChange, object: runner, queue: nil) { _ in
                if let tool = runner.currentTool, toolsRun.last != tool.name { toolsRun.append(tool.name) }
            }
            let finished = expectation(description: "the analysis finishes")
            runner.start { outcome in
                XCTAssertEqual(outcome, .finished)
                finished.fulfill()
            }
            XCTAssertTrue(runner.isRunning)
            wait(for: [finished], timeout: 120)
            NotificationCenter.default.removeObserver(observer)

            XCTAssertFalse(runner.isRunning)
            XCTAssertEqual(toolsRun.count, 5, "every tool had its turn: \(toolsRun)")
            XCTAssertLessThan(toolsRun.firstIndex(of: "model")!, toolsRun.firstIndex(of: "mcmc")!)
            XCTAssertEqual(treeSet.trees.count, 7, "generations 0, 10, ..., 60")
            XCTAssertEqual(numbers.traces.first { $0.name == "alpha" }?.values.count, 7)
            XCTAssertEqual(mcmc.progress, 1.0)
        }
    }

    func testAnAnalysisThatIsNotReadyIsNotRun() throws {
        let runner = AnalysisRunner(analysis: analysis)     // the model is empty
        let finished = expectation(description: "the run is refused")
        runner.start { outcome in
            guard case .notReady(let report) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertTrue(report.contains("Data Model Tool: The model is empty."), report)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(runner.isRunning)
        XCTAssertFalse(mcmc.isRunning)
    }

    func testALongRunCanBeStopped() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(treeSet)
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        mcmc.generations = 50_000_000      // far longer than the test may take
        mcmc.burnin = 0
        mcmc.sampleEvery = 10

        let runner = AnalysisRunner(analysis: analysis)
        let finished = expectation(description: "the analysis stops")
        let started = Date()
        runner.start { outcome in
            XCTAssertEqual(outcome, .stopped)
            finished.fulfill()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            XCTAssertGreaterThan(self.mcmc.progress, 0)
            XCTAssertFalse(treeSet.trees.isEmpty, "trees arrive while the chain is running")
            runner.stop()
        }
        wait(for: [finished], timeout: 60)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "it stops promptly")
        XCTAssertFalse(mcmc.isRunning)
        XCTAssertLessThan(mcmc.progress, 1.0)
        XCTAssertFalse(mcmc.trees.isEmpty, "the samples taken before the stop are kept")
        XCTAssertEqual(treeSet.trees.count, mcmc.trees.count)
    }

    func testMainWindowOffersCheckRunAndStop() throws {
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        let toolbar = try XCTUnwrap(windowController.window?.toolbar)
        var actions: [String] = []
        for item in toolbar.items {
            guard let control = item.view as? NSControl, let action = control.action else { continue }
            if let target = control.target as? NSObject {
                XCTAssertTrue(target.responds(to: action), "\(type(of: target)) does not implement \(action)")
            }
            actions.append(NSStringFromSelector(action))
        }
        for expected in ["checkAnalysis:", "runAnalysis:", "stopAnalysis:"] {
            XCTAssertTrue(actions.contains(expected), "the toolbar has no button for \(expected): \(actions)")
        }
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu)
        XCTAssertEqual(menu.items.map { $0.title }, ["Check Analysis", "Run Analysis", "Stop Analysis"])
    }
}
