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

    /// The tools that check parameters and the tools that check trees are joined by arrows of
    /// different colors, so that one cannot be joined to the other. A document saved when both
    /// were gray is brought up to date: its arrows for trees get their color, and an arrow
    /// that joined a tool of trees to a tool that checks parameters is removed.
    func testTheDiagnosticToolsAreJoinedByArrowsOfTheirOwnColor() throws {
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let ofTrees = TreeSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        let ofNumbers = NumberSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        let wrong = NumberSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        let secondSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet, numbers, ofTrees, ofNumbers, wrong, secondSet]
        XCTAssertEqual(ofTrees.inlets.map { $0.type }, [.treeDiagnosis])
        XCTAssertEqual(ofNumbers.inlets.map { $0.type }, [.diagnosis])
        XCTAssertEqual(treeSet.outlets.last?.type, .treeDiagnosis)
        XCTAssertEqual(numbers.outlets.last?.type, .diagnosis)
        XCTAssertEqual(TreeSetSummary(frameOnCanvas: frame, analysis: analysis).outlets.last?.type, .treeDiagnosis)
        XCTAssertNotEqual(Connector.describe(type: .treeDiagnosis).color, Connector.describe(type: .diagnosis).color)
        XCTAssertNotEqual(Connector.getColor(type: .treeDiagnosis), Connector.getColor(type: .diagnosis))

        // as a document was saved before: every one of them gray, and a Tree Set joined to a tool that checks parameters
        for tool in [treeSet, secondSet, ofTrees] as [Connectable] {
            for connector in tool.inlets + tool.outlets where connector.type == .treeDiagnosis { connector.type = .diagnosis }
        }
        try connect(treeSet, to: ofTrees, .diagnosis)
        try connect(numbers, to: ofNumbers, .diagnosis)
        try connect(secondSet, to: wrong, .diagnosis)
        XCTAssertEqual(wrong.unresolvedReasons, ["No Number Set tool (or Number Set Summary tool) is connected to its sky blue circle inlet."])

        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let reopened = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let sets = reopened.tools.compactMap { $0 as? TreeSet }
        let checksOfNumbers = reopened.tools.compactMap { $0 as? NumberSetDiagnose }
        let checkOfTrees = try XCTUnwrap(reopened.tools.compactMap { $0 as? TreeSetDiagnose }.first)
        XCTAssertEqual(reopened.arrows.count, 2, "the arrow that checked nothing is removed")
        XCTAssertEqual(reopened.arrows.first { $0.to === checkOfTrees }?.type, .treeDiagnosis)
        XCTAssertEqual(reopened.arrows.first { $0.to === checksOfNumbers[0] }?.type, .diagnosis)
        XCTAssertTrue(checkOfTrees.source === sets[0])
        XCTAssertEqual(checkOfTrees.inlets.map { $0.type }, [.treeDiagnosis])
        XCTAssertEqual(checkOfTrees.inlets.map { $0.isConnected }, [true])
        XCTAssertEqual(sets.map { $0.outlets.last?.type }, [.treeDiagnosis, .treeDiagnosis])
        XCTAssertEqual(sets.map { $0.outlets.last?.isConnected }, [true, false], "the outlet the arrow was removed from is free again")
        XCTAssertEqual(checksOfNumbers.map { $0.inlets.first?.isConnected }, [true, false])
        XCTAssertTrue(checkOfTrees.unresolvedReasons.isEmpty)
        XCTAssertEqual(checksOfNumbers[1].unresolvedReasons, ["No Number Set tool (or Number Set Summary tool) is connected to its sky blue circle inlet."])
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
        XCTAssertEqual(numbers.outlets.map { $0.type }, [.numberSummary, .diagnosis])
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

    /// A Root Tool behind a Tree Set Summary works on the tree the summary makes now: the tree
    /// is made again when the settings of the summary, or the trees it sums up, change.
    func testTheTreeASummaryGivesFollowsItsSettings() throws {
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let root = RootTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, summary, root]
        try connect(mcmc, to: treeSet, .treedata)
        try connect(treeSet, to: summary, .treeSummary)
        try connect(summary, to: root, .treedata)
        // six trees with (A,B), four with (A,C): a group in 60% of the trees
        let often = try (0..<6).map { _ in try Tree(newickString: "((A:1,B:1):1,(C:1,D:1):1,E:1);") }
        let seldom = try (0..<4).map { _ in try Tree(newickString: "((A:1,C:1):1,(B:1,D:1):1,E:1);") }
        treeSet.replaceTrees(from: mcmc, with: often + seldom, runLengths: [10])
        treeSet.burninFraction = 0
        func groups(_ tree: Tree?) -> Int { return tree.map { $0.tSequence.filter { !$0.isLeaf }.count } ?? -1 }

        summary.threshold = 0.5
        let majority = try XCTUnwrap(summary.currentGivenTree())
        XCTAssertTrue(summary.currentGivenTree() === majority, "nothing has changed: the tree is not made again")
        XCTAssertEqual(root.sourceTrees.count, 1)
        // a threshold the group of 60% does not pass: the tree that is given has fewer groups
        summary.threshold = 0.9
        let strict = try XCTUnwrap(summary.currentGivenTree())
        XCTAssertFalse(strict === majority, "the tree is made again when the threshold changes")
        XCTAssertLessThan(groups(strict), groups(majority))
        XCTAssertTrue(root.sourceTrees.first === strict || groups(root.sourceTrees.first) == groups(strict))
        // the trees change (a burn-in that takes the first trees away)
        summary.threshold = 0.5
        let again = try XCTUnwrap(summary.currentGivenTree())
        treeSet.burninFraction = 0.5
        XCTAssertFalse(try XCTUnwrap(summary.currentGivenTree()) === again, "and when the trees it sums up change")

        // each setting of the sheet is for some kinds of summary
        typealias S = TreeSetSummary
        XCTAssertTrue(S.uses(.threshold, kind: .consensus))
        XCTAssertFalse(S.uses(.threshold, kind: .mcc))
        XCTAssertTrue(S.uses(.level, kind: .credibleSet))
        XCTAssertFalse(S.uses(.level, kind: .consensus))
        XCTAssertTrue(S.uses(.options, kind: .map))
        XCTAssertTrue(S.uses(.options, kind: .ancestralStates))
        XCTAssertFalse(S.uses(.options, kind: .consensus))
        XCTAssertFalse(S.uses(.options, kind: .credibleSet))
        XCTAssertTrue(S.uses(.treeForStates, kind: .characterMap))
        XCTAssertFalse(S.uses(.treeForStates, kind: .mcc))
        XCTAssertTrue(S.uses(.runsSeparately, kind: .consensus))
        XCTAssertFalse(S.uses(.runsSeparately, kind: .ancestralStates))
    }

    /// Every file that is chosen to be imported is read, in the order they were chosen.
    func testEveryTreeFileThatIsChosenIsImported() throws {
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macgui-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first.tre"), second = directory.appendingPathComponent("second.tre")
        try "#NEXUS\nbegin trees;\n   tree one = ((A:1,B:1):1,C:1,D:1);\n   tree two = ((A:1,C:1):1,B:1,D:1);\nend;\n".write(to: first, atomically: true, encoding: .utf8)
        try "#NEXUS\nbegin trees;\n   tree three = ((A:1,D:1):1,B:1,C:1);\nend;\n".write(to: second, atomically: true, encoding: .utf8)
        let done = expectation(description: "the files are read")
        treeSet.runBackgroundImportTask(urls: [first, second]) { done.fulfill() }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(treeSet.trees.count, 3, "two trees of the first file and one of the second")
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
        XCTAssertEqual(controller.burninCountLabel.stringValue, "3 runs of 10 trees each. 15 of 30 trees are burn-in.")
        XCTAssertTrue(controller.burninField.isDescendant(of: controller.view))
        XCTAssertEqual(controller.outgroupLabel.stringValue, "Outgroup: A (the first taxon)")
        XCTAssertFalse(controller.useDataOutgroupButton.isEnabled, "no outgroup has been chosen here")
        // the box of the table is as wide as it was told to be, and the rows under it as they need
        XCTAssertEqual(controller.boxView.frame.width, controller.widthConstraint.constant, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(controller.outgroupLabel.superview).frame.width, TreeSetToolViewController.leastWidthOfRows - 0.5)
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
        XCTAssertEqual(controller.burninCountLabel.stringValue, "3 runs of 10 trees each. 3 of 30 trees are burn-in.")
        controller.burninField.stringValue = "250"
        controller.burninEntered(nil)
        XCTAssertEqual(treeSet.burninFraction, 0.9, accuracy: 1e-9, "no more than nine tenths")
        // a burn-in with decimals is shown with them, and is the same when it is entered again
        controller.burninField.stringValue = "12.5"
        controller.burninEntered(nil)
        XCTAssertEqual(treeSet.burninFraction, 0.125, accuracy: 1e-9)
        controller.burninEntered(nil)
        XCTAssertEqual(controller.burninField.stringValue, "12.5")
        XCTAssertEqual(treeSet.burninFraction, 0.125, accuracy: 1e-9)
        // what is not a number leaves the burn-in as it was, and the field says so again
        for text in ["", "abc", "1,000", "ten"] {
            controller.burninField.stringValue = text
            controller.burninEntered(nil)
            XCTAssertEqual(treeSet.burninFraction, 0.125, accuracy: 1e-9, text)
            XCTAssertEqual(controller.burninField.stringValue, "12.5", text)
        }
    }

    /// A number that is typed is read from its digits. What is not a number gives none, so
    /// that a setting keeps the value it had: a field asked for its number gives 0 for it.
    func testANumberThatIsTypedIsReadFromItsDigits() {
        XCTAssertEqual(TypedNumber.number(" 12.5 "), 12.5)
        XCTAssertEqual(TypedNumber.number(".25"), 0.25)
        XCTAssertEqual(TypedNumber.number("3."), 3)
        XCTAssertEqual(TypedNumber.number("-2"), -2)
        XCTAssertEqual(TypedNumber.number("1e3"), 1000)
        for text in ["", " ", "abc", "1,000", "1,5", "0x10", "inf", "nan", "1e", "--1", "5 %"] { XCTAssertNil(TypedNumber.number(text), text) }
        XCTAssertEqual(TypedNumber.whole(" 250 "), 250)
        XCTAssertEqual(TypedNumber.whole("-3"), -3)
        for text in ["", "abc", "1.5", "1e3", "1,000", "99999999999999999999"] { XCTAssertNil(TypedNumber.whole(text), text) }
        XCTAssertEqual([0.5, 0.125, 0.9999, 0.667, 1.0, 0.0, 0.95].map { TypedNumber.percent($0) }, ["50", "12.5", "99.99", "66.7", "100", "0", "95"])
        for fraction in [0.5, 0.125, 0.9999, 0.667, 0.95, 0.1] {
            XCTAssertEqual(try XCTUnwrap(TypedNumber.number(TypedNumber.percent(fraction))) / 100, fraction, accuracy: 1e-12)
        }
        let field = NSTextField(string: "abc")
        XCTAssertNil(field.typedNumber)
        XCTAssertEqual(field.doubleValue, 0, "what the field itself gives")
        field.stringValue = "7"
        XCTAssertEqual(field.typedNumber, 7)
        XCTAssertEqual(field.typedWholeNumber, 7)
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
        // less than half can be asked for: the groups are then taken from the most frequent, and a
        // group is kept if it fits with those kept before it
        XCTAssertEqual(TreeSetSummary.acceptable(0.2), 0.2)
        XCTAssertEqual(TreeSetSummary.acceptable(-1), 0)
        XCTAssertEqual(TreeSetSummary.acceptable(2), 0.9999)
        let few = try ["((A,B),(C,D),(E,F));", "((A,B),(C,D),(E,F));", "((A,C),(B,D),(E,F));", "((A,C),(B,E),(D,F));", "((A,D),(B,C),(E,F));"].map { try Tree(newickString: $0) }
        func kept(_ threshold: Double) throws -> [String] {
            return try XCTUnwrap(MajorityRuleConsensus(trees: few, threshold: threshold)).groups.map { $0.taxa.joined() + String(format: " %.0f", 100 * $0.frequency) }
        }
        // (without roots, a group is the side of its branch without A: AB is CDEF, AC is BDEF, AD is BCEF)
        XCTAssertEqual(try kept(0.5), ["EF 80"])
        // (AC and AB are in as many trees, and AC, that is BDEF, is first by the names of its taxa;
        // AB, that is CDEF, and CD do not fit with it and are left out, though they are in 40%)
        XCTAssertEqual(try kept(0.3), ["EF 80", "BDEF 40"])
        XCTAssertEqual(try kept(0), ["EF 80", "BDEF 40", "BD 20"])
        XCTAssertEqual(try kept(0.45), ["EF 80"])
        let resolved = try XCTUnwrap(MajorityRuleConsensus(trees: few, threshold: 0)).tree
        XCTAssertEqual(resolved.tSequence.filter { $0.isLeaf }.count, 6)
        XCTAssertEqual(resolved.tSequence.filter { !$0.isLeaf && $0.ancestor != nil }.count, 3, "the tree is fully resolved")
        treeSummary.threshold = 0.25
        XCTAssertEqual(treeSummary.consensusName, "Consensus of the compatible groups in more than 25% of the trees")
        treeSummary.threshold = 0.8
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
        XCTAssertEqual(treeSet.outlets.map { $0.type }, [.treeSummary, .treedata, .treeDiagnosis],
                       "one outlet of the Tree Set tool fits the summary tool's inlet; the other gives its trees to a Model Tool")
        XCTAssertEqual(summary.outlets.map { $0.type }, [.treedata, .parameterSamples, .treeDiagnosis], "the summary tool gives its tree to a Model Tool")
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

    func testTheKindOfSummaryIsChosenInTheWindowOfTheSummary() throws {
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [treeSet, summary]
        try connect(treeSet, to: summary, .treeSummary)
        treeSet.trees = try ["((A:1,B:1):1,C:1,D:1);", "((A:1,B:1):1,C:1,D:1);", "((A:1,C:1):1,B:1,D:1);"].map { try Tree(newickString: $0) }
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = summary
        _ = controller.view
        XCTAssertTrue(controller.showConsensusTree())
        defer { controller.summaryWindow?.close() }

        // the window of the consensus has the bar: the menu of the kinds, and the percentage of the trees
        let first = try XCTUnwrap(controller.summaryWindow)
        XCTAssertTrue(first === controller.consensusWindowController?.window)
        var bar = try XCTUnwrap(controller.summaryBar)
        XCTAssertTrue(first.titlebarAccessoryViewControllers.contains(bar))
        _ = bar.view
        XCTAssertEqual(bar.kinds.itemTitles, TreeSetSummary.Kind.allCases.map { $0.title })
        XCTAssertEqual(bar.kinds.titleOfSelectedItem, "Consensus tree")
        XCTAssertFalse(bar.field.isHidden)
        XCTAssertEqual(bar.field.stringValue, "50")
        XCTAssertEqual(bar.after.stringValue, "% of the trees")
        XCTAssertTrue(bar.drawn.isHidden)
        XCTAssertTrue(bar.separately.isHidden, "the trees are not of several runs")

        // another percentage: the consensus is made again, in a window at the same place
        first.setFrame(NSRect(x: 80, y: 90, width: 640, height: 480), display: false)
        var choice = summary.choice
        choice.threshold = 0.8
        controller.summaryChosen(choice)
        XCTAssertEqual(summary.threshold, 0.8)
        var window = try XCTUnwrap(controller.summaryWindow)
        XCTAssertEqual(window.frame, NSRect(x: 80, y: 90, width: 640, height: 480))
        XCTAssertFalse(first.isVisible)
        XCTAssertTrue(window.title.contains("80%"), window.title)

        // the credible set is shown in the viewer of trees, which has the bar too, with the percentage of the probability
        bar = try XCTUnwrap(controller.summaryBar)
        _ = bar.view
        bar.kinds.selectItem(withTitle: "Credible set of trees")
        var chosen: TreeSetSummary.Choice?
        bar.onChange = { chosen = $0 }
        bar.kindChosen(nil)
        let told = expectation(description: "the choice is passed on when the menu is done")
        DispatchQueue.main.async { told.fulfill() }
        wait(for: [told], timeout: 5)
        XCTAssertEqual(chosen?.kind, .credibleSet)
        XCTAssertEqual(bar.after.stringValue, "% of the probability")
        XCTAssertEqual(bar.field.stringValue, "95")
        let consensusWindow = window
        controller.summaryChosen(try XCTUnwrap(chosen))
        XCTAssertEqual(summary.kind, .credibleSet)
        window = try XCTUnwrap(controller.summaryWindow)
        XCTAssertFalse(window === consensusWindow)
        XCTAssertFalse(consensusWindow.isVisible)
        XCTAssertTrue(window.windowController is TreeInspectorWindowController)
        XCTAssertEqual(window.frame, NSRect(x: 80, y: 90, width: 640, height: 480))
        XCTAssertTrue(window.title.contains("Credible Set"), window.title)
        bar = try XCTUnwrap(controller.summaryBar)
        XCTAssertTrue(window.titlebarAccessoryViewControllers.contains(bar))
        _ = bar.view
        XCTAssertEqual(bar.kinds.titleOfSelectedItem, "Credible set of trees")

        // a number that is typed is taken for the kind that is showing; what is not a number changes nothing
        bar.field.stringValue = "50"
        bar.onChange = { chosen = $0 }
        bar.numberTyped(nil)
        XCTAssertEqual(bar.choice.level, 0.5)
        XCTAssertEqual(bar.choice.threshold, 0.8)
        bar.field.stringValue = "half"
        bar.numberTyped(nil)
        XCTAssertEqual(bar.choice.level, 0.5)
        XCTAssertEqual(bar.field.stringValue, "50")

        // the summaries of states have the tree they are drawn on to choose, and no percentage
        bar.kinds.selectItem(withTitle: "Ancestral states on the tree")
        bar.kindChosen(nil)
        XCTAssertTrue(bar.field.isHidden)
        XCTAssertFalse(bar.drawn.isHidden)
        XCTAssertEqual(bar.drawn.itemTitles, ["MCC tree", "MAP tree"])
        // (the bar shows the settings of the tool again when what was chosen cannot be shown)
        bar.showSettingsOfTool()
        XCTAssertEqual(bar.kinds.titleOfSelectedItem, "Credible set of trees")
        XCTAssertFalse(bar.field.isHidden)

        // back to the consensus: one window again, and the choice is kept by the tool
        choice = summary.choice
        choice.kind = .consensus
        choice.threshold = 0.5
        controller.summaryChosen(choice)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(controller.summaryWindow?.title, "Majority-Rule Consensus of 3 Trees")
        choice.kind = .credibleSet
        summary.choice = choice
        XCTAssertEqual(summary.kind, .credibleSet)

        // each run on its own can be chosen when there are several runs
        XCTAssertFalse(summary.hasSeveralRuns)
        XCTAssertEqual(summary.stateKindsRecorded, [], "no MCMC Tool is connected")
    }

    // MARK: - Summaries that follow a chain that is running

    /// The work is done away from the main thread, one at a time; requests that come while it is
    /// going are answered by doing it once more; work that takes long is done less often.
    func testBackgroundWorkIsDoneOnceForManyRequestsAndNotOnTheMainThread() throws {
        let refresher = BackgroundRefresher()
        refresher.minimumInterval = 0.1
        var onMain: [Bool] = [], applied = 0, together = 0, most = 0
        let lock = NSLock()
        refresher.makeJob = {
            return {
                lock.lock(); together += 1; most = max(most, together); onMain.append(Thread.isMainThread); lock.unlock()
                Thread.sleep(forTimeInterval: 0.2)
                lock.lock(); together -= 1; lock.unlock()
                return { XCTAssertTrue(Thread.isMainThread); applied += 1 }
            }
        }
        // asked a hundred times in a second and a half
        let until = Date().addingTimeInterval(1.5)
        while Date() < until {
            refresher.request()
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
        // (the work that was asked for last is done up to a second and a half after the asking ends:
        // it is waited for, for a while longer than that)
        let patience = Date().addingTimeInterval(5)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while refresher.isBusy && Date() < patience
        XCTAssertFalse(refresher.isBusy)
        XCTAssertEqual(most, 1, "one at a time")
        XCTAssertTrue(onMain.allSatisfy { !$0 }, "the work is not done on the main thread")
        XCTAssertEqual(applied, refresher.timesDone)
        XCTAssertGreaterThanOrEqual(applied, 2, "the requests that came while it was working were answered")
        XCTAssertLessThanOrEqual(applied, 5, "work of a fifth of a second is done no more often than every three fifths: \(applied) times")
    }

    /// The window of a Number Set Summary follows the samples as they arrive, with the summary
    /// worked out in the background; the line that is selected stays selected.
    func testTheNumberSummaryFollowsSamplesThatArrive() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.burninFraction = 0
        func series(_ count: Int, from start: Double) -> [Double] { return (0..<count).map { start + Double($0) } }
        numbers.traces = [ParameterTrace(name: "alpha", runs: [series(100, from: 1)]), ParameterTrace(name: "beta", runs: [series(100, from: 1001)])]
        let window = NumberSetSummaryWindowController(tool: summary)
        window.showWindow(nil)
        defer { window.close() }
        XCTAssertEqual(window.rows.map { $0.mean }, [50.5, 1050.5])
        window.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let done = window.refresher.timesDone

        // the chain has sampled more
        numbers.traces = [ParameterTrace(name: "alpha", runs: [series(200, from: 1)]), ParameterTrace(name: "beta", runs: [series(200, from: 1001)])]
        XCTAssertEqual(window.rows.map { $0.mean }, [50.5, 1050.5], "not worked out there and then, on the main thread")
        let deadline = Date().addingTimeInterval(5)
        while window.refresher.timesDone == done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(window.refresher.timesDone, done + 1)
        XCTAssertEqual(window.rows.map { $0.mean }, [100.5, 1100.5])
        XCTAssertEqual(window.table.selectedRowIndexes, IndexSet(integer: 1))
        // what is worked out in the background is what the tool itself gives
        XCTAssertEqual(window.rows.map { $0.median }, summary.rows.map { $0.median })
        XCTAssertEqual(window.rows.map { $0.effectiveSampleSize }, summary.rows.map { $0.effectiveSampleSize })
    }

    /// The window of a consensus follows the Tree Set while a chain gives it more trees.
    func testTheConsensusFollowsTreesThatArrive() throws {
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [chain, treeSet, summary]
        try connect(chain, to: treeSet, .treedata)
        try connect(treeSet, to: summary, .treeSummary)
        treeSet.burninFraction = 0
        let first = "((A:1,B:1):1,(C:1,D:1):1,E:1);", second = "((A:1,C:1):1,(B:1,D:1):1,E:1);"
        var sampled = try [first, first, second].map { try Tree(newickString: $0) }
        treeSet.replaceTrees(from: chain, with: sampled, runLengths: [3])
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = summary
        _ = controller.view
        controller.showConsensusTree()
        let window = try XCTUnwrap(controller.consensusWindowController)
        defer { window.close() }
        XCTAssertEqual(window.window?.title, "Majority-Rule Consensus of 3 Trees")
        func groups(_ tree: Tree) -> Set<String> {
            return Set(tree.tSequence.filter { !$0.isLeaf }.map { node in node.passDown().filter { $0.isLeaf }.map { $0.name }.sorted().joined(separator: "+") })
        }
        // (the consensus is drawn rooted on the first taxon, A: C with D is the grouping of the first tree)
        XCTAssertTrue(groups(window.tree).contains("C+D"), "\(groups(window.tree))")
        XCTAssertFalse(groups(window.tree).contains("B+D"))
        window.scrollView.magnification = 2.0

        // the chain samples more, and now most trees have the other grouping
        sampled += try Array(repeating: second, count: 6).map { try Tree(newickString: $0) }
        treeSet.replaceTrees(from: chain, with: sampled, runLengths: [9])
        let deadline = Date().addingTimeInterval(8)
        while controller.consensusTreeCount != 9 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(window.window?.title, "Majority-Rule Consensus of 9 Trees")
        XCTAssertTrue(groups(window.tree).contains("B+D"), "\(groups(window.tree))")
        XCTAssertFalse(groups(window.tree).contains("C+D"))
        XCTAssertEqual(window.scrollView.magnification, 2.0, "the zoom is kept")
        XCTAssertTrue(window.treeView.tree === window.tree)
    }

    // MARK: - The distribution of a parameter, as a picture

    /// Numbers that are spread as a bell is, from a seed: the same each time.
    func bell(_ count: Int, mean: Double, sd: Double, seed: UInt64) -> [Double] {
        var state = seed
        func uniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        return (0..<count).map { _ in mean + sd * (-2 * log(uniform())).squareRoot() * cos(2 * Double.pi * uniform()) }
    }

    func picture(of distribution: ParameterDistribution, named name: String) throws {
        let view = ParameterDistributionView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        view.distribution = distribution
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("distribution-\(name).png"))
    }

    /// The curve drawn for a parameter is a density: the area under it is one (or, where some of
    /// the samples are at a fixed value, the share of the samples that are not).
    func testTheDensityOfAParameterIntegratesToOne() throws {
        func area(_ curve: [(x: Double, y: Double)]) -> Double {
            return zip(curve, curve.dropFirst()).reduce(0) { $0 + ($1.1.x - $1.0.x) * ($1.0.y + $1.1.y) / 2 }
        }
        // any real number
        let real = bell(6000, mean: -1, sd: 2.5, seed: 11)
        var d = ParameterDistribution.make(of: ParameterTrace(name: "mu", runs: [real]), burninFraction: 0)
        XCTAssertEqual(d.kind, .real)
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.005)
        // a positive number, with much of it against zero (what is smeared below zero is put back)
        let positive = bell(6000, mean: 0, sd: 1, seed: 12).map { abs($0) * 0.3 + 1e-9 }
        d = ParameterDistribution.make(of: ParameterTrace(name: "rate", runs: [positive]), burninFraction: 0)
        XCTAssertEqual(d.kind, .positive)
        XCTAssertGreaterThanOrEqual(d.low, 0)
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.005)
        // the same by its logarithm: a density of the logarithm
        d = ParameterDistribution.make(of: ParameterTrace(name: "rate", runs: [positive.map { $0 + 0.05 }]), burninFraction: 0, logScale: true)
        XCTAssertTrue(d.isLog)
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.005)
        // a probability, against both of its ends
        let share = bell(6000, mean: 0, sd: 1, seed: 13).map { 1 / (1 + exp(-3 * $0)) }
        d = ParameterDistribution.make(of: ParameterTrace(name: "pi", runs: [share]), burninFraction: 0, hint: ParameterHint(kind: .probability))
        XCTAssertEqual(d.low, 0); XCTAssertEqual(d.high, 1)
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.005)
        // several runs: each run's curve is a density too
        d = ParameterDistribution.make(of: ParameterTrace(name: "mu", runs: [bell(3000, mean: 0, sd: 1, seed: 14), bell(3000, mean: 0.2, sd: 1, seed: 15)]), burninFraction: 0)
        XCTAssertEqual(d.runCurves.count, 2)
        for run in d.runCurves { XCTAssertEqual(area(run), 1, accuracy: 0.005) }
        // a quarter of the samples at a fixed value: the curve holds the other three quarters
        let jumping = bell(6000, mean: 3, sd: 0.5, seed: 16).enumerated().map { $0.offset % 4 == 0 ? 1.0 : $0.element }
        d = ParameterDistribution.make(of: ParameterTrace(name: "kappa", runs: [jumping]), burninFraction: 0)
        XCTAssertEqual(try XCTUnwrap(d.pointMass).probability, 0.25, accuracy: 1e-9)
        XCTAssertEqual(area(d.curve), 0.75, accuracy: 0.005)
        // and the histogram is a density as well
        XCTAssertEqual(d.bins.reduce(0) { $0 + ($1.upper - $1.lower) * $1.density }, 0.75, accuracy: 1e-9)
    }

    /// Where the pointer is over the density, the density of the samples is given and, in
    /// parentheses, that of the prior, if there is one to give.
    func testTheReadoutGivesTheDensityAndThePrior() throws {
        let samples = bell(6000, mean: 0, sd: 1, seed: 21).map { abs($0) * 0.2 + 0.01 }
        let trace = ParameterTrace(name: "rate", runs: [samples])
        // no prior that can be drawn: the density alone
        var d = ParameterDistribution.make(of: trace, burninFraction: 0)
        var readout = try XCTUnwrap(d.densityReadout(near: 0.1))
        XCTAssertEqual(readout.x, 0.1, accuracy: (d.high - d.low) / 200)
        let density = try XCTUnwrap(d.curve.first { $0.x == readout.x }).y
        XCTAssertEqual(readout.text, "\(ParameterDistribution.format(readout.x)): density \(ParameterDistribution.format(density, digits: 3))")
        XCTAssertFalse(readout.text.contains("prior"))
        // an exponential prior: its density at the same place, in parentheses
        d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(prior: .exponential(rate: 10, offset: 0)))
        readout = try XCTUnwrap(d.densityReadout(near: 0.1))
        let prior = 10 * exp(-10 * readout.x)
        XCTAssertTrue(readout.text.hasSuffix(" (prior \(ParameterDistribution.format(prior, digits: 3)))"), readout.text)
        XCTAssertTrue(readout.text.hasPrefix("\(ParameterDistribution.format(readout.x)): density "), readout.text)
        // by its logarithm: the value is the parameter's, the densities are those of the logarithm, and are called that
        d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(prior: .exponential(rate: 10, offset: 0)), logScale: true)
        XCTAssertTrue(d.isLog)
        readout = try XCTUnwrap(d.densityReadout(near: log10(0.1)))
        let value = pow(10, readout.x)
        let priorOfLog = 10 * exp(-10 * value) * value * log(10)
        XCTAssertTrue(readout.text.hasPrefix("\(ParameterDistribution.format(value)): density of log\u{2081}\u{2080} "), readout.text)
        XCTAssertTrue(readout.text.hasSuffix(" (prior \(ParameterDistribution.format(priorOfLog, digits: 3)))"), readout.text)
        // nothing to say where there is no curve
        XCTAssertNil(ParameterDistribution().densityReadout(near: 0))
    }

    func testTheDistributionOfAParameterIsWorkedOutByTheKindOfNumberItIs() throws {
        // a real number, of two runs that agree: a density that is a density
        let real = ParameterTrace(name: "mu", runs: [bell(4000, mean: 2, sd: 1, seed: 1), bell(4000, mean: 2, sd: 1, seed: 2)])
        var d = ParameterDistribution.make(of: real, burninFraction: 0.25)
        XCTAssertEqual(d.kind, .real, "there are negative samples")
        XCTAssertEqual(d.count, 6000, "without a quarter of each run")
        XCTAssertEqual(d.burninLengths, [1000, 1000])
        XCTAssertEqual(d.mean, 2, accuracy: 0.06)
        XCTAssertEqual(d.lower, 2 - 1.96, accuracy: 0.15)
        XCTAssertEqual(d.upper, 2 + 1.96, accuracy: 0.15)
        func area(_ curve: [(x: Double, y: Double)]) -> Double {
            return zip(curve, curve.dropFirst()).reduce(0) { $0 + ($1.1.x - $1.0.x) * ($1.0.y + $1.1.y) / 2 }
        }
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.02)
        XCTAssertEqual(d.bins.reduce(0) { $0 + ($1.upper - $1.lower) * $1.density }, 1, accuracy: 1e-9)
        let peak = try XCTUnwrap(d.curve.max { $0.y < $1.y })
        XCTAssertEqual(peak.x, 2, accuracy: 0.25)
        XCTAssertEqual(peak.y, 0.399, accuracy: 0.03, "the height of a bell of that spread")
        XCTAssertEqual(d.runCurves.count, 2)
        XCTAssertEqual(d.traces.count, 2)
        XCTAssertLessThanOrEqual(d.traces[0].count, 1200, "the samples are thinned for drawing")
        XCTAssertTrue(d.caption.hasPrefix("6000 samples of 2 runs (mu). Mean "), d.caption)
        // (a parameter without a name is said by its kind)
        var unnamed = d
        unnamed.name = ""
        XCTAssertTrue(unnamed.caption.hasPrefix("6000 samples of 2 runs (real number)."), unnamed.caption)
        try picture(of: d, named: "real")
        // one run of it
        d = ParameterDistribution.make(of: real, burninFraction: 0.25, run: 2)
        XCTAssertEqual(d.count, 3000)
        XCTAssertTrue(d.runCurves.isEmpty)

        // a positive number with most of its weight near zero: nothing of the density is below zero, and none is lost
        let rates = ParameterTrace(name: "rate", runs: [bell(6000, mean: 0, sd: 1, seed: 3).map { abs($0) * 0.2 }])
        d = ParameterDistribution.make(of: rates, burninFraction: 0)
        XCTAssertEqual(d.kind, .positive)
        XCTAssertEqual(d.low, 0)
        XCTAssertTrue(d.curve.allSatisfy { $0.x >= 0 })
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.03)
        XCTAssertGreaterThan(try XCTUnwrap(d.curve.first).y, 0.8 * (d.curve.map { $0.y }.max() ?? 0), "the density is highest at zero, not falling toward it")
        try picture(of: d, named: "positive")

        // a probability (the model says so): the picture is of 0 to 1
        let share = ParameterTrace(name: "pi[2]", runs: [bell(3000, mean: 0.9, sd: 0.05, seed: 4).map { min(max($0, 0.001), 0.999) }])
        d = ParameterDistribution.make(of: share, burninFraction: 0, hint: ParameterHint(kind: .probability))
        XCTAssertEqual(d.kind, .probability)
        XCTAssertEqual(d.low, 0)
        XCTAssertEqual(d.high, 1)
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.03)
        try picture(of: d, named: "probability")

        // a count: a bar for each value, with the share of the samples at it
        let counts = ParameterTrace(name: "num_shifts", runs: [bell(5000, mean: 3, sd: 1.2, seed: 5).map { max($0.rounded(), 0) }])
        d = ParameterDistribution.make(of: counts, burninFraction: 0)
        XCTAssertEqual(d.kind, .natural)
        XCTAssertTrue(d.curve.isEmpty && d.bins.isEmpty, "a whole number is not smoothed")
        XCTAssertEqual(d.bars.reduce(0) { $0 + $1.probability }, 1, accuracy: 1e-9)
        XCTAssertEqual(d.bars.max { $0.probability < $1.probability }?.lower, 3)
        XCTAssertTrue(d.bars.allSatisfy { $0.lower == $0.upper }, "a bar for each value")
        try picture(of: d, named: "natural")
        // of very many values, a bar for each stretch of them
        d = ParameterDistribution.make(of: ParameterTrace(name: "n", runs: [(0..<5000).map { Double($0 % 1000) - 200 }]), burninFraction: 0)
        XCTAssertEqual(d.kind, .integer)
        XCTAssertLessThanOrEqual(d.bars.count, 60)
        XCTAssertEqual(d.bars.reduce(0) { $0 + $1.probability }, 1, accuracy: 1e-9)

        // an indicator, with the prior the model gives it: the posterior probability, and the Bayes factor
        let indicator = ParameterTrace(name: "is_reversible", runs: [(0..<1000).map { $0 % 5 == 0 ? 0.0 : 1.0 }])
        d = ParameterDistribution.make(of: indicator, burninFraction: 0, hint: ParameterHint(kind: nil, priorProbability: 0.5))
        XCTAssertEqual(d.kind, .indicator)
        XCTAssertEqual(d.bars.map { $0.probability }, [0.2, 0.8])
        XCTAssertEqual(try XCTUnwrap(d.bayesFactor), 4, accuracy: 1e-9, "odds of 4 to 1 after, 1 to 1 before")
        XCTAssertTrue(d.caption.contains("Posterior probability of 1: 0.800") && d.caption.contains("Bayes factor 4 in favor of 1"), d.caption)
        try picture(of: d, named: "indicator")
        // (every sample the same way: no Bayes factor can be put on it)
        d = ParameterDistribution.make(of: ParameterTrace(name: "z", runs: [Array(repeating: 1.0, count: 50)]), burninFraction: 0, hint: ParameterHint(kind: .indicator, priorProbability: 0.5))
        XCTAssertNil(d.bayesFactor)
        XCTAssertTrue(d.isConstant)

        // a parameter the model calls a probability (or a real number) that is only ever 0 or 1: two bars all the same
        for said in [ParameterKind.probability, .real, .positive] {
            d = ParameterDistribution.make(of: ParameterTrace(name: "prob_reversible", runs: [(0..<1000).map { $0 % 4 == 0 ? 1.0 : 0.0 }]),
                                           burninFraction: 0, hint: ParameterHint(kind: said))
            XCTAssertEqual(d.kind, .indicator, "said to be a \(said.title)")
            XCTAssertEqual(d.bars.map { $0.probability }, [0.75, 0.25])
            XCTAssertNil(d.pointMass)
            XCTAssertTrue(d.curve.isEmpty)
            XCTAssertTrue(d.caption.contains("Posterior probability of 1: 0.250; of 0: 0.750"), d.caption)
        }
        try picture(of: d, named: "indicator-called-real")
        // (and a real number that is only ever whole: a bar for each value)
        d = ParameterDistribution.make(of: ParameterTrace(name: "k", runs: [(0..<600).map { Double($0 % 3) + 2 }]), burninFraction: 0, hint: ParameterHint(kind: .positive))
        XCTAssertEqual(d.kind, .natural)
        XCTAssertEqual(d.bars.count, 3)
        // (a probability that is not: a density between 0 and 1, as before)
        d = ParameterDistribution.make(of: ParameterTrace(name: "p", runs: [(0..<600).map { 0.2 + Double($0 % 7) / 20 }]), burninFraction: 0, hint: ParameterHint(kind: .probability))
        XCTAssertEqual(d.kind, .probability)

        // a rate that a reversible jump sets to zero in part of the samples: the share at zero apart, the rest as a density
        let jumping = ParameterTrace(name: "delta", runs: [bell(4000, mean: 1.5, sd: 0.3, seed: 6).enumerated().map { $0.offset % 4 == 0 ? 0.0 : abs($0.element) }])
        d = ParameterDistribution.make(of: jumping, burninFraction: 0, hint: ParameterHint(kind: .positive, priorProbability: 0.5))
        let mass = try XCTUnwrap(d.pointMass)
        XCTAssertEqual(mass.value, 0)
        XCTAssertEqual(mass.probability, 0.25, accuracy: 1e-9)
        XCTAssertEqual(area(d.curve), 0.75, accuracy: 0.03, "the density is of the samples that are not at zero")
        XCTAssertEqual(try XCTUnwrap(d.bayesFactor), 1.0 / 3.0, accuracy: 1e-9)
        XCTAssertTrue(d.caption.contains("25.0% of the samples are exactly 0") && d.caption.contains("Bayes factor 3 against 0"), d.caption)
        try picture(of: d, named: "jump")

        // nothing yet, and a parameter that never changed
        XCTAssertEqual(ParameterDistribution.make(of: ParameterTrace(name: "x", runs: [[]]), burninFraction: 0).caption, "No samples yet.")
        d = ParameterDistribution.make(of: ParameterTrace(name: "x", runs: [Array(repeating: 2.5, count: 40)]), burninFraction: 0)
        XCTAssertTrue(d.isConstant)
        XCTAssertTrue(d.caption.contains("did not change"), d.caption)
        try picture(of: d, named: "constant")

        // round numbers for the marks of an axis
        XCTAssertEqual(ParameterDistributionView.ticks(from: 0, to: 1, wanted: 5), [0, 0.2, 0.4, 0.6, 0.8, 1.0].map { ($0 * 10).rounded() / 10 })
        XCTAssertEqual(ParameterDistributionView.ticks(from: -3.2, to: 7.9, wanted: 6), [-2, 0, 2, 4, 6])
    }

    /// Double-clicking a line of the Number Set Summary opens the distribution of its parameter,
    /// which follows the samples; the model says what kind of number the parameter is.
    func testALineOfTheSummaryOpensTheDistributionOfItsParameter() throws {
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model, chain, numbers, summary]
        try connect(model, to: chain, .purple)
        try connect(chain, to: numbers, .parameterSamples)
        try connect(numbers, to: summary, .numberSummary)
        let read = model.readRev("""
        is_reversible ~ dnBernoulli(0.5)
        moves.append( mvRandomIntegerWalk(is_reversible, weight=1.0) )
        alpha ~ dnExponential(1.0)
        moves.append( mvScale(alpha, weight=1.0) )
        pi ~ dnDirichlet(v(1,1,1,1))
        moves.append( mvBetaSimplex(pi, weight=1.0) )
        """)
        XCTAssertTrue(read.problems.isEmpty, read.notesText)
        XCTAssertEqual(summary.hint(for: "alpha").kind, .positive)
        XCTAssertEqual(summary.hint(for: "pi[3]").kind, .probability, "an element of a simplex")
        XCTAssertEqual(summary.hint(for: "is_reversible").kind, .indicator)
        XCTAssertEqual(summary.hint(for: "is_reversible").priorProbability, 0.5)
        XCTAssertNil(summary.hint(for: "Posterior").kind, "not a variable of the model: the samples say what it is")

        numbers.burninFraction = 0
        numbers.traces = [ParameterTrace(name: "Posterior", runs: [bell(400, mean: -100, sd: 3, seed: 7)]),
                          ParameterTrace(name: "alpha", runs: [bell(400, mean: 2, sd: 0.2, seed: 8)]),
                          ParameterTrace(name: "is_reversible", runs: [(0..<400).map { $0 % 4 == 0 ? 0.0 : 1.0 }])]
        let window = NumberSetSummaryWindowController(tool: summary)
        window.showWindow(nil)
        defer { window.close() }
        XCTAssertNotNil(window.table.doubleAction)
        let opened = try XCTUnwrap(window.showDistribution(ofRow: 2))
        defer { window.distributionWindows.values.forEach { $0.close() } }
        XCTAssertEqual(opened.window?.title, "is_reversible: distribution")
        XCTAssertEqual(opened.picture.distribution.kind, .indicator)
        XCTAssertEqual(opened.picture.distribution.bars.map { $0.probability }, [0.25, 0.75])
        XCTAssertEqual(try XCTUnwrap(opened.picture.distribution.bayesFactor), 3, accuracy: 1e-9)
        XCTAssertTrue(window.showDistribution(ofRow: 2) === opened, "the window that is open is brought forward, not another made")
        let alpha = try XCTUnwrap(window.showDistribution(ofRow: 1))
        XCTAssertEqual(alpha.picture.distribution.kind, .positive)
        XCTAssertEqual(alpha.picture.distribution.count, 400)
        XCTAssertGreaterThan(alpha.pictureAsPDF.count, 1000)

        // the chain samples more: the picture follows, in the background
        let done = alpha.refresher.timesDone
        numbers.traces = [ParameterTrace(name: "Posterior", runs: [bell(900, mean: -100, sd: 3, seed: 7)]),
                          ParameterTrace(name: "alpha", runs: [bell(900, mean: 2, sd: 0.2, seed: 8)]),
                          ParameterTrace(name: "is_reversible", runs: [(0..<900).map { $0 % 3 == 0 ? 0.0 : 1.0 }])]
        let deadline = Date().addingTimeInterval(6)
        while (alpha.refresher.timesDone == done || opened.picture.distribution.count != 900) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(alpha.picture.distribution.count, 900)
        XCTAssertEqual(opened.picture.distribution.bars.last?.probability ?? 0, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertTrue(alpha.window?.contentView?.subviews.isEmpty == false)
    }

    // MARK: - More pictures: the prior, the diagnostics, two parameters, several parameters

    func picture(of view: NSView, named name: String) throws {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("distribution-\(name).png"))
    }

    func testThePriorIsDrawnWithThePosterior() throws {
        // the usual priors are densities: each has an area of one
        func area(_ prior: PriorDensity, from low: Double, to high: Double) -> Double {
            let steps = 20000, width = (high - low) / Double(steps)
            return (0..<steps).reduce(0) { $0 + prior.density(at: low + (Double($1) + 0.5) * width) * width }
        }
        XCTAssertEqual(area(.exponential(rate: 2, offset: 0), from: 0, to: 20), 1, accuracy: 1e-3)
        XCTAssertEqual(area(.uniform(lower: -1, upper: 3), from: -2, to: 4), 1, accuracy: 1e-3)
        XCTAssertEqual(area(.gamma(shape: 2.5, rate: 1.5), from: 0, to: 40), 1, accuracy: 1e-3)
        XCTAssertEqual(area(.lognormal(mean: 0.2, sd: 0.5), from: 0, to: 60), 1, accuracy: 1e-3)
        XCTAssertEqual(area(.normal(mean: 1, sd: 2), from: -20, to: 22), 1, accuracy: 1e-3)
        XCTAssertEqual(area(.beta(alpha: 2, beta: 5), from: 0, to: 1), 1, accuracy: 1e-3)
        XCTAssertEqual(PriorDensity.exponential(rate: 2, offset: 0).density(at: 0.5), 2 * exp(-1), accuracy: 1e-12)
        XCTAssertEqual(PriorDensity.beta(alpha: 1, beta: 3).density(at: 0.5), 3 * 0.25, accuracy: 1e-9, "Beta(1, 3) is 3(1-x)^2")

        // the model says what the prior of each parameter is
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model, chain, numbers, summary]
        try connect(model, to: chain, .purple)
        try connect(chain, to: numbers, .parameterSamples)
        try connect(numbers, to: summary, .numberSummary)
        let read = model.readRev("""
        alpha ~ dnExponential(2.0)
        moves.append( mvScale(alpha, weight=1.0) )
        beta ~ dnUniform(0, 10)
        moves.append( mvSlide(beta, weight=1.0) )
        kappa ~ dnGamma(2.0, 0.5)
        moves.append( mvScale(kappa, weight=1.0) )
        mu ~ dnNormal(1.0, 3.0)
        moves.append( mvSlide(mu, weight=1.0) )
        rate ~ dnLognormal(0.0, 1.5)
        moves.append( mvScale(rate, weight=1.0) )
        p ~ dnBeta(2, 3)
        moves.append( mvBetaProbability(p, weight=1.0) )
        pi ~ dnDirichlet(v(1,2,3,4))
        moves.append( mvBetaSimplex(pi, weight=1.0) )
        nu ~ dnExponential(alpha)
        moves.append( mvScale(nu, weight=1.0) )
        """)
        XCTAssertTrue(read.problems.isEmpty, read.notesText)
        XCTAssertEqual(summary.hint(for: "alpha").prior, .exponential(rate: 2, offset: 0))
        XCTAssertEqual(summary.hint(for: "beta").prior, .uniform(lower: 0, upper: 10))
        XCTAssertEqual(summary.hint(for: "kappa").prior, .gamma(shape: 2, rate: 0.5))
        XCTAssertEqual(summary.hint(for: "mu").prior, .normal(mean: 1, sd: 3))
        XCTAssertEqual(summary.hint(for: "rate").prior, .lognormal(mean: 0, sd: 1.5))
        XCTAssertEqual(summary.hint(for: "p").prior, .beta(alpha: 2, beta: 3))
        XCTAssertEqual(summary.hint(for: "pi[2]").prior, .beta(alpha: 2, beta: 8), "one element of a Dirichlet: its own concentration against the others")
        XCTAssertNil(summary.hint(for: "nu").prior, "its prior depends on another variable: there is no one curve to draw")
        XCTAssertNil(summary.hint(for: "Posterior").prior)

        // drawn on the grid of the posterior, as a density
        let samples = ParameterTrace(name: "alpha", runs: [bell(4000, mean: 0, sd: 1, seed: 11).map { 0.05 + abs($0) * 0.1 }])
        var d = ParameterDistribution.make(of: samples, burninFraction: 0, hint: summary.hint(for: "alpha"))
        XCTAssertEqual(d.priorCurve.count, d.curve.count)
        XCTAssertEqual(d.priorTitle, "Exponential(2)")
        let first = try XCTUnwrap(d.priorCurve.first)
        XCTAssertEqual(first.y, 2 * exp(-2 * first.x), accuracy: 1e-9)
        XCTAssertTrue(d.caption.contains("Prior: Exponential(2) (dashed)"), d.caption)
        XCTAssertTrue(d.tableText.hasPrefix("alpha\tdensity\tprior density\n"), String(d.tableText.prefix(80)))
        try picture(of: d, named: "prior")

        // by its logarithm: the densities are of the logarithm, and still densities
        let wide = ParameterTrace(name: "rate", runs: [bell(5000, mean: 0, sd: 1.5, seed: 12).map { exp($0) }])
        d = ParameterDistribution.make(of: wide, burninFraction: 0, hint: summary.hint(for: "rate"), logScale: true)
        XCTAssertTrue(d.isLog)
        func area(_ curve: [(x: Double, y: Double)]) -> Double {
            return zip(curve, curve.dropFirst()).reduce(0) { $0 + ($1.1.x - $1.0.x) * ($1.0.y + $1.1.y) / 2 }
        }
        XCTAssertEqual(area(d.curve), 1, accuracy: 0.03)
        XCTAssertEqual(area(d.priorCurve), 1, accuracy: 0.06, "the prior and the posterior agree here: both are of the logarithm")
        XCTAssertEqual(try XCTUnwrap(d.curve.max { $0.y < $1.y }).x, 0, accuracy: 0.25, "the logarithm of the samples is centered on 0")
        XCTAssertEqual(d.position(100), 2)
        XCTAssertTrue(d.caption.contains("Drawn by its logarithm"), d.caption)
        try picture(of: d, named: "log")
        // (a parameter with samples at zero is not drawn by its logarithm)
        XCTAssertFalse(ParameterDistribution.make(of: ParameterTrace(name: "x", runs: [[0, 1, 2, 3.5, 0.5, 2.5, 1.5, 4.5]]), burninFraction: 0, logScale: true).isLog)
    }

    func testHowFarThePosteriorIsFromThePrior() throws {
        func divergence(_ values: [Double], _ prior: PriorDensity, independent: Double? = nil) -> PriorDivergence? {
            return PriorDivergence.estimate(values: values, hint: ParameterHint(kind: nil, priorProbability: nil, prior: prior),
                                            effectiveSampleSize: independent ?? Double(values.count))
        }
        // the logarithms of the densities are those of the densities
        let priors: [(PriorDensity, Double)] = [(.exponential(rate: 2, offset: 0), 0.7), (.uniform(lower: -1, upper: 3), 0.2), (.gamma(shape: 2.5, rate: 1.5), 1.1),
                                                (.lognormal(mean: 0.2, sd: 0.5), 1.4), (.normal(mean: 1, sd: 2), -0.6), (.beta(alpha: 2, beta: 5), 0.3)]
        for (prior, x) in priors {
            XCTAssertEqual(prior.logDensity(at: x), log(prior.density(at: x)), accuracy: 1e-9, prior.title)
        }
        XCTAssertEqual(PriorDensity.normal(mean: 0, sd: 1).logDensity(at: 60), -1800 - 0.5 * log(2 * Double.pi), accuracy: 1e-9, "where the density itself is written as zero")
        XCTAssertEqual(PriorDensity.exponential(rate: 1, offset: 0).logDensity(at: -1), -.infinity)
        XCTAssertEqual(PriorDivergence.digamma(1), -0.5772156649015329, accuracy: 1e-9)
        XCTAssertEqual(PriorDivergence.digamma(2.5), 0.7031566406452432, accuracy: 1e-9)
        XCTAssertEqual(PriorDivergence.digamma(40), 3.6763273740348428, accuracy: 1e-9)

        // a bell against a wider bell: the divergence is known
        let narrow = bell(20000, mean: 1, sd: 0.5, seed: 71)
        let known: Double = log(4.0) + (0.25 + 1) / 8 - 0.5
        let bellDivergence = try XCTUnwrap(divergence(narrow, .normal(mean: 0, sd: 2)))
        XCTAssertEqual(bellDivergence.value, known, accuracy: 0.04)
        let range = try XCTUnwrap(bellDivergence.range)
        XCTAssertTrue(range.lower < known && known < range.upper, "\(range) should hold \(known)")
        XCTAssertLessThan(range.upper - range.lower, 0.1)
        // (samples that are worth fewer independent ones: the same divergence, known less well)
        let fewer = try XCTUnwrap(divergence(narrow, .normal(mean: 0, sd: 2), independent: 200))
        XCTAssertEqual(fewer.value, bellDivergence.value)
        XCTAssertEqual(fewer.error, bellDivergence.error * 10, accuracy: 1e-9)
        XCTAssertTrue(bellDivergence.text.hasSuffix(")") && bellDivergence.text.contains(" nats ("), bellDivergence.text)

        // a posterior that is the prior: nothing was learned
        let same = try XCTUnwrap(divergence(bell(20000, mean: 0, sd: 1, seed: 72), .normal(mean: 0, sd: 1)))
        XCTAssertLessThan(same.value, 0.03)

        // against the edge of what the parameter can be: rates that are crowded at zero
        let a = bell(20000, mean: 0, sd: 1, seed: 73), b = bell(20000, mean: 0, sd: 1, seed: 74)
        let rates = zip(a, b).map { ($0 * $0 + $1 * $1) / 2 / 5 }          // exponential, with rate 5
        let crowded = try XCTUnwrap(divergence(rates, .exponential(rate: 1, offset: 0)))
        XCTAssertEqual(crowded.value, log(5.0) + 0.2 - 1, accuracy: 0.04)

        // against a flat prior: the logarithm of its width, less the entropy of the posterior
        let flat = try XCTUnwrap(divergence(bell(20000, mean: 5, sd: 0.5, seed: 75), .uniform(lower: 0, upper: 10)))
        XCTAssertEqual(flat.value, log(10.0) - 0.5 * log(2 * Double.pi * M_E * 0.25), accuracy: 0.04)

        // a chain that stays where it is when a move is refused repeats its samples
        let repeated = bell(5000, mean: 1, sd: 0.5, seed: 76).flatMap { [$0, $0, $0, $0] }
        XCTAssertEqual(try XCTUnwrap(divergence(repeated, .normal(mean: 0, sd: 2))).value, known, accuracy: 0.05)
        // (and may stay for long: where a stretch of the samples is all one value, the spacing is taken further out)
        let stuck = Array(repeating: 1.0, count: 300) + bell(20000, mean: 1, sd: 0.5, seed: 80)
        XCTAssertEqual(try XCTUnwrap(divergence(stuck, .normal(mean: 0, sd: 2))).value, known, accuracy: 0.08)

        // what cannot be said
        XCTAssertNil(divergence(narrow + [-3], .exponential(rate: 1, offset: 0)), "a sample where the prior has nothing")
        XCTAssertNil(divergence(Array(repeating: 2.0, count: 500), .normal(mean: 0, sd: 2)), "a parameter that did not change")
        XCTAssertNil(divergence(Array(narrow.prefix(20)), .normal(mean: 0, sd: 2)), "too few samples")
        XCTAssertNil(PriorDivergence.estimate(values: narrow, hint: ParameterHint(), effectiveSampleSize: 20000), "no prior")

        // an indicator: from the share of the samples that are 1
        let indicator = ParameterHint(kind: .indicator, priorProbability: 0.5, prior: nil)
        let flags = (0..<1000).map { $0 % 5 == 0 ? 0.0 : 1.0 }
        let model = try XCTUnwrap(PriorDivergence.estimate(values: flags, hint: indicator, effectiveSampleSize: 1000))
        XCTAssertEqual(model.value, 0.8 * log(1.6) + 0.2 * log(0.4), accuracy: 1e-9)
        XCTAssertEqual(model.error, 1.96 * log(4.0) * (0.16 / 1000).squareRoot(), accuracy: 1e-9)
        let always = try XCTUnwrap(PriorDivergence.estimate(values: Array(repeating: 1.0, count: 300), hint: indicator, effectiveSampleSize: 300))
        XCTAssertEqual(always.value, log(2.0), accuracy: 1e-9)
        XCTAssertNil(always.range)
        XCTAssertEqual(always.text, "0.693 nats")

        // in the picture of the parameter, and in the table of the summary
        let d = ParameterDistribution.make(of: ParameterTrace(name: "mu", runs: [narrow]), burninFraction: 0,
                                           hint: ParameterHint(kind: .real, priorProbability: nil, prior: .normal(mean: 0, sd: 2)))
        XCTAssertEqual(try XCTUnwrap(d.divergence).value, bellDivergence.value, accuracy: 1e-9)
        XCTAssertTrue(d.caption.contains("Divergence from the prior (Kullback-Leibler): "), d.caption)
        XCTAssertNil(ParameterDistribution.make(of: ParameterTrace(name: "mu", runs: [narrow]), burninFraction: 0).divergence)

        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.traces = [ParameterTrace(name: "Posterior", runs: [bell(2000, mean: -100, sd: 3, seed: 77)]),
                          ParameterTrace(name: "mu", runs: [Array(narrow.prefix(2000))]),
                          ParameterTrace(name: "nu", runs: [bell(2000, mean: 0, sd: 1, seed: 78).map { abs($0) }])]
        XCTAssertFalse(summary.columns.contains { $0.id == "kl" }, "without a model there are no priors to be far from")
        let modelTool = Model(frameOnCanvas: frame, analysis: analysis)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        analysis.tools += [modelTool, chain]
        try connect(modelTool, to: chain, .purple)
        try connect(chain, to: numbers, .parameterSamples)
        let read = modelTool.readRev("""
        mu ~ dnNormal(0.0, 2.0)
        moves.append( mvSlide(mu, weight=1.0) )
        nu ~ dnExponential(mu)
        moves.append( mvScale(nu, weight=1.0) )
        """)
        XCTAssertTrue(read.problems.isEmpty, read.notesText)
        let column = try XCTUnwrap(summary.columns.first { $0.id == "kl" })
        XCTAssertEqual(column.title, "KL from prior")
        let rows = summary.rows
        XCTAssertEqual(rows.map { $0.name }, ["Posterior", "mu", "nu"])
        XCTAssertEqual(try XCTUnwrap(rows[1].divergence).value, known, accuracy: 0.1)
        XCTAssertEqual(column.value(rows[1]), summary.format(try XCTUnwrap(rows[1].divergence).value))
        XCTAssertNil(rows[0].divergence, "not a variable of the model")
        XCTAssertNil(rows[2].divergence, "its prior depends on another variable")
        XCTAssertEqual(column.value(rows[2]), "–")
        XCTAssertTrue(summary.tableText.hasPrefix("Parameter\tMean\tStd. dev.\tMedian\t95% HPD lower\t95% HPD upper\tESS\tKL from prior\n"), String(summary.tableText.prefix(120)))
        // with the burn-in left out, it is of the samples that are left
        numbers.traces = [ParameterTrace(name: "mu", runs: [bell(2000, mean: -6, sd: 0.1, seed: 79) + Array(narrow.prefix(2000))])]
        numbers.burninFraction = 0.5
        XCTAssertEqual(try XCTUnwrap(summary.rows[0].divergence).value, known, accuracy: 0.1)
    }

    /// The length of a tree is the sum of its branch lengths; when each of them is exponential
    /// with one rate, the prior of the length is Gamma, with as many as there are branches.
    func testThePriorOfTheLengthOfATree() throws {
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let matrix = DataMatrix(name: "primates")
        matrix.numTaxa = 5
        data.alignedDataMatrices = [matrix]
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [data, model, chain, numbers, summary]
        try connect(data, to: model, .alignedData)
        try connect(model, to: chain, .purple)
        try connect(chain, to: numbers, .parameterSamples)
        try connect(numbers, to: summary, .numberSummary)
        XCTAssertEqual(model.dataMatrices.count, 1)
        func read(_ text: String) {
            let result = model.readRev(text)
            XCTAssertTrue(result.problems.isEmpty, result.notesText)
        }
        // the branch lengths drawn in a loop, as many as the alignment gives an unrooted tree
        read("""
        data <- readDiscreteCharacterData("primates.nex")
        n_species <- data.ntaxa()
        n_branches <- 2 * n_species - 3
        for (i in 1:n_branches) {
          br_lens[i] ~ dnExponential(10.0)
          moves.append( mvScale(br_lens[i]) )
        }
        TL := sum(br_lens)
        """)
        XCTAssertEqual(summary.hint(for: "TL").prior, .gamma(shape: 7, rate: 10))
        XCTAssertEqual(summary.hint(for: "br_lens[3]").prior, .exponential(rate: 10, offset: 0))
        // a loop of a plain number of turns
        read("""
        for (i in 1:12) {
          bl[i] ~ dnExponential(2.5)
        }
        TL := sum(bl)
        """)
        XCTAssertEqual(summary.hint(for: "TL").prior, .gamma(shape: 12, rate: 2.5))
        // as many as were sampled, when they were
        numbers.traces = (1...9).map { ParameterTrace(name: "bl[\($0)]", runs: [[0.1, 0.2]]) } + [ParameterTrace(name: "TL", runs: [[1, 2]])]
        XCTAssertEqual(summary.hint(for: "TL").prior, .gamma(shape: 9, rate: 2.5))
        numbers.traces = []
        // not when the rate has a prior of its own, or the lengths are not exponential
        read("""
        lambda ~ dnExponential(1)
        for (i in 1:12) {
          bl[i] ~ dnExponential(lambda)
        }
        TL := sum(bl)
        """)
        XCTAssertNil(summary.hint(for: "TL").prior)
        read("""
        for (i in 1:12) {
          bl[i] ~ dnGamma(2, 4)
        }
        TL := sum(bl)
        """)
        XCTAssertNil(summary.hint(for: "TL").prior)

        // a tree drawn with its branch lengths: rooted, one branch more
        read("""
        data <- readDiscreteCharacterData("primates.nex")
        taxa <- data.taxa()
        tree ~ dnUniformTopologyBranchLength( branchLengthDistribution=dnExp(10.0), taxa, rooted=TRUE )
        psi ~ dnUniformTopologyBranchLength( taxa, branchLengthDistribution=dnExponential(lambda=4) )
        TL := tree.treeLength()
        TL2 := psi.treeLength()
        """)
        XCTAssertEqual(summary.hint(for: "TL").prior, .gamma(shape: 8, rate: 10))
        XCTAssertEqual(summary.hint(for: "TL2").prior, .gamma(shape: 7, rate: 4))
        read("""
        data <- readDiscreteCharacterData("primates.nex")
        taxa <- data.taxa()
        lambda ~ dnExponential(1)
        psi ~ dnUniformTopologyBranchLength( taxa, branchLengthDistribution=dnExponential(lambda) )
        TL := psi.treeLength()
        """)
        XCTAssertNil(summary.hint(for: "TL").prior, "the rate has a prior of its own")
        read("""
        data <- readDiscreteCharacterData("primates.nex")
        taxa <- data.taxa()
        psi ~ dnUniformTopologyBranchLength( taxa, branchLengthDistribution=dnGamma(2, 4) )
        TL := psi.treeLength()
        """)
        XCTAssertNil(summary.hint(for: "TL").prior)

        // in the table: samples from the prior itself are no distance from it
        read("""
        for (i in 1:4) {
          bl[i] ~ dnExponential(1.0)
        }
        TL := sum(bl)
        """)
        var state: UInt64 = 77
        func uniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        let lengths = (0..<4000).map { _ in (0..<4).reduce(0.0) { sum, _ in sum - log(uniform()) } }
        numbers.traces = [ParameterTrace(name: "TL", runs: [lengths])]
        XCTAssertEqual(summary.hint(for: "TL").prior, .gamma(shape: 4, rate: 1))
        let divergence = try XCTUnwrap(summary.rows.first?.divergence)
        XCTAssertLessThan(abs(divergence.value), 0.05, divergence.text)
    }

    func testThePriorsOfWhatIsWorkedOutFromARateMatrixThatIsReversibleOrNot() throws {
        let model = Model(frameOnCanvas: frame, analysis: analysis)
        let chain = MCMC(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [model, chain, numbers, summary]
        try connect(model, to: chain, .purple)
        try connect(chain, to: numbers, .parameterSamples)
        try connect(numbers, to: summary, .numberSummary)
        func read(_ text: String) {
            let result = model.readRev(text)
            XCTAssertTrue(result.problems.isEmpty, result.notesText)
        }
        let rest = """
        prob_reversible := ifelse( Q.isReversible(), 1.0, 0.0 )
        prob_not := ifelse( Q.isReversible(), 0.0, 1.0 )
        ln_prior_odds := Q.lnPriorOdds()
        pi := Q.getPi()
        q_rates := Q.getRates()
        """
        // the prior odds are settled as the chain burns in: they are in the samples
        read("""
        Q ~ dnNucleotideRateMatrixMixture( alpha=v(1,2,3,4) )
        moves.append( mvMPQRateMatrix( Q, weight=50, tune=TRUE, tuneModelPrior=TRUE ) )
        \(rest)
        """)
        XCTAssertEqual(summary.hint(for: "pi[1]").prior, .beta(alpha: 1, beta: 9), "the frequencies are Dirichlet in both models")
        XCTAssertEqual(summary.hint(for: "pi[4]").prior, .beta(alpha: 4, beta: 6))
        XCTAssertNil(summary.hint(for: "q_rates[3]").prior, "the rates have no prior that can be written down")
        XCTAssertNil(summary.hint(for: "prob_reversible").priorProbability, "not known before there are samples: a move settles the odds")
        let flags = (0..<1000).map { $0 % 2 == 0 ? 1.0 : 0.0 }
        numbers.traces = [ParameterTrace(name: "prob_reversible", runs: [flags]),
                          ParameterTrace(name: "prob_not", runs: [flags.map { 1 - $0 }]),
                          ParameterTrace(name: "ln_prior_odds", runs: [Array(repeating: -5.396, count: 1000)]),
                          ParameterTrace(name: "pi[1]", runs: [bell(1000, mean: 0.37, sd: 0.01, seed: 91)])]
        let prior: Double = 1 / (1 + exp(5.396))
        let hint = summary.hint(for: "prob_reversible")
        XCTAssertEqual(hint.kind, .indicator)
        XCTAssertEqual(try XCTUnwrap(hint.priorProbability), prior, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(summary.hint(for: "prob_not").priorProbability), 1 - prior, accuracy: 1e-12)
        // in the table: how far each is from its prior
        let rows = summary.rows
        XCTAssertEqual(rows.map { $0.name }, ["prob_reversible", "prob_not", "ln_prior_odds", "pi[1]"])
        let expected: Double = 0.5 * log(0.5 / prior) + 0.5 * log(0.5 / (1 - prior))
        XCTAssertEqual(try XCTUnwrap(rows[0].divergence).value, expected, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(rows[1].divergence).value, expected, accuracy: 1e-9)
        XCTAssertNil(rows[2].divergence)
        XCTAssertGreaterThan(try XCTUnwrap(rows[3].divergence).value, 1)
        // in the picture: the Bayes factor, with the odds the chain ran with
        let d = ParameterDistribution.make(of: numbers.traces[0], burninFraction: 0, hint: hint)
        XCTAssertEqual(try XCTUnwrap(d.bayesFactor), exp(5.396), accuracy: 1e-6)
        XCTAssertTrue(d.caption.contains("Prior probability of 1: 0.005."), d.caption)
        try picture(of: d, named: "reversible")
        // a window that was opened before there were samples takes the prior up when they come
        numbers.traces = []
        let opened = ParameterDistributionWindowController(tool: summary, parameter: "prob_reversible", run: nil)
        _ = opened.window
        XCTAssertNil(opened.hint.priorProbability)
        numbers.traces = [ParameterTrace(name: "prob_reversible", runs: [flags]), ParameterTrace(name: "ln_prior_odds", runs: [Array(repeating: -5.396, count: 1000)])]
        opened.reload()
        XCTAssertEqual(try XCTUnwrap(opened.hint.priorProbability), prior, accuracy: 1e-12)
        opened.close()

        // odds that no move changes are as the model is written
        numbers.traces = []
        read("""
        Q ~ dnNucleotideRateMatrixMixture( alpha=v(1,1,1,1), lnPriorOdds=2.0 )
        moves.append( mvMPQRateMatrix( Q, weight=50, tune=TRUE ) )
        \(rest)
        """)
        XCTAssertEqual(try XCTUnwrap(summary.hint(for: "prob_reversible").priorProbability), 1 / (1 + exp(-2.0)), accuracy: 1e-12)
        XCTAssertEqual(summary.hint(for: "pi[2]").prior, .beta(alpha: 1, beta: 3))
        read("""
        Q ~ dnNucleotideRateMatrixMixture( alpha=v(1,1,1,1) )
        moves.append( mvMPQRateMatrix( Q, weight=50, tune=TRUE ) )
        \(rest)
        """)
        XCTAssertEqual(try XCTUnwrap(summary.hint(for: "prob_reversible").priorProbability), 0.5, accuracy: 1e-12, "even odds, if none are given")
    }

    func testTheDiagnosticsOfARun() throws {
        // samples that follow one another closely: each is nine tenths of the one before, and a little more
        var walk: [Double] = [0]
        let steps = bell(6000, mean: 0, sd: 1, seed: 21)
        for step in steps.dropFirst() { walk.append(0.9 * (walk.last ?? 0) + step) }
        let independent = bell(6000, mean: 0, sd: 1, seed: 22)
        let d = ParameterDistribution.make(of: ParameterTrace(name: "x", runs: [walk, independent]), burninFraction: 0)
        XCTAssertEqual(d.autocorrelation.count, 2)
        XCTAssertEqual(d.autocorrelation[0][0], 1, accuracy: 1e-9)
        XCTAssertEqual(d.autocorrelation[0][1], 0.9, accuracy: 0.03)
        XCTAssertEqual(d.autocorrelation[0][5], pow(0.9, 5), accuracy: 0.08)
        XCTAssertEqual(d.autocorrelation[1][1], 0, accuracy: 0.05, "independent samples are not tied to the ones before")
        XCTAssertEqual(d.autocorrelation[0].count, 101)
        // the mean so far, and the range of 95% of the samples so far
        XCTAssertEqual(d.running.count, 2)
        let last = try XCTUnwrap(d.running[1].last)
        XCTAssertEqual(last.index, 6000)
        XCTAssertEqual(last.mean, independent.reduce(0, +) / 6000, accuracy: 1e-9)
        XCTAssertEqual(last.lower, -1.96, accuracy: 0.12)
        XCTAssertEqual(last.upper, 1.96, accuracy: 0.12)
        XCTAssertEqual(d.running[1].count, 60)
        XCTAssertLessThan(d.effectiveSampleSize, 8000, "the run that crawls is worth far fewer samples than it has")

        let view = ParameterDistributionView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        view.distribution = d
        view.mode = .autocorrelation
        try picture(of: view, named: "autocorrelation")
        view.mode = .running
        try picture(of: view, named: "running")

        // an indicator: how sure the share of ones is, given how few independent samples there may be
        let sticky: [Double] = (0..<4000).map { (index: Int) -> Double in (index / 200) % 2 == 0 ? 1.0 : 0.0 }       // long stretches of one value
        let loose: [Double] = (0..<4000).map { (index: Int) -> Double in index % 2 == 0 ? 1.0 : 0.0 }
        let slow = ParameterDistribution.make(of: ParameterTrace(name: "z", runs: [sticky]), burninFraction: 0)
        let quick = ParameterDistribution.make(of: ParameterTrace(name: "z", runs: [loose]), burninFraction: 0)
        let wide = try XCTUnwrap(slow.probabilityInterval), narrow = try XCTUnwrap(quick.probabilityInterval)
        XCTAssertGreaterThan(wide.upper - wide.lower, 3 * (narrow.upper - narrow.lower), "samples that stick say less")
        XCTAssertTrue(slow.caption.contains("effective sample size"), slow.caption)
        view.distribution = slow
        try picture(of: view, named: "running-indicator")
    }

    /// Tools are copied from one analysis and pasted into another with everything they hold:
    /// their settings and their results. The arrows among the copied tools come with them, and
    /// the arrows to tools that were not copied do not.
    func testToolsAreCopiedAndPastedWithWhatTheyHold() throws {
        func run(_ rows: [(String, String)]) -> String {
            return "Iteration\tA\tB\n" + rows.enumerated().map { "\(($0.offset + 1) * 10)\t\($0.element.0)\t\($0.element.1)\n" }.joined()
        }
        let x = ("AC", "AC"), y = ("AC-", "-AC"), z = ("AC--", "--AC")
        let data = ReadData(frameOnCanvas: frame, analysis: analysis)
        let matrix = DataMatrix(name: "word")
        matrix.stateNames = ["a", "m", "t"]
        data.unalignedDataMatrices = [matrix]
        let set = AlignmentSet(frameOnCanvas: NSRect(x: 100, y: 100, width: 50, height: 50), analysis: analysis)
        let compare = CompareAlignments(frameOnCanvas: NSRect(x: 200, y: 100, width: 50, height: 50), analysis: analysis)
        let mds = MDSTool(frameOnCanvas: NSRect(x: 300, y: 100, width: 50, height: 50), analysis: analysis)
        analysis.tools = [data, set, compare, mds]
        // (the data are upstream of the samples: here by an arrow of the test's own)
        analysis.arrows.append(Connection(to: set, from: data, type: .alignedData, checked: true))
        try connect(set, to: compare, .alignmentSummary)
        try connect(compare, to: mds, .alignmentDistances)
        set.burninFraction = 0
        set.take(alignments: [SampledAlignments(name: "word[1]", label: "", runs: [run([x, y, z, x]), run([z, z, y, x])])])
        XCTAssertEqual(set.alignments.first?.stateNames, ["a", "m", "t"])
        compare.isShare = true
        let counts = compare.compare().counts
        XCTAssertEqual(counts.count, 8)

        // the three tools of the results, without the data
        let copy = try XCTUnwrap(ToolClipboard.archive([mds, set, compare], of: analysis))
        XCTAssertNil(ToolClipboard.archive([], of: analysis))
        let other = Analysis(name: "another")
        let pasted = ToolClipboard.paste(copy, into: other) { box in
            XCTAssertEqual(box, NSRect(x: 100, y: 100, width: 250, height: 50))
            return NSPoint(x: 10, y: -20)
        }
        XCTAssertEqual(pasted.count, 3)
        XCTAssertEqual(other.tools.count, 3)
        XCTAssertEqual(analysis.tools.count, 4, "the analysis copied from is as it was")
        XCTAssertEqual(analysis.arrows.count, 3)
        let pastedSet = try XCTUnwrap(pasted[0] as? AlignmentSet)
        let pastedCompare = try XCTUnwrap(pasted[1] as? CompareAlignments)
        let pastedMDS = try XCTUnwrap(pasted[2] as? MDSTool)
        XCTAssertFalse(pastedSet === set)
        for tool in pasted { XCTAssertTrue(tool.analysis === other) }
        XCTAssertEqual(pasted.map { $0.frameOnCanvas.origin }, [NSPoint(x: 110, y: 80), NSPoint(x: 210, y: 80), NSPoint(x: 310, y: 80)])
        // the arrows among them
        XCTAssertEqual(other.arrows.count, 2)
        XCTAssertTrue(other.arrows.contains { $0.from === pastedSet && $0.to === pastedCompare && $0.type == .alignmentSummary })
        XCTAssertTrue(other.arrows.contains { $0.from === pastedCompare && $0.to === pastedMDS && $0.type == .alignmentDistances })
        XCTAssertFalse(pastedSet.inlets.contains { $0.isConnected }, "the arrow from a tool that was not copied is not there")
        XCTAssertEqual(pastedSet.outlets.filter { $0.type == .alignmentSummary }.map { $0.isConnected }.sorted { $0 && !$1 }, [true, false])
        XCTAssertEqual(pastedCompare.connectionProblems, [])
        XCTAssertEqual(pastedMDS.connectionProblems, [])
        // what they hold
        XCTAssertEqual(pastedSet.alignments.map { $0.runs }, set.alignments.map { $0.runs })
        XCTAssertEqual(pastedSet.burninFraction, 0)
        XCTAssertTrue(pastedCompare.isShare)
        XCTAssertEqual(pastedCompare.compare().counts, counts)
        XCTAssertNotNil(pastedMDS.plot())
        // the names of the states come with the samples, though the data are not upstream now
        pastedSet.refreshStateNames()
        XCTAssertEqual(pastedSet.alignments.first?.stateNames, ["a", "m", "t"])

        // one tool, pasted into the analysis it is in: a second one, with no arrows
        let single = try XCTUnwrap(ToolClipboard.archive([set], of: analysis))
        let second = try XCTUnwrap(ToolClipboard.paste(single, into: analysis).first as? AlignmentSet)
        XCTAssertEqual(analysis.tools.count, 5)
        XCTAssertEqual(analysis.arrows.count, 3)
        XCTAssertEqual(second.outlets.filter { $0.type == .alignmentSummary }.map { $0.isConnected }, [false])
        XCTAssertEqual(set.outlets.filter { $0.type == .alignmentSummary }.map { $0.isConnected }.sorted { $0 && !$1 }, [true, false], "the copied tool keeps its arrows")
        XCTAssertEqual(second.alignments.map { $0.runs }, set.alignments.map { $0.runs })
        // it can be given to the tool that compares, beside the first
        try connect(second, to: compare, .alignmentSummary)
        XCTAssertEqual(compare.compare().counts.count, 16)

        // pasting neither lets go of the analysis nor keeps it
        weak var gone: Analysis?
        autoreleasepool {
            let third = Analysis(name: "a third")
            ToolClipboard.paste(copy, into: third)
            ToolClipboard.paste(copy, into: third)
            XCTAssertEqual(third.tools.count, 6)
            XCTAssertEqual(third.name, "a third")
            gone = third
        }
        XCTAssertNil(gone)
    }

    /// Every tool of the tutorial documents can be copied and pasted: all the tools of an
    /// analysis together, which gives the analysis again, and each tool alone.
    func testTheToolsOfTheTutorialDocumentsAreCopiedAndPasted() throws {
        let runs = PartitionToolTests.repository.appendingPathComponent("TutorialDocuments/runs")
        let documents = try FileManager.default.contentsOfDirectory(at: runs, includingPropertiesForKeys: nil).filter { $0.pathExtension == "revgui" }.sorted { $0.path < $1.path }
        XCTAssertGreaterThan(documents.count, 100)
        var kept: [Analysis] = []
        var kinds = Set<String>()
        for url in documents {
            let document = Document()
            try document.read(from: try Data(contentsOf: url), ofType: AnalysisArchivingTests.documentType)
            guard let analysis = document.dataSource?.analyses.first, !analysis.tools.isEmpty else { continue }
            kept.append(analysis)
            let name = url.lastPathComponent
            // all of them
            let all = try XCTUnwrap(ToolClipboard.archive(analysis.tools, of: analysis), name)
            let whole = Analysis(name: "whole")
            kept.append(whole)
            let pasted = ToolClipboard.paste(all, into: whole)
            XCTAssertEqual(pasted.map { $0.name }, analysis.tools.map { $0.name }, name)
            XCTAssertEqual(whole.arrows.map { $0.type }, analysis.arrows.map { $0.type }, name)
            XCTAssertTrue(pasted.allSatisfy { $0.analysis === whole }, name)
            for (copy, original) in zip(pasted, analysis.tools) {
                guard let copy = copy as? Connectable, let original = original as? Connectable else { continue }
                XCTAssertEqual(copy.inlets.map { $0.isConnected }, original.inlets.map { $0.isConnected }, "\(name) \(original.name)")
                XCTAssertEqual(copy.outlets.map { $0.isConnected }, original.outlets.map { $0.isConnected }, "\(name) \(original.name)")
            }
            XCTAssertEqual(AnalysisCheck(analysis: whole).report, AnalysisCheck(analysis: analysis).report, name)
            XCTAssertEqual((whole.tools.compactMap { $0 as? Model }.first?.nodes.count), (analysis.tools.compactMap { $0 as? Model }.first?.nodes.count), name)
            // each kind alone, the first time it is met with these arrows
            for tool in analysis.tools {
                let arrows = analysis.arrows.filter { $0.to === tool || $0.from === tool }.map { ($0.to === tool ? "<" : ">") + $0.type.rawValue }.sorted()
                guard kinds.insert(tool.name + arrows.joined()).inserted else { continue }
                let one = try XCTUnwrap(ToolClipboard.archive([tool], of: analysis), name)
                let alone = Analysis(name: "alone")
                kept.append(alone)
                let single = ToolClipboard.paste(one, into: alone)
                XCTAssertEqual(single.map { $0.name }, [tool.name], name)
                XCTAssertTrue(alone.arrows.isEmpty)
                guard let copy = single.first as? Connectable else { continue }
                XCTAssertFalse((copy.inlets + copy.outlets).contains { $0.isConnected }, "\(name) \(tool.name)")
            }
        }
        XCTAssertGreaterThan(kinds.count, 20)
        print("TOOLS COPIED AND PASTED: \(documents.count) documents, \(kinds.count) kinds of tool with their arrows")
    }

    /// The summary of trees with times (the trees of a clock, here with a tip that is older than
    /// the others) has the ages of its nodes, each with the interval that holds 95% of the ages
    /// the node has in the sampled trees. They are drawn as bars along a scale of time.
    func testTheSummaryOfTreesWithTimesHasTheAgesOfItsNodes() throws {
        // D is of one unit of time ago in every tree; the roots are 3, 4, 5 and 4 old
        let newicks = ["((A:1,B:1):2,(C:2,D:1):1);", "((A:2,B:2):2,(C:3,D:2):1);", "((A:3,B:3):2,(C:2.5,D:1.5):2.5);", "(((A:1,B:1):1,C:2):2,D:3);"]
        let sampled = try newicks.map { try Tree(newickString: $0) }
        XCTAssertEqual(NodeAges.tipAges(of: sampled), ["A": 0, "B": 0, "C": 0, "D": 1])
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, summary]
        try connect(mcmc, to: treeSet, .treedata)
        try connect(treeSet, to: summary, .treeSummary)
        treeSet.replaceTrees(from: mcmc, with: sampled, runLengths: [4])
        treeSet.burninFraction = 0
        XCTAssertTrue(treeSet.keepsRootOfTrees)
        XCTAssertTrue(summary.showsNodeAges)
        XCTAssertTrue(summary.treesHaveTimes)

        let made = try summary.summaryTree().tree
        XCTAssertTrue(made.hasNodeAges)
        func node(_ taxa: Set<String>) throws -> Node {
            var groups: [ObjectIdentifier: Set<String>] = [:]
            for node in made.tSequence {
                let group: Set<String> = node.isLeaf ? [node.name] : node.descendants.reduce(into: []) { $0.formUnion(groups[ObjectIdentifier($1)] ?? []) }
                groups[ObjectIdentifier(node)] = group
                if group == taxa { return node }
            }
            throw XCTSkip("no group \(taxa)")
        }
        let root = try node(["A", "B", "C", "D"]), ab = try node(["A", "B"]), cd = try node(["C", "D"])
        XCTAssertEqual(try XCTUnwrap(root.age), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(ab.age), 1.75, accuracy: 1e-9, "the mean of 1, 2, 3 and 1")
        XCTAssertEqual(try XCTUnwrap(cd.age), 2.5, accuracy: 1e-9, "the mean over the three trees that have the group")
        XCTAssertEqual(cd.ageCount, 3)
        XCTAssertEqual(ab.ageInterval?.lower, 1)
        XCTAssertEqual(ab.ageInterval?.upper, 3)
        XCTAssertEqual(root.ageInterval?.lower, 3)
        XCTAssertEqual(root.ageInterval?.upper, 5)
        XCTAssertEqual(try XCTUnwrap(cd.ageMedian), 2.5, accuracy: 1e-9)
        // the branches are the times between the nodes: every path from the root is as long as the root is old, less the age of its tip
        XCTAssertEqual(try node(["A"]).branchLength, 1.75, accuracy: 1e-9)
        XCTAssertEqual(ab.branchLength, 2.25, accuracy: 1e-9)
        XCTAssertEqual(try node(["D"]).branchLength, 1.5, accuracy: 1e-9, "D is one unit old")
        XCTAssertEqual(try node(["D"]).age, 1)
        // the shortest interval that holds 95% of many ages leaves out the far ones
        let interval = NodeAges.shortestInterval(ofSorted: (1...100).map { Double($0 == 100 ? 1000 : $0) }, level: 0.95)
        XCTAssertEqual(interval.lower, 1)
        XCTAssertEqual(interval.upper, 95)
        // the table, the oldest first
        let lines = NodeAges.text(of: made).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(lines.first, ["Group", "Support", "Age", "Median age", "95% HPD lower", "95% HPD upper", "Trees"])
        XCTAssertEqual(lines.dropFirst().map { $0[0] }, ["A B C D", "C D", "A B"])
        XCTAssertEqual(lines[2], ["C D", "75", "2.5", "2.5", "2", "3", "3"])

        // drawn: a bar at each of the three nodes, and room below the root for the bar of the root
        let window = TreeCloseUpWindowController(tree: made, title: "ages", options: TreeViewOptions(drawsBranchLengths: true) { _ in })
        defer { window.close() }
        let view = try XCTUnwrap(window.treeView)
        let scale = try XCTUnwrap(view.ageScale)
        XCTAssertEqual(scale.rootAge, 4, accuracy: 1e-9)
        XCTAssertEqual(scale.oldest, 5, accuracy: 1e-9)
        let attributes = view.treeAttributes
        let area = try XCTUnwrap(attributes[TreeSetView.Attributes.treeArea.rawValue] as? NSRect)
        let bars = view.ageBars(treeAttributes: attributes)
        XCTAssertEqual(bars.count, 3)
        XCTAssertTrue(bars.allSatisfy { view.bounds.contains($0) }, "\(bars) in \(view.bounds)")
        XCTAssertEqual(view.position(ofAge: 4, in: area), area.minY, accuracy: 0.01, "the root is at the foot of the tree")
        XCTAssertEqual(view.position(ofAge: 0, in: area), area.maxY, accuracy: 0.01)
        XCTAssertEqual(bars.map { $0.minY }.min() ?? 0, view.position(ofAge: 5, in: area), accuracy: 0.01)
        XCTAssertEqual(TreeSetView.ageStep(forSpan: 5), 1)
        XCTAssertEqual(TreeSetView.ageStep(forSpan: 0.57), 0.1, accuracy: 1e-12)
        made.drawsBranchLengths = false
        XCTAssertNil(view.ageScale, "without the lengths of the branches there is no scale of time")

        // the setting is saved, and without it the consensus is as before
        summary.choice.nodeAges = false
        XCTAssertFalse(summary.showsNodeAges)
        XCTAssertFalse(try summary.summaryTree().tree.hasNodeAges)
        let saved = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: saved)
        unarchiver.requiresSecureCoding = false
        let reopened = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        XCTAssertEqual(reopened.tools.compactMap { $0 as? TreeSetSummary }.first?.showsNodeAges, false)
        summary.choice.nodeAges = true
        XCTAssertTrue(summary.drawsBranchLengths, "the bars are drawn along the tree by its branch lengths")

        // trees whose branches are not times have no ages
        let others = try ["((A:1,B:2):1,(C:1,D:1):1);", "((A:2,B:1):1,(C:3,D:1):1);"].map { try Tree(newickString: $0) }
        XCTAssertNil(NodeAges.tipAges(of: others))
        treeSet.replaceTrees(from: mcmc, with: others, runLengths: [2])
        XCTAssertFalse(summary.treesHaveTimes)
        XCTAssertFalse(try summary.summaryTree().tree.hasNodeAges)
    }

    /// A printed tree has the bars of the ages of its nodes too, and a scale of time in place
    /// of the scale bar.
    func testThePrintedTreeHasTheBarsOfTheAges() throws {
        let newicks = ["((A:1,B:1):2,(C:2,D:1):1);", "((A:2,B:2):2,(C:3,D:2):1);", "((A:3,B:3):2,(C:2.5,D:1.5):2.5);", "(((A:1,B:1):1,C:2):2,D:3);"]
        let sampled = try newicks.map { try Tree(newickString: $0) }
        let tree = try XCTUnwrap(MajorityRuleConsensus(trees: sampled, rooted: true)?.tree)
        XCTAssertTrue(NodeAges.date(tree, from: sampled, setsHeights: true))
        var style = TreePrintStyle()
        XCTAssertTrue(style.showsNodeAges)
        let view = TreePrintView(frame: NSRect(x: 0, y: 0, width: 560, height: 680), tree: tree, style: style, title: "")
        let page = NSRect(origin: .zero, size: view.pageSize)
        var ticks: [Double] = []
        func drawn() -> [NSRect] {
            // (as the view makes its PDF: a view of the size of the page, without the desk around it)
            let sheet = TreePrintView(frame: page, tree: tree, style: view.style, title: "")
            sheet.showsDesk = false
            XCTAssertTrue(sheet.dataWithPDF(inside: sheet.bounds).starts(with: Array("%PDF".utf8)))
            ticks = sheet.ageTicks
            return sheet.ageBars
        }
        // the root at the left: the bars lie along the page, the oldest end at the left
        var bars = drawn()
        XCTAssertEqual(bars.count, 3)
        XCTAssertTrue(bars.allSatisfy { page.contains($0) }, "\(bars) on \(page)")
        XCTAssertTrue(bars.allSatisfy { $0.width > $0.height })
        // (the root is of 3 to 5 and the group of A and B of 1 to 3: bars as long; that of C and D, of 2 to 3, is half as long)
        let widths = bars.map { $0.width }.sorted()
        XCTAssertEqual(widths[1], widths[2], accuracy: 0.5)
        XCTAssertEqual(widths[0] * 2, widths[2], accuracy: 0.5)
        XCTAssertEqual(ticks, [0, 1, 2, 3, 4, 5], "the scale of time goes to the oldest end of a bar")
        // the root at the bottom: the bars stand
        style.root = .bottom
        view.style = style
        bars = drawn()
        XCTAssertEqual(bars.count, 3)
        XCTAssertTrue(bars.allSatisfy { $0.height > $0.width && page.contains($0) })
        // around a circle: bars, and no scale
        style.layout = .circular
        view.style = style
        XCTAssertEqual(drawn().count, 3)
        XCTAssertEqual(ticks, [])
        // without a root, or without the bars, or not by the lengths: none
        for change in [{ (style: inout TreePrintStyle) in style.layout = .unrooted }, { $0.layout = .rectangular; $0.showsNodeAges = false }, { $0.showsNodeAges = true; $0.proportional = false }] {
            change(&style)
            view.style = style
            XCTAssertEqual(drawn().count, 0)
        }
        // the setting is kept with the others, and a style kept before it has the bars
        style = TreePrintStyle()
        style.showsNodeAges = false
        XCTAssertEqual(try JSONDecoder().decode(TreePrintStyle.self, from: try JSONEncoder().encode(style)).showsNodeAges, false)
        XCTAssertEqual(try JSONDecoder().decode(TreePrintStyle.self, from: Data("{}".utf8)).showsNodeAges, true)
        // the window has the box for a tree with ages only
        let suite = "ucb.macgui.tests.print-ages"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = TreePrintWindowController(tree: tree, title: "", defaults: defaults)
        defer { controller.close() }
        XCTAssertFalse(controller.nodeAgesBox.isHidden)
        XCTAssertEqual(controller.scaleBarBox.title, "Scale of time")
        controller.nodeAgesBox.state = .off
        controller.controlChanged(controller.nodeAgesBox)
        XCTAssertFalse(controller.preview.style.showsNodeAges)
        XCTAssertEqual(controller.scaleBarBox.title, "Scale bar")
        let plain = TreePrintWindowController(tree: try Tree(newickString: "((A:1,B:1):1,C:2);"), title: "", defaults: defaults)
        defer { plain.close() }
        XCTAssertTrue(plain.nodeAgesBox.isHidden)
    }

    /// Edit > Copy, Cut, Paste and Duplicate act on the selected tools of the workspace.
    func testTheEditMenuCopiesCutsPastesAndDuplicatesTheSelectedTools() throws {
        let windowController = try XCTUnwrap(NSStoryboard(name: "Main", bundle: nil).instantiateController(withIdentifier: "Document Window Controller") as? MainWindowController)
        windowController.showWindow(nil)
        defer { windowController.close() }
        let split = try XCTUnwrap(windowController.contentViewController as? MainSplitViewController)
        _ = split.detailViewController.view
        let canvas = try XCTUnwrap(split.detailViewController.canvasViewController)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ucb.macgui.tests.tools"))
        pasteboard.clearContents()
        defer { pasteboard.releaseGlobally() }
        canvas.toolPasteboard = pasteboard
        canvas.analysis = analysis
        func item(_ action: Selector) -> NSMenuItem { return NSMenuItem(title: "", action: action, keyEquivalent: "") }
        let copyItem = item(#selector(MainWindowController.copy(_:))), cutItem = item(#selector(MainWindowController.cut(_:)))
        let pasteItem = item(#selector(MainWindowController.paste(_:))), duplicateItem = item(#selector(MainWindowController.duplicate(_:)))
        for menuItem in [copyItem, cutItem, pasteItem, duplicateItem] {
            XCTAssertFalse(windowController.validateUserInterfaceItem(menuItem), "nothing is selected, and nothing was copied")
        }

        let set = AlignmentSet(frameOnCanvas: NSRect(x: 100, y: 100, width: 50, height: 50), analysis: analysis)
        let compare = CompareAlignments(frameOnCanvas: NSRect(x: 200, y: 100, width: 50, height: 50), analysis: analysis)
        analysis.tools = [set, compare]
        try connect(set, to: compare, .alignmentSummary)
        canvas.reset()
        canvas.selectAll(nil)
        XCTAssertEqual(canvas.selectedTools.count, 2)
        for menuItem in [copyItem, cutItem, duplicateItem] { XCTAssertTrue(windowController.validateUserInterfaceItem(menuItem)) }
        XCTAssertFalse(windowController.validateUserInterfaceItem(pasteItem))

        // The commands reach the window from a tool that was clicked. (The picture of the tool
        // has the keyboard then, and an image view answers Copy and Paste itself if it is let.)
        let picture = try XCTUnwrap((canvas.canvasObjects.first { $0.tool === set } as? CanvasToolViewController)?.imageView as? ToolImageView)
        for command in [#selector(MainWindowController.copy(_:)), #selector(MainWindowController.cut(_:)), #selector(MainWindowController.paste(_:)), #selector(MainWindowController.duplicate(_:))] {
            var responder: NSResponder? = picture
            while let current = responder, !current.responds(to: command) { responder = current.nextResponder }
            XCTAssertTrue(responder === windowController, "\(command) is answered by \(String(describing: responder))")
        }

        windowController.copy(nil)
        XCTAssertNotNil(pasteboard.data(forType: ToolClipboard.pasteboardType))
        XCTAssertTrue(windowController.validateUserInterfaceItem(pasteItem))
        windowController.paste(nil)
        XCTAssertEqual(analysis.tools.count, 4)
        XCTAssertEqual(analysis.arrows.count, 2)
        XCTAssertEqual(canvas.selectedTools.count, 2, "what was pasted is selected")
        XCTAssertTrue(canvas.selectedTools.allSatisfy { $0 !== set && $0 !== compare })
        XCTAssertEqual(canvas.canvasObjects.filter { $0 is ArrowViewController }.count, 2, "the arrows are drawn")

        windowController.duplicate(nil)
        XCTAssertEqual(analysis.tools.count, 6)
        XCTAssertEqual(analysis.arrows.count, 3)
        let duplicates = canvas.selectedTools
        XCTAssertEqual(duplicates.count, 2)

        windowController.cut(nil)
        XCTAssertEqual(analysis.tools.count, 4)
        XCTAssertEqual(analysis.arrows.count, 2)
        XCTAssertFalse(analysis.tools.contains { tool in duplicates.contains { $0 === tool } })
        XCTAssertTrue(canvas.selectedTools.isEmpty)
        windowController.paste(nil)
        XCTAssertEqual(analysis.tools.count, 6, "what was cut is pasted")

        // a locked analysis takes nothing
        analysis.isLocked = true
        XCTAssertFalse(windowController.validateUserInterfaceItem(pasteItem))
        XCTAssertFalse(windowController.validateUserInterfaceItem(cutItem))
        XCTAssertTrue(windowController.validateUserInterfaceItem(copyItem), "its tools can be copied")
        windowController.paste(nil)
        XCTAssertEqual(analysis.tools.count, 6)
        analysis.isLocked = false
    }

    func testCompareAlignmentsGivesTheDistancesBetweenSampledAlignments() throws {
        // three alignments of the sequences AC and AC: both residues aligned (X), one aligned
        // crosswise (Y), none aligned (Z). X is at 4 from Y and from Z; Y is at 2 from Z.
        func run(_ rows: [(String, String)], taxa: String = "A\tB", from: Int = 1) -> String {
            return "Iteration\t\(taxa)\n" + rows.enumerated().map { "\(($0.offset + from) * 10)\t\($0.element.0)\t\($0.element.1)\n" }.joined()
        }
        let x = ("AC", "AC"), y = ("AC-", "-AC"), z = ("AC--", "--AC")
        let set = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        let compare = CompareAlignments(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [set, compare]
        XCTAssertEqual(compare.name, "alignmentcompare")
        XCTAssertEqual(compare.descriptiveName, "Compare Alignments Tool")
        XCTAssertEqual(compare.inlets.map { $0.type }, [.alignmentSummary])
        XCTAssertEqual(compare.connectionProblems, ["No Alignment Set Tool is connected to its inlet."])
        XCTAssertEqual(compare.compare().headline, AlignmentComparison.noSource)
        try connect(set, to: compare, .alignmentSummary)
        XCTAssertEqual(compare.connectionProblems, [])
        XCTAssertFalse(compare.hasAlignments)
        XCTAssertEqual(compare.compare().headline, "The Alignment Set tools have no alignments yet.")

        set.burninFraction = 0
        set.take(alignments: [SampledAlignments(name: "word[1]", label: "", runs: [run([x, y, z, x])])])
        XCTAssertTrue(compare.hasAlignments)
        var made = compare.compare()
        XCTAssertEqual(made.counts, [[0, 4, 4, 0], [4, 0, 2, 4], [4, 2, 0, 4], [0, 4, 4, 0]])
        XCTAssertEqual(made.largest, [4, 4, 4, 4])
        XCTAssertEqual(made.labels.map { String($0.suffix(12)) }, ["iteration 10", "iteration 20", "iteration 30", "iteration 40"])
        XCTAssertEqual(Set(made.sources).count, 1)
        XCTAssertEqual(made.headline, "Alignment distances between 4 samples (word[1])")
        XCTAssertEqual(made.distances[1][2], 2)
        XCTAssertTrue(made.tip(1, 2).hasSuffix("differ on 2 of 4 statements of homology (50.0%)."), made.tip(1, 2))
        XCTAssertTrue(compare.compare().fingerprint == made.fingerprint)
        // as shares of the largest distance
        compare.isShare = true
        made = compare.compare()
        XCTAssertEqual(made.distances[0][1], 1)
        XCTAssertEqual(made.distances[1][2], 0.5)
        XCTAssertEqual(made.text(0.5), "0.5000")
        compare.isShare = false

        // two runs, with a burn-in: the samples of each run are a source of their own
        set.burninFraction = 0.5
        set.take(alignments: [SampledAlignments(name: "word[1]", label: "", runs: [run([z, z, x, y]), run([z, z, y, y])])])
        made = compare.compare()
        XCTAssertEqual(made.counts, [[0, 4, 4, 4], [4, 0, 0, 0], [4, 0, 0, 0], [4, 0, 0, 0]])
        XCTAssertEqual(made.sources.map { String($0.suffix(5)) }, ["run 1", "run 1", "run 2", "run 2"])
        XCTAssertTrue(made.labels[2].hasSuffix("run 2, iteration 30"), made.labels[2])
        set.burninFraction = 0

        // several alignments: one of them, or all together (the distances are added)
        set.take(alignments: [SampledAlignments(name: "word[1]", label: "", runs: [run([x, y, z])]), SampledAlignments(name: "word[2]", label: "two", runs: [run([x, x, y])])])
        XCTAssertEqual(compare.variablesOffered.map { $0.name }, ["word[1]", "word[2]"])
        XCTAssertEqual(compare.variablesOffered.map { $0.listedName }, ["word[1]", "two (word[2])"])
        made = compare.compare()
        XCTAssertEqual(made.counts, [[0, 4, 8], [4, 0, 6], [8, 6, 0]])
        XCTAssertEqual(made.largest, [8, 8, 8])
        XCTAssertEqual(made.headline, "Alignment distances between 3 samples (all 2 alignments together)")
        compare.variable = "word[2]"
        made = compare.compare()
        XCTAssertEqual(made.counts, [[0, 0, 4], [0, 0, 4], [4, 4, 0]])
        compare.variable = "word[9]"
        made = compare.compare()
        XCTAssertTrue(made.labels.isEmpty)
        XCTAssertTrue(made.lines.first?.contains("no alignment named word[9]") ?? false, "\(made.lines)")
        compare.variable = "word[1]"

        // a second Alignment Set (another model): its taxa in another order, and one alignment of other sequences
        let other = AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(other)
        try connect(other, to: compare, .alignmentSummary)
        other.burninFraction = 0
        other.take(alignments: [SampledAlignments(name: "word[1]", label: "", runs: [run([y, ("ACC", "AC-")], taxa: "B\tA")])])
        made = compare.compare()
        XCTAssertEqual(made.labels.count, 5)
        XCTAssertEqual(Set(made.sources).count, 2, "\(made.sources)")
        // (Y with its rows the other way about: A is -AC and B is AC-, which aligns A's first with B's second)
        XCTAssertEqual(made.counts[3][0], 4)
        XCTAssertEqual(made.counts[3][2], 2)
        XCTAssertNil(made.counts[4][0], "the sequences are not the same")
        XCTAssertNil(made.distances[0][4])
        XCTAssertTrue(made.lines.contains { $0.hasPrefix("4 of the pairs of samples have no distance") }, "\(made.lines)")
        XCTAssertTrue(made.text.contains("\t4\t"))
        // with all together, only the alignments every tool has are compared
        compare.variable = ""
        made = compare.compare()
        XCTAssertEqual(made.variables, ["word[1]"])
        XCTAssertTrue(made.lines.contains { $0.hasPrefix("1 of the 2 alignments are not sampled by every tool") }, "\(made.lines)")

        // too many samples: some are taken, evenly
        let most = AlignmentComparison.mostSamples
        AlignmentComparison.mostSamples = 3
        defer { AlignmentComparison.mostSamples = most }
        made = compare.compare()
        XCTAssertEqual(made.labels.count, 3)
        XCTAssertTrue(made.lines.contains { $0.hasPrefix("There are 5 samples, which is too many to compare. 3 of them are compared") }, "\(made.lines)")
        AlignmentComparison.mostSamples = most

        // the settings are saved
        compare.variable = "word[1]"
        compare.isShare = true
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let reopened = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let read = try XCTUnwrap(reopened.tools.compactMap { $0 as? CompareAlignments }.first)
        XCTAssertEqual(read.variable, "word[1]")
        XCTAssertTrue(read.isShare)
        XCTAssertEqual(read.alignmentSources.count, 2)

        // the tool on the canvas opens the table of the distances
        let controller = try XCTUnwrap(NSStoryboard.loadVC(.canvasTool) as? CanvasToolViewController)
        controller.tool = compare
        _ = controller.view
        XCTAssertTrue(controller.hasContentsToInspect)
        let window = CompareAlignmentsWindowController(tool: compare)
        window.showWindow(nil)
        defer { window.close() }
        XCTAssertEqual(window.table.numberOfRows, 5)
        XCTAssertEqual(window.table.tableColumns.count, 6)
        XCTAssertEqual((window.table.view(atColumn: 2, row: 0, makeIfNecessary: true) as? NSTextField)?.stringValue, "1.0000")
        XCTAssertEqual((window.table.view(atColumn: 5, row: 0, makeIfNecessary: true) as? NSTextField)?.stringValue, "–")
        window.table.selectRowIndexes(IndexSet([1, 2]), byExtendingSelection: false)
        XCTAssertTrue(window.pairLabel.stringValue.hasSuffix("differ on 2 of 4 statements of homology (50.0%)."), window.pairLabel.stringValue)
        XCTAssertNotNil(HelpTopics.ofTools[.alignmentcompare])

        // the samples as points of an MDS Tool: placed by their distances, colored by where they came from
        XCTAssertEqual(compare.outlets.map { $0.type }, [.alignmentDistances])
        XCTAssertEqual(Connector.mark(of: .alignmentDistances), "green diamond")
        let mds = MDSTool(frameOnCanvas: frame, analysis: analysis)
        analysis.tools.append(mds)
        XCTAssertFalse(mds.hasDistances)
        try connect(compare, to: mds, .alignmentDistances)
        XCTAssertTrue(mds.alignmentSource === compare)
        XCTAssertEqual(mds.connectionProblems, [])
        XCTAssertTrue(mds.hasDistances)
        compare.isShare = false
        var subject = mds.subject()
        XCTAssertEqual(subject.noun.many, "samples")
        XCTAssertEqual(subject.labels.count, 5)
        XCTAssertEqual(subject.distances[1][2], 2)
        XCTAssertEqual(subject.distancesName, "alignment distances")
        XCTAssertEqual(Set(subject.sources).count, 2)
        let plot = MDSWindowController(tool: mds)
        defer { plot.close() }
        // (the sample of other sequences has no distance to the others, and is not in the plot)
        XCTAssertEqual(plot.space.trees.count, 4)
        XCTAssertEqual(plot.space.leftOut, 1)
        XCTAssertTrue(plot.headlineLabel.stringValue.hasPrefix("4 samples, placed by their alignment distances"), plot.headlineLabel.stringValue)
        XCTAssertTrue(plot.placesText.hasPrefix("Sample\tRun\t"), String(plot.placesText.prefix(40)))
        // X and the Y of the other tool are 4 apart, and the plot keeps them apart
        let places = plot.space.points
        XCTAssertGreaterThan(hypot(places[0].x - places[3].x, places[0].y - places[3].y), 1)
        // another setting of the Compare Alignments tool is another plot
        compare.isShare = true
        subject = mds.subject()
        XCTAssertEqual(subject.distances[1][2], 0.5)
        XCTAssertEqual(subject.distancesName, "alignment distances (as shares of the largest)")
        // an Alignment Set can be joined to an Alignment Summary Tool as well: it keeps a free outlet
        XCTAssertEqual(set.outlets.filter { !$0.isConnected }.map { $0.type }, [.alignmentSummary])
        XCTAssertEqual(compare.inlets.filter { !$0.isConnected }.map { $0.type }, [.alignmentSummary], "and the tool a free inlet for another Alignment Set")
        XCTAssertNotNil(NSImage(named: "alignmentcompare"))
    }

    func testTheHorizontalAxisOfADistributionIsSetByHandAndSaved() throws {
        // a probability whose samples are all close to 0: its axis is from 0 to 1
        let small = bell(4000, mean: 0, sd: 1, seed: 21).map { 0.002 / (1 + exp(-$0)) }
        let trace = ParameterTrace(name: "rate", runs: [small])
        var d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(kind: .probability))
        XCTAssertEqual(d.low, 0); XCTAssertEqual(d.high, 1)
        let fitted = try XCTUnwrap(d.fitted)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(fitted.from), 0)
        XCTAssertLessThan(try XCTUnwrap(fitted.to), 0.003)
        XCTAssertGreaterThan(try XCTUnwrap(fitted.to), small.max() ?? 1)
        // with the ends set, the curve is worked out over that stretch, and is still the density of the samples
        d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(kind: .probability), limits: fitted)
        XCTAssertEqual(d.low, fitted.from); XCTAssertEqual(d.high, fitted.to)
        XCTAssertEqual(d.curve.first?.x, fitted.from)
        XCTAssertEqual(try XCTUnwrap(d.curve.last?.x), try XCTUnwrap(fitted.to), accuracy: 1e-12)
        XCTAssertEqual(d.curve.count, 240)
        var areaUnderCurve = 0.0
        for index in 1..<d.curve.count { areaUnderCurve += (d.curve[index].x - d.curve[index - 1].x) * (d.curve[index].y + d.curve[index - 1].y) / 2 }
        XCTAssertEqual(areaUnderCurve, 1, accuracy: 0.01)
        // one end only; ends that leave nothing to draw are not used
        d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(kind: .probability), limits: ParameterAxisLimits(from: nil, to: 0.01))
        XCTAssertEqual(d.low, 0); XCTAssertEqual(d.high, 0.01)
        d = ParameterDistribution.make(of: trace, burninFraction: 0, hint: ParameterHint(kind: .probability), limits: ParameterAxisLimits(from: 2, to: nil))
        XCTAssertEqual(d.low, 0); XCTAssertEqual(d.high, 1)
        // on a logarithmic axis the ends are still values of the parameter
        d = ParameterDistribution.make(of: trace, burninFraction: 0, logScale: true, limits: ParameterAxisLimits(from: 0.0001, to: 0.01))
        XCTAssertTrue(d.isLog)
        XCTAssertEqual(d.low, -4, accuracy: 1e-9); XCTAssertEqual(d.high, -2, accuracy: 1e-9)
        // whole numbers: an end is put between two bars
        let whole = ParameterTrace(name: "n", runs: [(0..<600).map { Double($0 % 30) }])
        d = ParameterDistribution.make(of: whole, burninFraction: 0, limits: ParameterAxisLimits(from: 5, to: 12))
        XCTAssertEqual(d.low, 4.5); XCTAssertEqual(d.high, 12.5)
        XCTAssertEqual(d.fitted, ParameterAxisLimits(from: 0, to: 29))

        // in the window: the two fields, Fit to Samples, and Automatic
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.burninFraction = 0
        numbers.traces = [trace, ParameterTrace(name: "other", runs: [small])]
        let window = ParameterDistributionWindowController(tool: summary, parameter: "rate", run: nil)
        window.showWindow(nil)
        defer { window.close() }
        window.kindOverride = .probability
        XCTAssertEqual(window.picture.distribution.high, 1)
        XCTAssertEqual(window.fromField.stringValue, "")
        XCTAssertFalse(window.automaticButton.isEnabled)
        XCTAssertTrue(window.fitButton.isEnabled)
        window.fitToSamples(nil)
        XCTAssertEqual(summary.axisLimits["rate"], fitted)
        XCTAssertEqual(window.picture.distribution.high, fitted.to)
        XCTAssertNotEqual(window.toField.stringValue, "")
        XCTAssertTrue(window.automaticButton.isEnabled)
        try picture(of: window.picture, named: "axis-set-by-hand")
        // typed ends; in the wrong order they are put right; what is not a number is no end
        window.fromField.stringValue = "0.004"
        window.toField.stringValue = "0.001"
        window.limitsTyped(nil)
        XCTAssertEqual(summary.axisLimits["rate"], ParameterAxisLimits(from: 0.001, to: 0.004))
        XCTAssertEqual(window.fromField.stringValue, "0.001")
        XCTAssertEqual(window.picture.distribution.low, 0.001)
        window.fromField.stringValue = "none"
        window.limitsTyped(nil)
        XCTAssertEqual(summary.axisLimits["rate"], ParameterAxisLimits(from: nil, to: 0.004))
        XCTAssertEqual(window.picture.distribution.low, 0)
        XCTAssertNil(summary.axisLimits["other"], "the ends are of one parameter")

        // the ends are saved with the tool, and another window of the parameter has them
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let reopened = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Analysis)
        let read = try XCTUnwrap(reopened.tools.compactMap { $0 as? NumberSetSummary }.first)
        XCTAssertEqual(read.axisLimits, ["rate": ParameterAxisLimits(from: nil, to: 0.004)])
        let again = ParameterDistributionWindowController(tool: summary, parameter: "rate", run: 1)
        XCTAssertEqual(again.toField.stringValue, "0.004")
        XCTAssertEqual(again.picture.distribution.high, 0.004)

        // Automatic: the axis of the program again, and nothing kept
        window.automaticAxis(nil)
        XCTAssertEqual(summary.axisLimits, [:])
        XCTAssertEqual(window.picture.distribution.high, 1)
        XCTAssertEqual(window.toField.stringValue, "")
    }

    func testTheBurninIsSetByDraggingAcrossTheSamples() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.burninFraction = 0.1
        // a run that starts far from where it settles
        var start: [Double] = []
        for index in 0..<1000 {
            let value: Double = index < 300 ? 50.0 - Double(index) / 6.0 : Double(index % 7) / 7.0
            start.append(value)
        }
        numbers.traces = [ParameterTrace(name: "x", runs: [start])]
        let window = ParameterDistributionWindowController(tool: summary, parameter: "x", run: nil)
        window.showWindow(nil)
        defer { window.close() }
        window.window?.layoutIfNeeded()
        try picture(of: window.picture, named: "in-its-window")      // (drawn, so that it knows where its parts are)
        XCTAssertEqual(window.picture.distribution.count, 900)
        XCTAssertGreaterThan(window.picture.distribution.mean, 2, "the start of the run pulls the mean up")
        let trace = window.picture.traceRect
        XCTAssertGreaterThan(trace.width, 100)
        XCTAssertEqual(window.picture.burninFraction(at: NSPoint(x: trace.minX + trace.width * 0.4, y: trace.midY)), 0.4, accuracy: 1e-9)
        XCTAssertEqual(window.picture.burninFraction(at: NSPoint(x: trace.maxX + 50, y: trace.midY)), 0.9, "never more than nine tenths")
        // dragged to four tenths of the way across
        window.picture.onBurninChange?(0.4)
        XCTAssertEqual(numbers.burninFraction, 0.4, "the burn-in is that of the Number Set tool")
        XCTAssertEqual(window.picture.distribution.count, 600)
        XCTAssertLessThan(window.picture.distribution.mean, 1)

        // the controls of the window
        window.mode = .autocorrelation
        XCTAssertEqual(window.modeControl.selectedSegment, 1)
        XCTAssertEqual(window.picture.mode, .autocorrelation)
        window.mode = .distribution
        XCTAssertEqual(window.picture.distribution.kind, .positive)
        window.kindOverride = .real
        XCTAssertEqual(window.picture.distribution.kind, .real, "drawn as the kind that is chosen")
        window.kindOverride = nil
        numbers.traces = [ParameterTrace(name: "x", runs: [bell(2000, mean: 0, sd: 1, seed: 31).map { exp(2 * $0) }])]
        window.reload()
        XCTAssertTrue(window.logBox.isEnabled)
        window.drawsLogScale = true
        XCTAssertTrue(window.picture.distribution.isLog)
        XCTAssertEqual(window.logBox.state, .on)
    }

    func testTwoParametersAgainstEachOther() throws {
        let a = bell(5000, mean: 0, sd: 1, seed: 41), noise = bell(5000, mean: 0, sd: 1, seed: 42)
        let b = zip(a, noise).map { 0.8 * $0 + 0.6 * $1 }       // goes with a: a correlation of 0.8
        let joint = JointDistribution.make(x: ParameterTrace(name: "a", runs: [a]), y: ParameterTrace(name: "b", runs: [b]), burninFraction: 0.2)
        XCTAssertEqual(joint.count, 4000)
        XCTAssertEqual(joint.correlation, 0.8, accuracy: 0.03)
        XCTAssertLessThanOrEqual(joint.points.count, 4000)
        XCTAssertEqual(joint.grid.flatMap { $0 }.reduce(0, +), 1, accuracy: 0.02)
        XCTAssertEqual(joint.levels.map { $0.share }, [0.5, 0.95])
        XCTAssertGreaterThan(joint.levels[0].height, joint.levels[1].height, "the densest half is higher up than the densest 95%")
        // the cells above each height hold that share of the samples
        for level in joint.levels {
            let held = joint.grid.flatMap { $0 }.filter { $0 >= level.height }.reduce(0, +)
            XCTAssertEqual(held, level.share, accuracy: 0.03)
        }
        XCTAssertFalse(joint.outline(atHeight: joint.levels[0].height).isEmpty)
        XCTAssertTrue(joint.caption.contains("samples of a (x-axis) and b (y-axis). Correlation 0."), joint.caption)
        XCTAssertTrue(joint.caption.hasSuffix(". The lines enclose the densest half (solid) and the densest 95% (dashed) of the samples."), joint.caption)
        XCTAssertFalse(joint.caption.contains("the two go"), joint.caption)
        let view = JointPlotView(frame: NSRect(x: 0, y: 0, width: 560, height: 480))
        view.joint = joint
        try picture(of: view, named: "joint")
        // against each other
        let against = JointDistribution.make(x: ParameterTrace(name: "a", runs: [a]), y: ParameterTrace(name: "c", runs: [a.map { -$0 }]), burninFraction: 0)
        XCTAssertEqual(against.correlation, -1, accuracy: 1e-9)
        XCTAssertTrue(JointDistribution.make(x: ParameterTrace(name: "a", runs: [a]), y: ParameterTrace(name: "k", runs: [a.map { _ in 3.0 }]), burninFraction: 0).correlation.isNaN)
    }

    func testSeveralParametersSideBySide() throws {
        var traces: [ParameterTrace] = []
        for index in 1...6 {
            let samples: [Double] = bell(3000, mean: Double(index), sd: 0.3 * Double(index), seed: UInt64(50 + index))
            traces.append(ParameterTrace(name: "rate[\(index)]", runs: [samples]))
        }
        let comparison = ParameterComparison.make(of: traces, burninFraction: 0)
        XCTAssertEqual(comparison.rows.map { $0.name }, traces.map { $0.name })
        for (index, row) in comparison.rows.enumerated() {
            let center = Double(index + 1), sd = 0.3 * center
            XCTAssertEqual(row.median, center, accuracy: 0.1 * center)
            XCTAssertEqual(row.upper - row.lower, 2 * 1.96 * sd, accuracy: 0.2 * sd + 0.1)
            XCTAssertEqual(row.innerUpper - row.innerLower, 2 * 0.674 * sd, accuracy: 0.15 * sd + 0.05, "the middle half of a bell")
            XCTAssertTrue(row.innerLower >= row.lower && row.innerUpper <= row.upper)
            XCTAssertFalse(row.curve.isEmpty)
        }
        XCTAssertLessThan(comparison.low, comparison.rows[0].lower)
        XCTAssertGreaterThan(comparison.high, comparison.rows[5].upper)
        let view = ComparisonView(frame: NSRect(x: 0, y: 0, width: 600, height: 6 * ComparisonView.rowHeight + 56))
        view.comparison = comparison
        XCTAssertEqual(view.intrinsicContentSize.height, 6 * ComparisonView.rowHeight + 56)
        try picture(of: view, named: "compare-intervals")
        view.mode = .densities
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 380)
        try picture(of: view, named: "compare-densities")
    }

    /// The buttons of the summary's window open the pictures of the lines that are selected.
    func testTheSummaryOpensPicturesOfTheParametersThatAreSelected() throws {
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary]
        try connect(numbers, to: summary, .numberSummary)
        numbers.burninFraction = 0
        let a = bell(600, mean: 1, sd: 0.2, seed: 61)
        numbers.traces = [ParameterTrace(name: "a", runs: [a]), ParameterTrace(name: "b", runs: [a.map { 2 * $0 + 1 }]),
                          ParameterTrace(name: "c", runs: [bell(600, mean: 5, sd: 1, seed: 62)])]
        let window = NumberSetSummaryWindowController(tool: summary)
        window.showWindow(nil)
        defer {
            window.plotWindows.forEach { $0.close() }
            window.distributionWindows.values.forEach { $0.close() }
            window.close()
        }
        XCTAssertFalse(window.distributionButton.isEnabled || window.jointButton.isEnabled || window.compareButton.isEnabled, "nothing is selected")
        window.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        window.updatePlotButtons()
        XCTAssertTrue(window.distributionButton.isEnabled)
        XCTAssertFalse(window.jointButton.isEnabled || window.compareButton.isEnabled)
        window.table.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
        window.updatePlotButtons()
        XCTAssertTrue(window.jointButton.isEnabled && window.compareButton.isEnabled)
        window.showJointPlotOfSelection(nil)
        let joint = try XCTUnwrap(window.plotWindows.last as? JointPlotWindowController)
        XCTAssertEqual(joint.window?.title, "a and b: joint distribution")
        XCTAssertEqual(joint.picture.joint.correlation, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(joint.pictureAsPDF.count, 1000)

        window.table.selectRowIndexes(IndexSet([0, 1, 2]), byExtendingSelection: false)
        window.updatePlotButtons()
        XCTAssertFalse(window.jointButton.isEnabled, "a joint plot is of two")
        window.showComparisonOfSelection(nil)
        let compared = try XCTUnwrap(window.plotWindows.last as? ComparisonWindowController)
        XCTAssertEqual(compared.picture.comparison.rows.map { $0.name }, ["a", "b", "c"])
        // the caption says what the plot that is showing is made of
        XCTAssertTrue(compared.captionLabel.stringValue.hasPrefix("Three parameters on one axis. Thin bar: "), compared.captionLabel.stringValue)
        compared.mode = .densities
        XCTAssertEqual(compared.picture.mode, .densities)
        XCTAssertEqual(compared.captionLabel.stringValue, "The density of the samples for three parameters, indicated by the key in the upper-right corner, plotted on one axis.")
        XCTAssertEqual((0...12).map { ParameterComparison.written($0) }, ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "11", "12"])
        XCTAssertFalse(compared.captionLabel.stringValue.contains("Thin bar"))
        compared.modeControl.selectedSegment = 0
        compared.modeChosen(nil)
        XCTAssertTrue(compared.captionLabel.stringValue.contains("Thin bar"))
        // the plot of intervals is as large as the window lets it be
        if let plotWindow = compared.window {
            plotWindow.setContentSize(NSSize(width: 640, height: 400))
            plotWindow.contentView?.layoutSubtreeIfNeeded()
            let before = compared.picture.frame.size
            plotWindow.setContentSize(NSSize(width: 900, height: 700))
            plotWindow.contentView?.layoutSubtreeIfNeeded()
            let after = compared.picture.frame.size
            XCTAssertEqual(after.width - before.width, 260, accuracy: 2)
            // (and a little more where the caption, in the wider window, needs a line less)
            XCTAssertGreaterThanOrEqual(after.height - before.height, 298)
            XCTAssertLessThanOrEqual(after.height - before.height, 330)
            XCTAssertGreaterThan(before.height, 3 * ComparisonView.rowHeight + 56, "three lines do not need the whole window: they are spread over it")
        }
        compared.mode = .densities
        window.showDistributionsOfSelection(nil)
        XCTAssertEqual(window.distributionWindows.count, 3)

        // they follow the samples
        let done = joint.refresher.timesDone
        numbers.traces = [ParameterTrace(name: "a", runs: [a + a]), ParameterTrace(name: "b", runs: [(a + a).map { -$0 }]),
                          ParameterTrace(name: "c", runs: [bell(1200, mean: 5, sd: 1, seed: 62)])]
        let deadline = Date().addingTimeInterval(6)
        while (joint.refresher.timesDone == done || compared.refresher.isBusy) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(joint.picture.joint.count, 1200)
        XCTAssertEqual(joint.picture.joint.correlation, -1, accuracy: 1e-9)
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

    // MARK: - Diagnose tools

    /// Numbers that are the same each time the tests run.
    struct Draws {
        var state: UInt64 = 0x2545F4914F6CDD1D
        mutating func uniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        mutating func normal() -> Double {
            return (-2 * log(uniform())).squareRoot() * cos(2 * Double.pi * uniform())
        }
    }

    func testTheNumberSetDiagnoseToolFindsTheParametersThatGiveCauseForDoubt() throws {
        var draws = Draws()
        let n = 1000
        func noise() -> [Double] { return (0..<n).map { _ in draws.normal() } }
        var sticky: [[Double]] = []
        for _ in 0..<2 {
            var value = 0.0
            sticky.append((0..<n).map { _ in value = 0.995 * value + 0.1 * draws.normal(); return value })
        }
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        numbers.traces = [
            ParameterTrace(name: "good", runs: [noise(), noise()]),
            ParameterTrace(name: "sticky", runs: sticky),
            ParameterTrace(name: "drifting", runs: [noise().enumerated().map { $1 + 4 * Double($0) / Double(n) }, noise().enumerated().map { $1 + 4 * Double($0) / Double(n) }]),
            ParameterTrace(name: "apart", runs: [noise(), noise().map { $0 + 5 }]),
            ParameterTrace(name: "fixed", runs: [Array(repeating: 4, count: n), Array(repeating: 4, count: n)]),
        ]
        let summary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        let diagnose = NumberSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [numbers, summary, diagnose]
        XCTAssertEqual(diagnose.inlets.map { $0.type }, [.diagnosis])
        XCTAssertEqual(diagnose.unresolvedReasons, ["No Number Set tool (or Number Set Summary tool) is connected to its sky blue circle inlet."])
        XCTAssertEqual(diagnose.diagnose().headline, "Connect a Number Set tool, or the tool that summarizes one, to this tool.")
        XCTAssertFalse(diagnose.hasSamples)

        // connected to the tool that summarizes the Number Set, it looks through it to the set
        XCTAssertEqual(summary.outlets.map { $0.type }, [.diagnosis])
        try connect(summary, to: diagnose, .diagnosis)
        XCTAssertEqual(diagnose.unresolvedReasons, ["The Number Set Summary tool it is connected to has no Number Set tool."])
        try connect(numbers, to: summary, .numberSummary)
        XCTAssertTrue(diagnose.source === numbers)
        XCTAssertEqual(diagnose.unresolvedReasons, [])
        XCTAssertTrue(diagnose.hasSamples)

        let report = diagnose.diagnose()
        XCTAssertEqual(report.columns.map { $0.title }, ["Parameter", "ESS", "Least ESS of a run", "R̂ of runs", "Split R̂", "Geweke z", "Cause for doubt"])
        XCTAssertEqual(report.rows.map { $0[0].text }, ["good", "sticky", "drifting", "apart", "fixed"])
        func causes(_ name: String) -> String { return report.rows.first { $0[0].text == name }?.last?.text ?? "?" }
        XCTAssertEqual(causes("good"), "", report.text)
        XCTAssertTrue(causes("sticky").contains("few independent samples"), report.text)
        XCTAssertTrue(causes("drifting").contains("the halves of a run disagree"), report.text)
        XCTAssertTrue(causes("drifting").contains("the start of a run differs from its end"), report.text)
        XCTAssertFalse(causes("drifting").contains("the runs disagree"), "both runs drift alike: \(report.text)")
        XCTAssertTrue(causes("apart").contains("the runs disagree"), report.text)
        XCTAssertEqual(causes("fixed"), "(does not vary)")
        XCTAssertEqual(report.verdict, .doubtful)
        XCTAssertEqual(report.headline, "3 of 4 parameters give cause for doubt.")
        XCTAssertTrue(report.lines[0].hasPrefix("From 1800 of 2000 samples in 2 runs: the first 10% of each run"), report.lines[0])
        XCTAssertTrue(report.rows[1][1].flagged, "the small ESS is shown in red")
        XCTAssertFalse(report.rows[0].contains { $0.flagged })

        // without the parameters that are in trouble, there is no sign of trouble
        numbers.traces = [numbers.traces[0], numbers.traces[4]]
        let sound = diagnose.diagnose()
        XCTAssertEqual(sound.verdict, .sound, sound.text)
        XCTAssertEqual(sound.headline, "No sign of trouble in the parameter.")

        // a single run: the halves of the run are compared, and no agreement of runs is shown
        numbers.traces = [ParameterTrace(name: "good", runs: [noise()])]
        let single = diagnose.diagnose()
        XCTAssertEqual(single.columns.map { $0.title }, ["Parameter", "ESS", "Split R̂", "Geweke z", "Cause for doubt"])
        XCTAssertEqual(single.verdict, .sound, single.text)
        XCTAssertTrue(single.lines.contains { $0.hasPrefix("With a single run") })

        // the thresholds are the tool's, and are saved with it
        diagnose.minimumESS = 5000
        XCTAssertEqual(diagnose.diagnose().verdict, .doubtful)
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let again = try XCTUnwrap(restored.tools[2] as? NumberSetDiagnose)
        XCTAssertEqual(again.minimumESS, 5000)
        XCTAssertEqual(again.maximumScaleReduction, 1.05)
        XCTAssertTrue(again.source === restored.tools[0])

        // the window shows the diagnosis
        let window = DiagnosisWindowController(tool: diagnose)
        XCTAssertEqual(window.numberOfRows(in: window.table), 1)
        XCTAssertEqual(window.table.tableColumns.map { $0.title }, single.columns.map { $0.title })
        XCTAssertEqual(window.headlineLabel.stringValue, "1 of 1 parameter gives cause for doubt.")
    }

    /// The sets keep the runs of a chain apart, and can pass on one run only; the Tree Set
    /// Summary can sum up each run on its own.
    func testOneRunOfAChainCanBePassedOnAndEachRunSummedUpOnItsOwn() throws {
        let first = "((A:0.1,B:0.1):0.1,C:0.1,(D:0.1,E:0.1):0.1);", second = "((A:0.1,C:0.1):0.1,B:0.1,(D:0.1,E:0.1):0.1);"
        func trees(_ count: Int, _ newick: String) throws -> [Tree] { return try (0..<count).map { _ in try Tree(newickString: newick) } }
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let diagnose = TreeSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        let numbers = NumberSet(frameOnCanvas: frame, analysis: analysis)
        let numberSummary = NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, summary, diagnose, numbers, numberSummary]
        try connect(mcmc, to: treeSet, .treedata)
        try connect(treeSet, to: summary, .treeSummary)
        try connect(treeSet, to: diagnose, .treeDiagnosis)
        try connect(numbers, to: numberSummary, .numberSummary)
        treeSet.burninFraction = 0.2
        treeSet.replaceTrees(from: mcmc, with: try trees(10, first) + trees(10, second), runLengths: [10, 10])
        func groups() throws -> [[String]] { return try XCTUnwrap(summary.consensus()).groups.map { $0.taxa } }

        // all the runs, as before
        XCTAssertEqual(treeSet.passedRun, 0)
        XCTAssertEqual(treeSet.summarizedRuns.map { $0.count }, [8, 8])
        XCTAssertEqual(summary.trees.count, 16)
        XCTAssertEqual(try groups(), [["D", "E"]], "the runs disagree on the rest")
        XCTAssertEqual(diagnose.diagnose().columns.map { $0.title }, ["Group of taxa", "Frequency", "Run 1", "Run 2", "SD", "ESS"])

        // the second run only
        treeSet.passedRun = 2
        XCTAssertEqual(treeSet.trees.count, 20, "the trees of the other run are kept")
        XCTAssertEqual(treeSet.burninFlags.filter { $0 }.count, 4, "and the burn-in is still that of each run")
        XCTAssertEqual(treeSet.summarizedRuns.map { $0.count }, [8])
        XCTAssertEqual(summary.trees.count, 8)
        XCTAssertTrue(summary.trees.allSatisfy { tree in treeSet.trees[10...].contains { $0 === tree } })
        XCTAssertEqual(Set(try groups()), [["D", "E"], ["B", "D", "E"]])
        XCTAssertEqual(diagnose.diagnose().columns.map { $0.title }, ["Group of taxa", "Frequency", "First half", "Second half", "SD", "ESS"])
        treeSet.passedRun = 1
        XCTAssertEqual(Set(try groups()), [["D", "E"], ["C", "D", "E"]])

        // what the sheet and the viewer say of the runs
        XCTAssertEqual(treeSet.runsDescription, "2 runs of 10 trees each")
        XCTAssertEqual(treeSet.leftOutFlags, Array(repeating: false, count: 10) + Array(repeating: true, count: 10))
        let place = try XCTUnwrap(treeSet.runPlaces(12))
        XCTAssertEqual([place.run, place.place, place.length], [2, 3, 10])
        XCTAssertEqual(treeSet.indexOfRunPlace(2, 3), 12)
        XCTAssertEqual(treeSet.indexOfRunPlace(2, 99), 19)
        XCTAssertNil(treeSet.indexOfRunPlace(3, 1))
        let single = TreeSet(frameOnCanvas: frame, analysis: analysis)
        single.trees = try trees(3, first)
        XCTAssertNil(single.runsDescription)
        XCTAssertNil(single.runPlaces(1), "one run: the trees are numbered as they were")

        // saved with the document; a run there is not stands for all of them
        var data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        var restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual((restored.tools[1] as? TreeSet)?.passedRun, 1)
        XCTAssertEqual((restored.tools[1] as? TreeSet)?.summarizedTrees.count, 8)
        treeSet.passedRun = 5
        XCTAssertNil(treeSet.chosenRun)
        XCTAssertEqual(summary.trees.count, 16)

        // each run summed up on its own
        treeSet.passedRun = 0
        XCTAssertNil(try summary.summaryTreesOfRuns(), "not unless it is asked for")
        summary.runsSeparately = true
        let runs = try XCTUnwrap(summary.summaryTreesOfRuns())
        XCTAssertEqual(runs.map { $0.title }, ["Run 1: consensus of 8 trees", "Run 2: consensus of 8 trees"])
        XCTAssertTrue(runs[0].tree.newick != runs[1].tree.newick)
        XCTAssertEqual(try summary.summaryTree().treeCount, 16, "the tree of all the runs is as it was")
        let file = try summary.treeFileText()
        XCTAssertTrue(file.contains("tree summary = ") && file.contains("tree run_1 = ") && file.contains("tree run_2 = "), file)
        summary.kind = .credibleSet
        XCTAssertEqual(summary.credibleSetReportOfRuns, ["Run 1: 1 of 1 distinct tree (in 8).", "Run 2: 1 of 1 distinct tree (in 8)."])
        XCTAssertTrue(summary.credibleSetReport.hasSuffix("Run 2: 1 of 1 distinct tree (in 8)."), summary.credibleSetReport)
        summary.kind = .consensus
        treeSet.passedRun = 2
        XCTAssertNil(try summary.summaryTreesOfRuns(), "one run is passed on: there is nothing to tell apart")
        data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual((restored.tools[2] as? TreeSetSummary)?.runsSeparately, true)

        // the Number Set likewise
        numbers.burninFraction = 0.2
        numbers.traces = [ParameterTrace(name: "rate", runs: [(1...10).map { Double($0) }, (101...110).map { Double($0) }]),
                          ParameterTrace(name: "once", runs: [[7, 8, 9, 10, 11]])]
        XCTAssertEqual(numbers.runCount, 2)
        XCTAssertEqual(numbers.runsDescription, "2 runs of 10 samples each")
        XCTAssertEqual(numbers.summarizedTraces[0].values.count, 16)
        numbers.passedRun = 2
        XCTAssertEqual(numbers.traces[0].values.count, 20, "the samples of the other run are kept")
        XCTAssertEqual(numbers.summarizedTraces[0].runs, [(103...110).map { Double($0) }])
        XCTAssertEqual(numbers.summarizedTraces[1].values, [8, 9, 10, 11], "a parameter with no such run is passed on whole")
        XCTAssertEqual(numberSummary.traces[0].values, (103...110).map { Double($0) })
        XCTAssertEqual(numbers.passedTraces[0].runs, [(101...110).map { Double($0) }], "with its burn-in, for the tools that leave it out themselves")
        data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        XCTAssertEqual((restored.tools[4] as? NumberSet)?.passedRun, 2)
        numbers.passedRun = 0
        XCTAssertEqual(numberSummary.traces[0].values.count, 16)
    }

    func testTheTreeSetDiagnoseToolComparesTheRunsOfTheChain() throws {
        var draws = Draws()
        let first = "((A:%.4f,B:0.1):0.1,C:0.1,(D:0.1,E:0.1):0.1);", second = "((A:%.4f,C:0.1):0.1,B:0.1,(D:0.1,E:0.1):0.1);"
        func tree(_ isFirst: Bool) throws -> Tree {
            return try Tree(newickString: String(format: isFirst ? first : second, 0.1 + 0.05 * draws.uniform()))
        }
        /// A run in which the share of the trees that are the first tree is as given, in no order.
        func run(_ count: Int, shareOfFirst: Double) throws -> [Tree] {
            var which = (0..<count).map { Double($0) < shareOfFirst * Double(count) }
            for i in stride(from: count - 1, to: 0, by: -1) { which.swapAt(i, Int(draws.uniform() * Double(i + 1))) }
            return try which.map { try tree($0) }
        }
        let mcmc = MCMC(frameOnCanvas: frame, analysis: analysis)
        let treeSet = TreeSet(frameOnCanvas: frame, analysis: analysis)
        let summary = TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        let diagnose = TreeSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        analysis.tools = [mcmc, treeSet, summary, diagnose]
        try connect(mcmc, to: treeSet, .treedata)
        XCTAssertEqual(diagnose.unresolvedReasons, ["No Tree Set tool (or Tree Set Summary tool) is connected to its vermilion circle inlet."])
        try connect(treeSet, to: diagnose, .treeDiagnosis)
        XCTAssertTrue(diagnose.source === treeSet)
        XCTAssertEqual(diagnose.unresolvedReasons, [])
        XCTAssertEqual(diagnose.diagnose().headline, "The Tree Set tool has no trees of a chain yet.")
        treeSet.burninFraction = 0

        // two runs that agree
        treeSet.replaceTrees(from: mcmc, with: try run(600, shareOfFirst: 0.5) + run(600, shareOfFirst: 0.5), runLengths: [600, 600])
        XCTAssertEqual(treeSet.summarizedRuns.map { $0.count }, [600, 600])
        let sound = diagnose.diagnose()
        XCTAssertEqual(sound.verdict, .sound, sound.text)
        XCTAssertEqual(sound.headline, "No sign of trouble in the trees.")
        XCTAssertEqual(sound.columns.map { $0.title }, ["Group of taxa", "Frequency", "Run 1", "Run 2", "SD", "ESS"])
        XCTAssertEqual(sound.rows.map { $0[0].text }, ["D, E", "A, B", "A, C"], "the smaller side of each branch, the most frequent first")
        XCTAssertEqual(sound.rows[0].map { $0.text }, ["D, E", "1", "1", "1", "0", "–"], "a group every tree has: no ESS")
        XCTAssertEqual(sound.rows[1][1].text, "0.5")
        XCTAssertEqual(try XCTUnwrap(sound.measures["averageDeviation"]), 0, accuracy: 1e-12)
        XCTAssertEqual(sound.measures["distinct"], 2)
        XCTAssertGreaterThan(try XCTUnwrap(sound.measures["topologicalESS"]), 600)
        XCTAssertTrue(sound.lines[0].hasPrefix("From 1200 of 1200 trees in 2 runs"), sound.lines[0])

        // two runs that do not
        treeSet.replaceTrees(from: mcmc, with: try run(600, shareOfFirst: 0.9) + run(600, shareOfFirst: 0.1), runLengths: [600, 600])
        let apart = diagnose.diagnose()
        XCTAssertEqual(apart.verdict, .doubtful)
        XCTAssertTrue(apart.headline.contains("the runs disagree on the groups"), apart.headline)
        XCTAssertGreaterThan(try XCTUnwrap(apart.measures["averageDeviation"]), 0.3)
        XCTAssertTrue(apart.rows[1][4].flagged, "the standard deviation of the group is shown in red")
        XCTAssertTrue(apart.lines.contains { $0.hasPrefix(DiagnosisReport.mark + "Average standard deviation") })

        // one run that went from one tree to the other half way: its halves are compared
        treeSet.replaceTrees(from: mcmc, with: try run(400, shareOfFirst: 1) + run(400, shareOfFirst: 0))
        let moved = diagnose.diagnose()
        XCTAssertEqual(moved.columns.map { $0.title }, ["Group of taxa", "Frequency", "First half", "Second half", "SD", "ESS"])
        XCTAssertEqual(moved.verdict, .doubtful)
        XCTAssertTrue(moved.headline.contains("the halves of the run disagree on the groups"), moved.headline)
        XCTAssertTrue(moved.headline.contains("few independent trees"), moved.headline)
        XCTAssertLessThan(try XCTUnwrap(moved.measures["topologicalESS"]), 20)

        // the burn-in of the Tree Set is left out
        treeSet.burninFraction = 0.5
        let late = diagnose.diagnose()
        XCTAssertTrue(late.headline.hasPrefix("Every tree has the same topology"), late.headline)
        XCTAssertTrue(late.lines[0].hasPrefix("From 400 of 800 trees in 1 run: the first 50%"), late.lines[0])

        // connected to the tool that summarizes the Tree Set, it looks through it to the set
        analysis.arrows.removeAll { $0.to === diagnose }
        XCTAssertEqual(summary.outlets.map { $0.type }, [.treedata, .parameterSamples, .treeDiagnosis])
        try connect(treeSet, to: summary, .treeSummary)
        try connect(summary, to: diagnose, .treeDiagnosis)
        XCTAssertTrue(diagnose.source === treeSet)

        // the thresholds are saved with the tool
        diagnose.maximumDeviation = 0.02
        let data = try NSKeyedArchiver.archivedData(withRootObject: analysis!, requiringSecureCoding: false)
        let restored = try XCTUnwrap(NSKeyedUnarchiver.unarchiveObject(with: data) as? Analysis)
        let again = try XCTUnwrap(restored.tools[3] as? TreeSetDiagnose)
        XCTAssertEqual(again.maximumDeviation, 0.02)
        XCTAssertEqual(again.minimumFrequency, 0.10)
        XCTAssertTrue(again.source === restored.tools[1])

        let window = DiagnosisWindowController(tool: diagnose)
        XCTAssertEqual(window.headlineLabel.stringValue, late.headline)
        XCTAssertEqual(window.numberOfRows(in: window.table), late.rows.count)
    }

    func testTheDiagnoseToolsAreOnThePaletteWithTheirIcons() {
        for type in [ToolType.numbersetdiagnose, .treesetdiagnose] {
            XCTAssertTrue(ToolType.allCases.contains(type))
            XCTAssertNotNil(NSImage(named: type.rawValue), "\(type.rawValue) has no icon")
        }
        XCTAssertEqual(ToolType.numbersetdiagnose.descriptiveName, "Number Set Diagnostic Tool")
        XCTAssertEqual(ToolType.treesetdiagnose.descriptiveName, "Tree Set Diagnostic Tool")
    }
}
