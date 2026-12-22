//
//  RevImportTests.swift
//  macguiTests
//
//  Reading a Rev script into the graph of the Model Tool, and writing the
//  graph out as a Rev script.
//

import XCTest
@testable import macgui

class RevImportTests: XCTestCase {

    var analysis: Analysis!
    var model: Model!
    var matrix: DataMatrix!
    var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rev-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dataFile = directory.appendingPathComponent("primates.nex")
        try MCMCToolTests.alignment.write(to: dataFile, atomically: true, encoding: .utf8)
        analysis = Analysis(name: "Rev import")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        matrix = try XCTUnwrap(try readData.readMatrixDataTask(dataFile).first)
        model = Model(frameOnCanvas: frame, analysis: analysis)
        model.alignedDataMatrices = [matrix]
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func node(_ name: String) throws -> ModelNode {
        return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
    }

    func parents(_ name: String) throws -> Set<String> {
        return Set(try node(name).distributionParameters.compactMap { ($0 as? ModelNode)?.parameterName })
    }

    // MARK: - Copy and paste of a whole model

    func libraryScript(_ name: String) throws -> String {
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "ModelLibrary", withExtension: nil))
        return try String(contentsOf: folder.appendingPathComponent(name + ".Rev"), encoding: .utf8)
    }

    func script(of model: Model) throws -> [String] {
        return try ModelRevGenerator(model: model, dataDirectory: directory).generate().lines
    }

    /// A model that is copied whole and pasted into an empty Model Tool with the same data is
    /// the same model: it is written as the same script. Pasted a second time, every variable
    /// has a name of its own, in the text kept with the variables too.
    func testAModelCopiedWholeIsWrittenAsTheSameScript() throws {
        for name in ["GTR_Gamma_Inv", "HKY", "Partition_Uniform", "RelaxedClock_UCLN"] {
            let original = Model(frameOnCanvas: model.frameOnCanvas, analysis: analysis)
            original.alignedDataMatrices = [matrix]
            let read = original.readRev(try libraryScript(name))
            XCTAssertFalse(original.nodes.isEmpty, "\(name): \(read.notesText)")
            let data = try XCTUnwrap(ModelClipboard.archive(nodes: original.nodes, plates: original.plates, of: original), name)

            let copy = Model(frameOnCanvas: model.frameOnCanvas, analysis: analysis)
            copy.alignedDataMatrices = [matrix]
            let pasted = ModelClipboard.paste(data, into: copy)
            XCTAssertEqual(pasted.nodes.count, original.nodes.count, name)
            XCTAssertEqual(copy.plates.count, original.plates.count, name)
            XCTAssertEqual(copy.edges.count, original.edges.count, name)
            XCTAssertEqual(copy.nodes.map { $0.parameterName ?? "" }, original.nodes.map { $0.parameterName ?? "" }, name)
            XCTAssertFalse(copy.nodes.contains { node in original.nodes.contains { $0 === node } }, name)
            let variables = { (lines: [String]) in lines.filter { !$0.contains("moves.append") && !$0.hasPrefix("#") } }
            XCTAssertEqual(variables(try script(of: copy)), variables(try script(of: original)), name)

            ModelClipboard.paste(data, into: copy)
            let names = copy.nodes.compactMap { $0.parameterName }
            XCTAssertEqual(names.count, 2 * original.nodes.count, name)
            XCTAssertEqual(Set(names).count, names.count, "\(name): every variable has a name of its own")
            XCTAssertEqual(copy.edges.count, 2 * original.edges.count, name)
            XCTAssertEqual(Set(copy.plates.map { $0.index }).count, copy.plates.count, "\(name): and every plate an index of its own")
            XCTAssertNoThrow(try script(of: copy), name)
        }
    }

    /// The substitution model of one Model Tool is pasted into the model of another: the
    /// variables are added beside those that are there, each with a name of its own.
    func testASubstitutionModelIsPastedIntoTheFossilizedBirthDeathModel() throws {
        let gtr = Model(frameOnCanvas: model.frameOnCanvas, analysis: analysis)
        gtr.alignedDataMatrices = [matrix]
        _ = gtr.readRev(try libraryScript("GTR_Gamma"))
        _ = model.readRev(try libraryScript("FossilizedBirthDeath"))
        let before = model.nodes.count, edgesBefore = model.edges.count
        XCTAssertGreaterThan(before, 5)

        let part = gtr.nodes.filter { ["er", "pi", "Q", "alpha"].contains($0.parameterName ?? "") }
        XCTAssertEqual(part.count, 4, gtr.nodes.compactMap { $0.parameterName }.joined(separator: " "))
        let pasted = ModelClipboard.paste(try XCTUnwrap(ModelClipboard.archive(nodes: part, plates: [], of: gtr)), into: model)
        XCTAssertEqual(model.nodes.count, before + 4)
        let names = model.nodes.compactMap { $0.parameterName }
        XCTAssertEqual(Set(names).count, names.count, "every variable has a name of its own")
        let q = try XCTUnwrap(pasted.nodes.first { ($0.parameterName ?? "").hasPrefix("Q") })
        XCTAssertEqual(Set(q.distributionParameters.compactMap { $0 as? ModelNode }.map { node in pasted.nodes.contains { $0 === node } }), [true],
                       "the matrix of rates is made from the pasted rates and frequencies")
        XCTAssertEqual(model.edges.count, edgesBefore + 2)
        XCTAssertTrue(pasted.nodes.allSatisfy { $0.analysis === analysis })
    }

    // MARK: - The TensorPhylo plugin

    func testTheTensorPhyloPluginIsLoadedForADistributionThatNeedsIt() throws {
        // the lines that need the plugin
        XCTAssertTrue(ModelRevGenerator.usesTensorPhylo(["rate ~ dnExponential(1)", "timetree ~ dnGLHBDSP(rootAge=10, lambda=l)"]))
        XCTAssertTrue(ModelRevGenerator.usesTensorPhylo(["psi ~ dnGeneralizedLineageHeterogeneousBirthDeathProcess(originAge=10)"]))
        XCTAssertFalse(ModelRevGenerator.usesTensorPhylo(["timetree ~ dnCDBDP(rootAge=10)", "x <- my_dnGLHBDSP(1)", "# dnGLHBDSP is in the plugin"]))

        // the plugin comes with the application, for Apple Silicon and for Intel
        let folder = try XCTUnwrap(ModelRevGenerator.tensorPhyloFolder, "the plugin is not in the application")
        let library = folder.appendingPathComponent(ModelRevGenerator.tensorPhyloFileName)
        XCTAssertTrue(library.path.contains(".app/Contents/Frameworks/"), library.path)
        let load = "loadPlugin(\"TensorPhylo\", \"\(folder.path)\")"
        XCTAssertEqual(ModelRevGenerator.tensorPhyloLines.last, load)
        let start = try Data(contentsOf: library).prefix(8)
        XCTAssertEqual(Array(start.prefix(4)), [0xCA, 0xFE, 0xBA, 0xBE], "a universal library")
        XCTAssertEqual(start[start.startIndex + 7], 2, "of two architectures")

        // RevBayes loads it, and again later in the same session
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        for _ in 1...2 {
            _ = bridge.takeOutput()
            bridge.sendParser("clear()")
            bridge.sendParser(load)
            let said = bridge.takeOutput() ?? ""
            XCTAssertFalse(said.lowercased().contains("error") || said.contains("Failed") || said.contains("not found"), said)
        }

        // a script's own line that loads the plugin (from a folder of another computer) is not part
        // of the model: a model that does not need the plugin is written without it
        let imported = model.readRev("loadPlugin(\"TensorPhylo\", \"/tensorphylo/build/installer/lib\")\nrate ~ dnExponential(10)\nmoves.append( mvScale(rate, weight=1.0) )\n")
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "rate" })
        let written = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertFalse(written.text.contains("loadPlugin"), written.text)
    }

    func testTheDescriptionsOfTheStatesAreNotAVariableOfTheModel() throws {
        // (the geosse tutorial writes them to a file of labels; RevBayes does not take them as a variable of the model)
        let script = """
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        Q := fnJC(4)
        state_labels = Q.getStateDescriptions()
        for (i in 1:state_labels.size()) {
            write( (i-1), ",", state_labels[i], "\\n", file="labels.csv", append=true, separator="")
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "Q" })
        XCTAssertNil(model.nodes.first { $0.parameterName == "state_labels" })
        let written = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertFalse(written.text.contains("state_labels"), written.text)
    }

    func testMonitorsPutIntoAListByIndexAreRead() throws {
        // (as the geosse and timefig tutorials write them: mn[mni++] = ...)
        let script = """
        rate ~ dnExponential(10)
        mv[1] = mvScale(rate, weight=1.0)
        mni = 1
        mn[mni++] = mnScreen(printgen=50)
        mn[mni++] = mnModel(printgen=20, filename="output/model.log")
        mn[mni++] = mnFile(rate, printgen=5, filename="output/rate.log")
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.screenEvery, 50)
        XCTAssertEqual(settings.parametersEvery, 20)
        XCTAssertEqual(settings.customMonitors.map { $0.revName }, ["mnFile"])
    }

    /// What a script says of its chain goes to an MCMC Tool that is as it was made. A tool whose
    /// settings were changed keeps them, unless it is said that they are to be replaced.
    func testTheSettingsOfAnMCMCToolThatWereChangedAreNotReplacedUnasked() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let untouched = MCMC(frameOnCanvas: frame, analysis: analysis)
        let changed = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [untouched, changed]
        analysis.arrows.append(try XCTUnwrap(Connection(to: untouched, from: model, type: .purple)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: changed, from: model, type: .purple)))
        changed.generations = 777
        XCTAssertTrue(untouched.hasDefaultSettings)
        XCTAssertFalse(changed.hasDefaultSettings)
        let script = """
        rate ~ dnExponential(10)
        moves[1] = mvScale(rate, weight=1.0)
        monitors[1] = mnScreen(printgen=50)
        mymodel = model(rate)
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=4321)
        """
        XCTAssertTrue(model.readRev(script).problems.isEmpty)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.generations, 4321)

        var asked: [Int] = []
        var outcome = model.giveScriptAnalysis(settings) { count in asked.append(count); return false }
        XCTAssertEqual(asked, [1], "asked once, of the one tool that was changed")
        XCTAssertEqual(untouched.generations, 4321)
        XCTAssertEqual(changed.generations, 777, "the settings that were entered are kept")
        XCTAssertEqual(outcome.taken, 1)
        XCTAssertEqual(outcome.kept, 1)

        // both tools have settings of their own now: they are replaced when that is the answer
        outcome = model.giveScriptAnalysis(settings) { count in asked.append(count); return true }
        XCTAssertEqual(asked, [1, 2])
        XCTAssertEqual(changed.generations, 4321)
        XCTAssertEqual(outcome.taken, 2)
        XCTAssertEqual(outcome.kept, 0)
    }

    func testASampleWithoutAStateForANodeIsNotHandedToRevBayes() {
        // (RevBayes records no state for one node under dnGLHBDSP, and stops when it sums such samples up)
        XCTAssertNil(TreeSetSummary.columnWithoutState(in: "Iteration\tend_1\tend_2\tend_3\n0\t1\t0\t1\n10\t1\t1\t1\n"))
        XCTAssertEqual(TreeSetSummary.columnWithoutState(in: "Iteration\tend_1\tend_2\tend_3\n0\t1\t0\t1\n10\t1\t\t1\n"), "end_2")
        XCTAssertEqual(TreeSetSummary.columnWithoutState(in: "Iteration\tend_1\tend_2\tend_3\n0\t1\t0\n"), "end_3")
        XCTAssertNil(TreeSetSummary.columnWithoutState(in: ""))
    }

    // MARK: - The parser

    func testParsingStatements() {
        let statements = RevParser.parse("""
        # a comment
        x <- 2 * (3 + 4)   # another
        y ~ dnExponential( lambda = x,
                           offset = 0.0 )
        for (i in 1:10) {
            z[i] := fnSomething(y, "text")
        }
        z[1].clamp(3); w = v(1, 2, 3)
        if (x > 2) { q() } else { print("no") }
        """)
        XCTAssertEqual(statements.count, 6)
        guard case .assignment(.name("x"), "<-", .binary("*", _, _)) = statements[0].kind else { return XCTFail("x") }
        XCTAssertEqual(statements[0].line, 2)
        guard case .assignment(.name("y"), "~", .call(.name("dnExponential"), let arguments)) = statements[1].kind else { return XCTFail("y") }
        XCTAssertEqual(arguments.map { $0.label }, ["lambda", "offset"])
        guard case .loop("i", .binary(":", _, _), let body) = statements[2].kind else { return XCTFail("loop") }
        XCTAssertEqual(body.count, 1)
        XCTAssertEqual(body[0].line, 6)
        guard case .expression(.call(.member(.index(.name("z"), _), "clamp"), _)) = statements[3].kind else { return XCTFail("clamp") }
        guard case .assignment(.name("w"), "=", .call(.name("v"), _)) = statements[4].kind else { return XCTFail("w") }
        guard case .conditional(_, let then, let otherwise) = statements[5].kind else { return XCTFail("if") }
        XCTAssertEqual(then.count, 1)
        XCTAssertEqual(otherwise.count, 1)
    }

    // MARK: - A script as the tutorials write them

    static let jukesCantor = """
    ################################################################################
    # RevBayes Example: Bayesian inference of phylogeny using a Jukes-Cantor model
    ################################################################################

    ### Read in sequence data for the gene
    data <- readDiscreteCharacterData("data/primates_and_galeopterus_cytb.nex")

    # Get some useful variables from the data. We need these later on.
    num_taxa <- data.ntaxa()
    num_branches <- 2 * num_taxa - 3
    taxa <- data.taxa()

    moves    = VectorMoves()
    monitors = VectorMonitors()

    #### specify the Jukes-Cantor substitution model applied uniformly to all sites ###
    Q <- fnJC(4)

    # Prior distribution on the tree topology
    topology ~ dnUniformTopology(taxa)
    moves.append( mvNNI(topology, weight=num_taxa/2.0) )
    moves.append( mvSPR(topology, weight=num_taxa/10.0) )

    # Branch length prior
    for (i in 1:num_branches) {
        bl[i] ~ dnExponential(10.0)
        moves.append( mvScale(bl[i]) )
    }

    TL := sum(bl)

    psi := treeAssembly(topology, bl)

    # the sequence evolution model
    seq ~ dnPhyloCTMC(tree=psi, Q=Q, type="DNA")

    # attach the data
    seq.clamp(data)

    mymodel = model(Q)

    monitors.append( mnModel(filename="output/primates_cytb_JC.log", printgen=10) )
    monitors.append( mnFile(filename="output/primates_cytb_JC.trees", printgen=10, psi) )
    monitors.append( mnScreen(printgen=100, TL) )

    mymcmc = mcmc(mymodel, monitors, moves)
    mymcmc.run(generations=20000)

    q()
    """

    func testReadingTheJukesCantorTutorial() throws {
        // (with a monitor of the substitutions at every site, which the script of the tutorial does not have)
        let withMappings = RevImportTests.jukesCantor.replacingOccurrences(of: "mymcmc = mcmc(mymodel, monitors, moves)",
            with: "monitors.append( mnCTMCStochasticMap(seq, filename=\"output/primates_cytb_JC.map\", printgen=50) )\nmymcmc = mcmc(mymodel, monitors, moves)")
        XCTAssertTrue(withMappings.contains("mnCTMCStochasticMap"))
        let imported = model.readRev(withMappings)
        // the mappings go to a Stochastic Mapping Tool, which has the MCMC Tool write the monitor: it is not kept as a further monitor
        XCTAssertEqual(imported.analysis.mappingsEvery, 50)
        XCTAssertFalse(imported.analysis.customMonitors.contains { $0.revName == "mnCTMCStochasticMap" })
        XCTAssertNil(model.readRev(RevImportTests.jukesCantor).analysis.mappingsEvery)
        print(imported.summary)
        print(imported.notesText)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertGreaterThanOrEqual(imported.analysisStatements, 10)

        XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }),
                       ["Q", "Q_num_states", "topology", "bl", "bl_lambda", "TL", "psi", "seq"])
        XCTAssertEqual(try node("Q").nodeType, .function)
        XCTAssertEqual(try node("Q").distribution?.revName, "fnJC")
        XCTAssertEqual(try node("topology").nodeType, .randomVariable)
        XCTAssertTrue(try node("topology").distributionParameters.contains { ($0 as? MatrixTaxaPair)?.taxaList.count == 5 })
        XCTAssertEqual(try node("psi").distribution?.revName, "fnTreeAssembly", "treeAssembly is another name for fnTreeAssembly")
        XCTAssertEqual(try parents("psi"), ["topology", "bl"])
        XCTAssertEqual(try parents("seq"), ["psi", "Q"])
        XCTAssertEqual(try parents("TL"), ["bl"])
        XCTAssertEqual(try parents("bl"), ["bl_lambda"])
        XCTAssertEqual((try node("bl_lambda").constantValue as? NSNumber)?.doubleValue, 10)
        XCTAssertEqual(try node("bl_lambda").node.type, "RealPos")
        XCTAssertNotNil((try node("seq").observedValue as? TypeBundle)?.value as? DataMatrix)

        // the branch lengths are on a plate of 2n - 3 = 7
        XCTAssertEqual(model.plates.count, 1)
        XCTAssertEqual(model.plates[0].upperRange, 7)
        XCTAssertEqual(model.plates[0].index, "i")
        XCTAssertEqual(model.plates[0].embeddedNodes.count, 1)
        XCTAssertTrue(model.plates[0].contains(node: try node("bl")))

        // every parameter has its arrow, and the graph has been laid out
        XCTAssertEqual(model.edges.count, 7)
        XCTAssertGreaterThan(try node("psi").frameOnCanvas.midY, try node("seq").frameOnCanvas.midY)
        XCTAssertTrue(model.plates[0].frameOnCanvas.contains(try node("bl").frameOnCanvas))

        // and the model that was read is one RevBayes accepts
        let text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("for (i in 1:7) {"))
        XCTAssertTrue(text.contains("bl[i] ~ dnExponential(lambda=bl_lambda)"))
        XCTAssertTrue(text.contains("psi := fnTreeAssembly(topology=topology, brlens=bl)"))
        XCTAssertTrue(text.contains("seq.clamp(data_1)"))
    }

    func testWithoutAnAlignmentTheModelWaitsForItsData() throws {
        model.alignedDataMatrices = []
        let imported = model.readRev(RevImportTests.jukesCantor)
        print(imported.notesText)

        // the whole model is drawn; only the data is missing
        XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }),
                       ["Q", "Q_num_states", "topology", "bl", "bl_lambda", "TL", "psi", "seq"])
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        XCTAssertEqual(imported.unclampedVariables, ["seq"])
        XCTAssertEqual(imported.notes.map { $0.line }, [20, 38], "the taxa and the observed data")

        // the plate is over the branches of a tree whose taxa are not known yet
        let plate = try XCTUnwrap(model.plates.first)
        XCTAssertEqual(plate.rangeType, Plate.IteratorRange.numberBranches.rawValue)
        XCTAssertEqual(plate.numBranchesFunc, Plate.NumBrFunction.unrooted.rawValue)
        XCTAssertNil(plate.assignedMatrix)

        // without data the model says what it is waiting for
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory).generate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("connect an alignment"), error.localizedDescription)
        }

        // connecting an alignment supplies the taxa and the number of branches
        model.alignedDataMatrices = [matrix]
        XCTAssertEqual(plate.upperRange, 7)
        XCTAssertTrue(plate.assignedMatrix === matrix)
        var text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("topology ~ dnUniformTopology(taxa=taxa_1, outgroup=clade(\"Human\"))"), text)
        XCTAssertTrue(text.contains("for (i in 1:7) {"), text)
        XCTAssertFalse(text.contains("clamp"), "the user clamps the variable by hand")

        // which is what the user then does in the editor of seq
        try node("seq").observedValue = TypeBundle(dataMatrix: matrix)
        text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("seq.clamp(data_1)"), text)

        // taking the data away again leaves the plate waiting, not a bare number
        model.alignedDataMatrices = []
        XCTAssertEqual(plate.rangeType, Plate.IteratorRange.numberBranches.rawValue)
        XCTAssertNil(plate.assignedMatrix)
    }

    // MARK: - What cannot be drawn is reported

    func testStatementsThatCannotBePlacedAreReported() throws {
        let imported = model.readRev("""
        rate ~ dnExponential(1.0)
        speed := rate.someMethod()
        scale ~ dnGamma(2.0, 4.0)
        scale.setValue(1.0)
        rates[1] ~ dnExponential(1.0)
        thing ~ dnNoSuchDistribution(1)
        other ~ dnNormal(mean=speed, sd=1.0)
        """)
        print(imported.notesText)
        XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }).intersection(["rate", "scale", "other"]), ["rate", "scale", "other"])
        XCTAssertEqual(imported.notes.map { $0.line }, [6])
        XCTAssertEqual(try node("rates[1]").nodeType, .randomVariable, "one element of a vector is a variable of its own")
        // something read off a variable by a method is written where the model uses it, as the script wrote it
        XCTAssertEqual((try node("other").distributionParameters.first as? RevLiteral)?.text, "rate.someMethod()")
        XCTAssertTrue(model.edges.contains { $0.to === (try? node("other")) && ($0.from as? ModelNode)?.parameterName == "rate" })
        XCTAssertTrue(imported.notes[0].reason.contains("dnNoSuchDistribution"))
        // the value a variable starts from is kept with the variable
        XCTAssertEqual(try node("scale").startingValue?.valueString, "1.0")
        XCTAssertTrue(try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text.contains("scale.setValue(1.0)"))
        XCTAssertEqual(imported.notes[0].text, "thing ~ dnNoSuchDistribution(1)")
        XCTAssertEqual(try parents("scale").count, 2, "numbers written in place become constants")
    }

    func testAnEmptyOrAnalysisOnlyScriptLeavesTheModelAlone() throws {
        model.readRev("x ~ dnExponential(1.0)")
        XCTAssertEqual(model.nodes.count, 2)
        let imported = model.readRev("moves = VectorMoves()\nmymcmc.run(generations=100)\n")
        XCTAssertTrue(imported.nodes.isEmpty)
        XCTAssertEqual(imported.analysisStatements, 2)
        XCTAssertEqual(model.nodes.count, 2, "the graph is replaced only if the script holds a model")
    }

    func testStatementsTheModelDoesNotUseAreNotReported() throws {
        let imported = model.readRev("""
        out_file <- "output/" + "run"
        trees <- readTrees("data/some.trees")
        trees.size()
        rates ~ dnDirichlet(v(1, 1, 1))
        Q := fnFreeK(rates, rescaled=FALSE)
        age := tmrca(trees, 1.0)
        """)
        print(imported.summary)
        XCTAssertEqual(try node("Q").distribution?.revName, "fnFreeK")
        XCTAssertTrue(try node("Q").distributionParameters.contains { (($0 as? ModelNode)?.constantValue as? NSNumber)?.boolValue == false && ($0 as? ModelNode)?.node.type == "Bool" },
                      "FALSE becomes a constant")
        // the trees are reported, because a variable of the model needs them; the file name is not
        // (where they are used: one tree of a file can be given to a model, but not all of them)
        XCTAssertEqual(imported.notes.map { $0.line }, [6])
        XCTAssertTrue(imported.notes[0].reason.contains("all the trees of a file"), imported.notes[0].reason)
        // (the name of a file joined from its parts is a word now, not a statement that is passed over)
        XCTAssertEqual(imported.otherStatements, 1)
        // the variable that is missing its tree is in the graph, and the model says what it still needs
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("tmrca needs a value for tree"), error.localizedDescription)
        }
    }

    // MARK: - Outgroup

    /// An outgroup in a script is kept with the data, and written back from there.
    func testAnOutgroupInAScriptIsKeptWithTheData() throws {
        XCTAssertEqual(matrix.outgroup, ["Human"])
        let imported = model.readRev("""
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        out_group = clade("Gibbon", "Orangutan")
        topology ~ dnUniformTopology(taxa, outgroup=out_group)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(matrix.outgroup, ["Gibbon", "Orangutan"], "the alignment has the outgroup of the script")
        XCTAssertEqual(model.nodes.count, 1, "the outgroup is not a variable of the graph")
        let written = try model.revScript().text
        XCTAssertTrue(written.contains("topology ~ dnUniformTopology(taxa=taxa_1, outgroup=clade(\"Gibbon\", \"Orangutan\"))"), written)

        // reading that back changes nothing
        let second = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        second.alignedDataMatrices = [matrix]
        XCTAssertTrue(second.readRev(written).notes.isEmpty)
        XCTAssertEqual(try second.revScript().text, written)
        XCTAssertEqual(matrix.outgroup, ["Gibbon", "Orangutan"])

        // an outgroup of taxa the data do not have is reported; without data the model waits for it
        var notes = model.readRev("data <- readDiscreteCharacterData(\"d.nex\")\ntaxa <- data.taxa()\ntopology ~ dnUniformTopology(taxa, outgroup=clade(\"Lemur\"))").notes
        XCTAssertEqual(notes.count, 1)
        XCTAssertFalse(notes[0].needsData)
        model.alignedDataMatrices = []
        notes = model.readRev("data <- readDiscreteCharacterData(\"d.nex\")\ntaxa <- data.taxa()\ntopology ~ dnUniformTopology(taxa, outgroup=clade(\"Lemur\"))").notes
        XCTAssertTrue(notes.allSatisfy { $0.needsData }, notes.map { $0.reason }.joined(separator: " | "))
    }

    // MARK: - Arithmetic

    func testArithmeticBecomesOperatorVariables() throws {
        let script = """
        rate ~ dnExponential(1.0)
        speed := rate * 2
        diff := 1.0 - rate
        neg := -diff
        root := rate ^ 0.5
        big := (rate + speed) * rate
        scale ~ dnExponential(rate / 10.0)
        half <- 1 / 2
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(try node("speed").nodeType, .function)
        XCTAssertEqual(try node("speed").distribution?.revName, "_mul")
        XCTAssertEqual(try node("speed").distribution?.displayName, "a * b")
        XCTAssertEqual(try node("speed").node.type, "RealPos", "a positive number times a positive number")
        XCTAssertEqual(try parents("speed"), ["rate", "speed_second"])
        XCTAssertEqual((try node("speed_second").constantValue as? NSNumber)?.doubleValue, 2)
        XCTAssertEqual(try node("diff").distribution?.revName, "_sub")
        XCTAssertEqual(try node("neg").distribution?.revName, "_uminus")
        XCTAssertEqual(try node("root").distribution?.revName, "power")
        XCTAssertEqual(try parents("big"), ["big_first", "rate"], "the part in brackets is a variable of its own")
        XCTAssertEqual(try parents("big_first"), ["rate", "speed"])
        XCTAssertEqual(try node("scale_lambda").distribution?.revName, "_div")
        XCTAssertNil(model.nodes.first { $0.parameterName == "half" }, "arithmetic on plain numbers is worked out, not drawn")

        let written = try model.revScript().text
        print(written)
        for line in ["speed := rate * speed_second", "diff := diff_first - rate", "neg := -diff", "big_first := rate + speed",
                     "big := big_first * rate", "scale_lambda := rate / scale_lambda_second", "scale ~ dnExponential(lambda=scale_lambda)"] {
            XCTAssertTrue(written.contains(line), "missing: " + line)
        }
        XCTAssertTrue(written.contains("root := power("))

        // and back again
        let second = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        XCTAssertTrue(second.readRev(written).notes.isEmpty)
        XCTAssertEqual(try second.revScript().text, written)

        // RevBayes takes the script as it was written
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        for line in written.components(separatedBy: "\n") where !line.isEmpty && !line.hasPrefix("#") {
            bridge.sendParser(line)
        }
        let output = bridge.takeOutput() ?? ""
        XCTAssertFalse(output.lowercased().contains("error"), output)
    }

    // MARK: - Single elements

    func testSingleElementsOfVectors() throws {
        let script = """
        rates ~ dnDirichlet(v(1, 1, 1))
        first := rates[1]
        scaled := rates[2] * 10.0
        mu[1] ~ dnExponential(1.0)
        mu[2] ~ dnExponential(mu[1])
        mu[2].clamp(0.5)
        total := mu[1] + mu[2]
        both := sum(mu)
        """
        let imported = model.readRev(script)
        print(imported.notesText)
        XCTAssertEqual(try node("first").distribution?.revName, "[]")
        XCTAssertEqual(try parents("first"), ["rates", "first_index"])
        XCTAssertEqual((try node("first_index").constantValue as? NSNumber)?.intValue, 1)
        XCTAssertEqual(try parents("scaled"), ["scaled_first", "scaled_second"])
        XCTAssertEqual(try node("scaled_first").distribution?.revName, "[]")
        XCTAssertEqual(try node("mu[1]").nodeType, .randomVariable)
        XCTAssertEqual(try parents("mu[2]"), ["mu[1]"])
        XCTAssertNotNil(try node("mu[2]").observedValue)
        XCTAssertEqual(try parents("total"), ["mu[1]", "mu[2]"])
        // the elements all together, under the name of the vector: drawn as depending on each of them
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let both = try node("both")
        XCTAssertEqual(both.distributionParameters.compactMap { ($0 as? RevLiteral)?.text }, ["mu"])
        XCTAssertEqual(Set(model.edges.filter { $0.to === both }.compactMap { ($0.from as? ModelNode)?.parameterName }), ["mu[1]", "mu[2]"])

        let written = try model.revScript().text
        print(written)
        // (the elements are written before what uses them all)
        let lines = written.components(separatedBy: "\n")
        let whole = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("both := sum(") })
        XCTAssertGreaterThan(whole, try XCTUnwrap(lines.firstIndex { $0.hasPrefix("mu[2] ~") }))
        XCTAssertTrue(lines[whole].contains("mu)"), lines[whole])
        for line in ["first := rates[first_index]", "scaled_first := rates[scaled_first_index]", "mu[1] ~ dnExponential(",
                     "mu[2] ~ dnExponential(lambda=mu[1])", "mu[2].clamp(0.5)", "total := mu[1] + mu[2]"] {
            XCTAssertTrue(written.contains(line), "missing: " + line)
        }
        let second = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        XCTAssertTrue(second.readRev(written).notes.isEmpty)
        XCTAssertEqual(try second.revScript().text, written)

        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        for line in written.components(separatedBy: "\n") where !line.isEmpty && !line.hasPrefix("#") {
            bridge.sendParser(line)
        }
        let output = bridge.takeOutput() ?? ""
        XCTAssertFalse(output.lowercased().contains("error"), output)
    }

    // MARK: - Loops

    func testLoopRanges() throws {
        let imported = model.readRev("""
        data <- readDiscreteCharacterData("data/primates.nex")
        n_branches <- 2 * data.ntaxa() - 3
        for (i in n_branches:1) {
            bl[i] ~ dnExponential(10.0)
        }
        for (j in 1:bl.size()) {
            w[j] ~ dnNormal(0.0, 1.0)
        }
        weights <- v(1, 2, 3, 4)
        for (k in 1:weights.size()) {
            z[k] ~ dnExponential(1.0)
        }
        for (m in 2:5) {
            y[m] ~ dnExponential(1.0)
        }
        """)
        print(imported.notesText)
        func plate(of name: String) throws -> Plate {
            return try XCTUnwrap(model.plates.first { $0.contains(node: try! node(name)) })
        }
        XCTAssertEqual(try plate(of: "bl").upperRange, 7, "a loop counted downward is the same plate")
        XCTAssertEqual(try plate(of: "bl").rangeType, Plate.IteratorRange.numberBranches.rawValue, "the plate knows it is over the branches")
        XCTAssertEqual(try plate(of: "bl").numBranchesFunc, Plate.NumBrFunction.unrooted.rawValue)
        XCTAssertEqual(try plate(of: "w").upperRange, 7, "the size of a variable on a plate")
        XCTAssertEqual(try plate(of: "w").rangeType, Plate.IteratorRange.number.rawValue)
        XCTAssertEqual(try plate(of: "z").upperRange, 4, "the size of a vector of numbers")
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(try plate(of: "y").lowerRange, 2, "a loop that starts later is a plate that starts later")
        XCTAssertEqual(try plate(of: "y").upperRange, 5)
        XCTAssertTrue(try model.revScript().text.contains("for (i in 1:7) {"))
    }

    // MARK: - Vectors, nested plates, positional arguments

    func testASizeTheScriptCountsOutIsTheSizeOfItsLoops() throws {
        let imported = model.readRev("""
        n_parts <- 3
        NUM_INTERVALS = 10
        NUM_BREAKS := NUM_INTERVALS - 1
        timeline <- v(100, 145, 201) - 66
        weights ~ dnDirichlet( rep(1.0, n_parts) )
        for (i in 1:n_parts) {
            rate[i] := weights[i] * n_parts
        }
        for (i in 1:n_parts) {
            shape[i] ~ dnExponential(1.0)
        }
        for (j in 1:NUM_BREAKS) {
            sigma[j] ~ dnHalfCauchy(0, 1)
        }
        for (k in 1:(timeline.size() + 1)) {
            mu[k] ~ dnExponential(10)
        }
        n_twice <- 2 * n_parts
        for (m in 1:n_twice) {
            w[m] ~ dnNormal(0.0, 1.0)
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func plate(of name: String) throws -> Plate {
            return try XCTUnwrap(model.plates.first { $0.contains(node: try! node(name)) }, "no plate holds \(name)")
        }
        XCTAssertEqual(try plate(of: "rate").upperRange, 3)
        XCTAssertEqual(try plate(of: "shape").upperRange, 3, "the count is still known once it is a constant of the graph")
        XCTAssertTrue(try plate(of: "shape") === plate(of: "rate"), "two loops over the same things are one plate")
        XCTAssertEqual(try plate(of: "sigma").upperRange, 9, "a count worked out with := is a number")
        XCTAssertEqual(try plate(of: "mu").upperRange, 4, "one more than the boundaries of the timeline")
        XCTAssertEqual(try plate(of: "w").upperRange, 6)
        XCTAssertEqual(try node("n_parts").nodeType, .constant)
        XCTAssertEqual(try parents("rate"), ["n_parts"], "the count is one constant, used where the script uses it")
        XCTAssertNil(model.nodes.first { $0.parameterName == "NUM_BREAKS" }, "a count nothing in the model uses is not drawn")

        // and RevBayes takes the model as it is written out again
        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("counts.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    func testAScriptFromWindowsIsReadLineByLine() throws {
        let imported = model.readRev("# a comment\r\nrate ~ dnExponential(10.0)\r\nfor (i in 1:3) {\r\n    x[i] ~ dnNormal(0.0, rate)\r\n}\r\n")
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }).intersection(["rate", "x"]), ["rate", "x"])
        XCTAssertEqual(model.plates.count, 1)
    }

    func testEachElementIsDrawnFromTheOneBeforeIt() throws {
        let imported = model.readRev("""
        NUM_INTERVALS = 5
        MAX_AGE <- 100
        tau ~ dnGamma(0.001, 0.001)
        sd := 1.0 / sqrt( tau )
        ln_pop_size[1] ~ dnUniform(ln(1E-2), ln(1E8))
        moves.append( mvSlide(ln_pop_size[1], delta=0.1, weight=2.0) )
        for (i in 2:NUM_INTERVALS) {
            ln_pop_size[i] ~ dnNormal( ln_pop_size[i-1], sd )
            moves.append( mvSlide(ln_pop_size[i], delta=0.1, weight=2.0) )
        }
        for (i in 1:(NUM_INTERVALS-1)) {
            changePoints[i] <- i * ((MAX_AGE)/NUM_INTERVALS)
        }
        total := sum(ln_pop_size)
        times ~ dnDirichlet(changePoints)
        watched := total.methodTheGraphHasNot()
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let walk = try node("ln_pop_size")
        let plate = try XCTUnwrap(model.plates.first { $0.contains(node: walk) })
        XCTAssertEqual(plate.lowerRange, 2)
        XCTAssertEqual(plate.upperRange, 5)
        XCTAssertEqual((walk.distributionParameters.first as? RevLiteral)?.text, "ln_pop_size[(@plate@ - 1)]")
        XCTAssertTrue(model.edges.contains { $0.to === walk && ($0.from as? ModelNode)?.parameterName == "ln_pop_size[1]" },
                      "the loop goes on from the first element")
        // numbers worked out from the index of a loop are a vector of numbers
        XCTAssertEqual((try node("changePoints").constantValue as? TypeBundle)?.valueString, "[20.0, 40.0, 60.0, 80.0]")
        XCTAssertNil(model.nodes.first { $0.parameterName == "watched" }, "what is only watched, and cannot be shown, is left out")

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let text = script.text
        XCTAssertTrue(text.contains("for (i in 2:5) {\n    ln_pop_size[i] ~ dnNormal(mean=ln_pop_size[(i - 1)], sd=sd)"), text)
        let first = try XCTUnwrap(text.range(of: "ln_pop_size[1] ~"))
        let loop = try XCTUnwrap(text.range(of: "for (i in 2:5) {\n    ln_pop_size[i]"))
        XCTAssertTrue(first.lowerBound < loop.lowerBound, "the first element is defined before the loop that goes on from it")
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("walk.Rev")
        try ("clear()\n" + text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + text)

        // read back the same, and the plate keeps where it starts in a saved document
        let again = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let second = again.readRev(text)
        XCTAssertTrue(second.problems.isEmpty, second.notesText)
        XCTAssertEqual(again.plates.first { $0.lowerRange == 2 }?.upperRange, 5)
        let data = try NSKeyedArchiver.archivedData(withRootObject: plate, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        XCTAssertEqual((unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Plate)?.lowerRange, 2)
    }

    func testThingsTheScriptNamesAreWrittenWhereTheyAreUsed() throws {
        let imported = model.readRev("""
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        for (i in 1:3) {
            pop_size[i] ~ dnUniform(0, 1E8)
            moves.append( mvScale(pop_size[i], lambda=0.1, weight=2.0) )
        }
        change_points[1] ~ dnUniform(2E4, 1E5)
        change_points[2] ~ dnUniform(1.5E5, 3.2E5)
        dem_lin_1 = dfLinear(N0=pop_size[1], N1=pop_size[2], t0=0, t1=change_points[1])
        dem_lin_2 = dfLinear(N0=pop_size[2], N1=pop_size[3], t0=change_points[1], t1=change_points[2])
        dem_const = dfConstant(pop_size[3])
        psi ~ dnCoalescentDemography([dem_lin_1, dem_lin_2, dem_const], changePoints=change_points, taxa=taxa)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let tree = try node("psi")
        let demography = try XCTUnwrap(tree.distributionParameters.compactMap { $0 as? RevLiteral }.first { $0.text.contains("dfLinear") })
        XCTAssertEqual(demography.text, "[dfLinear(N0=pop_size[1], N1=pop_size[2], t0=0, t1=change_points[1]), dfLinear(N0=pop_size[2], N1=pop_size[3], t0=change_points[1], t1=change_points[2]), dfConstant(pop_size[3])]")
        let from = Set(model.edges.filter { $0.to === tree }.compactMap { ($0.from as? ModelNode)?.parameterName })
        XCTAssertTrue(from.isSuperset(of: ["pop_size", "change_points[1]", "change_points[2]"]), "\(from)")
        XCTAssertNil(model.nodes.first { $0.parameterName == "dem_const" }, "what is only a name in the script is not a variable of the graph")

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("demography.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    func testASimplexIsMadeFromNumbersOrFromVariables() throws {
        let imported = model.readRev("""
        n <- 4
        base <- rep(1, n)
        rf <- simplex(base)
        root ~ dnDirichlet(base)
        mix ~ dnMultinomial(p=rf, size=10)
        even := simplex(rep(1, n + 1))
        flat ~ dnMultinomial(p=even, size=10)
        p_a ~ dnExponential(1.0)
        p_b ~ dnExponential(1.0)
        probs := simplex(p_a, p_b)
        both ~ dnMultinomial(p=probs, size=10)
        direct ~ dnMultinomial(p=simplex(rep(1, 3)), size=5)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual((try node("rf").constantValue as? TypeBundle)?.valueString, "simplex(0.25, 0.25, 0.25, 0.25)")
        XCTAssertEqual(try node("rf").node.type, "Simplex")
        XCTAssertEqual(((try node("even").constantValue as? TypeBundle)?.value as? [Any])?.count, 5)
        // a simplex of variables of the model is written where it is used, and drawn as depending on them
        let both = try node("both")
        XCTAssertEqual(both.distributionParameters.compactMap { ($0 as? RevLiteral)?.text }, ["simplex(p_a, p_b)"])
        XCTAssertEqual(Set(model.edges.filter { $0.to === both }.compactMap { ($0.from as? ModelNode)?.parameterName }).intersection(["p_a", "p_b"]), ["p_a", "p_b"])

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("simplex.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    /// States that are numbers can have names (the phonemes of cognate data): the names are read
    /// from a file as RevBayes reads it, kept on the matrices, and saved with them.
    func testTheStatesOfCountsCanBeGivenNames() throws {
        let word = directory.appendingPathComponent("antler.tsv")
        try "Proto\t-\t0\t1\t2\t3\nNenets\t4\t0\t1\t2\t5\n".write(to: word, atomically: true, encoding: .utf8)
        let tool = ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let matrix = try XCTUnwrap(try tool.readMatrixDataTask(word).first)
        tool.unalignedDataMatrices = [matrix]
        XCTAssertEqual(matrix.stateNames, [])
        XCTAssertEqual(matrix.stateName(4), "4")
        XCTAssertEqual(tool.matricesWithNumberedStates.count, 1)
        XCTAssertTrue(tool.stateNamesNote.hasPrefix("The states of the data are numbers."))

        // number, tab, name; a further column is passed over; any order; a byte-order mark and
        // the line ends of Windows; names of two code points
        func write(_ name: String, _ text: String) throws -> URL {
            let url = directory.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let names = try write("segments.tsv", "\u{FEFF}6\t\u{14B}\t82\r\n0\ta\t304\r\n1\tm\t139\r\n2\tt\t213\r\n3\t\u{259}\u{311}\t63\r\n4\tn\u{2B2}\t55\r\n5\t\u{B0}\t76\r\n\r\n")
        XCTAssertEqual(try DataMatrix.readStateNames(at: names), ["a", "m", "t", "\u{259}\u{311}", "n\u{2B2}", "\u{B0}", "\u{14B}"])
        try tool.readStateNames(from: names)
        XCTAssertEqual(matrix.stateNames.count, 7)
        XCTAssertEqual(matrix.stateName(3), "\u{259}\u{311}")
        XCTAssertEqual(matrix.stateName(4), "n\u{2B2}")
        XCTAssertEqual(matrix.numberOfCountStates, 7, "the model allows for as many states as there are names")
        XCTAssertTrue(tool.stateNamesNote.hasPrefix("The states have names (7 names: a m t"))

        // what is wrong with a file is said, and the names the tool has are kept
        func message(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> String {
            guard let url = try? write("faulty.tsv", text) else { return "" }
            do { try tool.readStateNames(from: url); XCTFail("read", file: file, line: line); return "" } catch { return error.localizedDescription }
        }
        XCTAssertEqual(message("0\ta\n2\tt\n3\tx\n"), "State 1 has no name in \u{201C}faulty.tsv\u{201D}.")
        XCTAssertEqual(message("0\ta\n1\tm\n1\tt\n"), "State 1 is named more than once in \u{201C}faulty.tsv\u{201D}.")
        XCTAssertEqual(message("0\ta\nm\n"), "Line 2 of \u{201C}faulty.tsv\u{201D} is not the number of a state, a tab, and a name.")
        XCTAssertEqual(message("0\ta\n1\ta\n"), "The state name \u{201C}a\u{201D} is given more than once in \u{201C}faulty.tsv\u{201D}.")
        XCTAssertEqual(message("0\ta\n1\tm\n2\tt\n"), "\u{201C}antler\u{201D} has state 5, but there are only 3 names (for states 0 to 2).")
        XCTAssertEqual(matrix.stateNames.count, 7)
        // (a symbol written in two ways is two names: a with a breve as one code point, and as two)
        XCTAssertEqual(try DataMatrix.readStateNames(at: try write("two.tsv", "0\t\u{103}\n1\ta\u{306}\n")).count, 2)

        // the viewer of the matrix shows a state by its name, or by its number if that is chosen
        XCTAssertEqual(MatrixViewController.cellText("4", stateNames: matrix.stateNames, showsNumbers: false), "n\u{2B2}")
        XCTAssertEqual(MatrixViewController.cellText("4", stateNames: matrix.stateNames, showsNumbers: true), "4")
        XCTAssertEqual(MatrixViewController.cellText("4", stateNames: [], showsNumbers: false), "4")
        XCTAssertEqual(MatrixViewController.cellText("-", stateNames: matrix.stateNames, showsNumbers: false), "-")
        XCTAssertEqual(MatrixViewController.cellText("?", stateNames: matrix.stateNames, showsNumbers: false), "?")
        XCTAssertEqual(MatrixViewController.cellText("9", stateNames: matrix.stateNames, showsNumbers: false), "9", "a state without a name")
        XCTAssertEqual(MatrixViewController.cellText("0.25", stateNames: [], showsNumbers: false), "0.25")

        // the names are saved with the matrix, in both ways a matrix is saved
        // (as JSON a matrix without gaps: a gap is not a number JSON can hold)
        let whole = try XCTUnwrap(DataMatrix.countsTable(at: try write("whole.tsv", "Proto\t6\t0\t1\nNenets\t4\t0\t1\n")))
        try whole.setStateNames(matrix.stateNames)
        let coded = try JSONDecoder().decode(DataMatrix.self, from: try JSONEncoder().encode(whole))
        XCTAssertEqual(coded.stateNames, matrix.stateNames)
        let archived = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: matrix)) as? DataMatrix)
        XCTAssertEqual(archived.stateNames, matrix.stateNames)
        XCTAssertEqual(archived.numberOfCountStates, 7)
        // (a matrix without names is saved as it was before there were names)
        let plain = try XCTUnwrap(DataMatrix.countsTable(at: directory.appendingPathComponent("whole.tsv")))
        XCTAssertFalse(String(data: try JSONEncoder().encode(plain), encoding: .utf8)!.contains("stateNames"))
    }

    /// The samples of a run are written with the numbers of the states. The Alignment Set and
    /// Stochastic Mapping tools show them by the names the data upstream have.
    func testTheSamplesOfARunAreShownByTheNamesOfTheStates() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let word = directory.appendingPathComponent("antler.tsv")
        try "Proto\t-\t0\t1\nNenets\t4\t0\t1\n".write(to: word, atomically: true, encoding: .utf8)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let matrix = try XCTUnwrap(try data.readMatrixDataTask(word).first)
        data.alignedDataMatrices = [matrix]
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let alignmentSet = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        let historySet = HistorySet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, model, mcmc, alignmentSet, historySet]
        analysis.arrows = [try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)),
                           try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)),
                           try XCTUnwrap(Connection(to: alignmentSet, from: mcmc, type: .sampledAlignments)),
                           try XCTUnwrap(Connection(to: historySet, from: mcmc, type: .histories))]
        defer { analysis.arrows = []; analysis.tools = [] }
        let wasShowingNumbers = MatrixViewController.showsStateNumbers
        MatrixViewController.showsStateNumbers = false
        defer { MatrixViewController.showsStateNumbers = wasShowingNumbers }

        XCTAssertEqual(DataMatrix.shown("4", names: ["a", "m"]), "4", "a state without a name")
        XCTAssertEqual(DataMatrix.shown("(0,1)", names: ["a", "m"]), "(a,m)")
        XCTAssertEqual(DataMatrix.shown("-", names: ["a", "m"]), "-")

        // without names, the numbers
        let sampled = SampledAlignments(name: "word", label: "antler", runs: ["Iteration\tProto\tNenets\n10\t- 0 1\t4 0 (0,1)\n"])
        alignmentSet.take(alignments: [sampled])
        XCTAssertEqual(alignmentSet.alignments.first?.samples().first?.rows, [["-", "0", "1"], ["4", "0", "(0,1)"]])
        let map = "Iteration\tNode\tTime\tEvent\tLink\tAfter\tColumn\tFrom\tTo\n10\t3\tNA\tstart\t1\t0\t1\tNA\t0\n10\t1\t0.1\tsubstitution\t1\tNA\t1\t0\t4\n"
        let histories = SampledHistories(name: "word", label: "antler", maps: [map], alignments: [sampled.runs[0]], states: ["0", "1", "2", "3", "4"])
        historySet.take(histories: [histories], trees: [])
        XCTAssertEqual(historySet.histories.first?.samples().first?.events.map { $0.to }, ["0", "4"])

        // the names are read after the run: the tools take them when they show what they hold
        try data.readStateNames(from: {
            let url = directory.appendingPathComponent("names.tsv")
            try "0\ta\n1\tm\n2\tt\n3\t\u{259}\u{311}\n4\tn\u{2B2}\n".write(to: url, atomically: true, encoding: .utf8)
            return url
        }())
        XCTAssertEqual(DataMatrix.stateNames(upstreamOf: historySet), ["a", "m", "t", "\u{259}\u{311}", "n\u{2B2}"])
        let version = alignmentSet.version
        alignmentSet.refreshStateNames()
        historySet.refreshStateNames()
        XCTAssertEqual(alignmentSet.version, version + 1)
        XCTAssertEqual(alignmentSet.alignments.first?.samples().first?.rows, [["-", "a", "m"], ["n\u{2B2}", "a", "(a,m)"]])
        let sample = try XCTUnwrap(historySet.histories.first?.samples().first)
        XCTAssertEqual(sample.events.map { $0.to }, ["a", "n\u{2B2}"])
        XCTAssertEqual(sample.events.map { $0.from }, ["", "a"])
        XCTAssertEqual(sample.rows, [["-", "a", "m"], ["n\u{2B2}", "a", "(a,m)"]])
        XCTAssertEqual(historySet.histories.first?.shownStates, ["a", "m", "t", "\u{259}\u{311}", "n\u{2B2}"])
        // (nothing changes when the names are the same)
        alignmentSet.refreshStateNames()
        XCTAssertEqual(alignmentSet.version, version + 1)
        // the samples of a run that follows have the names at once
        alignmentSet.take(alignments: [])
        alignmentSet.take(alignments: [sampled])
        XCTAssertEqual(alignmentSet.alignments.first?.samples().first?.rows.last, ["n\u{2B2}", "a", "(a,m)"])

        // the numbers, if they are asked for
        MatrixViewController.showsStateNumbers = true
        XCTAssertEqual(alignmentSet.alignments.first?.samples().first?.rows.last, ["4", "0", "(0,1)"])
        XCTAssertEqual(historySet.histories.first?.samples().first?.events.map { $0.to }, ["0", "4"])
        XCTAssertEqual(historySet.histories.first?.shownStates, ["0", "1", "2", "3", "4"])
        MatrixViewController.showsStateNumbers = false

        // the names are not saved with the samples
        let coded = try JSONDecoder().decode(SampledAlignments.self, from: try JSONEncoder().encode(try XCTUnwrap(alignmentSet.alignments.first)))
        XCTAssertNil(coded.stateNames)
        XCTAssertEqual(coded.runs, sampled.runs)
    }

    /// The elements of the frequencies of a rate matrix are in the order of the states: they are
    /// shown by the names of the states, if the model says the variable is the frequencies.
    func testTheFrequenciesOfNamedStatesAreShownByTheNames() throws {
        let script = """
        pi ~ dnDirichlet( rep(1.0, 3) )
        Q := fnF81(pi)
        er ~ dnDirichlet(v(1,1,1))
        R := fnGTR(er, freqs)
        S <- fnHKY(kappa=2.0, baseFrequencies=bf)
        T := fnF81(simplex(1, 1, 1))
        site_rates := fnDiscretizeGamma(alpha, alpha, 4)
        """
        XCTAssertEqual(NumberSet.frequencyVariables(inRevScript: script), ["pi", "freqs", "bf"])

        let names = ["a", "m", "\u{294}"]
        let traces = ["Posterior", "pi[1]", "pi[2]", "pi[3]", "er[1]", "er[2]", "er[3]", "alpha"]
        XCTAssertEqual(NumberSet.stateLabels(of: traces, frequencyVariables: ["pi"], stateNames: names),
                       ["pi[1]": "pi[a]", "pi[2]": "pi[m]", "pi[3]": "pi[\u{294}]"])
        // a vector of the same length that is not the frequencies keeps its numbers
        XCTAssertNil(NumberSet.stateLabels(of: traces, frequencyVariables: ["pi"], stateNames: names)["er[1]"])
        // not with an element too few or too many, and not without names
        XCTAssertEqual(NumberSet.stateLabels(of: ["pi[1]", "pi[2]"], frequencyVariables: ["pi"], stateNames: names), [:])
        XCTAssertEqual(NumberSet.stateLabels(of: traces + ["pi[4]"], frequencyVariables: ["pi"], stateNames: names), [:])
        XCTAssertEqual(NumberSet.stateLabels(of: traces, frequencyVariables: ["pi"], stateNames: []), [:])
        XCTAssertEqual(NumberSet.stateLabels(of: traces, frequencyVariables: [], stateNames: names), [:])

        // a tool with nothing upstream shows the names of the log
        let numbers = NumberSet(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        numbers.traces = traces.map { ParameterTrace(name: $0, runs: [[0.1, 0.2]]) }
        XCTAssertFalse(numbers.refreshStateLabels())
        XCTAssertEqual(numbers.shownName("pi[3]"), "pi[3]")
    }

    /// The width of the columns of the data inspector and the size of its window are kept with
    /// the tool, and saved with it. Columns that were not given a width fit what they hold.
    func testTheWidthOfTheColumnsOfTheDataInspectorIsKept() throws {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let short = MatrixViewController.fittedWidth(of: ["a", "m", "-"], font: font)
        let long = MatrixViewController.fittedWidth(of: ["a", "0.001234", "-"], font: font)
        XCTAssertGreaterThanOrEqual(short, 18, "not narrower than a column of letters")
        XCTAssertLessThan(short, 30)
        XCTAssertGreaterThan(long, 40)
        XCTAssertLessThan(long, 100, "far narrower than the 180 points the columns had")
        XCTAssertEqual(MatrixViewController.fittedWidth(of: [], font: font), 18)

        let tool = ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        XCTAssertEqual(tool.matrixColumnWidths, [:])
        XCTAssertEqual(tool.matrixWindowSize, [])
        tool.matrixColumnWidths["numbers"] = 31
        tool.matrixWindowSize = [900, 500]
        let data = try NSKeyedArchiver.archivedData(withRootObject: tool, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? ReadData)
        XCTAssertEqual(read.matrixColumnWidths, ["numbers": 31])
        XCTAssertEqual(read.matrixWindowSize, [900, 500])
    }

    func testCountsAreReadFromATableAndWrittenBackAsOne() throws {
        // chromosome numbers: a taxon and its count on each line, after a heading
        let table = directory.appendingPathComponent("counts.tsv")
        try "taxon count\nA\t7\nB\t11\nC\t?\nD\t3\nE\t7\n".write(to: table, atomically: true, encoding: .utf8)
        let counts = try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(table).first)
        XCTAssertEqual(counts.dataType, .NaturalNumbers)
        XCTAssertEqual(counts.taxonNames, ["A", "B", "C", "D", "E"])
        XCTAssertEqual(counts.getNumCharacters().1, 1)
        XCTAssertEqual(counts.numberOfCountStates, 12, "one more than the greatest count")
        XCTAssertEqual(counts.getTaxonData(name: "C")?.characterDataString(), "?")
        // an alignment is not taken for a table
        XCTAssertNil(DataMatrix.countsTable(at: directory.appendingPathComponent("primates.nex")))

        model.alignedDataMatrices = [counts]
        let imported = model.readRev("""
        max_chromo = 15
        chromo_data = readCharacterDataDelimited("data/counts.tsv", stateLabels=(max_chromo + 1), type="NaturalNumbers", delimiter="\\t", header=FALSE)
        taxa <- chromo_data.taxa()
        topology ~ dnUniformTopology(taxa)
        for (i in 1:7) {
            bl[i] ~ dnExponential(10.0)
        }
        phylogeny := treeAssembly(topology, bl)
        gamma ~ dnExponential(10.0)
        delta ~ dnExponential(10.0)
        rho ~ dnExponential(10.0)
        Q := fnChromosomes(max_chromo, gamma, delta, rho)
        root_frequencies := simplex(rep(1, max_chromo + 1))
        chromo_ctmc ~ dnPhyloCTMC(Q=Q, tree=phylogeny, rootFreq=root_frequencies, type="NaturalNumbers")
        chromo_ctmc.clamp(chromo_data)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(counts.numberOfCountStates, 16, "as many states as the script allows for")

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("readCharacterDataDelimited(\"\(directory.path)/data_1.tsv\", stateLabels=16, type=\"NaturalNumbers\", delimiter=\"\\t\", header=FALSE)"), script.text)
        XCTAssertTrue(script.text.contains("type=\"NaturalNumbers\")"), script.text)
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("data_1.tsv"), encoding: .utf8), "A\t7\nB\t11\nC\t?\nD\t3\nE\t7\n")

        // RevBayes reads the table and builds the model on it
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("counts.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nprint(chromo_ctmc.lnProbability())\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    /// A script names the states of counts from a file (stateNames): the matrix takes the names
    /// when the script is read, and the script that is written reads them from a file written
    /// beside the table.
    func testAScriptReadsAndWritesTheNamesOfTheStates() throws {
        let table = directory.appendingPathComponent("word.tsv")
        try "A\t0\t1\t2\nB\t0\t3\t2\nC\t0\t1\t-\nD\t3\t1\t2\n".write(to: table, atomically: true, encoding: .utf8)
        let word = try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(table).first)
        let names = directory.appendingPathComponent("segments.tsv")
        try "0\ta\t9\n1\tm\t4\n2\t\u{294}\t3\n3\tn\u{2B2}\t2\n".write(to: names, atomically: true, encoding: .utf8)
        func rev(stateNames: String) -> String {
            return """
            word = readCharacterDataDelimited("data/word.tsv", stateLabels=4, type="NaturalNumbers", delimiter="\\t", header=FALSE, stateNames="\(stateNames)")
            taxa <- word.taxa()
            topology ~ dnUniformTopology(taxa)
            for (i in 1:5) {
                bl[i] ~ dnExponential(10.0)
            }
            phylogeny := treeAssembly(topology, bl)
            pi ~ dnDirichlet(rep(1, 4))
            Q := fnF81(pi)
            seq ~ dnPhyloCTMC(Q=Q, tree=phylogeny, type="NaturalNumbers")
            seq.clamp(word)
            """
        }

        // a file that is not there: said, and the model is read all the same
        model.alignedDataMatrices = [word]
        let without = model.readRev(rev(stateNames: "data/not_there.tsv"))
        XCTAssertEqual(without.notes.count, 1, without.notesText)
        XCTAssertTrue(without.notesText.contains("not_there.tsv"), without.notesText)
        XCTAssertEqual(word.stateNames, [])
        var script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertFalse(script.text.contains("stateNames"), script.text)

        // the file of the script
        let imported = model.readRev(rev(stateNames: names.path))
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(word.stateNames, ["a", "m", "\u{294}", "n\u{2B2}"])

        script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("header=FALSE, stateNames=\"\(directory.path)/data_1_states.tsv\")"), script.text)
        XCTAssertEqual(NumberSet.frequencyVariables(inRevScript: script.text), ["pi"])
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("data_1_states.tsv"), encoding: .utf8), "0\ta\n1\tm\n2\t\u{294}\n3\tn\u{2B2}\n")

        // the script that is exported has the file in its folder of data
        let exported = try model.revExportFolder(name: "word")
        let data = try XCTUnwrap(exported.fileWrappers?["data"]?.fileWrappers)
        XCTAssertEqual(data.keys.sorted(), ["data_1.tsv", "data_1_states.tsv"])
        let text = String(decoding: try XCTUnwrap(exported.fileWrappers?["word.Rev"]?.regularFileContents), as: UTF8.self)
        XCTAssertTrue(text.contains("stateNames=\"data/data_1_states.tsv\""), text)

        // RevBayes reads the names (a script that finds them wrong stops with an error)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("word.Rev")
        func check(_ name: String) throws -> Int32 {
            try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nfound <- data_1.getStateDescriptions()\nif (found.size() != 4 || found[4] != \"\(name)\") { not_a_function() }\n").write(to: file, atomically: true, encoding: .utf8)
            _ = bridge.takeOutput()
            return bridge.sourceFile(file.path)
        }
        XCTAssertEqual(try check("n\u{2B2}"), 0, (bridge.takeOutput() ?? "") + script.text)
        XCTAssertNotEqual(try check("n"), 0, "the check can fail")
        _ = bridge.takeOutput()

        // more states allowed for than there are names: RevBayes would refuse the file, so it is left out
        word.numberOfCountStates = 6
        script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("stateLabels=6"), script.text)
        XCTAssertFalse(script.text.contains("stateNames"), script.text)
    }

    func testAGapInATableOfCountsIsKeptApartFromACountThatIsNotKnown() throws {
        // the segments of a word in three languages, as numbers: "-" where a language has no segment, "?" where it is not known
        let text = "A\t0\t-\t3\nB\t0\t?\t3\nC\t-\t5\t3\n"
        let table = directory.appendingPathComponent("word.tsv")
        try text.write(to: table, atomically: true, encoding: .utf8)
        let word = try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(table).first)
        XCTAssertEqual(word.dataType, .NaturalNumbers)
        XCTAssertEqual(word.numberOfCountStates, 6, "one more than the greatest count: neither a gap nor a missing count is a count")
        let first = try XCTUnwrap(word.getTaxonData(name: "A") as? TaxonDataContinuous)
        let second = try XCTUnwrap(word.getTaxonData(name: "B") as? TaxonDataContinuous)
        XCTAssertTrue(TaxonDataContinuous.isGap(first.variables[1]))
        XCTAssertTrue(second.variables[1].isNaN)
        XCTAssertFalse(TaxonDataContinuous.isGap(second.variables[1]), "a missing count is not a gap")
        XCTAssertFalse(TaxonDataContinuous.isGap(first.variables[0]), "a count is not a gap")
        // shown as they were written
        XCTAssertEqual(first.characterDataString(), "0 - 3")
        XCTAssertEqual(second.characterDataString(), "0 ? 3")
        // a copy of a row keeps its gaps
        XCTAssertEqual((first.copy() as? TaxonDataContinuous)?.characterDataString(), "0 - 3")

        // written for RevBayes as it was read
        let written = directory.appendingPathComponent("written.tsv")
        try word.writeDataFile(dataFileURL: written)
        XCTAssertEqual(try String(contentsOf: written, encoding: .utf8), text)

        // and a document that is saved and opened again has the gaps still
        let saved = NSKeyedArchiver.archivedData(withRootObject: word)
        let opened = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: saved) as? DataMatrix)
        let again = directory.appendingPathComponent("again.tsv")
        try opened.writeDataFile(dataFileURL: again)
        XCTAssertEqual(try String(contentsOf: again, encoding: .utf8), text)

        // RevBayes reads the table that was written
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("gaps.Rev")
        try "clear()\nword <- readCharacterDataDelimited(\"\(written.path)\", stateLabels=6, type=\"NaturalNumbers\", delimiter=\"\\t\", header=FALSE)\nprint(word.ntaxa())\n"
            .write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, bridge.takeOutput() ?? "")
    }

    func testTablesOfCountsOnOnePlateAreReadWithTheSameNumberOfStates() throws {
        // two words: the first has the segments 0 to 3 only, the second 0 to 7; the model has 10 segments
        let words = directory.appendingPathComponent("words")
        try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
        try "A\t0\t1\t3\nB\t0\t-\t3\nC\t2\t1\t3\nD\t2\t1\t-\n".write(to: words.appendingPathComponent("word_1.tsv"), atomically: true, encoding: .utf8)
        try "A\t7\t1\nB\t7\t5\nC\t6\t1\nD\t-\t1\n".write(to: words.appendingPathComponent("word_2.tsv"), atomically: true, encoding: .utf8)
        let read = try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(words)
        XCTAssertEqual(read.map { $0.matrixName }, ["word_1", "word_2"])
        XCTAssertEqual(read.map { $0.numberOfCountStates }, [4, 8])
        model.alignedDataMatrices = read
        let imported = model.readRev("""
        n_states <- 10
        n_words <- 2
        for (i in 1:n_words) {
            data[i] = readCharacterDataDelimited("words/word_" + i + ".tsv", type="NaturalNumbers", stateLabels=n_states, header=FALSE)
        }
        taxa <- data[1].taxa()
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10))
        Q <- fnJC(n_states)
        for (i in 1:n_words) {
            word[i] ~ dnPhyloCTMC(tree=psi, Q=Q, type="NaturalNumbers")
            word[i].clamp( data[i] )
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // (the script's number of states reaches the tables one at a time, as they are read: here it is put on
        // the second only, so that the first, which the tree takes its taxa from, has to be given it too)
        read[0].stateLabels = ""
        read[1].numberOfCountStates = 10
        XCTAssertEqual(read.map { $0.numberOfCountStates }, [4, 10])

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        for name in ["data_1", "data_2"] {
            XCTAssertTrue(script.text.contains("\(name) <- readCharacterDataDelimited(\"\(directory.path)/\(name).tsv\", stateLabels=10, type=\"NaturalNumbers\", delimiter=\"\\t\", header=FALSE)"), script.text)
        }
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("data_1.tsv"), encoding: .utf8), "A\t0\t1\t3\nB\t0\t-\t3\nC\t2\t1\t3\nD\t2\t1\t-\n")

        // RevBayes builds the model on the two tables
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("words.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    /// Two tables of counts in a folder of their own, read as the words of a model.
    func readWords(_ first: String, _ second: String) throws -> [DataMatrix] {
        let words = directory.appendingPathComponent("words")
        try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
        try first.write(to: words.appendingPathComponent("word_1.tsv"), atomically: true, encoding: .utf8)
        try second.write(to: words.appendingPathComponent("word_2.tsv"), atomically: true, encoding: .utf8)
        let read = try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(words)
        XCTAssertEqual(read.map { $0.matrixName }, ["word_1", "word_2"])
        return read
    }

    func testTaxaWrittenOutByNameAndAMonitorOfEachElementAreKept() throws {
        model.alignedDataMatrices = try readWords("A\t0\t1\t3\nB\t0\t-\t3\nC\t2\t1\t3\nD\t2\t1\t-\n", "A\t7\t1\nB\t7\t5\nC\t6\t1\nD\t-\t1\n")
        let imported = model.readRev("""
        moves = VectorMoves()
        monitors = VectorMonitors()
        n_states <- 10
        n_words <- 2
        taxa <- v(taxon("A"), taxon("B"), taxon("C"), taxon("D"))
        n_branches <- 2 * taxa.size() - 3
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10))
        moves.append( mvBranchLengthScale(psi, weight=n_branches) )
        Q <- fnJC(n_states)
        for (i in 1:n_words) {
            data[i] = readCharacterDataDelimited("words/word_" + i + ".tsv", type="NaturalNumbers", stateLabels=n_states, header=FALSE)
            word[i] ~ dnPhyloCTMC(tree=psi, Q=Q, type="NaturalNumbers")
            word[i].clamp( data[i] )
            monitors.append( mnJointConditionalAncestralState(tree=psi, ctmc=word[i], type="NaturalNumbers", filename="output/states_" + i + ".txt", printgen=5) )
        }
        mymodel = model(psi)
        monitors.append( mnModel(filename="output/words.log", printgen=5) )
        monitors.append( mnFile(psi, filename="output/words.trees", printgen=5) )
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=20)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // the taxa are kept as they are written, and their number is known to the script
        let model = try ModelRevGenerator(model: self.model, dataDirectory: directory).generate().text
        XCTAssertTrue(model.contains("psi ~ dnUniformTopologyBranchLength(taxa=v(taxon(\"A\"), taxon(\"B\"), taxon(\"C\"), taxon(\"D\")), "), model)
        XCTAssertEqual(try node("psi").preferredMoves?.map { $0.weight }, [5])
        // the monitor of each word is one monitor of the variable
        let settings = try XCTUnwrap(self.model.scriptAnalysis)
        XCTAssertEqual(settings.customMonitors.map { $0.revName }, ["mnJointConditionalAncestralState"])
        XCTAssertEqual(settings.customMonitors.first?.arguments, ["tree": "psi", "ctmc": "word", "type": "NaturalNumbers"])
        XCTAssertEqual(settings.customMonitors.first?.every, 5)

        // it is made for each element when the analysis is written, with a file for each
        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: self.model, type: .purple)))
        let analysisScript = try sampler.script(outputDirectory: directory)
        for (matrix, url) in analysisScript.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let written = analysisScript.text
        let lines = written.components(separatedBy: "\n")
        let loop = try XCTUnwrap(lines.firstIndex(of: "for (monitor_index in 1:2) {"), written)
        XCTAssertTrue(lines[loop + 1].hasPrefix("    monitors.append( mnJointConditionalAncestralState(tree=psi, type=\"NaturalNumbers\", ctmc=word[monitor_index], filename="), written)
        XCTAssertTrue(lines[loop + 1].hasSuffix("samples_mnJointConditionalAncestralState_1_element_\" + monitor_index + \".txt\", printgen=5) )"), written)
        XCTAssertEqual(lines[loop + 2], "}")
        // (a variable that is not on a plate is given as it is)
        XCTAssertTrue(MCMC.takesOneVariable(Parameter(name: "ctmc", type: "AbstractHomologousDiscreteCharacterData", dimension: 0, description: "")))
        XCTAssertFalse(MCMC.takesOneVariable(Parameter(name: "x", type: "Real", dimension: 1, description: "")))

        // and RevBayes takes it
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("words.Rev")
        try written.write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + written)
        for element in 1...2 {
            let recorded = try String(contentsOf: directory.appendingPathComponent("samples_mnJointConditionalAncestralState_1_element_\(element).txt"), encoding: .utf8)
            XCTAssertTrue(recorded.hasPrefix("Iteration\t") && recorded.contains("\tend_1\t"), String(recorded.prefix(100)))
            XCTAssertEqual(recorded.components(separatedBy: "\n").filter { !$0.isEmpty }.count, 6, "the names, and the samples of generations 0 to 20")
        }
    }

    func testTheMovesOfAnObservedVariableOnAPlateAreWrittenForEachElement() throws {
        model.alignedDataMatrices = try readWords("A\t0\t1\t3\nB\t0\t1\t3\nC\t2\t1\t3\nD\t2\t1\t3\n", "A\t7\t1\t4\nB\t7\t5\t4\nC\t6\t1\t4\nD\t6\t1\t4\n")
        let imported = model.readRev("""
        moves = VectorMoves()
        n_states <- 10
        taxa <- v(taxon("A"), taxon("B"), taxon("C"), taxon("D"))
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10))
        Q <- fnJC(n_states)
        for (i in 1:2) {
            data[i] = readCharacterDataDelimited("words/word_" + i + ".tsv", type="NaturalNumbers", stateLabels=n_states, header=FALSE)
            word[i] ~ dnPhyloCTMCDASiteIID(tree=psi, Q=Q, type="NaturalNumbers", nSites=3)
            word[i].clamp( data[i] )
            moves.append( mvCharacterHistory(ctmc=word[i], qmap_site=Q, graph="node", proposal="rejection", weight=2) )
        }
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        // the tips are observed; the histories along the branches of each word are still sampled, by the move of the script
        XCTAssertEqual(try node("word").preferredMoves?.map { $0.revName }, ["mvCharacterHistory"])
        let lines = try ModelRevGenerator(model: model, dataDirectory: directory).generate().lines
        let text = lines.joined(separator: "\n")
        let clamp = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("    word[i].clamp(") }, text)
        let move = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("    moves.append( mvCharacterHistory(word[i], weight=2.0, ") }, text)
        let end = try XCTUnwrap(lines[clamp...].firstIndex(of: "}"), text)
        XCTAssertTrue(lines[move].contains("qmap_site=Q") && lines[move].contains("graph=\"node\""), text)
        XCTAssertTrue(clamp < move && move < end, "the move of each element is in the loop of the plate, after the element is observed\n" + text)
        XCTAssertEqual(lines.filter { $0.contains("mvCharacterHistory") }.count, 1, text)
        // without the moves of the model, as the MCMC Tool asks for it with moves of its own, the move is still there
        let generator = ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false)
        generator.includePreferredMoves = true
        let own = try generator.generate().lines
        XCTAssertEqual(own.filter { $0.hasPrefix("    moves.append( mvCharacterHistory(word[i], ") }.count, 1, own.joined(separator: "\n"))
    }

    func testOneVectorIsFilledFromTwoLoopsByACounter() throws {
        let imported = model.readRev("""
        n_obs <- 2
        n_hid <- 3
        for (i in 1:n_obs) {
            obs[i] ~ dnExponential(1.0)
        }
        for (j in 1:n_hid) {
            hid[j] ~ dnExponential(1.0)
        }
        for (j in 1:n_hid) {
            for (i in 1:n_obs) {
                index = i+(j*n_obs)-n_obs
                rate[index] := obs[i] * hid[j]
            }
        }
        total := sum(rate)
        y ~ dnExponential(total)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // on both plates, and numbered by the formula of the counter
        let rate = try node("rate")
        XCTAssertEqual(rate.elementIndex, "((@index2@ + (@index1@ * 2)) - 2)")
        XCTAssertEqual(model.plates.filter { $0.contains(node: rate) }.count, 1)
        XCTAssertNil(try node("obs").elementIndex)
        XCTAssertNil(model.nodes.first { $0.parameterName == "index" })

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("rate[(k + (j * 2)) - 2] := obs[k] * hid[j]"), script.text)
        XCTAssertTrue(script.text.contains("total := sum(rate)") || script.text.contains("sum(x=rate)"), script.text)

        // RevBayes fills one vector of six rates
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("counter.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(y)\nif (rate.size() != 6) { stop_here_wrong_size() }\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)

        // it is kept with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: rate)) as? ModelNode)
        XCTAssertEqual(copy.elementIndex, rate.elementIndex)
    }

    func testVectorsGoOnFromOneAnotherInOneLoop() throws {
        let imported = model.readRev("""
        n <- 4
        var <- v(1.0, 2.0, 3.0, 4.0, 5.0)
        sd ~ dnExponential(1.0)
        beta ~ dnNormal(0, 1.0)
        log_rate[1] ~ dnUniform(-10.0, 10.0)
        expected[1] := log_rate[1]
        rate[1] := exp( log_rate[1] )
        for (i in 1:n) {
            index = i+1
            expected[i] := log_rate[i] + beta * ln( var[index] / var[i] )
            log_rate[index] ~ dnNormal( mean=expected[i], sd=sd )
            rate[index] := exp( log_rate[index] )
        }
        total := sum(rate)
        y ~ dnExponential(total)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // each pass draws the element after its own, from what the pass works out of the one before
        XCTAssertEqual(try node("log_rate").elementIndex, "(@index1@ + 1)")
        XCTAssertNil(try node("expected").elementIndex)
        // the element the loop defines again is what the loop makes it
        XCTAssertNil(model.nodes.first { $0.parameterName == "expected[1]" })
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "log_rate[1]" })
        // the two are drawn as depending on each other
        let expected = try node("expected"), logRate = try node("log_rate")
        func dependsOn(_ node: ModelNode, _ other: ModelNode, seen: [ModelNode] = []) -> Bool {
            let parents = model.edges.filter { $0.to === node }.compactMap { $0.from as? ModelNode }.filter { parent in !seen.contains { $0 === parent } }
            return parents.contains { $0 === other } || parents.contains { dependsOn($0, other, seen: seen + [node]) }
        }
        XCTAssertTrue(dependsOn(logRate, expected))
        XCTAssertTrue(dependsOn(expected, logRate))

        // written in one loop, in the order of a pass
        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let lines = script.text.components(separatedBy: "\n")
        let first = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("    expected[i] := ") }, script.text)
        let second = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("    log_rate[i + 1] ~ dnNormal(mean=expected[i]") }, script.text)
        let third = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("    rate[i + 1] := exp(") }, script.text)
        XCTAssertLessThan(first, second, script.text)
        XCTAssertLessThan(second, third, script.text)
        let opened = try XCTUnwrap(lines[..<first].lastIndex { $0.hasPrefix("for (i in 1:4) {") }, script.text)
        // (what only follows from them has a loop of its own, after theirs)
        XCTAssertFalse(lines[opened..<second].contains("}"), "one loop holds the two that go on from one another\n" + script.text)
        XCTAssertNil(model.nodes.first { ($0.parameterName ?? "").hasPrefix("expected_1_") }, "nothing is left of the element the loop defines again")

        // RevBayes builds it: five rates, the first given and four that the loop makes
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("together.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(y)\nif (rate.size() != 5) { stop_here_wrong_size() }\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    func testARangeOfNumbersIsAVector() throws {
        let imported = model.readRev("""
        n <- 4
        times <- 10 * (1:n) / n
        steps <- abs( -2.0 * seq(1, 7, 2) )
        a ~ dnDirichlet(times)
        b ~ dnDirichlet(steps)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(((try node("times").constantValue as? TypeBundle)?.value as? [NSNumber])?.map { $0.doubleValue }, [2.5, 5, 7.5, 10])
        XCTAssertEqual(((try node("steps").constantValue as? TypeBundle)?.value as? [NSNumber])?.map { $0.doubleValue }, [2, 6, 10, 14])
    }

    func testAModelInPiecesIsAllOfItsPieces() throws {
        // priors side by side, with nothing between them, and one piece of two variables
        let imported = model.readRev("""
        moves = VectorMoves()
        unif ~ dnUniform(37, 55)
        moves.append( mvSlide(unif, weight=1.0) )
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        scaled ~ dnExponential(rate)
        moves.append( mvScale(scaled, weight=1.0) )
        alone <- 3.0
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        // a variable of each piece that is sampled; not the constant that stands alone
        XCTAssertEqual(script.anyVariable, "unif, rate")

        // RevBayes finds every variable its moves work on
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("pieces.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=3)\n")
            .write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)

        // a model in one piece is named by one variable, as before
        let whole = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        whole.readRev("rate ~ dnExponential(10)\nscaled ~ dnExponential(rate)")
        XCTAssertEqual(try ModelRevGenerator(model: whole, dataDirectory: directory, includeMoves: false).generate().anyVariable, "rate")
    }

    func testAVariableGivenAValueAndNoMoveIsHeldAtIt() throws {
        // a calibration: the difference between an age and its bounds is held at nought
        let imported = model.readRev("""
        moves = VectorMoves()
        age ~ dnUniform(20, 30)
        moves.append( mvSlide(age, weight=1.0) )
        calibration ~ dnUniform(age - 28.5, age - 15.0)
        calibration.setValue(0)
        free ~ dnExponential(1.0)
        free.setValue(2.0)
        moves.append( mvScale(free, weight=1.0) )
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // a difference can be negative: the variable is any real number, not a probability
        XCTAssertEqual(try node("calibration").node.type, "Real")
        XCTAssertEqual(try node("calibration").preferredMoves?.count, 0)
        XCTAssertEqual(try node("free").preferredMoves?.count, 1)

        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertFalse(script.text.contains("(calibration, weight"), script.text)
        XCTAssertTrue(script.text.contains("calibration.setValue(0)"), script.text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("held.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=3)\n")
            .write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)

        // where a move of the script was not understood, a variable without one keeps the usual moves
        let other = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        other.readRev("""
        moves = VectorMoves()
        a ~ dnExponential(1.0)
        a.setValue(1.0)
        b ~ dnExponential(1.0)
        moves.append( mvScale(b, weight=1.0) )
        moves.append( mvScale(weight=1.0) )
        """)
        XCTAssertNil(other.nodes.first { $0.parameterName == "a" }?.preferredMoves)
        // nor is a variable held that a joint move acts on
        let third = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        third.readRev("""
        moves = VectorMoves()
        a ~ dnExponential(1.0)
        a.setValue(1.0)
        b ~ dnExponential(1.0)
        moves.append( mvScale(b, weight=1.0) )
        joint = mvUpDownScale(weight=2.0)
        joint.addVariable(a, up=TRUE)
        joint.addVariable(b, up=FALSE)
        moves.append( joint )
        """)
        XCTAssertNil(third.nodes.first { $0.parameterName == "a" }?.preferredMoves)
        XCTAssertEqual(third.scriptAnalysis?.jointMoves.first?.summary, "a \u{2191}, b \u{2193}")
    }

    func testTheSeedOfAScriptIsKeptWithTheModel() throws {
        model.readRev("seed(3)\nrate ~ dnExponential(10)\nscaled ~ dnExponential(rate)")
        XCTAssertEqual(model.seed, 3)
        XCTAssertEqual(try ModelRevGenerator(model: model, dataDirectory: directory).generate().seed, 3)
        // it is written when the model is exported, and read back
        let written = try model.revScript().text
        XCTAssertTrue(written.contains("\nseed(3)\n"), written)
        let second = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        second.readRev(written)
        XCTAssertEqual(second.seed, 3)
        // and saved with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: model)) as? Model)
        XCTAssertEqual(copy.seed, 3)
        // a script that sets none leaves none
        model.readRev("rate ~ dnExponential(10)")
        XCTAssertNil(model.seed)
        XCTAssertFalse(try model.revScript().text.contains("seed("))
    }

    /// Alignments read in a loop, beside one that is read on its own; and a loop that says what
    /// the elements of a variable are observed to be, where an earlier loop (read pass by pass,
    /// for a condition on its index) made each element a variable of its own. Each element is
    /// observed to be the alignment of its pass, and the alignment read on its own is not taken
    /// for one of those of the loop.
    func testElementsDefinedOneByOneAreObservedToBeTheAlignmentOfTheirPass() throws {
        var all = [matrix!]
        for name in ["gene_1", "gene_2"] {
            let file = directory.appendingPathComponent(name + ".nex")
            try MCMCToolTests.alignment.write(to: file, atomically: true, encoding: .utf8)
            all.append(try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(file).first))
        }
        model.alignedDataMatrices = all
        let first = try XCTUnwrap(all.first?.matrixName)
        let script = """
        dat_fp = "data/"
        alone = readDiscreteCharacterData(dat_fp + "\(first).nex")
        num_loci = 2
        for (i in 1:num_loci) {
            mol_fn[i] = dat_fp + "gene_" + i + ".nex"
            dat_mol[i] = readDiscreteCharacterData(mol_fn[i])
        }
        taxa <- alone.taxa()
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        for (i in 1:num_loci) {
            if (i == 1) {
                rate[i] <- 1.0
            } else {
                rate[i] ~ dnGamma(2,2)
            }
            kappa[i] ~ dnExponential(1.0)
            Q[i] := fnK80(kappa[i])
            x_mol[i] ~ dnPhyloCTMC(tree=psi, Q=Q[i], branchRates=rate[i], type="DNA")
        }
        for (i in 1:num_loci) {
            x_mol[i].clamp(dat_mol[i])
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertNil(model.nodes.first { $0.parameterName == "x_mol" }, "each element is a variable of its own")
        for pass in 1...2 {
            let observed = (try node("x_mol[\(pass)]").observedValue as? TypeBundle)?.value as? DataMatrix
            XCTAssertNotNil(observed, "x_mol[\(pass)] is observed")
            XCTAssertTrue(observed === all[pass], "x_mol[\(pass)] is observed to be gene_\(pass), not \(observed?.matrixName ?? "nothing")")
        }
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("x_mol[1].clamp(data_2)"), written.text)
        XCTAssertTrue(written.text.contains("x_mol[2].clamp(data_3)"), written.text)
        XCTAssertFalse(written.sampledVariables.contains { $0.name.hasPrefix("x_mol") }, "what is observed is not sampled")
    }

    func testAPartOfTheDataCanBeSeveralAlignmentsPutTogether() throws {
        // three alignments of the same taxa; the second and third make one part
        var all = [matrix!]
        for name in ["locus2", "locus3"] {
            let file = directory.appendingPathComponent(name + ".nex")
            try MCMCToolTests.alignment.write(to: file, atomically: true, encoding: .utf8)
            all.append(try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(file).first))
        }
        model.alignedDataMatrices = all
        let script = """
        filenames <- v("data/a.nex", "data/locus2.nex", "data/locus3.nex")
        for (i in 1:3){
           data[i] = readDiscreteCharacterData(filenames[i])
        }
        n_data_subsets <- 2
        data_partition[1] = data[1]
        data_partition[2] = concatenate(data[2],data[3])
        taxa <- data[1].taxa()
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        for (i in 1:n_data_subsets) {
            kappa[i] ~ dnExponential(1.0)
            Q[i] := fnK80(kappa[i])
        }
        for (i in 1:n_data_subsets) {
            phyloSeq[i] ~ dnPhyloCTMC(tree=psi, Q=Q[i], type="DNA")
            phyloSeq[i].clamp(data_partition[i])
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let expression = try XCTUnwrap(try node("phyloSeq").observedDataExpression)
        XCTAssertTrue(expression.isEachPart)
        XCTAssertEqual(expression.matrices.count, 3)
        XCTAssertEqual(expression.partTemplates, ["", "concatenate(@1@, @2@)"])

        // kept with the document
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: expression)) as? DataExpression)
        XCTAssertEqual(kept.partTemplates, expression.partTemplates)

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("data_parts[1] <- data_1"), written.text)
        XCTAssertTrue(written.text.contains("data_parts[2] <- concatenate(data_2, data_3)"), written.text)
        XCTAssertTrue(written.text.contains(".clamp(data_parts["), written.text)
        XCTAssertEqual(written.dataFiles.count, 3, "every alignment is written, those of the part put together too")
    }

    /// A summary of regional features with the files it names, in a folder; the summary names them from where a script would be run.
    private func writeRegionalFeatures(times: Int = 1) throws -> URL {
        let folder = directory.appendingPathComponent("hawaii")
        var summary = "time_index,feature_index,feature_relationship,feature_type,feature_path\n"
        for time in 1...times {
            let sub = times == 1 ? "" : "time\(time)/"
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true)
            for (kind, relationship, type, count) in [("cw", "within", "categorical", 2), ("qw", "within", "quantitative", 1),
                                                      ("cb", "between", "categorical", 1), ("qb", "between", "quantitative", 1)] {
                for number in 1...count {
                    let name = "\(sub)\(kind)_feature\(number).csv"
                    let text = relationship == "within" ? "A,B,C\n1,0,\(time)\n" : "A,B,C\n0,1,2\n1,0,nan\n2,\(time),0\n"
                    try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
                    summary += "\(time),\(number),\(relationship),\(type),./data/hawaii/\(name)\n"
                }
            }
        }
        try "index,mean_age,start_age,end_age,feature_dir\n1,1.2,1.3,1.1,time1\n".write(to: folder.appendingPathComponent("age_summary.csv"), atomically: true, encoding: .utf8)
        try "Not a table at all.\n".write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try summary.write(to: folder.appendingPathComponent("feature_summary.csv"), atomically: true, encoding: .utf8)
        return folder
    }

    func testRegionalFeaturesAreReadWithTheFilesTheirSummaryNames() throws {
        let folder = try writeRegionalFeatures(times: 2)
        let reader = ReadNumbers(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        // the folder that holds them: the summary, its files, and the other tables beside it
        let read = try reader.readNumberDataTask(folder)
        let features = try XCTUnwrap(read.regionalFeatures.first)
        XCTAssertEqual(features.features.count, 10)
        XCTAssertEqual(features.times, 2)
        XCTAssertEqual(features.count(relationship: "within", type: "categorical", time: 2), 2)
        XCTAssertEqual(features.count(relationship: "between", type: "quantitative", time: 1), 1)
        // each file is found under the folder of the summary, by the end of the path the summary gives
        XCTAssertEqual(features.features.first?.name, "time1/cw_feature1.csv")
        // the files are tables to look at, and so is the table of ages, whose last column is words
        XCTAssertTrue(read.tables.contains { $0.fileName == "time2/cb_feature1.csv" })
        let ages = try XCTUnwrap(read.tables.first { $0.fileName == "age_summary.csv" })
        XCTAssertEqual(ages.rows.first?[1], 1.2)
        XCTAssertTrue(ages.rows.first?.last?.isNaN ?? false)

        // the summary alone brings its files too
        XCTAssertEqual(try reader.readNumberDataTask(folder.appendingPathComponent("feature_summary.csv")).regionalFeatures.first?.features.count, 10)
        // a summary whose files are not there says which
        try FileManager.default.removeItem(at: folder.appendingPathComponent("time2/qw_feature1.csv"))
        XCTAssertThrowsError(try RegionalFeatures(summary: folder.appendingPathComponent("feature_summary.csv"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("time2/qw_feature1.csv"), error.localizedDescription)
        }

        // kept with the document, and written out for RevBayes with a summary that names the files where they are
        let data = NumberData()
        data.append(data: read)
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: data)) as? NumberData)
        XCTAssertEqual(kept.regionalFeatures.first?.features.count, 10)
        let out = directory.appendingPathComponent("written")
        let summary = try XCTUnwrap(kept.regionalFeatures.first).write(into: out)
        let lines = try String(contentsOf: summary, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(lines[1], "1,1,within,categorical,\(out.path)/feature_1.csv")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("feature_1.csv"), encoding: .utf8), "A,B,C\n1,0,1\n")
    }

    func testAModelTakesRegionalFeaturesAsRevBayesReadsThem() throws {
        let script = """
        geo_features <- readRegionalFeatures("./data/hawaii/feature_summary.csv", delimiter=",", nonexistent_region_token="nan")
        geo_features.normalize("within")
        geo_features.normalize("between")
        feature_CW <- geo_features.get("within","categorical",1)
        feature_QW <- geo_features.get("within","quantitative",1)
        for (i in 1:feature_CW.size()) {layer_CW[i] <- feature_CW[i].get()}
        for (i in 1:feature_QW.size()) {layer_QW[i] <- feature_QW[i].get()}
        sigma_dist = dnNormal(0,1)
        for (i in 1:feature_CW.size()) sigma_w[i] ~ sigma_dist
        for (i in 1:feature_QW.size()) phi_w[i] ~ sigma_dist
        m_w := fnFeatureInformedRates(layer_CW, layer_QW, sigma_w, phi_w, null_rate=0)
        """
        // with no features connected, the script waits for them
        let waiting = model.readRev(script)
        XCTAssertTrue(waiting.notes.contains { $0.needsData && $0.reason.contains("regional features") }, waiting.notesText)
        XCTAssertTrue(waiting.notes.allSatisfy { $0.needsData }, waiting.notesText)

        let reader = ReadNumbers(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        reader.numberData.append(data: try reader.readNumberDataTask(try writeRegionalFeatures()))
        analysis.tools.append(reader)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .readnumbers)))
        XCTAssertNotNil(model.inputFeatures)

        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // as many of each parameter as there are features of its kind
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("sigma_w")) }?.upperRange, 2)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("phi_w")) }?.upperRange, 1)
        // the function takes the features by the names the script gave them
        let rates = try node("m_w")
        XCTAssertEqual(rates.distributionParameters.compactMap { ($0 as? RevLiteral)?.text }, ["layer_CW", "layer_QW"])
        XCTAssertEqual(model.featureLines.first, "geo_features <- readRegionalFeatures(\"@features@\", delimiter=\",\", nonexistent_region_token=\"nan\")")
        XCTAssertTrue(model.featureLines.contains("geo_features.normalize(\"between\")"))

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let summary = directory.appendingPathComponent("features/feature_summary.csv").path
        XCTAssertTrue(written.text.contains("geo_features <- readRegionalFeatures(\"\(summary)\", delimiter"), written.text)
        XCTAssertTrue(written.text.contains("for (i in 1:feature_CW.size()) { layer_CW[i] <- feature_CW[i].get() }"), written.text)
        XCTAssertTrue(written.text.contains("m_w := fnFeatureInformedRates(") && written.text.contains("=layer_CW,") && written.text.contains("=layer_QW,"), written.text)
        try written.writeTreeFiles()
        XCTAssertTrue(FileManager.default.fileExists(atPath: summary))

        // RevBayes reads the features and makes the rates
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let file = directory.appendingPathComponent("features.Rev")
        try ("clear()\n" + written.text + "\nprint(m_w)\n").write(to: file, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(file.path)\")")
        // (the rates are there to be worked with: a variable that is not there is an error)
        bridge.sendParser("rates_check <- m_w[1]")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result)

        // kept with the document; and without the features the model says what it lacks
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: model)) as? Model)
        XCTAssertEqual(copy.featureLines, model.featureLines)
        analysis.arrows.removeAll()
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate())
    }

    func testFeaturesOfEachTimeSliceAreTakenOnAPlateOverTheTimeSlices() throws {
        let reader = ReadNumbers(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        reader.numberData.append(data: try reader.readNumberDataTask(try writeRegionalFeatures(times: 2)))
        analysis.tools.append(reader)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .readnumbers)))
        let script = """
        num_times <- 2
        geo_features <- readRegionalFeatures("./data/hawaii/feature_summary.csv", delimiter=",", nonexistent_region_token="nan")
        geo_features.normalize("within")
        for (i in 1:num_times) {
            feature_CW[i] <- geo_features.get("within","categorical",i)
            feature_QW[i] <- geo_features.get("within","quantitative",i)
            for (j in 1:feature_CW[i].size()) {
                layer_CW[i][j] <- feature_CW[i][j].get()
            }
            for (j in 1:feature_QW[i].size()) {
                layer_QW[i][j] <- feature_QW[i][j].get()
            }
        }
        for (i in 1:feature_CW[1].size()) sigma_w[i] ~ dnNormal(0,1)
        for (i in 1:feature_QW[1].size()) phi_w[i] ~ dnNormal(0,1)
        for (t in 1:num_times) {
            m_w[t] := fnFeatureInformedRates(layer_CW[t], layer_QW[t], sigma_w, phi_w, null_rate=0)
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("sigma_w")) }?.upperRange, 2)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("m_w")) }?.upperRange, 2)
        XCTAssertEqual(try node("m_w").distributionParameters.compactMap { ($0 as? RevLiteral)?.text }, ["layer_CW[@plate@]", "layer_QW[@plate@]"])

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("for (i in 1:2) {\n    feature_CW[i] <- geo_features.get(\"within\", \"categorical\", i)"), written.text)
        XCTAssertTrue(written.text.contains("for (j in 1:feature_CW[i].size()) { layer_CW[i][j] <- feature_CW[i][j].get() }"), written.text)
        try written.writeTreeFiles()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let file = directory.appendingPathComponent("features.Rev")
        try ("clear()\n" + written.text + "\nprint(m_w)\n").write(to: file, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(file.path)\")")
        // (the rates are there to be worked with: a variable that is not there is an error)
        bridge.sendParser("rates_check <- m_w[1]")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result)
    }

    func testPartOfTheValueAVariableHasInEachPassOfAPlate() throws {
        let script = """
        rate ~ dnExponential(1.0)
        for (t in 1:2) {
            m[t] ~ dnDirichlet(v(1,1,1))
        }
        for (k in 1:2) {
            x[k] := rate * m[k][1]
        }
        for (k in 1:2) {
            for (i in 1:3) {
                y[k][i] := rate * m[k][i]
            }
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // the first number of the vector of each pass, taken in another loop over the same passes
        XCTAssertTrue(try node("x").distributionParameters.contains { ($0 as? RevLiteral)?.text == "m[@plate@][1]" })
        // each number in turn, in a loop further in
        XCTAssertTrue(try node("y").distributionParameters.contains { ($0 as? RevLiteral)?.text == "m[@index1@][@plate@]" })
        // and they are drawn as depending on the variable
        XCTAssertTrue(model.edges.contains { $0.from === (try? node("m")) && $0.to === (try? node("x")) })

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("m[i][1]") || written.text.contains("m[j][1]") || written.text.contains("m[k][1]"), written.text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let file = directory.appendingPathComponent("parts.Rev")
        try ("clear()\n" + written.text + "\n").write(to: file, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(file.path)\")")
        bridge.sendParser("check <- y[2][3] + x[1]")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)
    }

    func testAnElementThatIsAFunctionUnderAConditionOnTheIndexAndAConstantOtherwise() throws {
        let script = """
        for (j in 1:3) {
            r[j] ~ dnExponential(1.0)
        }
        for (i in 1:20) {
            if (i <= 3) {
                mu[i] := r[i]
            } else {
                mu[i] <- abs(0)
            }
        }
        for (i in 1:20) {
            nu[i] <- abs(0)
            if (i <= 3) nu[i] := r[i]
        }
        for (k in 1:2) {
            for (i in 1:20) {
                if (i <= 3) {
                    w[k][i] := r[i]
                } else {
                    w[k][i] <- abs(0)
                }
            }
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // each is one variable on a plate over all twenty, with its condition and what it is otherwise
        for name in ["mu", "nu"] {
            let found = try node(name)
            XCTAssertEqual(model.plates.first { $0.contains(node: found) }?.upperRange, 20, name)
            XCTAssertEqual(found.alternative?.otherwise, "abs(0)", name)
            XCTAssertTrue(found.alternative?.condition.contains("<= 3") ?? false, name)
        }
        // a short loop around the long one is a plate too, not read pass by pass
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "w" })
        XCTAssertNil(model.nodes.first { $0.parameterName?.hasPrefix("w[1]") ?? false })
        XCTAssertEqual(try node("w").alternative?.otherwise, "abs(0)")

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("} else {"), written.text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let file = directory.appendingPathComponent("condition.Rev")
        try ("clear()\n" + written.text + "\n").write(to: file, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(file.path)\")")
        bridge.sendParser("check <- mu[2] + mu[20] + nu[1] + nu[19] + w[2][3] + w[1][20]")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)
    }

    func testNumbersPutIntoChosenPlacesOfVectors() throws {
        let script = """
        n <- 6
        base <- rep(0, n)
        allowed <- [ 2, 5 ]
        for (i in 1:allowed.size()) {
            j = allowed[i]
            base[j] <- 1
        }
        freqs <- simplex(base)
        p_in <- Probability(3/4)
        p_out <- Probability(1/8)
        poorly <- [ 6 ]
        for (i in 1:n) {
            rho[1][i] <- p_in
        }
        for (i in poorly) {
            rho[1][i] <- p_out
        }
        x ~ dnCategorical(freqs)
        y ~ dnDirichlet(rho[1])
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // the two places the loop chose hold all the weight
        let freqs = try XCTUnwrap((try node("freqs").constantValue as? TypeBundle)?.value as? [NSNumber]).map { $0.doubleValue }
        XCTAssertEqual(freqs, [0, 0.5, 0, 0, 0.5, 0])
        // the row was filled number by number, and one number given again
        let row = try XCTUnwrap((try node("rho[1]").constantValue as? TypeBundle)?.value as? [NSNumber]).map { $0.doubleValue }
        XCTAssertEqual(row, [0.75, 0.75, 0.75, 0.75, 0.75, 0.125])

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let file = directory.appendingPathComponent("places.Rev")
        try ("clear()\n" + written.text + "\n").write(to: file, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(file.path)\")")
        bridge.sendParser("check <- y[6] + x")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)
    }

    /// What the RevBayes core offers, set against what the Model Tool can make of it: written to a
    /// file (core-audit.txt, with what the core says of its workspace in core-workspace.txt) to be read.
    /// It asserts little; it is a list to work from.
    func testAuditOfWhatTheCoreOffers() throws {
        let catalog = RevBayesCatalog.shared
        try XCTSkipUnless(catalog.isFromCore, "The catalog is not from the core.")
        func spelled(_ type: String, _ dimension: Int) -> String { return type + String(repeating: "[]", count: dimension) }
        func hasVariable(_ type: String, _ dimension: Int) -> Bool { return catalog.variables.contains { $0.type == type && $0.dimension == dimension } }
        // what a parameter can be given: a variable of the graph of a type it accepts, or one of the things the Model Tool gives by hand
        func variableFits(_ parameter: Parameter) -> Bool {
            return catalog.variables.contains { parameter.accepts(type: $0.type, superclasses: catalog.superclasses(of: $0.type), dimension: $0.dimension) }
        }
        func givenByHand(_ parameter: Parameter) -> Bool {
            return ["String", "Bool"].contains(parameter.type) || ModelRevGenerator.isTaxa(parameter) || parameter.type.hasPrefix("Distribution")
        }
        // what makes each type: a distribution or a function that gives it
        var makers: [String: Int] = [:]
        for made in catalog.distributions + catalog.functions { makers[spelled(made.domain, made.domainDimension ?? 0), default: 0] += 1 }
        func canBeMade(_ parameter: Parameter) -> Bool {
            let accepted = [parameter.type] + parameter.acceptedTypes
            return makers.keys.contains { key in
                let dimension = key.components(separatedBy: "[]").count - 1
                let type = key.replacingOccurrences(of: "[]", with: "")
                return accepted.contains(type) && false || parameter.accepts(type: type, superclasses: catalog.superclasses(of: type), dimension: dimension)
            }
        }

        var report = "WHAT THE CORE OFFERS\n"
        report += "\(catalog.variables.count) variable types, \(catalog.distributions.count) distributions, \(catalog.functions.count - catalog.methods.count) functions, "
            + "\(catalog.methods.count) methods, \(catalog.moves.count) moves, \(catalog.monitors.count) monitors\n"

        for (title, list) in [("DISTRIBUTIONS", catalog.distributions), ("FUNCTIONS", catalog.functions.filter { $0.methodName == nil }), ("METHODS", catalog.methods)] {
            var noVariable: [String] = []
            var noValue: [String: [String]] = [:]      // by the type of the parameter: who asks for it
            for made in list {
                if !hasVariable(made.domain, made.domainDimension ?? 0) {
                    noVariable.append("\(made.revName) gives \(spelled(made.domain, made.domainDimension ?? 0))")
                }
                for parameter in made.parameters where !parameter.isOptional && !parameter.isEllipsis {
                    if !variableFits(parameter) && !givenByHand(parameter) {
                        noValue[spelled(parameter.type, parameter.dimension), default: []].append("\(made.revName)(\(parameter.name))")
                    }
                }
            }
            report += "\n\(title): \(list.count)\n"
            report += "  give a type the Model Tool has no variable for: \(noVariable.count)\n" + noVariable.sorted().map { "    " + $0 + "\n" }.joined()
            report += "  need a value of a type no variable of the graph has, and that is not given by hand: \(Set(noValue.values.flatMap { $0 }.map { $0.components(separatedBy: "(")[0] }).count)\n"
            for (type, askers) in noValue.sorted(by: { $0.value.count > $1.value.count }) {
                report += "    \(type): \(askers.count)  \(Array(Set(askers)).sorted().prefix(12).joined(separator: ", "))\(Set(askers).count > 12 ? ", ..." : "")\n"
            }
        }

        // types that only a parameter asks for and nothing makes
        var askedOnly: [String: Int] = [:]
        for made in catalog.distributions + catalog.functions {
            for parameter in made.parameters where !parameter.isOptional && !canBeMade(parameter) && !givenByHand(parameter) {
                askedOnly[spelled(parameter.type, parameter.dimension), default: 0] += 1
            }
        }
        report += "\nTYPES A PARAMETER ASKS FOR THAT NO DISTRIBUTION OR FUNCTION GIVES (they come from data, files or the analysis)\n"
        report += askedOnly.sorted { $0.value > $1.value }.map { "    \($0.key): \($0.value)\n" }.joined()

        // moves: the types that are drawn from distributions and have no move that takes them alone
        var noMove: [String: [String]] = [:]
        for distribution in catalog.distributions {
            let dimension = distribution.domainDimension ?? 0
            if catalog.moveNames(forType: distribution.domain, dimension: dimension).isEmpty {
                noMove[spelled(distribution.domain, dimension), default: []].append(distribution.revName)
            }
        }
        report += "\nMOVES: \(catalog.moves.count)\n"
        report += "  types drawn from distributions that no move takes on its own: \(noMove.count)\n"
        for (type, from) in noMove.sorted(by: { $0.key < $1.key }) {
            report += "    \(type): \(Array(Set(from)).sorted().prefix(10).joined(separator: ", "))\n"
        }
        let joint = catalog.moves.filter { $0.parameters.filter { !$0.isOptional }.count != 1 }
        report += "  moves that need more than one thing (or none), so are not offered for a single variable: \(Set(joint.map { $0.revName }).count)\n"
        report += "    " + Array(Set(joint.map { $0.revName })).sorted().joined(separator: ", ") + "\n"

        report += "\nMONITORS: \(catalog.monitors.count)\n    " + Array(Set(catalog.monitors.map { $0.revName })).sorted().joined(separator: ", ") + "\n"

        report += "\nALL NAMES\n"
        report += "distributions: " + Array(Set(catalog.distributions.map { $0.revName })).sorted().joined(separator: " ") + "\n"
        report += "functions: " + Array(Set(catalog.functions.filter { $0.methodName == nil }.map { $0.revName })).sorted().joined(separator: " ") + "\n"
        report += "moves: " + Array(Set(catalog.moves.map { $0.revName })).sorted().joined(separator: " ") + "\n"
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("core-audit.txt"), atomically: true, encoding: .utf8)

        // what the core says is in its workspace: everything, the procedures that are no part of a model too
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        bridge.sendParser("clear()")
        bridge.sendParser("ls(all=TRUE)")
        try (bridge.takeOutput() ?? "").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("core-workspace.txt"), atomically: true, encoding: .utf8)
        XCTAssertGreaterThan(catalog.distributions.count, 50)
    }

    func testAScriptThatAsksForHeatedChains() throws {
        let imported = model.readRev("""
        rate ~ dnExponential(10)
        moves = VectorMoves()
        moves.append( mvScale(rate, weight=1.0) )
        monitors = VectorMonitors()
        mymodel = model(rate)
        mymcmc = mcmcmc(mymodel, monitors, moves, nruns=2, nchains=6, deltaHeat=0.05, swapInterval=3)
        mymcmc.run(generations=1000)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(imported.analysis.runs, 2)
        XCTAssertNil(imported.analysis.checkpointEvery)
        XCTAssertEqual(model.readRev("rate ~ dnExponential(10)\nmymodel = model(rate)\nmymcmc = mcmc(mymodel, monitors, moves)\nmymcmc.run(generations=1000, checkpointFile=\"output/x.state\", checkpointInterval=250)\n").analysis.checkpointEvery, 250)
        XCTAssertEqual(imported.analysis.chains, 6)
        XCTAssertEqual(imported.analysis.heatStep, 0.05)
        XCTAssertEqual(imported.analysis.swapEvery, 3)
        // without a number of chains RevBayes makes four; a plain chain is one
        XCTAssertEqual(model.readRev("rate ~ dnExponential(10)\nmymodel = model(rate)\nmymcmc = mcmcmc(mymodel, monitors, moves)\n").analysis.chains, 4)
        XCTAssertEqual(model.readRev("rate ~ dnExponential(10)\nmymodel = model(rate)\nmymcmc = mcmc(mymodel, monitors, moves)\n").analysis.chains, 1)
        // kept with the Model Tool
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: imported.analysis)) as? RevAnalysisSettings)
        XCTAssertEqual(kept.chains, 6)
        XCTAssertEqual(kept.heatStep, 0.05)
    }

    func testAScriptThatGivesItsChainRulesToStopBy() throws {
        let imported = model.readRev("""
        rate ~ dnExponential(10)
        moves = VectorMoves()
        moves.append( mvScale(rate, weight=1.0) )
        monitors = VectorMonitors()
        monitors.append( mnModel(filename="output/x.log", printgen=10) )
        mymodel = model(rate)
        mymcmc = mcmc(mymodel, monitors, moves, nruns=2)
        stopping_rules[1] = srMinESS(250, file = "output/x.log", freq = 5000)
        stopping_rules[2] = srGelmanRubin(1.01, file = "output/x.log", freq = 5000)
        stopping_rules[3] = srMaxTime(2, unit="hours")
        stopping_rules[4] = srMaxIteration(80000)
        mymcmc.run(rules = stopping_rules)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(imported.analysis.stopAtESS, 250)
        XCTAssertEqual(imported.analysis.stopAtPSRF, 1.01)
        XCTAssertEqual(imported.analysis.stopAfterMinutes, 120)
        XCTAssertEqual(imported.analysis.checkEvery, 5000)
        XCTAssertEqual(imported.analysis.generations, 80000, "the most generations is the length of the chain")
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: imported.analysis)) as? RevAnalysisSettings)
        XCTAssertEqual(kept.stopAtPSRF, 1.01)
        XCTAssertEqual(kept.checkEvery, 5000)
        // a rule the MCMC Tool has no setting for is said to be left out
        let other = model.readRev("rate ~ dnExponential(10)\nmymodel = model(rate)\nrules[1] = srGeweke(prob=0.05, file=\"x.log\", freq=100)\n")
        XCTAssertTrue(other.notes.contains { $0.reason.contains("srGeweke") }, other.notesText)
    }

    func testAScriptThatLeavesItsDataOut() throws {
        let script = "rate ~ dnExponential(10)\nx ~ dnExponential(rate)\nx.clamp(0.3)\nmymodel = model(rate)\n"
        XCTAssertNil(model.readRev(script + "mymcmc = mcmc(mymodel, monitors, moves)\nmymcmc.run(generations=100)\n").analysis.ignoresData)
        let prior = model.readRev(script + "mymodel.ignoreAllData()\nmymcmc = mcmc(mymodel, monitors, moves)\nmymcmc.run(generations=100)\n")
        XCTAssertTrue(prior.notes.isEmpty, prior.notesText)
        XCTAssertEqual(prior.analysis.ignoresData, true)
        XCTAssertEqual((try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: prior.analysis)) as? RevAnalysisSettings)).ignoresData, true)
        // as scripts for older versions of RevBayes said it
        XCTAssertEqual(model.readRev(script + "mymcmc = mcmc(mymodel, monitors, moves)\nmymcmc.run(generations=100, underPrior=TRUE)\n").analysis.ignoresData, true)
        // part of the data left out is said not to be taken
        let part = model.readRev(script + "mymodel.ignoreData(x)\n")
        XCTAssertTrue(part.notes.contains { $0.reason.contains("ignoreData") }, part.notesText)
        // a script that says nothing else of its analysis is still heard
        XCTAssertFalse(model.readRev(script + "mymodel.ignoreAllData()\n").analysis.isEmpty)
    }

    func testAFileOfVariantsIsReadAsAnAlignment() throws {
        let file = directory.appendingPathComponent("small.vcf")
        let vcf = "##fileformat=VCFv4.2\n##contig=<ID=chr1>\n#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tind1\tind2\tind3\n"
            + "chr1\t101\t.\tA\tG\t.\tPASS\t.\tGT\t0|0\t0|1\t1|1\n"
            + "chr1\t202\t.\tC\tT\t.\tPASS\t.\tGT\t0|1\t0|0\t1|1\n"
            + "chr1\t303\t.\tG\tA\t.\tPASS\t.\tGT\t1|1\t0|0\t0|0\n"
        try vcf.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(DataMatrix.isVariantFile(file))
        XCTAssertFalse(DataMatrix.isVariantFile(directory.appendingPathComponent("primates.nex")))
        // two sequences for each sample, one for each chromosome: 0 the reference allele, 1 the other
        let reader = ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let read = try XCTUnwrap(try reader.readMatrixDataTask(file).first)
        XCTAssertEqual(read.matrixName, "small")
        XCTAssertEqual(read.dataType, .Standard)
        XCTAssertEqual(read.taxonNames, ["ind1_A", "ind1_B", "ind2_A", "ind2_B", "ind3_A", "ind3_B"])
        XCTAssertEqual(read.getNumCharacters().1, 3)
        XCTAssertEqual((read.getTaxonData(name: "ind2_B") as? TaxonDataStandard)?.characterDataString(), "100")
        XCTAssertEqual((read.getTaxonData(name: "ind3_A") as? TaxonDataStandard)?.characterDataString(), "110")

        // a script that reads the variants takes the alignment, and RevBayes works out the likelihood of the model
        model.alignedDataMatrices = [read]
        let imported = model.readRev("""
        variants <- readVCF("data/small.vcf")
        taxa <- variants.taxa()
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        Q <- fnJC(2)
        seq ~ dnPhyloCTMC(tree=psi, Q=Q, type="Standard")
        seq.clamp(variants)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let scriptFile = directory.appendingPathComponent("variants.Rev")
        try ("clear()\n" + written.text + "\nmymodel = model(psi)\ncheck <- seq.lnProbability()\n").write(to: scriptFile, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(scriptFile.path)\")")
        bridge.sendParser("check2 <- check + 0")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)

        // a script that asks for the bases is told how the tool holds the variants
        let asDNA = model.readRev("variants <- readVCF(\"data/small.vcf\", type=\"DNA\")\ntaxa <- variants.taxa()\npsi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))\n")
        XCTAssertTrue(asDNA.notes.contains { $0.reason.contains("reads its variants as DNA") }, asDNA.notesText)
    }

    func testAFileOfAlleleCountsIsReadAndTakenByAModel() throws {
        // four populations, six sites: the counts of A, C, G and T in each
        let counts = """
        COUNTSFILE NPOP 4 NSITES 6
        CHROM POS Gorilla Human Chimp Orang
        chr1 101 6,0,0,0 4,2,0,0 6,0,0,0 6,0,0,0
        chr1 102 0,6,0,0 0,6,0,0 0,5,1,0 0,6,0,0
        chr1 103 0,0,6,0 0,0,6,0 0,0,6,0 3,0,3,0
        chr1 104 0,0,0,6 0,0,0,6 0,0,0,6 0,0,0,6
        chr2 201 6,0,0,0 6,0,0,0 2,0,0,4 6,0,0,0
        chr2 202 0,6,0,0 0,6,0,0 0,6,0,0 0,6,0,0

        """
        let file = directory.appendingPathComponent("apes.cf")
        try counts.write(to: file, atomically: true, encoding: .utf8)
        let reader = ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let read = try XCTUnwrap(try reader.readMatrixDataTask(file).first)
        // the populations are its taxa; for each site it shows how many chromosomes were sampled
        XCTAssertTrue(read.isAlleleCounts)
        XCTAssertEqual(read.taxonNames, ["Gorilla", "Human", "Chimp", "Orang"])
        XCTAssertEqual(read.getNumCharacters().1, 6)
        XCTAssertEqual((read.getTaxonData(name: "Human") as? TaxonDataContinuous)?.variables, [6, 6, 6, 6, 6, 6])
        XCTAssertEqual(read.alleleCountsText, counts)
        XCTAssertEqual(read.virtualPopulationSize, 10)
        // a table of counts of another kind is still that
        XCTAssertNil(DataMatrix.alleleCounts(at: try { () -> URL in
            let other = directory.appendingPathComponent("chromosomes.tsv")
            try "A\t12\nB\t14\n".write(to: other, atomically: true, encoding: .utf8)
            return other
        }()))

        model.alignedDataMatrices = [read]
        let script = """
        N <- 4
        allele_counts <- readPoMoCountFile("data/apes.cf", virtualPopulationSize=N)
        taxa <- allele_counts.taxa()
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        for (i in 1:12) {
            mu[i] ~ dnExponential(10.0)
        }
        for (i in 1:4) {
            phi[i] ~ dnExponential(1.0)
        }
        Q := fnPoMoKN(K=4, N=N, mu=mu, phi=phi)
        seq ~ dnPhyloCTMC(tree=psi, Q=Q, type="PoMo")
        seq.clamp(allele_counts)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(read.virtualPopulationSize, 4, "the size of the virtual population the script reads the counts with")

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("data_1 <- readPoMoCountFile(\"\(directory.appendingPathComponent("data_1.cf").path)\", virtualPopulationSize=4)"), written.text)
        XCTAssertTrue(written.text.contains("type=\"PoMo\""), written.text)
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("data_1.cf"), encoding: .utf8), counts, "the file goes to RevBayes as it was read")

        // (The script is not run here: the RevBayes this is built with stops, taking the tests with it, when
        // readPoMoCountFile reads any counts file. See DataMatrix.revBayesReadsAlleleCounts.) An MCMC Tool
        // says so and does not start.
        XCTAssertFalse(DataMatrix.revBayesReadsAlleleCounts)
        let chain = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(chain)
        analysis.arrows.append(try XCTUnwrap(Connection(to: chain, from: model, type: .purple)))
        XCTAssertTrue(chain.settingsProblems().contains { $0.contains("allele counts") }, "\(chain.settingsProblems())")
        XCTAssertNoThrow(try chain.script(outputDirectory: directory), "the script can still be written")

        // kept with the document: the file, and the size it is read with
        let copy = try JSONDecoder().decode(DataMatrix.self, from: try JSONEncoder().encode(read))
        XCTAssertEqual(copy.alleleCountsText, counts)
        XCTAssertEqual(copy.virtualPopulationSize, 4)
    }

    func testAFolderOfAlignmentsIsAllTheAlignmentsConnected() throws {
        // a second alignment of the same taxa
        let secondFile = directory.appendingPathComponent("locus2.nex")
        try MCMCToolTests.alignment.write(to: secondFile, atomically: true, encoding: .utf8)
        let second = try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(secondFile).first)
        model.alignedDataMatrices = [matrix, second]
        let script = """
        data = readDiscreteCharacterData("data/")
        data_concatenated = concatenate( data )
        num_loci = data.size()
        num_species <- data[1].ntaxa()
        taxa <- data[1].taxa()
        num_branches <- 2 * num_species - 3
        topology ~ dnUniformTopology(taxa)
        for (i in 1:num_branches) {
            bl[i] ~ dnExponential(10.0)
        }
        phylogeny := treeAssembly(topology, bl)
        for (i in 1:num_loci) {
            pi[i] ~ dnDirichlet(v(1,1,1,1))
            pi[i].setValue( data[i].getEmpiricalBaseFrequencies() )
            kappa[i] ~ dnExponential(1.0)
            kappa[i].setValue(2.0)
            Q[i] := fnHKY(kappa[i], pi[i])
        }
        Q_all <- fnJC(4)
        seq ~ dnPhyloCTMC(tree=phylogeny, Q=Q_all, type="DNA")
        seq.clamp(data_concatenated)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("pi")) }?.upperRange, 2, "as many loci as alignments")
        XCTAssertEqual(try node("seq").observedDataExpression?.template, "concatenate(@0@, @1@)")
        XCTAssertEqual(try node("pi").startingValue?.valueString, "@part@.getEmpiricalBaseFrequencies()")

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("seq.clamp(concatenate(data_1, data_2))"), written.text)
        XCTAssertTrue(written.text.contains("pi[j].setValue(data_parts[j].getEmpiricalBaseFrequencies())"), written.text)
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("folder.Rev")
        try ("clear()\n" + written.text + "\nmymodel = model(\(written.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + written.text)

        // with no alignment connected, the model waits for them
        let bare = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let waiting = bare.readRev(script)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notes.contains { $0.needsData }, waiting.notesText)
    }

    func testAlignmentsOfDifferentTaxaAreOneModelOfAllTheTaxa() throws {
        // two loci: the second lacks the first taxon of the first, and has one the first lacks
        func locus(_ name: String, _ taxa: [String]) throws -> DataMatrix {
            let file = directory.appendingPathComponent(name)
            let rows = taxa.enumerated().map { "\($1)  \(["ACGTACGTAC", "ACGTACGTAA", "ACGAACGTAC", "CCGTACGTAC", "ACGTACTTAC"][$0 % 5])" }.joined(separator: "\n")
            try "#NEXUS\nbegin data;\ndimensions ntax=\(taxa.count) nchar=10;\nformat datatype=DNA missing=? gap=-;\nmatrix\n\(rows)\n;\nend;\n".write(to: file, atomically: true, encoding: .utf8)
            return try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(file).first)
        }
        let first = try locus("one.nex", ["A", "B", "C", "D"])
        let second = try locus("two.nex", ["B", "C", "D", "E"])
        model.alignedDataMatrices = [first, second]
        let imported = model.readRev("""
        tmp_data = readDiscreteCharacterData("data/")
        supermatrix = concatenate( tmp_data, merge="union" )
        n_data_subsets = tmp_data.size()
        all_taxa <- supermatrix.taxa()
        for ( i in 1:n_data_subsets ) {
            data[i] = tmp_data[i]
            data[i].addMissingTaxa( all_taxa )
        }
        taxa = data[1].taxa()
        num_taxa = taxa.size()
        num_branches = 2 * num_taxa - 3
        topology ~ dnUniformTopology(taxa)
        for (i in 1:num_branches) {
            bl[i] ~ dnExponential(10.0)
        }
        psi := treeAssembly(topology, bl)
        Q <- fnJC(4)
        for ( i in 1:n_data_subsets ) {
            seq[i] ~ dnPhyloCTMC(tree=psi, Q=Q, type="DNA")
            seq[i].clamp( data[i] )
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertTrue(model.unitesTaxa)
        // a branch for each of the five taxa there are in all, not the four of one alignment
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("bl")) }?.upperRange, 7)

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let lines = script.text.components(separatedBy: "\n")
        let united = try XCTUnwrap(lines.firstIndex { $0 == "taxa_all <- concatenate(data_1, data_2, merge=\"union\").taxa()" }, script.text)
        XCTAssertEqual(Array(lines[(united + 1)...(united + 4)]), ["data_1.addMissingTaxa(taxa_all)", "data_2.addMissingTaxa(taxa_all)", "taxa_1 <- data_1.taxa()", "taxa_2 <- data_2.taxa()"], script.text)
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("united.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)

        // saved with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: model)) as? Model)
        XCTAssertTrue(copy.unitesTaxa)
    }

    func testTheSizeOfAVectorAFunctionMakes() throws {
        let imported = model.readRev("""
        num_cats = 5
        beta_scale ~ dnLognormal( 0.0, sd=2*0.587405 )
        cats := fnDiscretizeBeta(beta_scale, beta_scale, num_cats)
        for (i in 1:cats.size()) {
            Q[i] := fnF81(simplex(abs(1-cats[i]), cats[i]))
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("Q")) }?.upperRange, 5)
        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("cats.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(beta_scale)\nif (Q.size() != 5) { stop_here_wrong_size() }\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    func testDataIsCutByNumberOfStatesInALoopThatCounts() throws {
        // five characters: three of two states, two of three
        let file = directory.appendingPathComponent("morph.nex")
        try "#NEXUS\nbegin data;\ndimensions ntax=4 nchar=5;\nformat datatype=Standard symbols=\"012\" missing=? gap=-;\nmatrix\nA 00102\nB 01110\nC 10021\nD 11002\n;\nend;\n"
            .write(to: file, atomically: true, encoding: .utf8)
        let morpho = try XCTUnwrap(try ReadData(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis).readMatrixDataTask(file).first)
        model.alignedDataMatrices = [morpho]
        let script = """
        morpho <- readDiscreteCharacterData("data/morph.nex")
        taxa <- morpho.names()
        phylogeny ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        n_max_states <- 4
        idx = 1
        morpho_bystate[1] <- morpho
        for (i in 2:n_max_states) {
            morpho_bystate[i] <- morpho
            morpho_bystate[i].setNumStatesPartition(i)
            nc = morpho_bystate[i].nchar()
            if (nc > 0) {
                q[idx] <- fnJC(i)
                m_morph[idx] ~ dnPhyloCTMC(tree=phylogeny, Q=q[idx], nSites=nc, type="Standard")
                m_morph[idx].clamp(morpho_bystate[i])
                idx = idx + 1
            }
        }
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // a variable for the characters of two states and one for those of three; none of four
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "m_morph[1]" })
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "m_morph[2]" })
        XCTAssertNil(model.nodes.first { $0.parameterName == "m_morph[3]" })
        XCTAssertEqual(try node("m_morph[2]").observedDataExpression?.partModifiers, [[".setNumStatesPartition(3)"]])
        // (a variable may be called as a command is: q)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "q[1]" })

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains(".setNumStatesPartition(2)"), written.text)
        XCTAssertTrue(written.text.contains(".setNumStatesPartition(3)"), written.text)
        XCTAssertTrue(written.text.contains("nSites=m_morph_1__nSites") || written.text.contains("nSites="), written.text)
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let run = directory.appendingPathComponent("bystate.Rev")
        try ("clear()\n" + written.text + "\nmymodel = model(phylogeny)\n").write(to: run, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(run.path), 0, (bridge.takeOutput() ?? "") + written.text)

        // without the data, the conditions wait for it
        let bare = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        let waiting = bare.readRev(script)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notes.contains { $0.needsData }, waiting.notesText)
    }

    func testADistributionMovedByAVariable() throws {
        // the age a fossil is observed to have: younger than the node it calibrates, by an exponential amount
        let imported = model.readRev("""
        age ~ dnUniform(5, 10)
        obs_age ~ age - dnExponential(1.0)
        obs_age.clamp(1.84)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let observed = try node("obs_age")
        XCTAssertEqual(observed.distributionTransform?.text, "age - @dist@")
        XCTAssertEqual(observed.distribution?.revName, "dnExponential")
        XCTAssertEqual(observed.node.type, "Real", "moved about, it can be any number")
        XCTAssertTrue(model.edges.contains { $0.to === observed && ($0.from as? ModelNode)?.parameterName == "age" })
        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("obs_age ~ age - dnExponential(lambda=obs_age_lambda)"), script.text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("moved.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(age)\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: observed)) as? ModelNode)
        XCTAssertEqual(copy.distributionTransform?.text, "age - @dist@")
    }

    func testCountsAndConditionsTheScriptWorksOutAreWorkedOut() throws {
        let imported = model.readRev("""
        n_areas = 3
        max_areas = 2
        n_states = 0
        for (k in 0:max_areas) n_states += choose(n_areas, k)
        count = 0
        count++
        ++count
        rate ~ dnExponential(1.0)
        for (i in 1:n_areas) {
            for (j in 1:n_areas) {
                er[i][j] <- 0.0
            }
            er[i][i] := rate
        }
        for (i in 1:n_states) {
            x[i] ~ dnExponential(1.0)
        }
        for (i in 1:count) {
            y[i] ~ dnExponential(1.0)
        }
        for (i in 1:4) {
            if (i == 3) {
                special ~ dnExponential(1.0)
                q[i] := special * 2
            } else {
                q[i] := rate * 2
            }
        }
        obs = [5, 3, 2]
        p ~ dnDirichlet(v(1,1,1))
        counts ~ dnMultinomial(p=p, size=10)
        counts.clamp(obs)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // 1 + 3 + 3 ways to be in at most two of three areas; a counter counted up twice
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("x")) }?.upperRange, 7)
        XCTAssertEqual(model.plates.first { $0.contains(node: try! node("y")) }?.upperRange, 2)
        // the diagonal, an element for each pass
        XCTAssertEqual(Set(model.nodes.compactMap { $0.parameterName }.filter { $0.hasPrefix("er[") }), ["er[1][1]", "er[2][2]", "er[3][3]"])
        // what one pass alone defines
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "special" })
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "q[3]" })
        // counts the script wrote out are what the variable is observed to be
        XCTAssertEqual((try node("counts").observedValue as? TypeBundle)?.valueString, "[5, 3, 2]")

        let script = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(script.text.contains("counts.clamp([5, 3, 2])"), script.text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("counts.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + script.text)
    }

    func testWhatAScriptSaysOfTheAnalysisIsKeptForTheMCMCTool() throws {
        let script = """
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        avmvn = mvAVMVN(weight=20)
        for (i in 1:3) {
            x[i] ~ dnExponential(rate)
            moves.append( mvScale(x[i], weight=1.0) )
            avmvn.addVariable(x[i])
        }
        avmvn.addVariable(rate)
        moves.append( avmvn )
        mymodel = model(rate)
        monitors.append( mnModel(filename="output/run.log", printgen=25) )
        monitors.append( mnScreen(printgen=500, rate) )
        mymcmc = mcmc(mymodel, monitors, moves, nruns=2, combine="mixed")
        mymcmc.burnin(generations=2000, tuningInterval=100)
        mymcmc.run(generations=50000)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.generations, 50000)
        XCTAssertEqual(settings.burnin, 2000)
        XCTAssertEqual(settings.tuningInterval, 100)
        XCTAssertEqual(settings.runs, 2)
        XCTAssertEqual(settings.parametersEvery, 25)
        XCTAssertEqual(settings.screenEvery, 500)
        XCTAssertEqual(settings.jointMoves.map { $0.revName }, ["mvAVMVN"])
        XCTAssertEqual(settings.jointMoves.first?.variables, ["x", "rate"], "every element of x is all of x")
        XCTAssertEqual(settings.jointMoves.first?.weight, 20)

        // an MCMC Tool that is as it was made takes them up when it is connected to the model
        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: model, type: .purple)))
        XCTAssertEqual(sampler.generations, 50000)
        XCTAssertEqual(sampler.burnin, 2000)
        XCTAssertEqual(sampler.runs, 2)
        XCTAssertEqual(sampler.monitor(.parameters).every, 25)
        XCTAssertEqual(sampler.jointMoves.count, 1)
        let written = try sampler.script(outputDirectory: directory).text
        XCTAssertTrue(written.contains("joint_move_1 = mvAVMVN(weight=20.0)"), written)
        XCTAssertTrue(written.contains("for (i in 1:3) {\n    joint_move_1.addVariable(x[i])\n}"), written)
        XCTAssertTrue(written.contains("joint_move_1.addVariable(rate)"), written)
        XCTAssertTrue(written.contains("nruns=2"), written)
        XCTAssertTrue(written.contains("mymcmc.burnin(generations=2000, tuningInterval=100)"), written)
        XCTAssertTrue(written.contains("mymcmc.run(generations=50000)"), written)

        // one the user has changed is left as it is
        let changed = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        changed.generations = 123
        analysis.tools.append(changed)
        analysis.arrows.append(try XCTUnwrap(Connection(to: changed, from: model, type: .purple)))
        XCTAssertEqual(changed.generations, 123)

        // kept with the document; a script that says nothing of the analysis leaves nothing
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: settings)) as? RevAnalysisSettings)
        XCTAssertEqual(copy.generations, 50000)
        XCTAssertEqual(copy.jointMoves.first?.variables, ["x", "rate"])
        model.readRev("rate ~ dnExponential(10)")
        XCTAssertNil(model.scriptAnalysis)
    }

    func testDistributionsGivenToDistributionsAndOtherNamesForVariables() throws {
        let imported = model.readRev("""
        MAX_AGE = 100
        H = 0.5
        ac_sigma ~ dnExponential(1)
        events ~ dnAutocorrelatedEvent(eventDistribution = dnPoisson(lambda=10),
                                       valueDistribution =[dnUniform(0.0,MAX_AGE),
                                                           dnLognormal( ln(MAX_AGE), sd=2*H )],
                                       names=["time","theta"],
                                       minNumberEvents=[0,1],
                                       autocorrelationTypes=["NONE","ACLN"],
                                       autocorrelationDependencies=["none","time"],
                                       autocorrelationSigmas=[0,ac_sigma],
                                       sort = "time")
        changePoints := events.getRealPosValues(name="time")
        interval_times := changePoints
        rate_prior = dnLognormal(0, 1)
        fraction ~ dnBeta(1, 1)
        monitors = VectorMonitors()
        monitors.append( mnFile(filename="output/times.log", interval_times, printgen=10) )
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("valueDistribution=[dnUniform(0.0, 100"), written.text)
        XCTAssertTrue(written.text.contains("dnLognormal("), written.text)
        // the other name stands for what it names, where a monitor records it
        XCTAssertEqual(model.scriptAnalysis?.customMonitors.first?.revName, "mnFile")
        XCTAssertEqual(model.scriptAnalysis?.customMonitors.first?.arguments.values.contains { $0.hasPrefix("interval_times := events.getRealPosValues(") }, true,
                       "\(model.scriptAnalysis?.customMonitors.first?.arguments ?? [:])")
        // and RevBayes takes the model
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("nested.Rev")
        try ("clear()\n" + written.text + "\nmymodel = model(\(written.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + written.text)
    }

    func testANumberOfAVectorOfNumbersCanBeChangedBeforeItIsUsed() throws {
        let imported = model.readRev("""
        n <- 4
        freqs_raw <- rep(0, n)
        freqs_raw[2] <- 1
        freqs_raw[n] <- 3
        freqs <- simplex(freqs_raw)
        x ~ dnDirichlet(freqs + 1)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("[1.0, 1.25, 1.0, 1.75]"), text)
    }

    func testTheTablesOfAReadNumbersToolCanBeLookedAt() throws {
        let times = try XCTUnwrap(NumberTable(text: "start,end\n3.7,2.2\n1.8,1.3\n0.7,0\n", fileName: "times.csv"))
        let single = try XCTUnwrap(NumberTable(text: "1 0 0 1\n", fileName: "row.txt"))
        let controller = NumberTablesWindowController(tables: [times, single], toolName: "Read Numbers")
        XCTAssertEqual(controller.popup.itemTitles, ["times.csv", "row.txt"])
        XCTAssertEqual(controller.tableView.tableColumns.map { $0.title }, ["Row", "start", "end"])
        XCTAssertEqual(controller.numberOfRows(in: controller.tableView), 3)
        func cell(_ row: Int, _ column: Int) -> String? {
            return (controller.tableView(controller.tableView, viewFor: controller.tableView.tableColumns[column], row: row) as? NSTextField)?.stringValue
        }
        XCTAssertEqual(cell(0, 0), "1")
        XCTAssertEqual(cell(0, 1), "3.7")
        XCTAssertEqual(cell(2, 2), "0", "a whole number is shown without a point")
        // the other table: no titles in its file, so the columns are numbered
        controller.popup.selectItem(at: 1)
        _ = controller.popup.sendAction(controller.popup.action, to: controller.popup.target)
        XCTAssertEqual(controller.tableView.tableColumns.map { $0.title }, ["Row", "1", "2", "3", "4"])
        XCTAssertEqual(controller.numberOfRows(in: controller.tableView), 1)
        XCTAssertEqual(cell(0, 4), "1")
        // a picture of the window, to look at
        controller.window?.appearance = NSAppearance(named: .aqua)      // (the picture has no window behind it: dark text on its white)
        controller.showWindow(nil)
        controller.popup.selectItem(at: 0)
        _ = controller.popup.sendAction(controller.popup.action, to: controller.popup.target)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        if let view = controller.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("number-tables.png"))
        }
        controller.close()
    }

    func testCountsMadeFromDataThatIsNotConnectedWaitForIt() throws {
        let empty = Analysis()
        let bare = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: empty)
        empty.tools = [bare]
        let imported = bare.readRev("""
        dat <- readDiscreteCharacterData("data/ranges.nex")
        n_areas <- dat.nchar()
        max_areas <- 2
        n_states <- 0
        for (k in 0:max_areas) n_states += choose(n_areas, k)
        rf_tmp <- rep(1, n_states)
        rf <- simplex(rf_tmp)
        x ~ dnDirichlet(rf)
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        XCTAssertFalse(imported.notes.isEmpty, "it waits for the data, and says so")
    }

    func testATableOfNumbersIsReadByTheNameOfItsFile() throws {
        let script = """
        x_obs <- readDataDelimitedFile(file="data/x.csv", header=FALSE, delimiter=",")[1]
        y_obs <- readDataDelimitedFile(file="data/y.csv", header=FALSE, delimiter=",")[1]
        beta ~ dnNormal(0, 1)
        alpha ~ dnNormal(0, 1)
        sigma ~ dnExponential(1)
        for (i in 1:x_obs.size()) {
            mu_y[i] := (beta * x_obs[i]) + alpha
            y[i] ~ dnNormal(mu_y[i], sigma)
            y[i].clamp(y_obs[i])
        }
        mymodel = model(beta)
        """
        // without the tables, the script waits for them
        let waiting = model.readRev(script)
        XCTAssertTrue(waiting.notesText.contains("Connect a Read Numbers tool that has read x.csv"), waiting.notesText)

        let table = try XCTUnwrap(NumberTable(text: "1.5, 2.5, 3.5, 4.5 \n", fileName: "x.csv"))
        XCTAssertEqual(table.rows, [[1.5, 2.5, 3.5, 4.5]])
        XCTAssertEqual(NumberTable(text: "a b\n3.7 2.2\n1.8 1.3\n", fileName: "t.txt")?.header, ["a", "b"])
        XCTAssertEqual(NumberTable(text: "3.7\t2.2\n1.8\t1.3\n", fileName: "t.txt")?.rows.count, 2)
        XCTAssertNil(NumberTable(text: "#NEXUS\nbegin data;\n", fileName: "t.nex"))
        let reader = ReadNumbers(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        reader.numberData.tables = [table, try XCTUnwrap(NumberTable(text: "2, 3, 4, 5\n", fileName: "y.csv"))]
        analysis.tools.append(reader)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .readnumbers)))
        XCTAssertEqual(model.inputTables.map { $0.fileName }, ["x.csv", "y.csv"])
        // (the function goes by three names in RevBayes: each reads the table)
        for name in ["readTable", "readDelimitedDataFile"] {
            let other = model.readRev(script.replacingOccurrences(of: "readDataDelimitedFile", with: name))
            XCTAssertTrue(other.notes.isEmpty, name + ": " + other.notesText)
            XCTAssertEqual(model.plates.first?.upperRange, 4, name)
        }
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let text = written.lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("1.5") && text.contains("4.5"), text)
        XCTAssertTrue(text.contains("mu_y_first[i] := beta * x_obs[i]"), text)
        XCTAssertTrue(text.contains("y[i].clamp(v(2, 3, 4, 5)[i])"), text)
        // and RevBayes takes it
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("table.Rev")
        try ("clear()\n" + text + "\nmymodel = model(\(written.anyVariable))\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + text)
        // kept with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: reader.numberData)) as? NumberData)
        XCTAssertEqual(copy.tables.first?.rows, [[1.5, 2.5, 3.5, 4.5]])
    }

    func testVariablesRecordedToFilesOfTheirOwnAreKeptAsMonitors() throws {
        let script = """
        THINNING = 5
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        for (i in 1:3) {
            size[i] ~ dnExponential(rate)
            moves.append( mvScale(size[i], weight=1.0) )
        }
        mymodel = model(rate)
        monitors.append( mnModel(filename="output/run.log", printgen=THINNING) )
        monitors.append( mnFile(filename="output/sizes.log", size, printgen=THINNING) )
        monitors.append( mnFile(rate, filename="output/rate.log", printgen=10, separator = TAB) )
        doubled := abs(rate * 2)
        monitors.append( mnFile(filename="output/doubled.log", doubled, printgen=10) )
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=50)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.customMonitors.map { $0.revName }, ["mnFile", "mnFile", "mnFile"])
        XCTAssertEqual(settings.customMonitors.map { $0.every }, [5, 10, 10])
        XCTAssertEqual(MCMC.partsAtTopLevel(of: "a, b := f(x, y), c[1]"), ["a", "b := f(x, y)", "c[1]"])
        XCTAssertNil(settings.treesEvery, "no tree is recorded")
        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: model, type: .purple)))
        let written = try sampler.script(outputDirectory: directory).text
        XCTAssertTrue(written.contains("monitors.append( mnFile(size, filename="), written)
        XCTAssertTrue(written.contains("samples_mnFile_1.txt\", printgen=5) )"), written)
        XCTAssertTrue(written.contains("monitors.append( mnFile(rate, filename="), written)
        // and RevBayes takes it
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("files.Rev")
        try written.write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + written)
        let recorded = try String(contentsOf: directory.appendingPathComponent("samples_mnFile_1.txt"), encoding: .utf8)
        XCTAssertTrue(recorded.hasPrefix("Iteration") && recorded.contains("size[1]\tsize[2]\tsize[3]"), String(recorded.prefix(200)))
    }

    func testWhatAScriptLeavesOutOfItsParametersAndItsThreadsAreKeptForTheMCMCTool() throws {
        let imported = model.readRev("""
        setOption("numThreads", 2)
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1) )
        for (i in 1:3) {
            size[i] ~ dnExponential(rate)
            moves.append( mvScale(size[i], weight=1) )
        }
        mymodel = model(rate)
        monitors.append( mnModel(filename="output/run.log", printgen=5, exclude=["size"]) )
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=50)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.parametersExclude, ["size"])
        XCTAssertEqual(settings.threads, 2)
        XCTAssertFalse(settings.isEmpty)
        // kept with the document
        let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: try NSKeyedArchiver.archivedData(withRootObject: settings, requiringSecureCoding: false)) as? RevAnalysisSettings)
        XCTAssertEqual(kept.parametersExclude, ["size"])
        XCTAssertEqual(kept.threads, 2)

        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: model, type: .purple)))
        let written = try sampler.script(outputDirectory: directory).text
        XCTAssertEqual(sampler.parametersExclude, ["size"])
        XCTAssertEqual(sampler.threads, min(2, MCMC.mostThreads))
        XCTAssertTrue(written.contains("samples.log\", printgen=5, exclude=[\"size\"]) )"), written)
        XCTAssertEqual(written.contains("setOption(\"numThreads\", 2, save=FALSE)"), MCMC.coreHasThreads && MCMC.mostThreads > 1, written)
        // and RevBayes takes it
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("leftout.Rev")
        try written.write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + written)
        let names = (try String(contentsOf: directory.appendingPathComponent("samples.log"), encoding: .utf8).components(separatedBy: "\n").first ?? "").components(separatedBy: "\t")
        XCTAssertTrue(names.contains("rate"), "\(names)")
        XCTAssertFalse(names.contains { $0.hasPrefix("size") }, "\(names)")
    }

    func testAPowerPosteriorAnalysisOfAScriptIsKeptForTheMCMCTool() throws {
        let script = """
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        mymodel = model(rate)
        monitors.append( mnScreen(printgen=100) )
        pow_p = powerPosterior(mymodel, moves, monitors, "output/model1.out", cats=127, sampleFreq=10)
        pow_p.burnin(generations=5000,tuningInterval=200)
        pow_p.run(generations=2000)
        ss = steppingStoneSampler(file="output/model1.out", powerColumnName="power", likelihoodColumnName="likelihood")
        ss.marginal()
        ps = pathSampler(file="output/model1.out", powerColumnName="power", likelihoodColumnName="likelihood")
        ps.marginal()
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.marginal, ["cats": "127", "sampleFreq": "10", "burnin": "5000", "generations": "2000"])
        XCTAssertNil(settings.generations, "the run of the power posterior analysis is not that of a chain")
        XCTAssertNil(settings.burnin)
        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: model, type: .purple)))
        XCTAssertTrue(sampler.marginal.isEnabled)
        XCTAssertTrue(sampler.marginal.insteadOfChain, "the script samples no chain")
        XCTAssertEqual(sampler.marginal.stones, 127)
        XCTAssertEqual(sampler.marginal.generations, 2000)
        XCTAssertEqual(sampler.marginal.burnin, 5000)
        XCTAssertEqual(sampler.generations, 10000, "the chain keeps its own settings")

        // data simulated from the posterior after the chain
        model.readRev(script.replacingOccurrences(of: "pow_p = powerPosterior", with: """
        monitors.append( mnStochasticVariable(filename="output/posterior.var", printgen=10) )
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=300)
        trace = readStochasticVariableTrace("output/posterior.var", delimiter=TAB)
        pps = posteriorPredictiveSimulation(mymodel, directory="output/post_sims", trace)
        pps.run(thinning=4)
        pow_p = powerPosterior
        """))
        XCTAssertEqual(model.scriptAnalysis?.predictiveThinning, 4)
        XCTAssertEqual(model.scriptAnalysis?.generations, 300, "the run of the simulation is not that of the chain")
        let simulating = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(simulating)
        analysis.arrows.append(try XCTUnwrap(Connection(to: simulating, from: model, type: .purple)))
        XCTAssertTrue(simulating.simulatesFromPosterior)
        XCTAssertEqual(simulating.simulationThinning, 4)

        // with a chain as well, both are run
        model.readRev(script.replacingOccurrences(of: "pow_p = powerPosterior", with: "mymcmc = mcmc(mymodel, monitors, moves)\nmymcmc.run(generations=300)\npow_p = powerPosterior"))
        XCTAssertEqual(model.scriptAnalysis?.generations, 300)
        XCTAssertEqual(model.scriptAnalysis?.marginal["generations"], "2000")
    }

    func testTheTreesAScriptMakesOfItsSamplesBecomeSummaryTools() throws {
        let script = """
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        mymodel = model(rate)
        monitors.append( mnModel(filename="output/run.log", printgen=10) )
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=1000)
        trace = readTreeTrace("output/run.trees", treetype="clock", burnin=0.2)
        map_tree = mapTree(trace, file="output/map.tree", conditionalAges=TRUE, mean=FALSE)
        mccTree(trace, file="output/mcc.tree")
        consensusTree(trace, file="output/con.tree", cutoff=0.75)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        XCTAssertEqual(settings.treeSummaries.map { $0["kind"] }, ["mapTree", "mccTree", "consensusTree"])
        XCTAssertEqual(settings.treeSummaries.map { $0["burnin"] }, ["0.2", "0.2", "0.2"])
        XCTAssertEqual(settings.treeSummaries[0]["options"], "conditionalAges=TRUE, mean=FALSE")

        // the tools: a Tree Set after the MCMC Tool, and a Tree Set Summary for each tree
        let sampler = MCMC(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        analysis.tools.append(sampler)
        analysis.arrows.append(try XCTUnwrap(Connection(to: sampler, from: model, type: .purple)))
        let tools = sampler.addTreeSummaryTools(for: settings)
        let treeSet = try XCTUnwrap(tools.first as? TreeSet)
        XCTAssertEqual(treeSet.burninFraction, 0.2, accuracy: 1e-9)
        let summaries = tools.compactMap { $0 as? TreeSetSummary }
        XCTAssertEqual(summaries.map { $0.kind }, [.map, .mcc, .consensus])
        XCTAssertEqual(summaries[0].options, "conditionalAges=TRUE, mean=FALSE")
        XCTAssertEqual(summaries[2].threshold, 0.75, accuracy: 1e-9)
        XCTAssertTrue(summaries.allSatisfy { $0.source === treeSet })
        XCTAssertTrue(analysis.tools.contains { $0 === summaries[1] })
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: summaries[0])) as? TreeSetSummary)
        XCTAssertEqual(copy.kind, .map)
        XCTAssertEqual(copy.options, "conditionalAges=TRUE, mean=FALSE")

        // the states sampled for the nodes of a tree, summed up after the chain
        model.readRev(script.replacingOccurrences(of: "trace = readTreeTrace", with: """
        anc_states = readAncestralStateTrace("output/states.txt")
        anc_tree = ancestralStateTree(tree=phylogeny, ancestral_state_trace_vector=anc_states, include_start_states=false, file="output/ase.tree", burnin=0.1, summary_statistic="MAP", site=1, nStates=2*2)
        maps = readAncestralStateTrace("output/maps.log")
        char_map_tree = characterMapTree(tree=phylogeny,
                         ancestral_state_trace_vector=maps,
                         character_file="output/character.tree",
                         posterior_file="output/posterior.tree",
                         burnin=0.1,
                         num_time_slices=500)
        trace = readTreeTrace
        """))
        let states = try XCTUnwrap(model.scriptAnalysis?.treeSummaries.prefix(2))
        XCTAssertEqual(states.map { $0["kind"] }, ["ancestralStateTree", "characterMapTree"])
        XCTAssertEqual(states.first?["options"], "include_start_states=FALSE, summary_statistic=\"MAP\", site=1, nStates=4")
        XCTAssertEqual(states.first?["burnin"], "0.1")
        XCTAssertEqual(states.last?["options"], "num_time_slices=500")
        XCTAssertEqual(TreeSetSummary.Kind(revName: "characterMapTree"), .characterMap)
        XCTAssertEqual(TreeSetSummary.values(of: "anc_state_1", inAnnotatedNewick: "tree TREE1 = [&R]((A[&index=1,anc_state_1=0]:1,B[&index=2,anc_state_1=1]:1)[&index=4,posterior=1.0,anc_state_1=1,anc_state_1_pp=0.75]:1,C[&index=3]:2)[&index=5,anc_state_1=0];"),
                       ["1", "0"])

        // a trace of trees read before the model is of an earlier analysis: its tree is one that is read
        let earlier = model.readRev("""
        trees = readTreeTrace("output/earlier.trees", treetype="clock")
        maptree = mapTree(trace=trees)
        rate ~ dnExponential(10)
        """)
        _ = earlier
        XCTAssertTrue(model.scriptAnalysis?.treeSummaries.isEmpty ?? true)
    }

    func testVectorsAndNestedPlates() throws {
        let imported = model.readRev("""
        alpha <- v(1, 1, 1, 1)
        pi ~ dnDirichlet(alpha)
        er ~ dnDirichlet(v(1,1,1,1,1,1))
        Q := fnGTR(er, pi)
        for (i in 1:3) {
            for (j in 1:2) {
                m[i][j] ~ dnNormal(0.0, 1.0)
            }
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(try parents("pi"), ["alpha"])
        XCTAssertEqual((try node("alpha").node as? PaletteVariable)?.dimension, 1)
        XCTAssertEqual(try parents("Q"), ["er", "pi"])
        XCTAssertEqual(model.plates.count, 2)
        let inner = try XCTUnwrap(model.plates.first { $0.contains(node: try! node("m")) })
        XCTAssertEqual(inner.upperRange, 2)
        XCTAssertEqual((inner.outerLoop as? Plate)?.upperRange, 3)
        let outer = try XCTUnwrap(inner.outerLoop)
        XCTAssertTrue(outer.frameOnCanvas.contains(inner.frameOnCanvas), "the outer plate is drawn around the inner one")
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        XCTAssertTrue(text.contains("m[i][j] ~ dnNormal("), text)
    }

    // MARK: - Methods, named distributions, moves kept in lists

    func testMethodsOfVariablesComeFromRevBayes() throws {
        let catalog = RevBayesCatalog.shared
        XCTAssertGreaterThan(catalog.methods.count, 100, "RevBayes lists the methods of its types")
        // what RevBayes says of a method: what it gives, and the types that have it
        let treeLength = try XCTUnwrap(catalog.methods.first { $0.revName == ".treeLength" })
        XCTAssertEqual(treeLength.domain, "RealPos")
        XCTAssertTrue(treeLength.parameters[0].accepts(type: "BranchLengthTree", superclasses: catalog.superclasses(of: "BranchLengthTree"), dimension: 0))
        // the methods a distribution gives its variable are listed by the application
        XCTAssertNotNil(catalog.methods.first { $0.revName == ".isReversible" })
        // each has a name of its own in a menu of functions
        XCTAssertEqual(Set(catalog.functions.map { $0.name }).count, catalog.functions.count)

        // a method that was not in the list written by hand
        let imported = model.readRev("""
        rate ~ dnExponential(1.0)
        topology ~ dnUniformTopology(v(taxon("A"), taxon("B"), taxon("C"), taxon("D")))
        tips := topology.ntips()
        """)
        if imported.notes.isEmpty {
            XCTAssertEqual(try node("tips").distribution?.revName, ".ntips")
            XCTAssertEqual(try node("tips").node.type, "Natural")
        } else {
            // (the taxa written out are more than the reader takes; the method is what is tried here)
            XCTAssertFalse(imported.notes.contains { $0.text.contains("ntips") && $0.reason.contains("methods") }, imported.notesText)
        }
    }

    func testADistributionGivenANameIsUsedWhereTheNameIs() throws {
        let imported = model.readRev("""
        rate_dist = dnExponential(10.0)
        first ~ rate_dist
        second ~ rate_dist
        scale ~ dnGamma(2.0, 4.0)
        scale.setValue( first * 2.0 )
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(try node("first").distribution?.revName, "dnExponential")
        XCTAssertEqual(try node("second").distribution?.revName, "dnExponential")
        XCTAssertNil(model.nodes.first { $0.parameterName == "rate_dist" }, "the name of a distribution is not a variable")
        // a starting value worked out from the model is kept as it is written
        XCTAssertEqual(try node("scale").startingValue?.valueString, "(first * 2.0)")
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        XCTAssertTrue(text.contains("scale.setValue((first * 2.0))"), text)
    }

    func testMovesKeptInAListAreTheMovesOfTheirVariables() throws {
        let imported = model.readRev("""
        mvi = 1
        rate ~ dnExponential(1.0)
        mv[mvi++] = mvScale(rate, lambda=0.5, weight=3)
        mv[mvi++] = mvSlide(rate, weight=1)
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        let moves = try XCTUnwrap(try node("rate").preferredMoves)
        XCTAssertEqual(moves.map { $0.revName }, ["mvScale", "mvSlide"])
        XCTAssertEqual(moves.map { $0.weight }, [3, 1])
        XCTAssertEqual(moves[0].options, "lambda=0.5")
    }

    func testSeveralValuesShortNamesAndAVariableSaidTwice() throws {
        let imported = model.readRev("""
        a ~ dnExponential(1.0)
        b ~ dnExponential(1.0)
        c ~ dnExponential(1.0)
        rates := v(a, b, c)
        also := [a, b]
        scale ~ dnGamma(2.0, 4.0)
        halved := scale / 2.0
        scale ~ dnGamma(shape=3.0, rate=4.0)
        mix ~ dnNormal(me=halved, sd=1.0)
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        // any number of values where a function says "...": each is a parameter, written without a name
        XCTAssertEqual(try parents("rates"), ["a", "b", "c"])
        XCTAssertEqual(try parents("also"), ["a", "b"])
        XCTAssertEqual((try node("rates").node as? PaletteVariable)?.dimension, 1)
        // a name cut short is the parameter that starts that way
        XCTAssertTrue(try parents("mix").contains("halved"))
        // a variable said twice: the later definition stands, and what used it before uses it still
        XCTAssertTrue(try parents("halved").contains("scale"))
        XCTAssertEqual(model.nodes.filter { $0.parameterName == "scale" }.count, 1)
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        XCTAssertTrue(text.contains("rates := v(a, b, c)"), text)
        XCTAssertTrue(text.contains("also := v(a, b)"), text)
        XCTAssertTrue(text.contains("scale ~ dnGamma(shape=scale_shape"), text)
        XCTAssertTrue(text.contains("halved := scale / "), text)
    }

    func testAMatrixFilledInOneElementAtATime() throws {
        let imported = model.readRev("""
        gain ~ dnExponential(10.0)
        loss ~ dnExponential(10.0)
        for (i in 1:2) {
            for (j in 1:2) {
                rates[i][j] <- 0.0
            }
        }
        rates[1][2] := gain
        rates[2][1] := loss
        Q := fnFreeK(rates, rescale=false)
        same := gain
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        // an element that is another variable is that variable under another name
        XCTAssertEqual(try node("rates[1][2]").distribution?.isAlias, true)
        XCTAssertEqual(try parents("rates[1][2]"), ["gain"])
        XCTAssertEqual(try parents("same"), ["gain"])
        // the matrix is used whole, and depends on what fills it
        let q = try node("Q")
        XCTAssertEqual(q.distribution?.revName, "fnFreeK")
        XCTAssertEqual(Set(model.edges.filter { $0.to === q }.compactMap { ($0.from as? ModelNode)?.parameterName }).intersection(["rates", "rates[1][2]", "rates[2][1]"]),
                       ["rates", "rates[1][2]", "rates[2][1]"])

        // written: the loop that fills the matrix, then the elements of their own, then what uses it
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        let lines = text.components(separatedBy: "\n")
        let fill = try XCTUnwrap(lines.firstIndex { $0.contains("rates[i][j] <- 0.0") }, text)
        let element = try XCTUnwrap(lines.firstIndex { $0 == "rates[1][2] := gain" }, text)
        let use = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("Q := fnFreeK(") }, text)
        XCTAssertLessThan(fill, element, text)
        XCTAssertLessThan(element, use, text)
        XCTAssertTrue(text.contains("same := gain"), text)

        // RevBayes builds it: a two-state matrix of rates
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("matrix.Rev")
        try ("clear()\n" + text + "\nmymodel = model(Q)\n").write(to: file, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(file.path), 0, (bridge.takeOutput() ?? "") + "\n" + text)
    }

    // MARK: - Out and back

    func testExportingAndReadingBackGivesTheSameModel() throws {
        model.readRev(RevImportTests.jukesCantor)
        let file = try model.exportRev(toFolder: directory.appendingPathComponent("jc"), name: "jc")
        let written = try String(contentsOf: file, encoding: .utf8)
        print(written)
        XCTAssertTrue(written.contains("data_1 <- readDiscreteCharacterData(\"data/data_1.nex\")"))
        XCTAssertTrue(written.contains("mymodel = model("))
        // the moves the script gave its variables are kept with them, and written again
        XCTAssertEqual(written.contains("moves.append("), RevImportTests.jukesCantor.contains("moves.append("))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("jc/data/data_1.nex").path))

        let second = Model(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis)
        second.alignedDataMatrices = [matrix]
        let imported = second.readRev(written)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(try second.revScript().text, written, "reading a script the Model Tool wrote gives the model it was written from")
        XCTAssertEqual(second.nodes.count, model.nodes.count)
        XCTAssertEqual(second.plates.count, model.plates.count)
        XCTAssertEqual(second.edges.count, model.edges.count)
    }

    // MARK: - The tutorial with stochastic mappings under a substitution model

    static let mappingTutorialName = "ctmc__mcmc_GTR_Gamma_Inv_Mappings"
    static let mappingTutorialData = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TutorialDocuments/data/primates_and_galeopterus_cytb.nex")
    static let mappingTutorialScript = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TutorialDocuments/runs/\(mappingTutorialName).Rev")
    static let mappingTutorialDocument = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TutorialDocuments/runs/\(mappingTutorialName).revgui")

    /// The tutorial document on stochastic mappings is what the alignment and the script make:
    /// the GTR model with gamma-distributed rates and a proportion of invariable sites, the
    /// chain of the script, and a Stochastic Mapping Tool that is given a mapping of the
    /// alignment every 500 generations, with a tool that summarizes the mappings. A short chain
    /// runs on the document, and each mapping gives the data at the tips of its tree. The
    /// document is written again when asked to, by a file called "make-mapping-tutorial" in the
    /// folder of temporary files. (The test needs a RevBayes that has mnCTMCStochasticMap.)
    func testTheStochasticMappingTutorial() throws {
        try XCTSkipUnless(Tutorials.coreHas("mnCTMCStochasticMap"), "The RevBayes this was built with has no mnCTMCStochasticMap.")
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis(name: RevImportTests.mappingTutorialName)
        RevImportTests.keptEurope4.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        data.alignedDataMatrices = try data.readMatrixDataTask(RevImportTests.mappingTutorialData)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, model]
        try model.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)))
        let notes = model.readRev(try String(contentsOf: RevImportTests.mappingTutorialScript, encoding: .utf8))
        XCTAssertTrue(notes.notes.isEmpty, notes.notesText)
        analysis.tools.append(mcmc)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))

        let matrix = try XCTUnwrap(data.alignedDataMatrices.first)
        XCTAssertEqual(data.alignedDataMatrices.count, 1)
        XCTAssertEqual(matrix.getTaxaNames().count, 23)
        XCTAssertEqual(DataFilter.rows(of: matrix).siteCount, 1102)
        XCTAssertTrue(model.isResolved)
        XCTAssertTrue(model.unusedAlignments.isEmpty)
        XCTAssertEqual(mcmc.generations, 20000, "from the script")
        XCTAssertTrue(mcmc.modelHasFixedHistories)
        XCTAssertFalse(mcmc.modelHasHistories, "the alignment is not sampled")
        XCTAssertEqual(model.scriptAnalysis?.mappingsEvery, 500, "from the mnCTMCStochasticMap of the script")
        XCTAssertFalse(mcmc.customMonitors.contains { $0.revName == "mnCTMCStochasticMap" }, "the Stochastic Mapping Tool has the monitor written: it is not kept a second time")
        // the tools of the script's summary (mapTree), and those of a complete analysis: with the
        // mappings of the script, a Stochastic Mapping Tool and a tool that summarizes them
        if let settings = model.scriptAnalysis { mcmc.addTreeSummaryTools(for: settings) }
        mcmc.addSummaryAndDiagnosisTools()
        let mappings = try XCTUnwrap(analysis.tools.compactMap { $0 as? HistorySet }.first, "a Stochastic Mapping Tool for the mappings of the alignment")
        XCTAssertEqual(mappings.every, 500, "as often as the script records them")
        let mappingSummary = try XCTUnwrap(analysis.tools.compactMap { $0 as? HistorySetSummary }.first, "a tool that summarizes the mappings")
        XCTAssertTrue(mappingSummary.source === mappings)
        XCTAssertTrue(analysis.tools.compactMap { $0 as? AlignmentSet }.isEmpty, "the alignment is fixed: there are no sampled alignments to collect")
        XCTAssertEqual(analysis.tools.compactMap { $0 as? TreeSet }.count, 1)
        XCTAssertFalse(analysis.tools.compactMap { $0 as? TreeSetSummary }.isEmpty, "the MAP tree of the script")
        XCTAssertTrue(mcmc.listsMappingsMonitor)
        for (tool, frame) in analysis.tidyToolFrames() { tool.frameOnCanvas = frame }
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)

        // what the MCMC Tool writes for RevBayes
        let place = directory.appendingPathComponent("script-mappings")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let written = try mcmc.script(outputDirectory: place).text
        for wanted in ["fnGTR(", "fnDiscretizeGamma(", "pInv=p_inv", "mnCTMCStochasticMap(ctmc=seq, ", "samples_history_1.hmap\", printgen=500)", "mnAlignment(x=seq, ", "samples_history_tree_1.htrees"] {
            XCTAssertTrue(written.contains(wanted), "no \(wanted) in the script")
        }
        XCTAssertEqual(written.components(separatedBy: "dnPhyloCTMC(").count - 1, 1, "the alignment has one distribution")
        XCTAssertFalse(written.contains("mnTKF91StochasticMap"))

        // the document that comes with the program holds the same analysis
        let file = RevImportTests.mappingTutorialDocument
        if FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("make-mapping-tutorial").path) {
            let document = Document()
            document.dataSource = DataSource(analyses: [analysis])
            try document.data(ofType: AnalysisArchivingTests.documentType).write(to: file)
            print("MAPPING TUTORIAL WRITTEN: \(file.lastPathComponent), \(analysis.tools.count) tools: \(analysis.tools.map { $0.name })")
        }
        let reopened = Document()
        try reopened.read(from: try Data(contentsOf: file), ofType: AnalysisArchivingTests.documentType)
        let kept = try XCTUnwrap(reopened.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(kept)
        XCTAssertEqual(kept.tools.map { $0.name }, analysis.tools.map { $0.name })
        XCTAssertEqual(kept.tools.map { $0.frameOnCanvas }, analysis.tools.map { $0.frameOnCanvas })
        XCTAssertTrue(AnalysisCheck.resultsToClear(in: kept).isEmpty, "the document holds no results")
        XCTAssertTrue(AnalysisCheck(analysis: kept).canRun, AnalysisCheck(analysis: kept).report)
        let sampler = try XCTUnwrap(kept.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(sampler.generations, 20000)
        let set = try XCTUnwrap(kept.tools.compactMap { $0 as? HistorySet }.first)
        XCTAssertEqual(set.every, 500)
        XCTAssertNotNil(kept.tools.compactMap { $0 as? HistorySetSummary }.first)
        let keptPlace = directory.appendingPathComponent("kept-mappings")
        try FileManager.default.createDirectory(at: keptPlace, withIntermediateDirectories: true)
        XCTAssertEqual(try sampler.script(outputDirectory: keptPlace).text.replacingOccurrences(of: keptPlace.path, with: place.path), written,
                       "the document writes the script the analysis made from the files writes")

        // it is listed with the tutorials on substitution models, unless RevBayes has no such monitor
        // (in the application the documents are in one folder with the lists of their titles and of what they need)
        let folder = directory.appendingPathComponent("tutorials-listed")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        for list in ["titles.tsv", "needs.tsv"] {
            try FileManager.default.copyItem(at: file.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(list), to: folder.appendingPathComponent(list))
        }
        let listed = Tutorials.tutorials(in: folder, has: { _ in true }).first { $0.file.lastPathComponent == file.lastPathComponent }
        XCTAssertEqual(listed?.topic, "ctmc")
        XCTAssertEqual(listed?.title, "GTR + Gamma + Invariant Sites, with Stochastic Mappings")
        XCTAssertFalse(Tutorials.tutorials(in: folder, has: { $0 != "mnCTMCStochasticMap" }).contains { $0.file.lastPathComponent == file.lastPathComponent })

        // a short chain on the document's analysis: mappings at generations 0, 500 and 1000
        sampler.generations = 1000
        sampler.burnin = 0
        let finished = expectation(description: "the analysis finishes")
        var outcome: AnalysisRunner.Outcome?
        let runner = AnalysisRunner(analysis: kept)
        let started = Date()
        runner.start { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 900)
        XCTAssertEqual(outcome, .finished, sampler.log)
        XCTAssertFalse(kept.tools.compactMap { $0 as? TreeSet }.allSatisfy { $0.trees.isEmpty }, "the chain's trees arrive at a Tree Set")
        XCTAssertEqual(set.histories.map { $0.name }, ["seq"])
        XCTAssertEqual(set.histories.first?.states, ["A", "C", "G", "T"], "each nucleotide has its own color")
        XCTAssertEqual(set.sampleCount, 3, String(sampler.log.suffix(600)))
        let histories = try XCTUnwrap(set.histories.first)
        let samples = histories.samples()
        XCTAssertEqual(samples.map { $0.iteration }, [0, 500, 1000])
        var compared = 0, substitutions = 0, sitesWithoutSubstitutions = 0
        for sample in samples {
            let tree = try XCTUnwrap(set.tree(of: histories, run: sample.run, iteration: sample.iteration), "the tree of the mapping")
            let sequences = try XCTUnwrap(sample.sequences(in: tree), "the mapping fits its tree")
            XCTAssertEqual(sample.insertions, 0)
            XCTAssertEqual(sample.deletions, 0)
            XCTAssertEqual(sample.startSequence.count, 1102, "a state for each site at the root")
            XCTAssertEqual(sample.taxa.count, 23)
            // at each tip the mapping gives the nucleotide of the data (a site with a gap, a
            // missing nucleotide or an ambiguity code has one of the nucleotides it allows)
            for (taxon, row) in zip(sample.taxa, sample.rows) {
                let node = try XCTUnwrap(tree.order.first { tree.tips[$0] == [taxon] && !tree.parents.values.contains($0) }, taxon)
                let mapped = try XCTUnwrap(sequences[node]?.map { $0.state }, taxon)
                XCTAssertEqual(mapped.count, row.count)
                for (state, datum) in zip(mapped, row) where ["A", "C", "G", "T"].contains(datum) {
                    if state != datum { XCTFail("generation \(sample.iteration), \(taxon): \(state) for \(datum)"); break }
                    compared += 1
                }
            }
            substitutions += sample.substitutions
            let changed = Set(sample.events.filter { $0.kind == .substitution }.compactMap { $0.column })
            sitesWithoutSubstitutions += 1102 - changed.count
        }
        XCTAssertGreaterThan(compared, 3 * 23 * 1000, "nearly every nucleotide of the data is known")
        XCTAssertGreaterThan(substitutions, 3 * 500)
        XCTAssertGreaterThan(sitesWithoutSubstitutions, 3 * 300, "many sites are constant")
        print("MAPPING TUTORIAL: \(substitutions) substitutions in 3 mappings, \(sitesWithoutSubstitutions) sites without one, \(compared) nucleotides compared, the chain took \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        // the summary of the mappings
        let ofAll = MappingSummarizer(histories: set.histories, burninFraction: 0).summary(scope: .alignment(0))
        XCTAssertEqual(ofAll.mappings, 3)
        XCTAssertEqual(ofAll.fixedSites, 1102)
        XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? -1, Double(substitutions) / 3, accuracy: 1e-9)
    }

    // MARK: - The tutorials on the words of Europe4 (TKF91)

    /// The folder of the project, from the place of this file.
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// The words (a table of counts for each, in the folder "words": all 326; and in the folder
    /// "words10": the first 10) and the starting tree.
    static let europe4Data = repository.appendingPathComponent("TutorialDocuments/data/europe4")
    /// The words of the tutorials. For now they are the first 10, because the analysis of all 326
    /// takes very long; for all of them the folder is "words" and the number 326, as in the scripts.
    static let europe4WordsFolder = "words10"
    static let europe4Words = 10
    /// The substitution models there is a tutorial for.
    static let europe4Models = ["F81", "GTR", "NaturalClass"]
    static func europe4Script(_ substitution: String) -> URL {
        return repository.appendingPathComponent("TutorialDocuments/runs/tkf91__europe4_\(substitution).Rev")
    }
    static func europe4Document(_ substitution: String) -> URL {
        return repository.appendingPathComponent("TutorialDocuments/runs/tkf91__europe4_\(substitution).revgui")
    }
    /// (The tools of an analysis are not written to be thrown away while others still stand.)
    static var keptEurope4: [Analysis] = []

    /// The analysis of a tutorial: a Read Data tool with the words, a Read Tree tool with
    /// the starting tree, the model of the script, and an MCMC Tool with what the script says
    /// of the chain.
    func europe4Analysis(_ substitution: String) throws -> (analysis: Analysis, data: ReadData, model: Model, mcmc: MCMC) {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis(name: "tkf91__europe4_" + substitution)
        RevImportTests.keptEurope4.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        data.alignedDataMatrices = try data.readMatrixDataTask(RevImportTests.europe4Data.appendingPathComponent(RevImportTests.europe4WordsFolder))
        let tree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try tree.read(RevImportTests.europe4Data.appendingPathComponent("tree.nwk"))
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, model]
        try model.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tree, type: .treedata)))
        if substitution == "NaturalClass" {
            // (the table that says which class rate each pair of segments has)
            let numbers = ReadNumbers(frameOnCanvas: frame, analysis: analysis)
            numbers.numberData.append(data: try numbers.readNumberDataTask(RevImportTests.europe4Data.appendingPathComponent("rate_of_pair.tsv")))
            analysis.tools.append(numbers)
            analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: numbers, type: .readnumbers)))
        }
        let notes = model.readRev(try String(contentsOf: RevImportTests.europe4Script(substitution), encoding: .utf8))
        XCTAssertTrue(notes.notes.isEmpty, notes.notesText)
        analysis.tools.append(mcmc)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        return (analysis, data, model, mcmc)
    }

    /// A small analysis under the TKF91 model: the first words of Europe4 with the script of the
    /// tutorial, on a plate as there, or the first word alone as one variable.
    func smallTKF91Analysis(words: Int, onPlate: Bool, edit: (String) -> String = { $0 }) throws -> (analysis: Analysis, model: Model, mcmc: MCMC) {
        let folder = directory.appendingPathComponent("tkf91-\(words)-\(onPlate)")
        let wordsFolder = RevImportTests.europe4WordsFolder
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(wordsFolder), withIntermediateDirectories: true)
        for word in 1...words {
            try FileManager.default.copyItem(at: RevImportTests.europe4Data.appendingPathComponent("\(wordsFolder)/word_\(word).tsv"),
                                             to: folder.appendingPathComponent("\(wordsFolder)/word_\(word).tsv"))
        }
        var script = try String(contentsOf: RevImportTests.europe4Script("F81"), encoding: .utf8)
        script = script.replacingOccurrences(of: "n_words  <- \(RevImportTests.europe4Words)", with: "n_words  <- \(words)")
        XCTAssertTrue(script.contains("n_words  <- \(words)"))
        if !onPlate {
            let start = try XCTUnwrap(script.range(of: "for (i in 1:n_words) {")), end = try XCTUnwrap(script.range(of: "\n}\n", range: start.upperBound..<script.endIndex))
            script.replaceSubrange(start.lowerBound..<end.upperBound, with: """
            data = readCharacterDataDelimited("\(wordsFolder)/word_1.tsv", type="NaturalNumbers", stateLabels=n_states, header=FALSE)
            word ~ dnPhyloTKF91(tree=psi, Q=Q, insertionRate=insertion_rate, deletionRate=deletion_rate, siteRates=site_rates, type="NaturalNumbers")
            word.clamp( data )
            moves.append( mvTKF91Alignment(word, tune=FALSE, weight=5) )

            """)
        }
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis(name: "tkf91 small")
        RevImportTests.keptEurope4.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        data.alignedDataMatrices = try data.readMatrixDataTask(folder.appendingPathComponent(wordsFolder))
        let tree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try tree.read(RevImportTests.europe4Data.appendingPathComponent("tree.nwk"))
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, model]
        try model.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tree, type: .treedata)))
        let notes = model.readRev(edit(script))
        XCTAssertTrue(notes.notes.isEmpty, notes.notesText)
        analysis.tools.append(mcmc)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        return (analysis, model, mcmc)
    }

    /// How often a script records the mappings and the alignments is kept by the MCMC Tool and
    /// saved with it: a Stochastic Mapping Tool or an Alignment Set Tool that is joined to the
    /// tool by hand later records as often, unless its number was changed.
    func testToolsJoinedByHandRecordAsOftenAsTheScript() throws {
        try XCTSkipUnless(Tutorials.coreHas("dnPhyloTKF91"), "The RevBayes this was built with has no dnPhyloTKF91.")
        let (analysis, _, mcmc) = try smallTKF91Analysis(words: 2, onPlate: true)
        XCTAssertEqual(mcmc.scriptMappingsEvery, 10, "from the mnTKF91StochasticMap of the script")
        XCTAssertEqual(mcmc.scriptAlignmentsEvery, 10, "from the mnAlignment of the script")
        // saved with the tool
        let saved = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: mcmc)) as? MCMC)
        XCTAssertEqual(saved.scriptMappingsEvery, 10)
        XCTAssertEqual(saved.scriptAlignmentsEvery, 10)
        // tools joined by hand
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let mappings = HistorySet(frameOnCanvas: frame, analysis: analysis), alignments = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        XCTAssertEqual(mappings.every, 100)
        analysis.tools += [mappings, alignments]
        analysis.arrows.append(try XCTUnwrap(Connection(to: mappings, from: mcmc, type: .histories)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: alignments, from: mcmc, type: .sampledAlignments)))
        XCTAssertEqual(mappings.every, 10)
        XCTAssertEqual(alignments.every, 10)
        XCTAssertEqual(mcmc.historiesEvery, 10)
        // a tool whose number was changed keeps it
        let other = HistorySet(frameOnCanvas: frame, analysis: analysis)
        other.every = 250
        _ = try XCTUnwrap(Connection(to: other, from: mcmc, type: .histories))
        XCTAssertEqual(other.every, 250)
    }

    /// Tables of counts that one variable on a plate is observed to be are read with the same
    /// number of states, the greatest of theirs. A rate matrix whose number of states comes from
    /// the data has that number too, whichever table is the first.
    func testARateMatrixSizedFromTheDataHasTheStatesOfEveryTableOfAPlate() throws {
        let (_, model, _) = try smallTKF91Analysis(words: 2, onPlate: true) { script in
            let frequencies = "pi ~ dnDirichlet( rep(1.0, n_states) )\nmoves.append( mvBetaSimplex(pi, weight=8) )\nQ := fnF81(pi)"
            XCTAssertTrue(script.contains(frequencies))
            return script.replacingOccurrences(of: frequencies, with: "first = readCharacterDataDelimited(\"\(RevImportTests.europe4WordsFolder)/word_1.tsv\", type=\"NaturalNumbers\", stateLabels=n_states, header=FALSE)\nQ <- fnJC(first.getStateDescriptions().size())")
                .replacingOccurrences(of: "exclude=[\"pi\"]", with: "exclude=[\"alpha\"]")
                .replacingOccurrences(of: "monitors.append( mnFile(pi, filename=\"output/frequencies.log\", printgen=10) )\n", with: "")
        }
        let matrix = try XCTUnwrap(model.nodes.first { $0.parameterName == "Q" })
        XCTAssertEqual((matrix.constantValue as? TypeBundle)?.valueString, "fnJC(" + RevLiteral.statesPlaceholder + ")")
        XCTAssertEqual(model.dataMatrices.count, 2)
        // the first table has fewer states than the second
        model.dataMatrices[0].numberOfCountStates = 30
        model.dataMatrices[1].numberOfCountStates = 84
        let text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().lines.joined(separator: "\n")
        XCTAssertEqual(text.components(separatedBy: "stateLabels=84").count - 1, 2, text)
        XCTAssertTrue(text.contains("Q <- fnJC(84)"), text)
    }

    /// The MCMC Tool gives the histories it samples to a History Set tool: for a model with an
    /// alignment under dnPhyloTKF91 it records a history of each alignment, the alignment and
    /// the tree, every so many generations, when such a tool is joined to it. Each history that
    /// arrives gives, at the tips of its tree, the alignment of its sample. (The test needs a
    /// RevBayes that has dnPhyloTKF91.)
    func testTheHistoriesOfARunArriveAtAHistorySet() throws {
        try XCTSkipUnless(Tutorials.coreHas("dnPhyloTKF91"), "The RevBayes this was built with has no dnPhyloTKF91.")
        for onPlate in [true, false] {
            let (analysis, model, mcmc) = try smallTKF91Analysis(words: onPlate ? 3 : 1, onPlate: onPlate)
            XCTAssertTrue(model.isResolved, "on a plate: \(onPlate)")
            XCTAssertEqual(mcmc.outlets.map { $0.type }, [.treedata, .parameterSamples, .histories, .sampledAlignments])
            let place = directory.appendingPathComponent("histories-script-\(onPlate)")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            XCTAssertNil(mcmc.historiesEvery)
            XCTAssertNil(mcmc.alignmentsEvery)
            XCTAssertFalse(try mcmc.script(outputDirectory: place).text.contains("mnAlignment"), "no alignments are recorded unless an Alignment Set is joined")
            // (the mnAlignment of the script of the words on a plate is not kept as a further monitor: the Alignment Set Tool has it written)
            XCTAssertFalse(mcmc.customMonitors.contains { $0.revName == "mnAlignment" })
            XCTAssertFalse(try mcmc.script(outputDirectory: place).text.contains("mnTKF91StochasticMap"), "no histories are recorded unless a History Set is joined")

            // the tools that collect the samples: a History Set among them, joined to the outlet for the histories
            let added = mcmc.addSummaryAndDiagnosisTools()
            let set = try XCTUnwrap(added.compactMap { $0 as? HistorySet }.first, "a History Set is added for a model with histories")
            XCTAssertTrue(analysis.arrows.contains { $0.from === mcmc && $0.to === set && $0.type == .histories })
            XCTAssertFalse(analysis.tools.filter { $0 !== set }.contains { $0.frameOnCanvas.intersects(set.frameOnCanvas) }, "it is clear of the other tools")
            // the tool that summarizes the mappings, after the History Set
            let mappingSummary = try XCTUnwrap(added.compactMap { $0 as? HistorySetSummary }.first, "and a tool that summarizes its mappings")
            XCTAssertTrue(analysis.arrows.contains { $0.from === set && $0.to === mappingSummary && $0.type == .historySummary })
            XCTAssertTrue(mappingSummary.source === set)
            XCTAssertFalse(analysis.tools.filter { $0 !== mappingSummary }.contains { $0.frameOnCanvas.intersects(mappingSummary.frameOnCanvas) }, "it is clear of the other tools")
            // an Alignment Set too, joined to the outlet for the sampled alignments
            let alignmentSet = try XCTUnwrap(added.compactMap { $0 as? AlignmentSet }.first, "an Alignment Set is added for a model whose alignment is sampled")
            XCTAssertTrue(analysis.arrows.contains { $0.from === mcmc && $0.to === alignmentSet && $0.type == .sampledAlignments })
            XCTAssertFalse(analysis.tools.filter { $0 !== alignmentSet }.contains { $0.frameOnCanvas.intersects(alignmentSet.frameOnCanvas) }, "it is clear of the other tools")
            XCTAssertTrue(mcmc.addSummaryAndDiagnosisTools().isEmpty, "and not a second time")
            // (the script of the words on a plate has the monitors, every 10 generations; that of the one word has none)
            XCTAssertEqual(mcmc.historiesEvery, onPlate ? 10 : 100)
            XCTAssertEqual(mcmc.alignmentsEvery, onPlate ? 10 : 100)
            set.every = 10
            // (an alignment every 5 generations: the two tools do not have to record as often as each other)
            alignmentSet.every = 5
            mcmc.generations = 30
            mcmc.burnin = 0
            mcmc.runs = onPlate ? 2 : 1
            let check = AnalysisCheck(analysis: analysis)
            XCTAssertTrue(check.canRun, check.report)
            XCTAssertFalse(check.report.contains("Stochastic Mapping"), check.report)
            XCTAssertFalse(check.report.contains("Alignment Set"), check.report)
            // the monitor has a row of its own in the Monitors tab of the MCMC Tool, the last: it is
            // recorded as often as the Stochastic Mapping Tool asks
            let settingsWindow = MCMCWindowController(tool: mcmc)
            let monitorRows = settingsWindow.numberOfRows(in: NSTableView())
            XCTAssertEqual(monitorRows, mcmc.monitors.count + mcmc.customMonitors.count + 2)
            XCTAssertTrue(settingsWindow.isMappingsRow(monitorRows - 1))
            XCTAssertFalse(settingsWindow.isMappingsRow(monitorRows - 2))
            // (and the row before it is that of the sampled alignments)
            XCTAssertTrue(settingsWindow.isAlignmentsRow(monitorRows - 2))
            XCTAssertFalse(settingsWindow.isAlignmentsRow(monitorRows - 1))
            XCTAssertTrue(MCMCWindowController.alignmentsMonitorText.contains("mnAlignment"))
            XCTAssertTrue(MCMCWindowController.mappingsMonitorText.contains("mnTKF91StochasticMap"))
            let script = try mcmc.script(outputDirectory: place)
            let stem = place.appendingPathComponent("samples_history").path
            if onPlate {
                XCTAssertTrue(script.text.contains("""
                for (monitor_index in 1:3) {
                    monitors.append( mnTKF91StochasticMap(x=word[monitor_index], filename="\(stem)_1_" + monitor_index + ".hmap", printgen=10) )
                    monitors.append( mnAlignment(x=word[monitor_index], filename="\(stem)_1_" + monitor_index + ".haln", printgen=10) )
                }
                """), script.text)
                XCTAssertEqual(script.histories.map { $0.name }, ["word[1]", "word[2]", "word[3]"])
                XCTAssertEqual(script.histories.map { $0.label }, ["word_1", "word_2", "word_3"])
                XCTAssertEqual(script.histories.map { $0.stem }, ["samples_history_1_1", "samples_history_1_2", "samples_history_1_3"])
            } else {
                XCTAssertTrue(script.text.contains("monitors.append( mnTKF91StochasticMap(x=word, filename=\"\(stem)_1.hmap\", printgen=10) )"), script.text)
                XCTAssertTrue(script.text.contains("monitors.append( mnAlignment(x=word, filename=\"\(stem)_1.haln\", printgen=10) )"))
                // (with the 84 states of the model: too many for each to have its own color in the window of the tool)
                XCTAssertEqual(script.histories, [HistoryRecord(name: "word", label: "word_1", tree: "psi", stem: "samples_history_1", states: (0..<84).map { String($0) })])
            }
            XCTAssertTrue(script.text.contains("monitors.append( mnFile(filename=\"\(stem)_tree_1.htrees\", printgen=10, psi) )"), "the tree of each sample is written once")
            // the alignments for the Alignment Set, in files of their own
            let alignmentStem = place.appendingPathComponent("samples_alignment").path
            if onPlate {
                XCTAssertTrue(script.text.contains("""
                for (monitor_index in 1:3) {
                    monitors.append( mnAlignment(x=word[monitor_index], filename="\(alignmentStem)_1_" + monitor_index + ".saln", printgen=5) )
                }
                """), script.text)
                XCTAssertEqual(script.alignments.map { $0.name }, ["word[1]", "word[2]", "word[3]"])
                XCTAssertEqual(script.alignments.map { $0.stem }, ["samples_alignment_1_1", "samples_alignment_1_2", "samples_alignment_1_3"])
            } else {
                XCTAssertTrue(script.text.contains("monitors.append( mnAlignment(x=word, filename=\"\(alignmentStem)_1.saln\", printgen=5) )"), script.text)
                XCTAssertEqual(script.alignments, [HistoryRecord(name: "word", label: "word_1", tree: "", stem: "samples_alignment_1")])
            }
            XCTAssertEqual(script.historyTrees.map { $0.name }, ["psi"])

            // the run
            let finished = expectation(description: "the analysis finishes")
            var outcome: AnalysisRunner.Outcome?
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { result in
                outcome = result
                finished.fulfill()
            }
            wait(for: [finished], timeout: 600)
            XCTAssertEqual(outcome, .finished, mcmc.log)
            let runs = onPlate ? 2 : 1, words = onPlate ? 3 : 1
            XCTAssertEqual(set.histories.count, words)
            XCTAssertEqual(set.histories.map { $0.name }, onPlate ? ["word[1]", "word[2]", "word[3]"] : ["word"])
            XCTAssertEqual(set.histories.first?.listedName, onPlate ? "word_1 (word[1])" : "word_1 (word)")
            XCTAssertEqual(set.trees.map { $0.name }, ["psi"])
            XCTAssertEqual(set.trees.first?.runs.count, runs)
            // (generations 0, 10, 20 and 30 of each run)
            XCTAssertEqual(set.sampleCount, 4 * runs, mcmc.log)
            XCTAssertTrue(mcmc.log.contains("\(4 * runs) stochastic mappings were sampled for \(onPlate ? "each of 3 alignments" : "the alignment")."), String(mcmc.log.suffix(600)))
            // the summary of the mappings: its means are the means of the numbers of events of the mappings
            // (with the 10 percent of burn-in of the Stochastic Mapping Tool: none of 4 samples of a run)
            let summarizer = MappingSummarizer(histories: set.histories, burninFraction: set.burninFraction)
            var sums = (0.0, 0.0, 0.0)
            for (index, histories) in set.histories.enumerated() {
                let summary = summarizer.summary(scope: .alignment(index))
                let means = try XCTUnwrap(set.means(of: histories))
                XCTAssertEqual(summary.mappings, means.samples)
                XCTAssertEqual(summary.mappings, 4 * runs)
                XCTAssertEqual(summary.statistics.first { $0.name == MappingSummary.insertions }?.mean ?? -1, means.insertions, accuracy: 1e-9)
                XCTAssertEqual(summary.statistics.first { $0.name == MappingSummary.deletions }?.mean ?? -1, means.deletions, accuracy: 1e-9)
                XCTAssertEqual(summary.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? -1, means.substitutions, accuracy: 1e-9)
                XCTAssertEqual(summary.changes.reduce(0) { $0 + $1.mean }, means.insertions + means.deletions + means.substitutions, accuracy: 1e-9, "every event is one change")
                sums = (sums.0 + means.insertions, sums.1 + means.deletions, sums.2 + means.substitutions)
                // (one site of the alignment, if the chain did not change the alignment in these few generations)
                if let sites = summary.fixedSites {
                    let ofSites = (1...sites).map { summarizer.summary(scope: .alignment(index), site: $0) }
                    XCTAssertEqual(ofSites.compactMap { $0.site }, Array(1...sites))
                    XCTAssertEqual(ofSites.reduce(0) { $0 + ($1.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? 0) }, means.substitutions, accuracy: 1e-9,
                                   "every substitution is at a site")
                    for ofSite in ofSites { XCTAssertEqual(ofSite.beginnings.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9) }
                }
            }
            let ofAll = summarizer.summary(scope: .all)
            XCTAssertEqual(ofAll.alignments, words)
            XCTAssertEqual(ofAll.mappings, 4 * runs)
            XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.insertions }?.mean ?? -1, sums.0, accuracy: 1e-9)
            XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.deletions }?.mean ?? -1, sums.1, accuracy: 1e-9)
            XCTAssertEqual(ofAll.statistics.first { $0.name == MappingSummary.substitutions }?.mean ?? -1, sums.2, accuracy: 1e-9)
            if !onPlate {
                print("MAPPING SUMMARY: fixed sites \(String(describing: summarizer.summary(scope: .alignment(0)).fixedSites)); "
                      + ofAll.statistics.map { "\($0.name) mean \(MappingSummary.text($0.mean)) sd \(MappingSummary.text($0.sd)) \(MappingSummary.text($0.lower)) to \(MappingSummary.text($0.upper))" }.joined(separator: "; ")
                      + "; changes " + ofAll.changes.prefix(6).map { "\($0.change) \(MappingSummary.text($0.mean))" }.joined(separator: ", "))
            }
            // the Alignment Set: the alignment of each word at generations 0, 5, ..., 30 of each run
            XCTAssertEqual(alignmentSet.alignments.map { $0.name }, set.histories.map { $0.name })
            XCTAssertEqual(alignmentSet.alignments.first?.listedName, onPlate ? "word_1 (word[1])" : "word_1 (word)")
            XCTAssertEqual(alignmentSet.sampleCount, 7 * runs, mcmc.log)
            XCTAssertEqual(alignmentSet.holds, "\(7 * runs) sampled alignments of \(onPlate ? "each of 3 variables" : "1 variable")")
            XCTAssertTrue(mcmc.log.contains("\(7 * runs) alignments were sampled for \(onPlate ? "each of 3 alignment variables" : "the alignment variable")."), String(mcmc.log.suffix(600)))
            var alignmentsCompared = 0
            for (sampled, histories) in zip(alignmentSet.alignments, set.histories) {
                XCTAssertEqual(sampled.runs.count, runs)
                let samples = sampled.samples()
                XCTAssertEqual(samples.map { $0.iteration }, Array(repeating: [0, 5, 10, 15, 20, 25, 30], count: runs).flatMap { $0 })
                XCTAssertEqual(samples.map { $0.run }, (1...runs).flatMap { Array(repeating: $0, count: 7) })
                // (the alignment of a generation is the one the mapping of that generation was drawn for)
                for mapped in histories.samples() {
                    let same = try XCTUnwrap(samples.first { $0.run == mapped.run && $0.iteration == mapped.iteration })
                    XCTAssertEqual(same.taxa, mapped.taxa)
                    XCTAssertEqual(same.rows, mapped.rows, "\(sampled.name), run \(mapped.run), generation \(mapped.iteration)")
                    alignmentsCompared += 1
                }
                for sample in samples {
                    XCTAssertFalse(sample.taxa.isEmpty)
                    XCTAssertEqual(Set(sample.rows.map { $0.count }), [sample.siteCount], "every row has a cell for each site")
                }
            }
            XCTAssertEqual(alignmentsCompared, 4 * runs * words)
            let alignmentWindow = AlignmentSetWindowController(tool: alignmentSet)
            XCTAssertEqual(alignmentWindow.alignmentNames, onPlate ? ["word_1 (word[1])", "word_2 (word[2])", "word_3 (word[3])"] : ["word_1 (word)"])
            XCTAssertEqual(alignmentWindow.samples.count, 7 * runs)
            XCTAssertEqual(alignmentWindow.slider.integerValue, 7 * runs, "the last sample is shown")
            XCTAssertTrue(alignmentWindow.sampleLabel.stringValue.hasPrefix("\(7 * runs) of \(7 * runs): generation 30"), alignmentWindow.sampleLabel.stringValue)
            XCTAssertTrue(alignmentWindow.textView.string.contains(try XCTUnwrap(alignmentWindow.samples.last?.taxa.first)), alignmentWindow.textView.string)
            alignmentWindow.show(sample: 1)
            XCTAssertTrue(alignmentWindow.sampleLabel.stringValue.contains("generation 0"), alignmentWindow.sampleLabel.stringValue)
            XCTAssertTrue(alignmentWindow.sampleLabel.stringValue.hasSuffix("(burn-in)") == (HistorySet.burninCount(of: 7, fraction: alignmentSet.burninFraction) > 0))
            if !onPlate { print("ALIGNMENT SET WINDOW TEXT:\n" + alignmentWindow.sizeLabel.stringValue + "\n" + alignmentWindow.textView.string) }
            var tipsCompared = 0, events = 0, columnsOfTheirOwn = 0
            for histories in set.histories {
                XCTAssertEqual(histories.maps.count, runs)
                XCTAssertEqual(histories.alignments.count, runs)
                let samples = histories.samples()
                XCTAssertEqual(samples.map { $0.iteration }, Array(repeating: [0, 10, 20, 30], count: runs).flatMap { $0 })
                XCTAssertEqual(Set(samples.map { $0.run }), Set(1...runs))
                for sample in samples {
                    let tree = try XCTUnwrap(set.tree(of: histories, run: sample.run, iteration: sample.iteration), "the tree of the sample")
                    let sequences = try XCTUnwrap(sample.sequences(in: tree), "the history fits its tree")
                    XCTAssertEqual(sample.taxa.count, sample.rows.count)
                    XCTAssertFalse(sample.rows.isEmpty, "the alignment of the sample")
                    events += sample.insertions + sample.deletions + sample.substitutions
                    // every column of the history is one link, and the columns are numbered from 1 without a gap
                    let linksOfColumns = Dictionary(grouping: sample.events.filter { $0.column != nil && ($0.kind == .start || $0.kind == .insertion) }, by: { $0.column ?? 0 })
                    XCTAssertTrue(linksOfColumns.values.allSatisfy { $0.count == 1 }, "\(histories.name), generation \(sample.iteration): a column with two links")
                    if !linksOfColumns.isEmpty { XCTAssertEqual(Set(linksOfColumns.keys), Set((0..<sample.columnCount).map { $0 + 1 })) }
                    // the alignment of the history has the residues of the alignment that was written, each in the column of its link
                    let aligned = sample.withAlignmentOfHistory(on: tree)
                    XCTAssertEqual(aligned.rows.map { $0.filter { $0 != "-" } }, sample.rows.map { $0.filter { $0 != "-" } })
                    XCTAssertEqual(aligned.rows.map { $0.count }.max(), sample.columnCount, "\(histories.name), generation \(sample.iteration)")
                    if !sample.alignmentHasTheColumnsOfTheHistory { columnsOfTheirOwn += sample.columnCount - (sample.rows.map { $0.count }.max() ?? 0) }
                    // at each tip that has the word, the history gives the row of the alignment without its gaps
                    for (taxon, row) in zip(sample.taxa, sample.rows) where !row.allSatisfy({ $0 == "?" }) {
                        let node = try XCTUnwrap(tree.order.first { tree.tips[$0] == [taxon] && !tree.parents.values.contains($0) }, taxon)
                        XCTAssertEqual(sequences[node]?.map { $0.state }, row.filter { $0 != "-" }, "\(histories.name), generation \(sample.iteration), \(taxon)")
                        tipsCompared += 1
                    }
                }
                XCTAssertNotNil(set.means(of: histories))
            }
            XCTAssertGreaterThan(tipsCompared, 4 * runs * words * 2)
            XCTAssertGreaterThan(events, 0)
            print("HISTORY SET: \(columnsOfTheirOwn) columns of links that stand in the place of a deleted link")

            // the set is a result: it is saved with the document, shown, and emptied with the other results
            XCTAssertTrue(AnalysisCheck.resultsToClear(in: analysis).contains { $0.tool === set && $0.holds == set.holds })
            let kept = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: set)) as? HistorySet)
            XCTAssertEqual(kept.histories, set.histories)
            XCTAssertEqual(kept.trees, set.trees)
            let window = HistorySetWindowController(tool: set)
            XCTAssertEqual(window.alignmentNames, set.histories.map { $0.listedName }, "the menu lists the alignments")
            XCTAssertEqual(window.alignmentNames.count, words)
            // (the mapping is drawn on the tree of its sample: every site of the alignment has a residue with a state at a tip)
            let lastSample = try XCTUnwrap(window.samples.last)
            for site in 1...max(MappedTree.siteCount(of: lastSample), 1) {
                window.choose(.site(site))
                let mapped = try XCTUnwrap(window.treeView.mapped, "site \(site)")
                XCTAssertFalse(mapped.states.isEmpty, "site \(site)")
                for tip in mapped.branches where tip.isTip && tip.tipText != nil && tip.isInHistory {
                    XCTAssertEqual(tip.endState ?? "-", tip.tipText, "site \(site), \(tip.name): the state the mapping ends with is the state of the alignment")
                }
            }
            XCTAssertTrue(window.textView.string.contains("Alignment\n"), window.textView.string)
            XCTAssertTrue(window.textView.string.contains("It starts at "), window.textView.string)
            if !onPlate { print("HISTORY SET WINDOW TEXT:\n" + window.textView.string) }
            AnalysisCheck.clearResults(in: analysis)
            XCTAssertTrue(set.histories.isEmpty)
            XCTAssertTrue(set.trees.isEmpty)
            XCTAssertTrue(alignmentSet.alignments.isEmpty)

        }
    }

    /// The Poisson Indel Process (dnPhyloPIP) is handled as the TKF91 model is: the alignment is
    /// sampled, so the tools for the mappings and the sampled alignments are added, and the
    /// histories of a run arrive at the Stochastic Mapping Tool. In a history under this model
    /// the residues of a sequence have no order (RevBayes writes NA for the link to the left),
    /// and every column of the alignment is one link.
    func testTheHistoriesOfARunUnderThePoissonIndelProcess() throws {
        try XCTSkipUnless(Tutorials.coreHas("dnPhyloPIP"), "The RevBayes this was built with has no dnPhyloPIP.")
        for onPlate in [true, false] {
            let words = onPlate ? 3 : 1
            let (analysis, model, mcmc) = try smallTKF91Analysis(words: words, onPlate: onPlate) { script in
                script.replacingOccurrences(of: "dnPhyloTKF91(", with: "dnPhyloPIP(")
                      .replacingOccurrences(of: "insertion_rate.setValue(0.4)", with: "insertion_rate.setValue(2.0)")
            }
            XCTAssertTrue(model.isResolved, "on a plate: \(onPlate)")
            XCTAssertTrue(model.nodes.contains { $0.distribution?.revName == "dnPhyloPIP" })
            XCTAssertTrue(mcmc.modelHasHistories)
            XCTAssertEqual(mcmc.outlets.map { $0.type }, [.treedata, .parameterSamples, .histories, .sampledAlignments])
            let added = mcmc.addSummaryAndDiagnosisTools()
            let set = try XCTUnwrap(added.compactMap { $0 as? HistorySet }.first, "a Stochastic Mapping Tool is added")
            XCTAssertNotNil(added.compactMap { $0 as? HistorySetSummary }.first, "and a tool that summarizes its mappings")
            let alignmentSet = try XCTUnwrap(added.compactMap { $0 as? AlignmentSet }.first, "an Alignment Set is added")
            set.every = 10
            alignmentSet.every = 5
            mcmc.generations = 30
            mcmc.burnin = 0
            let check = AnalysisCheck(analysis: analysis)
            XCTAssertTrue(check.canRun, check.report)
            XCTAssertFalse(check.report.contains("Stochastic Mapping"), check.report)
            XCTAssertFalse(check.report.contains("Alignment Set"), check.report)
            let place = directory.appendingPathComponent("pip-script-\(onPlate)")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let written = try mcmc.script(outputDirectory: place).text
            for wanted in ["dnPhyloPIP(", "mvTKF91Alignment(", "mnTKF91StochasticMap(x=word", "mnAlignment(x=word"] {
                XCTAssertTrue(written.contains(wanted), "no \(wanted) in the script")
            }
            XCTAssertFalse(written.contains("dnPhyloTKF91"))

            let finished = expectation(description: "the analysis finishes")
            var outcome: AnalysisRunner.Outcome?
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { result in
                outcome = result
                finished.fulfill()
            }
            wait(for: [finished], timeout: 600)
            XCTAssertEqual(outcome, .finished, mcmc.log)
            XCTAssertEqual(set.histories.count, words)
            XCTAssertEqual(set.sampleCount, 4, mcmc.log)
            XCTAssertEqual(alignmentSet.sampleCount, 7, mcmc.log)
            let summarizer = MappingSummarizer(histories: set.histories, burninFraction: set.burninFraction)
            XCTAssertEqual(summarizer.summary(scope: .all).mappings, 4)
            var tipsCompared = 0, events = 0, withoutColumn = 0
            for histories in set.histories {
                let samples = histories.samples()
                XCTAssertEqual(samples.map { $0.iteration }, [0, 10, 20, 30])
                for sample in samples {
                    let tree = try XCTUnwrap(set.tree(of: histories, run: sample.run, iteration: sample.iteration), "the tree of the sample")
                    let sequences = try XCTUnwrap(sample.sequences(in: tree), "the history fits its tree")
                    let placed = sample.events.filter { $0.kind == .start || $0.kind == .insertion }
                    XCTAssertTrue(placed.allSatisfy { $0.after == nil }, "no link has a link to its left")
                    events += sample.insertions + sample.deletions + sample.substitutions
                    withoutColumn += placed.filter { $0.column == nil }.count
                    // every column of the alignment is one link of the history
                    XCTAssertTrue(sample.alignmentHasTheColumnsOfTheHistory, "\(histories.name), generation \(sample.iteration)")
                    XCTAssertEqual(sample.withAlignmentOfHistory(on: tree), sample)
                    let linksOfColumns = Dictionary(grouping: placed.filter { $0.column != nil }, by: { $0.column ?? 0 })
                    XCTAssertTrue(linksOfColumns.values.allSatisfy { $0.count == 1 })
                    XCTAssertEqual(Set(linksOfColumns.keys), Set((0..<sample.columnCount).map { $0 + 1 }))
                    // at each tip that has the word, the history gives the row of the alignment without its gaps
                    for (taxon, row) in zip(sample.taxa, sample.rows) where !row.allSatisfy({ $0 == "?" }) {
                        let node = try XCTUnwrap(tree.order.first { tree.tips[$0] == [taxon] && !tree.parents.values.contains($0) }, taxon)
                        XCTAssertEqual(sequences[node]?.map { $0.state }, row.filter { $0 != "-" }, "\(histories.name), generation \(sample.iteration), \(taxon)")
                        tipsCompared += 1
                    }
                    XCTAssertFalse(sample.text(tree: tree).isEmpty)
                }
                XCTAssertNotNil(set.means(of: histories))
                // (a site is the same site in every mapping if the chain did not change the alignment)
                let summary = summarizer.summary(scope: .alignment(set.histories.firstIndex { $0.name == histories.name } ?? 0))
                if let sites = summary.fixedSites { XCTAssertEqual(sites, samples.first?.columnCount) }
            }
            XCTAssertGreaterThan(tipsCompared, 4 * words * 2)
            XCTAssertGreaterThan(events, 0)
            print("PIP HISTORIES (on a plate: \(onPlate)): \(events) events, \(withoutColumn) links that are at no tip")
        }
    }

    /// Writes the document of an analysis under the Poisson Indel Process from its script, for
    /// trying the model out in the program: a Read Data tool with the words, a Read Tree tool
    /// with the starting tree, the model of the script, an MCMC Tool, and the tools that collect
    /// and summarize the samples. It is made only when asked for: with a file called
    /// "make-pip-document" in the folder of temporary files, which holds the path of the script
    /// (the words are in the folder "words" beside it, the tree in "tree.nwk"). The document
    /// is written beside the script, with its name.
    func testWriteTheDocumentOfAPIPScript() throws {
        let asked = FileManager.default.temporaryDirectory.appendingPathComponent("make-pip-document")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: asked.path), "Not asked for.")
        try XCTSkipUnless(Tutorials.coreHas("dnPhyloPIP"), "The RevBayes this was built with has no dnPhyloPIP.")
        let scriptFile = URL(fileURLWithPath: try String(contentsOf: asked, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        let folder = scriptFile.deletingLastPathComponent()
        let name = scriptFile.deletingPathExtension().lastPathComponent
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis(name: name)
        RevImportTests.keptEurope4.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        // (the words are in the folder the script reads them from: "words", or "words_named")
        let wordsFolder = (try String(contentsOf: scriptFile, encoding: .utf8)).contains("\"words_named/") ? "words_named" : "words"
        data.alignedDataMatrices = try data.readMatrixDataTask(folder.appendingPathComponent(wordsFolder))
        let tree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        // (the tree is that of the file the script reads its starting tree from)
        let scriptText = try String(contentsOf: scriptFile, encoding: .utf8)
        var treeName = "tree.nwk"
        if let range = scriptText.range(of: #"Trees\("[^"]+\.nwk""#, options: .regularExpression) {
            treeName = String(scriptText[range].dropFirst(7).dropLast())
        }
        try tree.read(folder.appendingPathComponent(treeName))
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, model]
        try model.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tree, type: .treedata)))
        let notes = model.readRev(scriptText)
        XCTAssertTrue(notes.notes.isEmpty, notes.notesText)
        analysis.tools.append(mcmc)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        XCTAssertTrue(model.isResolved)
        XCTAssertTrue(model.unusedAlignments.isEmpty, "\(model.unusedAlignments.count) words not used")
        XCTAssertTrue(model.nodes.contains { ModelRevScript.historyDistributions.contains($0.distribution?.revName ?? "") })
        mcmc.addSummaryAndDiagnosisTools()
        XCTAssertNotNil(analysis.tools.compactMap { $0 as? HistorySet }.first)
        XCTAssertNotNil(analysis.tools.compactMap { $0 as? AlignmentSet }.first)
        if !model.plates.isEmpty { _ = model.applyTidyLayout(canvas: NSSize(width: 800, height: 800)) }
        for (tool, frame) in analysis.tidyToolFrames() { tool.frameOnCanvas = frame }
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        let document = Document()
        document.dataSource = DataSource(analyses: [analysis])
        let file = folder.appendingPathComponent(name + ".revgui")
        try document.data(ofType: AnalysisArchivingTests.documentType).write(to: file)
        // the saved document holds the same analysis, and writes a script for RevBayes
        let reopened = Document()
        try reopened.read(from: try Data(contentsOf: file), ofType: AnalysisArchivingTests.documentType)
        let kept = try XCTUnwrap(reopened.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(kept)
        XCTAssertEqual(kept.tools.map { $0.name }, analysis.tools.map { $0.name })
        let sampler = try XCTUnwrap(kept.tools.compactMap { $0 as? MCMC }.first)
        let place = directory.appendingPathComponent("pip-document")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let written = try sampler.script(outputDirectory: place).text
        XCTAssertTrue(written.contains("dnPhyloPIP(") || written.contains("dnPhyloTKF91("))
        // (the names the tools list the words by, in the order of the variable, are left there too)
        let keptModel = try XCTUnwrap(kept.tools.compactMap { $0 as? Model }.first)
        let labels = try ModelRevGenerator(model: keptModel, dataDirectory: place).generate().historyVariables.flatMap { $0.labels }
        try labels.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("made-document-labels.txt"), atomically: true, encoding: .utf8)
        // (the script the document writes is left in the folder of temporary files, to be looked at and run)
        try written.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("made-document.Rev"), atomically: true, encoding: .utf8)
        print("PIP DOCUMENT WRITTEN: \(file.path), \(data.alignedDataMatrices.count) words, \(analysis.tools.count) tools, generations \(mcmc.generations), burn-in \(mcmc.burnin); check: \(check.report)")
    }

    /// The tree a chain starts from has the taxa of the alignments. A tree with all of them and
    /// others besides is used without the others, and the user is told; a tree that lacks a taxon
    /// of the alignments is not used at all.
    func testAStartingTreeWithTaxaTheModelDoesNotHaveIsPruned() throws {
        // the tree itself: the tips are taken out, and the distances between the others stay
        func tree(_ text: String) throws -> Tree { return try XCTUnwrap(TreeFileReader.trees(in: text).first) }
        func distances(_ tree: Tree) -> [String: Double] {
            // (between every two tips, by the paths to the root)
            var paths: [String: [(ObjectIdentifier, Double)]] = [:]
            for tip in tree.tSequence where tip.isLeaf {
                var path: [(ObjectIdentifier, Double)] = [], node: Node? = tip, sum = 0.0
                while let here = node { path.append((ObjectIdentifier(here), sum)); sum += here.branchLength; node = here.ancestor }
                paths[tip.name] = path
            }
            var found: [String: Double] = [:]
            for (a, pathA) in paths { for (b, pathB) in paths where a < b {
                for (node, up) in pathA { if let other = pathB.first(where: { $0.0 == node }) { found["\(a)-\(b)"] = up + other.1; break } }
            } }
            return found
        }
        let whole = try tree("((A:1,B:2):3,C:4,(D:5,(E:6,F:7):8):9);")
        let before = distances(whole)
        for kept in [["A", "B", "C", "D", "E"], ["A", "B", "D", "F"], ["C", "D", "E", "F"], ["A", "B", "C"], ["A", "E", "F"], ["A", "B", "E", "F"]] {
            let pruned = try XCTUnwrap(whole.pruned(to: Set(kept)))
            XCTAssertEqual(Set(pruned.taxonNames), Set(kept))
            XCTAssertFalse(pruned.isRooted, "a tree without a root stays without one: \(pruned.newick)")
            XCTAssertFalse(pruned.tSequence.contains { !$0.isLeaf && $0.descendants.count < 2 }, pruned.newick)
            let after = distances(pruned)
            XCTAssertEqual(after.count, kept.count * (kept.count - 1) / 2)
            for (pair, distance) in after { XCTAssertEqual(distance, try XCTUnwrap(before[pair]), accuracy: 1e-9, "\(pair) in \(pruned.newick)") }
            XCTAssertEqual(try tree(pruned.newick).taxonNames.sorted(), kept.sorted(), "it is read again as it is written")
        }
        XCTAssertEqual(whole.taxonNames.count, 6, "the tree that is pruned is not changed")
        let rooted = try XCTUnwrap(try tree("((A:1,B:1):1,(C:1,(D:0.5,E:0.5):0.5):1);").pruned(to: ["A", "B", "D", "E"]))
        XCTAssertTrue(rooted.isRooted, rooted.newick)
        XCTAssertEqual(distances(rooted)["A-D"] ?? 0, 4, accuracy: 1e-9)
        XCTAssertNil(whole.pruned(to: ["X"]))
        XCTAssertEqual(try XCTUnwrap(try tree("(A_b:1,C:1,D:1,E:1);").pruned(to: ["A_b", "C", "D"])).taxonNames.count, 3)
        XCTAssertEqual(ModelRevGenerator.taxaNamed(in: "v(taxon(\"A\"), taxon(\"B c\"))"), ["A", "B c"])
        XCTAssertEqual(ModelRevGenerator.taxaNamed(in: "v(taxon(\"A\"), other)"), [])
        XCTAssertEqual(ModelRevGenerator.taxaNamed(in: "taxa_1"), [])

        // the model of the Europe4 words: nine taxa by name, and a tree of the nine to start from
        let document = Document()
        try document.read(from: try Data(contentsOf: RevImportTests.europe4Document("F81")), ofType: AnalysisArchivingTests.documentType)
        let analysis = try XCTUnwrap(document.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(analysis)
        let model = try XCTUnwrap(analysis.tools.compactMap { $0 as? Model }.first)
        let mcmc = try XCTUnwrap(analysis.tools.compactMap { $0 as? MCMC }.first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-pruned-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let asItIs = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertTrue(asItIs.prunedStartingTrees.isEmpty)
        XCTAssertTrue(asItIs.startingTreeNotes.isEmpty, "\(asItIs.startingTreeNotes)")
        XCTAssertTrue(asItIs.text.contains("psi.setValue(tree_1)"), asItIs.text)
        XCTAssertTrue(AnalysisCheck(analysis: analysis).issues.isEmpty)

        // two more taxa in the tree: beside a tip, and at the base
        let given = try XCTUnwrap(model.inputTrees.first)
        let root = given.root, children = root.descendants
        let latin = try XCTUnwrap(given.tSequence.first { $0.name == "Latin" }), above = try XCTUnwrap(latin.ancestor)
        let fork = Node(), gothic = Node(), basque = Node()
        gothic.name = "Gothic"; gothic.branchLength = 0.3
        basque.name = "Basque"; basque.branchLength = 0.4
        fork.branchLength = latin.branchLength / 2
        let latinLength = latin.branchLength
        latin.branchLength = latinLength / 2
        fork.descendants = [latin, gothic]; fork.ancestor = above
        above.descendants = above.descendants.map { $0 === latin ? fork : $0 }
        latin.ancestor = fork; gothic.ancestor = fork
        root.descendants.append(basque); basque.ancestor = root
        XCTAssertEqual(given.taxonNames.count, 11)
        let more = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertEqual(more.prunedStartingTrees.count, 1)
        XCTAssertEqual(more.prunedStartingTrees.first?.variable, "psi")
        XCTAssertEqual(Set(more.prunedStartingTrees.first?.removed ?? []), ["Gothic", "Basque"])
        XCTAssertEqual(more.startingTreeNotes.count, 1)
        XCTAssertTrue(more.startingTreeNotes[0].hasPrefix("The tree that psi starts from has 2 taxa that no alignment has: "), more.startingTreeNotes[0])
        XCTAssertTrue(more.startingTreeNotes[0].hasSuffix(". The chain starts from the tree without them."), more.startingTreeNotes[0])
        XCTAssertTrue(more.text.contains("start_psi <- readBranchLengthTrees("), more.text)
        XCTAssertTrue(more.text.contains("psi.setValue(start_psi)"), more.text)
        XCTAssertFalse(more.text.contains("psi.setValue(tree_1)"), more.text)
        let written = try XCTUnwrap(more.treeFiles.first { $0.url.lastPathComponent == "start_psi.tre" })
        let start = try tree(written.newick)
        XCTAssertEqual(Set(start.taxonNames), ["Latin", "Romanian", "Portuguese", "Spanish", "Catalan", "French", "Walloon", "Friulian", "Italian"])
        XCTAssertEqual(try XCTUnwrap(start.tSequence.first { $0.name == "Latin" }).branchLength, latinLength, accuracy: 1e-9, "the two parts of its branch are one again")
        // the check says so, and lets the analysis run
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, "\(check.issues.map { $0.message })")
        XCTAssertEqual(check.issues.filter { !$0.isError && $0.message.contains("that no alignment has") }.count, 1, "\(check.issues.map { $0.message })")
        XCTAssertEqual(AnalysisCheck.prunedStartingTrees(in: analysis).map { $0.variable }, ["psi"])
        _ = mcmc

        // a tree that lacks a taxon of the model: not used
        above.descendants = above.descendants.map { $0 === fork ? latin : $0 }
        latin.ancestor = above; latin.branchLength = latinLength
        root.descendants = children
        XCTAssertEqual(given.taxonNames.count, 9)
        let romanian = try XCTUnwrap(given.tSequence.first { $0.name == "Romanian" })
        romanian.name = "Dalmatian"
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory).generate()) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("the tree it starts from lacks Romanian, which the data has. A starting tree must have every taxon of the alignments."), error.localizedDescription)
        }
        let refused = AnalysisCheck(analysis: analysis)
        XCTAssertFalse(refused.canRun)
        XCTAssertTrue(refused.errors.contains { $0.message.contains("the tree it starts from lacks Romanian") }, "\(refused.issues.map { $0.message })")
        XCTAssertTrue(AnalysisCheck.prunedStartingTrees(in: analysis).isEmpty)
        romanian.name = "Romanian"
        XCTAssertTrue(AnalysisCheck(analysis: analysis).issues.isEmpty)
    }

    /// Run asks before it starts from a tree without some of its taxa, and runs if the user says so.
    func testRunAsksBeforeStartingFromATreeWithoutSomeOfItsTaxa() throws {
        let document = Document()
        try document.read(from: try Data(contentsOf: RevImportTests.europe4Document("F81")), ofType: AnalysisArchivingTests.documentType)
        let analysis = try XCTUnwrap(document.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(analysis)
        let model = try XCTUnwrap(analysis.tools.compactMap { $0 as? Model }.first)
        let mcmc = try XCTUnwrap(analysis.tools.compactMap { $0 as? MCMC }.first)
        mcmc.generations = 10
        mcmc.burnin = 0
        let given = try XCTUnwrap(model.inputTrees.first)
        let basque = Node()
        basque.name = "Basque"; basque.branchLength = 0.4
        given.root.descendants.append(basque); basque.ancestor = given.root

        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        split.detailViewController.addAnalysisToCanvas(analysis: analysis)
        let window = try XCTUnwrap(windowController.window)
        XCTAssertTrue(AnalysisCheck.resultsToClear(in: analysis).isEmpty, "the tutorial holds no results")

        // Cancel: nothing is run
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let question = try XCTUnwrap(windowController.pruneAlert)
        XCTAssertEqual(question.messageText, "The starting tree has a taxon that no alignment has.")
        XCTAssertTrue(question.informativeText.contains("\u{2022} psi: Basque"), question.informativeText)
        XCTAssertEqual(question.buttons.map { $0.title }, ["Run Without It", "Cancel"])
        XCTAssertNil(windowController.runner, "nothing has started")
        question.buttons[1].performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(windowController.pruneAlert)
        XCTAssertNil(windowController.runner)

        // Run Without It: the chain runs, on the nine taxa
        windowController.runAnalysis(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        try XCTUnwrap(windowController.pruneAlert).buttons[0].performClick(nil)
        let deadline = Date().addingTimeInterval(240)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while (windowController.runner == nil || windowController.runner?.isRunning == true) && Date() < deadline
        XCTAssertEqual(windowController.runner?.isRunning, false)
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        let trees = try XCTUnwrap(analysis.tools.compactMap { $0 as? TreeSet }.first)
        XCTAssertFalse(trees.trees.isEmpty, "trees were sampled")
        XCTAssertEqual(trees.trees.last?.taxonNames.count, 9, "of the taxa of the model")
        XCTAssertEqual(given.taxonNames.count, 10, "the tree that was read is as it was")

        // the results are of the analysis as it is; changed, the tools that hold them are marked
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.6)) }
        func views(of node: NSViewController) -> [CanvasToolViewController] {
            return node.children.flatMap { views(of: $0) } + ((node as? CanvasToolViewController).map { [$0] } ?? [])
        }
        let toolViews = views(of: windowController.contentViewController!)
        XCTAssertEqual(toolViews.count, analysis.tools.count)
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        settle()
        XCTAssertFalse(mcmc.resultsAreOutOfDate)
        XCTAssertFalse(toolViews.contains { $0.outOfDateBadge?.isHidden == false })
        mcmc.generations = 30
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        settle()
        XCTAssertTrue(mcmc.resultsAreOutOfDate)
        let marked = toolViews.filter { $0.outOfDateBadge?.isHidden == false }.compactMap { $0.tool }
        XCTAssertTrue(marked.contains { $0 === mcmc })
        XCTAssertTrue(marked.contains { $0 === trees }, "\(marked.map { $0.descriptiveName })")
        XCTAssertFalse(marked.contains { $0 === model || $0 is ReadData || $0 is ReadTree }, "\(marked.map { $0.descriptiveName })")
        XCTAssertEqual(marked.count, 1 + toolViews.filter { !($0.tool is MCMC) && $0.hasContentsToInspect && $0.tool?.outOfDateRun != nil }.count)
        mcmc.generations = 10
        NotificationCenter.default.post(name: .didUpdateDocument, object: analysis)
        settle()
        XCTAssertFalse(toolViews.contains { $0.outOfDateBadge?.isHidden == false }, "as it was again")
    }

    /// The tutorial documents on the words of Europe4 are what the words, the starting tree and
    /// the scripts make: the words of nine languages under dnPhyloTKF91, a move and a monitor
    /// of the alignment of each word, and the chain of the script. A short chain runs on each
    /// document. The documents are written again when asked to, by a file called
    /// "make-europe4-tutorials" in the folder of temporary files. (The test needs a RevBayes
    /// that has dnPhyloTKF91.)
    /// The Data Filter Tool deletes a taxon from every table of counts that has it (the words of
    /// a TKF91 analysis), and its window shows the taxa of all the alignments together.
    func testTheDataFilterToolDeletesATaxonFromEveryTableOfCounts() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis(name: "filter-words")
        RevImportTests.keptEurope4.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let words = try data.readMatrixDataTask(RevImportTests.europe4Data.appendingPathComponent(RevImportTests.europe4WordsFolder))
        data.alignedDataMatrices = words
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, filter]
        try filter.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: filter, from: data, type: .alignedData)))
        data.propagateData()
        XCTAssertEqual(filter.dataMatrices.count, RevImportTests.europe4Words)
        XCTAssertTrue(zip(filter.dataMatrices, words).allSatisfy { $0 === $1 }, "a tool that has not been set passes the tables on as they came")
        XCTAssertTrue(words.allSatisfy { DataFilter.deletesTaxaOnly(from: $0) })

        // Romanian is in some of the words, and Latin in all of them
        let withRomanian = words.filter { $0.getTaxaNames().contains("Romanian") }.count
        XCTAssertTrue(withRomanian > 0 && withRomanian < words.count, "\(withRomanian)")
        var settings = DataFilter.Settings()
        settings.deletedTaxa = ["Romanian"]
        filter.settings = settings
        XCTAssertEqual(filter.dataMatrices.count, words.count)
        XCTAssertFalse(filter.dataMatrices.contains { $0.getTaxaNames().contains("Romanian") })
        XCTAssertEqual(zip(filter.dataMatrices, words).filter { $0 !== $1 }.count, withRomanian, "only the words that had the taxon are made anew")
        XCTAssertTrue(words.contains { $0.getTaxaNames().contains("Romanian") }, "the tables that came are not changed")
        for (made, came) in zip(filter.dataMatrices, words) {
            XCTAssertEqual(made.matrixName, came.matrixName)
            XCTAssertEqual(made.dataType, .NaturalNumbers)
            XCTAssertEqual(made.numberOfCountStates, came.numberOfCountStates, "the states are those of the whole table")
            XCTAssertEqual(made.getTaxaNames(), came.getTaxaNames().filter { $0 != "Romanian" })
            // the counts of the taxa that are left, without the columns only the deleted taxon had a count in
            let (taxa, rows, length) = DataFilter.counts(of: came)
            let kept = taxa.indices.filter { taxa[$0] != "Romanian" }
            let columns = (0..<length).filter { site in kept.contains { !TaxonDataContinuous.isGap(rows[$0][site]) } }
            let left = DataFilter.counts(of: made)
            XCTAssertEqual(left.siteCount, columns.count, came.matrixName)
            XCTAssertFalse((0..<left.siteCount).contains { site in left.rows.allSatisfy { TaxonDataContinuous.isGap($0[site]) } }, "no column of gaps is left")
            for (row, taxon) in kept.enumerated() {
                XCTAssertEqual(left.rows[row].map { TaxonDataContinuous.isGap($0) ? -1 : $0 }, columns.map { TaxonDataContinuous.isGap(rows[taxon][$0]) ? -1 : rows[taxon][$0] })
            }
        }
        XCTAssertTrue(filter.filterProblems.isEmpty)
        XCTAssertTrue(filter.summary.contains("word_3: 8 of 9 taxa"), filter.summary)

        // The model of the tutorial names the nine taxa and starts from a tree of the nine. Given
        // the alignments without Romanian, its tree is started without Romanian (RevBayes gives a
        // tree the taxa of the tree it is set to, whatever taxa were named).
        let document = Document()
        try document.read(from: try Data(contentsOf: RevImportTests.europe4Document("F81")), ofType: AnalysisArchivingTests.documentType)
        let tutorial = try XCTUnwrap(document.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(tutorial)
        let model = try XCTUnwrap(tutorial.tools.compactMap { $0 as? Model }.first)
        XCTAssertTrue(model.taxaWithoutDataWarnings().isEmpty)
        let given = model.alignedDataMatrices
        XCTAssertEqual(given.count, filter.dataMatrices.count)
        model.alignedDataMatrices = filter.dataMatrices
        XCTAssertEqual(AnalysisCheck.prunedStartingTrees(in: tutorial).map { $0.removed }, [["Romanian"]])
        XCTAssertTrue(model.taxaWithoutDataWarnings().isEmpty, "the taxon is not in the tree the chain starts from")
        let checked = AnalysisCheck(analysis: tutorial)
        XCTAssertTrue(checked.canRun)
        XCTAssertEqual(checked.issues.map { $0.message }, ["The tree that psi starts from has a taxon that no alignment has: Romanian. The chain starts from the tree without it."])
        // with no tree to start from, the taxon the model names stays in the tree, without data: the model is told
        let psi = try XCTUnwrap(model.nodes.compactMap { $0 as? ModelNode }.first { $0.startingValue?.inputTreeNumber != nil })
        let start = psi.startingValue
        psi.startingValue = nil
        XCTAssertEqual(model.taxaWithoutDataWarnings(), ["The model names Romanian, which no alignment has. The taxon is in the tree without data. To leave it out of the analysis, take it out of the taxa of the model."])
        XCTAssertEqual(AnalysisCheck(analysis: tutorial).issues.filter { $0.message.hasPrefix("The model names Romanian") && $0.tool === model && !$0.isError }.count, 1)
        psi.startingValue = start
        model.alignedDataMatrices = given
        XCTAssertTrue(AnalysisCheck(analysis: tutorial).issues.isEmpty)

        // the window: all the alignments together first, with the taxa of all of them
        let sheet = DataFilterSheet(sources: words, settings: DataFilter.Settings())
        XCTAssertTrue(sheet.showsAll)
        XCTAssertEqual(sheet.matrixPopUp.numberOfItems, words.count + 1)
        XCTAssertEqual(sheet.matrixPopUp.titleOfSelectedItem, DataFilterSheet.allTitle)
        XCTAssertEqual(Set(sheet.taxaPane.titles), ["Latin", "Romanian", "Portuguese", "Spanish", "Catalan", "French", "Walloon", "Friulian", "Italian"])
        XCTAssertEqual(sheet.taxaPane.titles.count, 9, "each taxon once")
        let place = try XCTUnwrap(sheet.taxaPane.includedPlaces.firstIndex(of: try XCTUnwrap(sheet.taxaPane.titles.firstIndex(of: "Romanian"))))
        sheet.taxaPane.exclude(rows: IndexSet(integer: place))
        XCTAssertEqual(sheet.settings.deletedTaxa, ["Romanian"])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "One taxon is deleted from every alignment that has it: \(withRomanian) of \(words.count) alignments are changed.")
        // one alignment: its taxa can be moved too, and its sites cannot
        sheet.matrixPopUp.selectItem(at: 3)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.matrixPopUp.titleOfSelectedItem, "word_3")
        XCTAssertEqual(sheet.taxaPane.excludedPlaces.map { sheet.taxaPane.titles[$0] }, ["Romanian"])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "word_3: 8 of 9 taxa and 7 of 7 sites are kept.")
    }

    /// A model that was made for a set of words is written over the words that arrive, when a
    /// Data Filter tool leaves some of them out: the others are not written from what the model kept.
    func testAModelOfWordsIsWrittenOverTheAlignmentsThatArrive() throws {
        let document = Document()
        try document.read(from: try Data(contentsOf: RevImportTests.europe4Document("F81")), ofType: AnalysisArchivingTests.documentType)
        let tutorial = try XCTUnwrap(document.dataSource?.analyses.first)
        RevImportTests.keptEurope4.append(tutorial)
        let model = try XCTUnwrap(tutorial.tools.compactMap { $0 as? Model }.first)
        let given = model.alignedDataMatrices
        XCTAssertEqual(given.count, RevImportTests.europe4Words)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("words-left-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func reads(_ text: String) -> Int { return text.components(separatedBy: "readCharacterDataDelimited(").count - 1 }
        var text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("1:\(given.count)) {"), text)
        XCTAssertEqual(reads(text), given.count)

        // three of the words arrive
        model.alignedDataMatrices = [given[2], given[5], given[8]]
        text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("1:3) {"), text)
        XCTAssertFalse(text.contains("1:\(given.count)) {"), text)
        XCTAssertEqual(reads(text), 3, "the words that are left out are not read")
        XCTAssertTrue(AnalysisCheck(analysis: tutorial).canRun, AnalysisCheck(analysis: tutorial).report)

        // all of them again: the model is as it was
        model.alignedDataMatrices = given
        text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("1:\(given.count)) {"), text)
        XCTAssertEqual(reads(text), given.count)
    }

    func testTheEurope4Tutorials() throws {
        try XCTSkipUnless(Tutorials.coreHas("dnPhyloTKF91"), "The RevBayes this was built with has no dnPhyloTKF91.")
        for substitution in RevImportTests.europe4Models {
            let (analysis, data, model, mcmc) = try europe4Analysis(substitution)
            XCTAssertEqual(data.alignedDataMatrices.count, RevImportTests.europe4Words, substitution)
            XCTAssertEqual(data.alignedDataMatrices.map { $0.matrixName }.prefix(3), ["word_1", "word_2", "word_3"])
            XCTAssertEqual(Set(data.alignedDataMatrices.flatMap { $0.taxonNames }),
                           ["Latin", "Romanian", "Portuguese", "Spanish", "Catalan", "French", "Walloon", "Friulian", "Italian"])
            XCTAssertEqual(data.alignedDataMatrices.map { $0.numberOfCountStates }.max(), 84)
            XCTAssertEqual(model.dataMatrices.count, RevImportTests.europe4Words)
            XCTAssertTrue(model.isResolved, substitution)
            XCTAssertTrue(model.unusedAlignments.isEmpty, "\(model.unusedAlignments.count) words not used")
            // (under the natural-class model there is a second plate, over the 3486 pairs of segments)
            XCTAssertEqual(model.plates.count, substitution == "NaturalClass" ? 2 : 1, "a plate over the words")
            XCTAssertEqual(mcmc.generations, 1000, "from the script")
            XCTAssertEqual(mcmc.burnin, 100, "from the script")
            XCTAssertEqual(mcmc.parametersExclude, ["F81": ["pi"], "GTR": ["pi", "er"], "NaturalClass": ["pi", "er_all"]][substitution], "from the script")
            XCTAssertEqual(mcmc.threads, 1)
            XCTAssertFalse(mcmc.customMonitors.contains { $0.revName == "mnAlignment" }, "the Alignment Set Tool has the monitor written: it is not kept a second time")
            mcmc.addSummaryAndDiagnosisTools()
            // (a History Set among them: the histories of the words are recorded with the samples)
            let histories = try XCTUnwrap(analysis.tools.compactMap { $0 as? HistorySet }.first, "a History Set for the histories of the words")
            XCTAssertEqual(histories.every, 10, "from the mnTKF91StochasticMap of the script")
            XCTAssertFalse(mcmc.customMonitors.contains { $0.revName == "mnTKF91StochasticMap" }, "the Stochastic Mapping Tool has the monitor written: it is not kept a second time")
            // (as often as the script records the alignments: the chain of the tutorial is short)
            let mappingSummary = try XCTUnwrap(analysis.tools.compactMap { $0 as? HistorySetSummary }.first, "a tool that summarizes the mappings")
            XCTAssertTrue(mappingSummary.source === histories)
            let alignmentSet = try XCTUnwrap(analysis.tools.compactMap { $0 as? AlignmentSet }.first, "an Alignment Set for the sampled alignments of the words")
            XCTAssertEqual(alignmentSet.every, 10, "from the mnAlignment of the script")
            if !model.plates.isEmpty { _ = model.applyTidyLayout(canvas: NSSize(width: 800, height: 800)) }
            for (tool, frame) in analysis.tidyToolFrames() { tool.frameOnCanvas = frame }
            let check = AnalysisCheck(analysis: analysis)
            XCTAssertTrue(check.canRun, check.report)
            XCTAssertTrue(check.issues.isEmpty, "\(substitution): the check of a tutorial warns of nothing: " + check.report)

            // what the MCMC Tool writes for RevBayes
            let place = directory.appendingPathComponent("script-" + substitution)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let written = try mcmc.script(outputDirectory: place).text
            for wanted in ["dnPhyloTKF91(", "mvTKF91Alignment(", "mnAlignment(x=word[monitor_index]", "_\" + monitor_index + \".saln\", printgen=10)", "mnTKF91StochasticMap(x=word[monitor_index]", "_tree_1.htrees\", printgen=10, psi)", "mvNNI(", "mvSPR(", "mvUpDownScale(", "fnDiscretizeGamma(", "fn\(substitution == "NaturalClass" ? "GTR" : substitution)("] {
                XCTAssertTrue(written.contains(wanted), "\(substitution): no \(wanted) in the script")
            }
            XCTAssertEqual(written.components(separatedBy: "stateLabels=84").count - 1, RevImportTests.europe4Words, "every word is read with the 84 states")
            if substitution == "NaturalClass" {
                // the rate of each pair of segments is one of the 55 rates of the classes, looked up in the table
                for wanted in ["class_rates ~ dnDirichlet(", "mvBetaSimplex(class_rates", "class_rates[", "simplex(er_all)", "rate_index <- ["] {
                    XCTAssertTrue(written.contains(wanted), "no \(wanted) in the script")
                }
            }
            XCTAssertFalse(written.contains("numThreads"), "one thread unless the user asks for more")

            // the document that comes with the program holds the same analysis
            let file = RevImportTests.europe4Document(substitution)
            if FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("make-europe4-tutorials").path) {
                let document = Document()
                document.dataSource = DataSource(analyses: [analysis])
                try document.data(ofType: AnalysisArchivingTests.documentType).write(to: file)
                print("EUROPE4 TUTORIAL WRITTEN: \(file.lastPathComponent), \(analysis.tools.count) tools")
            }
            let reopened = Document()
            try reopened.read(from: try Data(contentsOf: file), ofType: AnalysisArchivingTests.documentType)
            let kept = try XCTUnwrap(reopened.dataSource?.analyses.first)
            RevImportTests.keptEurope4.append(kept)
            XCTAssertEqual(kept.tools.map { $0.name }, analysis.tools.map { $0.name })
            XCTAssertEqual(kept.tools.compactMap { $0 as? ReadData }.first?.alignedDataMatrices.count, RevImportTests.europe4Words)
            XCTAssertEqual(kept.tools.compactMap { $0 as? Model }.first?.dataMatrices.count, RevImportTests.europe4Words)
            XCTAssertTrue(AnalysisCheck.resultsToClear(in: kept).isEmpty, "the document holds no results")
            XCTAssertTrue(AnalysisCheck(analysis: kept).canRun, AnalysisCheck(analysis: kept).report)
            let sampler = try XCTUnwrap(kept.tools.compactMap { $0 as? MCMC }.first)
            XCTAssertEqual(sampler.generations, 1000)
            XCTAssertEqual(sampler.burnin, 100)
            XCTAssertEqual(kept.tools.compactMap { $0 as? HistorySet }.first?.every, 10)
            XCTAssertEqual(sampler.threads, 1)
            XCTAssertEqual(sampler.parametersExclude, mcmc.parametersExclude)
            let keptPlace = directory.appendingPathComponent("kept-" + substitution)
            try FileManager.default.createDirectory(at: keptPlace, withIntermediateDirectories: true)
            XCTAssertEqual(try sampler.script(outputDirectory: keptPlace).text.replacingOccurrences(of: keptPlace.path, with: place.path), written,
                           "\(substitution): the document writes the script the analysis made from the files writes")

            // a short chain on the document's analysis (with more threads, so that it takes less time)
            // (the chain with the GTR model is much slower: its 3486 rates of exchange are moved too)
            sampler.generations = substitution == "F81" ? 100 : 20
            sampler.burnin = 0
            sampler.threads = min(8, MCMC.mostThreads)
            let finished = expectation(description: "the analysis finishes")
            var outcome: AnalysisRunner.Outcome?
            let runner = AnalysisRunner(analysis: kept)
            // (the mappings are passed on while the chain runs: how many the tool held each time is noted)
            sampler.deliversSamplesWhileRunning = true
            MCMC.historyPeekInterval = 1
            var heldWhileRunning: [Int] = []
            let watched = kept.tools.compactMap { $0 as? HistorySet }.first
            let observer = NotificationCenter.default.addObserver(forName: .historySetDidChange, object: watched, queue: nil) { _ in
                if sampler.isRunning, let count = watched?.sampleCount, count > 0 { heldWhileRunning.append(count) }
            }
            var alignmentsWhileRunning: [Int] = []
            let watchedAlignments = kept.tools.compactMap { $0 as? AlignmentSet }.first
            let alignmentObserver = NotificationCenter.default.addObserver(forName: .alignmentSetDidChange, object: watchedAlignments, queue: nil) { _ in
                if sampler.isRunning, let count = watchedAlignments?.sampleCount, count > 0 { alignmentsWhileRunning.append(count) }
            }
            defer { NotificationCenter.default.removeObserver(observer); NotificationCenter.default.removeObserver(alignmentObserver); MCMC.historyPeekInterval = 3 }
            runner.start { result in
                outcome = result
                finished.fulfill()
            }
            let started = Date()
            wait(for: [finished], timeout: 900)
            XCTAssertEqual(outcome, .finished, sampler.log)
            // (the 20 generations with GTR are 3 samples, too few to count on a look that finds one whole)
            if substitution == "F81" {
                XCTAssertFalse(heldWhileRunning.isEmpty, "the Stochastic Mapping Tool is given mappings while the chain runs")
                XCTAssertLessThan(heldWhileRunning.first ?? Int.max, sampler.generations / 10 + 1)
            }
            XCTAssertEqual(heldWhileRunning, heldWhileRunning.sorted(), "and more each time")
            if substitution == "F81" {
                XCTAssertFalse(alignmentsWhileRunning.isEmpty, "the Alignment Set Tool is given alignments while the chain runs")
            }
            XCTAssertEqual(alignmentsWhileRunning, alignmentsWhileRunning.sorted())
            print("ALIGNMENTS WHILE RUNNING \(substitution): \(alignmentsWhileRunning)")
            print("MAPPINGS WHILE RUNNING \(substitution): \(heldWhileRunning)")
            XCTAssertFalse(kept.tools.compactMap { $0 as? TreeSet }.allSatisfy { $0.trees.isEmpty }, "the chain's trees arrive at a Tree Set")
            // a history of each word every 10 generations, from generation 0, with its alignment and its tree
            let set = try XCTUnwrap(kept.tools.compactMap { $0 as? HistorySet }.first)
            XCTAssertEqual(set.histories.count, RevImportTests.europe4Words)
            XCTAssertEqual(set.sampleCount, sampler.generations / 10 + 1)
            XCTAssertEqual(set.histories.map { $0.label }.prefix(2), ["word_1", "word_2"])
            let sample = try XCTUnwrap(set.histories.last?.samples().first)
            XCTAssertEqual(sample.taxa.count, sample.rows.count)
            XCTAssertFalse(sample.taxa.isEmpty, "the taxa that have the word")
            XCTAssertNotNil(sample.sequences(in: try XCTUnwrap(set.tree(of: set.histories[RevImportTests.europe4Words - 1], run: 1, iteration: 0))))
            let packed = set.savedSize
            let text = set.histories.reduce(0) { $0 + $1.maps.reduce(0) { $0 + $1.utf8.count } + $1.alignments.reduce(0) { $0 + $1.utf8.count } }
            print("EUROPE4 HISTORIES \(substitution): run \(String(format: "%.1f", Date().timeIntervalSince(started))) s, \(sampler.generations) generations, text of the histories \(text) bytes, \(packed) bytes as saved")
            let files = (try? FileManager.default.contentsOfDirectory(atPath: try XCTUnwrap(sampler.outputDirectory).path)) ?? []
            XCTAssertEqual(files.filter { $0.hasPrefix("samples_alignment_") && $0.hasSuffix(".saln") }.count, RevImportTests.europe4Words, "a file of sampled alignments for each word")
            XCTAssertFalse(files.contains { $0.contains("_mnAlignment_") }, "and not a second one")
            // the alignment of each word every 10 generations, in the Alignment Set
            let sampledAlignments = try XCTUnwrap(kept.tools.compactMap { $0 as? AlignmentSet }.first)
            XCTAssertEqual(sampledAlignments.alignments.count, RevImportTests.europe4Words)
            // and the summary of the mappings of all the words, in the document's analysis
            let keptSummary = try XCTUnwrap(kept.tools.compactMap { $0 as? HistorySetSummary }.first, "the document has the tool that summarizes the mappings")
            XCTAssertTrue(keptSummary.source === set)
            let ofAll = MappingSummarizer(histories: set.histories, burninFraction: set.burninFraction).summary(scope: .all)
            XCTAssertEqual(ofAll.alignments, RevImportTests.europe4Words)
            XCTAssertEqual(ofAll.mappings + ofAll.burnin, sampler.generations / 10 + 1)
            XCTAssertEqual(ofAll.statistics.count, 5)
            print("EUROPE4 MAPPING SUMMARY \(substitution): \(ofAll.mappings) mappings; " + ofAll.statistics.map { "\($0.name) \(MappingSummary.text($0.mean))" }.joined(separator: ", "))
            XCTAssertEqual(sampledAlignments.sampleCount, sampler.generations / 10 + 1)
            XCTAssertEqual(sampledAlignments.alignments.map { $0.label }.prefix(2), ["word_1", "word_2"])
            XCTAssertEqual(sampledAlignments.alignments.last?.samples().last?.rows, set.histories.last?.samples().last?.rows, "the alignment the last mapping was drawn for")
        }
    }
}
