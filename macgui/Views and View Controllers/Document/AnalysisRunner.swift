//
//  AnalysisRunner.swift
//  macgui
//
//  Checking an analysis for correctness, and running it tool by tool.
//

import Cocoa

// MARK: - The state of a tool

extension ToolObject {

    /// Why the tool is not ready to take part in a run. Empty if its state is resolved.
    var unresolvedReasons: [String] {
        switch self {
        case let tool as ReadData:
            return tool.dataMatrices.isEmpty ? ["No data has been read in."] : []
        case let tool as ReadTree:
            return tool.trees.isEmpty ? ["No trees have been read in."] : []
        case let tool as ReadTaxa:
            return tool.taxa.isEmpty ? ["No taxa have been read in."] : []
        case let tool as ReadNumbers:
            return tool.numberData.isEmpty && tool.numberData.tables.isEmpty ? ["No numbers have been read in."] : []
        case let tool as Model:
            if tool.nodes.isEmpty { return ["The model is empty."] }
            do {
                _ = try ModelRevGenerator(model: tool, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate()
                return []
            } catch ModelRevError.problems(let problems) {
                // (trees an earlier analysis of the document has yet to make: the model is judged when they are there)
                return tool.awaitsTreesOfARun ? [] : problems
            } catch {
                return [error.localizedDescription]
            }
        case let tool as MCMC:
            return tool.settingsProblems()
        case let tool as NumberSetSummary:
            return tool.source == nil ? ["No Number Set tool is connected to its inlet."] : []
        case let tool as HistorySetSummary:
            return tool.source == nil ? ["No Stochastic Mapping Tool is connected to its inlet."] : []
        case let tool as AlignmentSetSummary:
            return tool.source == nil ? ["No Alignment Set Tool is connected to its inlet."] : []
        case let tool as TreeSetSummary:
            return tool.source == nil ? ["No Tree Set tool is connected to its inlet."] : []
        case let tool as Diagnose:
            return tool.connectionProblems
        case let tool as CompareTrees:
            return tool.connectionProblems
        case let tool as CompareAlignments:
            return tool.connectionProblems
        case let tool as MDSTool:
            return tool.connectionProblems
        case let tool as RootTool:
            return tool.connectionProblems
        case let tool as DataFilter where !tool.filterProblems.isEmpty:
            // (an alignment of which every taxon or every site is deleted)
            return tool.filterProblems
        case is Align, is Parsimony, is Bootstrap, is Concatenate, is DataFilter, is DataPartition:
            // these produce their output when the analysis is run
            let connectable = self as! Connectable
            // (PAUP* is the user's own copy, and has to be chosen before the tool can search)
            let locked = self is Parsimony && !PaupLocation.isAvailable ? ["The tool is locked. " + PaupLocation.advice] : []
            // a PAUP* Tool does nothing until its task is chosen; and only an Assumptions tool starts a session
            if let search = self as? Parsimony {
                if search.task == nil && !search.isCombined {
                    return ["It has no task. Click its information button, and choose what the tool does."]
                }
                // a tool works on an alignment or on a distance matrix, and is given the one it works on
                let arrowsIn = search.analysis.arrows.filter { $0.to === search }
                if search.task != nil, search.task != .assumptions, !search.takesDistances, arrowsIn.contains(where: { $0.type == .paupDistances }) {
                    return locked + ["A distance matrix is joined to it, and it does not work on one. Remove the green star arrow."]
                }
                if search.task != nil, search.task != .assumptions, !search.takesAlignment, arrowsIn.contains(where: { $0.type == .alignedData }) {
                    return locked + [search.takesDistances
                        ? "An alignment is joined to it, and it works on a distance matrix. Remove the green triangle arrow, and join the green star outlet of a Distance Matrix tool to its green star inlet."
                        : "An alignment is joined to it, and it does not work on one. Remove the green triangle arrow."]
                }
                if search.lacksDistances {
                    return locked + [(search.task == .neighborJoining ? "Neighbor joining makes its tree from a distance matrix" : "The distance criterion judges trees by a distance matrix")
                        + ", and none is joined to this tool. Join the green star outlet of a Distance Matrix tool to its green star inlet."]
                }
                if search.takesAlignment, search.alignmentSource == nil {
                    return locked + [search.task == .assumptions
                        ? "Its criterion works on an alignment, and none is joined to this tool. Join the green triangle outlet of a tool that has an alignment to its green triangle inlet."
                        : "No alignment is joined to it. Join the green triangle outlet of a tool that has an alignment to its green triangle inlet."]
                }
                if search.goesOnFromTwoTools {
                    return locked + ["Both its pink star inlet and its vermilion star inlet are joined, and a tool goes on from one tool. Remove one of the two arrows."]
                }
                if let task = search.task, task.evaluatesTrees, search.assumptionsTool == nil {
                    return locked + ["No PAUP* Tool that sets the criterion is before it. Join the pink star outlet of a Criterion tool to its pink star inlet."]
                }
                // (it takes a distance matrix from a tool another tool already goes on from: PAUP*
                // cannot tell when to do it, until it is joined after the last tool of that session)
                if search.isLeftOutOfSession, search.takesItsPlaceByItsDistancesOnly, let last = search.distancesSource?.session.last, last !== search {
                    let name = last.task.map { "the \($0.title) tool" } ?? "that tool"
                    return locked + ["Another tool already goes on from the Distance Matrix tool this one takes its distances from, so PAUP* cannot tell when to do this tool. Join the star outlet of the last tool of that session (\(name)) to the star inlet of the same color of this tool."]
                }
                if search.isLeftOutOfSession {
                    return locked + ["Another tool already goes on from the tool before this one. PAUP* does the tools of a session one after another: join this tool after the last of them."]
                }
            }
            if connectable.connectedInlets.isEmpty { return locked + ["No data is connected to its inlet."] }
            // (a PAUP* Tool has inlets for trees and for the session too: the first tool of a session needs data)
            if let search = self as? Parsimony, !search.continuesSession,
               !search.analysis.arrows.contains(where: { $0.type == .alignedData && $0.to === search }) {
                return locked + ["No data is connected to its inlet."]
            }
            if !locked.isEmpty { return locked }
            // a PAUP* Tool that scores the trees in memory needs a tool before it to have put them there
            if let search = self as? Parsimony, search.makesTrees, search.options.needsTreesInMemory, !search.hasTreesInMemory {
                return ["It scores the trees PAUP* holds in memory, and there are none. Join the vermilion star outlet of another PAUP* Tool to its vermilion star inlet, or give it trees through its vermilion triangle inlet."]
            }
            // a setting of the likelihood model that takes the last estimate needs a tool before it to make one
            if let search = self as? Parsimony {
                let missing = search.setsAssumptions ? search.options.likelihoodPreviousWithoutEstimate(after: search.earlierEstimatingOptions) : []
                if !missing.isEmpty {
                    return missing.map { "\($0.label) is set to Previous, but no PAUP* Tool before this one in the session estimates it." }
                }
                // (and a number of the likelihood model that PAUP* would not take)
                let wrong = search.setsAssumptions ? search.options.likelihoodProblems() : []
                if !wrong.isEmpty { return wrong }
                if let ratios = search.ratioProblem { return [ratios] }
            }
            // a PAUP* Tool that goes on in the session of another uses the data PAUP* has read
            if let search = self as? Parsimony, search.continuesSession {
                var reasons: [String] = []
                // (PAUP* holds one alignment in a session, and the distances are those of that session)
                if search.takesAlignment, let own = search.alignmentSource, let first = search.sessionHead.alignmentSource, own !== first {
                    reasons.append("Its alignment is not the one PAUP* was given at the start of the session. Join it to the tool the first PAUP* Tool of the session takes its alignment from.")
                }
                if let distances = search.distancesSource, !search.earlierTools.contains(where: { $0 === distances }) {
                    reasons.append("The Distance Matrix tool it takes its distances from is not before it in the session.")
                }
                if AnalysisCheck.outermostLoop(of: search, in: search.analysis) !== AnalysisCheck.outermostLoop(of: search.sessionHead, in: search.analysis) {
                    reasons.append("The PAUP* Tools of one session have to be in the same loop, or all outside a loop.")
                }
                return reasons
            }
            // (a method that cannot align the sequences the tool has been given)
            return ((self as? Align)?.methodProblem).map { [$0] } ?? []
        case is TreeSet, is NumberSet, is HistorySet, is AlignmentSet:
            return []       // these wait for values
        case let loop as Loop:
            var reasons: [String] = []
            if loop.embeddedNodes.isEmpty { reasons.append("The loop has no tools in it.") }
            if loop.upperRange < 1 { reasons.append("The loop has to be passed through at least once.") }
            if loop.upperRange > Loop.mostPasses { reasons.append("The loop can be passed through 1,000,000 times at most.") }
            return reasons
        case let tool as Simulate:
            return tool.settingsProblems()
        default:
            return []
        }
    }

    var isResolved: Bool {
        return unresolvedReasons.isEmpty
    }
}

// MARK: - Checking

struct AnalysisIssue {
    /// The tool the issue is about, if it is about one tool.
    var tool: ToolObject?
    var message: String
    /// An error prevents the analysis from being run; a warning does not.
    var isError: Bool
}

extension Model {

