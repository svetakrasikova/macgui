//
//  Parsimony.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/10/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// What a PAUP* Tool does. The tool that is dragged into the workspace has no task, and no
/// inlets or outlets: it gets them when its task is chosen.
///
/// - assumptions: sets the criterion by which trees are judged (parsimony, likelihood or
///   distance) and the details of that criterion. It is the tool that is given the data.
/// - search: looks for the best tree (a heuristic, branch-and-bound or exhaustive search),
///   by the criterion of the Assumptions tool before it.
/// - distanceMatrix: sets how the distances between the taxa are calculated, and has PAUP*
///   calculate and show them. Like an Assumptions tool, it can be given the data.
/// - neighborJoining: makes one tree by neighbor joining, from the distances of the Distance
///   Matrix tool before it.
/// - evaluate: scores the trees PAUP* holds in memory, by the criterion of the Assumptions
///   tool before it, and estimates the parameters that are set to be estimated.
enum PaupTask: Int, CaseIterable {
    case assumptions, search, neighborJoining, evaluate, distanceMatrix

    /// The tasks that can be chosen for a new tool.
    static let offered: [PaupTask] = [.assumptions, .search, .distanceMatrix, .neighborJoining, .evaluate]

    var title: String {
        switch self {
        case .assumptions: return "Criterion"
        case .search: return "Tree Search"
        case .neighborJoining: return "Neighbor Joining"
        case .evaluate: return "Evaluate Trees"
        case .distanceMatrix: return "Distance Matrix"
        }
    }

    /// Whether the tool has PAUP* work on trees, and passes on the trees PAUP* then holds.
    var makesTrees: Bool { return self != .assumptions && self != .distanceMatrix }

    /// Whether the tool can be the first of a session: it can be given the data.
    var takesData: Bool { return !makesTrees }

    /// Whether PAUP* judges trees by the criterion when it does the task, and so estimates the
    /// parameters that are set to be estimated.
    var evaluatesTrees: Bool { return self == .search || self == .evaluate }
}

extension Notification.Name {
    /// The task of a PAUP* Tool was chosen: it has other inlets and outlets, and another icon.
    static let paupTaskDidChange = Notification.Name("paupTaskDidChange")
}

