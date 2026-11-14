//
//  SummaryToolTests.swift
//  macguiTests
//
//  The Number Set tool shows the raw samples and sets the burn-in; the Number
//  Set Summary and Tree Set Summary tools summarize what is connected to them.
//

import XCTest
@testable import macgui

class SummaryToolTests: XCTestCase {

    let frame = NSRect(x: 0, y: 0, width: 50, height: 50)
    var analysis: Analysis!

    override func setUp() {
        analysis = Analysis(name: "summaries")
    }

    func connect(_ from: Connectable, to: Connectable, _ type: ConnectorType) throws {
        analysis.arrows.append(try XCTUnwrap(Connection(to: to, from: from, type: type)))
    }

    // MARK: - Number Set

    func testNumberSetShowsTheRawSamplesLineByLine() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        numbers.traces = [
            ParameterTrace(name: "alpha", runs: [[1, 2, 3, 4, 5, 6, 7, 8, 9, 10], [11, 12, 13, 14, 15, 16, 17, 18, 19, 20]]),
            ParameterTrace(name: "beta", runs: [[0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5], [0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.125]]),
        ]
        numbers.burninFraction = 0.2
        let viewer = NumberSetWindowController(tool: numbers)

        XCTAssertEqual(viewer.table.tableColumns.map { $0.title }, ["Run", "Sample", "alpha", "beta"])
        XCTAssertEqual(viewer.numberOfRows(in: viewer.table), 20, "one line for each sample of each run")
        XCTAssertEqual(["run", "sample", "p0", "p1"].map { viewer.text(row: 0, column: $0) }, ["1", "1", "1", "0.5"])
        XCTAssertEqual(["run", "sample", "p0", "p1"].map { viewer.text(row: 19, column: $0) }, ["2", "10", "20", "0.125"])
        XCTAssertEqual(viewer.rows.map { $0.isBurnin }.filter { $0 }.count, 4, "the first fifth of each run is marked as burn-in")
        XCTAssertTrue(viewer.rows[10].isBurnin && viewer.rows[11].isBurnin && !viewer.rows[12].isBurnin, "of the second run too")

