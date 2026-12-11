//
//  ModelLibraryTests.swift
//  macguiTests
//
//  The ready-made models of the Model Tool: those that come with the program,
//  and those fetched from a repository.
//

import XCTest
@testable import macgui

class ModelLibraryTests: XCTestCase {

    var directory: URL!
    var analysis: Analysis!
    var matrix: DataMatrix!
    var library: ModelLibrary!
    let frame = NSRect(x: 0, y: 0, width: 50, height: 50)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dataFile = directory.appendingPathComponent("primates.nex")
        try MCMCToolTests.alignment.write(to: dataFile, atomically: true, encoding: .utf8)
        analysis = Analysis(name: "Library")
        matrix = try XCTUnwrap(try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(dataFile).first)
        library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func newModel(withData: Bool) -> Model {
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        if withData { model.alignedDataMatrices = [matrix] }
        return model
    }

    // MARK: - The models that come with the program

    func testTheProgramCarriesItsModels() throws {
        XCTAssertNotNil(library.bundledFolder, "the folder of models is in the application")
        XCTAssertEqual(library.models.count, 40)
        XCTAssertEqual(Set(library.categories.map { $0.name }), ["Introductory models", "Nucleotide substitution models", "Protein substitution models", "Time trees and clocks", "Diversification rates", "Model selection", "Morphological models", "Continuous traits", "Selection", "Partitioned data"])
        XCTAssertEqual(library.categories.first { $0.name == "Nucleotide substitution models" }?.models.count, 11)
        XCTAssertEqual(library.models.filter { $0.needsTree }.count, 17)
        XCTAssertFalse(try XCTUnwrap(library.model(withID: "Yule_ObservedTree")).needsAlignment)
        let gtr = try XCTUnwrap(library.model(withID: "GTR_Gamma"))
        XCTAssertEqual(gtr.title, "GTR + Gamma")
        XCTAssertEqual(gtr.dataType, "DNA")
        XCTAssertEqual(gtr.version, 1)
        XCTAssertFalse(gtr.isDownloaded)
        XCTAssertTrue(gtr.summary.contains("general time-reversible"))
        XCTAssertNil(LibraryModel(id: "x", text: "y ~ dnExponential(1.0)"), "a script that does not say what it is, is not a model of the library")
        XCTAssertNil(LibraryModel(id: "../x", text: "#@ title: X"))
    }

    /// A script is read the same way each time: the nodes one line makes (a variable and the plain
    /// numbers its distribution is given) are kept in the order they are made.
    func testAScriptIsReadTheSameWayEachTime() throws {
        let text = """
        alpha ~ dnUniform(0.0, 1E8)
        moves.append( mvScale(alpha, weight=2.0) )
        beta ~ dnGamma(2.0, 4.0)
        moves.append( mvScale(beta, weight=2.0) )
        mu ~ dnNormal(alpha, beta)
        moves.append( mvSlide(mu, weight=2.0) )
        """
        var orders = Set<[String]>()
        var scripts = Set<String>()
        for _ in 0..<40 {
            let model = newModel(withData: false)
            let read = model.readRev(text)
            XCTAssertTrue(read.problems.isEmpty, read.notesText)
            orders.insert(model.nodes.map { $0.parameterName ?? "?" })
            scripts.insert(try ModelRevGenerator(model: model, dataDirectory: directory).generate().text)
        }
        XCTAssertEqual(orders.count, 1, "\(orders)")
        XCTAssertEqual(scripts.count, 1)
        let order = try XCTUnwrap(orders.first)
        XCTAssertEqual(order.count, 7, "\(order)")
        XCTAssertEqual(order.filter { ["alpha", "beta", "mu"].contains($0) }, ["alpha", "beta", "mu"])
    }