class Parsimony: DataTool, ResolveStateOnExecution {
    
    
    var options: PaupOptions = PaupOptions() {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    
    enum Key: String {
        case options
        case paupOutput
        case task
    }

    /// What the tool does: nothing, until it is chosen.
    private(set) var task: PaupTask?

    /// Whether the tool is of a document that was saved when one PAUP* Tool did everything:
    /// set the criterion, and searched. It is made into two tools when the document is read.
    private(set) var isCombined = false

    /// Whether the tool sets the criterion and its details.
    var setsAssumptions: Bool { return task == .assumptions || isCombined }

    /// Whether the tool has PAUP* work on trees, and passes on the trees PAUP* then holds.
    var makesTrees: Bool { return task?.makesTrees ?? isCombined }

    /// Whether PAUP* judges trees by the criterion when it does what the tool asks.
    var evaluatesTrees: Bool {
        return task?.evaluatesTrees ?? (isCombined && options.searchMethod != PaupOptions.SearchMethod.neighborJoining.rawValue)
    }

    /// A tool as the documents of an older version had it: it sets the criterion, and works
    /// on trees. (Such a tool is divided in two when its document is read.)
    static func combined(frameOnCanvas: NSRect, analysis: Analysis) -> Parsimony {
        let tool = Parsimony(frameOnCanvas: frameOnCanvas, analysis: analysis)
        tool.isCombined = true
        tool.inlets = [Connector(type: .alignedData), Connector(type: .paupSession), Connector(type: .treedata)]
        tool.outlets = [Connector(type: .treedata), Connector(type: .paupSession)]
        return tool
    }

    /// Whether the task can be chosen, or changed: no arrow goes to or from the tool.
    var canChooseTask: Bool {
        return !analysis.arrows.contains { $0.to === self || $0.from === self }
    }

    /// Give the tool its task, and the inlets and outlets of that task.
    func chooseTask(_ newTask: PaupTask) {
        guard newTask != task || isCombined, canChooseTask else { return }
        // (what PAUP* did for the task the tool had is not a result of the new one; the
        // settings are kept)
        if task != nil { clearResults() }
        setTask(newTask)
    }

    /// The inlets and outlets of a tool with a task. A tool has an inlet for what it works on:
    /// an alignment (green triangle) or a distance matrix (green star). A Criterion tool has
    /// both: which of them are joined says which criteria can be chosen. What one PAUP* Tool
    /// hands to the next is a star. A Criterion tool gives its criterion (pink star) to a tool
    /// that searches for or evaluates trees, and to nothing else: it has no inlet for a
    /// criterion itself, so that two Criterion tools cannot be joined. A tool that works on
    /// trees gives the trees PAUP* then holds (vermilion star) to the tool that goes on from it.
    static func connectorTypes(of tool: Parsimony) -> (inlets: [ConnectorType], outlets: [ConnectorType]) {
        switch tool.task {
        case .distanceMatrix?: return ([.alignedData, .paupSession], [.paupDistances])
        case .assumptions?: return ([.alignedData, .paupDistances, .paupSession], [.paupCriterion])
        case .neighborJoining?: return ([.paupDistances, .paupSession], [.treedata, .paupSession])
        case .search?, .evaluate?: return ([.paupCriterion, .paupSession, .treedata], [.treedata, .paupSession])
        case nil: return (tool.inlets.map { $0.type }, tool.outlets.map { $0.type })
        }
    }

    /// Make the connectors of the tool anew, and mark those the arrows of the tool use.
    func remakeConnectors(announce: Bool = true) {
        guard task != nil else { return }
        let types = Parsimony.connectorTypes(of: self)
        inlets = types.inlets.map { Connector(type: $0) }
        outlets = types.outlets.map { Connector(type: $0) }
        for arrow in analysis.arrows {
            if arrow.to === self { addNeighbor(connectionType: arrow.type, linkType: .inlet) }
            if arrow.from === self { addNeighbor(connectionType: arrow.type, linkType: .outlet) }
        }
        if announce { NotificationCenter.default.post(name: .paupTaskDidChange, object: self) }
    }

    /// (The connectors are made anew. The arrows that go to and from the tool are counted,
    /// so that the connectors they use are marked as taken.)
    private func setTask(_ newTask: PaupTask) {
        task = newTask
        isCombined = false
        remakeConnectors(announce: false)
        // what the tool has PAUP* do is one of the things its task allows
        switch newTask {
        case .assumptions: break
        case .distanceMatrix: options.criterion = PaupOptions.Criteria.distance.rawValue
        case .search: if !options.isSearch { options.searchMethod = PaupOptions.SearchMethod.heuristic.rawValue }
        case .neighborJoining: options.searchMethod = PaupOptions.SearchMethod.neighborJoining.rawValue
        case .evaluate: options.searchMethod = PaupOptions.SearchMethod.score.rawValue
        }
        NotificationCenter.default.post(name: .paupTaskDidChange, object: self)
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    /// Why the tool cannot work on its distances: they are ratios of transitions to
    /// transversions, which PAUP* shows and saves, and does not make or judge a tree by.
    var ratioProblem: String? {
        let usesDistances = task == .neighborJoining || takesDistances
            || ((task == .search || task == .evaluate) && (criterion ?? options.criterion) == PaupOptions.Criteria.distance.rawValue)
            || (task == nil && options.criterion == PaupOptions.Criteria.distance.rawValue)
        guard usesDistances else { return nil }
        let measure = task == nil ? options : distanceMatrixTool?.options
        guard measure?.distancesAreRatios == true else { return nil }
        return "The distances are ratios of transitions to transversions (Substitutions is set to tratio), and PAUP* does not make or judge a tree by those. Choose another setting for Substitutions\(task == nil ? "" : " in the Distance Matrix tool")."
    }

    /// Put the settings of the search back to those of a new tool. What the tool does stays:
    /// a Neighbor Joining or Evaluate Trees tool is not made into a search.
    func resetSearchSettings() {
        let method = options.searchMethod
        options.revertSearchToFactorySettings()
        if task != .search { options.searchMethod = method }
    }

    // MARK: - What the tool works on

    /// Whether the tool works on a distance matrix: a Neighbor Joining tool, and a Criterion
    /// tool of the distance criterion.
    var takesDistances: Bool {
        return task == .neighborJoining || (task == .assumptions && options.criterion == PaupOptions.Criteria.distance.rawValue)
    }

    /// Whether the tool works on an alignment: a Distance Matrix tool, and a Criterion tool of
    /// the parsimony or the likelihood criterion.
    var takesAlignment: Bool {
        return task == .distanceMatrix || (task == .assumptions && options.criterion != PaupOptions.Criteria.distance.rawValue)
    }

    /// The tool whose alignment is joined to this one.
    var alignmentSource: Connectable? {
        return analysis.arrows.first { $0.type == .alignedData && $0.to === self }?.from
    }

    /// The Distance Matrix tool whose distance matrix is joined to this one.
    var distancesSource: Parsimony? {
        return analysis.arrows.first { $0.type == .paupDistances && $0.to === self }?.from as? Parsimony
    }

    /// Whether the criterion of a Criterion tool can be set to another. The distance criterion
    /// works on a distance matrix and the others on an alignment: a criterion can be chosen
    /// when an arrow brings the tool what that criterion works on.
    func canSetCriterion(_ criterion: Int) -> Bool {
        guard task == .assumptions else { return true }
        return criterion == PaupOptions.Criteria.distance.rawValue ? hasDistancesToWorkOn : alignmentSource != nil
    }

    /// Whether a distance matrix can come to the tool: a Distance Matrix tool is joined to it,
    /// and an alignment is joined to that tool. (Without an alignment it has no distances to give.)
    var hasDistancesToWorkOn: Bool {
        return distancesSource?.alignmentSource != nil
    }

    /// Make a tool of an older document, which set the criterion and searched, into two: a new
    /// Assumptions tool with its criterion, which is given its data and takes its place in the
    /// session, and after it this tool, with the task that was its search. Returns the new tool.
    @discardableResult
    func divideCombinedTool() -> Parsimony? {
        guard isCombined else { return nil }
        let size = frameOnCanvas.size
        let assumptions = Parsimony(frameOnCanvas: NSRect(x: frameOnCanvas.minX - size.width * 1.6, y: frameOnCanvas.minY, width: size.width, height: size.height), analysis: analysis)
        if let copy = try? NSKeyedArchiver.archivedData(withRootObject: options, requiringSecureCoding: false),
           let copied = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(copy) as? PaupOptions {
            assumptions.options = copied
        }
        // the data and the session that came to this tool now come to the Assumptions tool
        for arrow in analysis.arrows where arrow.to === self && (arrow.type == .alignedData || arrow.type == .paupSession) {
            arrow.to = assumptions
        }
        if let place = analysis.tools.firstIndex(where: { $0 === self }) { analysis.tools.insert(assumptions, at: place) }
        else { analysis.tools.append(assumptions) }
        assumptions.alignedDataMatrices = alignedDataMatrices
        assumptions.unalignedDataMatrices = unalignedDataMatrices
        let method = PaupOptions.SearchMethod(rawValue: options.searchMethod)
        // (a tree by neighbor joining is made from the distances of a Distance Matrix tool)
        assumptions.setTask(method == .neighborJoining ? .distanceMatrix : .assumptions)

        if method == .stepwiseAddition {
            // (a tree by adding the taxa one at a time is a heuristic search that swaps no branches)
            options.searchMethod = PaupOptions.SearchMethod.heuristic.rawValue
            options.hsSwap = PaupOptions.HSSwap.none.rawValue
            options.hsNreps = "1"
            options.hsStartFromMemory = false
        }
        setTask(method == .neighborJoining ? .neighborJoining : method == .score ? .evaluate : .search)
        if let joined = Connection(to: self, from: assumptions, type: assumptions.task == .assumptions ? .paupCriterion : .paupDistances) { analysis.arrows.append(joined) }

        // The distance criterion judges trees by the distances of a Distance Matrix tool: a tool
        // that used that criterion gets one before its Criterion tool, with its distance settings.
        if assumptions.task == .assumptions && options.criterion == PaupOptions.Criteria.distance.rawValue {
            let distances = Parsimony(frameOnCanvas: assumptions.frameOnCanvas.offsetBy(dx: -size.width * 1.6, dy: 0), analysis: analysis)
            if let copy = try? NSKeyedArchiver.archivedData(withRootObject: options, requiringSecureCoding: false),
               let copied = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(copy) as? PaupOptions {
                distances.options = copied
            }
            for arrow in analysis.arrows where arrow.to === assumptions && (arrow.type == .alignedData || arrow.type == .paupSession) {
                arrow.to = distances
            }
            if let place = analysis.tools.firstIndex(where: { $0 === assumptions }) { analysis.tools.insert(distances, at: place) }
            distances.alignedDataMatrices = assumptions.alignedDataMatrices
            distances.unalignedDataMatrices = assumptions.unalignedDataMatrices
            assumptions.alignedDataMatrices = []
            assumptions.unalignedDataMatrices = []
            distances.setTask(.distanceMatrix)
            assumptions.setTask(.assumptions)       // (its connectors, by the arrows it now has)
            if let joined = Connection(to: assumptions, from: distances, type: .paupDistances) { analysis.arrows.append(joined) }
        }
        return assumptions
    }

    /// What PAUP* printed when it last did what this tool asks: its part of what PAUP* printed
    /// for the session. It is empty if PAUP* did not get to the tool.
    var paupOutput: String = "" {
        didSet {
            guard paupOutput != oldValue else { return }
            NotificationCenter.default.post(name: .paupOutputDidChange, object: self)
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// The distances PAUP* worked out for a Distance Matrix tool when it was last run: a table
    /// for each matrix of data. They are saved with the document.
    var distanceMatrices: [PaupDistanceMatrix] = [] {
        didSet {
            NotificationCenter.default.post(name: .paupOutputDidChange, object: self)
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// Whether the tool has been run, and PAUP* did not get to it: a tool before it failed.
    private(set) var wasNotReached = false

    /// Whether PAUP* came to the tool when it was last run. (It can have printed nothing for
    /// a tool that only sets something.)
    private(set) var wasReached = false

    /// The error PAUP* stopped at when it did what this tool asks.
    var paupProblem: String? { return PaupOutput.problem(in: paupOutput) }
        
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.parsimony.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        // (no inlets and no outlets until the task is chosen)
        self.inlets = []
        self.outlets = []
    }

    /// A tool with its task.
    convenience init(frameOnCanvas: NSRect, analysis: Analysis, task: PaupTask) {
        self.init(frameOnCanvas: frameOnCanvas, analysis: analysis)
        setTask(task)
    }
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        options = aDecoder.decodeObject(forKey: Key.options.rawValue) as? PaupOptions ?? PaupOptions()
        paupOutput = aDecoder.decodeObject(forKey: Key.paupOutput.rawValue) as? String ?? ""
        if let tables = aDecoder.decodeObject(forKey: "paupDistanceTables") as? [String],
           let titles = aDecoder.decodeObject(forKey: "paupDistanceTitles") as? [String], tables.count == titles.count {
            distanceMatrices = zip(tables, titles).compactMap { PaupDistanceMatrix(tabText: $0, title: $1) }
        }
        if aDecoder.containsValue(forKey: Key.task.rawValue) {
            task = PaupTask(rawValue: aDecoder.decodeInteger(forKey: Key.task.rawValue))
        } else {
            // a tool of a document saved when one PAUP* Tool did everything
            isCombined = true
        }
    }

    // MARK: - Trees the tool is given

    /// The tools that give this one trees, through its vermilion triangle inlet: a Read Tree tool, a Tree
    /// Set, a tool that sums up a Tree Set, or a PAUP* Tool of another session.
    var treeSources: [Connectable] {
        // (a tool that sums up a Tree Set holds no trees of its own, and is not a DataTool)
        return analysis.arrows.filter { $0.type == .treedata && $0.to === self }.map { $0.from }
    }

    /// The trees the tool is given, as they are now. PAUP* reads them before it does what the
    /// tool asks: they take the place of the trees it holds in memory.
    var givenTrees: [Tree] {
        return treeSources.flatMap { source -> [Tree] in
            if let summary = source as? TreeSetSummary {
                summary.makeGivenTree()
                return summary.givenTree.map { [$0] } ?? []
            }
            return (source as? DataTool)?.trees ?? []
        }
    }

    /// Whether PAUP* holds trees when it comes to this tool: those of the tool before it in
    /// the session, or those the tool is given.
    /// Whether the tool is a heuristic search that starts from the trees PAUP* holds: there
    /// are such trees, and the search is set to start from them.
    var searchStartsFromMemory: Bool {
        return options.searchMethod == PaupOptions.SearchMethod.heuristic.rawValue && options.hsStartFromMemory && hasTreesInMemory
    }

    var hasTreesInMemory: Bool {
        if !treeSources.isEmpty { return true }
        let tools = session
        guard let index = tools.firstIndex(where: { $0 === self }) else { return false }
        return tools[..<index].contains { $0.makesTrees }
    }

    // MARK: - The session

    // PAUP* Tools that are joined by star arrows are run as one session of PAUP*: PAUP* is
    // started once, reads the data once, and does what each tool asks in turn. What it holds
    // in memory after one tool (the trees, the estimates of the parameters) is there for the
    // next. A tool that is joined to no other is a session of one.

    /// The PAUP* Tool this one goes on from, in the same session.
    var sessionSource: Parsimony? {
        // (the tool it goes on from; or, for a tool that only takes a distance matrix, the
        // Distance Matrix tool: PAUP* has to have calculated the distances)
        if let before = analysis.arrows.first(where: { $0.type.joinsPaupSession && $0.to === self })?.from as? Parsimony { return before }
        return distancesSource
    }

    /// The PAUP* Tool that goes on from this one, in the same session.
    var sessionNext: Parsimony? {
        return analysis.tools.lazy.compactMap { $0 as? Parsimony }.first { $0 !== self && $0.sessionSource === self }
    }

    /// Whether two tools are joined to this one as the tool it goes on from: a Criterion tool
    /// (pink star) and a tool that left trees (vermilion star). PAUP* does the tools of a
    /// session one after another, so a tool goes on from one tool.
    var goesOnFromTwoTools: Bool {
        return analysis.arrows.filter { $0.type.joinsPaupSession && $0.to === self }.count > 1
    }

    /// Whether the tool is left out of its session: another tool already goes on from the
    /// tool before it. (PAUP* does the tools of a session one after another.)
    var isLeftOutOfSession: Bool {
        return !session.contains { $0 === self }
    }

    /// Whether the tool is in its session only because it takes a distance matrix: no pink or
    /// vermilion star arrow says which tool it goes on from.
    var takesItsPlaceByItsDistancesOnly: Bool {
        return distancesSource != nil && !analysis.arrows.contains { $0.type.joinsPaupSession && $0.to === self }
    }

    /// Whether the tool goes on in the session of another: it is run when the first tool of
    /// the session is.
    var continuesSession: Bool { return sessionSource != nil }

    /// The first tool of the session: the one whose data PAUP* reads.
    var sessionHead: Parsimony {
        var head = self
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        while let source = head.sessionSource, seen.insert(ObjectIdentifier(source)).inserted { head = source }
        return head
    }

    /// The alignments PAUP* reads when the tool is run: those of the first tool of its
    /// session, or, before they have been passed on, that of the tool the data comes from.
    var sessionMatrices: [DataMatrix] {
        let head = sessionHead
        if !head.alignedDataMatrices.isEmpty { return head.alignedDataMatrices }
        return analysis.upstreamMatrix(of: head).map { [$0] } ?? []
    }

    /// Whether the data PAUP* reads is DNA or RNA: a step matrix can then be used. (False
    /// while no data is connected.)
    var dataHasFourBases: Bool {
        let matrices = sessionMatrices
        return !matrices.isEmpty && matrices.allSatisfy { $0.dataType.hasFourBases }
    }

    /// Whether the data PAUP* reads is RNA: the fourth base is then U.
    var dataIsRNA: Bool {
        let matrices = sessionMatrices
        return !matrices.isEmpty && matrices.allSatisfy { $0.dataType == .RNA }
    }

    /// The tools of the session this tool is in, in the order PAUP* does them.
    var session: [Parsimony] {
        var tools = [sessionHead]
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(tools[0])]
        while let next = tools.last?.sessionNext, seen.insert(ObjectIdentifier(next)).inserted { tools.append(next) }
        return tools
    }

    /// The tools before this one in the session, in the order PAUP* does them.
    var earlierTools: [Parsimony] {
        let tools = session
        guard let index = tools.firstIndex(where: { $0 === self }) else { return [] }
        return Array(tools[..<index])
    }

    /// The settings of the Assumptions tools before this one in the session, in the order
    /// PAUP* does them: PAUP* still has the model they set.
    var earlierOptions: [PaupOptions] {
        return earlierTools.filter { $0.setsAssumptions }.map { $0.options }
    }

    /// The settings of the Assumptions tools before this one whose model PAUP* has judged
    /// trees by when it comes to this tool: a search or a score follows them. The parameters
    /// they set to be estimated have estimates, which this tool can take ("Previous").
    var earlierEstimatingOptions: [PaupOptions] {
        let earlier = earlierTools
        return earlier.indices.filter { index in
            guard earlier[index].setsAssumptions else { return false }
            if earlier[index].evaluatesTrees { return true }
            // (judged by this model: before the next Assumptions tool sets another)
            for later in earlier[(index + 1)...] {
                if later.setsAssumptions { return false }
                if later.evaluatesTrees { return true }
            }
            return false
        }.map { earlier[$0].options }
    }

    /// The Assumptions tool whose criterion and model PAUP* works by when it does what this
    /// tool asks: the tool itself, or the nearest one before it in the session.
    var assumptionsTool: Parsimony? {
        if setsAssumptions { return self }
        return earlierTools.last { $0.setsAssumptions }
    }

    /// The part of the distance settings that is this tool's to set. A Distance Matrix tool
    /// sets how the distances are calculated, and no other tool does. A Criterion tool sets
    /// how a tree is judged by them. (The tool of an older document that was not divided sets both.)
    var distancePart: PaupOptions.DistancePart {
        if task == .distanceMatrix { return .measure }
        if task == .assumptions { return .tree }
        return .all
    }

    /// The Distance Matrix tool whose distances PAUP* holds when it comes to this tool.
    var distanceMatrixTool: Parsimony? {
        return distancesSource ?? earlierTools.last { $0.task == .distanceMatrix }
    }

    /// Whether the tool works on a distance matrix and is given none: no green star arrow comes
    /// to it from a Distance Matrix tool.
    var lacksDistances: Bool {
        return takesDistances && distancesSource == nil
    }

    /// The criterion PAUP* works by when it does what this tool asks, if one is set.
    var criterion: Int? { return assumptionsTool?.options.criterion }

    /// What the tool asks of PAUP*, as a step of its session.
    var step: PaupStep {
        switch task {
        case .assumptions?: return PaupStep(options: options, kind: .assumptions, distancePart: distancePart)
        case .distanceMatrix?: return PaupStep(options: options, kind: .distances)
        case .some: return PaupStep(options: options, givenTrees: givenTrees, kind: .action(criterion: criterion ?? options.criterion))
        case nil: return PaupStep(options: options, givenTrees: givenTrees)
        }
    }

    /// Why the last run of the session failed, if it did: the tool PAUP* stopped at, and what
    /// PAUP* said.
    var sessionProblem: String? {
        let tools = session
        guard let index = tools.firstIndex(where: { $0.paupProblem != nil }), let problem = tools[index].paupProblem else { return nil }
        return tools.count == 1 ? "PAUP* stopped: \(problem)" : "PAUP* stopped at tool \(index + 1) of the \(tools.count) of the session: \(problem)"
    }

    /// The alignments PAUP* reads for this tool, the first of its session. The subsets of a
    /// Partition tool that is connected to the tool are not read one by one: the alignment they
    /// were cut from is read whole, with the subsets as a character partition (named "subsets"),
    /// so that PAUP* does one analysis of all of its sites and its settings can use the partition.
    func dataForPaup(_ data: [DataMatrix]) -> (data: [DataMatrix], sets: [String: String], subsets: [String: [String]]) {
        var read = data
        var sets: [String: String] = [:]
        var subsets: [String: [String]] = [:]
        for arrow in analysis.arrows where arrow.type == .alignedData && arrow.to === self {
            guard let partition = arrow.from as? DataPartition else { continue }
            let whole = partition.wholeAlignments(inPlaceOf: read)
            read = whole.data
            sets.merge(whole.sets) { first, _ in first }
            subsets.merge(whole.subsets) { first, _ in first }
        }
        return (read, sets, subsets)
    }

    /// Run the session this tool is in, from its first tool. Each tool takes the trees PAUP*
    /// held when its part was done. `finished` is told whether every tool got trees.
    func runSession(finished: ((Bool) -> Void)? = nil) throws {
        let tools = session
        try tools[0].createTrees(for: tools, data: tools[0].alignedDataMatrices, finished: finished)
    }
    
    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(options, forKey: Key.options.rawValue)
        coder.encode(paupOutput, forKey: Key.paupOutput.rawValue)
        coder.encode(distanceMatrices.map { $0.tabText }, forKey: "paupDistanceTables")
        coder.encode(distanceMatrices.map { $0.title }, forKey: "paupDistanceTitles")
        if let task = task { coder.encode(task.rawValue, forKey: Key.task.rawValue) }
        else if !isCombined { coder.encode(-1, forKey: Key.task.rawValue) }
    }
    
    
    func createTreesWithPaup (_ data: [DataMatrix], options: PaupOptions, finished: ((Bool) -> Void)? = nil) throws {
        try createTrees(for: [self], data: data, finished: finished)
    }

    /// Run PAUP* once for a number of tools, of which this is the first: PAUP* reads the data,
    /// and does what each tool asks in turn.
    private func createTrees(for tools: [Parsimony], data: [DataMatrix], finished: ((Bool) -> Void)?) throws {

        // PAUP* is the user's own copy: until it has been chosen (in Settings), the tool is locked
        guard PaupLocation.isAvailable else { throw RunBinaryError.launchPathError }

        let paup = RunPaup()
        runningPaup = paup
        // (in a loop, every tool of the session adds to its earlier searches if the first does)
        for tool in tools.dropFirst() { tool.addsToEarlierSearches = addsToEarlierSearches }

        // Only the tool PAUP* is working for shows that it is working: the first, and then each
        // in turn as PAUP* is seen to have done the one before it.
        for tool in tools { tool.showWorking(false) }
        tools[0].showWorking(true)
        var working = 0
        let steps = tools.map { $0.step }
        let watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            let done = min(paup.stepsDone(of: steps), tools.count - 1)
            guard done > working else { return }
            tools[working].showWorking(false)
            working = done
            tools[working].showWorking(true)
        }

        let completionHandler = {

            [unowned self] in

            watch.invalidate()
            // a search that was stopped gives no trees: what PAUP* left is of an earlier search, or unfinished
            let wasStopped = paup.wasStopped
            if self.runningPaup === paup { self.runningPaup = nil }
            DispatchQueue.global(qos: .background).async {
                // (a search that found nothing leaves no file of trees)
                let found: [[Tree]] = tools.indices.map { step in
                    wasStopped ? [] : steps[step].kept((try? TreeFileReader.trees(at: paup.treesURL(ofStep: step, of: tools.count), unrootingAsMarked: true)) ?? [])
                }
                let distances: [[PaupDistanceMatrix]] = tools.indices.map { step in
                    tools[step].task == .distanceMatrix && !wasStopped ? paup.distances(ofStep: step) : []
                }
                let printed = paup.output(ofSteps: tools.count)
                let reached = paup.reached(ofSteps: tools.count)
                DispatchQueue.main.async {
                    for (index, (tool, trees)) in zip(tools, found).enumerated() {
                        if !trees.isEmpty { tool.take(trees) }
                        tool.wasNotReached = !reached[index] && !wasStopped
                        tool.wasReached = reached[index]
                        tool.paupOutput = printed[index]
                        if tool.task == .distanceMatrix { tool.distanceMatrices = distances[index] }
                        tool.showWorking(false)
                    }
                    // (a tool that only sets assumptions passes on no trees: it is done if PAUP* got past it)
                    let succeeded = !zip(steps, found).contains { $0.0.savesTrees && $0.1.isEmpty }
                        && !tools.contains { $0.paupProblem != nil } && !reached.contains(false)
                    if !succeeded, finished == nil, !wasStopped {
                        self.runReadDataAlert(informativeText: "Tree data output from paup could not be read")
                    }
                    finished?(succeeded)
                }
            }

        }

        do {
            let read = tools[0].dataForPaup(data)
            paup.setsBlocks = read.sets
            paup.subsetNames = read.subsets
            try paup.runPaupOnDirectory(dataMatrices: read.data, steps: steps, completion: completionHandler)
        } catch {
            watch.invalidate()
            tools[0].showWorking(false)
            if runningPaup === paup { runningPaup = nil }
            throw error
        }
    }
    

    
    /// Holds the trees PAUP* found, and gives them to the Tree Sets connected to the tool, in
    /// place of those of an earlier search.
    ///
    /// The trees of one search stand for one result, and share a weight of 1: a search that
    /// finds three equally parsimonious trees gives each a weight of a third. In a loop (a
    /// search of each bootstrap replicate), the trees of every pass are kept, and each pass
    /// counts the same however many trees it found.
    func take(_ newTrees: [Tree]) {
        for tree in newTrees { tree.weight = 1 / Double(newTrees.count) }
        if addsToEarlierSearches {
            searchSizes = (searchSizes.reduce(0, +) == trees.count ? searchSizes : [trees.count]) + [newTrees.count]
            trees += newTrees
        } else {
            searchSizes = [newTrees.count]
            trees = newTrees
        }
        for connection in analysis.arrows where connection.from === self {
            (connection.to as? TreeSet)?.replaceTrees(from: self, with: trees)
        }
    }

    /// Whether the tool shows that PAUP* is working for it now. In a session, one tool does at
    /// a time: the one whose part PAUP* is on.
    private(set) var showsWorking = false

    fileprivate func showWorking(_ working: Bool) {
        guard working != showsWorking else { return }
        showsWorking = working
        if working { delegate?.startProgressIndicator() } else { delegate?.endProgressIndicator() }
    }

    /// The search that is being made, if one is.
    private var runningPaup: RunPaup?

    /// Whether PAUP* is searching for this tool now.
    var isSearching: Bool { return sessionHead.runningPaup != nil }

    /// Stop the search that is being made, by ending PAUP*. The tool keeps the trees it held.
    func cancel() {
        sessionHead.runningPaup?.stop()
    }

    /// Whether the trees of the next search are added to those the tool holds: from the second
    /// pass of a loop on. Otherwise they take their place.
    var addsToEarlierSearches = false

    /// Forget the trees of an earlier run, here and in the Tree Sets the tool gives them to.
    func clearResults() {
        // (before what PAUP* printed is cleared: the page that shows it is then drawn anew)
        wasNotReached = false
        wasReached = false
        paupOutput = ""
        if !distanceMatrices.isEmpty { distanceMatrices = [] }
        trees = []
        searchSizes = []
        addsToEarlierSearches = false
    }

    /// How many trees each search gave, in order.
    private(set) var searchSizes: [Int] = []

//    MARK: -- Resolve State on Execution
    
    func execute() {
        do {
            try runSession()
        } catch  {
            for tool in session { tool.delegate?.endProgressIndicator() }
            if !PaupLocation.isAvailable { PaupLocation.showLockedAlert() }
        }
    }

}




// MARK: - How a PAUP* Tool is drawn

/// How a PAUP* Tool is drawn in the workspace. The tool in the strip of tools is the plain
/// icon of PAUP*. A tool of an analysis shows what it does: a mark for its task is drawn on
/// the icon, and a caption under it names the task and, where it matters, the criterion.
enum PaupTaskIcon {