        // changing the burn-in changes what is marked, not what is shown
        numbers.burninFraction = 0.5
        XCTAssertEqual(viewer.rows.count, 20)
        XCTAssertEqual(viewer.rows.filter { $0.isBurnin }.count, 10)
        XCTAssertEqual(numbers.outlets.map { $0.type }, [.numberSummary])
    }

    // MARK: - Tree Set

    /// A run replaces the trees of the run before, also after the document has been closed and opened again.
    func testANewRunReplacesTheTreesOfTheLastAlsoAfterReopening() throws {
        func trees(_ count: Int) throws -> [Tree] {
            return try (0..<count).map { _ in try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1);") }
        }
        var kept: [Analysis] = []       // a tool does not keep its analysis alive
        func reopened(_ analysis: Analysis) throws -> (mcmc: MCMC, treeSet: TreeSet) {
            let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
            let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
            kept.append(restored)
            return (try XCTUnwrap(restored.tools.compactMap { $0 as? MCMC }.first), try XCTUnwrap(restored.tools.compactMap { $0 as? TreeSet }.first))
        }
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet]
        try connect(mcmc, to: treeSet, .treedata)

        // two runs in one sitting: the second replaces the first
        treeSet.replaceTrees(from: mcmc, with: try trees(3))
        XCTAssertEqual(treeSet.trees.count, 3)
        treeSet.replaceTrees(from: mcmc, with: try trees(4))
        XCTAssertEqual(treeSet.trees.count, 4)

        // the document is saved, closed and opened; then the analysis is run again
        var later = try reopened(analysis)
        XCTAssertEqual(later.treeSet.trees.count, 4)
        XCTAssertNotEqual(later.mcmc.description, mcmc.description, "the tool is not the same object as before")
        later.treeSet.replaceTrees(from: later.mcmc, with: try trees(5))
        XCTAssertEqual(later.treeSet.trees.count, 5, "the trees of the run before the document was closed are gone")
        later.treeSet.replaceTrees(from: later.mcmc, with: try trees(2))
        XCTAssertEqual(later.treeSet.trees.count, 2)

        // and the start of a run empties the Tree Set
        later = try reopened(later.mcmc.analysis)
        XCTAssertEqual(later.treeSet.trees.count, 2)
        later.mcmc.clearResults()
        XCTAssertEqual(later.treeSet.trees.count, 0)

        // trees read from a file stay, beside those of the run
        treeSet.importTreesFrom(URL(fileURLWithPath: "/tmp/other.trees"), trees: try trees(6), overwrite: false)
        XCTAssertEqual(treeSet.trees.count, 10)
        later = try reopened(analysis)
        later.treeSet.replaceTrees(from: later.mcmc, with: try trees(1))
        XCTAssertEqual(later.treeSet.trees.count, 7, "the six from the file and the one of the new run")

        // a document that gathered the trees of several runs through this fault is put right by its next run
        let broken = Analysis(name: "broken")
        let brokenMCMC = MCMC(frameOnCanvas: frame, analysis: broken)
        let brokenSet = TreeSet(frameOnCanvas: frame, analysis: broken)
        broken.tools = [brokenMCMC, brokenSet]
        broken.arrows = [try XCTUnwrap(Connection(to: brokenSet, from: brokenMCMC, type: .treedata))]
        brokenSet.trees = try trees(9)
        brokenSet.sources = [TreeSource(count: 4, source: brokenMCMC, key: "a key of an earlier sitting"), TreeSource(count: 5, source: brokenMCMC, key: "and of another")]
        brokenSet.treeSourcesMap = [111, 0, 0, 0, 222, 0, 0, 0, 0]
        later = try reopened(broken)
        XCTAssertEqual(later.treeSet.trees.count, 9)
        later.treeSet.replaceTrees(from: later.mcmc, with: try trees(3))
        XCTAssertEqual(later.treeSet.trees.count, 3)
        XCTAssertFalse(kept.isEmpty)
    }

    /// The Tree Set has a burn-in, like the Number Set: the first part of each
    /// run is kept and marked, but not passed on to a Tree Set Summary.
    func testTheTreeSetHasABurnin() throws {
        func trees(_ count: Int, _ newick: String = "((A:1,B:1):1,(C:1,D:1):1);") throws -> [Tree] {
            return try (0..<count).map { _ in try Tree(newickString: newick) }
        }
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, summary]
        try connect(mcmc, to: treeSet, .treedata)
        try connect(treeSet, to: summary, .treeSummary)
        XCTAssertEqual(treeSet.burninFraction, 0.1, "as on the Number Set")

        // two runs of ten trees: the burn-in is the first part of each run, not of the whole list
        treeSet.replaceTrees(from: mcmc, with: try trees(20), runLengths: [10, 10])
        treeSet.burninFraction = 0.2
        XCTAssertEqual(treeSet.burninFlags.enumerated().filter { $0.element }.map { $0.offset }, [0, 1, 10, 11])
        XCTAssertEqual(treeSet.trees.count, 20, "the trees themselves are kept")
        XCTAssertEqual(treeSet.summarizedTrees.count, 16)
        XCTAssertEqual(summary.trees.count, 16, "the summary is of the trees after the burn-in")

        // trees whose runs are not known are one run
        treeSet.importTreesFrom(URL(fileURLWithPath: "/tmp/other.trees"), trees: try trees(10), overwrite: false)
        XCTAssertEqual(treeSet.burninFlags.enumerated().filter { $0.element }.map { $0.offset }, [0, 1, 10, 11, 20, 21])
        treeSet.burninFraction = 0
        XCTAssertFalse(treeSet.burninFlags.contains(true))
        XCTAssertEqual(summary.trees.count, 30)
        treeSet.burninFraction = 0.5

        // saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restoredAnalysis = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let restored = try XCTUnwrap(restoredAnalysis.tools[1] as? TreeSet)
        XCTAssertEqual(restored.burninFraction, 0.5)
        XCTAssertEqual(restored.burninFlags.filter { $0 }.count, 15, "five of each run of ten, and five of the ten from the file")
        XCTAssertEqual(restored.burninFlags[5...9].contains(true), false)
        XCTAssertEqual(restored.burninFlags[10], true)

        // the information sheet shows the burn-in and takes a new one
        let sheet = try XCTUnwrap(NSStoryboard.loadVC(.modalSheet) as? SheetViewController)
        sheet.tool = treeSet
        let window = NSWindow(contentViewController: sheet)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.orderFront(nil)
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let controller = try XCTUnwrap(sheet.tabViewController?.tabViewItems.compactMap { $0.viewController as? TreeSetToolViewController }.first)
        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertEqual(controller.burninField.stringValue, "50")
        XCTAssertEqual(controller.burninCountLabel.stringValue, "15 of 30 trees are burn-in.")
        XCTAssertTrue(controller.burninField.isDescendant(of: controller.view))
        XCTAssertEqual(controller.outgroupLabel.stringValue, "Outgroup: A (the first taxon)")
        XCTAssertFalse(controller.useDataOutgroupButton.isEnabled, "no outgroup has been chosen here")
        for control in [controller.outgroupLabel, controller.chooseOutgroupButton, controller.ignoreRootCheckbox] as [NSView] {
            let frame = control.convert(control.bounds, to: nil)
            XCTAssertTrue(window.contentView!.bounds.insetBy(dx: 4, dy: 4).contains(frame), "part of the sheet is cut off: \(frame) in \(window.contentView!.bounds)")
        }
        let fieldFrame = controller.burninField.convert(controller.burninField.bounds, to: nil)
        XCTAssertTrue(window.contentView!.bounds.insetBy(dx: 4, dy: 4).contains(fieldFrame), "the burn-in is inside the sheet: \(fieldFrame) in \(window.contentView!.bounds)")
        if let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("treeset-sheet.png"))
        }
        controller.burninField.stringValue = "10"
        controller.burninEntered(nil)
        XCTAssertEqual(treeSet.burninFraction, 0.1, accuracy: 1e-9)
        XCTAssertEqual(controller.burninCountLabel.stringValue, "3 of 30 trees are burn-in.")
        controller.burninField.stringValue = "250"
        controller.burninEntered(nil)
        XCTAssertEqual(treeSet.burninFraction, 0.9, accuracy: 1e-9, "no more than nine tenths")
    }

    // MARK: - Rooting

    func leaves(_ node: Node) -> Set<String> {
        return Set(node.passDown().filter { $0.isLeaf }.map { $0.name })
    }

    func testRootingATreeOnAnOutgroup() throws {
        let tree = try Tree(newickString: "(A:1,B:1,(C:1,(D:1,E:1):1):1);")
        XCTAssertFalse(tree.isRooted)
        func length(_ tree: Tree) -> Double { return tree.tSequence.reduce(0) { $0 + $1.branchLength } }

        // on one taxon
        var rooted = tree.rooted(onOutgroup: ["A"])
        XCTAssertTrue(rooted.isRooted)
        XCTAssertEqual(rooted.root.descendants.map { leaves($0) }, [["A"], ["B", "C", "D", "E"]], "the outgroup on one side, the rest on the other")
        XCTAssertEqual(length(rooted), length(tree), accuracy: 1e-9, "the lengths of the branches are kept")
        XCTAssertEqual(tree.root.descendants.count, 3, "the tree it was made from is as it was")

        // on several taxa that are a group of the tree
        rooted = tree.rooted(onOutgroup: ["E", "D"])
        XCTAssertEqual(rooted.root.descendants.map { leaves($0) }, [["D", "E"], ["A", "B", "C"]])
        XCTAssertEqual(length(rooted), length(tree), accuracy: 1e-9)
        XCTAssertEqual(rooted.tSequence.filter { $0.isLeaf }.count, 5)
        rooted = tree.rooted(onOutgroup: ["A", "B"])
        XCTAssertEqual(Set(rooted.root.descendants.map { leaves($0) }), [["A", "B"], ["C", "D", "E"]])

        // taxa that are not a group of this tree: on the first of them
        rooted = tree.rooted(onOutgroup: ["C", "A"])
        XCTAssertEqual(rooted.root.descendants.map { leaves($0) }, [["C"], ["A", "B", "D", "E"]])

        // taxa that are not in the tree are passed over
        XCTAssertEqual(tree.rooted(onOutgroup: ["Z", "B"]).root.descendants.map { leaves($0) }, [["B"], ["A", "C", "D", "E"]])
        XCTAssertTrue(tree.rooted(onOutgroup: ["Z"]) === tree)
        XCTAssertTrue(tree.rooted(onOutgroup: []) === tree)

        // a tree that has a root can be rooted elsewhere
        let clock = try Tree(newickString: "((A:1,B:1):1,(C:1,(D:1,E:1):1):1);")
        XCTAssertTrue(clock.isRooted)
        rooted = clock.rooted(onOutgroup: ["E"])
        XCTAssertEqual(rooted.root.descendants.map { leaves($0) }, [["E"], ["A", "B", "C", "D"]])
        XCTAssertEqual(rooted.tSequence.count, 9, "five taxa, and four nodes within: the old root is gone")
        XCTAssertEqual(length(rooted), length(clock), accuracy: 1e-9)
    }

    /// A tree with a root of its own (a molecular clock) keeps it, unless the
    /// root is set aside; a tree without one is rooted on the outgroup.
    func testTheTreeSetRootsTreesByTheirKind() throws {
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet, summary]
        try connect(treeSet, to: summary, .treeSummary)
        treeSet.burninFraction = 0

        // trees without a root, and no data before the Tree Set: the first taxon is the outgroup
        treeSet.trees = try ["(B:1,A:1,(C:1,(D:1,E:1):1):1);", "(B:1,A:1,(C:1,(D:1,E:1):1):1);", "(B:1,C:1,(A:1,(D:1,E:1):1):1);"].map { try Tree(newickString: $0) }
        XCTAssertEqual(treeSet.outgroup, ["B"])
        XCTAssertFalse(treeSet.keepsRootOfTrees)
        XCTAssertEqual(treeSet.displayTree(treeSet.trees[0]).root.descendants.map { leaves($0) }, [["B"], ["A", "C", "D", "E"]])
        treeSet.outgroupOverride = ["D", "E"]
        XCTAssertEqual(treeSet.displayTree(treeSet.trees[0]).root.descendants.map { leaves($0) }, [["D", "E"], ["A", "B", "C"]])

        // the consensus is rooted on the same outgroup, and keeps its support values
        var consensus = try XCTUnwrap(summary.consensus())
        XCTAssertFalse(consensus.isRooted)
        XCTAssertEqual(consensus.tree.root.descendants.map { leaves($0) }, [["D", "E"], ["A", "B", "C"]])
        let support = Dictionary(uniqueKeysWithValues: consensus.tree.tSequence.filter { !$0.isLeaf && !$0.isRoot }.map { (leaves($0).sorted().joined(), $0.name) })
        XCTAssertEqual(support["AB"] ?? support["CDE"], "67", "the group in two of the three trees: \(support)")

        // trees with a root of their own keep it, whatever the outgroup
        treeSet.trees = try ["((A:1,B:1):1,(C:1,(D:1,E:1):1):1);", "((A:1,B:1):1,(C:1,(D:1,E:1):1):1);", "((A:1,C:1):1,(B:1,(D:1,E:1):1):1);"].map { try Tree(newickString: $0) }
        XCTAssertTrue(treeSet.keepsRootOfTrees)
        XCTAssertTrue(treeSet.displayTree(treeSet.trees[0]) === treeSet.trees[0], "a molecular clock says where the root is")
        consensus = try XCTUnwrap(summary.consensus())
        XCTAssertTrue(consensus.isRooted)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: consensus.groups.map { ($0.taxa.joined(), ($0.frequency * 100).rounded()) }), ["DE": 100, "AB": 67, "CDE": 67])
        XCTAssertEqual(Set(consensus.tree.root.descendants.map { leaves($0) }), [["A", "B"], ["C", "D", "E"]], "the consensus has its root where the trees have theirs")

        // unless that root is set aside: then they are rooted on the outgroup after all
        treeSet.ignoresRootOfTrees = true
        XCTAssertFalse(treeSet.keepsRootOfTrees)
        XCTAssertEqual(treeSet.displayTree(treeSet.trees[0]).root.descendants.map { leaves($0) }, [["D", "E"], ["A", "B", "C"]])
        XCTAssertFalse(try XCTUnwrap(summary.consensus()).isRooted)
        treeSet.outgroupOverride = []
        XCTAssertEqual(treeSet.displayTree(treeSet.trees[0]).root.descendants.map { leaves($0) }, [["A"], ["B", "C", "D", "E"]], "the first taxon, with no other outgroup")

        // saved with the document
        treeSet.outgroupOverride = ["C"]
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restoredAnalysis = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let restored = try XCTUnwrap(restoredAnalysis.tools.first as? TreeSet)
        XCTAssertEqual(restored.outgroupOverride, ["C"])
        XCTAssertTrue(restored.ignoresRootOfTrees)

        // the chooser of the outgroup
        let chooser = OutgroupChooser(taxa: ["A", "B", "C", "D", "E"], outgroup: ["C"], explanation: "", fallback: "the first taxon")
        XCTAssertEqual(chooser.chosen, ["C"])
        chooser.checkboxes[4].state = .on
        XCTAssertEqual(chooser.chosen, ["C", "E"])
        chooser.clear(nil)
        XCTAssertEqual(chooser.chosen, [])
    }

    // MARK: - Number Set Summary

    func testNumberSetSummarySummarizesTheConnectedNumberSet() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        XCTAssertEqual(summary.unresolvedReasons, ["No Number Set tool is connected to its inlet."])
        XCTAssertEqual(summary.inlets.map { $0.type }, [.numberSummary])
        try connect(numbers, to: summary, .numberSummary)
        XCTAssertEqual(summary.unresolvedReasons, [])
        XCTAssertTrue(summary.source === numbers)

        numbers.traces = [ParameterTrace(name: "alpha", runs: [Array(stride(from: 1.0, through: 100.0, by: 1.0))])]
        numbers.burninFraction = 0.5
        XCTAssertEqual(summary.traces.first?.values.count, 50, "the burn-in set on the Number Set tool is left out")

        let window = NumberSetSummaryWindowController(tool: summary)
        XCTAssertEqual(window.table.tableColumns.map { $0.title }, ["Parameter", "Mean", "Std. dev.", "Median", "95% HPD lower", "95% HPD upper", "ESS"])
        XCTAssertEqual(window.numberOfRows(in: window.table), 1)

        // The columns are equally wide and fill the table, the last one too;
        // they stay equal as the window is made wider or narrower.
        window.showWindow(nil)
        defer { window.close() }
        func assertColumnsAreEqualAndFill(_ when: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let widths = window.table.tableColumns.map { $0.width }
            XCTAssertLessThanOrEqual(try XCTUnwrap(widths.max()) - (try XCTUnwrap(widths.min())), 2.5, "\(when): \(widths)")
            let visible = try XCTUnwrap(window.table.enclosingScrollView).contentView.bounds.width
            let last = window.table.rect(ofColumn: widths.count - 1)
            XCTAssertLessThanOrEqual(last.maxX, visible + 1, "\(when): the ESS column is cut off (\(last.maxX) of \(visible))")
            XCTAssertGreaterThan(last.maxX, visible - 30, "\(when): the columns do not fill the table")
        }
        try assertColumnsAreEqualAndFill("when first opened")
        var frame = try XCTUnwrap(window.window).frame
        frame.size.width += 260
        window.window?.setFrame(frame, display: true)
        try assertColumnsAreEqualAndFill("made wider")
        frame.size.width -= 400
        window.window?.setFrame(frame, display: true)
        try assertColumnsAreEqualAndFill("made narrower")

        let columns = summary.columns
        let row = window.rows[0]
        XCTAssertEqual(columns.first { $0.id == "mean" }?.value(row), "75.5")
        XCTAssertEqual(columns.first { $0.id == "median" }?.value(row), "75.5")
        XCTAssertEqual(columns.first { $0.id == "lower" }?.value(row), "51")
        XCTAssertEqual(columns.first { $0.id == "upper" }?.value(row), "98")

        // a change of burn-in on the Number Set tool is followed
        numbers.burninFraction = 0.0
        window.reload()
        XCTAssertEqual(columns.first { $0.id == "mean" }?.value(window.rows[0]), "50.5")
    }

    /// The information button of the Number Set Summary sets how the summary
    /// is made; the summary follows.
    func testNumberSetSummarySettings() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        // two runs that agree on alpha and disagree on beta
        let first = Array(stride(from: 1.0, through: 100.0, by: 1.0)), second = Array(first.reversed())
        numbers.traces = [ParameterTrace(name: "Posterior", runs: [first, second]),
                          ParameterTrace(name: "alpha", runs: [first, second]),
                          ParameterTrace(name: "beta", runs: [first, first.map { $0 + 1000 }])]
        numbers.burninFraction = 0.0

        // as it starts: pooled, 95% HPD, every parameter, with how well the runs agree
        XCTAssertEqual(summary.columns.map { $0.title }, ["Parameter", "Mean", "Std. dev.", "Median", "95% HPD lower", "95% HPD upper", "ESS", "R\u{0302}"])
        XCTAssertEqual(summary.rows.map { $0.name }, ["Posterior", "alpha", "beta"])
        XCTAssertEqual(summary.rows[1].scaleReduction, 1.0, accuracy: 0.02, "the runs of alpha agree")
        XCTAssertGreaterThan(summary.rows[2].scaleReduction, 5, "those of beta do not")
        XCTAssertTrue(ParameterTrace(name: "x", runs: [first]).potentialScaleReduction.isNaN, "one run cannot agree with itself")

        // the settings window shows what is set
        let settings = NumberSetSummarySettingsController(tool: summary)
        XCTAssertEqual(settings.levelPopUp.titleOfSelectedItem, "95%")
        XCTAssertEqual(settings.kindPopUp.indexOfSelectedItem, 0)
        XCTAssertEqual(settings.runsPopUp.indexOfSelectedItem, 0)
        XCTAssertEqual(settings.digitsPopUp.titleOfSelectedItem, "5")
        XCTAssertEqual(settings.flagCheckbox.state, .on)
        XCTAssertEqual(settings.lowESSField.stringValue, "200")
        XCTAssertEqual(settings.parameterCheckboxes.map { $0.title }, ["Posterior", "alpha", "beta"])
        XCTAssertTrue(settings.parameterCheckboxes.allSatisfy { $0.state == .on })
        XCTAssertEqual(settings.burninLabel.stringValue, "Burn-in: 0% of each run, set in the Number Set tool.")

        // the user asks for a 90% equal-tailed interval, the runs apart, without the posterior, to 3 digits
        settings.levelPopUp.selectItem(withTitle: "90%")
        settings.kindPopUp.selectItem(at: 1)
        settings.runsPopUp.selectItem(at: 1)
        settings.digitsPopUp.selectItem(withTitle: "3")
        settings.parameterCheckboxes[0].state = .off
        settings.lowESSField.stringValue = "1000"
        settings.apply()

        XCTAssertEqual(summary.columns.map { $0.title }, ["Parameter", "Run", "Mean", "Std. dev.", "Median", "90% CI lower", "90% CI upper", "ESS", "R\u{0302}"])
        XCTAssertEqual(summary.rows.map { "\($0.name) \($0.run ?? 0)" }, ["alpha 1", "alpha 2", "beta 1", "beta 2"])
        XCTAssertEqual(summary.excludedParameters, ["Posterior"])
        let alpha = summary.rows[0]
        XCTAssertEqual(alpha.lower, 5.95, accuracy: 0.001, "the 5% and 95% points of 1...100")
        XCTAssertEqual(alpha.upper, 95.05, accuracy: 0.001)
        XCTAssertEqual(summary.columns.first { $0.id == "upper" }?.value(alpha), "95", "3 significant digits")
        XCTAssertEqual(summary.columns.first { $0.id == "mean" }?.value(summary.rows[3]), "1.05e+03")
        XCTAssertTrue(summary.isLow(effectiveSampleSize: alpha.effectiveSampleSize), "below the 1000 that was asked for")
        summary.flagsLowESS = false
        XCTAssertFalse(summary.isLow(effectiveSampleSize: 1))
        summary.flagsLowESS = true

        // the table follows, and marks the low sample sizes
        let window = NumberSetSummaryWindowController(tool: summary)
        XCTAssertEqual(window.table.tableColumns.map { $0.title }, summary.columns.map { $0.title })
        XCTAssertEqual(window.numberOfRows(in: window.table), 4)
        let essColumn = try XCTUnwrap(window.table.tableColumns.first { $0.identifier.rawValue == "ess" })
        let essCell = try XCTUnwrap(window.tableView(window.table, viewFor: essColumn, row: 0) as? NSTextField)
        XCTAssertEqual(essCell.textColor, .systemRed)
        summary.intervalLevel = 0.5
        window.reload()
        XCTAssertTrue(window.table.tableColumns.contains { $0.title == "50% CI lower" }, "the heads of the columns say what the interval is")

        // the table as text, for pasting elsewhere
        let lines = summary.tableText.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Parameter\tRun\tMean\tStd. dev.\tMedian\t50% CI lower\t50% CI upper\tESS\tR\u{0302}")
        XCTAssertTrue(lines[1].hasPrefix("alpha\t1\t50.5\t"), lines[1])
        XCTAssertEqual(lines.count, 6)
        window.copyTable(nil)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), summary.tableText)

        // the settings are saved with the document
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.last as? NumberSetSummary)
        XCTAssertEqual(restored.intervalLevel, 0.5)
        XCTAssertEqual(restored.intervalKind, .equalTailed)
        XCTAssertTrue(restored.runsSeparately)
        XCTAssertEqual(restored.excludedParameters, ["Posterior"])
        XCTAssertEqual(restored.significantDigits, 3)
        XCTAssertEqual(restored.lowESS, 1000)

        // a picture of the settings, to look at
        settings.window?.appearance = NSAppearance(named: .aqua)
        settings.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        // everything is inside the margins of the sheet
        if let content = settings.window?.contentView {
            for row in settings.rows.arrangedSubviews {
                let frame = row.convert(row.bounds, to: content)
                XCTAssertLessThanOrEqual(frame.maxX, content.bounds.maxX - 19, "a row of the settings is too wide: \(frame)")
            }
        }
        if let view = settings.window?.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("summary-settings.png"))
        }
        settings.window?.close()
        window.window?.appearance = NSAppearance(named: .aqua)
        window.showWindow(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        // the heads of the columns can be read whole
        for column in window.table.tableColumns {
            XCTAssertLessThanOrEqual(column.headerCell.cellSize.width, column.width + 1, "the head “\(column.title)” is cut off")
        }
        if let view = window.window?.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try? picture.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("summary-table.png"))
        }
        window.close()
    }

    /// The information button of a summary tool sets how the summary is made;
    /// the magnifying glass shows it.
    func testTheButtonsOfTheSummaryToolsDoDifferentThings() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.traces = [ParameterTrace(name: "alpha", runs: [[1, 2, 3, 4]])]
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = summary
        _ = controller.view

        controller.inspectorButtonClicked()
        let table = try XCTUnwrap(controller.numberSetSummaryWindowController?.window)
        XCTAssertTrue(table.isVisible, "the magnifying glass shows the summary")
        table.close()

        // the consensus of a Tree Set Summary follows its threshold
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let treeSummary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [treeSet, treeSummary]
        try connect(treeSet, to: treeSummary, .treeSummary)
        // (A,B) is in all four trees, (D,E) in three
        treeSet.trees = try ["((A:1,B:1):1,C:1,(D:1,E:1):1);", "(((A:1,B:1):1,C:1):1,D:1,E:1);",
                             "(E:1,D:1,(C:1,(B:1,A:1):1):1);", "((A:1,B:1):1,E:1,(C:1,D:1):1);"].map { try Tree(newickString: $0) }
        func groups() throws -> [String] {
            return try XCTUnwrap(MajorityRuleConsensus(trees: treeSummary.trees, threshold: treeSummary.threshold)).groups.map { $0.taxa.joined() }.sorted()
        }
        XCTAssertEqual(treeSummary.threshold, 0.5)
        XCTAssertEqual(treeSummary.consensusName, "Majority-rule consensus")
        XCTAssertEqual(try groups(), ["CDE", "DE"])
        treeSummary.threshold = 0.8
        XCTAssertEqual(try groups(), ["CDE"], "the group in three of the four trees is no longer kept")
        XCTAssertEqual(treeSummary.consensusName, "Consensus of the groups in more than 80% of the trees")
        XCTAssertEqual(TreeSetSummary.acceptable(0.2), 0.5, "with less than half, the groups need not fit in one tree")
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap((NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)?.tools.last as? TreeSetSummary)
        XCTAssertEqual(restored.threshold, 0.8)
    }

    // MARK: - Tree Set Summary

    func testMajorityRuleConsensus() throws {
        // (A,B) is in all four trees, (D,E) in three, (C,D) in one
        let newicks = ["((A:1,B:1):1,C:1,(D:1,E:1):1);",
                       "(((A:1,B:1):1,C:1):1,D:1,E:1);",
                       "(E:1,D:1,(C:1,(B:1,A:1):1):1);",
                       "((A:1,B:1):1,E:1,(C:1,D:1):1);"]
        let consensus = try XCTUnwrap(MajorityRuleConsensus(trees: try newicks.map { try Tree(newickString: $0) }))
        XCTAssertEqual(consensus.treeCount, 4)

        // groups are named by the side without the first taxon, A
        let groups = Dictionary(uniqueKeysWithValues: consensus.groups.map { ($0.taxa.joined(), $0.frequency) })
        XCTAssertEqual(groups, ["CDE": 1.0, "DE": 0.75], "the branch that separates A and B from the rest, and the group D with E")

        // the tree: A at the root, B beside the group (C, (D, E))
        let tree = consensus.tree
        XCTAssertEqual(tree.tSequence.filter { $0.isLeaf }.map { $0.name }.sorted(), ["A", "B", "C", "D", "E"])
        func leaves(_ node: Node) -> String { return node.passDown().filter { $0.isLeaf }.map { $0.name }.sorted().joined() }
        let internalNodes = tree.tSequence.filter { !$0.isLeaf && !$0.isRoot }
        XCTAssertEqual(internalNodes.map { leaves($0) }.sorted(), ["CDE", "DE"])
        XCTAssertEqual(internalNodes.first { leaves($0) == "DE" }?.name, "75", "a group carries the percentage of trees that have it")
        XCTAssertEqual(internalNodes.first { leaves($0) == "CDE" }?.name, "100")
        XCTAssertEqual(Set(tree.root.descendants.map { leaves($0) }), ["A", "B", "CDE"])

        // it can be laid out and drawn
        tree.layOutIfNeeded()
        XCTAssertEqual(Set(tree.tSequence.map { "\($0.point.x),\($0.point.y)" }).count, tree.tSequence.count)
    }

    func testConsensusOfTreesThatDisagreeIsUnresolved() throws {
        let newicks = ["((A:1,B:1):1,C:1,D:1);", "((A:1,C:1):1,B:1,D:1);", "((A:1,D:1):1,B:1,C:1);"]
        let consensus = try XCTUnwrap(MajorityRuleConsensus(trees: try newicks.map { try Tree(newickString: $0) }))
        XCTAssertTrue(consensus.groups.isEmpty, "no group is in more than half of the trees")
        XCTAssertEqual(consensus.tree.root.descendants.count, 4, "a star tree")
        XCTAssertNil(MajorityRuleConsensus(trees: []))
    }

    func testTreeSetSummaryShowsTheConsensusOfTheConnectedTreeSet() throws {
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet, summary]
        XCTAssertEqual(summary.unresolvedReasons, ["No Tree Set tool is connected to its inlet."])
        XCTAssertEqual(treeSet.outlets.map { $0.type }, [.treeSummary, .treedata],
                       "one outlet of the Tree Set tool fits the summary tool's inlet; the other gives its trees to a Model Tool")
        XCTAssertEqual(summary.outlets.map { $0.type }, [.treedata], "the summary tool gives its tree to a Model Tool")
        try connect(treeSet, to: summary, .treeSummary)
        XCTAssertEqual(summary.unresolvedReasons, [])
        XCTAssertNil(summary.consensusTree(), "no trees yet")

        treeSet.trees = try ["((Homo_sapiens:1,Pan:1):1,Gorilla:1,Pongo:1);", "((Homo_sapiens:1,Pan:1):1,Pongo:1,Gorilla:1);"].map { try Tree(newickString: $0) }
        let tree = try XCTUnwrap(summary.consensusTree())
        XCTAssertEqual(tree.tSequence.filter { $0.isLeaf }.count, 4)

        // the tool on the canvas opens the consensus in a window of its own
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = summary
        _ = controller.view
        controller.updateStateBadge()
        XCTAssertFalse(controller.inspectorButton.isHidden)
        controller.showConsensusTree()
        let window = try XCTUnwrap(controller.consensusWindowController)
        defer { window.close() }
        XCTAssertEqual(window.window?.title, "Majority-Rule Consensus of 2 Trees")
        XCTAssertTrue(window.treeView.isCloseUp)
    }

    // MARK: - Registration

    func testTheSummaryToolsAreOnThePaletteWithTheirIcons() {
        for (type, name) in [(ToolType.numbersetsummary, "Number Set Summary Tool"), (.treesetsummary, "Tree Set Summary Tool"), (.numberset, "Number Set Tool")] {
            XCTAssertTrue(ToolType.allCases.contains(type))
            XCTAssertNotNil(NSImage(named: type.rawValue), "no icon for \(type.rawValue)")
            let tool: ToolObject
            switch type {
            case .numbersetsummary: tool = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
            case .treesetsummary: tool = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
            default: tool = NumberSet(frameOnCanvas: frame, analysis: analysis)
            }
            XCTAssertEqual(tool.descriptiveName, name)
        }
    }

    /// MCMC -> Number Set -> Number Set Summary and MCMC -> Tree Set -> Tree Set Summary, saved and reopened.
    func testAnAnalysisWithSummaryToolsIsCheckedAndSaved() throws {
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let numberSummary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let treeSummary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, numbers, numberSummary, treeSet, treeSummary]
        try connect(mcmc, to: numbers, .parameterSamples)
        try connect(numbers, to: numberSummary, .numberSummary)
        try connect(mcmc, to: treeSet, .treedata)
        try connect(treeSet, to: treeSummary, .treeSummary)

        let check = AnalysisCheck(analysis: analysis)
        func position(_ tool: ToolObject) -> Int { return check.executionOrder.firstIndex { $0 === tool } ?? -1 }
        XCTAssertLessThan(position(numbers), position(numberSummary))
        XCTAssertLessThan(position(treeSet), position(treeSummary))
        XCTAssertFalse(check.issues.contains { $0.tool === numberSummary || $0.tool === treeSummary })

        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertTrue((restored.tools[2] as? NumberSetSummary)?.source === restored.tools[1])
        XCTAssertTrue((restored.tools[4] as? TreeSetSummary)?.source === restored.tools[3])
    }
}
