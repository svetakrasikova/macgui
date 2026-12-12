//
//  PartitionToolTests.swift
//  macguiTests
//
//  The Partition Tool with each of the tools it can be connected to: those that give it aligned
//  data, and those that take the subsets it makes.
//

import XCTest
@testable import macgui

class PartitionToolTests: XCTestCase {

    var directory: URL!
    var keptAnalyses: [Analysis] = []
    let frame = NSRect(x: 10, y: 20, width: 50, height: 50)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("partition-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Made-up data

    static let taxa = ["Ant", "Bee", "Cat", "Dog", "Eel", "Fox", "Gnu", "Hen"]

    /// Made-up sequences of eight taxa that are related as ((Ant,Bee),(Cat,Dog)),((Eel,Fox),(Gnu,Hen)).
    /// The sites from `fastFrom` on (counted from 1) change about six times as often as those before.
    static func sequences(sites: Int, seed: UInt64, fastFrom: Int? = nil) -> [String] {
        var state = seed
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31)
        }
        func base() -> Character { return Array("ACGT")[min(Int(next() * 4), 3)] }
        func evolve(_ parent: [Character], _ rate: Double) -> [Character] {
            return parent.enumerated().map { site, character in
                let fast = fastFrom.map { site + 1 >= $0 } ?? false
                return next() < rate * (fast ? 2.0 : 0.3) ? base() : character
            }
        }
        let root = (0..<sites).map { _ in base() }
        let pairs = [evolve(evolve(root, 0.05), 0.05), evolve(evolve(root, 0.05), 0.05), evolve(evolve(root, 0.08), 0.05), evolve(evolve(root, 0.08), 0.05)]
        return pairs.flatMap { pair in [String(evolve(pair, 0.04)), String(evolve(pair, 0.04))] }
    }

    static func nexus(_ sequences: [String]) -> String {
        return "#NEXUS\nbegin data;\n   dimensions ntax=\(sequences.count) nchar=\(sequences[0].count);\n   format datatype=dna missing=? gap=-;\n   matrix\n"
            + zip(taxa, sequences).map { "   \($0) \($1)" }.joined(separator: "\n") + "\n   ;\nend;\n"
    }

    func file(_ name: String, _ text: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A Read Data tool that has read alignments of these names and numbers of sites.
    func reader(in analysis: Analysis, _ files: [(name: String, sites: Int, fastFrom: Int?)]) throws -> ReadData {
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(data)
        var read: [DataMatrix] = []
        for (index, entry) in files.enumerated() {
            let url = try file(entry.name + ".nex", PartitionToolTests.nexus(PartitionToolTests.sequences(sites: entry.sites, seed: UInt64(11 + index), fastFrom: entry.fastFrom)))
            read += try data.readMatrixDataTask(url)
        }
        data.alignedDataMatrices = read
        return data
    }

    func newAnalysis() -> Analysis {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        return analysis
    }

    /// Draw a green triangle arrow from one tool to another, as the window does.
    func connect(_ from: DataTool, to: DataTool) throws {
        let analysis = from.analysis
        if !analysis.tools.contains(where: { $0 === to }) { analysis.tools.append(to) }
        try to.connectAlignedData(from: from)
        analysis.arrows.append(try XCTUnwrap(Connection(to: to, from: from, type: .alignedData)))
    }

    func sequence(_ matrix: DataMatrix?, _ taxon: String) -> String {
        return matrix?.getTaxonData(name: taxon)?.characterDataString() ?? ""
    }

    func sites(_ matrix: DataMatrix?) -> Int { return matrix.map { DataFilter.rows(of: $0).siteCount } ?? -1 }

    func halves(of name: String, _ count: Int, _ first: String = "first", _ second: String = "second") -> DataPartition.Settings {
        var settings = DataPartition.Settings()
        settings.subsets[name] = [DataPartition.Subset(name: first, sites: Array(1...count / 2)), DataPartition.Subset(name: second, sites: Array((count / 2 + 1)...count))]
        return settings
    }

    // MARK: - The tools before it

    /// Read Data: the alignments of several files each have their own subsets.
    func testAfterAReadDataTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("geneA", 120, nil), ("geneB", 90, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        data.propagateData()
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["geneA", "geneB"])
        var settings = halves(of: "geneB", 90, "B1", "B2")
        partition.settings = settings
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["geneA", "B1", "B2"])
        XCTAssertTrue(partition.dataMatrices[0] === data.alignedDataMatrices[0])
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [120, 45, 45])
        settings.subsets["geneA"] = [DataPartition.Subset(name: "A3", sites: DataPartition.sites(atCodonPosition: 3, among: Array(1...120)))]
        partition.settings = settings
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["A3", "geneA_unassigned", "B1", "B2"])
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [40, 80, 45, 45])
        // every site of each alignment is in one of the alignments that are passed on, once
        let whole = sequence(data.alignedDataMatrices[0], "Cat")
        let third = sequence(partition.dataMatrices[0], "Cat"), rest = sequence(partition.dataMatrices[1], "Cat")
        XCTAssertEqual(String(Array(whole).enumerated().filter { $0.offset % 3 == 2 }.map { $0.element }), third)
        XCTAssertEqual(String(Array(whole).enumerated().filter { $0.offset % 3 != 2 }.map { $0.element }), rest)
        XCTAssertEqual(sequence(partition.dataMatrices[2], "Hen") + sequence(partition.dataMatrices[3], "Hen"), sequence(data.alignedDataMatrices[1], "Hen"))
        XCTAssertTrue(AnalysisCheck(analysis: analysis).errors.filter { $0.tool === partition }.isEmpty, AnalysisCheck(analysis: analysis).report)
    }

    /// Concatenate: genes that were joined end to end are cut apart again, each as it was.
    func testAfterAConcatenateTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("geneA", 120, nil), ("geneB", 90, nil)])
        let join = Concatenate(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: join)
        try connect(join, to: partition)
        data.propagateData()
        let joined = try XCTUnwrap(join.dataMatrices.first)
        XCTAssertEqual(join.dataMatrices.count, 1)
        XCTAssertEqual(sites(joined), 210)
        XCTAssertTrue(partition.dataMatrices.first === joined)
        var settings = DataPartition.Settings()
        settings.subsets[joined.matrixName] = [DataPartition.Subset(name: "A_again", sites: Array(1...120)), DataPartition.Subset(name: "B_again", sites: Array(121...210))]
        partition.settings = settings
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["A_again", "B_again"])
        for taxon in PartitionToolTests.taxa {
            XCTAssertEqual(sequence(partition.dataMatrices[0], taxon), sequence(data.alignedDataMatrices[0], taxon), taxon)
            XCTAssertEqual(sequence(partition.dataMatrices[1], taxon), sequence(data.alignedDataMatrices[1], taxon), taxon)
        }
    }

    /// Data Filter: the sites are numbered as they come from the filter, and the taxa it deleted are gone.
    func testAfterADataFilterTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: filter)
        try connect(filter, to: partition)
        data.propagateData()
        partition.settings = halves(of: "gene", 110)
        // (set before the filter deletes anything: sites 111 to 120 are then in no subset)
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["first", "second", "gene_unassigned"])
        var deleted = DataFilter.Settings()
        deleted.deletedTaxa = ["Dog"]
        deleted.deletedSites = ["gene": Array(1...10)]
        filter.settings = deleted
        XCTAssertEqual(sites(filter.dataMatrices.first), 110)
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["first", "second"], "the new alignment is cut as soon as the filter changes")
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [55, 55])
        XCTAssertEqual(partition.dataMatrices[0].getTaxaNames(), PartitionToolTests.taxa.filter { $0 != "Dog" })
        let whole = sequence(data.alignedDataMatrices[0], "Ant")
        XCTAssertEqual(sequence(partition.dataMatrices[0], "Ant"), String(Array(whole)[10..<65]), "site 1 of the subset is site 11 of the file")
        XCTAssertEqual(sequence(partition.dataMatrices[1], "Ant"), String(Array(whole)[65..<120]))
    }

    /// Bootstrap: each replicate is cut as it is made.
    func testAfterABootstrapTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: bootstrap)
        try connect(bootstrap, to: partition)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [60, 60])
        var last: DataMatrix?
        for _ in 1...3 {
            try bootstrap.resample()
            let replicate = try XCTUnwrap(bootstrap.dataMatrices.first)
            XCTAssertFalse(replicate === last)
            XCTAssertFalse(replicate === data.alignedDataMatrices[0])
            XCTAssertTrue(partition.sourceMatrices.first === replicate, "the tool has the replicate")
            XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["first", "second"])
            XCTAssertEqual(sequence(partition.dataMatrices[0], "Fox") + sequence(partition.dataMatrices[1], "Fox"), sequence(replicate, "Fox"))
            last = replicate
        }
    }

    /// Align: the alignment an Align tool has made is cut like any other.
    func testAfterAnAlignTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(align)
        // (as when the alignment program has finished)
        align.alignedDataMatrices = data.alignedDataMatrices
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(align, to: partition)
        XCTAssertEqual(partition.sourceMatrices.count, 1, "the tool has the alignment as soon as it is connected")
        partition.settings = halves(of: "gene", 120)
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [60, 60])
    }

    // MARK: - The tools after it

    /// Bootstrap: each subset is resampled on its own, and keeps its number of sites and its name.
    func testBeforeABootstrapTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: bootstrap)
        data.propagateData()
        var settings = DataPartition.Settings()
        settings.subsets["gene"] = [DataPartition.Subset(name: "short", sites: Array(1...30)), DataPartition.Subset(name: "long", sites: Array(31...120))]
        partition.settings = settings
        XCTAssertEqual(bootstrap.sourceMatrices.map { $0.matrixName }, ["short", "long"])
        try bootstrap.resample()
        XCTAssertEqual(bootstrap.dataMatrices.map { $0.matrixName }, ["short", "long"])
        XCTAssertEqual(bootstrap.dataMatrices.map { sites($0) }, [30, 90])
        XCTAssertFalse(bootstrap.dataMatrices[0] === partition.dataMatrices[0])
    }

    /// Concatenate: the subsets joined again have every site of the alignment.
    func testBeforeAConcatenateTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let join = Concatenate(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: join)
        data.propagateData()
        var settings = DataPartition.Settings()
        settings.subsets["gene"] = [DataPartition.Subset(name: "back", sites: Array(61...120)), DataPartition.Subset(name: "front", sites: Array(1...60))]
        partition.settings = settings
        XCTAssertEqual(join.dataMatrices.count, 1)
        let joined = try XCTUnwrap(join.dataMatrices.first)
        XCTAssertEqual(sites(joined), 120)
        let whole = Array(sequence(data.alignedDataMatrices[0], "Gnu"))
        XCTAssertEqual(sequence(joined, "Gnu"), String(whole[60..<120]) + String(whole[0..<60]), "in the order of the subsets")
    }

    /// Data Filter: a taxon deleted after the tool is deleted from every subset.
    func testBeforeADataFilterTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: filter)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        var deleted = DataFilter.Settings()
        deleted.deletedTaxa = ["Eel"]
        deleted.deletedSites = ["second": [1, 2]]
        filter.settings = deleted
        XCTAssertEqual(filter.dataMatrices.map { $0.matrixName }, ["first", "second"])
        XCTAssertEqual(filter.dataMatrices.map { sites($0) }, [60, 58])
        for matrix in filter.dataMatrices { XCTAssertFalse(matrix.getTaxaNames().contains("Eel")) }
    }

    /// A second Partition tool cuts a subset of the first.
    func testBeforeAnotherPartitionTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let again = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: again)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        again.settings = halves(of: "second", 60, "third_quarter", "fourth_quarter")
        XCTAssertEqual(again.dataMatrices.map { $0.matrixName }, ["first", "third_quarter", "fourth_quarter"])
        XCTAssertEqual(again.dataMatrices.map { sites($0) }, [60, 30, 30])
        let whole = Array(sequence(data.alignedDataMatrices[0], "Bee"))
        XCTAssertEqual(sequence(again.dataMatrices[2], "Bee"), String(whole[90..<120]))
    }

    /// The PAUP* tools: whatever a tool is for, the first tool of a session reads the whole
    /// alignment, with the subsets as a character partition.
    func testBeforeEachKindOfPaupTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        var tools: [(String, Parsimony)] = PaupTask.allCases.map { ($0.title, Parsimony(frameOnCanvas: frame, analysis: analysis, task: $0)) }
        tools.append(("combined", Parsimony.combined(frameOnCanvas: frame, analysis: analysis)))
        tools.append(("plain", Parsimony(frameOnCanvas: frame, analysis: analysis)))
        for (title, tool) in tools {
            try connect(partition, to: tool)
            XCTAssertEqual(tool.alignedDataMatrices.map { $0.matrixName }, ["first", "second"], title)
            let given = tool.dataForPaup(tool.sessionHead.alignedDataMatrices)
            XCTAssertEqual(given.data.count, 1, title)
            XCTAssertTrue(given.data.first === data.alignedDataMatrices[0], title)
            XCTAssertEqual(given.sets["gene"], "begin sets;\n   charset first = 1-60;\n   charset second = 61-120;\n   charpartition subsets = first:first, second:second;\nend;\n", title)
            XCTAssertEqual(given.subsets["gene"], ["first", "second"], title)
        }
        // a session of two tools: the first has the data, and the second goes on from it
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        try connect(partition, to: criterion)
        analysis.tools.append(search)
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: criterion, type: criterion.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertTrue(search.sessionHead === criterion)
        criterion.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        criterion.options.setLikelihood("mpartition", to: "subsets")
        let given = search.sessionHead.dataForPaup(search.sessionHead.alignedDataMatrices)
        let run = RunPaup()
        run.setsBlocks = given.sets
        run.subsetNames = given.subsets
        let script = run.script(dataMatrix: given.data[0], steps: search.session.map { $0.step })
        XCTAssertTrue(script.contains("lset modelName=first; lset modelName=second; modPartition subsets = first:first, second:second;"), script)
        XCTAssertTrue(script.contains("lset mpartition=subsets;"), script)
        XCTAssertEqual(script.components(separatedBy: "execute ").count, 2, "the data is read once: \(script)")
    }

    /// The Statistical Model Tool and the MCMC Tool: a chain is run on a model of the subsets.
    func testAChainRunsOnAModelOfTheSubsets() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, 61)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: model)
        analysis.tools += [mcmc, treeSet]
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        data.propagateData()
        partition.settings = halves(of: "gene", 120, "slow", "fast")
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let notes = model.readRev(try XCTUnwrap(library.model(withID: "Partition_ByGene")).text)
        // (the script of the tutorial names its own outgroup, a taxon this data does not have: that
        // is said, and the outgroup of the data is used)
        XCTAssertTrue(notes.notes.filter { !$0.reason.contains("outgroup") }.isEmpty, notes.notesText)
        XCTAssertTrue(model.isResolved)
        mcmc.generations = 30
        mcmc.burnin = 0
        mcmc.sampleEvery = 10
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        XCTAssertFalse(check.warnings.contains { $0.message.contains("alignments it is given") }, check.report)

        let finished = expectation(description: "the analysis finishes")
        var outcome: AnalysisRunner.Outcome?
        let runner = AnalysisRunner(analysis: analysis)
        runner.start { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 180)
        XCTAssertEqual(outcome, .finished, mcmc.log)
        XCTAssertEqual(treeSet.trees.count, 4, "generations 0, 10, 20 and 30")
        // the chain was of two alignments: the subsets, with 60 sites each
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["slow", "fast"], "the run leaves the subsets as they were")
        XCTAssertTrue(mcmc.log.contains("Successfully read one character matrix"), mcmc.log)
    }

    // MARK: - Saving, loops, and data that changes

    /// Saved in a document and opened again, the tool has its subsets, the tools after it have
    /// the alignments of the subsets, and a PAUP* tool still reads the whole alignment.
    func testTheSubsetsAreSavedWithTheDocument() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil), ("other", 90, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let paup = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: paup)
        try connect(partition, to: model)
        data.propagateData()
        var settings = halves(of: "gene", 120, "front-half", "back_half")
        settings.subsets["gene"]?[1].sites.removeLast(10)
        partition.settings = settings
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, ["front-half", "back_half", "gene_unassigned", "other"])

        let document = Document()
        document.dataSource = DataSource(analyses: [analysis])
        let saved = try document.data(ofType: AnalysisArchivingTests.documentType)
        let reopened = Document()
        try reopened.read(from: saved, ofType: AnalysisArchivingTests.documentType)
        let restored = try XCTUnwrap(reopened.dataSource?.analyses.first)
        keptAnalyses.append(restored)
        let partition2 = try XCTUnwrap(restored.tools.compactMap { $0 as? DataPartition }.first)
        let paup2 = try XCTUnwrap(restored.tools.compactMap { $0 as? Parsimony }.first)
        let model2 = try XCTUnwrap(restored.tools.compactMap { $0 as? Model }.first)
        XCTAssertEqual(partition2.settings, settings)
        XCTAssertEqual(partition2.sourceMatrices.map { $0.matrixName }, ["gene", "other"])
        XCTAssertEqual(partition2.dataMatrices.map { $0.matrixName }, ["front-half", "back_half", "gene_unassigned", "other"])
        XCTAssertEqual(partition2.dataMatrices.map { sites($0) }, [60, 50, 10, 90])
        XCTAssertEqual(model2.dataMatrices.map { $0.matrixName }, ["front-half", "back_half", "gene_unassigned", "other"])
        XCTAssertEqual(paup2.alignedDataMatrices.map { $0.matrixName }, ["front-half", "back_half", "gene_unassigned", "other"])
        let given = paup2.dataForPaup(paup2.alignedDataMatrices)
        XCTAssertEqual(given.data.map { $0.matrixName }, ["gene", "other"])
        XCTAssertEqual(sites(given.data.first), 120)
        XCTAssertEqual(given.sets["gene"], "begin sets;\n   charset 'front-half' = 1-60;\n   charset back_half = 61-110;\n   charset gene_unassigned = 111-120;\n"
            + "   charpartition subsets = 'front-half':'front-half', back_half:back_half, gene_unassigned:gene_unassigned;\nend;\n")
        // and the window of the reopened tool shows them
        let sheet = DataPartitionSheet(tool: partition2)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["front-half", "back_half"])
        XCTAssertEqual(sheet.subset(ofSite: 61), "back_half")
        XCTAssertNil(sheet.subset(ofSite: 111))
    }

    /// In a loop with a Bootstrap tool, each pass is of a new replicate: the subsets a model
    /// has, and the alignment PAUP* reads, are of that replicate.
    func testEachPassOfALoopIsOfItsOwnReplicate() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let paup = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: bootstrap)
        try connect(bootstrap, to: partition)
        try connect(partition, to: paup)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        var seen: [String] = []
        for _ in 1...3 {
            try bootstrap.resample()
            let replicate = try XCTUnwrap(bootstrap.dataMatrices.first)
            let given = paup.dataForPaup(paup.alignedDataMatrices)
            XCTAssertTrue(given.data.first === replicate, "PAUP* reads the replicate, whole")
            XCTAssertNotNil(given.sets["gene"])
            XCTAssertEqual(sequence(paup.alignedDataMatrices[0], "Ant") + sequence(paup.alignedDataMatrices[1], "Ant"), sequence(replicate, "Ant"))
            seen.append(sequence(replicate, "Ant"))
        }
        XCTAssertEqual(Set(seen).count, 3, "three replicates that differ")
    }

    /// Data that changes before the tool: the subsets are kept, by the name of the alignment and
    /// the numbers of its sites.
    func testDataThatChangesBeforeTheTool() throws {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 120, nil)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let after = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: after)
        data.propagateData()
        partition.settings = halves(of: "gene", 120)
        XCTAssertEqual(after.dataMatrices.map { sites($0) }, [60, 60])
        // a shorter alignment of the same name: the sites it does not have are left out
        let shorter = try data.readMatrixDataTask(try file("gene.nex", PartitionToolTests.nexus(PartitionToolTests.sequences(sites: 80, seed: 5))))
        data.alignedDataMatrices = shorter
        data.propagateData()
        XCTAssertEqual(after.dataMatrices.map { $0.matrixName }, ["first", "second"])
        XCTAssertEqual(after.dataMatrices.map { sites($0) }, [60, 20])
        // a longer one: the new sites are in no subset
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("gene.nex", PartitionToolTests.nexus(PartitionToolTests.sequences(sites: 150, seed: 6))))
        data.propagateData()
        XCTAssertEqual(after.dataMatrices.map { $0.matrixName }, ["first", "second", "gene_unassigned"])
        XCTAssertEqual(after.dataMatrices.map { sites($0) }, [60, 60, 30])
        // an alignment of another name has no subsets: it is passed on as it came, and the subsets are kept for the first
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("another.nex", PartitionToolTests.nexus(PartitionToolTests.sequences(sites: 100, seed: 7))))
        data.propagateData()
        XCTAssertEqual(after.dataMatrices.map { $0.matrixName }, ["another"])
        XCTAssertEqual(partition.settings.subsets["gene"]?.count, 2)
        // nothing connected: nothing is passed on
        partition.propagateAlignedData(data: [])
        XCTAssertTrue(partition.dataMatrices.isEmpty)
        XCTAssertEqual(partition.summary, "No alignments have arrived at the tool yet.")
    }

    // MARK: - With PAUP* itself

    /// Run an analysis of Read Data, Partition and a PAUP* tool, and give what PAUP* printed.
    private func runPaup(_ analysis: Analysis, timeout: TimeInterval = 180, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "the analysis has run")
        let runner = AnalysisRunner(analysis: analysis)
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, file: file, line: line)
            done.fulfill()
        }
        wait(for: [done], timeout: timeout)
    }

    private func paupAnalysis(sites: Int = 600) throws -> (analysis: Analysis, data: ReadData, partition: DataPartition) {
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", sites, sites / 2 + 1)])
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        data.propagateData()
        partition.settings = halves(of: "gene", sites, "slow", "fast-half")
        return (analysis, data, partition)
    }

    /// Parsimony: one search of all of the sites, and one set of trees.
    func testPaupSearchesTheWholeAlignmentByParsimony() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        try connect(partition, to: search)
        analysis.tools.append(treeSet)
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: search, type: .treedata)))
        runPaup(analysis)
        XCTAssertNil(search.paupProblem, search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("600 total characters"), search.paupOutput)
        XCTAssertEqual(search.searchSizes.count, 1, "one search, not one for each subset")
        XCTAssertFalse(search.trees.isEmpty)
        XCTAssertEqual(treeSet.trees.count, search.trees.count)
        XCTAssertEqual(search.trees.first?.numberOfTaxa, 8)
    }

    /// Likelihood with a rate for each subset: the rates PAUP* estimates are those of the data,
    /// whose second half was made to change faster.
    func testPaupEstimatesARateForEachSubset() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        try connect(partition, to: search)
        search.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        search.options.setLikelihood("rates", to: "siteSpec")
        search.options.setLikelihood("siteRates", to: "partition")
        search.options.setLikelihoodTyped("siteRates", to: "subsets")
        runPaup(analysis)
        XCTAssertNil(search.paupProblem, search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("estimated using character-partition \"subsets\""), search.paupOutput)
        func rate(_ name: String) throws -> Double {
            let line = try XCTUnwrap(search.paupOutput.components(separatedBy: .newlines).first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(name + " ") }, search.paupOutput)
            return try XCTUnwrap(Double(line.split(separator: " ").last ?? ""), line)
        }
        XCTAssertLessThan(try rate("slow"), 0.6)
        XCTAssertGreaterThan(try rate("fast-half"), 1.4)
        XCTAssertFalse(search.trees.isEmpty)
    }

    /// Likelihood with a model for each subset: the model partition named "subsets".
    func testPaupGivesEachSubsetAModel() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        try connect(partition, to: search)
        search.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        search.options.setLikelihood("mpartition", to: "subsets")
        search.options.setLikelihood("modelRates", to: "estimate")
        search.options.setLikelihood("rates", to: "gamma")
        runPaup(analysis)
        XCTAssertNil(search.paupProblem, search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("Partitioned model in effect"), search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("Model 'slow'"), search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("Model 'fast-half'"), search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("Model-subset rate = estimated"), search.paupOutput)
        XCTAssertFalse(search.trees.isEmpty)
    }

    /// A session of two PAUP* tools: a criterion that names the model partition, and a search
    /// that goes on from it, of the whole alignment.
    func testASessionOfPaupToolsIsOfTheWholeAlignment() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        try connect(partition, to: criterion)
        analysis.tools.append(search)
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: criterion, type: criterion.task == .assumptions ? .paupCriterion : .paupSession)))
        criterion.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        criterion.options.setLikelihood("mpartition", to: "subsets")
        runPaup(analysis)
        for tool in [criterion, search] { XCTAssertNil(tool.paupProblem, tool.paupOutput) }
        XCTAssertFalse(search.trees.isEmpty)
        XCTAssertEqual(search.trees.first?.numberOfTaxa, 8)
        XCTAssertTrue((criterion.paupOutput + search.paupOutput).contains("Partitioned model in effect"), criterion.paupOutput + search.paupOutput)
        XCTAssertTrue((criterion.paupOutput + search.paupOutput).contains("600 characters are included"), criterion.paupOutput + search.paupOutput)
    }

    /// A distance matrix and the neighbor-joining tree made from it: one of each, of the whole alignment.
    func testPaupJoinsNeighborsByTheDistancesOfTheWholeAlignment() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        try connect(partition, to: distances)
        analysis.tools.append(joining)
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        runPaup(analysis)
        for tool in [distances, joining] { XCTAssertNil(tool.paupProblem, tool.paupOutput) }
        XCTAssertEqual(distances.distanceMatrices.count, 1)
        XCTAssertEqual(joining.trees.count, 1)
        XCTAssertEqual(joining.trees.first?.numberOfTaxa, 8)
    }

    /// The distance matrix tool: one matrix, of the whole alignment.
    func testPaupMakesOneDistanceMatrix() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let (analysis, _, partition) = try paupAnalysis()
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        try connect(partition, to: distances)
        runPaup(analysis)
        XCTAssertNil(distances.paupProblem, distances.paupOutput)
        XCTAssertEqual(distances.distanceMatrices.count, 1, "one matrix, not one for each subset")
    }

    /// A loop of Bootstrap, Partition and a PAUP* search: a search of each replicate, whole.
    func testALoopOfBootstrapPartitionAndPaup() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = newAnalysis()
        let data = try reader(in: analysis, [("gene", 300, 151)])
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 3
        loop.embeddedNodes = [bootstrap, partition, search]
        try connect(data, to: bootstrap)
        try connect(bootstrap, to: partition)
        try connect(partition, to: search)
        analysis.tools += [treeSet, loop]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: search, type: .treedata)))
        data.propagateData()
        partition.settings = halves(of: "gene", 300)
        search.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        search.options.setLikelihood("rates", to: "siteSpec")
        search.options.setLikelihood("siteRates", to: "partition")
        search.options.setLikelihoodTyped("siteRates", to: "subsets")
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        runPaup(analysis, timeout: 300)
        XCTAssertNil(search.paupProblem, search.paupOutput)
        XCTAssertEqual(search.searchSizes.count, 3, "a search of each of the three replicates")
        XCTAssertGreaterThanOrEqual(treeSet.trees.count, 3)
    }

    // MARK: - The tutorial on the gall wasp data

    /// The folder of the project, from the place of this file.
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let cynmixData = repository.appendingPathComponent("TutorialDocuments/data/cynmix.nex")
    /// (the character sets are in a file of their own: the alignment is not read if they are in its file)
    static let cynmixSubsets = repository.appendingPathComponent("TutorialDocuments/data/cynmix_subsets.txt")
    static let cynmixScript = repository.appendingPathComponent("TutorialDocuments/runs/partition_tool__cynmix.Rev")
    static let cynmixDocument = repository.appendingPathComponent("TutorialDocuments/runs/partition_tool__cynmix.revgui")
    /// The subsets in the order the tutorial makes them.
    static let cynmixOrder = ["COI_1st", "COI_2nd", "COI_3rd", "EF1a_1st", "EF1a_2nd", "EF1a_3rd", "LWRh_1st", "LWRh_2nd", "LWRh_3rd", "28S_Stem", "28S_Loop"]

    /// The character sets of a NEXUS file: "charset name = 1-1078\3 1994-2101;" (\3 is every third site).
    static func charsets(in text: String) -> [String: [Int]] {
        var sets: [String: [Int]] = [:]
        for line in text.components(separatedBy: .newlines) {
            let words = line.replacingOccurrences(of: ";", with: "").split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map(String.init)
            guard words.count >= 3, words[0].lowercased() == "charset" else { continue }
            var sites: [Int] = []
            for word in words.dropFirst(2) {
                let parts = word.components(separatedBy: "\\")
                let ends = parts[0].components(separatedBy: "-").compactMap { Int($0) }
                guard let first = ends.first, let last = ends.last else { continue }
                sites += Array(stride(from: first, through: last, by: parts.count > 1 ? Int(parts[1]) ?? 1 : 1))
            }
            sets[words[1]] = sites.sorted()
        }
        return sets
    }

    /// The analysis of the tutorial: the alignment, a Partition Tool with the eleven subsets of
    /// the file, a model of the subsets, a chain, and the tools that sum up what it samples.
    func cynmixAnalysis() throws -> (analysis: Analysis, data: ReadData, partition: DataPartition, model: Model, mcmc: MCMC) {
        let analysis = newAnalysis()
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(data)
        data.alignedDataMatrices = try data.readMatrixDataTask(PartitionToolTests.cynmixData)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        try connect(data, to: partition)
        try connect(partition, to: model)
        data.propagateData()
        let sets = PartitionToolTests.charsets(in: try String(contentsOf: PartitionToolTests.cynmixSubsets, encoding: .utf8))
        var settings = DataPartition.Settings()
        settings.subsets["cynmix"] = try PartitionToolTests.cynmixOrder.map { DataPartition.Subset(name: $0, sites: try XCTUnwrap(sets[$0], $0)) }
        partition.settings = settings
        let notes = model.readRev(try String(contentsOf: PartitionToolTests.cynmixScript, encoding: .utf8))
        XCTAssertTrue(notes.notes.isEmpty, notes.notesText)
        analysis.tools.append(mcmc)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        return (analysis, data, partition, model, mcmc)
    }

    /// The tutorial document is what the alignment, its character sets and the script make: the
    /// eleven subsets cover every site once, the model has a part for each, and a chain runs.
    /// The document is written again when asked to, by a file called "make-cynmix-tutorial" in
    /// the folder of temporary files.
    func testTheCynmixTutorial() throws {
        let (analysis, data, partition, model, mcmc) = try cynmixAnalysis()
        let whole = try XCTUnwrap(data.alignedDataMatrices.first)
        XCTAssertEqual(data.alignedDataMatrices.count, 1)
        XCTAssertEqual(whole.matrixName, "cynmix")
        XCTAssertEqual(whole.getTaxaNames().count, 32)
        XCTAssertEqual(sites(whole), 3080)
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, PartitionToolTests.cynmixOrder, "nothing is left over")
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }, [360, 359, 359, 122, 123, 122, 160, 161, 160, 811, 343])
        XCTAssertEqual(partition.dataMatrices.map { sites($0) }.reduce(0, +), 3080)
        XCTAssertEqual(model.dataMatrices.map { $0.matrixName }, PartitionToolTests.cynmixOrder)
        XCTAssertTrue(model.isResolved)
        XCTAssertTrue(model.unusedAlignments.isEmpty, "\(model.unusedAlignments)")
        XCTAssertEqual(mcmc.generations, 20000, "from the script")
        mcmc.addSummaryAndDiagnosisTools()
        if !model.plates.isEmpty { _ = model.applyTidyLayout(canvas: NSSize(width: 800, height: 800)) }
        for (tool, frame) in analysis.tidyToolFrames() { tool.frameOnCanvas = frame }
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)

        // the document that comes with the program holds the same subsets
        let temporary = FileManager.default.temporaryDirectory
        if FileManager.default.fileExists(atPath: temporary.appendingPathComponent("make-cynmix-tutorial").path) {
            let document = Document()
            document.dataSource = DataSource(analyses: [analysis])
            try document.data(ofType: AnalysisArchivingTests.documentType).write(to: PartitionToolTests.cynmixDocument)
            print("CYNMIX TUTORIAL WRITTEN: \(analysis.tools.count) tools")
        }
        let reopened = Document()
        try reopened.read(from: try Data(contentsOf: PartitionToolTests.cynmixDocument), ofType: AnalysisArchivingTests.documentType)
        let kept = try XCTUnwrap(reopened.dataSource?.analyses.first)
        keptAnalyses.append(kept)
        let keptPartition = try XCTUnwrap(kept.tools.compactMap { $0 as? DataPartition }.first)
        XCTAssertEqual(keptPartition.settings, partition.settings)
        XCTAssertEqual(kept.tools.compactMap { $0 as? Model }.first?.dataMatrices.map { $0.matrixName }, PartitionToolTests.cynmixOrder)
        XCTAssertEqual(kept.tools.count, analysis.tools.count)
        XCTAssertTrue(AnalysisCheck(analysis: kept).canRun, AnalysisCheck(analysis: kept).report)

        // a short chain on the document's analysis
        let sampler = try XCTUnwrap(kept.tools.compactMap { $0 as? MCMC }.first)
        sampler.generations = 20
        sampler.burnin = 0
        let finished = expectation(description: "the analysis finishes")
        var outcome: AnalysisRunner.Outcome?
        let runner = AnalysisRunner(analysis: kept)
        runner.start { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 600)
        XCTAssertEqual(outcome, .finished, sampler.log)
        XCTAssertFalse(kept.tools.compactMap { $0 as? TreeSet }.allSatisfy { $0.trees.isEmpty }, "the chain's trees arrive at a Tree Set")
    }

    /// The steps of the tutorial's help page, done in the window of the tool, make the subsets
    /// of the tutorial's document.
    func testTheStepsOfTheCynmixTutorialMakeItsSubsets() throws {
        let (_, _, partition, model, _) = try cynmixAnalysis()
        let wanted = partition.settings
        let page = try String(contentsOf: PartitionToolTests.repository.appendingPathComponent("macgui/RevBayes.help/Contents/Resources/en.lproj/partition-tutorial.html"), encoding: .utf8)
        partition.settings = DataPartition.Settings()
        XCTAssertEqual(partition.dataMatrices.map { $0.matrixName }, ["cynmix"])
        let sheet = DataPartitionSheet(tool: partition)
        func name(_ name: String) {
            sheet.addSubset(nil)
            XCTAssertTrue(sheet.rename(subset: sheet.subsetsTable.selectedRow, to: name), name)
        }
        // the codon positions: 1st positions of the sites typed
        let rows = [("COI_1st", "1-1078", 360), ("COI_2nd", "2-1078", 359), ("COI_3rd", "3-1078", 359), ("EF1a_1st", "1081-1445", 122), ("EF1a_2nd", "1079-1445", 123),
                    ("EF1a_3rd", "1080-1445", 122), ("LWRh_1st", "1448-1926", 160), ("LWRh_2nd", "1446-1926", 161), ("LWRh_3rd", "1447-1926", 160)]
        for (subset, typed, count) in rows {
            XCTAssertTrue(page.contains("<tr><td><code>\(subset)</code></td><td><code>\(typed)</code></td><td>\(count)</td></tr>"), "the page has the row of \(subset)")
            name(subset)
            sheet.codonPopUp.selectItem(withTitle: "1st")
            sheet.codonField.stringValue = typed
            sheet.selectByCodonPosition(nil)
            XCTAssertEqual(sheet.selectedSites.count, count, subset)
            sheet.assignSelected(nil)
        }
        // the stems and loops: ranges
        for (subset, typed, count) in [("28S_Stem", "1994-2101 2195-2235 2323-2362 2373-2399 2411-2481 2505-2594 2602-2661 2682-3028 3054-3080", 811),
                                       ("28S_Loop", "1927-1993 2102-2194 2236-2322 2363-2372 2400-2410 2482-2504 2595-2601 2662-2681 3029-3053", 343)] {
            XCTAssertTrue(page.contains("<code>\(typed)</code>"), "the page has the sites of \(subset)")
            XCTAssertTrue(page.contains("(\(count) sites are selected)"), subset)
            name(subset)
            sheet.rangeField.stringValue = typed
            sheet.selectByRange(nil)
            XCTAssertEqual(sheet.selectedSites.count, count, subset)
            sheet.assignSelected(nil)
        }
        print("CYNMIX SUMMARY: \(sheet.summaryLabel.stringValue)")
        XCTAssertTrue(sheet.summaryLabel.stringValue.contains("11 subsets of 3080 sites"), sheet.summaryLabel.stringValue)
        XCTAssertEqual(sheet.settings, wanted, "the subsets of the document")
        // what the page says of the model
        XCTAssertFalse(model.plates.isEmpty, "a plate over the subsets")
        XCTAssertTrue(Tutorials.tutorials(in: PartitionToolTests.cynmixDocument.deletingLastPathComponent()).contains { $0.topic == "partition_tool" && $0.name == "cynmix" })
        XCTAssertEqual(Tutorials.title(ofTopic: "partition_tool"), "Partitioned Analysis with the Partition Tool")
    }

    // MARK: - The outgroup

    /// An outgroup that is chosen in the tool before this one, after the subsets were made, is
    /// the outgroup of the subsets, and of what the tools after this one make of them.
    func testAnOutgroupChosenLaterReachesTheSubsetsAndTheToolsAfterThem() throws {
        let (analysis, read, partition, model, _) = try cynmixAnalysis()
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        try connect(partition, to: filter)
        let matrix = try XCTUnwrap(read.dataMatrices.first)
        XCTAssertTrue(matrix.getActiveTaxaNames().contains("Paramblynotus"))
        XCTAssertNotEqual(partition.dataMatrices.first?.outgroup, ["Paramblynotus"])

        matrix.outgroupTaxa = ["Paramblynotus"]
        read.passOnAlignedDataAgain()

        XCTAssertEqual(partition.dataMatrices.count, 11)
        for subset in partition.dataMatrices { XCTAssertEqual(subset.outgroup, ["Paramblynotus"], subset.matrixName) }
        XCTAssertEqual(filter.dataMatrices.count, 11)
        for subset in filter.dataMatrices { XCTAssertEqual(subset.outgroup, ["Paramblynotus"], subset.matrixName) }
        // the model still has its eleven alignments
        XCTAssertTrue(model.isResolved)
        XCTAssertTrue(model.unusedAlignments.isEmpty)
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun, AnalysisCheck(analysis: analysis).report)
    }
}