    /// The name of the symbol that stands for the task of a tool, if it has one.
    static func symbolName(for tool: Parsimony) -> String? {
        if tool.task == .assumptions { return "slider.horizontal.3" }
        if tool.task == .distanceMatrix { return "tablecells" }
        if tool.task == nil && !tool.isCombined { return nil }
        return symbolName(for: tool.options)
    }

    /// What is written under a tool: its task, and the criterion PAUP* works by when it does it.
    static func caption(for tool: Parsimony) -> String {
        let names = ["parsimony", "distance", "likelihood"]
        let criterion = tool.criterion.map { " (" + names[min(max($0, 0), 2)] + ")" } ?? ""
        switch tool.task {
        case nil: return tool.isCombined ? caption(for: tool.options) : "Choose a task"
        case .assumptions?: return "Criterion" + criterion
        case .distanceMatrix?: return "Distances (" + String(describing: PaupOptions.DSDistance(rawValue: tool.options.dsDistance) ?? .JC) + ")"
        case .neighborJoining?: return "NJ tree"
        case .evaluate?: return "Score" + criterion
        case .search?:
            switch PaupOptions.SearchMethod(rawValue: tool.options.searchMethod) {
            case .exhaustive?: return "Exhaustive" + criterion
            case .branchAndBound?: return "B&B" + criterion
            default: return "Heuristic" + criterion
            }
        }
    }

