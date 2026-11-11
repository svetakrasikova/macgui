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
            XCTAssertLessThanOrEqual(try XCTUnwrap(widths.max()) - (try XCTUnwrap(widths.min())), 1.5, "\(when): \(widths)")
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

        let columns = NumberSetSummaryWindowController.columns
        let trace = window.traces[0]
        XCTAssertEqual(columns.first { $0.id == "mean" }?.value(trace), "75.5")
        XCTAssertEqual(columns.first { $0.id == "median" }?.value(trace), "75.5")
        XCTAssertEqual(columns.first { $0.id == "lower" }?.value(trace), "51")
        XCTAssertEqual(columns.first { $0.id == "upper" }?.value(trace), "98")

        // a change of burn-in on the Number Set tool is followed
        numbers.burninFraction = 0.0
        window.reload()
        XCTAssertEqual(columns.first { $0.id == "mean" }?.value(window.traces[0]), "50.5")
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
        XCTAssertEqual(treeSet.outlets.map { $0.type }, [.treeSummary], "the Tree Set tool's outlet fits the summary tool's inlet")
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
