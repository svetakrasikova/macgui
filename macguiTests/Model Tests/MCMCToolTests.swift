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
                succeeded = result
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
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let restoredMCMC = try XCTUnwrap(restored.tools.last as? MCMC)
        XCTAssertEqual([restoredMCMC.generations, restoredMCMC.burnin, restoredMCMC.runs, restoredMCMC.sampleEvery], [5000, 250, 2, 25])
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
        XCTAssertEqual(model.outlets.map { $0.type }, [.purple], "the Model Tool's outlet fits the MCMC Tool's inlet")

        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.layoutIfNeeded()
        XCTAssertEqual(windowController.window?.title, "MCMC Tool")
        windowController.commitSettings()
        XCTAssertEqual(mcmc.generations, 10000)
    }
}