    /// The tool tip of a tool: its task, and under it what the tool does in the session.
    static func toolTip(for tool: Parsimony) -> String {
        let names = ["parsimony", "distance", "likelihood"]
        let criterion = tool.criterion.map { names[min(max($0, 0), 2)] }
        let by = criterion.map { " by the \($0) criterion" } ?? ""
        switch tool.task {
        case nil:
            if tool.isCombined { return "PAUP* Tool: " + caption(for: tool.options) }
            return "PAUP* Tool: no task\nPress the i button to choose what the tool does."
        case .assumptions?:
            return "PAUP* Tool: Criterion\nSets the criterion\(criterion.map { " (\($0))" } ?? "") and its settings\nfor the PAUP* tools after it."
        case .distanceMatrix?:
            let measure = String(describing: PaupOptions.DSDistance(rawValue: tool.options.dsDistance) ?? .JC)
            return "PAUP* Tool: Distance Matrix\nCalculates the \(measure) distances between the sequences,\nfor the PAUP* tools after it."
        case .neighborJoining?:
            return "PAUP* Tool: Neighbor Joining\nMakes a tree by neighbor joining from the distances\nof the Distance Matrix tool before it."
        case .evaluate?:
            return "PAUP* Tool: Evaluate Trees\nScores the trees PAUP* holds\(by),\nand estimates the parameters that are set to Estimate."
        case .search?:
            let how: String
            switch PaupOptions.SearchMethod(rawValue: tool.options.searchMethod) {
            case .exhaustive?: how = "Looks at every tree for the best one"
            case .branchAndBound?: how = "Finds the best tree by branch and bound"
            default: how = "Looks for the best tree with a heuristic search"
            }
            return "PAUP* Tool: Tree Search\n\(how)\(by)."
        }
    }

