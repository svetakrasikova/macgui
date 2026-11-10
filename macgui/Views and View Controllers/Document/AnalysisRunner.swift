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
        case let tool as ReadNumbers:
            return tool.numberData.isEmpty ? ["No numbers have been read in."] : []
        case let tool as Model:
            if tool.nodes.isEmpty { return ["The model is empty."] }
            do {
                _ = try ModelRevGenerator(model: tool, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false).generate()
                return []
            } catch ModelRevError.problems(let problems) {
                return problems
            } catch {
                return [error.localizedDescription]
            }
        case let tool as MCMC:
            return tool.settingsProblems()
        case is Align, is Parsimony:
            // these produce their output when the analysis is run
            let connectable = self as! Connectable
            return connectable.connectedInlets.isEmpty ? ["No data is connected to its inlet."] : []
        case is TreeSet, is NumberSet:
            return []       // these wait for values
        case is Loop:
            return ["Loops are not supported yet when an analysis is run."]
        case is Bootstrap, is Simulate:
            return ["This tool is not implemented yet."]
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

    var issues: [AnalysisIssue] = []

    /// The tools in the order they are run: every tool after the tools it gets its input from.
    var executionOrder: [ToolObject] = []

    var errors: [AnalysisIssue] { return issues.filter { $0.isError } }
    var warnings: [AnalysisIssue] { return issues.filter { !$0.isError } }
    var canRun: Bool { return errors.isEmpty }

    init(analysis: Analysis) {

        let tools = analysis.tools
        guard !tools.isEmpty else {
            issues.append(AnalysisIssue(tool: nil, message: "The analysis has no tools.", isError: true))
            return
        }

        // 1. the state of every tool
        for tool in tools {
            for reason in tool.unresolvedReasons {
                issues.append(AnalysisIssue(tool: tool, message: reason, isError: true))
            }
        }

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

        // 4. results that nothing collects
        for case let mcmc as MCMC in tools {
            let targets = analysis.arrows.filter { $0.from === mcmc }.map { $0.to }
            if !targets.contains(where: { $0 is TreeSet }) && !targets.contains(where: { $0 is NumberSet }) {
                issues.append(AnalysisIssue(tool: mcmc, message: "No Tree Set or Numbers tool is connected, so the samples stay on the MCMC Tool.", isError: false))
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

    /// Check the analysis and, if it is correct, run it. `completion` is called on the main thread.
    func start(completion: @escaping (Outcome) -> Void) {
        guard !isRunning else {
            completion(.failed("The analysis is already running."))
            return
        }
        let check = AnalysisCheck(analysis: analysis)
        guard check.canRun else {
            completion(.notReady(check.report))
            return
        }

        isRunning = true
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
        run(check.executionOrder[...])
    }

    /// Stop after the step the current tool is on.
    func stop() {
        guard isRunning else { return }
        stopRequested = true
        (currentTool as? MCMC)?.cancel()
    }

    private func run(_ remaining: ArraySlice<ToolObject>) {
        if stopRequested {
            finish(.stopped)
            return
        }
        guard let tool = remaining.first else {
            finish(.finished)
            return
        }
        currentTool = tool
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
        currentTool = nil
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
