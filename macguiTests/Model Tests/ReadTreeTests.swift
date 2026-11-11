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
    }

    // MARK: - What a tool says when the pointer is over it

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
        for (matrix, url) in script.dataFiles { try matrix.writeNexusFile(dataFileURL: url) }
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
        XCTAssertTrue(text.contains("tree_1 <- readBranchLengthTrees("), text)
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
        XCTAssertTrue(written.text.contains("tree_1 <- readBranchLengthTrees(\"data/tree_1.tre\")[1]"), written.text)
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
        let entries = library.models.filter { $0.needsTree }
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
        for (matrix, url) in script.dataFiles { try matrix.writeNexusFile(dataFileURL: url) }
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
                    for (matrix, url) in script.dataFiles { try matrix.writeNexusFile(dataFileURL: url) }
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

    // MARK: - A look at the tutorials (writes a report; asserts nothing)

    func testSurveyOfTheTutorialsThatReadATree() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial-scripts")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "Rev" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(files.isEmpty, "The scripts of the tutorials are not at hand.")
        var report = ""
        let catalog = RevBayesCatalog.shared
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
