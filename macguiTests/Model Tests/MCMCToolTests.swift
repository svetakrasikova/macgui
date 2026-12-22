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

    /// Reading files into a Read Data Tool that has alignments already (as the tools of the
    /// tutorials have) replaces them: the tool shows what was read, and only that is passed on.
    func testReadingDataReplacesTheAlignmentsATutorialHas() throws {
        XCTAssertEqual(readData.dataMatrices.first?.numTaxa, 5)
        XCTAssertTrue(readData.unalignedDataMatrices.isEmpty, "as in a tutorial: the data are alignments")
        readData.propagateData()
        XCTAssertEqual(model.dataMatrices.first?.matrixName, readData.dataMatrices.first?.matrixName)

        let other = directory.appendingPathComponent("lizards.nex")
        try """
        #NEXUS
        begin data;
           dimensions ntax=3 nchar=12;
           format datatype=dna missing=? gap=-;
           matrix
           Anolis_a   ACGTACGTAAGG
           Anolis_b   ACGTACGAAAGG
           Anolis_c   ACGAACGTAAGC
           ;
        end;
        """.write(to: other, atomically: true, encoding: .utf8)
        try readData.readFromFileURLs([other])
        let read = expectation(description: "the file is read")
        func wait(_ tries: Int) {
            if readData.dataMatrices.first?.numTaxa == 3 || tries == 0 { read.fulfill(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { wait(tries - 1) }
        }
        wait(100)
        self.wait(for: [read], timeout: 15)
        XCTAssertEqual(readData.dataMatrices.count, 1)
        XCTAssertEqual(readData.dataMatrices.first?.numTaxa, 3, "the tool shows what was read")
        XCTAssertEqual(readData.dataMatrices.first?.getTaxaNames().sorted(), ["Anolis_a", "Anolis_b", "Anolis_c"])
        XCTAssertTrue(readData.alignedDataMatrices.isEmpty, "the alignments it had are gone")
        XCTAssertEqual(model.dataMatrices.count, 1, "and only what was read is passed on")
        XCTAssertEqual(model.dataMatrices.first?.numTaxa, 3)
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

    /// The graph of a model is printed from a window of its own, with its look to choose.
    func testTheGraphOfAModelIsPrinted() throws {
        try buildGTRGamma()
        _ = model.applyTidyLayout(canvas: NSSize(width: 800, height: 800))
        let graph = ModelPrintGraph(model: model)
        XCTAssertEqual(graph.items.count, model.nodes.count)
        XCTAssertEqual(graph.arrows.count, model.edges.count)
        XCTAssertEqual(graph.plates.count, 3)
        func item(_ name: String) throws -> ModelPrintGraph.Item { return try XCTUnwrap(graph.items.first { $0.name == name }, name) }
        XCTAssertTrue(try item("seq").isObserved)
        XCTAssertFalse(try item("alpha").isObserved)
        XCTAssertEqual(try item("alpha").source.hasPrefix("~ "), true, "a random variable: its distribution")
        XCTAssertEqual(try item("Q").source.hasPrefix(":= "), true, "a deterministic variable: its function")
        XCTAssertEqual(try item("alpha_rate").source, "", "a constant has neither")
        XCTAssertEqual(try item("bl").index, "k", "on the plate of the branches")
        XCTAssertEqual(try item("alpha").index, "")
        XCTAssertTrue(graph.plates.contains { $0.label == "i = 1,…,4" }, "\(graph.plates.map { $0.label })")
        XCTAssertTrue(graph.bounds(withPlates: true).contains(graph.bounds(withPlates: false)))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "macgui-model-print-tests"))
        defaults.removePersistentDomain(forName: "macgui-model-print-tests")
        defer { defaults.removePersistentDomain(forName: "macgui-model-print-tests") }
        let controller = ModelPrintWindowController(graph: graph, title: "GTR+Gamma", defaults: defaults)
        defer { controller.window?.close() }
        XCTAssertEqual(controller.style, ModelPrintStyle())
        XCTAssertEqual(controller.insidePopUp.itemTitles, ["The symbol of its type", "Its name", "Nothing"])
        XCTAssertTrue(controller.platesBox.isEnabled)

        // chosen in the controls, drawn so, and kept for the next model
        controller.insidePopUp.selectItem(withTitle: "Its name")
        controller.belowPopUp.selectItem(withTitle: "Its name, and its distribution or function")
        controller.legendBox.state = .on
        controller.platesBox.state = .off
        controller.sizeField.stringValue = "12"
        controller.pagePopUp.selectItem(at: 1)
        controller.controlChanged(nil)
        XCTAssertEqual(controller.style.inside, .name)
        XCTAssertEqual(controller.style.below, .nameAndSource)
        XCTAssertTrue(controller.style.showsLegend)
        XCTAssertFalse(controller.style.showsPlates)
        XCTAssertFalse(controller.plateLabelsBox.isEnabled)
        XCTAssertEqual(controller.style.fontSize, 12)
        XCTAssertEqual(controller.preview.style, controller.style)
        XCTAssertGreaterThan(controller.preview.pageSize.width, controller.preview.pageSize.height)
        XCTAssertEqual(ModelPrintStyle.load(from: defaults), controller.style)

        // what is printed is the page; a PDF of it can be made; and the look can be put back
        XCTAssertEqual(controller.printOperation().view?.frame.size, controller.preview.pageSize)
        XCTAssertTrue(controller.preview.pdfData().starts(with: Array("%PDF".utf8)))
        controller.resetToDefaults(nil)
        XCTAssertEqual(controller.style, ModelPrintStyle())
        XCTAssertEqual(ModelPrintStyle.load(from: defaults), ModelPrintStyle())

        // a model with nothing in it is said to be so, and has no plates to show
        let empty = ModelPrintWindowController(graph: ModelPrintGraph(), title: "", defaults: defaults)
        XCTAssertFalse(empty.platesBox.isEnabled)
        XCTAssertTrue(empty.preview.pdfData().starts(with: Array("%PDF".utf8)))
        empty.window?.close()

        // the Model Tool has the Print button in its toolbar
        let toolWindow = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        XCTAssertTrue(toolWindow.responds(to: #selector(ModelToolWindowController.printModel(_:))))
        XCTAssertTrue(toolWindow.window?.toolbar?.items.contains { $0.view?.toolTip?.hasPrefix("Print the graph of the model") ?? false } ?? false)
    }

    /// The Neaten button: the GTR+Gamma graph, with every node dropped in the
    /// same place, is arranged with parents above children, nothing
    /// overlapping, no crossing arrows, and each plate around its own node.
    func testNeateningTheGTRGammaGraph() throws {
        try buildGTRGamma()
        let canvas = NSSize(width: 800, height: 800)
        let result = model.applyTidyLayout(canvas: canvas)

        XCTAssertEqual(result.crossings, 0)
        for (a, first) in model.nodes.enumerated() {
            XCTAssertTrue(NSRect(origin: .zero, size: canvas).contains(first.frameOnCanvas), "\(first.parameterName ?? "") is off the canvas")
            for second in model.nodes[(a + 1)...] {
                XCTAssertFalse(first.frameOnCanvas.insetBy(dx: -8, dy: -8).intersects(second.frameOnCanvas),
                               "\(first.parameterName ?? "") and \(second.parameterName ?? "") overlap")
            }
        }
        for edge in model.edges {
            XCTAssertGreaterThan(edge.from.frameOnCanvas.midY, edge.to.frameOnCanvas.midY, "an arrow points upward")
        }
        XCTAssertEqual(model.plates.count, 3)
        for plate in model.plates {
            XCTAssertTrue(NSRect(origin: .zero, size: canvas).contains(plate.frameOnCanvas))
            for node in model.nodes {
                if plate.embeddedNodes.contains(node) {
                    XCTAssertTrue(plate.frameOnCanvas.contains(node.frameOnCanvas), "\(node.parameterName ?? "") is not inside its plate")
                } else {
                    XCTAssertFalse(plate.frameOnCanvas.intersects(node.frameOnCanvas), "\(node.parameterName ?? "") lies on a plate it is not on")
                }
            }
        }
        for (a, first) in model.plates.enumerated() {
            for second in model.plates[(a + 1)...] {
                XCTAssertFalse(first.frameOnCanvas.intersects(second.frameOnCanvas), "two plates overlap")
            }
        }
        // the data are at the bottom, and the model still generates the same Rev code
        let seq = try XCTUnwrap(model.nodes.first { $0.parameterName == "seq" })
        XCTAssertEqual(seq.frameOnCanvas.midY, model.nodes.map { $0.frameOnCanvas.midY }.min())
        XCTAssertTrue(try ModelRevGenerator(model: model, dataDirectory: directory).generate().text.contains("dnPhyloCTMC"))
        for node in model.nodes.sorted(by: { $0.frameOnCanvas.midY > $1.frameOnCanvas.midY || ($0.frameOnCanvas.midY == $1.frameOnCanvas.midY && $0.frameOnCanvas.midX < $1.frameOnCanvas.midX) }) {
            print("LAYOUT", node.parameterName ?? "", Int(node.frameOnCanvas.midX), Int(node.frameOnCanvas.midY))
        }
    }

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
            "topology ~ dnUniformTopology(taxa=taxa_1, outgroup=clade(\"Human\"))",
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

    /// The reader of a running chain takes only what was added to the files since it last looked,
    /// leaves a line that is still being written, and ends with what a reading of the whole files gives.
    func testTheSamplesOfARunningChainAreReadAsTheyAreWritten() throws {
        let trees = directory.appendingPathComponent("samples_run_1.trees"), log = directory.appendingPathComponent("samples_run_1.log")
        func append(_ text: String, to file: URL) throws {
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        let reader = SampleReader(directory: directory, prefix: "samples")
        // nothing written yet
        var found = reader.poll(parsing: true)
        XCTAssertEqual(found.treeCount, 0)
        XCTAssertEqual(found.samples?.traces.count, 0)

        try append("Iteration\tPosterior\tLikelihood\tPrior\tpsi\n0\t-10\t-8\t-2\t((A:1,B:1):1,C:2);\n10\t-9\t-7\t-2\t((A:1,C:1):1,B:2);\n20\t-9\t-7", to: trees)
        try append("Iteration\tPosterior\talpha\tname\n0\t-10\t0.5\tx\n10\t-9\t0.7\ty\n20\t-9", to: log)
        found = reader.poll(parsing: true)
        XCTAssertEqual(found.samples?.treeRuns.map { $0.count }, [2], "the third line is not whole yet")
        XCTAssertEqual(found.samples?.traces.map { $0.name }, ["Posterior", "alpha"], "a column of words is no parameter")
        XCTAssertEqual(found.samples?.traces.last?.runs, [[0.5, 0.7]])
        XCTAssertEqual(found.parameterSampleCount, 2)

        // the rest of the third line, and a fourth; nothing is read twice
        try append("\t-2\t((B:1,C:1):1,A:2);\n30\t-8\t-6\t-2\t((A:1,B:1):1,C:2);\n", to: trees)
        try append("\t0.9\tz\n30\t-8\t1.1\tw\n", to: log)
        found = reader.poll(parsing: true)
        XCTAssertEqual(found.samples?.treeRuns.map { $0.count }, [4])
        XCTAssertEqual(found.samples?.traces.last?.runs, [[0.5, 0.7, 0.9, 1.1]])
        // the same as reading the whole files at once
        let whole = MCMC.trees(inTrace: try String(contentsOf: trees, encoding: .utf8))
        XCTAssertEqual(found.samples?.treeRuns.first?.map { $0.newick }, whole.map { $0.newick })
        let wholeLog = ParameterTrace.traces(fromLogs: [try String(contentsOf: log, encoding: .utf8)])
        XCTAssertEqual(found.samples?.traces.map { $0.name }, wholeLog.map { $0.name })
        XCTAssertEqual(found.samples?.traces.map { $0.runs }, wholeLog.map { $0.runs })
        // what was handed on before is not changed by what is read later
        let earlier = try XCTUnwrap(found.samples)
        try append("40\t-8\t-6\t-2\t((A:1,C:1):1,B:2);\n", to: trees)
        try append("40\t-8\t1.3\tv\n", to: log)

        // while nobody is looking the lines are only counted; the next look takes them all
        found = reader.poll(parsing: false)
        XCTAssertNil(found.samples)
        XCTAssertEqual(found.treeCount, 5)
        XCTAssertEqual(found.parameterSampleCount, 5)
        found = reader.poll(parsing: true)
        XCTAssertEqual(found.samples?.treeRuns.map { $0.count }, [5])
        XCTAssertEqual(found.samples?.traces.last?.runs, [[0.5, 0.7, 0.9, 1.1, 1.3]])
        XCTAssertEqual(earlier.treeRuns.map { $0.count }, [4])
        XCTAssertEqual(earlier.traces.last?.runs, [[0.5, 0.7, 0.9, 1.1]])

        // a second run, and the trees of the elements of a tree on a plate
        try append("Iteration\tpsi\n0\t((A:1,B:1):1,C:2);\n", to: directory.appendingPathComponent("samples_run_2.trees"))
        try append("Iteration\tgene_tree[2]\n0\t((A:1,B:1):1,C:2);\n10\t((A:1,C:1):1,B:2);\n", to: directory.appendingPathComponent("samples_gene_tree_2_run_1.vtrees"))
        try append("Iteration\tgene_tree[1]\n0\t((A:1,B:1):1,C:2);\n", to: directory.appendingPathComponent("samples_gene_tree_1_run_1.vtrees"))
        found = reader.poll(parsing: true)
        XCTAssertEqual(found.samples?.treeRuns.map { $0.count }, [5, 1])
        XCTAssertEqual(found.samples?.elementTraces.map { $0.name }, ["gene_tree[1]", "gene_tree[2]"])
        XCTAssertEqual(found.samples?.elementTraces.map { $0.trees.count }, [1, 2])
    }

    /// The results of a run are out of date once the analysis would give a run something else:
    /// other data, another model, other settings of the chain. Moving a tool does not count.
    func testResultsAreOutOfDateWhenWhatARunIsGivenHasChanged() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        mcmc.burnin = 0
        mcmc.generations = 20

        // a tool that has not run has nothing that is out of date
        XCTAssertNil(mcmc.ranOn)
        XCTAssertFalse(mcmc.resultsAreOutOfDate)
        // what a run is given is the same each time it is made, whatever folder it is written to
        let first = try XCTUnwrap(mcmc.givenNow())
        XCTAssertEqual(first.count, 64)
        XCTAssertEqual(mcmc.givenNow(), first)
        XCTAssertEqual(mcmc.givenNow(), first)

        let finished = expectation(description: "the analysis finishes")
        mcmc.run { _ in finished.fulfill() }
        wait(for: [finished], timeout: 180)
        XCTAssertFalse(numbers.traces.isEmpty)
        XCTAssertEqual(mcmc.ranOn, first, "what the run was given")
        XCTAssertFalse(mcmc.resultsAreOutOfDate)
        XCTAssertNil(numbers.outOfDateRun)
        XCTAssertNil(treeSet.outOfDateRun)

        // moving and renaming tools: the same analysis
        mcmc.frameOnCanvas = NSRect(x: 300, y: 200, width: 50, height: 50)
        numbers.frameOnCanvas = NSRect(x: 400, y: 200, width: 50, height: 50)
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertFalse(mcmc.resultsAreOutOfDate)

        // a setting of the chain
        let changes = MCMC.changes
        mcmc.generations = 40
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertGreaterThan(MCMC.changes, changes)
        XCTAssertTrue(mcmc.resultsAreOutOfDate)
        XCTAssertTrue(numbers.outOfDateRun === mcmc)
        XCTAssertTrue(treeSet.outOfDateRun === mcmc)
        XCTAssertTrue(mcmc.outOfDateRun === mcmc)
        XCTAssertNil(model.outOfDateRun, "a tool before the chain holds none of its results")
        mcmc.generations = 20
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertFalse(mcmc.resultsAreOutOfDate, "as it was again")

        // the model: a prior
        let rate = try XCTUnwrap(model.nodes.compactMap { $0 as? ModelNode }.first { $0.descriptiveName.contains("bl_rate") })
        let before = rate.constantValue
        rate.constantValue = NSNumber(value: 20)
        XCTAssertTrue(mcmc.resultsAreOutOfDate, "a change of the model says of itself that the document changed")
        rate.constantValue = before
        XCTAssertFalse(mcmc.resultsAreOutOfDate)

        // the data: a taxon fewer in the alignment
        let matrix = try XCTUnwrap(model.alignedDataMatrices.first)
        var settings = DataFilter.Settings()
        settings.deletedTaxa = [matrix.taxonNames[0]]
        let fewer = try XCTUnwrap(DataFilter.filter(matrix, settings: settings).matrix)
        XCTAssertEqual(fewer.numTaxa, matrix.numTaxa - 1)
        let given = model.alignedDataMatrices
        model.alignedDataMatrices = [fewer]
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertTrue(mcmc.resultsAreOutOfDate)
        model.alignedDataMatrices = given
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertFalse(mcmc.resultsAreOutOfDate)

        // saved with the document, and gone with the results
        let saved = NSKeyedArchiver.archivedData(withRootObject: analysis)
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: saved) as? Analysis)
        RevImportTests.keptEurope4.append(read)
        let readMCMC = try XCTUnwrap(read.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(readMCMC.ranOn, first)
        XCTAssertFalse(readMCMC.resultsAreOutOfDate)
        readMCMC.generations = 30
        NotificationCenter.default.post(name: .didUpdateDocument, object: read)
        XCTAssertTrue(readMCMC.resultsAreOutOfDate)
        XCTAssertTrue(read.tools.compactMap { $0 as? NumberSet }.first?.outOfDateRun === readMCMC)
        mcmc.generations = 40
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        XCTAssertTrue(mcmc.resultsAreOutOfDate)
        mcmc.clearResults()
        XCTAssertNil(mcmc.ranOn)
        XCTAssertFalse(mcmc.resultsAreOutOfDate, "there are no results")
    }

    /// While a chain runs, its samples reach the tools that show them, and the chain's own thread
    /// does not read them. When the run ends the tools hold all that was sampled.
    func testTheToolsAreGivenTheSamplesWhileTheChainRuns() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        mcmc.burnin = 0
        mcmc.sampleEvery = 1
        mcmc.generations = 60000
        mcmc.deliversSamplesWhileRunning = true

        let finished = expectation(description: "the analysis finishes")
        var outcome: MCMC.RunOutcome?
        var seenWhileRunning: [(trees: Int, samples: Int)] = []
        let started = Date()
        let watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard self.mcmc.isRunning else { return }
            let count = treeSet.trees.count
            if count > 0, count != seenWhileRunning.last?.trees {
                seenWhileRunning.append((count, numbers.traces.first?.runs.first?.count ?? 0))
            }
            // long enough to have been looked at several times
            if Date().timeIntervalSince(started) > 6 { self.mcmc.cancel() }
        }
        mcmc.run { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        watch.invalidate()
        XCTAssertTrue(outcome == .finished || outcome == .stopped, mcmc.log)
        XCTAssertGreaterThanOrEqual(seenWhileRunning.count, 2, "the Tree Set was given trees more than once while the chain ran: \(seenWhileRunning)")
        XCTAssertEqual(seenWhileRunning.map { $0.trees }, seenWhileRunning.map { $0.trees }.sorted(), "and ever more of them")
        XCTAssertTrue(seenWhileRunning.allSatisfy { $0.samples > 0 }, "the Numbers tool was given the parameters with them: \(seenWhileRunning)")
        // at the end, all that was sampled: what a reading of the whole files gives
        let whole = mcmc.readSampledTreesByRun().flatMap { $0 }
        XCTAssertEqual(treeSet.trees.count, whole.count)
        XCTAssertGreaterThan(whole.count, seenWhileRunning.last?.trees ?? 0)
        XCTAssertEqual(treeSet.trees.last?.newick, whole.last?.newick)
        XCTAssertEqual(numbers.traces.first?.runs.first?.count, mcmc.readSampledParameters().first?.runs.first?.count)

        // With nobody looking, the tools are given a first batch (so that they can be opened) and then left until the end.
        mcmc.deliversSamplesWhileRunning = false
        seenWhileRunning = []
        let again = expectation(description: "the analysis finishes again")
        let restarted = Date()
        let watchAgain = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard self.mcmc.isRunning else { return }
            let count = treeSet.trees.count
            if count > 0, count != seenWhileRunning.last?.trees { seenWhileRunning.append((count, 0)) }
            if Date().timeIntervalSince(restarted) > 6 { self.mcmc.cancel() }
        }
        mcmc.run { _ in again.fulfill() }
        wait(for: [again], timeout: 180)
        watchAgain.invalidate()
        XCTAssertLessThanOrEqual(seenWhileRunning.count, 1, "only the first batch while the chain ran: \(seenWhileRunning)")
        XCTAssertEqual(treeSet.trees.count, mcmc.readSampledTreesByRun().flatMap { $0 }.count, "and everything at the end")
        XCTAssertGreaterThan(mcmc.sampledTreeCount, seenWhileRunning.last?.trees ?? 0)
    }

    /// With the samples, the trees and both summaries open in windows, a chain that samples at every
    /// generation does not hold the main thread up for long, and the windows are kept up to date.
    func testLookingAtARunningChainDoesNotHoldUpTheWindow() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let treeSummary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let numberSummary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers, treeSummary, numberSummary]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSummary, from: treeSet, type: .treeSummary)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numberSummary, from: numbers, type: .numberSummary)))
        mcmc.burnin = 0
        mcmc.sampleEvery = 1
        mcmc.generations = 200000
        mcmc.deliversSamplesWhileRunning = true

        let numbersWindow = NumberSetWindowController(tool: numbers)
        let summaryWindow = NumberSetSummaryWindowController(tool: numberSummary)
        numbersWindow.showWindow(nil)
        summaryWindow.showWindow(nil)
        defer { numbersWindow.close(); summaryWindow.close() }
        let treeSetController = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        treeSetController.tool = treeSet
        _ = treeSetController.view
        let summaryController = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        summaryController.tool = treeSummary
        _ = summaryController.view
        var viewer: TreeInspectorWindowController?
        defer { viewer?.close(); summaryController.consensusWindowController?.close() }

        // the main thread is asked to do something every fiftieth of a second: how late it is says how long it was held up
        // (The analysis of this test is in no document, and a change to something no document holds is taken to be
        // a change to the document the user is working in. A document that an earlier test left open is then
        // edited by what this chain does, and the system saves it, on the main thread, at a time of its own
        // choosing: that took 0.4 to 0.8 s, in the middle of this, and is not what is measured here. Such a
        // document is not told of changes while this test runs. That is every document there still is, and
        // not only those the application lists: a document an earlier test made and never showed is one too,
        // and it was the saving of such a one that held the main thread up for 0.7 s when the tests of
        // documents had run before this one.)
        let leftOpen = Document.all.allObjects
        for document in leftOpen {
            NotificationCenter.default.removeObserver(document, name: .didUpdateDocument, object: nil)
            document.updateChangeCount(.changeCleared)
        }
        defer {
            for document in leftOpen {
                NotificationCenter.default.addObserver(document, selector: #selector(Document.didUpdateDocument(notification:)), name: .didUpdateDocument, object: nil)
            }
        }

        var longestWait: TimeInterval = 0
        var lastBeat = Date()
        let beat = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            let now = Date()
            if self.mcmc.isRunning { longestWait = max(longestWait, now.timeIntervalSince(lastBeat)) }
            lastBeat = now
        }
        let finished = expectation(description: "the analysis finishes")
        let started = Date()
        let look = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard self.mcmc.isRunning else { return }
            // the windows of the trees are opened once there are trees
            if viewer == nil, treeSet.trees.count >= 4 {
                viewer = treeSetController.treeInspectorWindowController
                viewer?.showWindow(nil)
                summaryController.showConsensusTree()
            }
            if Date().timeIntervalSince(started) > 10 { self.mcmc.cancel() }
        }
        mcmc.run { _ in finished.fulfill() }
        wait(for: [finished], timeout: 240)
        look.invalidate()
        beat.invalidate()
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))

        let sampled = mcmc.readSampledTreesByRun().flatMap { $0 }.count
        XCTAssertGreaterThan(sampled, 200, "the chain sampled plenty")
        XCTAssertNotNil(viewer, "the viewers were opened while it ran")
        XCTAssertGreaterThan(summaryWindow.refresher.timesDone, 1, "the summary of the numbers was worked out again as samples came")
        XCTAssertGreaterThan(summaryController.consensusTreeCount, 4, "and the consensus was made of more trees than it started with")
        XCTAssertLessThan(longestWait, 0.75, "the main thread was held up for \(longestWait) seconds")
        print("LOOKING AT A RUNNING CHAIN: \(sampled) trees sampled in about ten seconds; the main thread was never held up longer than \(String(format: "%.3f", longestWait)) s; "
              + "numbers summary worked out \(summaryWindow.refresher.timesDone) times; consensus of \(summaryController.consensusTreeCount) trees")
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
            XCTAssertEqual(mcmc.sampledTreeCount, 3)
            XCTAssertEqual(treeSet.trees.count, 3)
            XCTAssertTrue(mcmc.trees.isEmpty, "the MCMC Tool hands its samples on and keeps none")
        }
    }

    func testARunOfSeveralHeatedChains() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(treeSet)
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        mcmc.generations = 40
        mcmc.burnin = 20
        mcmc.sampleEvery = 10
        // one chain in a run is a plain chain
        XCTAssertFalse(mcmc.isCoupled)
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("mymcmc = mcmc(mymodel, monitors, moves, nruns=1, combine=\"none\")"))

        // three chains in each of two runs: a Metropolis-coupled analysis
        mcmc.runs = 2
        mcmc.chains = 3
        mcmc.heatStep = 0.1
        mcmc.swapEvery = 5
        XCTAssertTrue(mcmc.settingsProblems().isEmpty, "\(mcmc.settingsProblems())")
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("mymcmc = mcmcmc(mymodel, monitors, moves, nruns=2, combine=\"none\", nchains=3, deltaHeat=0.1, swapInterval=5)"), text)

        // RevBayes runs it, and what the first chain of each run sampled is read as for plain chains
        let finished = expectation(description: "the analysis finishes")
        var succeeded = false
        mcmc.run { result in
            succeeded = result == .finished
            finished.fulfill()
        }
        wait(for: [finished], timeout: 240)
        XCTAssertTrue(succeeded, mcmc.log)
        let byRun = mcmc.readSampledTreesByRun()
        XCTAssertEqual(byRun.count, 2, "the trees of each run are kept apart")
        XCTAssertEqual(byRun.map { $0.count }, [5, 5], mcmc.log)
        XCTAssertEqual(treeSet.trees.count, 10)
        XCTAssertFalse(mcmc.log.lowercased().contains("error"), mcmc.log)

        // a heat step of nothing would make all the chains the same
        mcmc.heatStep = 0
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("heat step") })
        mcmc.heatStep = 0.1

        // kept with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual([restored.chains, restored.swapEvery], [3, 5])
        XCTAssertEqual(restored.heatStep, 0.1)

        // in the window: the heat and the swaps are of a run with several chains
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        func fields(in view: NSView) -> [NSTextField] {
            return view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
        }
        let all = fields(in: try XCTUnwrap(windowController.window?.contentView))
        let chainsField = try XCTUnwrap(all.first { $0.toolTip?.hasPrefix("The chains in each run.") ?? false })
        let heatField = try XCTUnwrap(all.first { $0.toolTip?.hasPrefix("How much hotter each chain is") ?? false })
        XCTAssertEqual(chainsField.integerValue, 3)
        XCTAssertTrue(heatField.isEnabled)
        // the heat step can be typed a key at a time: the decimal point stays while it is typed
        XCTAssertTrue(try XCTUnwrap(windowController.window).makeFirstResponder(heatField))
        let editor = try XCTUnwrap(heatField.currentEditor())
        for (typed, taken) in [("0", 0.1), ("0.", 0.1), ("0.3", 0.3), ("0.35", 0.35), ("", 0.35), ("2", 2.0), ("0.3", 0.3)] {
            editor.string = typed
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: heatField)
            XCTAssertEqual(editor.string, typed, "what is typed is left as it is")
            XCTAssertEqual(mcmc.heatStep, taken, typed)
        }
        windowController.commitSettings()
        XCTAssertEqual(heatField.doubleValue, 0.3)
        mcmc.heatStep = 0.1
        chainsField.stringValue = "1"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: chainsField)
        XCTAssertEqual(mcmc.chains, 1, "what is typed reaches the tool at once")
        XCTAssertFalse(heatField.isEnabled)
        // no chains and no runs cannot be asked for, nor more than the most: the field is put right as it is typed
        let runsField = try XCTUnwrap(all.first { $0.toolTip?.hasPrefix("The number of independent runs") ?? false })
        let runsBefore = mcmc.runs
        for (field, most) in [(chainsField, MCMC.mostChains), (runsField, MCMC.mostRuns)] {
            XCTAssertEqual(most, 100)
            for (typed, taken) in [("0", 1), ("100", 100), ("101", 100), ("7", 7)] {
                field.stringValue = typed
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
                XCTAssertEqual(field.integerValue, taken, typed)
                XCTAssertEqual(field === chainsField ? mcmc.chains : mcmc.runs, taken, typed)
            }
        }
        runsField.stringValue = String(runsBefore)
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: runsField)
        chainsField.stringValue = "1"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: chainsField)

        // and a script that asks for heated chains is taken up
        let settings = RevAnalysisSettings()
        settings.chains = 4
        settings.heatStep = 0.25
        settings.swapEvery = 20
        mcmc.adopt(settings)
        XCTAssertEqual(mcmc.analysisCall, "mcmcmc(mymodel, monitors, moves, nruns=2, combine=\"none\", nchains=4, deltaHeat=0.25, swapInterval=20)")
    }

    func testTheChainStopsByTheRulesItIsGiven() throws {
        try buildGTRGamma()
        mcmc.generations = 400_000
        mcmc.burnin = 200
        mcmc.sampleEvery = 10
        func run() throws -> String {
            let finished = expectation(description: "the analysis finishes")
            var succeeded = false
            mcmc.run { result in
                succeeded = result == .finished
                finished.fulfill()
            }
            wait(for: [finished], timeout: 300)
            XCTAssertTrue(succeeded, mcmc.log)
            return mcmc.log
        }
        // no rule: the script runs its length
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("stop_rules"))

        // an effective sample size to reach: RevBayes looks every 250 generations (rounded up to whole samples)
        mcmc.stopAtESS = 20
        mcmc.checkEvery = 245
        XCTAssertEqual(mcmc.effectiveCheckEvery, 250)
        var text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("stop_rules[1] = srMinESS(20.0, filename=") || text.contains("stop_rules[1] = srMinESS(20, filename="), text)
        XCTAssertTrue(text.contains("frequency=250)"), text)
        XCTAssertTrue(text.contains("mymcmc.run(generations=400000, rules=stop_rules)"), text)
        var log = try run()
        var early = try XCTUnwrap(mcmc.stoppedEarly, log)
        XCTAssertLessThan(early.generation, 400_000)
        XCTAssertEqual(early.generation % 250, 0, "it stopped where RevBayes looked")
        XCTAssertTrue(log.contains("The chain was stopped at generation \(early.generation) of 400000: it had converged"), log)
        // what was sampled goes as far as the chain went, and no further
        let last = try XCTUnwrap(MCMC.lastIteration(inLog: try XCTUnwrap(mcmc.outputDirectory).appendingPathComponent("samples.log")))
        XCTAssertEqual(last, early.generation)
        XCTAssertEqual(mcmc.readSampledTreesByRun().first?.count, early.generation / 10 + 1)

        // between two runs: the potential scale reduction factor, as well
        mcmc.runs = 2
        mcmc.stopAtPSRF = 1.5
        XCTAssertTrue(mcmc.settingsProblems().isEmpty, "\(mcmc.settingsProblems())")
        text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("stop_rules[2] = srGelmanRubin(1.5, filename="), text)
        log = try run()
        early = try XCTUnwrap(mcmc.stoppedEarly, log)
        XCTAssertLessThan(early.generation, 400_000)
        XCTAssertEqual(mcmc.readSampledTreesByRun().map { $0.count }, [early.generation / 10 + 1, early.generation / 10 + 1])
        mcmc.runs = 1
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("two runs") })
        mcmc.stopAtPSRF = 0

        // a time allowed, with a rule that is never met: the tool keeps the time
        mcmc.stopAtESS = 1e9
        mcmc.stopAfterMinutes = 0.02
        text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("stop_rules[2] = srMaxTime(0.02, unit=\"minutes\")"), text)
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).setupText.contains("srMaxTime"), "in the GUI the tool keeps the time itself")
        let began = Date()
        log = try run()
        early = try XCTUnwrap(mcmc.stoppedEarly, log)
        XCTAssertTrue(early.reason.contains("time allowed"), early.reason)
        XCTAssertLessThan(Date().timeIntervalSince(began), 60)

        // the parameters have to be recorded for RevBayes to read
        mcmc.monitor(.parameters).isEnabled = false
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("monitor of the parameters") })
        mcmc.monitor(.parameters).isEnabled = true

        // kept with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual([restored.stopAtESS, restored.stopAfterMinutes], [1e9, 0.02])
        XCTAssertEqual(restored.checkEvery, 245)

        // in the window: an empty field is a rule that is not asked for
        mcmc.stopAtESS = 200
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        func fields(in view: NSView) -> [NSTextField] {
            return view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
        }
        let essField = try XCTUnwrap(fields(in: try XCTUnwrap(windowController.window?.contentView)).first { $0.toolTip?.contains("srMinESS") ?? false })
        XCTAssertEqual(essField.stringValue, "200")
        essField.stringValue = ""
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: essField)
        XCTAssertEqual(mcmc.stopAtESS, 0)

        // A number of a thousand or more is shown without a separator of thousands. The fields
        // are read back from their text when another field is typed in, and "1,000" was read as 1.
        let all = fields(in: try XCTUnwrap(windowController.window?.contentView))
        let minutesField = try XCTUnwrap(all.first { $0.toolTip?.contains("srMaxTime") ?? false })
        let heatField = try XCTUnwrap(all.first { $0.toolTip?.contains("deltaHeat") ?? false })
        essField.doubleValue = 1000
        minutesField.doubleValue = 1440
        heatField.doubleValue = 1250.5
        XCTAssertEqual([essField.stringValue, minutesField.stringValue], ["1000", "1440"])
        XCTAssertEqual(heatField.stringValue, "1250.5")
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: essField)
        XCTAssertEqual(mcmc.stopAtESS, 1000)
        XCTAssertEqual(mcmc.stopAfterMinutes, 1440)
        XCTAssertEqual(mcmc.heatStep, 1250.5)
        windowController.commitSettings()
        XCTAssertEqual([mcmc.stopAtESS, mcmc.stopAfterMinutes, mcmc.heatStep], [1000, 1440, 1250.5])
        XCTAssertEqual([essField.stringValue, minutesField.stringValue], ["1000", "1440"])
    }

    /// What is typed in a cell of the moves or of the monitors is read from its digits. What is
    /// not a number leaves the cell as it was: "10,000" is not read as 10, and a word does not
    /// leave a move out.
    func testTheCellsOfTheMovesAndMonitorsKeepTheirValueWhenTextIsNotANumber() {
        XCTAssertEqual(MCMCWindowController.weight(typed: "2.5", keeping: 1), 2.5)
        XCTAssertEqual(MCMCWindowController.weight(typed: " 0 ", keeping: 1), 0, "a move can be left out on purpose")
        XCTAssertEqual(MCMCWindowController.weight(typed: "-3", keeping: 1), 0)
        for text in ["", "abc", "0,5", "1,000", "two"] { XCTAssertEqual(MCMCWindowController.weight(typed: text, keeping: 4), 4, text) }
        XCTAssertEqual(MCMCWindowController.every(typed: "10000", keeping: 10), 10000)
        XCTAssertEqual(MCMCWindowController.every(typed: "0", keeping: 10), 1)
        XCTAssertEqual(MCMCWindowController.every(typed: "-5", keeping: 10), 1)
        for text in ["", "abc", "10,000", "1e6", "2.5", "99999999999999999999"] { XCTAssertEqual(MCMCWindowController.every(typed: text, keeping: 10), 10, text) }
    }

    /// The two colors of the model canvas in the settings are used: a clamped variable is
    /// filled with the one, and the arrows of the model are drawn in the other.
    func testTheClampedNodeColorAndTheArrowColorOfTheSettingsAreUsed() {
        typealias Item = ModelCanvasItemViewController
        XCTAssertEqual(Item.fill(background: .white, clampedColor: .yellow, isClamped: true), .yellow)
        XCTAssertEqual(Item.fill(background: .white, clampedColor: .yellow, isClamped: false), .white)
        XCTAssertNotEqual(Item.fill(background: .white, clampedColor: nil, isClamped: true), .white, "no color: a shade away from the canvas")
        XCTAssertEqual(ArrowViewController.color(of: .modelParameter, modelArrowColor: .blue), .blue)
        XCTAssertEqual(ArrowViewController.color(of: .modelParameter, modelArrowColor: nil), Connector.getColor(type: .modelParameter))
        XCTAssertEqual(ArrowViewController.color(of: .treedata, modelArrowColor: .blue), Connector.getColor(type: .treedata), "the arrows of the main canvas keep their colors")
    }

    /// A number that is too large to be held is refused where it is typed or read: it does not
    /// stop the application.
    func testNumbersThatAreTooLargeAreRefused() throws {
        // a constant that is typed
        XCTAssertThrowsError(try ModelConstantController.parseTypedConstant("1, 1e30", type: "Natural", dimension: 1)) { error in
            XCTAssertEqual(error.localizedDescription, "1e30 is not a value of type Natural.")
        }
        XCTAssertEqual(try ModelConstantController.parseTypedConstant("1, 1e3", type: "Natural", dimension: 1).valueString, "[1, 1000]")
        XCTAssertNoThrow(try ModelConstantController.parseTypedConstant("1e30", type: "Real", dimension: 1))

        // a script that is read
        let script = """
        seed(1e30)
        v <- v(1, 2, 3)
        w <- v[1e30]
        n <- 1e30
        for (i in 1e30:1e30) { z[i] <- 1 }
        k ~ dnPoisson(2)
        k.clamp(1e30)
        rate ~ dnExponential(10)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.nodes.contains { $0.parameterName == "rate" }, imported.notesText)

        // the settings of the chain
        try buildGTRGamma()
        mcmc.updateMoves()
        XCTAssertEqual(mcmc.settingsProblems(), [])
        mcmc.generations = Int.max
        mcmc.burnin = Int.max
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.hasPrefix("A number of generations is too large.") }, "\(mcmc.settingsProblems())")
        mcmc.generations = 1000
        mcmc.burnin = 100
        XCTAssertEqual(mcmc.settingsProblems(), [])
    }

    /// With the marginal likelihood estimated in place of sampling the chain, the chain is not
    /// run: its settings cannot be changed in the window, and they are not judged before the run.
    func testTheSettingsOfTheChainAreSetAsideWhenTheChainIsNotSampled() throws {
        try buildGTRGamma()
        XCTAssertTrue(mcmc.samplesChain)
        XCTAssertEqual(mcmc.settingsProblems(), [])
        let windowController = MCMCWindowController(tool: mcmc)
        _ = windowController.window
        windowController.showWhichSettingsApply()
        let always = windowController.chainControls.filter { $0.isEnabled }
        XCTAssertGreaterThanOrEqual(always.count, 9, "the generations, the burn-in, the runs, the monitors and so on")

        // settings that would be refused of a chain that is sampled
        for monitor in mcmc.monitors { monitor.isEnabled = false }
        mcmc.stopAtPSRF = 1.01
        XCTAssertTrue(mcmc.settingsProblems().contains("No monitor is switched on, so nothing would be recorded."))
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("it takes two runs or more") })

        let setting = MarginalLikelihoodSetting()
        setting.isEnabled = true
        setting.insteadOfChain = true
        mcmc.marginal = setting
        XCTAssertFalse(mcmc.samplesChain)
        XCTAssertEqual(mcmc.settingsProblems(), [], "what the chain is not run with is not judged")
        windowController.showWhichSettingsApply()
        XCTAssertEqual(windowController.chainControls.filter { $0.isEnabled }.count, 0)

        // the marginal likelihood after the chain: the chain is sampled again
        let after = MarginalLikelihoodSetting()
        after.isEnabled = true
        mcmc.marginal = after
        XCTAssertTrue(mcmc.samplesChain)
        windowController.showWhichSettingsApply()
        // (and one more than at first: with a rule to stop by, how often it is looked at)
        XCTAssertEqual(windowController.chainControls.filter { $0.isEnabled }.count, always.count + 1)
        XCTAssertFalse(mcmc.settingsProblems().isEmpty)
    }

    func testAChainThatSamplesThePriorsAlone() throws {
        try buildGTRGamma()
        mcmc.generations = 200
        mcmc.burnin = 50
        mcmc.sampleEvery = 10
        func likelihoods() throws -> [Double] {
            let finished = expectation(description: "the analysis finishes")
            var succeeded = false
            mcmc.run { result in
                succeeded = result == .finished
                finished.fulfill()
            }
            wait(for: [finished], timeout: 240)
            XCTAssertTrue(succeeded, mcmc.log)
            let trace = try XCTUnwrap(mcmc.readSampledParameters().first { $0.name == "Likelihood" }, "\(mcmc.readSampledParameters().map { $0.name })")
            return trace.runs.flatMap { $0 }
        }
        // with its data, the model has a likelihood
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("ignoreAllData"))
        let withData = try likelihoods()
        XCTAssertTrue(withData.allSatisfy { $0 < -1 }, "\(withData.prefix(5))")
        XCTAssertFalse(mcmc.log.contains("priors alone"))

        // with the data left out, the likelihood takes no part: the chain samples the priors
        mcmc.ignoresData = true
        let text = try mcmc.script(outputDirectory: directory).text
        let lines = text.components(separatedBy: "\n")
        let made = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("mymodel = model(") })
        XCTAssertEqual(lines[made + 1], "mymodel.ignoreAllData()")
        let withoutData = try likelihoods()
        XCTAssertEqual(withoutData.count, withData.count)
        XCTAssertTrue(withoutData.allSatisfy { $0 == 0 }, "\(withoutData.prefix(5))")
        XCTAssertTrue(mcmc.log.contains("these are samples from the priors alone"), mcmc.log)

        // kept with the document, and shown in the window
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertTrue(restored.ignoresData)
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        func buttons(in view: NSView) -> [NSButton] {
            return view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
        }
        let box = try XCTUnwrap(buttons(in: try XCTUnwrap(windowController.window?.contentView)).first { $0.title.hasPrefix("Sample the priors alone") })
        XCTAssertEqual(box.state, .on)
        box.performClick(nil)
        XCTAssertFalse(mcmc.ignoresData)
    }

    func testARunIsTakenUpAgainFromItsCheckpoint() throws {
        try buildGTRGamma()
        mcmc.generations = 300
        mcmc.burnin = 50
        mcmc.sampleEvery = 10
        func run(resuming: Bool = false) -> MCMC.RunOutcome {
            let finished = expectation(description: "the analysis finishes")
            var outcome = MCMC.RunOutcome.stopped
            mcmc.run(resuming: resuming) { result in
                outcome = result
                finished.fulfill()
            }
            wait(for: [finished], timeout: 240)
            return outcome
        }
        func iterations() throws -> [Int] {
            let log = try String(contentsOf: try XCTUnwrap(mcmc.outputDirectory).appendingPathComponent("samples.log"), encoding: .utf8)
            return log.components(separatedBy: "\n").compactMap { Int($0.components(separatedBy: "\t")[0]) }
        }
        // no checkpoint is written unless it is asked for
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("checkpoint"))
        XCTAssertNil(mcmc.checkpointGeneration)
        XCTAssertFalse(mcmc.canResume)

        // the state of the chain every hundred generations
        mcmc.checkpointEvery = 100
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("mymcmc.run(generations=300, checkpointFile=\"\(directory.appendingPathComponent("samples.state").path)\", checkpointInterval=100)"), text)
        XCTAssertEqual(run(), .finished, mcmc.log)
        XCTAssertEqual(mcmc.checkpointGeneration, 300)
        XCTAssertEqual(try iterations(), Array(stride(from: 0, through: 300, by: 10)))
        XCTAssertFalse(mcmc.canResume, "the chain has run its length")
        let folder = try XCTUnwrap(mcmc.outputDirectory)

        // a longer chain is asked for: the run goes on from where its state was written, in the same files
        mcmc.generations = 600
        XCTAssertTrue(mcmc.canResume)
        XCTAssertEqual(run(resuming: true), .finished, mcmc.log)
        XCTAssertEqual(mcmc.outputDirectory, folder, "the files of the run are kept and added to")
        XCTAssertTrue(mcmc.log.contains("Taken up again from the state written at generation 300 of 600"), mcmc.log)
        XCTAssertFalse(mcmc.log.contains("mymcmc.burnin(") && mcmc.log.contains("Burn-in: generation"), "no burn-in a second time")
        XCTAssertEqual(try iterations(), Array(stride(from: 0, through: 600, by: 10)), "every generation sampled once, in order")
        XCTAssertEqual(mcmc.readSampledTreesByRun().first?.count, 61)
        XCTAssertEqual(mcmc.checkpointGeneration, 600)

        // a run of the whole analysis takes it up when that is asked for in the tool's window, once
        mcmc.generations = 800
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        func buttons(in view: NSView) -> [NSButton] {
            return view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
        }
        let box = try XCTUnwrap(buttons(in: try XCTUnwrap(windowController.window?.contentView)).first { $0.title.hasPrefix("Continue the last run") })
        XCTAssertTrue(box.isEnabled)
        XCTAssertEqual(box.title, "Continue the last run from its checkpoint (generation 600)")
        box.performClick(nil)
        XCTAssertTrue(mcmc.resumesNextRun)
        XCTAssertEqual(run(resuming: mcmc.resumesNextRun && mcmc.canResume), .finished, mcmc.log)
        XCTAssertFalse(mcmc.resumesNextRun, "asked for one run at a time")
        XCTAssertEqual(try iterations().last, 800)
        XCTAssertEqual(try iterations().count, 81)

        // a run that is not taken up starts afresh, in a folder of its own
        XCTAssertEqual(run(), .finished, mcmc.log)
        XCTAssertNotEqual(mcmc.outputDirectory, folder)
        XCTAssertEqual(try iterations(), Array(stride(from: 0, through: 800, by: 10)))

        // kept with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(restored.checkpointEvery, 100)
    }

    func testTheWindowHasAHelpButtonThatOpensItsPageOfTheHelpBook() throws {
        // the help book is in the application, under the name the application gives for it
        let book = try XCTUnwrap(Bundle.main.url(forResource: "RevBayes", withExtension: "help"))
        let about = try XCTUnwrap(NSDictionary(contentsOf: book.appendingPathComponent("Contents/Info.plist")))
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookFolder") as? String, "RevBayes.help")
        XCTAssertEqual(HelpButton.bookName, about["CFBundleIdentifier"] as? String)
        let pages = book.appendingPathComponent("Contents/Resources/en.lproj")
        for name in ["index.html", "mcmc-tool.html", "help.css", try XCTUnwrap(about["HPDBookIndexPath"] as? String), try XCTUnwrap(about["HPDBookCSIndexPath"] as? String)] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: pages.appendingPathComponent(name).path), name)
        }
        XCTAssertTrue(HelpButton.anchorsInBook.isSuperset(of: ["mcmc-tool", "mcmc-settings", "mcmc-moves", "mcmc-monitors", "mcmc-model-testing"]), "\(HelpButton.anchorsInBook)")

        // the window has the button, at its lower left, and the button opens a page that is there
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.appearance = NSAppearance(named: .aqua)
        windowController.window?.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let window = try XCTUnwrap(windowController.window)
        let button = try XCTUnwrap(HelpButton.button(in: window))
        XCTAssertEqual(button.anchor, "mcmc-tool")
        XCTAssertTrue(HelpButton.anchorsInBook.contains(button.anchor))
        XCTAssertEqual(button.bezelStyle, .helpButton)
        let content = try XCTUnwrap(window.contentView)
        let place = button.convert(button.bounds, to: content)
        XCTAssertLessThan(place.minX, 30, "at the left")
        XCTAssertLessThan(content.isFlipped ? content.bounds.height - place.maxY : place.minY, 20, "at the foot")
        // what the window shows is above the strip the button stands in, not under it
        let tabs = try XCTUnwrap(content.subviews.first { $0 is NSTabView })
        // (a tab view's frame reaches a little beyond what it draws: its alignment rectangle is what is laid out)
        XCTAssertEqual(tabs.alignmentRect(forFrame: tabs.frame).height, content.bounds.height - HelpButton.stripHeight, accuracy: 1)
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

        // what is typed in a field is the tool's at once: the analysis may be started (from the
        // menu, say) while the field is still being edited
        func fields(in view: NSView) -> [NSTextField] {
            return view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
        }
        let runsField = try XCTUnwrap(fields(in: try XCTUnwrap(windowController.window?.contentView)).first { $0.toolTip?.hasPrefix("The number of independent runs") ?? false })
        XCTAssertEqual(mcmc.runs, 1)
        runsField.stringValue = "3"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: runsField)
        XCTAssertEqual(mcmc.runs, 3, "without leaving the field")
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

    func testTheMarginalLikelihoodIsEstimatedAfterTheChain() throws {
        try buildGTRGamma()
        mcmc.generations = 40
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("powerPosterior"), "not unless it is asked for")
        XCTAssertTrue(mcmc.hasDefaultSettings == false)

        let setting = MarginalLikelihoodSetting()
        setting.isEnabled = true
        setting.stones = 4
        setting.generations = 30
        setting.burnin = 20
        setting.sampleEvery = 5
        mcmc.marginal = setting
        let written = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(written.contains("mymcmc.run(generations=40)"), written)
        XCTAssertTrue(written.contains("cats=4, alpha=0.2, sampleFreq=5)"), written)
        XCTAssertTrue(written.contains("pow_p.burnin(generations=20, tuningInterval=2)\npow_p.run(generations=30)\nss = steppingStoneSampler("), written)

        let finished = expectation(description: "the analysis finishes")
        var result: MCMC.RunOutcome?
        mcmc.run { outcome in
            result = outcome
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        XCTAssertEqual(result, .finished, mcmc.log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(MCMC.marginalBurninFolderName).path), "what the burn-in noted of its progress is removed")
        let runFolder = try XCTUnwrap(mcmc.outputDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runFolder.appendingPathComponent(MCMC.marginalBurninFolderName).path))
        XCTAssertEqual(MCMC.marginalProgress(in: runFolder, stones: 4, generations: 30)?.completed, 4, "the four stones are counted from their files")
        let estimate = try XCTUnwrap(mcmc.marginalLikelihood, mcmc.log)
        XCTAssertLessThan(estimate.steppingStone, 0)
        XCTAssertLessThan(estimate.pathSampling, 0)
        XCTAssertEqual(estimate.steppingStone, estimate.pathSampling, accuracy: 50, "two estimates of one thing")
        XCTAssertTrue(mcmc.log.contains("The marginal likelihood (log): stepping-stone"), mcmc.log)
        XCTAssertGreaterThan(mcmc.sampledParameterCount, 0, "the chain was sampled too, and its samples are not those of the stones")
        XCTAssertEqual(mcmc.readSampledParameters().first?.runs.first?.count, 5, "the log of the chain has only the chain")

        // kept with the document, with its settings
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: mcmc!)) as? MCMC)
        XCTAssertEqual(copy.marginal.stones, 4)
        XCTAssertEqual(copy.marginal.isEnabled, true)
        XCTAssertEqual(copy.marginalLikelihood?.steppingStone, estimate.steppingStone)

        // in place of the chain
        setting.insteadOfChain = true
        mcmc.marginal = setting
        let only = try mcmc.script(outputDirectory: directory).text
        XCTAssertFalse(only.contains("mymcmc.run("), only)
        XCTAssertTrue(only.contains("pow_p.run(generations=30)"), only)
    }

    func testTheScriptsOwnSortingOfTaxaIntoCladesIsFollowed() throws {
        let names = try XCTUnwrap(readData.alignedDataMatrices.first).taxonNames
        let imported = model.readRev("""
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa = data.names()
        outgroup = ["\(names[0])", "\(names[1])"]
        i = 1
        for (j in 1:taxa.size()) {
            found = false
            for (k in 1:outgroup.size()) {
                if (outgroup[k] == taxa[j].getSpeciesName()) {
                    found = true
                    break
                }
            }
            if (found == false) {
                ingroup[i] = taxa[j].getSpeciesName()
                i += 1
            }
        }
        for (j in 1:taxa.size()) {
            if (outgroup.contains(taxa[j].getSpeciesName()) == false) {
                others[m++] = taxa[j]
            }
        }
        clade_ingroup = clade(ingroup)
        clade_outgroup = clade(outgroup)
        clade_others = clade(others)
        clade_constraints = [clade_ingroup, clade_outgroup]
        topology ~ dnUniformTopology(taxa=taxa, constraints=clade_constraints, rooted=TRUE)
        age := tmrca(topology, clade_others)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        let ingroup = "clade(" + names.dropFirst(2).map { "\"\($0)\"" }.joined(separator: ", ") + ")"
        let outgroup = "clade(\"\(names[0])\", \"\(names[1])\")"
        XCTAssertTrue(text.contains("constraints=v(\(ingroup), \(outgroup))"), text)
        XCTAssertTrue(text.contains(ingroup + ")") || text.contains("clade=" + ingroup), "the taxa that are not of the outgroup, found the other way: " + text)
    }

    func testDataAreSimulatedFromThePosterior() throws {
        try buildGTRGamma()
        mcmc.generations = 60
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("posteriorPredictiveSimulation"), "not unless it is asked for")
        mcmc.simulatesFromPosterior = true
        mcmc.simulationThinning = 2
        let written = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(written.contains("monitors.append( mnStochasticVariable(filename="), written)
        XCTAssertTrue(written.contains("pps.run(thinning=2)"), written)

        let finished = expectation(description: "the analysis finishes")
        var result: MCMC.RunOutcome?
        mcmc.run { outcome in
            result = outcome
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        XCTAssertEqual(result, .finished, mcmc.log)
        let sets = mcmc.simulatedDataSets()
        XCTAssertGreaterThanOrEqual(sets.count, 2, mcmc.log)
        XCTAssertEqual(mcmc.simulatedDataSetCount, sets.count)
        // each is a folder with the data that were drawn, which can be read as data are
        let files = try FileManager.default.contentsOfDirectory(at: try XCTUnwrap(sets.first), includingPropertiesForKeys: nil)
        let drawn = try readData.readMatrixDataTask(try XCTUnwrap(files.first, "\(sets)"))
        XCTAssertEqual(drawn.first?.numTaxa, 5)
        XCTAssertTrue(mcmc.log.contains("data sets were simulated from the posterior"), mcmc.log)
        XCTAssertEqual(mcmc.readSampledParameters().first?.runs.first?.count, 7, "the log of the chain is as it is without the simulation")

        // the observed data are compared with the simulated data, statistic by statistic
        XCTAssertTrue(written.contains("pps_data <- readDiscreteCharacterData("), written)
        XCTAssertTrue(written.contains("fnTajimasD(pps_data)"), written)
        let tests = mcmc.predictiveTests
        XCTAssertEqual(tests.count, MCMC.alignmentStatistics.count, mcmc.log)
        let invariant = try XCTUnwrap(tests.first { $0.statistic == "Number Invariant Sites" })
        XCTAssertEqual(invariant.observed, invariant.observed.rounded())
        XCTAssertGreaterThanOrEqual(invariant.lower + invariant.upper, 1.0 - 1e-9)
        XCTAssertTrue((0...1).contains(invariant.twoTailed))
        let folder = try XCTUnwrap(mcmc.outputDirectory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(MCMC.predictiveTestFileName).path))
        XCTAssertTrue(MCMCWindowController.text(of: tests).contains("Number Invariant Sites"))

        // the arithmetic of a test: three of four simulated values are below the observed one, one is equal
        let made = MCMC.predictiveTests(simulated: "A,B\n1,5\n2,5\n3,5\n4,5\n", observed: "A,B\n4,7\n")
        XCTAssertEqual(made.map { $0.statistic }, ["A", "B"])
        XCTAssertEqual(made[0].lower, 1.0, accuracy: 1e-9)
        XCTAssertEqual(made[0].upper, 0.25, accuracy: 1e-9)
        XCTAssertEqual(made[0].twoTailed, 0.5, accuracy: 1e-9)
        XCTAssertEqual(made[0].midpoint, 0.875, accuracy: 1e-9)
        XCTAssertEqual(made[0].effectSize, 1.5 / 1.2909944487, accuracy: 1e-6)
        XCTAssertEqual(made[1].upper, 0.0, accuracy: 1e-9)
        XCTAssertTrue(made[1].effectSize.isInfinite, "no simulated value differs from another, and the observed one from all")

        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: mcmc!)) as? MCMC)
        XCTAssertEqual(copy.predictiveTests.count, tests.count)
        XCTAssertEqual(copy.predictiveTests.first?.statistic, tests.first?.statistic)
        XCTAssertTrue(copy.simulatesFromPosterior)
        XCTAssertEqual(copy.simulationThinning, 2)
    }

    func testParametersGoToTheNumbersTool() throws {
        try buildGTRGamma()
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(numbers)
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        XCTAssertEqual(mcmc.outlets.map { $0.type }, [.treedata, .parameterSamples, .histories, .sampledAlignments])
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
        XCTAssertEqual(mcmc.sampledTreeCount, 10, "the trees of both runs")
        XCTAssertTrue(mcmc.trees.isEmpty, "the MCMC Tool keeps none of them")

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
        XCTAssertEqual(windowController.numberOfRows(in: NSTableView()), 10, "one line for each sample of each run")
    }

    /// While a chain runs the Numbers tool is given more samples. Its window keeps the sample that
    /// is at the top, the samples that are selected, and its columns as they are.
    func testTheNumbersWindowKeepsItsPlaceWhenMoreSamplesArrive() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis ?? Analysis(name: "numbers"))
        func series(_ count: Int, from start: Double) -> [Double] { return (0..<count).map { start + Double($0) } }
        numbers.burninFraction = 0
        numbers.traces = [ParameterTrace(name: "alpha", runs: [series(200, from: 0), series(200, from: 1000)]),
                          ParameterTrace(name: "beta", runs: [series(200, from: 5000), series(200, from: 6000)])]
        let windowController = NumberSetWindowController(tool: numbers)
        windowController.showWindow(nil)
        defer { windowController.close() }
        windowController.window?.layoutIfNeeded()
        let table = windowController.table
        XCTAssertEqual(table.numberOfRows, 400)
        let columns = table.tableColumns
        columns.last?.width = 173      // as the user left it

        // looking at the second run: its sample 31 at the top, samples 35 and 36 selected
        let top = 200 + 30
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: top).minY))
        table.selectRowIndexes(IndexSet([200 + 34, 200 + 35]), byExtendingSelection: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(table.rows(in: table.visibleRect).location, top)

        // both runs have sampled fifty more: the lines of the second run are fifty further down
        numbers.traces = [ParameterTrace(name: "alpha", runs: [series(250, from: 0), series(250, from: 1000)]),
                          ParameterTrace(name: "beta", runs: [series(250, from: 5000), series(250, from: 6000)])]
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(table.numberOfRows, 500)
        let nowAtTop = table.rows(in: table.visibleRect).location
        XCTAssertEqual(windowController.rows[nowAtTop].run, 2)
        XCTAssertEqual(windowController.rows[nowAtTop].sample, 31, "the same sample is at the top")
        XCTAssertEqual(table.selectedRowIndexes.map { "\(windowController.rows[$0].run):\(windowController.rows[$0].sample)" }, ["2:35", "2:36"])
        XCTAssertEqual(windowController.text(row: nowAtTop, column: "p0"), windowController.text(row: 250 + 30, column: "p0"))
        // the columns are the ones there were, not made again
        XCTAssertEqual(table.tableColumns.count, columns.count)
        XCTAssertTrue(zip(table.tableColumns, columns).allSatisfy { $0 === $1 })
        XCTAssertEqual(table.tableColumns.last?.width, 173)

        // another parameter: the columns are made anew
        numbers.traces += [ParameterTrace(name: "gamma", runs: [series(250, from: 0), series(250, from: 0)])]
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(table.tableColumns.count, columns.count + 1)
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

        // a move that is switched off leaves its variable without one: the tool says so, as a
        // warning, and can still run (RevBayes keeps such a variable at its starting value)
        try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" }).isEnabled = false
        XCTAssertEqual(mcmc.unresolvedReasons, [])
        XCTAssertEqual(mcmc.settingsWarnings(), ["No move is switched on for alpha, so it keeps its starting value throughout the run."])
        let warned = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(warned.canRun, warned.report)
        XCTAssertEqual(warned.warnings.filter { $0.tool === mcmc }.map { $0.message }, mcmc.settingsWarnings())
        try XCTUnwrap(mcmc.moves.first { $0.variable == "alpha" }).isEnabled = true
        XCTAssertEqual(mcmc.settingsWarnings(), [])
        // a History Set joined to the tool: the alignment of the model is fixed (dnPhyloCTMC), and the
        // substitutions at every site are recorded for it (mnCTMCStochasticMap). No warning.
        XCTAssertFalse(mcmc.modelHasHistories)
        XCTAssertTrue(mcmc.modelHasFixedHistories)
        XCTAssertFalse(mcmc.listsMappingsMonitor, "the list of the monitors has no line for the mappings until a tool is joined")
        let histories = HistorySet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(histories)
        analysis.arrows.append(try XCTUnwrap(Connection(to: histories, from: mcmc, type: .histories)))
        XCTAssertEqual(mcmc.historiesEvery, 100)
        XCTAssertTrue(mcmc.listsMappingsMonitor)
        XCTAssertEqual(mcmc.settingsWarnings(), [])
        let withHistories = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(withHistories.canRun, withHistories.report)
        XCTAssertFalse(withHistories.report.contains("Stochastic Mapping Tool stays empty"), withHistories.report)
        let mapped = try mcmc.script(outputDirectory: directory)
        let stem = directory.appendingPathComponent("samples_history").path
        XCTAssertTrue(mapped.text.contains("monitors.append( mnCTMCStochasticMap(ctmc=seq, filename=\"\(stem)_1.hmap\", printgen=100) )"), mapped.text)
        XCTAssertTrue(mapped.text.contains("monitors.append( mnAlignment(x=seq, filename=\"\(stem)_1.haln\", printgen=100) )"), mapped.text)
        XCTAssertTrue(mapped.text.contains("monitors.append( mnFile(filename=\"\(stem)_tree_1.htrees\", printgen=100, psi) )"), mapped.text)
        XCTAssertFalse(mapped.text.contains("mnTKF91StochasticMap"))
        XCTAssertEqual(mapped.histories.map { $0.name }, ["seq"])
        XCTAssertEqual(mapped.histories.map { $0.tree }, ["psi"])
        XCTAssertEqual(mapped.histories.map { $0.stem }, ["samples_history_1"])
        // (an Alignment Set joined to the tool: the alignment is not sampled, so nothing is recorded for it, and the tool says so)
        let sampledAlignments = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(sampledAlignments)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampledAlignments, from: mcmc, type: .sampledAlignments)))
        XCTAssertEqual(mcmc.settingsWarnings(), ["An Alignment Set Tool is joined to the tool, but the model has no alignment that is sampled (a variable with the distribution dnPhyloTKF91 or dnPhyloPIP). The Alignment Set Tool stays empty."])
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("samples_alignment"), "nothing is written for it")
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).alignments.isEmpty)
        analysis.arrows.removeLast()
        analysis.tools.removeLast()
        analysis.arrows.removeLast()
        analysis.tools.removeLast()
        XCTAssertNil(mcmc.historiesEvery)
        XCTAssertFalse(mcmc.listsMappingsMonitor)
        XCTAssertEqual(mcmc.settingsWarnings(), [])
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("samples_history"), "nothing is written without the tool")
        // with every move off there is nothing to run
        let enabled = mcmc.moves.filter { $0.isEnabled }
        for move in enabled { move.isEnabled = false }
        XCTAssertEqual(mcmc.unresolvedReasons, ["No move is switched on, so nothing would be sampled."])
        XCTAssertEqual(mcmc.settingsWarnings(), [])
        for move in enabled { move.isEnabled = true }
        XCTAssertEqual(mcmc.unresolvedReasons, [])

        // tools that cannot be run yet
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        analysis.tools.append(loop)
        XCTAssertTrue(AnalysisCheck(analysis: analysis).errors.contains { $0.tool === loop && $0.message == "The loop has no tools in it." })
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        XCTAssertEqual(simulate.unresolvedReasons, ["No Model Tool is connected to its inlet."])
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
            XCTAssertTrue(report.contains("Statistical Model Tool: The model is empty."), report)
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
        XCTAssertFalse(treeSet.trees.isEmpty, "the samples taken before the stop are kept")
        XCTAssertEqual(treeSet.trees.count, mcmc.sampledTreeCount)
    }

    /// The program holds one RevBayes, so a second analysis is not started while one is running.
    func testOnlyOneAnalysisRunsAtATime() throws {
        try buildGTRGamma()
        mcmc.generations = 2_000_000    // long enough to be running throughout; it is stopped at the end
        mcmc.burnin = 0

        // a second analysis, in a window of its own
        let other = Analysis(name: "the other analysis")
        let otherData = ReadData(frameOnCanvas: frame, analysis: other)
        otherData.alignedDataMatrices = readData.alignedDataMatrices
        other.tools = [otherData]
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        split.detailViewController.addAnalysisToCanvas(analysis: other)
        let window = try XCTUnwrap(windowController.window)

        XCTAssertNil(AnalysisRunner.runningAnalysis)
        let first = AnalysisRunner(analysis: analysis)
        let finished = expectation(description: "the first analysis finishes")
        var firstOutcome: AnalysisRunner.Outcome?
        first.start { outcome in
            firstOutcome = outcome
            finished.fulfill()
        }
        XCTAssertTrue(first.isRunning)
        XCTAssertTrue(AnalysisRunner.runningAnalysis === analysis)

        // Run in the other window says why not, and starts nothing
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNil(windowController.runner, "the second analysis was not started")
        let sheet = try XCTUnwrap(window.attachedSheet, "the user is told")
        window.endSheet(sheet)

        // and a runner asked directly refuses as well
        var refused: AnalysisRunner.Outcome?
        AnalysisRunner(analysis: other).start { refused = $0 }
        guard case .failed(let message)? = refused else { return XCTFail("the second run was not refused: \(String(describing: refused))") }
        XCTAssertTrue(message.contains("Only one analysis can run at a time"), message)
        XCTAssertTrue(first.isRunning, "the first analysis is undisturbed")

        first.stop()
        wait(for: [finished], timeout: 120)
        guard case .stopped? = firstOutcome else { return XCTFail("the first analysis did not stop cleanly: \(String(describing: firstOutcome))") }
        XCTAssertNil(AnalysisRunner.runningAnalysis, "and then another may run")
    }

    // MARK: - Outgroup

    /// The outgroup is set on the data and goes with it through the analysis:
    /// to the tree of the model, and to the Tree Set and what follows it.
    func testTheOutgroupOfTheDataGoesThroughTheAnalysis() throws {
        try buildGTRGamma()
        let matrix = try XCTUnwrap(model.alignedDataMatrices.first)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, summary]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))

        // unless one is chosen, the outgroup is the first taxon of the alignment
        XCTAssertEqual(matrix.outgroup, ["Human"])
        XCTAssertTrue(matrix.hasDefaultOutgroup)
        XCTAssertEqual(treeSet.outgroup, ["Human"])
        var text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("outgroup=clade(\"Human\")"), text)

        // several taxa can be the outgroup; names that are not in the alignment are passed over
        matrix.outgroupTaxa = ["Gibbon", "Orangutan", "Lemur"]
        XCTAssertEqual(matrix.outgroup, ["Gibbon", "Orangutan"])
        XCTAssertFalse(matrix.hasDefaultOutgroup)
        XCTAssertEqual(matrix.outgroupDescription, "Gibbon, Orangutan")
        XCTAssertEqual(treeSet.outgroup, ["Gibbon", "Orangutan"], "the Tree Set takes the outgroup of the data before it")
        XCTAssertEqual(analysis.upstreamOutgroup(of: summary), ["Gibbon", "Orangutan"])
        text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("topology ~ dnUniformTopology(taxa=taxa_1, outgroup=clade(\"Gibbon\", \"Orangutan\"))"), text)
        matrix.outgroupTaxa = matrix.getActiveTaxaNames()
        XCTAssertEqual(matrix.outgroup, ["Human"], "an outgroup of every taxon says nothing")
        matrix.outgroupTaxa = ["Gibbon", "Orangutan"]

        // saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual((restored.tools.first as? ReadData)?.alignedDataMatrices.first?.outgroup, ["Gibbon", "Orangutan"])

        // a bootstrap replicate has the outgroup of the alignment it is drawn from
        var generator: RandomNumberGenerator = SystemRandomNumberGenerator()
        XCTAssertEqual(try Bootstrap.replicate(of: matrix, using: &generator).outgroup, ["Gibbon", "Orangutan"])

        // RevBayes samples trees in which the outgroup is a group: also an
        // outgroup the data speak against (Human with Gibbon)
        matrix.outgroupTaxa = ["Human", "Gibbon"]
        mcmc.generations = 300
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        let finished = expectation(description: "the chain finishes")
        var outcome: MCMC.RunOutcome?
        mcmc.run { outcome = $0; finished.fulfill() }
        wait(for: [finished], timeout: 120)
        XCTAssertEqual(outcome, .finished, mcmc.log)
        XCTAssertGreaterThan(treeSet.trees.count, 3)
        for tree in treeSet.trees {
            let shown = treeSet.displayTree(tree)
            XCTAssertEqual(shown.root.descendants.count, 2)
            let sides = shown.root.descendants.map { Set($0.passDown().filter { $0.isLeaf }.map { $0.name }) }
            XCTAssertTrue(sides.contains(["Human", "Gibbon"]), "the outgroup is not a group of a sampled tree: \(sides)")
        }
        print("OUTGROUP \(treeSet.trees.count) sampled trees, all with Human and Gibbon together")
        matrix.outgroupTaxa = ["Gibbon", "Orangutan"]

        // the Tree Set can be given an outgroup of its own, which the tools after it then use
        treeSet.outgroupOverride = ["Chimp"]
        XCTAssertEqual(treeSet.outgroup, ["Chimp"])
        XCTAssertEqual(analysis.upstreamOutgroup(of: summary), ["Chimp"])
        let consensus = try XCTUnwrap(summary.consensus())
        XCTAssertFalse(consensus.isRooted)
        XCTAssertTrue(consensus.tree.root.descendants.contains { $0.isLeaf && $0.name == "Chimp" }, "the consensus is rooted on the outgroup of the Tree Set")
        treeSet.outgroupOverride = []
        XCTAssertEqual(treeSet.outgroup, ["Gibbon", "Orangutan"])
    }

    /// Neaten Workspace puts the tools in columns in the order the data goes through them, and can be undone; Home shows the middle of them.
    func testNeatenArrangesTheToolsAndHomeShowsThem() throws {
        let read = ReadTree(frameOnCanvas: NSRect(x: 600, y: 90, width: 50, height: 50), analysis: analysis)
        let upper = TreeSet(frameOnCanvas: NSRect(x: 80, y: 700, width: 50, height: 50), analysis: analysis)
        let lower = TreeSet(frameOnCanvas: NSRect(x: 300, y: 200, width: 50, height: 50), analysis: analysis)
        let last = NumberSet(frameOnCanvas: NSRect(x: 120, y: 420, width: 50, height: 50), analysis: analysis)
        let loose = NumberSet(frameOnCanvas: NSRect(x: 500, y: 650, width: 50, height: 50), analysis: analysis)
        analysis.tools = [read, upper, lower, last, loose]
        analysis.arrows = [try XCTUnwrap(Connection(to: upper, from: read, type: .treedata)),
                           try XCTUnwrap(Connection(to: lower, from: read, type: .treedata)),
                           try XCTUnwrap(Connection(to: last, from: upper, type: .treedata))]
        let before = analysis.tools.map { $0.frameOnCanvas }

        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        let analysisView = split.detailViewController
        _ = analysisView.view
        analysisView.addAnalysisToCanvas(analysis: analysis)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let canvas = try XCTUnwrap(analysisView.canvasViewController)
        let scroll = try XCTUnwrap(canvas.canvasView.enclosingScrollView)

        // the menus have the items, and they are offered when there are tools
        let homeItem = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu?.items.first)
        XCTAssertEqual(homeItem.title, "Home")
        XCTAssertEqual(homeItem.action, #selector(MainWindowController.goHome(_:)))
        let neatenItem = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu?.item(withTitle: "Neaten Workspace"))
        XCTAssertTrue(windowController.validateUserInterfaceItem(homeItem))
        XCTAssertTrue(windowController.validateUserInterfaceItem(neatenItem))
        XCTAssertEqual(analysisView.homeButton?.isEnabled, true, "the Home button of the bar")
        XCTAssertEqual(analysisView.homeButton?.action, #selector(MainWindowController.goHome(_:)))

        // Neaten: columns from left to right in the order of the arrows
        windowController.neatenWorkspace(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let a = read.frameOnCanvas, b = upper.frameOnCanvas, c = lower.frameOnCanvas, d = last.frameOnCanvas, e = loose.frameOnCanvas
        XCTAssertLessThan(a.maxX, b.minX, "the reader is to the left of the tools it gives its trees to")
        XCTAssertEqual(b.minX, c.minX, accuracy: 0.5, "the two that take from it are in one column")
        XCTAssertLessThan(b.maxX, d.minX)
        XCTAssertGreaterThanOrEqual(abs(b.midY - c.midY), 50 + 45 - 0.5, "one above the other, apart")
        XCTAssertGreaterThan(b.midY, c.midY, "in the order from the top they were in")
        XCTAssertEqual(d.midY, b.midY, accuracy: 30, "what follows a tool is beside it")
        // the tool without arrows is in a row below the rest
        XCTAssertLessThan(e.maxY, [a, b, c, d].map { $0.minY }.min()! - 20)
        // on the canvas, of the size they had, and the views are where the tools are
        for (tool, was) in zip(analysis.tools, before) {
            XCTAssertGreaterThanOrEqual(tool.frameOnCanvas.minX, 0)
            XCTAssertGreaterThanOrEqual(tool.frameOnCanvas.minY, 0)
            XCTAssertEqual(tool.frameOnCanvas.size, was.size)
            XCTAssertEqual(try XCTUnwrap(canvas.findVCByTool(tool)).view.frame.origin, tool.frameOnCanvas.origin)
        }
        XCTAssertEqual(a.minX, 30, accuracy: 0.5, "near the left edge")
        XCTAssertEqual(canvas.children.filter { $0 is ArrowViewController }.count, 3, "the arrows are still there")
        // a second time changes nothing
        let neat = analysis.tools.map { $0.frameOnCanvas }
        XCTAssertEqual(analysis.tidyToolFrames().map { $0.frame }, neat)
        // all of it is at the bottom left of the canvas, the same place for every analysis
        XCTAssertEqual(neat.map { $0.minY }.min() ?? 0, 30, accuracy: 0.5)
        XCTAssertEqual(neat.map { $0.minX }.min() ?? 0, 30, accuracy: 0.5)
        // and a window that shows the analysis anew shows that corner
        analysisView.addAnalysisToCanvas(analysis: analysis)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(canvas.showsFirstPlace)
        XCTAssertEqual(scroll.documentVisibleRect.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(scroll.documentVisibleRect.origin.y, 0, accuracy: 0.5)

        // Undo puts every tool back, and Redo arranges them again
        let undoManager = try XCTUnwrap(canvas.undoManager)
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertEqual(undoManager.undoActionName, "Neaten Workspace")
        undoManager.undo()
        XCTAssertEqual(analysis.tools.map { $0.frameOnCanvas }, before)
        XCTAssertEqual(try XCTUnwrap(canvas.findVCByTool(upper)).view.frame.origin, before[1].origin)
        XCTAssertTrue(undoManager.canRedo)
        undoManager.redo()
        XCTAssertEqual(analysis.tools.map { $0.frameOnCanvas }, neat)

        // Home: scrolled away from the tools, it shows the middle of them (or, when they are at an edge of the canvas, that edge)
        let graph = try XCTUnwrap(canvas.graphFrame)
        XCTAssertEqual(graph, neat.reduce(NSRect.null) { $0.union($1) })
        last.frameOnCanvas.origin = NSPoint(x: 3000, y: 2500)
        canvas.reset()
        canvas.fitCanvasToVisibleArea()
        canvas.userScrolledCanvas()
        canvas.canvasView.scroll(.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let wide = try XCTUnwrap(canvas.graphFrame)
        XCTAssertFalse(scroll.documentVisibleRect.contains(NSPoint(x: wide.midX, y: wide.midY)))
        windowController.goHome(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let seen = scroll.documentVisibleRect
        XCTAssertEqual(seen.midX, wide.midX, accuracy: 1.5)
        XCTAssertEqual(seen.midY, wide.midY, accuracy: 1.5)
        // and it stays there when the window is laid out again
        canvas.fitCanvasToVisibleArea()
        XCTAssertEqual(scroll.documentVisibleRect.midX, wide.midX, accuracy: 1.5)

        // a loop is drawn around the tools that are in it, and the others are kept out of it
        // (a tool is in a loop when it lies within it: the loop is drawn around two of them, as they were arranged)
        for (tool, frame) in zip(analysis.tools, neat) { tool.frameOnCanvas = frame }
        let loop = Loop(frameOnCanvas: neat[1].union(neat[3]).insetBy(dx: -20, dy: -20), analysis: analysis, index: "i")
        analysis.tools.append(loop)
        canvas.reset()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(loop.embeddedNodes.count, 2, "the two tools are in the loop")
        // moved about, so that there is something to arrange
        read.frameOnCanvas.origin.y += 300
        loose.frameOnCanvas.origin = NSPoint(x: 700, y: 700)
        canvas.reset()
        windowController.neatenWorkspace(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(loop.frameOnCanvas.contains(upper.frameOnCanvas))
        XCTAssertTrue(loop.frameOnCanvas.contains(last.frameOnCanvas))
        for outside in [read, lower, loose] {
            XCTAssertFalse(loop.frameOnCanvas.intersects(outside.frameOnCanvas), "\(outside.descriptiveName) is not in the loop")
        }
        XCTAssertLessThan(read.frameOnCanvas.maxX, upper.frameOnCanvas.minX)
        if let view = windowController.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("neaten-workspace.png"))
        }

        // with nothing on the workspace there is no home to go to, and nothing to neaten
        analysis.tools = []
        analysis.arrows = []
        canvas.reset()
        XCTAssertNil(canvas.graphFrame)
        XCTAssertEqual(analysisView.homeButton?.isEnabled, false)
        XCTAssertFalse(windowController.validateUserInterfaceItem(homeItem))
        XCTAssertFalse(windowController.validateUserInterfaceItem(neatenItem))
        XCTAssertFalse(canvas.goHome())
    }

    /// A drag of one of several selected tools moves all of them; a click without a drag selects the one.
    func testADragOfASelectedToolMovesAllTheSelectedTools() throws {
        // (Snap to Grid is a saved setting: it is off here, whatever was chosen in the program)
        let wasSnapping = GenericCanvasView.snapsToGrid
        defer { GenericCanvasView.snapsToGrid = wasSnapping }
        GenericCanvasView.snapsToGrid = false
        let first = TreeSet(frameOnCanvas: NSRect(x: 100, y: 100, width: 50, height: 50), analysis: analysis)
        let second = NumberSet(frameOnCanvas: NSRect(x: 200, y: 160, width: 50, height: 50), analysis: analysis)
        let third = TreeSet(frameOnCanvas: NSRect(x: 320, y: 100, width: 50, height: 50), analysis: analysis)
        analysis.tools = [first, second, third]
        analysis.arrows = []

        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        split.detailViewController.addAnalysisToCanvas(analysis: analysis)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let window = try XCTUnwrap(windowController.window)
        let canvas = try XCTUnwrap(split.detailViewController.canvasViewController)
        let controllers = try [first, second, third].map { try XCTUnwrap(canvas.findVCByTool($0)) }
        let views = try controllers.map { try XCTUnwrap($0.view as? MovingCanvasObjectView) }

        func event(_ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func middle(_ view: NSView) -> NSPoint { return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }
        func selected() -> [Bool] { return controllers.map { $0.viewSelected } }
        func origins() -> [NSPoint] { return [first, second, third].map { $0.frameOnCanvas.origin } }
        /// (how far a step of the mouse in the window is on the canvas, which is magnified)
        let scale = views[0].convert(NSSize(width: 1, height: 1), from: nil).width

        // a click selects one; a click with Shift adds another, and a second one takes it out again
        views[0].mouseDown(with: try event(.leftMouseDown, at: middle(views[0])))
        views[0].mouseUp(with: try event(.leftMouseUp, at: middle(views[0])))
        XCTAssertEqual(selected(), [true, false, false])
        views[1].mouseDown(with: try event(.leftMouseDown, at: middle(views[1]), .shift))
        views[1].mouseUp(with: try event(.leftMouseUp, at: middle(views[1]), .shift))
        XCTAssertEqual(selected(), [true, true, false])
        views[1].mouseDown(with: try event(.leftMouseDown, at: middle(views[1]), .shift))
        views[1].mouseUp(with: try event(.leftMouseUp, at: middle(views[1]), .shift))
        XCTAssertEqual(selected(), [true, false, false])
        views[1].mouseDown(with: try event(.leftMouseDown, at: middle(views[1]), .command))
        views[1].mouseUp(with: try event(.leftMouseUp, at: middle(views[1]), .command))
        XCTAssertEqual(selected(), [true, true, false])

        // a drag of one of the two, with no key held: both move by the same amount, the third stays
        let before = origins()
        var at = middle(views[0])
        views[0].mouseDown(with: try event(.leftMouseDown, at: at))
        XCTAssertEqual(selected(), [true, true, false], "the press leaves the selection as it is")
        for _ in 0..<4 {
            at.x += 10
            at.y += 5
            views[0].mouseDragged(with: try event(.leftMouseDragged, at: at))
        }
        views[0].mouseUp(with: try event(.leftMouseUp, at: at))
        XCTAssertEqual(selected(), [true, true, false], "and so does the drag")
        var after = origins()
        XCTAssertEqual(after[0].x - before[0].x, 40 * scale, accuracy: 0.5)
        // (up and down, the canvas scrolls under the mouse in this window, so only this is looked at: they move alike)
        XCTAssertEqual(after[1].x - before[1].x, after[0].x - before[0].x, accuracy: 0.01)
        XCTAssertEqual(after[1].y - before[1].y, after[0].y - before[0].y, accuracy: 0.01)
        XCTAssertEqual(after[2], before[2])
        XCTAssertEqual(views[1].frame.origin, second.frameOnCanvas.origin)

        // at the edge of the canvas they stop together: the one on the left is at the edge, and
        // the other is as far from it as it was
        at = middle(views[1])
        views[1].mouseDown(with: try event(.leftMouseDown, at: at))
        for _ in 0..<40 {
            at.x -= 40
            views[1].mouseDragged(with: try event(.leftMouseDragged, at: at))
        }
        views[1].mouseUp(with: try event(.leftMouseUp, at: at))
        let apart = after[1].x - after[0].x
        after = origins()
        XCTAssertEqual(after[0].x, 0, accuracy: 0.01)
        XCTAssertEqual(after[1].x - after[0].x, apart, accuracy: 0.01)

        // a tool that is not selected is dragged alone, and becomes the selection
        let alone = origins()
        at = middle(views[2])
        views[2].mouseDown(with: try event(.leftMouseDown, at: at))
        at.y += 20
        views[2].mouseDragged(with: try event(.leftMouseDragged, at: at))
        views[2].mouseUp(with: try event(.leftMouseUp, at: at))
        XCTAssertEqual(selected(), [false, false, true])
        XCTAssertEqual(Array(origins()[0..<2]), Array(alone[0..<2]))
        XCTAssertNotEqual(origins()[2], alone[2])

        // Select All selects the tools, the arrows and the loops; it is offered when there is something to select
        let loop = Loop(frameOnCanvas: NSRect(x: 400, y: 300, width: 150, height: 150), analysis: analysis, index: "i")
        analysis.tools.append(loop)
        canvas.addLoopView(loop: loop)
        let arrow = try XCTUnwrap(Connection(to: second, from: first, type: .treedata))
        analysis.arrows.append(arrow)
        canvas.addArrowView(connection: arrow)
        let item = NSMenuItem(title: "Select All", action: #selector(GenericCanvasViewController.selectAll(_:)), keyEquivalent: "a")
        XCTAssertTrue(windowController.validateUserInterfaceItem(item))
        XCTAssertTrue(canvas.validateUserInterfaceItem(item))
        XCTAssertEqual(canvas.canvasObjects.count, 5)
        XCTAssertTrue(canvas.canvasObjects.contains { $0 is ArrowViewController })
        XCTAssertTrue(canvas.canvasObjects.contains { $0 is ResizableCanvasObjectViewController })
        XCTAssertFalse(canvas.canvasObjects.allSatisfy { $0.viewSelected })
        windowController.selectAll(nil)
        XCTAssertTrue(canvas.canvasObjects.allSatisfy { $0.viewSelected }, "everything on the workspace is selected")
        // (the menu item of the application leads here: the action is the standard one)
        let menuItem = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Select All"))
        XCTAssertEqual(menuItem.action, #selector(GenericCanvasViewController.selectAll(_:)))
        XCTAssertEqual(menuItem.keyEquivalent, "a")
        // a click on the canvas lets everything go again
        canvas.mouseDownOnCanvasView()
        XCTAssertFalse(canvas.canvasObjects.contains { $0.viewSelected })
        canvas.selectAll(nil)
        XCTAssertTrue(canvas.canvasObjects.allSatisfy { $0.viewSelected })
        canvas.mouseDownOnCanvasView()
        views[2].mouseDown(with: try event(.leftMouseDown, at: middle(views[2])))
        views[2].mouseUp(with: try event(.leftMouseUp, at: middle(views[2])))
        XCTAssertEqual(selected(), [false, false, true])

        // Snap to Grid: a tool that is dragged goes only to the lines of the grid
        GenericCanvasView.snapsToGrid = false
        views[2].setFrameOrigin(NSPoint(x: 203, y: 107))
        views[2].move(by: NSPoint(x: 3, y: 1), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, NSPoint(x: 206, y: 108), "without it a tool goes where it is dragged")
        GenericCanvasView.snapsToGrid = true
        views[2].move(by: NSPoint(x: 1, y: 1), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, NSPoint(x: 210, y: 110))
        views[2].move(by: NSPoint(x: 4, y: -4), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, NSPoint(x: 210, y: 110), "less than half a square: it stays")
        views[2].move(by: NSPoint(x: 6, y: -16), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, NSPoint(x: 220, y: 90))
        XCTAssertEqual(GenericCanvasView.snappedToGrid(NSPoint(x: 44.9, y: 45.1)), NSPoint(x: 40, y: 50))
        // a tool that is dropped is put on the grid
        let dropped = try XCTUnwrap(canvas.createToolFromCenter(NSPoint(x: 333, y: 248), dimension: 50, name: ToolType.readdata.rawValue, index: nil))
        XCTAssertEqual(dropped.frameOnCanvas.origin, NSPoint(x: 310, y: 220))
        GenericCanvasView.snapsToGrid = false

        // a tool can be moved past what is seen of the canvas: the sheet is made larger for it
        let sheet = canvas.canvasView.frame.size
        var place = views[2].frame.origin
        views[2].move(by: NSPoint(x: sheet.width + 500 - place.x, y: sheet.height + 300 - place.y), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin.x, sheet.width + 500, accuracy: 0.01)
        XCTAssertEqual(views[2].frame.origin.y, sheet.height + 300, accuracy: 0.01)
        XCTAssertEqual(third.frameOnCanvas.origin, views[2].frame.origin)
        XCTAssertGreaterThanOrEqual(canvas.canvasView.frame.width, views[2].frame.maxX)
        XCTAssertGreaterThanOrEqual(canvas.canvasView.frame.height, views[2].frame.maxY)
        // as far as the largest canvas there can be (a thousand widths of a tool), and no further
        let largest = canvas.canvasView.largestSize
        XCTAssertEqual(largest.width, 1000 * 50)
        func megabytes() -> Double {
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
            return Double(info.resident_size) / 1_048_576
        }
        let memoryBefore = megabytes()
        views[2].move(by: NSPoint(x: 1e7, y: 1e7), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.maxX, largest.width, accuracy: 0.01)
        XCTAssertEqual(views[2].frame.maxY, largest.height, accuracy: 0.01)
        XCTAssertEqual(canvas.canvasView.frame.width, largest.width, accuracy: 0.01)
        XCTAssertEqual(canvas.canvasView.frame.height, largest.height, accuracy: 0.01)
        // (the largest canvas is drawn, and does not take the memory of a picture of that size)
        canvas.canvasView.scroll(NSPoint(x: largest.width - 600, y: largest.height - 400))
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        print("LARGEST CANVAS memory \(memoryBefore) -> \(megabytes()) MB")
        XCTAssertLessThan(megabytes() - memoryBefore, 500)
        // and not past the left or the bottom edge
        views[2].move(by: NSPoint(x: -1e7, y: -1e7), on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, .zero)
        // put back; the sheet is again no larger than is needed
        place = alone[2]
        views[2].move(by: place, on: canvas.canvasView)
        XCTAssertEqual(views[2].frame.origin, place)
        XCTAssertLessThan(canvas.canvasView.frame.width, 3000)

        // a click, without a drag, on one of several selected tools selects that one alone
        views[0].mouseDown(with: try event(.leftMouseDown, at: middle(views[0]), .shift))
        views[0].mouseUp(with: try event(.leftMouseUp, at: middle(views[0]), .shift))
        XCTAssertEqual(selected(), [true, false, true])
        views[0].mouseDown(with: try event(.leftMouseDown, at: middle(views[0])))
        XCTAssertEqual(selected(), [true, false, true])
        views[0].mouseUp(with: try event(.leftMouseUp, at: middle(views[0])))
        XCTAssertEqual(selected(), [true, false, false])
    }

    /// Clear Results empties the tools of what a run gave them, after asking, and keeps what was read from files.
    func testClearResultsEmptiesTheToolsOfARunAndKeepsWhatWasRead() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let readTree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers, readTree]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: readTree, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))

        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        split.detailViewController.addAnalysisToCanvas(analysis: analysis)
        let item = NSMenuItem(title: "Clear Results", action: #selector(MainWindowController.clearResults(_:)), keyEquivalent: "")

        // the Analysis menu has the item
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu)
        XCTAssertTrue(menu.items.contains { $0.action == #selector(MainWindowController.clearResults(_:)) })

        // a tree that was read is not a result: nothing to clear, and the item is not offered
        let read = try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1);")
        readTree.trees = [read]
        treeSet.trees = [read]
        XCTAssertTrue(AnalysisCheck.resultsToClear(in: analysis).isEmpty)
        XCTAssertFalse(windowController.validateUserInterfaceItem(item))
        windowController.clearResults(nil)
        XCTAssertNil(windowController.clearAlert)

        // results of a run
        numbers.traces = [ParameterTrace(name: "alpha", runs: [[1, 2, 3]])]
        treeSet.trees = [read, try Tree(newickString: "((A:1,C:1):1,(B:1,D:1):1);"), try Tree(newickString: "((A:1,D:1):1,(B:1,C:1):1);")]
        let held = AnalysisCheck.resultsToClear(in: analysis)
        XCTAssertEqual(held.count, 2)
        XCTAssertTrue(held.contains { $0.tool === treeSet && $0.holds == "2 trees" }, "\(held.map { $0.holds })")
        XCTAssertTrue(held.contains { $0.tool === numbers && $0.holds == "samples of 1 parameter" })
        XCTAssertTrue(windowController.validateUserInterfaceItem(item))

        // it asks first, naming the tools; Cancel leaves everything
        windowController.clearResults(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let question = try XCTUnwrap(windowController.clearAlert)
        XCTAssertTrue(question.informativeText.contains("2 trees"), question.informativeText)
        XCTAssertTrue(question.informativeText.contains("samples of 1 parameter"), question.informativeText)
        XCTAssertEqual(question.buttons.map { $0.title }, ["Clear Results", "Cancel"])
        question.buttons[1].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(windowController.clearAlert)
        XCTAssertEqual(treeSet.trees.count, 3)
        XCTAssertEqual(numbers.traces.count, 1)

        // Clear Results: the samples are gone, the tree that was read is still in the Tree Set and in its tool
        windowController.clearResults(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        try XCTUnwrap(windowController.clearAlert).buttons[0].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(numbers.traces.isEmpty)
        XCTAssertEqual(treeSet.trees.count, 1)
        XCTAssertEqual(readTree.trees.count, 1)
        XCTAssertTrue(AnalysisCheck.resultsToClear(in: analysis).isEmpty)
        XCTAssertFalse(windowController.validateUserInterfaceItem(item))
    }

    /// A check says how it came out; a run that would replace results asks first.
    func testCheckGivesFeedbackAndRunWarnsBeforeReplacingResults() throws {
        try buildGTRGamma()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, numbers]

        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        let analysisView = split.detailViewController
        _ = analysisView.view
        analysisView.addAnalysisToCanvas(analysis: analysis)
        let window = try XCTUnwrap(windowController.window)
        func dismissSheet() {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }

        // a check that fails says so, in the bar and in a sheet
        windowController.checkAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(analysisView.checkResultText?.hasPrefix("Check failed: "), true, analysisView.checkResultText ?? "nothing")
        XCTAssertNotNil(window.attachedSheet, "the list of problems")
        dismissSheet()

        // a check that passes says so too
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        windowController.checkAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(analysisView.checkResultText, "Check passed: ready to run")
        XCTAssertNotNil(window.attachedSheet, "and says in what order the tools will run")
        dismissSheet()

        // nothing has been run yet, so there is nothing to replace
        XCTAssertTrue(AnalysisCheck(analysis: analysis).resultsToBeReplaced.isEmpty)

        // results of an earlier run
        let trace = ParameterTrace(name: "alpha", runs: [[1, 2, 3]])
        numbers.traces = [trace]
        treeSet.trees = [try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1);")]
        // it is the tools that collect the samples that are named, not the MCMC Tool
        let replaced = AnalysisCheck(analysis: analysis).resultsToBeReplaced
        XCTAssertEqual(replaced.count, 2)
        XCTAssertTrue(replaced[0].tool === treeSet)
        XCTAssertEqual(replaced[0].holds, "1 tree")
        XCTAssertTrue(replaced[1].tool === numbers)
        XCTAssertEqual(replaced[1].holds, "samples of 1 parameter")

        // Run asks before any tool is run; Cancel leaves everything as it was
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let question = try XCTUnwrap(windowController.overwriteAlert)
        XCTAssertTrue(question.informativeText.contains("1 tree"), question.informativeText)
        XCTAssertFalse(question.informativeText.contains("MCMC"), question.informativeText)
        XCTAssertEqual(question.buttons.map { $0.title }, ["Run and Replace", "Cancel"])
        XCTAssertNil(windowController.runner, "nothing has started")
        XCTAssertEqual(numbers.traces.count, 1)
        question.buttons[1].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(windowController.overwriteAlert)
        XCTAssertNil(windowController.runner)
        XCTAssertEqual(treeSet.trees.count, 1, "the results are still there")
        XCTAssertEqual(numbers.traces.first?.runs.first ?? [], [1, 2, 3])

        // Run and Replace runs
        mcmc.generations = 20
        mcmc.burnin = 0
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        try XCTUnwrap(windowController.overwriteAlert).buttons[0].performClick(nil)
        let deadline = Date().addingTimeInterval(60)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while (windowController.runner == nil || windowController.runner?.isRunning == true) && Date() < deadline
        XCTAssertEqual(windowController.runner?.isRunning, false)
        XCTAssertFalse(numbers.traces.isEmpty)
        XCTAssertNotEqual(numbers.traces.first?.runs.first ?? [], [1, 2, 3], "the earlier results were replaced")
        XCTAssertNil(analysisView.checkResultText, "the bar no longer speaks of the check")
        dismissSheet()
    }

    /// Check, Run and Stop are in a bar above the Analysis Workspace, not in
    /// the window's toolbar, and act on the window's analysis.
    func testBarAboveTheWorkspaceOffersCheckRunAndStop() throws {
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        let analysisView = split.detailViewController
        _ = analysisView.view
        analysisView.view.layoutSubtreeIfNeeded()

        let bar = try XCTUnwrap(analysisView.analysisBar)
        let canvas = try XCTUnwrap(analysisView.canvasViewController?.view)
        let barFrame = bar.convert(bar.bounds, to: nil), canvasFrame = canvas.convert(canvas.bounds, to: nil)
        XCTAssertEqual(barFrame.height, AnalysisViewController.analysisBarHeight)
        XCTAssertGreaterThanOrEqual(barFrame.minY, canvasFrame.maxY - 0.5, "the bar is above the workspace, not over it")

        let buttons = [analysisView.checkButton, analysisView.runButton, analysisView.stopButton].compactMap { $0 }
        XCTAssertEqual(buttons.map { $0.title }, ["Check", "Run", "Stop"])
        for button in buttons {
            XCTAssertTrue(button.isDescendant(of: bar))
            XCTAssertTrue(windowController.responds(to: try XCTUnwrap(button.action)))
        }
        XCTAssertEqual(buttons.map { $0.isEnabled }, [true, true, false], "nothing is running")
        // Key: what the colors and shapes of the inlets and outlets mean, as the help book says it
        let key = try XCTUnwrap(analysisView.keyButton)
        XCTAssertEqual(key.title, "Key")
        XCTAssertTrue(key.isDescendant(of: bar))
        XCTAssertTrue(key.isEnabled)
        let keyView = ConnectorKeyViewController()
        _ = keyView.view
        XCTAssertEqual(keyView.rows.count, Connector.key.count + Connector.shapeKey.count)
        XCTAssertEqual(Array(keyView.rows.map { $0.name }.prefix(3)), ["Green triangle", "Blue triangle", "Green star"])
        XCTAssertEqual(Array(keyView.rows.map { $0.name }.suffix(4)), ["Square", "Circle", "Diamond", "Star"])
        XCTAssertEqual(Set(Connector.key.map { Connector.mark(of: $0.type) }).count, 20, "each kind once")
        XCTAssertEqual(Array(keyView.rows.map { $0.meaning }.prefix(2)), ["Alignment (character matrix)", "Unaligned sequences"])
        XCTAssertEqual(Array(keyView.rows.map { $0.meaning }.suffix(4)), ["Summarize", "Check convergence", "Distances", "Between PAUP* tools"])
        XCTAssertEqual(keyView.rows[3].mark.shape, .triangle)
        XCTAssertEqual(keyView.rows[3].mark.color, Connector.vermilion)
        let helpPage = try XCTUnwrap(Bundle.main.url(forResource: "RevBayes", withExtension: "help")).appendingPathComponent("Contents/Resources")
        let workspacePage = try XCTUnwrap(FileManager.default.enumerator(at: helpPage, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.lastPathComponent == "workspace.html" })
        let pageText = try String(contentsOf: workspacePage, encoding: .utf8)
        for entry in Connector.key {
            XCTAssertTrue(pageText.contains(">" + ConnectorKeyViewController.name(of: entry.type) + "</dt>\n<dd>" + entry.meaning + "</dd>"), entry.meaning)
        }
        key.performClick(nil)
        XCTAssertEqual(analysisView.keyPopover?.isShown, true)
        XCTAssertTrue(analysisView.keyPopover?.contentViewController is ConnectorKeyViewController)
        key.performClick(nil)
        // (it closes with an animation)
        let closeBy = Date().addingTimeInterval(3)
        while analysisView.keyPopover?.isShown == true, Date() < closeBy { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(analysisView.keyPopover?.isShown, false, "pressing Key again closes it")
        // A narrow bar: what it has to say at the left; then, together at the
        // right, Check, Run, Stop and the zoom selector, all in the middle of
        // the bar's height.
        XCTAssertNil(windowController.window?.toolbar, "the window has no toolbar of its own")
        XCTAssertEqual(barFrame.height, 46)
        let notebook = try XCTUnwrap(analysisView.notebookButton)
        let zoom = try XCTUnwrap(analysisView.zoomPopUp)
        XCTAssertTrue(windowController.notebookButton === notebook)
        XCTAssertNotNil(notebook.image)
        // the buttons: larger, their titles in the full color of text when they can be used
        for button in buttons {
            XCTAssertEqual(button.controlSize, .large)
            let attributes = button.attributedTitle.attributes(at: 0, effectiveRange: nil)
            XCTAssertEqual((attributes[.font] as? NSFont)?.pointSize, 14)
            XCTAssertEqual(attributes[.foregroundColor] as? NSColor, button.isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor, button.title)
        }
        buttons[2].isEnabled = true
        XCTAssertEqual(buttons[2].attributedTitle.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor, NSColor.labelColor)
        buttons[2].isEnabled = false
        // the lab notebook is the first thing in the strip of tools, as high as the two rows of tools
        let strip = try XCTUnwrap(analysisView.toolView)
        windowController.window?.layoutIfNeeded()
        analysisView.view.needsLayout = true
        analysisView.view.layoutSubtreeIfNeeded()
        analysisView.layOutToolStrip()
        XCTAssertTrue(notebook.isDescendant(of: strip))
        XCTAssertFalse(notebook.isDescendant(of: bar))
        XCTAssertEqual(notebook.frame.size, NSSize(width: 136, height: 136))
        XCTAssertEqual(AnalysisViewController.toolIconSize, 64)
        func place(_ item: Int) throws -> NSRect { return try XCTUnwrap(strip.layoutAttributesForItem(at: IndexPath(item: item, section: 0))?.frame) }
        let firstTool = try place(0), under = try place(1), next = try place(2)
        XCTAssertEqual(firstTool.size, NSSize(width: 64, height: 64))
        XCTAssertGreaterThan(firstTool.minX, notebook.frame.maxX, "the tools follow the notebook")
        // two rows of tools, and the notebook as high as the two
        XCTAssertEqual(under.minX, firstTool.minX, accuracy: 0.5)
        XCTAssertEqual(abs(under.midY - firstTool.midY), 72, accuracy: 0.5)
        XCTAssertEqual(next.midY, firstTool.midY, accuracy: 0.5)
        XCTAssertGreaterThan(next.minX, firstTool.maxX)
        XCTAssertEqual(min(firstTool.minY, under.minY), notebook.frame.minY, accuracy: 1)
        XCTAssertEqual(max(firstTool.maxY, under.maxY), notebook.frame.maxY, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(strip.enclosingScrollView).frame.height, 172, accuracy: 0.5)
        // The tools are in four groups, in the order they are used: each has its name above it,
        // and its tools in two rows that read from the left.
        let groups = AnalysisViewController.toolGroups
        XCTAssertEqual(groups.map { $0.name }, ["Data", "Model", "Inference", "Results"])
        XCTAssertEqual(groups[0].rows, [[.readdata, .readtree, .readtaxa, .readnumbers], [.align, .concatenate, .datafilter, .partition]])
        XCTAssertEqual(groups[1].rows, [[.model], [.simulate]])
        XCTAssertEqual(groups[2].rows, [[.mcmc, .bootstrap], [.parsimony, .loop]])
        XCTAssertEqual(groups[3].rows, [[.treeset, .treesetsummary, .treesetdiagnose, .root, .mds, .treecompare], [.numberset, .numbersetsummary, .numbersetdiagnose, .historyset, .historysetsummary, .alignmentset, .alignmentsetsummary, .alignmentcompare]])
        // every tool is in one group, once
        XCTAssertEqual(analysisView.tools.count, ToolType.allCases.count)
        XCTAssertEqual(Set(analysisView.tools), Set(ToolType.allCases))
        XCTAssertEqual(strip.numberOfSections, 4)
        XCTAssertEqual(analysisView.groupLabels.map { $0.stringValue }, ["Data", "Model", "Inference", "Results"])
        var endOfTheGroupBefore = notebook.frame.maxX
        for (index, group) in groups.enumerated() {
            XCTAssertEqual(strip.numberOfItems(inSection: index), group.rows[0].count + group.rows[1].count)
            func frame(_ item: Int) throws -> NSRect { return try XCTUnwrap(strip.layoutAttributesForItem(at: IndexPath(item: item, section: index))?.frame) }
            // the strip fills a column at a time: the first two places are the first tool of each row
            XCTAssertEqual(analysisView.tool(at: IndexPath(item: 0, section: index)), group.rows[0][0])
            XCTAssertEqual(analysisView.tool(at: IndexPath(item: 1, section: index)), group.rows[1][0])
            let upper = try frame(0), lower = try frame(1)
            XCTAssertEqual(upper.minX, lower.minX, accuracy: 0.5, group.name)
            XCTAssertEqual(upper.midY, firstTool.midY, accuracy: 0.5, "the upper row of \(group.name) is level with that of the first group")
            XCTAssertEqual(lower.midY, under.midY, accuracy: 0.5, group.name)
            // the group comes after the one before it, with more room between them than between two tools
            XCTAssertGreaterThan(upper.minX, endOfTheGroupBefore + 12, group.name)
            // its name is above its first tool, and does not touch the tools
            let label = analysisView.groupLabels[index]
            XCTAssertTrue(label.isDescendant(of: strip))
            XCTAssertEqual(label.frame.minX, upper.minX, accuracy: 0.5, group.name)
            XCTAssertFalse(label.frame.intersects(upper), group.name)
            XCTAssertTrue(strip.isFlipped ? label.frame.maxY <= upper.minY + 0.5 : label.frame.minY >= upper.maxY - 0.5, "\(group.name): \(label.frame) is not above \(upper)")
            XCTAssertGreaterThanOrEqual(label.frame.minY, 0)
            XCTAssertLessThanOrEqual(label.frame.maxY, strip.bounds.height)
            let count = strip.numberOfItems(inSection: index)
            endOfTheGroupBefore = try (0..<count).map { try frame($0).maxX }.max() ?? endOfTheGroupBefore
            // a line goes from the name to the right edge of the group, level with the name
            let line = analysisView.groupLines[index].frame
            XCTAssertTrue(analysisView.groupLines[index].isDescendant(of: strip))
            XCTAssertGreaterThan(line.minX, label.frame.maxX, group.name)
            XCTAssertEqual(line.maxX, endOfTheGroupBefore, accuracy: 0.5, group.name)
            XCTAssertEqual(line.midY, label.frame.midY, accuracy: 1.5, group.name)
            XCTAssertGreaterThan(line.width, 0, group.name)
            XCTAssertEqual(analysisView.groupLines[index].fillColor, label.textColor, "the line is in the color of the name")
        }
        // the last tool of Results is alone in its column, in the upper row
        XCTAssertEqual(analysisView.tool(at: IndexPath(item: 8, section: 3)), .mds)
        XCTAssertEqual(try XCTUnwrap(strip.layoutAttributesForItem(at: IndexPath(item: 8, section: 3))?.frame).midY, firstTool.midY, accuracy: 0.5)
        let controls: [NSView] = buttons + [zoom]
        let controlFrames = controls.map { $0.convert($0.bounds, to: nil) }
        for (index, frame) in controlFrames.enumerated() {
            XCTAssertTrue(controls[index].isDescendant(of: bar))
            XCTAssertEqual(frame.midY, barFrame.midY, accuracy: 1.5, "control \(index) is not in the middle of the bar")
            if index > 0 { XCTAssertGreaterThan(frame.minX, controlFrames[index - 1].maxX, "control \(index) is not to the right of the one before") }
        }
        // (the help button of the main window is the last thing in the bar, at the right)
        let help = try XCTUnwrap(HelpButton.button(in: try XCTUnwrap(bar.window)))
        XCTAssertTrue(help.isDescendant(of: bar))
        XCTAssertEqual(help.anchor, "workspace")
        XCTAssertGreaterThan(help.convert(help.bounds, to: nil).minX, try XCTUnwrap(controlFrames.last).maxX)
        XCTAssertEqual(help.convert(help.bounds, to: nil).maxX, barFrame.maxX - 12, accuracy: 3, "anchored to the right side of the window")
        let status = analysisView.statusLabel
        XCTAssertTrue(status.isDescendant(of: bar))
        XCTAssertEqual(status.convert(status.bounds, to: nil).minX, barFrame.minX + 12, accuracy: 3, "what the bar says is at its left end")
        XCTAssertLessThan(status.convert(status.bounds, to: nil).maxX, controlFrames[0].minX + 1, "and to the left of the controls")
        // the zoom selector sets the size the workspace is shown at
        XCTAssertEqual(zoom.itemTitles, ["100%", "25%", "50%", "75%", "100%", "125%", "150%", "200%", "300%", "400%", "500%"])
        zoom.selectItem(at: 2)
        analysisView.zoomChosen(zoom)
        XCTAssertEqual(analysisView.canvasViewController?.scrollView.magnification ?? 0, 0.75, accuracy: 0.001)
        XCTAssertEqual(zoom.title, "50%")
        zoom.selectItem(at: 4)
        analysisView.zoomChosen(zoom)
        XCTAssertEqual(analysisView.canvasViewController?.scrollView.magnification ?? 0, 1.5, accuracy: 0.001)
        if let view = windowController.window?.contentView {
            windowController.window?.setContentSize(NSSize(width: 1100, height: 640))
            view.layoutSubtreeIfNeeded()
            analysisView.showCheckResult(errors: 0, warnings: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: picture)
                try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("analysis-bar.png"))
            }
        }

        // the tools are in two rows from the left; with the names of the groups above them, they
        // are in the middle of the height of their strip (the names take 16 points)
        let stripHeight = try XCTUnwrap(strip.enclosingScrollView).contentView.bounds.height
        let count = strip.numberOfItems(inSection: 0)
        XCTAssertEqual(count, 8)
        let frames = try (0..<count).map { try XCTUnwrap(strip.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))).frame }
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.midY, stripHeight / 2 + 8 + (index % 2 == 0 ? -36 : 36), accuracy: 1, "tool \(index) is not in its row")
            XCTAssertEqual(frame.size, NSSize(width: 64, height: 64))
            if index > 1 { XCTAssertGreaterThan(frame.minX, frames[index - 2].maxX, "tool \(index) is not to the right of the one before it in its row") }
        }
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu)
        // (the item of the lock reads Lock Analysis or Unlock Analysis…, by the analysis it was last shown for)
        XCTAssertEqual(menu.items.map { $0.action == #selector(MainWindowController.toggleLock(_:)) ? "Lock Analysis" : $0.title },
                       ["Check Analysis", "Run Analysis", "Stop Analysis", "", "Neaten Workspace", "Clear Results\u{2026}", "Lock Analysis", "", "Citations\u{2026}"])
    }

    /// The magnifying glass on a tool is shown when the tool has something to
    /// show, and the Numbers tool leaves its burn-in out of the summaries.
    func testInspectorIconAndNumbersBurnin() throws {
        XCTAssertNotNil(NSImage(named: "Magnifier"))
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        func toolView(for tool: ToolObject) throws -> CanvasToolViewController {
            let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
            controller.tool = tool
            _ = controller.view
            controller.updateStateBadge()
            return controller
        }
        let numbersView = try toolView(for: numbers)
        XCTAssertTrue(numbersView.inspectorButton.isHidden, "nothing to inspect yet")
        numbers.traces = [ParameterTrace(name: "alpha", runs: [Array(stride(from: 1.0, through: 100.0, by: 1.0))])]
        numbersView.updateStateBadge()
        XCTAssertFalse(numbersView.inspectorButton.isHidden, "the Numbers tool has samples to show")
        numbersView.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(numbersView.inspectorButton.frame.width, 11, accuracy: 0.5)
        XCTAssertEqual(numbersView.infoButton.frame.width, 10, accuracy: 0.5)

        let readDataView = try toolView(for: readData)
        XCTAssertFalse(readDataView.inspectorButton.isHidden, "the alignment can be inspected")
        let modelView = try toolView(for: model)
        XCTAssertTrue(modelView.inspectorButton.isHidden)

        // burn-in: the first tenth of each run by default
        XCTAssertEqual(numbers.burninFraction, 0.1)
        XCTAssertEqual(numbers.summarizedTraces[0].values.count, 90)
        XCTAssertEqual(numbers.summarizedTraces[0].values.first, 11)
        numbers.burninFraction = 0.5
        XCTAssertEqual(numbers.summarizedTraces[0].mean, 75.5)
        XCTAssertEqual(numbers.traces[0].values.count, 100, "the samples themselves are kept")
        let data = try NSKeyedArchiver.archivedData(withRootObject: numbers, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? NumberSet)
        XCTAssertEqual(restored.burninFraction, 0.5)
    }

    // MARK: - Issues list, typed constants, run folder

    func testIssuesAreListedAndClickingOneSelectsItsTool() throws {
        let check = AnalysisCheck(analysis: analysis)      // the model is empty
        XCTAssertFalse(check.canRun)
        let controller = AnalysisIssuesWindowController(title: "The analysis is not ready to run.", explanation: "", issues: check.issues)
        XCTAssertEqual(controller.numberOfRows(in: controller.table), check.issues.count)
        XCTAssertTrue(controller.issues.first?.isError == true, "errors come first")
        var selected: ToolObject?
        controller.onSelect = { selected = $0 }
        let row = try XCTUnwrap(controller.issues.firstIndex { $0.tool === model })
        controller.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        controller.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        XCTAssertTrue(selected === model)
    }

    func testVectorAndMatrixConstantsCanBeTyped() throws {
        let alpha = try ModelConstantController.parseTypedConstant("1, 1, 1, 1", type: "RealPos", dimension: 1)
        XCTAssertEqual(alpha.valueString, "[1.0, 1.0, 1.0, 1.0]")
        XCTAssertEqual(alpha.dimension, 1)
        XCTAssertEqual(try ModelConstantController.parseTypedConstant("[2 3  5]", type: "Natural", dimension: 1).valueString, "[2, 3, 5]")
        XCTAssertEqual(try ModelConstantController.parseTypedConstant("v(0.5, 0.25, 0.25)", type: "Simplex", dimension: 1).valueString, "[0.5, 0.25, 0.25]")
        XCTAssertEqual(try ModelConstantController.parseTypedConstant("1, 2; 3, 4", type: "Real", dimension: 2).valueString, "[[1.0, 2.0], [3.0, 4.0]]")
        XCTAssertEqual(try ModelConstantController.parseTypedConstant("[[1,2],[3,4]]", type: "Real", dimension: 2).valueString, "[[1.0, 2.0], [3.0, 4.0]]")

        func message(_ text: String, _ type: String, _ dimension: Int) -> String {
            do { _ = try ModelConstantController.parseTypedConstant(text, type: type, dimension: dimension); return "" } catch { return error.localizedDescription }
        }
        XCTAssertEqual(message("1, x", "Real", 1), "\"x\" is not a number.")
        XCTAssertEqual(message("1, -2", "RealPos", 1), "-2 is not a value of type RealPos.")
        XCTAssertEqual(message("1.5", "Natural", 1), "1.5 is not a value of type Natural.")
        XCTAssertTrue(message("0.5, 0.6", "Simplex", 1).contains("add up to 1"))
        XCTAssertEqual(message("1, 2; 3", "Real", 2), "Every row of a matrix must have the same number of values.")
        XCTAssertEqual(message("", "Real", 1), "Type at least one number.")
    }

    /// With typed vectors the Dirichlet priors need no plates, and the model still runs.
    func testAModelWithTypedVectorConstantsRuns() throws {
        try buildGTRGamma()
        // replace the two plates of constants by typed vectors
        for (name, count) in [("pi alpha", 4), ("er alpha", 6)] {
            let node = try XCTUnwrap(model.nodes.first { $0.parameterName == name })
            let vector = try XCTUnwrap(catalog.variables.first { $0.type == "RealPos" && $0.dimension == 1 })
            node.node = vector
            node.constantValue = try ModelConstantController.parseTypedConstant(Array(repeating: "1", count: count).joined(separator: ", "), type: "RealPos", dimension: 1)
        }
        model.plates.removeAll { $0.index == "i" || $0.index == "j" }
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("pi_alpha <- [1.0, 1.0, 1.0, 1.0]"), text)
        XCTAssertFalse(text.contains("for (i in 1:4)"))

        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        let prepared = try mcmc.prepareRun()
        let result = mcmc.runInCore(scriptFile: prepared.scriptFile)
        XCTAssertTrue(result.succeeded, result.output)
    }

    func testFilesOfARunAreCopiedToTheChosenFolder() throws {
        try buildGTRGamma()
        let chosen = directory.appendingPathComponent("My Runs")
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        mcmc.setOutputFolder(chosen)
        XCTAssertEqual(mcmc.outputFolder?.standardizedFileURL.path, chosen.standardizedFileURL.path)
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10

        let finished = expectation(description: "the analysis finishes")
        mcmc.run { _ in finished.fulfill() }
        wait(for: [finished], timeout: 120)

        let saved = try XCTUnwrap(mcmc.savedRunFolder)
        XCTAssertEqual(saved.deletingLastPathComponent().standardizedFileURL.path, chosen.standardizedFileURL.path)
        XCTAssertTrue(saved.lastPathComponent.hasPrefix("GTR+Gamma 20"), saved.lastPathComponent)
        let files = try FileManager.default.contentsOfDirectory(atPath: saved.path).sorted()
        XCTAssertEqual(files, ["analysis.Rev", "data_1.nex", "samples.log", "samples.trees"])

        // the choice is saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual((restored.tools[2] as? MCMC)?.outputFolder?.standardizedFileURL.path, chosen.standardizedFileURL.path)
    }

    /// What the chain sampled is passed on, and its files are copied, before the stones are begun;
    /// the files of the marginal likelihood are added to the same folder when they are done.
    func testTheSamplesOfTheChainArePassedOnBeforeTheStones() throws {
        try buildGTRGamma()
        let chosen = directory.appendingPathComponent("My Runs")
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        mcmc.setOutputFolder(chosen)
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        let setting = MarginalLikelihoodSetting()
        setting.isEnabled = true
        setting.stones = 3
        setting.generations = 20
        setting.burnin = 10
        setting.sampleEvery = 5
        mcmc.marginal = setting

        let finished = expectation(description: "the analysis finishes")
        var result: MCMC.RunOutcome?
        mcmc.run { outcome in
            result = outcome
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        XCTAssertEqual(result, .finished, mcmc.log)

        let passedOn = try XCTUnwrap(mcmc.log.range(of: "They are passed on now, before the marginal likelihood is estimated."), mcmc.log)
        let stones = try XCTUnwrap(mcmc.log.range(of: "Estimating the marginal likelihood:"), mcmc.log)
        XCTAssertLessThan(passedOn.lowerBound, stones.lowerBound, "before the stones")
        XCTAssertGreaterThan(mcmc.sampledTreeCount, 0)
        XCTAssertNotNil(mcmc.marginalLikelihood, mcmc.log)

        // one folder, with the files of the chain and of the marginal likelihood
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: chosen.path).filter { !$0.hasPrefix(".") }.count, 1)
        let saved = try XCTUnwrap(mcmc.savedRunFolder)
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: saved.path))
        for wanted in ["analysis.Rev", "samples.log", "samples.trees", "power_posterior.out", "power_posterior_stone_3.out",
                       MCMC.steppingStoneFileName, MCMC.pathSamplingFileName] {
            XCTAssertTrue(files.contains(wanted), "\(wanted) is not among \(files.sorted())")
        }
        XCTAssertFalse(files.contains(MCMC.marginalBurninFolderName))
    }

    func testTaxonNamesInTheAlignmentViewerShowSpaces() {
        XCTAssertEqual(TreeSetView.displayName("Homo_sapiens"), "Homo sapiens")
    }

    // MARK: - Moves on several variables, and other monitors

    func testAMoveOnSeveralVariablesAndAnAddedMonitorRun() throws {
        try buildGTRGamma()
        mcmc.updateMoves()
        mcmc.jointMoves = [JointMoveSetting(revName: "mvUpDownScale", weight: 3, variables: ["alpha", "bl", "gone"], directions: [true, false, true])]
        mcmc.customMonitors = [CustomMonitorSetting(revName: "mnStochasticVariable", every: 10)]
        XCTAssertEqual(mcmc.jointMoves[0].summary, "alpha \u{2191}, bl \u{2193}, gone \u{2191}")
        XCTAssertEqual(mcmc.unresolvedReasons, [])

        let text = try mcmc.script(outputDirectory: directory).text
        for expected in ["joint_move_1 = mvUpDownScale(weight=3.0)",
                         "joint_move_1.addVariable(alpha, up=TRUE)",
                         "    joint_move_1.addVariable(bl[k], up=FALSE)",
                         "moves.append( joint_move_1 )",
                         "samples_mnStochasticVariable_1.txt\", printgen=10) )"] {
            XCTAssertTrue(text.contains(expected), "missing: \(expected)\n\(text)")
        }
        XCTAssertFalse(text.contains("addVariable(gone"), "a variable that is no longer in the model is left out")

        mcmc.generations = 30
        mcmc.burnin = 10
        mcmc.sampleEvery = 10
        let finished = expectation(description: "the analysis finishes")
        mcmc.run { outcome in
            XCTAssertEqual(outcome, .finished, self.mcmc.log)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 120)
        let files = try FileManager.default.contentsOfDirectory(atPath: try XCTUnwrap(mcmc.outputDirectory).path)
        XCTAssertTrue(files.contains("samples_mnStochasticVariable_1.txt"), "\(files)")
        XCTAssertEqual(mcmc.readSampledParameters().first { $0.name == "alpha" }?.values.count, 4, "the added monitor's file is not mistaken for the parameter log")

        // a variable moved only by the joint move still counts as having a move
        mcmc.moves = mcmc.moves.filter { $0.variable != "alpha" }
        XCTAssertEqual(mcmc.unresolvedReasons, [])
        // (and it is said that the move has lost a variable)
        let shortened = "The move mvUpDownScale on alpha, bl, gone: gone is not a sampled variable of the model, so the move is used on alpha, bl only."
        XCTAssertEqual(mcmc.settingsWarnings(), [shortened])
        mcmc.jointMoves = [JointMoveSetting(revName: "mvUpDownScale", weight: 3, variables: ["alpha", "bl"], directions: [true, false])]
        XCTAssertEqual(mcmc.settingsWarnings(), [], "a move that has all its variables: nothing to say")
        // a move that is left with one variable is not written: it is said, and its variable has no move
        mcmc.jointMoves = [JointMoveSetting(revName: "mvUpDownScale", weight: 3, variables: ["alpha", "gone"], directions: [true, false])]
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("joint_move_1"))
        XCTAssertEqual(mcmc.settingsWarnings(), [
            "The move mvUpDownScale on alpha, gone is not used: gone is not a sampled variable of the model, and it takes two variables or more.",
            "No move is switched on for alpha, so it keeps its starting value throughout the run."])
        // (a move that is switched off is not spoken of)
        mcmc.jointMoves[0].isEnabled = false
        XCTAssertEqual(mcmc.settingsWarnings(), ["No move is switched on for alpha, so it keeps its starting value throughout the run."])
        mcmc.jointMoves = []
        XCTAssertEqual(mcmc.unresolvedReasons, [])
        XCTAssertEqual(mcmc.settingsWarnings(), ["No move is switched on for alpha, so it keeps its starting value throughout the run."])
    }

    func testVariablesCanBeLeftOutOfTheFileOfTheParameters() throws {
        try buildGTRGamma()
        mcmc.generations = 20
        mcmc.burnin = 0
        // every variable is saved unless one is named
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("samples.log\", printgen=10) )"))
        XCTAssertTrue(mcmc.hasDefaultSettings == false || mcmc.parametersExclude.isEmpty)

        // the exchange rates are left out; a name that is not of the model is not written, and is spoken of
        mcmc.parametersExclude = ["er", "gone"]
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("samples.log\", printgen=10, exclude=[\"er\"]) )"), text)
        XCTAssertTrue(mcmc.settingsWarnings().contains("The monitor for the parameters is asked to leave out gone, which is not a variable of the model."), "\(mcmc.settingsWarnings())")
        let finished = expectation(description: "the analysis finishes")
        var outcome = MCMC.RunOutcome.stopped
        mcmc.run { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        XCTAssertEqual(outcome, .finished, mcmc.log)
        let log = try String(contentsOf: try XCTUnwrap(mcmc.outputDirectory).appendingPathComponent("samples.log"), encoding: .utf8)
        let names = (log.components(separatedBy: "\n").first ?? "").components(separatedBy: "\t")
        XCTAssertTrue(names.contains("pi[1]") && names.contains("alpha"), "\(names)")
        XCTAssertFalse(names.contains { $0.hasPrefix("er[") }, "\(names)")

        // the names are typed in the window of the tool, under the list of monitors
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        XCTAssertEqual(windowController.excludeField.stringValue, "er, gone")
        windowController.excludeField.stringValue = "pi;er  er"
        windowController.excludeEdited(nil)
        XCTAssertEqual(mcmc.parametersExclude, ["pi", "er"])
        XCTAssertEqual(windowController.excludeField.stringValue, "pi, er")
        XCTAssertEqual(mcmc.settingsWarnings().filter { $0.contains("leave out") }, [])
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("exclude=[\"pi\", \"er\"]) )"))

        // kept with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(restored.parametersExclude, ["pi", "er"])
    }

    /// A history is read from the files RevBayes writes: the lines of mnTKF91StochasticMap, the
    /// alignment of mnAlignment and the tree of mnFile, of the same iteration. The sequence at
    /// each node follows from the history, and at the tips it is the alignment.
    /// While a chain runs, its mappings are read from the files as they are written. The last
    /// sample of a file of mappings may still be being written (it takes many lines), so it is
    /// left out until a later sample follows it.
    func testTheMappingsAreReadWhileTheChainRuns() throws {
        XCTAssertEqual(HistoryReader.withoutLastSample(""), "")
        XCTAssertEqual(HistoryReader.withoutLastSample("Iteration\tNode\n"), "Iteration\tNode\n", "only the titles so far")
        XCTAssertEqual(HistoryReader.withoutLastSample("Iteration\tNode\n0\t1\n0\t2\n"), "Iteration\tNode\n")
        XCTAssertEqual(HistoryReader.withoutLastSample("Iteration\tNode\n0\t1\n0\t2\n10\t1\n"), "Iteration\tNode\n0\t1\n0\t2\n")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mappings-while-running-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reader = HistoryReader(directory: folder, records: [HistoryRecord(name: "word", label: "word_1", tree: "psi", stem: "samples_history_1")],
                                   trees: [(name: "psi", stem: "samples_history_tree_1")])
        XCTAssertNil(reader.poll(), "no files yet")
        let map = folder.appendingPathComponent("samples_history_1.hmap"), alignment = folder.appendingPathComponent("samples_history_1.haln")
        let trees = folder.appendingPathComponent("samples_history_tree_1.htrees")
        func line(_ iteration: Int, _ node: Int) -> String { return "\(iteration)\t\(node)\t0.5\tsubstitution\t1\tNA\t1\tA\tC\n" }
        let titles = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
        func add(_ text: String, to file: URL) throws {
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        // generation 0 is written, and half a line of generation 10
        try add(titles + line(0, 1) + line(0, 2) + "10\t1\t0.", to: map)
        try add("Iteration\tA\tB\n0\tAC\tAC\n", to: alignment)
        try add("Iteration\tpsi\n0\t(A[&index=1]:1,B[&index=2]:1)[&index=3]:0;\n", to: trees)
        var found = try XCTUnwrap(reader.poll())
        XCTAssertEqual(found.histories.map { $0.name }, ["word"])
        XCTAssertEqual(found.histories.first?.sampleCount, 0, "generation 0 may not be whole yet")
        XCTAssertEqual(found.trees.map { $0.name }, ["psi"])
        XCTAssertNil(reader.poll(), "nothing was added")
        // the rest of the line, and the start of generation 20: generations 0 and 10 are whole
        try add("25\tsubstitution\t1\tNA\t1\tA\tC\n" + line(20, 1), to: map)
        try add("10\tAC\tCC\n", to: alignment)
        found = try XCTUnwrap(reader.poll())
        XCTAssertEqual(found.histories.first?.sampleCount, 2)
        let samples = try XCTUnwrap(found.histories.first?.samples())
        XCTAssertEqual(samples.map { $0.iteration }, [0, 10])
        XCTAssertEqual(samples.map { $0.events.count }, [2, 1])
        XCTAssertEqual(samples.last?.rows.map { $0.joined() }, ["AC", "CC"], "with the alignment of the generation")
        XCTAssertEqual(found.histories.first?.maps.first, titles + line(0, 1) + line(0, 2) + "10\t1\t0.25\tsubstitution\t1\tNA\t1\tA\tC\n")
    }

    /// The Alignment Set Tool: the alignments of the files of mnAlignment, read while they are
    /// written (whole lines only), shown one at a time, and saved with the document.
    /// Samples that are long are taken apart in the background: the window is filled when that is
    /// done, someone looking at an earlier sample stays on it, and what was asked meanwhile is shown last.
    /// A summary is made in the background one at a time: of what is asked for while one is
    /// made, only the last is made, and it is the one shown. The summary of all alignments is the
    /// same when it is asked for again.
    /// As a chain runs, a tool is given the files of its samples again with lines added: only what
    /// was added is read, and a text that is not the one read before is read anew.
    func testOnlyWhatIsAddedToGrowingSamplesIsRead() throws {
        var texts = GrowingTexts<Int>()
        var linesRead = 0
        func count(_ given: [String]) -> [Int] {
            return texts.read(given, empty: 0) { found, lines in
                let lines = lines.split(separator: "\n")
                linesRead += lines.count
                return found + lines.count
            }
        }
        XCTAssertEqual(count(["a\nb\n"]), [2])
        XCTAssertEqual(linesRead, 2)
        XCTAssertEqual(count(["a\nb\nc\nd"]), [4], "a last line that is not ended counts")
        XCTAssertEqual(linesRead, 4, "the two lines read before were not read again")
        XCTAssertEqual(count(["a\nb\nc\nd\ne\n"]), [5], "and it is not counted twice when it is ended")
        XCTAssertEqual(linesRead, 6, "d was read again when it was ended, with e; a, b and c were not")
        XCTAssertEqual(count(["a\nb\nc\nd\ne\n"]), [5])
        XCTAssertEqual(linesRead, 6, "nothing was added")
        XCTAssertEqual(count(["x\ny\nz\nu\nv\nw\n"]), [6], "another text, though longer, is read from its start")
        XCTAssertEqual(count(["x\n"]), [1], "and so is a shorter one")
        XCTAssertEqual(count(["x\n", "p\nq\n"]), [1, 2], "and when there is another run")

        // the two tools count their samples so
        func maps(_ samples: Int) -> SampledHistories {
            var map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n", rows = "Iteration\tA\tB\n"
            for i in 1...samples {
                map += "\(i * 10)\t3\tNA\tstart\t1\t0\t1\tNA\tA\n\(i * 10)\t1\t0.5\tsubstitution\t1\tNA\t1\tA\tC\n"
                rows += "\(i * 10)\tC\tA\n"
            }
            return SampledHistories(name: "seq", label: "", treeName: "psi", maps: [map], alignments: [rows])
        }
        func trees(_ samples: Int) -> [SampledTrees] {
            return [SampledTrees(name: "psi", runs: ["Iteration\tpsi\n" + (1...samples).map { "\($0 * 10)\t(A[&index=1]:\($0),B[&index=2]:1)[&index=3]:0;\n" }.joined()])]
        }
        let set = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        for samples in [3, 7, 7, 12, 5] {
            set.take(histories: [maps(samples)], trees: trees(samples))
            XCTAssertEqual(set.sampleCount, samples)
            XCTAssertEqual(set.sampleCount, set.histories[0].sampleCount)
            XCTAssertNotNil(set.tree(of: set.histories[0], run: 1, iteration: samples * 10), "the tree of the last sample")
            XCTAssertNil(set.tree(of: set.histories[0], run: 1, iteration: (samples + 1) * 10), "no tree of a run before is left")
        }
        set.clear()
        XCTAssertEqual(set.sampleCount, 0)
        let alignments = AlignmentSet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        for samples in [2, 9, 9, 4] {
            alignments.take(alignments: [SampledAlignments(name: "x", label: "", runs: [maps(samples).alignments[0]])])
            XCTAssertEqual(alignments.sampleCount, samples)
        }

    }

    /// The samples of mappings and alignments are saved compressed, in pieces: when they have
    /// grown, only what was added is compressed, and what is read again is what was saved.
    func testOnlyWhatIsAddedToTheSamplesIsPackedWhenTheyAreSaved() throws {
        // a text in its pieces
        var packed = PackedText(), budget = Int.max
        var text = ""
        func line(_ i: Int) -> String { return "\(i * 10)\t3\tNA\tstart\t1\t0\t1\tNA\tžə̑\(i % 7)\n" }
        PackedText.bytesPacked = 0
        var added = 0
        for step in 1...200 {
            let more = (1...50).map { line(step * 50 + $0) }.joined()
            text += more
            added += more.utf8.count
            packed.pack(text, budget: &budget)
            XCTAssertEqual(packed.lengths.reduce(0, +), text.utf8.count)
            XCTAssertEqual(PackedText.read(packed.pieces)?.text, text, "step \(step)")
        }
        XCTAssertLessThanOrEqual(packed.pieces.count, 9, "the pieces are put together as the text grows: \(packed.lengths)")
        XCTAssertLessThan(PackedText.bytesPacked, added * 10, "each byte is compressed a few times, and not once for every time the text was saved (\(PackedText.bytesPacked) for \(added))")
        let before = PackedText.bytesPacked
        packed.pack(text, budget: &budget)
        XCTAssertEqual(PackedText.bytesPacked, before, "a text that has not grown is not packed again")
        // with nothing left to put pieces together with, what was added is still packed
        var none = 0
        packed.pack(text + line(1), budget: &none)
        XCTAssertEqual(PackedText.read(packed.pieces)?.text, text + line(1))
        XCTAssertEqual(PackedText.bytesPacked, before + line(1).utf8.count)
        // another text is packed anew
        packed.pack("another\n", budget: &budget)
        XCTAssertEqual(PackedText.read(packed.pieces)?.text, "another\n")
        packed.pack("", budget: &budget)
        XCTAssertEqual(PackedText.read(packed.pieces)?.text, "")

        // the two tools: saved and read again, and saved again as the samples grow
        func maps(_ samples: Int) -> SampledHistories {
            var map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n", rows = "Iteration\tA\tB\n"
            for i in 1...samples {
                map += "\(i * 10)\t3\tNA\tstart\t1\t0\t1\tNA\tA\n\(i * 10)\t1\t0.5\tsubstitution\t1\tNA\t1\tA\tC\n"
                rows += "\(i * 10)\tC\tA\n"
            }
            return SampledHistories(name: "seq", label: "", treeName: "psi", maps: [map, map], alignments: [rows, rows])
        }
        func trees(_ samples: Int) -> [SampledTrees] {
            return [SampledTrees(name: "psi", runs: ["Iteration\tpsi\n" + (1...samples).map { "\($0 * 10)\t(A[&index=1]:\($0),B[&index=2]:1)[&index=3]:0;\n" }.joined(), "second"])]
        }
        // (the tools are saved and read with an analysis of their own, which is kept: a tool does not outlive its analysis)
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let own = Analysis(name: "packing")
        RevImportTests.keptEurope4.append(own)
        let set = HistorySet(frameOnCanvas: frame, analysis: own)
        let alignments = AlignmentSet(frameOnCanvas: frame, analysis: own)
        own.tools = [set, alignments]
        func readAgain(_ saved: Data) throws -> (HistorySet, AlignmentSet, Analysis) {
            let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: saved) as? Analysis)
            RevImportTests.keptEurope4.append(read)
            return (try XCTUnwrap(read.tools.first as? HistorySet), try XCTUnwrap(read.tools.last as? AlignmentSet), read)
        }
        var archives: [Int: Data] = [:]
        for samples in [400, 500, 500, 600] {
            set.take(histories: [maps(samples)], trees: trees(samples))
            alignments.take(alignments: [SampledAlignments(name: "x", label: "words", runs: maps(samples).alignments)])
            let whole = [maps(samples)].reduce(0) { $0 + $1.maps.reduce(0) { $0 + $1.utf8.count } + $1.alignments.reduce(0) { $0 + $1.utf8.count } }
            PackedText.bytesPacked = 0
            let saved = NSKeyedArchiver.archivedData(withRootObject: own)
            if let earlier = archives[samples] {
                XCTAssertEqual(PackedText.bytesPacked, 0, "nothing was added")
                XCTAssertEqual(saved, earlier)
            } else if samples > 400 {
                // (what was added, and now and then a piece that is put together with the one before it)
                let all = whole + alignments.alignments.reduce(0) { $0 + $1.runs.reduce(0) { $0 + $1.utf8.count } } + set.trees.reduce(0) { $0 + $1.runs.reduce(0) { $0 + $1.utf8.count } }
                XCTAssertLessThan(PackedText.bytesPacked, all * 3 / 4, "what was added was packed, and not all \(all) bytes again")
            }
            archives[samples] = saved
            XCTAssertGreaterThan(set.savedSize, 0)
            XCTAssertLessThan(set.savedSize, whole / 4, "compressed")
            let (read, readAlignments, readAnalysis) = try readAgain(saved)
            XCTAssertEqual(read.histories, set.histories, "\(samples)")
            XCTAssertEqual(read.trees, set.trees)
            XCTAssertEqual(read.sampleCount, samples * 2, "of the two runs")
            XCTAssertEqual(readAlignments.alignments, alignments.alignments)
            // tools that were read save what they read without packing it again
            PackedText.bytesPacked = 0
            let savedAgain = NSKeyedArchiver.archivedData(withRootObject: readAnalysis)
            XCTAssertEqual(PackedText.bytesPacked, 0)
            XCTAssertEqual(try readAgain(savedAgain).0.histories, set.histories)
        }
        // a tool that is emptied saves nothing, and filled again it saves what it holds
        set.clear()
        XCTAssertEqual(set.savedSize, 0)
        set.take(histories: [maps(3)], trees: trees(3))
        XCTAssertEqual(try readAgain(NSKeyedArchiver.archivedData(withRootObject: own)).0.histories, [maps(3)])
    }

    func testSummariesAreMadeOneAtATime() throws {
        func histories(_ name: String, substitutions: Int) -> SampledHistories {
            var map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n", rows = "Iteration\tA\tB\n"
            for i in 1...300 {
                for site in 1...20 { map += "\(i * 10)\t3\tNA\tstart\t\(site)\t\(site - 1)\t\(site)\tNA\tA\n" }
                for site in 1...substitutions { map += "\(i * 10)\t1\t0.5\tsubstitution\t\(site)\tNA\t\(site)\tA\tC\n" }
                rows += "\(i * 10)\t\(String(repeating: "C", count: substitutions))\(String(repeating: "A", count: 20 - substitutions))\t\(String(repeating: "A", count: 20))\n"
            }
            return SampledHistories(name: name, label: "", maps: [map], alignments: [rows])
        }
        let analysis = Analysis(name: "summaries")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let set = HistorySet(frameOnCanvas: frame, analysis: analysis)
        let tool = HistorySetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [set, tool]
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: set, type: .historySummary)))
        set.burninFraction = 0
        set.take(histories: [histories("x", substitutions: 2), histories("y", substitutions: 5)], trees: [])
        let window = HistorySetSummaryWindowController(tool: tool)
        // asked many times over while the first is made: the last is what is shown
        for _ in 0..<20 { window.choose(.alignment(0)); window.choose(.all); window.choose(.alignment(1)) }
        func wait(until done: () -> Bool) {
            for _ in 0..<400 where !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        wait { window.summary.scope == .alignment(1) && window.statusLabel.stringValue != "Summarizing…" }
        XCTAssertEqual(window.summary.scope, .alignment(1))
        XCTAssertEqual(window.summary.mappings, 300)
        XCTAssertEqual(window.summary.statistics.first { $0.name == MappingSummary.substitutions }?.mean, 5)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(window.summary.scope, .alignment(1), "nothing asked for earlier is shown after it")

        // numbers are shown with four figures, and a large one is written out
        XCTAssertEqual([0.5, 2, 12.3456, 1234.56, 9999.4, 12345.6, 1234567].map { MappingSummary.text($0) }, ["0.5", "2", "12.35", "1235", "9999", "12346", "1234567"])
        XCTAssertEqual(MappingSummary.text(.nan), "–")
        let summarizer = MappingSummarizer(histories: set.histories, burninFraction: 0)
        let all = summarizer.summary(scope: .all)
        XCTAssertEqual(all.statistics.first { $0.name == MappingSummary.substitutions }?.mean, 7)
        XCTAssertEqual(all.alignments, 2)
        XCTAssertEqual(summarizer.summary(scope: .alignment(0)).statistics.first { $0.name == MappingSummary.substitutions }?.mean, 2)
        XCTAssertEqual(summarizer.summary(scope: .alignment(1), site: 5).site, 5)
        XCTAssertEqual(summarizer.summary(scope: .all), all)
    }

    func testLongSamplesAreReadInTheBackground() throws {
        func alignments(_ count: Int) -> String {
            var text = "Iteration\tA\tB\n"
            for i in 1...count { text += "\(i * 10)\t\(String(repeating: i % 2 == 0 ? "A" : "C", count: 200))\t\(String(repeating: "G", count: 200))\n" }
            return text
        }
        func wait(until done: () -> Bool) {
            for _ in 0..<200 where !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        let long = alignments(1000)
        XCTAssertGreaterThan(long.utf8.count, HistorySet.mostReadAtOnce)
        let tool = AlignmentSet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        tool.take(alignments: [SampledAlignments(name: "x", label: "", runs: [long]), SampledAlignments(name: "y", label: "", runs: [alignments(3)])])
        let window = AlignmentSetWindowController(tool: tool)
        XCTAssertTrue(window.samples.isEmpty, "the long samples are not read on the main thread")
        wait { window.samples.count == 1000 }
        XCTAssertEqual(window.samples.count, 1000)
        XCTAssertEqual(window.slider.integerValue, 1000, "the last sample is shown")
        XCTAssertTrue(window.sizeLabel.stringValue.contains("500 of the 1000 samples have this alignment"), window.sizeLabel.stringValue)
        // an earlier sample stays shown when the chain adds samples
        window.show(sample: 7)
        tool.take(alignments: [SampledAlignments(name: "x", label: "", runs: [alignments(1100)]), SampledAlignments(name: "y", label: "", runs: [alignments(3)])])
        wait { window.samples.count == 1100 }
        XCTAssertEqual(window.samples.count, 1100)
        XCTAssertEqual(window.slider.integerValue, 7)
        XCTAssertTrue(window.sampleLabel.stringValue.hasPrefix("7 of 1100: generation 70 (burn-in)"), window.sampleLabel.stringValue)
        // what is asked while samples are read is what is shown in the end
        tool.take(alignments: [SampledAlignments(name: "x", label: "", runs: [alignments(1200)]), SampledAlignments(name: "y", label: "", runs: [alignments(3)])])
        window.choose(alignment: 1)
        wait { window.samples.count == 3 }
        XCTAssertEqual(window.samples.count, 3)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(window.samples.count, 3, "the samples read for the variable shown before do not replace them")

        // the mappings, likewise
        func histories(_ count: Int) -> SampledHistories {
            var map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n", rows = "Iteration\tA\tB\n", trees = ""
            for i in 1...count {
                for site in 1...40 { map += "\(i * 10)\t3\tNA\tstart\t\(site)\t\(site - 1)\t\(site)\tNA\tA\n" }
                map += "\(i * 10)\t1\t0.5\tsubstitution\t1\tNA\t1\tA\tC\n"
                rows += "\(i * 10)\tC\(String(repeating: "A", count: 39))\t\(String(repeating: "A", count: 40))\n"
                trees += "\(i * 10)\t(A[&index=1]:1,B[&index=2]:1)[&index=3]:0;\n"
            }
            sampledTrees = "Iteration\tpsi\n" + trees
            return SampledHistories(name: "seq", label: "", treeName: "psi", maps: [map], alignments: [rows])
        }
        var sampledTrees = ""
        let many = histories(400)
        XCTAssertGreaterThan(many.maps[0].utf8.count, HistorySet.mostReadAtOnce)
        let set = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        set.take(histories: [many], trees: [SampledTrees(name: "psi", runs: [sampledTrees])])
        let viewer = HistorySetWindowController(tool: set)
        XCTAssertTrue(viewer.samples.isEmpty, "the long samples are not read on the main thread")
        wait { viewer.samples.count == 400 }
        XCTAssertEqual(viewer.samples.count, 400)
        XCTAssertEqual(viewer.slider.integerValue, 400)
        XCTAssertNotNil(viewer.treeView.mapped, "the mapping of the last sample is drawn on its tree")
        XCTAssertEqual(viewer.modelStates, ["A", "C", "G", "T"])
        viewer.show(sample: 5)
        let more = histories(450)
        set.take(histories: [more], trees: [SampledTrees(name: "psi", runs: [sampledTrees])])
        wait { viewer.samples.count == 450 }
        XCTAssertEqual(viewer.samples.count, 450)
        XCTAssertEqual(viewer.slider.integerValue, 5, "an earlier sample stays shown")
        XCTAssertTrue(viewer.sampleLabel.stringValue.hasPrefix("5 of 450: generation 50 (burn-in)"), viewer.sampleLabel.stringValue)
        // a change of the burn-in marks the sample anew, and reads nothing
        set.burninFraction = 0.0
        XCTAssertTrue(viewer.sampleLabel.stringValue.hasPrefix("5 of 450: generation 50") && !viewer.sampleLabel.stringValue.contains("burn-in"), viewer.sampleLabel.stringValue)
    }

    func testTheAlignmentSetToolHoldsSampledAlignments() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("alignments-while-running-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let records = [HistoryRecord(name: "word[1]", label: "word_1", tree: "", stem: "samples_alignment_1_1"),
                       HistoryRecord(name: "word[2]", label: "word_2", tree: "", stem: "samples_alignment_1_2")]
        let reader = AlignmentReader(directory: folder, records: records)
        XCTAssertNil(reader.poll(), "no files yet")
        func add(_ text: String, to name: String) throws {
            let file = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        // letters for the first word; numbers of states (with spaces between them) for the second
        try add("Iteration\tLatin\tSpanish\tFrench\n0\tAC-T\tACGT\tA--T\n10\tAC", to: "samples_alignment_1_1.saln")
        try add("Iteration\tLatin\tFrench\n0\t12 7 -\t12 - 30\n", to: "samples_alignment_1_2.saln")
        var found = try XCTUnwrap(reader.poll())
        XCTAssertEqual(found.map { $0.name }, ["word[1]", "word[2]"])
        XCTAssertEqual(found.map { $0.sampleCount }, [1, 1], "the half line of generation 10 is not read yet")
        XCTAssertNil(reader.poll(), "nothing was added")
        try add("T\tACT\tA-T\n20\tACT\tACT\tA-T\n", to: "samples_alignment_1_1.saln")
        found = try XCTUnwrap(reader.poll())
        XCTAssertEqual(found.map { $0.sampleCount }, [3, 1])
        let samples = found[0].samples()
        XCTAssertEqual(samples.map { $0.iteration }, [0, 10, 20])
        XCTAssertEqual(samples.map { $0.siteCount }, [4, 3, 3])
        XCTAssertEqual(samples[0].taxa, ["Latin", "Spanish", "French"])
        XCTAssertEqual(samples[0].rows, [["A", "C", "-", "T"], ["A", "C", "G", "T"], ["A", "-", "-", "T"]])
        XCTAssertEqual(samples[0].text, "          1 2 3 4\nLatin     A C - T\nSpanish   A C G T\nFrench    A - - T\n")
        let numbers = try XCTUnwrap(found[1].samples().first)
        XCTAssertEqual(numbers.rows, [["12", "7", "-"], ["12", "-", "30"]], "states of more than one character are cells of their own")
        XCTAssertEqual(numbers.text, "          1  2  3\nLatin    12  7  -\nFrench   12  - 30\n")
        XCTAssertEqual(found[0].listedName, "word_1 (word[1])")

        // the tool
        let analysis = Analysis(name: "alignments")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let tool = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, tool]
        XCTAssertEqual(tool.descriptiveName, "Alignment Set Tool")
        XCTAssertEqual(tool.inlets.map { $0.type }, [.sampledAlignments])
        XCTAssertEqual(tool.outlets.map { $0.type }, [.alignmentSummary])
        XCTAssertNotNil(NSImage(named: ToolType.alignmentset.rawValue), "the tool has a picture")
        XCTAssertNil(mcmc.alignmentsEvery, "no alignments are recorded with no Alignment Set joined")
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: mcmc, type: .sampledAlignments)))
        XCTAssertEqual(mcmc.alignmentsEvery, 100)
        tool.every = 25
        XCTAssertEqual(mcmc.alignmentsEvery, 25)
        XCTAssertNil(mcmc.historiesEvery, "an Alignment Set does not have the mappings recorded")
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: .alignmentSetDidChange, object: tool, queue: nil) { _ in changes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        mcmc.sendAlignmentsToConnectedTools(found)
        XCTAssertEqual(changes, 1)
        mcmc.sendAlignmentsToConnectedTools(found)
        XCTAssertEqual(changes, 1, "the same alignments are not a change")
        XCTAssertEqual(tool.sampleCount, 3)
        XCTAssertEqual(tool.holds, "3 sampled alignments of each of 2 variables")

        // the window: a menu of the variables, and the last sample of the first
        let window = AlignmentSetWindowController(tool: tool)
        XCTAssertEqual(window.alignmentNames, ["word_1 (word[1])", "word_2 (word[2])"])
        XCTAssertEqual(window.sampleLabel.stringValue, "3 of 3: generation 20")
        XCTAssertEqual(window.sizeLabel.stringValue, "3 taxa, 3 sites. 2 of the 3 samples have this alignment.")
        XCTAssertEqual(window.textView.string, samples[2].text)
        window.show(sample: 1)
        XCTAssertEqual(window.sampleLabel.stringValue, "1 of 3: generation 0", "10 percent of 3 samples is no sample of burn-in")
        XCTAssertEqual(window.sizeLabel.stringValue, "3 taxa, 4 sites. No other sample has this alignment.")
        tool.burninFraction = 0.5
        XCTAssertEqual(window.sampleLabel.stringValue, "1 of 3: generation 0 (burn-in)")
        // (more samples arrive: someone who looks at an earlier sample stays on it)
        try add("30\tACT\tACT\tACT\n", to: "samples_alignment_1_1.saln")
        mcmc.sendAlignmentsToConnectedTools(try XCTUnwrap(reader.poll()))
        XCTAssertEqual(window.sampleLabel.stringValue, "1 of 4: generation 0 (burn-in)")
        window.show(sample: 4)
        try add("40\tACT\tACT\tACT\n", to: "samples_alignment_1_1.saln")
        mcmc.sendAlignmentsToConnectedTools(try XCTUnwrap(reader.poll()))
        XCTAssertEqual(window.sampleLabel.stringValue, "5 of 5: generation 40", "and someone who looks at the last sees the new last")
        window.choose(alignment: 1)
        XCTAssertEqual(window.sampleLabel.stringValue, "1 of 1: generation 0")
        XCTAssertEqual(window.textView.string, numbers.text)
        window.window?.layoutIfNeeded()
        XCTAssertFalse(window.window?.contentView?.hasAmbiguousLayout ?? true)

        // saved with the document, and read again
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let again = try XCTUnwrap(restored.tools.compactMap { $0 as? AlignmentSet }.first)
        XCTAssertEqual(restored.tools.compactMap { $0 as? MCMC }.first?.alignmentSets.count, 1, "still joined to the MCMC Tool")
        XCTAssertEqual(again.alignments, tool.alignments)
        XCTAssertEqual(again.every, 25)
        XCTAssertEqual(again.burninFraction, 0.5)

        // the files of a run that has ended
        XCTAssertEqual(mcmc.readSampledAlignments(records, in: folder), tool.alignments)
        tool.clear()
        XCTAssertTrue(tool.alignments.isEmpty)
        XCTAssertEqual(window.alignmentNames, [])
        XCTAssertEqual(window.textView.string, "")
    }

    /// The Stochastic Mapping Summary Tool: the numbers of events in a mapping and the changes,
    /// over the mappings after the burn-in, of all alignments or of one. One site is summarized
    /// only if the alignment is the same in every mapping.
    func testStochasticMappingsAreSummarizedInNumbers() throws {
        let titles = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
        func start(_ iteration: Int, _ link: Int, _ state: String) -> String { return "\(iteration)\t3\tNA\tstart\t\(link)\t\(link - 1)\t\(link)\tNA\t\(state)\n" }
        func substitution(_ iteration: Int, _ link: Int, _ from: String, _ to: String) -> String { return "\(iteration)\t1\t0.5\tsubstitution\t\(link)\tNA\t\(link)\t\(from)\t\(to)\n" }
        // the first alignment is the same in every sample; generation 0 is burn-in (a quarter of 4 samples)
        var first = titles + start(0, 1, "a") + start(0, 2, "c") + String(repeating: substitution(0, 1, "a", "t") + substitution(0, 1, "t", "a"), count: 4)
        first += start(10, 1, "a") + start(10, 2, "c") + substitution(10, 1, "a", "c")
        first += start(20, 1, "c") + start(20, 2, "c") + substitution(20, 1, "c", "a")
        // (site 1 is not there at the start of the third: it is inserted; and a residue in no site comes and goes)
        first += start(30, 2, "c") + "30\t2\t0.1\tinsertion\t1\t0\t1\tNA\ta\n" + substitution(30, 1, "a", "c") + substitution(30, 2, "c", "g") + substitution(30, 2, "g", "c")
        first += "30\t2\t0.2\tinsertion\t5\t2\tNA\tNA\tg\n30\t2\t0.4\tdeletion\t5\tNA\tNA\tg\tNA\n"
        let firstAlignment = "Iteration\tA\tB\n0\tac\tcc\n10\tac\tcc\n20\tac\tcc\n30\tac\tcc\n"
        // the second alignment has one more site in generation 20
        var second = titles + start(0, 1, "a") + start(10, 1, "a")
        second += start(20, 1, "a") + "20\t2\t0.3\tinsertion\t2\t1\t2\tNA\tg\n"
        let secondWithoutLast = second
        second += start(30, 1, "a") + substitution(30, 1, "a", "t") + substitution(30, 1, "t", "a")
        let secondAlignment = "Iteration\tA\tB\n0\ta\ta\n10\ta\ta\n20\ta-\tag\n30\ta\ta\n"
        let histories = [SampledHistories(name: "word[1]", label: "word_1", treeName: "", maps: [first], alignments: [firstAlignment]),
                         SampledHistories(name: "word[2]", label: "word_2", treeName: "", maps: [second], alignments: [secondAlignment])]
        let summarizer = MappingSummarizer(histories: histories, burninFraction: 0.25)

        // one alignment, all sites
        var summary = summarizer.summary(scope: .alignment(0))
        XCTAssertEqual(summary.mappings, 3)
        XCTAssertEqual(summary.burnin, 1)
        XCTAssertEqual(summary.alignments, 1)
        XCTAssertEqual(summary.fixedSites, 2, "the same alignment in every mapping")
        XCTAssertNil(summary.site)
        XCTAssertEqual(summary.statistics.map { $0.name }, ["Insertions", "Deletions", "Substitutions", "All events", "Sites of the alignment"])
        func row(_ name: String) throws -> MappingSummary.Statistic { return try XCTUnwrap(summary.statistics.first { $0.name == name }, name) }
        XCTAssertEqual(try row("Insertions").mean, 2.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Insertions").most, 2)
        XCTAssertEqual(try row("Deletions").mean, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").mean, 5.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").sd, (4.0 / 3.0).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").median, 1)
        XCTAssertEqual(try row("Substitutions").lower, 1, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").upper, 1 + 2 * 0.95, accuracy: 1e-12, "between the second and the third of 1, 1, 3")
        XCTAssertEqual(try row("Substitutions").least, 1)
        XCTAssertEqual(try row("Substitutions").most, 3)
        XCTAssertEqual(try row("All events").mean, 8.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Sites of the alignment").mean, 2)
        XCTAssertEqual(summary.changes.first, MappingSummary.Change(change: "a\u{2192}c", kind: .substitution, mean: 2.0 / 3.0, share: 2.0 / 3.0))
        XCTAssertEqual(Set(summary.changes.map { $0.change }), ["a\u{2192}c", "c\u{2192}a", "c\u{2192}g", "g\u{2192}c", "+a", "+g", "\u{2212}g"])
        XCTAssertFalse(summary.changes.contains { $0.change.contains("t") }, "the mapping of the burn-in is left out")
        XCTAssertEqual(summary.changes.first { $0.change == "+g" }?.kind, .insertion)
        XCTAssertEqual(summary.changes.first { $0.change == "\u{2212}g" }?.kind, .deletion)
        XCTAssertTrue(summary.beginnings.isEmpty)

        // one site of it
        summary = summarizer.summary(scope: .alignment(0), site: 1)
        XCTAssertEqual(summary.site, 1)
        XCTAssertEqual(summary.statistics.map { $0.name }, ["Insertions", "Deletions", "Substitutions", "All events"])
        XCTAssertEqual(try row("Substitutions").mean, 1)
        XCTAssertEqual(try row("Substitutions").sd, 0)
        XCTAssertEqual(try row("Insertions").mean, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Deletions").most, 0, "the residue that is deleted is in no site")
        XCTAssertEqual(summary.changes.map { $0.change }.prefix(1), ["a\u{2192}c"])
        XCTAssertEqual(Set(summary.changes.map { $0.change }), ["a\u{2192}c", "c\u{2192}a", "+a"])
        XCTAssertEqual(summary.beginnings, [MappingSummary.Share(name: "a", share: 1.0 / 3.0), MappingSummary.Share(name: "c", share: 1.0 / 3.0),
                                            MappingSummary.Share(name: "inserted later", share: 1.0 / 3.0)])
        XCTAssertEqual(summary.substitutionNumbers, [MappingSummary.Share(name: "1", share: 1)])
        summary = summarizer.summary(scope: .alignment(0), site: 2)
        XCTAssertEqual(summary.beginnings, [MappingSummary.Share(name: "c", share: 1)])
        XCTAssertEqual(summary.substitutionNumbers, [MappingSummary.Share(name: "0", share: 2.0 / 3.0), MappingSummary.Share(name: "2", share: 1.0 / 3.0)])
        XCTAssertEqual(Set(summary.changes.map { $0.change }), ["c\u{2192}g", "g\u{2192}c"])
        XCTAssertEqual(summarizer.summary(scope: .alignment(0), site: 7).site, 2, "a site past the last is the last")

        // an alignment that differs among the mappings: no site of it is summarized
        summary = summarizer.summary(scope: .alignment(1), site: 1)
        XCTAssertNil(summary.fixedSites)
        XCTAssertNil(summary.site)
        XCTAssertEqual(try row("Insertions").mean, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").most, 2)
        XCTAssertEqual(try row("Sites of the alignment").most, 2)
        XCTAssertEqual(try row("Sites of the alignment").least, 1)

        // all alignments: the events of the mappings of a sample are added up
        summary = summarizer.summary(scope: .all, site: 1)
        XCTAssertEqual(summary.alignments, 2)
        XCTAssertEqual(summary.mappings, 3)
        XCTAssertNil(summary.fixedSites)
        XCTAssertNil(summary.site, "a site is of one alignment")
        XCTAssertEqual(try row("Insertions").mean, 1)
        XCTAssertEqual(try row("Insertions").median, 1)
        XCTAssertEqual(try row("Deletions").mean, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").mean, 7.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try row("Substitutions").most, 5)
        XCTAssertEqual(try row("All events").most, 8)
        XCTAssertEqual(try row("Sites of the alignment").mean, 10.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(summary.changes.first { $0.change == "+g" }?.mean ?? 0, 2.0 / 3.0, accuracy: 1e-12, "in both alignments")
        // (while a chain runs, an alignment may lack the last sample: a sample that not every alignment has is left out)
        let behind = MappingSummarizer(histories: [histories[0], SampledHistories(name: "word[2]", label: "word_2", treeName: "", maps: [secondWithoutLast], alignments: [secondAlignment])],
                                       burninFraction: 0.25)
        XCTAssertEqual(behind.summary(scope: .all).mappings, 2)
        XCTAssertEqual(behind.summary(scope: .alignment(0)).mappings, 3)
        XCTAssertEqual(MappingSummarizer(histories: [], burninFraction: 0.1).summary(scope: .all).mappings, 0)

        // the tools
        let analysis = Analysis(name: "summary")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let set = HistorySet(frameOnCanvas: frame, analysis: analysis)
        let tool = HistorySetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [set, tool]
        XCTAssertEqual(tool.descriptiveName, "Stochastic Mapping Summary Tool")
        XCTAssertEqual(tool.inlets.map { $0.type }, [.historySummary])
        XCTAssertEqual(set.outlets.map { $0.type }, [.historySummary])
        XCTAssertNotNil(NSImage(named: ToolType.historysetsummary.rawValue), "the tool has a picture")
        XCTAssertNil(tool.source)
        XCTAssertFalse(tool.hasMappings)
        HistorySetSummaryWindowController.summarizesInBackground = false
        defer { HistorySetSummaryWindowController.summarizesInBackground = true }
        let window = HistorySetSummaryWindowController(tool: tool)
        XCTAssertEqual(window.noteLabel.stringValue, "No Stochastic Mapping Tool is connected to the tool.")
        XCTAssertEqual(window.numberOfRows(in: window.statisticsTable), 0)
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: set, type: .historySummary)))
        XCTAssertTrue(tool.source === set)
        set.burninFraction = 0.25
        XCTAssertEqual(window.noteLabel.stringValue, "The Stochastic Mapping Tool holds no mappings. Run the analysis to sample them.")
        set.take(histories: histories, trees: [])
        XCTAssertTrue(tool.hasMappings)

        // the window: all alignments first
        XCTAssertEqual(window.scopeNames, ["All 2 alignments", "word_1 (word[1])", "word_2 (word[2])"])
        XCTAssertEqual(window.summary.scope, .all)
        XCTAssertEqual(window.numberOfRows(in: window.statisticsTable), 5)
        XCTAssertEqual(window.text(in: window.statisticsTable, column: "name", row: 2), "Substitutions")
        XCTAssertEqual(window.text(in: window.statisticsTable, column: "mean", row: 2), "2.333")
        XCTAssertEqual(window.text(in: window.statisticsTable, column: "interval", row: 2), "1 to 4.8")
        XCTAssertEqual(window.text(in: window.statisticsTable, column: "most", row: 2), "5")
        XCTAssertTrue(window.noteLabel.stringValue.hasPrefix("The numbers are of the mappings of all 2 alignments together"), window.noteLabel.stringValue)
        XCTAssertEqual(window.sitesPopup.item(at: 1)?.isEnabled, false, "one site is of one alignment")
        XCTAssertEqual(window.statusLabel.stringValue, "3 mappings summarized; 1 left out as burn-in. Burn-in: 25% of each run, set in the Stochastic Mapping Tool.")
        // one alignment that is the same in every mapping: one site can be chosen
        window.choose(.alignment(0))
        XCTAssertEqual(window.scopePopup.indexOfSelectedItem, 1)
        XCTAssertEqual(window.summary.scope, .alignment(0))
        XCTAssertEqual(window.sitesPopup.item(at: 1)?.isEnabled, true)
        XCTAssertEqual(window.noteLabel.stringValue, "The alignment is the same in all 3 mappings (2 sites), so the mappings of one site can be summarized too.")
        XCTAssertTrue(window.siteField.isHidden)
        XCTAssertEqual(window.siteLabel.stringValue, "")
        XCTAssertEqual(window.text(in: window.changesTable, column: "change", row: 0), "a\u{2192}c")
        XCTAssertEqual(window.text(in: window.changesTable, column: "kind", row: 0), "substitution")
        XCTAssertEqual(window.text(in: window.changesTable, column: "mean", row: 0), "0.6667")
        XCTAssertEqual(window.text(in: window.changesTable, column: "share", row: 0), "66.7%")
        window.choose(site: 2)
        XCTAssertEqual(window.summary.site, 2)
        XCTAssertFalse(window.siteField.isHidden)
        XCTAssertEqual(window.siteField.stringValue, "2")
        XCTAssertEqual(window.siteCountLabel.stringValue, "of 2 sites")
        XCTAssertEqual(window.statisticsTable.tableColumns.first?.title, "At site 2, in a mapping")
        XCTAssertEqual(window.numberOfRows(in: window.statisticsTable), 4)
        XCTAssertEqual(window.siteLabel.stringValue, "State of site 2 at the history origin: c (100.0%).\nNumber of substitutions at the site: 0 (66.7%), 2 (33.3%).")
        window.choose(site: 1)
        XCTAssertEqual(window.siteLabel.stringValue, "State of site 1 at the history origin: a (33.3%), c (33.3%), inserted later (33.3%).\nNumber of substitutions at the site: 1 (100.0%).")
        // (with less burn-in the mapping of generation 0 is summarized too)
        set.burninFraction = 0
        XCTAssertEqual(window.summary.mappings, 4)
        XCTAssertEqual(window.summary.site, 1, "the site stays chosen")
        XCTAssertTrue(window.summary.changes.contains { $0.change == "a\u{2192}t" })
        set.burninFraction = 0.25
        // an alignment that differs among the mappings: all sites only
        window.choose(.alignment(1))
        XCTAssertNil(window.summary.site)
        XCTAssertFalse(window.wantsOneSite)
        XCTAssertEqual(window.sitesPopup.item(at: 1)?.isEnabled, false)
        XCTAssertTrue(window.siteField.isHidden)
        XCTAssertEqual(window.statisticsTable.tableColumns.first?.title, "In a mapping")
        XCTAssertEqual(window.noteLabel.stringValue, "The alignment differs among the mappings, so a site of one mapping is not the same site of another. The mappings are summarized over all sites.")
        window.window?.layoutIfNeeded()
        XCTAssertFalse(window.window?.contentView?.hasAmbiguousLayout ?? true)
        // the mappings change: the alignment that was chosen stays chosen
        set.take(histories: histories.reversed(), trees: [])
        XCTAssertEqual(window.scopeNames, ["All 2 alignments", "word_2 (word[2])", "word_1 (word[1])"])
        XCTAssertEqual(window.summary.scope, .alignment(0))
        XCTAssertNil(window.summary.fixedSites)
        // one alignment only: the menu has no item for all
        set.take(histories: [histories[0]], trees: [])
        XCTAssertEqual(window.scopeNames, ["word_1 (word[1])"])
        XCTAssertEqual(window.summary.scope, .alignment(0))
        XCTAssertEqual(window.summary.fixedSites, 2)
        set.clear()
        XCTAssertEqual(window.scopeNames, [])
        XCTAssertEqual(window.numberOfRows(in: window.statisticsTable), 0)
        XCTAssertEqual(window.statusLabel.stringValue, "")

        // saved with the document: the tool and its arrow
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let again = try XCTUnwrap(restored.tools.compactMap { $0 as? HistorySetSummary }.first)
        XCTAssertTrue(again.source === restored.tools.compactMap { $0 as? HistorySet }.first)
    }

    /// Under an ordinary substitution model (dnPhyloCTMC) the alignment is fixed, and the MCMC Tool
    /// records the substitutions at every site (mnCTMCStochasticMap) when a Stochastic Mapping Tool
    /// is joined to it. The tool is not added for such a model unless the script asked for the
    /// mappings. Each mapping that arrives gives, at the tips of its tree, the alignment. The tree
    /// of the model has no root: the node the history starts at has three branches below it, and
    /// all three have their part of the mapping. A site is the same site in every mapping, so the
    /// mappings of one site can be summarized. (The test needs a RevBayes that has mnCTMCStochasticMap.)
    func testMappingsOfAFixedAlignmentArriveAtAStochasticMappingTool() throws {
        try XCTSkipUnless(Tutorials.coreHas("mnCTMCStochasticMap"), "The RevBayes this was built with has no mnCTMCStochasticMap.")
        try buildGTRGamma()
        // the tools that collect the samples: no Stochastic Mapping Tool among them
        let added = mcmc.addSummaryAndDiagnosisTools()
        XCTAssertFalse(added.contains { $0 is HistorySet || $0 is HistorySetSummary || $0 is AlignmentSet }, "\(added.map { $0.name })")
        var settingsWindow = MCMCWindowController(tool: mcmc)
        XCTAssertEqual(settingsWindow.numberOfRows(in: NSTableView()), mcmc.monitors.count + mcmc.customMonitors.count)
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("StochasticMap"))

        // the tool is joined by hand, with the tool that summarizes its mappings
        let set = HistorySet(frameOnCanvas: frame, analysis: analysis)
        let summaryTool = HistorySetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [set, summaryTool]
        analysis.arrows.append(try XCTUnwrap(Connection(to: set, from: mcmc, type: .histories)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summaryTool, from: set, type: .historySummary)))
        set.every = 10
        mcmc.generations = 60
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        XCTAssertEqual(mcmc.settingsWarnings(), [])
        // the list of the monitors has a line for the mappings now, the last: no line for sampled alignments
        settingsWindow = MCMCWindowController(tool: mcmc)
        let monitorRows = settingsWindow.numberOfRows(in: NSTableView())
        XCTAssertEqual(monitorRows, mcmc.monitors.count + mcmc.customMonitors.count + 1)
        XCTAssertTrue(settingsWindow.isMappingsRow(monitorRows - 1))
        XCTAssertFalse(settingsWindow.isAlignmentsRow(monitorRows - 1))
        XCTAssertFalse(settingsWindow.isAlignmentsRow(monitorRows - 2))
        XCTAssertTrue(MCMCWindowController.mappingsMonitorText(sampled: false, fixed: true).contains("(mnCTMCStochasticMap)"))
        XCTAssertTrue(MCMCWindowController.mappingsMonitorText(sampled: true, fixed: false).contains("(mnTKF91StochasticMap)"))
        XCTAssertTrue(MCMCWindowController.mappingsMonitorText(sampled: true, fixed: true).contains("mnTKF91StochasticMap, mnCTMCStochasticMap"))
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)

        // the run
        let finished = expectation(description: "the analysis finishes")
        var outcome: AnalysisRunner.Outcome?
        let runner = AnalysisRunner(analysis: analysis)
        runner.start { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        XCTAssertEqual(outcome, .finished, mcmc.log)
        XCTAssertEqual(set.histories.map { $0.name }, ["seq"])
        XCTAssertEqual(set.histories.first?.states, ["A", "C", "G", "T"], "the states of the model, for the colors of the states")
        XCTAssertEqual(set.trees.map { $0.name }, ["psi"])
        // (generations 0, 10, ..., 60)
        XCTAssertEqual(set.sampleCount, 7, mcmc.log)
        XCTAssertTrue(mcmc.log.contains("7 stochastic mappings were sampled for the alignment."), String(mcmc.log.suffix(600)))
        let histories = try XCTUnwrap(set.histories.first)
        let samples = histories.samples()
        XCTAssertEqual(samples.map { $0.iteration }, [0, 10, 20, 30, 40, 50, 60])
        // the alignment as it was read
        var data: [String: [String]] = [:]
        for line in MCMCToolTests.alignment.split(separator: "\n") {
            let words = line.split(separator: " ")
            if words.count == 2, words[1].count == 40 { data[String(words[0])] = words[1].map { String($0) } }
        }
        XCTAssertEqual(data.count, 5)
        var tipsCompared = 0, substitutions = 0
        var branchesWithSubstitutions: Set<Int> = []
        for sample in samples {
            let tree = try XCTUnwrap(set.tree(of: histories, run: sample.run, iteration: sample.iteration), "the tree of the sample")
            let sequences = try XCTUnwrap(sample.sequences(in: tree), "the history fits its tree")
            XCTAssertEqual(sample.insertions, 0)
            XCTAssertEqual(sample.deletions, 0)
            XCTAssertEqual(sample.startSequence.count, 40, "a state for each site at the start")
            XCTAssertEqual(sample.rows.map { $0.count }, Array(repeating: 40, count: 5))
            XCTAssertEqual(MappedTree.siteCount(of: sample), 40)
            // the history starts at the root of the tree as RevBayes holds it, which has three branches below it
            let start = try XCTUnwrap(sample.startNode)
            XCTAssertNil(tree.parents[start])
            XCTAssertEqual(tree.order.filter { tree.parents[$0] == start }.count, 3)
            for event in sample.events where event.kind == .substitution {
                XCTAssertEqual(event.column, event.link, "a link is a site")
                XCTAssertLessThanOrEqual(event.time ?? -1, (tree.lengths[event.node] ?? 0) + 1e-6, "the substitution is on its branch")
                XCTAssertGreaterThanOrEqual(event.time ?? -1, 0)
                branchesWithSubstitutions.insert(event.node)
            }
            // at each tip the history gives the row of the alignment, which is the data
            for (taxon, row) in zip(sample.taxa, sample.rows) {
                let node = try XCTUnwrap(tree.order.first { tree.tips[$0] == [taxon] && !tree.parents.values.contains($0) }, taxon)
                XCTAssertEqual(sequences[node]?.map { $0.state }, row, "generation \(sample.iteration), \(taxon)")
                XCTAssertEqual(row, data[taxon], taxon)
                tipsCompared += 1
            }
            substitutions += sample.substitutions
        }
        XCTAssertEqual(tipsCompared, 35)
        XCTAssertGreaterThan(substitutions, 0)
        print("FIXED ALIGNMENT MAPPINGS: \(substitutions) substitutions in 7 mappings, on \(branchesWithSubstitutions.count) of 7 branches")

        // the summary: no insertions and deletions, and one site can be summarized
        let summarizer = MappingSummarizer(histories: set.histories, burninFraction: 0)
        let ofAll = summarizer.summary(scope: .alignment(0))
        XCTAssertEqual(ofAll.mappings, 7)
        XCTAssertEqual(ofAll.fixedSites, 40)
        XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.insertions }?.mean, 0)
        XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.deletions }?.mean, 0)
        XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? -1, Double(substitutions) / 7, accuracy: 1e-9)
        let ofSites = (1...40).map { summarizer.summary(scope: .alignment(0), site: $0) }
        XCTAssertEqual(ofSites.compactMap { $0.site }, Array(1...40))
        XCTAssertEqual(ofSites.reduce(0) { $0 + ($1.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? 0) }, Double(substitutions) / 7, accuracy: 1e-9,
                       "every substitution is at a site")
        for ofSite in ofSites { XCTAssertEqual(ofSite.beginnings.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9) }
        // (a site at which the taxa differ has a substitution in every mapping)
        let differing = try XCTUnwrap((1...40).first { site in Set(data.values.map { $0[site - 1] }).count > 1 })
        XCTAssertGreaterThanOrEqual(ofSites[differing - 1].statistics.first { $0.name == MappingSummary.substitutions }?.least ?? 0, 1, "site \(differing)")
        HistorySetSummaryWindowController.summarizesInBackground = false
        defer { HistorySetSummaryWindowController.summarizesInBackground = true }
        let summaryWindow = HistorySetSummaryWindowController(tool: summaryTool)
        XCTAssertEqual(summaryWindow.sitesPopup.item(at: 1)?.isEnabled, true, "One site can be chosen")
        XCTAssertTrue(summaryWindow.noteLabel.stringValue.contains("The alignment is the same in all"), summaryWindow.noteLabel.stringValue)

        // the window of the tool: each site ends at each tip with the state of the alignment, and
        // there are no hidden histories to choose
        let window = HistorySetWindowController(tool: set)
        XCTAssertEqual(window.showPopup.item(at: 2)?.isEnabled, false)
        XCTAssertEqual(window.showPopup.item(at: 0)?.isEnabled, true)
        XCTAssertEqual(window.showPopup.item(at: 1)?.isEnabled, true)
        for site in [1, differing, 40] {
            window.choose(.site(site))
            let mapped = try XCTUnwrap(window.treeView.mapped, "site \(site)")
            XCTAssertEqual(mapped.branches.filter { $0.isTip }.count, 5)
            for tip in mapped.branches where tip.isTip {
                XCTAssertTrue(tip.isInHistory, tip.name)
                XCTAssertEqual(tip.endState, tip.tipText, "site \(site), \(tip.name): the state the mapping ends with is the state of the alignment")
            }
        }
        window.choose(.all)
        let allSites = try XCTUnwrap(window.treeView.mapped)
        for tip in allSites.branches where tip.isTip { XCTAssertEqual(tip.tipText, data[tip.name]?.joined(), tip.name) }
        XCTAssertEqual(allSites.branches.reduce(0) { $0 + $1.marks.count }, samples.last?.substitutions)
        XCTAssertTrue(window.textView.string.contains("History: 0 insertions, 0 deletions, "), String(window.textView.string.prefix(900)))

        // a script that records the mappings of a fixed alignment: the settings read from it have the
        // Stochastic Mapping Tool added, with how often the script records them
        analysis.arrows.removeAll { $0.from === mcmc && $0.to === set }
        analysis.arrows.removeAll { $0.from === set && $0.to === summaryTool }
        analysis.tools.removeAll { $0 === set || $0 === summaryTool }
        XCTAssertTrue(mcmc.addSummaryAndDiagnosisTools().isEmpty)
        let settings = RevAnalysisSettings()
        settings.mappingsEvery = 25
        mcmc.adopt(settings)
        let forScript = mcmc.addSummaryAndDiagnosisTools()
        XCTAssertEqual(forScript.compactMap { $0 as? HistorySet }.map { $0.every }, [25])
        XCTAssertEqual(forScript.filter { $0 is HistorySetSummary }.count, 1)
        XCTAssertFalse(forScript.contains { $0 is AlignmentSet }, "no Alignment Set: the alignment is not sampled")
        XCTAssertEqual(mcmc.historiesEvery, 25)
    }

    /// When all sites of a mapping are drawn on the tree, the row of the alignment is written at
    /// each tip. Of a long alignment only the first sites of the row are written, so that the tree
    /// keeps its room.
    func testTheRowOfALongAlignmentIsCutAtTheTips() throws {
        let sites = 100
        var map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
        for site in 1...sites { map += "10\t3\tNA\tstart\t\(site)\t\(site - 1)\t\(site)\tNA\tA\n" }
        map += "10\t1\t0.5\tsubstitution\t70\tNA\t70\tA\tC\n"
        let rowOfA = String(repeating: "A", count: 69) + "C" + String(repeating: "A", count: 30)
        let rowOfB = String(repeating: "A", count: sites)
        let alignments = "Iteration\tA\tB\n10\t\(rowOfA)\t\(rowOfB)\n"
        let trees = "Iteration\tpsi\n10\t(A[&index=1]:1,B[&index=2]:1)[&index=3]:0;\n"
        let histories = SampledHistories(name: "seq", label: "", treeName: "psi", maps: [map], alignments: [alignments])
        let sample = try XCTUnwrap(histories.samples().first)
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(MappedTree.siteCount(of: sample), sites)
        XCTAssertEqual(MappedTree.mostSitesAtATip, 60)
        let all = MappedTree(sample: sample, tree: tree, selection: .all)
        for tip in all.branches where tip.isTip {
            XCTAssertEqual(tip.tipText, String(repeating: "A", count: 60) + " \u{2026}", tip.name)
        }
        XCTAssertEqual(all.branches.first { $0.node == 1 }?.marks.count, 1, "the events are all drawn")
        // (one site, beyond those that are written: its state is at the tip as before)
        let one = MappedTree(sample: sample, tree: tree, selection: .site(70))
        XCTAssertEqual(one.branches.first { $0.node == 1 }?.tipText, "C")
        XCTAssertEqual(one.branches.first { $0.node == 1 }?.endState, "C")
        XCTAssertEqual(one.branches.first { $0.node == 2 }?.endState, "A")
        // an alignment that is not long is written whole
        let short = SampledHistories(name: "seq", label: "", treeName: "psi", maps: ["Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n10\t3\tNA\tstart\t1\t0\t1\tNA\tA\n"],
                                     alignments: ["Iteration\tA\tB\n10\tA\tA\n"])
        XCTAssertEqual(MappedTree(sample: try XCTUnwrap(short.samples().first), tree: tree, selection: .all).branches.first { $0.node == 1 }?.tipText, "A")
    }

    /// The tree of a mapping is drawn in one order, so that the tree of one sample looks as much
    /// like the tree of the next as it can: of the branches below a node the one with fewer tips
    /// is first (the larger group is always the lower one), and of two with as many tips the one
    /// that has the taxon that is earlier in the alignment. How the tree was written does not
    /// matter. Each state of a model with fewer than 25 states has its own color, at every site.
    func testTheTreeOfAMappingIsDrawnInOneOrderWithAColorForEachState() throws {
        func tips(_ newick: String, taxa: [String]) throws -> [String] {
            let tree = try XCTUnwrap(IndexedTree(newick: newick), newick)
            let above = Set(tree.parents.values)
            return MappedTree.drawingOrder(of: tree, taxa: taxa).filter { !above.contains($0) }.compactMap { tree.tips[$0]?.first }
        }
        let taxa = ["A", "B", "C", "D", "E", "F"]
        // a root with three branches: the two single taxa first, E before F; then the group of four, (A, B) before (C, D)
        let written = "(((A[&index=1]:1,B[&index=2]:1)[&index=7]:1,(C[&index=3]:1,D[&index=4]:1)[&index=8]:1)[&index=9]:1,E[&index=5]:1,F[&index=6]:1)[&index=10]:0;"
        XCTAssertEqual(try tips(written, taxa: taxa), ["E", "F", "A", "B", "C", "D"])
        // the same tree written in another order is drawn the same
        let otherwise = "(F[&index=6]:1,((D[&index=4]:1,C[&index=3]:1)[&index=8]:1,(B[&index=2]:1,A[&index=1]:1)[&index=7]:1)[&index=9]:1,E[&index=5]:1)[&index=10]:0;"
        XCTAssertEqual(try tips(otherwise, taxa: taxa), ["E", "F", "A", "B", "C", "D"])
        // the order of two groups of the same size is that of the alignment
        XCTAssertEqual(try tips(written, taxa: taxa.reversed()), ["F", "E", "D", "C", "B", "A"])
        // the group with fewer tips is first at every node
        let ladder = "((A[&index=1]:1,(B[&index=2]:1,(C[&index=3]:1,D[&index=4]:1)[&index=6]:1)[&index=7]:1)[&index=8]:1,E[&index=5]:1)[&index=9]:0;"
        XCTAssertEqual(try tips(ladder, taxa: taxa), ["E", "A", "B", "C", "D"])
        XCTAssertEqual(try tips(ladder, taxa: ["D", "C", "B", "A", "E"]), ["E", "A", "B", "D", "C"])
        // a taxon that is not in the alignment comes after those that are
        XCTAssertEqual(try tips("(A[&index=1]:1,Z[&index=3]:1,B[&index=2]:1)[&index=4]:0;", taxa: ["B", "A"]), ["B", "A", "Z"])
        XCTAssertEqual(try tips("(A[&index=1]:1,Z[&index=3]:1,B[&index=2]:1)[&index=4]:0;", taxa: []), ["A", "B", "Z"], "no alignment: by name")

        // the colors: one for each state of the model, whatever states the site has
        let colors = MappingTreeView.stateColors
        XCTAssertEqual(colors.count, 24)
        XCTAssertEqual(Set(MappingTreeView.stateColorValues).count, 24, "no color twice")
        let nucleotides = ["A", "C", "G", "T"]
        XCTAssertEqual(MappingTreeView.color(ofState: "G", among: ["G", "T"], of: nucleotides), colors[2])
        XCTAssertEqual(MappingTreeView.color(ofState: "G", among: ["T", "A", "G"], of: nucleotides), colors[2])
        XCTAssertEqual(MappingTreeView.color(ofState: "T", among: ["T"], of: nucleotides), colors[3])
        XCTAssertEqual(MappingTreeView.color(ofState: "A", among: ["T", "A"], of: nucleotides), colors[0])
        let twentyFour = (0..<24).map { String($0) }
        XCTAssertEqual(twentyFour.map { MappingTreeView.color(ofState: $0, among: ["23", "0"], of: twentyFour) }, colors)
        // with 25 states or more, or states that are not known: by the place among the states of the site
        let twentyFive = (0..<25).map { String($0) }
        XCTAssertFalse(MappedTree.haveOwnColors(twentyFive))
        XCTAssertTrue(MappedTree.haveOwnColors(twentyFour))
        XCTAssertFalse(MappedTree.haveOwnColors([]))
        XCTAssertEqual(MappingTreeView.color(ofState: "7", among: ["9", "7"], of: twentyFive), colors[1])
        XCTAssertEqual(MappingTreeView.color(ofState: "7", among: ["9", "7"]), colors[1])
        // the states of the kinds of data
        XCTAssertEqual(SampledHistories.aminoAcids.count, 20)
        XCTAssertEqual(Set(SampledHistories.aminoAcids).count, 20)

        // a mapping: the states of a site are listed in the order of the model, and the states the
        // histories have say what the model is when it was not recorded with them
        let map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
            + "10\t5\tNA\tstart\t1\t0\t1\tNA\tT\n10\t5\tNA\tstart\t2\t1\t2\tNA\tG\n"
            + "10\t4\t0.5\tsubstitution\t1\tNA\t1\tT\tA\n"
        let alignments = "Iteration\tA\tB\tC\n10\tAG\tAG\tTG\n"
        let trees = "Iteration\tpsi\n10\t((A[&index=1]:1,B[&index=2]:1)[&index=4]:1,C[&index=3]:2)[&index=5]:0;\n"
        var histories = SampledHistories(name: "seq", label: "", treeName: "psi", maps: [map], alignments: [alignments])
        XCTAssertNil(histories.states)
        let sample = try XCTUnwrap(histories.samples().first)
        XCTAssertEqual(SampledHistories.statesSeen(in: [sample]), nucleotides)
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(MappedTree(sample: sample, tree: tree, selection: .site(1)).states, ["T", "A"], "in the order they are met")
        let mapped = MappedTree(sample: sample, tree: tree, selection: .site(1), modelStates: nucleotides)
        XCTAssertEqual(mapped.states, ["A", "T"], "in the order of the model")
        XCTAssertTrue(mapped.statesHaveOwnColors)
        // (C, the single taxon, is drawn first)
        XCTAssertEqual(mapped.branches.filter { $0.isTip }.map { $0.name }, ["C", "A", "B"])
        XCTAssertEqual(mapped.branches.filter { $0.isTip }.map { $0.row }, [0, 1, 2])
        // the window gives the tree view the states: those recorded with the histories, or those the histories have
        let analysis = Analysis(name: "colors of states")
        let tool = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        tool.take(histories: [histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        var window = HistorySetWindowController(tool: tool)
        XCTAssertEqual(window.modelStates, nucleotides)
        window.choose(.site(1))
        XCTAssertEqual(window.treeView.mapped, mapped)
        histories.states = ["T", "G", "C", "A"]
        tool.take(histories: [histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        window = HistorySetWindowController(tool: tool)
        XCTAssertEqual(window.modelStates, ["T", "G", "C", "A"], "as they were recorded")
        // (and they are kept with the document)
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: tool)) as? HistorySet)
        XCTAssertEqual(kept.histories.first?.states, ["T", "G", "C", "A"])
        // numbers: from 0 to the greatest
        let counts = SampledHistories(name: "word", label: "", treeName: "psi", maps: ["Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n10\t5\tNA\tstart\t1\t0\t1\tNA\t3\n10\t4\t0.5\tsubstitution\t1\tNA\t1\t3\t5\n"], alignments: [])
        XCTAssertEqual(SampledHistories.statesSeen(in: counts.samples()), ["0", "1", "2", "3", "4", "5"])
        // the states of the data of a model
        let dna = DataMatrix()
        dna.dataType = .DNA
        XCTAssertEqual(SampledHistories.states(of: [dna]), nucleotides)
        let protein = DataMatrix()
        protein.dataType = .Protein
        XCTAssertEqual(SampledHistories.states(of: [protein]), SampledHistories.aminoAcids)
        XCTAssertEqual(SampledHistories.states(of: []), [])
    }

    /// A column of the alignment of a history is one link. Where a link is deleted on a branch
    /// and a link inserted to its right on that branch is there at the lower end, RevBayes
    /// writes the two in one column of the alignment (mnAlignment), though they are not
    /// homologous; in the history the inserted link has a column of its own. The tool shows the
    /// alignment of the history: the inserted link is the next site, and the taxa that have it
    /// have a gap in the site of the deleted link.
    func testAColumnOfTheAlignmentOfAHistoryIsOneLink() throws {
        // link 1 (state 3) is at the start; on the branch to C link 2 (state 8) is inserted after it, and link 1 is deleted;
        // link 3 (state R, an ambiguity code in the data) is in the next column at every taxon
        let map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
            + "10\t5\tNA\tstart\t1\t0\t1\tNA\t3\n10\t5\tNA\tstart\t3\t1\t3\tNA\tA\n"
            + "10\t3\t0.5\tinsertion\t2\t1\t2\tNA\t8\n10\t3\t0.75\tdeletion\t1\tNA\t1\t3\tNA\n"
        // (as mnAlignment writes it: C has its 8 in the column of the 3s)
        let alignments = "Iteration\tA\tB\tC\n10\t3 R\t3 A\t8 A\n"
        let trees = "Iteration\tpsi\n10\t((A[&index=1]:1,B[&index=2]:1)[&index=4]:1,C[&index=3]:2)[&index=5]:0;\n"
        let histories = SampledHistories(name: "word", label: "", treeName: "psi", maps: [map], alignments: [alignments])
        let sample = try XCTUnwrap(histories.samples().first)
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(sample.rows, [["3", "R"], ["3", "A"], ["8", "A"]], "as it was written")
        XCTAssertEqual(sample.columnCount, 3)
        XCTAssertFalse(sample.alignmentHasTheColumnsOfTheHistory)
        let aligned = sample.withAlignmentOfHistory(on: tree)
        XCTAssertEqual(aligned.taxa, ["A", "B", "C"])
        XCTAssertEqual(aligned.rows, [["3", "-", "R"], ["3", "-", "A"], ["-", "8", "A"]], "the characters are those of the data, each in the column of its link")
        XCTAssertTrue(aligned.alignmentHasTheColumnsOfTheHistory)
        XCTAssertEqual(aligned.withAlignmentOfHistory(on: tree), aligned)
        XCTAssertEqual(aligned.events, sample.events)
        XCTAssertEqual(MappedTree.siteCount(of: sample), 3)
        // the sites
        func branch(_ mapped: MappedTree, _ node: Int) throws -> MappedTree.Branch { return try XCTUnwrap(mapped.branches.first { $0.node == node }) }
        typealias Stretch = MappedTree.Stretch
        let first = MappedTree(sample: aligned, tree: tree, selection: .site(1))
        XCTAssertEqual(first.states, ["3"])
        XCTAssertEqual(try branch(first, 3).marks.map { $0.change }, ["\u{2212}3"], "the insertion of the other link is not an event of this site")
        XCTAssertEqual(try branch(first, 3).stretches, [Stretch(from: 0, to: 0.75, state: "3"), Stretch(from: 0.75, to: 2, state: nil)])
        XCTAssertNil(try branch(first, 3).endState)
        XCTAssertEqual(try branch(first, 3).tipText, "-")
        XCTAssertEqual(try [branch(first, 1).tipText, branch(first, 2).tipText], ["3", "3"])
        let second = MappedTree(sample: aligned, tree: tree, selection: .site(2))
        XCTAssertEqual(second.states, ["8"])
        XCTAssertNil(second.startState)
        XCTAssertEqual(try branch(second, 3).marks.map { $0.change }, ["+8"])
        XCTAssertEqual(try branch(second, 3).stretches, [Stretch(from: 0, to: 0.5, state: nil), Stretch(from: 0.5, to: 2, state: "8")])
        XCTAssertEqual(try [branch(second, 1).tipText, branch(second, 2).tipText, branch(second, 3).tipText], ["-", "-", "8"])
        let third = MappedTree(sample: aligned, tree: tree, selection: .site(3))
        XCTAssertEqual(try [branch(third, 1).tipText, branch(third, 2).tipText, branch(third, 3).tipText], ["R", "A", "A"])
        // the window shows the alignment of the history
        let analysis = Analysis(name: "columns of a history")
        let tool = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        tool.take(histories: [histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        let window = HistorySetWindowController(tool: tool)
        window.choose(.site(2))
        XCTAssertEqual(window.treeView.mapped, MappedTree(sample: aligned, tree: tree, selection: .site(2), modelStates: window.modelStates))
        XCTAssertTrue(window.textView.string.contains("    A   3 - R\n"), window.textView.string)
        XCTAssertTrue(window.textView.string.contains("    C   - 8 A\n"), window.textView.string)
        // a sample whose alignment has the columns of its history is left as it is: here no link stands in the place of another
        let plain = SampledHistories(name: "word", label: "", treeName: "psi",
                                     maps: ["Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n10\t5\tNA\tstart\t1\t0\t1\tNA\t3\n10\t3\t0.5\tsubstitution\t1\tNA\t1\t3\t8\n"],
                                     alignments: ["Iteration\tA\tB\tC\n10\t3\t3\t8\n"])
        let plainSample = try XCTUnwrap(plain.samples().first)
        XCTAssertTrue(plainSample.alignmentHasTheColumnsOfTheHistory)
        XCTAssertEqual(plainSample.withAlignmentOfHistory(on: tree), plainSample)
        // the summary: the sites of a mapping are the columns of its history, and a site is not
        // the same site in every mapping if a mapping has a column more
        let summary = MappingSummarizer(histories: [histories], burninFraction: 0)
        XCTAssertNil(summary.fixedSites(of: 0))
        XCTAssertEqual(MappingSummarizer(histories: [plain], burninFraction: 0).fixedSites(of: 0), 1)
    }

    /// In a file of histories of before each link had its own column, one site of an alignment
    /// can have two residues: where one is deleted and another is inserted on the same branch,
    /// and the alignment has both in the one site. The site is drawn with both: a tip has the
    /// state of the residue it has.
    func testASiteWithTwoResiduesIsDrawnWithBoth() throws {
        let map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
            + "10\t5\tNA\tstart\t1\t0\t1\tNA\t3\n"
            + "10\t3\t0.5\tinsertion\t2\t1\t1\tNA\t8\n10\t3\t0.75\tdeletion\t1\tNA\t1\t3\tNA\n"
        let alignments = "Iteration\tA\tB\tC\n10\t3\t3\t8\n"
        let trees = "Iteration\tpsi\n10\t((A[&index=1]:1,B[&index=2]:1)[&index=4]:1,C[&index=3]:2)[&index=5]:0;\n"
        let histories = SampledHistories(name: "word", label: "", treeName: "psi", maps: [map], alignments: [alignments])
        let sample = try XCTUnwrap(histories.samples().first)
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(sample.sequences(in: tree)?[3]?.map { $0.state }, ["8"])
        let mapped = MappedTree(sample: sample, tree: tree, selection: .site(1))
        func branch(_ node: Int) throws -> MappedTree.Branch { return try XCTUnwrap(mapped.branches.first { $0.node == node }) }
        typealias Stretch = MappedTree.Stretch
        XCTAssertEqual(mapped.startState, "3")
        XCTAssertEqual(mapped.states, ["3", "8"])
        XCTAssertEqual(try branch(3).marks.map { $0.change }, ["+8", "\u{2212}3"])
        XCTAssertEqual(try branch(3).stretches, [Stretch(from: 0, to: 0.5, state: "3"), Stretch(from: 0.5, to: 0.75, state: "8"), Stretch(from: 0.75, to: 2, state: "8")])
        XCTAssertEqual(try branch(3).endState, "8")
        XCTAssertEqual(try branch(3).tipText, "8")
        XCTAssertEqual(try branch(1).endState, "3")
        XCTAssertEqual(try branch(2).endState, "3")
        XCTAssertEqual(try branch(4).stretches, [Stretch(from: 0, to: 1, state: "3")])
    }

    /// A mapping is drawn on the tree of its sample: for one site the branches have the states of
    /// the site, with the events of the site on them; for all sites every event is marked.
    func testAMappingIsLaidOutOnItsTree() throws {
        let map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n"
            + "10\t5\tNA\tstart\t1\t0\t1\tNA\ta\n10\t5\tNA\tstart\t2\t1\t2\tNA\tb\n"
            + "10\t4\t0.5\tsubstitution\t1\tNA\t1\ta\tc\n10\t1\t0.25\tdeletion\t2\tNA\t2\tb\tNA\n"
            + "10\t3\t1\tinsertion\t3\t2\t3\tNA\td\n10\t3\t1.2\tinsertion\t4\t3\tNA\tNA\te\n10\t3\t1.5\tdeletion\t4\tNA\tNA\te\tNA\n"
        let alignments = "Iteration\tA\tB\tC\n10\tc--\tcb-\tabd\n"
        let trees = "Iteration\tpsi\n10\t((A[&index=1]:1,B[&index=2]:1)[&index=4]:1,C[&index=3]:2)[&index=5]:0;\n"
        let histories = SampledHistories(name: "word", label: "word_1", treeName: "psi", maps: [map], alignments: [alignments])
        let sample = try XCTUnwrap(histories.samples().first)
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(MappedTree.siteCount(of: sample), 3)
        typealias Stretch = MappedTree.Stretch

        // site 1: a at the start, c from the middle of the branch to the ancestor of A and B
        var mapped = MappedTree(sample: sample, tree: tree, selection: .site(1))
        func branch(_ node: Int) throws -> MappedTree.Branch { return try XCTUnwrap(mapped.branches.first { $0.node == node }) }
        // (C, the branch with one tip, is drawn before the branch to A and B)
        XCTAssertEqual(mapped.branches.map { $0.node }, [5, 3, 4, 1, 2])
        XCTAssertEqual(mapped.tipCount, 3)
        XCTAssertEqual(mapped.depth, 2)
        XCTAssertEqual(mapped.startNode, 5)
        XCTAssertEqual(mapped.startState, "a")
        XCTAssertEqual(mapped.states, ["a", "c"])
        XCTAssertEqual(try branch(4).stretches, [Stretch(from: 0, to: 0.5, state: "a"), Stretch(from: 0.5, to: 1, state: "c")])
        XCTAssertEqual(try branch(4).marks.map { $0.change }, ["a\u{2192}c"])
        XCTAssertEqual(try branch(1).stretches, [Stretch(from: 0, to: 1, state: "c")])
        XCTAssertEqual(try branch(3).stretches, [Stretch(from: 0, to: 2, state: "a")])
        XCTAssertEqual(try branch(1).tipText, "c")
        XCTAssertEqual(try branch(3).tipText, "a")
        XCTAssertEqual(try [branch(1).row, branch(2).row, branch(3).row, branch(4).row, branch(5).row], [1, 2, 0, 1.5, 0.75])
        XCTAssertEqual(try [branch(1).top, branch(3).top, branch(4).top], [1, 0, 0])
        XCTAssertFalse(try branch(5).isInHistory, "the node the history starts at has no branch with events")
        XCTAssertTrue(try branch(2).isInHistory)

        // site 2: deleted on the way to A
        mapped = MappedTree(sample: sample, tree: tree, selection: .site(2))
        XCTAssertEqual(try branch(1).stretches, [Stretch(from: 0, to: 0.25, state: "b"), Stretch(from: 0.25, to: 1, state: nil)])
        XCTAssertNil(try branch(1).endState)
        XCTAssertEqual(try branch(1).marks.map { $0.change }, ["\u{2212}b"])
        XCTAssertEqual(try branch(1).tipText, "-")
        XCTAssertEqual(try branch(2).endState, "b")

        // site 3: inserted on the way to C, so there is no residue anywhere else
        mapped = MappedTree(sample: sample, tree: tree, selection: .site(3))
        XCTAssertNil(mapped.startState)
        XCTAssertEqual(mapped.states, ["d"])
        XCTAssertEqual(try branch(4).stretches, [Stretch(from: 0, to: 1, state: nil)])
        XCTAssertEqual(try branch(3).stretches, [Stretch(from: 0, to: 1, state: nil), Stretch(from: 1, to: 2, state: "d")])
        XCTAssertEqual(try branch(3).marks.map { $0.change }, ["+d"])

        // all sites: every event, and no states along the branches
        mapped = MappedTree(sample: sample, tree: tree, selection: .all)
        XCTAssertEqual(mapped.branches.flatMap { $0.marks }.count, 5)
        XCTAssertEqual(try branch(3).marks.map { $0.kind }, [.insertion, .insertion, .deletion])
        XCTAssertEqual(try branch(3).marks.map { $0.column }, [3, nil, nil])
        XCTAssertTrue(mapped.branches.allSatisfy { $0.stretches.isEmpty })
        XCTAssertEqual(try branch(3).tipText, "abd")
        // the residues that are in no site of the alignment
        mapped = MappedTree(sample: sample, tree: tree, selection: .unaligned)
        XCTAssertEqual(mapped.branches.filter { !$0.marks.isEmpty }.map { $0.node }, [3])
        XCTAssertEqual(try branch(3).marks.map { $0.change }, ["+e", "\u{2212}e"])

        // the window shows the tree of the sample, of all sites at first
        let analysis = Analysis(name: "mapping on a tree")
        let tool = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        tool.take(histories: [histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        let window = HistorySetWindowController(tool: tool)
        XCTAssertEqual(window.viewChoice.selectedSegment, 0)
        XCTAssertEqual(window.treeView.mapped?.selection, .all)
        XCTAssertEqual(window.siteStepper.maxValue, 3)
        XCTAssertFalse(window.siteField.isEnabled)
        window.choose(.site(2))
        // (the states of the model were not recorded with these histories: they are those the histories have)
        XCTAssertEqual(window.modelStates, ["a", "b", "c", "d", "e"])
        XCTAssertEqual(window.treeView.mapped, MappedTree(sample: sample, tree: tree, selection: .site(2), modelStates: ["a", "b", "c", "d", "e"]))
        XCTAssertTrue(window.siteField.isEnabled)
        window.choose(.site(7))
        XCTAssertEqual(window.site, 3, "a site the sample does not have becomes its last")
        // the tree takes the room between the controls and the line of status, and follows the size of the window
        let content = try XCTUnwrap(window.window?.contentView)
        window.window?.setContentSize(NSSize(width: 900, height: 640))
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.treeScroll.frame.width, 900 - 28, accuracy: 0.5)
        XCTAssertGreaterThan(window.treeScroll.frame.height, 500)
        XCTAssertEqual(window.treeView.frame.width, window.treeScroll.contentView.bounds.width, accuracy: 0.5)
        window.window?.setContentSize(NSSize(width: 1300, height: 800))
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.treeScroll.frame.width, 1300 - 28, accuracy: 0.5)
        XCTAssertGreaterThan(window.treeScroll.frame.height, 660)
        XCTAssertEqual(window.treeView.frame.width, window.treeScroll.contentView.bounds.width, accuracy: 0.5)
        XCTAssertFalse(content.hasAmbiguousLayout)
        // two alignments with one name are both in the menu
        tool.take(histories: [histories, histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        XCTAssertEqual(window.alignmentNames, ["word_1 (word)", "word_1 (word)"])
        window.choose(alignment: 1)
        XCTAssertEqual(window.alignmentPopup.indexOfSelectedItem, 1)
        XCTAssertEqual(window.samples.count, 1)
        XCTAssertEqual(window.treeView.mapped?.selection, .site(3))
        XCTAssertGreaterThan(window.treeView.neededHeight, 0)
        // a sample whose tree was not recorded is not drawn
        tool.take(histories: [histories], trees: [])
        XCTAssertNil(window.treeView.mapped)
        XCTAssertTrue(window.treeView.message.contains("was not recorded"))
    }

    func testAHistoryIsReadFromTheFilesOfRevBayes() throws {
        let map = """
        Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo
        10\t5\tNA\tstart\t1\t0\t1\tNA\tA
        10\t5\tNA\tstart\t2\t1\t3\tNA\tC
        10\t1\t0.04\tinsertion\t3\t1\t2\tNA\tG
        10\t2\t0.1\tsubstitution\t1\tNA\t1\tA\tT
        10\t3\t0.05\tinsertion\t4\t2\tNA\tNA\tT
        10\t3\t0.2\tdeletion\t4\tNA\tNA\tT\tNA
        20\t5\tNA\tstart\t1\t0\t1\tNA\tA
        20\t5\tNA\tstart\t2\t1\t2\tNA\tC
        30\tNA\tNA\tnone\tNA\tNA\tNA\tNA\tNA

        """
        let alignments = "Iteration\tA\tB\tC\n10\tAGC\tT-C\tA-C\n20\tAC\tAC\tAC\n30\t\t\t\n"
        let trees = "Iteration\tPosterior\tLikelihood\tPrior\tpsi\n"
            + "10\t-1\t-1\t-1\t((A[&index=1]:0.1,B[&index=2]:0.2)[&index=4]:0.05,C[&index=3]:0.3)[&index=5]:0;\n"
            + "20\t-1\t-1\t-1\t((A[&index=1]:0.1,C[&index=3]:0.2)[&index=4]:0.05,B[&index=2]:0.3)[&index=5]:0;\n"
        let histories = SampledHistories(name: "seq", label: "genes", treeName: "psi", maps: [map], alignments: [alignments])
        XCTAssertEqual(histories.listedName, "genes (seq)")
        XCTAssertEqual(SampledHistories(name: "seq", label: "", maps: [], alignments: []).listedName, "seq")
        XCTAssertEqual(histories.sampleCount, 3)
        let samples = histories.samples()
        XCTAssertEqual(samples.map { $0.iteration }, [10, 20, 30])
        XCTAssertEqual(samples.map { $0.run }, [1, 1, 1])
        let first = samples[0]
        XCTAssertEqual([first.insertions, first.deletions, first.substitutions], [2, 1, 1])
        XCTAssertEqual(first.startNode, 5)
        XCTAssertEqual(first.startSequence, ["A", "C"])
        XCTAssertEqual(first.taxa, ["A", "B", "C"])
        XCTAssertEqual(first.rows, [["A", "G", "C"], ["T", "-", "C"], ["A", "-", "C"]])
        XCTAssertEqual(first.events[2], SampledHistories.Event(kind: .insertion, node: 1, time: 0.04, link: 3, after: 1, column: 2, from: "", to: "G"))
        XCTAssertNil(first.events[4].column, "a link that is at no tip is in no column")
        XCTAssertEqual(samples[2].events, [], "a sample without a link or an event")
        XCTAssertEqual(samples[2].rows, [[], [], []])

        // the tree of a sample, and what its branches are called
        let tree = try XCTUnwrap(IndexedTree(newick: try XCTUnwrap(IndexedTree.trees(in: trees)[10])))
        XCTAssertEqual(tree.order, [5, 4, 1, 2, 3])
        XCTAssertEqual(tree.root, 5)
        XCTAssertEqual(tree.parents, [4: 5, 3: 5, 1: 4, 2: 4])
        XCTAssertEqual(tree.lengths[2], 0.2)
        XCTAssertEqual(tree.branchName(of: 1), "A")
        XCTAssertEqual(tree.branchName(of: 4), "the ancestor of A and B")
        XCTAssertEqual(tree.branchName(of: 5), "the ancestor of all 3 taxa")
        XCTAssertNil(IndexedTree(newick: "((A,B)"))

        // the sequences at the nodes: at the tips they are the rows of the alignment without the gaps
        let sequences = try XCTUnwrap(first.sequences(in: tree))
        XCTAssertEqual(sequences[5]?.map { $0.state }, ["A", "C"])
        XCTAssertEqual(sequences[4]?.map { $0.state }, ["A", "C"])
        XCTAssertEqual(sequences[1]?.map { $0.state }, ["A", "G", "C"])
        XCTAssertEqual(sequences[2]?.map { $0.state }, ["T", "C"])
        XCTAssertEqual(sequences[3]?.map { $0.state }, ["A", "C"])
        let text = first.text(tree: tree)
        for wanted in ["History: 2 insertions, 1 deletion, 1 substitution", "It starts at the ancestor of all 3 taxa with 2 residues: A C",
                       "On the branch to A (length 0.100000)", "insertion    column 2   G", "substitution column 1   A to T",
                       "deletion     no column  T", "The sequence at its end: A G C"] {
            XCTAssertTrue(text.contains(wanted), "no \"\(wanted)\" in:\n\(text)")
        }
        XCTAssertTrue(first.text(tree: nil).contains("On the branch to node 1"), "without the tree a branch is named by its node")

        // states that are numbers are written with spaces between them
        XCTAssertEqual(SampledHistories.cells(of: "12 - 7", wide: true), ["12", "-", "7"])
        XCTAssertEqual(SampledHistories.cells(of: "12", wide: true), ["12"])
        XCTAssertEqual(SampledHistories.cells(of: "AC-", wide: false), ["A", "C", "-"])
        // a character that can have several states is one cell, as RevBayes writes it
        XCTAssertEqual(SampledHistories.cells(of: "0(0,1)1-", wide: false), ["0", "(0,1)", "1", "-"])
        XCTAssertEqual(SampledHistories.cells(of: "(0,1,2)", wide: false), ["(0,1,2)"])
        XCTAssertEqual(SampledHistories.cells(of: "3 (1,12) -", wide: true), ["3", "(1,12)", "-"])
        // and it does not make the rows of an alignment look as if they had different numbers of sites
        let polymorphic = SampledAlignments(name: "x", label: "", runs: ["Iteration\tA\tB\n10\t0(0,1)1\t011\n"]).samples()
        XCTAssertEqual(polymorphic.first?.rows, [["0", "(0,1)", "1"], ["0", "1", "1"]])
        XCTAssertEqual(polymorphic.first?.siteCount, 3)

        // the tool: what it holds, the means after the burn-in, and what a document keeps
        let tool = HistorySet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        XCTAssertEqual(tool.inlets.map { $0.type }, [.histories])
        XCTAssertEqual(tool.descriptiveName, "Stochastic Mapping Tool")
        // mappings are black: a triangle from the MCMC Tool, a square to the tool that sums them up
        XCTAssertEqual(Connector.mark(of: .histories), "black triangle")
        XCTAssertEqual(Connector.mark(of: .historySummary), "black square")
        XCTAssertEqual(Connector.mark(of: .sampledAlignments), "blue square")
        XCTAssertEqual(Connector.getColor(type: .histories), NSColor.black)
        // (a document saved when they had other colors has them by their kind, and opens the same)
        XCTAssertEqual(ConnectorType(rawValue: "histories"), .histories)
        XCTAssertEqual(ConnectorType(rawValue: "historySummary"), .historySummary)
        // no two kinds of connector of the workspace look the same
        let marks = Connector.key.map { Connector.mark(of: $0.type) }
        XCTAssertEqual(Set(marks).count, marks.count, "\(marks)")
        XCTAssertEqual(tool.every, 100)
        XCTAssertEqual(tool.sampleCount, 0)
        tool.take(histories: [histories], trees: [SampledTrees(name: "psi", runs: [trees])])
        XCTAssertEqual(tool.holds, "3 mappings of 1 alignment")
        XCTAssertEqual(tool.tree(of: histories, run: 1, iteration: 20)?.branchName(of: 4), "the ancestor of A and C")
        XCTAssertNil(tool.tree(of: histories, run: 1, iteration: 30))
        tool.burninFraction = 0.0
        var means = try XCTUnwrap(tool.means(of: histories))
        XCTAssertEqual(means.samples, 3)
        XCTAssertEqual(means.insertions, 2.0 / 3.0, accuracy: 1e-12)
        tool.burninFraction = 0.4
        means = try XCTUnwrap(tool.means(of: histories))
        XCTAssertEqual(means.samples, 2, "the first of three samples is burn-in")
        XCTAssertEqual(means.insertions, 0)
        tool.every = 25
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: tool)) as? HistorySet)
        XCTAssertEqual(kept.histories, [histories])
        XCTAssertEqual(kept.trees, [SampledTrees(name: "psi", runs: [trees])])
        XCTAssertEqual(kept.every, 25)
        XCTAssertEqual(kept.burninFraction, 0.4)

        // its window: the alignments with their means, and a sample as text
        let window = HistorySetWindowController(tool: tool)
        XCTAssertEqual(window.alignmentNames, ["genes (seq)"])
        XCTAssertEqual(window.samples.count, 3)
        XCTAssertEqual(window.slider.maxValue, 3)
        XCTAssertTrue(window.sampleLabel.stringValue.hasPrefix("3 of 3: generation 30"), window.sampleLabel.stringValue)
        window.show(sample: 1)
        XCTAssertEqual(window.sampleLabel.stringValue, "1 of 3: generation 10 (burn-in)")
        XCTAssertTrue(window.textView.string.hasPrefix("genes (seq), generation 10\n\nAlignment\n"), window.textView.string)
        XCTAssertTrue(window.textView.string.contains("On the branch to B (length 0.200000)"))
        tool.clear()
        XCTAssertEqual(window.alignmentNames, [])
        XCTAssertEqual(window.textView.string, "")
        XCTAssertNotNil(HelpTopics.ofWindowControllers["HistorySetWindowController"])
        XCTAssertEqual(HelpTopics.anchor(of: tool), "history-set")
    }

    /// The log in the MCMC window. What is added to the log is added to the text that is shown:
    /// the text is not set again. (It used to be set again twice a second while a chain ran,
    /// also when RevBayes had written nothing. With a long log, such as one that begins with the
    /// script of a large model, the part of the text in view was then not laid out for a moment
    /// each time, and the text was seen to go blank.) Someone who has scrolled back to read is
    /// left where they are.
    func testTheLogInTheWindowIsAddedToAndKeepsItsPlace() throws {
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let logView = windowController.logView
        let clip = try XCTUnwrap(logView.enclosingScrollView?.contentView)
        func wait(_ seconds: TimeInterval = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// The pieces of text in the part of the view that is seen that are laid out now (nil if the view does not say).
        func laidOutInView() -> Int? {
            guard let manager = logView.textLayoutManager else { return nil }
            let visible = logView.visibleRect
            var ready = 0
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: []) { fragment in
                let frame = fragment.layoutFragmentFrame
                if frame.maxY < visible.minY { return true }
                if frame.minY > visible.maxY { return false }
                if fragment.state == .layoutAvailable { ready += 1 }
                return true
            }
            return ready
        }
        var text = (1...1000).map { "data_\($0) <- readCharacterDataDelimited(\"/a/long/path/to/the/files/of/the/run/data_\($0).tsv\", type=\"NaturalNumbers\", stateLabels=84)\n" }.joined()
        text += "er_alpha <- [" + Array(repeating: "1.0", count: 3000).joined(separator: ", ") + "]\n"
        mcmc.log = text
        wait()
        XCTAssertEqual(logView.string, text)
        XCTAssertTrue(windowController.logEndIsInView, "a new log is shown from its end")
        if let ready = laidOutInView() { XCTAssertGreaterThan(ready, 0) }

        // the log grows: the end stays in view, and the text in view is there at once
        for generation in [10, 20, 30] {
            let line = "\(generation)\t-37133.67\t0.412\t0.498\n"
            mcmc.log += line
            text += line
            if let ready = laidOutInView() { XCTAssertGreaterThan(ready, 0, "the text in view is laid out when the log has grown") }
            wait(0.05)
            XCTAssertEqual(logView.string, text)
            XCTAssertTrue(windowController.logEndIsInView, "the end stays in view as the log grows")
        }
        // the same log again changes nothing
        let length = logView.frame.height
        windowController.showLog(text)
        if let ready = laidOutInView() { XCTAssertGreaterThan(ready, 0) }
        XCTAssertEqual(logView.frame.height, length)

        // scrolled back to read: the place is kept when the log grows
        logView.scroll(NSPoint(x: 0, y: 2000))
        wait()
        XCTAssertFalse(windowController.logEndIsInView)
        let place = clip.bounds.origin.y
        mcmc.log += "40\t-37120.02\t0.409\t0.501\n"
        wait()
        XCTAssertEqual(clip.bounds.origin.y, place, accuracy: 1, "the reader is left where they are")
        XCTAssertTrue(logView.string.hasSuffix("40\t-37120.02\t0.409\t0.501\n"))

        // another text (a new run) is shown whole, from its end
        mcmc.log = "The script of another run\n"
        wait()
        XCTAssertEqual(logView.string, "The script of another run\n")
        XCTAssertTrue(windowController.logEndIsInView)
        mcmc.log = ""
        XCTAssertEqual(logView.string, "")
        mcmc.log += "more\n"
        XCTAssertEqual(logView.string, "more\n")
    }

    func testTheNumberOfThreadsIsWrittenForACoreThatHasThreads() throws {
        try buildGTRGamma()
        mcmc.generations = 20
        mcmc.burnin = 0
        // one thread unless more are asked for: the script says nothing of threads
        XCTAssertEqual(mcmc.threads, 1)
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("numThreads"))

        mcmc.threads = 2
        XCTAssertFalse(mcmc.hasDefaultSettings)
        let text = try mcmc.script(outputDirectory: directory).text
        // (RevBayes 1.4.2 has no threads: nothing is written for it, and the field of the window cannot be changed)
        let written = MCMC.coreHasThreads && MCMC.mostThreads > 1
        XCTAssertEqual(text.contains("setOption(\"numThreads\", 2, save=FALSE)\n"), written, text)
        if written {
            let lines = text.components(separatedBy: "\n")
            XCTAssertLessThan(try XCTUnwrap(lines.firstIndex(of: "setOption(\"numThreads\", 2, save=FALSE)")), try XCTUnwrap(lines.firstIndex(of: "# The model")))
        }
        // RevBayes runs the analysis either way
        let finished = expectation(description: "the analysis finishes")
        var outcome = MCMC.RunOutcome.stopped
        mcmc.run { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        XCTAssertEqual(outcome, .finished, mcmc.log)

        // the field of the window
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        func fields(in view: NSView) -> [NSTextField] {
            return view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields(in: $0) }
        }
        let field = try XCTUnwrap(fields(in: try XCTUnwrap(windowController.window?.contentView)).first { $0.toolTip?.contains("thread") == true && $0.isEditable })
        XCTAssertEqual(field.isEnabled, MCMC.coreHasThreads)
        XCTAssertEqual(field.integerValue, MCMC.coreHasThreads ? 2 : 1)

        // kept with the document, and never more than the processors of the computer
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(restored.threads, min(2, MCMC.mostThreads))
        mcmc.threads = 100000
        if written {
            XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("setOption(\"numThreads\", \(MCMC.mostThreads), save=FALSE)"))
        }
    }

    func testAMonitorThatNeedsArgumentsAsksForThem() throws {
        try buildGTRGamma()
        let incomplete = CustomMonitorSetting(revName: "mnJointConditionalAncestralState", every: 10)
        XCTAssertEqual(incomplete.missingArguments, ["tree", "type"])
        mcmc.customMonitors = [incomplete]
        XCTAssertTrue(mcmc.unresolvedReasons.contains("mnJointConditionalAncestralState needs a value for tree, type."))

        incomplete.arguments = ["tree": "psi", "ctmc": "seq", "type": "DNA"]
        XCTAssertEqual(mcmc.unresolvedReasons, [])
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("mnJointConditionalAncestralState(tree=psi, type=\"DNA\", ctmc=seq, filename="), text)

        // the editor offers the variables of the model that fit each argument
        let editor = CustomMonitorEditor(modelVariables: mcmc.modelVariables(), every: 10)
        editor.kindPopup.selectItem(withTitle: "mnJointConditionalAncestralState")
        editor.kindPopup.sendAction(editor.kindPopup.action, to: editor.kindPopup.target)
        let tree = try XCTUnwrap(editor.argumentControls.first { $0.parameter.name == "tree" })
        XCTAssertEqual(editor.candidates(for: tree.parameter).sorted(), ["psi", "topology"])
        XCTAssertFalse(editor.kindPopup.itemTitles.contains("mnModel"), "the monitors that are always offered are not listed again")

        // and saved with the document
        mcmc.jointMoves = [JointMoveSetting(revName: "mvAVMVN", weight: 2, variables: ["alpha", "pi"], directions: [true, true])]
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools[2] as? MCMC)
        XCTAssertEqual(restored.customMonitors.first?.arguments["tree"], "psi")
        XCTAssertEqual(restored.jointMoves.first?.summary, "alpha, pi")
    }

    func testJointMoveEditor() throws {
        try buildGTRGamma()
        let editor = JointMoveEditor(variables: mcmc.updateMoves())
        XCTAssertNil(editor.setting, "at least two variables have to be chosen")
        XCTAssertEqual(editor.variableBoxes.map { $0.title }, ["pi", "er", "alpha", "topology", "bl"])
        editor.variableBoxes[2].state = .on
        editor.variableBoxes[4].state = .on
        editor.directionPopups[4].selectItem(at: 1)
        editor.weightField.stringValue = "4"
        let setting = try XCTUnwrap(editor.setting)
        XCTAssertEqual(setting.revName, "mvUpDownScale")
        XCTAssertEqual(setting.weight, 4)
        XCTAssertEqual(setting.summary, "alpha \u{2191}, bl \u{2193}")
    }

    // MARK: - Bootstrap and loops

    /// A random number generator that gives the same numbers every time.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    func testBootstrapResamplesTheSitesOfAnAlignment() throws {
        let matrix = try XCTUnwrap(readData.alignedDataMatrices.first)
        var generator: RandomNumberGenerator = SeededGenerator(state: 7)
        let replicate = try Bootstrap.replicate(of: matrix, using: &generator)

        XCTAssertEqual(replicate.matrixName, matrix.matrixName, "a model finds the replicate by the name of the alignment")
        XCTAssertEqual(replicate.getActiveTaxaNames(), matrix.getActiveTaxaNames())
        XCTAssertEqual(replicate.dataType, .DNA)
        func columns(_ m: DataMatrix) -> [String] {
            let rows = m.getActiveTaxaNames().map { Array(m.getTaxonData(name: $0)!.characterDataString()) }
            return (0..<rows[0].count).map { site in String(rows.map { $0[site] }) }
        }
        let original = columns(matrix), resampled = columns(replicate)
        XCTAssertEqual(resampled.count, original.count, "as many sites as the alignment")
        XCTAssertTrue(resampled.allSatisfy { original.contains($0) }, "every site of the replicate is a site of the alignment")
        XCTAssertNotEqual(resampled, original, "but not the same sites in the same order")

        // the tool passes a replicate on to the tool after it
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let downstream = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [bootstrap, downstream]
        XCTAssertEqual(bootstrap.unresolvedReasons, ["No data is connected to its inlet."])
        analysis.arrows.append(try XCTUnwrap(Connection(to: bootstrap, from: readData, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: downstream, from: bootstrap, type: .alignedData)))
        XCTAssertEqual(bootstrap.unresolvedReasons, [])
        XCTAssertTrue(downstream.alignedDataMatrices.first === matrix, "until it is run it passes the alignment on unchanged")
        try bootstrap.resample()
        XCTAssertFalse(downstream.alignedDataMatrices.first === matrix)
        XCTAssertEqual(downstream.alignedDataMatrices.first?.numTaxa, 5)
        XCTAssertTrue(readData.alignedDataMatrices.first === matrix, "the alignment that was read in is untouched")
    }

    /// Bootstrap, Model and MCMC in a loop of three passes: each pass analyses
    /// a new replicate, and the collectors outside the loop gather all three.
    func testALoopRunsItsToolsOncePerPass() throws {
        // Read Data -> Bootstrap -> Model -> MCMC -> Tree Set, Numbers
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 3
        analysis.tools = [readData, bootstrap, model, mcmc, treeSet, numbers, loop]
        analysis.arrows = [
            try XCTUnwrap(Connection(to: bootstrap, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: model, from: bootstrap, type: .alignedData)),
            try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)),
            try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)),
            try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)),
        ]
        for tool in [bootstrap, model, mcmc] as [Connectable] {
            loop.addEmbeddedNode(tool)
        }
        try buildGTRGamma()
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10

        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        XCTAssertEqual(check.schedule.map { "\($0.tool.name)\($0.pass.map { String($0) } ?? "")" },
                       ["readdata", "bootstrap1", "model1", "mcmc1", "bootstrap2", "model2", "mcmc2", "bootstrap3", "model3", "mcmc3", "treeset", "numberset"])

        var replicatesSeen: [String] = []
        let runner = AnalysisRunner(analysis: analysis)
        let observer = NotificationCenter.default.addObserver(forName: .analysisRunDidChange, object: runner, queue: nil) { _ in
            if runner.currentTool === self.mcmc, let pass = runner.currentPass, replicatesSeen.count < pass.pass {
                let matrix = self.model.alignedDataMatrices[0]
                replicatesSeen.append(matrix.getTaxonData(name: "Human")!.characterDataString())
            }
        }
        let finished = expectation(description: "the analysis finishes")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, self.mcmc.log)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        NotificationCenter.default.removeObserver(observer)

        XCTAssertEqual(replicatesSeen.count, 3)
        XCTAssertEqual(Set(replicatesSeen).count, 3, "each pass analyzed a different replicate")
        XCTAssertEqual(treeSet.trees.count, 9, "three trees from each of three passes")
        let alpha = try XCTUnwrap(numbers.traces.first { $0.name == "alpha" })
        XCTAssertEqual(alpha.runs.map { $0.count }, [3, 3, 3], "the parameters of each pass are kept as a run of their own")

        // running again starts from empty collectors
        let again = expectation(description: "the second run finishes")
        runner.start { _ in again.fulfill() }
        wait(for: [again], timeout: 180)
        XCTAssertEqual(treeSet.trees.count, 9)
    }

    // MARK: - Simulate

    /// The Simulate tool draws an alignment from the model connected to it.
    func testSimulateDrawsAnAlignmentFromTheModel() throws {
        try buildGTRGamma()
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        let treeSearch = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)     // something to receive the alignment
        analysis.tools += [simulate, treeSearch]
        XCTAssertEqual(simulate.inlets.map { $0.type }, [.purple])
        XCTAssertEqual(simulate.outlets.map { $0.type }, [.alignedData, .treedata, .parameterSamples])
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: model, type: .purple)))
        XCTAssertEqual(simulate.unresolvedReasons, [])

        // the model is written without its data clamped, with as many sites as the alignment
        let script = try simulate.script(outputDirectory: directory)
        XCTAssertTrue(script.text.contains("seq ~ dnPhyloCTMC(tree=psi, Q=Q, siteRates=site_rates, nSites=40, type=\"DNA\")"), script.text)
        XCTAssertFalse(script.text.contains(".clamp("), "the data are drawn, not observed")
        XCTAssertFalse(script.text.contains("moves"), "nothing is sampled")
        XCTAssertTrue(script.text.contains("writeNexus(filename="))

        let first = try XCTUnwrap(simulate.simulateInCore().first)
        XCTAssertEqual(first.numTaxa, 5)
        XCTAssertEqual(first.getActiveTaxaNames().sorted(), ["Chimp", "Gibbon", "Gorilla", "Human", "Orangutan"])
        XCTAssertEqual(first.getNumCharacters().1, 40)
        XCTAssertEqual(first.dataType, .DNA)
        let second = try XCTUnwrap(simulate.simulateInCore().first)
        func sequences(_ m: DataMatrix) -> [String] { return m.getActiveTaxaNames().sorted().map { m.getTaxonData(name: $0)!.characterDataString() } }
        XCTAssertNotEqual(sequences(first), sequences(second), "each simulation is a new draw")

        // run as part of an analysis, it passes the alignment on
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSearch, from: simulate, type: .alignedData)))
        let finished = expectation(description: "the simulation finishes")
        simulate.run { message in
            XCTAssertNil(message)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 60)
        XCTAssertEqual(treeSearch.alignedDataMatrices.first?.numTaxa, 5)
        XCTAssertEqual(treeSearch.alignedDataMatrices.first?.matrixName, "simulated")
    }

    /// Only the data are set aside for a simulation. A parameter that is clamped to a value
    /// stays clamped: the data are drawn with that value, not with one from its prior.
    func testSimulateKeepsWhatIsClampedBesidesTheData() throws {
        try buildGTRGamma()
        let alpha = try XCTUnwrap(model.nodes.first { $0.parameterName == "alpha" })
        alpha.observedValue = TypeBundle(value: NSNumber(value: 0.25), type: alpha.node.type, dimension: 0, valueString: "0.25")
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [simulate]
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: model, type: .purple)))
        XCTAssertEqual(simulate.unresolvedReasons, [])

        let script = try simulate.script(outputDirectory: directory)
        XCTAssertTrue(script.text.contains("alpha.clamp(0.25)"), script.text)
        XCTAssertFalse(script.text.contains("seq.clamp("), "the data are drawn, not observed")
        XCTAssertTrue(script.text.contains("nSites=40"), "with as many sites as the alignment")

        // RevBayes draws the data with the parameter clamped
        let drawn = try simulate.simulateAll()
        XCTAssertEqual(drawn.matrices.first?.numTaxa, 5)
        XCTAssertEqual(drawn.matrices.first?.getNumCharacters().1, 40)
        XCTAssertFalse(drawn.values.contains { $0.name == "alpha" }, "a value that is fixed is not among those that were drawn")
        XCTAssertTrue(drawn.values.contains { $0.name.hasPrefix("pi") })
    }

    /// A model that is connected to no data is simulated from: it has taxa of its own, and its
    /// sequences, which are not observed, a number of sites. The tree and the values the data
    /// were simulated with go to a Tree Set and a Number Set tool.
    func testSimulatingFromAModelThatStandsByItself() throws {
        try buildGTRGamma()
        let seq = try XCTUnwrap(model.nodes.first { $0.parameterName == "seq" })
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [simulate, treeSet, numbers, search]
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: model, type: .purple)))
        XCTAssertEqual(simulate.outlets.map { $0.type }, [.alignedData, .treedata, .parameterSamples])

        // the data are taken away from the model, and its sequences are no longer observed
        analysis.arrows.removeAll { $0.from === readData }
        model.propagateAlignedData(data: [])
        seq.changeObservedValueTo(nil)
        XCTAssertTrue(model.dataMatrices.isEmpty)
        XCTAssertFalse(model.usesOwnTaxa)
        XCTAssertThrowsError(try simulate.script(outputDirectory: directory), "nothing gives the model its taxa")
        XCTAssertTrue(model.taxaSourceSummary.hasPrefix("Nothing gives the model its taxa"))

        // taxa of its own: eight, named t1 to t8; and 200 sites
        model.ownTaxaCount = 8
        model.ownSites = 200
        XCTAssertTrue(model.usesOwnTaxa)
        XCTAssertEqual(model.ownTaxa, ["t1", "t2", "t3", "t4", "t5", "t6", "t7", "t8"])
        XCTAssertEqual(model.inputTaxa.map { $0.name }, model.ownTaxa)
        // (the plate of the branch lengths: one for each branch of a tree of eight)
        let branches = try XCTUnwrap(model.plates.first { $0.index == "k" })
        branches.upperRange = Tree.numBranches(numLeaves: 8, rooted: false)
        let script = try simulate.script(outputDirectory: directory)
        XCTAssertTrue(script.text.contains("taxa_read <- readTaxonData("), script.text)
        XCTAssertTrue(script.text.contains("topology ~ dnUniformTopology(taxa=taxa_read)"), script.text)
        XCTAssertTrue(script.text.contains("seq ~ dnPhyloCTMC(tree=psi, Q=Q, siteRates=site_rates, nSites=200, type=\"DNA\")"), script.text)
        XCTAssertFalse(script.text.contains("readDiscreteCharacterData"), "no data are read")
        XCTAssertFalse(script.text.contains(".clamp("))
        XCTAssertTrue(script.text.contains("write(psi, filename="), script.text)
        XCTAssertTrue(script.text.contains("write(\"alpha\", alpha, \"\\n\", filename="), script.text)
        XCTAssertEqual(simulate.unresolvedReasons, [])
        XCTAssertEqual(model.unresolvedReasons, [])

        let draw = try simulate.drawInCore()
        let first = try XCTUnwrap(draw.matrices.first)
        XCTAssertEqual(first.getActiveTaxaNames().sorted(), model.ownTaxa.sorted())
        XCTAssertEqual(first.getNumCharacters().1, 200)
        XCTAssertEqual(first.dataType, .DNA)
        XCTAssertEqual(Set(try XCTUnwrap(draw.tree).taxonNames), Set(model.ownTaxa), "the tree the data evolved on")
        let drawn = Dictionary(draw.values.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        XCTAssertGreaterThan(try XCTUnwrap(drawn["alpha"]), 0)
        XCTAssertEqual((1...4).compactMap { drawn["pi[\($0)]"] }.reduce(0, +), 1, accuracy: 1e-4, "the base frequencies that were drawn")
        XCTAssertEqual((1...13).compactMap { drawn["bl[\($0)]"] }.count, 13)
        XCTAssertTrue(script.text.contains("write(\"pi[\" + simulated_i + \"]\", pi[simulated_i]"), "the elements of a vector are written one at a time, in full")

        // names of the user's own, protein, and a length asked for by the Simulate tool
        model.ownTaxaNames = Model.taxonNames(from: "Homo sapiens, Pan\nGorilla,, Pongo , Pan")
        XCTAssertEqual(model.ownTaxa, ["Homo_sapiens", "Pan", "Gorilla", "Pongo"])
        branches.upperRange = Tree.numBranches(numLeaves: 4, rooted: false)
        simulate.sitesOverride = 30
        let named = try XCTUnwrap(simulate.drawInCore().matrices.first)
        XCTAssertEqual(named.getActiveTaxaNames().sorted(), ["Gorilla", "Homo_sapiens", "Pan", "Pongo"])
        XCTAssertEqual(named.getNumCharacters().1, 30)

        // run as part of an analysis: three data sets, passed on, with their trees and values
        simulate.replicates = 3
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: simulate, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: simulate, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: simulate, type: .parameterSamples)))
        let finished = expectation(description: "the simulation finishes")
        simulate.run { message in
            XCTAssertNil(message)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 120)
        XCTAssertEqual(simulate.dataMatrices.map { $0.matrixName }, ["simulated_1", "simulated_2", "simulated_3"])
        XCTAssertEqual(search.alignedDataMatrices.count, 3)
        XCTAssertEqual(simulate.trees.count, 3)
        XCTAssertEqual(treeSet.trees.count, 3, "the trees the data sets evolved on")
        XCTAssertEqual(Set(treeSet.trees.flatMap { $0.taxonNames }), ["Gorilla", "Homo_sapiens", "Pan", "Pongo"])
        let alpha = try XCTUnwrap(numbers.traces.first { $0.name == "alpha" })
        XCTAssertEqual(alpha.runs.first?.count, 3, "a value for each data set")
        XCTAssertEqual(Set(alpha.runs.first ?? []).count, 3, "drawn anew each time")
        XCTAssertTrue(simulate.summary.contains("The model has 4 taxa of its own."), simulate.summary)
        XCTAssertTrue(simulate.summary.contains("The sequences have 30 sites."), simulate.summary)

        // saved and read again
        let archived = try NSKeyedArchiver.archivedData(withRootObject: [model!, simulate], requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copies = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [ToolObject])
        let modelCopy = try XCTUnwrap(copies.first as? Model), simulateCopy = try XCTUnwrap(copies.last as? Simulate)
        XCTAssertEqual(modelCopy.ownTaxaNames, ["Homo_sapiens", "Pan", "Gorilla", "Pongo"])
        XCTAssertEqual(modelCopy.ownSites, 200)
        XCTAssertEqual(simulateCopy.replicates, 3)
        XCTAssertEqual(simulateCopy.sitesOverride, 30)
        XCTAssertEqual(simulateCopy.trueValues.first { $0.name == "alpha" }?.runs.first?.count, 3)

        // data connected again: the taxa and the sites are those of the data, as before
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: readData, type: .alignedData)))
        model.propagateAlignedData(data: readData.alignedDataMatrices)
        XCTAssertFalse(model.usesOwnTaxa)
        XCTAssertTrue(model.taxaSourceSummary.hasPrefix("The taxa are those of the data"))
        XCTAssertEqual(Simulate.values(inFile: "alpha\t0.5\npi\t[ 0.1, 0.2, 0.3, 0.4 ]\n").map { $0.name }, ["alpha", "pi[1]", "pi[2]", "pi[3]", "pi[4]"])
    }

    /// Model → Simulate → Model → MCMC: the second model is set up, and its sequences are
    /// observed, before any data are simulated. Until then the Simulate tool holds an alignment
    /// that stands for the data it will make: of the taxa, the sites and the kind they will
    /// be, all unknown. The data that are simulated take its place.
    func testAModelAfterTheSimulateToolIsSetUpBeforeDataAreSimulated() throws {
        // the first model, which stands by itself: five taxa of its own, 60 sites
        try buildGTRGamma()
        let first: Model = model
        analysis.arrows.removeAll { $0.from === readData || $0.to === mcmc }
        analysis.tools.removeAll { $0 === readData }      // (no data are read in this analysis)
        first.propagateAlignedData(data: [])
        try XCTUnwrap(first.nodes.first { $0.parameterName == "seq" }).changeObservedValueTo(nil)
        first.ownTaxaCount = 5
        first.ownSites = 60
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(simulate)
        XCTAssertTrue(simulate.placeholderMatrices().isEmpty, "no model is connected yet")
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: first, type: .purple)))
        simulate.showPlaceholderIfNeeded()
        XCTAssertTrue(simulate.holdsPlaceholder)
        let standIn = try XCTUnwrap(simulate.dataMatrices.first)
        XCTAssertEqual(standIn.matrixName, "simulated")
        XCTAssertEqual(standIn.getTaxaNames(), ["t1", "t2", "t3", "t4", "t5"])
        XCTAssertEqual(standIn.getNumCharacters().1, 60)
        XCTAssertEqual(standIn.dataType, .DNA)
        XCTAssertTrue(standIn.homologyEstablished)
        XCTAssertEqual(Set(standIn.getTaxonData(name: "t1")?.characterDataString() ?? ""), ["N"], "all of it unknown")

        // the second model: connected to the Simulate tool, it has the alignment, and is built on it
        model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(model)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: simulate, type: .alignedData)))
        XCTAssertTrue(model.dataMatrices.first === standIn)
        try buildGTRGamma()
        let seq = try XCTUnwrap(model.nodes.first { $0.parameterName == "seq" })
        XCTAssertTrue(((seq.observedValue as? TypeBundle)?.value as? DataMatrix) === standIn, "its sequences are observed")
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        XCTAssertEqual(model.unresolvedReasons, [])
        XCTAssertTrue(try ModelRevGenerator(model: model, dataDirectory: directory).generate().text.contains("seq.clamp(data_1)"))
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        XCTAssertFalse(check.resultsToBeReplaced.contains { $0.tool === simulate }, "an alignment that stands for data to come is not a result")

        // what will be simulated changes: the alignment that stands for it follows
        first.ownSites = 40
        first.dimensionsDidChange()
        XCTAssertEqual(simulate.dataMatrices.first?.getNumCharacters().1, 40)
        XCTAssertEqual(model.dataMatrices.first?.getNumCharacters().1, 40)
        simulate.sitesOverride = 25
        XCTAssertEqual(model.dataMatrices.first?.getNumCharacters().1, 25)
        simulate.sitesOverride = 0

        // the data are simulated: they take the place of the alignment that stood for them
        let finished = expectation(description: "the simulation finishes")
        simulate.run { message in
            XCTAssertNil(message)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 120)
        XCTAssertFalse(simulate.holdsPlaceholder)
        let simulated = try XCTUnwrap(model.dataMatrices.first)
        XCTAssertEqual(simulated.matrixName, "simulated")
        XCTAssertEqual(simulated.getNumCharacters().1, 40)
        XCTAssertNotEqual(Set(simulated.getTaxonData(name: "t1")?.characterDataString() ?? ""), ["N"])
        // and the second model is of them: the data it is written with are those that were simulated
        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertTrue(script.text.contains("seq.clamp(data_1)"), script.text)
        XCTAssertTrue(script.dataFiles.first?.matrix === simulated)
        XCTAssertTrue(AnalysisCheck(analysis: analysis).resultsToBeReplaced.contains { $0.tool === simulate })
        // data that were simulated are not put aside for an alignment that stands for them
        simulate.showPlaceholderIfNeeded()
        XCTAssertTrue(simulate.dataMatrices.first === simulated)

        // several data sets: an alignment for each
        let more = Simulate(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(more)
        analysis.arrows.append(try XCTUnwrap(Connection(to: more, from: first, type: .purple)))
        more.replicates = 3
        XCTAssertEqual(more.dataMatrices.map { $0.matrixName }, ["simulated_1", "simulated_2", "simulated_3"])
        XCTAssertTrue(more.holdsPlaceholder)
    }

    /// How often the tree data were simulated on is in the credible set: Model → Simulate →
    /// Model → MCMC → Tree Set → Tree Set Summary, in a loop. On each pass data are simulated
    /// and analyzed, the credible set is made of the trees of that pass, and the summary gives
    /// a Number Set a 1 if the tree is in the set and a 0 if it is not.
    func testWhetherTheTrueTreeIsInTheCredibleSetOnEachPassOfALoop() throws {
        try buildGTRGamma()
        let first: Model = model
        analysis.arrows.removeAll { $0.from === readData || $0.to === mcmc }
        analysis.tools.removeAll { $0 === readData }
        first.propagateAlignedData(data: [])
        try XCTUnwrap(first.nodes.first { $0.parameterName == "seq" }).changeObservedValueTo(nil)
        first.ownTaxaCount = 5
        first.ownSites = 60
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)        // in the loop: the trees of a pass
        let allTrees = TreeSet(frameOnCanvas: frame, analysis: analysis)       // outside it: those of every pass
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 3
        analysis.tools += [simulate, treeSet, allTrees, summary, numbers, loop]
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: first, type: .purple)))
        simulate.showPlaceholderIfNeeded()
        model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(model)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: simulate, type: .alignedData)))
        try buildGTRGamma()
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: allTrees, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: simulate, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: summary, type: .parameterSamples)))
        XCTAssertEqual(summary.outlets.map { $0.type }, [.treedata, .parameterSamples, .treeDiagnosis])
        for tool in [first, simulate, model!, mcmc!, treeSet, summary] as [Connectable] { loop.addEmbeddedNode(tool) }
        summary.kind = .credibleSet
        treeSet.burninFraction = 0
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        XCTAssertEqual(numbers.burninFraction, 0.1)
        XCTAssertNil(summary.coverageValues(), "there are no trees yet")

        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        XCTAssertEqual(check.schedule.filter { $0.tool === summary }.compactMap { $0.pass }, [1, 2, 3], "the summary is reached on every pass")

        var trueTrees: [String] = []
        let runner = AnalysisRunner(analysis: analysis)
        let observer = NotificationCenter.default.addObserver(forName: .analysisRunDidChange, object: runner, queue: nil) { _ in
            if runner.currentTool === summary, let pass = runner.currentPass, trueTrees.count < pass.pass {
                trueTrees.append(simulate.trees.first?.newick ?? "")
                XCTAssertEqual(treeSet.trees.count, 3, "the Tree Set in the loop has the trees of this pass, and no others")
            }
        }
        let finished = expectation(description: "the analysis finishes")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, self.mcmc.log)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        NotificationCenter.default.removeObserver(observer)

        XCTAssertEqual(Set(trueTrees).count, 3, "data were simulated on another tree on each pass")
        XCTAssertEqual(treeSet.trees.count, 3)
        XCTAssertEqual(allTrees.trees.count, 9, "a Tree Set outside the loop gathers the trees of every pass")
        XCTAssertEqual(numbers.traces.map { $0.name }, ["true_tree_in_credible_set", "true_tree_probability", "credible_set_size"])
        let inSet = try XCTUnwrap(numbers.traces.first).values
        XCTAssertEqual(inSet.count, 3, "a 1 or a 0 for each pass")
        XCTAssertTrue(inSet.allSatisfy { $0 == 0 || $0 == 1 }, "\(inSet)")
        let probabilities = numbers.traces[1].values
        for (flag, probability) in zip(inSet, probabilities) where flag == 1 { XCTAssertGreaterThan(probability, 0) }
        XCTAssertEqual(numbers.burninFraction, 0, "none of these numbers is burn-in")
        XCTAssertEqual(numbers.summarizedTraces.first?.values.count, 3)
        // the mean of the 1s and 0s is how often the tree was in the set
        XCTAssertEqual(try XCTUnwrap(numbers.summarizedTraces.first).mean, inSet.reduce(0, +) / 3, accuracy: 1e-12)

        // outside a run, the summary still says where the tree is
        XCTAssertEqual(summary.coverageValues()?.first?.value, inSet.last)
    }

    /// The two inlets of the Tree Set Summary tool are easily mistaken. Connected the other way
    /// about (the trees of the chain to the inlet for a tree to look for, the tree the data were
    /// simulated on to the inlet for the trees to sum up), the tool still makes the credible
    /// set of the trees of the chain and looks for the true tree in it.
    /// If the tree of the model is sampled, the states recorded for its nodes are summed up over the
    /// sampled trees, and drawn on their MCC or MAP tree.
    func testStatesAreSummedUpOverSampledTrees() throws {
        try buildGTRGamma()
        let sampled = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [sampled, summary]
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampled, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: sampled, type: .treeSummary)))
        summary.kind = .ancestralStates
        XCTAssertEqual(summary.treeForStates, .mcc)
        mcmc.generations = 100
        mcmc.burnin = 0
        mcmc.sampleEvery = 10

        // the trees have to be recorded, and as often as the states
        let states = CustomMonitorSetting(revName: "mnJointConditionalAncestralState", every: 5, arguments: ["tree": "psi", "ctmc": "seq", "type": "DNA"])
        mcmc.customMonitors = [states]
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("every 5 generations") && $0.contains("every 10") }, "\(mcmc.settingsProblems())")
        mcmc.monitor(.trees).isEnabled = false
        XCTAssertTrue(mcmc.settingsProblems().contains { $0.contains("switch the monitor of the trees on") }, "\(mcmc.settingsProblems())")
        mcmc.monitor(.trees).isEnabled = true
        states.every = 10
        XCTAssertNil(mcmc.stateRecordingProblem())
        XCTAssertEqual(mcmc.settingsProblems(), [])

        let prepared = try mcmc.prepareRun()
        let result = mcmc.runInCore(scriptFile: prepared.scriptFile)
        XCTAssertTrue(result.succeeded, result.output)

        let made = try summary.stateTree()
        XCTAssertEqual(made.treeCount, 11)
        XCTAssertEqual(made.title, "Ancestral states of 11 samples, on the MCC tree of the sampled trees")
        XCTAssertEqual(Set(made.tree.taxonNames), Set(try XCTUnwrap(model.alignedDataMatrices.first).taxonNames))
        var inner: [String] = []
        func visit(_ node: Node) {
            node.descendants.forEach(visit)
            if !node.isLeaf { inner.append(node.name) }
        }
        visit(made.tree.root)
        XCTAssertTrue(inner.contains { $0.hasSuffix("%)") }, "the nodes are named by their states: \(inner)")
        XCTAssertTrue(made.tree.annotatedNewick?.contains("anc_state_1=") ?? false)

        summary.treeForStates = .map
        XCTAssertEqual(try summary.stateTree().title, "Ancestral states of 11 samples, on the MAP tree of the sampled trees")

        // the choice is saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual(restored.tools.compactMap { ($0 as? TreeSetSummary)?.treeForStates }, [.map])

        // a file of trees with fewer trees than there are samples of the states is not handed to RevBayes
        let folder = try XCTUnwrap(mcmc.outputDirectory)
        let treesFile = folder.appendingPathComponent("samples.trees")
        let lines = try String(contentsOf: treesFile, encoding: .utf8).split(separator: "\n")
        XCTAssertFalse(TreeSetSummary.firstTreeIsRooted(inFile: treesFile))
        try (lines.dropLast(2).joined(separator: "\n") + "\n").write(to: treesFile, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try summary.stateTree()) { error in
            XCTAssertTrue(error.localizedDescription.contains("9 trees and 11 samples of the states"), error.localizedDescription)
        }
        try FileManager.default.removeItem(at: treesFile)
        XCTAssertThrowsError(try summary.stateTree()) { error in
            XCTAssertTrue(error.localizedDescription.contains("The trees were not recorded"), error.localizedDescription)
        }

        // the file of trees is that of the same run as the states
        XCTAssertEqual(TreeSetSummary.treesFileName(forStatesFile: "samples_mnJointConditionalAncestralState_1.txt"), "samples.trees")
        XCTAssertEqual(TreeSetSummary.treesFileName(forStatesFile: "samples_mnJointConditionalAncestralState_1_run_2.txt"), "samples_run_2.trees")
    }

    func testTheCredibleSetIsOfTheTreesOfTheChainHoweverTheInletsAreConnected() throws {
        try buildGTRGamma()
        let first: Model = model
        analysis.arrows.removeAll { $0.from === readData || $0.to === mcmc }
        analysis.tools.removeAll { $0 === readData }
        first.propagateAlignedData(data: [])
        try XCTUnwrap(first.nodes.first { $0.parameterName == "seq" }).changeObservedValueTo(nil)
        first.ownTaxaCount = 5
        first.ownSites = 100
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        let sampled = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let trueTree = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 3
        analysis.tools += [simulate, sampled, trueTree, summary, numbers, loop]
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: first, type: .purple)))
        simulate.showPlaceholderIfNeeded()
        model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(model)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: simulate, type: .alignedData)))
        try buildGTRGamma()
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampled, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: trueTree, from: simulate, type: .treedata)))
        // the wrong way about
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: sampled, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: trueTree, type: .treeSummary)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: summary, type: .parameterSamples)))
        for tool in [first, simulate, model!, mcmc!, sampled, trueTree, summary] as [Connectable] { loop.addEmbeddedNode(tool) }
        summary.kind = .credibleSet
        XCTAssertTrue(summary.inletsAreCrossed)
        XCTAssertTrue(summary.source === sampled, "the trees that are summed up are those of the chain")
        mcmc.generations = 200
        mcmc.burnin = 20
        mcmc.sampleEvery = 10

        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        let runner = AnalysisRunner(analysis: analysis)
        let finished = expectation(description: "the analysis finishes")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, self.mcmc.log)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 540)

        XCTAssertEqual(trueTree.trees.count, 1)
        XCTAssertEqual(summary.trees.count, sampled.summarizedTrees.count)
        XCTAssertGreaterThan(summary.trees.count, 1)
        XCTAssertTrue(try XCTUnwrap(summary.referenceTree).tree === trueTree.trees[0], "the tree that is looked for is the true tree")
        let inSet = try XCTUnwrap(numbers.traces.first { $0.name == TreeSetSummary.coverageName }).values
        XCTAssertEqual(inSet.count, 3)
        XCTAssertTrue(inSet.allSatisfy { $0 == 0 || $0 == 1 })
    }

    /// An analysis can be passed on without its data: the Read Data tool is emptied and stays
    /// connected, and data read into it later (of another name, and of other taxa) take the
    /// place of the data the model was made with.
    func testAnAnalysisIsPassedOnWithAnEmptyReadDataToolAndGivenOtherData() throws {
        try buildGTRGamma()
        let branches = try XCTUnwrap(model.plates.last)
        branches.rangeType = Plate.IteratorRange.numberBranches.rawValue
        branches.numBranchesFunc = Plate.NumBrFunction.unrooted.rawValue
        branches.assignedMatrix = model.alignedDataMatrices.first
        branches.setNumBranchesUpperRange()
        XCTAssertEqual(branches.upperRange, 7)
        mcmc.generations = 20
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun)
        XCTAssertEqual(model.namesOfModelData, ["primates"])

        // the data are taken away: the tools stay connected, and the analysis says what it waits for
        readData.removeData()
        XCTAssertTrue(readData.dataMatrices.isEmpty)
        XCTAssertTrue(model.dataMatrices.isEmpty)
        XCTAssertTrue(analysis.arrows.contains { $0.from === readData && $0.to === model })
        let waiting = AnalysisCheck(analysis: analysis)
        XCTAssertFalse(waiting.canRun)
        XCTAssertTrue(waiting.report.contains("No data has been read in."), waiting.report)
        XCTAssertEqual(model.namesOfModelData, ["primates"], "the model remembers what its variables speak of")

        // saved so, and opened by someone else
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let theirReadData = try XCTUnwrap(restored.tools[0] as? ReadData)
        let theirModel = try XCTUnwrap(restored.tools[1] as? Model)
        let theirMCMC = try XCTUnwrap(restored.tools[2] as? MCMC)
        XCTAssertTrue(theirReadData.dataMatrices.isEmpty)

        // who reads data of their own into the tool
        let file = directory.appendingPathComponent("lemurs.nex")
        try """
        #NEXUS
        begin data;
           dimensions ntax=6 nchar=30;
           format datatype=dna missing=? gap=-;
           matrix
           Indri     ACGTACGTAAGGCCTTACGTTGCAACGTAC
           Sifaka    ACGTACGTAAGGCCTTACGTTGCAACGTAA
           Aye_aye   ACGTACGAAAGGCCTTACGTTGCTACGTAC
           Mouse     ACGAACGAAAGGCGTTACGTTGCTACGTAC
           Ruffed    TCGAACGAAAGGCGTTACCTTGCTACGTTC
           Ringtail  TCGAACGAATGGCGTTACCTTGCTACGTTC
           ;
        end;
        """.write(to: file, atomically: true, encoding: .utf8)
        theirReadData.unalignedDataMatrices = try theirReadData.readMatrixDataTask(file)
        theirReadData.propagateData()
        XCTAssertEqual(theirModel.dataMatrices.map { $0.matrixName }, ["lemurs"])
        XCTAssertEqual(theirModel.namesOfModelData, ["primates"])
        XCTAssertTrue(theirModel.matrix(named: "primates") === theirModel.dataMatrices[0], "the new data stand where the old were")
        XCTAssertEqual(theirModel.plates.last?.upperRange, 9, "the plate over the branches is of the new tree")

        let script = try ModelRevGenerator(model: theirModel, dataDirectory: directory, includeMoves: false).generate()
        let text = script.lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("for (k in 1:9)"), text)
        XCTAssertEqual(script.dataFiles.map { $0.matrix.numTaxa }, [6], "the data that are written out are the new data")
        XCTAssertFalse(text.contains("Human"))

        let check = AnalysisCheck(analysis: restored)
        XCTAssertTrue(check.canRun, check.report)
        let runner = AnalysisRunner(analysis: restored)
        let finished = expectation(description: "the analysis finishes")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, theirMCMC.log)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        XCTAssertEqual(Set(try XCTUnwrap(theirMCMC.readSampledTrees().first).tSequence.filter { $0.isLeaf }.map { $0.name }),
                       ["Indri", "Sifaka", "Aye_aye", "Mouse", "Ruffed", "Ringtail"])

        // an empty Read Data tool can be connected in the first place, by either outlet
        let empty = ReadData(frameOnCanvas: frame, analysis: analysis)
        let another = Model(frameOnCanvas: frame, analysis: analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        XCTAssertNotNil(Connection(to: another, from: empty, type: .alignedData))
        XCTAssertNotNil(Connection(to: align, from: empty, type: .unalignedData))
    }

    func testSimulateNeedsAModelWithCharacterData() throws {
        let alpha = try node("alpha", "RealPos", .randomVariable)
        let rate = try constant("rate", "RealPos", 1)
        try define(alpha, "dnExponential", ["lambda": rate])
        let simulate = Simulate(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(simulate)
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulate, from: model, type: .purple)))
        XCTAssertEqual(simulate.unresolvedReasons, ["The model has no random variable of character data to simulate."])
    }

    // MARK: - The lock of an analysis

    /// A locked analysis is not run and its workspace is not changed; the lock is saved with the
    /// document, and unlocking is asked about first.
    func testALockedAnalysisIsNotRunOrChanged() throws {
        try buildGTRGamma()
        let analysis = try XCTUnwrap(self.analysis)
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        let analysisView = split.detailViewController
        _ = analysisView.view
        analysisView.addAnalysisToCanvas(analysis: analysis)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let canvas = try XCTUnwrap(analysisView.canvasViewController)
        let window = try XCTUnwrap(windowController.window)
        let lock = try XCTUnwrap(analysisView.lockButton)
        let runItem = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu?.item(withTitle: "Run Analysis"))
        let lockItem = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Analysis")?.submenu?.items.first { $0.action == #selector(MainWindowController.toggleLock(_:)) })

        // unlocked, as every analysis is at first
        XCTAssertFalse(analysis.isLocked)
        XCTAssertEqual(lock.title, "Lock")
        XCTAssertEqual(analysisView.runButton?.isEnabled, true)
        XCTAssertTrue(windowController.validateUserInterfaceItem(runItem))
        XCTAssertTrue(windowController.validateUserInterfaceItem(lockItem))
        XCTAssertEqual(lockItem.title, "Lock Analysis")

        // locking is done at once
        windowController.toggleLock(nil)
        XCTAssertTrue(analysis.isLocked)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(lock.title, "Locked")
        XCTAssertEqual(analysisView.runButton?.isEnabled, false)
        XCTAssertFalse(windowController.validateUserInterfaceItem(runItem))
        XCTAssertTrue(windowController.validateUserInterfaceItem(lockItem))
        XCTAssertEqual(lockItem.title, "Unlock Analysis\u{2026}")

        // it is not run, and no tool is put on its workspace or deleted from it
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(windowController.runner)
        XCTAssertNil(window.attachedSheet)
        let tools = analysis.tools.count, arrows = analysis.arrows.count
        canvas.addCanvasTool(center: NSPoint(x: 300, y: 300), name: ToolType.loop.rawValue)
        XCTAssertEqual(analysis.tools.count, tools)
        canvas.selectAll(nil)
        NotificationCenter.default.post(name: .didSelectDeleteKey, object: canvas)
        XCTAssertEqual(analysis.tools.count, tools)
        XCTAssertEqual(analysis.arrows.count, arrows)

        // the lock is saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertTrue(restored.isLocked)
        XCTAssertEqual(restored.tools.count, tools)

        // unlocking is asked about: Cancel leaves it locked
        windowController.toggleLock(nil)
        XCTAssertTrue(analysis.isLocked, "not before the answer")
        var alert = try XCTUnwrap(windowController.unlockAlert)
        XCTAssertEqual(alert.buttons.map { $0.title }, ["Unlock", "Cancel"])
        alert.buttons[1].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(analysis.isLocked)
        windowController.toggleLock(nil)
        alert = try XCTUnwrap(windowController.unlockAlert)
        alert.buttons[0].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(analysis.isLocked)
        XCTAssertEqual(lock.title, "Lock")
        XCTAssertEqual(analysisView.runButton?.isEnabled, true)

        // and the workspace can be changed again
        canvas.addCanvasTool(center: NSPoint(x: 300, y: 300), name: ToolType.loop.rawValue)
        XCTAssertEqual(analysis.tools.count, tools + 1)
        // (an analysis saved before there was a lock is not locked)
        XCTAssertFalse(try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: Analysis(), requiringSecureCoding: false)) as? Analysis).isLocked)
    }

    /// The settings of the tools of a locked analysis can be looked at and not changed: in a
    /// window in which a tool is set, what would change a setting is refused, and what shows or leaves is not.
    func testTheSettingsOfALockedAnalysisAreNotChanged() throws {
        let analysis = Analysis()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false    // the test holds it
        window.title = "A Tool"
        defer { window.close() }
        let ok = NSButton(title: "OK", target: nil, action: nil)
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        let box = NSButton(checkboxWithTitle: "Estimate the marginal likelihood", target: nil, action: nil)
        let choose = NSButton(title: "Choose\u{2026}", target: nil, action: nil)
        let show = NSButton(title: "Show in Finder", target: nil, action: nil)
        let copy = NSButton(image: NSImage(), target: nil, action: nil)
        copy.toolTip = "Copy the citation"
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        let field = NSTextField(string: "1000")
        let label = NSTextField(labelWithString: "Generations")
        let stepper = NSStepper()
        let help = HelpButton(anchor: "workspace")
        let table = NSTableView()
        let cell = NSTextField(string: "0.5")
        table.addSubview(cell)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let plain = NSView()
        let content = try XCTUnwrap(window.contentView)
        for view in [ok, cancel, box, choose, show, copy, popUp, field, label, stepper, help, table, scroll, plain] as [NSView] { content.addSubview(view) }

        // what would change a setting, and what would not
        for view in [ok, box, choose, popUp, field, stepper] as [NSView] { XCTAssertTrue(LockShield.refusesClick(on: view), "\(view)") }
        for view in [cancel, show, copy, label, help, table, cell, plain, content] as [NSView] { XCTAssertFalse(LockShield.refusesClick(on: view), "\(view)") }
        XCTAssertFalse(LockShield.refusesClick(on: try XCTUnwrap(scroll.verticalScroller)))

        // a window is guarded while its analysis is locked
        let shield = LockShield.shared
        XCTAssertNil(shield.analysis(guarding: window))
        shield.guardWindow(window, of: analysis)
        XCTAssertFalse(shield.isLocked(window))
        XCTAssertEqual(window.subtitle, "")
        analysis.isLocked = true
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(shield.isLocked(window))
        XCTAssertEqual(window.subtitle, LockShield.subtitle)
        // (and so is a sheet of it)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.orderFront(nil)
        window.beginSheet(sheet, completionHandler: nil)
        XCTAssertTrue(shield.isLocked(sheet))
        window.endSheet(sheet)

        // keys: Return would press OK; Escape leaves; typing into a field is refused, copying from it is not
        window.defaultButtonCell = ok.cell as? NSButtonCell
        XCTAssertTrue(shield.refusesKey("\r", command: false, in: window))
        XCTAssertFalse(shield.refusesKey("\u{1b}", command: false, in: window))
        window.makeFirstResponder(nil)
        XCTAssertFalse(shield.refusesKey("a", command: false, in: window), "no field has the keyboard")
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(shield.refusesKey("7", command: false, in: window))
        XCTAssertTrue(shield.refusesKey("v", command: true, in: window))
        XCTAssertFalse(shield.refusesKey("c", command: true, in: window))
        XCTAssertFalse(shield.refusesKey("\t", command: false, in: window))

        // a window with OK and no Cancel can be left by its OK; one with a Cancel is left by that
        XCTAssertFalse(LockShield.isOnlyWayOut(ok, of: window), "there is a Cancel")
        cancel.removeFromSuperview()
        XCTAssertTrue(LockShield.isOnlyWayOut(ok, of: window))
        window.makeFirstResponder(nil)
        XCTAssertFalse(shield.refusesKey("\r", command: false, in: window))
        XCTAssertFalse(LockShield.isOnlyWayOut(choose, of: window), "not a button that accepts")

        analysis.isLocked = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(shield.isLocked(window))
        XCTAssertEqual(window.subtitle, "")
    }

    // MARK: - The progress of a power posterior analysis

    /// The bar follows the stones: how far they have got is read from the files RevBayes writes.
    func testTheProgressOfTheStonesIsReadFromTheirFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stones-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ text: String, _ name: String) throws { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }

        XCTAssertNil(MCMC.marginalProgress(in: folder, stones: 4, generations: 100), "no stone has been begun")
        // the first stone, begun: its file has only the names of its columns
        try write("state\tpower\tlikelihood\n", "power_posterior_stone_1.out")
        var progress = try XCTUnwrap(MCMC.marginalProgress(in: folder, stones: 4, generations: 100))
        XCTAssertEqual(progress.completed, 0)
        XCTAssertEqual(progress.fraction, 0.125, accuracy: 1e-9, "the generations that are not sampled, half of the stone, are behind it")
        XCTAssertEqual(MCMC.marginalNote(completed: progress.completed, stones: 4), "Marginal likelihood: stone 1 of 4")
        // half of it sampled
        try write("state\tpower\tlikelihood\n30\t1\t-10.5\n50\t1\t-10.2\n", "power_posterior_stone_1.out")
        progress = try XCTUnwrap(MCMC.marginalProgress(in: folder, stones: 4, generations: 100))
        XCTAssertEqual(progress.completed, 0)
        XCTAssertEqual(progress.fraction, 0.1875, accuracy: 1e-9)
        // the first two done, the third not begun
        try write("state\tpower\tlikelihood\n100\t1\t-10.2\n", "power_posterior_stone_1.out")
        try write("state\tpower\tlikelihood\n100\t0.5\t-12.2\n", "power_posterior_stone_2.out")
        progress = try XCTUnwrap(MCMC.marginalProgress(in: folder, stones: 4, generations: 100))
        XCTAssertEqual(progress.completed, 2)
        XCTAssertEqual(progress.fraction, 0.5, accuracy: 1e-9)
        XCTAssertEqual(MCMC.marginalNote(completed: progress.completed, stones: 4), "Marginal likelihood: stone 3 of 4")
        // the third at 20 of 100
        try write("state\tpower\tlikelihood\n100\t1\t-10.2\n", "power_posterior_stone_1.out")
        try write("state\tpower\tlikelihood\n100\t0.5\t-12.2\n", "power_posterior_stone_2.out")
        try write("state\tpower\tlikelihood\n20\t0.1\t-15.0\n", "power_posterior_stone_3.out")
        try write("state\tpower\tlikelihood\n", "power_posterior.out")     // (not the file of a stone)
        progress = try XCTUnwrap(MCMC.marginalProgress(in: folder, stones: 4, generations: 100))
        XCTAssertEqual(progress.completed, 2)
        XCTAssertEqual(progress.fraction, 0.65, accuracy: 1e-9)
        XCTAssertEqual(MCMC.marginalNote(completed: progress.completed, stones: 4), "Marginal likelihood: stone 3 of 4")
        // all four done
        try write("state\tpower\tlikelihood\n100\t0.1\t-15.0\n", "power_posterior_stone_3.out")
        try write("state\tpower\tlikelihood\n100\t0\t-19.0\n", "power_posterior_stone_4.out")
        progress = try XCTUnwrap(MCMC.marginalProgress(in: folder, stones: 4, generations: 100))
        XCTAssertEqual(progress.completed, 4)
        XCTAssertEqual(progress.fraction, 1.0, accuracy: 1e-9)
        XCTAssertEqual(MCMC.marginalNote(completed: 4, stones: 4), "Marginal likelihood: 4 of 4 stones done")

        // the burn-in: the generation RevBayes notes it has reached
        XCTAssertNil(MCMC.marginalBurninGeneration(in: folder))
        try write("iter = 350\nplanned_burnin = 1000\n", "burnin_burnin_info.ckp")
        XCTAssertEqual(MCMC.marginalBurninGeneration(in: folder), 350)
    }

    /// The tool tip of the bar says which stone the analysis is on.
    func testTheToolTipOfTheBarNamesTheStone() throws {
        try buildGTRGamma()
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = mcmc
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false    // the test holds it
        window.contentView?.addSubview(controller.view)
        window.orderFront(nil)
        defer { window.close() }

        controller.showProgress(0.4, burnin: true, note: "Marginal likelihood, burn-in: 40% done")
        let bar = try XCTUnwrap(controller.progressBar)
        XCTAssertEqual(bar.fillColor, NSColor.toolBurnin)
        XCTAssertEqual(bar.toolTip, "Marginal likelihood, burn-in: 40% done")
        controller.showProgress(0.07, burnin: false, note: MCMC.marginalNote(completed: 3, stones: 50))
        XCTAssertEqual(bar.fillColor, NSColor.toolProgress)
        XCTAssertEqual(bar.doubleValue, 0.07)
        XCTAssertEqual(bar.toolTip, "Marginal likelihood: stone 4 of 50")
        controller.showProgress(0.5)
        XCTAssertEqual(bar.toolTip, "50% done")
    }

    // MARK: - Fixes to the tools on the canvas and the constant editor

    /// The progress bar of a tool is square and dark blue on white.
    func testTheProgressBarAndSpinnerStandOut() throws {
        try buildGTRGamma()
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = mcmc
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false    // the test holds it
        window.contentView?.addSubview(controller.view)
        window.orderFront(nil)
        defer { window.close() }

        // while a chain is in its burn-in the bar is orange, and it starts again, in blue, for the generations that are sampled
        controller.showProgress(0.3, burnin: true)
        let burning = try XCTUnwrap(controller.progressBar)
        XCTAssertEqual(burning.fillColor, NSColor.toolBurnin)
        XCTAssertEqual(burning.doubleValue, 0.3)
        XCTAssertEqual(burning.toolTip, "Burn-in: 30% done")
        XCTAssertNotEqual(NSColor.toolBurnin, NSColor.toolProgress)
        XCTAssertGreaterThan(NSColor.toolBurnin.redComponent, 2 * NSColor.toolBurnin.blueComponent + 0.5, "an orange")
        controller.showProgress(0.6)
        XCTAssertEqual(burning.fillColor, NSColor.toolProgress)
        XCTAssertEqual(burning.toolTip, "60% done")
        controller.startProgressIndicator()
        let bar = try XCTUnwrap(controller.progressBar)
        let spinner = try XCTUnwrap(controller.progressSpinner)
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.doubleValue, 0.6)
        XCTAssertFalse(spinner.isHidden)
        XCTAssertTrue(spinner.isAnimating)
        // the spinner is a blue arc on a white disc, which shows against any tool
        let disc = try XCTUnwrap(spinner.bitmapImageRepForCachingDisplay(in: spinner.bounds))
        spinner.cacheDisplay(in: spinner.bounds, to: disc)
        let middle = try XCTUnwrap(disc.colorAt(x: disc.pixelsWide / 2, y: disc.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(middle.brightnessComponent, 0.95, "white in the middle")
        XCTAssertEqual(middle.alphaComponent, 1.0, accuracy: 0.01)
        var blue = 0
        for x in 0..<disc.pixelsWide {
            for y in 0..<disc.pixelsHigh {
                if let color = disc.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9,
                   color.blueComponent > color.redComponent + 0.25 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(Double(blue), 0.15 * Double(disc.pixelsWide * disc.pixelsHigh), "with a blue arc")
        XCTAssertEqual(disc.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.01, "and nothing outside the disc")
        let turned = spinner.angle
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNotEqual(spinner.angle, turned, "the arc turns")
        controller.endProgressIndicator()
        XCTAssertTrue(spinner.isHidden)
        XCTAssertFalse(spinner.isAnimating)
        controller.startProgressIndicator()

        // what is drawn: a dark blue rectangle, to its very corners, on white
        let bitmap = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: bitmap)
        func color(_ x: Int, _ y: Int) throws -> NSColor { return try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)) }
        let corner = try color(0, 0)
        XCTAssertEqual(corner.alphaComponent, 1.0, accuracy: 0.01, "the corners are square: the bar is drawn to its corner")
        XCTAssertGreaterThan(corner.blueComponent, corner.redComponent + 0.25, "with no line around it: the blue goes to the edge")
        XCTAssertEqual(bar.outlineWidth, 0)
        let done = try color(bitmap.pixelsWide / 4, bitmap.pixelsHigh / 2)
        XCTAssertGreaterThan(done.blueComponent, done.redComponent + 0.25, "the part that is done is blue")
        XCTAssertLessThan(done.brightnessComponent, 0.6, "and dark")
        let toDo = try color(bitmap.pixelsWide * 9 / 10, bitmap.pixelsHigh / 2)
        XCTAssertGreaterThan(toDo.brightnessComponent, 0.95, "the rest is white")
        XCTAssertEqual(bar.filledRect.width / bar.bounds.width, 0.6, accuracy: 0.03)
        let farCorner = try color(bitmap.pixelsWide - 1, bitmap.pixelsHigh - 1)
        XCTAssertGreaterThan(farCorner.brightnessComponent, 0.95, "and the white goes to the other edge")
        XCTAssertEqual(bar.frame.height, 6, "a thin bar")
        XCTAssertEqual(bar.frame.midY, controller.view.bounds.midY, accuracy: 1, "across the middle of the tool")
        let views = controller.view.subviews
        XCTAssertGreaterThan(try XCTUnwrap(views.firstIndex(of: bar)), try XCTUnwrap(views.firstIndex(of: spinner)), "in front of the spinner")
        // a picture to look at
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        if let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tool-progress.png"))
        }

        controller.endProgressIndicator()
        controller.showProgress(nil)
        XCTAssertTrue(spinner.isHidden)
        XCTAssertTrue(bar.isHidden)
    }

    func testTheMCMCToolHasNoInspector() throws {
        try buildGTRGamma()
        mcmc.trees = [try Tree(newickString: "((A:1,B:1):1,C:1);")]
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = mcmc
        _ = controller.view
        controller.updateStateBadge()
        XCTAssertTrue(controller.inspectorButton.isHidden, "its samples are inspected on the Tree Set and Numbers tools")
        XCTAssertFalse(controller.hasContentsToInspect)

        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        treeSet.trees = mcmc.trees
        let treeSetController = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        treeSetController.tool = treeSet
        _ = treeSetController.view
        treeSetController.updateStateBadge()
        XCTAssertFalse(treeSetController.inspectorButton.isHidden)
    }

    /// The warning mark is at the top of a tool, in the middle, where neither the inlets nor the outlets cover it.
    func testTheWarningMarkIsClearOfTheInletsAndOutlets() throws {
        try buildGTRGamma()
        let alone = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(alone)
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = alone
        _ = controller.view
        controller.updateStateBadge()
        let badge = try XCTUnwrap(controller.stateBadge)
        XCTAssertFalse(badge.isHidden, "an MCMC Tool with no model is not ready")
        XCTAssertFalse(badge.frame.intersects(controller.inletsScrollView.frame), "\(badge.frame) \(controller.inletsScrollView.frame)")
        XCTAssertFalse(badge.frame.intersects(controller.outletsScrollView.frame), "\(badge.frame) \(controller.outletsScrollView.frame)")
        XCTAssertEqual(badge.frame.midX, controller.view.bounds.midX, accuracy: 1)
        XCTAssertEqual(badge.frame.maxY, controller.view.bounds.maxY - 1, accuracy: 1)
    }

    /// A button on a tool is highlighted while the pointer is over the button, not while it is elsewhere on the tool.
    func testToolButtonsHighlightOnlyUnderThePointer() throws {
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = readData
        _ = controller.view
        let enteredTool = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        controller.mouseEntered(with: enteredTool)
        XCTAssertEqual(controller.infoButton.buttonState, .idle, "the pointer is on the tool but not on the button")
        XCTAssertEqual(controller.inspectorButton.buttonState, .idle)

        controller.infoButton.updateTrackingAreas()
        XCTAssertEqual(controller.infoButton.trackingAreas.filter { $0.owner === controller.infoButton }.count, 1)
        XCTAssertEqual(controller.infoButton.trackingAreas.first?.rect, controller.infoButton.bounds, "the button tracks its own rectangle")
        controller.infoButton.buttonState = .highlighted
        controller.mouseExited(with: enteredTool)
        XCTAssertEqual(controller.infoButton.buttonState, .idle)
    }

    /// A vector constant is given its values by typing them into the Value field.
    func testTypingTheValuesOfAVectorConstantInItsEditor() throws {
        let vector = try XCTUnwrap(catalog.variables.first { $0.type == "RealPos" && $0.dimension == 1 })
        let node = ModelNode(name: vector.type, frameOnCanvas: frame, analysis: analysis, node: vector)
        node.nodeType = .constant
        node.parameterName = "alpha"
        model.nodes.append(node)

        func editor() throws -> ModelConstantController {
            let controller = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
            controller.modelNode = node
            _ = controller.view
            return controller
        }
        var controller = try editor()
        let field = try XCTUnwrap(controller.typedValueField, "the editor of a vector has a field for its values")
        XCTAssertFalse(controller.textFieldStack.isHidden)
        XCTAssertFalse(field.isHidden)
        XCTAssertEqual(field.placeholderString, "1, 1, 1, 1")
        XCTAssertTrue(field.toolTip?.contains("as long as the list") == true)
        XCTAssertEqual(controller.textFieldStack.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }.first, "Values")

        field.stringValue = "1, 1, 1, 1"
        XCTAssertTrue(controller.commitTypedValues())
        let bundle = try XCTUnwrap(node.constantValue as? TypeBundle)
        XCTAssertEqual(bundle.valueString, "[1.0, 1.0, 1.0, 1.0]")
        XCTAssertEqual(node.unresolvedProblems(in: model), [])

        // reopening the editor shows the values again
        controller = try editor()
        XCTAssertEqual(controller.typedValueField?.stringValue, "1.0, 1.0, 1.0, 1.0")

        // a scalar still has its single number
        let scalar = try constant("rate", "RealPos", 2)
        let scalarController = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
        scalarController.modelNode = scalar
        _ = scalarController.view
        XCTAssertNil(scalarController.typedValueField)
    }

    /// A constant of an integer type shows and accepts whole numbers only.
    func testIntegerConstantsHaveNoDecimals() throws {
        for type in ["Integer", "Natural", "IntegerPos"] {
            let formatter = ModelConstantController.formatter(forType: type)
            XCTAssertEqual(formatter.string(from: 4), "4", type)
            XCTAssertEqual(formatter.string(from: NSNumber(value: 4.0)), "4", type)
            XCTAssertEqual(formatter.number(from: "12")?.intValue, 12, type)
            var value: AnyObject?
            XCTAssertFalse(formatter.getObjectValue(&value, for: "4.5", errorDescription: nil), "\(type): 4.5 is refused")
        }
        var value: AnyObject?
        XCTAssertFalse(ModelConstantController.formatter(forType: "Natural").getObjectValue(&value, for: "-1", errorDescription: nil))
        XCTAssertTrue(ModelConstantController.formatter(forType: "Integer").getObjectValue(&value, for: "-1", errorDescription: nil))
        XCTAssertFalse(ModelConstantController.formatter(forType: "IntegerPos").getObjectValue(&value, for: "0", errorDescription: nil))

        // real numbers keep their decimals, within the range of their type
        let real = ModelConstantController.formatter(forType: "RealPos")
        XCTAssertEqual(real.string(from: 10), "10.00")
        XCTAssertEqual(real.string(from: NSNumber(value: 0.125)), "0.125")
        XCTAssertFalse(real.getObjectValue(&value, for: "-0.5", errorDescription: nil))
        XCTAssertFalse(ModelConstantController.formatter(forType: "Probability").getObjectValue(&value, for: "1.5", errorDescription: nil))
        XCTAssertTrue(ModelConstantController.formatter(forType: "Real").getObjectValue(&value, for: "-0.5", errorDescription: nil))

        // the editor of an integer constant uses it
        let numCats = try constant("num_cats", "Integer", 4)
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
        controller.modelNode = numCats
        _ = controller.view
        XCTAssertEqual(controller.valueTextField.stringValue, "4")
        XCTAssertEqual((controller.valueTextField.formatter as? NumberFormatter)?.allowsFloats, false)
    }

    /// When RevBayes cannot build the model, the run says what RevBayes reported and where.
    func testAModelTakesTheDataOfEveryReadDataToolConnectedToIt() throws {
        // a second gene, read by a Read Data tool of its own
        let secondFile = directory.appendingPathComponent("second.nex")
        try MCMCToolTests.alignment.write(to: secondFile, atomically: true, encoding: .utf8)
        let other = ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        other.alignedDataMatrices = try other.readMatrixDataTask(secondFile)
        analysis.tools.append(other)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: other, type: .alignedData)))
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["primates", "second"], "the data of both, in the order they were connected")
        // reading a file again in one of them leaves the other's data with the model
        readData.propagateData()
        XCTAssertEqual(model.dataMatrices.count, 2)
        // taking one away leaves the other's
        XCTAssertEqual(model.alignedDataComingIn(without: other).map { $0.matrixName }, ["primates"])
    }

    func testAStartingTreeThatCouldNotBeDrawnIsExplained() {
        let output = """
           Successfully read file
           Error:\tAfter 100000 attempts a character-dependent birth death tree could not be simulated. Try changing minNumLineages or maxNumLineages.
           The statement that failed: timetree ~ dnCDBDP(rootAge=root, lambda=speciation, mu=extinction)

        """
        let report = MCMC.errorReport(in: output)
        XCTAssertTrue(report.hasPrefix("Error: After 100000 attempts"), report)
        XCTAssertTrue(report.contains("Running the analysis again usually works."), report)
        // any other error is reported as RevBayes gave it
        XCTAssertFalse(MCMC.errorReport(in: "   Error:\tNo function named 'dnNone'\n").contains("again"))
    }

    func testAFailedRunSaysWhatRevBayesReported() throws {
        try buildGTRGamma()
        // no rate categories: RevBayes cannot discretize the gamma distribution
        try XCTUnwrap(model.nodes.first { $0.parameterName == "num_cats" }).constantValue = 0
        mcmc.generations = 10
        mcmc.burnin = 0

        let finished = expectation(description: "the run fails")
        var message = ""
        mcmc.run { outcome in
            if case .failed(let text) = outcome { message = text }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 60)
        XCTAssertTrue(message.hasPrefix("RevBayes could not set up the analysis."), message)
        XCTAssertTrue(message.contains("Error:"), "RevBayes' own message is passed on: \(message)")
        // RevBayes works the rates out only when they are first needed, so it is the statement that uses them that fails
        XCTAssertTrue(message.contains("The statement that failed: seq ~ dnPhyloCTMC(tree=psi, Q=Q, siteRates=site_rates, type=\"DNA\")"), message)
        XCTAssertTrue(mcmc.log.contains("The statement that failed"), "and it is in the log of the tool")
        XCTAssertFalse(mcmc.isRunning)
    }

    /// Discarding the changes made in a node's editor puts the node back as it was.
    func testCancelingANodeEditorKeepsItsValues() throws {
        let rate = try constant("rate", "RealPos", 10)
        let editor = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
        editor.modelNode = rate
        _ = editor.view
        editor.rememberValues()
        rate.constantValue = 3.5            // edited in the field
        rate.parameterName = "renamed"
        editor.restoreRememberedValues()    // Cancel, then Discard
        XCTAssertEqual(rate.constantValue as? Double, 10, "the value it had, not 0")
        XCTAssertEqual(rate.parameterName, "rate")

        try buildGTRGamma()
        let alpha = try XCTUnwrap(model.nodes.first { $0.parameterName == "alpha" })
        let variableEditor = try XCTUnwrap(NSStoryboard.loadVC(.variableController) as? ModelStochasticVariableController)
        variableEditor.modelNode = alpha
        _ = variableEditor.view
        variableEditor.rememberValues()
        alpha.distribution = nil
        alpha.distributionParameters = []
        variableEditor.restoreRememberedValues()
        XCTAssertEqual(alpha.distribution?.revName, "dnExponential")
        XCTAssertTrue(alpha.distributionParameters.first is ModelNode)
    }

    // MARK: - Done, or Discard and Save, in the editors of the model

    /// The titles of the buttons an editor offers.
    func buttons(_ tracker: EditorChangeTracker) -> [String] {
        tracker.refresh()
        return [tracker.discardButton, tracker.saveButton].compactMap { $0 }.filter { !$0.isHidden }.map { $0.title }
    }

    func testAConstantEditorOffersDoneUntilSomethingChanges() throws {
        let rate = try constant("rate", "RealPos", 10)
        let editor = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
        editor.modelNode = rate
        _ = editor.view
        editor.viewWillAppear()
        let tracker = editor.changeTracker
        XCTAssertNotNil(tracker.saveButton)
        XCTAssertNotNil(tracker.discardButton)
        XCTAssertEqual(buttons(tracker), ["Done"], "nothing has been changed")
        XCTAssertFalse(editor.hasChanges)

        // the value is changed: now there is something to save or discard
        rate.constantValue = 3.5
        XCTAssertTrue(editor.hasChanges)
        XCTAssertEqual(buttons(tracker), ["Discard", "Save"])

        // changed back: nothing to save after all
        rate.constantValue = 10.0
        XCTAssertEqual(buttons(tracker), ["Done"])

        // the name counts too, and Discard puts both back
        rate.constantValue = 2.0
        rate.parameterName = "speed"
        XCTAssertEqual(buttons(tracker), ["Discard", "Save"])
        tracker.discard(nil)
        XCTAssertEqual(rate.constantValue as? Double, 10)
        XCTAssertEqual(rate.parameterName, "rate")
    }

    func testAVectorConstantEditorTracksTheTypedValues() throws {
        let vector = try XCTUnwrap(catalog.variables.first { $0.type == "RealPos" && $0.dimension == 1 })
        let node = ModelNode(name: vector.type, frameOnCanvas: frame, analysis: analysis, node: vector)
        node.nodeType = .constant
        node.parameterName = "alpha"
        node.constantValue = try ModelConstantController.parseTypedConstant("1, 1", type: "RealPos", dimension: 1)
        model.nodes.append(node)
        let editor = try XCTUnwrap(NSStoryboard.loadVC(.constantController) as? ModelConstantController)
        editor.modelNode = node
        _ = editor.view
        editor.viewWillAppear()
        XCTAssertEqual(buttons(editor.changeTracker), ["Done"])

        editor.typedValueField?.stringValue = "1, 1, 1, 1"
        XCTAssertEqual(buttons(editor.changeTracker), ["Discard", "Save"], "typed values are a change before they are saved")
        editor.typedValueField?.stringValue = "1.0, 1.0"
        XCTAssertEqual(buttons(editor.changeTracker), ["Done"], "the same values as before are not")

        // Save puts the typed values on the node; values that cannot be read keep the editor open
        editor.typedValueField?.stringValue = "2, 3"
        XCTAssertTrue(editor.applyPendingChanges())
        XCTAssertEqual((node.constantValue as? TypeBundle)?.valueString, "[2.0, 3.0]")
    }

    func testAVariableEditorTracksTheMenus() throws {
        try buildGTRGamma()
        let alpha = try XCTUnwrap(model.nodes.first { $0.parameterName == "alpha" })
        let rateNode = try XCTUnwrap(model.nodes.first { $0.parameterName == "alpha_rate" })

        final class Lists: ModelVariableControllerDelegate {
            func getDistributionsForParameter(_ modelNode: ModelNode) -> [Distribution] {
                return RevBayesCatalog.shared.distributions.filter { $0.canDefine(modelNode.node) }
            }
            func getFunctionsForParameter(_ modelNode: ModelNode) -> [Distribution] { return [] }
        }
        let lists = Lists()
        let editor = try XCTUnwrap(NSStoryboard.loadVC(.variableController) as? ModelStochasticVariableController)
        editor.modelNode = alpha
        editor.delegate = lists
        _ = editor.view
        editor.viewWillAppear()
        let tracker = editor.changeTracker
        XCTAssertEqual(buttons(tracker), ["Done"], "the editor opens showing what the node has")

        // another distribution is chosen in the menu, but not saved
        let gamma = try XCTUnwrap(editor.distributionPopup.itemTitles.first { $0 == "dnGamma" })
        editor.distributionPopup.selectItem(withTitle: gamma)
        XCTAssertEqual(buttons(tracker), ["Discard", "Save"])
        XCTAssertEqual(alpha.distribution?.revName, "dnExponential", "the node is unchanged until Save")

        // back to the one it has
        editor.distributionPopup.selectItem(withTitle: try XCTUnwrap(alpha.distribution?.name))
        XCTAssertEqual(buttons(tracker), ["Done"])

        // Discard after a change leaves the node as it was
        editor.distributionPopup.selectItem(withTitle: gamma)
        tracker.discard(nil)
        XCTAssertEqual(alpha.distribution?.revName, "dnExponential")
        XCTAssertTrue(alpha.distributionParameters.first as? ModelNode === rateNode)
    }

    /// A plate over the taxa, the characters or the alignments has as many passes as the data
    /// has now, in the script and in what the plate says of itself.
    func testAPlateOverTheDataTakesItsSizeFromTheData() throws {
        let matrix = try XCTUnwrap(model.alignedDataMatrices.first)
        let value = try constant("x", "RealPos", 1)
        let plate = Plate(frameOnCanvas: frame, analysis: analysis, index: "i")
        plate.upperRange = 3        // (what was there before the kind of range was chosen)
        plate.addEmbeddedNode(value)
        model.plates.append(plate)
        func loops() throws -> String { return try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text }
        XCTAssertTrue(try loops().contains("for (i in 1:3) {"))

        plate.rangeType = Plate.IteratorRange.numberTaxa.rawValue
        XCTAssertEqual(plate.sizeFromData(model.dataMatrices), 5)
        XCTAssertTrue(try loops().contains("for (i in 1:5) {"))
        plate.rangeType = Plate.IteratorRange.numberChar.rawValue
        XCTAssertEqual(plate.sizeFromData(model.dataMatrices), 40)
        XCTAssertTrue(try loops().contains("for (i in 1:40) {"))
        plate.rangeType = Plate.IteratorRange.numberMatrices.rawValue
        XCTAssertTrue(try loops().contains("for (i in 1:1) {"))
        XCTAssertEqual(plate.upperRange, 3, "the script does not wait for the plate to be told")

        // the plate is told when its editor sets the kind, and it then shows and prints that number
        plate.followData(model.dataMatrices)
        XCTAssertEqual(plate.upperRange, 1)
        plate.rangeType = Plate.IteratorRange.numberChar.rawValue
        plate.followData(model.dataMatrices)
        XCTAssertEqual(plate.upperRange, 40)
        XCTAssertTrue(ModelPrintGraph.label(of: plate).contains("40"), ModelPrintGraph.label(of: plate))

        // two alignments: there are two of them, and the characters of neither are meant
        XCTAssertEqual(plate.sizeFromData([matrix, matrix]), nil)
        plate.rangeType = Plate.IteratorRange.numberMatrices.rawValue
        XCTAssertEqual(plate.sizeFromData([matrix, matrix]), 2)
        plate.followData([matrix, matrix])
        XCTAssertEqual(plate.upperRange, 2)
        // a plate of a number that is typed is left
        plate.rangeType = Plate.IteratorRange.number.rawValue
        plate.upperRange = 7
        plate.followData(model.dataMatrices)
        XCTAssertEqual(plate.upperRange, 7)
        XCTAssertFalse(plate.takesSizeFromData)
    }

    /// A data variable on a plate over the alignments is observed to be the alignment of each
    /// pass, not the same one every time.
    func testAVariableOnAPlateOverTheAlignmentsIsObservedToBeEachOfThem() throws {
        try buildGTRGamma()
        let seq = try XCTUnwrap(model.nodes.first { $0.observedValue != nil && ($0.observedValue as? TypeBundle)?.value is DataMatrix })
        func text() throws -> String { return try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text }
        let one = try text()
        XCTAssertTrue(one.contains(".clamp(data_1)"), one)

        // a second alignment, and the variable on a plate over the two
        let second = directory.appendingPathComponent("second.nex")
        try MCMCToolTests.alignment.write(to: second, atomically: true, encoding: .utf8)
        readData.alignedDataMatrices += try readData.readMatrixDataTask(second)
        readData.propagateData()
        XCTAssertEqual(model.dataMatrices.count, 2)
        let plate = Plate(frameOnCanvas: frame, analysis: analysis, index: "k")
        plate.addEmbeddedNode(seq)
        model.plates.append(plate)
        plate.rangeType = Plate.IteratorRange.numberMatrices.rawValue
        let two = try text()
        XCTAssertTrue(two.contains("data_parts[1] <- data_1"), two)
        XCTAssertTrue(two.contains("data_parts[2] <- data_2"), two)
        XCTAssertTrue(two.contains("for (k in 1:2) {"), two)
        XCTAssertTrue(two.contains(".clamp(data_parts[k])"), two)
        XCTAssertFalse(two.contains(".clamp(data_1)"), two)

        // a plate of a number that is typed is as it was: the alignment the variable was given
        plate.rangeType = Plate.IteratorRange.number.rawValue
        plate.upperRange = 2
        XCTAssertTrue(try text().contains(".clamp(data_1)"))
    }

    func testAPlateEditorDiscardsItsChanges() throws {
        let plate = Plate(frameOnCanvas: frame, analysis: analysis, index: "i")
        plate.upperRange = 4
        model.plates.append(plate)
        let editor = try XCTUnwrap(NSStoryboard.loadVC(.plateController) as? ModelPlateController)
        editor.loop = plate
        _ = editor.view
        editor.viewWillAppear()
        let tracker = editor.changeTracker
        XCTAssertNotNil(tracker.discardButton, "the editor's Cancel button is found although it only closed the window")
        XCTAssertEqual(buttons(tracker), ["Done"])

        plate.upperRange = 6        // as the Value field does
        XCTAssertEqual(buttons(tracker), ["Discard", "Save"])
        plate.upperRange = 4
        XCTAssertEqual(buttons(tracker), ["Done"])

        plate.upperRange = 9
        plate.index = "k"
        tracker.discard(nil)
        XCTAssertEqual(plate.upperRange, 4, "Discard puts the plate back; it used to keep the changes")
        XCTAssertEqual(plate.index, "i")
    }

    // MARK: The Alignment Summary Tool

    func testTheCredibleSetOfAlignments() throws {
        // Two taxa: A has the residues a and c, B has g. Four ways to write three alignments:
        // "ac-" over "--g" and "a-c" over "-g-" say the same (no residue of A is homologous to g).
        let x1 = "ac-\t--g", x2 = "a-c\t-g-", y = "ac\tg-", z = "ac\t-g"
        let order = [z, z, x1, x2, y, y, y, y, x1, z]
        let text = "Iteration\tA\tB\n" + order.enumerated().map { "\(($0.offset + 1) * 10)\t\($0.element)" }.joined(separator: "\n") + "\n"
        let record = SampledAlignments(name: "word[1]", label: "word_1", runs: [text])

        // the standard order of the columns
        let samples = record.samples()
        XCTAssertEqual(samples.count, 10)
        let first = AlignmentSummary.standard(samples[2]), second = AlignmentSummary.standard(samples[3])
        XCTAssertEqual(first.columns, [[0, -1], [1, -1], [-1, 0]])
        XCTAssertEqual(second.columns, first.columns, "the same statements of homology, written in another order")
        XCTAssertEqual(second.rows, [["a", "c", "-"], ["-", "-", "g"]])
        XCTAssertEqual(AlignmentSummary.standard(samples[4]).columns, [[0, 0], [1, -1]])
        XCTAssertEqual(AlignmentSummary.standard(samples[0]).columns, [[0, -1], [1, 0]])
        // a column that must wait: the residue of B before it has not been written
        let waits = SampledAlignments.Sample(run: 1, iteration: 1, taxa: ["A", "B"], rows: [["-", "a", "c"], ["g", "t", "-"]])
        XCTAssertEqual(AlignmentSummary.standard(waits).columns, [[-1, 0], [0, 1], [1, -1]])
        // a column without a residue is left out
        let empty = SampledAlignments.Sample(run: 1, iteration: 1, taxa: ["A", "B"], rows: [["a", "-", "c"], ["g", "-", "-"]])
        XCTAssertEqual(AlignmentSummary.standard(empty).rows, [["a", "c"], ["g", "-"]])

        // the size of the set
        XCTAssertEqual(AlignmentSummary.setSize(counts: [4, 3, 1], total: 8, level: 0.95), 3)
        XCTAssertEqual(AlignmentSummary.setSize(counts: [4, 3, 1], total: 8, level: 0.875), 2, "the level itself is enough")
        XCTAssertEqual(AlignmentSummary.setSize(counts: [4, 3, 1], total: 8, level: 0.5), 1)
        XCTAssertEqual(AlignmentSummary.setSize(counts: [4, 3, 1], total: 8, level: 1.0), 3)
        XCTAssertEqual(AlignmentSummary.setSize(counts: [], total: 0, level: 0.95), 0)

        // the summary: the first two samples of the ten are burn-in
        let summary = AlignmentSummary(of: record, burninFraction: 0.2, level: 0.85)
        XCTAssertEqual(summary.burnin, 2)
        XCTAssertEqual(summary.used, 8)
        XCTAssertEqual(summary.entries.map { $0.count }, [4, 3, 1])
        XCTAssertEqual(summary.entries.map { $0.probability }, [0.5, 0.375, 0.125])
        XCTAssertEqual(summary.entries.map { $0.cumulative }, [0.5, 0.875, 1.0])
        XCTAssertEqual(summary.entries.map { $0.inSet }, [true, true, false])
        XCTAssertEqual(summary.setSize, 2)
        XCTAssertEqual(summary.entries[0].sample.rows, [["a", "c"], ["g", "-"]])
        XCTAssertEqual(summary.entries[1].sample.rows, [["a", "c", "-"], ["-", "-", "g"]])
        XCTAssertEqual(AlignmentSummary(of: record, burninFraction: 0.2, level: 0.95).setSize, 3)

        // how certain an alignment is. The most probable (a with g) has 4 of the 8 samples; a has no
        // partner in 3 more of them and c has none in 7 of the 8.
        let certain = summary.certainty(of: 0)
        XCTAssertEqual(certain.residues, [[0.5, 0.875], [0.5]])
        XCTAssertEqual(certain.columns, [0.5, 0.875])
        XCTAssertEqual(certain.mean, 0.625)
        // the second (no residue of A with g): a is alone in 4 samples, c in 7, g in 3
        XCTAssertEqual(summary.certainty(of: 1).residues, [[0.5, 0.875], [0.375]])
        XCTAssertEqual(summary.certainty(of: 1).columns, [0.5, 0.875, 0.375])
        XCTAssertEqual(summary.certainty(of: 2).residues, [[0.5, 0.125], [0.125]])
        XCTAssertEqual(summary.certainty(of: 2).columns, [0.5, 0.125])
        XCTAssertEqual(summary.certainty(of: 7), AlignmentSummary.Certainty())
        // three taxa: a residue is judged against each of the other two
        let three = SampledAlignments(name: "w", label: "", runs: ["Iteration\tA\tB\tC\n10\ta\tg\tt\n20\ta\tg\tt\n30\ta-\tg-\t-t\n40\ta-\t-g\t-t\n"])
        let ofThree = AlignmentSummary(of: three, burninFraction: 0, level: 0.95)
        XCTAssertEqual(ofThree.entries.map { $0.count }, [2, 1, 1])
        XCTAssertEqual(ofThree.certainty(of: 0).residues, [[0.625], [0.75], [0.625]], "a: with g in 3 of 4 samples and with t in 2 of 4")
        XCTAssertEqual(ofThree.certainty(of: 0).columns, [0.5])
        XCTAssertEqual(AlignmentSummary.color(ofCertainty: 3), AlignmentSummary.color(ofCertainty: 1), "a number out of bounds is taken as the bound")
        // the scale goes from dark to light, and the text on it can be read
        XCTAssertEqual(AlignmentSummary.color(ofCertainty: 0), NSColor(srgbRed: 0.267, green: 0.005, blue: 0.329, alpha: 1))
        XCTAssertEqual(AlignmentSummary.color(ofCertainty: 1), NSColor(srgbRed: 0.993, green: 0.906, blue: 0.144, alpha: 1))
        XCTAssertEqual(AlignmentSummary.textColor(onCertainty: 0.1), .white)
        XCTAssertEqual(AlignmentSummary.textColor(onCertainty: 0.9), .black)

        // the distance between two alignments: the statements of homology on which they differ
        let (ofY, ofX, ofZ) = (summary.entries[0].columns, summary.entries[1].columns, summary.entries[2].columns)
        XCTAssertEqual(AlignmentSummary.distance(ofY, ofY, taxa: 2), 0)
        XCTAssertEqual(AlignmentSummary.distance(ofY, ofX, taxa: 2), 2, "a and g are homologous in one and not in the other")
        XCTAssertEqual(AlignmentSummary.distance(ofX, ofY, taxa: 2), 2)
        XCTAssertEqual(AlignmentSummary.distance(ofY, ofZ, taxa: 2), 3)
        XCTAssertEqual(AlignmentSummary.distance(ofX, ofZ, taxa: 2), 2)
        XCTAssertLessThanOrEqual(AlignmentSummary.distance(ofY, ofZ, taxa: 2), AlignmentSummary.distance(ofY, ofX, taxa: 2) + AlignmentSummary.distance(ofX, ofZ, taxa: 2))
        // the mean alignment: the one with the smallest mean distance to the 8 samples
        XCTAssertEqual(summary.statements, 3)
        XCTAssertEqual(summary.entries.map { $0.distance }, [1.125, 1.25, 2.25], "(3 x 2 + 1 x 3) / 8, (4 x 2 + 1 x 2) / 8, (4 x 3 + 3 x 2) / 8")
        XCTAssertEqual(summary.meanIndex, 0)
        XCTAssertEqual(summary.meanDistance, 1.125)
        XCTAssertEqual(summary.meanCandidates, 3)
        // (the mean distance is the part of the statements the samples make otherwise)
        XCTAssertEqual(summary.entries[0].distance, 3 * (1 - (certain.mean ?? 0)))
        // without the burn-in the third alignment is the mean, although the first is the most probable
        // (the second and the third have three samples each; the second was sampled first)
        let whole = AlignmentSummary(of: record, burninFraction: 0.0, level: 0.95)
        XCTAssertEqual(whole.entries.map { $0.distance }, [1.5, 1.8, 1.4])
        XCTAssertEqual(whole.meanIndex, 2)
        // with very many alignments only the most probable are looked at
        let most = AlignmentSummary.mostCompared
        AlignmentSummary.mostCompared = 12
        let few = AlignmentSummary(of: record, burninFraction: 0.0, level: 0.95)
        AlignmentSummary.mostCompared = most
        XCTAssertEqual(few.meanCandidates, 1)
        XCTAssertEqual(few.entries.map { $0.distance }, [1.5, nil, nil])
        XCTAssertEqual(few.meanIndex, 0)
        // without a burn-in the alignment z has two samples more
        XCTAssertEqual(AlignmentSummary(of: record, burninFraction: 0.0, level: 0.95).entries.map { $0.count }, [4, 3, 3])
        // two runs: the burn-in is taken from each
        let two = AlignmentSummary(of: SampledAlignments(name: "w", label: "", runs: [text, text]), burninFraction: 0.2, level: 0.95)
        XCTAssertEqual(two.used, 16)
        XCTAssertEqual(two.entries.map { $0.count }, [8, 6, 2])
        let none = AlignmentSummary(of: SampledAlignments(name: "w", label: "", runs: []), burninFraction: 0.1, level: 0.95)
        XCTAssertEqual(none.used, 0)
        XCTAssertTrue(none.entries.isEmpty)
        XCTAssertNil(none.meanIndex)
        XCTAssertNil(none.meanDistance)

        // the tools
        let analysis = Analysis(name: "summary")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let set = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        let tool = AlignmentSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [set, tool]
        XCTAssertEqual(tool.descriptiveName, "Alignment Summary Tool")
        XCTAssertEqual(tool.inlets.map { $0.type }, [.alignmentSummary])
        XCTAssertEqual(set.outlets.map { $0.type }, [.alignmentSummary])
        XCTAssertEqual(Connector.mark(of: .alignmentSummary), "green square")
        XCTAssertNotNil(NSImage(named: ToolType.alignmentsetsummary.rawValue), "the tool has a picture")
        XCTAssertNil(tool.source)
        XCTAssertFalse(tool.hasAlignments)
        XCTAssertEqual(tool.unresolvedReasons, ["No Alignment Set Tool is connected to its inlet."])
        XCTAssertEqual(tool.level, 0.95)
        XCTAssertEqual(AlignmentSetSummary.level(typed: " 90 % "), 0.9)
        XCTAssertEqual(AlignmentSetSummary.level(typed: "20"), 0.5)
        XCTAssertEqual(AlignmentSetSummary.level(typed: "250"), 1.0)
        XCTAssertNil(AlignmentSetSummary.level(typed: "many"))

        AlignmentSetSummaryWindowController.summarizesInBackground = false
        defer { AlignmentSetSummaryWindowController.summarizesInBackground = true }
        let window = AlignmentSetSummaryWindowController(tool: tool)
        XCTAssertEqual(window.statusLabel.stringValue, "No Alignment Set Tool is connected to the tool.")
        XCTAssertEqual(window.numberOfRows(in: window.variablesTable), 0)
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: set, type: .alignmentSummary)))
        XCTAssertTrue(tool.source === set)
        XCTAssertEqual(tool.unresolvedReasons, [])
        set.burninFraction = 0.2
        XCTAssertEqual(window.statusLabel.stringValue, "The Alignment Set Tool holds no alignments.")
        let other = SampledAlignments(name: "word[2]", label: "word_2", runs: ["Iteration\tA\tB\n" + (1...10).map { "\($0 * 10)\t\(y)" }.joined(separator: "\n") + "\n"])
        set.take(alignments: [record, other])
        XCTAssertTrue(tool.hasAlignments)

        // the window: a row for each variable, and the alignments of the first
        XCTAssertEqual(window.summaries.count, 2)
        func row(_ table: NSTableView, _ row: Int) -> [String] {
            return table.tableColumns.map { window.text(in: table, column: $0.identifier.rawValue, row: row) }
        }
        XCTAssertEqual(row(window.variablesTable, 0), ["word_1 (word[1])", "8", "3", "3", "0.500", "1", "1.125"])
        XCTAssertEqual(row(window.variablesTable, 1), ["word_2 (word[2])", "8", "1", "1", "1.000", "1", "0.000"])
        XCTAssertEqual(window.numberOfRows(in: window.alignmentsTable), 3)
        XCTAssertEqual(row(window.alignmentsTable, 0), ["1", "4", "0.500", "0.500", "Yes", "1.125", "Yes"])
        XCTAssertEqual(row(window.alignmentsTable, 2), ["3", "1", "0.125", "1.000", "Yes", "2.250", "No"])
        XCTAssertEqual(window.alignmentLabel.stringValue, "word_1 (word[1]), alignment 1 of 3: 4 of 8 samples (probability 0.500), in the credible set, the mean alignment. Mean certainty of its residues: 0.625")
        XCTAssertEqual(window.textView.string, summary.entries[0].sample.text + "\nProbability of each column:\n1  0.500\n2  0.875\n")
        XCTAssertEqual(window.certainty, summary.certainty(of: 0))
        XCTAssertFalse(window.legendLabel.isHidden)
        // (the residue a of A is on the color of 0.5, the gap of B on none)
        let shown = try XCTUnwrap(window.textView.textStorage)
        let place = (shown.string as NSString).range(of: "A   a").location + 4
        XCTAssertEqual(shown.attribute(.backgroundColor, at: place, effectiveRange: nil) as? NSColor, AlignmentSummary.color(ofCertainty: 0.5))
        XCTAssertNil(shown.attribute(.backgroundColor, at: (shown.string as NSString).range(of: "g -").location + 2, effectiveRange: nil))
        XCTAssertEqual(window.statusLabel.stringValue, "Burn-in: 20% of each run, set in the Alignment Set Tool.")

        // a smaller set
        window.set(level: "85")
        XCTAssertEqual(tool.level, 0.85)
        XCTAssertEqual(window.levelField.stringValue, "85")
        XCTAssertEqual(row(window.variablesTable, 0), ["word_1 (word[1])", "8", "3", "2", "0.500", "1", "1.125"])
        XCTAssertEqual(row(window.alignmentsTable, 2), ["3", "1", "0.125", "1.000", "No", "2.250", "No"])
        window.choose(alignment: 1)
        XCTAssertTrue(window.textView.string.hasPrefix(summary.entries[1].sample.text), window.textView.string)
        XCTAssertTrue(window.alignmentLabel.stringValue.contains("3 of 8 samples (probability 0.375), in the credible set"), window.alignmentLabel.stringValue)
        window.set(level: "many")
        XCTAssertEqual(tool.level, 0.85, "what is not a number leaves the level as it was")

        // the other variable; the burn-in of the Alignment Set Tool is followed
        window.choose(variable: 1)
        XCTAssertEqual(window.numberOfRows(in: window.alignmentsTable), 1)
        XCTAssertEqual(row(window.alignmentsTable, 0), ["1", "8", "1.000", "1.000", "Yes", "0.000", "Yes"])
        set.burninFraction = 0.0
        XCTAssertEqual(row(window.variablesTable, 0), ["word_1 (word[1])", "10", "3", "3", "0.400", "3", "1.400"], "nine of the ten samples are needed for 85%; the mean alignment is the third")
        XCTAssertEqual(window.chosen?.name, "word[2]", "the variable that was chosen stays chosen")

        // a document keeps the level, and an Alignment Set of an older document gets its outlet
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let kept = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let keptTool = try XCTUnwrap(kept.tools.compactMap { $0 as? AlignmentSetSummary }.first)
        XCTAssertEqual(keptTool.level, 0.85)
        XCTAssertTrue(keptTool.source === kept.tools.compactMap { $0 as? AlignmentSet }.first)
        XCTAssertEqual(keptTool.summaries().map { $0.setSize }, [3, 1])
    }
}

extension ModelNode {
    /// The problems the Rev generator finds with this node alone.
    func unresolvedProblems(in model: Model) -> [String] {
        return model.unresolvedReasons.filter { $0.contains(self.descriptiveName) }
    }
}