    /// The name of the image that is the whole icon of a tool, for the tasks that have an image
    /// of their own. A tool with no task has the icon of PAUP*, and a tool of an older document
    /// that was not divided has that icon with a mark on it.
    static func imageName(for tool: Parsimony) -> String? {
        switch tool.task {
        case .neighborJoining?: return "paupneighborjoining"
        case .distanceMatrix?: return "paupdistance"
        case .search?: return "paupsearch"
        case .evaluate?: return "paupevaluate"
        // (an Assumptions tool has the image of its criterion; that of parsimony is the image
        // that was the image of the PAUP* Tool)
        case .assumptions?:
            switch PaupOptions.Criteria(rawValue: tool.options.criterion) {
            case .distance?: return "paupdistancemethod"
            case .likelihood?: return "paupml"
            default: return "paupparsimony"
            }
        default: return nil
        }
    }

    /// The icon of a tool: the plain icon of PAUP* until its task is chosen.
    static func image(base: NSImage, tool: Parsimony) -> NSImage {
        if let name = imageName(for: tool), let own = NSImage(named: name) { return own }
        guard let symbol = symbolName(for: tool) else { return base }
        return image(base: base, symbolName: symbol)
    }

    /// The name of the symbol that stands for a task.
    static func symbolName(for options: PaupOptions) -> String {
        switch PaupOptions.SearchMethod(rawValue: options.searchMethod) {
        case .neighborJoining?: return "point.3.connected.trianglepath.dotted"
        case .stepwiseAddition?: return "plus.circle"
        case .score?: return "sum"
        case .exhaustive?: return "square.grid.3x3"
        case .branchAndBound?: return "scissors"
        default: return "magnifyingglass"
        }
    }

