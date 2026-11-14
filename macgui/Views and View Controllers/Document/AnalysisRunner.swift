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
        case let tool as TreeSetSummary:
            return tool.source == nil ? ["No Tree Set tool is connected to its inlet."] : []
        case is Align, is Parsimony, is Bootstrap:
            // these produce their output when the analysis is run
            let connectable = self as! Connectable
            return connectable.connectedInlets.isEmpty ? ["No data is connected to its inlet."] : []
        case is TreeSet, is NumberSet:
            return []       // these wait for values
        case let loop as Loop:
            var reasons: [String] = []
            if loop.embeddedNodes.isEmpty { reasons.append("The loop has no tools in it.") }
            if loop.upperRange < 1 { reasons.append("The loop has to be passed through at least once.") }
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
                    }
                }
            case let tool as Parsimony:
                if !tool.trees.isEmpty { add(tool, count(tool.trees.count, "tree", "trees")) }
            case let tool as Align:
                if !tool.alignedDataMatrices.isEmpty { add(tool, count(tool.alignedDataMatrices.count, "alignment", "alignments")) }
            case let tool as Bootstrap:
                if !tool.dataMatrices.isEmpty { add(tool, "a resampled alignment") }
            case let tool as Simulate:
                if !tool.dataMatrices.isEmpty { add(tool, "simulated data") }
            default:
                break
            }
        }
        // every Number Set is emptied at the start of a run
        for case let numbers as NumberSet in analysis.tools where !numbers.traces.isEmpty {
            add(numbers, "samples of " + count(numbers.traces.count, "parameter", "parameters"))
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
        }

        // Loops are not connected to anything: they hold the tools that are drawn inside them.
        let loops = allTools.compactMap { $0 as? Loop }
        let tools = allTools.filter { !($0 is Loop) }
        guard !tools.isEmpty else { return }

        // 2. the tools form one connected graph
        var neighbours: [ObjectIdentifier: [ToolObject]] = [:]
        var upstream: [ObjectIdentifier: [ToolObject]] = [:]
        for arrow in analysis.arrows {
            neighbours[ObjectIdentifier(arrow.from), default: []].append(arrow.to)
            neighbours[ObjectIdentifier(arrow.to), default: []].append(arrow.from)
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
                for neighbour in neighbours[ObjectIdentifier(next)] ?? [] where !reached.contains(ObjectIdentifier(neighbour)) {
                    reached.insert(ObjectIdentifier(neighbour))
                    queue.append(neighbour)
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
                count *= max(outer.upperRange, 1)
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
            default: break
            }
        }
        NotificationCenter.default.post(name: .analysisRunDidChange, object: self)
        run(check.schedule[...])
    }

    /// The pass of a loop that is being run, and how many there are, if the current tool is in a loop.
    private(set) var currentPass: (pass: Int, of: Int)?

    /// Stop after the step the current tool is on.
    func stop() {
        guard isRunning else { return }
        stopRequested = true
        (currentTool as? MCMC)?.cancel()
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
            mcmc.run { outcome in
                switch outcome {
                case .finished: completion(.finished)
                case .stopped: completion(.stopped)
                case .failed(let message): completion(.failed(message))
                }
            }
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
                try align.alignMatricesWithClustal(align.unalignedDataMatrices, options: align.clustalOptions ?? ClustalOmegaOptions()) { succeeded in
                    completion(succeeded ? .finished : .failed("The alignment could not be made."))
                }
            } catch {
                completion(.failed("Clustal could not be run."))
            }
        case let parsimony as Parsimony:
            do {
                try parsimony.createTreesWithPaup(parsimony.alignedDataMatrices, options: parsimony.options) { succeeded in
                    completion(succeeded ? .finished : .failed("The trees could not be read."))
                }
            } catch {
                completion(.failed("PAUP* could not be run."))
            }
        default:
            // Read Data, Read Numbers and Model hold their state already;
            // Tree Set and Numbers tools receive theirs from the tools before them.
            completion(.finished)
        }
    }
}