    /// The alignments the model is given that it does not use, if it uses some of them and not
    /// all: a model written for two alignments that is given three (the subsets of a Partition
    /// tool, say) takes the first two, and the sites of the third are not in the analysis.
    var unusedAlignments: [DataMatrix] {
        guard dataMatrices.count > 1,
              let script = try? ModelRevGenerator(model: self, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate() else { return [] }
        let used = Set(script.dataFiles.map { ObjectIdentifier($0.0) })
        let unused = dataMatrices.filter { !used.contains(ObjectIdentifier($0)) }
        return unused.count < dataMatrices.count ? unused : []
    }

    /// What the user should know of taxa the model names that no alignment has, though it can run:
    /// such a taxon is in the tree without data (a taxon deleted with the Data Filter Tool, say).
    func taxaWithoutDataWarnings() -> [String] {
        guard isResolved, !dataMatrices.isEmpty,
              let names = (try? ModelRevGenerator(model: self, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate())?.namedTaxaWithoutData,
              !names.isEmpty else { return [] }
        let one = names.count == 1
        return ["The model names \(ModelRevGenerator.listed(names)), which no alignment has. \(one ? "The taxon is" : "The taxa are") in the tree without data. To leave \(one ? "it" : "them") out of the analysis, take \(one ? "it" : "them") out of the taxa of the model."]
    }

    /// What the user should know of the alignments the model does not use, though it can run.
    func unusedAlignmentWarnings() -> [String] {
        let unused = unusedAlignments
        guard !unused.isEmpty else { return [] }
        let all = dataMatrices.count
        let names = unused.map { $0.matrixName }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return ["The model uses \(all - unused.count) of the \(all) alignments it is given. It does not use \(list): "
            + (names.count == 1 ? "the sites of that alignment are" : "the sites of those alignments are") + " not in the analysis."]
    }
}

struct AnalysisCheck {

    /// The analysis that was checked.
    let analysis: Analysis

    var issues: [AnalysisIssue] = []

    /// The tools in the order they are run: every tool after the tools it gets its input from.
    var executionOrder: [ToolObject] = []

    /// One step of a run: a tool, and which pass of its loop this is (nil outside a loop).
    struct Step {
        var tool: ToolObject
        var pass: Int?
        var passes: Int?
    }

    /// The run, step by step: the tools of a loop are run together, once for each pass of the loop.
    var schedule: [Step] = []

    /// The outermost loop a tool is in, if it is in one.
    static func outermostLoop(of tool: ToolObject, in analysis: Analysis) -> Loop? {
        guard let connectable = tool as? Connectable,
              var loop = analysis.tools.compactMap({ $0 as? Loop }).first(where: { $0.contains(node: connectable) }) else { return nil }
        while let outer = loop.outerLoop {
            loop = outer
        }
        return loop
    }

    var errors: [AnalysisIssue] { return issues.filter { $0.isError } }

    /// The starting trees of the models of an analysis that have taxa no alignment has,
    /// with those taxa: a run starts from each without them, and the user is asked before it does.
    static func prunedStartingTrees(in analysis: Analysis) -> [(variable: String, removed: [String])] {
        return analysis.tools.compactMap { $0 as? Model }.filter { $0.isResolved }.flatMap { model in
            (try? ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate())?.prunedStartingTrees ?? []
        }
    }

    // MARK: - Clearing the results

    /// The tools that hold results of a run of the MCMC and Parsimony tools, with what each
    /// holds: Clear Results empties these. Data, trees and numbers that were read from files
    /// are not results, and neither are the trees a Tree Set has from a Read Tree tool.
    static func resultsToClear(in analysis: Analysis) -> [(tool: ToolObject, holds: String)] {
        func count(_ n: Int, _ one: String, _ many: String) -> String {
            return n == 1 ? "1 \(one)" : "\(n) \(many)"
        }
        var list: [(tool: ToolObject, holds: String)] = []
        for tool in analysis.tools {
            switch tool {
            case let search as Parsimony:
                if !search.trees.isEmpty { list.append((search, count(search.trees.count, "tree", "trees"))) }
            case let numbers as NumberSet:
                if !numbers.traces.isEmpty { list.append((numbers, "samples of " + count(numbers.traces.count, "parameter", "parameters"))) }
            case let histories as HistorySet:
                if !histories.histories.isEmpty { list.append((histories, histories.holds)) }
            case let alignments as AlignmentSet:
                if !alignments.alignments.isEmpty { list.append((alignments, alignments.holds)) }
            case let treeSet as TreeSet:
                // the trees it would keep are those of the tools that hold their own
                let kept = analysis.arrows.filter { $0.to === treeSet }.compactMap { $0.from as? DataTool }
                    .filter { !($0 is MCMC || $0 is Parsimony) }.reduce(0) { $0 + $1.trees.count }
                let lost = treeSet.trees.count - kept
                if isFedByARun(treeSet, in: analysis) && lost > 0 { list.append((treeSet, count(lost, "tree", "trees"))) }
            default:
                break
            }
        }
        return list
    }

    private static func isFedByARun(_ treeSet: TreeSet, in analysis: Analysis) -> Bool {
        return analysis.arrows.contains { $0.to === treeSet && ($0.from is MCMC || $0.from is Parsimony) }
    }

    /// Empties the tools of the results of a run, as the start of a run does. What was read
    /// from files stays.
    static func clearResults(in analysis: Analysis) {
        for tool in analysis.tools {
            switch tool {
            case let mcmc as MCMC: mcmc.clearResults()
            case let numbers as NumberSet: numbers.traces = []
            case let histories as HistorySet: histories.clear()
            case let alignments as AlignmentSet: alignments.clear()
            case let search as Parsimony: search.clearResults()
            default: break
            }
        }
        for case let treeSet as TreeSet in analysis.tools where isFedByARun(treeSet, in: analysis) {
            treeSet.emptyForRun { $0 is MCMC || $0 is Parsimony }
        }
        for case let loop as Loop in analysis.tools { loop.runState = .idle }
    }

    /// The tools that hold results a run would replace, with what each holds:
    /// the tools that are run and have results from an earlier run, and the
    /// tools that collect the samples of those.
    var resultsToBeReplaced: [(tool: ToolObject, holds: String)] {
        func count(_ n: Int, _ one: String, _ many: String) -> String {
            return n == 1 ? "1 \(one)" : "\(n) \(many)"
        }
        var list: [(tool: ToolObject, holds: String)] = []
        func add(_ tool: ToolObject, _ holds: String) {
            if !list.contains(where: { $0.tool === tool }) { list.append((tool, holds)) }
        }
        var seen = Set<ObjectIdentifier>()
        for step in schedule where seen.insert(ObjectIdentifier(step.tool)).inserted {
            switch step.tool {
            case let mcmc as MCMC:
                // the MCMC Tool keeps no samples: the tools that collect them hold the results
                for connection in analysis.arrows where connection.from === mcmc {
                    if let treeSet = connection.to as? TreeSet, !treeSet.trees.isEmpty {
                        add(treeSet, count(treeSet.trees.count, "tree", "trees"))
                    } else if let numbers = connection.to as? NumberSet, !numbers.traces.isEmpty {
                        add(numbers, "samples of " + count(numbers.traces.count, "parameter", "parameters"))
                    } else if let histories = connection.to as? HistorySet, !histories.histories.isEmpty {
                        add(histories, histories.holds)
                    } else if let alignments = connection.to as? AlignmentSet, !alignments.alignments.isEmpty {
                        add(alignments, alignments.holds)
                    }
                }
            case let tool as Parsimony:
                if !tool.trees.isEmpty { add(tool, count(tool.trees.count, "tree", "trees")) }
                for connection in analysis.arrows where connection.from === tool {
                    if let treeSet = connection.to as? TreeSet, !treeSet.trees.isEmpty {
                        add(treeSet, count(treeSet.trees.count, "tree", "trees"))
                    }
                }
            case let tool as Align:
                if !tool.alignedDataMatrices.isEmpty { add(tool, count(tool.alignedDataMatrices.count, "alignment", "alignments")) }
            case let tool as Bootstrap:
                if !tool.dataMatrices.isEmpty { add(tool, "a resampled alignment") }
            case let tool as Simulate:
                // (alignments that stand for data yet to be simulated are not results)
                if !tool.dataMatrices.isEmpty && !tool.holdsPlaceholder { add(tool, "simulated data") }
            default:
                break
            }
        }
        // every Number Set is emptied at the start of a run, and so is every History Set
        for case let numbers as NumberSet in analysis.tools where !numbers.traces.isEmpty {
            add(numbers, "samples of " + count(numbers.traces.count, "parameter", "parameters"))
        }
        for case let histories as HistorySet in analysis.tools where !histories.histories.isEmpty {
            add(histories, histories.holds)
        }
        for case let alignments as AlignmentSet in analysis.tools where !alignments.alignments.isEmpty {
            add(alignments, alignments.holds)
        }
        return list
    }
    var warnings: [AnalysisIssue] { return issues.filter { !$0.isError } }
    var canRun: Bool { return errors.isEmpty }

    init(analysis: Analysis) {

        self.analysis = analysis
        let allTools = analysis.tools
        guard !allTools.isEmpty else {
            issues.append(AnalysisIssue(tool: nil, message: "The analysis has no tools.", isError: true))
            return
        }

        // 1. the state of every tool
        for tool in allTools {
            for reason in tool.unresolvedReasons {
                issues.append(AnalysisIssue(tool: tool, message: reason, isError: true))
            }
            // (what an MCMC Tool says of itself that does not keep it from running)
            for warning in (tool as? MCMC)?.settingsWarnings() ?? [] {
                issues.append(AnalysisIssue(tool: tool, message: warning, isError: false))
            }
            // (alignments a model is given and does not use: their sites are not in the analysis)
            for warning in (tool as? Model)?.unusedAlignmentWarnings() ?? [] {
                issues.append(AnalysisIssue(tool: tool, message: warning, isError: false))
            }
            // (taxa the model names that no alignment has)
            for warning in (tool as? Model)?.taxaWithoutDataWarnings() ?? [] {
                issues.append(AnalysisIssue(tool: tool, message: warning, isError: false))
            }
        }

        // Loops are not connected to anything: they hold the tools that are drawn inside them.
        let loops = allTools.compactMap { $0 as? Loop }
        let tools = allTools.filter { !($0 is Loop) }
        guard !tools.isEmpty else { return }

        // 2. the tools form one connected graph
        var neighbors: [ObjectIdentifier: [ToolObject]] = [:]
        var upstream: [ObjectIdentifier: [ToolObject]] = [:]
        for arrow in analysis.arrows {
            neighbors[ObjectIdentifier(arrow.from), default: []].append(arrow.to)
            neighbors[ObjectIdentifier(arrow.to), default: []].append(arrow.from)
            upstream[ObjectIdentifier(arrow.to), default: []].append(arrow.from)
        }
        var reached = Set<ObjectIdentifier>()
        var components: [[ToolObject]] = []
        for tool in tools where !reached.contains(ObjectIdentifier(tool)) {
            var component: [ToolObject] = []
            var queue: [ToolObject] = [tool]
            reached.insert(ObjectIdentifier(tool))
            while let next = queue.popLast() {
                component.append(next)
                for neighbor in neighbors[ObjectIdentifier(next)] ?? [] where !reached.contains(ObjectIdentifier(neighbor)) {
                    reached.insert(ObjectIdentifier(neighbor))
                    queue.append(neighbor)
                }
            }
            components.append(component)
        }
        if components.count > 1 {
            let largest = components.max { $0.count < $1.count }!
            for component in components where component.first !== largest.first {
                for tool in component {
                    issues.append(AnalysisIssue(tool: tool, message: "It is not connected to the rest of the analysis.", isError: true))
                }
            }
        }

        // 3. no cycles, and the order of execution
        var state: [ObjectIdentifier: Int] = [:]
        var inCycle = false
        func visit(_ tool: ToolObject) {
            let id = ObjectIdentifier(tool)
            if state[id] == 2 { return }
            if state[id] == 1 {
                inCycle = true
                return
            }
            state[id] = 1
            for source in upstream[id] ?? [] {
                visit(source)
            }
            state[id] = 2
            executionOrder.append(tool)
        }
        for tool in tools {
            visit(tool)
        }
        if inCycle {
            issues.append(AnalysisIssue(tool: nil, message: "The connections form a cycle, so there is no order in which to run the tools.", isError: true))
        }

        // The schedule. The tools of a loop are run as a block, where the last
        // of them falls in the order, so that everything they need has been
        // run; the block is repeated for each pass. A loop inside another
        // multiplies the passes.
        func passes(of loop: Loop) -> Int {
            var count = max(loop.upperRange, 1)
            var current = loop
            while let outer = current.outerLoop {
                count = count.multipliedReportingOverflow(by: max(outer.upperRange, 1)).overflow ? Int.max : count * max(outer.upperRange, 1)
                current = outer
            }
            return count
        }
        func block(of tool: ToolObject) -> Loop? {
            return AnalysisCheck.outermostLoop(of: tool, in: analysis)
        }
        var scheduled = Set<ObjectIdentifier>()
        for (position, tool) in executionOrder.enumerated() {
            guard let loop = block(of: tool) else {
                schedule.append(Step(tool: tool, pass: nil, passes: nil))
                continue
            }
            // wait for the last tool of the block
            if executionOrder[(position + 1)...].contains(where: { block(of: $0) === loop }) || scheduled.contains(ObjectIdentifier(loop)) {
                continue
            }
            scheduled.insert(ObjectIdentifier(loop))
            let members = executionOrder.filter { block(of: $0) === loop }
            let innermost = loops.filter { inner in members.contains { ($0 as? Connectable).map { inner.contains(node: $0) } ?? false } }
            let count = innermost.map { passes(of: $0) }.max() ?? max(loop.upperRange, 1)
            for pass in 1...count {
                for member in members {
                    schedule.append(Step(tool: member, pass: pass, passes: count))
                }
            }
        }

        // 4. results that nothing collects
        for case let mcmc as MCMC in tools {
            let targets = analysis.arrows.filter { $0.from === mcmc }.map { $0.to }
            if !targets.contains(where: { $0 is TreeSet }) && !targets.contains(where: { $0 is NumberSet }) {
                issues.append(AnalysisIssue(tool: mcmc, message: "No Tree Set or Number Set tool is connected, so the samples stay on the MCMC Tool.", isError: false))
            }
        }
    }

    /// A summary for an alert: the errors and warnings, tool by tool.
    var report: String {
        func lines(_ list: [AnalysisIssue]) -> String {
            return list.map { "• " + ($0.tool.map { $0.descriptiveName + ": " } ?? "") + $0.message }.joined(separator: "\n")
        }
        var text = ""
        if !errors.isEmpty {
            text += lines(errors)
        }
        if !warnings.isEmpty {
            text += (text.isEmpty ? "" : "\n\n") + "Warnings:\n" + lines(warnings)
        }
        return text
    }
}

// MARK: - Running

extension Notification.Name {
    /// Posted when a run starts or ends, and when it moves on to the next tool.
    static let analysisRunDidChange = Notification.Name("analysisRunDidChange")
}

/// Runs the tools of an analysis one at a time, each after the tools it depends on.
class AnalysisRunner {

    enum Outcome: Equatable {
        case finished
        case stopped
        case failed(String)
        /// The check found errors, so nothing was run.
        case notReady(String)
    }

    let analysis: Analysis
    private(set) var isRunning = false
    private(set) var currentTool: ToolObject?
    private var stopRequested = false
    private var completion: ((Outcome) -> Void)?

    init(analysis: Analysis) {
        self.analysis = analysis
    }

    /// The run that is in progress, in whichever window. The program holds
    /// one RevBayes, with one workspace, so only one analysis can run at a
    /// time: a second would clear away the model and the chain of the first.
    private(set) static weak var current: AnalysisRunner?

    /// The analysis that is running now, if one is.
    static var runningAnalysis: Analysis? {
        guard let runner = current, runner.isRunning else { return nil }
        return runner.analysis
    }

    /// Check the analysis and, if it is correct, run it. `completion` is called on the main thread.
    func start(completion: @escaping (Outcome) -> Void) {
        guard !isRunning else {
            completion(.failed("The analysis is already running."))
            return
        }
        if let other = AnalysisRunner.runningAnalysis, other !== analysis {
            completion(.failed("Another analysis, “\(other.name)”, is running. Only one analysis can run at a time."))
            return
        }
        let check = AnalysisCheck(analysis: analysis)
        guard check.canRun else {
            completion(.notReady(check.report))
            return
        }

        isRunning = true
        AnalysisRunner.current = self
        stopRequested = false
        self.completion = completion

        // tools that collect results start empty and fill as values arrive
        for tool in analysis.tools {
            switch tool {
            case let mcmc as MCMC: mcmc.clearResults()
            case let numbers as NumberSet: numbers.traces = []
            case let histories as HistorySet: histories.clear()
            case let alignments as AlignmentSet: alignments.clear()
            default: break
            }
        }
        // so does a Tree Set that a tool of the run gives its trees to: none of an earlier run stays
        let toolsOfRun = check.schedule.map { $0.tool }
        for case let search as Parsimony in toolsOfRun { search.clearResults() }
        for case let treeSet as TreeSet in analysis.tools {
            let isFed = analysis.arrows.contains { arrow in
                arrow.to === treeSet && (arrow.from is MCMC || arrow.from is Parsimony || arrow.from is Simulate) && toolsOfRun.contains { $0 === arrow.from }
            }
            if isFed { treeSet.emptyForRun() }
        }
        for case let loop as Loop in analysis.tools { loop.runState = .idle }
        NotificationCenter.default.post(name: .analysisRunDidChange, object: self)
        run(check.schedule[...])
    }

    /// Tell the loops the tool of a step is in which of their passes the run is on.
    private func showPass(of step: AnalysisCheck.Step) {
        let loops = analysis.tools.compactMap { $0 as? Loop }
        guard let pass = step.pass, let count = step.passes,
              let block = AnalysisCheck.outermostLoop(of: step.tool, in: analysis) else {
            // outside a loop: the loops that were run through are done
            for loop in loops { if case .running = loop.runState { loop.runState = .idle } }
            return
        }
        for loop in loops {
            // the loops of the block: the outermost, and those inside it
            var outermost = loop, passesWithOuter = max(loop.upperRange, 1)
            while let outer = outermost.outerLoop {
                outermost = outer
                passesWithOuter = passesWithOuter.multipliedReportingOverflow(by: max(outer.upperRange, 1)).overflow ? Int.max : passesWithOuter * max(outer.upperRange, 1)
            }
            if outermost === block {
                loop.runState = .running(pass: loop.pass(atFlatPass: pass, inner: count / max(passesWithOuter, 1)), of: max(loop.upperRange, 1))
            } else if case .running = loop.runState {
                loop.runState = .idle
            }
        }
    }

    /// The pass of a loop that is being run, and how many there are, if the current tool is in a loop.
    private(set) var currentPass: (pass: Int, of: Int)?

    /// Stop the run: the tool it is on is stopped (the chain, or the program the tool runs,
    /// is ended), and the tools after it are not run.
    func stop() {
        guard isRunning else { return }
        stopRequested = true
        switch currentTool {
        case let mcmc as MCMC: mcmc.cancel()
        case let search as Parsimony: search.cancel()
        case let align as Align: align.cancel()
        default: break
        }
    }

    private func run(_ remaining: ArraySlice<AnalysisCheck.Step>) {
        if stopRequested {
            finish(.stopped)
            return
        }
        guard let step = remaining.first else {
            finish(.finished)
            return
        }
        let tool = step.tool
        currentTool = tool
        currentPass = step.pass.map { ($0, step.passes ?? $0) }
        // from the second pass of a loop on, a tool adds to what it has collected
        if let pass = step.pass, pass > 1 {
            (tool as? MCMC)?.keepResultsForNextRun()
        }
        (tool as? Parsimony)?.addsToEarlierSearches = (step.pass ?? 1) > 1
        showPass(of: step)
        NotificationCenter.default.post(name: .analysisRunDidChange, object: self)
        execute(tool) { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .finished:
                self.run(remaining.dropFirst())
            default:
                self.finish(outcome)
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        var outcome = outcome
        if case .failed(let message) = outcome, let tool = currentTool {
            outcome = .failed("\(tool.descriptiveName): \(message)")
        }
        isRunning = false
        if AnalysisRunner.current === self { AnalysisRunner.current = nil }
        currentTool = nil
        currentPass = nil
        // a loop the run did not get through says where it stopped
        for case let loop as Loop in analysis.tools {
            if case .running(let pass, let count) = loop.runState {
                loop.runState = outcome == .finished ? .idle : .stopped(pass: pass, of: count)
            }
        }
        // the samples are with the tools that collect them
        for case let mcmc as MCMC in analysis.tools { mcmc.releaseResults() }
        let completion = self.completion
        self.completion = nil
        NotificationCenter.default.post(name: .analysisRunDidChange, object: self)
        completion?(outcome)
    }

    /// What each kind of tool does when the run reaches it.
    private func execute(_ tool: ToolObject, completion: @escaping (Outcome) -> Void) {
        switch tool {
        case let mcmc as MCMC:
            mcmc.run(resuming: mcmc.resumesNextRun && mcmc.canResume) { outcome in
                switch outcome {
                case .finished: completion(.finished)
                case .stopped: completion(.stopped)
                case .failed(let message): completion(.failed(message))
                }
            }
        case let summary as TreeSetSummary:
            // whether the tree that is looked for is in the credible set, for a Number Set tool
            summary.recordCoverage()
            completion(.finished)
        case let simulate as Simulate:
            simulate.run { message in
                completion(message.map { .failed($0) } ?? .finished)
            }
        case let bootstrap as Bootstrap:
            do {
                try bootstrap.resample()
                completion(.finished)
            } catch {
                completion(.failed(error.localizedDescription))
            }
        case let align as Align:
            do {
                try align.alignMatrices(align.unalignedDataMatrices) { [weak self] succeeded in
                    if self?.stopRequested == true { completion(.stopped); return }
                    completion(succeeded ? .finished : .failed("The alignment could not be made."))
                }
            } catch {
                completion(.failed(align.methodProblem ?? "\(Align.title(of: align.method)) could not be run."))
            }
        case let parsimony as Parsimony:
            // (a tool that goes on in the session of another was run with the first tool of the session)
            if parsimony.continuesSession {
                completion(.finished)
                return
            }
            do {
                try parsimony.runSession { [weak self] succeeded in
                    if self?.stopRequested == true { completion(.stopped); return }
                    completion(succeeded ? .finished : .failed(parsimony.sessionProblem ?? "The trees could not be read."))
                }
            } catch {
                completion(.failed(PaupLocation.isAvailable ? "PAUP* could not be run." : "The PAUP* Tool is locked. " + PaupLocation.advice))
            }
        default:
            // Read Data, Read Numbers and Model hold their state already;
            // Tree Set and Numbers tools receive theirs from the tools before them.
            completion(.finished)
        }
    }
}