    /// What is written under the tool.
    static func caption(for options: PaupOptions) -> String {
        let criterion = ["parsimony", "distance", "likelihood"][min(max(options.criterion, 0), 2)]
        switch PaupOptions.SearchMethod(rawValue: options.searchMethod) {
        case .neighborJoining?: return "NJ tree"
        case .stepwiseAddition?: return "Stepwise tree (\(criterion))"
        case .score?: return "Score (\(criterion))"
        case .exhaustive?: return "Exhaustive (\(criterion))"
        case .branchAndBound?: return "B&B (\(criterion))"
        default: return "Heuristic (\(criterion))"
        }
    }

    /// The icon of PAUP* with the mark of the task on it: a white disc in the middle, with the
    /// symbol of the task.
    static func image(base: NSImage, options: PaupOptions) -> NSImage {
        return image(base: base, symbolName: symbolName(for: options))
    }

    static func image(base: NSImage, symbolName: String) -> NSImage {
        let size = NSSize(width: 256, height: 256)
        return NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            let disc = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2)
            NSColor(calibratedWhite: 1, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: disc).fill()
            NSColor(calibratedRed: 0.13, green: 0.33, blue: 0.56, alpha: 1).setStroke()
            let ring = NSBezierPath(ovalIn: disc)
            ring.lineWidth = rect.width * 0.02
            ring.stroke()
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width * 0.3, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(calibratedRed: 0.13, green: 0.33, blue: 0.56, alpha: 1)]))
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let box = disc.insetBy(dx: disc.width * 0.17, dy: disc.height * 0.17)
                let scale = min(box.width / symbol.size.width, box.height / symbol.size.height)
                let drawn = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                symbol.draw(in: NSRect(x: box.midX - drawn.width / 2, y: box.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            }
            return true
        }
    }
}


