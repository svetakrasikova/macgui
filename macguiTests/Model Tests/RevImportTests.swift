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
        let imported = model.readRev(RevImportTests.jukesCantor)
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
}