    /// Every model is drawn whole without data, and with data it is a model RevBayes builds.
    func testEveryModelIsDrawnAndIsBuiltByRevBayes() throws {
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        // (the models that are given a tree are tried with the Read Tree tool, in ReadTreeTests)
        // (and those of morphological or continuous characters with data of their kind, there too)
        for entry in library.models where !entry.needsTree && entry.needsAlignment && ["DNA", "Protein"].contains(entry.dataType) && entry.source.isEmpty {
            XCTAssertTrue(library.isAvailable(entry), "\(entry.id) is not available")

            // without data: everything is there, waiting for the alignment
            let waiting = newModel(withData: false)
            let first = waiting.readRev(entry.text)
            XCTAssertTrue(first.problems.isEmpty, "\(entry.id): \(first.notesText)")
            XCTAssertEqual(first.unclampedVariables, ["seq"], entry.id)

            // with data: nothing is left to say
            let model = newModel(withData: true)
            let second = model.readRev(entry.text)
            XCTAssertTrue(second.notes.isEmpty, "\(entry.id): \(second.notesText)")
            XCTAssertEqual(model.nodes.count, waiting.nodes.count, entry.id)
            XCTAssertEqual(model.plates.count, waiting.plates.count, entry.id)
            let seq = try XCTUnwrap(model.nodes.first { $0.parameterName == "seq" }, entry.id)
            XCTAssertNotNil(seq.observedValue, entry.id)
            if entry.dataType != "DNA" {
                seq.observedValue = nil     // the alignment of the tests is DNA
            }

            // connecting the data afterward gives the same model as having it from the start
            waiting.alignedDataMatrices = [matrix]
            if entry.dataType == "DNA" {
                try XCTUnwrap(waiting.nodes.first { $0.parameterName == "seq" }).observedValue = TypeBundle(dataMatrix: matrix)
            }
            let folder = directory.appendingPathComponent(entry.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = try ModelRevGenerator(model: model, dataDirectory: folder).generate()
            XCTAssertEqual(try ModelRevGenerator(model: waiting, dataDirectory: folder).generate().text, script.text, entry.id)
            if entry.dataType == "DNA" {
                XCTAssertTrue(script.variablesWithoutMoves.isEmpty, "\(entry.id): no moves for \(script.variablesWithoutMoves)")
            }

            // RevBayes builds it
            for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
            let file = folder.appendingPathComponent("model.Rev")
            // (in a workspace of its own, as the MCMC Tool runs it)
            try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\n").write(to: file, atomically: true, encoding: .utf8)
            _ = bridge.takeOutput()
            let outcome = bridge.sourceFile(file.path)
            let output = bridge.takeOutput() ?? ""
            XCTAssertEqual(outcome, 0, "\(entry.id): \(output)\n\(script.text)")
        }
    }

    /// A model that needs neither an alignment nor a tree is whole as it comes, and RevBayes runs it.
    func testTheModelsThatNeedNoDataRunAsTheyCome() throws {
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let entries = library.models.filter { !$0.needsTree && !$0.needsAlignment }
        XCTAssertEqual(entries.map { $0.id }, ["Binomial"])
        for entry in entries {
            let model = newModel(withData: false)
            let imported = model.readRev(entry.text)
            XCTAssertTrue(imported.notes.isEmpty, "\(entry.id): \(imported.notesText)")
            XCTAssertTrue(model.isResolved, "\(entry.id): \(model.unresolvedReasons)")
            let folder = directory.appendingPathComponent(entry.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = try ModelRevGenerator(model: model, dataDirectory: folder).generate()
            XCTAssertTrue(script.variablesWithoutMoves.isEmpty, "\(entry.id): no moves for \(script.variablesWithoutMoves)")
            let file = folder.appendingPathComponent("model.Rev")
            try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=20)\n").write(to: file, atomically: true, encoding: .utf8)
            _ = bridge.takeOutput()
            let outcome = bridge.sourceFile(file.path)
            XCTAssertEqual(outcome, 0, "\(entry.id): \(bridge.takeOutput() ?? "")\n\(script.text)")
        }
        // the coin: 63 heads in 100 flips, and the moves of the tutorial
        let coin = newModel(withData: false)
        coin.readRev(try XCTUnwrap(library.model(withID: "Binomial")).text)
        let text = try ModelRevGenerator(model: coin, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("k.clamp(63)"), text)
        XCTAssertTrue(text.contains("moves.append( mvSlide(p, weight=1.0, delta=0.1, tune=TRUE) )"), text)
    }

    /// A tutorial's script of a model of DNA, as it is written there: with an alignment, RevBayes runs it.
    func testTheTutorialModelsOfDNARun() throws {
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let entries = library.models.filter { !$0.source.isEmpty && $0.dataType == "DNA" && !$0.needsTree }
        XCTAssertEqual(Set(entries.map { $0.id }), ["SubstitutionModelAveraging", "Partition_Uniform", "Partition_ByGene", "Partition_ByCodon"])
        for entry in entries {
            let waiting = newModel(withData: false)
            let first = waiting.readRev(entry.text)
            XCTAssertTrue(first.problems.isEmpty, "\(entry.id): \(first.notesText)")
            let model = newModel(withData: true)
            if entry.matrixCount > 1 {
                // a model of partitioned data: as many alignments as it is of (genes that code for protein, for a model by codon position)
                XCTAssertFalse(waiting.isResolved, entry.id)
                let reader = ReadData(frameOnCanvas: frame, analysis: analysis)
                let text = entry.id == "Partition_ByCodon" ? ReadTreeTests.codingGene : MCMCToolTests.alignment
                model.alignedDataMatrices = try (1...entry.matrixCount).map { index in
                    let file = directory.appendingPathComponent("\(entry.id)_gene\(index).nex")
                    try text.write(to: file, atomically: true, encoding: .utf8)
                    return try XCTUnwrap(try reader.readMatrixDataTask(file).first)
                }
            }
            let imported = model.readRev(entry.text)
            // (the scripts of the partition tutorial name their own outgroup, a taxon other data does not
            // have: that is said, and the outgroup of the data is used)
            let others = imported.notes.filter { !$0.reason.contains("outgroup") }
            XCTAssertTrue(others.isEmpty, "\(entry.id): \(imported.notesText)")
            let folder = directory.appendingPathComponent(entry.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = try ModelRevGenerator(model: model, dataDirectory: folder).generate()
            for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
            let file = folder.appendingPathComponent("model.Rev")
            try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=10)\n").write(to: file, atomically: true, encoding: .utf8)
            _ = bridge.takeOutput()
            XCTAssertEqual(bridge.sourceFile(file.path), 0, "\(entry.id): \(bridge.takeOutput() ?? "")\n\(script.text)")
            // each element of the sequences is observed to be the alignment of its part
            if entry.id == "Partition_ByGene" {
                XCTAssertTrue(script.text.contains("data_parts[1] <- data_1"), script.text)
                XCTAssertTrue(script.text.contains("data_parts[2] <- data_2"), script.text)
                XCTAssertTrue(script.text.contains(".clamp(data_parts["), script.text)
            }
            if entry.id == "Partition_ByCodon" {
                // two parts of each gene: its first two codon positions, and its third
                XCTAssertTrue(script.text.contains("data_parts[2] <- data_1"), script.text)
                XCTAssertTrue(script.text.contains("data_parts[2].setCodonPartition(3)"), script.text)
                XCTAssertTrue(script.text.contains("data_parts[3].setCodonPartition(v(1, 2))") || script.text.contains("data_parts[3].setCodonPartition([1, 2])"), script.text)
            }
            if entry.id == "Partition_Uniform" {
                XCTAssertTrue(script.text.contains(".clamp(concatenate(data_1, data_2))"), script.text)
            }
        }
    }

    /// The subsets a Partition tool makes of one alignment are the parts of a partitioned model:
    /// the Model tool is given each as an alignment, and RevBayes runs the model on them.
    func testTheSubsetsOfAPartitionToolAreThePartsOfAModel() throws {
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let file = directory.appendingPathComponent("whole.nex")
        try MCMCToolTests.alignment.write(to: file, atomically: true, encoding: .utf8)
        let reader = ReadData(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, partition]
        reader.alignedDataMatrices = try reader.readMatrixDataTask(file)
        try partition.connectAlignedData(from: reader)
        analysis.arrows.append(try XCTUnwrap(Connection(to: partition, from: reader, type: .alignedData)))
        func newConnectedModel() throws -> Model {
            let model = Model(frameOnCanvas: frame, analysis: analysis)
            analysis.tools.append(model)
            try model.connectAlignedData(from: partition)
            analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: partition, type: .alignedData)))
            reader.propagateData()
            return model
        }
        var model = try newConnectedModel()
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["whole"])

        // two subsets, by codon position, and nothing left over
        var settings = DataPartition.Settings()
        let all = Array(1...40)
        settings.subsets["whole"] = [
            DataPartition.Subset(name: "pos12", sites: (DataPartition.sites(atCodonPosition: 1, among: all) + DataPartition.sites(atCodonPosition: 2, among: all)).sorted()),
            DataPartition.Subset(name: "pos3", sites: DataPartition.sites(atCodonPosition: 3, among: all)),
        ]
        partition.settings = settings
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["pos12", "pos3"], "the model has the subsets as soon as they are made")
        XCTAssertEqual(model.alignedDataComingIn().map { $0.matrixName }, ["pos12", "pos3"])

        for id in ["Partition_ByGene", "Partition_Uniform"] {
            let entry = try XCTUnwrap(library.model(withID: id))
            model = try newConnectedModel()
            XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["pos12", "pos3"])
            let imported = model.readRev(entry.text)
            let others = imported.notes.filter { !$0.reason.contains("outgroup") }
            XCTAssertTrue(others.isEmpty, "\(id): \(imported.notesText)")
            XCTAssertTrue(model.isResolved, id)
            let folder = directory.appendingPathComponent("subsets-" + id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = try ModelRevGenerator(model: model, dataDirectory: folder).generate()
            XCTAssertEqual(Set(script.dataFiles.map { $0.0.matrixName }), ["pos12", "pos3"], id)
            for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
            // (the files RevBayes reads hold the sites of each subset: 27 and 13 of the 40)
            for (matrix, url) in script.dataFiles {
                let written = try String(contentsOf: url, encoding: .utf8)
                XCTAssertTrue(written.contains(matrix.matrixName == "pos12" ? "nchar=27" : "nchar=13"), written)
            }
            let run = folder.appendingPathComponent("model.Rev")
            try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=10)\n").write(to: run, atomically: true, encoding: .utf8)
            _ = bridge.takeOutput()
            XCTAssertEqual(bridge.sourceFile(run.path), 0, "\(id): \(bridge.takeOutput() ?? "")\n\(script.text)")
            XCTAssertTrue(model.unusedAlignmentWarnings().isEmpty, "a model that uses every alignment it is given has nothing to say")
            if id == "Partition_ByGene" {
                XCTAssertTrue(script.text.contains("data_parts[1] <- data_1"), script.text)
                XCTAssertTrue(script.text.contains("data_parts[2] <- data_2"), script.text)
            } else {
                XCTAssertTrue(script.text.contains(".clamp(concatenate(data_1, data_2))"), script.text)
            }
        }

        // three subsets for a model of two
        settings.subsets["whole"] = [DataPartition.Subset(name: "a", sites: Array(1...10)), DataPartition.Subset(name: "b", sites: Array(11...20)),
                                     DataPartition.Subset(name: "c", sites: Array(21...40))]
        partition.settings = settings
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["a", "b", "c"])
        // a new model of two parts takes the first two subsets
        let two = try newConnectedModel()
        _ = two.readRev(try XCTUnwrap(library.model(withID: "Partition_ByGene")).text)
        XCTAssertEqual(try ModelRevGenerator(model: two, dataDirectory: directory.appendingPathComponent("two")).generate().dataFiles.map { $0.0.matrixName }, ["a", "b"])
        // and the user is told of the subset it does not use, before the run
        XCTAssertEqual(two.unusedAlignments.map { $0.matrixName }, ["c"])
        XCTAssertEqual(two.unusedAlignmentWarnings(), ["The model uses 2 of the 3 alignments it is given. It does not use c: the sites of that alignment are not in the analysis."])
        let checked = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(checked.warnings.contains { $0.tool === two && $0.message.hasPrefix("The model uses 2 of the 3 alignments") }, checked.report)
        XCTAssertTrue(checked.report.contains("It does not use c"), checked.report)
        // (the model was of pos12 and pos3, which are no longer made: it says so, and does not run on other data)
        XCTAssertFalse(model.isResolved)
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory.appendingPathComponent("three")).generate()) { error in
            XCTAssertTrue("\(error)".contains("the alignment pos3 is no longer connected to the model"), "\(error)")
        }
        // one subset and sites left over: the left-over sites are a part too
        settings.subsets["whole"] = [DataPartition.Subset(name: "start", sites: Array(1...12))]
        partition.settings = settings
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["start", "whole_unassigned"])
        // and with no subsets the model has the alignment again
        partition.settings = DataPartition.Settings()
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["whole"])
    }

    func testTheIndexMatchesTheModels() throws {
        // (scripts/make-model-index.py writes it; it is what a repository serves)
        let folder = try XCTUnwrap(library.bundledFolder)
        let index = try JSONDecoder().decode(ModelLibrary.Index.self, from: Data(contentsOf: folder.appendingPathComponent("index.json")))
        XCTAssertEqual(Set(index.models.map { $0.id }), Set(library.models.map { $0.id }))
        for entry in index.models {
            let data = try Data(contentsOf: folder.appendingPathComponent(entry.file))
            XCTAssertEqual(entry.sha256, ModelLibrary.sha256(data), "\(entry.id): run scripts/make-model-index.py")
            XCTAssertEqual(entry.version, library.model(withID: entry.id)?.version, entry.id)
        }
    }

    // MARK: - A repository

    func testNewAndNewerModelsAreDownloaded() async throws {
        let repository = directory.appendingPathComponent("repository", isDirectory: true)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        var entries: [ModelLibrary.Index.Entry] = []
        func publish(_ id: String, _ text: String, version: Int, sha256: String? = nil) throws {
            let data = Data(text.utf8)
            try data.write(to: repository.appendingPathComponent(id + ".Rev"))
            entries.append(.init(id: id, file: id + ".Rev", version: version, sha256: sha256 ?? ModelLibrary.sha256(data)))
        }
        try publish("Exponential", "#@ title: An exponential\n#@ category: Small models\n#@ version: 1\nx ~ dnExponential(1.0)\n", version: 1)
        try publish("JC", "#@ title: Jukes-Cantor, revised\n#@ category: Nucleotide substitution models\n#@ version: 2\nnum_states <- 4\nQ := fnJC(num_states)\n", version: 2)
        try publish("K80", "#@ title: An older K80\n#@ version: 1\nx ~ dnExponential(1.0)\n", version: 1)
        try publish("Damaged", "#@ title: Damaged on the way\n#@ version: 1\nx ~ dnExponential(1.0)\n", version: 1, sha256: String(repeating: "0", count: 64))
        try publish("Future", "#@ title: From a later RevBayes\n#@ version: 1\nx ~ dnNotYetWritten(1.0)\n", version: 1)
        entries.append(.init(id: "../escape", file: "../escape.Rev", version: 1, sha256: ""))
        try JSONEncoder().encode(ModelLibrary.Index(models: entries)).write(to: repository.appendingPathComponent("index.json"))

        let changed = expectation(forNotification: ModelLibrary.didChange, object: library)
        let downloaded = try await library.refresh(from: repository)
        await fulfillment(of: [changed], timeout: 5)
        XCTAssertEqual(downloaded, 3, "the new model, the newer one, and the one from the future")

        XCTAssertEqual(library.models.count, 42)
        XCTAssertEqual(library.model(withID: "Exponential")?.isDownloaded, true)
        XCTAssertEqual(library.model(withID: "JC")?.title, "Jukes-Cantor, revised", "a newer version replaces the one that came with the program")
        XCTAssertEqual(library.model(withID: "K80")?.title, "Kimura 2-parameter (K80)", "the same version does not")
        XCTAssertNil(library.model(withID: "Damaged"), "a file that is not what the index says is left out")
        XCTAssertEqual(library.categories.last?.name, "Small models")

        // a model this RevBayes cannot draw is listed, but cannot be chosen
        let future = try XCTUnwrap(library.model(withID: "Future"))
        XCTAssertFalse(library.isAvailable(future))
        XCTAssertTrue(library.isAvailable(try XCTUnwrap(library.model(withID: "Exponential"))))

        // nothing more to fetch the second time; and the downloads are still there the next time the program starts
        let again = try await library.refresh(from: repository)
        XCTAssertEqual(again, 0)
        let restarted = ModelLibrary(downloadFolder: library.downloadFolder)
        XCTAssertEqual(restarted.model(withID: "JC")?.version, 2)

        // a repository that is not there is an error for the one who asked, and changes nothing
        do {
            _ = try await library.refresh(from: directory.appendingPathComponent("nowhere", isDirectory: true))
            XCTFail("no error")
        } catch {}
        XCTAssertEqual(library.models.count, 42)
    }

    func testCheckingAtStartupIsAPreference() {
        let key = ModelLibrary.DefaultsKey.checkAtStartup
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(library.checksAtStartup, "on until the user turns it off")
        library.checksAtStartup = false
        XCTAssertFalse(ModelLibrary(downloadFolder: library.downloadFolder).checksAtStartup)
        XCTAssertEqual(library.repositoryURL?.absoluteString, ModelLibrary.defaultRepository)
    }

    // MARK: - On the canvas

    /// Loading a model without plates after one with plates used to draw the arrows over the variables.
    func testArrowsAreDrawnUnderTheVariables() throws {
        let model = newModel(withData: true)
        let windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        windowController.tool = model
        windowController.showWindow(nil)
        defer { windowController.close() }
        let canvas = try XCTUnwrap((windowController.contentViewController as? ModelToolViewController)?.canvasViewController)

        for id in ["GTR_Gamma", "StrictClock_BirthDeath", "JC", "StrictClock_BirthDeath"] {
            model.readRev(try XCTUnwrap(library.model(withID: id)).text)
            canvas.resetCanvasView()
            let views = canvas.canvasView.subviews
            let arrows = canvas.children.compactMap { ($0 as? ArrowViewController)?.view }.compactMap { views.firstIndex(of: $0) }
            let nodes = canvas.children.compactMap { $0 as? ModelCanvasItemViewController }.compactMap { views.firstIndex(of: $0.view) }
            let plates = canvas.children.compactMap { $0 as? ResizableCanvasObjectViewController }.compactMap { views.firstIndex(of: $0.view) }
            XCTAssertEqual(nodes.count, model.nodes.count, id)
            XCTAssertEqual(arrows.count, model.edges.count, id)
            XCTAssertEqual(plates.count, model.plates.count, id)
            // later in the list of views is nearer the viewer
            XCTAssertLessThan(try XCTUnwrap(arrows.max()), try XCTUnwrap(nodes.min()), "\(id): an arrow is drawn over a variable")
            if let highestPlate = plates.max() {
                XCTAssertLessThan(highestPlate, try XCTUnwrap(arrows.min()), "\(id): a plate is drawn over an arrow")
            }
        }
    }

    /// Each variable has its name written under it, and the name follows a change.
    func testEachVariableHasItsNameUnderIt() throws {
        let model = newModel(withData: true)
        let windowController = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.modelTool) as? ModelToolWindowController)
        windowController.tool = model
        windowController.showWindow(nil)
        defer { windowController.close() }
        let canvas = try XCTUnwrap((windowController.contentViewController as? ModelToolViewController)?.canvasViewController)
        model.readRev(try XCTUnwrap(library.model(withID: "GTR_Gamma")).text)
        canvas.resetCanvasView()
        let sheet = canvas.canvasView!
        func draw() -> NSBitmapImageRep? {
            guard let bitmap = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) else { return nil }
            sheet.cacheDisplay(in: sheet.bounds, to: bitmap)
            return bitmap
        }
        _ = draw()

        let items = canvas.children.compactMap { $0 as? ModelCanvasItemViewController }
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let view = try XCTUnwrap(item.view as? ModelCanvasItemView)
            let node = try XCTUnwrap(item.tool as? ModelNode)
            XCTAssertEqual(view.nameLayer.string as? String, node.parameterName)
            // the name is on the canvas itself, centered under the node
            let name = view.nameView
            XCTAssertTrue(name.superview === sheet)
            XCTAssertEqual(name.frame.midX, view.frame.midX, accuracy: 1)
            XCTAssertFalse(name.frame.intersects(view.frame))
            XCTAssertLessThan(name.frame.maxY, view.frame.minY + 0.5)
            XCTAssertEqual(Double(view.nameLayer.foregroundColor?.alpha ?? 0), 0.5, accuracy: 0.01)
            XCTAssertNil(sheet.hitTest(sheet.convert(NSPoint(x: name.frame.midX, y: name.frame.midY), to: sheet.superview)) as? ModelNodeNameView)
        }

        // over the plates and under the arrows, which are under the nodes
        let depth: (NSView) -> CGFloat = { $0.layer?.zPosition ?? 0 }
        let names = items.compactMap { ($0.view as? ModelCanvasItemView)?.nameView }
        let plates = canvas.children.compactMap { ($0 as? ResizableCanvasObjectViewController)?.view }
        let arrows = canvas.children.compactMap { ($0 as? ArrowViewController)?.view }
        XCTAssertFalse(plates.isEmpty)
        XCTAssertFalse(arrows.isEmpty)
        for name in names {
            for plate in plates { XCTAssertGreaterThan(depth(name), depth(plate)) }
            for arrow in arrows { XCTAssertLessThan(depth(name), depth(arrow)) }
            for item in items { XCTAssertLessThan(depth(name), depth(item.view)) }
        }

        // the name goes with the node when it is moved, and with it when it is removed
        let moved = try XCTUnwrap(items.last?.view as? ModelCanvasItemView)
        moved.setFrameOrigin(NSPoint(x: moved.frame.minX + 40, y: moved.frame.minY - 30))
        XCTAssertEqual(moved.nameView.frame.midX, moved.frame.midX, accuracy: 1)
        XCTAssertLessThan(moved.nameView.frame.maxY, moved.frame.minY + 0.5)
        moved.setFrameOrigin(NSPoint(x: moved.frame.minX - 40, y: moved.frame.minY + 30))

        let first = items[0]
        (first.tool as? ModelNode)?.parameterName = "a_new_name"
        let bitmap = draw()
        XCTAssertEqual((first.view as? ModelCanvasItemView)?.nameLayer.string as? String, "a_new_name")

        // the names of a graph that is replaced go with it
        canvas.resetCanvasView()
        XCTAssertEqual(sheet.subviews.filter { $0 is ModelNodeNameView }.count, 0)
        _ = draw()
        XCTAssertEqual(sheet.subviews.filter { $0 is ModelNodeNameView }.count, model.nodes.count)

        if let bitmap = bitmap {
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("model-names.png"))
        }
    }

    // MARK: - Where the variables are drawn

    func testAnExportedModelKeepsItsArrangement() throws {
        let model = newModel(withData: true)
        model.readRev(try XCTUnwrap(library.model(withID: "HKY_Gamma")).text)
        // the user moves a variable and resizes the plate
        let kappa = try XCTUnwrap(model.nodes.first { $0.parameterName == "kappa" })
        kappa.frameOnCanvas.origin = NSPoint(x: 33, y: 77)
        model.plates[0].frameOnCanvas = NSRect(x: 400, y: 410, width: 140, height: 120)

        let written = try model.revScript().text
        XCTAssertTrue(written.contains("#@ node: kappa 33 77"), written)
        XCTAssertTrue(written.contains("#@ plate: i 400 410 140 120"), written)

        let second = newModel(withData: true)
        XCTAssertTrue(second.readRev(written).notes.isEmpty)
        for node in model.nodes {
            let other = try XCTUnwrap(second.nodes.first { $0.parameterName == node.parameterName })
            XCTAssertEqual(other.frameOnCanvas, node.frameOnCanvas, node.parameterName ?? "")
        }
        XCTAssertEqual(second.plates[0].frameOnCanvas, model.plates[0].frameOnCanvas)
        XCTAssertEqual(try second.revScript().text, written)

        // a script without the lines is arranged tidily, as before
        let plain = written.components(separatedBy: "\n").filter { !$0.hasPrefix("#@") }.joined(separator: "\n")
        let third = newModel(withData: true)
        third.readRev(plain)
        XCTAssertNotEqual(third.nodes.first { $0.parameterName == "kappa" }?.frameOnCanvas.origin, NSPoint(x: 33, y: 77))
    }
}