// MARK: - Older documents

extension Analysis {

    /// In a document that was saved when one PAUP* Tool set the criterion and searched, each
    /// such tool is made into an Assumptions tool and, after it, a tool with the task that was
    /// its search. The tools are then set out anew, to make room for the new ones. Returns
    /// whether there were any.
    @discardableResult
    func dividePaupToolsOfAnOlderDocument() -> Bool {
        let combined = tools.compactMap { $0 as? Parsimony }.filter { $0.isCombined }
        for tool in combined { tool.divideCombinedTool() }
        let fitted = fitPaupArrowsToWhatTheyCarry()
        guard !combined.isEmpty else { return fitted }
        for (tool, frame) in tidyToolFrames() { tool.frameOnCanvas = frame }
        return true
    }

    /// In a document that was saved when one kind of arrow joined the PAUP* Tools of a session
    /// and carried everything, the arrows are made to say what they carry. The arrow out of a
    /// Distance Matrix tool carries the distance matrix. A tool that works on a distance matrix
    /// gets an arrow from the Distance Matrix tool of its session, and a tool that works on an
    /// alignment gets one from the tool that gave the session its alignment. Returns whether
    /// anything was changed.
    @discardableResult
    func fitPaupArrowsToWhatTheyCarry() -> Bool {
        let paupTools = tools.compactMap { $0 as? Parsimony }.filter { $0.task != nil }
        guard !paupTools.isEmpty else { return false }
        var changed = false
        for arrow in arrows where arrow.type == .paupSession && (arrow.from as? Parsimony)?.task == .distanceMatrix {
            arrow.type = .paupDistances
            changed = true
        }
        // (a Criterion tool gives its criterion to a tool that searches for or evaluates trees.
        // An arrow from a Criterion tool to any other tool, which did nothing useful, is taken out.)
        for arrow in arrows where arrow.type == .paupSession && (arrow.from as? Parsimony)?.task == .assumptions {
            arrow.type = .paupCriterion
            changed = true
        }
        let before = arrows.count
        arrows.removeAll { arrow in
            guard arrow.type == .paupCriterion else { return false }
            let task = (arrow.to as? Parsimony)?.task
            return task != .search && task != .evaluate
        }
        if arrows.count != before { changed = true }
        // (the tools as they are joined now, before arrows are added)
        let sessions = paupTools.map { (tool: $0, earlier: $0.earlierTools) }
        var added: [Connection] = []
        for (tool, earlier) in sessions {
            if tool.takesDistances, tool.distancesSource == nil, let distances = earlier.last(where: { $0.task == .distanceMatrix }) {
                added.append(Connection(to: tool, from: distances, type: .paupDistances, checked: false))
            }
            if tool.takesAlignment, tool.alignmentSource == nil, let source = earlier.first?.alignmentSource {
                added.append(Connection(to: tool, from: source, type: .alignedData, checked: false))
                if let head = earlier.first {
                    tool.alignedDataMatrices = head.alignedDataMatrices
                    tool.unalignedDataMatrices = head.unalignedDataMatrices
                }
            }
        }
        arrows.append(contentsOf: added)
        // the inlets and outlets of the tools as they are now, with those the arrows use marked
        let stale = paupTools.filter { tool in
            // (an outlet for a distance matrix is there once for each arrow, and once more)
            var outletsNow: [ConnectorType] = []
            for outlet in tool.outlets where outletsNow.last != outlet.type { outletsNow.append(outlet.type) }
            let wanted = Parsimony.connectorTypes(of: tool)
            return tool.inlets.map { $0.type } != wanted.inlets || outletsNow != wanted.outlets
        }
        guard changed || !added.isEmpty || !stale.isEmpty else { return false }
        for tool in paupTools { tool.remakeConnectors() }
        return true
    }
}
