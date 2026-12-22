//
//  ReadTreeTests.swift
//  macguiTests
//
//  The Read Tree tool, and the reading of files of trees.
//

import XCTest
@testable import macgui

class ReadTreeTests: XCTestCase {

    let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
    var directory: URL!
    /// Tools hold their analysis without keeping it alive.
    var keptAnalyses: [Analysis] = []

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("read-tree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The trees a parsimony search finds are given to the Tree Set connected to the tool, in
    /// place of those of the search before.
    func testTheTreesOfAParsimonySearchReachTheTreeSet() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, search, treeSet]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: search, type: .treedata)))
        search.alignedDataMatrices = data.alignedDataMatrices
        var found = 0
        for turn in 1...2 {
            let done = expectation(description: "PAUP* has searched (\(turn))")
            try search.createTreesWithPaup(search.alignedDataMatrices, options: search.options) { succeeded in
                XCTAssertTrue(succeeded)
                done.fulfill()
            }
            wait(for: [done], timeout: 60)
            XCTAssertFalse(search.trees.isEmpty)
            found = search.trees.count
            XCTAssertEqual(treeSet.trees.count, found, "the trees of the search, and not those of the one before as well")
            XCTAssertEqual(Set(try XCTUnwrap(treeSet.trees.first).taxonNames), ["Human", "Chimp", "Gorilla", "Orangutan", "Gibbon"])
            XCTAssertEqual(search.trees.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9, "the trees of one search share a weight of 1")
        }
        // in a loop (a search of each bootstrap replicate), the trees of the later passes are added
        search.addsToEarlierSearches = true
        let done = expectation(description: "PAUP* has searched again")
        try search.createTreesWithPaup(search.alignedDataMatrices, options: search.options) { _ in done.fulfill() }
        wait(for: [done], timeout: 60)
        XCTAssertEqual(search.trees.count, 2 * found)
        XCTAssertEqual(treeSet.trees.count, 2 * found)
        XCTAssertEqual(search.searchSizes, [found, found])
        XCTAssertEqual(treeSet.trees.reduce(0) { $0 + $1.weight }, 2, accuracy: 1e-9)
        // none of the trees of a search is burn-in
        treeSet.burninFraction = 0.5
        XCTAssertEqual(treeSet.summarizedTrees.count, 2 * found)
    }

    /// Sequences of unequal length are aligned by Clustal, and the alignment goes on to the
    /// tool after: it has the name and the outgroup of the sequences it was made from.
    func testSequencesAreAlignedAndGoOnToTheNextTool() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        // eight sequences from one, each with its own changes and a stretch left out
        var seed: UInt64 = 20261116
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let bases = Array("ACGT")
        let ancestor = (0..<300).map { _ in bases[next(4)] }
        var text = ""
        var names: [String] = []
        for taxon in 1...8 {
            var sequence = ancestor
            for _ in 0..<(6 * taxon) { sequence[next(sequence.count)] = bases[next(4)] }
            let start = 20 * taxon
            sequence.removeSubrange(start..<(start + 3 * taxon))
            names.append("taxon_\(taxon)")
            text += ">taxon_\(taxon)\n" + String(sequence) + "\n"
        }
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, align, search]
        let read = try data.readMatrixDataTask(try file("eight.sequences.fasta", text))
        let sequences = try XCTUnwrap(read.first)
        XCTAssertFalse(sequences.homologyEstablished)
        XCTAssertEqual(sequences.matrixName, "eight.sequences")
        data.unalignedDataMatrices = read
        analysis.arrows.append(try XCTUnwrap(Connection(to: align, from: data, type: .unalignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: align, type: .alignedData)))
        data.propagateData()
        XCTAssertEqual(align.unalignedDataMatrices.count, 1)

        func run() -> AnalysisRunner.Outcome? {
            let runner = AnalysisRunner(analysis: analysis)
            let done = expectation(description: "the analysis has run")
            var outcome: AnalysisRunner.Outcome?
            runner.start { outcome = $0; done.fulfill() }
            wait(for: [done], timeout: 120)
            return outcome
        }
        // in the order of Clustal's tree (what the tool does unless told otherwise), and in that of the file
        for order in [ClustalOmegaOptions.Order.aligned, .input] {
            align.clustalOptions?.order = order
            XCTAssertEqual(run(), .finished, "the tool after the alignment is run as well")
            let aligned = try XCTUnwrap(align.alignedDataMatrices.first)
            XCTAssertEqual(align.alignedDataMatrices.count, 1)
            XCTAssertTrue(aligned.homologyEstablished)
            XCTAssertEqual(aligned.matrixName, "eight.sequences", "the name of the sequences, not of the folder Clustal wrote to")
            XCTAssertEqual(Set(aligned.getTaxaNames()), Set(names))
            let lengths = Set(names.map { aligned.getTaxonData(name: $0)?.characterDataString().count ?? 0 })
            XCTAssertEqual(lengths.count, 1, "every sequence has the length of the alignment")
            XCTAssertGreaterThanOrEqual(lengths.first ?? 0, 297)
            for name in names {
                XCTAssertEqual(aligned.getTaxonData(name: name)?.characterDataString().replacingOccurrences(of: "-", with: ""),
                               sequences.getTaxonData(name: name)?.characterDataString(), "the sequence itself is unchanged")
            }
            XCTAssertEqual(aligned.outgroup, ["taxon_1"], "the outgroup of the sequences, whatever order Clustal put them in")
            if order == .input { XCTAssertEqual(aligned.getTaxaNames(), names) }
            XCTAssertEqual(search.alignedDataMatrices.first?.matrixName, "eight.sequences")
            XCTAssertFalse(search.trees.isEmpty, "PAUP* searched the alignment")
        }
        // an outgroup that was chosen is kept
        sequences.outgroupTaxa = ["taxon_7", "taxon_8"]
        align.clustalOptions?.order = .aligned
        XCTAssertEqual(run(), .finished)
        XCTAssertEqual(Set(try XCTUnwrap(align.alignedDataMatrices.first).outgroup), ["taxon_7", "taxon_8"])

        // the other programs: MAFFT, and (on a Mac with Apple silicon) T-Coffee
        // (MUSCLE has no way of being told the order: the tool puts the sequences back)
        let methods = Align.methods.dropFirst().filter { RunAlignment.canRun($0) && $0 != .probcons }
        XCTAssertTrue(methods.contains(.mafft) && methods.contains(.muscle))
        for method in methods {
            for aligned in [false, true] {
                align.selectedAlignMethod = method.rawValue
                align.mafftOptions.order = aligned ? MafftOptions.Order.aligned.rawValue : MafftOptions.Order.input.rawValue
                align.tcoffeeOptions.order = aligned ? TCoffeeOptions.Order.aligned.rawValue : TCoffeeOptions.Order.input.rawValue
                align.muscleOptions.order = aligned ? MuscleOptions.Order.aligned.rawValue : MuscleOptions.Order.input.rawValue
                align.dialignOptions.sensitivity = aligned ? 1 : 0
                align.alignedDataMatrices = []
                XCTAssertEqual(run(), .finished, Align.title(of: method))
                let made = try XCTUnwrap(align.alignedDataMatrices.first, Align.title(of: method))
                XCTAssertEqual(made.matrixName, "eight.sequences")
                XCTAssertTrue(made.homologyEstablished)
                XCTAssertEqual(Set(made.getTaxaNames()), Set(names))
                if !aligned { XCTAssertEqual(made.getTaxaNames(), names, Align.title(of: method)) }
                XCTAssertEqual(Set(names.map { made.getTaxonData(name: $0)?.characterDataString().count ?? 0 }).count, 1)
                for name in names {
                    XCTAssertEqual(made.getTaxonData(name: name)?.characterDataString().replacingOccurrences(of: "-", with: ""),
                                   sequences.getTaxonData(name: name)?.characterDataString(), "\(Align.title(of: method)): the sequence itself is unchanged")
                }
                XCTAssertEqual(Set(made.outgroup), ["taxon_7", "taxon_8"])
                XCTAssertFalse(search.trees.isEmpty)
            }
        }
        // each program takes the options the window offers, set to other than its own
        for method in Align.methods where RunAlignment.canRun(method) && method != .probcons {
            let options = Align.defaultOptionSet(of: method)
            for field in AlignOptionForms.form(of: method).fields {
                switch field.kind {
                case .choice(let titles):
                    // (the kind of sequences is said rightly: these are DNA)
                    let dna = titles.firstIndex { $0 == "DNA" || $0 == "Nucleotide" }
                    options.setOptionValue(field.key == "sequenceType" ? (dna ?? 0) : titles.count - 1, for: field.key)
                case .whole(_, let most): options.setOptionValue(min(2, most), for: field.key)
                case .number: options.setOptionValue(field.key == "maxHours" ? 1.0 : 2.5, for: field.key)
                case .toggle: options.setOptionValue(!((options.optionValue(field.key) as? Bool) ?? false), for: field.key)
                case .text: break
                }
            }
            XCTAssertFalse(options.sameSettings(as: Align.defaultOptionSet(of: method)))
            align.setOptionSet(options, of: method)
            align.selectedAlignMethod = method.rawValue
            align.alignedDataMatrices = []
            XCTAssertEqual(run(), .finished, "\(Align.title(of: method)) with every option changed")
            let made = try XCTUnwrap(align.alignedDataMatrices.first, "\(Align.title(of: method)) with every option changed")
            XCTAssertEqual(Set(made.getTaxaNames()), Set(names), Align.title(of: method))
            for name in names {
                XCTAssertEqual(made.getTaxonData(name: name)?.characterDataString().replacingOccurrences(of: "-", with: ""),
                               sequences.getTaxonData(name: name)?.characterDataString(), "\(Align.title(of: method)), every option changed: the sequence itself is unchanged")
            }
            align.setOptionSet(Align.defaultOptionSet(of: method), of: method)
        }
        // PROBCONS aligns proteins only: with these sequences the analysis is not run
        align.selectedAlignMethod = Align.Method.probcons.rawValue
        if RunAlignment.canRun(.probcons) {
            XCTAssertEqual(align.methodProblem, "PROBCONS aligns protein sequences only. Choose another method for these sequences.")
            XCTAssertFalse(AnalysisCheck(analysis: analysis).canRun)
        }
        align.selectedAlignMethod = (methods.last ?? .mafft).rawValue
        XCTAssertNil(align.methodProblem)
        // the method and its options are saved with the tool
        align.mafftOptions.strategy = MafftOptions.Strategy.linsi.rawValue
        align.mafftOptions.gapOpening = 2.5
        let archived = try NSKeyedArchiver.archivedData(withRootObject: align, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Align)
        XCTAssertEqual(copy.method, methods.last)
        XCTAssertEqual(copy.mafftOptions.strategy, MafftOptions.Strategy.linsi.rawValue)
        XCTAssertEqual(copy.mafftOptions.gapOpening, 2.5)
        XCTAssertEqual(copy.tcoffeeOptions.order, TCoffeeOptions.Order.input.rawValue)
        XCTAssertTrue(copy.mafftOptions.hasSameSettings(as: align.mafftOptions))
    }

    /// The window of the alignment tool has a tab for each method there is a program for (DCA
    /// is not one), with a control for each option. OK gives the tool the options and the
    /// method that is shown; until then the tool keeps its own.
    func testTheWindowOfTheAlignmentTool() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [align]
        let storyboard = NSStoryboard(name: "AlignTool", bundle: nil)
        let window = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "AlignTool") as? AlignToolViewController)
        window.tool = align
        _ = window.view
        XCTAssertEqual(window.tabTitles, ["Clustal", "MAFFT", "MUSCLE", "T-Coffee", "DIALIGN", "PROBCONS"])
        XCTAssertFalse(window.tabTitles.contains { $0.uppercased().contains("DCA") })
        XCTAssertFalse(Align.methods.contains(.dca))
        XCTAssertEqual(window.forms.count, 6)
        window.viewWillAppear()
        XCTAssertEqual(window.shownMethod, .clustal)
        // the window is tall enough for the longest form
        let tallest = try XCTUnwrap(window.forms.map { $0.neededHeight }.max())
        XCTAssertGreaterThan(tallest, 200)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(window.heightOfTabs), tallest)

        // every option of every method has a control, which shows what the tool holds
        for form in window.forms {
            for field in form.fields {
                let control = try XCTUnwrap(form.control(of: field.key), field.label)
                let held = align.optionSet(of: form.method).optionValue(field.key)
                XCTAssertNotNil(held, "\(Align.title(of: form.method)): \(field.label)")
                switch field.kind {
                case .choice: XCTAssertEqual((control as? NSPopUpButton)?.indexOfSelectedItem, held as? Int, field.label)
                case .whole: XCTAssertEqual(control.integerValue, held as? Int, field.label)
                case .number: XCTAssertEqual(control.doubleValue, held as? Double ?? .nan, accuracy: 1e-9, field.label)
                case .toggle: XCTAssertEqual((control as? NSButton)?.state == .on, held as? Bool, field.label)
                case .text: XCTAssertEqual(control.stringValue, held as? String, field.label)
                }
            }
        }

        // what is changed in the window is the tool's only after OK
        let mafft = try XCTUnwrap(window.form(of: .mafft))
        (mafft.control(of: "strategy") as? NSPopUpButton)?.selectItem(at: MafftOptions.Strategy.ginsi.rawValue)
        mafft.control(of: "threads")?.integerValue = 4
        (mafft.control(of: "adjustsDirection") as? NSButton)?.state = .on
        mafft.control(of: "extraArguments")?.stringValue = "--nofft  --retree 1"
        let clustal = try XCTUnwrap(window.form(of: .clustal))
        (clustal.control(of: "order") as? NSPopUpButton)?.selectItem(at: 1)
        clustal.control(of: "numberCombinedIter")?.integerValue = 3
        (clustal.control(of: "usesKimura") as? NSButton)?.state = .on
        XCTAssertEqual(align.mafftOptions.strategy, MafftOptions.Strategy.auto.rawValue)
        XCTAssertEqual(align.clustalOptions?.numberCombinedIter, 0)
        window.tabViewController?.selectedTabViewItemIndex = 1
        window.writeOptionsToTool()
        XCTAssertEqual(align.method, .mafft)
        XCTAssertEqual(align.mafftOptions.arguments, ["--globalpair", "--maxiterate", "1000", "--adjustdirection", "--thread", "4", "--inputorder", "--preservecase", "--nofft", "--retree", "1"])
        XCTAssertEqual(align.clustalOptions?.order, .input)
        XCTAssertEqual(align.clustalOptions?.numberCombinedIter, 3)
        align.clustalOptions?.addArgs(inFile: "/in", outFile: "/out")
        XCTAssertEqual(align.clustalOptions?.args, ["--infile=/in", "--outfile=/out", "--output-order=input-order", "--iter=3", "--force", "--use-kimura"])
        // the window opens again on the method, with its options
        window.readOptionsFromTool()
        XCTAssertEqual(window.shownMethod, .mafft)
        XCTAssertEqual(mafft.control(of: "threads")?.integerValue, 4)
        // changes that are not given to the tool (Cancel) are gone when it opens again
        mafft.control(of: "threads")?.integerValue = 9
        mafft.changed(nil)
        window.readOptionsFromTool()
        XCTAssertEqual(mafft.control(of: "threads")?.integerValue, 4)
        XCTAssertEqual(align.mafftOptions.int("threads"), 4)
    }

    /// What MAFFT and T-Coffee are told.
    func testTheArgumentsGivenToMafftAndTCoffee() {
        let mafft = MafftOptions()
        XCTAssertEqual(mafft.arguments, ["--auto", "--inputorder", "--preservecase"])
        mafft.strategy = MafftOptions.Strategy.linsi.rawValue
        mafft.order = MafftOptions.Order.aligned.rawValue
        XCTAssertEqual(mafft.arguments, ["--localpair", "--maxiterate", "1000", "--reorder", "--preservecase"])
        mafft.maxIterations = 16
        mafft.gapOpening = 3
        mafft.gapExtension = 0.123
        XCTAssertEqual(mafft.arguments, ["--localpair", "--maxiterate", "16", "--op", "3.0", "--ep", "0.123", "--reorder", "--preservecase"])
        let fast = MafftOptions()
        fast.strategy = MafftOptions.Strategy.fftns2.rawValue
        XCTAssertEqual(fast.arguments, ["--retree", "2", "--maxiterate", "0", "--inputorder", "--preservecase"])
        fast.strategy = MafftOptions.Strategy.einsi.rawValue
        XCTAssertEqual(fast.arguments, ["--genafpair", "--maxiterate", "1000", "--ep", "0", "--inputorder", "--preservecase"])
        XCTAssertTrue(mafft.copyOfOptions().hasSameSettings(as: mafft))
        XCTAssertFalse(fast.hasSameSettings(as: mafft))

        let tuned = MafftOptions()
        tuned.setOptionValue(2, for: "sequenceType")
        tuned.setOptionValue(4, for: "proteinMatrix")
        tuned.setOptionValue(1, for: "nucleotideMatrix")
        tuned.setOptionValue(true, for: "leavesGappyRegions")
        tuned.setOptionValue(0, for: "threads")
        // MAFFT has one scoring matrix and keeps the last it is told: only that of the kind of sequences is told
        XCTAssertEqual(tuned.arguments, ["--auto", "--amino", "--jtt", "100", "--leavegappyregion", "--thread", "-1", "--inputorder", "--preservecase"])
        XCTAssertEqual(tuned.arguments(isNucleotide: true), tuned.arguments, "the kind that is set in the window goes before what the data are")
        tuned.setOptionValue(1, for: "sequenceType")
        XCTAssertEqual(tuned.arguments, ["--auto", "--nuc", "--kimura", "20", "--leavegappyregion", "--thread", "-1", "--inputorder", "--preservecase"])
        tuned.setOptionValue(0, for: "sequenceType")
        XCTAssertTrue(tuned.arguments(isNucleotide: false).contains("--jtt"))
        XCTAssertFalse(tuned.arguments(isNucleotide: false).contains("--kimura"))
        XCTAssertTrue(tuned.arguments(isNucleotide: true).contains("--kimura"))
        XCTAssertFalse(tuned.arguments(isNucleotide: true).contains("--jtt"))
        // the kind is not known, and both menus are changed: neither matrix is told
        XCTAssertFalse(tuned.arguments.contains("--jtt") || tuned.arguments.contains("--kimura"))
        tuned.setOptionValue(0, for: "nucleotideMatrix")
        XCTAssertTrue(tuned.arguments.contains("--jtt"), "one menu is changed: its matrix is told")

        let tcoffee = TCoffeeOptions()
        XCTAssertEqual(tcoffee.arguments, ["-outorder", "input"])
        let slow = TCoffeeOptions()
        for (key, value) in [("sequenceType", 2), ("method", 3), ("tree", 1), ("cores", 2)] { slow.setOptionValue(value, for: key) }
        slow.setOptionValue(50.0, for: "gapOpening")
        slow.setOptionValue(5.0, for: "gapExtension")
        XCTAssertEqual(slow.arguments, ["-outorder", "input", "-type", "dna", "-method", "lalign_id_pair,slow_pair", "-tree_mode", "upgma",
                                        "-gapopen", "-50.0", "-gapext", "-5.0", "-n_core", "2"])
        tcoffee.order = TCoffeeOptions.Order.aligned.rawValue
        XCTAssertEqual(tcoffee.arguments, ["-outorder", "aligned"])
        let muscle = MuscleOptions()
        XCTAssertEqual(muscle.arguments, [])
        muscle.maxIterations = 4
        muscle.findsDiagonals = true
        XCTAssertEqual(muscle.arguments, ["-maxiters", "4", "-diags"])
        muscle.setOptionValue(2, for: "sequenceType")
        muscle.setOptionValue(2, for: "clustering")
        muscle.setOptionValue(400.0, for: "gapOpening")
        muscle.setOptionValue(1.5, for: "maxHours")
        muscle.extraArguments = "-sv"
        XCTAssertEqual(muscle.arguments, ["-seqtype", "dna", "-maxiters", "4", "-diags", "-cluster1", "neighborjoining", "-cluster2", "neighborjoining",
                                          "-gapopen", "-400.0", "-maxhours", "1.5", "-sv"])
        let dialign = DialignOptions()
        XCTAssertEqual(dialign.arguments, [])
        dialign.sensitivity = 2
        dialign.usesOverlapWeights = true
        XCTAssertEqual(dialign.arguments, ["-l", "2", "-o", "1"])
        XCTAssertEqual(dialign.typeArguments(isNucleotide: true), ["-D"])
        XCTAssertEqual(dialign.typeArguments(isNucleotide: false), [])
        dialign.setOptionValue(true, for: "isFast")
        dialign.setOptionValue(1, for: "proteinMatrix")
        dialign.setOptionValue(1.5, for: "thresholdWeight")
        XCTAssertEqual(dialign.arguments, ["-F", "-o", "1", "-r", "1.5"])
        XCTAssertEqual(dialign.typeArguments(isNucleotide: false), ["-m", "BLOSUM75.scr", "-p", "BLOSUM75.diag_prob_t2"])
        // a method there is no program for is aligned with Clustal
        XCTAssertEqual(Align.runnable(.dca), .clustal)
        XCTAssertEqual(Align.runnable(.dialign), .dialign)
        let probcons = ProbconsOptions()
        XCTAssertEqual(probcons.arguments, [])
        probcons.consistency = 3
        probcons.refinement = 0
        probcons.preTraining = 1
        probcons.order = ProbconsOptions.Order.aligned.rawValue
        XCTAssertEqual(probcons.arguments, ["-c", "3", "-ir", "0", "-pre", "1", "-a"])
        XCTAssertEqual(Align.runnable(.muscle), .muscle)

        // sequences are put back in the order they were given in
        let url = directory.appendingPathComponent("order.fasta")
        try? ">c\nAC-GT\nAC\n>a\nACGGT\nAC\n>b\nA--GT\nAC\n".write(to: url, atomically: true, encoding: .utf8)
        RunAlignment.reorder(fastaAt: url, like: ["a", "b", "c"])
        XCTAssertEqual(try? String(contentsOf: url, encoding: .utf8), ">a\nACGGT\nAC\n>b\nA--GT\nAC\n>c\nAC-GT\nAC\n")
    }

    /// Protein sequences are aligned by PROBCONS (which aligns nothing else), and by the other methods.
    func testProteinSequencesAreAligned() throws {
        var seed: UInt64 = 1970
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let residues = Array("ACDEFGHIKLMNPQRSTVWY")
        let ancestor = (0..<120).map { _ in residues[next(20)] }
        var text = ""
        var names: [String] = []
        for taxon in 1...6 {
            var sequence = ancestor
            for _ in 0..<(4 * taxon) { sequence[next(sequence.count)] = residues[next(20)] }
            let start = 12 * taxon
            sequence.removeSubrange(start..<(start + 2 * taxon))
            names.append("protein_\(taxon)")
            text += ">protein_\(taxon)\n" + String(sequence) + "\n"
        }
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, align]
        let read = try data.readMatrixDataTask(try file("six_proteins.fasta", text))
        let sequences = try XCTUnwrap(read.first)
        XCTAssertEqual(sequences.dataType, .Protein)
        XCTAssertFalse(sequences.homologyEstablished)
        data.unalignedDataMatrices = read
        analysis.arrows.append(try XCTUnwrap(Connection(to: align, from: data, type: .unalignedData)))
        data.propagateData()
        for method in Align.methods where RunAlignment.canRun(method) {
            for aligned in [false, true] {
                align.selectedAlignMethod = method.rawValue
                align.probconsOptions.order = aligned ? ProbconsOptions.Order.aligned.rawValue : ProbconsOptions.Order.input.rawValue
                align.alignedDataMatrices = []
                XCTAssertNil(align.methodProblem)
                let runner = AnalysisRunner(analysis: analysis)
                let done = expectation(description: Align.title(of: method))
                var outcome: AnalysisRunner.Outcome?
                runner.start { outcome = $0; done.fulfill() }
                wait(for: [done], timeout: 120)
                XCTAssertEqual(outcome, .finished, Align.title(of: method))
                guard let made = align.alignedDataMatrices.first else { XCTFail("\(Align.title(of: method)) made no alignment"); continue }
                XCTAssertEqual(made.dataType, .Protein, Align.title(of: method))
                XCTAssertEqual(made.matrixName, "six_proteins")
                XCTAssertEqual(Set(made.getTaxaNames()), Set(names))
                if method == .probcons && !aligned { XCTAssertEqual(made.getTaxaNames(), names) }
                XCTAssertEqual(Set(names.map { made.getTaxonData(name: $0)?.characterDataString().count ?? 0 }).count, 1, Align.title(of: method))
                for name in names {
                    XCTAssertEqual(made.getTaxonData(name: name)?.characterDataString().replacingOccurrences(of: "-", with: ""),
                                   sequences.getTaxonData(name: name)?.characterDataString(), "\(Align.title(of: method)): the sequence itself is unchanged")
                }
            }
        }
    }

    /// What Clustal is told. A number of iterations of 0 is not given (a maximum of 0 would
    /// allow none at all), and mBed clustering, which Clustal does by itself, is turned off
    /// by the arguments for the full matrix of distances.
    func testTheArgumentsGivenToClustal() {
        let options = ClustalOmegaOptions()
        options.addArgs(inFile: "/in", outFile: "/out")
        XCTAssertEqual(options.args, ["--infile=/in", "--outfile=/out", "--output-order=tree-order", "--force"])
        options.numberCombinedIter = 2
        options.maxHMMIter = 1
        options.order = .input
        options.dealign = ClustalOmegaOptions.Dealign.yes.rawValue
        options.mbedClusteringGuideTree = ClustalOmegaOptions.MBEDClusteringGuideTree.no.rawValue
        options.addArgs(inFile: "/in", outFile: "/out")
        XCTAssertEqual(options.args, ["--infile=/in", "--outfile=/out", "--output-order=input-order", "--iter=2", "--max-hmm-iterations=1", "--force", "--dealign", "--full"])
        options.mbedClusteringIteration = ClustalOmegaOptions.MBEDClusteringIteration.no.rawValue
        options.addArgs(inFile: "/in", outFile: "/out")
        XCTAssertTrue(options.args.contains("--full-iter"))
        let more = ClustalOmegaOptions()
        more.sequenceType = 2
        more.clusterSize = 50
        more.usesKimura = true
        more.threads = 2
        more.extraArguments = "--pileup"
        more.addArgs(inFile: "/in", outFile: "/out")
        XCTAssertEqual(more.args, ["--infile=/in", "--outfile=/out", "--output-order=tree-order", "--force", "--seqtype=DNA", "--cluster-size=50",
                                   "--use-kimura", "--threads=2", "--pileup"])
        XCTAssertFalse(more.hasSameSettings(as: ClustalOmegaOptions()))
        // the window of the tool works on a copy, which Cancel throws away
        let copy = options.copyOfOptions()
        XCTAssertTrue(copy.hasSameSettings(as: options))
        copy.numberCombinedIter = 5
        XCTAssertFalse(copy.hasSameSettings(as: options))
        XCTAssertEqual(options.numberCombinedIter, 2)
    }

    /// A folder is read file by file. Each matrix has the name of its file; files that hold
    /// no data the program can read (trees, the output of a program, a picture) are passed
    /// over and named, and those in a folder inside are left alone.
    func testAFolderOfDataFilesIsRead() throws {
        let folder = directory.appendingPathComponent("Nexus")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let fasta = ">a\nACGTACGT\n>b\nACGTACGA\n>c\nACGAACGT\n"
        try write("primates.nex", MCMCToolTests.alignment)
        try write("primates.out", "PAUP* log of a search\nTree length = 12\n")
        try write("apes.nex", MCMCToolTests.alignment)
        try write("pair.nex", MCMCToolTests.alignment)
        try write("pair.fasta", fasta)
        try write("Holly Hanta Virus", fasta)
        try write("noheader.nex", MCMCToolTests.alignment.replacingOccurrences(of: "#NEXUS", with: ""))
        try write("apes.nex.t", "#NEXUS\nbegin trees;\n   tree one = ((Human,Chimp),Gorilla,(Orangutan,Gibbon));\nend;\n")
        try write("commands.nex", "#NEXUS\nbegin paup;\n   set autoclose=yes;\nend;\n")
        try write("broken.nex", "#NEXUS\nbegin data;\n   dimensions ntax=2 nchar=4;\n   format datatype=dna;\n   matrix\n   a ACGT\n   b AC\n   ;\nend;\n")
        try write("notes.txt", "Things to do with these data.\n")
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13, 0, 1, 2, 3]).write(to: folder.appendingPathComponent("picture.png"))
        try write(".hidden.nex", MCMCToolTests.alignment)
        try MCMCToolTests.alignment.write(to: folder.appendingPathComponent("inner/deep.nex"), atomically: true, encoding: .utf8)

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let matrices = try data.readMatrixDataTask(folder)
        XCTAssertEqual(matrices.map { $0.matrixName }, ["apes", "Holly Hanta Virus", "noheader", "pair.fasta", "pair.nex", "primates"],
                       "each by the name of its file: its whole name where two files that were read share the rest")
        XCTAssertEqual(data.skippedFiles, ["apes.nex.t", "broken.nex", "commands.nex", "notes.txt", "picture.png", "primates.out"])
        XCTAssertEqual(Set(matrices.map { $0.getTaxaNames().count }), [3, 5])
        XCTAssertEqual(ReadData.skippedFilesMessage(read: 6, skipped: data.skippedFiles),
                       "6 data matrices were read. 6 files were passed over, as holding no data the program can read: apes.nex.t, broken.nex, commands.nex, notes.txt, picture.png, primates.out.")
        XCTAssertTrue(ReadData.skippedFilesMessage(read: 1, skipped: (1...15).map { "f\($0)" }).hasSuffix("f12, and 3 more."))

        // several files chosen at once, and a folder with them: each by the name of its file. A
        // file that was chosen is tried even if it does not look like data, and named if it cannot be read.
        let inner = folder.appendingPathComponent("inner")
        let chosen = [folder.appendingPathComponent("pair.fasta"), folder.appendingPathComponent("primates.nex"),
                      folder.appendingPathComponent("notes.txt"), inner, folder.appendingPathComponent("primates.nex")]
        XCTAssertEqual(try data.readMatrixData(from: chosen).map { $0.matrixName }, ["pair", "primates", "deep"])
        XCTAssertEqual(data.skippedFiles, ["notes.txt"])
        XCTAssertEqual(try data.readMatrixData(from: [folder.appendingPathComponent("pair.fasta"), folder.appendingPathComponent("pair.nex")]).map { $0.matrixName },
                       ["pair.fasta", "pair.nex"])
        XCTAssertEqual(data.skippedFiles, [])
        XCTAssertThrowsError(try data.readMatrixData(from: [folder.appendingPathComponent("notes.txt"), folder.appendingPathComponent("picture.png")]))
        // the tool takes what was chosen, when it is read from the panel
        let taken = expectation(description: "the files are read")
        try data.readFromFileURLs([folder.appendingPathComponent("apes.nex"), folder.appendingPathComponent("pair.fasta")])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak data] in
            func wait() {
                if data?.dataMatrices.count == 2 { taken.fulfill() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: wait) }
            }
            wait()
        }
        wait(for: [taken], timeout: 30)
        XCTAssertEqual(data.dataMatrices.map { $0.matrixName }, ["apes", "pair"])

        // a file by itself is read as before, and nothing is said to be passed over
        XCTAssertEqual(try data.readMatrixDataTask(folder.appendingPathComponent("primates.nex")).map { $0.matrixName }, ["primates"])
        XCTAssertEqual(data.skippedFiles, [])
        // a folder with no data in it cannot be read
        XCTAssertThrowsError(try data.readMatrixDataTask(folder.appendingPathComponent("inner").deletingLastPathComponent().appendingPathComponent("empty")))
        let none = directory.appendingPathComponent("none")
        try FileManager.default.createDirectory(at: none, withIntermediateDirectories: true)
        try "nothing".write(to: none.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try data.readMatrixDataTask(none))

        // a name with a letter that is not UTF-8 (a file from an older Mac) does not stop the program
        var old = Data(MCMCToolTests.alignment.replacingOccurrences(of: "Gibbon", with: "GibbXn").utf8)
        if let place = old.firstRange(of: Data("GibbXn".utf8)) { old[place.lowerBound + 4] = 0x8E }       // é in Mac Roman
        let oldFile = directory.appendingPathComponent("oldmac.nex")
        try old.write(to: oldFile)
        let fromOldMac = try data.readMatrixDataTask(oldFile)
        XCTAssertEqual(fromOldMac.first?.getTaxaNames().count, 5)
        XCTAssertTrue(fromOldMac.first?.getTaxaNames().contains("Gibb\u{E9}n") ?? false, "\(fromOldMac.first?.getTaxaNames() ?? [])")
    }

    /// The Concatenate tool joins the alignments of a Read Data tool end to end, those of each
    /// kind of data apart: with every taxon (missing data where an alignment lacks one), or
    /// only the taxa every alignment has.
    func testAlignmentsAreConcatenated() throws {
        let folder = directory.appendingPathComponent("genes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func nexus(_ rows: [(String, String)]) -> String {
            return "#NEXUS\nbegin data;\n   dimensions ntax=\(rows.count) nchar=\(rows[0].1.count);\n   format datatype=dna missing=? gap=-;\n   matrix\n"
                + rows.map { "   \($0.0) \($0.1)" }.joined(separator: "\n") + "\n   ;\nend;\n"
        }
        try nexus([("A", "ACGT"), ("B", "ACGA"), ("C", "AC-T")]).write(to: folder.appendingPathComponent("gene1.nex"), atomically: true, encoding: .utf8)
        try nexus([("A", "GGGTTT"), ("B", "GGATTT"), ("D", "GGGTTA")]).write(to: folder.appendingPathComponent("gene2.nex"), atomically: true, encoding: .utf8)
        try nexus([("B", "CC"), ("A", "CT")]).write(to: folder.appendingPathComponent("gene3.nex"), atomically: true, encoding: .utf8)
        try ">A\nMKVLWDEFGH\n>B\nMKVLWDEFGY\n".write(to: folder.appendingPathComponent("protein1.fasta"), atomically: true, encoding: .utf8)
        try ">A\nPQRSTNHIKL\n>C\nPQRSTNHIKM\n".write(to: folder.appendingPathComponent("protein2.fasta"), atomically: true, encoding: .utf8)

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let join = Concatenate(frameOnCanvas: frame, analysis: analysis)
        let after = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, join, after]
        let read = try data.readMatrixDataTask(folder)
        XCTAssertEqual(read.map { $0.matrixName }, ["gene1", "gene2", "gene3", "protein1", "protein2"])
        XCTAssertEqual(read.map { $0.dataType }, [.DNA, .DNA, .DNA, .Protein, .Protein])
        data.alignedDataMatrices = read
        XCTAssertEqual(join.summary, "No alignments have arrived at the tool yet.")
        try join.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: join, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: after, from: join, type: .alignedData)))
        data.propagateData()

        func sequence(_ matrix: DataMatrix, _ taxon: String) -> String? { return matrix.getTaxonData(name: taxon)?.characterDataString() }
        // every taxon: missing data where an alignment does not have it
        XCTAssertEqual(join.taxaRule, .union)
        XCTAssertEqual(join.dataMatrices.map { $0.matrixName }, ["concatenated_DNA", "concatenated_Protein"])
        let dna = try XCTUnwrap(join.dataMatrices.first)
        XCTAssertEqual(dna.dataType, .DNA)
        XCTAssertTrue(dna.homologyEstablished)
        XCTAssertEqual(dna.getTaxaNames(), ["A", "B", "C", "D"])
        XCTAssertEqual(sequence(dna, "A"), "ACGTGGGTTTCT")
        XCTAssertEqual(sequence(dna, "B"), "ACGAGGATTTCC", "by name, whatever the order of the taxa in an alignment")
        // (missing data is ? where the program keeps it so, as for proteins; a nucleotide that is
        // not known is kept as any of the four, which is shown as N)
        XCTAssertEqual(sequence(dna, "C"), "AC-TNNNNNNNN")
        XCTAssertEqual(sequence(dna, "D"), "NNNNGGGTTANN")
        let protein = try XCTUnwrap(join.dataMatrices.last)
        XCTAssertEqual(protein.dataType, .Protein)
        XCTAssertEqual(protein.getTaxaNames(), ["A", "B", "C"])
        XCTAssertEqual(sequence(protein, "A"), "MKVLWDEFGHPQRSTNHIKL")
        XCTAssertEqual(sequence(protein, "C"), "??????????PQRSTNHIKM")
        XCTAssertEqual(join.outcomes.first?.parts, [Concatenate.Part(name: "gene1", firstSite: 1, lastSite: 4, taxa: 3),
                                                    Concatenate.Part(name: "gene2", firstSite: 5, lastSite: 10, taxa: 3),
                                                    Concatenate.Part(name: "gene3", firstSite: 11, lastSite: 12, taxa: 2)])
        XCTAssertEqual(join.summary, "concatenated_DNA: 3 alignments of DNA, 4 taxa, 12 sites. 3 alignments lack some of the taxa, which have missing data there.\nconcatenated_Protein: 2 alignments of Protein, 3 taxa, 20 sites. 2 alignments lack some of the taxa, which have missing data there.")
        XCTAssertTrue(join.partsText.contains("concatenated_DNA\tgene2\t5-10"))
        // the tool after takes what was joined
        XCTAssertEqual(after.dataMatrices.map { $0.matrixName }, ["concatenated_DNA", "concatenated_Protein"])

        // only the taxa every alignment has
        join.taxaRule = .intersection
        let common = try XCTUnwrap(join.dataMatrices.first)
        XCTAssertEqual(common.getTaxaNames(), ["A", "B"])
        XCTAssertEqual(sequence(common, "A"), "ACGTGGGTTTCT")
        XCTAssertEqual(sequence(common, "B"), "ACGAGGATTTCC")
        XCTAssertEqual(try XCTUnwrap(join.dataMatrices.last).getTaxaNames(), ["A"])
        XCTAssertEqual(join.outcomes.first?.leftOut, ["C", "D"])
        XCTAssertTrue(join.summary.hasPrefix("concatenated_DNA: 3 alignments of DNA, 2 taxa, 12 sites. 2 taxa were left out as not in every alignment."))
        XCTAssertEqual(after.dataMatrices.first?.getTaxaNames(), ["A", "B"], "a change of the rule goes on to the tool after")

        // the name; and one kind of data alone has the name as it is
        join.matrixName = "supermatrix"
        XCTAssertEqual(join.dataMatrices.map { $0.matrixName }, ["supermatrix_DNA", "supermatrix_Protein"])
        let onlyDNA = Concatenate.concatenate(Array(read.prefix(3)), rule: .union, name: "supermatrix")
        XCTAssertEqual(onlyDNA.matrices.map { $0.matrixName }, ["supermatrix"])
        // an alignment that is the only one of its kind is passed on as it is; alignments with no taxon in common give nothing
        let lone = Concatenate.concatenate([read[0], read[1], read[3]], rule: .union, name: "x")
        XCTAssertEqual(lone.matrices.map { $0.matrixName }, ["x_DNA", "protein1"])
        XCTAssertTrue(lone.passedOn.first === read[3])
        let third = try data.readMatrixDataTask(try file("apart.nex", nexus([("X", "AC"), ("Y", "AG")])))
        XCTAssertNil(Concatenate.join([read[0], third[0]], rule: .intersection, name: "x"))
        XCTAssertEqual(Concatenate.join([read[0], third[0]], rule: .union, name: "x")?.matrix.getTaxaNames(), ["A", "B", "C", "X", "Y"])
        // an outgroup that was chosen is kept, of the taxa that are left
        read[1].outgroupTaxa = ["D", "B"]
        XCTAssertEqual(Concatenate.join(Array(read.prefix(3)), rule: .union, name: "x")?.matrix.outgroup, ["D", "B"])
        XCTAssertEqual(Concatenate.join(Array(read.prefix(3)), rule: .intersection, name: "x")?.matrix.outgroup, ["B"])
        read[1].outgroupTaxa = []

        // saved and read again, the tool has its settings and what it joined
        let archived = try NSKeyedArchiver.archivedData(withRootObject: join, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Concatenate)
        XCTAssertEqual(copy.taxaRule, .intersection)
        XCTAssertEqual(copy.matrixName, "supermatrix")
        XCTAssertEqual(copy.dataMatrices.map { $0.matrixName }, ["supermatrix_DNA", "supermatrix_Protein"])
        XCTAssertEqual(copy.outcomes.first?.parts.count, 3)

        // the tool is on the strip of tools, with its picture, and is ready when data is connected
        XCTAssertTrue(ToolType.allCases.contains(.concatenate))
        XCTAssertNotNil(NSImage(named: ToolType.concatenate.rawValue))
        XCTAssertEqual(join.descriptiveName, "Concatenate Tool")
        // the tip of a tool on the strip of tools is its name as it is shown, for every tool
        let onStrip = Tool()
        onStrip.name = ToolType.concatenate.rawValue
        XCTAssertEqual(onStrip.tip, "Concatenate Tool")
        onStrip.name = ToolType.readdata.rawValue
        XCTAssertEqual(onStrip.tip, "Read Data Tool")
        for type in ToolType.allCases {
            XCTAssertFalse(type.descriptiveName.isEmpty)
            XCTAssertNotEqual(type.descriptiveName, type.rawValue)
        }
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun, AnalysisCheck(analysis: analysis).report)
        // a second Read Data tool connected to it: the alignments of both are joined
        let more = ReadData(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(more)
        more.alignedDataMatrices = third
        join.taxaRule = .union
        try join.connectAlignedData(from: more)
        analysis.arrows.append(try XCTUnwrap(Connection(to: join, from: more, type: .alignedData)))
        XCTAssertEqual(join.outcomes.first?.parts.map { $0.name }, ["gene1", "gene2", "gene3", "apart"])
        XCTAssertEqual(try XCTUnwrap(join.dataMatrices.first).getTaxaNames(), ["A", "B", "C", "D", "X", "Y"])
    }

    /// The Data Filter tool deletes taxa and sites from the alignments it is given, and passes
    /// on what is left: nothing deleted until it is set, and the tools after it given the new
    /// alignment as soon as it is.
    func testTheDataFilterToolDeletesTaxaAndSites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func nexus(_ rows: [(String, String)]) -> String {
            return "#NEXUS\nbegin data;\n   dimensions ntax=\(rows.count) nchar=\(rows[0].1.count);\n   format datatype=dna missing=? gap=-;\n   matrix\n"
                + rows.map { "   \($0.0) \($0.1)" }.joined(separator: "\n") + "\n   ;\nend;\n"
        }
        // ten sites; C has no data at five of them (50%), D at nine (90%); site 3 is missing in two taxa of four, sites 7 to 10 in two
        try nexus([("A", "ACGTACGTAC"), ("B", "ACGAACGTAG"), ("C", "AC-TAC????"), ("D", "A???--????")])
            .write(to: folder.appendingPathComponent("gene.nex"), atomically: true, encoding: .utf8)
        try ">A\nMKVLW\n>B\nMKXLW\n>D\nM--LW\n".write(to: folder.appendingPathComponent("protein.fasta"), atomically: true, encoding: .utf8)

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        let after = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, filter, after]
        let read = try data.readMatrixDataTask(folder)
        XCTAssertEqual(read.map { $0.matrixName }, ["gene", "protein"])
        data.alignedDataMatrices = read
        XCTAssertEqual(filter.summary, "No alignments have arrived at the tool yet.")
        try filter.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: filter, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: after, from: filter, type: .alignedData)))
        data.propagateData()
        func sequence(_ matrix: DataMatrix?, _ taxon: String) -> String? { return matrix?.getTaxonData(name: taxon)?.characterDataString() }

        // a tool that has not been set passes the alignments on as they came
        XCTAssertTrue(filter.settings.changesNothing)
        XCTAssertEqual(filter.dataMatrices.count, 2)
        XCTAssertTrue(filter.dataMatrices[0] === read[0])
        XCTAssertTrue(filter.dataMatrices[1] === read[1])
        XCTAssertTrue(after.dataMatrices.first === read[0])
        XCTAssertEqual(filter.summary, "gene: 4 taxa and 10 sites, passed on as it came.\nprotein: 3 taxa and 5 sites, passed on as it came.")
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun, AnalysisCheck(analysis: analysis).report)

        // a taxon and sites that are chosen
        var settings = DataFilter.Settings()
        settings.deletedTaxa = ["B"]
        settings.deletedSites = ["gene": [1, 2, 10]]
        filter.settings = settings
        let gene = try XCTUnwrap(filter.dataMatrices.first)
        XCTAssertFalse(gene === read[0])
        XCTAssertEqual(gene.matrixName, "gene", "a model that takes the alignment by name takes what is left of it")
        XCTAssertEqual(gene.dataType, .DNA)
        XCTAssertEqual(gene.getTaxaNames(), ["A", "C", "D"])
        XCTAssertEqual(sequence(gene, "A"), "GTACGTA")
        XCTAssertEqual(sequence(gene, "C"), "-TACNNN")
        XCTAssertEqual(gene.getNumCharacters().1, 7)
        // (the taxon is deleted from every alignment that has it; the sites are those of the one alignment)
        XCTAssertEqual(filter.dataMatrices.last?.getTaxaNames(), ["A", "D"])
        XCTAssertEqual(sequence(filter.dataMatrices.last, "A"), "MKVLW")
        XCTAssertEqual(filter.summary, "gene: 3 of 4 taxa and 7 of 10 sites are kept.\nprotein: 2 of 3 taxa and 5 of 5 sites are kept.")
        XCTAssertEqual(after.dataMatrices.first?.getTaxaNames(), ["A", "C", "D"], "the tool after is given the new alignment at once")
        XCTAssertEqual(read[0].getTaxaNames(), ["A", "B", "C", "D"], "the alignment that came is not changed")
        XCTAssertEqual(sequence(read[0], "A"), "ACGTACGTAC")

        // missing data: a gap, ?, and N (X for protein) are no data; the share of each taxon and of each site
        XCTAssertTrue(DataFilter.isMissing("?", in: .DNA) && DataFilter.isMissing("-", in: .DNA) && DataFilter.isMissing("N", in: .DNA))
        XCTAssertFalse(DataFilter.isMissing("N", in: .Protein))
        XCTAssertTrue(DataFilter.isMissing("X", in: .Protein))
        XCTAssertFalse(DataFilter.isMissing("A", in: .DNA))
        let shares = DataFilter.missingShares(of: read[0])
        XCTAssertEqual(shares.taxa, [0, 0, 0.5, 0.9])
        XCTAssertEqual(shares.sites, [0, 0.25, 0.5, 0.25, 0.25, 0.25, 0.5, 0.5, 0.5, 0.5])
        XCTAssertEqual(DataFilter.places(in: shares.taxa, over: 0.5), [3], "exactly half is not more than half")
        XCTAssertEqual(DataFilter.places(in: shares.taxa, over: 0), [2, 3])
        XCTAssertEqual(DataFilter.places(in: shares.sites, over: 0.25), [2, 6, 7, 8, 9])
        XCTAssertEqual(DataFilter.missingShares(of: read[1]).sites, [0, 1.0 / 3, 2.0 / 3, 0, 0])

        // nothing left: the alignment is not passed on, and the analysis says why
        settings = DataFilter.Settings()
        settings.deletedTaxa = ["A", "B", "C", "D"]
        filter.settings = settings
        XCTAssertTrue(filter.dataMatrices.isEmpty)
        XCTAssertEqual(filter.filterProblems.count, 2)
        XCTAssertTrue(filter.unresolvedReasons.first?.hasPrefix("Nothing is left of the alignment gene: every taxon is deleted.") ?? false, "\(filter.unresolvedReasons)")
        XCTAssertFalse(AnalysisCheck(analysis: analysis).canRun)
        XCTAssertTrue(filter.summary.hasPrefix("gene: no taxon is left, so the alignment is not passed on."))

        // sites as they are typed
        XCTAssertEqual(DataFilter.sites(in: "1-3 7, 9-10", of: 10), [1, 2, 3, 7, 9, 10])
        XCTAssertEqual(DataFilter.sites(in: " 4 2-5 ", of: 10), [2, 3, 4, 5])
        XCTAssertEqual(DataFilter.sites(in: "", of: 10), [])
        XCTAssertNil(DataFilter.sites(in: "0-3", of: 10))
        XCTAssertNil(DataFilter.sites(in: "8-11", of: 10))
        XCTAssertNil(DataFilter.sites(in: "5-2", of: 10))
        XCTAssertNil(DataFilter.sites(in: "a", of: 10))
        XCTAssertNil(DataFilter.sites(in: "1-2-3", of: 10))
        XCTAssertEqual(DataFilter.text(ofSites: [1, 2, 3, 7, 9, 10]), "1-3 7 9-10")
        XCTAssertEqual(DataFilter.text(ofSites: []), "")

        // saved and read again, the tool has its settings and what is left
        settings = DataFilter.Settings()
        settings.deletedTaxa = ["B"]
        settings.deletedSites = ["gene": [1, 2, 10]]
        filter.settings = settings
        let archived = try NSKeyedArchiver.archivedData(withRootObject: filter, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? DataFilter)
        XCTAssertEqual(copy.settings, settings)
        XCTAssertEqual(copy.dataMatrices.first?.getTaxaNames(), ["A", "C", "D"])
        XCTAssertEqual(copy.outcomes.first?.keptSites, filter.outcomes.first?.keptSites)
        XCTAssertEqual(copy.sourceMatrices.first?.getTaxaNames(), ["A", "B", "C", "D"])

        // data that changes: the settings are applied to what comes
        filter.propagateAlignedData(data: [read[1]])
        XCTAssertEqual(filter.dataMatrices.map { $0.matrixName }, ["protein"])
        XCTAssertEqual(filter.dataMatrices.first?.getTaxaNames(), ["A", "D"])
        filter.propagateAlignedData(data: read)

        // the tool is on the strip of tools, with its picture, its name and its page of help
        XCTAssertTrue(ToolType.allCases.contains(.datafilter))
        XCTAssertNotNil(NSImage(named: ToolType.datafilter.rawValue))
        XCTAssertEqual(filter.descriptiveName, "Data Filter Tool")
        XCTAssertEqual(HelpTopics.ofTools[.datafilter], "data-filter")
        XCTAssertTrue(filter.producesDataWhenRun)

        // the window: a page for the taxa and a page for the sites, each with what is kept on the left
        // and what is deleted on the right
        let sheet = DataFilterSheet(sources: read, settings: DataFilter.Settings())
        XCTAssertGreaterThan(sheet.panel.frame.height, sheet.panel.frame.width, "the window is taller than it is wide")
        // (with several alignments, all of them together are shown first: their taxa, each once, and no sites)
        XCTAssertEqual(sheet.matrixPopUp.itemTitles, [DataFilterSheet.allTitle, "gene", "protein"])
        XCTAssertTrue(sheet.showsAll)
        XCTAssertEqual(sheet.taxaPane.titles, ["A", "B", "C", "D"])
        XCTAssertTrue(sheet.sitesPane.titles.isEmpty)
        sheet.matrixPopUp.selectItem(at: 1)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.tabs.tabViewItems.map { $0.label }, ["Taxa", "Sites", "Alignments"])
        XCTAssertEqual(DataFilterSheet.siteNoun(of: .Standard), "characters")
        let taxa = sheet.taxaPane, sites = sheet.sitesPane
        XCTAssertEqual(taxa.titles, ["A", "B", "C", "D"])
        XCTAssertEqual(taxa.numberOfRows(in: taxa.includedTable), 4)
        XCTAssertEqual(taxa.numberOfRows(in: taxa.excludedTable), 0, "the right list is empty until something is deleted")
        XCTAssertEqual(taxa.includedHeading.stringValue, "Included (4)")
        XCTAssertEqual(taxa.excludedHeading.stringValue, "Excluded (0)")
        XCTAssertEqual(taxa.row(2, of: taxa.includedTable)?.title, "C")
        XCTAssertEqual(taxa.row(2, of: taxa.includedTable)?.missing, "50%")
        XCTAssertEqual(sites.titles, (1...10).map { String($0) })
        XCTAssertEqual(sites.numberOfRows(in: sites.includedTable), 10)
        XCTAssertEqual(taxa.selectors.tabViewItems.map { $0.label }, ["Missing Data"])
        XCTAssertEqual(sites.selectors.tabViewItems.map { $0.label }, ["Missing Data", "Range"])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: 4 taxa and 10 sites, passed on as it came.")
        XCTAssertFalse(sheet.resetButton.isEnabled)
        XCTAssertFalse(taxa.excludeButton.isEnabled, "nothing is selected")
        XCTAssertFalse(taxa.includeButton.isEnabled)

        // select a taxon on the left and click the arrow: it goes to the right list, and is deleted
        taxa.includedTable.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        taxa.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification, object: taxa.includedTable))
        XCTAssertTrue(taxa.excludeButton.isEnabled)
        taxa.excludeSelected(nil)
        XCTAssertEqual(taxa.includedPlaces, [0, 2, 3])
        XCTAssertEqual(taxa.excludedPlaces, [1])
        XCTAssertEqual(taxa.row(0, of: taxa.excludedTable)?.title, "B")
        XCTAssertEqual(taxa.excludedTable.selectedRowIndexes, IndexSet(integer: 0), "what was moved is selected where it went")
        XCTAssertTrue(taxa.includeButton.isEnabled)
        XCTAssertEqual(sheet.settings.deletedTaxa, ["B"])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: 3 of 4 taxa and 10 of 10 sites are kept.")
        XCTAssertTrue(sheet.resetButton.isEnabled)
        // and the other arrow sends it back, to its place in the order of the alignment
        taxa.includeSelected(nil)
        XCTAssertEqual(taxa.includedPlaces, [0, 1, 2, 3])
        XCTAssertTrue(sheet.settings.deletedTaxa.isEmpty)
        XCTAssertEqual(taxa.includedTable.selectedRowIndexes, IndexSet(integer: 1))

        // pick out the taxa with much missing data: they are selected, and deleted by the arrow
        taxa.missingField.stringValue = "60"
        taxa.selectByMissingData(nil)
        XCTAssertEqual(taxa.includedTable.selectedRowIndexes, IndexSet(integer: 3))
        XCTAssertEqual(taxa.note.stringValue, "1 of the included taxa selected. Click the arrow to delete them.")
        XCTAssertTrue(sheet.settings.deletedTaxa.isEmpty, "selecting deletes nothing")
        taxa.excludeSelected(nil)
        XCTAssertEqual(sheet.settings.deletedTaxa, ["D"])
        taxa.missingField.stringValue = "95"
        taxa.selectByMissingData(nil)
        XCTAssertTrue(taxa.includedTable.selectedRowIndexes.isEmpty)
        XCTAssertEqual(taxa.note.stringValue, "None of the included taxa has more than 95% missing data.")
        taxa.missingField.stringValue = "150"
        taxa.selectByMissingData(nil)
        XCTAssertEqual(taxa.note.stringValue, "A percentage of missing data is a number from 0 to 100.")

        // sites: by missing data, and by their numbers
        sites.missingField.stringValue = "25"
        sites.selectByMissingData(nil)
        XCTAssertEqual(sites.includedTable.selectedRowIndexes, IndexSet([2, 6, 7, 8, 9]))
        sites.rangeField.stringValue = "1-2 10"
        sites.selectByRange(nil)
        XCTAssertEqual(sites.includedTable.selectedRowIndexes, IndexSet([0, 1, 9]))
        sites.excludeSelected(nil)
        XCTAssertEqual(sites.excludedPlaces, [0, 1, 9])
        XCTAssertEqual(sites.row(0, of: sites.includedTable)?.title, "3", "the sites keep their numbers")
        XCTAssertEqual(sheet.settings.deletedSites, ["gene": [1, 2, 10]])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: 3 of 4 taxa and 7 of 10 sites are kept.")
        sites.rangeField.stringValue = "1-200"
        sites.selectByRange(nil)
        XCTAssertEqual(sites.note.stringValue, "Type numbers and ranges from 1 to 10, such as 1-30 45.")
        sites.rangeField.stringValue = "1-2"
        sites.selectByRange(nil)
        XCTAssertEqual(sites.note.stringValue, "None of those sites is in the left list.")
        // several rows at once
        sites.exclude(rows: IndexSet([0, 1]))
        XCTAssertEqual(sites.excludedPlaces, [0, 1, 2, 3, 9])
        sites.include(rows: IndexSet([2, 3]))
        XCTAssertEqual(sites.excludedPlaces, [0, 1, 9])

        // the other alignment has the taxon deleted too, and sites of its own
        sheet.matrixPopUp.selectItem(at: 2)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(taxa.titles, ["A", "B", "D"])
        XCTAssertEqual(taxa.excludedPlaces, [2])
        XCTAssertEqual(sites.titles.count, 5)
        XCTAssertTrue(sites.excludedPlaces.isEmpty)
        sheet.matrixPopUp.selectItem(at: 1)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sites.excludedPlaces, [0, 1, 9], "the sites of the first alignment are as they were left")

        // OK gives the settings; Include All sets the window back
        var given: DataFilter.Settings?
        sheet.run(in: nil) { given = $0 }
        sheet.ok(nil)
        XCTAssertEqual(given?.deletedSites, ["gene": [1, 2, 10]])
        XCTAssertEqual(given?.deletedTaxa, ["D"])
        sheet.reset(nil)
        XCTAssertTrue(sheet.settings.changesNothing)
        XCTAssertTrue(taxa.excludedPlaces.isEmpty)
        XCTAssertEqual(sites.includedPlaces.count, 10)

        // a window that is opened on a tool that deletes something shows it on the right
        var earlier = DataFilter.Settings()
        earlier.deletedTaxa = ["C"]
        earlier.deletedSites = ["gene": [4, 5]]
        let reopened = DataFilterSheet(sources: read, settings: earlier)
        reopened.matrixPopUp.selectItem(at: 1)
        reopened.matrixChosen(reopened.matrixPopUp)
        XCTAssertEqual(reopened.taxaPane.excludedPlaces, [2])
        XCTAssertEqual(reopened.sitesPane.excludedPlaces, [3, 4])
        XCTAssertEqual(reopened.sitesPane.includedTable.tableColumns.first?.title, "Site")
        XCTAssertEqual(reopened.taxaPane.includedTable.tableColumns.first?.title, "Taxon")
    }

    func testTheDataFilterToolExcludesWholeAlignments() throws {
        func made(_ name: String, _ rows: [(String, String)]) throws -> DataMatrix {
            let matrix = DataMatrix(name: name)
            for (taxon, text) in rows { try matrix.addTaxonData(taxonData: try TaxonDataDNA(taxonName: taxon, nucleotideString: text)) }
            return matrix
        }
        let one = try made("one", [("A", "ACGT"), ("B", "ACGT"), ("C", "ACGT"), ("D", "ACGT")])
        let two = try made("two", [("A", "AC??"), ("B", "ACGT"), ("C", "????")])
        let three = try made("three", [("A", "ACGT"), ("B", "ACGT"), ("C", "ACGT"), ("D", "ACGT"), ("E", "AC--")])
        let all = [one, two, three]

        // how complete an alignment is: its taxa that have any data, and the share of its characters that are missing
        XCTAssertEqual(DataFilter.completeness(of: one).taxa, 4)
        XCTAssertEqual(DataFilter.completeness(of: one).missing, 0, accuracy: 1e-12)
        XCTAssertEqual(DataFilter.completeness(of: two).taxa, 2, "a taxon with no data is not counted")
        XCTAssertEqual(DataFilter.completeness(of: two).missing, 0.5, accuracy: 1e-12)
        XCTAssertEqual(DataFilter.completeness(of: three).taxa, 5)
        XCTAssertEqual(DataFilter.completeness(of: three).missing, 0.1, accuracy: 1e-12)
        XCTAssertEqual(DataFilter.places(in: [4, 2, 5], under: 4), [1])

        // an alignment that is excluded is not passed on, and that is no problem
        // (the tool does not keep its analysis alive)
        let analysis = Analysis()
        let filter = DataFilter(frameOnCanvas: .zero, analysis: analysis)
        analysis.tools = [filter]
        filter.propagateAlignedData(data: all)
        XCTAssertEqual(filter.dataMatrices.count, 3)
        var settings = DataFilter.Settings()
        settings.deletedMatrices = ["two"]
        XCTAssertFalse(settings.changesNothing)
        filter.settings = settings
        XCTAssertEqual(filter.dataMatrices.map { $0.matrixName }, ["one", "three"])
        XCTAssertTrue(filter.dataMatrices[0] === one)
        XCTAssertTrue(filter.filterProblems.isEmpty)
        XCTAssertEqual(filter.summary.components(separatedBy: "\n")[1], "two: excluded, so the alignment is not passed on.")

        // saved and read again
        let archived = try NSKeyedArchiver.archivedData(withRootObject: filter, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? DataFilter)
        XCTAssertEqual(copy.settings, settings)
        XCTAssertEqual(copy.dataMatrices.map { $0.matrixName }, ["one", "three"])

        // every alignment excluded: the tool has nothing to pass on
        settings.deletedMatrices = ["one", "two", "three"]
        filter.settings = settings
        XCTAssertTrue(filter.dataMatrices.isEmpty)
        XCTAssertEqual(filter.filterProblems.count, 1)

        // the window: a third page, when there are several alignments
        XCTAssertEqual(DataFilterSheet(sources: [one], settings: DataFilter.Settings()).tabs.tabViewItems.map { $0.label }, ["Taxa", "Sites"])
        let sheet = DataFilterSheet(sources: all, settings: DataFilter.Settings())
        XCTAssertEqual(sheet.tabs.tabViewItems.map { $0.label }, ["Taxa", "Sites", "Alignments"])
        let pane = sheet.alignmentsPane
        XCTAssertEqual(pane.titles, ["one", "two", "three"])
        XCTAssertEqual(pane.counts, [4, 2, 5])
        XCTAssertEqual(pane.includedTable.tableColumns.map { $0.title }, ["Alignment", "Taxa", "Missing"])
        // (choosing one alignment in the menu does not rename the page)
        sheet.matrixPopUp.selectItem(at: 1)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.tabs.tabViewItems.map { $0.label }, ["Taxa", "Sites", "Alignments"])

        // selecting by the number of taxa, and excluding what is selected
        pane.countField.stringValue = "4"
        pane.selectByCount(nil)
        XCTAssertEqual(Array(pane.includedTable.selectedRowIndexes), [1])
        pane.excludeSelected(nil)
        XCTAssertEqual(sheet.settings.deletedMatrices, ["two"])
        XCTAssertEqual(pane.excludedPlaces, [1])
        sheet.matrixPopUp.selectItem(at: 0)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.summaryLabel.stringValue, "2 of 3 alignments are passed on as they came. 1 of the 3 alignments is excluded.")
        XCTAssertEqual(pane.excludedPlaces, [1], "the page is the same whichever alignment is shown")
        pane.countField.stringValue = "few"
        pane.selectByCount(nil)
        XCTAssertFalse(pane.note.stringValue.isEmpty)

        // selecting by missing data
        pane.missingField.stringValue = "5"
        pane.selectByMissingData(nil)
        XCTAssertEqual(pane.includedTable.selectedRowIndexes.map { pane.titles[pane.includedPlaces[$0]] }, ["three"])

        // Include All brings the alignment back
        sheet.reset(nil)
        XCTAssertTrue(sheet.settings.deletedMatrices.isEmpty)
        XCTAssertTrue(pane.excludedPlaces.isEmpty)
    }

    /// The Partition Tool cuts an alignment into subsets of its sites, and passes each subset on
    /// as an alignment of its own.
    func testThePartitionToolCutsAnAlignmentIntoSubsets() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ("#NEXUS\nbegin data;\n   dimensions ntax=3 nchar=12;\n   format datatype=dna missing=? gap=-;\n   matrix\n"
            + "   A ACGTACGTACGT\n   B AAACCCGGGTTT\n   C TTTTGGGGCC-?\n   ;\nend;\n")
            .write(to: folder.appendingPathComponent("gene.nex"), atomically: true, encoding: .utf8)
        try ">A\nMKVLW\n>B\nMKXLW\n>C\nM--LW\n".write(to: folder.appendingPathComponent("protein.fasta"), atomically: true, encoding: .utf8)

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tool = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let after = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tool, after]
        let read = try data.readMatrixDataTask(folder)
        XCTAssertEqual(read.map { $0.matrixName }, ["gene", "protein"])
        data.alignedDataMatrices = read
        XCTAssertEqual(tool.summary, "No alignments have arrived at the tool yet.")
        try tool.connectAlignedData(from: data)
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: after, from: tool, type: .alignedData)))
        data.propagateData()
        func sequence(_ matrix: DataMatrix?, _ taxon: String) -> String? { return matrix?.getTaxonData(name: taxon)?.characterDataString() }

        // a tool that has not been set passes the alignments on as they came
        XCTAssertTrue(tool.settings.changesNothing)
        XCTAssertEqual(tool.dataMatrices.count, 2)
        XCTAssertTrue(tool.dataMatrices[0] === read[0])
        XCTAssertTrue(tool.dataMatrices[1] === read[1])
        XCTAssertEqual(tool.summary, "gene: 12 sites in no subset, passed on as it came.\nprotein: 5 sites in no subset, passed on as it came.")
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun, AnalysisCheck(analysis: analysis).report)

        // codon positions: counted along the sites that are given
        XCTAssertEqual(DataPartition.sites(atCodonPosition: 1, among: Array(1...12)), [1, 4, 7, 10])
        XCTAssertEqual(DataPartition.sites(atCodonPosition: 3, among: Array(1...12)), [3, 6, 9, 12])
        XCTAssertEqual(DataPartition.sites(atCodonPosition: 2, among: [5, 6, 7, 20, 21]), [6, 21])

        // two subsets, and sites that are in neither
        var settings = DataPartition.Settings()
        settings.subsets["gene"] = [DataPartition.Subset(name: "pos12", sites: [1, 2, 4, 5, 7, 8]), DataPartition.Subset(name: "pos3", sites: [3, 6, 9])]
        tool.settings = settings
        XCTAssertEqual(tool.dataMatrices.map { $0.matrixName }, ["pos12", "pos3", "gene_unassigned", "protein"])
        XCTAssertEqual(sequence(tool.dataMatrices[0], "A"), "ACTAGT")
        XCTAssertEqual(sequence(tool.dataMatrices[0], "B"), "AACCGG")
        XCTAssertEqual(sequence(tool.dataMatrices[1], "A"), "GCA")
        XCTAssertEqual(sequence(tool.dataMatrices[1], "C"), "TGC")
        XCTAssertEqual(sequence(tool.dataMatrices[2], "A"), "CGT")
        XCTAssertEqual(tool.dataMatrices[0].getTaxaNames(), ["A", "B", "C"])
        XCTAssertEqual(tool.dataMatrices[0].dataType, .DNA)
        XCTAssertTrue(tool.dataMatrices[3] === read[1], "an alignment that has no subsets is passed on as it came")
        XCTAssertEqual(tool.outcomes[0].unassigned, [10, 11, 12])
        XCTAssertEqual(tool.summary, "gene: 2 subsets of 12 sites; 3 sites are in no subset, and passed on as gene_unassigned.\nprotein: 5 sites in no subset, passed on as it came.")
        // the tools after this one are given the subsets, each as an alignment (a model takes each as a part)
        XCTAssertEqual(after.alignedDataComingIn().map { $0.matrixName }, ["pos12", "pos3", "gene_unassigned", "protein"])
        XCTAssertTrue(AnalysisCheck(analysis: analysis).canRun, AnalysisCheck(analysis: analysis).report)

        // every site in a subset: nothing more is passed on; a subset with no sites is not passed on
        settings.subsets["gene"] = [DataPartition.Subset(name: "first", sites: Array(1...6)), DataPartition.Subset(name: "none", sites: []),
                                    DataPartition.Subset(name: "second", sites: Array(7...12))]
        tool.settings = settings
        XCTAssertEqual(tool.dataMatrices.map { $0.matrixName }, ["first", "second", "protein"])
        XCTAssertEqual(sequence(tool.dataMatrices[1], "C"), "GGCC-N")
        XCTAssertEqual(tool.summary.components(separatedBy: "\n").first, "gene: 2 subsets of 12 sites; every site is in a subset. 1 subset has no sites, and is not passed on.")
        // a site in two subsets is in the first only; a site the alignment does not have is left out
        settings.subsets["gene"] = [DataPartition.Subset(name: "a", sites: [1, 2, 3]), DataPartition.Subset(name: "b", sites: [3, 4, 40])]
        XCTAssertEqual(DataPartition.subsets(of: "gene", siteCount: 12, in: settings).map { $0.sites }, [[1, 2, 3], [4]])
        // subsets with no sites at all: as it came
        settings.subsets["gene"] = [DataPartition.Subset(name: "a", sites: [])]
        tool.settings = settings
        XCTAssertTrue(tool.dataMatrices[0] === read[0])
        // protein is cut too
        settings.subsets = ["protein": [DataPartition.Subset(name: "start", sites: [1, 2])]]
        tool.settings = settings
        XCTAssertEqual(tool.dataMatrices.map { $0.matrixName }, ["gene", "start", "protein_unassigned"])
        XCTAssertEqual(sequence(tool.dataMatrices[1], "A"), "MK")

        // names
        let names = ["gene", "protein"]
        XCTAssertNil(DataPartition.problem(withName: "exons", forSubset: nil, of: "gene", in: settings, sources: names))
        XCTAssertEqual(DataPartition.problem(withName: "", forSubset: nil, of: "gene", in: settings, sources: names), "A subset has to have a name.")
        XCTAssertEqual(DataPartition.problem(withName: "my genes", forSubset: nil, of: "gene", in: settings, sources: names), "The name of a subset cannot have a space in it. Use _ in its place.")
        XCTAssertEqual(DataPartition.problem(withName: "start", forSubset: nil, of: "gene", in: settings, sources: names), "There is a subset named start already.")
        XCTAssertNil(DataPartition.problem(withName: "start", forSubset: 0, of: "protein", in: settings, sources: names), "a subset may keep its name")
        XCTAssertEqual(DataPartition.problem(withName: "gene_unassigned", forSubset: nil, of: "gene", in: settings, sources: names), "The name gene_unassigned is used for the sites that are in no subset.")
        XCTAssertEqual(DataPartition.newName(for: "gene", in: settings, sources: names), "gene_1")
        XCTAssertEqual(DataPartition.newName(for: "protein", in: settings, sources: names), "protein_2")

        // saved and read again, the tool has its subsets and what it passes on
        settings = DataPartition.Settings()
        settings.subsets["gene"] = [DataPartition.Subset(name: "pos3", sites: [3, 6, 9, 12]), DataPartition.Subset(name: "pos12", sites: [1, 2, 4, 5, 7, 8, 10, 11])]
        tool.settings = settings
        let archived = try NSKeyedArchiver.archivedData(withRootObject: tool, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? DataPartition)
        XCTAssertEqual(copy.settings, settings)
        XCTAssertEqual(copy.dataMatrices.map { $0.matrixName }, ["pos3", "pos12", "protein"], "in the order of the subsets")
        XCTAssertEqual(copy.sourceMatrices.map { $0.matrixName }, ["gene", "protein"])
        XCTAssertEqual(copy.outcomes.first?.matrices.count, 2)

        // PAUP*: a PAUP* tool that is connected to the tool reads the alignment whole, with the
        // subsets as a character partition, and does one analysis of all of its sites
        let paupTool = Parsimony(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(paupTool)
        try paupTool.connectAlignedData(from: tool)
        analysis.arrows.append(try XCTUnwrap(Connection(to: paupTool, from: tool, type: .alignedData)))
        var cut = DataPartition.Settings()
        cut.subsets["gene"] = [DataPartition.Subset(name: "pos-3", sites: [3, 6, 9]), DataPartition.Subset(name: "pos12", sites: [1, 2, 4, 5, 7, 8])]
        tool.settings = cut
        XCTAssertEqual(paupTool.alignedDataMatrices.map { $0.matrixName }, ["pos-3", "pos12", "gene_unassigned", "protein"])
        let forPaup = paupTool.dataForPaup(paupTool.alignedDataMatrices)
        XCTAssertEqual(forPaup.data.map { $0.matrixName }, ["gene", "protein"])
        XCTAssertTrue(forPaup.data[0] === read[0])
        XCTAssertEqual(forPaup.sets, ["gene": "begin sets;\n   charset 'pos-3' = 3 6 9;\n   charset pos12 = 1-2 4-5 7-8;\n   charset gene_unassigned = 10-12;\n"
            + "   charpartition subsets = 'pos-3':'pos-3', pos12:pos12, gene_unassigned:gene_unassigned;\nend;\n"])
        XCTAssertEqual(DataPartition.paupPartitionName, "subsets")
        // the file PAUP* reads has the whole alignment, and then the sets
        let paupRun = RunPaup()
        paupRun.setsBlocks = forPaup.sets
        let paupFile = try String(contentsOf: try paupRun.writeDataFile(of: forPaup.data[0]), encoding: .utf8)
        XCTAssertTrue(paupFile.contains("nchar=12"), paupFile)
        XCTAssertTrue(paupFile.hasSuffix("end;\n\n" + forPaup.sets["gene"]!), paupFile)
        XCTAssertFalse(try String(contentsOf: try paupRun.writeDataFile(of: forPaup.data[1]), encoding: .utf8).contains("begin sets"))
        // (the setting that uses the partition: site-specific rates by the character partition; PAUP* ran this)
        let byRate = PaupOptions()
        byRate.criterion = PaupOptions.Criteria.likelihood.rawValue
        byRate.setLikelihood("rates", to: "siteSpec")
        byRate.setLikelihood("siteRates", to: "partition")
        byRate.setLikelihoodTyped("siteRates", to: "subsets")
        XCTAssertTrue(paupRun.script(dataMatrix: forPaup.data[0], steps: [PaupStep(options: byRate)]).contains("lset rates=siteSpec siteRates=partition:subsets;"))
        // a model partition of the subsets: a model for each subset, with the settings of the tool, and
        // then the model partition PAUP* is told to use (PAUP* ran this)
        XCTAssertEqual(forPaup.subsets, ["gene": ["'pos-3'", "pos12", "gene_unassigned"]])
        paupRun.subsetNames = forPaup.subsets
        let byModel = PaupOptions()
        byModel.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertFalse(byModel.usesSubsetsAsModelPartition)
        XCTAssertEqual(byModel.modelPartitionString(subsets: ["a", "b"]), "")
        byModel.setLikelihood("mpartition", to: "subsets")
        byModel.setLikelihood("modelRates", to: "estimate")
        byModel.setLikelihood("rates", to: "gamma")
        XCTAssertTrue(byModel.usesSubsetsAsModelPartition)
        XCTAssertEqual(byModel.modelPartitionString(subsets: ["a", "b"]), "lset rates=gamma modelName=a; lset rates=gamma modelName=b; modPartition subsets = a:a, b:b;")
        let modelScript = paupRun.script(dataMatrix: forPaup.data[0], steps: [PaupStep(options: byModel)])
        let modelsAt = try XCTUnwrap(modelScript.range(of: "lset rates=gamma modelName='pos-3'; lset rates=gamma modelName=pos12; lset rates=gamma modelName=gene_unassigned; "
            + "modPartition subsets = 'pos-3':'pos-3', pos12:pos12, gene_unassigned:gene_unassigned;"), modelScript)
        let usedAt = try XCTUnwrap(modelScript.range(of: "lset rates=gamma mpartition=subsets modelRates=estimate;"), modelScript)
        XCTAssertLessThan(modelsAt.upperBound, usedAt.lowerBound, "the models are made before the partition is used")
        XCTAssertLessThan(try XCTUnwrap(modelScript.range(of: "execute ")).lowerBound, modelsAt.lowerBound, "and after the data is read")
        // (another alignment, which was not cut, and another name: nothing is made)
        XCTAssertFalse(paupRun.script(dataMatrix: forPaup.data[1], steps: [PaupStep(options: byModel)]).contains("modPartition"))
        byModel.setLikelihood("mpartition", to: "mine")
        XCTAssertFalse(paupRun.script(dataMatrix: forPaup.data[0], steps: [PaupStep(options: byModel)]).contains("modPartition"))
        // a tool that is not connected to the Partition tool itself is given the subsets one by one
        XCTAssertEqual(after.alignedDataComingIn().count, 4)
        let apart = Parsimony(frameOnCanvas: frame, analysis: analysis)
        XCTAssertEqual(apart.dataForPaup(paupTool.alignedDataMatrices).data.count, 4)
        XCTAssertTrue(apart.dataForPaup(paupTool.alignedDataMatrices).sets.isEmpty)
        // with no subsets there is nothing to tell PAUP*
        tool.settings = DataPartition.Settings()
        XCTAssertTrue(paupTool.dataForPaup(paupTool.alignedDataMatrices).sets.isEmpty)
        XCTAssertTrue(paupTool.dataForPaup(paupTool.alignedDataMatrices).data[0] === read[0])
        tool.settings = settings

        // the tool is on the strip of tools, with its picture, its name and its page of help
        XCTAssertTrue(ToolType.allCases.contains(.partition))
        XCTAssertNotNil(NSImage(named: ToolType.partition.rawValue))
        XCTAssertEqual(tool.descriptiveName, "Partition Tool")
        XCTAssertEqual(HelpTopics.ofTools[.partition], "partition")
        XCTAssertTrue(tool.producesDataWhenRun)

        // the window: the sites on the left, each with its subset, and the subsets on the right
        let sheet = DataPartitionSheet(sources: read, settings: DataPartition.Settings())
        XCTAssertGreaterThan(sheet.panel.frame.height, sheet.panel.frame.width, "the window is taller than it is wide")
        XCTAssertEqual(sheet.matrixPopUp.itemTitles, ["gene", "protein"])
        XCTAssertEqual(sheet.numberOfRows(in: sheet.sitesTable), 12)
        XCTAssertEqual(sheet.numberOfRows(in: sheet.subsetsTable), 0, "the right list is empty until a subset is added")
        XCTAssertEqual(sheet.sitesHeading.stringValue, "Sites (12)")
        XCTAssertEqual(sheet.subsetsHeading.stringValue, "Subsets (0)")
        XCTAssertEqual(sheet.selectors.tabViewItems.map { $0.label }, ["Range", "Codon Position"])
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: 12 sites in no subset, passed on as it came.")
        XCTAssertFalse(sheet.assignButton.isEnabled)
        XCTAssertFalse(sheet.unassignButton.isEnabled)
        XCTAssertFalse(sheet.removeButton.isEnabled)
        XCTAssertFalse(sheet.resetButton.isEnabled)

        // add a subset, pick sites out by codon position, and click the arrow
        sheet.addSubset(nil)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["gene_1"])
        XCTAssertEqual(sheet.subsetsTable.selectedRow, 0, "the new subset is selected")
        XCTAssertTrue(sheet.resetButton.isEnabled)
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: no subset has sites yet (12 of 12 sites are in no subset), so it is passed on as it came.")
        XCTAssertFalse(sheet.assignButton.isEnabled, "no sites are selected")
        sheet.codonPopUp.selectItem(at: 3)
        sheet.selectByCodonPosition(nil)
        XCTAssertEqual(sheet.selectedSites, [1, 2, 4, 5, 7, 8, 10, 11])
        XCTAssertEqual(sheet.note.stringValue, "8 sites selected. Select a subset and click the arrow.")
        XCTAssertTrue(sheet.subsets[0].sites.isEmpty, "selecting changes no subset")
        XCTAssertTrue(sheet.assignButton.isEnabled)
        sheet.assignSelected(nil)
        XCTAssertEqual(sheet.subsets[0].sites, [1, 2, 4, 5, 7, 8, 10, 11])
        XCTAssertEqual(sheet.note.stringValue, "8 sites put into gene_1.")
        XCTAssertEqual(sheet.subset(ofSite: 1), "gene_1")
        XCTAssertNil(sheet.subset(ofSite: 3))
        XCTAssertTrue(sheet.unassignButton.isEnabled)
        XCTAssertTrue(sheet.rename(subset: 0, to: "pos12"))
        XCTAssertEqual(sheet.subset(ofSite: 1), "pos12")

        // a second subset: the third positions of a part of the alignment
        sheet.addSubset(nil)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["pos12", "gene_2"])
        sheet.codonPopUp.selectItem(at: 2)
        sheet.codonField.stringValue = "1-9"
        sheet.selectByCodonPosition(nil)
        XCTAssertEqual(sheet.selectedSites, [3, 6, 9])
        sheet.assignSelected(nil)
        XCTAssertFalse(sheet.rename(subset: 1, to: "pos12"), "a name that another subset has is refused")
        XCTAssertEqual(sheet.note.stringValue, "There is a subset named pos12 already.")
        XCTAssertEqual(sheet.subsets[1].name, "gene_2")
        XCTAssertTrue(sheet.rename(subset: 1, to: " pos3 "))
        XCTAssertEqual(sheet.subsets[1].name, "pos3")
        XCTAssertEqual(sheet.summaryLabel.stringValue, "gene: 2 subsets of 12 sites; 1 site is in no subset, and passed on as gene_unassigned.")
        sheet.codonField.stringValue = "1-90"
        sheet.selectByCodonPosition(nil)
        XCTAssertEqual(sheet.note.stringValue, "Type numbers and ranges from 1 to 12, such as 1-900, or nothing for all of the sites.")

        // by number; a site that is put into a subset is taken out of the one it was in
        sheet.rangeField.stringValue = "10-12"
        sheet.selectByRange(nil)
        XCTAssertEqual(sheet.selectedSites, [10, 11, 12])
        sheet.assignSelected(nil)
        XCTAssertEqual(sheet.subsets.map { $0.sites }, [[1, 2, 4, 5, 7, 8], [3, 6, 9, 10, 11, 12]])
        sheet.rangeField.stringValue = "0-3"
        sheet.selectByRange(nil)
        XCTAssertEqual(sheet.note.stringValue, "Type numbers and ranges from 1 to 12, such as 1-30 45.")
        // the other arrow takes sites out of their subsets
        sheet.unassign(sites: [1, 12])
        XCTAssertEqual(sheet.subsets.map { $0.sites }, [[2, 4, 5, 7, 8], [3, 6, 9, 10, 11]])
        XCTAssertNil(sheet.subset(ofSite: 12))

        // the order of the subsets is the order they are passed on
        sheet.moveSubset(from: 1, to: 0)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["pos3", "pos12"])
        XCTAssertEqual(sheet.subsetsTable.selectedRow, 0)
        sheet.moveSubset(from: 0, to: 2)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["pos12", "pos3"])

        // the other alignment has subsets of its own
        sheet.matrixPopUp.selectItem(at: 1)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.numberOfRows(in: sheet.sitesTable), 5)
        XCTAssertTrue(sheet.subsets.isEmpty)
        sheet.addSubset(nil)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["protein_1"])
        sheet.removeSubset(nil)
        XCTAssertTrue(sheet.subsets.isEmpty)
        sheet.matrixPopUp.selectItem(at: 0)
        sheet.matrixChosen(sheet.matrixPopUp)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["pos12", "pos3"])

        // removing a subset leaves its sites in none; OK gives the settings
        var given: DataPartition.Settings?
        sheet.run(in: nil) { given = $0 }
        sheet.ok(nil)
        XCTAssertEqual(given?.subsets, ["gene": [DataPartition.Subset(name: "pos12", sites: [2, 4, 5, 7, 8]), DataPartition.Subset(name: "pos3", sites: [3, 6, 9, 10, 11])]])
        sheet.subsetsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        sheet.removeSubset(nil)
        XCTAssertEqual(sheet.subsets.map { $0.name }, ["pos3"])
        XCTAssertNil(sheet.subset(ofSite: 2))
        sheet.reset(nil)
        XCTAssertTrue(sheet.settings.changesNothing)
        XCTAssertEqual(sheet.numberOfRows(in: sheet.subsetsTable), 0)

        // a window that is opened on a tool that has subsets shows them
        let reopened = DataPartitionSheet(sources: read, settings: settings)
        XCTAssertEqual(reopened.subsets.map { $0.name }, ["pos3", "pos12"])
        XCTAssertEqual(reopened.subset(ofSite: 3), "pos3")
    }

    /// The credible set of trees: the trees sampled most often, as few as hold 95% (or another
    /// share) of the probability; and whether a tree of the user's own is among them.
    func testTheCredibleSetOfTrees() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let truth = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet, summary, truth]
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        treeSet.burninFraction = 0
        // five taxa; the same tree written in other ways (other order, other root, other lengths) is one tree
        let one = ["((A:1,B:1):1,(C:1,D:1):1,E:1);", "(E:2,(D:3,C:3):1,(B:1,A:1):3);", "(A:1,(B:1,((C:1,D:1):1,E:1):1):0);"]
        let two = "((A:1,C:1):1,(B:1,D:1):1,E:1);"
        let three = "((A:1,D:1):1,(B:1,C:1):1,E:1);"
        let four = "((A:1,E:1):1,(B:1,C:1):1,D:1);"
        var newicks: [String] = []
        for index in 0..<60 { newicks.append(one[index % 3]) }      // 0.60
        newicks += Array(repeating: two, count: 25)                 // 0.25
        newicks += Array(repeating: three, count: 11)               // 0.11
        newicks += Array(repeating: four, count: 4)                 // 0.04
        var generator = SystemRandomNumberGenerator()
        // (in any order, but for the first: a Tree Set takes its trees to have roots if the first is written with one)
        var shuffled = newicks.shuffled(using: &generator)
        shuffled.swapAt(0, try XCTUnwrap(shuffled.firstIndex { $0 != one[2] }))
        treeSet.trees = try shuffled.map { try Tree(newickString: $0) }
        XCTAssertFalse(treeSet.keepsRootOfTrees)

        summary.kind = .credibleSet
        XCTAssertEqual(summary.level, 0.95)
        let set = try XCTUnwrap(summary.credibleSet())
        XCTAssertEqual(set.treeCount, 100)
        XCTAssertEqual(set.distinct, 4)
        XCTAssertEqual(set.members.map { $0.sampled }, [60, 25, 11], "as few as hold 95%: 0.60 + 0.25 + 0.11")
        XCTAssertEqual(set.members.map { $0.probability }, [0.60, 0.25, 0.11])
        XCTAssertEqual(set.members.last?.cumulative ?? 0, 0.96, accuracy: 1e-9)
        XCTAssertEqual(Set(try XCTUnwrap(set.members.first).tree.taxonNames), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(set.members.first?.tree.weight, 0.60, "the weight of a tree of the set is its probability")
        XCTAssertTrue(treeSet.trees.allSatisfy { $0.weight == 1 }, "the trees that were sampled are as they were")
        // the most probable tree stands for the set, and is the first tree, however it was written
        let top = try summary.summaryTree()
        XCTAssertEqual(set.place(of: top.tree)?.rank, 1)
        XCTAssertTrue(top.title.hasPrefix("Most probable tree (probability 0.6) of the 95% credible set of 3 trees"), top.title)
        for newick in one { XCTAssertEqual(set.place(of: try Tree(newickString: newick))?.rank, 1) }

        // other shares
        summary.level = 0.5
        XCTAssertEqual(summary.credibleSet()?.members.count, 1)
        summary.level = 0.85
        XCTAssertEqual(summary.credibleSet()?.members.count, 2, "0.60 + 0.25 is 0.85")
        summary.level = 1.0
        XCTAssertEqual(summary.credibleSet()?.members.count, 4)
        summary.level = 0.95

        // a tree of the user's own: in the set or not, and where
        XCTAssertFalse(summary.credibleSetReport.contains("Read Tree Tool"))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: truth, type: .treedata)))
        truth.trees = [try Tree(newickString: "(E:1,(D:1,B:1):2,(C:1,A:1):1);")]      // the second tree, written another way
        XCTAssertEqual(summary.credibleSetReport, "The 95% credible set has 3 trees of the 4 distinct trees sampled (in 100 trees); the most probable has probability 0.6. The trees are compared without their roots. The tree of the Read Tree Tool is in the credible set: it is tree 2 in order of probability (probability 0.25).")
        truth.trees = [try Tree(newickString: four)]
        XCTAssertTrue(summary.credibleSetReport.hasSuffix("The tree of the Read Tree Tool is not in the credible set: it is tree 4 in order of probability (probability 0.04)."), summary.credibleSetReport)
        truth.trees = [try Tree(newickString: "((A:1,B:1):1,(C:1,E:1):1,D:1);")]
        XCTAssertTrue(summary.credibleSetReport.hasSuffix("it was not sampled at all."), summary.credibleSetReport)
        truth.trees = [try Tree(newickString: "((A:1,B:1):1,(C:1,X:1):1,D:1);")]
        XCTAssertTrue(summary.credibleSetReport.contains("is of other taxa than these trees"), summary.credibleSetReport)
        truth.trees = [try Tree(newickString: one[1])]
        XCTAssertTrue(summary.credibleSetReport.hasSuffix("is in the credible set: it is the most probable tree (probability 0.6)."), summary.credibleSetReport)

        // the tree to look for can come from a Tree Set too (the one that holds the tree data were
        // simulated on): it is not taken for the trees to sum up, whichever was connected first
        let holder = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(holder)
        holder.trees = [try Tree(newickString: three)]
        analysis.arrows.removeAll { $0.from === truth }
        analysis.arrows.insert(try XCTUnwrap(Connection(to: summary, from: holder, type: .treedata)), at: 0)
        XCTAssertTrue(summary.source === treeSet)
        XCTAssertTrue(summary.credibleSetReport.hasSuffix("The tree of the Tree Set Tool is in the credible set: it is tree 3 in order of probability (probability 0.11)."), summary.credibleSetReport)

        // trees count by their weights: the trees of one parsimony search share a weight of 1
        let weighted = try [one[0], two, three].map { try Tree(newickString: $0) }
        weighted[0].weight = 0.2; weighted[1].weight = 0.5; weighted[2].weight = 0.3
        let byWeight = try XCTUnwrap(CredibleSetOfTrees(trees: weighted, level: 0.75))
        XCTAssertEqual(byWeight.members.map { $0.probability }, [0.5, 0.3])
        XCTAssertEqual(byWeight.place(of: weighted[0])?.inSet, false)

        // with their roots, the same tree rooted elsewhere is another tree
        let rootedTrees = try ["((A:1,B:1):1,(C:1,D:1):1);", "(((A:1,B:1):1,C:1):1,D:1);", "((A:1,B:1):1,(C:1,D:1):1);"].map { try Tree(newickString: $0) }
        XCTAssertEqual(CredibleSetOfTrees(trees: rootedTrees, level: 1, rooted: true)?.distinct, 2)
        XCTAssertEqual(CredibleSetOfTrees(trees: rootedTrees, level: 1, rooted: false)?.distinct, 1)

        // the file of the set, and the setting saved with the tool
        let text = try summary.treeFileText()
        XCTAssertEqual(text.components(separatedBy: "\ttree tree_").count - 1, 3)
        XCTAssertTrue(text.contains("tree tree_1 [p = 0.600000, cumulative = 0.600000] = [&U]"), text)
        summary.level = 0.9
        let archived = try NSKeyedArchiver.archivedData(withRootObject: summary, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archived)
        unarchiver.requiresSecureCoding = false
        let copy = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? TreeSetSummary)
        XCTAssertEqual(copy.kind, .credibleSet)
        XCTAssertEqual(copy.level, 0.9)
        XCTAssertEqual(copy.inlets.map { $0.type }, [.treeSummary, .treedata])
        // no trees: nothing to make a set of
        treeSet.trees = []
        XCTAssertNil(summary.credibleSet())
        XCTAssertThrowsError(try summary.summaryTree())
    }

    // MARK: - A session of PAUP*

    /// PAUP* Tools joined by star arrows are one session: PAUP* is started once, reads the
    /// data once, and does what each tool asks in turn.
    func testPaupToolsJoinedByASessionArrowAreOneSession() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let third = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, third, second, first]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: third, from: second, type: second.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        first.alignedDataMatrices = data.alignedDataMatrices

        // a tool has an inlet and an outlet for the session, next to those for data and trees
        XCTAssertEqual(first.inlets.map { $0.type }, [.alignedData, .paupSession, .treedata])
        XCTAssertEqual(first.outlets.map { $0.type }, [.treedata, .paupSession])
        XCTAssertTrue(Connector.toolTip(type: .paupCriterion, isOutlet: true).contains("the criterion and its settings"))
        XCTAssertTrue(Connector.toolTip(type: .paupSession, isOutlet: true).contains("the trees and the estimates PAUP* holds"))

        for tool in [first, second, third] {
            XCTAssertTrue(tool.sessionHead === first)
            XCTAssertEqual(tool.session.map { ObjectIdentifier($0) }, [first, second, third].map { ObjectIdentifier($0) })
        }
        XCTAssertFalse(first.continuesSession)
        XCTAssertTrue(second.continuesSession)
        XCTAssertTrue(third.continuesSession)
        // a tool that is joined to no other is a session of one
        let alone = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        XCTAssertTrue(alone.session.count == 1 && alone.session[0] === alone)

        // what PAUP* is given: the data once, the commands of each tool in turn, its trees saved after each
        second.options.criterion = PaupOptions.Criteria.distance.rawValue
        let paup = RunPaup()
        let matrix = try XCTUnwrap(first.alignedDataMatrices.first)
        let script = paup.script(dataMatrix: matrix, steps: first.session.map { $0.options })
        func count(_ text: String) -> Int { return script.components(separatedBy: text).count - 1 }
        XCTAssertEqual(count("begin paup;"), 1)
        XCTAssertEqual(count("execute "), 1)
        XCTAssertEqual(count("quit;"), 1)
        XCTAssertEqual(count("Savetrees file="), 3)
        // (the trees are saved with their branch lengths, whatever the criterion)
        XCTAssertEqual(count(" format=altNexus brLens=yes replace=yes;"), 3)
        XCTAssertEqual(count("pset opt=accTran;"), 2)
        XCTAssertEqual(count("Criterion=parsimony;"), 2)
        XCTAssertEqual(count("Criterion=distance;"), 1)
        let order = ["Criterion=parsimony;", "execute ", "/step1/", "Criterion=distance;", "/step2/", "Criterion=parsimony;", "/step3/", "quit;"]
        var from = script.startIndex
        for piece in order {
            let found = try XCTUnwrap(script.range(of: piece, range: from..<script.endIndex), "\(piece) is out of order in\n\(script)")
            from = found.upperBound
        }
        // a tool by itself is given what it always was
        let single = paup.script(dataMatrix: matrix, steps: [alone.options])
        XCTAssertFalse(single.contains("/step1/"))
        XCTAssertEqual(single.components(separatedBy: "Savetrees file=").count - 1, 1)

        // every tool of the session is in the run, the first before the others
        let check = AnalysisCheck(analysis: analysis)
        let positions = [first, second, third].map { tool in check.executionOrder.firstIndex { $0 === tool } }
        XCTAssertEqual(positions.compactMap { $0 }.count, 3)
        XCTAssertEqual(positions.compactMap { $0 }, positions.compactMap { $0 }.sorted())

        // a tool that goes on in a session uses the data of the session, and is in the loop the first tool is in
        let sessionReasons = { second.unresolvedReasons.filter { !$0.contains("locked") } }
        XCTAssertEqual(sessionReasons(), [])
        let own = try XCTUnwrap(Connection(to: second, from: data, type: .alignedData))
        analysis.arrows.append(own)
        // (the tool of an older document, with no task, is given no alignment of its own to check)
        XCTAssertEqual(sessionReasons(), [])
        analysis.arrows.removeAll { $0 === own }
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.embeddedNodes = [second]
        analysis.tools.append(loop)
        XCTAssertTrue(sessionReasons().contains { $0.contains("same loop") })
        loop.embeddedNodes = [first, second, third]
        XCTAssertEqual(sessionReasons(), [])
    }

    /// A search by the distance criterion is given to PAUP* as one command, and PAUP* makes it.
    func testASearchByDistanceIsMade() throws {
        let options = PaupOptions()
        options.criterion = PaupOptions.Criteria.distance.rawValue
        let command = options.methodsAssumptionsString()
        XCTAssertTrue(command.hasPrefix("dset distance="), command)
        XCTAssertTrue(command.hasSuffix(";"), command)
        XCTAssertEqual(command.filter { $0 == ";" }.count, 1, command)

        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: data, type: .alignedData)))
        search.alignedDataMatrices = data.alignedDataMatrices
        search.options.criterion = PaupOptions.Criteria.distance.rawValue
        let done = expectation(description: "PAUP* has searched")
        try search.runSession { succeeded in
            XCTAssertTrue(succeeded)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        XCTAssertFalse(search.trees.isEmpty)
    }

    /// The trees that are compared are known by where they came from: each run of a chain in a
    /// Tree Set is a source of its own (the points of a plot are colored by it), as is a tree
    /// of another tool. The burn-in of each run is left out.
    func testTheTreesThatAreComparedAreKnownByTheirRun() throws {
        let analysis = Analysis(name: "sources")
        keptAnalyses.append(analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let root = RootTool(frameOnCanvas: frame, analysis: analysis)
        let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, reader, root, compare]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        let forms = ["((A:1,B:1):1,C:1,(D:1,E:1):1);", "((A:1,C:1):1,B:1,(D:1,E:1):1);"]
        // two runs of ten trees: the first run on one tree, the second on the other
        let sampled = try (0..<20).map { try XCTUnwrap(TreeFileReader.trees(in: forms[$0 / 10]).first) }
        treeSet.replaceTrees(from: mcmc, with: sampled, runLengths: [10, 10])
        treeSet.burninFraction = 0.2
        reader.take(try TreeFileReader.trees(in: "((A:1,D:1):1,B:1,(C:1,E:1):1);"), from: nil)
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: treeSet, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))

        var entries = compare.entries().entries
        XCTAssertEqual(entries.count, 17, "eight trees of each run without its burn-in, and the tree that was read")
        XCTAssertEqual(entries.map { $0.source }, Array(repeating: "Tree Set, run 1", count: 8) + Array(repeating: "Tree Set, run 2", count: 8) + ["Read Tree"])
        XCTAssertEqual(entries[0].label, "Tree Set, run 1, tree 3", "the first two trees of the run are its burn-in")
        XCTAssertEqual(entries[8].label, "Tree Set, run 2, tree 3")
        XCTAssertEqual(entries[16].label, "Read Tree")
        XCTAssertTrue(entries[8].tree === sampled[12])
        let comparison = compare.compare()
        XCTAssertEqual(Array(Set(comparison.sources)).sorted(), ["Read Tree", "Tree Set, run 1", "Tree Set, run 2"])

        // the plot has a color for each of them
        let plot = TreeSpacePlotView()
        plot.space = TreeSpace(distances: comparison.distances)
        plot.sources = comparison.sources
        XCTAssertEqual(plot.distinctSources, ["Tree Set, run 1", "Tree Set, run 2", "Read Tree"])

        // only one run is passed on: the trees of the other are not compared
        treeSet.passedRun = 2
        entries = compare.entries().entries
        XCTAssertEqual(entries.map { $0.source }, Array(repeating: "Tree Set, run 2", count: 8) + ["Read Tree"])
        treeSet.passedRun = 0

        // a Tree Set of one run is one source, as it was
        treeSet.replaceTrees(from: mcmc, with: Array(sampled.prefix(10)), runLengths: [10])
        entries = compare.entries().entries
        XCTAssertEqual(entries.map { $0.source }, Array(repeating: "Tree Set", count: 8) + ["Read Tree"])
        XCTAssertEqual(entries[0].label, "Tree Set, tree 3")
        treeSet.replaceTrees(from: mcmc, with: sampled, runLengths: [10, 10])

        // through a Root Tool, the trees keep the run they came from
        analysis.arrows.removeAll { $0.to === compare && $0.from === treeSet }
        analysis.arrows.append(try XCTUnwrap(Connection(to: root, from: treeSet, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: root, type: .treedata)))
        root.method = .midpoint
        entries = compare.entries().entries
        XCTAssertEqual(entries.map { $0.source }, ["Read Tree"] + Array(repeating: "Root, run 1", count: 8) + Array(repeating: "Root, run 2", count: 8))
        XCTAssertEqual(entries[9].label, "Root, run 2, tree 3")
        XCTAssertTrue(entries.dropFirst().allSatisfy { $0.tree.isRooted })

        // a Tree Set with the trees of a chain and of a file: each by the tool it came from
        treeSet.connectTreeData(from: reader)
        let origins = treeSet.treesByOrigin
        XCTAssertEqual(origins.count, 17)
        XCTAssertEqual(origins.first?.origin, "MCMC, run 1")
        XCTAssertEqual(origins[8].origin, "MCMC, run 2")
        XCTAssertEqual(origins.last?.origin, "Read Tree")
    }

    // MARK: - Root Tool

    /// A tree is rooted at its midpoint: halfway between the two taxa that are farthest apart.
    func testATreeIsRootedAtItsMidpoint() throws {
        let tree = try XCTUnwrap(TreeFileReader.trees(in: "((A:1,B:1):1,C:1,D:5);").first)
        XCTAssertFalse(tree.isRooted)
        let rooted = tree.rootedAtMidpoint()
        XCTAssertTrue(rooted.isRooted)
        XCTAssertEqual(Set(rooted.taxonNames), ["A", "B", "C", "D"])
        // D is 7 from A and from B: the root is 3.5 from D, on the branch of D
        let sides = rooted.root.descendants
        let d = try XCTUnwrap(sides.first { $0.isLeaf })
        XCTAssertEqual(d.name, "D")
        XCTAssertEqual(d.branchLength, 3.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sides.first { !$0.isLeaf }).branchLength, 1.5, accuracy: 1e-12)
        func length(_ tree: Tree) -> Double { return tree.tSequence.filter { $0.ancestor != nil }.reduce(0) { $0 + $1.branchLength } }
        XCTAssertEqual(length(rooted), length(tree), accuracy: 1e-12)
        XCTAssertFalse(tree.isRooted, "the tree itself is left as it is")

        // a tree that has a root is rooted again
        let clock = try XCTUnwrap(TreeFileReader.trees(in: "((A:1,B:1):1,(C:4,D:1):1);").first)
        let again = clock.rootedAtMidpoint()
        XCTAssertTrue(again.isRooted)
        let c = try XCTUnwrap(again.root.descendants.first { $0.isLeaf })
        XCTAssertEqual(c.name, "C")
        XCTAssertEqual(c.branchLength, 3.5, accuracy: 1e-12)     // C is 7 from A and from B
        XCTAssertEqual(length(again), length(clock), accuracy: 1e-12)

        // without branch lengths every branch counts the same, and the tree is given none
        let bare = try XCTUnwrap(TreeFileReader.trees(in: "(((A,B),C),D,(E,F));").first)
        let middle = bare.rootedAtMidpoint()
        XCTAssertTrue(middle.isRooted)
        XCTAssertEqual(middle.taxonNames.count, 6)
        XCTAssertTrue(middle.tSequence.allSatisfy { $0.branchLength == 0 })
        // (A and B are five branches from E and F: the root is in the middle of the third)
        let groups = middle.root.descendants.map { Set($0.passDown().filter { $0.isLeaf }.map { $0.name }) }
        XCTAssertTrue(groups.contains(["A", "B", "C"]), "\(groups)")
    }

    /// The root of a tree is removed: its two branches become one.
    func testTheRootOfATreeIsRemoved() throws {
        let tree = try XCTUnwrap(TreeFileReader.trees(in: "((A:1,B:1):2,(C:1,D:1):3);").first)
        XCTAssertTrue(tree.isRooted)
        let unrooted = tree.unrooted()
        XCTAssertFalse(unrooted.isRooted)
        XCTAssertEqual(unrooted.root.descendants.count, 3)
        XCTAssertEqual(Set(unrooted.taxonNames), ["A", "B", "C", "D"])
        let inner = unrooted.tSequence.filter { !$0.isLeaf && $0.ancestor != nil }
        XCTAssertEqual(inner.map { $0.branchLength }, [5])
        XCTAssertEqual(unrooted.tSequence.filter { $0.ancestor != nil }.reduce(0) { $0 + $1.branchLength }, 9, accuracy: 1e-12)
        // a tree without a root is given back as it is
        XCTAssertTrue(unrooted.unrooted() === unrooted)
        // and rooted on an outgroup again, it is the tree it was
        let back = unrooted.rooted(onOutgroup: ["C", "D"])
        XCTAssertTrue(back.isRooted)
        XCTAssertEqual(Set(back.root.descendants.map { Set($0.passDown().filter { $0.isLeaf }.map { $0.name }) }), [["A", "B"], ["C", "D"]])
    }

    /// A Root Tool gives on the trees of the tool before it with another root: to a Model Tool
    /// and the other tools that ask for them, and to a Tree Set.
    func testARootToolRootsTheTreesItIsGiven() throws {
        let analysis = Analysis(name: "rooting")
        keptAnalyses.append(analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let root = RootTool(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, root, treeSet, model]
        XCTAssertEqual(root.descriptiveName, "Root Tool")
        XCTAssertNotNil(NSImage(named: root.name), "the tool has an icon")
        XCTAssertEqual(HelpTopics.ofTools[.root], "root-tool")
        XCTAssertEqual(root.unresolvedReasons, ["No tool with trees is connected to its inlet."])
        XCTAssertTrue(root.trees.isEmpty)

        reader.take(try TreeFileReader.trees(in: "((Human:1,Chimp:1):1,Gorilla:1,(Orangutan:1,Gibbon:5):1);"), from: nil)
        analysis.arrows.append(try XCTUnwrap(Connection(to: root, from: reader, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: root, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: root, type: .treedata)))
        XCTAssertTrue(root.unresolvedReasons.isEmpty)

        // on the outgroup: with no data, the first taxon
        XCTAssertEqual(root.method, .outgroup)
        XCTAssertEqual(root.outgroup, ["Human"])
        XCTAssertEqual(root.outgroupDescription, "Human (the first taxon)")
        var given = try XCTUnwrap(root.trees.first)
        XCTAssertTrue(given.isRooted)
        XCTAssertTrue(given.root.descendants.contains { $0.isLeaf && $0.name == "Human" })
        XCTAssertFalse(reader.trees[0].isRooted, "the trees of the tool before it are not changed")
        XCTAssertTrue(root.trees.first === given, "the trees are not made again while nothing has changed")
        XCTAssertEqual(treeSet.trees.count, 1)
        XCTAssertTrue(treeSet.trees[0].isRooted)
        XCTAssertEqual(model.inputTrees.count, 1)
        XCTAssertTrue(model.inputTrees[0].isRooted)
        XCTAssertEqual(analysis.upstreamOutgroup(of: treeSet), ["Human"], "the tools after it take its outgroup")

        // an outgroup chosen on the tool
        root.outgroupOverride = ["Orangutan", "Gibbon"]
        given = try XCTUnwrap(root.trees.first)
        XCTAssertEqual(Set(given.root.descendants.map { Set($0.passDown().filter { $0.isLeaf }.map { $0.name }) }),
                       [["Orangutan", "Gibbon"], ["Human", "Chimp", "Gorilla"]])
        XCTAssertEqual(root.outgroupDescription, "Orangutan, Gibbon (chosen here)")
        XCTAssertTrue(treeSet.trees[0] === given, "the Tree Set is given the trees anew")

        // at the midpoint: Gibbon is the taxon farthest from the others
        root.method = .midpoint
        given = try XCTUnwrap(root.trees.first)
        XCTAssertTrue(given.isRooted)
        let gibbon = try XCTUnwrap(given.root.descendants.first { $0.isLeaf })
        XCTAssertEqual(gibbon.name, "Gibbon")
        XCTAssertEqual(gibbon.branchLength, 4, accuracy: 1e-12)      // it is 8 from Human and from Chimp
        XCTAssertTrue(treeSet.trees[0] === given)
        XCTAssertTrue(model.inputTrees[0] === given)

        // the tool before it reads other trees
        reader.take(try TreeFileReader.trees(in: "((A:1,B:1):1,(C:1,D:1):1);\n((A:1,C:1):1,(B:1,D:1):1);"), from: nil)
        XCTAssertEqual(root.trees.count, 2)
        XCTAssertEqual(treeSet.trees.count, 2)
        XCTAssertEqual(treeSet.trees.first?.taxonNames.count, 4)

        // without a root
        root.method = .unroot
        XCTAssertTrue(reader.trees.allSatisfy { $0.isRooted })
        XCTAssertTrue(root.trees.allSatisfy { !$0.isRooted })
        XCTAssertTrue(treeSet.trees.allSatisfy { !$0.isRooted })
        XCTAssertNil(analysis.upstreamOutgroup(of: treeSet), "a tool that does not root on an outgroup has none to give")

        // the settings: a change is taken up at once, and Cancel puts it back
        let settings = RootToolSettingsController(tool: root)
        XCTAssertEqual(settings.methodPopUp.itemTitles, ["Root on the outgroup", "Root at the midpoint", "Remove the root"])
        XCTAssertEqual(settings.methodPopUp.selectedTag(), RootTool.Method.unroot.rawValue)
        XCTAssertFalse(settings.chooseOutgroupButton.isEnabled, "the outgroup is of no use to a tool that removes the root")
        settings.methodPopUp.selectItem(withTag: RootTool.Method.outgroup.rawValue)
        settings.changed(nil)
        XCTAssertEqual(root.method, .outgroup)
        XCTAssertTrue(settings.chooseOutgroupButton.isEnabled)
        XCTAssertTrue(settings.outgroupLabel.stringValue.hasPrefix("Outgroup: "), settings.outgroupLabel.stringValue)
        settings.restore()
        XCTAssertEqual(root.method, .unroot)

        // the tool is saved with its settings, and without the trees (they are those of the tool before it)
        root.method = .midpoint
        root.outgroupOverride = ["A"]
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let reopened = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        keptAnalyses.append(reopened)
        let read = try XCTUnwrap(reopened.tools.compactMap { $0 as? RootTool }.first)
        XCTAssertEqual(read.method, .midpoint)
        XCTAssertEqual(read.outgroupOverride, ["A"])
        XCTAssertEqual(read.trees.count, 2)
        XCTAssertTrue(read.trees.allSatisfy { $0.isRooted })

        // the arrow to the tool is removed: it has no trees to give
        analysis.arrows.removeAll { $0.to === root }
        XCTAssertTrue(root.trees.isEmpty)
    }

    /// The value a variable starts with, as it is typed in the editor of the variable.
    func testAStartingValueThatIsTyped() throws {
        typealias Typed = ModelVariableController.StartingValueText
        XCTAssertEqual(ModelVariableController.startingValue(typed: "  ", type: "RealPos"), Typed.none)
        XCTAssertEqual(ModelVariableController.startingValue(typed: " 0.9 ", type: "RealPos"), Typed.number(0.9, "0.9"))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "-2.5", type: "Real"), Typed.number(-2.5, "-2.5"))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "3", type: "Natural"), Typed.number(3, "3"))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "0", type: "RealPos"), Typed.faulty("The value has to be greater than 0."))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "1.5", type: "Probability"), Typed.faulty("The value has to be from 0 to 1."))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "2.5", type: "Natural"), Typed.faulty("The value has to be a whole number, 0 or greater."))
        XCTAssertEqual(ModelVariableController.startingValue(typed: "big", type: "Real"), Typed.faulty("\u{201C}big\u{201D} is not a number."))
    }

    /// The taxa of all the alignments together, written out one by one for a tree.
    func testTheTaxaOfAllTheAlignmentsAreWrittenOut() throws {
        func matrix(_ names: [String]) -> DataMatrix {
            let made = DataMatrix()
            made.taxonNames = names
            return made
        }
        let names = ModelRevGenerator.taxaOfAll([matrix(["Nganasan", "Mator"]), matrix(["Mator", "Kamas"]), matrix(["Nganasan"])])
        XCTAssertEqual(names, ["Nganasan", "Mator", "Kamas"])
        let text = ModelRevGenerator.taxaText(names)
        XCTAssertEqual(text, "v(taxon(\"Nganasan\"), taxon(\"Mator\"), taxon(\"Kamas\"))")
        XCTAssertEqual(ModelRevGenerator.taxaNamed(in: text), names, "read back as taxa named one by one")
    }

    /// A tree with a root age cannot start from a tree of another age: RevBayes finds no state to
    /// start from. It is said before the run.
    func testAStartingTreeWhoseAgeIsNotTheRootAgeIsSaid() throws {
        let (model, reader) = try modelAnalysis(withData: true, connected: false)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        func notes(tree: String, rootAge: String) throws -> [String] {
            reader.take(try TreeFileReader.trees(in: tree), from: nil)
            let imported = model.readRev("""
            data <- readDiscreteCharacterData("data/primates.nex")
            start <- readTrees("data/start.tre")[1]
            root_age ~ dnExponential(2.0)
            root_age.setValue(\(rootAge))
            psi ~ dnUniformTimeTree(rootAge=root_age, taxa=data.taxa())
            psi.setValue(start)
            Q <- fnJC(4)
            seq ~ dnPhyloCTMC(tree=psi, Q=Q, type="DNA")
            seq.clamp(data)
            """)
            XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
            let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
            XCTAssertTrue(script.text.contains("psi.setValue("), script.text)
            return script.startingTreeNotes
        }
        // every branch 0.1: the farthest tip is 0.4 from the root
        let uneven = "(Human:0.1,(Chimp:0.1,(Gorilla:0.1,(Orangutan:0.1,Gibbon:0.1):0.1):0.1):0.1);"
        XCTAssertEqual(ModelRevGenerator.height(of: try XCTUnwrap(try TreeFileReader.trees(in: uneven).first)) ?? 0, 0.4, accuracy: 1e-9)
        let said = try notes(tree: uneven, rootAge: "0.3")
        XCTAssertEqual(said.count, 1, "\(said)")
        XCTAssertTrue(said.first?.hasPrefix("The tree that psi starts from is 0.4 from its root to its farthest tip, and the root age of the model starts at 0.3.") ?? false, "\(said)")
        // the root age that the tree has: nothing to say
        XCTAssertEqual(try notes(tree: uneven, rootAge: "0.4"), [])
        XCTAssertEqual(try notes(tree: "(Human:0.3,(Chimp:0.2,(Gorilla:0.1,(Orangutan:0.05,Gibbon:0.05):0.05):0.1):0.1);", rootAge: "0.3"), [])
    }

    /// A model that takes its tree as rooted says so of a starting tree without a root; with a
    /// Root Tool before the Model Tool, the chain starts from the rooted tree.
    func testARootedModelIsStartedFromATreeTheRootToolRooted() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let entry = try XCTUnwrap(library.model(withID: "RJ_NonReversible"))
        let (model, reader) = try modelAnalysis(withData: true, connected: false)
        let analysis = model.analysis
        // a tree without a root, as neighbor joining makes it
        reader.take(try TreeFileReader.trees(in: "((Human:0.1,Chimp:0.1):0.1,Gorilla:0.2,(Orangutan:0.15,Gibbon:0.4):0.15);"), from: nil)
        let direct = try XCTUnwrap(Connection(to: model, from: reader, type: .treedata))
        analysis.arrows.append(direct)
        model.readRev(entry.text)
        let unrooted = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertEqual(unrooted.startingTreeNotes, ["The model takes tree as a rooted tree, and the tree it starts from has no root. Put a Root Tool before the Statistical Model Tool to root the tree."])

        // the same tree through a Root Tool
        let root = RootTool(frameOnCanvas: frame, analysis: analysis)
        root.method = .midpoint
        analysis.tools.append(root)
        analysis.arrows.removeAll { $0 === direct }
        analysis.arrows.append(try XCTUnwrap(Connection(to: root, from: reader, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: root, type: .treedata)))
        XCTAssertTrue(model.inputTrees[0].isRooted)
        let rooted = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertTrue(rooted.startingTreeNotes.isEmpty, "\(rooted.startingTreeNotes)")
        XCTAssertTrue(rooted.text.contains("tree.setValue(tree_1)"), rooted.text)
        _ = try build(model, named: "rj_rooted_by_tool")
    }

    /// A neighbor-joining tree comes with the branch lengths of neighbor joining (not those of
    /// parsimony, the criterion PAUP* starts with): a model can start its chain from them.
    func testANeighborJoiningTreeHasItsBranchLengths() throws {
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let joining = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, joining]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: data, type: .alignedData)))
        joining.alignedDataMatrices = data.alignedDataMatrices
        joining.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        let done = expectation(description: "PAUP* has made the tree")
        try joining.runSession { succeeded in
            XCTAssertTrue(succeeded)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        XCTAssertEqual(joining.trees.count, 1)
        let tree = try XCTUnwrap(joining.trees.first)
        let lengths = tree.tSequence.filter { $0 !== tree.root }.map { $0.branchLength }
        XCTAssertGreaterThan(lengths.count, 3)
        // (the lengths are distances, in changes for each site: far less than 1 a branch, where those of parsimony are whole numbers of changes)
        XCTAssertTrue(lengths.contains { $0 > 0 }, "\(lengths)")
        XCTAssertTrue(lengths.allSatisfy { $0 < 1 }, "\(lengths)")
        XCTAssertTrue(tree.newick.contains(":"), tree.newick)
    }

    /// PAUP* that stops at a command it does not know does not wait for one to be typed: the
    /// run ends, and says it failed. The tools before the one that failed have their trees.
    func testARunEndsWhenPaupStopsAtAnError() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        final class Unknown: PaupOptions {
            override func searchMethodString(treesInMemory: Bool, criterion: Int) -> String { return "NotACommandOfPaup;" }
        }
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let third = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, first, second, third]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: third, from: second, type: second.task == .assumptions ? .paupCriterion : .paupSession)))
        first.alignedDataMatrices = data.alignedDataMatrices
        second.options = Unknown()
        XCTAssertEqual(PaupOutputViewController.headlineText(for: first).text, PaupOutputViewController.nothingYet)

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the run has ended")
        var outcome: AnalysisRunner.Outcome?
        let started = Date()
        runner.start { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 30)
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        guard case .failed(let message)? = outcome else { return XCTFail("the run \(String(describing: outcome))") }
        XCTAssertFalse(first.isSearching)
        XCTAssertFalse(first.trees.isEmpty, "the first tool was done before PAUP* stopped")
        XCTAssertTrue(second.trees.isEmpty)
        // the run says which tool PAUP* stopped at, and what PAUP* said
        XCTAssertTrue(message.hasSuffix("PAUP* stopped at tool 2 of the 3 of the session: Command \"NotACommandOfPaup\" is unrecognized. If it is spelled correctly, look for problems in a previous command, such as an unintentional semicolon."), message)
        // each tool has its part of what PAUP* printed
        XCTAssertNil(first.paupProblem)
        XCTAssertTrue(first.paupOutput.contains("Heuristic search completed"))
        XCTAssertFalse(first.paupOutput.contains("NotACommandOfPaup"))
        XCTAssertFalse(first.paupOutput.contains("macgui step"))
        XCTAssertNotNil(second.paupProblem)
        XCTAssertTrue(PaupOutputViewController.headlineText(for: second).isProblem)
        XCTAssertTrue(PaupOutputViewController.headlineText(for: first).text.contains("Score of best tree(s) found = 10"))
        XCTAssertTrue(PaupOutputViewController.headlineText(for: first).text.contains("1 tree passed on"))
        XCTAssertEqual(third.paupOutput, "")
        XCTAssertTrue(third.wasNotReached)
        XCTAssertEqual(PaupOutputViewController.headlineText(for: third).text, PaupOutputViewController.notReached)
        // the page of the window
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
        window.tool = second
        _ = window.window
        PaupOutputViewController.add(to: window, tool: second)
        PaupOutputViewController.add(to: window, tool: second)
        let overview = try XCTUnwrap(window.contentVC?.tabViewItems.first { ($0.identifier as? String) == "Overview" }?.viewController as? NSTabViewController)
        // (what PAUP* printed is kept with the tool, and is not a page of the window)
        XCTAssertEqual(overview.tabViewItems.filter { $0.label == "Output" }.count, 0)
        XCTAssertEqual(overview.tabViewItems.filter { $0.label == "Data" }.count, 1)
        let page = PaupOutputViewController()
        page.tool = second
        _ = page.view
        page.refresh()
        XCTAssertTrue(page.headline.stringValue.hasPrefix("PAUP* stopped: Command \"NotACommandOfPaup\""))
        XCTAssertTrue(page.textView.string.contains("Error(#152)"))
        AnalysisCheck.clearResults(in: analysis)
        XCTAssertEqual(second.paupOutput, "")
        XCTAssertEqual(page.textView.string, "")
        XCTAssertEqual(page.headline.stringValue, PaupOutputViewController.nothingYet)
        window.close()
    }

    /// What a PAUP* Tool does is not always a search: it can make a tree to start from, or
    /// score the trees the tool before it left in memory.
    func testTheTasksOfAPaupToolThatAreNotASearch() throws {
        let options = PaupOptions()
        XCTAssertTrue(options.isSearch)
        XCTAssertEqual(PaupOptions.taskTitles.count, PaupOptions.SearchMethod.score.rawValue + 1)

        options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        XCTAssertEqual(options.searchMethodString(), "NJ BrLens=yes NegBrLen=setZero;")
        XCTAssertFalse(options.isSearch)
        XCTAssertFalse(options.needsTreesInMemory)
        XCTAssertEqual(options.taskSummary().last, "Command: NJ BrLens=yes NegBrLen=setZero;")

        options.searchMethod = PaupOptions.SearchMethod.stepwiseAddition.rawValue
        XCTAssertEqual(options.searchMethodString(), "Hsearch Start=stepwise AddSeq=simple Hold=1 Swap=none NReps=1;")

        options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        XCTAssertTrue(options.needsTreesInMemory)
        XCTAssertEqual(options.searchMethodString(), "Pscores all;")
        options.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual(options.searchMethodString(), "Lscores all;")
        options.criterion = PaupOptions.Criteria.distance.rawValue
        XCTAssertEqual(options.searchMethodString(), "Dscores all;")

        // the choice is kept with the document
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: options)) as? PaupOptions)
        XCTAssertEqual(read.searchMethod, PaupOptions.SearchMethod.score.rawValue)

        // a tool that scores the trees in memory has to go on from another
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, first, second]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        first.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        let reasons = { (tool: Parsimony) in tool.unresolvedReasons.filter { !$0.contains("locked") } }
        XCTAssertTrue(reasons(first).contains { $0.contains("and there are none") })
        first.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        second.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertEqual(reasons(first), [])
        XCTAssertEqual(reasons(second), [])

        // the window: the menu lists the tasks, and only a search has options to edit
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
        window.tool = first
        _ = window.window
        var controllers: [NSViewController] = []
        func gather(_ controller: NSViewController?) {
            guard let controller = controller else { return }
            _ = controller.view
            controllers.append(controller)
            controller.children.forEach(gather)
            (controller as? NSTabViewController)?.tabViewItems.forEach { gather($0.viewController) }
        }
        gather(window.contentViewController)
        let overview = try XCTUnwrap(controllers.compactMap { $0 as? PaupOverviewViewController }
            .first { $0.searchMethodPopup != nil && $0.searchMethodPopup !== $0.criterionPopup })
        XCTAssertEqual(overview.searchMethodPopup.itemTitles, PaupOptions.taskTitles)
        overview.options = first.options
        let button = try XCTUnwrap(overview.editOptionsButton)
        XCTAssertEqual(overview.type, PaupTablessViewItems.PaupSearch.rawValue)
        overview.showWhetherThereAreOptions()
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(overview.searchSummaryType(), .task)
        first.options.searchMethod = PaupOptions.SearchMethod.heuristic.rawValue
        overview.showWhetherThereAreOptions()
        XCTAssertTrue(button.isEnabled)
        XCTAssertEqual(overview.searchSummaryType(), .heuristicSearch)
        window.close()
    }

    /// A session of three tools: a neighbor-joining tree, its likelihood, and a search by
    /// parsimony. Each tool has its trees.
    func testASessionOfATreeItsScoreAndASearch() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tree = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let score = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let stepwise = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, score, stepwise, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: tree, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: tree, type: tree.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: stepwise, from: score, type: score.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: stepwise, type: stepwise.task == .assumptions ? .paupCriterion : .paupSession)))
        tree.alignedDataMatrices = data.alignedDataMatrices
        tree.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        score.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        score.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        stepwise.options.searchMethod = PaupOptions.SearchMethod.stepwiseAddition.rawValue

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 120)
        XCTAssertEqual(tree.trees.count, 1)
        XCTAssertEqual(score.trees.count, 1, "the tree that was scored is passed on")
        XCTAssertEqual(stepwise.trees.count, 1)
        XCTAssertFalse(search.trees.isEmpty)
    }

    /// The settings of a search that are typed take a word or a number, and nothing else: what
    /// PAUP* would not read is refused when the field is left, and is not given to PAUP*.
    func testTheTypedSettingsOfASearchAreChecked() throws {
        func checked(_ text: String?, _ key: String) throws -> (value: String, problem: String?) {
            return try XCTUnwrap(PaupOptions.checked(text, forKey: key), key)
        }
        // a word, as PAUP* spells it, or a number
        XCTAssertEqual(try checked(" No ", "hsKeep").value, "no")
        XCTAssertNil(try checked("NO", "hsKeep").problem)
        XCTAssertEqual(try checked("no", "hsRearrLimit").value, "none")
        XCTAssertEqual(try checked("Infinity", "hsReconLimit").value, "infinity")
        XCTAssertEqual(try checked("ALL", "hsNBest").value, "all")
        XCTAssertEqual(try checked(" 007 ", "hsNreps").value, "7")
        XCTAssertEqual(try checked("1e3", "hsKeep").value, "1e3")
        XCTAssertEqual(try checked("12.", "bbUpBound").value, "12")
        XCTAssertEqual(try checked(".25", "dsPinvar").value, ".25")
        XCTAssertNil(try checked("0", "hsNChuck").problem)
        XCTAssertNil(try checked("0", "dsPinvar").problem)
        // what is refused
        let refused: [(String?, String)] = [
            (nil, "hsNreps"), ("", "hsNreps"), ("abc", "hsNreps"), ("0", "hsNreps"), ("-1", "hsNreps"), ("1.5", "hsNreps"), ("1e3", "hsNreps"),
            ("99999999999999999999", "hsNreps"), ("no", "hsNreps"), ("10; quit", "hsNreps"),
            ("", "hsKeep"), ("-1", "hsKeep"), ("yes", "hsKeep"), ("0x10", "hsKeep"), ("nan", "hsKeep"), ("inf", "hsKeep"),
            ("0", "hsRearrLimit"), ("0", "hsReconLimit"), ("0", "hsNBest"), ("0", "hsHold"), ("-1", "hsNChuck"), ("no", "hsNChuck"),
            ("-0.5", "hsChuckScore"), ("", "bbUpBound"), ("no", "bbUpBound"), ("abc", "exKeep"), ("1,5", "bbKeep"),
            ("1", "dsPinvar"), ("1.5", "dsPinvar"), ("-0.1", "dsPinvar"), ("", "dsPinvar"), ("abc", "dsPinvar"),
        ]
        for (text, key) in refused { XCTAssertNotNil(try checked(text, key).problem, "\(text ?? "nil") for \(key)") }
        XCTAssertEqual(try checked("0", "hsNreps").problem, "Enter a whole number that is 1 or more.")
        XCTAssertEqual(try checked("x", "hsKeep").problem, "Enter no, or a number that is 0 or more.")
        XCTAssertEqual(try checked("x", "hsNBest").problem, "Enter all, or a whole number that is 1 or more.")
        XCTAssertEqual(try checked("2", "dsPinvar").problem, "Enter none, or a number from 0 to less than 1.")
        XCTAssertNil(PaupOptions.checked("abc", forKey: "hsSwap"), "not a setting that is typed")
        // every rule starts from a value that it takes
        for (key, rule) in PaupOptions.typedRules { XCTAssertNil(try checked(rule.factory, key).problem, key) }
        let fresh = PaupOptions()
        for (key, rule) in PaupOptions.typedRules { XCTAssertEqual(fresh.value(forKey: key) as? String, rule.factory, key) }

        // the fields of the window check what is typed when they are left: each is bound through
        // the options of its page, and asks for the check at once
        let searches = try XCTUnwrap(NSStoryboard(name: "PaupSearch", bundle: nil).instantiateInitialController() as? NSTabViewController)
        let page = try XCTUnwrap(searches.tabViewItems.compactMap { $0.viewController as? PaupSearchOptionsViewController }.first)
        page.options = PaupOptions()
        var typed: AnyObject? = "abc" as NSString
        XCTAssertThrowsError(try page.validateValue(&typed, forKeyPath: "self.options.hsNreps")) { error in
            XCTAssertEqual((error as NSError).localizedDescription, "Enter a whole number that is 1 or more.")
        }
        typed = nil
        XCTAssertThrowsError(try page.validateValue(&typed, forKeyPath: "self.options.hsNreps"), "an empty field")
        typed = " 25 " as NSString
        XCTAssertNoThrow(try page.validateValue(&typed, forKeyPath: "self.options.hsNreps"))
        XCTAssertEqual(typed as? String, "25", "what is typed is tidied")
        func bound(in view: NSView) -> [(key: String, validates: Bool)] {
            var found: [(key: String, validates: Bool)] = []
            if let info = view.infoForBinding(.value), let path = info[.observedKeyPath] as? String, path.hasPrefix("self.options.") {
                let options = info[.options] as? [NSBindingOption: Any]
                found.append((String(path.dropFirst("self.options.".count)), (options?[.validatesImmediately] as? Bool) ?? false))
            }
            return found + view.subviews.flatMap { bound(in: $0) }
        }
        var seen: Set<String> = []
        for item in searches.tabViewItems {
            for field in bound(in: try XCTUnwrap(item.viewController?.view)) where PaupOptions.typedRules[field.key] != nil {
                XCTAssertTrue(field.validates, field.key)
                XCTAssertTrue(seen.insert(field.key).inserted, "\(field.key) is bound once")
            }
        }
        XCTAssertEqual(seen, Set(PaupOptions.typedRules.keys).subtracting(["dsPinvar"]))

        // what a document saved before the check holds is not given to PAUP*: PAUP* is told
        // the value it starts with
        let old = PaupOptions()
        old.hsNreps = "abc"
        old.hsKeep = ""
        old.hsHold = "2; quit"
        old.hsStartFromMemory = false
        let search = old.searchMethodString()
        XCTAssertTrue(search.contains(" NReps=10 ") && search.contains(" Keep=no ") && search.hasSuffix(" Hold=1;"), search)
        old.dsPinvar = "1.5"
        XCTAssertFalse(old.dsetString(part: .all).contains("pInvar"), old.dsetString(part: .all))
        old.dsPinvar = "0.2"
        XCTAssertTrue(old.dsetString(part: .all).contains(" pInvar=0.2 "), old.dsetString(part: .all))
    }

    /// The shape of the gamma distribution of the distances, and the costs of the step matrix,
    /// are checked when their fields are left: the shape is a number above 0, a cost a number
    /// that is 0 or more, and the cost of no change 0.
    func testTheShapeAndTheCostsOfTheCriterionAreChecked() throws {
        let options = PaupOptions()
        func refused(_ value: AnyObject?, _ key: String, on object: NSObject) -> String? {
            var typed = value
            do { try object.validateValue(&typed, forKey: key); return nil } catch { return (error as NSError).localizedDescription }
        }
        for text in ["abc", "", "0", "-1", "0x10", "nan", "inf", "1,5", "1e-60"] {
            XCTAssertEqual(refused(text as NSString, "dsShape", on: options), "Enter a number above 0.", text)
        }
        XCTAssertEqual(refused(nil, "dsShape", on: options), "Enter a number above 0.", "an empty field")
        var shape: AnyObject? = " 0.75 " as NSString
        XCTAssertNoThrow(try options.validateValue(&shape, forKey: "dsShape"))
        XCTAssertEqual((shape as? NSNumber)?.floatValue, 0.75)
        options.setValue(shape, forKey: "dsShape")
        XCTAssertEqual(options.dsShape, 0.75)

        let matrix = options.psStepMatrixVal
        for text in ["abc", "", "-1", "1,5", "nan"] {
            XCTAssertEqual(refused(text as NSString, "ac", on: matrix), "Enter a number that is 0 or more.", text)
        }
        XCTAssertEqual(refused(nil, "tg", on: matrix), "Enter a number that is 0 or more.")
        XCTAssertEqual(refused("1" as NSString, "aa", on: matrix), "The value must be equal to 0.0")
        XCTAssertEqual(refused("abc" as NSString, "gg", on: matrix), "The value must be equal to 0.0")
        XCTAssertNil(refused("0" as NSString, "cc", on: matrix))
        XCTAssertNil(refused("0.0" as NSString, "tt", on: matrix))
        var cost: AnyObject? = "2.5" as NSString
        XCTAssertNoThrow(try matrix.validateValue(&cost, forKey: "ga"))
        XCTAssertEqual((cost as? NSNumber)?.doubleValue, 2.5)
        // through the page of the window, as the fields are bound
        let page = PaupParsimonyOptionsViewController()
        page.options = options
        var typed: AnyObject? = "x" as NSString
        XCTAssertThrowsError(try page.validateValue(&typed, forKeyPath: "self.options.psStepMatrixVal.ct")) { error in
            XCTAssertEqual((error as NSError).localizedDescription, "Enter a number that is 0 or more.")
        }
        typed = "3" as NSString
        XCTAssertNoThrow(try page.validateValue(&typed, forKeyPath: "self.options.psStepMatrixVal.ct"))
        XCTAssertEqual((typed as? NSNumber)?.doubleValue, 3)
        let distancePage = PaupDistanceOptionsViewController()
        distancePage.options = options
        typed = "abc" as NSString
        XCTAssertThrowsError(try distancePage.validateValue(&typed, forKeyPath: "self.options.dsShape"))
        // every cost of the window asks for the check
        let text = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("macgui/XIbs and Storyboards/PaupCriterion.storyboard"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let costs = lines.indices.filter { lines[$0].contains("keyPath=\"self.options.psStepMatrixVal.") }
        XCTAssertEqual(costs.count, 16)
        for index in costs { XCTAssertTrue(lines[index + 2].contains("NSValidatesImmediately"), lines[index]) }
    }

    /// PAUP* stops at some settings together. They are not sent, or the run says why before it starts.
    func testSettingsPaupWouldStopAtAreNotSent() throws {
        // rates of a gamma distribution, and the transitions alone: only with the distances that take them
        let options = PaupOptions()
        options.dsRates = PaupOptions.DSRates.gamma.rawValue
        options.dsSubst = PaupOptions.DSSubst.ti.rawValue
        for distance in [PaupOptions.DSDistance.P, .abs, .total, .mean, .logDet] {
            options.dsDistance = distance.rawValue
            XCTAssertFalse(options.distanceAllowsGamma, "\(distance)")
            XCTAssertTrue(options.dsetString(part: .measure).contains("rates=equal"), options.dsetString(part: .measure))
            XCTAssertFalse(options.dsetString(part: .measure).contains("shape="), options.dsetString(part: .measure))
        }
        for distance in [PaupOptions.DSDistance.total, .mean, .TajNei, .logDet] {
            options.dsDistance = distance.rawValue
            XCTAssertFalse(options.distanceSeparatesSubstitutions, "\(distance)")
            XCTAssertTrue(options.dsetString(part: .measure).contains("subst=all"), options.dsetString(part: .measure))
        }
        for distance in [PaupOptions.DSDistance.JC, .F81, .K2P, .F84, .HKY85, .K3P, .TamNei, .GTR] {
            options.dsDistance = distance.rawValue
            XCTAssertTrue(options.dsetString(part: .measure).contains("rates=gamma shape="), "\(distance)")
            XCTAssertTrue(options.dsetString(part: .measure).contains("subst=ti"), "\(distance)")
        }
        options.dsDistance = PaupOptions.DSDistance.P.rawValue
        XCTAssertTrue(options.dsetString(part: .measure).contains("subst=ti"), "P distances can count the transitions")
        options.dsDistance = PaupOptions.DSDistance.TajNei.rawValue
        XCTAssertTrue(options.dsetString(part: .measure).contains("rates=gamma"))

        // ratios of transitions to transversions: PAUP* saves them, and makes no tree by them
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        analysis.tools = [distances, joining]
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        distances.options.dsDistance = PaupOptions.DSDistance.K2P.rawValue
        XCTAssertNil(joining.ratioProblem)
        distances.options.dsSubst = PaupOptions.DSSubst.tratio.rawValue
        XCTAssertTrue(distances.options.distancesAreRatios)
        XCTAssertNil(distances.ratioProblem, "a Distance Matrix tool by itself shows the ratios")
        XCTAssertTrue(try XCTUnwrap(joining.ratioProblem).contains("Choose another setting for Substitutions in the Distance Matrix tool."))
        XCTAssertTrue(joining.unresolvedReasons.contains { $0.contains("ratios of transitions to transversions") }, "\(joining.unresolvedReasons)")
        distances.options.dsDistance = PaupOptions.DSDistance.logDet.rawValue
        XCTAssertNil(joining.ratioProblem, "with a distance that has no ratios PAUP* is told all substitutions")

        // the likelihood model: a partition that is taken away is none; empty rate classes are not sent
        let first = PaupOptions(), second = PaupOptions()
        first.criterion = PaupOptions.Criteria.likelihood.rawValue
        second.criterion = PaupOptions.Criteria.likelihood.rawValue
        first.setLikelihood("mpartition", to: "genes")
        XCTAssertTrue(first.lsetString().contains("mpartition=genes"), first.lsetString())
        XCTAssertEqual(second.lsetString(after: [first]), "lset mpartition=none;")
        XCTAssertEqual(second.lsetString(), "")
        first.setLikelihood("mpartition", to: "")
        first.setLikelihood("genRclass", to: "ab")
        XCTAssertTrue(first.lsetString().contains("genRclass=(ab)"), first.lsetString())
        // a tool after it that has no rate classes takes them away again, with the word PAUP* has for none
        XCTAssertTrue(second.lsetString(after: [first]).contains("genRclass=fullrev"), second.lsetString(after: [first]))
        XCTAssertFalse(second.lsetString().contains("genRclass"), "a tool by itself says nothing of them")
        first.setLikelihood("genRclass", to: "  ")
        XCTAssertFalse(first.lsetString().contains("genRclass=("), first.lsetString())

        // site-specific rates need the name of their partition
        let rates = PaupOptions()
        rates.criterion = PaupOptions.Criteria.likelihood.rawValue
        rates.setLikelihood("rates", to: "siteSpec")
        rates.setLikelihood("siteRates", to: "partition")
        XCTAssertEqual(rates.likelihoodProblems(), ["Site-specific rates from: type the name of the character partition, as it is defined in the data file."])
        rates.setLikelihoodTyped("siteRates", to: "codons")
        XCTAssertEqual(rates.likelihoodProblems(), [])
        XCTAssertTrue(rates.lsetString().contains("siteRates=partition:codons"), rates.lsetString())
        rates.setLikelihood("siteRates", to: "none")
        rates.setLikelihoodTyped("siteRates", to: "")
        XCTAssertEqual(rates.likelihoodProblems(), [])
    }

    /// The settings of the distance criterion are kept with the document, the menu that
    /// collapses branches says what PAUP* is told, and Reset leaves the task of a tool.
    func testTheDistanceSettingsAreKeptAndResetLeavesTheTask() throws {
        let options = PaupOptions()
        options.dsObjective = PaupOptions.DSObjective.me.rawValue
        options.dsEstFreq = PaupOptions.DSEstFreq.constant.rawValue
        options.dsDCollapse = PaupOptions.DSDCollapse.yes.rawValue
        let data = try NSKeyedArchiver.archivedData(withRootObject: options, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? PaupOptions)
        XCTAssertEqual(read.dsObjective, PaupOptions.DSObjective.me.rawValue)
        XCTAssertEqual(read.dsEstFreq, PaupOptions.DSEstFreq.constant.rawValue)
        XCTAssertEqual(read.dsDCollapse, PaupOptions.DSDCollapse.yes.rawValue)
        XCTAssertTrue(read.dsetString(part: .all).contains("objective=me"), read.dsetString(part: .all))
        XCTAssertTrue(read.dsetString(part: .all).contains("dCollapse=yes"), read.dsetString(part: .all))

        // the menu: its items are in the order of the values, so that "yes" tells PAUP* yes
        let text = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("macgui/XIbs and Storyboards/PaupCriterion.storyboard"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let binding = try XCTUnwrap(lines.firstIndex { $0.contains("keyPath=\"self.options.dsDCollapse\"") })
        let items = lines[(binding - 12)..<binding].filter { $0.contains("<menuItem ") }
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[PaupOptions.DSDCollapse.no.rawValue].contains("title=\"no\""), items.joined())
        XCTAssertTrue(items[PaupOptions.DSDCollapse.yes.rawValue].contains("title=\"yes\""), items.joined())

        // Reset: the settings go back, the task stays
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        XCTAssertEqual(joining.options.searchMethod, PaupOptions.SearchMethod.neighborJoining.rawValue)
        joining.options.hsNreps = "25"
        joining.resetSearchSettings()
        XCTAssertEqual(joining.options.searchMethod, PaupOptions.SearchMethod.neighborJoining.rawValue)
        XCTAssertEqual(joining.options.hsNreps, PaupOptions().hsNreps)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        search.options.searchMethod = PaupOptions.SearchMethod.exhaustive.rawValue
        search.resetSearchSettings()
        XCTAssertEqual(search.options.searchMethod, PaupOptions.SearchMethod.heuristic.rawValue)
    }

    /// A step matrix of parsimony is given to PAUP* in the commands of the session, for DNA
    /// or RNA data only; the menu of the window cannot be changed while the data is neither.
    func testAStepMatrixIsUsedWithDNAOrRNAData() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, first, second]
        XCTAssertFalse(first.dataHasFourBases, "no data is connected yet")
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertTrue(first.dataHasFourBases, "the data of the tool before it, before it is passed on")
        first.alignedDataMatrices = data.alignedDataMatrices
        let matrix = try XCTUnwrap(first.alignedDataMatrices.first)
        XCTAssertEqual(matrix.dataType, .DNA)
        XCTAssertTrue(first.dataHasFourBases)
        XCTAssertTrue(second.dataHasFourBases, "a tool that goes on in the session works on the same data")
        func script() -> String { return RunPaup().script(dataMatrix: matrix, steps: first.session.map { $0.step }) }
        func lines() -> [String] { return script().components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) } }

        // without a step matrix PAUP* is told nothing of one
        XCTAssertFalse(script().contains("usertype"), script())
        XCTAssertFalse(script().contains("ctype"), script())
        XCTAssertFalse(script().contains("begin assumptions"), script())

        // with one: its costs, by the rows, and every character is changed by them; before the search
        first.options.psStepMatrix = PaupOptions.PSStepMatrix.yes.rawValue
        let costs = first.options.psStepMatrixVal
        (costs.ac, costs.ca, costs.gt, costs.tg) = (2, 2, 2, 2)
        (costs.ag, costs.ga, costs.ct, costs.tc) = (1, 1, 1, 1)
        (costs.at, costs.ta, costs.cg, costs.gc) = (2.5, 2.5, 2.5, 2.5)
        let command = "usertype macgui stepmatrix=4 a c g t 0 2 1 2.5 2 0 2.5 1 1 2.5 0 2 2.5 1 2 0; ctype macgui:all;"
        XCTAssertEqual(first.options.stepMatrixString(), command)
        let withMatrix = lines()
        let given = try XCTUnwrap(withMatrix.firstIndex(of: command), script())
        XCTAssertLessThan(try XCTUnwrap(withMatrix.firstIndex { $0.hasPrefix("execute ") }), given)
        XCTAssertLessThan(given, try XCTUnwrap(withMatrix.firstIndex { $0.hasPrefix("Hsearch") }))
        XCTAssertTrue(script().hasSuffix("quit;\nend;"), "nothing comes after the commands")
        // the second tool sets parsimony without one: the costs are one step again
        XCTAssertEqual(withMatrix.filter { $0 == PaupOptions.noStepMatrixString }.count, 1, script())
        XCTAssertLessThan(given, try XCTUnwrap(withMatrix.firstIndex(of: PaupOptions.noStepMatrixString)))
        // a cost that is not 0 or more, of an older document, is given as 0; so is that of no change
        costs.ac = -4
        costs.aa = 3
        XCTAssertTrue(first.options.stepMatrixString().contains(" a c g t 0 0 1 2.5 2 0 "), first.options.stepMatrixString())
        costs.ac = 2
        costs.aa = 0
        // by likelihood the matrix is not asked for
        first.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertFalse(first.options.asksForStepMatrix)
        XCTAssertFalse(script().contains("usertype"), script())
        first.options.criterion = PaupOptions.Criteria.parsimony.rawValue

        // RNA data: the fourth base is u, which is what PAUP* knows it by
        matrix.dataType = .RNA
        XCTAssertTrue(first.dataHasFourBases)
        XCTAssertTrue(first.dataIsRNA)
        XCTAssertTrue(lines().contains("usertype macgui stepmatrix=4 a c g u 0 2 1 2.5 2 0 2.5 1 1 2.5 0 2 2.5 1 2 0; ctype macgui:all;"), script())
        XCTAssertFalse(script().contains("a c g t"), script())
        matrix.dataType = .DNA
        XCTAssertFalse(first.dataIsRNA)

        // data that is neither: PAUP* is not given the matrix
        matrix.dataType = .Protein
        XCTAssertFalse(first.dataHasFourBases)
        XCTAssertFalse(script().contains("usertype"), script())
        XCTAssertFalse(script().contains("ctype"), script())
        matrix.dataType = .DNA

        // the page of the window: the menu, its label and the costs follow the data
        let pages = try XCTUnwrap(NSStoryboard(name: "PaupCriterion", bundle: nil).instantiateInitialController() as? NSTabViewController)
        let page = try XCTUnwrap(pages.tabViewItems.compactMap { $0.viewController as? PaupParsimonyOptionsViewController }.first)
        page.options = first.options
        _ = page.view
        let popUp = try XCTUnwrap(page.stepMatrixPopUp)
        let label = try XCTUnwrap(page.stepMatrixLabel)
        XCTAssertEqual(label.stringValue, "Allow for step matrix:")
        page.showWhetherAStepMatrixCanBeUsed(hasBases: true, isRNA: false)
        XCTAssertTrue(popUp.isEnabled)
        XCTAssertFalse(page.StepMatrixGrid.isHidden)
        XCTAssertEqual(page.fourthBaseLabels.map { $0.stringValue }, ["T", "T"])
        page.showWhetherAStepMatrixCanBeUsed(hasBases: true, isRNA: true)
        XCTAssertEqual(page.fourthBaseLabels.map { $0.stringValue }, ["U", "U"])
        XCTAssertTrue(popUp.isEnabled)
        page.showWhetherAStepMatrixCanBeUsed(hasBases: false, isRNA: false)
        XCTAssertFalse(popUp.isEnabled)
        XCTAssertTrue(page.StepMatrixGrid.isHidden)
        XCTAssertEqual(label.stringValue, "Step matrix (DNA or RNA data only):")
        page.showWhetherAStepMatrixCanBeUsed(hasBases: true, isRNA: false)
        XCTAssertTrue(popUp.isEnabled)
        XCTAssertEqual(label.stringValue, "Allow for step matrix:")
        XCTAssertFalse(page.StepMatrixGrid.isHidden)
    }

    /// Neighbor joining makes a tree without a root. PAUP* writes it with two branches at its
    /// base, and the tool keeps it with three, so that it is not given on as a rooted tree.
    func testTheTreeOfNeighborJoiningIsKeptWithoutARoot() throws {
        let written = try TreeFileReader.trees(in: "#NEXUS\nbegin trees;\ntree nj = [&U] (A:0.1,(B:0.02,(C:0.02,(D:0.03,E:0.14):0.23):0.06):0.03);\nend;\n")
        XCTAssertEqual(written.count, 1)
        XCTAssertTrue(written[0].isRooted, "two branches at the base")

        let joining = PaupOptions()
        joining.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        let kept = PaupStep(options: joining).kept(written)
        XCTAssertEqual(kept.count, 1)
        XCTAssertFalse(kept[0].isRooted)
        XCTAssertEqual(Set(kept[0].taxonNames), ["A", "B", "C", "D", "E"])
        XCTAssertTrue(RunPaup.treesFile(kept).contains("[&U]"))
        // the branch to the first taxon is as long as the two at the base were together
        let a = try XCTUnwrap(kept[0].tSequence.first { $0.isLeaf && $0.name == "A" })
        XCTAssertEqual(a.branchLength, 0.13, accuracy: 1e-12)
        XCTAssertEqual(kept[0].tSequence.filter { $0.ancestor != nil }.reduce(0) { $0 + $1.branchLength }, 0.63, accuracy: 1e-12)

        // the trees of another task are kept as PAUP* wrote them
        let search = PaupStep(options: PaupOptions()).kept(written)
        XCTAssertTrue(search[0] === written[0])
    }

    /// A heuristic search that has trees to start from starts from them: those of the tool
    /// before it in the session, or those a tree tool gives it.
    func testASearchStartsFromTheTreesInMemory() throws {
        let options = PaupOptions()
        XCTAssertTrue(options.searchMethodString().contains(" Start=stepwise NReps=10 "))
        XCTAssertTrue(options.searchMethodString(treesInMemory: true).hasSuffix(" Start=current;"))
        options.hsStartFromMemory = false
        XCTAssertTrue(options.searchMethodString(treesInMemory: true).contains(" Start=stepwise NReps=10 "))
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: options)) as? PaupOptions)
        XCTAssertFalse(read.hsStartFromMemory)
        options.revertSearchToFactorySettings()
        XCTAssertTrue(options.hsStartFromMemory)

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let readTree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, readTree, first, second]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        readTree.trees = [try Tree(newickString: "((Human,Chimp),Gorilla,(Orangutan,Gibbon));")]
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        first.alignedDataMatrices = data.alignedDataMatrices
        let matrix = try XCTUnwrap(first.alignedDataMatrices.first)
        func script() -> String {
            return RunPaup().script(dataMatrix: matrix, steps: first.session.map { PaupStep(options: $0.options, givenTrees: $0.givenTrees) })
        }
        func searches(_ text: String) -> [String] {
            return text.components(separatedBy: "\n").filter { $0.contains("Hsearch") }
        }

        // the first tool has nothing to start from; the second has the trees of the first
        XCTAssertFalse(first.hasTreesInMemory)
        XCTAssertTrue(second.hasTreesInMemory)
        XCTAssertFalse(script().contains("GetTrees"))
        XCTAssertTrue(searches(script())[0].contains("Start=stepwise"))
        XCTAssertTrue(searches(script())[1].contains("Start=current"))
        // PAUP* does not start a search from rooted trees: the trees in memory lose their roots
        // before the search of the second tool; the first tool holds none
        let lines = script().components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines.filter { $0 == "DerootTrees;" }.count, 1, script())
        let deroot = try XCTUnwrap(lines.firstIndex(of: "DerootTrees;"))
        XCTAssertTrue(lines[deroot + 1].hasPrefix("Hsearch") && lines[deroot + 1].contains("Start=current"), script())
        // The settings of how starting trees are made are not used by the second tool: they are
        // not sent, not listed, and cannot be changed on the page of the search.
        XCTAssertFalse(first.searchStartsFromMemory)
        XCTAssertTrue(second.searchStartsFromMemory)
        XCTAssertFalse(searches(script())[1].contains("NReps="))
        let listed = second.options.holisticSearchSummary(startsFromMemory: true)
        XCTAssertEqual(listed.last, "Start: the trees in memory")
        XCTAssertFalse(listed.contains { $0.hasPrefix("NReps") || $0.hasPrefix("Randomize") || $0.hasPrefix("AddSeq") || $0.hasPrefix("Hold") })
        XCTAssertTrue(second.options.holisticSearchSummary().contains { $0.hasPrefix("NReps") })
        let searchPages = try XCTUnwrap(NSStoryboard(name: "PaupSearch", bundle: nil).instantiateInitialController() as? NSTabViewController)
        let heuristicPage = try XCTUnwrap(searchPages.tabViewItems.compactMap { $0.viewController as? PaupSearchOptionsViewController }.first { page in
            page.options = second.options
            _ = page.view
            return page.controlsOfStartingTrees.count == 4
        })
        XCTAssertTrue(heuristicPage.controlsOfStartingTrees.allSatisfy { $0.isEnabled })
        heuristicPage.enableSettingsOfStartingTrees(false)
        XCTAssertTrue(heuristicPage.controlsOfStartingTrees.allSatisfy { !$0.isEnabled && ($0.toolTip ?? "").hasPrefix("Not used") })
        heuristicPage.enableSettingsOfStartingTrees(true)
        XCTAssertTrue(heuristicPage.controlsOfStartingTrees.allSatisfy { $0.isEnabled && !($0.toolTip ?? "").hasPrefix("Not used") })
        second.options.hsStartFromMemory = false
        XCTAssertFalse(second.searchStartsFromMemory)
        XCTAssertTrue(searches(script())[1].contains("Start=stepwise"))

        // a tree tool gives the first tool a tree: PAUP* reads it after the data, and the search starts from it
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: readTree, type: .treedata)))
        XCTAssertTrue(first.hasTreesInMemory)
        XCTAssertEqual(first.givenTrees.count, 1)
        XCTAssertTrue(readTree.trees.count == 1 && first.trees.isEmpty, "the tree is still that of the Read Tree tool")
        let given = script()
        let execute = try XCTUnwrap(given.range(of: "execute "))
        let getTrees = try XCTUnwrap(given.range(of: "GetTrees file="))
        let search = try XCTUnwrap(given.range(of: "Hsearch"))
        XCTAssertTrue(execute.lowerBound < getTrees.lowerBound && getTrees.lowerBound < search.lowerBound)
        XCTAssertTrue(given.contains(" Mode=3;"))
        XCTAssertTrue(searches(given)[0].contains("Start=current"))
        let treesFile = RunPaup.treesFile(first.givenTrees)
        XCTAssertTrue(treesFile.hasPrefix("#NEXUS\nbegin trees;\n    tree given_1 = [&U] ("), treesFile)
        XCTAssertTrue(treesFile.hasSuffix(";\nend;\n"))
        // a tool that is given trees still needs data
        analysis.arrows.removeAll { $0.type == .alignedData }
        XCTAssertTrue(first.unresolvedReasons.contains("No data is connected to its inlet."))
    }

    /// A tree of a Read Tree tool is scored, and a search starts from the tree a tool of the
    /// session made.
    func testPaupReadsTheTreesAToolIsGiven() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let readTree = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let score = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, readTree, score, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        // (not a tree a search of these data would stop at)
        readTree.trees = [try Tree(newickString: "((Human,Gibbon),Chimp,(Orangutan,Gorilla));")]
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: readTree, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: score, type: score.task == .assumptions ? .paupCriterion : .paupSession)))
        score.alignedDataMatrices = data.alignedDataMatrices
        score.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        XCTAssertEqual(score.unresolvedReasons, [])

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 120)
        // the tree that was given is the tree that was scored, and passed on
        XCTAssertEqual(score.trees.count, 1)
        let pairs = { (tree: Tree) in Set(tree.tSequence.filter { $0.descendants.count == 2 && $0.descendants.allSatisfy { $0.isLeaf } }.map { Set($0.descendants.map { $0.name }) }) }
        let scored = pairs(try XCTUnwrap(score.trees.first))
        XCTAssertTrue(scored.contains(["Human", "Gibbon"]) || scored.contains(["Orangutan", "Gorilla"]), "\(scored)")
        XCTAssertFalse(search.trees.isEmpty)
    }

    /// A setting of the likelihood model can take the value PAUP* estimated last, where a
    /// tool before it in the session estimates it. And a tool tells PAUP* again what a tool
    /// before it changed, so that the model PAUP* uses is the one the tool shows.
    func testALikelihoodSettingTakesTheEstimateOfAnEarlierTool() throws {
        let shape = try XCTUnwrap(PaupLikelihoodSetting.byKey["shape"])
        let rmatrix = try XCTUnwrap(PaupLikelihoodSetting.byKey["rmatrix"])
        XCTAssertEqual(PaupLikelihoodSetting.all.filter { $0.takesPrevious }.map { $0.key },
                       ["tratio", "rmatrix", "baseFreq", "shape", "pinvar", "gRateScale", "modelRates", "aaFreq", "aaRMatrix", "genFreq", "genRmatrix"])

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tree = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let estimate = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, estimate, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: tree, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: estimate, from: tree, type: tree.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: estimate, type: estimate.task == .assumptions ? .paupCriterion : .paupSession)))
        tree.alignedDataMatrices = data.alignedDataMatrices
        tree.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        estimate.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        for tool in [estimate, search] {
            tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
            tool.options.setLikelihood("NST", to: "6")
            tool.options.setLikelihood("rates", to: "gamma")
        }
        XCTAssertEqual(search.earlierOptions.count, 2)
        XCTAssertTrue(search.earlierOptions[1] === estimate.options)

        // nothing is estimated yet: Previous cannot be taken
        XCTAssertFalse(search.options.likelihoodPreviousIsAvailable(shape, after: search.earlierOptions))
        search.options.setLikelihood("shape", to: PaupLikelihoodSetting.previous)
        XCTAssertEqual(search.options.likelihoodPreviousWithoutEstimate(after: search.earlierOptions).map { $0.key }, ["shape"])
        let reasons = { search.unresolvedReasons.filter { !$0.contains("locked") } }
        XCTAssertEqual(reasons(), ["Gamma shape is set to Previous, but no PAUP* Tool before this one in the session estimates it."])

        // the tool before it estimates the shape and the rates
        estimate.options.setLikelihood("shape", to: "estimate")
        estimate.options.setLikelihood("rmatrix", to: "estimate")
        XCTAssertTrue(estimate.options.likelihoodEstimates(shape))
        XCTAssertTrue(search.options.likelihoodPreviousIsAvailable(shape, after: search.earlierOptions))
        XCTAssertTrue(search.options.likelihoodPreviousIsAvailable(rmatrix, after: search.earlierOptions))
        XCTAssertFalse(estimate.options.likelihoodPreviousIsAvailable(shape, after: estimate.earlierOptions), "not of the tool itself")
        XCTAssertEqual(reasons(), [])
        search.options.setLikelihood("rmatrix", to: PaupLikelihoodSetting.previous)
        XCTAssertEqual(search.options.lsetString(after: search.earlierOptions), "lset NST=6 rmatrix=previous rates=gamma shape=previous;")
        // (a tool that makes a tree by neighbor joining estimates nothing, whatever its settings)
        tree.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        tree.options.setLikelihood("pinvar", to: "estimate")
        XCTAssertFalse(tree.evaluatesTrees)
        XCTAssertFalse(search.earlierEstimatingOptions.contains { $0 === tree.options })
        tree.options.criterion = PaupOptions.Criteria.parsimony.rawValue

        // a tool tells PAUP* again what a tool before it changed
        let plain = PaupOptions()
        plain.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual(plain.lsetString(), "")
        XCTAssertEqual(plain.lsetString(after: [estimate.options]), "lset NST=2 rates=equal;")
        // (but not what a tool by another criterion has in its settings, which PAUP* was never told)
        let other = PaupOptions()
        other.setLikelihood("NST", to: "6")
        XCTAssertEqual(plain.lsetString(after: [other]), "")

        // the commands of the session
        let matrix = try XCTUnwrap(tree.alignedDataMatrices.first)
        let script = RunPaup().script(dataMatrix: matrix, steps: tree.session.map { PaupStep(options: $0.options) })
        XCTAssertTrue(script.contains("lset NST=6 rmatrix=estimate rates=gamma shape=estimate;\n    Lscores all;"), script)
        XCTAssertTrue(script.contains("lset NST=6 rmatrix=previous rates=gamma shape=previous;\n    DerootTrees;\n    Hsearch"), script)

        // the window: Previous can be chosen where there is an estimate
        let controller = PaupLikelihoodOptionsViewController()
        controller.tool = search
        controller.options = search.options
        _ = controller.view
        controller.show(group: 1)
        let row = try XCTUnwrap(controller.rows.first { $0.setting.key == "shape" })
        let previous = try XCTUnwrap(row.popup?.item(withTitle: "Previous"))
        XCTAssertTrue(previous.isEnabled)
        XCTAssertEqual(row.popup?.titleOfSelectedItem, "Previous")
        XCTAssertTrue(row.note.isHidden)
        estimate.options.setLikelihood("shape", to: "#")
        controller.refresh()
        XCTAssertFalse(previous.isEnabled)
        XCTAssertEqual(row.note.stringValue, "No PAUP* Tool before this one in the session estimates it.")
    }

    /// The whole of it: a neighbor-joining tree, the parameters of GTR+Gamma estimated on it,
    /// and a search by likelihood from that tree with the parameters held at their estimates.
    func testASearchByLikelihoodWithTheParametersOfAnEarlierTool() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tree = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let estimate = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tree, estimate, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: tree, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: estimate, from: tree, type: tree.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: estimate, type: estimate.task == .assumptions ? .paupCriterion : .paupSession)))
        tree.alignedDataMatrices = data.alignedDataMatrices
        tree.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        estimate.options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        for (tool, value) in [(estimate, "estimate"), (search, PaupLikelihoodSetting.previous)] {
            tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
            tool.options.setLikelihood("NST", to: "6")
            tool.options.setLikelihood("rates", to: "gamma")
            tool.options.setLikelihood("rmatrix", to: value)
            tool.options.setLikelihood("shape", to: value)
        }
        XCTAssertEqual(search.unresolvedReasons, [])

        // one tool at a time shows that PAUP* is working for it, each in its turn
        var shown: [[Bool]] = []
        let watch = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            let now = [tree, estimate, search].map { $0.showsWorking }
            if shown.last != now { shown.append(now) }
        }
        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 300)
        watch.invalidate()
        XCTAssertFalse(shown.contains { $0.filter { $0 }.count > 1 }, "\(shown)")
        XCTAssertEqual(shown.first, [true, false, false], "\(shown)")
        XCTAssertEqual([tree, estimate, search].map { $0.showsWorking }, [false, false, false])
        XCTAssertEqual(tree.trees.count, 1)
        XCTAssertEqual(estimate.trees.count, 1)
        XCTAssertFalse(search.trees.isEmpty)
        // what PAUP* printed for each: the tree, the estimates, the search
        XCTAssertTrue(tree.paupOutput.contains("Neighbor-joining"), tree.paupOutput)
        XCTAssertFalse(tree.paupOutput.contains("-ln L"))
        XCTAssertTrue(estimate.paupOutput.contains("-ln L"), estimate.paupOutput)
        XCTAssertTrue(estimate.paupOutput.contains("Shape"), estimate.paupOutput)
        XCTAssertTrue(PaupOutput.results(in: estimate.paupOutput).contains { $0.hasPrefix("lnL  -") })
        XCTAssertTrue(search.paupOutput.contains("Heuristic search completed"), search.paupOutput)
        XCTAssertNil(search.sessionProblem)
    }

    /// What PAUP* printed is divided among the tools of a session, and what came of each is
    /// read from it.
    func testWhatPaupPrintedIsDividedAmongTheTools() {
        let printed = """
        P A U P *
        Data matrix has 5 taxa, 40 characters
        \(PaupOutput.marker(ofStep: 0))
        Neighbor-joining search settings:
        1 tree saved to file "/tmp/paup/step1/primates"
        \(PaupOutput.marker(ofStep: 1))
        Tree             1
        ------------------------
        -ln L       98.650
        1 tree saved to file "/tmp/paup/step2/primates"
        \(PaupOutput.marker(ofStep: 2))

        Error(#152): Command "Nonsense" is unrecognized.
                         If it is spelled correctly, look elsewhere.

        Error occurred while processing line 9 of file execute_primates
        """
        let parts = PaupOutput.split(printed, steps: 4)
        XCTAssertEqual(parts.count, 4)
        XCTAssertTrue(parts[0].hasPrefix("P A U P *") && parts[0].hasSuffix("step1/primates\""))
        XCTAssertTrue(parts[1].hasPrefix("Tree             1"))
        XCTAssertTrue(parts[2].hasPrefix("Error(#152)"))
        XCTAssertEqual(parts[3], "")
        XCTAssertFalse(parts.joined().contains("macgui step"))
        XCTAssertNil(PaupOutput.problem(in: parts[1]))
        XCTAssertEqual(PaupOutput.problem(in: parts[2]), "Command \"Nonsense\" is unrecognized. If it is spelled correctly, look elsewhere.")
        // (PAUP* prints -ln L, a positive number: it is shown as lnL, a negative one)
        XCTAssertEqual(PaupOutput.results(in: parts[1]), ["lnL  -98.650", "1 tree passed on"])
        // a session of one tool: all of it is of that tool
        XCTAssertEqual(PaupOutput.split("a\nb", steps: 1), ["a\nb"])

        // how far PAUP* has got is seen from the trees it saves at the end of each tool's part
        let paup = RunPaup()
        XCTAssertEqual(paup.stepsDone(of: 3), 0)
        for step in 0..<3 {
            try? FileManager.default.createDirectory(at: paup.treesURL(ofStep: step, of: 3), withIntermediateDirectories: true)
        }
        XCTAssertEqual(paup.stepsDone(of: 3), 0)
        FileManager.default.createFile(atPath: paup.treesURL(ofStep: 0, of: 3).appendingPathComponent("primates").path, contents: Data())
        XCTAssertEqual(paup.stepsDone(of: 3), 1)
        // (not the third before the second)
        FileManager.default.createFile(atPath: paup.treesURL(ofStep: 2, of: 3).appendingPathComponent("primates").path, contents: Data())
        XCTAssertEqual(paup.stepsDone(of: 3), 1)
        FileManager.default.createFile(atPath: paup.treesURL(ofStep: 1, of: 3).appendingPathComponent("primates").path, contents: Data())
        XCTAssertEqual(paup.stepsDone(of: 3), 3)
        XCTAssertEqual(paup.stepsDone(of: 1), 0, "a tool by itself has no part before it")
        for step in 0..<3 { try? FileManager.default.removeItem(at: paup.treesURL(ofStep: step, of: 3)) }
    }

    /// A PAUP* Tool in the workspace shows what it does: a mark for its task on its icon, and
    /// a caption with the task and the criterion.
    func testAPaupToolIsDrawnWithItsTask() throws {
        let options = PaupOptions()
        XCTAssertEqual(PaupTaskIcon.caption(for: options), "Heuristic (parsimony)")
        var captions: [String] = [], symbols: [String] = []
        for task in 0...PaupOptions.SearchMethod.score.rawValue {
            options.searchMethod = task
            captions.append(PaupTaskIcon.caption(for: options))
            symbols.append(PaupTaskIcon.symbolName(for: options))
            XCTAssertNotNil(NSImage(systemSymbolName: symbols[task], accessibilityDescription: nil), symbols[task])
        }
        XCTAssertEqual(captions, ["Exhaustive (parsimony)", "B&B (parsimony)", "Heuristic (parsimony)", "NJ tree", "Stepwise tree (parsimony)", "Score (parsimony)"])
        XCTAssertEqual(Set(symbols).count, symbols.count, "a mark of its own for each task")
        options.criterion = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual(PaupTaskIcon.caption(for: options), "Score (likelihood)")
        options.criterion = PaupOptions.Criteria.distance.rawValue
        XCTAssertEqual(PaupTaskIcon.caption(for: options), "Score (distance)")
        let base = try XCTUnwrap(NSImage(named: "parsimony"))
        let drawn = PaupTaskIcon.image(base: base, options: options)
        XCTAssertNotNil(drawn.tiffRepresentation)
        XCTAssertNotEqual(drawn.tiffRepresentation, base.tiffRepresentation)
    }

    /// A PAUP* Tool of a document that was saved when one tool set the criterion and searched
    /// is read as such a tool, with what PAUP* printed for it.
    func testAPaupToolOfAnOlderDocumentIsReadAsOne() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        search.paupOutput = "what PAUP* printed"
        let data = try NSKeyedArchiver.archivedData(withRootObject: search, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Parsimony)
        keptAnalyses.append(read.analysis)
        XCTAssertTrue(read.isCombined)
        XCTAssertNil(read.task)
        XCTAssertEqual(read.paupOutput, "what PAUP* printed")
    }

    // MARK: - A PAUP* Tool and its task

    private func reread(_ tool: Parsimony) throws -> Parsimony {
        let data = try NSKeyedArchiver.archivedData(withRootObject: tool, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Parsimony)
        keptAnalyses.append(read.analysis)
        return read
    }

    /// The page of the likelihood settings, in the window of a tool, shows the settings of that
    /// tool: also when the page is about to appear and is not in the window yet.
    func testTheLikelihoodPageInTheWindowOfAToolShowsTheSettingsOfTheTool() throws {
        let analysis = Analysis()
        let tool = Parsimony(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis, task: .assumptions)
        analysis.tools = [tool]
        tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        tool.options.setLikelihood("NST", to: "1")
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
        window.tool = tool
        _ = window.window
        defer { window.close() }
        func find(in controller: NSViewController) -> PaupLikelihoodOptionsViewController? {
            if let page = controller as? PaupLikelihoodOptionsViewController { return page }
            let held = controller.children + ((controller as? NSTabViewController)?.tabViewItems.compactMap { $0.viewController } ?? [])
            for child in held { if let page = find(in: child) { return page } }
            return nil
        }
        let page = try XCTUnwrap(find(in: try XCTUnwrap(window.contentVC)))
        _ = page.view
        XCTAssertNil(page.view.window, "the page is not shown yet")
        page.viewWillAppear()
        XCTAssertTrue(page.options === tool.options)
        func row(_ key: String) throws -> PaupLikelihoodOptionsViewController.Row {
            return try XCTUnwrap(page.rows.first { $0.setting.key == key })
        }
        XCTAssertEqual(try row("NST").popup?.indexOfSelectedItem, 0)
        XCTAssertEqual(try ["variant", "tratio", "rmatrix"].map { try row($0).popup?.isEnabled }, [false, false, false])
        XCTAssertEqual(try row("rclass").fields.map { $0.isEnabled }, [false])
        XCTAssertTrue(try row("baseFreq").fieldHolders.allSatisfy { $0.isHidden }, "empirical frequencies have no values to type")
        XCTAssertEqual(page.commandField.stringValue, "lset NST=1;")
    }

    /// The table PAUP* prints when it scores trees is read: a column for each tree, a row for
    /// the score and each estimate. The magnifying glass of the tool shows it.
    func testTheScoresAndEstimatesOfPaupAreReadAndShown() throws {
        let likelihood = """
        Heuristic search completed
          Score of best tree(s) found = 1030.700
          Number of trees retained = 2

        Likelihood scores of tree(s) in memory:
        ---------------------------------------
          300 characters are included
            Current model:
                        DNA substitution types = 2 (HKY85 variant)

        Tree                   1           2
        ------------------------------------
        -ln L           1030.700    1030.700
        Ti/tv:
          exp. ratio    3.857834    3.858003
          kappa         7.598735    7.599067

        Time used to compute likelihoods = 0.00 sec (CPU time = 0.00 sec)
        """
        var scores = PaupScores(in: likelihood)
        XCTAssertEqual(scores.trees, ["1", "2"])
        XCTAssertEqual(scores.rows.map { $0.name }, ["lnL", "Ti/tv: exp. ratio", "Ti/tv: kappa"])
        XCTAssertEqual(scores.rows[0].values, ["-1030.700", "-1030.700"])
        XCTAssertEqual(scores.rows[2].values, ["7.598735", "7.599067"])
        XCTAssertEqual(scores.tabText.components(separatedBy: "\n").first, "\tTree 1\tTree 2")

        let general = """
        Tree             1
        ------------------
        -ln L     1028.778
        Base frequencies:
          A       0.274667
          T       0.247865
        Exchangeabilities (R):
          AC       0.32124
          GT       1.00000
        Shape     infinity
        P_inv   1.5693e-05

        Time used to compute likelihoods = 0.07 sec (CPU time = 0.07 sec)
        """
        scores = PaupScores(in: general)
        XCTAssertEqual(scores.rows.map { $0.name }, ["lnL", "Base frequencies: A", "Base frequencies: T", "Exchangeabilities (R): AC", "Exchangeabilities (R): GT", "Shape", "P_inv"])
        XCTAssertEqual(scores.rows.map { $0.values }, [["-1028.778"], ["0.274667"], ["0.247865"], ["0.32124"], ["1.00000"], ["infinity"], ["1.5693e-05"]])

        // the lengths of parsimony have no line of dashes; a table of many trees comes in pieces
        scores = PaupScores(in: "Lengths of trees in memory:\n\nTree #     1    2\nLength   135  136\n\nTree #     3\nLength   140\n")
        XCTAssertEqual(scores.trees, ["1", "2", "3"])
        XCTAssertEqual(scores.rows.map { $0.values }, [["135", "136", "140"]])
        scores = PaupScores(in: "Distance scores for trees in memory:\n\nTree #            1\n-------------------\nSS          0.00016\n%SD         2.62317\n")
        XCTAssertEqual(scores.rows.map { $0.name }, ["SS", "%SD"])
        XCTAssertTrue(PaupScores(in: "Heuristic search completed\n  Number of trees retained = 2\n").isEmpty)

        // the window of the results of a tool
        let analysis = Analysis()
        let tool = Parsimony(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis, task: .evaluate)
        let criterion = Parsimony(frameOnCanvas: NSRect(x: 0, y: 0, width: 50, height: 50), analysis: analysis, task: .assumptions)
        analysis.tools = [criterion, tool]
        XCTAssertFalse(PaupResultsViewController.hasResults(tool))
        criterion.paupOutput = likelihood
        XCTAssertFalse(PaupResultsViewController.hasResults(criterion), "a Criterion tool makes no trees")
        tool.paupOutput = likelihood
        XCTAssertTrue(PaupResultsViewController.hasResults(tool))
        let page = PaupResultsViewController()
        page.tool = tool
        _ = page.view
        XCTAssertEqual(page.headline.stringValue, "lnL of best tree(s) found = -1030.700\nNumber of trees retained = 2\nTime used to compute likelihoods = 0.00 sec (CPU time = 0.00 sec)")
        XCTAssertEqual(page.table.tableColumns.map { $0.title }, ["", "Tree 1", "Tree 2"])
        XCTAssertEqual(page.numberOfRows(in: page.table), 3)
        XCTAssertEqual((page.tableView(page.table, viewFor: page.table.tableColumns[2], row: 1) as? NSTextField)?.stringValue, "3.858003")
        tool.paupOutput = "Heuristic search completed\n  Score of best tree(s) found = 135\n  Number of trees retained = 1\n"
        XCTAssertTrue(PaupResultsViewController.hasResults(tool))
        XCTAssertTrue(page.scores.isEmpty)
        XCTAssertTrue(page.copyButton.isHidden)
        XCTAssertEqual(page.headline.stringValue, "Score of best tree(s) found = 135\nNumber of trees retained = 1")
    }

    /// A tool that takes its distances from a Distance Matrix tool another tool already goes
    /// on from is told which arrow to add.
    func testAToolLeftOutOfASessionByItsDistancesIsToldWhichArrowToAdd() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools = [data, distances, joining, criterion]
        criterion.options.criterion = PaupOptions.Criteria.distance.rawValue
        analysis.arrows.append(Connection(to: distances, from: data, type: .alignedData, checked: false))
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: distances, type: .paupDistances)))
        XCTAssertTrue(criterion.isLeftOutOfSession)
        XCTAssertTrue(criterion.unresolvedReasons.contains { $0.hasSuffix("Join the star outlet of the last tool of that session (the Neighbor Joining tool) to the star inlet of the same color of this tool.") }, "\(criterion.unresolvedReasons)")
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: joining, type: joining.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertFalse(criterion.isLeftOutOfSession)
        XCTAssertFalse(criterion.unresolvedReasons.contains { $0.contains("star outlet of the last tool") })
    }

    /// Each run of PAUP* has a folder of its own for its files: starting another run (in another
    /// document, or another copy of the program) does not empty the folder of one that is going
    /// on. PAUP* once stopped with "could not be opened" when that happened.
    func testEachRunOfPaupHasItsOwnFolder() throws {
        let first = RunPaup()
        let saved = first.treesURL(ofStep: 1, of: 2)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let file = saved.appendingPathComponent("anolis")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data("trees".utf8)))
        var second: RunPaup? = RunPaup()
        XCTAssertNotEqual(first.workURL, second?.workURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "another run leaves the files of this one alone")
        XCTAssertTrue(first.outputURL(fileName: "anolis").path.hasPrefix(first.workURL.path))
        XCTAssertTrue(first.treesURL(ofStep: 0, of: 1).path.hasPrefix(first.workURL.path))
        XCTAssertNotEqual(first.outputURL(fileName: "anolis"), second?.outputURL(fileName: "anolis"))
        // the folder of a run is removed when the run is done with
        let folder = try XCTUnwrap(second?.workURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        second = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// What one PAUP* Tool hands to the next is a star, and a Criterion tool cannot be joined to
    /// another: it gives its criterion (pink star) to a tool that searches for or evaluates
    /// trees, and has no inlet for a criterion itself.
    func testTwoCriterionToolsCannotBeJoined() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let parsimony = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let likelihood = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        let evaluate = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .evaluate)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        likelihood.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        analysis.tools = [data, parsimony, search, likelihood, evaluate, distances, joining]

        // the three stars, each of its own color
        XCTAssertEqual(Connector.mark(of: .paupDistances), "green star")
        XCTAssertEqual(Connector.mark(of: .paupCriterion), "pink star")
        XCTAssertEqual(Connector.mark(of: .paupSession), "vermilion star")
        XCTAssertFalse(Connector.path(of: .star, in: CGRect(x: 0, y: 0, width: 5, height: 5)).isEmpty)

        // a Criterion tool gives a criterion and takes none
        XCTAssertEqual(parsimony.outlets.map { $0.type }, [.paupCriterion])
        XCTAssertFalse(parsimony.inlets.contains { $0.type == .paupCriterion }, "no Criterion tool can be joined to it")
        XCTAssertEqual(parsimony.inlets.map { $0.type }, [.alignedData, .paupDistances, .paupSession])
        // only a tool that searches for or evaluates trees takes one
        for tool in [search, evaluate] {
            XCTAssertEqual(tool.inlets.map { $0.type }, [.paupCriterion, .paupSession, .treedata])
            XCTAssertEqual(tool.outlets.map { $0.type }, [.treedata, .paupSession])
        }
        XCTAssertFalse(distances.inlets.contains { $0.type == .paupCriterion })
        XCTAssertFalse(joining.inlets.contains { $0.type == .paupCriterion })
        XCTAssertEqual(distances.outlets.map { $0.type }, [.paupDistances])

        // parsimony, a search, then the same trees by likelihood: one session
        analysis.arrows.append(Connection(to: parsimony, from: data, type: .alignedData, checked: false))
        analysis.arrows.append(Connection(to: likelihood, from: data, type: .alignedData, checked: false))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: parsimony, type: .paupCriterion)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: likelihood, from: search, type: .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: evaluate, from: likelihood, type: .paupCriterion)))
        XCTAssertTrue(evaluate.session.map { ObjectIdentifier($0) } == [parsimony, search, likelihood, evaluate].map { ObjectIdentifier($0) })
        XCTAssertFalse(evaluate.goesOnFromTwoTools)
        XCTAssertFalse(evaluate.unresolvedReasons.contains { $0.contains("star inlet") }, "\(evaluate.unresolvedReasons)")

        // a tool goes on from one tool: not from a Criterion tool and a tool that left trees
        let both = Connection(to: evaluate, from: search, type: .paupSession, checked: false)
        analysis.arrows.append(both)
        XCTAssertTrue(evaluate.goesOnFromTwoTools)
        XCTAssertTrue(evaluate.unresolvedReasons.contains { $0.hasPrefix("Both its pink star inlet and its vermilion star inlet are joined") }, "\(evaluate.unresolvedReasons)")
        analysis.arrows.removeAll { $0 === both }

        // A document that was saved when one kind of arrow joined the tools: the arrow out of a
        // Criterion tool becomes a pink star arrow, and one to another Criterion tool is taken out.
        let older = Analysis()
        let oldData = ReadData(frameOnCanvas: frame, analysis: older)
        let first = Parsimony(frameOnCanvas: frame, analysis: older, task: .assumptions)
        let second = Parsimony(frameOnCanvas: frame, analysis: older, task: .assumptions)
        let oldSearch = Parsimony(frameOnCanvas: frame, analysis: older, task: .search)
        older.tools = [oldData, first, second, oldSearch]
        older.arrows.append(Connection(to: first, from: oldData, type: .alignedData, checked: false))
        older.arrows.append(Connection(to: second, from: oldData, type: .alignedData, checked: false))
        older.arrows.append(Connection(to: second, from: first, type: .paupSession, checked: false))
        older.arrows.append(Connection(to: oldSearch, from: second, type: .paupSession, checked: false))
        XCTAssertTrue(older.fitPaupArrowsToWhatTheyCarry())
        XCTAssertFalse(older.arrows.contains { $0.from === first && $0.to === second })
        XCTAssertTrue(older.arrows.contains { $0.type == .paupCriterion && $0.from === second && $0.to === oldSearch })
        XCTAssertFalse(older.arrows.contains { $0.type == .paupSession })
        XCTAssertEqual(oldSearch.unconnectedInlets.map { $0.type }, [.paupSession, .treedata])
        XCTAssertFalse(older.fitPaupArrowsToWhatTheyCarry(), "nothing more to change")
    }

    /// An alignment and a distance matrix can be given to several tools: the tool that gives
    /// one keeps a free outlet for it, however many arrows leave the tool.
    func testAToolKeepsAFreeOutletForItsAlignmentAndItsDistances() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        analysis.tools = [data, distances, criterion, joining]
        XCTAssertEqual(data.outlets.map { $0.type }, [.alignedData, .unalignedData])
        let first = Connection(to: distances, from: data, type: .alignedData, checked: false)
        data.addNeighbor(connectionType: .alignedData, linkType: .outlet)
        analysis.arrows.append(first)
        XCTAssertEqual(data.outlets.map { $0.type }, [.alignedData, .alignedData, .unalignedData])
        XCTAssertEqual(data.unconnectedOutlets.map { $0.type }, [.alignedData, .unalignedData], "the data can be joined to another tool")
        data.addNeighbor(connectionType: .alignedData, linkType: .outlet)
        XCTAssertEqual(data.outlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [true, true, false])
        data.removeNeighbor(connectionType: .alignedData, linkType: .outlet)
        data.removeNeighbor(connectionType: .alignedData, linkType: .outlet)
        XCTAssertEqual(data.outlets.map { $0.type }, [.alignedData, .unalignedData], "one free outlet, and no more")
        // the distance matrix of a Distance Matrix tool, to a Neighbor Joining and a Criterion tool
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        XCTAssertEqual(distances.unconnectedOutlets.map { $0.type }, [.paupDistances])
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: distances, type: .paupDistances)))
        XCTAssertEqual(distances.outlets.map { $0.isConnected }, [true, true, false])
        distances.remakeConnectors(announce: false)
        XCTAssertEqual(distances.outlets.map { $0.isConnected }, [true, true, false])
        // a Distance Matrix tool with no alignment has no distances to give: the distance
        // criterion cannot be chosen in the Criterion tool it is joined to
        let distance = PaupOptions.Criteria.distance.rawValue
        XCTAssertTrue(criterion.canSetCriterion(distance), "the data are joined to the Distance Matrix tool")
        analysis.arrows.removeAll { $0 === first }
        XCTAssertFalse(criterion.canSetCriterion(distance))
        XCTAssertFalse(criterion.canSetCriterion(PaupOptions.Criteria.parsimony.rawValue))
        XCTAssertTrue(PaupOverviewViewController.criterionNote(for: criterion).hasPrefix("No alignment is joined to the Distance Matrix tool, so it has no distances to give."))
        XCTAssertTrue(PaupOverviewViewController.criterionNote(for: criterion).hasSuffix("join an alignment to the green triangle inlet of this tool."))
    }

    /// An inlet or outlet that has its arrow is not drawn on the tool. Where another arrow of
    /// its kind can be joined, a free one is drawn in its place.
    func testAConnectorThatHasItsArrowIsNotDrawn() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, align, model]
        let kindsOfData: [ConnectorType] = data.shownOutlets.map { $0.type }
        let kindsOfModel: [ConnectorType] = model.shownInlets.map { $0.type }
        XCTAssertEqual(kindsOfData, [.alignedData, .unalignedData])
        XCTAssertEqual(kindsOfModel, [.alignedData, .readnumbers, .treedata, .taxa])
        // the blue triangle outlet is given to one tool: it is no longer drawn
        let unaligned = try XCTUnwrap(Connection(to: align, from: data, type: .unalignedData))
        analysis.arrows.append(unaligned)
        XCTAssertEqual(data.shownOutlets.map { $0.type }, [.alignedData])
        XCTAssertEqual(align.shownInlets.map { $0.type }, [])
        XCTAssertEqual(data.unconnectedOutlets.map { $0.type }, [.alignedData])
        // the green triangle outlet can be given to several: a free one is drawn in its place
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: data, type: .alignedData)))
        XCTAssertEqual(data.shownOutlets.map { $0.type }, [.alignedData])
        XCTAssertEqual(data.shownOutlets.map { $0.isConnected }, [false])
        XCTAssertEqual(model.shownInlets.map { $0.type }, kindsOfModel, "a Model Tool takes the alignments of several tools")
        // and no connector that is drawn has an arrow
        for tool in [data, align, model] as [Connectable] {
            XCTAssertFalse((tool.shownInlets + tool.shownOutlets).contains { $0.isConnected }, tool.descriptiveName)
        }
        // when the arrow is removed, the outlet and the inlet are drawn again
        analysis.arrows.removeAll { $0 === unaligned }
        data.removeNeighbor(connectionType: .unalignedData, linkType: .outlet)
        align.removeNeighbor(connectionType: .unalignedData, linkType: .inlet)
        XCTAssertEqual(data.shownOutlets.map { $0.type }, kindsOfData)
        XCTAssertEqual(align.shownInlets.map { $0.type }, [.unalignedData])
    }

    /// A Model Tool and a Concatenate Tool take the alignments of several tools: they keep a
    /// free green triangle inlet, so that another Read Data tool can be joined by hand.
    func testAToolThatTakesSeveralAlignmentsKeepsAFreeInletForThem() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let first = ReadData(frameOnCanvas: frame, analysis: analysis)
        let second = ReadData(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let joined = Concatenate(frameOnCanvas: frame, analysis: analysis)
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [first, second, model, joined, filter]
        for tool in [model, joined] as [Connectable] {
            XCTAssertEqual(tool.inlets.filter { $0.type == .alignedData }.count, 1)
            let one = try XCTUnwrap(Connection(to: tool, from: first, type: .alignedData))
            analysis.arrows.append(one)
            XCTAssertEqual(tool.inlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [true, false], "\(tool.descriptiveName)")
            XCTAssertEqual(tool.shownInlets.first { $0.type == .alignedData }?.isConnected, false, "the inlet that is drawn can be joined")
            analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: second, type: .alignedData)))
            XCTAssertEqual(tool.inlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [true, true, false])
            tool.removeNeighbor(connectionType: .alignedData, linkType: .inlet)
            tool.removeNeighbor(connectionType: .alignedData, linkType: .inlet)
            XCTAssertEqual(tool.inlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [false], "one free inlet, and no more")
        }
        // a tool that takes the alignments of one tool has one inlet for them: when it is taken it is not drawn
        analysis.arrows.append(try XCTUnwrap(Connection(to: filter, from: first, type: .alignedData)))
        XCTAssertEqual(filter.inlets.map { $0.isConnected }, [true])
        XCTAssertEqual(filter.shownInlets.count, 0)
        // a Model Tool of a document from before, with its one inlet taken, has a free one when it is read
        let old = Model(frameOnCanvas: frame, analysis: analysis)
        old.addNeighbor(connectionType: .alignedData, linkType: .inlet)
        old.inlets.removeAll { $0.type == .alignedData && !$0.isConnected }
        XCTAssertEqual(old.inlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [true])
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: old)) as? Model)
        XCTAssertEqual(read.inlets.filter { $0.type == .alignedData }.map { $0.isConnected }, [true, false])
    }

    /// An arrow that is refused (the tool it comes from has no data to give) leaves the inlet
    /// and the outlet it would have taken free. (They were left taken, and were then not
    /// drawn: the tool could no longer be joined.)
    func testAnArrowThatIsRefusedLeavesItsConnectorsFree() throws {
        let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
        let analysis = Analysis()
        let filter = DataFilter(frameOnCanvas: frame, analysis: analysis)
        let partition = DataPartition(frameOnCanvas: frame, analysis: analysis)
        let align = Align(frameOnCanvas: frame, analysis: analysis)
        let tree = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [filter, partition, align, tree]
        Connection.showsAlerts = false
        defer { Connection.showsAlerts = true }
        // a tool that has no unaligned sequences to give
        XCTAssertNil(Connection(to: align, from: tree, type: .unalignedData))
        XCTAssertTrue(align.inlets.allSatisfy { !$0.isConnected })
        XCTAssertTrue(tree.outlets.allSatisfy { !$0.isConnected })
        XCTAssertEqual(align.unconnectedInlets.count, align.inlets.count)
    }

    /// The PAUP* Tool that is dragged into the workspace has no task, and no inlets or
    /// outlets. It gets them when its task is chosen.
    func testAPaupToolHasNoInletsOrOutletsUntilItsTaskIsChosen() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let tool = Parsimony(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool]
        XCTAssertNil(tool.task)
        XCTAssertFalse(tool.isCombined)
        XCTAssertTrue(tool.inlets.isEmpty)
        XCTAssertTrue(tool.outlets.isEmpty)
        XCTAssertEqual(PaupTaskIcon.caption(for: tool), "Choose a task")
        XCTAssertNil(PaupTaskIcon.symbolName(for: tool))
        XCTAssertNil(PaupTaskIcon.imageName(for: tool))
        // (each task has an image of its own)
        for (task, name) in [(PaupTask.neighborJoining, "paupneighborjoining"), (.distanceMatrix, "paupdistance"), (.search, "paupsearch"), (.evaluate, "paupevaluate")] {
            let own = Parsimony(frameOnCanvas: frame, analysis: analysis, task: task)
            XCTAssertEqual(PaupTaskIcon.imageName(for: own), name)
            let image = try XCTUnwrap(NSImage(named: name), "the image \(name) is in the app")
            XCTAssertTrue(PaupTaskIcon.image(base: NSImage(size: NSSize(width: 8, height: 8)), tool: own) === image)
        }
        // (an Assumptions tool has the image of its criterion)
        let assumptions = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        for (criterion, name) in [(PaupOptions.Criteria.parsimony, "paupparsimony"), (.distance, "paupdistancemethod"), (.likelihood, "paupml")] {
            assumptions.options.criterion = criterion.rawValue
            XCTAssertEqual(PaupTaskIcon.imageName(for: assumptions), name)
            XCTAssertNotNil(NSImage(named: name), name)
        }
        XCTAssertEqual(tool.unresolvedReasons, ["It has no task. Click its information button, and choose what the tool does."])
        XCTAssertEqual(PaupTask.offered.map { $0.title }, ["Criterion", "Tree Search", "Distance Matrix", "Neighbor Joining", "Evaluate Trees"])
        // (a tool without a task is still one when its document is read again)
        let unchosen = try reread(tool)
        XCTAssertNil(unchosen.task)
        XCTAssertFalse(unchosen.isCombined)
        XCTAssertTrue(unchosen.inlets.isEmpty)

        var told = 0
        let watch = NotificationCenter.default.addObserver(forName: .paupTaskDidChange, object: tool, queue: nil) { _ in told += 1 }
        defer { NotificationCenter.default.removeObserver(watch) }
        tool.chooseTask(.assumptions)
        XCTAssertEqual(told, 1)
        XCTAssertEqual(tool.inlets.map { $0.type }, [.alignedData, .paupDistances, .paupSession])
        XCTAssertEqual(tool.outlets.map { $0.type }, [.paupCriterion])
        XCTAssertEqual(PaupTaskIcon.caption(for: tool), "Criterion (parsimony)")
        // (while no arrow goes to or from it, the task can be changed)
        tool.chooseTask(.search)
        XCTAssertEqual(tool.inlets.map { $0.type }, [.paupCriterion, .paupSession, .treedata])
        XCTAssertEqual(tool.outlets.map { $0.type }, [.treedata, .paupSession])
        XCTAssertEqual(PaupTaskIcon.caption(for: tool), "Heuristic", "no criterion until an Assumptions tool is before it")
        let read = try reread(tool)
        XCTAssertEqual(read.task, .search)
        XCTAssertEqual(read.inlets.map { $0.type }, [.paupCriterion, .paupSession, .treedata])

        let trees = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(trees)
        analysis.arrows.append(try XCTUnwrap(Connection(to: trees, from: tool, type: .treedata)))
        XCTAssertFalse(tool.canChooseTask)
        tool.chooseTask(.assumptions)
        XCTAssertEqual(tool.task, .search)
        XCTAssertTrue(tool.unresolvedReasons.contains { $0.hasPrefix("No PAUP* Tool that sets the criterion is before it.") }, "\(tool.unresolvedReasons)")
    }

    /// A Tree Search tool works by the criterion and the model of the Assumptions tool
    /// before it: that tool sets them, and the search tool sends the search only.
    func testATreeSearchWorksByTheAssumptionsOfTheToolBeforeIt() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let assumptions = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        analysis.tools = [data, assumptions, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: assumptions, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: assumptions, type: assumptions.task == .assumptions ? .paupCriterion : .paupSession)))
        assumptions.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        assumptions.options.setLikelihood("NST", to: "6")
        // (the criterion the search tool was left with is of no account)
        search.options.criterion = PaupOptions.Criteria.distance.rawValue

        XCTAssertTrue(search.assumptionsTool === assumptions)
        XCTAssertEqual(search.criterion, PaupOptions.Criteria.likelihood.rawValue)
        XCTAssertEqual(PaupTaskIcon.caption(for: assumptions), "Criterion (likelihood)")
        XCTAssertEqual(PaupTaskIcon.caption(for: search), "Heuristic (likelihood)")
        XCTAssertEqual(PaupOverviewViewController.criterionText(for: search), "Criterion: likelihood, as the Criterion tool before this one sets it.")
        XCTAssertEqual(PaupOverviewViewController.criterionText(for: assumptions), "")
        XCTAssertTrue(search.session.elementsEqual([assumptions, search]) { $0 === $1 })
        XCTAssertFalse(assumptions.hasTreesInMemory)
        XCTAssertFalse(search.hasTreesInMemory, "a tool that sets assumptions makes no trees")
        let reasons = (assumptions.unresolvedReasons + search.unresolvedReasons).filter { !$0.hasPrefix("The tool is locked.") }
        XCTAssertEqual(reasons, [])

        let script = RunPaup().script(dataMatrix: try XCTUnwrap(data.alignedDataMatrices.first), steps: search.session.map { $0.step })
        let lines = script.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        func place(_ start: String) throws -> Int { return try XCTUnwrap(lines.firstIndex { $0.hasPrefix(start) }, start + "\n" + script) }
        let criterion = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("set ") && $0.hasSuffix("Criterion=likelihood;") }, script)
        XCTAssertLessThan(criterion, try place("execute "))
        XCTAssertLessThan(try place("execute "), try place("lset NST=6;"))
        XCTAssertLessThan(try place("lset NST=6;"), try place("[!" + PaupOutput.marker(ofStep: 1)))
        XCTAssertLessThan(try place("[!" + PaupOutput.marker(ofStep: 1)), try place("Hsearch "))
        XCTAssertTrue(lines[try place("Hsearch ")].contains(" Start=stepwise "), script)
        XCTAssertEqual(lines.filter { $0.hasPrefix("set ") }.count, 1, script)
        XCTAssertEqual(lines.filter { $0.hasPrefix("Savetrees ") }.count, 1, "only the search passes trees on\n" + script)
        XCTAssertTrue(lines[try place("Savetrees ")].contains("/step2/"), script)
        XCTAssertFalse(script.contains("dset"), script)
        XCTAssertFalse(script.contains("pset"), script)

        // (PAUP* is past a tool that saves no trees as soon as it comes to it)
        let paup = RunPaup()
        XCTAssertEqual(paup.stepsDone(of: search.session.map { $0.step }), 1)
    }

    /// A setting of the likelihood model can take the last estimate where an Assumptions tool
    /// before it set it to be estimated, and PAUP* has judged trees by that model since.
    func testPreviousNeedsTreesToHaveBeenJudgedByTheEarlierAssumptions() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let estimate = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let fixed = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        analysis.tools = [data, estimate, fixed, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: estimate, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: fixed, from: data, type: .alignedData)))
        let direct = try XCTUnwrap(Connection(to: fixed, from: estimate, type: estimate.task == .assumptions ? .paupCriterion : .paupSession))
        analysis.arrows.append(direct)
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: fixed, type: fixed.task == .assumptions ? .paupCriterion : .paupSession)))
        for (tool, value) in [(estimate, "estimate"), (fixed, PaupLikelihoodSetting.previous)] {
            tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
            tool.options.setLikelihood("rates", to: "gamma")
            tool.options.setLikelihood("shape", to: value)
        }
        let shape = try XCTUnwrap(PaupLikelihoodSetting.byKey["shape"])
        // nothing between the two Assumptions tools: PAUP* has estimated nothing
        XCTAssertTrue(fixed.earlierEstimatingOptions.isEmpty)
        XCTAssertFalse(fixed.options.likelihoodPreviousIsAvailable(shape, after: fixed.earlierEstimatingOptions))
        XCTAssertTrue(fixed.unresolvedReasons.contains { $0.contains("is set to Previous") }, "\(fixed.unresolvedReasons)")

        // a tool that scores trees between them: the estimate is there
        analysis.arrows.removeAll { $0 === direct }
        estimate.removeNeighbor(connectionType: .paupSession, linkType: .outlet)
        fixed.removeNeighbor(connectionType: .paupSession, linkType: .inlet)
        let score = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .evaluate)
        let given = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [score, given]
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: estimate, type: estimate.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: fixed, from: score, type: score.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: given, type: .treedata)))
        XCTAssertTrue(search.session.elementsEqual([estimate, score, fixed, search]) { $0 === $1 })
        XCTAssertEqual(fixed.earlierEstimatingOptions.count, 1)
        XCTAssertTrue(fixed.earlierEstimatingOptions.first === estimate.options)
        XCTAssertTrue(fixed.options.likelihoodPreviousIsAvailable(shape, after: fixed.earlierEstimatingOptions))
        XCTAssertFalse(fixed.unresolvedReasons.contains { $0.contains("is set to Previous") }, "\(fixed.unresolvedReasons)")
        XCTAssertEqual(score.step.options.searchMethodString(treesInMemory: true, criterion: try XCTUnwrap(score.criterion)), "Lscores all;")
        XCTAssertEqual(fixed.options.lsetString(after: fixed.earlierOptions), "lset rates=gamma shape=previous;")
        XCTAssertEqual(PaupTaskIcon.caption(for: score), "Score (likelihood)")
        XCTAssertTrue(search.assumptionsTool === fixed)
    }

    /// The PAUP* Tool of an older document, which set the criterion and searched, is made
    /// into an Assumptions tool followed by a tool that does what its search was.
    func testThePaupToolOfAnOlderDocumentIsMadeIntoTwoTools() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tree = Parsimony.combined(frameOnCanvas: NSRect(x: 200, y: 100, width: 50, height: 50), analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: NSRect(x: 400, y: 100, width: 50, height: 50), analysis: analysis)
        let trees = TreeSet(frameOnCanvas: NSRect(x: 600, y: 100, width: 50, height: 50), analysis: analysis)
        analysis.tools = [data, tree, search, trees]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: tree, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: tree, type: tree.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: trees, from: search, type: .treedata)))
        tree.options.criterion = PaupOptions.Criteria.distance.rawValue
        tree.options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        search.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        search.options.setLikelihood("NST", to: "6")
        let matrices = tree.alignedDataMatrices.count
        XCTAssertGreaterThan(matrices, 0)

        XCTAssertTrue(analysis.dividePaupToolsOfAnOlderDocument())
        XCTAssertFalse(analysis.dividePaupToolsOfAnOlderDocument(), "once")
        XCTAssertEqual(analysis.tools.count, 6)
        XCTAssertEqual(tree.task, .neighborJoining)
        XCTAssertEqual(search.task, .search)
        let session = search.session
        XCTAssertEqual(session.map { $0.task }, [.distanceMatrix, .neighborJoining, .assumptions, .search])
        XCTAssertTrue(session[1] === tree)
        XCTAssertTrue(session[3] === search)
        XCTAssertEqual(session[0].options.criterion, PaupOptions.Criteria.distance.rawValue)
        XCTAssertEqual(session[2].options.criterion, PaupOptions.Criteria.likelihood.rawValue)
        XCTAssertEqual(session[2].options.likelihood("NST"), "6")
        XCTAssertFalse(session[2].options === search.options)
        XCTAssertEqual(search.criterion, PaupOptions.Criteria.likelihood.rawValue)
        // the data goes to the first Assumptions tool, which has the matrices
        XCTAssertTrue(analysis.arrows.contains { $0.type == .alignedData && $0.from === data && $0.to === session[0] })
        XCTAssertFalse(analysis.arrows.contains { $0.type == .alignedData && $0.to === tree })
        XCTAssertEqual(session[0].alignedDataMatrices.count, matrices)
        XCTAssertTrue(analysis.arrows.contains { $0.type == .treedata && $0.from === search && $0.to === trees })
        // the connectors the arrows use are taken
        XCTAssertEqual(session[0].unconnectedInlets.map { $0.type }, [.paupSession])
        XCTAssertEqual(session[0].unconnectedOutlets.map { $0.type }, session[0].task == .distanceMatrix ? [.paupDistances] : [])
        XCTAssertEqual(search.unconnectedInlets.map { $0.type }, [.paupSession, .treedata])
        XCTAssertEqual(search.unconnectedOutlets.map { $0.type }, [.paupSession])
        XCTAssertEqual(tree.unconnectedInlets.map { $0.type }, [.paupSession])
        XCTAssertEqual(tree.unconnectedOutlets.map { $0.type }, [.treedata])
        // the arrows say what they carry: the distance matrix to the tool that makes the tree
        // from it, and the alignment to the Criterion tool of the likelihood criterion
        XCTAssertTrue(analysis.arrows.contains { $0.type == .paupDistances && $0.from === session[0] && $0.to === tree })
        XCTAssertTrue(analysis.arrows.contains { $0.type == .paupSession && $0.from === tree && $0.to === session[2] })
        XCTAssertTrue(analysis.arrows.contains { $0.type == .alignedData && $0.from === data && $0.to === session[2] })
        XCTAssertEqual(session.flatMap { $0.unresolvedReasons }.filter { !$0.hasPrefix("The tool is locked.") }, [])
        // no tool is on another
        let frames = analysis.tools.map { $0.frameOnCanvas }
        for (index, frame) in frames.enumerated() {
            for other in frames[(index + 1)...] { XCTAssertFalse(frame.intersects(other), "\(frames)") }
        }
        let reasons = session.flatMap { $0.unresolvedReasons }.filter { !$0.hasPrefix("The tool is locked.") }
        XCTAssertEqual(reasons, [])
    }

    /// A Distance Matrix tool sets how the distances are calculated, and has PAUP* show them.
    /// A Neighbor Joining tool after it makes its tree from them. An Assumptions tool after
    /// it sets only how a tree is judged by the distances.
    func testADistanceMatrixToolSetsTheDistancesOfTheToolsAfterIt() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        let assumptions = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        analysis.tools = [data, distances, joining, assumptions, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        XCTAssertEqual(distances.inlets.map { $0.type }, [.alignedData, .paupSession])
        XCTAssertEqual(distances.outlets.map { $0.type }, [.paupDistances], "a Distance Matrix tool gives a distance matrix")
        XCTAssertEqual(joining.inlets.map { $0.type }, [.paupDistances, .paupSession])
        XCTAssertEqual(distances.options.criterion, PaupOptions.Criteria.distance.rawValue)
        // a Neighbor Joining tool needs the distance matrix of a Distance Matrix tool
        XCTAssertTrue(joining.unresolvedReasons.contains { $0.hasPrefix("Neighbor joining makes its tree from a distance matrix, and none is joined") }, "\(joining.unresolvedReasons)")
        // a Criterion tool has an inlet for an alignment and one for a distance matrix
        XCTAssertEqual(assumptions.inlets.map { $0.type }, [.alignedData, .paupDistances, .paupSession])
        assumptions.options.criterion = PaupOptions.Criteria.distance.rawValue
        analysis.arrows.append(try XCTUnwrap(Connection(to: distances, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: assumptions, from: distances, type: .paupDistances)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: assumptions, from: joining, type: joining.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: assumptions, type: assumptions.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertTrue(search.session.elementsEqual([distances, joining, assumptions, search]) { $0 === $1 })
        XCTAssertEqual(Connector.getColor(type: .paupDistances), Connector.green)
        XCTAssertNotEqual(Connector.getColor(type: .paupSession), Connector.green)
        XCTAssertNotEqual(Connector.mark(of: .paupSession), Connector.mark(of: .paupDistances))
        XCTAssertTrue(Connector.toolTip(type: .paupDistances, isOutlet: true).contains("a distance matrix"))
        distances.options.dsDistance = PaupOptions.DSDistance.HKY85.rawValue
        // (what the Assumptions tool was left with for the measure is of no account)
        assumptions.options.dsDistance = PaupOptions.DSDistance.JC.rawValue

        XCTAssertEqual(distances.distancePart, .measure)
        XCTAssertEqual(assumptions.distancePart, .tree)
        XCTAssertEqual(PaupTaskIcon.caption(for: distances), "Distances (HKY85)")
        XCTAssertEqual(PaupTaskIcon.symbolName(for: distances), "tablecells")
        XCTAssertNotNil(NSImage(systemSymbolName: "tablecells", accessibilityDescription: nil))
        XCTAssertNil(joining.assumptionsTool, "a Distance Matrix tool sets no criterion")
        XCTAssertTrue(search.assumptionsTool === assumptions)
        XCTAssertTrue(search.hasTreesInMemory)
        let reasons = search.session.flatMap { $0.unresolvedReasons }.filter { !$0.hasPrefix("The tool is locked.") }
        XCTAssertEqual(reasons, [])
        XCTAssertFalse(distances.options.distanceSummary(part: .measure).contains { $0.hasPrefix("Objective") })
        XCTAssertEqual(assumptions.options.distanceSummary(part: .tree).count, distances.options.distanceSummary().count - distances.options.distanceSummary(part: .measure).count)

        let script = RunPaup().script(dataMatrix: try XCTUnwrap(data.alignedDataMatrices.first), steps: search.session.map { $0.step })
        let lines = script.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let dsets = lines.filter { $0.hasPrefix("dset ") }
        XCTAssertEqual(dsets.count, 2, script)
        XCTAssertTrue(dsets[0].hasPrefix("dset distance=HKY85 "), script)
        XCTAssertFalse(dsets[0].contains("objective"), script)
        XCTAssertFalse(dsets[0].contains("negBrLen"), script)
        XCTAssertTrue(dsets[1].hasPrefix("dset objective="), script)
        XCTAssertFalse(dsets[1].contains("distance="), script)
        func place(_ start: String) throws -> Int { return try XCTUnwrap(lines.firstIndex { $0.hasPrefix(start) }, start + "\n" + script) }
        XCTAssertLessThan(try place("execute "), try place("dset distance="))
        XCTAssertEqual(try place("ShowDist;"), try place("dset distance=") + 1)
        XCTAssertEqual(try place("SaveDist file="), try place("ShowDist;") + 1)
        XCTAssertLessThan(try place("ShowDist;"), try place("NJ BrLens=yes NegBrLen=setZero TreeFile="))
        XCTAssertLessThan(try place("NJ BrLens=yes NegBrLen=setZero TreeFile="), try place("dset objective="))
        XCTAssertLessThan(try place("dset objective="), try place("Hsearch "))
        XCTAssertTrue(lines[try place("Hsearch ")].contains(" Start=current"), script)
        XCTAssertEqual(lines.filter { $0.hasPrefix("set ") }.map { $0.hasSuffix("Criterion=distance;") }, [false, true], script)
        // the neighbor-joining tree is written by the NJ command itself, with its branch lengths; the search saves its trees
        XCTAssertTrue(lines[try place("NJ BrLens=yes NegBrLen=setZero TreeFile=")].hasSuffix(" Replace=yes;"), script)
        XCTAssertEqual(lines.filter { $0.hasPrefix("Savetrees ") }.count, 1, script)
        // a search scores the trees it found, so that the tool can show the score of each
        XCTAssertEqual(lines[try place("Hsearch ") + 1], "Dscores all;", script)
        XCTAssertTrue(lines[try place("Hsearch ") + 2].hasPrefix("Savetrees "), script)
        // (the trees of the distance criterion are saved with their branch lengths)
        XCTAssertTrue(lines[try place("Hsearch ") + 2].hasSuffix(" format=altNexus brLens=yes replace=yes;"), script)
        XCTAssertEqual(PaupOptions.scoresString(criterion: PaupOptions.Criteria.likelihood.rawValue), "Lscores all;")
        XCTAssertEqual(PaupOptions.scoresString(criterion: PaupOptions.Criteria.parsimony.rawValue), "Pscores all;")

        // a Criterion tool never sets how the distances are calculated: with the distance criterion
        // and no Distance Matrix tool before it, it is not ready
        let alone = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools.append(alone)
        XCTAssertFalse(alone.lacksDistances, "parsimony needs no distances")
        alone.options.criterion = PaupOptions.Criteria.distance.rawValue
        XCTAssertEqual(alone.distancePart, .tree)
        XCTAssertFalse(alone.options.methodsAssumptionsString(after: [], distancePart: alone.distancePart).contains("distance="))
        XCTAssertTrue(alone.lacksDistances)
        XCTAssertTrue(alone.unresolvedReasons.contains { $0.contains("judges trees by a distance matrix, and none is joined") }, "\(alone.unresolvedReasons)")
        XCTAssertFalse(assumptions.lacksDistances)

        // The distance criterion works on a distance matrix, and the others on an alignment:
        // while an arrow brings the tool the one, it cannot be changed to work on the other.
        let distance = PaupOptions.Criteria.distance.rawValue, parsimony = PaupOptions.Criteria.parsimony.rawValue, likelihood = PaupOptions.Criteria.likelihood.rawValue
        XCTAssertEqual([parsimony, distance, likelihood].map { assumptions.canSetCriterion($0) }, [false, true, false])
        XCTAssertEqual([parsimony, distance, likelihood].map { alone.canSetCriterion($0) }, [false, false, false], "no arrow comes to it")
        XCTAssertTrue(PaupOverviewViewController.criterionNote(for: alone).hasPrefix("Nothing is joined to the tool."))
        let byAlignment = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools.append(byAlignment)
        analysis.arrows.append(try XCTUnwrap(Connection(to: byAlignment, from: data, type: .alignedData)))
        XCTAssertEqual([parsimony, distance, likelihood].map { byAlignment.canSetCriterion($0) }, [true, false, true])
        XCTAssertEqual(byAlignment.unresolvedReasons.filter { !$0.hasPrefix("The tool is locked.") }, [])
        // with only a distance matrix joined, distance is the one criterion that can be chosen:
        // a tool left at parsimony is not ready
        let wrong = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools.append(wrong)
        analysis.arrows.append(try XCTUnwrap(Connection(to: wrong, from: distances, type: .paupDistances)))
        XCTAssertEqual([parsimony, distance, likelihood].map { wrong.canSetCriterion($0) }, [false, true, false])
        XCTAssertTrue(wrong.unresolvedReasons.contains { $0.hasPrefix("Its criterion works on an alignment, and none is joined to this tool.") }, "\(wrong.unresolvedReasons)")
        // with an alignment and a distance matrix joined, each of the criteria can be chosen
        analysis.arrows.append(try XCTUnwrap(Connection(to: wrong, from: data, type: .alignedData)))
        XCTAssertEqual([parsimony, distance, likelihood].map { wrong.canSetCriterion($0) }, [true, true, true])
        XCTAssertEqual(PaupOverviewViewController.criterionNote(for: wrong), "")
        XCTAssertFalse(wrong.unresolvedReasons.contains { $0.hasPrefix("Its criterion works on an alignment") }, "\(wrong.unresolvedReasons)")
        // the alignment of a tool later in a session is the one the session was given
        let other = ReadData(frameOnCanvas: frame, analysis: analysis)
        other.alignedDataMatrices = data.alignedDataMatrices
        let later = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools += [other, later]
        analysis.arrows.append(try XCTUnwrap(Connection(to: later, from: search, type: search.task == .assumptions ? .paupCriterion : .paupSession)))
        XCTAssertTrue(later.unresolvedReasons.contains { $0.hasPrefix("Its criterion works on an alignment, and none is joined to this tool.") }, "\(later.unresolvedReasons)")
        let mismatched = try XCTUnwrap(Connection(to: later, from: other, type: .alignedData))
        analysis.arrows.append(mismatched)
        XCTAssertTrue(later.unresolvedReasons.contains { $0.hasPrefix("Its alignment is not the one PAUP* was given at the start of the session.") }, "\(later.unresolvedReasons)")
        analysis.arrows.removeAll { $0 === mismatched }
        analysis.arrows.append(try XCTUnwrap(Connection(to: later, from: data, type: .alignedData)))
        XCTAssertEqual(later.unresolvedReasons.filter { !$0.hasPrefix("The tool is locked.") }, [])
    }

    /// A document that was saved when one arrow joined the PAUP* Tools and carried everything:
    /// the arrow out of the Distance Matrix tool becomes that of the distance matrix, and the
    /// Criterion tool of the likelihood criterion gets the alignment by an arrow of its own.
    func testTheArrowsOfAnOlderSessionAreMadeToSayWhatTheyCarry() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tasks: [PaupTask] = [.distanceMatrix, .neighborJoining, .assumptions, .search]
        let tools = tasks.map { Parsimony(frameOnCanvas: frame, analysis: analysis, task: $0) }
        analysis.tools = [data] + tools
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        tools[2].options.criterion = PaupOptions.Criteria.likelihood.rawValue
        analysis.arrows.append(try XCTUnwrap(Connection(to: tools[0], from: data, type: .alignedData)))
        // (as they were saved: every arrow between the tools is the one of the session)
        for (from, to) in zip(tools, tools.dropFirst()) {
            analysis.arrows.append(Connection(to: to, from: from, type: .paupSession, checked: false))
        }
        XCTAssertTrue(analysis.fitPaupArrowsToWhatTheyCarry())
        XCTAssertFalse(analysis.fitPaupArrowsToWhatTheyCarry(), "once")
        XCTAssertTrue(tools[3].session.elementsEqual(tools) { $0 === $1 })
        XCTAssertTrue(analysis.arrows.contains { $0.type == .paupDistances && $0.from === tools[0] && $0.to === tools[1] })
        XCTAssertFalse(analysis.arrows.contains { $0.type == .paupSession && $0.from === tools[0] })
        XCTAssertTrue(analysis.arrows.contains { $0.type == .alignedData && $0.from === data && $0.to === tools[2] })
        XCTAssertEqual(tools[1].unconnectedInlets.map { $0.type }, [.paupSession])
        XCTAssertEqual(tools[2].unconnectedInlets.map { $0.type }, [.paupDistances])
        XCTAssertEqual(tools.flatMap { $0.unresolvedReasons }.filter { !$0.hasPrefix("The tool is locked.") }, [])

        // the distance criterion after the Distance Matrix tool: the arrow between them is the distance matrix
        let other = Analysis()
        keptAnalyses.append(other)
        let distances = Parsimony(frameOnCanvas: frame, analysis: other, task: .distanceMatrix)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: other, task: .assumptions)
        criterion.options.criterion = PaupOptions.Criteria.distance.rawValue
        other.tools = [distances, criterion]
        other.arrows.append(Connection(to: criterion, from: distances, type: .paupSession, checked: false))
        XCTAssertTrue(other.fitPaupArrowsToWhatTheyCarry())
        XCTAssertEqual(other.arrows.map { $0.type }, [.paupDistances])
        XCTAssertEqual(criterion.inlets.map { $0.type }, [.alignedData, .paupDistances, .paupSession])
        XCTAssertFalse(criterion.lacksDistances)
        // a document with no PAUP* Tool is left as it is
        let plain = Analysis()
        keptAnalyses.append(plain)
        XCTAssertFalse(plain.fitPaupArrowsToWhatTheyCarry())
    }

    /// The tool of an older document that searched with the distance criterion is divided into
    /// a Distance Matrix tool, a Criterion tool and a Tree Search tool.
    func testAnOlderToolOfTheDistanceCriterionGetsADistanceMatrixTool() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: NSRect(x: 400, y: 100, width: 50, height: 50), analysis: analysis)
        analysis.tools = [data, search]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: data, type: .alignedData)))
        search.options.criterion = PaupOptions.Criteria.distance.rawValue
        search.options.dsDistance = PaupOptions.DSDistance.HKY85.rawValue

        XCTAssertTrue(analysis.dividePaupToolsOfAnOlderDocument())
        let session = search.session
        XCTAssertEqual(session.map { $0.task }, [.distanceMatrix, .assumptions, .search])
        XCTAssertEqual(session[0].options.dsDistance, PaupOptions.DSDistance.HKY85.rawValue)
        XCTAssertEqual(session[1].options.criterion, PaupOptions.Criteria.distance.rawValue)
        XCTAssertEqual(session[1].distancePart, .tree)
        XCTAssertFalse(session[1].lacksDistances)
        XCTAssertTrue(analysis.arrows.contains { $0.from === data && $0.to === session[0] && $0.type == .alignedData })
        XCTAssertFalse(analysis.arrows.contains { $0.from === data && $0.to !== session[0] })
        XCTAssertGreaterThan(session[0].alignedDataMatrices.count, 0)
        XCTAssertEqual(session.flatMap { $0.unresolvedReasons }.filter { !$0.hasPrefix("The tool is locked.") }, [])
    }

    /// Read Data, Distance Matrix, Neighbor Joining, Tree Set: the analysis is run. The
    /// Distance Matrix tool shows the distances, and the Neighbor Joining tool gets the tree.
    /// The window of a Distance Matrix tool: the Data page names the alignment, there is no
    /// criterion to choose, and the page of its settings is called Model.
    func testTheWindowOfADistanceMatrixToolHasItsDataAndNoCriterionToChoose() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools = [data, distances, criterion]
        XCTAssertTrue(PaupDataViewController.text(for: distances).hasPrefix("No alignment is joined to the tool."))
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: distances, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: data, type: .alignedData)))
        data.propagateData()
        let matrix = try XCTUnwrap(data.alignedDataMatrices.first)
        let line = try XCTUnwrap(PaupDataViewController.lines(for: distances).first)
        XCTAssertTrue(line.contains("\(matrix.numTaxa) taxa") && line.contains("\(matrix.getNumCharacters().1) characters"), line)
        XCTAssertTrue(PaupDataViewController.text(for: distances).hasPrefix("The distances are calculated from the alignment, "))
        XCTAssertTrue(PaupDataViewController.text(for: distances).hasSuffix(", found upstream of this tool."))
        XCTAssertEqual(PaupDataViewController.text(for: criterion), "The tool works on the alignment, \(line), found upstream of this tool.")
        // with the distance criterion, the data of the tool are the distance matrix
        let lone = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools.append(lone)
        lone.options.criterion = PaupOptions.Criteria.distance.rawValue
        XCTAssertTrue(PaupDataViewController.text(for: lone).contains("no distance matrix is joined to this tool"))
        XCTAssertFalse(PaupDataViewController.text(for: lone).contains("alignment"))
        analysis.arrows.append(try XCTUnwrap(Connection(to: lone, from: distances, type: .paupDistances)))
        XCTAssertEqual(PaupDataViewController.text(for: lone), "The score for each tree is calculated from the distance matrix contained in the upstream Distance Matrix Tool.")

        func pages(of tool: Parsimony) throws -> (window: TablessWindowController, overview: NSTabViewController) {
            let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
            window.tool = tool
            _ = window.window
            PaupOutputViewController.add(to: window, tool: tool)
            PaupOutputViewController.showPages(of: window, for: tool.task)
            let overview = try XCTUnwrap(window.contentVC?.tabViewItems.first { ($0.identifier as? String) == PaupTablessViewItems.Overview.rawValue }?.viewController as? NSTabViewController)
            return (window, overview)
        }
        func choice(in overview: NSTabViewController) throws -> NSView {
            let page = try XCTUnwrap(overview.tabViewItems.first { ($0.identifier as? String) == PaupTablessViewItems.PaupCriterion.rawValue }?.viewController as? PaupOverviewViewController)
            _ = page.view
            overview.selectedTabViewItemIndex = try XCTUnwrap(overview.tabViewItems.firstIndex { $0.viewController === page })
            page.viewWillAppear()
            return try XCTUnwrap(page.criterionPopup.superview)
        }
        let ofDistances = try pages(of: distances)
        defer { ofDistances.window.close() }
        XCTAssertEqual(ofDistances.overview.tabViewItems.map { $0.label }, ["Data", "Model"])
        let dataPage = try XCTUnwrap(ofDistances.overview.tabViewItems[0].viewController as? PaupDataViewController)
        _ = dataPage.view
        dataPage.viewWillAppear()
        XCTAssertTrue(dataPage.text.stringValue.contains(line))
        XCTAssertTrue(try choice(in: ofDistances.overview).isHidden, "a Distance Matrix tool has no criterion to choose")

        let ofCriterion = try pages(of: criterion)
        defer { ofCriterion.window.close() }
        XCTAssertEqual(ofCriterion.overview.tabViewItems.map { $0.label }, ["Data", "Criterion"])
        XCTAssertFalse(try choice(in: ofCriterion.overview).isHidden)
        // an alignment is joined to the tool: the distance criterion cannot be chosen
        let criterionPage = try XCTUnwrap(ofCriterion.overview.tabViewItems[1].viewController as? PaupOverviewViewController)
        XCTAssertEqual(criterionPage.criterionPopup.itemArray.map { $0.isEnabled }, [true, false, true])
        XCTAssertEqual(criterionPage.criterionLockLabel?.isHidden, false)
        XCTAssertTrue(criterionPage.criterionLockLabel?.stringValue.hasPrefix("An alignment is joined to the tool, and no distance matrix.") ?? false)
    }

    func testAnAnalysisOfADistanceMatrixAndNeighborJoiningIsRun() throws {
        // (PAUP* is not part of the program: it is run with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let joining = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .neighborJoining)
        let trees = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, distances, joining, trees]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: distances, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: joining, from: distances, type: .paupDistances)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: trees, from: joining, type: .treedata)))
        distances.alignedDataMatrices = data.alignedDataMatrices
        distances.options.dsDistance = PaupOptions.DSDistance.JC.rawValue
        XCTAssertEqual(distances.unresolvedReasons + joining.unresolvedReasons, [])

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 300)
        XCTAssertNil(joining.sessionProblem)
        XCTAssertTrue(distances.trees.isEmpty)
        XCTAssertEqual(joining.trees.count, 1)
        XCTAssertEqual(trees.trees.count, 1)
        // the distances are shown with the tool that set them
        XCTAssertTrue(distances.paupOutput.contains("Jukes-Cantor"), distances.paupOutput)
        XCTAssertTrue(distances.paupOutput.contains("distance matrix"), distances.paupOutput)
        XCTAssertFalse(joining.paupOutput.contains("distance matrix"), joining.paupOutput)
        XCTAssertTrue(joining.paupOutput.contains("Neighbor-joining"), joining.paupOutput)

        // and kept as a table: a row and a column for each taxon
        let matrix = try XCTUnwrap(distances.distanceMatrices.first)
        XCTAssertEqual(distances.distanceMatrices.count, 1)
        XCTAssertEqual(matrix.names.count, data.alignedDataMatrices[0].numTaxa)
        XCTAssertEqual(matrix.values.count, matrix.names.count)
        XCTAssertEqual(matrix.values[0][0], 0)
        XCTAssertGreaterThan(try XCTUnwrap(matrix.values[0][1]), 0)
        XCTAssertEqual(matrix.values[0][1], matrix.values[1][0])
        XCTAssertTrue(joining.distanceMatrices.isEmpty)
        // it is saved with the tool, and cleared when the results are
        let saved = try NSKeyedArchiver.archivedData(withRootObject: distances, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: saved)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Parsimony)
        keptAnalyses.append(read.analysis)
        XCTAssertEqual(read.distanceMatrices.first?.names, matrix.names)
        XCTAssertEqual(read.distanceMatrices.first?.values[0][1], matrix.values[0][1])
        distances.clearResults()
        XCTAssertTrue(distances.distanceMatrices.isEmpty)
    }

    /// The table PAUP* saves is read: the names of the taxa, and the distances; a distance it
    /// could not work out is none. The window of a Distance Matrix tool shows the table.
    func testTheDistancesOfADistanceMatrixToolAreShownAsATable() throws {
        let text = "\tHuman\tHylobates lar\tt3\nHuman\t0.00000000\t0.07001912\t-0.00000000\nHylobates lar\t0.07001912\t0.00000000\t-0.00000000\nt3\t-0.00000000\t-0.00000000\t0.00000000\n"
        let matrix = try XCTUnwrap(PaupDistanceMatrix(tabText: text, title: "primates"))
        XCTAssertEqual(matrix.names, ["Human", "Hylobates lar", "t3"])
        XCTAssertEqual(matrix.values[0][1], 0.07001912)
        XCTAssertNil(matrix.values[0][2])
        XCTAssertTrue(matrix.hasUndefined)
        XCTAssertEqual(matrix.tabText, text)
        XCTAssertNil(PaupDistanceMatrix(tabText: "", title: "x"))
        XCTAssertNil(PaupDistanceMatrix(tabText: "\tA\tB\nA\t0\n", title: "x"), "a row that is short")

        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let tool = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
        window.tool = tool
        _ = window.window
        defer { window.close() }
        PaupOutputViewController.add(to: window, tool: tool)
        PaupOutputViewController.showPages(of: window, for: tool.task)
        let overview = try XCTUnwrap(window.contentVC?.tabViewItems.first { ($0.identifier as? String) == PaupTablessViewItems.Overview.rawValue }?.viewController as? NSTabViewController)
        // (the distances are not a page of the settings: the magnifying glass of the tool shows them)
        XCTAssertEqual(overview.tabViewItems.map { ($0.identifier as? String) ?? "" }, ["Data", "PaupCriterion"])
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = tool
        _ = controller.view
        XCTAssertFalse(controller.hasContentsToInspect, "no distances yet")
        tool.distanceMatrices = [matrix]
        XCTAssertTrue(controller.hasContentsToInspect)
        controller.inspectorButtonClicked()
        let shownWindow = try XCTUnwrap(controller.paupDistancesWindowController?.window)
        defer { shownWindow.close() }
        XCTAssertEqual(shownWindow.title, "Distances")
        XCTAssertEqual((shownWindow.contentViewController as? PaupDistancesViewController)?.table.numberOfRows, 3)
        tool.distanceMatrices = []
        XCTAssertFalse(controller.hasContentsToInspect)
        let page = PaupDistancesViewController()
        page.tool = tool
        _ = page.view
        XCTAssertEqual(page.headline.stringValue, PaupDistancesViewController.nothingYet)
        XCTAssertEqual(page.table.numberOfRows, 0)
        XCTAssertFalse(page.copyButton.isEnabled)
        tool.distanceMatrices = [matrix]
        XCTAssertEqual(page.table.numberOfRows, 3)
        XCTAssertEqual(page.table.tableColumns.map { $0.title }, ["Taxon", "1", "2", "3"])
        XCTAssertTrue(page.headline.stringValue.hasPrefix("P distances between the 3 taxa of primates."), page.headline.stringValue)
        XCTAssertTrue(page.headline.stringValue.contains("A dash is"), page.headline.stringValue)
        XCTAssertTrue(page.matrixPopUp.isHidden)
        XCTAssertTrue(page.copyButton.isEnabled)
        let cell = try XCTUnwrap(page.tableView(page.table, viewFor: page.table.tableColumns[2], row: 0) as? NSTextField)
        XCTAssertEqual(cell.stringValue, "0.07002")
        let none = try XCTUnwrap(page.tableView(page.table, viewFor: page.table.tableColumns[3], row: 0) as? NSTextField)
        XCTAssertEqual(none.stringValue, "–")

        // a tool with another task has nothing of the kind to inspect
        let other = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        other.distanceMatrices = [matrix]
        controller.tool = other
        XCTAssertFalse(controller.hasContentsToInspect)
    }

    /// The whole session: a distance matrix, a neighbor-joining tree, the estimates of the
    /// likelihood model on that tree, and a search with the parameters held at them. The
    /// Assumptions tools in the middle of the session leave nothing in what PAUP* printed,
    /// and the run is none the worse for it.
    func testASessionOfSixToolsIsRun() throws {
        // (PAUP* is not part of the program: it is run with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let tasks: [PaupTask] = [.distanceMatrix, .neighborJoining, .assumptions, .evaluate, .assumptions, .search]
        let tools = tasks.map { Parsimony(frameOnCanvas: frame, analysis: analysis, task: $0) }
        analysis.tools = [data] + tools
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: tools[0], from: data, type: .alignedData)))
        // (the distance matrix to the tool that makes a tree of it, and the alignment to the
        // tools of the likelihood criterion)
        for (from, to) in zip(tools, tools.dropFirst()) {
            analysis.arrows.append(try XCTUnwrap(Connection(to: to, from: from, type: from === tools[0] ? .paupDistances : .paupSession)))
        }
        for tool in [tools[2], tools[4]] { analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: data, type: .alignedData))) }
        tools[0].alignedDataMatrices = data.alignedDataMatrices
        for (tool, value) in [(tools[2], "estimate"), (tools[4], PaupLikelihoodSetting.previous)] {
            tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
            tool.options.setLikelihood("NST", to: "6")
            tool.options.setLikelihood("rmatrix", to: value)
            tool.options.setLikelihood("rates", to: "gamma")
            tool.options.setLikelihood("shape", to: value)
        }
        XCTAssertEqual(tools.flatMap { $0.unresolvedReasons }, [])

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 300)
        XCTAssertNil(tools[5].sessionProblem)
        XCTAssertEqual(tools.map { $0.wasReached }, [true, true, true, true, true, true])
        XCTAssertEqual(tools.map { $0.wasNotReached }, [false, false, false, false, false, false])
        XCTAssertEqual(tools.map { $0.trees.isEmpty }, [true, false, true, false, true, false])
        XCTAssertTrue(tools[3].paupOutput.contains("-ln L"), tools[3].paupOutput)
        XCTAssertTrue(tools[5].paupOutput.contains("Heuristic search"), tools[5].paupOutput)
        // (a tool PAUP* printed nothing for says that it was done, not that it was not run)
        for tool in tools where tool.paupOutput.isEmpty {
            XCTAssertEqual(PaupOutputViewController.headlineText(for: tool).text, "PAUP* output: nothing was printed for this tool.")
        }
    }

    /// The window of a PAUP* Tool has the pages of its task: the criterion for a tool that
    /// sets the assumptions, and the search for a tool that searches.
    func testTheWindowOfAPaupToolHasThePagesOfItsTask() throws {
        func pages(_ task: PaupTask?) throws -> [String] {
            let analysis = Analysis()
            keptAnalyses.append(analysis)
            let tool = task.map { Parsimony(frameOnCanvas: frame, analysis: analysis, task: $0) } ?? Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
            let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
            window.tool = tool
            _ = window.window
            PaupOutputViewController.add(to: window, tool: tool)
            PaupOutputViewController.showPages(of: window, for: tool.task)
            let overview = try XCTUnwrap(window.contentVC?.tabViewItems.first { ($0.identifier as? String) == PaupTablessViewItems.Overview.rawValue }?.viewController as? NSTabViewController)
            defer { window.close() }
            return overview.tabViewItems.map { ($0.identifier as? String) ?? "" }
        }
        XCTAssertEqual(try pages(.assumptions), ["Data", "PaupCriterion"])
        XCTAssertEqual(try pages(.search), ["PaupSearch"])
        XCTAssertEqual(try pages(nil), ["Data", "PaupCriterion", "PaupSearch"])
    }

    /// The menu of a PAUP* Tool changes its task: the settings are kept, and the tool gets the
    /// image and the inlets and outlets of the new task. Not while an arrow is at the tool.
    func testTheTaskOfAPaupToolIsChangedFromItsMenu() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let tool = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, tool]
        tool.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        tool.options.setLikelihood("NST", to: "6")
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = tool
        _ = controller.view
        controller.updateTaskOfPaupTool()
        let menu = try XCTUnwrap(controller.view.menu)
        XCTAssertTrue(controller.imageView.menu === menu, "a click on the icon itself gives the menu")
        controller.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.map { $0.title }, ["Change Task"] + PaupTask.offered.map { $0.title })
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map { $0.title }, ["Criterion"])
        let search = try XCTUnwrap(menu.items.first { $0.title == "Tree Search" })
        XCTAssertTrue(search.isEnabled)
        controller.paupTaskChosen(search)
        XCTAssertEqual(tool.task, .search)
        XCTAssertEqual(tool.outlets.map { $0.type }, [.treedata, .paupSession])
        XCTAssertEqual(PaupTaskIcon.imageName(for: tool), "paupsearch")
        XCTAssertEqual(tool.options.criterion, PaupOptions.Criteria.likelihood.rawValue, "the settings are kept")
        XCTAssertTrue(tool.options.lsetString().contains("6"), tool.options.lsetString())

        // with an arrow at the tool, the tasks cannot be chosen, and the menu says why
        controller.paupTaskChosen(try XCTUnwrap(menu.items.first { $0.title == "Criterion" }))
        XCTAssertEqual(tool.task, .assumptions)
        analysis.arrows.append(try XCTUnwrap(Connection(to: tool, from: data, type: .alignedData)))
        controller.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains { $0.isEnabled && $0.action != nil })
        XCTAssertEqual(menu.items.last?.title, "Remove the arrows of the tool to change its task")
        controller.paupTaskChosen(try XCTUnwrap(menu.items.first { $0.title == "Tree Search" }))
        XCTAssertEqual(tool.task, .assumptions)
    }

    /// A PAUP* Tool is given the tree of a Tree Set Summary tool joined to its vermilion triangle inlet.
    func testAPaupToolIsGivenTheTreeOfATreeSetSummary() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try reader.read(try file("primates.nex", ReadTreeTests.nexus))
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let score = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .evaluate)
        analysis.tools = [reader, treeSet, summary, score]
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: reader, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        treeSet.burninFraction = 0
        XCTAssertFalse(score.hasTreesInMemory)
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: summary, type: .treedata)))
        XCTAssertEqual(score.treeSources.count, 1)
        XCTAssertTrue(score.hasTreesInMemory)
        XCTAssertEqual(score.givenTrees.count, 1, "the consensus tree of the summary")
        XCTAssertEqual(score.step.givenTrees.count, 1)
        // and the trees of a tool that holds trees, as before
        analysis.arrows.append(try XCTUnwrap(Connection(to: score, from: reader, type: .treedata)))
        XCTAssertEqual(score.givenTrees.count, 3)
    }

    // MARK: - Compare Trees

    /// The Robinson-Foulds distance is the number of groups in one tree and not in the other.
    func testTheRobinsonFouldsDistanceCountsTheGroupsThatDiffer() throws {
        func entry(_ label: String, _ newick: String) throws -> TreeComparison.Entry {
            return TreeComparison.Entry(label: label, tree: try XCTUnwrap(TreeFileReader.trees(in: newick).first, newick))
        }
        let first = try entry("first", "(((A,B),C),(D,E),F);")
        let same = try entry("same", "(F,(E,D),(C,(B,A)));")              // the same tree, written another way
        let near = try entry("near", "(((A,C),B),(D,E),F);")              // AB is now AC
        let far = try entry("far", "(((A,D),E),(B,F),C);")
        let other = try entry("other", "((A,B),(C,D));")                   // on other taxa
        let comparison = TreeComparison(entries: [first, same, near, far, other], measure: .robinsonFoulds, rooted: false)
        XCTAssertEqual(comparison.distances[0][0], 0)
        XCTAssertEqual(comparison.distances[0][1], 0, "how a tree is written makes no difference")
        XCTAssertEqual(comparison.distances[0][2], 2)
        XCTAssertEqual(comparison.distances[2][0], 2)
        XCTAssertEqual(comparison.distances[0][3], 6, "no group in common: three of each")
        XCTAssertEqual(comparison.largest[0], 6)
        XCTAssertNil(comparison.distances[0][4])
        XCTAssertTrue(comparison.lines.contains { $0.contains("different taxa") })
        XCTAssertEqual(comparison.headline, "5 trees, compared by the Robinson–Foulds distance.")
        let difference = comparison.disagreement(0, 2)
        XCTAssertTrue(difference.contains("Groups of first that near has not:\n    (A, B)"), difference)
        XCTAssertTrue(difference.contains("Groups of near that first has not:\n    (A, C)"), difference)
        XCTAssertEqual(comparison.disagreement(0, 1), "first and same have the same groups of taxa.")
        XCTAssertTrue(comparison.text.contains("first\t0\t0\t2\t6\t\n"), comparison.text)

        // as rooted trees, where the root is counts
        let rootedOne = try entry("one", "((A,B),(C,D));"), rootedTwo = try entry("two", "(A,(B,(C,D)));")
        XCTAssertEqual(TreeComparison(entries: [rootedOne, rootedTwo], measure: .robinsonFoulds, rooted: false).distances[0][1], 0)
        XCTAssertEqual(TreeComparison(entries: [rootedOne, rootedTwo], measure: .robinsonFoulds, rooted: true).distances[0][1], 2)
    }

    /// The other distances, on two trees of five taxa that were worked out by hand.
    func testTheOtherDistancesBetweenTreesAreAsWorkedOutByHand() throws {
        func entry(_ label: String, _ newick: String) throws -> TreeComparison.Entry {
            return TreeComparison.Entry(label: label, tree: try XCTUnwrap(TreeFileReader.trees(in: newick).first, newick))
        }
        let one = try entry("one", "((A:1,B:2):1,(C:1,D:1):0.5,E:3);")
        let two = try entry("two", "((A:1,C:2):1,(B:1,D:1):0.5,E:3);")
        let turned = try entry("turned", "(E:3,(D:1,C:1):0.5,(B:2,A:1):1);")                  // one, written another way
        let rooted = try entry("rooted", "((A:1,B:2):0.4,((C:1,D:1):0.5,E:3):0.6);")          // one, with a root on a branch
        let bare = try entry("bare", "((A,C),(B,D),E);")
        let expected: [(TreeDistanceMeasure, Double)] = [
            (.robinsonFoulds, 4), (.normalizedRobinsonFoulds, 1), (.matchingSplit, 4), (.clusteringInformation, 3.80391),
            (.quartet, 5), (.pathDifference, 4), (.weightedRobinsonFoulds, 5), (.branchScore, 4.5.squareRoot()),
            (.pathLengthDifference, 17.5.squareRoot()),
        ]
        XCTAssertEqual(expected.map { $0.0 }, TreeDistanceMeasure.allCases, "every measure is tried")
        for (measure, distance) in expected {
            let comparison = TreeComparison(entries: [one, two, turned, rooted], measure: measure, rooted: false)
            XCTAssertEqual(try XCTUnwrap(comparison.distances[0][1]), distance, accuracy: 1e-4, measure.title)
            XCTAssertEqual(try XCTUnwrap(comparison.distances[1][0]), distance, accuracy: 1e-4, measure.title)
            XCTAssertEqual(try XCTUnwrap(comparison.distances[0][0]), 0, accuracy: 1e-9, measure.title)
            XCTAssertEqual(try XCTUnwrap(comparison.distances[0][2]), 0, accuracy: 1e-9, "\(measure.title): how a tree is written makes no difference")
            XCTAssertEqual(try XCTUnwrap(comparison.distances[0][3]), 0, accuracy: 1e-9, "\(measure.title): nor where its root is")
            XCTAssertTrue(comparison.headline.contains(measure.title), comparison.headline)
            XCTAssertFalse(measure.explanation.isEmpty)
        }
        XCTAssertEqual(TreeDistanceMeasure.robinsonFoulds.rawValue, 0, "the numbers are saved with the tool")
        XCTAssertEqual(TreeDistanceMeasure.weightedRobinsonFoulds.text(5), "5")
        XCTAssertEqual(TreeDistanceMeasure.branchScore.text(4.5.squareRoot()), "2.121")
        XCTAssertEqual(TreeDistanceMeasure.normalizedRobinsonFoulds.text(0.5), "0.500")

        // one taxon in another place: few groups are the same, but the paired groups differ by little
        let ladder = try entry("ladder", "(A,B,(C,(D,(E,(F,(G,H))))));")
        let moved = try entry("moved", "(B,C,(D,(E,(F,(G,(H,A))))));")
        XCTAssertEqual(TreeComparison(entries: [ladder, moved], measure: .robinsonFoulds, rooted: false).distances[0][1], 10)
        XCTAssertEqual(TreeComparison(entries: [ladder, moved], measure: .matchingSplit, rooted: false).distances[0][1], 6)

        // a tree with no branch lengths has no distance of the kinds that are of the lengths
        for measure in TreeDistanceMeasure.allCases {
            let comparison = TreeComparison(entries: [one, bare], measure: measure, rooted: false)
            XCTAssertEqual(comparison.distances[0][1] == nil, measure.needsBranchLengths, measure.title)
            XCTAssertEqual(comparison.lines.contains { $0.contains("no branch lengths") }, measure.needsBranchLengths, measure.title)
            if measure.needsBranchLengths { XCTAssertEqual(comparison.tip(0, 1), "bare has no branch lengths.") }
        }

        // as rooted trees: the groups are those below each branch, and the root counts
        let first = try entry("first", "((A:1,B:1):1,(C:1,D:1):1);"), second = try entry("second", "(A:1,(B:1,(C:1,D:1):1):1);")
        XCTAssertEqual(TreeComparison(entries: [first, second], measure: .weightedRobinsonFoulds, rooted: true).distances[0][1], 2)
        XCTAssertEqual(TreeComparison(entries: [first, second], measure: .matchingSplit, rooted: true).distances[0][1], 3, "AB with BCD, and CD with CD")
        XCTAssertEqual(TreeComparison(entries: [first, second], measure: .quartet, rooted: true).distances[0][1], 0, "the root is not used")
        XCTAssertFalse(TreeComparison(entries: [first, second], measure: .quartet, rooted: true).headline.contains("rooted"))

        // more than can be done in a reasonable time is not done
        let most = TreeComparison.mostWork
        TreeComparison.mostWork = 10
        defer { TreeComparison.mostWork = most }
        let tooMuch = TreeComparison(entries: [ladder, moved], measure: .quartet, rooted: false)
        XCTAssertNil(tooMuch.distances[0][1])
        XCTAssertTrue(tooMuch.lines.contains { $0.contains("too many trees") }, "\(tooMuch.lines)")
        XCTAssertNotNil(TreeComparison(entries: [ladder, moved], measure: .robinsonFoulds, rooted: false).distances[0][1])
    }

    /// The plot places the trees so that the points are as far apart as the trees are.
    func testThePlotOfTheTreesPlacesThemByTheirDistances() throws {
        // four "trees" at the corners of a rectangle of 3 by 4: the plot is that rectangle
        let corners: [(Double, Double)] = [(0, 0), (3, 0), (0, 4), (3, 4)]
        let distances: [[Double?]] = corners.map { a in corners.map { b in ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1)).squareRoot() } }
        let space = TreeSpace(distances: distances)
        XCTAssertNil(space.message)
        XCTAssertEqual(space.trees, [0, 1, 2, 3])
        for i in 0..<4 {
            for j in 0..<4 {
                let between = hypot(Double(space.points[i].x - space.points[j].x), Double(space.points[i].y - space.points[j].y))
                XCTAssertEqual(between, try XCTUnwrap(distances[i][j]), accuracy: 1e-9, "\(i) and \(j)")
            }
        }
        XCTAssertEqual(space.shares[0], 0.64, accuracy: 1e-9, "the longer side is the first axis")
        XCTAssertEqual(space.shares[1], 0.36, accuracy: 1e-9)
        XCTAssertEqual(TreeSpacePlotView.axisTitle(1, share: space.shares[0]), "Axis 1 (64%)")
        XCTAssertEqual(TreeSpace(distances: distances).points, space.points, "the plot is the same each time")

        // a tree with no distance to the others has no place; fewer than three trees have no plot
        var withStranger = distances.map { $0 + [nil] }
        withStranger.append([nil, nil, nil, nil, 0])
        let fewer = TreeSpace(distances: withStranger)
        XCTAssertEqual(fewer.trees, [0, 1, 2, 3])
        XCTAssertEqual(fewer.leftOut, 1)
        XCTAssertEqual(TreeSpace(distances: [[0, 1], [1, 0]]).message, "A plot needs three trees or more.")
        // trees that are all the same are all at one place
        let same = TreeSpace(distances: Array(repeating: Array(repeating: 0, count: 3), count: 3))
        XCTAssertNil(same.message)
        XCTAssertEqual(Set(same.points.map { "\($0)" }).count, 1)

        // the eigenvalues of a table that is known
        let (values, _) = TreeSpace.eigen(of: [2, 1, 0, 1, 2, 0, 0, 0, 5], size: 3)
        for (value, expected) in zip(values.sorted(), [1.0, 3.0, 5.0]) { XCTAssertEqual(value, expected, accuracy: 1e-9, "\(values)") }

        // in the window: the switch shows the plot in place of the table, and a click selects a tree
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try reader.read(try file("three.tre", "(((A,B),C),(D,E),F);\n(((A,C),B),(D,E),F);\n(((A,D),E),(B,F),C);\n"))
        let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, compare]
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))
        XCTAssertEqual(compare.outlets.map { $0.type }, [.treeDistances], "the distances leave by an outlet of their own")
        let mds = MDSTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(mds)
        XCTAssertEqual(mds.descriptiveName, "MDS Tool")
        XCTAssertNotNil(NSImage(named: mds.name))
        XCTAssertEqual(mds.inlets.map { $0.type }, [.treeDistances, .paupDistances, .alignmentDistances])
        XCTAssertEqual(mds.unresolvedReasons, ["No Compare Trees tool, Compare Alignments tool or Distance Matrix tool is connected to an inlet."])
        XCTAssertFalse(mds.hasDistances)
        let unjoined = MDSWindowController(tool: mds)
        XCTAssertEqual(unjoined.headlineLabel.stringValue, MDSWindowController.noSource)
        XCTAssertFalse(unjoined.copyButton.isEnabled)
        unjoined.close()
        analysis.arrows.append(try XCTUnwrap(Connection(to: mds, from: compare, type: .treeDistances)))
        XCTAssertEqual(mds.unresolvedReasons, [])
        XCTAssertTrue(mds.hasDistances)
        XCTAssertEqual(compare.outlets.map { $0.type }, [.treeDistances, .treeDistances], "another MDS Tool can be joined")
        let window = MDSWindowController(tool: mds)
        defer { window.close() }
        XCTAssertEqual(window.headlineLabel.stringValue, "3 trees, placed by their Robinson–Foulds distances (classical scaling).")
        XCTAssertEqual(window.differenceLabel.stringValue, MDSWindowController.selectTwo("trees"))
        XCTAssertEqual(window.space.trees, [0, 1, 2])
        XCTAssertEqual(window.plotView.sources, ["Read Tree", "Read Tree", "Read Tree"])
        window.plotView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertEqual(window.plotView.places.count, 3)
        XCTAssertEqual(window.plotView.tree(at: window.plotView.places[2]), 2)
        window.plotView.onClick?(2, false)
        XCTAssertEqual(window.differenceLabel.stringValue, "3  Read Tree, tree 3")
        window.plotView.onClick?(0, true)
        XCTAssertEqual(window.selected, [2, 0])
        XCTAssertEqual(window.plotView.selected, IndexSet([0, 2]))
        XCTAssertEqual(window.differenceLabel.stringValue, "Distance 6. " + compare.compare().disagreement(0, 2))
        // the plot follows the kind of distance of the Compare Trees tool
        compare.measure = .pathDifference
        window.reload()
        XCTAssertEqual(window.headlineLabel.stringValue, "3 trees, placed by their Path difference distances (classical scaling).")
        compare.measure = .robinsonFoulds
        let image = try XCTUnwrap(window.plotView.bitmapImageRepForCachingDisplay(in: window.plotView.bounds))
        window.plotView.cacheDisplay(in: window.plotView.bounds, to: image)        // (it draws without failing)

        // saved and read again
        for type in [HelpTopics.ofTools[.mds], HelpTopics.ofTools[.treecompare]] { XCTAssertNotNil(type) }
    }

    /// Many trees are placed as well as few; the non-metric scaling keeps the order of the distances;
    /// and the plot can be copied and saved.
    func testThePlotOfManyTreesItsNonMetricScalingAndItsExport() throws {
        // 200 points on a plane (more than are done by rotations): the plot gives their distances back
        var seed: UInt64 = 12345
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
        let spots = (0..<200).map { _ in (next() * 10, next() * 4) }
        func table(_ spots: [(Double, Double)], _ change: (Double) -> Double = { $0 }) -> [[Double?]] {
            return spots.map { a in spots.map { b in change(hypot(a.0 - b.0, a.1 - b.1)) } }
        }
        let many = TreeSpace(distances: table(spots))
        XCTAssertNil(many.message)
        var worst = 0.0
        for i in 0..<200 { for j in 0..<200 {
            worst = max(worst, abs(hypot(Double(many.points[i].x - many.points[j].x), Double(many.points[i].y - many.points[j].y)) - hypot(spots[i].0 - spots[j].0, spots[i].1 - spots[j].1)))
        } }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertEqual(many.shares[0] + many.shares[1], 1, accuracy: 1e-6)
        XCTAssertGreaterThan(many.shares[0], many.shares[1])

        // distances whose order is that of points on a plane, but which are not their distances:
        // the classical plot is strained, the non-metric one finds the order
        let few = Array(spots.prefix(14))
        let bent = table(few) { $0 * $0 * $0 }
        let classical = TreeSpace(distances: bent)
        XCTAssertNil(classical.stress)
        let ordered = TreeSpace(distances: bent, scaling: .nonMetric)
        let stress = try XCTUnwrap(ordered.stress)
        XCTAssertLessThan(stress, 0.05)
        XCTAssertEqual(ordered.points.count, 14)
        XCTAssertEqual(TreeSpace(distances: bent, scaling: .nonMetric).points, ordered.points, "the plot is the same each time")
        XCTAssertEqual(try XCTUnwrap(TreeSpace(distances: table(few), scaling: .nonMetric).stress), 0, accuracy: 1e-6, "distances of a plane fit as they are")
        XCTAssertEqual(TreeSpacePlotView.axisTitle(1, share: nil), "Axis 1")
        XCTAssertEqual(TreeSpacePlotView.stressText(0.0834), "Stress 0.083")

        // trees that are the same are placed as one, and the plot is what it would be otherwise
        let repeated = (0..<90).map { spots[($0 * $0) % 17] }
        for (distances, name) in [(table(repeated), "plane"), (table(repeated) { $0 * $0 * $0 }, "bent")] {
            for scaling in [TreeScaling.classical, .nonMetric] {
                for dimensions in [2, 3] {
                    let merged = TreeSpace(distances: distances, scaling: scaling, dimensions: dimensions)
                    TreeSpace.mergesSameTrees = false
                    let apart = TreeSpace(distances: distances, scaling: scaling, dimensions: dimensions)
                    TreeSpace.mergesSameTrees = true
                    let what = "\(name), \(scaling), \(dimensions)"
                    XCTAssertEqual(merged.different, Set((0..<90).map { ($0 * $0) % 17 }).count, what)
                    XCTAssertEqual(apart.different, 90, what)
                    XCTAssertEqual(merged.trees, apart.trees, what)
                    let size = max(apart.axes[0].map { abs($0) }.max() ?? 1, 1e-9)
                    for axis in 0..<3 {
                        for tree in 0..<90 { XCTAssertEqual(merged.axes[axis][tree], apart.axes[axis][tree], accuracy: 1e-5 * size, "\(what), axis \(axis), tree \(tree)") }
                        XCTAssertEqual(merged.shares[axis], apart.shares[axis], accuracy: 1e-8, what)
                    }
                    XCTAssertEqual(merged.stress ?? -1, apart.stress ?? -1, accuracy: 1e-6, what)
                    XCTAssertEqual(merged.points[0], merged.points[17], "the same tree is at the same place")
                }
            }
        }

        // more trees than a table has: the table has the distances between the first of them
        XCTAssertEqual(CompareTrees.mostTreesInTable, 2000)
        do {
            let analysis = Analysis()
            keptAnalyses.append(analysis)
            let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
            let two = ["((A:1,B:1):1,C:1,D:1);", "((A:1,C:1):1,B:1,D:1);"]
            try reader.read(try file("more.tre", (0..<2003).map { two[$0 % 2] }.joined(separator: "\n") + "\n"))
            let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
            analysis.tools = [reader, compare]
            analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))
            let window = CompareTreesWindowController(tool: compare)
            defer { window.close() }
            window.reload()
            XCTAssertEqual(window.comparison.labels.count, 2003)
            XCTAssertEqual(window.numberOfRows(in: window.table), 2000)
            XCTAssertEqual(window.table.tableColumns.count, 2001)
            XCTAssertTrue(window.notesLabel.stringValue.hasSuffix("There are too many trees to show all pairwise distances between them in a table. Only the distances between the first 2000 trees are shown. Use the Copy or Export buttons to see all of the distances."), window.notesLabel.stringValue)
            XCTAssertEqual(window.comparison.text.split(separator: "\n").filter { $0.hasPrefix("Read Tree, tree ") }.count, 2003, "all the distances are copied and exported")
        }

        // many trees of a tool: compared quickly, placed, and not worked out again while they are the same
        XCTAssertEqual(CompareTrees.mostTrees, 5000)
        // more trees than that are thinned evenly from the first to the last
        XCTAssertEqual(CompareTrees.kept(of: 7), Array(0..<7))
        XCTAssertEqual(CompareTrees.kept(of: 10, atMost: 4), [0, 2, 5, 7])
        XCTAssertEqual(CompareTrees.kept(of: 12001).count, 5000)
        XCTAssertEqual(CompareTrees.kept(of: 12001).last, 11998)
        // a distance that takes long is worked out for as many trees as there is time for
        XCTAssertEqual(TreeComparison.mostTrees(for: .robinsonFoulds, taxa: 500), Int.max)
        let affordable = TreeComparison.mostTrees(for: .matchingSplit, taxa: 30)
        XCTAssertLessThanOrEqual(Double(affordable * (affordable + 1) / 2) * 27000, TreeComparison.mostWork)
        XCTAssertGreaterThan(Double((affordable + 1) * (affordable + 2) / 2) * 27000, TreeComparison.mostWork)
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let three = ["(((A:1,B:1):1,C:1):1,(D:1,E:1):1,F:1);", "(((A:1,C:1):1,B:1):1,(D:1,E:1):1,F:1);", "(((A:1,D:1):1,E:1):1,(B:1,F:1):1,C:1);"]
        try reader.read(try file("many.tre", (0..<240).map { three[$0 % 3] }.joined(separator: "\n") + "\n"))
        let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, compare]
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))
        for measure in TreeDistanceMeasure.allCases {
            compare.measure = measure
            let comparison = compare.compare()
            XCTAssertEqual(comparison.labels.count, 240)
            XCTAssertEqual(try XCTUnwrap(comparison.distances[0][3]), 0, accuracy: 1e-9, measure.title)
            XCTAssertGreaterThan(try XCTUnwrap(comparison.distances[0][2]), try XCTUnwrap(comparison.distances[0][1]), measure.title)
            XCTAssertEqual(compare.compare().fingerprint, comparison.fingerprint)
            XCTAssertNotEqual(comparison.fingerprint, 0)
        }
        // trees that are the same are compared with the others only once
        compare.measure = .matchingSplit
        XCTAssertEqual(compare.compare().different, 3)
        XCTAssertTrue(compare.compare().lines.contains("The 240 trees have 3 different branching patterns."), "\(compare.compare().lines)")
        compare.measure = .branchScore
        XCTAssertEqual(compare.compare().different, 240, "with branch lengths, no two trees are taken to be the same")
        // with less time, a slow distance is worked out for fewer of the trees, taken evenly:
        // as many as have no more different trees than there is time for
        var kinds: [String] = []
        var shuffle: UInt64 = 7
        for _ in 0..<240 {
            var seven = ["A", "B", "C", "D", "E", "F", "G"]
            for last in stride(from: 6, to: 0, by: -1) {
                shuffle = shuffle &* 6364136223846793005 &+ 1442695040888963407
                seven.swapAt(last, Int(shuffle >> 33) % (last + 1))
            }
            kinds.append("((((\(seven[0]):1,\(seven[1]):1):1,\(seven[2]):1):1,\(seven[3]):1):1,\(seven[4]):1,(\(seven[5]):1,\(seven[6]):1):1);")
        }
        let crowd = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try crowd.read(try file("crowd.tre", kinds.joined(separator: "\n") + "\n"))
        let judge = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [crowd, judge]
        analysis.arrows.append(try XCTUnwrap(Connection(to: judge, from: crowd, type: .treedata)))
        judge.measure = .matchingSplit
        let allTrees = judge.compare()
        XCTAssertEqual(allTrees.labels.count, 240)
        XCTAssertGreaterThan(allTrees.different, 100)
        XCTAssertLessThan(allTrees.different, 240)
        let usualWork = TreeComparison.mostWork
        TreeComparison.mostWork = 343 * 1300        // (time for 50 different trees)
        XCTAssertEqual(TreeComparison.mostTrees(for: .matchingSplit, taxa: 7), 50)
        let fewerTrees = judge.compare()
        TreeComparison.mostWork = usualWork
        XCTAssertLessThan(fewerTrees.labels.count, 240)
        XCTAssertLessThanOrEqual(fewerTrees.different, 50)
        XCTAssertGreaterThan(fewerTrees.different, 25)
        XCTAssertNotNil(fewerTrees.distances[0][1])
        XCTAssertTrue(fewerTrees.lines.contains("Only \(fewerTrees.labels.count) of the 240 trees are compared. They are taken evenly from the first tree to the last."), "\(fewerTrees.lines)")
        // the trees that are left have the distances they had among all the trees
        for (i, label) in fewerTrees.labels.enumerated() {
            let was = try XCTUnwrap(allTrees.labels.firstIndex(of: label))
            XCTAssertEqual(fewerTrees.distances[i][0], allTrees.distances[was][0], label)
        }
        compare.measure = .robinsonFoulds
        XCTAssertEqual(compare.compare().distances[0][2], 6)
        XCTAssertEqual(compare.compare().distances[0][1], 2)

        let mds = MDSTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(mds)
        analysis.arrows.append(try XCTUnwrap(Connection(to: mds, from: compare, type: .treeDistances)))
        let window = MDSWindowController(tool: mds)
        defer { window.close() }
        let settings = MDSSettingsController(tool: mds)
        XCTAssertEqual(settings.scalingPopUp.itemTitles, ["Classical", "Non-metric"])
        XCTAssertTrue(settings.axesPopUp.isEnabled)
        XCTAssertNil(window.space.stress)
        XCTAssertEqual(window.space.trees.count, 240)
        XCTAssertEqual(Set(window.space.points.map { "\(Int(($0.x * 1000).rounded())) \(Int(($0.y * 1000).rounded()))" }).count, 3, "the same trees are at the same place")
        settings.scalingPopUp.selectItem(withTag: TreeScaling.nonMetric.rawValue)
        settings.changed(nil)
        window.reload()
        XCTAssertFalse(settings.axesPopUp.isEnabled, "non-metric scaling has two axes only")
        XCTAssertTrue(window.headlineLabel.stringValue.hasSuffix("(non-metric scaling)."), window.headlineLabel.stringValue)
        XCTAssertEqual(mds.scaling, .nonMetric)
        XCTAssertNotNil(window.space.stress)
        XCTAssertEqual(mds.plot().space.points, window.space.points, "the trees are not placed again while nothing changes")

        // the plot as it is saved and copied
        window.plotView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let pdf = try XCTUnwrap(window.plotData(as: .pdf))
        XCTAssertEqual(String(data: pdf.prefix(4), encoding: .ascii), "%PDF")
        let png = try XCTUnwrap(window.plotData(as: .png))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let places = try XCTUnwrap(String(data: try XCTUnwrap(window.plotData(as: .places)), encoding: .utf8))
        XCTAssertTrue(places.hasPrefix("Tree\tTool\tAxis 1\tAxis 2\nRead Tree, tree 1\tRead Tree\t"), String(places.prefix(80)))
        XCTAssertEqual(places.split(separator: "\n").count, 241)
        window.copyPlot(nil)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), places)
        XCTAssertNotNil(NSPasteboard.general.data(forType: .pdf))

        // saved and read again
        let data = try NSKeyedArchiver.archivedData(withRootObject: mds, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? MDSTool)
        keptAnalyses.append(read.analysis)
        XCTAssertEqual(read.scaling, .nonMetric)
        XCTAssertEqual(read.inlets.map { $0.type }, [.treeDistances, .paupDistances, .alignmentDistances])
    }

    /// The MDS Tool also plots the taxa of a Distance Matrix tool of PAUP*, and how its plot looks can be set.
    func testTheMDSToolPlotsTheTaxaOfADistanceMatrixAndItsLooksCanBeSet() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let mds = MDSTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [distances, mds]
        analysis.arrows.append(try XCTUnwrap(Connection(to: mds, from: distances, type: .paupDistances)))
        XCTAssertEqual(mds.unresolvedReasons, [])
        XCTAssertFalse(mds.hasDistances, "the Distance Matrix tool was not run yet")
        let window = MDSWindowController(tool: mds)
        defer { window.close() }
        XCTAssertTrue(window.headlineLabel.stringValue.contains("no distances yet"), window.headlineLabel.stringValue)
        XCTAssertFalse(window.copyButton.isEnabled)

        // four taxa at the corners of a rectangle of 3 by 4, and a second matrix
        let first = "\tA\tB\tC\tD\nA\t0\t3\t4\t5\nB\t3\t0\t5\t4\nC\t4\t5\t0\t3\nD\t5\t4\t3\t0\n"
        let second = "\tA\tB\tC\nA\t0\t1\t2\nB\t1\t0\t1\nC\t2\t1\t0\n"
        distances.distanceMatrices = [try XCTUnwrap(PaupDistanceMatrix(tabText: first, title: "gene1")), try XCTUnwrap(PaupDistanceMatrix(tabText: second, title: "gene2"))]
        XCTAssertTrue(mds.hasDistances)
        window.reload()
        XCTAssertEqual(window.headlineLabel.stringValue, "4 taxa, placed by their distances (gene1) (classical scaling).")
        XCTAssertEqual(window.space.trees, [0, 1, 2, 3])
        XCTAssertEqual(hypot(Double(window.space.points[0].x - window.space.points[3].x), Double(window.space.points[0].y - window.space.points[3].y)), 5, accuracy: 1e-9)
        XCTAssertEqual(window.differenceLabel.stringValue, MDSWindowController.selectTwo("taxa"))
        window.click(0, extend: false)
        window.click(3, extend: true)
        XCTAssertEqual(window.differenceLabel.stringValue, "The distance between A and D is 5.")
        XCTAssertTrue(window.placesText.hasPrefix("Taxon\tMatrix\tAxis 1\tAxis 2\tAxis 3\nA\tgene1\t"), window.placesText)

        // the settings (the information button): the axes and the names, taken up as they are changed
        var settings = MDSSettingsController(tool: mds)
        XCTAssertEqual(settings.axesPopUp.itemTitles, ["Axis 1 and axis 2", "Axis 1 and axis 3", "Axis 2 and axis 3"])
        window.plotView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let onFirstTwo = window.plotView.places
        settings.axesPopUp.selectItem(at: 1)
        settings.namesCheckbox.state = .on
        settings.changed(nil)
        XCTAssertEqual(mds.axisChoice, 1)
        XCTAssertTrue(mds.showsNames)
        window.reload()
        XCTAssertTrue(window.plotView.showsNames)
        XCTAssertEqual(window.plotView.axisPair.1, 2)
        XCTAssertNotEqual(window.plotView.places, onFirstTwo, "a rectangle is flat: on its third axis the taxa are in a row")
        XCTAssertEqual(Set(window.plotView.places.map { Int($0.y.rounded()) }).count, 1)
        XCTAssertNotNil(window.plotData(as: .pdf))
        // Cancel puts the settings back
        settings.restore()
        XCTAssertEqual(mds.axisChoice, 0)
        XCTAssertFalse(mds.showsNames)
        // the second matrix, from the menu of the matrices
        settings = MDSSettingsController(tool: mds)
        XCTAssertEqual(settings.matrixPopUp.itemTitles, ["gene1", "gene2"])
        settings.matrixPopUp.selectItem(at: 1)
        settings.changed(nil)
        window.reload()
        XCTAssertEqual(mds.matrixIndex, 1)
        XCTAssertEqual(window.headlineLabel.stringValue, "3 taxa, placed by their distances (gene2) (classical scaling).")
        XCTAssertEqual(window.selected, [], "other things are plotted: none is selected")
        // the session of PAUP* makes nothing of the arrow to the MDS Tool
        XCTAssertEqual(distances.outlets.filter { $0.type == .paupDistances }.count, 2, "a free outlet is left for a Criterion tool")

        // how the plot looks
        XCTAssertEqual(window.dotWells.count, 1)
        XCTAssertEqual(window.dotSizeSlider.doubleValue, 8)
        window.backgroundWell.color = .black
        window.looksChanged(window.backgroundWell)
        XCTAssertEqual(mds.background, .black)
        XCTAssertEqual(window.plotView.background, .black)
        window.dotSizeSlider.doubleValue = 14
        window.looksChanged(window.dotSizeSlider)
        XCTAssertEqual(mds.dotSize, 14)
        XCTAssertEqual(window.plotView.dotSize, 14)
        XCTAssertNil(mds.background.flatMap { _ in mds.dotColors["gene2"] }, "moving the slider gives the points no color")
        window.dotWells[0].color = .systemRed
        window.looksChanged(window.dotWells[0])
        XCTAssertEqual(mds.dotColors, ["gene2": .systemRed])
        XCTAssertEqual(window.plotView.color(ofTree: 0), .systemRed)
        window.plotView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertNotNil(window.plotData(as: .png))

        // saved and read again, with its looks
        let data = try NSKeyedArchiver.archivedData(withRootObject: mds, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? MDSTool)
        keptAnalyses.append(read.analysis)
        XCTAssertEqual(read.background, .black)
        XCTAssertEqual(read.dotSize, 14)
        XCTAssertEqual(read.dotColors, ["gene2": .systemRed])
        XCTAssertEqual(read.matrixIndex, 1)

        // the usual looks again
        window.restoreDefaultLooks(nil)
        XCTAssertNil(mds.background)
        XCTAssertEqual(mds.dotSize, 8)
        XCTAssertEqual(mds.dotColors, [:])
        XCTAssertEqual(window.plotView.color(ofTree: 0), TreeSpacePlotView.colors[0])

        // with a Compare Trees tool joined too, the trees are plotted, and the window says so
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try reader.read(try file("three.tre", "(((A,B),C),(D,E),F);\n(((A,C),B),(D,E),F);\n(((A,D),E),(B,F),C);\n"))
        let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [reader, compare]
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: mds, from: compare, type: .treeDistances)))
        window.reload()
        XCTAssertEqual(window.headlineLabel.stringValue, "3 trees, placed by their Robinson–Foulds distances (classical scaling).")
        XCTAssertTrue(window.notesLabel.stringValue.contains("A Distance Matrix tool is connected too"), window.notesLabel.stringValue)
        XCTAssertEqual(MDSSettingsController(tool: mds).matrixPopUp.numberOfItems, 0, "the matrices are not offered while the trees are plotted")
    }

    /// The plot of an MDS Tool can be switched to three dimensions, and turned.
    func testThePlotOfTheMDSToolInThreeDimensionsCanBeTurned() throws {
        // eight taxa at the corners of a box of 2 by 3 by 4
        var corners: [(Double, Double, Double)] = []
        for k in 0..<8 { corners.append((Double(k & 1) * 2, Double((k >> 1) & 1) * 3, Double((k >> 2) & 1) * 4)) }
        func between(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
            return ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1) + (a.2 - b.2) * (a.2 - b.2)).squareRoot()
        }
        let names = (1...8).map { "t\($0)" }
        var text = "\t" + names.joined(separator: "\t") + "\n"
        for (i, name) in names.enumerated() { text += name + "\t" + corners.map { String(between(corners[i], $0)) }.joined(separator: "\t") + "\n" }
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let mds = MDSTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [distances, mds]
        analysis.arrows.append(try XCTUnwrap(Connection(to: mds, from: distances, type: .paupDistances)))
        distances.distanceMatrices = [try XCTUnwrap(PaupDistanceMatrix(tabText: text, title: "box"))]

        // the three axes of the classical scaling give the box back: its sides are 4, 3 and 2
        let space = mds.plot().space
        XCTAssertEqual(space.axes.count, 3)
        for i in 0..<8 { for j in 0..<8 {
            var sum = 0.0
            for axis in 0..<3 { let d: Double = space.axes[axis][i] - space.axes[axis][j]; sum += d * d }
            XCTAssertEqual(sum.squareRoot(), between(corners[i], corners[j]), accuracy: 1e-9)
        } }
        XCTAssertEqual(space.shares[0], 16.0 / 29, accuracy: 1e-9)
        XCTAssertEqual(space.shares[2], 4.0 / 29, accuracy: 1e-9)

        let window = MDSWindowController(tool: mds)
        defer { window.close() }
        window.plotView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertEqual(window.dimensionSwitch.selectedSegment, 0)
        XCTAssertFalse(window.plotView.isThreeDimensional)
        XCTAssertTrue(window.turnHintLabel.isHidden, "a flat plot is not turned")
        XCTAssertEqual(Set(window.plotView.places.map { "\(Int($0.x.rounded())) \(Int($0.y.rounded()))" }).count, 4, "flat: the corners are in pairs, one behind the other")
        window.dimensionSwitch.selectedSegment = 1
        window.dimensionsChanged(nil)
        XCTAssertTrue(mds.isThreeDimensional)
        XCTAssertTrue(window.plotView.isThreeDimensional)
        XCTAssertFalse(window.turnHintLabel.isHidden)
        XCTAssertEqual(window.turnHintLabel.stringValue, MDSWindowController.turnHint)
        XCTAssertEqual(window.headlineLabel.stringValue, "8 taxa, placed by their distances (box) (classical scaling, three dimensions).")
        let before = window.plotView.places
        XCTAssertEqual(Set(before.map { "\(Int($0.x.rounded())) \(Int($0.y.rounded()))" }).count, 8, "turned a little, every corner is seen")
        XCTAssertFalse(MDSSettingsController(tool: mds).axesPopUp.isEnabled, "all three axes are shown")
        // nearer points are drawn larger
        let seen = window.plotView.seenPoints
        let nearest = try XCTUnwrap(seen.max { $0.depth < $1.depth }), farthest = try XCTUnwrap(seen.min { $0.depth < $1.depth })
        XCTAssertGreaterThan(nearest.size, farthest.size)
        // dragging turns the points; they keep their distances from the middle; a double-click brings the first view back
        window.plotView.turn(byDragging: NSSize(width: 80, height: -30))
        XCTAssertNotEqual(window.plotView.places, before)
        let turn = window.plotView.turn
        for row in 0..<3 {
            let a: CGFloat = turn[row * 3], b: CGFloat = turn[row * 3 + 1], c: CGFloat = turn[row * 3 + 2]
            XCTAssertEqual(a * a + b * b + c * c, 1, accuracy: 1e-9, "it is still a rotation")
        }
        window.plotView.resetTurn()
        XCTAssertEqual(window.plotView.places, before)
        // rolled as a ball: what is under the mouse in the middle goes with it, and it is still a rotation
        let middle = NSPoint(x: window.plotView.plotRect.midX, y: window.plotView.plotRect.midY)
        XCTAssertFalse(window.plotView.isOutsideBall(middle))
        window.plotView.turnBall(from: middle, to: NSPoint(x: middle.x + 30, y: middle.y))
        let rolled = window.plotView.turn
        for row in 0..<3 {
            let a: CGFloat = rolled[row * 3], b: CGFloat = rolled[row * 3 + 1], c: CGFloat = rolled[row * 3 + 2]
            XCTAssertEqual(a * a + b * b + c * c, 1, accuracy: 1e-9)
        }
        XCTAssertNotEqual(window.plotView.places, before)
        window.plotView.resetTurn()
        // turned in its plane: every point goes round the middle by the same angle, and none comes nearer or goes farther
        let depths = window.plotView.seenPoints.map { $0.depth }
        let corner = NSPoint(x: window.plotView.plotRect.maxX, y: window.plotView.plotRect.minY)
        XCTAssertTrue(window.plotView.isOutsideBall(corner))
        window.plotView.turnInPlane(from: NSPoint(x: middle.x + 100, y: middle.y), to: NSPoint(x: middle.x, y: middle.y - 100))   // a quarter turn, counter-clockwise
        for (depth, was) in zip(window.plotView.seenPoints.map { $0.depth }, depths) { XCTAssertEqual(depth, was, accuracy: 1e-9) }
        for (now, was) in zip(window.plotView.places, before) {
            XCTAssertEqual(now.x - middle.x, was.y - middle.y, accuracy: 1e-6, "what was below the middle is now to its right")
            XCTAssertEqual(now.y - middle.y, -(was.x - middle.x), accuracy: 1e-6)
        }
        window.plotView.resetTurn()
        // a point is still found where it is seen, and the plot is drawn and saved
        XCTAssertEqual(window.plotView.tree(at: before[5]), 5)
        XCTAssertNotNil(window.plotData(as: .pdf))
        XCTAssertNotNil(window.plotData(as: .png))
        // in three dimensions the share of each axis is in a line under the plot, not at the ends of the axes
        XCTAssertEqual(TreeSpacePlotView.sharesText([0.5, 0.304, 0.1]), "Variation explained: axis 1, 50%; axis 2, 30%; axis 3, 10% (90% in all)")

        // the non-metric scaling is done in three dimensions for this plot, and in two for the flat one
        let settings = MDSSettingsController(tool: mds)
        settings.scalingPopUp.selectItem(withTag: TreeScaling.nonMetric.rawValue)
        settings.changed(nil)
        window.reload()
        XCTAssertEqual(window.space.dimensions, 3)
        let deep = try XCTUnwrap(window.space.stress)
        XCTAssertEqual(deep, 0, accuracy: 1e-6, "a box fits in three dimensions")
        XCTAssertTrue(window.placesText.hasPrefix("Taxon\tMatrix\tAxis 1\tAxis 2\tAxis 3\n"))
        window.dimensionSwitch.selectedSegment = 0
        window.dimensionsChanged(nil)
        XCTAssertEqual(window.space.dimensions, 2)
        XCTAssertGreaterThan(try XCTUnwrap(window.space.stress), deep, "and not in two")
        XCTAssertTrue(window.placesText.hasPrefix("Taxon\tMatrix\tAxis 1\tAxis 2\nt1"))

        // saved and read again
        mds.isThreeDimensional = true
        let data = try NSKeyedArchiver.archivedData(withRootObject: mds, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? MDSTool)
        keptAnalyses.append(read.analysis)
        XCTAssertTrue(read.isThreeDimensional)
    }

    /// The tool compares the trees of every tool joined to its inlet, and is saved with its settings.
    func testTheCompareTreesToolComparesTheTreesOfTheToolsJoinedToIt() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let one = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let two = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try one.read(try file("one.nex", ReadTreeTests.nexus))
        try two.read(try file("two.tre", "(((Human,Gorilla),Chimp),Orangutan,'Hylobates lar');"))
        let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [one, two, compare]
        XCTAssertEqual(compare.unresolvedReasons, ["No tool with trees is connected to its inlet."])
        XCTAssertFalse(compare.hasTrees)
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: one, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: two, type: .treedata)))
        XCTAssertEqual(compare.unresolvedReasons, [])
        XCTAssertTrue(compare.hasTrees)
        let comparison = compare.compare()
        XCTAssertEqual(comparison.labels, ["Read Tree 1, tree 1", "Read Tree 1, tree 2", "Read Tree 2"])
        XCTAssertEqual(comparison.distances.count, 3)
        XCTAssertNotNil(comparison.distances[0][2], "\(compare.entries().entries.map { $0.tree.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted() })")

        // the window: the measures in a menu, a column for each tree, and where two trees differ
        let window = CompareTreesWindowController(tool: compare)
        defer { window.close() }
        let settings = CompareTreesSettingsController(tool: compare)
        XCTAssertEqual(settings.measurePopUp.itemTitles, TreeDistanceMeasure.allCases.map { $0.title })
        XCTAssertEqual(window.explanationLabel.stringValue, TreeDistanceMeasure.robinsonFoulds.explanation)
        XCTAssertEqual(window.table.tableColumns.map { $0.title }, ["Tree", "1", "2", "3"])
        XCTAssertEqual(window.table.numberOfRows, 3)
        XCTAssertEqual(window.differenceLabel.stringValue, CompareTreesWindowController.selectTwo)
        window.table.selectRowIndexes([0, 2], byExtendingSelection: false)
        window.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        XCTAssertEqual(window.differenceLabel.stringValue, comparison.disagreement(0, 2))
        // the settings (the information button) are taken up as they are changed, and Cancel puts them back
        settings.measurePopUp.selectItem(withTag: TreeDistanceMeasure.quartet.rawValue)
        settings.changed(nil)
        XCTAssertEqual(compare.measure, .quartet)
        XCTAssertFalse(settings.rootedCheckbox.isEnabled, "the quartet distance makes nothing of the root")
        XCTAssertEqual(settings.explanationLabel.stringValue, TreeDistanceMeasure.quartet.explanation)
        window.reload()
        XCTAssertTrue(window.headlineLabel.stringValue.contains("Quartet"), window.headlineLabel.stringValue)
        settings.restore()
        XCTAssertEqual(compare.measure, .robinsonFoulds)
        settings.show()
        settings.rootedCheckbox.state = .on
        settings.changed(nil)
        window.reload()
        XCTAssertTrue(compare.rooted)
        XCTAssertTrue(window.headlineLabel.stringValue.hasSuffix("as rooted trees."), window.headlineLabel.stringValue)

        // saved and read again
        let data = try NSKeyedArchiver.archivedData(withRootObject: compare, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let read = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? CompareTrees)
        keptAnalyses.append(read.analysis)
        XCTAssertTrue(read.rooted)
        XCTAssertEqual(read.measure, .robinsonFoulds)
        XCTAssertEqual(read.inlets.map { $0.type }, [.treedata])
        XCTAssertEqual(read.descriptiveName, "Compare Trees Tool")
        XCTAssertNotNil(NSImage(named: read.name))
    }

    /// A Criterion tool that comes after a Distance Matrix tool does not show the settings of how
    /// the distances are worked out, and a Distance Matrix tool not those of how a tree is judged.
    func testATooLShowsOnlyTheDistanceSettingsThatAreItsToSet() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let alone = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        analysis.tools = [distances, criterion, alone]
        for tool in [criterion, alone] {
            tool.options.criterion = PaupOptions.Criteria.distance.rawValue
        }
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: distances, type: .paupDistances)))

        func settings(of tool: Parsimony) throws -> (shown: Set<String>, title: String) {
            let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
            window.tool = tool
            _ = window.window
            defer { window.close() }
            var waiting: [NSViewController] = window.contentViewController.map { [$0] } ?? []
            var page: PaupDistanceOptionsViewController?
            while !waiting.isEmpty, page == nil {
                let controller = waiting.removeFirst()
                _ = controller.view
                page = controller as? PaupDistanceOptionsViewController
                waiting += controller.children + ((controller as? NSTabViewController)?.tabViewItems.compactMap { $0.viewController } ?? [])
            }
            let found = try XCTUnwrap(page, "the page of the distance settings")
            // (the page is in the window, where it finds its tool)
            window.window?.contentView?.addSubview(found.view)
            found.options = tool.options
            found.viewDidAppear()
            return (found.visibleSettings, found.DistanceOptionsBox.title)
        }
        let measure = PaupOptions.distanceKeys(of: .measure), tree = PaupOptions.distanceKeys(of: .tree)
        let afterDistances = try settings(of: criterion)
        XCTAssertEqual(afterDistances.shown.intersection(measure), [], "the distances are those of the Distance Matrix tool")
        XCTAssertFalse(afterDistances.shown.intersection(tree).isEmpty)
        XCTAssertTrue(afterDistances.title.contains("Distance Matrix tool"), afterDistances.title)
        let ofDistances = try settings(of: distances)
        XCTAssertEqual(ofDistances.shown.intersection(tree), [])
        XCTAssertTrue(ofDistances.shown.contains("dsDistance"))
        // a Criterion tool that no Distance Matrix tool is before shows the same: never the distances
        let ofAlone = try settings(of: alone)
        XCTAssertEqual(ofAlone.shown.intersection(measure), [])
        XCTAssertTrue(ofAlone.shown.contains("dsObjective"))
        XCTAssertEqual(ofAlone.title, afterDistances.title)
        XCTAssertTrue(Connector.toolTip(type: .paupCriterion, isOutlet: true).contains("the criterion and its settings"))
        XCTAssertTrue(Connector.toolTip(type: .paupSession, isOutlet: true).contains("the trees and the estimates PAUP* holds"))
    }

    /// The summary of the settings of a Criterion tool that comes after a Distance Matrix tool
    /// has only what is the tool's to set: not the distances, which are the other tool's.
    func testTheSummaryOfACriterionToolLeavesOutTheDistancesOfTheDistanceMatrixTool() throws {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let distances = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .distanceMatrix)
        let criterion = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        analysis.tools = [distances, criterion, search]
        criterion.options.criterion = PaupOptions.Criteria.distance.rawValue
        analysis.arrows.append(try XCTUnwrap(Connection(to: criterion, from: distances, type: .paupDistances)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: criterion, type: criterion.task == .assumptions ? .paupCriterion : .paupSession)))
        distances.options.dsDistance = PaupOptions.DSDistance.JC.rawValue
        XCTAssertEqual(criterion.distancePart, .tree)

        // the window, as the information button of the tool opens it
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = criterion
        _ = controller.view
        let window = controller.parsimonyWindowController
        window.showWindow(nil)
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        var waiting: [NSViewController] = window.contentViewController.map { [$0] } ?? []
        var summaries: [SummaryViewConroller] = []
        while !waiting.isEmpty {
            let page = waiting.removeFirst()
            if let summary = page as? SummaryViewConroller, summary.isViewLoaded, summary.view.window != nil { summaries.append(summary) }
            waiting += page.children
        }
        func labels(_ view: NSView) -> [String] {
            return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { labels($0) }
        }
        let shown = summaries.flatMap { labels($0.view) }.filter { !$0.isEmpty }
        XCTAssertTrue(shown.contains { $0.hasPrefix("Objective:") }, "\(shown)")
        XCTAssertFalse(shown.contains { $0.hasPrefix("Distance:") }, "\(shown)")
        XCTAssertFalse(shown.contains { $0.hasPrefix("Rates:") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.contains("JC") && $0.contains("Distance Matrix tool") }, "the distances are said to be those of the other tool: \(shown)")
    }

    /// The button that goes back to the overview is there only while a page of settings is open.
    func testTheBackButtonOfAPaupWindowIsOnlyOnThePagesOfSettings() throws {
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.paup) as? TablessWindowController)
        _ = window.window
        defer { window.close() }
        let pages = try XCTUnwrap(window.contentVC)
        let overview = try XCTUnwrap(pages.findTabIndexBy(identifierString: "Overview"))
        pages.selectedTabViewItemIndex = overview
        // (as the window is first shown, on the overview)
        window.showWindow(nil)
        let button = try XCTUnwrap(window.backButton)
        XCTAssertEqual(button.toolTip, "Back to the overview")
        XCTAssertTrue(button.isHidden, "nowhere to go back to on the overview")
        let settings = try XCTUnwrap(pages.tabViewItems.indices.first { $0 != overview })
        pages.selectedTabViewItemIndex = settings
        XCTAssertFalse(button.isHidden)
        window.switchToOverview(button)
        XCTAssertEqual(pages.selectedTabViewItemIndex, overview)
        XCTAssertTrue(button.isHidden)
    }

    /// Read Data, Assumptions, Tree Search, Tree Set: the analysis is run, the search tool
    /// gets the trees, and each tool what PAUP* printed for it.
    func testAnAnalysisOfAnAssumptionsToolAndATreeSearchIsRun() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let assumptions = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .assumptions)
        let search = Parsimony(frameOnCanvas: frame, analysis: analysis, task: .search)
        let trees = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, assumptions, search, trees]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: assumptions, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: assumptions, type: assumptions.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: trees, from: search, type: .treedata)))
        assumptions.alignedDataMatrices = data.alignedDataMatrices
        assumptions.options.criterion = PaupOptions.Criteria.likelihood.rawValue
        assumptions.options.setLikelihood("NST", to: "6")
        XCTAssertEqual(assumptions.unresolvedReasons + search.unresolvedReasons, [])

        let runner = AnalysisRunner(analysis: analysis)
        let done = expectation(description: "the analysis has run")
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished)
            done.fulfill()
        }
        wait(for: [done], timeout: 300)
        XCTAssertTrue(assumptions.trees.isEmpty)
        XCTAssertFalse(search.trees.isEmpty)
        XCTAssertEqual(trees.trees.count, search.trees.count)
        XCTAssertNil(search.sessionProblem)
        XCTAssertFalse(assumptions.paupOutput.isEmpty)
        XCTAssertFalse(assumptions.paupOutput.contains("Heuristic search"), assumptions.paupOutput)
        // the search was by likelihood, as the Assumptions tool set it
        XCTAssertTrue(search.paupOutput.contains("Heuristic search"), search.paupOutput)
        XCTAssertTrue(search.paupOutput.contains("likelihood"), search.paupOutput)
        XCTAssertTrue(PaupOutput.results(in: search.paupOutput).contains { $0.hasPrefix("Score of best tree") || $0.hasPrefix("lnL") }, search.paupOutput)
        XCTAssertFalse([assumptions, search].contains { $0.showsWorking })
    }

    /// A session of two tools is run when the analysis is: each tool gets the trees PAUP*
    /// held when its part was done, though only the first has data.
    func testEachToolOfASessionGetsItsTrees() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let first = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let second = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let firstTrees = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let secondTrees = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, first, second, firstTrees, secondTrees]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: first, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: first, type: first.task == .assumptions ? .paupCriterion : .paupSession)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: firstTrees, from: first, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: secondTrees, from: second, type: .treedata)))
        first.alignedDataMatrices = data.alignedDataMatrices
        first.options.searchMethod = PaupOptions.SearchMethod.branchAndBound.rawValue
        second.options.searchMethod = PaupOptions.SearchMethod.heuristic.rawValue
        XCTAssertTrue(second.alignedDataMatrices.isEmpty)

        for turn in 1...2 {
            let done = expectation(description: "the analysis has run (\(turn))")
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { outcome in
                XCTAssertEqual(outcome, .finished)
                done.fulfill()
            }
            wait(for: [done], timeout: 120)
            XCTAssertFalse(runner.isRunning)
            XCTAssertFalse(first.trees.isEmpty)
            XCTAssertFalse(second.trees.isEmpty)
            XCTAssertFalse(first.isSearching || second.isSearching)
            XCTAssertEqual(firstTrees.trees.count, first.trees.count, "run \(turn): the trees of the first tool")
            XCTAssertEqual(secondTrees.trees.count, second.trees.count, "run \(turn): the trees of the second tool")
            XCTAssertEqual(second.trees.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
            XCTAssertEqual(Set(try XCTUnwrap(second.trees.first).taxonNames), ["Human", "Chimp", "Gorilla", "Orangutan", "Gibbon"])
        }
    }

    /// Stop ends PAUP*: a search that would take very long (branch and bound, of random
    /// sequences) is over a moment after the run is stopped, and gives no trees.
    func testStoppingARunEndsPaup() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        var generator = SystemRandomNumberGenerator()
        var text = "#NEXUS\nbegin data;\ndimensions ntax=30 nchar=400;\nformat datatype=dna;\nmatrix\n"
        for taxon in 1...30 {
            text += "t\(taxon) " + String((0..<400).map { _ in "ACGT".randomElement(using: &generator)! }) + "\n"
        }
        text += ";\nend;\n"
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, search, treeSet]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("random.nex", text))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: search, type: .treedata)))
        search.alignedDataMatrices = data.alignedDataMatrices
        search.options.searchMethod = PaupOptions.SearchMethod.branchAndBound.rawValue
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 5
        loop.embeddedNodes = [search]
        analysis.tools.append(loop)

        let runner = AnalysisRunner(analysis: analysis)
        let ended = expectation(description: "the run has ended")
        var outcome: AnalysisRunner.Outcome?
        runner.start { outcome = $0; ended.fulfill() }
        // PAUP* is searching
        let searching = expectation(description: "PAUP* is searching")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { searching.fulfill() }
        wait(for: [searching], timeout: 10)
        XCTAssertNil(outcome, "the search is still being made")
        XCTAssertTrue(search.isSearching)
        XCTAssertEqual(loop.runState, .running(pass: 1, of: 5))
        XCTAssertEqual(loop.canvasLabel(range: "(1,...,5)").text, "i = 1 of 5")
        XCTAssertEqual(loop.runProgress, 0)
        let stopped = Date()
        runner.stop()
        wait(for: [ended], timeout: 20)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertLessThan(Date().timeIntervalSince(stopped), 5)
        XCTAssertFalse(search.isSearching)
        XCTAssertFalse(runner.isRunning)
        XCTAssertTrue(search.trees.isEmpty)
        XCTAssertTrue(treeSet.trees.isEmpty)
        // the loop says where the run stopped, until the loop is edited
        XCTAssertEqual(loop.runState, .stopped(pass: 1, of: 5))
        let label = loop.canvasLabel(range: "(1,...,5)")
        XCTAssertEqual(label.text, "stopped at i = 1 of 5")
        XCTAssertEqual((label.text as NSString).substring(with: NSRange(location: label.italic, length: 1)), "i")
        XCTAssertNil(loop.runProgress)
        loop.upperRange = 4
        XCTAssertEqual(loop.runState, .idle)
        XCTAssertEqual(loop.canvasLabel(range: "(1,...,4)").text, "i \u{2208} (1,...,4)")
    }

    /// A loop inside another: the inner one turns fastest. And what is in a loop: a tool
    /// that lies within its frame, give or take a point.
    func testThePassesOfNestedLoopsAndWhatIsInALoop() {
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let outer = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        let inner = Loop(frameOnCanvas: frame, analysis: analysis, index: "j")
        outer.upperRange = 2
        inner.upperRange = 3
        inner.outerLoop = outer
        // six passes in all: (i, j) = (1,1) (1,2) (1,3) (2,1) (2,2) (2,3)
        XCTAssertEqual((1...6).map { outer.pass(atFlatPass: $0, inner: 3) }, [1, 1, 1, 2, 2, 2])
        XCTAssertEqual((1...6).map { inner.pass(atFlatPass: $0, inner: 1) }, [1, 2, 3, 1, 2, 3])
        outer.runState = .running(pass: 2, of: 2)
        XCTAssertEqual(outer.runProgress, 0.5)

        let loopFrame = NSRect(x: 100, y: 100, width: 200, height: 120)
        XCTAssertTrue(CanvasObjectViewController.frame(NSRect(x: 150, y: 130, width: 50, height: 50), isInside: loopFrame))
        // on the border, a fraction of a point out (as frames on a magnified canvas come to be)
        XCTAssertTrue(CanvasObjectViewController.frame(NSRect(x: 99.6, y: 100, width: 50, height: 50.0000001), isInside: loopFrame))
        XCTAssertTrue(CanvasObjectViewController.frame(NSRect(x: 250.5, y: 170.2, width: 50, height: 50), isInside: loopFrame))
        // half out of the loop, or beside it
        XCTAssertFalse(CanvasObjectViewController.frame(NSRect(x: 275, y: 130, width: 50, height: 50), isInside: loopFrame))
        XCTAssertFalse(CanvasObjectViewController.frame(NSRect(x: 400, y: 130, width: 50, height: 50), isInside: loopFrame))

        XCTAssertEqual(CanvasLoopViewController.count(from: " 250 "), 250)
        XCTAssertNil(CanvasLoopViewController.count(from: "0"))
        XCTAssertNil(CanvasLoopViewController.count(from: "ten"))

        // the count is a whole number from 1 to the most a loop may be given, in digits
        XCTAssertEqual(Loop.count(from: "1000000"), 1_000_000)
        for text in ["", "abc", "-1", "0", "1.5", "1e3", "1,000", "0x10", "1000001", "99999999999999999999"] {
            XCTAssertNil(Loop.count(from: text), text)
            XCTAssertNil(CanvasLoopViewController.count(from: text), text)
        }
        // typed in the window of the loop, it is checked when the field is left
        var typed: AnyObject? = "abc" as NSString
        XCTAssertThrowsError(try inner.validateValue(&typed, forKey: "upperRange")) { error in
            XCTAssertEqual((error as NSError).localizedDescription, "Enter a whole number from 1 to 1,000,000.")
        }
        typed = nil
        XCTAssertThrowsError(try inner.validateValue(&typed, forKey: "upperRange"), "an empty field")
        typed = NSNumber(value: 0)
        XCTAssertThrowsError(try inner.validateValue(&typed, forKey: "upperRange"))
        typed = " 12 " as NSString
        XCTAssertNoThrow(try inner.validateValue(&typed, forKey: "upperRange"))
        XCTAssertEqual(typed as? NSNumber, 12)
        XCTAssertEqual(inner.upperRange, 3, "checking changes nothing")
        // a count beyond the most, in a document saved before the check, is said before a run;
        // the passes of loops inside loops do not overflow
        inner.upperRange = Int.max
        outer.upperRange = Int.max
        XCTAssertTrue(inner.unresolvedReasons.contains("The loop can be passed through 1,000,000 times at most."), "\(inner.unresolvedReasons)")
        inner.upperRange = 3
        outer.upperRange = 2
    }

    /// A bootstrap: the alignment is resampled and searched on each pass of a loop, and the Tree
    /// Set gathers the trees of every pass. Running it again starts the Tree Set afresh.
    func testABootstrapRunAgainStartsItsTreeSetAfresh() throws {
        // (PAUP* is not part of the program: the search is made with the copy chosen in Settings)
        try XCTSkipUnless(PaupLocation.isAvailable, "PAUP* has not been chosen in Settings.")
        let analysis = Analysis()
        keptAnalyses.append(analysis)
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let bootstrap = Bootstrap(frameOnCanvas: frame, analysis: analysis)
        let search = Parsimony.combined(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let loop = Loop(frameOnCanvas: frame, analysis: analysis, index: "i")
        loop.upperRange = 3
        loop.embeddedNodes = [bootstrap, search]
        analysis.tools = [data, bootstrap, search, treeSet, loop]
        data.alignedDataMatrices = try data.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        analysis.arrows.append(try XCTUnwrap(Connection(to: bootstrap, from: data, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: search, from: bootstrap, type: .alignedData)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: search, type: .treedata)))
        data.propagateData()
        // the loop says which pass the run is on, and nothing when the run is over
        var passesShown: [Loop.RunState] = []
        let watching = NotificationCenter.default.addObserver(forName: .loopRunStateDidChange, object: loop, queue: nil) { _ in
            passesShown.append(loop.runState)
        }
        defer {
            NotificationCenter.default.removeObserver(watching)
            XCTAssertEqual(Array(passesShown.prefix(4)), [.running(pass: 1, of: 3), .running(pass: 2, of: 3), .running(pass: 3, of: 3), .idle])
            XCTAssertEqual(loop.runState, .idle)
        }
        var sizes: [Int] = []
        for turn in 1...3 {
            XCTAssertEqual(AnalysisCheck(analysis: analysis).resultsToBeReplaced.contains { $0.tool === treeSet }, turn > 1, "the Tree Set is named among the tools whose results are replaced")
            let done = expectation(description: "the analysis has run (\(turn))")
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { outcome in
                XCTAssertEqual(outcome, .finished)
                done.fulfill()
            }
            wait(for: [done], timeout: 120)
            XCTAssertEqual(search.searchSizes.count, 3, "a search of each of the three replicates")
            XCTAssertEqual(treeSet.trees.count, search.trees.count, "run \(turn): the trees of this run only")
            XCTAssertEqual(treeSet.trees.reduce(0) { $0 + $1.weight }, 3, accuracy: 1e-9, "each replicate counts as one")
            sizes.append(treeSet.trees.count)
            if turn == 2 {
                // the document is closed and opened again between runs
                let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: analysis)) as? Analysis)
                keptAnalyses.append(copy)
                let again = try XCTUnwrap(copy.tools.compactMap { $0 as? TreeSet }.first), searched = try XCTUnwrap(copy.tools.compactMap { $0 as? Parsimony }.first)
                let finished = expectation(description: "the copy has run")
                XCTAssertEqual(again.trees.count, sizes[1])
                // trees the Tree Set no longer knows as those of the search (as a document from before may hold)
                again.sources = [TreeSource()]
                again.treeSourcesMap = Array(repeating: 0, count: again.trees.count)
                let copyRunner = AnalysisRunner(analysis: copy)
                defer { _ = copyRunner }
                copyRunner.start { outcome in
                    XCTAssertEqual(outcome, .finished)
                    finished.fulfill()
                }
                wait(for: [finished], timeout: 120)
                XCTAssertEqual(again.trees.count, searched.trees.count, "a document that was opened again")
                XCTAssertEqual(searched.searchSizes.count, 3)
            }
        }
    }

    /// Trees count by their weights when they are summed up: the equally parsimonious trees of
    /// one bootstrap replicate count as one tree. A weight is kept with the document.
    func testTreesCountByTheirWeights() throws {
        let ab = "((A,B),C,(D,E));", ac = "((A,C),B,(D,E));"
        // three replicates: two found one tree, the third found two trees that disagree
        let trees = try [ab, ab, ab, ac].map { try Tree(newickString: $0) }
        trees[2].weight = 0.5
        trees[3].weight = 0.5
        let consensus = try XCTUnwrap(MajorityRuleConsensus(trees: trees))
        let support = Dictionary(uniqueKeysWithValues: consensus.groups.map { ($0.taxa, $0.frequency) })
        XCTAssertEqual(try XCTUnwrap(support[["D", "E"]]), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(support[["A", "B"]] ?? support[["C", "D", "E"]]), 2.5 / 3, accuracy: 1e-9, "not 3 of 4")
        XCTAssertEqual(consensus.treeCount, 4)
        // unweighted, as before
        let plain = try [ab, ab, ab, ac].map { try Tree(newickString: $0) }
        let counted = try XCTUnwrap(MajorityRuleConsensus(trees: plain))
        XCTAssertTrue(counted.groups.contains { abs($0.frequency - 0.75) < 1e-9 })
        // kept with the document, and by a tree rooted on an outgroup
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: trees[3])) as? Tree)
        XCTAssertEqual(restored.weight, 0.5)
        XCTAssertEqual(trees[3].rooted(onOutgroup: ["E"]).weight, 0.5)
        XCTAssertEqual(plain[0].weight, 1)
    }

    /// Timings of the most trees that are compared (skipped: run it by hand).
    func testTheTimeTheMostTreesTake() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACGUI_TIMING"] != nil, "a timing, run by hand")
        var seed: UInt64 = 99
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        // (trees that are a few changes from one another, as the trees of a chain are)
        func tree(_ taxa: Int) -> String {
            var parts = (0..<taxa).map { "T\($0):\(Double(next(100) + 1) / 100)" }
            for _ in 0..<3 { parts.swapAt(next(taxa), next(taxa)) }
            while parts.count > 3 { let a = parts.remove(at: 0), b = parts.remove(at: 0); parts.append("(\(a),\(b)):\(Double(next(100) + 1) / 100)") }
            return "(" + parts.joined(separator: ",") + ");"
        }
        for taxa in [30, 100] {
            let analysis = Analysis(); keptAnalyses.append(analysis)
            let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
            try reader.read(try file("big\(taxa).tre", (0..<5200).map { _ in tree(taxa) }.joined(separator: "\n") + "\n"))
            let compare = CompareTrees(frameOnCanvas: frame, analysis: analysis)
            analysis.tools = [reader, compare]
            analysis.arrows.append(try XCTUnwrap(Connection(to: compare, from: reader, type: .treedata)))
            for measure in TreeDistanceMeasure.allCases {
                let start = Date()
                compare.measure = measure
                let c = compare.compare()
                print("TIMING taxa \(taxa) \(measure.title): \(c.labels.count) trees, \(c.different) different, \(Date().timeIntervalSince(start)) s; \(c.lines.joined(separator: " | "))")
            }
            compare.measure = .robinsonFoulds
            let c = compare.compare()
            // a sample in which the same trees come again and again: every tree is one of the first 300
            let again = (0..<5000).map { i in (0..<5000).map { j in c.distances[(i * 7919) % 300][(j * 7919) % 300] } }
            for (distances, name) in [(c.distances, "all different"), (again, "300 different")] {
                for scaling in [TreeScaling.classical, .nonMetric] {
                    for merges in [false, true] {
                        TreeSpace.mergesSameTrees = merges
                        let start = Date()
                        let space = TreeSpace(distances: distances, scaling: scaling)
                        print("TIMING taxa \(taxa) scaling \(scaling), \(name), \(merges ? "merged" : "apart"): \(space.different) placed, \(Date().timeIntervalSince(start)) s \(space.message ?? "")")
                    }
                }
            }
            TreeSpace.mergesSameTrees = true
            let start = Date()
            let window = CompareTreesWindowController(tool: compare)
            window.showWindow(nil)
            window.window?.displayIfNeeded()
            print("TIMING taxa \(taxa) table window: \(Date().timeIntervalSince(start)) s; \(window.notesLabel.stringValue)")
            window.close()
        }
    }

    func file(_ name: String, _ text: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static let nexus = """
    #NEXUS
    [ a comment; with a semicolon ]
    Begin taxa;
        Dimensions ntax=5;
        Taxlabels Human Chimp Gorilla Orangutan 'Hylobates lar';
    End;
    Begin trees;
        Translate
            1 Human,
            2 Chimp,
            3 Gorilla,
            4 Orangutan,
            5 'Hylobates lar'
            ;
        tree one = [&U] ((1:0.1,2:0.1)0.95:0.05,3:0.2,(4:0.3,5:0.4)[&posterior=0.8]:0.1);
        tree two = [&R] (((1:0.1,2:0.1):0.1,3:0.2):0.1,(4:0.3,5:0.3):0.1);
    End;
    """

    // MARK: - Files

    func testNewickFiles() {
        let strings = TreeFileReader.newickStrings(in: """
        ((Human:0.1,Chimp:0.1)98:0.05,Gorilla:0.2,(Orangutan:0.3,'Hylobates lar':0.4)node7:0.1);
        ((Human,Chimp),
          (Gorilla,Orangutan), Gibbon)[a comment];
        """)
        XCTAssertEqual(strings, ["((Human:0.1,Chimp:0.1):0.05,Gorilla:0.2,(Orangutan:0.3,Hylobates_lar:0.4):0.1);",
                                 "((Human,Chimp),(Gorilla,Orangutan),Gibbon);"])
        let trees = TreeFileReader.trees(in: strings.joined(separator: "\n"))
        XCTAssertEqual(trees.count, 2)
        XCTAssertEqual(Set(trees[0].taxonNames), ["Human", "Chimp", "Gorilla", "Orangutan", "Hylobates_lar"])
        XCTAssertFalse(trees[0].isRooted)
    }

    func testNexusFilesWithATableOfNames() {
        let trees = TreeFileReader.trees(in: ReadTreeTests.nexus)
        XCTAssertEqual(trees.count, 2)
        for tree in trees {
            XCTAssertEqual(Set(tree.taxonNames), ["Human", "Chimp", "Gorilla", "Orangutan", "Hylobates_lar"])
        }
        XCTAssertFalse(trees[0].isRooted)
        XCTAssertTrue(trees[1].isRooted)
    }

    func testANexusFileThatStartsWithItsTrees() {
        let trees = TreeFileReader.trees(in: "#NEXUS\n\nbegin trees;\ntree Tree_1 = [&R] (((A:1,B:1):1,C:2):1,D:3):0;\nend;\n")
        XCTAssertEqual(trees.count, 1)
        XCTAssertEqual(trees.first?.taxonNames.count, 4)
        XCTAssertEqual(trees.first?.isRooted, true)
    }

    func testTreesSampledByRevBayes() {
        let trace = "Iteration\tPosterior\tLikelihood\tPrior\tpsi\n"
            + "0\t-100.5\t-90.1\t-10.4\t((Human[&index=1]:0.1,Chimp[&index=2]:0.1)[&index=6]:0.05,Gorilla[&index=3]:0.2,(Orangutan[&index=4]:0.3,Gibbon[&index=5]:0.4)[&index=7]:0.1)[&index=8]:0;\n"
            + "10\t-99.5\t-89.1\t-10.4\t((Human[&index=1]:0.1,Gorilla[&index=3]:0.1)[&index=6]:0.05,Chimp[&index=2]:0.2,(Orangutan[&index=4]:0.3,Gibbon[&index=5]:0.4)[&index=7]:0.1)[&index=8]:0;\n"
        let trees = TreeFileReader.trees(in: trace)
        XCTAssertEqual(trees.count, 2)
        XCTAssertEqual(trees.last?.taxonNames.count, 5)
    }

    func testWhatIsNotATreeIsNotRead() throws {
        XCTAssertTrue(TreeFileReader.trees(in: "").isEmpty)
        XCTAssertTrue(TreeFileReader.trees(in: "nothing to see here").isEmpty)
        XCTAssertTrue(TreeFileReader.trees(in: "((A,B),(C,D);").isEmpty)
        XCTAssertTrue(TreeFileReader.trees(in: "#NEXUS\nbegin data;\n matrix\n A ACGT\n ;\nend;").isEmpty)
        XCTAssertEqual(TreeFileReader.newickStrings(in: "(A:x,B:1.0,C:2);"), ["(A,B:1.0,C:2);"])      // a length that is no number is left out
        XCTAssertThrowsError(try TreeFileReader.trees(at: try file("empty.tre", "no trees")))
        XCTAssertThrowsError(try TreeFileReader.trees(at: directory.appendingPathComponent("missing.tre")))
    }

    func testAFolderOfFiles() throws {
        let folder = directory.appendingPathComponent("trees")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "((A,B),C,D);".write(to: folder.appendingPathComponent("a.tre"), atomically: true, encoding: .utf8)
        try "((A,C),B,D);\n((A,D),B,C);".write(to: folder.appendingPathComponent("b.tre"), atomically: true, encoding: .utf8)
        try "not trees".write(to: folder.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try TreeFileReader.trees(at: folder).count, 3)
    }

    /// The files of trees of the tutorials, if they have been put where the tests can read them.
    func testTheTreesOfTheTutorials() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-trees")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(files.isEmpty, "The trees of the tutorials are not at hand.")
        var report = ""
        var unread = 0
        for file in files {
            if let trees = try? TreeFileReader.trees(at: file), let first = trees.first {
                report += "\(file.lastPathComponent): \(trees.count) tree(s), \(first.taxonNames.count) taxa, \(first.isRooted ? "rooted" : "unrooted")\n"
            } else {
                report += "\(file.lastPathComponent): NOT READ\n"
                unread += 1
            }
        }
        try? report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-trees-report.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(unread, 0, report)
    }

    // MARK: - The tool

    func testTheToolReadsAFileAndSaysWhatItHolds() throws {
        let analysis = Analysis(name: "trees")
        let tool = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool]
        XCTAssertEqual(tool.unresolvedReasons, ["No trees have been read in."])
        XCTAssertEqual(tool.summary, "No trees have been read in.")
        XCTAssertTrue(tool.inlets.isEmpty)
        XCTAssertEqual(tool.outlets.map { $0.type }, [.treedata])
        XCTAssertEqual(tool.dataToolType, .treeData)
        XCTAssertEqual(tool.descriptiveName, "Read Tree Tool")
        XCTAssertNotNil(NSImage(named: tool.name))

        try tool.read(try file("primates.nex", ReadTreeTests.nexus))
        XCTAssertEqual(tool.trees.count, 2)
        XCTAssertEqual(tool.fileName, "primates.nex")
        XCTAssertTrue(tool.isResolved)
        XCTAssertEqual(tool.summary, "2 trees from \"primates.nex\", unrooted, of 5 taxa")

        // a file that cannot be read leaves the tool as it was
        XCTAssertThrowsError(try tool.read(try file("bad.tre", "no trees here")))
        XCTAssertEqual(tool.trees.count, 2)
        XCTAssertEqual(tool.fileName, "primates.nex")
    }

    func testReadingAwayFromTheMainThread() throws {
        let analysis = Analysis(name: "trees")
        let tool = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool]
        let read = expectation(description: "read")
        tool.readFromFileURL(try file("one.tre", "((A:1,B:1):1,(C:1,D:1):1);")) { error in
            XCTAssertNil(error)
            read.fulfill()
        }
        wait(for: [read], timeout: 10)
        let failed = expectation(description: "failed")
        tool.readFromFileURL(directory.appendingPathComponent("missing.tre")) { error in
            XCTAssertNotNil(error)
            failed.fulfill()
        }
        wait(for: [failed], timeout: 10)
        XCTAssertEqual(tool.trees.count, 1)
        XCTAssertTrue(tool.treesAreRooted)
    }

    func testATreeSetTakesTheTreesAndTheirReplacements() throws {
        let analysis = Analysis(name: "trees")
        let tool = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, treeSet]
        try tool.read(try file("primates.nex", ReadTreeTests.nexus))

        let connection = try XCTUnwrap(Connection(to: treeSet, from: tool, type: .treedata))
        analysis.arrows.append(connection)
        XCTAssertEqual(treeSet.trees.count, 2)

        // another file: its trees take the place of the first file's
        try tool.read(try file("more.tre", "((A,B),C,D);\n((A,C),B,D);\n((A,D),B,C);"))
        XCTAssertEqual(treeSet.trees.count, 3)
        XCTAssertEqual(treeSet.trees.first?.taxonNames.count, 4)
        try tool.read(try file("one.tre", "((A,B),C,D);"))
        XCTAssertEqual(treeSet.trees.count, 1)
        XCTAssertEqual(treeSet.sources.filter { $0.tool === tool }.count, 1)
    }

    func testTheToolIsSavedAndRestoredWithItsTreesAndConnection() throws {
        let analysis = Analysis(name: "trees")
        let tool = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, treeSet]
        try tool.read(try file("primates.nex", ReadTreeTests.nexus))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: tool, type: .treedata)))

        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let restoredTool = try XCTUnwrap(restored.tools.first as? ReadTree)
        let restoredSet = try XCTUnwrap(restored.tools.last as? TreeSet)
        XCTAssertEqual(restoredTool.trees.count, 2)
        XCTAssertEqual(restoredTool.fileName, "primates.nex")
        XCTAssertEqual(restoredTool.outlets.map { $0.type }, [.treedata])
        XCTAssertEqual(restoredSet.trees.count, 2)

        // after reopening, a new file still replaces the old trees in the Tree Set
        try restoredTool.read(try file("one.tre", "((A,B),C,D);"))
        XCTAssertEqual(restoredSet.trees.count, 1)
    }

    func testTheToolIsOnTheStripOfTools() {
        XCTAssertTrue(ToolType.allCases.contains(.readtree))
        XCTAssertEqual(ToolType(rawValue: "readtree"), .readtree)
        // the four tools that read files are together, at the start of the strip
        XCTAssertEqual(Array(ToolType.allCases.prefix(4)), [.readdata, .readtree, .readtaxa, .readnumbers])
    }

    // MARK: - Taxa with ages (Read Taxa)

    static let taxaTable = """
    taxon\tmin_age\tmax_age
    Human\t0\t0
    Chimp\t0\t0
    Gorilla\t0\t0
    Orangutan\t0\t0
    Gibbon\t0\t0
    Fossil_A\t5.0\t8.0
    Fossil_B\t11.0\t12.0

    """

    static let fossilScript = """
    taxa <- readTaxonData("data/taxa.tsv")
    speciation_rate ~ dnExponential(10)
    extinction_rate ~ dnExponential(10)
    psi ~ dnExponential(10)
    origin_time ~ dnUnif(20.0, 30.0)
    fbd_tree ~ dnFBDP(origin=origin_time, lambda=speciation_rate, mu=extinction_rate, psi=psi, rho=1.0, taxa=taxa)
    """

    func testATableOfTaxaIsReadWithAgesOrRangesOfAges() throws {
        let ranges = try TaxonAge.table(in: ReadTreeTests.taxaTable)
        XCTAssertEqual(ranges.map { $0.name }, ["Human", "Chimp", "Gorilla", "Orangutan", "Gibbon", "Fossil_A", "Fossil_B"])
        XCTAssertEqual(ranges[5].minAge, 5.0)
        XCTAssertEqual(ranges[5].maxAge, 8.0)

        // one age for each taxon, the columns in another order, spaces between them, a comment, old line ends
        let ages = try TaxonAge.table(in: "# sampled at different times\r\nage taxon\r\n0 A\r\n2.5 B\r\n")
        XCTAssertEqual(ages.map { $0.name }, ["A", "B"])
        XCTAssertEqual(ages[1].minAge, 2.5)
        XCTAssertEqual(ages[1].maxAge, 2.5)

        // written and read again
        let again = try TaxonAge.table(in: TaxonAge.tableText(of: ranges))
        XCTAssertEqual(again.map { $0.maxAge }, ranges.map { $0.maxAge })

        // what is not a table of taxa is said to be none
        XCTAssertThrowsError(try TaxonAge.table(in: "((A,B),C);", fileName: "a.tre")) { XCTAssertTrue($0.localizedDescription.contains("a.tre")) }
        XCTAssertThrowsError(try TaxonAge.table(in: "taxon\tage\nA\told\n"))
        XCTAssertThrowsError(try TaxonAge.table(in: "taxon\tage\n"))
    }

    func testTheReadTaxaToolKeepsItsTaxaWhenSaved() throws {
        let analysis = Analysis(name: "taxa")
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        XCTAssertEqual(tool.summary, "No taxa have been read in.")
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        XCTAssertEqual(tool.taxa.count, 7)
        XCTAssertEqual(tool.pastCount, 2)
        XCTAssertTrue(tool.summary.contains("7 taxa from \"taxa.tsv\""), tool.summary)

        // a file that cannot be read leaves what it has
        XCTAssertThrowsError(try tool.read(try file("bad.tsv", "nothing here")))
        XCTAssertEqual(tool.taxa.count, 7)

        // only a taxa outlet goes into the taxa inlet of the Model Tool
        XCTAssertTrue(ToolType.allCases.contains(.readtaxa))
        XCTAssertEqual(tool.outlets.map { $0.type }, [.taxa])
        XCTAssertEqual(model.inlets.filter { $0.type == .taxa }.count, 1)
        XCTAssertTrue(model.inputTaxa.isEmpty)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        XCTAssertEqual(model.inputTaxa.count, 7)

        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let restoredTool = try XCTUnwrap(restored.tools.first as? ReadTaxa)
        let restoredModel = try XCTUnwrap(restored.tools.last as? Model)
        XCTAssertEqual(restoredTool.fileName, "taxa.tsv")
        XCTAssertEqual(restoredTool.taxa.map { $0.name }, tool.taxa.map { $0.name })
        XCTAssertEqual(restoredTool.taxa[5].maxAge, 8.0)
        XCTAssertEqual(restoredModel.inputTaxa.count, 7)
    }

    func testAModelOfFossilsTakesItsTaxaFromTheReadTaxaTool() throws {
        // nothing connected: the model says what it is waiting for
        let bare = Analysis(name: "waiting")
        keptAnalyses.append(bare)
        let waiting = Model(frameOnCanvas: frame, analysis: bare)
        let first = waiting.readRev(ReadTreeTests.fossilScript)
        XCTAssertTrue(first.notes.contains { $0.needsData && $0.reason.contains("Connect a Read Taxa tool") }, first.notesText)

        let analysis = Analysis(name: "fossils")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let imported = model.readRev(ReadTreeTests.fossilScript)
        XCTAssertFalse(imported.notes.contains { $0.reason.contains("Read Taxa") }, imported.notesText)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "fbd_tree" })

        // RevBayes reads the table the model writes, and runs a chain on the tree with its fossils
        let text = try build(model, named: "fossils")
        XCTAssertTrue(text.contains("taxa_read <- readTaxonData("), text)
        XCTAssertTrue(text.contains("taxa=taxa_read"), text)
        // the tree is given the age of its origin, as the script gave it, not the age of its root; psi keeps the name it was given by
        XCTAssertTrue(text.contains("originAge=origin_time"), text)
        XCTAssertFalse(text.contains("rootAge="), text)
        XCTAssertTrue(text.contains("psi=psi"), text)
        XCTAssertFalse(text.contains("addMissingTaxa"), text)
    }

    /// A table of which species each individual is of: the species tree is of the species the script picks out of it.
    func testATableSaysWhichSpeciesEachIndividualIsOf() throws {
        let table = "Taxon\tSpecies\nPandaA\tGiant_Panda\nPandaB\tGiant_Panda\nBrownA\tBrown_Bear\nPolarA\tPolar_Bear\nBrownB\tBrown_Bear\n"
        let taxa = try TaxonAge.table(in: table)
        XCTAssertEqual(taxa.map { $0.name }, ["PandaA", "PandaB", "BrownA", "PolarA", "BrownB"])
        XCTAssertEqual(taxa.map { $0.species }, ["Giant_Panda", "Giant_Panda", "Brown_Bear", "Polar_Bear", "Brown_Bear"])
        XCTAssertEqual(taxa.map { $0.maxAge }, [0, 0, 0, 0, 0])
        // (written for RevBayes with the ages it asks for, and read back the same)
        let written = TaxonAge.tableText(of: taxa)
        XCTAssertTrue(written.hasPrefix("taxon\tspecies\tmin_age\tmax_age\nPandaA\tGiant_Panda\t0.0\t0.0\n"), written)
        XCTAssertEqual(try TaxonAge.table(in: written).map { $0.species }, taxa.map { $0.species })

        let script = """
        taxon_map = readTaxonData("data/species_map.txt")
        species_index = 2
        species_names[1] = taxon_map[1].getSpeciesName()
        taxa[1] = taxon( species_names[1] )
        for (i in 2:taxon_map.size()) {
            t = taxon_map[i]
            if ( species_names.contains( t.getSpeciesName() ) == FALSE ) {
                species_names[species_index] = t.getSpeciesName()
                taxa[species_index] = taxon( species_names[species_index] )
                species_index += 1
            }
        }
        speciation ~ dnUniform(0, 1000)
        speciation.setValue(0.1)
        moves.append( mvScale(speciation, weight=2) )
        species_tree ~ dnBirthDeath(rootAge=1.0, lambda=speciation, mu=0.01, rho=1.0, taxa=taxa)
        moves.append( mvNarrow(species_tree, weight=2.0) )
        moves.append( mvNodeTimeSlideUniform(species_tree, weight=3.0) )
        """
        let analysis = Analysis(name: "species")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("species_map.txt", table))
        XCTAssertTrue(tool.summary.contains("5 taxa") && tool.summary.contains("of 3 species"), tool.summary)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        // RevBayes makes the tree of the three species
        let text = try build(model, named: "species")
        XCTAssertTrue(text.contains("taxa=v(taxon(\"Giant_Panda\"), taxon(\"Brown_Bear\"), taxon(\"Polar_Bear\"))"), text)

        // saved and opened again, the tool still knows the species
        let reopened = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: tool)) as? ReadTaxa)
        XCTAssertEqual(reopened.taxa.map { $0.species }, taxa.map { $0.species })
    }

    func testTheAgesOfTheFossilsAreUncertainWithinTheirRanges() throws {
        let script = ReadTreeTests.fossilScript + """

        fossils = fbd_tree.getFossils()
        for(i in 1:fossils.size())
        {
            t[i] := tmrca(fbd_tree, clade(fossils[i]))
            a_i = fossils[i].getMinAge()
            b_i = fossils[i].getMaxAge()
            F[i] ~ dnUniform(t[i] - b_i, t[i] - a_i)
            F[i].clamp( 0 )
        }
        moves.append( mvFossilTimeSlideUniform(fbd_tree, origin_time, weight=5.0) )
        """
        // without the table of taxa the number of fossils is not known
        let bare = Analysis(name: "waiting")
        keptAnalyses.append(bare)
        let first = Model(frameOnCanvas: frame, analysis: bare).readRev(script)
        XCTAssertTrue(first.notes.contains { $0.needsData }, first.notesText)
        XCTAssertTrue(first.problems.isEmpty, first.notesText)

        let analysis = Analysis(name: "fossil ages")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)

        // a plate over the two fossils, with the age of each and what is known of it
        XCTAssertEqual(model.plates.count, 1)
        XCTAssertEqual(model.plates.first?.upperRange, 2)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "t" })
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "F" })

        // RevBayes takes the fossils from the tree, and the chain moves their ages
        let text = try build(model, named: "fossil-ages")
        XCTAssertTrue(text.contains("clade(fbd_tree.getFossils()[i])"), text)
        XCTAssertTrue(text.contains("fbd_tree.getFossils()[i].getMinAge()"), text)
        XCTAssertTrue(text.contains("fbd_tree.getFossils()[i].getMaxAge()"), text)
        XCTAssertTrue(text.contains("F[i].clamp(0"), text)
        XCTAssertTrue(text.contains("mvFossilTipTimeSlideUniform(fbd_tree, weight=5.0, origin=origin_time)"), text)

        // and the model is read again from what was written
        let second = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(second)
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: tool, type: .taxa)))
        let again = second.readRev(text)
        XCTAssertTrue(again.problems.isEmpty, again.notesText)
        XCTAssertEqual(second.plates.first?.upperRange, 2)
    }

    func testTheLibraryModelOfFossilsAndMorphology() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let entry = try XCTUnwrap(library.model(withID: "FossilizedBirthDeath"))

        // as it comes from the library: drawn, and waiting for the taxa and the data
        let bare = Analysis(name: "waiting")
        keptAnalyses.append(bare)
        let waiting = Model(frameOnCanvas: frame, analysis: bare)
        let first = waiting.readRev(entry.text)
        XCTAssertTrue(first.problems.isEmpty, first.notesText)
        XCTAssertTrue(first.notes.contains { $0.reason.contains("Read Taxa") }, first.notesText)

        // with a table of taxa and characters of the living species: RevBayes runs it
        let analysis = Analysis(name: "fossils and morphology")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis)
            .readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology))
        let second = model.readRev(entry.text)
        XCTAssertTrue(second.notes.isEmpty, second.notesText)
        let text = try build(model, named: "library-fossils")
        XCTAssertTrue(text.contains(".addMissingTaxa(taxa_read)"), text)
        for move in ["mvFossilTipTimeSlideUniform", "mvCollapseExpandFossilBranch", "mvRootTimeSlideUniform"] {
            XCTAssertTrue(text.contains("\(move)(fbd_tree, weight="), "\(move): \(text)")
            XCTAssertTrue(text.contains("origin=origin_time"), text)
        }
    }

    /// A fossilized birth-death process with no ages for its taxa is not written: the model says what it needs.
    func testAModelOfFossilsIsNotWrittenWithoutTheAgesOfTheTaxa() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let entry = try XCTUnwrap(library.model(withID: "FossilizedBirthDeath"))
        func problems(of model: Model) -> [String] {
            do {
                _ = try ModelRevGenerator(model: model, dataDirectory: directory.appendingPathComponent("no-ages")).generate()
            } catch ModelRevError.problems(let list) {
                return list
            } catch {
                return ["\(error)"]
            }
            return []
        }

        // only the characters are connected: the taxa of the alignment have no ages
        let analysis = Analysis(name: "no ages")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model]
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis)
            .readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology))
        _ = model.readRev(entry.text)
        let first = problems(of: model)
        XCTAssertEqual(first.count, 1, "\(first)")
        XCTAssertTrue(first.first?.contains("fbd_tree") == true && first.first?.contains("needs the ages of the taxa") == true
                      && first.first?.contains("Connect a Read Taxa tool") == true, "\(first)")

        // a table in which every taxon is of the present
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("present.tsv", "taxon\tage\nHuman\t0\nChimp\t0\nGorilla\t0\nOrangutan\t0\nGibbon\t0\n"))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let second = problems(of: model)
        XCTAssertEqual(second.count, 1, "\(second)")
        XCTAssertTrue(second.first?.contains("every taxon in the table of the Read Taxa tool has age 0") == true, "\(second)")

        // a table with the fossils: nothing is wrong
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        XCTAssertEqual(problems(of: model), [])
    }

    /// The rate matrix of a library model of morphology has as many states as the characters of the data,
    /// whenever the data is connected.
    func testTheRateMatrixOfMorphologyHasTheStatesOfTheData() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let fourStates = ReadTreeTests.morphology.replacingOccurrences(of: "symbols=\"01\"", with: "symbols=\"0123\"")
            .replacingOccurrences(of: "00110101", with: "00213101").replacingOccurrences(of: "11001010", with: "13002010")
        for id in ["Mk", "Mkv", "Mkv_Gamma"] {
            let entry = try XCTUnwrap(library.model(withID: id))
            // read with no data: the matrix is there, and the model says what it waits for when it is written
            let analysis = Analysis(name: id)
            keptAnalyses.append(analysis)
            let model = Model(frameOnCanvas: frame, analysis: analysis)
            analysis.tools = [model]
            let imported = model.readRev(entry.text)
            XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
            let matrix = try XCTUnwrap(model.nodes.first { $0.parameterName == "Q_morpho" }, id)
            XCTAssertEqual((matrix.constantValue as? TypeBundle)?.valueString, "fnJC(@states@)", id)
            XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory).generate(), id) { error in
                XCTAssertTrue(error.localizedDescription.contains("the number of states comes from the data"), error.localizedDescription)
            }
            // characters with two states are connected after: a matrix of two states
            let reader = ReadData(frameOnCanvas: frame, analysis: analysis)
            model.alignedDataMatrices = try reader.readMatrixDataTask(try file("two.nex", ReadTreeTests.morphology))
            let phyMorpho = try XCTUnwrap(model.nodes.first { $0.parameterName == "phyMorpho" }, id)
            phyMorpho.observedValue = TypeBundle(value: model.dataMatrices[0], type: phyMorpho.node.type, dimension: 0, valueString: "")
            XCTAssertTrue(try build(model, named: "\(id)-two").contains("Q_morpho <- fnJC(2)\n"), id)
            // then characters with four states: a matrix of four, and RevBayes runs the model
            model.alignedDataMatrices = try reader.readMatrixDataTask(try file("four.nex", fourStates))
            phyMorpho.observedValue = TypeBundle(value: model.dataMatrices[0], type: phyMorpho.node.type, dimension: 0, valueString: "")
            XCTAssertTrue(try build(model, named: "\(id)-four").contains("Q_morpho <- fnJC(4)\n"), id)
        }
    }

    func testATreeIsHeldToGroupsOfTaxa() throws {
        let script = """
        taxa <- readTaxonData("data/taxa.tsv")
        speciation_rate ~ dnExponential(10)
        extinction_rate ~ dnExponential(10)
        rho <- 1.0
        psi ~ dnExponential(10)
        origin_time ~ dnUnif(20.0, 30.0)
        tree_dist = dnFBDP(lambda=speciation_rate, mu=extinction_rate, psi=psi, rho=rho, originAge=origin_time, taxa=taxa)
        clade_apes = clade("Human", "Chimp", "Gorilla", "Fossil_A")
        clade_asia = clade("Orangutan", "Gibbon")
        constraints = v(clade_apes, clade_asia)
        timetree ~ dnConstrainedTopology(tree_dist, constraints=constraints)
        age_apes := tmrca(timetree, clade_apes)
        extinct = v("Fossil_A", "Fossil_B")
        pruned_tree := fnPruneTree(timetree, prune=extinct)
        """
        // without the table of taxa the model waits for it
        let bare = Analysis(name: "waiting")
        keptAnalyses.append(bare)
        let first = Model(frameOnCanvas: frame, analysis: bare).readRev(script)
        XCTAssertTrue(first.notes.contains { $0.needsData && $0.reason.contains("Read Taxa") }, first.notesText)
        XCTAssertTrue(first.problems.isEmpty, first.notesText)

        let analysis = Analysis(name: "constraints")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)

        // the tree is drawn as depending on what its prior depends on
        let tree = try XCTUnwrap(model.nodes.first { $0.parameterName == "timetree" })
        let parents = model.edges.filter { $0.to === tree }.compactMap { ($0.from as? ModelNode)?.parameterName }
        for name in ["speciation_rate", "extinction_rate", "psi", "origin_time"] { XCTAssertTrue(parents.contains(name), "\(name): \(parents)") }

        // RevBayes builds the tree with its groups, and a chain runs on it
        let text = try build(model, named: "constraints")
        XCTAssertTrue(text.contains("timetree ~ dnConstrainedTopology(treeDistribution=dnFBDP(lambda=speciation_rate, mu=extinction_rate, psi=psi, rho=1.0, originAge=origin_time, taxa=taxa_read), constraints=v(clade(\"Human\", \"Chimp\", \"Gorilla\", \"Fossil_A\"), clade(\"Orangutan\", \"Gibbon\")))"), text)
        XCTAssertTrue(text.contains("prune=v(\"Fossil_A\", \"Fossil_B\")"), text)
        // a time tree, as its prior gives one: with the moves of a time tree
        XCTAssertEqual(tree.node.type, "TimeTree")
        XCTAssertTrue(text.contains("mvNodeTimeSlideUniform(timetree"), text)
        XCTAssertFalse(text.contains("mvNNI(timetree"), text)

        // and it is read again from what was written
        let second = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(second)
        analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: tool, type: .taxa)))
        let again = second.readRev(text)
        XCTAssertTrue(again.problems.isEmpty, again.notesText)
        XCTAssertNotNil(second.nodes.first { $0.parameterName == "timetree" })
    }

    func testFossilsWithoutSequencesAreAddedToTheAlignment() throws {
        let analysis = Analysis(name: "fossils and sequences")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis)
            .readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        let imported = model.readRev(ReadTreeTests.fossilScript + """

        data <- readDiscreteCharacterData("data/primates.nex")
        data.addMissingTaxa(taxa)
        Q <- fnJC(4)
        clock_rate ~ dnExponential(10)
        seq ~ dnPhyloCTMC(tree=fbd_tree, Q=Q, branchRates=clock_rate, type="DNA")
        seq.clamp(data)
        """)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "seq" }, imported.notesText)

        // the fossils have no sequences: they are added as missing, or the tree and the data would not match
        let text = try build(model, named: "fossils-and-sequences")
        XCTAssertTrue(text.contains(".addMissingTaxa(taxa_read)"), text)
    }

    func testARateForEachBranchCountsTheFossilsThatWereAdded() throws {
        let analysis = Analysis(name: "fossils and branch rates")
        keptAnalyses.append(analysis)
        let tool = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [tool, model]
        try tool.read(try file("taxa.tsv", ReadTreeTests.taxaTable))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: tool, type: .taxa)))
        let matrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        model.alignedDataMatrices = matrices
        let imported = model.readRev(ReadTreeTests.fossilScript + """

        data <- readDiscreteCharacterData("data/primates.nex")
        data.addMissingTaxa(taxa)
        n_taxa <- data.size()
        n_branches <- 2 * n_taxa - 2
        Q <- fnJC(4)
        for (i in 1:n_branches) {
            branch_rates[i] ~ dnExponential(10)
        }
        seq ~ dnPhyloCTMC(tree=fbd_tree, Q=Q, branchRates=branch_rates, type="DNA")
        seq.clamp(data)
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        // as many taxa as the tree has: those with sequences and the fossils of the table without
        let all = Set(matrices[0].taxonNames).union(model.inputTaxa.map { $0.name }).count
        XCTAssertGreaterThan(all, matrices[0].numTaxa, "the table has taxa the alignment lacks")
        let rates = try XCTUnwrap(model.nodes.first { $0.parameterName == "branch_rates" })
        let plate = try XCTUnwrap(model.plates.first { $0.contains(node: rates) })
        XCTAssertEqual(plate.upperRange, 2 * all - 2)

        // RevBayes takes a rate for each branch of the tree
        let text = try build(model, named: "fossils-and-branch-rates")
        XCTAssertTrue(text.contains("for (i in 1:\(2 * all - 2)) {"), text)
    }

    func testEachFileOfTreesIsTheTreeOfItsOwnTool() throws {
        // two trees of different taxa, each in a Read Tree tool: one for the model, one a function is told of
        let analysis = Analysis(name: "two trees")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let hosts = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let parasites = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [hosts, parasites, model]
        try hosts.read(try file("hosts.tre", "((H1:1.0,H2:1.0):1.0,H3:2.0);"))
        try parasites.read(try file("primates.tre", ReadTreeTests.clockTree))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: hosts, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: parasites, type: .treedata)))
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))

        let script = """
        phy_parasite_fn = "data/primates.tre"
        data <- readDiscreteCharacterData("data/primates.nex")
        phy_host <- readTrees("data/hosts.tre")[1]
        phy_parasite <- readBranchLengthTrees(phy_parasite_fn)[1]
        beta[1] ~ dnExp(1)
        beta[2] := beta[1]
        modifier := fnHostSwitchRateModifier(tree=phy_host, gainScale=beta)
        rate ~ dnExponential(10.0)
        Q := fnJC(4)
        seq ~ dnPhyloCTMC(tree=phy_parasite, Q=Q, branchRates=rate, type="DNA")
        seq.clamp(data)
        """
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func node(_ name: String) throws -> ModelNode {
            return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
        }
        // each is the tree of the tool that holds its file, whatever the order the script reads them in
        XCTAssertEqual((try node("phy_host").constantValue as? TypeBundle)?.inputTreeNumber, 1)
        XCTAssertEqual((try node("phy_parasite").constantValue as? TypeBundle)?.inputTreeNumber, 2)
        // and of the kind the script read it as, where the function takes any tree
        XCTAssertEqual(try node("phy_host").node.type, "TimeTree")

        let text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        XCTAssertTrue(text.contains("readTrees(\"\(directory.path)/tree_1.tre\")[1]"), text)
        XCTAssertTrue(text.contains("readBranchLengthTrees(\"\(directory.path)/tree_2.tre\")[1]"), text)

        // the other way round, the files are still matched by their names
        let again = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(again)
        analysis.arrows.append(try XCTUnwrap(Connection(to: again, from: parasites, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: again, from: hosts, type: .treedata)))
        again.readRev(script)
        XCTAssertEqual((again.nodes.first { $0.parameterName == "phy_host" }?.constantValue as? TypeBundle)?.inputTreeNumber, 2)
        XCTAssertEqual((again.nodes.first { $0.parameterName == "phy_parasite" }?.constantValue as? TypeBundle)?.inputTreeNumber, 1)
    }

    func testHistoryMovesAreKeptForAVariableObservedAtTheTips() throws {
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let imported = model.readRev("""
        data <- readDiscreteCharacterData("data/primates.nex")
        phylogeny <- readTrees("data/primates.tre")[1]
        rate ~ dnExponential(10.0)
        Q := fnJC(4)
        X ~ dnPhyloCTMCDASiteIID(tree=phylogeny, Q=Q, branchRates=rate, type="DNA", nSites=10)
        X.clamp(data)
        moves = VectorMoves()
        moves.append( mvScale(rate, weight=1.0) )
        moves.append( mvCharacterHistory(ctmc=X, qmap_site=Q, graph="node", proposal="rejection", weight=5.0) )
        moves.append( mvCharacterHistory(ctmc=X, qmap_site=Q, graph="branch", proposal="rejection", weight=10.0) )
        """)
        XCTAssertTrue(imported.problems.isEmpty, imported.notesText)
        let observed = try XCTUnwrap(model.nodes.first { $0.parameterName == "X" })
        XCTAssertNotNil(observed.observedValue)
        XCTAssertEqual(observed.preferredMoves?.count, 2)
        // the tips are observed; the histories along the branches are still sampled, by the moves of the script
        let text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        let lines = text.components(separatedBy: "\n")
        let clamp = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("X.clamp(") }, text)
        let moves = lines.indices.filter { lines[$0].hasPrefix("moves.append( mvCharacterHistory(X, weight=") && lines[$0].contains("qmap_site=Q") }
        XCTAssertEqual(moves.count, 2, text)
        XCTAssertTrue(moves.allSatisfy { $0 > clamp }, text)
        XCTAssertTrue(lines.contains { $0.contains("graph=\"branch\"") && $0.contains("weight=10.0") }, text)
    }

    func testAValueWorkedOutOnceFromFixedThingsIsAFunctionOfThem() throws {
        let analysis = Analysis(name: "debug")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        let traits = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("traits.nex", ReadTreeTests.traits))
        model.alignedDataMatrices = traits
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        let imported = model.readRev("""
        cont <- readContinuousCharacterData("data/traits.nex")
        tree <- readTrees("data/primates.tre")[1]
        root_age <- tree.rootAge()
        across_species_variance <- cont.var( 1 )
        for (i in 1:2){
          a <- ln(2) / root_age
          alpha[i] ~ dnLognormal(ln(a), 0.587405)
          s <- across_species_variance * 2 * a
          sigma2[i] ~ dnLognormal(ln(s), 0.587405)
        }
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func node(_ name: String) throws -> ModelNode {
            return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
        }
        // the variance of the data is a function of the data; what is worked out from it, in the loop, is defined once
        XCTAssertEqual(try node("across_species_variance").nodeType, .function)
        XCTAssertEqual(try node("s").nodeType, .function)
        XCTAssertNil(model.plates.first { $0.contains(node: try! node("s")) })
        let text = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate().text
        XCTAssertTrue(text.contains("across_species_variance := data_1.var("), text)
        XCTAssertTrue(text.contains("s := s_first * a"), text)
    }

    // MARK: - What a tool says when the pointer is over it

    // MARK: - The tree of an earlier analysis

    static let summaryTreeScript = """
    trees = readTreeTrace("output/horses_iso_Constant.trees", treetype = "clock", burnin = 0.1)
    maptree = mapTree(trace=trees, conditionalAges=TRUE)
    taxa <- maptree.taxa()
    n_taxa <- taxa.size()
    NUM_INTERVALS = ceil((n_taxa - 1) / 2)
    MAX_AGE = maptree.rootAge()
    for (i in 1:NUM_INTERVALS) {
        pop_size[i] ~ dnUniform(0, 1E8 * MAX_AGE)
        pop_size[i].setValue(100000)
        moves.append( mvScale(pop_size[i], lambda=0.1, tune=true, weight=2.0) )
        num_events[i] <- ceil( (n_taxa-1) / NUM_INTERVALS )
    }
    psi ~ dnCoalescentSkyline(theta=pop_size, events_per_interval=num_events, method="events", taxa=taxa)
    psi.clamp(maptree)
    interval_times := psi.getIntervalAges()
    for (i in 1:3) {
        changePoints[i] <- i * ((MAX_AGE)/4)
    }
    watched_times := changePoints
    mymodel = model(psi)
    """

    func testAModelOfTheTreeAnEarlierAnalysisFound() throws {
        // without the tree, the model waits for it and says so
        let (waiting, _) = try modelAnalysis(withData: false, connected: false)
        let first = waiting.readRev(ReadTreeTests.summaryTreeScript)
        XCTAssertTrue(first.problems.isEmpty, first.notesText)
        XCTAssertTrue(first.notes.contains { $0.needsData }, first.notesText)

        // with a Read Tree tool that holds the tree, it is the tree the model is about
        let (model, _) = try modelAnalysis(withData: false, connected: true)
        let second = model.readRev(ReadTreeTests.summaryTreeScript)
        XCTAssertTrue(second.notes.isEmpty, second.notesText)
        let psi = try XCTUnwrap(model.nodes.first { $0.parameterName == "psi" })
        XCTAssertEqual((psi.observedValue as? TypeBundle)?.inputTreeNumber, 1, "the tree is what is observed")
        let sizes = try XCTUnwrap(model.nodes.first { $0.parameterName == "pop_size" })
        XCTAssertEqual(model.plates.first { $0.contains(node: sizes) }?.upperRange, 2, "five taxa: four coalescent events, in two intervals")

        let largest = try XCTUnwrap((sizes.distributionParameters.last as? ModelNode)?.constantValue as? NSNumber, "the age of the root is read off the tree")
        XCTAssertGreaterThan(largest.doubleValue, 0)
        let text = try build(model, named: "summary-tree")
        XCTAssertTrue(text.contains("psi.clamp(tree_1)"), text)
        XCTAssertTrue(text.contains("tree_1 <- readTrees("), text)
    }

    // MARK: - One analysis after another, in one document

    /// The trees one analysis samples, and the tree that sums them up, are what the models of
    /// further analyses in the same document are about; running the document runs them in turn.
    func testAnAnalysisTakesTheTreesOfTheAnalysisBeforeIt() throws {
        let firstScript = """
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        pop_size ~ dnUniform(0, 1000)
        pop_size.setValue(100)
        moves.append( mvScale(pop_size, weight=2.0) )
        psi ~ dnCoalescent(theta=pop_size, taxa=taxa)
        moves.append( mvNarrow(psi, weight=5.0) )
        moves.append( mvNodeTimeSlideUniform(psi, weight=5.0) )
        Q <- fnJC(4)
        seq ~ dnPhyloCTMC(tree=psi, Q=Q, branchRates=0.001, type="DNA")
        seq.clamp(data)
        """
        let sampledScript = """
        treetrace = readTreeTrace("output/primates.trees", treetype = "clock", burnin = 0.25)
        trees = treetrace.getTrees()
        taxa <- trees[1].taxa()
        pop_size ~ dnUniform(0, 1000)
        moves.append( mvScale(pop_size, weight=2.0) )
        tree_prior = dnCoalescent(theta=pop_size, taxa=taxa)
        psi ~ dnEmpiricalSample(tree_prior)
        psi.clamp(trees)
        """
        let analysis = Analysis(name: "one analysis after another")
        keptAnalyses.append(analysis)
        let readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        readData.alignedDataMatrices = try readData.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        let first = Model(frameOnCanvas: frame, analysis: analysis)
        let firstChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        summary.kind = .map
        let second = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [readData, first, firstChain, treeSet, summary, second]
        analysis.arrows = [
            try XCTUnwrap(Connection(to: first, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: firstChain, from: first, type: .purple)),
            try XCTUnwrap(Connection(to: treeSet, from: firstChain, type: .treedata)),
            try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)),
            try XCTUnwrap(Connection(to: second, from: summary, type: .treedata)),
        ]
        XCTAssertTrue(first.readRev(firstScript).notes.isEmpty)
        firstChain.generations = 40
        firstChain.burnin = 0
        firstChain.sampleEvery = 10
        treeSet.burninFraction = 0.25

        // Before the first analysis has run there is no tree: the second model waits for it, and
        // that does not stand in the way of running the document.
        let waiting = second.readRev(ReadTreeTests.summaryTreeScript)
        XCTAssertTrue(waiting.notes.contains { $0.needsData }, waiting.notesText)
        XCTAssertTrue(second.awaitsTreesOfARun)
        XCTAssertTrue(second.unresolvedReasons.isEmpty, "\(second.unresolvedReasons)")
        func run(_ what: String) {
            let check = AnalysisCheck(analysis: analysis)
            XCTAssertTrue(check.canRun, check.report)
            let finished = expectation(description: what)
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { outcome in
                XCTAssertEqual(outcome, .finished, firstChain.log)
                finished.fulfill()
            }
            wait(for: [finished], timeout: 300)
            _ = runner
        }
        run("the first analysis runs")
        let sampled = treeSet.summarizedTrees.count
        XCTAssertGreaterThan(sampled, 1)

        // Now the tree is there. The second model is of the MAP tree; a third is of the sampled trees.
        second.refreshSummaryTreesGiven()
        let given = try XCTUnwrap(summary.givenTree)
        XCTAssertEqual(second.inputTrees.count, 1)
        let read = second.readRev(ReadTreeTests.summaryTreeScript)
        XCTAssertTrue(read.notes.isEmpty, read.notesText)
        XCTAssertEqual((second.nodes.first { $0.parameterName == "psi" }?.observedValue as? TypeBundle)?.inputTreeNumber, 1)
        let third = Model(frameOnCanvas: frame, analysis: analysis)
        let secondChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let thirdChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [third, secondChain, thirdChain]
        analysis.arrows += [
            try XCTUnwrap(Connection(to: third, from: treeSet, type: .treedata)),
            try XCTUnwrap(Connection(to: secondChain, from: second, type: .purple)),
            try XCTUnwrap(Connection(to: thirdChain, from: third, type: .purple)),
        ]
        let readThird = third.readRev(sampledScript)
        XCTAssertTrue(readThird.notes.isEmpty, readThird.notesText)
        let observed = try XCTUnwrap(third.nodes.first { $0.parameterName == "psi" })
        XCTAssertEqual((observed.observedValue as? TypeBundle)?.inputTreeNumbers, Array(1...sampled),
                       "the Tree Set gives its trees without their burn-in: none are left out a second time")
        for chain in [secondChain, thirdChain] {
            chain.generations = 20
            chain.burnin = 0
            chain.sampleEvery = 10
        }

        // The document is run again, with a longer first chain: each analysis after the one it
        // takes its trees from, and with the trees of this run.
        firstChain.generations = 80
        let order = AnalysisCheck(analysis: analysis).executionOrder
        func place(_ tool: ToolObject) -> Int { return order.firstIndex { $0 === tool } ?? -1 }
        XCTAssertLessThan(place(firstChain), place(treeSet))
        XCTAssertLessThan(place(summary), place(secondChain))
        XCTAssertLessThan(place(treeSet), place(thirdChain))
        run("all three analyses run")
        let longer = treeSet.summarizedTrees.count
        XCTAssertGreaterThan(longer, sampled)
        XCTAssertFalse(summary.givenTree === given, "the MAP tree is made anew of the trees of this run")
        XCTAssertTrue(secondChain.log.contains("psi.clamp(tree_1)"), secondChain.log)
        // (the models were read from their scripts again, with the trees of this run)
        let observedNow = try XCTUnwrap(third.nodes.first { $0.parameterName == "psi" })
        XCTAssertFalse(observedNow === observed)
        XCTAssertEqual((observedNow.observedValue as? TypeBundle)?.inputTreeNumbers, Array(1...longer), "all the trees of this run are observed")
        // A model that is no longer as a script made it is not read again: the numbers of its trees are brought up to date.
        third.sourceScript = nil
        treeSet.burninFraction = 0.5
        let fewer = treeSet.summarizedTrees.count
        XCTAssertLessThan(fewer, longer)
        third.refreshSummaryTreesGiven()
        XCTAssertTrue(third.nodes.first { $0.parameterName == "psi" } === observedNow)
        XCTAssertEqual((observedNow.observedValue as? TypeBundle)?.inputTreeNumbers, Array(1...fewer))
        treeSet.burninFraction = 0.25
        third.refreshSummaryTreesGiven()
        XCTAssertEqual((observedNow.observedValue as? TypeBundle)?.inputTreeNumbers, Array(1...longer))
        XCTAssertTrue(thirdChain.log.contains("psi.clamp(trees_1)"), thirdChain.log)
        let written = try String(contentsOf: try XCTUnwrap(thirdChain.outputDirectory).appendingPathComponent("trees_1.trees"), encoding: .utf8)
        XCTAssertEqual(written.split(separator: "\n").count, longer)

        // kept with the document: the tree that is given, and how the trees were counted
        let source = DataSource()
        source.analyses = [analysis]
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: source)) as? DataSource)
        keptAnalyses.append(copy.analyses[0])
        let models = copy.analyses[0].tools.compactMap { $0 as? Model }
        XCTAssertEqual(models.map { $0.inputTrees.count }, [0, 1, longer])
        XCTAssertEqual(models[2].treeLayout, [longer])
    }

    // MARK: - A condition in a loop

    static let relaxedScript = """
    T <- readTrees("data/primates.tre")[1]
    ntips     <- T.ntips()
    nbranches <- 2 * ntips - 2
    data <- readContinuousCharacterData("data/traits.nex")
    moves    = VectorMoves()
    monitors = VectorMonitors()
    tree <- T
    sigma2_root ~ dnLoguniform(1e-5, 1e-1)
    moves.append( mvScale(sigma2_root, weight=1.0) )
    expected_number_of_shifts <- 2
    rate_shift_probability    <- expected_number_of_shifts / nbranches
    sd = 0.578
    rate_shift_distribution = dnLognormal(0, sd)
    for(i in nbranches:1) {
        branch_rate_multiplier[i] ~ dnReversibleJumpMixture(1, rate_shift_distribution, Probability(1 - rate_shift_probability) )
        if ( tree.isRoot( tree.parent(i) ) ) {
           branch_rates[i] := sigma2_root * branch_rate_multiplier[i]
        } else {
           branch_rates[i] := branch_rates[tree.parent(i)] * branch_rate_multiplier[i]
        }
        branch_rate_shift[i] := ifelse( branch_rate_multiplier[i] == 1, 0, 1 )
        moves.append( mvRJSwitch(branch_rate_multiplier[i], weight=1) )
        moves.append( mvScale(branch_rate_multiplier[i], weight=1) )
    }
    num_rate_changes := sum( branch_rate_shift )
    X ~ dnPhyloBrownianREML(tree, branchRates=branch_rates^0.5)
    X.clamp(data)
    if ( fileExists("output/relaxed.state") ) {
        mymcmc.initializeFromCheckpoint("output/relaxed.state")
    }
    """

    /// An analysis samples a tree for each of several genes; the next takes the trees of each gene.
    func testAnAnalysisTakesTheTreesSampledForEachOfSeveralVariables() throws {
        let firstScript = """
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        Q <- fnJC(4)
        for (i in 1:3) {
            gene_tree[i] ~ dnUniformTimeTree(rootAge=1.0, taxa=taxa)
            moves.append( mvNarrow(gene_tree[i], weight=5.0) )
            moves.append( mvNodeTimeSlideUniform(gene_tree[i], weight=5.0) )
            seq[i] ~ dnPhyloCTMC(tree=gene_tree[i], Q=Q, branchRates=0.1, type="DNA")
            seq[i].clamp(data)
        }
        """
        let secondScript = """
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        pop_size ~ dnUniform(0, 1000)
        pop_size.setValue(1)
        moves.append( mvScale(pop_size, weight=2.0) )
        for (i in 1:3) {
            tree_prior[i] = dnCoalescent(theta=pop_size, taxa=taxa)
            psi[i] ~ dnEmpiricalSample(tree_prior[i])
            trace = readTreeTrace("output/genes_" + i + ".trees", treetype="clock", burnin=0.25)
            psi[i].clamp(trace.getTrees())
        }
        """
        let analysis = Analysis(name: "the trees of several variables")
        keptAnalyses.append(analysis)
        let readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        readData.alignedDataMatrices = try readData.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        let first = Model(frameOnCanvas: frame, analysis: analysis)
        let firstChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let second = Model(frameOnCanvas: frame, analysis: analysis)
        let secondChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [readData, first, firstChain, treeSet, second, secondChain]
        analysis.arrows = [
            try XCTUnwrap(Connection(to: first, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: firstChain, from: first, type: .purple)),
            try XCTUnwrap(Connection(to: treeSet, from: firstChain, type: .treedata)),
            try XCTUnwrap(Connection(to: second, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: second, from: treeSet, type: .treedata)),
            try XCTUnwrap(Connection(to: secondChain, from: second, type: .purple)),
        ]
        let readFirst = first.readRev(firstScript)
        XCTAssertTrue(readFirst.notes.isEmpty, readFirst.notesText)
        for chain in [firstChain, secondChain] {
            chain.generations = 40
            chain.burnin = 0
            chain.sampleEvery = 10
            chain.runs = 2
        }
        treeSet.burninFraction = 0.25

        // Before the first analysis has run the second model waits for its trees; the document runs whole all the same.
        let waiting = second.readRev(secondScript)
        XCTAssertTrue(waiting.notes.contains { $0.needsData }, waiting.notesText)
        XCTAssertTrue(second.awaitsTreesOfARun)
        func run(_ what: String) {
            let check = AnalysisCheck(analysis: analysis)
            XCTAssertTrue(check.canRun, check.report)
            let finished = expectation(description: what)
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { outcome in
                XCTAssertEqual(outcome, .finished, firstChain.log + secondChain.log)
                finished.fulfill()
            }
            wait(for: [finished], timeout: 300)
            _ = runner
        }
        run("the document runs")

        // The trees of each gene are held by the Tree Set, by the name of their variable, of both runs.
        XCTAssertEqual(treeSet.traces.map { $0.name }, ["gene_tree[1]", "gene_tree[2]", "gene_tree[3]"])
        let each = try XCTUnwrap(treeSet.traces.first).trees.count
        XCTAssertGreaterThanOrEqual(each, 8)
        XCTAssertEqual(treeSet.traces.map { $0.trees.count }, [each, each, each])
        XCTAssertEqual(treeSet.traces.map { $0.runLengths.count }, [2, 2, 2])
        XCTAssertNotEqual(treeSet.traces[0].trees.last?.newick, treeSet.traces[1].trees.last?.newick)
        // (the set itself shows those of the first)
        XCTAssertEqual(treeSet.trees.count, each)

        // The second model was read again with them: each element is observed to be the trees of its gene, without the burn-in.
        let kept = treeSet.summarizedTrees(of: treeSet.traces[0]).count
        XCTAssertLessThan(kept, each)
        XCTAssertEqual(second.inputTrees.count, 3 * kept)
        let psi = try XCTUnwrap(second.nodes.first { $0.parameterName == "psi" })
        let sets = try XCTUnwrap((psi.observedValue as? TypeBundle)?.inputTreeNumbersByElement)
        XCTAssertEqual(sets, [Array(1...kept), Array((kept + 1)...(2 * kept)), Array((2 * kept + 1)...(3 * kept))])
        let script = try ModelRevGenerator(model: second, dataDirectory: URL(fileURLWithPath: "/tmp/model")).generate()
        XCTAssertEqual(script.treeFiles.count, 3)
        XCTAssertEqual(script.treeFiles[1].0.components(separatedBy: "\n").last, treeSet.traces[1].trees.last?.newick)
        XCTAssertTrue(script.text.contains("trees_1 = readTrees(\"/tmp/model/trees_1_\" + i + \".trees\")"), script.text)
        XCTAssertTrue(script.text.contains("psi[i].clamp(trees_1)"), script.text)
        XCTAssertTrue(secondChain.log.contains("The analysis is complete"), secondChain.log)

        // Saved and opened again, the trees of each gene are still there, and the document runs again.
        let source = DataSource()
        source.analyses = [analysis]
        let reopened = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: source)) as? DataSource)?.analyses.first)
        keptAnalyses.append(reopened)
        let reopenedSet = try XCTUnwrap(reopened.tools.compactMap { $0 as? TreeSet }.first)
        XCTAssertEqual(reopenedSet.traces.map { $0.trees.count }, [each, each, each])
        let reopenedModel = try XCTUnwrap(reopened.tools.compactMap { $0 as? Model }.last)
        XCTAssertEqual(reopenedModel.inputTrees.count, 3 * kept)
        XCTAssertNoThrow(try ModelRevGenerator(model: reopenedModel, dataDirectory: URL(fileURLWithPath: "/tmp/model")).generate())
    }

    /// Sampled trees without a root are given to RevBayes written tip first: dnBranchRateTree gives
    /// a tree no probability if the first group written in it is the one it undoes at the root of
    /// the time tree, although the trees are the same.
    func testSampledTreesWithoutARootAreWrittenTipFirst() throws {
        /// The branches of a tree without a root: the taxa on the side without A, with the length.
        func branches(_ newick: String) throws -> [String: Double] {
            let tree = try Tree(newickString: newick)
            let all = Set(tree.taxonNames)
            var found: [String: Double] = [:]
            var below: [ObjectIdentifier: Set<String>] = [:]
            for node in tree.tSequence {
                let group = node.isLeaf ? [node.name] : node.descendants.reduce(into: Set<String>()) { $0.formUnion(below[ObjectIdentifier($1)] ?? []) }
                below[ObjectIdentifier(node)] = group
                guard node.ancestor != nil else { continue }
                let side = group.contains("A") ? all.subtracting(group) : group
                found[side.sorted().joined(separator: " "), default: 0] += node.branchLength
            }
            return found
        }
        // a tip at the root: it is written first, and nothing else is changed
        let withTip = try Tree(newickString: "((C:1,(D:2,E:3):4):5,A:6,B:7);")
        XCTAssertEqual(withTip.newickTipFirst, "(A:6.0,(C:1.0,(D:2.0,E:3.0):4.0):5.0,B:7.0);")
        // no tip at the root: the same tree, set down from the first node that has one
        let without = try Tree(newickString: "((A:1,B:2):3,(C:4,D:5):6,(E:7,F:8):9);")
        let written = without.newickTipFirst
        XCTAssertEqual(written, "(A:1.0,B:2.0,((C:4.0,D:5.0):6.0,(E:7.0,F:8.0):9.0):3.0);")
        XCTAssertEqual(try branches(written), try branches(without.newick), "the same branches, of the same lengths")
        XCTAssertEqual(try branches(written).count, 9)
        // deeper: the tips are two nodes from the root
        let deep = try Tree(newickString: "(((A:1,B:1):1,(C:1,D:1):1):2,((E:1,F:1):1,(G:1,H:1):1):3,((I:1,J:1):1,(K:1,L:1):1):4);")
        XCTAssertTrue(deep.newickTipFirst.hasPrefix("(A:1.0,B:1.0,"), deep.newickTipFirst)
        XCTAssertEqual(try branches(deep.newickTipFirst), try branches(deep.newick))
        // without lengths; and a tree with a root of its own is written as it is
        XCTAssertEqual(try Tree(newickString: "((C,D),(A,B),(E,F));").newickTipFirst, "(C,D,((A,B),(E,F)));")
        let rooted = try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1);")
        XCTAssertEqual(rooted.newickTipFirst, rooted.newick)
    }

    /// A chain starts from the tree an earlier analysis found, once that tree is given a root and made ultrametric as the script does it.
    func testAChainStartsFromATreeThatIsMadeReadyFirst() throws {
        let firstScript = """
        data <- readDiscreteCharacterData("data/primates.nex")
        taxa <- data.taxa()
        num_branches <- 2 * data.ntaxa() - 3
        topology ~ dnUniformTopology(taxa)
        moves.append( mvNNI(topology, weight=5.0) )
        for (i in 1:num_branches) {
            bl[i] ~ dnExponential(10.0)
            moves.append( mvScale(bl[i]) )
        }
        psi := treeAssembly(topology, bl)
        Q <- fnJC(4)
        seq ~ dnPhyloCTMC(tree=psi, Q=Q, type="DNA")
        seq.clamp(data)
        """
        let secondScript = """
        treetrace = readTreeTrace("output/genes.trees", treetype="non-clock", burnin=0.2)
        taxa = treetrace.getTree(1).taxa()
        n_species <- taxa.size()
        clock_rate_mean ~ dnUniform(0,1E4)
        clock_rate_mean.setValue( 0.1 )
        clock_rate_sd ~ dnUniform(0,1E4)
        clock_rate_sd.setValue( 0.01 )
        clock_rate_ln_mean := ln(clock_rate_mean)
        branch_rate_prior = dnLognormal(clock_rate_ln_mean, clock_rate_sd)
        moves.append( mvScale( clock_rate_mean, weight=3 ) )
        moves.append( mvScale( clock_rate_sd, weight=3 ) )
        root_time ~ dnNormal( mean=42.5,sd=2.5, min=30, max=70)
        root_time.setValue( 42.5 )
        moves.append( mvScale(root_time, weight=2.0) )
        birth_rate ~ dnUniform(0,1E6)
        death_rate ~ dnUniform(0,1E6)
        birth_rate.setValue( ln(n_species/2.0) / root_time )
        death_rate.setValue( birth_rate / 1E4 )
        moves.append( mvScale(birth_rate,lambda=1.0,tune=true,weight=3.0) )
        moves.append( mvScale(death_rate,lambda=1.0,tune=true,weight=3.0) )
        time_tree ~ dnBirthDeath(rootAge=root_time, lambda=birth_rate, mu=death_rate, taxa=taxa)
        unrooted_MAP_tree = readBranchLengthTrees("output/genes_MAP.tre")[1]
        root_index = 2*unrooted_MAP_tree.ntips() - 2
        first_child = unrooted_MAP_tree.getDescendantTaxa( unrooted_MAP_tree.child( root_index, 1 ) )
        unrooted_MAP_tree.reroot( clade(first_child), makeBifurcating=TRUE)
        ultrametric_MAP_tree = unrooted_MAP_tree.makeUltrametric()
        ultrametric_MAP_tree.rescale( root_time / ultrametric_MAP_tree.rootAge() )
        time_tree.setValue( ultrametric_MAP_tree )
        write(file="ultrametric.tre",time_tree)
        time_tree.setValue( readTrees("ultrametric.tre")[1] )
        moves.append( mvNodeTimeSlideUniform(time_tree,weight=n_species) )
        moves.append( mvNarrow(time_tree,weight=n_species) )
        root_branch_fraction ~ dnBeta(1,1)
        moves.append( mvBetaProbability(root_branch_fraction, weight=2.0) )
        phis ~ dnEmpiricalSample( dnBranchRateTree( time_tree, branch_rate_prior, root_branch_fraction ) )
        phis.clamp(treetrace.getTrees())
        """
        let analysis = Analysis(name: "a tree made ready")
        keptAnalyses.append(analysis)
        let readData = ReadData(frameOnCanvas: frame, analysis: analysis)
        readData.alignedDataMatrices = try readData.readMatrixDataTask(try file("primates.nex", MCMCToolTests.alignment))
        let first = Model(frameOnCanvas: frame, analysis: analysis)
        let firstChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        summary.kind = .map
        let second = Model(frameOnCanvas: frame, analysis: analysis)
        let secondChain = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [readData, first, firstChain, treeSet, summary, second, secondChain]
        analysis.arrows = [
            try XCTUnwrap(Connection(to: first, from: readData, type: .alignedData)),
            try XCTUnwrap(Connection(to: firstChain, from: first, type: .purple)),
            try XCTUnwrap(Connection(to: treeSet, from: firstChain, type: .treedata)),
            try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)),
            try XCTUnwrap(Connection(to: second, from: treeSet, type: .treedata)),
            try XCTUnwrap(Connection(to: second, from: summary, type: .treedata)),
            try XCTUnwrap(Connection(to: secondChain, from: second, type: .purple)),
        ]
        let readFirst = first.readRev(firstScript)
        XCTAssertTrue(readFirst.notes.isEmpty, readFirst.notesText)
        for chain in [firstChain, secondChain] {
            chain.generations = 40
            chain.burnin = 0
            chain.sampleEvery = 10
            // (a seed, so that the run is the same each time: with a seed of the moment RevBayes
            // now and then finds no state to start the second chain from, and the test fails)
            chain.seed = 4711
        }
        treeSet.burninFraction = 0.2
        _ = second.readRev(secondScript)
        XCTAssertTrue(second.awaitsTreesOfARun)
        let check = AnalysisCheck(analysis: analysis)
        XCTAssertTrue(check.canRun, check.report)
        let finished = expectation(description: "the document runs")
        let runner = AnalysisRunner(analysis: analysis)
        runner.start { outcome in
            XCTAssertEqual(outcome, .finished, String(secondChain.log.suffix(3000)))
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        _ = runner

        // Read again with the trees there, the model is whole: what is done to the tree is kept with the starting value,
        // and the script's own names for the tree on its way are no variables of the graph.
        let read = second.readRev(secondScript)
        XCTAssertTrue(read.notes.isEmpty, read.notesText)
        let tree = try XCTUnwrap(second.nodes.first { $0.parameterName == "time_tree" })
        XCTAssertEqual(tree.startingValue?.inputTreeNumber, second.inputTrees.count)        // (the MAP tree comes after the sampled trees)
        XCTAssertEqual(tree.startingTreeSteps, [
            "unrooted_MAP_tree = @tree:non-clock@",
            "root_index = 2*unrooted_MAP_tree.ntips() - 2",
            "first_child = unrooted_MAP_tree.getDescendantTaxa( unrooted_MAP_tree.child( root_index, 1 ) )",
            "unrooted_MAP_tree.reroot( clade(first_child), makeBifurcating=TRUE)",
            "ultrametric_MAP_tree = unrooted_MAP_tree.makeUltrametric()",
            "ultrametric_MAP_tree.rescale( root_time / ultrametric_MAP_tree.rootAge() )",
            "@target@.setValue(ultrametric_MAP_tree)",
            "write(@target@, filename=@file@)",
            "@target@.setValue(readTrees(@file@)[1])",
        ])
        for name in ["unrooted_MAP_tree", "ultrametric_MAP_tree", "first_child", "root_index"] {
            XCTAssertNil(second.nodes.first { $0.parameterName == name }, name)
        }
        let script = try ModelRevGenerator(model: second, dataDirectory: URL(fileURLWithPath: "/tmp/model")).generate()
        let text = script.text
        XCTAssertTrue(text.contains(" <- readBranchLengthTrees(\"/tmp/model/tree_"), text)
        XCTAssertTrue(text.contains("unrooted_MAP_tree.reroot( clade(first_child), makeBifurcating=TRUE)\nultrametric_MAP_tree = unrooted_MAP_tree.makeUltrametric()"), text)
        XCTAssertTrue(text.contains("time_tree.setValue(ultrametric_MAP_tree)\nwrite(time_tree, filename=\"/tmp/model/start_time_tree.tre\")\ntime_tree.setValue(readTrees(\"/tmp/model/start_time_tree.tre\")[1])"), text)
        XCTAssertFalse(text.contains("unrooted_MAP_tree <-"), text)
        XCTAssertTrue(secondChain.log.contains("The analysis is complete"), String(secondChain.log.suffix(2000)))
        // the sampled trees are given to RevBayes tip first, so that each of them is counted
        let sampled = try XCTUnwrap(script.treeFiles.first { $0.url.lastPathComponent == "trees_1.trees" }).newick.split(separator: "\n")
        XCTAssertEqual(sampled.count, 4)
        XCTAssertTrue(sampled.allSatisfy { $0.range(of: #"^\([A-Za-z]+:"#, options: .regularExpression) != nil }, "\(sampled)")

        // saved and opened again, the steps are still with the tree
        let source = DataSource()
        source.analyses = [analysis]
        let reopened = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: source)) as? DataSource)?.analyses.first)
        keptAnalyses.append(reopened)
        let reopenedModel = try XCTUnwrap(reopened.tools.compactMap { $0 as? Model }.last)
        XCTAssertEqual(reopenedModel.nodes.first { $0.parameterName == "time_tree" }?.startingTreeSteps.count, 9)

        // A tree that is changed and then taken as a constant: the change is not kept, and the model says so.
        let other = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(other)
        analysis.arrows.append(try XCTUnwrap(Connection(to: other, from: summary, type: .treedata)))
        let changed = other.readRev("""
        fixed = readBranchLengthTrees("output/genes_MAP.tre")[1]
        fixed.rescale(2.0)
        Q <- fnJC(4)
        seq ~ dnPhyloCTMC(tree=fixed, Q=Q, type="DNA")
        """)
        XCTAssertTrue(changed.notes.contains { $0.reason.contains("The tree is changed after it is read") }, changed.notesText)
    }

    /// A matrix of rates a script puts together element by element, in loops with conditions, from other matrices of the model.
    func testAMatrixFilledInLoopsIsKeptAsItIsWritten() throws {
        let script = """
        gamma_0 ~ dnExponential(10.0)
        gamma_1 ~ dnExponential(10.0)
        moves.append( mvScale(gamma_0, lambda=1, weight=1) )
        moves.append( mvScale(gamma_1, lambda=1, weight=1) )
        Q_0 := fnChromosomes(3, gamma_0, gamma_0, gamma_0)
        Q_1 := fnChromosomes(3, gamma_1, gamma_1, gamma_1)
        q_01 ~ dnExponential(10.0)
        q_10 ~ dnExponential(10.0)
        moves.append( mvScale(q_01, lambda=1, weight=1) )
        moves.append( mvScale(q_10, lambda=1, weight=1) )
        s = Q_0[1].size()
        for (i in 1:(2 * s)) {
            for (j in 1:(2 * s)) {
                Q[i][j] := 0.0
            }
        }
        for (i in 1:(2 * s)) {
            for (j in 1:(2 * s)) {
                if (i <= s) {
                    if (j <= s) {
                        if (i != j) {
                            Q[i][j] := abs(Q_0[i][j])
                        }
                    } else {
                        if (i == (j - s)) {
                            Q[i][j] := q_01
                        }
                    }
                } else {
                    if (j <= s) {
                        if (i == (j + s)) {
                            Q[i][j] := q_10
                        }
                    } else {
                        if (i != j) {
                            k = i - s
                            l = j - s
                            Q[i][j] := abs(Q_1[k][l])
                        }
                    }
                }
            }
        }
        Q_b := fnFreeK(Q, rescaled=false)
        """
        let analysis = Analysis(name: "a matrix put together")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model]
        let read = model.readRev(script)
        XCTAssertTrue(read.notes.isEmpty, read.notesText)
        // one variable for the matrix, made from the four it is put together from
        let matrix = try XCTUnwrap(model.nodes.first { $0.parameterName == "Q" })
        let block = try XCTUnwrap(matrix.revBlock)
        // (the size the script works out from one of them is a variable of the model too)
        XCTAssertEqual(Set(block.nodes.compactMap { $0.parameterName }), ["Q_0", "Q_1", "q_01", "q_10", "s"])
        XCTAssertEqual(block.lines.first, "for (i in 1:(2 * s)) {")
        XCTAssertEqual(block.lines.last, "}")
        XCTAssertEqual(block.lines.filter { $0.hasPrefix("for (i in 1:(2 * s)) {") }.count, 2)
        XCTAssertTrue(block.lines.contains("                    Q[i][j] := abs(Q_1[k][l])"), block.lines.joined(separator: "\n"))
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "Q_b" })
        XCTAssertTrue(model.edges.contains { $0.to === matrix && ($0.from as? ModelNode)?.parameterName == "q_10" })
        // RevBayes takes the script the model writes: the lines come after what they are made from, before what uses them
        let text = try build(model, named: "matrix")
        let lines = text.components(separatedBy: "\n")
        let made = try XCTUnwrap(lines.firstIndex(of: "for (i in 1:(2 * s)) {"))
        XCTAssertGreaterThan(made, try XCTUnwrap(lines.firstIndex { $0.hasPrefix("s :=") }))
        XCTAssertGreaterThan(made, try XCTUnwrap(lines.firstIndex { $0.hasPrefix("Q_1 :=") }))
        XCTAssertGreaterThan(made, try XCTUnwrap(lines.firstIndex { $0.hasPrefix("q_10 ~") }))
        XCTAssertLessThan(made, try XCTUnwrap(lines.firstIndex { $0.hasPrefix("Q_b :=") }))
        XCTAssertTrue(text.contains("Q_b := fnFreeK(transition_rates=Q, "), text)

        // saved and opened again, the lines are still with the variable
        let source = DataSource()
        source.analyses = [analysis]
        let reopened = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: source)) as? DataSource)?.analyses.first)
        keptAnalyses.append(reopened)
        let again = try XCTUnwrap(reopened.tools.compactMap { $0 as? Model }.first)
        XCTAssertEqual(again.nodes.first { $0.parameterName == "Q" }?.revBlock?.lines, block.lines)
        XCTAssertNoThrow(try ModelRevGenerator(model: again, dataDirectory: URL(fileURLWithPath: "/tmp/model")).generate())
    }

    func testTheRateOfABranchIsWorkedOutFromTheBranchBelowIt() throws {
        let analysis = Analysis(name: "relaxed")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("traits.nex", ReadTreeTests.traits))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        let imported = model.readRev(ReadTreeTests.relaxedScript)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let rates = try XCTUnwrap(model.nodes.first { $0.parameterName == "branch_rates" })
        XCTAssertEqual(rates.nodeType, .function)
        let alternative = try XCTUnwrap(rates.alternative, "the condition is kept with the variable")
        XCTAssertEqual(alternative.condition, "tree.isRoot(tree.parent(@plate@))")
        XCTAssertEqual(alternative.otherwise, "(branch_rates[tree.parent(@plate@)] * branch_rate_multiplier[@plate@])")
        XCTAssertTrue(alternative.countsDown, "the script counts down, from the root to the tips")
        XCTAssertEqual(Set(alternative.nodes.compactMap { $0.parameterName }), ["tree", "branch_rate_multiplier"])
        // drawn as depending on what either way uses
        let from = Set(model.edges.filter { $0.to === rates }.compactMap { ($0.from as? ModelNode)?.parameterName })
        XCTAssertEqual(from, ["sigma2_root", "branch_rate_multiplier", "tree"])
        let plate = try XCTUnwrap(model.plates.first { $0.contains(node: rates) })
        XCTAssertEqual(plate.upperRange, 8)

        XCTAssertEqual(try XCTUnwrap(model.nodes.first { $0.parameterName == "tree" }).node.type, "TimeTree", "only a tree with a root can be asked which branch is at it")
        let text = try build(model, named: "relaxed")
        XCTAssertTrue(text.contains("for (i in 8:1) {\n    if ( tree.isRoot(tree.parent(i)) ) {\n        branch_rates[i] := sigma2_root * branch_rate_multiplier[i]\n    } else {\n        branch_rates[i] := (branch_rates[tree.parent(i)] * branch_rate_multiplier[i])\n    }\n}"), text)

        // what is written is read back the same, and a saved document keeps the condition
        let again = Model(frameOnCanvas: frame, analysis: analysis)
        again.alignedDataMatrices = model.alignedDataMatrices
        analysis.tools.append(again)
        analysis.arrows.append(try XCTUnwrap(Connection(to: again, from: reader, type: .treedata)))
        let second = again.readRev(text)
        XCTAssertTrue(second.problems.isEmpty, second.notesText)
        XCTAssertEqual(again.nodes.first { $0.parameterName == "branch_rates" }?.alternative?.otherwise, alternative.otherwise)
        let data = try NSKeyedArchiver.archivedData(withRootObject: rates, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? ModelNode)
        XCTAssertEqual(restored.alternative?.condition, alternative.condition)
        XCTAssertEqual(restored.alternative?.countsDown, true)

        // a condition on the index of a short loop is decided for each pass: the passes it holds for define their element
        let other = Model(frameOnCanvas: frame, analysis: analysis)
        let third = other.readRev("for (i in 1:3) {\n    if (i > 1) {\n        x[i] ~ dnExponential(1.0)\n    }\n}\n")
        XCTAssertTrue(third.notes.isEmpty, third.notesText)
        XCTAssertEqual(Set(other.nodes.compactMap { $0.parameterName }.filter { $0.hasPrefix("x[") && $0.hasSuffix("]") }), ["x[2]", "x[3]"])
        // a condition on a variable of the model is still said to be one the graph cannot show
        let fourth = Model(frameOnCanvas: frame, analysis: analysis).readRev("rate ~ dnExponential(1.0)\nif (rate > 1) {\n    y ~ dnExponential(1.0)\n}\n")
        XCTAssertTrue(fourth.problems.contains { $0.reason.contains("Conditions (if)") }, fourth.notesText)
    }

    // MARK: - The number of states, and histories of a character

    static let stateDependentScript = """
    T <- readTrees("data/primates.tre")[1]
    ntips <- T.ntips()
    nbranches <- 2 * ntips - 2
    cont <- readContinuousCharacterData("data/traits.nex")
    disc <- readDiscreteCharacterData("data/morphology.nex")
    cont.excludeCharacter(3)
    nchar <- cont.nchar()
    disc.excludeAll()
    disc.includeCharacter(1)
    num_disc_states <- disc.getStateDescriptions().size()
    moves    = VectorMoves()
    monitors = VectorMonitors()
    tree <- T
    Q <- fnJC(num_disc_states)
    lambda ~ dnLoguniform(1e-3, 2)
    moves.append( mvScale(lambda, weight=1.0) )
    X ~ dnPhyloCTMCDASiteIID(tree, Q, branchRates=lambda, type="Standard", nSites=1)
    X.setValue(disc)
    moves.append( mvCharacterHistory(ctmc=X, qmap_site=Q, graph="node",   proposal="rejection", weight=20.0) )
    moves.append( mvCharacterHistory(ctmc=X, qmap_site=Q, graph="branch", proposal="rejection", weight=20.0) )
    for(i in 1:nbranches) {
        num_changes[i] := sum(X.numCharacterChanges(i))
    }
    total_num_changes := sum(num_changes)
    beta ~ dnLoguniform(1e-3, 1)
    moves.append( mvScale(beta, weight=1.0) )
    concentration <- 1.0
    proportional_zeta ~ dnDirichlet( rep(concentration, num_disc_states) )
    moves.append( mvBetaSimplex(proportional_zeta, weight=1.0) )
    zeta := proportional_zeta * num_disc_states
    for(i in 1:nbranches) {
        state_branch_rate[i] := sum(X.relativeTimeInStates(i,1) * zeta)
    }
    branch_rates := state_branch_rate * beta
    R <- diagonalMatrix(nchar)
    Y ~ dnPhyloMultivariateBrownianREML(tree, branchRates=branch_rates^0.5, rateMatrix=R)
    Y.clamp(cont)
    """

    func testTheRatesOfBranchesDependOnTheHistoryOfACharacter() throws {
        let analysis = Analysis(name: "state dependent")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        let traits = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("traits.nex", ReadTreeTests.traits))
        let morphology = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology))
        model.alignedDataMatrices = traits + morphology
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        let imported = model.readRev(ReadTreeTests.stateDependentScript)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func node(_ name: String) throws -> ModelNode {
            return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
        }
        // the number of states is counted in the data
        XCTAssertEqual((try node("num_disc_states").constantValue as? NSNumber)?.intValue, 2)
        // the histories start from the data, along a tree with a root
        XCTAssertTrue(try node("X").startingValue?.value is DataMatrix)
        XCTAssertNil(try node("X").observedValue)
        XCTAssertEqual(try node("tree").node.type, "TimeTree")
        // a method called for each branch is kept as it is written, and drawn as depending on the variable
        let changes = try node("num_changes")
        XCTAssertEqual((changes.distributionParameters.first as? RevLiteral)?.text, "X.numCharacterChanges(@plate@)")
        XCTAssertTrue(model.edges.contains { $0.to === changes && ($0.from as? ModelNode)?.parameterName == "X" })
        // a constant RevBayes makes with a function is kept as its text
        XCTAssertEqual((try node("R").constantValue as? TypeBundle)?.valueString, "diagonalMatrix(2)")
        // the move is told of the rate matrix
        XCTAssertTrue((try node("X").preferredMoves ?? []).contains { $0.revName == "mvCharacterHistory" && $0.options.contains("qmap_site=Q") })

        let text = try build(model, named: "state-dependent")
        XCTAssertTrue(text.contains("X.setValue(data_"), text)
        XCTAssertTrue(text.contains("tree_1 <- readTrees("), text)
        XCTAssertTrue(text.contains("num_changes[i] := sum(x=X.numCharacterChanges(i))"), text)
        XCTAssertTrue(text.contains("R <- diagonalMatrix(2)"), text)

        // without the data, the model waits for it
        let bare = Model(frameOnCanvas: frame, analysis: analysis)
        let waiting = bare.readRev(ReadTreeTests.stateDependentScript)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notes.contains { $0.needsData }, waiting.notesText)
    }

    static let bisseScript = """
    observed_phylogeny <- readTrees("data/primates.tre")[1]
    data <- readCharacterData("data/morphology.nex")
    num_states <- 2
    root <- observed_phylogeny.rootAge()
    moves = VectorMoves()
    for (i in 1:num_states) {
        speciation[i] ~ dnLoguniform(1E-6, 1E2)
        speciation[i].setValue(0.5)
        moves.append( mvScale(speciation[i], weight=1.0) )
        extinction[i] ~ dnLoguniform(1E-6, 1E2)
        extinction[i].setValue(0.05)
        moves.append( mvScale(extinction[i], weight=1.0) )
    }
    for (i in 1:(num_states * (num_states - 1))) {
        q[i] ~ dnExp(10.0)
        moves.append( mvScale(q[i], weight=1.0) )
    }
    rate_matrix := fnFreeK(q, rescaled=false)
    root_frequencies ~ dnDirichlet(rep(1, num_states))
    moves.append( mvDirichletSimplex(root_frequencies, weight=2) )
    timetree ~ dnCDBDP(rootAge=root, lambda=speciation, mu=extinction, Q=rate_matrix, pi=root_frequencies, rho=1.0)
    timetree.clamp( observed_phylogeny )
    timetree.clampCharData( data )
    mymodel = model(timetree)
    """

    func testATreeCarriesACharacterObservedAtItsTips() throws {
        let analysis = Analysis(name: "bisse")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        let morphology = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology))
        model.alignedDataMatrices = morphology
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        let imported = model.readRev(ReadTreeTests.bisseScript)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let tree = try XCTUnwrap(model.nodes.first { $0.parameterName == "timetree" })
        // the tree is observed, and so is the character it carries
        XCTAssertNotNil((tree.observedValue as? TypeBundle)?.inputTreeNumber)
        XCTAssertEqual(tree.observedCharacters?.template, "@0@")
        XCTAssertTrue(tree.observedCharacters?.matrices.first === morphology[0])

        let text = try build(model, named: "bisse")
        let lines = text.components(separatedBy: "\n")
        let clamp = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("timetree.clamp(tree_") }, text)
        XCTAssertEqual(lines[clamp + 1], "timetree.clampCharData(data_1)", text)

        // it is kept with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: tree)) as? ModelNode)
        XCTAssertEqual(copy.observedCharacters?.template, "@0@")

        // without the data, the model waits for it
        let bare = Model(frameOnCanvas: frame, analysis: analysis)
        let waiting = bare.readRev(ReadTreeTests.bisseScript)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notes.contains { $0.needsData && $0.reason.contains("character of timetree") }, waiting.notesText)
    }

    static let startingValuesScript = """
    observed_phylogeny <- readTrees("data/primates.tre")[1]
    moves = VectorMoves()
    for (i in 1:2) {
        speciation[i] ~ dnLoguniform(1E-6, 1E2)
        speciation[i].setValue( ln(367.0/2.0) / observed_phylogeny.rootAge() )
        moves.append( mvScale(speciation[i], weight=1.0) )
        extinction[i] ~ dnLoguniform(1E-6, 1E2)
        extinction[i].setValue( speciation[i] / 10.0 )
        moves.append( mvScale(extinction[i], weight=1.0) )
    }
    rate_pr := observed_phylogeny.treeLength() / 10
    q ~ dnExponential(rate_pr)
    moves.append( mvScale(q, weight=1.0) )
    root_age <- observed_phylogeny.rootAge()
    scaled ~ dnUniform(0, root_age)
    moves.append( mvSlide(scaled, weight=1.0) )
    for (i in 1:2) {
        diversification[i] := speciation[i] - extinction[i]
    }
    total := sum(diversification)
    spread := q + scaled
    y ~ dnNormal(total, spread)
    moves.append( mvSlide(y, weight=1.0) )
    mymodel = model(q)
    """

    func testAMatrixOfDistancesIsReadFromItsFileAndObserved() throws {
        let analysis = Analysis(name: "distances")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        // (six taxa: the RevBayes this is built with reads the fourth taxon's distance to the sixth while it
        // works out the probability, a leftover of its authors' looking for a fault, and stops with fewer)
        try reader.read(try file("six.tree", "(((A:0.1,B:0.1):0.2,(C:0.15,D:0.15):0.15):0.1,(E:0.2,F:0.2):0.2);"))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        // the Read Numbers tool keeps both matrices as they are, and shows them with the taxa as titles
        let names = ["A", "B", "C", "D", "E", "F"]
        func matrix(_ value: (Int, Int) -> Double) -> String {
            return "6\n" + names.indices.map { i in names[i] + "\t" + names.indices.map { j in i == j ? "0.0" : String(value(i, j)) }.joined(separator: "\t") }.joined(separator: "\n") + "\n"
        }
        let distances = matrix { i, j in i / 2 == j / 2 ? 0.2 : (max(i, j) < 4 ? 0.5 : 0.8) }
        let variances = matrix { _, _ in 0.01 }
        XCTAssertEqual(KeptFile.kind(of: distances), .distanceMatrix)
        XCTAssertNil(KeptFile.kind(of: "4\nA\t0.0\t0.2\nB\t0.2\t0.0\n"), "not as many lines as it says")
        let numbers = ReadNumbers(frameOnCanvas: frame, analysis: analysis)
        numbers.numberData.append(data: try numbers.readNumberDataTask(try file("distances.txt", distances)))
        numbers.numberData.append(data: try numbers.readNumberDataTask(try file("variances.txt", variances)))
        XCTAssertEqual(numbers.numberData.keptFiles.map { $0.kind }, [.distanceMatrix, .distanceMatrix])
        let shown = try XCTUnwrap(numbers.numberData.keptFiles.first).tableToShow
        XCTAssertEqual(shown.header, ["Taxon", "A", "B", "C", "D", "E", "F"])
        XCTAssertEqual(shown.cellTexts?.count, 6)
        XCTAssertEqual(shown.cellTexts?[2], ["C", "0.5", "0.5", "0.0", "0.2", "0.8", "0.8"])
        analysis.tools.append(numbers)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: numbers, type: .readnumbers)))

        // a tree whose distances between tips are observed, with their variances
        let imported = model.readRev("""
        tree <- readTrees("data/six.tree")[1]
        taxa <- tree.taxa()
        D <- readDistanceMatrix("data/distances.txt")
        V <- readDistanceMatrix("data/variances.txt")
        psi ~ dnUniformTopologyBranchLength(taxa, branchLengthDistribution=dnExponential(10.0))
        x ~ dnPhyloDistanceGamma(tree=psi, distanceMatrix=D, varianceMatrix=V, names=D.names())
        x.clamp(D)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(model.fileInputs.map { "\($0.name) \($0.fileName)" }.sorted(), ["D distances.txt", "V variances.txt"])
        let observed = try XCTUnwrap(model.nodes.first { $0.parameterName == "x" })
        XCTAssertEqual(observed.distribution?.revName, "dnPhyloDistanceGamma")
        XCTAssertEqual((observed.observedValue as? TypeBundle)?.valueString, "D")
        XCTAssertTrue(observed.distributionParameters.contains { ($0 as? RevLiteral)?.text == "D.names()" })

        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("D <- readDistanceMatrix(\"\(directory.appendingPathComponent("distances.txt").path)\")"), written.text)
        XCTAssertTrue(written.text.contains("x.clamp(D)"), written.text)
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        try written.writeTreeFiles()
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let scriptFile = directory.appendingPathComponent("distances.Rev")
        try ("clear()\n" + written.text + "\nmymodel = model(psi)\ncheck <- x.lnProbability()\n").write(to: scriptFile, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(scriptFile.path)\")")
        bridge.sendParser("check2 <- check + 0")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)
    }

    func testConstraintsOnTheOrderOfNodeAgesAreReadFromTheirFile() throws {
        let analysis = Analysis(name: "node order")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("time.tree", ReadTreeTests.clockTree))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        let script = """
        tree <- readTrees("data/time.tree")[1]
        taxa <- tree.taxa()
        constraints <- readRelativeNodeAgeConstraints(file="data/constraints.txt")
        birth_rate ~ dnExp(1)
        root_time ~ dnUniform(1.0, 20.0)
        psi ~ dnConstrainedNodeOrder(dnBDP(lambda=birth_rate, mu=0.0, rho=1.0, rootAge=root_time, samplingStrategy="uniform", condition="survival", taxa=taxa), constraints)
        psi.setValue(tree)
        """
        // without the file, the script waits for it
        let waiting = model.readRev(script)
        XCTAssertTrue(waiting.notes.contains { $0.needsData && $0.reason.contains("constraints.txt") }, waiting.notesText)

        // the Read Numbers tool keeps the file as it is: four names to a line
        let text = "Human\tGorilla\tHuman\tChimp\nOrangutan\tGibbon\tHuman\tChimp\n"
        XCTAssertEqual(KeptFile.kind(of: text), .nodeAgeConstraints)
        XCTAssertEqual(KeptFile.kind(of: "A\tB\tC\tD\t0.5\n"), .weightedNodeAgeConstraints)
        XCTAssertNil(KeptFile.kind(of: "1\t2\t3\t4\n"), "a table of numbers is a table")
        XCTAssertNil(KeptFile.kind(of: "A\tB\tC\n"))
        let numbers = ReadNumbers(frameOnCanvas: frame, analysis: analysis)
        let read = try numbers.readNumberDataTask(try file("constraints.txt", text))
        XCTAssertEqual(read.keptFiles.map { $0.fileName }, ["constraints.txt"])
        XCTAssertEqual(read.keptFiles.first?.rows.count, 2)
        XCTAssertTrue(read.tables.isEmpty)
        // it can be looked at, as a table of names
        let shown = try XCTUnwrap(read.keptFiles.first).tableToShow
        XCTAssertEqual(shown.header, ["Older: taxon", "and taxon", "Younger: taxon", "and taxon"])
        XCTAssertEqual(shown.cellTexts?.first, ["Human", "Gorilla", "Human", "Chimp"])
        let viewer = NumberTablesWindowController(tables: [shown], toolName: "Read Numbers")
        XCTAssertEqual(viewer.numberOfRows(in: viewer.tableView), 2)
        let cell = viewer.tableView(viewer.tableView, viewFor: viewer.tableView.tableColumns[2], row: 1) as? NSTextField
        XCTAssertEqual(cell?.stringValue, "Gibbon")
        numbers.numberData.append(data: read)
        analysis.tools.append(numbers)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: numbers, type: .readnumbers)))

        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        XCTAssertEqual(model.fileInputs.map { "\($0.name) \($0.reader) \($0.fileName)" }, ["constraints readRelativeNodeAgeConstraints constraints.txt"])
        let tree = try XCTUnwrap(model.nodes.first { $0.parameterName == "psi" })
        XCTAssertEqual(tree.distribution?.revName, "dnConstrainedNodeOrder")
        XCTAssertTrue(tree.distributionParameters.contains { ($0 as? RevLiteral)?.text == "constraints" })

        // the model reads the file where the tool has written it, and RevBayes makes the tree
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        let place = directory.appendingPathComponent("constraints.txt").path
        XCTAssertTrue(written.text.contains("constraints <- readRelativeNodeAgeConstraints(\"\(place)\")"), written.text)
        XCTAssertTrue(written.text.contains("dnConstrainedNodeOrder("), written.text)
        for (matrix, url) in written.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        try written.writeTreeFiles()
        XCTAssertEqual(try String(contentsOfFile: place, encoding: .utf8), text)
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        _ = bridge.takeOutput()
        let scriptFile = directory.appendingPathComponent("node-order.Rev")
        try ("clear()\n" + written.text + "\n").write(to: scriptFile, atomically: true, encoding: .utf8)
        bridge.sendParser("source(\"\(scriptFile.path)\")")
        bridge.sendParser("check <- psi.rootAge()")
        let result = bridge.takeOutput() ?? ""
        XCTAssertFalse(result.lowercased().contains("error") || result.contains("Missing"), result + written.text)

        // kept with the document: the file in the tool, and what the model takes of it
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual(restored.tools.compactMap { $0 as? ReadNumbers }.first?.numberData.keptFiles.first?.text, text)
        XCTAssertEqual(restored.tools.compactMap { $0 as? Model }.first?.fileInputs.first?.fileName, "constraints.txt")

        // with the file no longer connected, the model says what it lacks
        analysis.arrows.removeAll { $0.from === numbers }
        XCTAssertThrowsError(try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()) { error in
            XCTAssertTrue("\(error)".contains("constraints.txt"), "\(error)")
        }
    }

    func testANumberWorkedOutFromTheTreeIsNoTreeToStartFrom() throws {
        let analysis = Analysis(name: "length of the tree")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        // a rate that starts from a number worked out from the length of the tree, which is used again further on
        let imported = model.readRev("""
        observed_phylogeny <- readTrees("data/primates.tre")[1]
        taxa <- observed_phylogeny.taxa()
        root <- observed_phylogeny.rootAge()
        tree_length <- observed_phylogeny.treeLength()
        rate_mean <- (367-2) / tree_length
        speciation_mean ~ dnLoguniform( 1E-6, 1E2)
        speciation_mean.setValue( rate_mean )
        extinction_mean ~ dnLoguniform( 1E-6, 1E2)
        extinction_mean.setValue( rate_mean / 2.0 )
        event_rate ~ dnUniform(0.0, 100.0/tree_length)
        """)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func node(_ name: String) throws -> ModelNode {
            return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
        }
        // the length of the tree stays in the graph, and the rate does not start from a tree
        XCTAssertNoThrow(try node("tree_length"))
        XCTAssertNil(try node("speciation_mean").startingValue?.inputTreeNumber)
        XCTAssertTrue(try node("speciation_mean").startingTreeSteps.isEmpty)
        XCTAssertNotNil(try node("extinction_mean").startingValue)

        let text = try build(model, named: "tree-length")
        XCTAssertTrue(text.contains("speciation_mean.setValue("), text)
        XCTAssertTrue(text.contains("tree_length"), text)
    }

    func testAStartingValueIsWorkedOutFromTheTree() throws {
        let analysis = Analysis(name: "starting values")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        let imported = model.readRev(ReadTreeTests.startingValuesScript)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        func node(_ name: String) throws -> ModelNode {
            return try XCTUnwrap(model.nodes.first { $0.parameterName == name }, "no variable called \(name)")
        }
        // a number, from the age of the root of the tree that is connected
        let start = try XCTUnwrap(Double(try XCTUnwrap(try node("speciation").startingValue?.valueString)))
        XCTAssertGreaterThan(start, 0)
        // a tree that is asked its age is a tree with a root
        XCTAssertEqual(try node("observed_phylogeny").node.type, "TimeTree")

        // RevBayes takes the starting values, one worked out for each element by the index of its loop
        let text = try build(model, named: "starting-values")
        XCTAssertTrue(text.contains("    extinction[i].setValue((speciation[i] / 10.0))"), text)
        XCTAssertFalse(text.contains("@plate@"), text)
        XCTAssertFalse(text.contains("readBranchLengthTrees("), text)

        // without the tree, the model waits for it
        let bare = Model(frameOnCanvas: frame, analysis: analysis)
        let waiting = bare.readRev(ReadTreeTests.startingValuesScript)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notes.contains { $0.needsData && $0.reason.contains("starting value of speciation") }, waiting.notesText)
    }

    func testOnlyToolsThatKeepTreesSayHowManyTheyHave() throws {
        let analysis = Analysis(name: "roll over")
        keptAnalyses.append(analysis)
        func rollOver(for tool: ToolObject) throws -> ToolTipViewController {
            let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
            controller.tool = tool
            _ = controller.view
            let tip = try XCTUnwrap(NSStoryboard.loadVC(StoryBoardName.toolTip) as? ToolTipViewController)
            tip.delegate = controller
            _ = tip.view
            return tip
        }
        // the MCMC Tool keeps no trees, and says nothing about trees
        let mcmc = try rollOver(for: MCMC(frameOnCanvas: frame, analysis: analysis))
        XCTAssertTrue(mcmc.dataCountLabel.isHidden)
        XCTAssertFalse(mcmc.dataCountLabel.stringValue.contains("Trees"), mcmc.dataCountLabel.stringValue)
        XCTAssertEqual(mcmc.toolNameLabel.stringValue, "MCMC Tool")

        // a PAUP* Tool says what its task is, and what the tool does; nothing is written under it
        let paup = Parsimony(frameOnCanvas: frame, analysis: analysis)
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = paup
        _ = controller.view
        let paupTip = try XCTUnwrap(NSStoryboard.loadVC(StoryBoardName.toolTip) as? ToolTipViewController)
        paupTip.delegate = controller
        _ = paupTip.view
        XCTAssertEqual(paupTip.toolNameLabel.stringValue, "PAUP* Tool: no task\nPress the i button to choose what the tool does.")
        paup.chooseTask(.distanceMatrix)
        paupTip.viewWillAppear()
        XCTAssertTrue(paupTip.toolNameLabel.stringValue.hasPrefix("PAUP* Tool: Distance Matrix\nCalculates the "), paupTip.toolNameLabel.stringValue)
        XCTAssertGreaterThan(paupTip.preferredContentSize.height, mcmc.preferredContentSize.height, "the lines under the name are seen")
        XCTAssertNil(controller.imageView.toolTip)
        XCTAssertFalse(controller.view.subviews.contains { ($0 as? NSTextField)?.stringValue.contains("Distances") ?? false })
        for task in PaupTask.offered {
            let tool = Parsimony(frameOnCanvas: frame, analysis: analysis, task: task)
            XCTAssertTrue(PaupTaskIcon.toolTip(for: tool).hasPrefix("PAUP* Tool: \(task.title)\n"), PaupTaskIcon.toolTip(for: tool))
        }

        // a Read Tree tool and a Tree Set do keep them
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try reader.read(try file("primates.nex", ReadTreeTests.nexus))
        let readerTip = try rollOver(for: reader)
        XCTAssertFalse(readerTip.dataCountLabel.isHidden)
        XCTAssertEqual(readerTip.dataCountLabel.stringValue, "# Trees in Set: 2")
        let setTip = try rollOver(for: TreeSet(frameOnCanvas: frame, analysis: analysis))
        XCTAssertEqual(setTip.dataCountLabel.stringValue, "# Trees in Set: 0")
    }

    // MARK: - Branches drawn by their lengths

    static let unevenTree = "(((Human:0.1,Chimp:0.3):0.2,Gorilla:0.6):0.4,(Orangutan:0.5,Gibbon:1.5):0.5);"

    func testATreeIsLaidOutByItsBranchLengths() throws {
        let tree = try XCTUnwrap(TreeFileReader.trees(in: ReadTreeTests.unevenTree).first)
        func y(_ name: String) throws -> CGFloat {
            return try XCTUnwrap(tree.tSequence.first { $0.name == name }).point.y
        }
        // as before: every tip at the top
        tree.layOutIfNeeded()
        for name in ["Human", "Chimp", "Gorilla", "Orangutan", "Gibbon"] { XCTAssertEqual(try y(name), 1.0, accuracy: 1e-9) }
        XCTAssertEqual(tree.drawnHeight, 0)
        XCTAssertTrue(tree.hasBranchLengths)

        // by the lengths: each tip as far from the root as its branches add up to, the furthest at the top
        tree.drawsBranchLengths = true
        tree.layOutIfNeeded()
        XCTAssertEqual(tree.drawnHeight, 2.0, accuracy: 1e-9)       // Gibbon: 0.5 + 1.5
        XCTAssertEqual(try y("Gibbon"), 1.0, accuracy: 1e-9)
        XCTAssertEqual(try y("Orangutan"), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try y("Human"), 0.35, accuracy: 1e-9)        // 0.4 + 0.2 + 0.1 = 0.7 of 2.0
        XCTAssertEqual(try y("Chimp"), 0.45, accuracy: 1e-9)
        XCTAssertEqual(try y("Gorilla"), 0.5, accuracy: 1e-9)
        XCTAssertEqual(tree.root.point.y, 0, accuracy: 1e-9)
        // across the page nothing has moved
        let xs = tree.tSequence.filter { $0.isLeaf }.map { $0.point.x }
        XCTAssertEqual(xs, xs.sorted())

        // and back
        tree.drawsBranchLengths = false
        tree.layOutIfNeeded()
        XCTAssertEqual(try y("Human"), 1.0, accuracy: 1e-9)

        // a tree without lengths is drawn as ever
        let plain = try XCTUnwrap(TreeFileReader.trees(in: "((A,B),(C,D));").first)
        plain.drawsBranchLengths = true
        plain.layOutIfNeeded()
        XCTAssertFalse(plain.hasBranchLengths)
        XCTAssertEqual(plain.drawnHeight, 0)
        XCTAssertTrue(plain.tSequence.filter { $0.isLeaf }.allSatisfy { $0.point.y == 1.0 })

        XCTAssertEqual(TreeViewOptions.scaleLength(forHeight: 2.0), 0.2, accuracy: 1e-12)
        XCTAssertEqual(TreeViewOptions.scaleLength(forHeight: 0.37), 0.05, accuracy: 1e-12)
        XCTAssertEqual(TreeViewOptions.scaleLength(forHeight: 80), 10, accuracy: 1e-9)
        XCTAssertEqual(TreeViewOptions.scaleLength(forHeight: 0), 0)
    }

    func testAVariableIsObservedToBeTheTreesAnEarlierAnalysisSampled() throws {
        let script = """
        treetrace = readTreeTrace("output/primates.trees", treetype = "clock", burnin = 0.25)
        trees = treetrace.getTrees()
        taxa <- trees[1].taxa()
        pop_size ~ dnUniform(0, 100)
        tree_prior = dnCoalescent(theta=pop_size, taxa=taxa)
        psi ~ dnEmpiricalSample(tree_prior)
        psi.clamp(trees)
        """
        // with no trees connected, the script waits for them
        let analysis = Analysis(name: "trees as what is observed")
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model]
        keptAnalyses.append(analysis)
        let waiting = model.readRev(script)
        XCTAssertTrue(waiting.problems.isEmpty, waiting.notesText)
        XCTAssertTrue(waiting.notesText.contains("Read Tree tool"), waiting.notesText)

        // eight sampled trees; a quarter of them are burn-in
        var sampled: [String] = []
        for n in 0..<8 {
            let a = 1.0 + Double(n) * 0.1
            sampled.append("(((Human:\(a),Chimp:\(a)):1.0,Gorilla:\(a + 1)):1.0,(Orangutan:\(a + 0.5),Gibbon:\(a + 0.5)):1.5);")
        }
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        try reader.read(try file("primates.trees", sampled.joined(separator: "\n")))
        analysis.tools.append(reader)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        XCTAssertEqual(model.inputTrees.count, 8)
        let imported = model.readRev(script)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let psi = try XCTUnwrap(model.nodes.first { $0.parameterName == "psi" })
        XCTAssertEqual((psi.observedValue as? TypeBundle)?.inputTreeNumbers, [3, 4, 5, 6, 7, 8])
        let written = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate()
        XCTAssertTrue(written.text.contains("trees_1 <- readTrees("), written.text)
        XCTAssertTrue(written.text.contains("psi.clamp(trees_1)"), written.text)
        try written.writeTreeFiles()
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("trees_1.trees"), encoding: .utf8).split(separator: "\n").count, 6)
        // and RevBayes takes the model
        _ = try build(model, named: "trees-observed")
        // kept with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: psi)) as? ModelNode)
        XCTAssertEqual((copy.observedValue as? TypeBundle)?.inputTreeNumbers?.count, 6)
        XCTAssertEqual(TypeBundle(inputTreesFrom: 5, count: 10, step: 4).inputTreeNumbers, [5, 9, 13])
    }

    func testRevBayesMakesTheMAPAndMCCTreesOfATreeSet() throws {
        // four trees without a root: three have (A, B), all have (D, E)
        let unrooted = TreeFileReader.trees(in: """
        ((A:0.1,B:0.2):0.05,C:0.3,(D:0.1,E:0.1):0.2);
        ((A:0.12,B:0.2):0.06,C:0.3,(D:0.1,E:0.1):0.2);
        ((A:0.1,C:0.2):0.05,B:0.3,(D:0.1,E:0.1):0.2);
        ((A:0.1,B:0.2):0.05,C:0.3,(D:0.1,E:0.1):0.2);
        """)
        XCTAssertEqual(unrooted[0].newick, "((A:0.1,B:0.2):0.05,C:0.3,(D:0.1,E:0.1):0.2);")
        XCTAssertEqual(TreeSetSummary.posteriors(inAnnotatedNewick: "((A[&index=5]:0.1,B[&index=4]:0.2)[&index=6]:0.05[&posterior=0.750000,brlen_95%_HPD={0.05,0.05}],C[&index=3]:0.2)[&index=8]:0.0[&posterior=1.000000];"),
                       [0.75, 1.0])
        func taxa(_ node: Node) -> Set<String> { Set(node.passDown().filter { $0.isLeaf }.map { $0.name }) }

        let analysis = Analysis()
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, summary]
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        treeSet.burninFraction = 0
        treeSet.importTreesFrom(URL(fileURLWithPath: "/tmp/unrooted.trees"), trees: unrooted, overwrite: true)
        treeSet.outgroupOverride = ["D", "E"]
        summary.kind = .map
        let map = try summary.summaryTree()
        XCTAssertEqual(map.title, "MAP tree of 4 trees")
        XCTAssertEqual(Set(map.tree.taxonNames), ["A", "B", "C", "D", "E"])
        let pair = try XCTUnwrap(map.tree.tSequence.first { taxa($0) == ["A", "B"] }, map.tree.newick)
        XCTAssertEqual(pair.name, "75", "the share of the trees that have the group")
        summary.kind = .mcc
        XCTAssertEqual(try summary.summaryTree().title, "MCC tree of 4 trees")
        summary.kind = .consensus
        XCTAssertEqual(try summary.summaryTree().title, "Majority-rule consensus of 4 trees")

        // trees with a root, and an option of RevBayes
        let rooted = TreeFileReader.trees(in: """
        (((A:1,B:1):1,C:2):1,(D:1.5,E:1.5):1.5);
        (((A:1.2,B:1.2):1,C:2.2):1,(D:1.5,E:1.5):1.7);
        (((A:1,C:1):1,B:2):1,(D:1.5,E:1.5):1.5);
        """)
        treeSet.importTreesFrom(URL(fileURLWithPath: "/tmp/rooted.trees"), trees: rooted, overwrite: true)
        summary.kind = .map
        summary.options = "conditionalAges=TRUE"
        let clock = try summary.summaryTree()
        XCTAssertEqual(clock.treeCount, 3)
        XCTAssertTrue(clock.tree.isRooted)
        XCTAssertEqual(try XCTUnwrap(clock.tree.tSequence.first { taxa($0) == ["A", "B"] }).name, "67")
        // what RevBayes does not take is said
        summary.options = "noSuchOption=TRUE"
        XCTAssertThrowsError(try summary.summaryTree())
    }

    func testTreesWrittenWithValuesOnTheirBranchesAreSummedUpWithThem() throws {
        // a trace as mnExtNewick writes it: the tree does not change, the rates of its branches do
        func row(_ n: Int, _ rates: [Double]) -> String {
            return "\(n)\t-1.0\t-1.0\t0.0\t((A[&index=1,branch_rates=\(rates[0])]:1.0,B[&index=2,branch_rates=\(rates[1])]:1.0)[&index=4,branch_rates=\(rates[2])]:1.0,C[&index=3,branch_rates=\(rates[3])]:2.0)[&index=5,branch_rates=\(rates[3])]:0.0;"
        }
        let trace = "Iteration\tPosterior\tLikelihood\tPrior\tTree\n" + [row(0, [0.1, 0.2, 0.3, 0.4]), row(10, [0.3, 0.2, 0.5, 0.4]), row(20, [0.2, 0.2, 0.4, 0.4])].joined(separator: "\n") + "\n"
        let trees = MCMC.trees(inTrace: trace)
        XCTAssertEqual(trees.count, 3)
        XCTAssertEqual(trees[0].taxonNames.sorted(), ["A", "B", "C"])
        XCTAssertEqual(trees[1].annotatedNewick?.hasPrefix("((A[&index=1,branch_rates=0.3]:1.0"), true)
        // a trace with nothing but the numbers of the nodes is read as before
        let plain = MCMC.trees(inTrace: "Iteration\ttree\n0\t((A[&index=1]:1.0,B[&index=2]:1.0)[&index=4]:1.0,C[&index=3]:2.0)[&index=5]:0.0;\n")
        XCTAssertEqual(plain.count, 1)
        XCTAssertNil(plain[0].annotatedNewick)
        // kept with the document
        let copy = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: trees[2])) as? Tree)
        XCTAssertEqual(copy.annotatedNewick, trees[2].annotatedNewick)

        // the files of a run: with no tree sampled, the trees are those of the mnExtNewick monitor
        let folder = directory.appendingPathComponent("ext-run")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try trace.write(to: folder.appendingPathComponent("samples_mnExtNewick_1.txt"), atomically: true, encoding: .utf8)
        try "other".write(to: folder.appendingPathComponent("samples_mnStochasticVariable_2.txt"), atomically: true, encoding: .utf8)
        let analysis = Analysis()
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        XCTAssertEqual(mcmc.readSampledTreesByRun(in: folder).map { $0.count }, [3])

        // RevBayes sums up the rates on the MAP tree
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [mcmc, treeSet, summary]
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        treeSet.burninFraction = 0
        treeSet.importTreesFrom(URL(fileURLWithPath: "/tmp/rates.trees"), trees: trees, overwrite: true)
        summary.kind = .map
        let map = try summary.summaryTree()
        XCTAssertEqual(map.treeCount, 3)
        let written = try XCTUnwrap(map.tree.annotatedNewick)
        XCTAssertTrue(written.contains("branch_rates_range={0.1,0.3}"), written)
        XCTAssertTrue(written.contains("branch_rates=0.2"), written)
        let file = try summary.treeFileText()
        XCTAssertTrue(file.hasPrefix("#NEXUS") && file.contains("tree summary = [&R](") && file.contains("branch_rates_range="), file)
    }

    func testTheConsensusHasTheMeanLengthsOfItsBranches() throws {
        // three rooted trees; two have (Human, Chimp), all have (Orangutan, Gibbon)
        let trees = TreeFileReader.trees(in: """
        (((Human:1.0,Chimp:1.0):1.0,Gorilla:2.0):1.0,(Orangutan:1.0,Gibbon:1.0):2.0);
        (((Human:3.0,Chimp:1.0):2.0,Gorilla:5.0):1.0,(Orangutan:2.0,Gibbon:1.0):4.0);
        (((Human:2.0,Gorilla:1.0):9.0,Chimp:4.0):1.0,(Orangutan:3.0,Gibbon:1.0):6.0);
        """)
        let consensus = try XCTUnwrap(MajorityRuleConsensus(trees: trees, rooted: true))
        func node(_ taxa: Set<String>) throws -> Node {
            return try XCTUnwrap(consensus.tree.tSequence.first { Set($0.passDown().filter { $0.isLeaf }.map { $0.name }) == taxa })
        }
        XCTAssertEqual(try node(["Human"]).branchLength, 2.0, accuracy: 1e-9)              // (1 + 3 + 2) / 3
        XCTAssertEqual(try node(["Orangutan"]).branchLength, 2.0, accuracy: 1e-9)
        XCTAssertEqual(try node(["Human", "Chimp"]).branchLength, 1.5, accuracy: 1e-9)     // over the two trees that have it
        XCTAssertEqual(try node(["Orangutan", "Gibbon"]).branchLength, 4.0, accuracy: 1e-9)
        XCTAssertEqual(try node(["Human", "Chimp", "Gorilla"]).branchLength, 1.0, accuracy: 1e-9)
        XCTAssertTrue(consensus.tree.hasBranchLengths)

        // without roots: the two branches at the root of each tree are one branch
        let unrooted = try XCTUnwrap(MajorityRuleConsensus(trees: trees, outgroup: ["Gibbon"], rooted: false))
        let total = unrooted.tree.tSequence.reduce(0.0) { $0 + $1.branchLength }
        // the mean of each branch, added up: tips (2+2+8/3+2+1), Human+Chimp 1.5, and the branch between the two sides (3+5+7)/3
        XCTAssertEqual(total, 2 + 2 + 8.0 / 3 + 2 + 1 + 1.5 + 5, accuracy: 1e-9)
    }

    /// The trees PAUP* finds are saved with their branch lengths, whatever the criterion,
    /// and are read as PAUP* marks them: a tree without a root has none, though PAUP* writes it
    /// with two branches at its base.
    func testTheTreesOfPaupKeepTheirBranchLengths() throws {
        // parsimony: how the changes are placed on the tree is a setting of the criterion, and is kept
        let options = PaupOptions()
        XCTAssertEqual(options.psetString(), "pset opt=accTran;")
        XCTAssertEqual(options.parsimonySummary().last, "Branch lengths: accTran")
        options.psOpt = PaupOptions.PSOpt.minF.rawValue
        XCTAssertEqual(options.methodsAssumptionsString(), "pset opt=minF;")
        XCTAssertEqual(options.parsimonySummary().last, "Branch lengths: minF")
        let read = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: NSKeyedArchiver.archivedData(withRootObject: options)) as? PaupOptions)
        XCTAssertEqual(read.psOpt, PaupOptions.PSOpt.minF.rawValue)
        options.psOpt = PaupOptions.PSOpt.delTran.rawValue
        XCTAssertEqual(options.psetString(), "pset opt=delTran;")
        options.revertParsimonyToFactorySettings()
        XCTAssertEqual(options.psOpt, PaupOptions.PSOpt.accTran.rawValue)
        // the menu of the settings page sets it
        let tabs = try XCTUnwrap(NSStoryboard(name: "PaupCriterion", bundle: nil).instantiateInitialController() as? NSTabViewController)
        _ = tabs.view
        let page = try XCTUnwrap(tabs.tabViewItems.compactMap { $0.viewController as? PaupParsimonyOptionsViewController }.first)
        _ = page.view
        page.options = options
        XCTAssertEqual(page.branchLengthPopUp.itemTitles, ["accTran", "delTran", "minF"])
        // the menu is set out as that of the step matrix: under it, as wide, its label in line
        let window = NSWindow(contentViewController: tabs)
        tabs.selectedTabViewItemIndex = tabs.tabViewItems.firstIndex { $0.viewController === page } ?? 0
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        page.showWhetherAStepMatrixCanBeUsed(hasBases: true, isRNA: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        func place(_ view: NSView) -> NSRect { return view.convert(view.bounds, to: nil) }
        let matrixPopUp = try XCTUnwrap(page.stepMatrixPopUp)
        XCTAssertEqual(place(page.branchLengthPopUp).minX, place(matrixPopUp).minX, accuracy: 0.5)
        XCTAssertEqual(place(page.branchLengthPopUp).width, place(matrixPopUp).width, accuracy: 0.5)
        XCTAssertLessThan(place(page.branchLengthPopUp).maxY, place(matrixPopUp).minY)
        XCTAssertGreaterThan(place(page.branchLengthPopUp).minY, 0)
        XCTAssertTrue(page.branchLengthPopUp.isDescendant(of: page.view))
        XCTAssertEqual(page.branchLengthPopUp.indexOfSelectedItem, 0)
        XCTAssertEqual(page.branchLengthPopUp.toolTip, PaupOptions.criterionToolTips["psOpt"])
        page.branchLengthPopUp.selectItem(at: 1)
        page.branchLengthPopUp.sendAction(page.branchLengthPopUp.action, to: page.branchLengthPopUp.target)
        if let info = page.branchLengthPopUp.infoForBinding(.selectedIndex), let object = info[.observedObject] as? NSObject, let path = info[.observedKeyPath] as? String {
            object.setValue(page.branchLengthPopUp.indexOfSelectedItem, forKeyPath: path)
        }
        XCTAssertEqual(options.psOpt, PaupOptions.PSOpt.delTran.rawValue)

        // (what PAUP* 4.0a168 wrote for a search by the distance criterion, and for a rooted tree scored by likelihood)
        let unrooted = "#NEXUS \n\nBegin trees;  [Treefile saved Thu Dec 10 20:30:31 2026]\n[!\n>Data file = bl.nex\n>  Trees are unrooted\n]\ntree 'PAUP_1' = [&U] (t1:0,(t2:8.32667e-17,(t3:2.77556e-17,(t4:2.77556e-17,(t5:0,t6:0.050000):0.075000):0.050000):0.075000):0.050000);\nEnd;\n"
        let rooted = "#NEXUS \n\nBegin trees;\ntree 'PAUP_1' = [&R] (t1:0.053055,(t2:0,(t3:0,(t4:0,(t5:0,t6:0.053217):0.082218):0.053250):0.082351):0):0;\nEnd;\n"
        let plain = "#NEXUS\nBegin trees;\ntree 'PAUP_1' = [&U] (t1,t2,(t3,(t4,(t5,t6))));\ntree two = (t1,(t2,(t3,(t4,(t5,t6)))));\nEnd;\n"
        XCTAssertEqual(TreeFileReader.rootMarks(in: unrooted), [false])
        XCTAssertEqual(TreeFileReader.rootMarks(in: rooted), [true])
        XCTAssertEqual(TreeFileReader.rootMarks(in: plain), [false, nil])
        func total(_ tree: Tree) -> Double { return tree.tSequence.filter { $0.ancestor != nil }.reduce(0) { $0 + $1.branchLength } }

        // read as it is written, the tree of the distance search has a root; read by its mark, it has none
        XCTAssertEqual(TreeFileReader.trees(in: unrooted).map { $0.isRooted }, [true])
        let tree = try XCTUnwrap(TreeFileReader.trees(unrootingAsMarkedIn: unrooted).first)
        XCTAssertFalse(tree.isRooted)
        XCTAssertTrue(tree.hasBranchLengths)
        XCTAssertEqual(tree.tSequence.count, 10, "six tips, three nodes within and the node the tree is written from")
        XCTAssertEqual(total(tree), 0.3, accuracy: 1e-9, "no length was lost with the root")
        XCTAssertEqual(tree.tSequence.filter { $0.name == "t6" }.first?.branchLength ?? 0, 0.05, accuracy: 1e-12)

        // a tree PAUP* marks as rooted keeps its root, and one without a mark is left as it was read
        let kept = try XCTUnwrap(TreeFileReader.trees(unrootingAsMarkedIn: rooted).first)
        XCTAssertTrue(kept.isRooted)
        XCTAssertEqual(total(kept), 0.324091, accuracy: 1e-9)
        XCTAssertEqual(TreeFileReader.trees(unrootingAsMarkedIn: plain).map { $0.isRooted }, [false, true])

        // and from a file, as the tool reads what PAUP* saved
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try unrooted.write(to: folder.appendingPathComponent("a.tre"), atomically: true, encoding: .utf8)
        try rooted.write(to: folder.appendingPathComponent("b.tre"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try TreeFileReader.trees(at: folder, unrootingAsMarked: true).map { $0.isRooted }, [false, true])
        XCTAssertEqual(try TreeFileReader.trees(at: folder).map { $0.isRooted }, [true, true])
    }

    func testTheViewersDrawBranchLengthsWhenAsked() throws {
        let trees = TreeFileReader.trees(in: ReadTreeTests.unevenTree + "\n(((Human:0.2,Gorilla:0.2):0.2,Chimp:0.9):0.4,(Orangutan:0.5,Gibbon:1.0):0.5);")
        let analysis = Analysis(name: "lengths")
        keptAnalyses.append(analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet]
        treeSet.trees = trees

        // the option is the tool's, and is saved with it
        XCTAssertFalse(treeSet.drawsBranchLengths)
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = treeSet
        _ = controller.view
        controller.resetTreeInspectorWindowController()
        let window = controller.treeInspectorWindowController
        window.showWindow(nil)
        defer { window.close() }
        let viewer = try XCTUnwrap(window.contentViewController as? TreeInspectorViewController)
        window.window?.layoutIfNeeded()
        XCTAssertFalse(viewer.branchLengthBox.isHidden)
        XCTAssertTrue(viewer.branchLengthBox.isEnabled)
        XCTAssertEqual(viewer.branchLengthBox.state, .off)
        XCTAssertFalse(viewer.drawn(trees[0]).drawsBranchLengths)

        // the trees in sight stay in sight, and are drawn the new way at once
        let carousel = try XCTUnwrap(viewer.Carousel)
        let before = carousel.visibleItemViews.compactMap { $0 as? TreeSetView }
        XCTAssertFalse(before.isEmpty)
        viewer.setDrawsBranchLengths(true)
        let after = carousel.visibleItemViews.compactMap { $0 as? TreeSetView }
        XCTAssertEqual(after.count, before.count, "toggling the option took the trees out of the carousel")
        for (old, new) in zip(before, after) {
            XCTAssertTrue(old === new, "the views were replaced, not redrawn")
            XCTAssertNotNil(new.superview, "a tree was taken off the carousel")
            XCTAssertFalse(new.isHidden)
            XCTAssertTrue(new.tree.drawsBranchLengths)
            XCTAssertFalse(new.needsDisplay, "the tree was not drawn again")
        }
        XCTAssertEqual(carousel.currentItemIndex, 0)
        XCTAssertTrue(treeSet.drawsBranchLengths, "kept by the tool")
        XCTAssertEqual(viewer.branchLengthBox.state, .on)
        let drawn = viewer.drawn(trees[0])
        XCTAssertTrue(drawn.drawsBranchLengths)
        drawn.layOutIfNeeded()
        XCTAssertGreaterThan(drawn.drawnHeight, 0)

        // the close-up follows the viewer, and has the option too
        let closeUp = viewer.showCloseUp(of: trees[0])
        XCTAssertEqual(closeUp.branchLengthBox.state, .on)
        func picture(_ name: String) {
            closeUp.treeView.display()
            if let bitmap = closeUp.treeView.bitmapImageRepForCachingDisplay(in: closeUp.treeView.bounds) {
                closeUp.treeView.cacheDisplay(in: closeUp.treeView.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name))
            }
        }
        picture("tree-lengths-on.png")
        closeUp.setDrawsBranchLengths(false)
        XCTAssertFalse(treeSet.drawsBranchLengths)
        picture("tree-lengths-off.png")
        closeUp.setDrawsBranchLengths(true)
        // the option is changed with the checkbox of the close-up: the small trees of the viewer
        // behind it are drawn the new way at once, and its own checkbox follows
        for state in [NSControl.StateValue.off, .on] {
            closeUp.branchLengthBox.state = state
            closeUp.branchLengthsToggled(closeUp.branchLengthBox)
            let shown = carousel.visibleItemViews.compactMap { $0 as? TreeSetView }
            XCTAssertFalse(shown.isEmpty)
            for small in shown {
                XCTAssertEqual(small.tree.drawsBranchLengths, state == .on)
                XCTAssertFalse(small.needsDisplay, "the small tree was not drawn again")
            }
            XCTAssertEqual(viewer.branchLengthBox.state, state)
            XCTAssertEqual(closeUp.tree.drawsBranchLengths, state == .on)
            XCTAssertEqual(treeSet.drawsBranchLengths, state == .on)
        }
        closeUp.dismiss(nil)
        if let content = window.window?.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tree-viewer-lengths.png"))
        }

        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        keptAnalyses.append(restored)
        XCTAssertEqual((restored.tools.first as? TreeSet)?.drawsBranchLengths, true)

        // the consensus viewer: the same option, kept by the Tree Set Summary tool
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(summary)
        analysis.arrows.append(try XCTUnwrap(Connection(to: summary, from: treeSet, type: .treeSummary)))
        let summaryController = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        summaryController.tool = summary
        _ = summaryController.view
        summaryController.showConsensusTree()
        let consensusWindow = try XCTUnwrap(summaryController.consensusWindowController)
        defer { consensusWindow.close() }
        XCTAssertTrue(consensusWindow.branchLengthBox.isEnabled, "the consensus has mean branch lengths")
        XCTAssertEqual(consensusWindow.branchLengthBox.state, .off)
        consensusWindow.setDrawsBranchLengths(true)
        XCTAssertTrue(summary.drawsBranchLengths)
        consensusWindow.treeView.display()
        if let bitmap = consensusWindow.treeView.bitmapImageRepForCachingDisplay(in: consensusWindow.treeView.bounds) {
            consensusWindow.treeView.cacheDisplay(in: consensusWindow.treeView.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("consensus-lengths.png"))
        }
    }

    // MARK: - Trees given to a model

    static let clockTree = "(((Human:1.0,Chimp:1.0):1.0,Gorilla:2.0):1.0,(Orangutan:1.5,Gibbon:1.5):1.5);"

    static let fixedTreeScript = """
    data <- readDiscreteCharacterData("data/primates.nex")
    phylogeny <- readTrees("data/primates.tre")[1]
    rate ~ dnExponential(10.0)
    Q := fnJC(4)
    seq ~ dnPhyloCTMC(tree=phylogeny, Q=Q, branchRates=rate, type="DNA")
    seq.clamp(data)
    """

    static let observedTreeScript = """
    observed <- readTrees("data/primates.tre")[1]
    taxa <- observed.taxa()
    speciation ~ dnExponential(10.0)
    extinction ~ dnExponential(10.0)
    root_age <- 3.0
    timetree ~ dnBDP(lambda=speciation, mu=extinction, rootAge=root_age, taxa=taxa)
    timetree.clamp(observed)
    """

    /// An analysis with a Model Tool, and a Read Tree tool that may be connected to it.
    func modelAnalysis(withData: Bool, connected: Bool) throws -> (model: Model, reader: ReadTree) {
        let analysis = Analysis(name: "model with a tree")
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(try file("primates.tre", ReadTreeTests.clockTree))
        if withData {
            let dataFile = try file("primates.nex", MCMCToolTests.alignment)
            model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(dataFile)
        }
        if connected {
            analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        }
        keptAnalyses.append(analysis)
        return (model, reader)
    }

    /// RevBayes reads the model and makes a chain for it.
    func build(_ model: Model, named name: String) throws -> String {
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let folder = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = try ModelRevGenerator(model: model, dataDirectory: folder).generate()
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        try script.writeTreeFiles()
        let scriptFile = folder.appendingPathComponent("model.Rev")
        try ("clear()\n" + script.text + "\nmymodel = model(\(script.anyVariable))\nmymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=20)\n")
            .write(to: scriptFile, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        let outcome = bridge.sourceFile(scriptFile.path)
        let output = bridge.takeOutput() ?? ""
        XCTAssertEqual(outcome, 0, "\(name): \(output)\n\(script.text)")
        return script.text
    }

    func testATreeIsWrittenAsItWasRead() throws {
        let tree = try XCTUnwrap(TreeFileReader.trees(in: ReadTreeTests.clockTree).first)
        XCTAssertEqual(tree.newick, ReadTreeTests.clockTree)
        let plain = try XCTUnwrap(TreeFileReader.trees(in: "((A,B),C,D);").first)
        XCTAssertEqual(plain.newick, "((A,B),C,D);")
    }

    func testTheModelToolHasAnInletForTrees() throws {
        let (model, reader) = try modelAnalysis(withData: false, connected: false)
        XCTAssertEqual(model.inlets.filter { $0.type == .treedata }.count, 1)
        XCTAssertTrue(model.inputTrees.isEmpty)
        XCTAssertTrue(model.inputTreeChoices().isEmpty)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        XCTAssertEqual(model.inputTrees.count, 1)
        XCTAssertEqual(model.inputTreeChoices().map { $0.valueString }, ["Tree 1 of \"primates.tre\""])

        // a model saved before there was such an inlet is given one
        model.inlets.removeAll { $0.type == .treedata }
        let data = try NSKeyedArchiver.archivedData(withRootObject: model.analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        keptAnalyses.append(restored)
        let restoredModel = try XCTUnwrap(restored.tools.compactMap { $0 as? Model }.first)
        XCTAssertEqual(restoredModel.inlets.filter { $0.type == .treedata }.count, 1)
        XCTAssertEqual(restoredModel.inputTrees.count, 1)
    }

    func testAModelWithATreeThatIsTakenAsKnown() throws {
        // without the tree: the model is drawn, and says what it waits for
        let (waiting, reader) = try modelAnalysis(withData: true, connected: false)
        let first = waiting.readRev(ReadTreeTests.fixedTreeScript)
        XCTAssertTrue(first.problems.isEmpty, first.notesText)
        XCTAssertTrue(first.notes.contains { $0.needsData && $0.reason.contains("Read Tree") }, first.notesText)
        let tree = try XCTUnwrap(waiting.nodes.first { $0.parameterName == "phylogeny" })
        XCTAssertEqual(tree.nodeType, .constant)
        XCTAssertTrue(tree.isTree)
        XCTAssertEqual((tree.constantValue as? TypeBundle)?.inputTreeNumber, 1)
        XCTAssertThrowsError(try ModelRevGenerator(model: waiting, dataDirectory: directory).generate()) { error in
            guard case ModelRevError.problems(let problems) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(problems.contains { $0.contains("Connect a Read Tree tool") }, "\(problems)")
        }
        XCTAssertFalse(waiting.isResolved)

        // connecting the Read Tree tool is all it takes
        waiting.analysis.arrows.append(try XCTUnwrap(Connection(to: waiting, from: reader, type: .treedata)))
        XCTAssertTrue(waiting.isResolved, "\(waiting.unresolvedReasons)")

        // with the tree from the start: nothing is left to say
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let second = model.readRev(ReadTreeTests.fixedTreeScript)
        XCTAssertTrue(second.notes.isEmpty, second.notesText)

        let text = try build(model, named: "fixed")
        // (read as the script read it: readTrees, a tree measured in time)
        XCTAssertTrue(text.contains("tree_1 <- readTrees("), text)
        XCTAssertTrue(text.contains("phylogeny <- tree_1"), text)
        XCTAssertTrue(text.contains("tree=phylogeny"), text)
        XCTAssertFalse(text.contains("moves.append( mvNNI(phylogeny"), "a tree that is known is not sampled")
        XCTAssertEqual(try ModelRevGenerator(model: waiting, dataDirectory: directory.appendingPathComponent("fixed")).generate().text, text)
    }

    func testAModelWithATreeThatIsObserved() throws {
        let (model, _) = try modelAnalysis(withData: false, connected: true)
        let imported = model.readRev(ReadTreeTests.observedTreeScript)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let timetree = try XCTUnwrap(model.nodes.first { $0.parameterName == "timetree" })
        XCTAssertEqual((timetree.observedValue as? TypeBundle)?.inputTreeNumber, 1)
        XCTAssertNil(model.nodes.first { $0.parameterName == "observed" }, "the tree is the observed value, not a variable of its own")

        let text = try build(model, named: "observed")
        XCTAssertTrue(text.contains("tree_1 <- readTrees("), "a tree measured in time is read as one: \(text)")
        XCTAssertTrue(text.contains("taxa=tree_1.taxa()"), text)
        XCTAssertTrue(text.contains("timetree.clamp(tree_1)"), text)
    }

    func testAModelWithATreeIsExportedWithItsTreeAndReadBack() throws {
        let (model, reader) = try modelAnalysis(withData: true, connected: true)
        model.readRev(ReadTreeTests.fixedTreeScript)
        let written = try model.revScript()
        XCTAssertTrue(written.text.contains("tree_1 <- readTrees(\"data/tree_1.tre\")[1]"), written.text)
        XCTAssertEqual(written.trees.map { $0.fileName }, ["tree_1.tre"])
        XCTAssertEqual(written.trees.first?.newick, ReadTreeTests.clockTree)

        let folder = directory.appendingPathComponent("exported")
        try model.exportRev(toFolder: folder, name: "model")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("data/tree_1.tre"), encoding: .utf8), ReadTreeTests.clockTree + "\n")

        // what was written is read back as the same model
        let second = Model(frameOnCanvas: frame, analysis: model.analysis)
        second.alignedDataMatrices = model.alignedDataMatrices
        model.analysis.tools.append(second)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: second, from: reader, type: .treedata)))
        let again = second.readRev(written.text)
        XCTAssertTrue(again.notes.isEmpty, again.notesText)
        XCTAssertEqual(try second.revScript().text, written.text)
    }

    func testReadingAnotherFileChangesTheTreeOfTheModel() throws {
        let (model, reader) = try modelAnalysis(withData: true, connected: true)
        model.readRev(ReadTreeTests.fixedTreeScript)
        try reader.read(try file("other.tre", "((Human:0.1,Gorilla:0.1):0.1,Chimp:0.2,(Orangutan:0.3,Gibbon:0.3):0.1);"))
        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertEqual(script.treeFiles.first?.newick, "((Human:0.1,Gorilla:0.1):0.1,Chimp:0.2,(Orangutan:0.3,Gibbon:0.3):0.1);")
    }

    // MARK: - The models of the library that are given a tree

    func testTheLibraryModelsThatNeedATree() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        // (those of DNA, or of no data; morphological and continuous characters have a test of their own)
        let entries = library.models.filter { $0.needsTree && ["DNA", "none"].contains($0.dataType) && $0.source.isEmpty }
        XCTAssertEqual(Set(entries.map { $0.id }), ["RJ_NonReversible", "NonReversible", "Yule_ObservedTree", "BirthDeath_ObservedTree"])
        for entry in entries {
            // without the tree: the model is drawn, and waits for it
            let (waiting, reader) = try modelAnalysis(withData: entry.needsAlignment, connected: false)
            let first = waiting.readRev(entry.text)
            XCTAssertTrue(first.problems.isEmpty, "\(entry.id): \(first.notesText)")
            XCTAssertTrue(first.notes.contains { $0.reason.contains("Read Tree") }, "\(entry.id): \(first.notesText)")
            XCTAssertFalse(waiting.isResolved, entry.id)
            waiting.analysis.arrows.append(try XCTUnwrap(Connection(to: waiting, from: reader, type: .treedata)))
            XCTAssertTrue(waiting.isResolved, "\(entry.id): \(waiting.unresolvedReasons)")

            // with it: nothing is left to say, and RevBayes runs the model
            let (model, _) = try modelAnalysis(withData: entry.needsAlignment, connected: true)
            let second = model.readRev(entry.text)
            XCTAssertTrue(second.notes.isEmpty, "\(entry.id): \(second.notesText)")
            let text = try build(model, named: entry.id)
            // (constants that depend on nothing may be written in another order)
            let later = try ModelRevGenerator(model: waiting, dataDirectory: directory.appendingPathComponent(entry.id)).generate().text
            XCTAssertEqual(later.components(separatedBy: "\n").sorted(), text.components(separatedBy: "\n").sorted(), entry.id)

            // written out and read back, it is the same model, moves and starting values and all
            let written = try model.revScript().text
            let (again, _) = try modelAnalysis(withData: entry.needsAlignment, connected: true)
            let third = again.readRev(written)
            XCTAssertTrue(third.notes.isEmpty, "\(entry.id): \(third.notesText)")
            XCTAssertEqual(try again.revScript().text, written, entry.id)
        }
    }

    // MARK: - Morphological and continuous characters

    static let morphology = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=8;
       format datatype=Standard symbols="01" missing=? gap=-;
       matrix
       Human      00110101
       Chimp      0011011?
       Gorilla    01110001
       Orangutan  11011000
       Gibbon     11001010
       ;
    end;
    """

    static let oneCharacter = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=1;
       format datatype=Standard symbols="012" missing=? gap=-;
       matrix
       Human      0
       Chimp      0
       Gorilla    1
       Orangutan  2
       Gibbon     2
       ;
    end;
    """

    static let binaryCharacter = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=1;
       format datatype=Standard symbols="01" missing=? gap=-;
       matrix
       Human      0
       Chimp      0
       Gorilla    1
       Orangutan  1
       Gibbon     0
       ;
    end;
    """

    static let otherBinaryCharacter = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=1;
       format datatype=Standard symbols="01" missing=? gap=-;
       matrix
       Human      1
       Chimp      0
       Gorilla    1
       Orangutan  0
       Gibbon     0
       ;
    end;
    """

    static let codingGene = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=12;
       format datatype=dna missing=? gap=-;
       matrix
       Human      ATGGCTAAAGGT
       Chimp      ATGGCTAAGGGT
       Gorilla    ATGGCAAAAGGC
       Orangutan  ATGGCCAAAGGA
       Gibbon     ATGTCTAAAGGT
       ;
    end;
    """

    static let traits = """
    #NEXUS
    begin data;
       dimensions ntax=5 nchar=3;
       format datatype=Continuous missing=? gap=-;
       matrix
       Human      4.09  1.75  0.31
       Chimp      3.61  1.62  ?
       Gorilla    4.90  1.83  0.36
       Orangutan  4.56  1.74  0.52
       Gibbon     2.75  1.30  0.71
       ;
    end;
    """

    func testMorphologicalAndContinuousDataAreRead() throws {
        let analysis = Analysis(name: "data")
        keptAnalyses.append(analysis)
        let reader = ReadData(frameOnCanvas: frame, analysis: analysis)

        let morphology = try XCTUnwrap(try reader.readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology)).first)
        XCTAssertEqual(morphology.dataType, .Standard)
        XCTAssertEqual(morphology.numTaxa, 5)
        XCTAssertEqual(morphology.getNumCharacters().1, 8)
        XCTAssertEqual(morphology.stateLabels, "01")
        XCTAssertEqual(morphology.getTaxonData(name: "Human")?.characterDataString(), "00110101")
        XCTAssertEqual(morphology.getTaxonData(name: "Chimp")?.characterDataString(), "0011011?", "a character that is unknown stays unknown")
        // written out for RevBayes, and read back the same
        let written = directory.appendingPathComponent("written.nex")
        try morphology.writeNexusFile(dataFileURL: written)
        let again = try XCTUnwrap(try reader.readMatrixDataTask(written).first)
        XCTAssertEqual(again.getTaxonData(name: "Gibbon")?.characterDataString(), "11001010")

        let traits = try XCTUnwrap(try reader.readMatrixDataTask(try file("traits.nex", ReadTreeTests.traits)).first)
        XCTAssertEqual(traits.dataType, .Continuous)
        XCTAssertEqual(traits.getNumCharacters().1, 3)
        let human = try XCTUnwrap(traits.getTaxonData(name: "Human") as? TaxonDataContinuous)
        XCTAssertEqual(human.variables, [4.09, 1.75, 0.31])
        let chimp = try XCTUnwrap(traits.getTaxonData(name: "Chimp") as? TaxonDataContinuous)
        XCTAssertTrue(chimp.variables[2].isNaN, "a value that is missing is not a number")
        XCTAssertEqual(chimp.characterDataString(), "3.61 1.62 ?")
        let writtenTraits = directory.appendingPathComponent("written-traits.nex")
        try traits.writeNexusFile(dataFileURL: writtenTraits)
        let traitsAgain = try XCTUnwrap(try reader.readMatrixDataTask(writtenTraits).first)
        XCTAssertEqual((traitsAgain.getTaxonData(name: "Gibbon") as? TaxonDataContinuous)?.variables, [2.75, 1.30, 0.71])

        // saved with a document and restored
        let data = try NSKeyedArchiver.archivedData(withRootObject: [morphology, traits], requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [DataMatrix])
        XCTAssertEqual(restored.map { $0.dataType }, [.Standard, .Continuous])
        XCTAssertEqual(restored[0].getTaxonData(name: "Chimp")?.characterDataString(), "0011011?", "morphological data comes back from a saved document")
        XCTAssertEqual((restored[1].getTaxonData(name: "Human") as? TaxonDataContinuous)?.variables, [4.09, 1.75, 0.31])
    }

    /// The library's models of morphological and of continuous characters, each with data of its kind.
    func testTheLibraryModelsOfMorphologicalAndContinuousCharacters() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        // (and the codon model, whose data is DNA that is translated)
        let entries = library.models.filter { (["Standard", "Continuous"].contains($0.dataType) || $0.id == "Codon_dNdS") && $0.id != "FossilizedBirthDeath" }
        XCTAssertEqual(Set(entries.map { $0.id }), ["Mk", "Mkv", "Mkv_Gamma", "Covariomorph", "Mk_AncestralStates", "BrownianMotion", "BrownianMotion_Multivariate",
                                                    "OrnsteinUhlenbeck", "BrownianMotion_Relaxed", "FreeK_AncestralStates", "FreeK_Irreversible", "FreeK_ThreeStates", "FreeK_ThreeStates_RJ",
                                                    "Codon_dNdS", "CorrelatedCharacters", "CorrelatedCharacters_RJ", "HiddenRates_RJ"])
        for entry in entries {
            // as it comes from the library, with nothing connected: drawn, and waiting
            let (waiting, _) = try modelAnalysis(withData: false, connected: false)
            let first = waiting.readRev(entry.text)
            XCTAssertTrue(first.problems.isEmpty, "\(entry.id): \(first.notesText)")
            XCTAssertFalse(first.nodes.isEmpty, entry.id)
            XCTAssertFalse(waiting.isResolved, entry.id)
            XCTAssertFalse(first.notes.isEmpty, "\(entry.id) says what it waits for")

            // with data of its kind (and a tree, if it is given one): RevBayes runs it
            let (model, _) = try modelAnalysis(withData: false, connected: entry.needsTree)
            // (traits measured in every species: RevBayes cannot work out the probability of several traits together if one is missing)
            let complete = ReadTreeTests.traits.replacingOccurrences(of: "1.62  ?", with: "1.62  0.33")
            let fixture = entry.dataType == "Continuous" ? complete : (["Mk_AncestralStates", "FreeK_ThreeStates", "FreeK_ThreeStates_RJ"].contains(entry.id) ? ReadTreeTests.oneCharacter : ReadTreeTests.morphology)
            // (one matrix, or the two characters of a model of two, or a gene that codes for protein)
            var fixtures = [fixture]
            if entry.id.hasPrefix("CorrelatedCharacters") { fixtures = [ReadTreeTests.binaryCharacter, ReadTreeTests.otherBinaryCharacter] }
            if entry.id == "HiddenRates_RJ" { fixtures = [ReadTreeTests.binaryCharacter] }
            if entry.id == "Codon_dNdS" { fixtures = [ReadTreeTests.codingGene] }
            let reader = ReadData(frameOnCanvas: frame, analysis: model.analysis)
            model.alignedDataMatrices = try fixtures.enumerated().map { index, text in
                try XCTUnwrap(try reader.readMatrixDataTask(try file("\(entry.id)_\(index + 1).nex", text)).first)
            }
            XCTAssertEqual(Set(model.alignedDataMatrices.map { $0.matrixName }).count, fixtures.count, "each matrix is known by the name of its file")
            let second = model.readRev(entry.text)
            XCTAssertTrue(second.notes.isEmpty, "\(entry.id): \(second.notesText)")
            let text = try build(model, named: entry.id)
            XCTAssertTrue(text.contains(entry.dataType == "Continuous" ? "readContinuousCharacterData(" : "readDiscreteCharacterData("), text)
            // data made from what was read is made again where the variable is clamped
            if entry.id == "Codon_dNdS" { XCTAssertTrue(text.contains(".clamp(data_1.translateCharacters(\"Codon\"))"), text) }
            if entry.id == "HiddenRates_RJ" { XCTAssertTrue(text.contains(".clamp(data_1.expandCharacters(2))"), text) }
            if entry.id == "CorrelatedCharacters" { XCTAssertTrue(text.contains(".clamp(combineCharacter(data_1, data_2))"), text) }
            if entry.id == "BrownianMotion" {
                // the script uses the first trait only: the others are set aside in the data, and left out of the analysis
                XCTAssertEqual(model.alignedDataMatrices[0].getActiveCharacters().filter { $0 < 3 }, [0])
                XCTAssertTrue(text.contains("data_1.excludeCharacter(v(2, 3))"), text)
            }
        }
    }

    func testTheReversibleJumpModelAsItIsRun() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let entry = try XCTUnwrap(library.model(withID: "RJ_NonReversible"))
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        model.readRev(entry.text)
        let text = try ModelRevGenerator(model: model, dataDirectory: directory).generate().text
        print(text)
        // the tree: rooted, with no outgroup, started from the tree that was read, its topology left alone
        XCTAssertTrue(text.contains("tree_1 <- readBranchLengthTrees("), text)
        XCTAssertTrue(text.contains("branchLengthDistribution=dnExponential(10.0)"), text)
        XCTAssertTrue(text.contains("rooted=rooted") || text.contains("rooted=tree_rooted"), text)
        XCTAssertFalse(text.contains("outgroup="), "a rooted tree is not given an outgroup")
        XCTAssertTrue(text.contains("tree.setValue(tree_1)"), text)
        XCTAssertTrue(text.contains("moves.append( mvMPQTree(tree, weight=30.0, updateRoot=TRUE) )"), text)
        XCTAssertTrue(text.contains("moves.append( mvReversibilityAwareBranchLengthScale(tree, weight=30.0) )"), text)
        XCTAssertFalse(text.contains("mvNNI"), text)
        XCTAssertFalse(text.contains("mvSPR"), text)
        // the rate matrix, and the jump between the models
        XCTAssertTrue(text.contains("Q ~ dnNucleotideRateMatrixMixture(alpha=Q_prior)"), text)
        XCTAssertTrue(text.contains("moves.append( mvMPQRateMatrix(Q, weight=50.0, tune=TRUE, tuneModelPrior=TRUE) )"), text)
        XCTAssertTrue(text.contains("alpha.setValue(1.0)"), text)
        // what is recorded
        XCTAssertTrue(text.contains("is_reversible := Q.isReversible()"), text)
        XCTAssertTrue(text.contains("prob_reversible := ifelse("), text)
        XCTAssertTrue(text.contains("ln_prior_odds := Q.lnPriorOdds()"), text)
        XCTAssertTrue(text.contains("u := Q.getU()"), text)
        XCTAssertTrue(text.contains("tree_length := tree.treeLength()"), text)

        // the MCMC Tool takes the moves of the model as the moves of its variables
        let script = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        let q = try XCTUnwrap(script.sampledVariables.first { $0.name == "Q" })
        XCTAssertEqual(q.defaultMoves.map { $0.revName }, ["mvMPQRateMatrix"])
        XCTAssertEqual(q.defaultMoves.first?.options, "tune=TRUE, tuneModelPrior=TRUE")
        XCTAssertTrue(script.startingTreeNotes.isEmpty, "the tree that was read has its branch lengths")
        XCTAssertNil(model.inputTrees[0].newickWithStartingLengths)

        // A tree without branch lengths (that of a parsimony search, say) is nothing a chain can
        // start from: RevBayes finds no state with a probability. It is given lengths to start from.
        let branches = model.inputTrees[0].tSequence.filter { $0.ancestor != nil }
        let lengths = branches.map { $0.branchLength }
        for branch in branches { branch.branchLength = 0 }
        let bare = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertTrue(bare.text.contains("start_tree <- readBranchLengthTrees("), bare.text)
        XCTAssertTrue(bare.text.contains("tree.setValue(start_tree)"), bare.text)
        XCTAssertFalse(bare.text.contains("tree.setValue(tree_1)"), bare.text)
        XCTAssertEqual(bare.startingTreeNotes, ["The tree that tree starts from has no branch lengths. Every branch is given a length of 0.1 to start from."])
        let given = try XCTUnwrap(model.inputTrees[0].newickWithStartingLengths)
        XCTAssertEqual(given.mended, branches.count)
        XCTAssertEqual(given.newick.components(separatedBy: ":0.1").count - 1, branches.count, given.newick)
        _ = try build(model, named: "rj_no_lengths")

        // one branch of length zero, among branches that have lengths: a tenth of the mean of the others
        for (branch, length) in zip(branches, lengths) { branch.branchLength = length }
        branches[0].branchLength = 0
        let one = try XCTUnwrap(model.inputTrees[0].newickWithStartingLengths)
        XCTAssertEqual(one.mended, 1)
        XCTAssertEqual(one.length, lengths.dropFirst().reduce(0, +) / Double(lengths.count - 1) / 10, accuracy: 1e-12)
        let mended = try ModelRevGenerator(model: model, dataDirectory: directory).generate()
        XCTAssertEqual(mended.startingTreeNotes.count, 1)
        XCTAssertTrue(mended.startingTreeNotes[0].hasPrefix("The tree that tree starts from has a branch with no length, or a length of zero or less. It is given a length of "), mended.startingTreeNotes[0])
        _ = try build(model, named: "rj_one_zero")
        branches[0].branchLength = lengths[0]
    }

    /// The tutorial itself, on its own data, if that is at hand.
    func testTheReversibleJumpTutorialOnItsData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-data")
        let dataFile = folder.appendingPathComponent("anolis.nex"), treeFile = folder.appendingPathComponent("anolis.tre")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: dataFile.path) && FileManager.default.fileExists(atPath: treeFile.path), "The data of the tutorial are not at hand.")
        let scripts = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-scripts")
        let tutorial = try String(contentsOf: scripts.appendingPathComponent("rj_nr_tr__rj_nonreversible.Rev"), encoding: .utf8)

        let analysis = Analysis(name: "anolis")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model]
        try reader.read(treeFile)
        XCTAssertTrue(reader.treesAreRooted)
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(dataFile)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))

        // the script of the tutorial, as it is on the web site
        let imported = model.readRev(tutorial)
        XCTAssertTrue(imported.notes.isEmpty, imported.notesText)
        let text = try build(model, named: "anolis")
        print(text)
        let taxa = model.alignedDataMatrices[0].numTaxa
        XCTAssertTrue(text.contains("moves.append( mvMPQTree(tree, weight=\(ModelRevGenerator.number(Double(2 * taxa - 1))), updateRoot=TRUE) )"), text)
        XCTAssertTrue(text.contains("tuneModelPrior=TRUE"), text)
    }

    // MARK: - Tuning, and the options of moves, in the MCMC Tool

    func testTheTuningIntervalAndTheOptionsOfMovesAreSetInTheMCMCTool() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: model.analysis)
        model.analysis.tools.append(mcmc)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        model.readRev(try XCTUnwrap(library.model(withID: "RJ_NonReversible")).text)

        // left alone, the moves are tuned ten times in the burn-in
        mcmc.burnin = 20000
        XCTAssertEqual(mcmc.tuningInterval, 0)
        XCTAssertEqual(mcmc.effectiveTuningInterval, 2000)
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("mymcmc.burnin(generations=20000, tuningInterval=2000)"))
        // as the tutorial has it
        mcmc.tuningInterval = 500
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("mymcmc.burnin(generations=20000, tuningInterval=500)"))
        // never longer than the burn-in itself
        mcmc.burnin = 300
        XCTAssertEqual(mcmc.effectiveTuningInterval, 300)
        mcmc.burnin = 20000

        // the options of the moves the model brought are there to see, and to change
        let move = try XCTUnwrap(mcmc.moves.first { $0.variable == "Q" })
        XCTAssertEqual(move.options, "tune=TRUE, tuneModelPrior=TRUE")
        XCTAssertEqual(MCMCWindowController.tidyOptions(" tune=TRUE ,, polyhedronAlpha=10.0, weight = 3, "), "tune=TRUE, polyhedronAlpha=10.0")
        move.options = MCMCWindowController.tidyOptions("tune=TRUE, tuneModelPrior=TRUE, polyhedronAlpha=10.0, polyhedronCenter=v(0.4, 0.5, 0.6)")
        let text = try mcmc.script(outputDirectory: directory).text
        XCTAssertTrue(text.contains("moves.append( mvMPQRateMatrix(Q, weight=50.0, tune=TRUE, tuneModelPrior=TRUE, polyhedronAlpha=10.0, polyhedronCenter=v(0.4, 0.5, 0.6)) )"), text)

        // saved and restored
        let data = try NSKeyedArchiver.archivedData(withRootObject: model.analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restored = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        keptAnalyses.append(restored)
        let restoredMCMC = try XCTUnwrap(restored.tools.compactMap { $0 as? MCMC }.first)
        XCTAssertEqual(restoredMCMC.tuningInterval, 500)
        XCTAssertEqual(restoredMCMC.moves.first { $0.variable == "Q" }?.options, move.options)

        // the window: a field for the interval, a column for the options
        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let content = try XCTUnwrap(windowController.window?.contentView)
        func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            return view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + all(type, in: $0) }
        }
        XCTAssertTrue(all(NSTextField.self, in: content).contains { $0.stringValue == "Tune the moves every:" })
        XCTAssertTrue(all(NSTextField.self, in: content).contains { $0.stringValue == "500" })
        windowController.window?.appearance = NSAppearance(named: .aqua)
        windowController.window?.setContentSize(NSSize(width: 900, height: 560))
        for tabView in all(NSTabView.self, in: content) + [content].compactMap({ $0 as? NSTabView }) {
            for (index, item) in tabView.tabViewItems.enumerated() {
                tabView.selectTabViewItem(at: index)
                windowController.window?.layoutIfNeeded()
                windowController.window?.displayIfNeeded()
                if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                    content.cacheDisplay(in: content.bounds, to: bitmap)
                    let name = "mcmc-window-\(item.label.lowercased().replacingOccurrences(of: " ", with: "-")).png"
                    try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name))
                }
            }
        }
        for tabView in all(NSTabView.self, in: content) + [content].compactMap({ $0 as? NSTabView }) where tabView.numberOfTabViewItems > 1 {
            tabView.selectTabViewItem(at: 1)     // Moves
        }
        let table = try XCTUnwrap(all(NSTableView.self, in: content).first { $0.tableColumns.contains { $0.title == "Options" } })
        XCTAssertEqual(table.tableColumns.map { $0.title }, ["Use", "Variable", "Move", "Weight", "Options"])
    }

    /// The reversible-jump model as the MCMC Tool runs it, on the data of the tutorial: is the prior on the models adapted in burn-in?
    func testThePriorOddsAreAdaptedInBurnIn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-data")
        let dataFile = folder.appendingPathComponent("anolis.nex"), treeFile = folder.appendingPathComponent("anolis.tre")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: dataFile.path), "The data of the tutorial are not at hand.")
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let analysis = Analysis(name: "anolis")
        keptAnalyses.append(analysis)
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [reader, model, mcmc]
        try reader.read(treeFile)
        model.alignedDataMatrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(dataFile)
        analysis.arrows.append(try XCTUnwrap(Connection(to: model, from: reader, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        model.readRev(try XCTUnwrap(library.model(withID: "RJ_NonReversible")).text)

        mcmc.burnin = 200
        mcmc.tuningInterval = 20
        mcmc.generations = 50
        mcmc.runs = 1
        let out = directory.appendingPathComponent("run")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let script = try mcmc.script(outputDirectory: out)
        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
        let scriptFile = out.appendingPathComponent("analysis.Rev")
        try script.text.write(to: scriptFile, atomically: true, encoding: .utf8)
        _ = bridge.takeOutput()
        XCTAssertEqual(bridge.sourceFile(scriptFile.path), 0, bridge.takeOutput() ?? "")
        var report = script.text + "\n\n=====\n"
        for file in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil) where file.pathExtension == "log" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("#") }
            let header = lines[0].components(separatedBy: "\t")
            report += file.lastPathComponent + "\n" + header.joined(separator: " | ") + "\n"
            for name in ["ln_prior_odds", "prob_reversible"] {
                if let column = header.firstIndex(of: name) {
                    let values = lines.dropFirst().map { $0.components(separatedBy: "\t")[column] }
                    report += "\(name): \(values.prefix(5).joined(separator: ", ")) ... \(values.suffix(3).joined(separator: ", "))  (\(Set(values).count) distinct of \(values.count))\n"
                }
            }
        }
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("rj-burnin-report.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(script.text.contains("tuneModelPrior=TRUE"), script.text)
    }

    /// A variable whose moves were all removed could not be given a move again:
    /// Add Move only added to a variable that had a row in the table.
    func testAMoveCanBeAddedForAVariableThatHasNone() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: model.analysis)
        model.analysis.tools.append(mcmc)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        model.readRev(try XCTUnwrap(library.model(withID: "RJ_NonReversible")).text)
        mcmc.updateMoves()
        XCTAssertEqual(mcmc.moves.filter { $0.variable == "tree" }.map { $0.revName },
                       ["mvBranchLengthScale", "mvReversibilityAwareBranchLengthScale", "mvMPQTree"])

        // as in the analysis that was saved: the tree has no moves left
        mcmc.moves = mcmc.moves.filter { $0.variable != "tree" }
        mcmc.updateMoves()
        XCTAssertFalse(mcmc.moves.contains { $0.variable == "tree" }, "moves that were removed stay removed")
        XCTAssertFalse(try mcmc.script(outputDirectory: directory).text.contains("(tree, weight="))

        let windowController = MCMCWindowController(tool: mcmc)
        windowController.showWindow(nil)
        defer { windowController.close() }
        // the moves RevBayes has for a rooted tree with branch lengths are offered
        let offered = windowController.moveChoices(for: MoveSetting(variable: "tree", revName: "", weight: 1)).filter { !$0.isEmpty }
        for move in ["mvBranchLengthScale", "mvReversibilityAwareBranchLengthScale", "mvMPQTree"] {
            XCTAssertTrue(offered.contains(move), "\(move) is not among \(offered)")
        }
        let added = try XCTUnwrap(windowController.addMove(forVariable: "tree"))
        XCTAssertEqual(added.variable, "tree")
        XCTAssertTrue(offered.contains(added.revName))
        // its row is where the tree's moves belong: before those of Q and alpha
        XCTAssertEqual(mcmc.moves.first?.variable, "tree")
        added.revName = "mvMPQTree"
        added.weight = 30
        added.options = "updateRoot=TRUE"
        XCTAssertTrue(try mcmc.script(outputDirectory: directory).text.contains("moves.append( mvMPQTree(tree, weight=30.0, updateRoot=TRUE) )"))
        // and another, different from the first
        let second = try XCTUnwrap(windowController.addMove(forVariable: "tree"))
        XCTAssertNotEqual(second.revName, "mvMPQTree")
        XCTAssertNil(windowController.addMove(forVariable: "no_such_variable"))

        // Reset to Defaults brings back the moves the model came with
        mcmc.resetMoves()
        mcmc.updateMoves()
        XCTAssertEqual(mcmc.moves.filter { $0.variable == "tree" }.map { $0.revName },
                       ["mvBranchLengthScale", "mvReversibilityAwareBranchLengthScale", "mvMPQTree"])
    }

    /// A tree that is clamped is not sampled and has no moves; the MCMC Tool says so.
    func testTheMCMCToolSaysWhichVariablesAreObserved() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let mcmc = MCMC(frameOnCanvas: frame, analysis: model.analysis)
        model.analysis.tools.append(mcmc)
        model.analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        model.readRev(try XCTUnwrap(library.model(withID: "RJ_NonReversible")).text)
        let tree = try XCTUnwrap(model.nodes.first { $0.parameterName == "tree" })
        XCTAssertNil(tree.observedValue, "the model starts the tree from the tree that was read; it does not clamp it")

        let windowController = MCMCWindowController(tool: mcmc)
        XCTAssertTrue(windowController.observedVariablesNote.contains("seq"))
        XCTAssertFalse(windowController.observedVariablesNote.contains("tree (clamped"), windowController.observedVariablesNote)
        XCTAssertTrue(mcmc.moves.contains { $0.variable == "tree" })

        // clamped, as in the analysis that was saved
        tree.observedValue = TypeBundle(inputTree: 1, fileName: "primates.tre")
        windowController.reloadMoves()
        XCTAssertFalse(mcmc.moves.contains { $0.variable == "tree" }, "\(mcmc.moves.map { $0.variable }) \(String(describing: try? ModelRevGenerator(model: model, dataDirectory: directory).generate().sampledVariables.map { $0.name })) \(model.unresolvedReasons)")
        XCTAssertTrue(windowController.observedVariablesNote.contains("tree (clamped to Tree 1 of \"primates.tre\")"), windowController.observedVariablesNote)
        XCTAssertNil(windowController.addMove(forVariable: "tree"), "an observed variable takes no moves")

        // let go again, it is sampled, with the moves of the model
        tree.observedValue = nil
        windowController.reloadMoves()
        XCTAssertEqual(mcmc.moves.filter { $0.variable == "tree" }.map { $0.revName },
                       ["mvBranchLengthScale", "mvReversibilityAwareBranchLengthScale", "mvMPQTree"])
    }

    /// The reversible-jump model run by the MCMC Tool itself, burn-in in pieces and all:
    /// the prior odds of the two models are adapted, and the trees reach the Tree Set.
    func testTheMCMCToolAdaptsThePriorOddsAndDeliversRootedTrees() throws {
        let library = ModelLibrary(downloadFolder: directory.appendingPathComponent("downloaded"))
        let (model, _) = try modelAnalysis(withData: true, connected: true)
        let analysis = model.analysis
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [mcmc, treeSet, numbers]
        analysis.arrows.append(try XCTUnwrap(Connection(to: mcmc, from: model, type: .purple)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: treeSet, from: mcmc, type: .treedata)))
        analysis.arrows.append(try XCTUnwrap(Connection(to: numbers, from: mcmc, type: .parameterSamples)))
        model.readRev(try XCTUnwrap(library.model(withID: "RJ_NonReversible")).text)

        mcmc.burnin = 400
        mcmc.tuningInterval = 40
        mcmc.generations = 100
        mcmc.runs = 1
        mcmc.longestSegment = 40        // many pieces, as a long run on real data has
        let watcher = ProgressWatcher()
        mcmc.delegate = watcher
        let finished = expectation(description: "the analysis finishes")
        var outcome: MCMC.RunOutcome?
        mcmc.run { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 300)
        XCTAssertEqual(outcome, .finished, mcmc.log)

        // while it ran, the tool showed its progress bar and no spinner as well
        XCTAssertEqual(watcher.spinnerStarts, 0)
        XCTAssertEqual(watcher.fractions.first ?? nil, 0.0)
        XCTAssertTrue(watcher.fractions.contains { ($0 ?? 0) > 0.5 })
        XCTAssertNil(watcher.fractions.last ?? 0, "the bar is taken away at the end")

        // the trees: rooted, each written with a length on its root
        XCTAssertEqual(treeSet.trees.count, mcmc.sampledTreeCount)
        XCTAssertGreaterThan(treeSet.trees.count, 5, mcmc.log)
        XCTAssertEqual(treeSet.trees.first?.taxonNames.count, 5)
        XCTAssertEqual(treeSet.trees.first?.isRooted, true)

        // the prior odds: moved away from where they start, and the same in every sample
        let odds = try XCTUnwrap(numbers.traces.first { $0.name == "ln_prior_odds" }, "\(numbers.traces.map { $0.name })")
        let values = Set(odds.runs.flatMap { $0 })
        XCTAssertEqual(values.count, 1, "held fixed while the chain is sampled: \(values)")
        XCTAssertNotEqual(values.first, 0, "adapted in burn-in")
    }

    // MARK: - A look at a saved analysis (writes a report; asserts nothing)

    func testDescribeASavedAnalysis() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("user-files")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "revgui" }
        try XCTSkipIf(files.isEmpty, "No saved analysis is at hand.")
        var report = ""
        for file in files {
            let document = Document()
            addTeardownBlock { document.updateChangeCount(.changeCleared); document.close() }
            try document.read(from: try Data(contentsOf: file), ofType: "revgui")
            let analysis = document.analysis
            report += "===== \(file.lastPathComponent)\n"
            for tool in analysis.tools {
                report += "tool: \(type(of: tool)) \(tool.descriptiveName)"
                if let data = tool as? DataTool { report += "  matrices=\(data.dataMatrices.count) trees=\(data.trees.count)" }
                if let reader = tool as? ReadTree { report += "  \(reader.summary)" }
                if let set = tool as? TreeSet { report += "  sources=\(set.sources.map { "\($0.key.prefix(30)):\($0.count)" })" }
                if let connectable = tool as? Connectable { report += "  inlets=\(connectable.inlets.map { "\($0.type.rawValue)\($0.isConnected ? "*" : "")" }) outlets=\(connectable.outlets.map { "\($0.type.rawValue)\($0.isConnected ? "*" : "")" })" }
                report += "\n   unresolved: \(tool.unresolvedReasons)\n"
            }
            for arrow in analysis.arrows {
                report += "arrow: \(type(of: arrow.from)) -> \(type(of: arrow.to))  [\(arrow.type.rawValue)]\n"
            }
            for case let model as Model in analysis.tools {
                report += "model: \(model.nodes.count) nodes, input trees \(model.inputTrees.count)\n"
                for node in model.nodes {
                    report += "   \(node.parameterName ?? "?") [\(node.node.type)] \(node.nodeType?.rawValue ?? "") \(node.distribution?.revName ?? "") start=\(node.startingValue?.valueString ?? "-") preferred=\(node.preferredMoves?.map { "\($0.revName)(\($0.weight); \($0.options))" } ?? [])\n"
                }
            }
            for case let mcmc as MCMC in analysis.tools {
                report += "mcmc: generations=\(mcmc.generations) burnin=\(mcmc.burnin) tuning=\(mcmc.tuningInterval) runs=\(mcmc.runs)\n"
                for move in mcmc.moves { report += "   move \(move.variable): \(move.revName) w=\(move.weight) on=\(move.isEnabled) options=[\(move.options)]\n" }
                for monitor in mcmc.monitors { report += "   monitor \(monitor.kind) every \(monitor.every) on=\(monitor.isEnabled)\n" }
                let out = directory.appendingPathComponent("described")
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                do {
                    // as it would be run, but short
                    let generations = mcmc.generations, burnin = mcmc.burnin
                    report += "\n--- script as saved ---\n" + (try mcmc.script(outputDirectory: out).text)
                    mcmc.generations = 60; mcmc.burnin = min(burnin, 100)
                    let script = try mcmc.script(outputDirectory: out)
                    mcmc.generations = generations; mcmc.burnin = burnin
                    for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
                    let scriptFile = out.appendingPathComponent("analysis.Rev")
                    try script.text.write(to: scriptFile, atomically: true, encoding: .utf8)
                    let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
                    _ = bridge.takeOutput()
                    let outcome = bridge.sourceFile(scriptFile.path)
                    report += "\n--- short run: outcome \(outcome) ---\n" + String((bridge.takeOutput() ?? "").suffix(1500)) + "\n"
                    for produced in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil) {
                        let text = (try? String(contentsOf: produced, encoding: .utf8)) ?? ""
                        report += "file \(produced.lastPathComponent): \(text.components(separatedBy: "\n").count) lines\n"
                        if produced.pathExtension == "trees" {
                            let lines = text.components(separatedBy: "\n")
                            report += "   line 2: \(lines.count > 1 ? String(lines[1].prefix(160)) : "")\n   ...end: \(lines.count > 1 ? String(lines[1].suffix(80)) : "")\n"
                            report += "   read by the MCMC Tool: \(MCMC.newickStrings(inTreeTrace: text).count) strings, \(MCMC.newickStrings(inTreeTrace: text).compactMap { try? Tree(newickString: $0) }.count) trees; by the tree reader: \(TreeFileReader.trees(in: text).count)\n"
                        }
                    }
                } catch {
                    report += "script: \(error)\n"
                }
            }
        }
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("saved-analysis-report.txt"), atomically: true, encoding: .utf8)
    }

    /// Open a blank document and then a saved one, as the user does, and see what is said to have changed.
    func testOpeningTheSavedAnalysisBesideABlankOne() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("user-files/test2.revgui")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: file.path), "No saved analysis is at hand.")
        var report = ""
        let controller = NSDocumentController.shared
        let blank = try XCTUnwrap(try controller.openUntitledDocumentAndDisplay(true) as? Document)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        report += "blank edited after opening: \(blank.isDocumentEdited)\n"
        blank.updateChangeCount(.changeCleared)

        var seen: [String: Int] = [:]
        let token = NotificationCenter.default.addObserver(forName: .didUpdateDocument, object: nil, queue: nil) { note in
            let what = note.object.map { "\(type(of: $0))" } ?? "nil"
            let current = (NSDocumentController.shared.currentDocument as? Document).map { $0 === blank ? "blank" : "other" } ?? "none"
            seen["\(what) | current=\(current) | blank edited=\(blank.isDocumentEdited)", default: 0] += 1
        }
        let opened = expectation(description: "opened")
        var saved: Document?
        controller.openDocument(withContentsOf: file, display: true) { document, _, error in
            saved = document as? Document
            if let error = error { report += "error: \(error)\n" }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 60)
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        NotificationCenter.default.removeObserver(token)
        report += "after opening the saved one: blank edited=\(blank.isDocumentEdited) saved edited=\(saved?.isDocumentEdited ?? false)\n"
        for (key, count) in seen.sorted(by: { $0.key < $1.key }) { report += "   \(count) x \(key)\n" }

        if let saved = saved {
            for case let mcmc as MCMC in saved.analysis.tools {
                let variables = mcmc.updateMoves()
                report += "sampled variables: \(variables.map { $0.name })\n"
                report += "moves: \(mcmc.moves.map { "\($0.variable):\($0.revName)" })\n"
                mcmc.resetMoves()
                mcmc.updateMoves()
                report += "after reset: \(mcmc.moves.map { "\($0.variable):\($0.revName)" })\n"
                if let model = mcmc.model, let tree = model.nodes.first(where: { $0.parameterName == "tree" }) {
                    report += "tree: observed=\(String(describing: tree.observedValue)) clamped=\(tree.clamped) type=\(tree.nodeType?.rawValue ?? "")\n"
                }
            }
            saved.updateChangeCount(.changeCleared)
            saved.close()
        }
        let blankWasChanged = blank.isDocumentEdited
        blank.updateChangeCount(.changeCleared)
        blank.close()
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("open-beside-blank-report.txt"), atomically: true, encoding: .utf8)
        XCTAssertFalse(blankWasChanged, "opening a saved analysis is not a change to the blank one: \(report)")
    }

    // MARK: - Every script of every tutorial, with its own data (writes a report; asserts nothing)

    /// The text of a script with the scripts it sources written into it.
    func inlined(_ url: URL, root: URL, depth: Int = 0) -> String {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return RevSources.inlined(text, roots: [root]).text
    }

    /// The words a script gives names to: NAME = "word".
    func words(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for op in ["<-", "="] {
                guard let found = trimmed.range(of: op) else { continue }
                let name = trimmed[..<found.lowerBound].trimmingCharacters(in: .whitespaces)
                var value = trimmed[found.upperBound...].trimmingCharacters(in: .whitespaces)
                if let comment = value.range(of: "#") { value = value[..<comment.lowerBound].trimmingCharacters(in: .whitespaces) }
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2, !value.dropFirst().dropLast().contains("\""),
                   !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), result[name] == nil {
                    result[name] = String(value.dropFirst().dropLast())
                }
                break
            }
        }
        return result
    }

    /// The first file a script reads with one of the given functions, if its name is written out.
    func fileRead(by functions: [String], in text: String, root: URL) -> URL? {
        return filesRead(by: functions, in: text, root: root).first
    }

    /// Every file a script reads with one of the given functions, in the order it reads them.
    func filesRead(by functions: [String], in text: String, root: URL) -> [URL] {
        var found: [(String.Index, URL)] = []
        for function in functions {
            var search = text.startIndex..<text.endIndex
            while let foundAt = text.range(of: function + "(", range: search) {
                let rest = text[foundAt.upperBound...]
                // the name of the file: words in quotes, and names the script gave to words, joined by +
                let argument = rest.prefix(200).prefix { $0 != ")" && $0 != "," }
                var path = ""
                var known = true
                var numbered = false
                let named = RevSources.words(in: text)
                // The text an expression stands for: words in quotes, names the script gave to words, a word of a list the
                // script fills in a loop (mol_fn[i], where mol_fn[i] = folder + "gene_" + i + ".nex"), and the index of a
                // loop, which stands for the number in the names of numbered files.
                func spelled(_ expression: Substring, depth: Int = 0) -> String? {
                    var result = ""
                    for part in expression.split(separator: "+") {
                        var piece = part.trimmingCharacters(in: .whitespaces)
                        if let equals = piece.firstIndex(of: "="), !piece.hasPrefix("\"") { piece = String(piece[piece.index(after: equals)...]).trimmingCharacters(in: .whitespaces) }
                        if piece.hasPrefix("\""), piece.hasSuffix("\""), piece.count >= 2 {
                            result += piece.dropFirst().dropLast()
                        } else if let value = words(in: text)[piece] ?? named[piece] {
                            result += value
                        } else if piece.hasSuffix("]"), piece.contains("["), depth < 3,
                                  let line = text.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { $0.hasPrefix(piece) && ($0.dropFirst(piece.count).trimmingCharacters(in: .whitespaces).hasPrefix("=") || $0.dropFirst(piece.count).trimmingCharacters(in: .whitespaces).hasPrefix("<-")) }),
                                  let sign = line.range(of: "=") ?? line.range(of: "<-"),
                                  let inner = spelled(Substring(line[sign.upperBound...].prefix { $0 != "#" }), depth: depth + 1) {
                            result += inner
                        } else if piece.allSatisfy({ $0.isLetter || $0 == "_" }), !piece.isEmpty, piece.count <= 3, !numbered {
                            result += "\u{0}"
                            numbered = true
                        } else {
                            return nil
                        }
                    }
                    return result
                }
                if let whole = spelled(argument) { path = whole } else { known = false }
                // (a script that is run from its own folder names its files from there: "../data/x" is "data/x" of the tutorial)
                while path.hasPrefix("../") || path.hasPrefix("./") { path = String(path.dropFirst(path.hasPrefix("../") ? 3 : 2)) }
                if known, numbered, let split = path.range(of: "\u{0}") {
                    // every file of that name with a number in the place of the index, in the order of the numbers
                    let before = root.appendingPathComponent(String(path[..<split.lowerBound]) + "x"), after = String(path[split.upperBound...])
                    let prefix = String(before.lastPathComponent.dropLast())
                    let all = (try? FileManager.default.contentsOfDirectory(at: before.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
                    let matching = all.compactMap { file -> (Int, URL)? in
                        let name = file.lastPathComponent
                        guard name.hasPrefix(prefix), name.hasSuffix(after), name.count > prefix.count + after.count,
                              let number = Int(name.dropFirst(prefix.count).dropLast(after.count)) else { return nil }
                        return (number, file)
                    }.sorted { $0.0 < $1.0 }
                    for (_, file) in matching where !found.contains(where: { $0.1 == file }) { found.append((foundAt.lowerBound, file)) }
                } else if known, !path.isEmpty {
                    let file = root.appendingPathComponent(path)
                    if FileManager.default.fileExists(atPath: file.path), !found.contains(where: { $0.1 == file }) { found.append((foundAt.lowerBound, file)) }
                }
                search = foundAt.upperBound..<text.endIndex
            }
        }
        return found.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    func testTheSummaryToolsOfAScriptAreDrawnInTheWorkspace() throws {
        let document = Document()
        addTeardownBlock {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        let analysis = document.analysis
        let model = Model(frameOnCanvas: NSRect(x: 80, y: 120, width: 50, height: 50), analysis: analysis)
        let sampler = MCMC(frameOnCanvas: NSRect(x: 280, y: 120, width: 50, height: 50), analysis: analysis)
        // (something already where the new tools would go: they are put below it)
        let inTheWay = NumberSet(frameOnCanvas: NSRect(x: 480, y: 120, width: 50, height: 50), analysis: analysis)
        analysis.tools = [model, sampler, inTheWay]
        analysis.arrows = [try XCTUnwrap(Connection(to: sampler, from: model, type: .purple))]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let content = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        let canvas = try XCTUnwrap(content.detailViewController.canvasViewController)
        XCTAssertEqual(canvas.children.compactMap { $0 as? CanvasToolViewController }.count, 3)

        model.readRev("""
        moves = VectorMoves()
        monitors = VectorMonitors()
        rate ~ dnExponential(10)
        moves.append( mvScale(rate, weight=1.0) )
        mymodel = model(rate)
        mymcmc = mcmc(mymodel, monitors, moves)
        mymcmc.run(generations=1000)
        trace = readTreeTrace("output/run.trees", treetype="clock", burnin=0.2)
        mapTree(trace, file="output/map.tree")
        mccTree(trace, file="output/mcc.tree")
        """)
        let settings = try XCTUnwrap(model.scriptAnalysis)
        let added = sampler.addTreeSummaryTools(for: settings)
        XCTAssertEqual(added.count, 3)
        NotificationCenter.default.post(name: .didUpdateAnalysis, object: analysis)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // drawn: the Tree Set and the two summaries, with their arrows
        let drawn = canvas.children.compactMap { ($0 as? CanvasToolViewController)?.tool }
        XCTAssertEqual(drawn.count, 6)
        XCTAssertTrue(added.allSatisfy { tool in drawn.contains { $0 === tool } })
        XCTAssertEqual(canvas.children.compactMap { $0 as? ArrowViewController }.count, 4)
        // clear of what was there, and of each other
        let frames = analysis.tools.map { $0.frameOnCanvas }
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] { XCTAssertFalse(a.intersects(b), "\(a) and \(b) overlap") }
        }
        XCTAssertTrue(added.allSatisfy { $0.frameOnCanvas.size == NSSize(width: 50, height: 50) })
        // not a second time
        XCTAssertTrue(sampler.addTreeSummaryTools(for: settings).isEmpty)
        XCTAssertEqual(analysis.tools.count, 6)

        // each is in the canvas, where it is said to be, and showing
        for controller in canvas.children.compactMap({ $0 as? CanvasToolViewController }) {
            XCTAssertTrue(controller.view.superview === canvas.canvasView, "a tool that is not in the canvas")
            XCTAssertEqual(controller.view.frame, controller.tool?.frameOnCanvas)
            XCTAssertFalse(controller.view.isHidden)
        }
        print("CANVAS \(canvas.canvasView.frame) visible \(canvas.canvasView.visibleRect) tools \(analysis.tools.map { $0.frameOnCanvas.origin })")
        // a picture of the workspace, to look at
        windowController.window?.appearance = NSAppearance(named: .aqua)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        if let view = windowController.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("summary-tools.png"))
        }
    }

    func testAToolKeepsItsSizeWhenTheWindowIsResized() throws {
        let document = Document()
        addTeardownBlock {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        let analysis = document.analysis
        let first = ReadData(frameOnCanvas: NSRect(x: 80, y: 80, width: 64, height: 64), analysis: analysis)
        let second = TreeSet(frameOnCanvas: NSRect(x: 280, y: 135, width: 50, height: 50), analysis: analysis)
        analysis.tools = [first, second]
        document.makeWindowControllers()
        let windowController = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
        windowController.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let content = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        for size in [NSSize(width: 1000, height: 700), NSSize(width: 1433, height: 977), NSSize(width: 911, height: 613), NSSize(width: 1777, height: 1201)] {
            windowController.window?.setContentSize(size)
            content.view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let canvas = try XCTUnwrap(content.detailViewController.canvasViewController)
        let views = canvas.children.compactMap { $0 as? CanvasToolViewController }
        // a view that has come to be a fraction of a point off, as on a magnified canvas, does not change its tool
        if let moved = views.first(where: { $0.tool === second }) {
            moved.view.frame = NSRect(x: 300.3, y: 140.6, width: 49.5895, height: 49.92684)
            moved.updateFrame()
            XCTAssertEqual(second.frameOnCanvas, NSRect(x: 300.3, y: 140.6, width: 50, height: 50))
            moved.view.frame = NSRect(x: 280, y: 135, width: 50, height: 50)
            moved.updateFrame()
        }
        print("TOOL VIEWS AFTER RESIZING: \(views.map { $0.view.frame }) TOOLS: \(first.frameOnCanvas) \(second.frameOnCanvas)")
        XCTAssertEqual(views.count, 2)
        XCTAssertEqual(Set(views.map { $0.view.frame.size.width }), [64, 50])
        XCTAssertEqual(Set(views.map { $0.view.frame.size.height }), [64, 50])
        XCTAssertEqual(first.frameOnCanvas.size, NSSize(width: 64, height: 64))
        XCTAssertEqual(second.frameOnCanvas, NSRect(x: 280, y: 135, width: 50, height: 50))
    }

    /// The documents of the tutorials, if a copy of them has been put where the tests can read it
    /// (in a folder called "tutorial-documents-check"): each opens, and its tools are the size the
    /// workspace gives a tool that is dropped on it.
    func testTheTutorialDocumentsOpenWithToolsOfTheUsualSize() throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        try XCTSkipIf(files.isEmpty, "The documents of the tutorials are not at hand.")
        let usual = (NSApp.delegate as? AppDelegate)?.preferencesManager.canvasObjectDimension ?? 50
        var wrong: [String] = []
        for file in files {
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: file)) as? DataSource, let analysis = source.analyses.first, !analysis.tools.isEmpty else {
                wrong.append("\(file.lastPathComponent): does not open")
                continue
            }
            for tool in analysis.tools where tool.frameOnCanvas.size != NSSize(width: usual, height: usual) {
                wrong.append("\(file.lastPathComponent): \(tool.name) is \(tool.frameOnCanvas.size)")
            }
        }
        XCTAssertTrue(wrong.isEmpty, wrong.prefix(10).joined(separator: "\n"))
        print("TUTORIAL DOCUMENTS CHECKED: \(files.count)")
    }

    /// In the Model Tool a variable is on a plate if it is drawn inside it: so in a document no
    /// variable may be drawn inside a plate it is not on, nor outside the plate it is on.
    func testTheTutorialDocumentsDrawEachVariableOnItsOwnPlate() throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        try XCTSkipIf(files.isEmpty, "The documents of the tutorials are not at hand.")
        var wrong: [String] = []
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: file)) as? DataSource, let analysis = source.analyses.first else { continue }
            keptAnalyses.append(analysis)
            for model in analysis.tools.compactMap({ $0 as? Model }) {
                // (set RELAYOUT to check the arrangement the Model Tool makes now, not the one saved in the document)
                if ProcessInfo.processInfo.environment["RELAYOUT"] != nil { model.applyTidyLayout(canvas: NSSize(width: 800, height: 800)) }
                for node in model.nodes {
                    for plate in model.plates {
                        let inside = plate.frameOnCanvas.intersection(node.frameOnCanvas) == node.frameOnCanvas
                        var member = plate.contains(node: node)
                        // (a variable on a plate inside this one is on this one too)
                        for inner in model.plates where !member {
                            var outer = inner.outerLoop
                            while let loop = outer, !member {
                                if loop === plate && inner.contains(node: node) { member = true }
                                outer = loop.outerLoop
                            }
                        }
                        if inside != member {
                            wrong.append("\(file.deletingLastPathComponent().lastPathComponent)/\(file.lastPathComponent): \(node.descriptiveName) is \(member ? "on" : "not on") the plate of \(plate.upperRange) but is drawn \(inside ? "inside" : "outside") it")
                        }
                    }
                }
            }
        }
        var perFile: [String: Int] = [:]
        for line in wrong { perFile[String(line.prefix { $0 != ":" }), default: 0] += 1 }
        print("PLATES CHECKED: \(files.count) documents, \(wrong.count) wrong\n" + perFile.sorted { $0.key < $1.key }.map { "PLATEFILE \($0.key)\t\($0.value)" }.joined(separator: "\n"))
        XCTAssertTrue(wrong.isEmpty, "\(wrong.count) variables: " + wrong.prefix(10).joined(separator: "\n"))
    }

    /// Arrange the models of the documents of the tutorials anew, and save them where they are:
    /// for documents made before an arrangement kept every variable clear of the plates it is
    /// not on. Only when asked for, by a file called "relayout-tutorial-documents" beside them.
    func testArrangeTheModelsOfTheTutorialDocumentsAnew() throws {
        let temporary = FileManager.default.temporaryDirectory
        try XCTSkipUnless(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("relayout-tutorial-documents").path), "Not asked for.")
        let place = temporary.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        var arranged = 0
        for file in files {
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: file)) as? DataSource, let analysis = source.analyses.first else { continue }
            keptAnalyses.append(analysis)
            let models = analysis.tools.compactMap { $0 as? Model }.filter { !$0.plates.isEmpty }
            guard !models.isEmpty else { continue }
            for model in models { model.applyTidyLayout(canvas: NSSize(width: 800, height: 800)) }
            try NSKeyedArchiver.archivedData(withRootObject: source).write(to: file)
            arranged += 1
        }
        print("DOCUMENTS ARRANGED ANEW: \(arranged) of \(files.count)")
    }

    /// Adds the tools of a complete analysis (the sampled parameters and trees, summed up and
    /// diagnosed) to documents that were made before the survey added them.
    func testAddTheSummaryAndDiagnosisToolsToTheTutorialDocuments() throws {
        let temporary = FileManager.default.temporaryDirectory
        try XCTSkipUnless(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("complete-tutorial-documents").path), "Not asked for.")
        let place = temporary.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        var completed = 0, report = ""
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: file)) as? DataSource, let analysis = source.analyses.first else { continue }
            keptAnalyses.append(analysis)
            var added: [ToolObject] = []
            for sampler in analysis.tools.compactMap({ $0 as? MCMC }) where sampler.model != nil { added += sampler.addSummaryAndDiagnosisTools() }
            guard !added.isEmpty else { continue }
            // (no two tools in the same place)
            let frames = analysis.tools.map { $0.frameOnCanvas }
            let clash = frames.indices.contains { i in frames.indices.contains { j in j > i && frames[i].intersects(frames[j]) } }
            try NSKeyedArchiver.archivedData(withRootObject: source).write(to: file)
            completed += 1
            report += "\(file.lastPathComponent)\t\(added.map { String(describing: type(of: $0)) }.joined(separator: " "))\(clash ? "\tTOOLS OVERLAP" : "")\n"
        }
        try report.write(to: temporary.appendingPathComponent("complete-tutorial-documents-report.txt"), atomically: true, encoding: .utf8)
        print("DOCUMENTS COMPLETED: \(completed) of \(files.count)")
    }

    /// Arranges the tools of every tutorial document that is at hand, when asked to, and writes the documents again.
    func testNeatenTheTutorialDocuments() throws {
        let temporary = FileManager.default.temporaryDirectory
        try XCTSkipUnless(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("neaten-tutorial-documents").path), "Not asked for.")
        let place = temporary.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        var neatened = 0, report = ""
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: file)) as? DataSource else { report += "\(file.lastPathComponent)\tNOT READ\n"; continue }
            var notes: [String] = []
            for analysis in source.analyses {
                keptAnalyses.append(analysis)
                let counts = (analysis.tools.count, analysis.arrows.count)
                for (tool, frame) in analysis.tidyToolFrames() { tool.frameOnCanvas = frame }
                XCTAssertEqual(analysis.tools.count, counts.0)
                XCTAssertEqual(analysis.arrows.count, counts.1)
                let boxes = analysis.tools.filter { !($0 is Loop) }.map { $0.frameOnCanvas }
                var all = NSRect.null
                for frame in analysis.tools.map({ $0.frameOnCanvas }) { all = all.union(frame) }
                if boxes.indices.contains(where: { i in boxes.indices.contains { j in j > i && boxes[i].intersects(boxes[j]) } }) { notes.append("TOOLS OVERLAP") }
                // every arrow goes from left to right
                if analysis.arrows.contains(where: { $0.from.frameOnCanvas.minX >= $0.to.frameOnCanvas.minX }) { notes.append("ARROW NOT LEFT TO RIGHT") }
                if !analysis.tools.isEmpty && (abs(all.minX - 30) > 0.5 || abs(all.minY - 30) > 0.5) { notes.append("NOT AT THE CORNER \(all.origin)") }
                notes.append("\(analysis.tools.count) tools \(Int(all.width)) x \(Int(all.height))")
            }
            try NSKeyedArchiver.archivedData(withRootObject: source).write(to: file)
            neatened += 1
            report += "\(file.lastPathComponent)\t\(notes.joined(separator: "\t"))\n"
        }
        try report.write(to: temporary.appendingPathComponent("neaten-tutorial-documents-report.txt"), atomically: true, encoding: .utf8)
        print("DOCUMENTS NEATENED: \(neatened) of \(files.count)")

        // pictures of two of them as a window first shows them, to look at
        for name in ["coalescent__mcmc_heterochronous_SkyfishAC", "ctmc__mcmc_GTR"] {
            guard let file = files.first(where: { $0.deletingPathExtension().lastPathComponent == name }) else { continue }
            let document = try Document(contentsOf: file, ofType: try NSDocumentController.shared.typeForContents(of: file))
            document.makeWindowControllers()
            let main = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
            main.showWindow(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            if let view = main.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: temporary.appendingPathComponent("neatened-\(name).png"))
            }
            let canvas = try XCTUnwrap(main.canvasViewController)
            let seen = try XCTUnwrap(canvas.canvasView.enclosingScrollView).documentVisibleRect
            XCTAssertEqual(seen.origin.x, 0, accuracy: 0.5, "the window shows the bottom left corner of the workspace")
            XCTAssertEqual(seen.origin.y, 0, accuracy: 0.5)
            document.close()
        }
    }

    /// An alignment with more taxa than the window shows can be scrolled down to the last of them,
    /// and the names go with the characters.
    func testTheInspectorScrollsDownToTheLastTaxon() throws {
        let window = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.matrixInspector) as? NSWindowController)
        let inspector = try XCTUnwrap(window.contentViewController as? MatrixInspectorViewController)
        _ = inspector.view
        let viewer = try XCTUnwrap(inspector.matrixViewer)
        _ = viewer.view
        var lines = ["#NEXUS", "begin data;", "dimensions ntax=120 nchar=40;", "format datatype=DNA missing=? gap=-;", "matrix"]
        for taxon in 1...120 { lines.append("Taxon_\(taxon)  " + String(repeating: ["A", "C", "G", "T"][taxon % 4], count: 40)) }
        lines += [";", "end;"]
        viewer.dataMatrices = try ReadData(frameOnCanvas: frame, analysis: Analysis())
            .readMatrixDataTask(try file("many.nex", lines.joined(separator: "\n")))
        viewer.showSelectedMatrix(matrixIndex: 0)
        window.showWindow(nil)
        defer { window.close() }
        window.window?.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let characters = try XCTUnwrap(viewer.matrixScrollView)
        let names = try XCTUnwrap(viewer.taxaNamesScrollView)
        let rows = try XCTUnwrap(viewer.dataMatrix).frame.height
        XCTAssertGreaterThan(rows, 122 * 10)
        XCTAssertEqual(characters.documentView?.frame.height ?? 0, rows, accuracy: 0.5)
        XCTAssertEqual(viewer.taxaMatrix?.frame.height ?? 0, rows, accuracy: 0.5, "the names have rows of the height of the characters")
        XCTAssertGreaterThan(rows, characters.contentSize.height, "the window is shorter than the alignment")
        // as it is first shown: the headings and the first taxon
        XCTAssertEqual(characters.documentVisibleRect.minY, 0, accuracy: 0.5)
        XCTAssertEqual(viewer.dataMatrix?.frame.minY ?? -1, 0, accuracy: 0.5)
        // scrolled to the bottom: the last taxon is in the window, and its name is beside it
        let bottom = rows - characters.contentSize.height
        characters.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        characters.reflectScrolledClipView(characters.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(characters.documentVisibleRect.maxY, rows, accuracy: 0.5)
        XCTAssertEqual(names.documentVisibleRect.minY, bottom, accuracy: 0.5)
        XCTAssertEqual((viewer.taxaMatrix?.cell(atRow: 121, column: 0) as? NSTextFieldCell)?.stringValue, "Taxon 120")
        if let view = window.window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("matrix-scrolled.png"))
            print("MATRIX PICTURE:", NSTemporaryDirectory() + "matrix-scrolled.png")
        }
    }

    /// The inspector of a Read Data tool shows every kind of data, also numbers of which there is
    /// one for each taxon (written with several letters, but one column of the table).
    func testTheInspectorShowsDataOfNumbers() throws {
        let inspector = try XCTUnwrap(NSStoryboard.loadWC(StoryBoardName.matrixInspector).contentViewController as? MatrixInspectorViewController)
        _ = inspector.view
        let viewer = try XCTUnwrap(inspector.matrixViewer)
        _ = viewer.view
        func show(_ matrices: [DataMatrix]) {
            viewer.dataMatrices = matrices
            for index in matrices.indices { viewer.showSelectedMatrix(matrixIndex: index) }
        }
        let one = ReadTreeTests.traits.replacingOccurrences(of: "nchar=3", with: "nchar=1")
            .replacingOccurrences(of: #"(\d\.\d\d)  \d\.\d\d  (\?|\d\.\d\d)"#, with: "$1", options: .regularExpression)
        let single = try ReadData(frameOnCanvas: frame, analysis: Analysis()).readMatrixDataTask(try file("one-trait.nex", one))
        XCTAssertEqual(single.first?.getNumCharacters().1, 1)
        show(single)
        XCTAssertEqual(viewer.dataMatrix?.numberOfColumns, 1)
        XCTAssertEqual((viewer.dataMatrix?.cell(atRow: 2, column: 0) as? NSTextFieldCell)?.stringValue, "4.09")
        let three = try ReadData(frameOnCanvas: frame, analysis: Analysis()).readMatrixDataTask(try file("traits.nex", ReadTreeTests.traits))
        show(three)
        XCTAssertEqual(viewer.dataMatrix?.numberOfColumns, 3)
        XCTAssertEqual((viewer.dataMatrix?.cell(atRow: 3, column: 2) as? NSTextFieldCell)?.stringValue, "?")
        show(try ReadData(frameOnCanvas: frame, analysis: Analysis()).readMatrixDataTask(try file("morphology.nex", ReadTreeTests.morphology)))

        // and the data of every tutorial document, if they are at hand
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "revgui" }
        var shown = 0
        for document in files {
            // (a document with the results of a run is large, and has the same data as the one without)
            guard ((try? document.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) < 20_000_000 else { continue }
            guard let source = NSKeyedUnarchiver.unarchiveObject(with: try Data(contentsOf: document)) as? DataSource, let analysis = source.analyses.first else { continue }
            keptAnalyses.append(analysis)
            for tool in analysis.tools.compactMap({ $0 as? DataTool }) where !tool.dataMatrices.isEmpty {
                print("INSPECTING \(document.lastPathComponent)")
                show(tool.dataMatrices)
                shown += tool.dataMatrices.count
            }
        }
        if !files.isEmpty { print("MATRICES OF THE TUTORIAL DOCUMENTS SHOWN: \(shown) in \(files.count) documents") }
    }

    /// Opens every tutorial document as the user does, and for each of its tools the window its
    /// buttons open (the data, the trees, the model, the settings of the analysis, the summaries
    /// and diagnoses), to find the ones that cannot be shown. The documents that were got
    /// through are noted in a file, so that the sweep goes on from there when it is run again.
    func testSweepTheWindowsOfTheToolsOfTheTutorialDocuments() throws {
        let temporary = FileManager.default.temporaryDirectory
        try XCTSkipUnless(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("sweep-tutorial-documents").path), "Not asked for.")
        let place = temporary.appendingPathComponent("tutorial-documents-check")
        let files = (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "revgui" }.sorted { $0.path < $1.path }
        let progress = temporary.appendingPathComponent("sweep-tutorial-documents-done.txt")
        var done = Set(((try? String(contentsOf: progress, encoding: .utf8)) ?? "").components(separatedBy: "\n"))
        func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        var windowsShown = 0
        for file in files where !done.contains(file.lastPathComponent) {
            guard ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) < 20_000_000 else { continue }
            // (what is being opened, in a file: if the application stops, this says where)
            try file.lastPathComponent.write(to: temporary.appendingPathComponent("sweep-tutorial-documents-at.txt"), atomically: true, encoding: .utf8)
            let type = try NSDocumentController.shared.typeForContents(of: file)
            let document = try Document(contentsOf: file, ofType: type)
            document.makeWindowControllers()
            let main = try XCTUnwrap(document.windowControllers.first as? MainWindowController)
            main.showWindow(nil)
            pause(0.15)
            let canvas = try XCTUnwrap(main.canvasViewController)
            for controller in canvas.children.compactMap({ $0 as? CanvasToolViewController }) {
                guard let tool = controller.tool else { continue }
                try "\(file.lastPathComponent): \(tool.name)".write(to: temporary.appendingPathComponent("sweep-tutorial-documents-at.txt"), atomically: true, encoding: .utf8)
                let before = Set(NSApp.windows.map { ObjectIdentifier($0) })
                switch tool {
                case is Model: controller.modelToolWindowController.showWindow(nil)
                case is MCMC: controller.mcmcWindowController?.showWindow(nil)
                case is TreeSetSummary: break       // (it says in an alert that there are no trees yet)
                default: controller.inspectorButtonClicked()
                }
                pause(0.15)
                for window in NSApp.windows where !before.contains(ObjectIdentifier(window)) {
                    windowsShown += 1
                    window.close()
                }
            }
            document.updateChangeCount(.changeCleared)
            document.close()
            done.insert(file.lastPathComponent)
            try done.sorted().joined(separator: "\n").write(to: progress, atomically: true, encoding: .utf8)
        }
        print("WINDOWS OF THE TUTORIAL DOCUMENTS SHOWN: \(windowsShown); documents done: \(done.count - 1) of \(files.count)")
    }

    func testAScriptIsReadWithTheScriptsItSources() throws {
        let folder = directory.appendingPathComponent("tutorial")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try "rate ~ dnExponential(10)\nmoves.append( mvScale(rate, weight=1.0) )\n".write(to: folder.appendingPathComponent("scripts/pps_JC_Model.Rev"), atomically: true, encoding: .utf8)
        try "source( model_file_name )\nmymodel = model(rate)\n".write(to: folder.appendingPathComponent("scripts/run.Rev"), atomically: true, encoding: .utf8)
        let script = """
        model_name = "JC"
        model_file_name = "scripts/pps_"+model_name+"_Model.Rev"
        moves = VectorMoves()
        source("scripts/run.Rev")   # the analysis
        source("scripts/absent.Rev")
        source(elsewhere)
        """
        // from the folder the names are written from; the folder of the script itself is tried first
        let read = RevSources.inlined(script, roots: [folder.appendingPathComponent("scripts"), folder])
        XCTAssertTrue(read.text.contains("# (from scripts/run.Rev)\n# (from scripts/pps_JC_Model.Rev)\nrate ~ dnExponential(10)"), read.text)
        XCTAssertTrue(read.text.contains("mymodel = model(rate)"), read.text)
        XCTAssertEqual(read.missing, ["scripts/absent.Rev"], "a file that is not there is named; a name that cannot be worked out is left")
        XCTAssertTrue(read.text.contains("source(elsewhere)"))
        // without the folder, the sourced scripts are missing, and are named
        XCTAssertEqual(RevSources.inlined(script, roots: [folder.appendingPathComponent("scripts")]).missing, ["scripts/run.Rev", "scripts/absent.Rev"])

        // a + inside quotes is part of the name of the model, not a join
        try "shape ~ dnExponential(1)\n".write(to: folder.appendingPathComponent("scripts/MkVP+G_Model.Rev"), atomically: true, encoding: .utf8)
        let plus = RevSources.inlined("model_name = \"MkVP+G\"\nmodel_file_name = \"scripts/\"+model_name+\"_Model.Rev\"\nsource( model_file_name )\n", roots: [folder])
        XCTAssertTrue(plus.text.contains("# (from scripts/MkVP+G_Model.Rev)\nshape ~ dnExponential(1)"), plus.text)
        XCTAssertEqual(plus.missing, [])

        let analysis = Analysis()
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let imported = model.readRev(read.text)
        XCTAssertNotNil(model.nodes.first { $0.parameterName == "rate" }, imported.notesText)
    }

    func testEveryTutorialScriptWithItsOwnData() throws {
        let tutorials = FileManager.default.temporaryDirectory.appendingPathComponent("tutorials")
        let folders = ((try? FileManager.default.contentsOfDirectory(at: tutorials, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(folders.isEmpty, "The tutorials are not at hand.")
        // It runs every model that imports cleanly in RevBayes, which takes many minutes: only when asked for,
        // by a file called "run-tutorial-survey" beside the tutorials.
        try XCTSkipUnless(FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("run-tutorial-survey").path),
                          "The survey of the tutorials was not asked for.")
        let only = ProcessInfo.processInfo.environment["TUTORIAL_ONLY"]
        let bridge = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.coreBridge)
        let candidates = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-candidates")
        try? FileManager.default.removeItem(at: candidates)
        try FileManager.default.createDirectory(at: candidates, withIntermediateDirectories: true)
        var report = ""
        var tally: [String: Int] = [:]
        // Documents of the tutorials are made too, if a file called "make-tutorial-documents" is beside the tutorials.
        var documents: URL?
        if FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("make-tutorial-documents").path) {
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-documents")
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            documents = place
        }
        var index = "| Tutorial script | State | Files connected | Outcome |\n|---|---|---|---|\n"
        for folder in folders {
            let scripts = ((try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("scripts"), includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "Rev" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for script in scripts {
                let id = folder.lastPathComponent + "__" + script.deletingPathExtension().lastPathComponent
                // (several, with commas between them)
                if let only = only, !only.components(separatedBy: ",").contains(where: { id.contains($0) }) { continue }
                let text = inlined(script, root: folder)
                let dataFile = fileRead(by: ["readDiscreteCharacterData", "readContinuousCharacterData", "readCharacterDataDelimited", "readCharacterData"], in: text, root: folder)
                let continuous = fileRead(by: ["readContinuousCharacterData"], in: text, root: folder) != nil
                let treeFile = fileRead(by: ["readTrees", "readBranchLengthTrees"], in: text, root: folder)

                // as it comes from the library: nothing connected
                let bare = Analysis(name: id)
                keptAnalyses.append(bare)
                let bareModel = Model(frameOnCanvas: frame, analysis: bare)
                bare.tools = [bareModel]
                let first = bareModel.readRev(text)

                // with its own data
                let analysis = Analysis(name: id)
                keptAnalyses.append(analysis)
                let model = Model(frameOnCanvas: frame, analysis: analysis)
                analysis.tools = [model]
                var connected: [String] = []
                // every matrix the script reads, in the order it reads them
                var all: [DataMatrix] = []
                // (and which file each came from: a Read Data tool for each, when documents are made)
                var matricesOfFiles: [(file: URL, matrices: [DataMatrix])] = []
                for dataFile in filesRead(by: ["readDiscreteCharacterData", "readContinuousCharacterData", "readCharacterDataDelimited", "readCharacterData"], in: text, root: folder) {
                    if let matrices = try? ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(dataFile), !matrices.isEmpty {
                        // (a folder of alignments gives them all)
                        let isFolder = (try? dataFile.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                        // (and a file of several matrices gives them all, where the script picks one by its number)
                        let picksOne = text.range(of: "\\)\\s*\\[\\s*[A-Za-z_0-9]+\\s*\\]", options: .regularExpression) != nil && matrices.count > 1
                        all.append(contentsOf: isFolder || picksOne ? matrices : [matrices[0]])
                        matricesOfFiles.append((dataFile, isFolder || picksOne ? matrices : [matrices[0]]))
                        connected.append("data \(dataFile.lastPathComponent) (\(matrices[0].dataType)\(isFolder ? ", \(matrices.count) alignments" : ""))")
                    } else {
                        connected.append("data \(dataFile.lastPathComponent) NOT READ BY READ DATA")
                    }
                }
                if all.isEmpty && dataFile == nil {
                    // files named in a list, to be read in a loop: every data file the script names
                    var searched = text.startIndex..<text.endIndex
                    while let quote = text.range(of: "\"data/", range: searched), let end = text[quote.upperBound...].firstIndex(of: "\"") {
                        let path = "data/" + text[quote.upperBound..<end]
                        let file = folder.appendingPathComponent(path)
                        if ["nex", "fas", "fasta", "phy"].contains(file.pathExtension.lowercased()), FileManager.default.fileExists(atPath: file.path),
                           !connected.contains(where: { $0.contains(file.lastPathComponent) }),
                           let matrices = try? ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(file), !matrices.isEmpty {
                            all.append(matrices[0])
                            matricesOfFiles.append((file, [matrices[0]]))
                            connected.append("data \(file.lastPathComponent) (\(matrices[0].dataType))")
                        }
                        searched = end..<text.endIndex
                    }
                }
                if !all.isEmpty { model.alignedDataMatrices = all }
                _ = dataFile
                // every file of trees the script reads, each in a Read Tree tool of its own, in the order it reads them
                _ = treeFile
                // The trees an earlier analysis of the tutorial sampled, read before this one's chain (if that
                // analysis has been run, and its files are there). A script that takes the tree that sums them up
                // (mapTree) is given that tree, from a file made beside the trace (x.trees: x_MAP.tre); one that
                // takes the trees themselves is given the trace.
                var treeFilesToConnect: [URL] = []
                let beforeChain = text.components(separatedBy: "mcmc(").first ?? text
                for trace in filesRead(by: ["readTreeTrace"], in: beforeChain, root: folder) {
                    let summed = trace.deletingLastPathComponent().appendingPathComponent(trace.deletingPathExtension().lastPathComponent + "_MAP.tre")
                    var taken = false
                    if beforeChain.contains("mapTree("), FileManager.default.fileExists(atPath: summed.path) {
                        treeFilesToConnect.append(summed)
                        taken = true
                    }
                    if beforeChain.contains(".getTrees()") || !taken { treeFilesToConnect.append(trace) }
                }
                for treeFile in treeFilesToConnect + filesRead(by: ["readTrees", "readBranchLengthTrees"], in: text, root: folder) {
                    let reader = ReadTree(frameOnCanvas: frame, analysis: analysis)
                    if (try? reader.read(treeFile)) != nil, let connection = Connection(to: model, from: reader, type: .treedata) {
                        analysis.tools.append(reader)
                        analysis.arrows.append(connection)
                        connected.append("tree \(treeFile.lastPathComponent)")
                    }
                }
                if let taxaFile = fileRead(by: ["readTaxonData"], in: text, root: folder) {
                    let reader = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
                    if (try? reader.read(taxaFile)) != nil, let connection = Connection(to: model, from: reader, type: .taxa) {
                        analysis.tools.append(reader)
                        analysis.arrows.append(connection)
                        connected.append("taxa \(taxaFile.lastPathComponent)")
                    }
                }
                // the tables of numbers it reads: one Read Numbers tool holds them all. (A script may read
                // further tables by names it makes in a loop, x.1.txt, x.2.txt: the tables beside those found are taken too.)
                // (and the regional features it reads: the summary, which brings the files it names)
                let featureFiles = filesRead(by: ["readRegionalFeatures"], in: text, root: folder)
                let tableFiles = filesRead(by: ["readDataDelimitedFile"], in: text, root: folder) + featureFiles
                if !tableFiles.isEmpty {
                    var files = tableFiles
                    for found in tableFiles {
                        let beside = ((try? FileManager.default.contentsOfDirectory(at: found.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
                            .filter { ["txt", "csv", "tsv"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                        for file in beside.prefix(60) where !files.contains(file) { files.append(file) }
                    }
                    let reader = ReadNumbers(frameOnCanvas: frame, analysis: analysis)
                    for file in files {
                        guard let read = try? reader.readNumberDataTask(file) else { continue }
                        for table in read.tables where !reader.numberData.tables.contains(where: { $0.fileName == table.fileName }) { reader.numberData.tables.append(table) }
                        for features in read.regionalFeatures where reader.numberData.regionalFeatures.isEmpty { reader.numberData.regionalFeatures.append(features) }
                    }
                    if !reader.numberData.tables.isEmpty, let connection = Connection(to: model, from: reader, type: .readnumbers) {
                        analysis.tools.append(reader)
                        analysis.arrows.append(connection)
                        if !reader.numberData.regionalFeatures.isEmpty { connected.append("regional features \(reader.numberData.regionalFeatures[0].fileName) (\(reader.numberData.regionalFeatures[0].features.count) files)") }
                        connected.append("tables " + tableFiles.map { $0.lastPathComponent }.joined(separator: " + ")
                                         + (reader.numberData.tables.count > tableFiles.count ? " and \(reader.numberData.tables.count - tableFiles.count) beside" : ""))
                    }
                }
                let second = model.readRev(text)

                var status = ""
                var detail = ""
                if first.nodes.isEmpty && second.nodes.isEmpty {
                    status = "EMPTY"
                } else if !first.problems.isEmpty || !second.problems.isEmpty {
                    status = "PROBLEMS"
                    let worse = first.problems.count > second.problems.count ? first.problems : second.problems
                    detail = "\(worse.count)\t" + worse.prefix(3).map { "[\($0.text.prefix(70))] \($0.reason.prefix(90))" }.joined(separator: " ;; ")
                } else if !second.notes.isEmpty {
                    status = "WAITING"      // for data of a kind that could not be connected here
                    detail = second.notes.first?.reason ?? ""
                } else {
                    let out = directory.appendingPathComponent(id)
                    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                    do {
                        let script = try ModelRevGenerator(model: model, dataDirectory: out).generate()
                        for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
                        try script.writeTreeFiles()
                        let hasMoves = script.text.contains("moves.append(")
                        // (the script's own seed, or else one seed for every script: a survey that repeats. Under some
                        // seeds RevBayes cannot start the host repertoire model, or draw the first tree of a model whose
                        // rates depend on a character; the original scripts fail under those seeds too. 4 is not one.)
                        var run = "clear()\n" + "seed(\(script.seed ?? 4))\n" + script.text + "\nmymodel = model(\(script.anyVariable))\n"
                        // a codon model on a whole gene takes hours for a few generations: it is only built
                        let slow = script.text.contains("fnCodon")
                        if hasMoves && !slow { run += "mymcmc = mcmc(mymodel, [mnScreen(printgen=1000)], moves)\nmymcmc.run(generations=3)\n" }
                        let file = out.appendingPathComponent("model.Rev")
                        try run.write(to: file, atomically: true, encoding: .utf8)
                        // (kept while it runs: what to look at if RevBayes does not come back)
                        let running = candidates.appendingPathComponent(id + ".running.Rev")
                        try? run.write(to: running, atomically: true, encoding: .utf8)
                        _ = bridge.takeOutput()
                        let outcome = bridge.sourceFile(file.path)
                        try? FileManager.default.removeItem(at: running)
                        let output = bridge.takeOutput() ?? ""
                        if outcome == 0 {
                            status = hasMoves ? "RUNS" : "BUILDS"
                            detail = script.variablesWithoutMoves.isEmpty ? "" : "no moves for \(script.variablesWithoutMoves)"
                            try text.write(to: candidates.appendingPathComponent(id + ".Rev"), atomically: true, encoding: .utf8)
                        } else {
                            status = "REVBAYES"
                            // what was run and what RevBayes said, to look into
                            try? run.write(to: candidates.appendingPathComponent(id + ".failed.Rev"), atomically: true, encoding: .utf8)
                            try? output.write(to: candidates.appendingPathComponent(id + ".output.txt"), atomically: true, encoding: .utf8)
                            detail = String(MCMC.errorReport(in: output).suffix(300)).replacingOccurrences(of: "\n", with: " | ")
                        }
                    } catch ModelRevError.problems(let problems) {
                        status = "UNRESOLVED"
                        detail = problems.first ?? ""
                    } catch {
                        status = "UNRESOLVED"
                        detail = "\(error)"
                    }
                }
                // A document of the analysis, for the user to open: the tools that read its files, the Model
                // Tool and an MCMC Tool, connected; then opened again and run briefly, as the user would run it.
                var documentOutcome = ""
                if let documents = documents, !second.nodes.isEmpty {
                    var readers: [ToolObject] = analysis.tools.filter { $0 !== model }
                    for (file, matrices) in matricesOfFiles {
                        let reader = ReadData(frameOnCanvas: frame, analysis: analysis)
                        reader.alignedDataMatrices = matrices.filter { $0.homologyEstablished }
                        reader.unalignedDataMatrices = matrices.filter { !$0.homologyEstablished }
                        _ = file
                        if let arrow = Connection(to: model, from: reader, type: .alignedData) { analysis.arrows.append(arrow) }
                        readers.insert(reader, at: readers.count)
                    }
                    let sampler = MCMC(frameOnCanvas: frame, analysis: analysis)
                    if let arrow = Connection(to: sampler, from: model, type: .purple) { analysis.arrows.append(arrow) }
                    analysis.tools = readers + [model, sampler]
                    var summaryTools: [ToolObject] = []
                    // laid out from left to right: what is read, the model, the analysis
                    for (row, reader) in readers.enumerated() {
                        reader.frameOnCanvas = NSRect(x: 80, y: 80 + CGFloat(row) * 110, width: 50, height: 50)
                    }
                    let middle = 80 + CGFloat(max(readers.count - 1, 0)) * 55
                    model.frameOnCanvas = NSRect(x: 280, y: middle, width: 50, height: 50)
                    sampler.frameOnCanvas = NSRect(x: 480, y: middle, width: 50, height: 50)
                    // the trees the script makes of its samples after the chain: a Tree Set and its summaries
                    if let settings = model.scriptAnalysis { summaryTools = sampler.addTreeSummaryTools(for: settings) }
                    // and the tools of a complete analysis: the sampled parameters and trees, summed up and diagnosed
                    sampler.addSummaryAndDiagnosisTools()
                    let source = DataSource()
                    source.analyses = [analysis]
                    let data = NSKeyedArchiver.archivedData(withRootObject: source)
                    let kind = ["RUNS": "runs", "BUILDS": "runs", "WAITING": "waiting for data", "REVBAYES": "fails in RevBayes",
                                "UNRESOLVED": "not ready to run", "PROBLEMS": "partly read"][status] ?? "other"
                    let place = documents.appendingPathComponent(kind)
                    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                    try data.write(to: place.appendingPathComponent(id + ".revgui"))
                    try? text.write(to: place.appendingPathComponent(id + ".Rev"), atomically: true, encoding: .utf8)
                    // opened again, as from the file, and run through its MCMC Tool for a few generations
                    if text.contains("fnCodon") {
                        // (a codon model on a whole gene takes hours for a few generations)
                        documentOutcome = "document not run here: a codon model is too slow to try"
                    } else if status == "RUNS" || status == "BUILDS",
                       let opened = NSKeyedUnarchiver.unarchiveObject(with: data) as? DataSource, let reopened = opened.analyses.first,
                       let again = reopened.tools.compactMap({ $0 as? MCMC }).first {
                        keptAnalyses.append(reopened)
                        let out = directory.appendingPathComponent(id + "-document")
                        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                        do {
                            again.generations = 10
                            again.burnin = 0
                            if again.simulatesFromPosterior { again.simulationThinning = 1 }
                            // (the marginal likelihood, if the script estimates it: three short stones)
                            let estimates = again.marginal.isEnabled
                            if estimates {
                                let brief = MarginalLikelihoodSetting()
                                brief.isEnabled = true
                                brief.insteadOfChain = again.marginal.insteadOfChain
                                brief.stones = 3
                                brief.generations = 10
                                brief.burnin = 10
                                brief.sampleEvery = 2
                                again.marginal = brief
                            }
                            let script = try again.script(outputDirectory: out)
                            for (matrix, url) in script.dataFiles { try matrix.writeDataFile(dataFileURL: url) }
                            let scriptFile = out.appendingPathComponent("analysis.Rev")
                            try (script.text.hasPrefix("# Written") && reopened.tools.compactMap({ ($0 as? Model)?.seed }).first == nil
                                 ? script.text.replacingOccurrences(of: "clear()\n", with: "clear()\nseed(4)\n") : script.text)
                                .write(to: scriptFile, atomically: true, encoding: .utf8)
                            _ = bridge.takeOutput()
                            let outcome = bridge.sourceFile(scriptFile.path)
                            let printed = bridge.takeOutput() ?? ""
                            documentOutcome = outcome == 0 ? "document runs" : "DOCUMENT FAILS: " + String(MCMC.errorReport(in: printed).suffix(240)).replacingOccurrences(of: "\n", with: " | ")
                            if outcome == 0, again.simulatesFromPosterior {
                                let sets = again.simulatedDataSets(in: out).count
                                documentOutcome += sets > 0 ? "; \(sets) data sets simulated from the posterior" : "; NO DATA SIMULATED FROM THE POSTERIOR"
                                if script.text.contains("# Statistics of the simulated and the observed data") {
                                    let tests = again.readPredictiveTests(in: out)
                                    documentOutcome += tests.isEmpty ? "; NO TESTS OF THE MODEL" : "; observed and simulated data compared in \(tests.count) statistics"
                                }
                            }
                            if outcome == 0, estimates {
                                documentOutcome += again.readMarginalLikelihood(in: out).map { String(format: "; marginal likelihood estimated (%.1f on three short stones)", $0.steppingStone) } ?? "; MARGINAL LIKELIHOOD NOT WRITTEN"
                            }
                            // the trees it sampled, summed up as its Tree Set Summary tools would
                            let allSummaries = reopened.tools.compactMap { $0 as? TreeSetSummary }
                            let summaries = allSummaries.filter { $0.kind != .consensus && !$0.kind.isOfStates }
                            // the states it recorded, summed up on its tree
                            if outcome == 0 {
                                for summary in allSummaries where summary.kind.isOfStates {
                                    do {
                                        let made = try summary.stateTree(in: out)
                                        documentOutcome += "; \(summary.kind.revName) made of \(made.treeCount) samples"
                                    } catch {
                                        documentOutcome += "; SUMMARY FAILS (\(summary.kind.revName)): " + String("\(error.localizedDescription)".suffix(220)).replacingOccurrences(of: "\n", with: " | ")
                                    }
                                }
                            }
                            let sampled = again.readSampledTreesByRun(in: out).flatMap { $0 }
                            if outcome == 0, !summaries.isEmpty, let treeSet = reopened.tools.compactMap({ $0 as? TreeSet }).first {
                                if sampled.isEmpty {
                                    documentOutcome += "; no trees sampled in 10 generations to sum up"
                                } else {
                                    treeSet.burninFraction = 0
                                    treeSet.replaceTrees(from: again, with: sampled)
                                    for summary in summaries {
                                        do {
                                            let made = try summary.summaryTree()
                                            // (values the sampled trees carry on their branches, summed up on the tree)
                                            var carried = Set<String>()
                                            if sampled.first?.annotatedNewick != nil, let text = made.tree.annotatedNewick,
                                               let pattern = try? NSRegularExpression(pattern: "[\\[,]&?([A-Za-z_][A-Za-z0-9_.]*)_range=") {
                                                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                                                    if let range = Range(match.range(at: 1), in: text) { carried.insert(String(text[range])) }
                                                }
                                            }
                                            documentOutcome += "; \(summary.kind.revName) made" + (carried.isEmpty ? "" : " with " + carried.sorted().joined(separator: ", "))
                                        } catch {
                                            documentOutcome += "; SUMMARY FAILS (\(summary.kind.revName)): " + String("\(error.localizedDescription)".suffix(200)).replacingOccurrences(of: "\n", with: " | ")
                                        }
                                    }
                                }
                            }
                            if outcome != 0 {
                                try? script.text.write(to: candidates.appendingPathComponent(id + ".document.Rev"), atomically: true, encoding: .utf8)
                                try? printed.write(to: candidates.appendingPathComponent(id + ".document-output.txt"), atomically: true, encoding: .utf8)
                            }
                        } catch ModelRevError.problems(let problems) {
                            documentOutcome = "DOCUMENT NOT READY: " + (problems.first ?? "")
                        } catch {
                            documentOutcome = "DOCUMENT NOT READY: \(error)"
                        }
                    }
// (what the document's MCMC Tool took up from the script)
                    var taken: [String] = []
                    if let settings = model.scriptAnalysis {
                        if let value = settings.generations { taken.append("\(value) generations") }
                        if let value = settings.burnin { taken.append("burn-in \(value)") }
                        if let value = settings.runs, value > 1 { taken.append("\(value) runs") }
                        if !settings.customMonitors.isEmpty { taken.append(settings.customMonitors.map { $0.revName }.joined(separator: " + ")) }
                        if !settings.jointMoves.isEmpty { taken.append(settings.jointMoves.map { $0.revName }.joined(separator: " + ")) }
                    }
                    if let thinning = model.scriptAnalysis?.predictiveThinning { taken.append("simulation from the posterior (thinning \(thinning))") }
                    if let marginal = model.scriptAnalysis?.marginal, !marginal.isEmpty {
                        taken.append("marginal likelihood (\(marginal["cats"] ?? "?") stones of \(marginal["generations"] ?? "?") generations\(model.scriptAnalysis?.generations == nil ? ", in place of the chain" : ""))")
                    }
                    if !summaryTools.isEmpty {
                        taken.append("summary tools " + summaryTools.compactMap { ($0 as? TreeSetSummary)?.kind.revName }.joined(separator: " + "))
                    }
                    if !taken.isEmpty { documentOutcome += (documentOutcome.isEmpty ? "" : "; ") + "from the script: " + taken.joined(separator: ", ") }
                                        index += "| \(id) | \(kind) | \(connected.joined(separator: ", ")) | \(documentOutcome.isEmpty ? String(detail.prefix(160)).replacingOccurrences(of: "|", with: "/") : documentOutcome.replacingOccurrences(of: "|", with: "/")) |\n"
                    // (written as it grows: a run that RevBayes does not come back from loses nothing)
                    try? index.write(to: documents.appendingPathComponent("index.md"), atomically: true, encoding: .utf8)
                }
                // everything that was said of the script, with nothing connected and with its data
                let said = ["NOTHING CONNECTED"] + first.notes.map { "\($0.line)\t[\($0.text)]\t\($0.reason)" }
                    + ["WITH ITS DATA"] + second.notes.map { "\($0.line)\t[\($0.text)]\t\($0.reason)" }
                try? said.joined(separator: "\n").write(to: candidates.appendingPathComponent(id + ".notes.txt"), atomically: true, encoding: .utf8)
                tally[status, default: 0] += 1
                report += "\(status)\t\(id)\t\(second.nodes.count) nodes\t\(connected.joined(separator: ", "))\(continuous ? " [continuous data]" : "")\t\(detail)\(documentOutcome.isEmpty ? "" : "\t" + documentOutcome)\n"
            }
        }
        report += "\n" + tally.sorted { $0.key < $1.key }.map { "\($0.value)\t\($0.key)" }.joined(separator: "\n") + "\n"
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tutorials-report.txt"), atomically: true, encoding: .utf8)
        if let documents = documents {
            try index.write(to: documents.appendingPathComponent("index.md"), atomically: true, encoding: .utf8)
        }
    }

    /// Documents of the tutorials whose analysis starts from the trees an earlier analysis of the
    /// tutorial sampled: both analyses in one document, the second taking the trees of the first.
    /// The first is run briefly, so that the second model can be read with its trees there; the
    /// document is then opened again and run whole, as the user would run it. Only when asked for,
    /// by a file called "make-chained-documents" beside the tutorials.
    func testTheTutorialsThatTakeTheTreesOfAnEarlierAnalysis() throws {
        let temporary = FileManager.default.temporaryDirectory
        let tutorials = temporary.appendingPathComponent("tutorials")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("make-chained-documents").path),
                          "The documents were not asked for.")
        let place = temporary.appendingPathComponent("tutorial-documents-chained")
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var pairs: [(folder: String, source: String, script: String)] = []
        for kind in ["heterochronous", "isochronous"] {
            for name in ["GMRF_maptreebased", "GMRF_maptreebased_100", "GMRF_treebased", "HSMRF_maptreebased", "HSMRF_maptreebased_100",
                         "SkyfishAC", "SkyfishAC_maptreebased", "Skyline_maptreebased"] {
                pairs.append(("coalescent", "mcmc_\(kind)_Constant", "mcmc_\(kind)_\(name)"))
            }
        }
        // (sequential_bayes mcmc_ultrametric takes the trees of mcmc_unrooted_gene_tree too, but its script reroots the
        // tree and makes it ultrametric, which the Model Tool does not read; it is tried only when asked for by name)
        if ProcessInfo.processInfo.environment["TUTORIAL_ONLY"]?.contains("sequential") == true {
            pairs.append(("sequential_bayes", "mcmc_unrooted_gene_tree", "mcmc_ultrametric"))
        }
        // (the species tree of the bears is found from the trees sampled for each of fourteen genes)
        pairs.append(("species_tree", "mcmc_bears_gene_trees", "mcmc_bears_multispecies_coalescent_2"))
        let only = ProcessInfo.processInfo.environment["TUTORIAL_ONLY"]
        var report = ""
        func run(_ analysis: Analysis, _ what: String) -> String {
            let check = AnalysisCheck(analysis: analysis)
            guard check.canRun else { return "NOT READY: " + check.report.replacingOccurrences(of: "\n", with: " / ") }
            var result = ""
            let finished = expectation(description: what)
            let runner = AnalysisRunner(analysis: analysis)
            runner.start { outcome in
                switch outcome {
                case .finished: result = "runs"
                case .failed(let message): result = "FAILS: " + String(message.suffix(300)).replacingOccurrences(of: "\n", with: " / ")
                default: result = "\(outcome)"
                }
                finished.fulfill()
            }
            wait(for: [finished], timeout: 1500)
            _ = runner
            return result
        }
        for pair in pairs {
            let id = pair.folder + "__" + pair.script
            if let only = only, !only.components(separatedBy: ",").contains(where: { id.contains($0) }) { continue }
            let folder = tutorials.appendingPathComponent(pair.folder)
            let analysis = Analysis(name: id)
            keptAnalyses.append(analysis)
            // the tools that read the files a script reads, connected to its model
            func readers(of text: String, for model: Model) -> [ToolObject] {
                var tools: [ToolObject] = []
                for dataFile in filesRead(by: ["readDiscreteCharacterData", "readContinuousCharacterData", "readCharacterDataDelimited", "readCharacterData"], in: text, root: folder) {
                    let reader = ReadData(frameOnCanvas: frame, analysis: analysis)
                    guard let read = try? reader.readMatrixDataTask(dataFile), let matrix = read.first else { continue }
                    // (a folder of alignments gives them all)
                    let isFolder = (try? dataFile.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    let matrices = isFolder ? read : [matrix]
                    reader.alignedDataMatrices = matrices.filter { $0.homologyEstablished }
                    reader.unalignedDataMatrices = matrices.filter { !$0.homologyEstablished }
                    analysis.tools.append(reader)
                    if let arrow = Connection(to: model, from: reader, type: .alignedData) { analysis.arrows.append(arrow) }
                    tools.append(reader)
                }
                if let taxaFile = fileRead(by: ["readTaxonData"], in: text, root: folder) {
                    let reader = ReadTaxa(frameOnCanvas: frame, analysis: analysis)
                    if (try? reader.read(taxaFile)) != nil, let arrow = Connection(to: model, from: reader, type: .taxa) {
                        analysis.tools.append(reader)
                        analysis.arrows.append(arrow)
                        tools.append(reader)
                    }
                }
                return tools
            }
            // the earlier analysis: its files, its model, its chain, and the trees the chain samples
            let sourceText = inlined(folder.appendingPathComponent("scripts/\(pair.source).Rev"), root: folder)
            let first = Model(frameOnCanvas: frame, analysis: analysis)
            analysis.tools.append(first)
            let firstReaders = readers(of: sourceText, for: first)
            let readFirst = first.readRev(sourceText)
            let firstChain = MCMC(frameOnCanvas: frame, analysis: analysis)
            let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
            analysis.tools += [firstChain, treeSet]
            if let arrow = Connection(to: firstChain, from: first, type: .purple) { analysis.arrows.append(arrow) }
            if let arrow = Connection(to: treeSet, from: firstChain, type: .treedata) { analysis.arrows.append(arrow) }
            // the analysis of the script: what it takes of the earlier one
            let text = inlined(folder.appendingPathComponent("scripts/\(pair.script).Rev"), root: folder)
            let beforeChain = text.components(separatedBy: "mcmc(").first ?? text
            let takesSummary = beforeChain.contains("mapTree(") || beforeChain.contains("_MAP.tre")
            let takesTrees = beforeChain.contains(".getTrees()") || !takesSummary
            // (the burn-in the script reads the trees with is the burn-in of the Tree Set)
            if let found = beforeChain.range(of: "burnin\\s*=\\s*[0-9.]+", options: .regularExpression),
               let value = Double(beforeChain[found].drop { !$0.isNumber }), value < 1 {
                treeSet.burninFraction = value
            }
            var summary: TreeSetSummary?
            if takesSummary {
                let tool = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
                tool.kind = .map
                // (made as the script makes it: with the ages of the groups taken from the trees that have them)
                if beforeChain.range(of: "mapTree\\([^)]*conditionalAges\\s*=\\s*TRUE", options: .regularExpression) != nil { tool.options = "conditionalAges=TRUE" }
                analysis.tools.append(tool)
                if let arrow = Connection(to: tool, from: treeSet, type: .treeSummary) { analysis.arrows.append(arrow) }
                summary = tool
            }
            // (briefly: with the horses sampled through time a generation takes a minute. Every generation is sampled.)
            let (generations, burnin, every) = (firstChain.generations, firstChain.burnin, firstChain.sampleEvery)
            firstChain.generations = 3
            firstChain.burnin = 0
            firstChain.sampleEvery = 1
            let firstOutcome = run(analysis, "\(id): the earlier analysis")
            firstChain.generations = generations
            firstChain.burnin = burnin
            firstChain.sampleEvery = every

            let second = Model(frameOnCanvas: frame, analysis: analysis)
            analysis.tools.append(second)
            if takesTrees, let arrow = Connection(to: second, from: treeSet, type: .treedata) { analysis.arrows.append(arrow) }
            if let summary = summary, let arrow = Connection(to: second, from: summary, type: .treedata) { analysis.arrows.append(arrow) }
            let secondReaders = readers(of: text, for: second)
            let read = second.readRev(text)
            let secondChain = MCMC(frameOnCanvas: frame, analysis: analysis)
            analysis.tools.append(secondChain)
            if let arrow = Connection(to: secondChain, from: second, type: .purple) { analysis.arrows.append(arrow) }

            // laid out in two rows: the earlier analysis above, the one that takes its trees below
            func put(_ tool: ToolObject, _ x: CGFloat, _ y: CGFloat) { tool.frameOnCanvas = NSRect(x: x, y: y, width: 50, height: 50) }
            for (row, reader) in firstReaders.enumerated() { put(reader, 60 + CGFloat(row) * 70, 60) }
            put(first, 220, 60)
            put(firstChain, 360, 60)
            put(treeSet, 500, 60)
            if let summary = summary { put(summary, 640, 60) }
            for (row, reader) in secondReaders.enumerated() { put(reader, 220 + CGFloat(row) * 70, 300) }
            put(second, 500, 200)
            put(secondChain, 640, 200)
            if let settings = second.scriptAnalysis { secondChain.addTreeSummaryTools(for: settings) }

            let source = DataSource()
            source.analyses = [analysis]
            let data = NSKeyedArchiver.archivedData(withRootObject: source)
            try data.write(to: place.appendingPathComponent(id + ".revgui"))
            // opened again, as from the file, and run whole with short chains
            var outcome = "NOT OPENED"
            if let reopened = (NSKeyedUnarchiver.unarchiveObject(with: data) as? DataSource)?.analyses.first {
                keptAnalyses.append(reopened)
                for chain in reopened.tools.compactMap({ $0 as? MCMC }) {
                    chain.generations = 4
                    chain.burnin = 0
                    chain.sampleEvery = 1
                }
                outcome = run(reopened, "\(id): the document")
                let chains = reopened.tools.compactMap { $0 as? MCMC }
                if outcome != "runs", let failed = chains.last {
                    try? failed.log.write(to: place.appendingPathComponent(id + ".log.txt"), atomically: true, encoding: .utf8)
                }
                let sets = reopened.tools.compactMap { $0 as? TreeSet }
                outcome += "; trees held: " + sets.map { String($0.trees.count) }.joined(separator: " + ")
                if sets.contains(where: { !$0.traces.isEmpty }) {
                    outcome += "; trees of variables: " + sets.map { set in set.traces.map { "\($0.name) \($0.trees.count)" }.joined(separator: ", ") }.joined(separator: " + ")
                }
            }
            report += "\(id)\tfrom \(pair.source)\t" + (takesTrees ? "sampled trees" : "") + (takesTrees && takesSummary ? " + " : "") + (takesSummary ? "MAP tree" : "")
                + "\tearlier model \(readFirst.nodes.count) nodes, \(readFirst.notes.count) notes; earlier analysis \(firstOutcome), \(treeSet.trees.count) trees"
                + "\tmodel \(read.nodes.count) nodes, \(read.notes.count) notes" + (read.notes.first.map { " [\($0.text.prefix(60))] \($0.reason.prefix(120))" } ?? "")
                + "\t\(outcome)\n"
            try? read.notes.map { "\($0.line)\t[\($0.text)]\t\($0.reason)" }.joined(separator: "\n").write(to: place.appendingPathComponent(id + ".notes.txt"), atomically: true, encoding: .utf8)
            try? report.write(to: place.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        }
    }

    func testWhichTutorialDataFilesReadDataCanRead() throws {
        let tutorials = FileManager.default.temporaryDirectory.appendingPathComponent("tutorials")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: tutorials.path), "The tutorials are not at hand.")
        let analysis = Analysis(name: "data")
        keptAnalyses.append(analysis)
        var report = ""
        for path in ["morph_tree/data/bears.nex", "morph/data/mammals_thinned_placenta_type.nex", "sequential_bayes/data/photinus_COI.fas", "cont_traits/data/primates_cont_traits.nex", "morph_tree/data/Cinctans.nex"] {
            let file = tutorials.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: file.path) else { report += "\(path): no such file\n"; continue }
            if let bridge = (NSApp.delegate as? AppDelegate)?.coreBridge, let strings = bridge.readMatrix(from: file.path) as? [String] {
                report += "   \(strings.count) JSON strings; first: \(strings.first.map { String($0.prefix(700)) } ?? "")\n"
                if let datas = try? JsonCoreBridge(jsonArray: strings).encodeMatrixJsonStringArray() {
                    for data in datas {
                        do { _ = try JSONDecoder().decode(DataMatrix.self, from: data) } catch { report += "   decoding: \(String(describing: error).prefix(600))\n" }
                    }
                }
            }
            do {
                let matrices = try ReadData(frameOnCanvas: frame, analysis: analysis).readMatrixDataTask(file)
                report += "\(path): \(matrices.count) matrices \(matrices.map { "\($0.dataType) \($0.numTaxa) taxa aligned=\($0.homologyEstablished)" })\n"
            } catch {
                report += "\(path): \(error)\n"
            }
        }
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("data-files-report.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: - A look at the tutorials (writes a report; asserts nothing)

    func testSurveyOfTheTutorialsThatReadATree() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-scripts")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "Rev" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(files.isEmpty, "The scripts of the tutorials are not at hand.")
        var report = ""
        let catalog = RevBayesCatalog.shared
        report += "methods listed by RevBayes: \(catalog.methods.count); functions \(catalog.functions.count)\n"
        for name in [".treeLength", ".rootAge", ".isReversible", ".getU", ".lnPriorOdds", ".size", ".ntips", ".nnodes", ".taxa", ".var", ".mean"] {
            for entry in catalog.methods where entry.revName == name {
                report += "   \(name) -> \(entry.domain)\(String(repeating: "[]", count: entry.domainDimension ?? 0)) of \(entry.parameters.first?.acceptedTypes.prefix(8) ?? []) args \(entry.parameters.dropFirst().map { $0.name + ":" + $0.type })\n"
            }
        }
        for name in ["dnNucleotideRateMatrixMixture", "dnUniformTopologyBranchLength", "mvMPQRateMatrix", "mvMPQTree", "mvReversibilityAwareBranchLengthScale", "mvBranchLengthScale", "dnPhyloBrownianREML", "dnBDP", "dnCDBDP", "dnPhyloOrnsteinUhlenbeckREML"] {
            for entry in (catalog.distributions + catalog.functions + catalog.moves) where entry.revName == name || entry.aliases.contains(name) {
                report += "\(name) -> \(entry.domain)\(String(repeating: "[]", count: entry.domainDimension ?? 0)): "
                    + entry.parameters.map { "\($0.name)\($0.isOptional ? "?" : ""): \($0.type)\(String(repeating: "[]", count: $0.dimension))" }.joined(separator: ", ") + "\n"
            }
        }
        report += "\n"
        var reasons: [String: Int] = [:]
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let (model, _) = try modelAnalysis(withData: false, connected: true)
            let imported = model.readRev(text)
            var generated = "ok"
            do { _ = try ModelRevGenerator(model: model, dataDirectory: directory, includeMoves: false).generate() }
            catch ModelRevError.problems(let problems) { generated = "\(problems.count) left to resolve" }
            catch { generated = "\(error)" }
            report += "== \(file.lastPathComponent): \(imported.nodes.count) nodes, \(imported.problems.count) problems, \(imported.notes.count - imported.problems.count) waiting for data, model: \(generated)\n"
            for note in imported.problems {
                report += "   \(note.line): \(note.text.prefix(90))\n        \(note.reason)\n"
                reasons[note.reason.prefix(60).description, default: 0] += 1
            }
        }
        report += "\n== reasons\n" + reasons.sorted { $0.value > $1.value }.map { "\($0.value)  \($0.key)" }.joined(separator: "\n") + "\n"
        try report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-scripts-report.txt"), atomically: true, encoding: .utf8)
    }
}

/// Notes what a tool asks its view to show while it works.
final class ProgressWatcher: ToolObjectDelegate {
    var spinnerStarts = 0
    var fractions: [Double?] = []
    func startProgressIndicator() { spinnerStarts += 1 }
    func endProgressIndicator() {}
    func showProgress(_ fraction: Double?) { fractions.append(fraction) }
}
