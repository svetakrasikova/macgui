//
//  TreeSet.swift
//  macgui
//
//  Created by Svetlana Krasikova on 9/11/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TreeSet: DataTool {
    
    enum Key: String {
        
        case unconnected = "unconnected inlet"
        case treeSourceMap
        case sources
    }
    
    override var dataToolType: DataTool.DataToolType {
        return .treeData
    }
    
    var treeSourcesMap: [Int] = []
    @objc dynamic var sources: [TreeSource] = [TreeSource()]
    
    // MARK: - Outgroup and rooting
    
    /// The outgroup chosen on this tool, in place of the one that comes from
    /// the tools before it. Empty if none was chosen here.
    var outgroupOverride: [String] = [] {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }
    
    /// Whether a root the trees have of their own (from a molecular clock,
    /// say) is set aside, and the trees are rooted on the outgroup instead.
    @objc dynamic var ignoresRootOfTrees: Bool = false {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }
    
    /// The outgroup that comes from the tools before this one: that of the data the trees are of.
    var upstreamOutgroup: [String]? {
        return analysis.upstreamOutgroup(of: self)
    }
    
    /// The outgroup of the trees: the one chosen here, or the one from the
    /// tools before this one, or else the first taxon. It is what the tools
    /// after this one use.
    var outgroup: [String] {
        let taxa = trees.first?.taxonNames ?? []
        let chosen = taxa.isEmpty ? outgroupOverride : outgroupOverride.filter { taxa.contains($0) }
        if !chosen.isEmpty { return chosen }
        if let upstream = upstreamOutgroup {
            let known = taxa.isEmpty ? upstream : upstream.filter { taxa.contains($0) }
            if !known.isEmpty { return known }
        }
        // the first taxon of the data, or failing that of the trees
        if let first = analysis.upstreamMatrix(of: self)?.getActiveTaxaNames().first, taxa.isEmpty || taxa.contains(first) { return [first] }
        return taxa.first.map { [$0] } ?? []
    }
    
    /// Whether the trees are shown, and summarized, with the root they have
    /// of their own: if they have one, and it has not been set aside.
    var keepsRootOfTrees: Bool {
        return !ignoresRootOfTrees && (trees.first?.isRooted ?? false)
    }
    
    /// A tree as it is to be shown. A tree with a root of its own keeps it
    /// (a molecular clock says where the root is), unless that root has been
    /// set aside; a tree without one is rooted on the outgroup.
    func displayTree(_ tree: Tree) -> Tree {
        if tree.isRooted && !ignoresRootOfTrees { return tree }
        return tree.rooted(onOutgroup: outgroup)
    }
    
    // MARK: - Burn-in
    
    /// The first part of each run is burn-in: its trees are kept, and shown
    /// as such in the viewer, but are not passed on to a Tree Set Summary tool.
    @objc dynamic var burninFraction: Double = 0.1 {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    /// For each tree, whether it is in the burn-in of its run. The trees of a
    /// source that is not known to be of several runs are taken as one run.
    var burninFlags: [Bool] {
        var flags = Array(repeating: false, count: trees.count)
        let fraction = min(max(burninFraction, 0.0), 1.0)
        guard fraction > 0, !trees.isEmpty else { return flags }
        for run in runStretches {
            let discarded = Int((Double(run.length) * fraction).rounded(.down))
            for index in run.start..<(run.start + discarded) { flags[index] = true }
        }
        return flags
    }

    // MARK: - The run that is passed on

    /// Which run of a chain is passed on to the tools after this one: 0 for all of them, or
    /// the number of one run (1 for the first). A number beyond the runs there are stands for
    /// all of them. The trees of the other runs are kept, and shown in the viewer.
    @objc dynamic var passedRun: Int = 0 {
        didSet { if passedRun != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The run that is passed on, as its place among the runs; nil if all of them are.
    var chosenRun: Int? {
        return passedRun >= 1 && passedRun <= runStretches.count ? passedRun - 1 : nil
    }

    /// The runs that are passed on: all of them, or the one that was chosen.
    var passedStretches: [(start: Int, length: Int)] {
        let runs = runStretches
        return passedRun >= 1 && passedRun <= runs.count ? [runs[passedRun - 1]] : runs
    }

    /// For each tree, whether it is of a run that is not passed on. (None is, if all runs are.)
    var leftOutFlags: [Bool] {
        var flags = Array(repeating: false, count: trees.count)
        guard let chosen = chosenRun else { return flags }
        for (index, run) in runStretches.enumerated() where index != chosen {
            for tree in run.start..<(run.start + run.length) { flags[tree] = true }
        }
        return flags
    }

    /// Says of a tree, by its place in the list, which run it is of and where it is in that
    /// run (both from 1), and how long the run is; nil for a tree of no run, or if there is
    /// but one run. Worked out once, for a viewer that asks of every tree it comes to.
    var runPlaces: (Int) -> (run: Int, place: Int, length: Int)? {
        let runs = runStretches
        guard runs.count > 1 else { return { _ in nil } }
        return { index in
            guard let run = runs.firstIndex(where: { index >= $0.start && index < $0.start + $0.length }) else { return nil }
            return (run + 1, index - runs[run].start + 1, runs[run].length)
        }
    }

    /// Gives the place in the list of the tree at a place (from 1) in a run (from 1); a place past
    /// the end of the run is its last tree. Nil if there is no such run, or but one run.
    var indexOfRunPlace: (Int, Int) -> Int? {
        let runs = runStretches
        guard runs.count > 1 else { return { _, _ in nil } }
        return { run, place in
            guard run >= 1, run <= runs.count, runs[run - 1].length > 0 else { return nil }
            return runs[run - 1].start + min(max(place, 1), runs[run - 1].length) - 1
        }
    }

    /// The runs there are, in words: "2 runs of 1001 trees each". Nil unless there are several.
    var runsDescription: String? {
        let lengths = runStretches.map { $0.length }
        guard lengths.count > 1 else { return nil }
        if Set(lengths).count == 1 { return "\(lengths.count) runs of \(lengths[0]) \(lengths[0] == 1 ? "tree" : "trees") each" }
        let listed = lengths.count <= 6 ? lengths.dropLast().map { String($0) }.joined(separator: ", ") + " and \(lengths[lengths.count - 1])"
                                        : "\(lengths.min() ?? 0) to \(lengths.max() ?? 0)"
        return "\(lengths.count) runs of \(listed) trees"
    }

    /// The trees of each run that is passed on, without its burn-in: what a Diagnose tool compares.
    var summarizedRuns: [[Tree]] {
        let fraction = min(max(burninFraction, 0.0), 1.0)
        return passedStretches.map { run in
            let discarded = Int((Double(run.length) * fraction).rounded(.down))
            return Array(trees[(run.start + discarded)..<(run.start + run.length)])
        }
    }

    /// The runs of chains, as stretches of the list of trees. (The trees of a search are not among them.)
    var runStretches: [(start: Int, length: Int)] {
        guard !trees.isEmpty else { return [] }
        var runs: [(start: Int, length: Int)] = []
        let starts = treeSourcesMap.count == trees.count ? treeSourcesMap.indices.filter { treeSourcesMap[$0] != 0 } : []
        if starts.first == 0 {
            for (n, start) in starts.enumerated() {
                let length = (n + 1 < starts.count ? starts[n + 1] : trees.count) - start
                let source = sources.first { $0.hashVal == treeSourcesMap[start] && $0.count == length }
                // the trees of a search are not samples of a chain: none of them is burn-in
                if source?.tool is Parsimony { continue }
                if let lengths = source?.runLengths, lengths.reduce(0, +) == length, !lengths.isEmpty {
                    var offset = start
                    for run in lengths {
                        runs.append((offset, run))
                        offset += run
                    }
                } else {
                    runs.append((start, length))
                }
            }
        } else {
            runs = [(0, trees.count)]
        }
        return runs
    }
    
    /// The trees that are passed on (without the burn-in of each run, and without the runs that
    /// are not passed on), each with where it came from and its place there (from 0): "run 2"
    /// for a tree of the second run of a chain, the name of the tool or file for a tree of
    /// another tool when the set has trees of several. The origin is empty if all the trees of
    /// the set have one origin.
    var treesByOrigin: [(origin: String, place: Int, tree: Tree)] {
        guard !trees.isEmpty else { return [] }
        var stretches: [(start: Int, length: Int, origin: String)] = []
        let starts = treeSourcesMap.count == trees.count ? treeSourcesMap.indices.filter { treeSourcesMap[$0] != 0 } : []
        if starts.first == 0 {
            var run = 0
            for (n, start) in starts.enumerated() {
                let length = (n + 1 < starts.count ? starts[n + 1] : trees.count) - start
                let source = sources.first { $0.hashVal == treeSourcesMap[start] && $0.count == length }
                let name = source?.tool.map { CompareTrees.name(of: $0) } ?? source?.key ?? ""
                // (the trees of a search are not those of a run of a chain)
                if source?.tool is Parsimony {
                    stretches.append((start, length, starts.count > 1 ? name : ""))
                } else if let lengths = source?.runLengths, lengths.reduce(0, +) == length, lengths.count > 1 {
                    var offset = start
                    for runLength in lengths {
                        run += 1
                        stretches.append((offset, runLength, starts.count > 1 && !name.isEmpty ? "\(name), run \(run)" : "run \(run)"))
                        offset += runLength
                    }
                } else {
                    run += 1
                    stretches.append((start, length, starts.count > 1 ? (name.isEmpty ? "run \(run)" : name) : ""))
                }
            }
        } else {
            stretches = [(0, trees.count, "")]
        }
        let burnin = burninFlags, leftOut = leftOutFlags
        var result: [(origin: String, place: Int, tree: Tree)] = []
        for stretch in stretches {
            for index in stretch.start..<(stretch.start + stretch.length) where !burnin[index] && !leftOut[index] {
                result.append((stretch.origin, index - stretch.start, trees[index]))
            }
        }
        return result
    }

    /// The trees without the burn-in of each run, and without the runs that are not passed on:
    /// those that are summarized.
    var summarizedTrees: [Tree] {
        let burnin = burninFlags, leftOut = leftOutFlags
        return trees.indices.filter { !burnin[$0] && !leftOut[$0] }.map { trees[$0] }
    }
    
    // MARK: - The trees of several variables

    /// The trees an analysis sampled for each of several variables (a tree for each gene, say),
    /// each by the name of its variable. They are held beside the trees of the set, for a model
    /// that takes them; the set itself shows the trees of the first.
    var traces: [TreeTrace] = [] {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// The trees of a trace without the burn-in of each run.
    func summarizedTrees(of trace: TreeTrace) -> [Tree] {
        let fraction = min(max(burninFraction, 0.0), 1.0)
        let lengths = trace.runLengths.reduce(0, +) == trace.trees.count && !trace.runLengths.isEmpty ? trace.runLengths : [trace.trees.count]
        var kept: [Tree] = []
        var start = 0
        let chosen = passedRun >= 1 && passedRun <= lengths.count ? passedRun - 1 : nil
        for (index, length) in lengths.enumerated() {
            let discarded = Int((Double(length) * fraction).rounded(.down))
            if chosen == nil || chosen == index { kept.append(contentsOf: trace.trees[(start + discarded)..<(start + length)]) }
            start += length
        }
        return kept
    }

    func emptyTreeSet () {
        sources.removeAll()
        treeSourcesMap.removeAll()
        trees.removeAll()
    }
    
    /// Start afresh for a run of the analysis: the trees that tools of the run gave before are
    /// dropped, whatever is known of where they came from. The trees of tools that hold their
    /// own (a Read Tree tool) are taken from those tools again.
    ///
    /// `isEmptied` says of which tools the trees are dropped. Without it, they are the tools that
    /// make trees when they are run.
    func emptyForRun(isEmptied: ((DataTool) -> Bool)? = nil) {
        let feeders = analysis.arrows.filter { $0.to === self }.compactMap { $0.from as? DataTool }
        let isEmptied = isEmptied ?? { $0 is MCMC || $0 is Parsimony || $0 is Simulate }
        trees = []
        treeSourcesMap = []
        traces = []
        sources = []
        for feeder in feeders {
            let held = isEmptied(feeder) ? [] : feeder.trees
            trees.append(contentsOf: held)
            addTreeSource(tool: feeder, key: feeder.description, count: held.count)
        }
        if sources.isEmpty { sources = [TreeSource()] }
    }

    func removeTreeSource(hash: Int) {
        
        var sourceToRemove: TreeSource?
        var index: Int?
        
        for (i,s) in sources.enumerated() {
            if s.hashVal == hash {
                sourceToRemove = s
                index = i
                break
            }
        }
        guard let i = index, let source = sourceToRemove else { return }
        if sources[i].tool != nil {
            sources[i] = TreeSource()
        }
        else {
            sources.remove(at: i)
        }
        
        if let firstTreeIndex = treeSourcesMap.firstIndex(of: hash){
            let lastTreeIndex = firstTreeIndex + source.count
            treeSourcesMap.removeSubrange(firstTreeIndex..<lastTreeIndex)
            trees.removeSubrange(firstTreeIndex..<lastTreeIndex)
        }
        
    }
    
    
    func emptyTreeSource(hash: Int) {
        
        var sourceToEmpty: TreeSource?
        
        for s in sources {
            if s.hashVal == hash {
                sourceToEmpty = s
                break
            }
        }
        
        guard let source = sourceToEmpty, source.tool != nil else { return }
        
        
        if let firstTreeIndex = treeSourcesMap.firstIndex(of: hash){
            let lastTreeIndex = firstTreeIndex + source.count
            treeSourcesMap.removeSubrange(firstTreeIndex..<lastTreeIndex)
            trees.removeSubrange(firstTreeIndex..<lastTreeIndex)
        }
        
        source.count = 0

    }
    
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        
        super.init(name: ToolType.treeset.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
        self.inlets = [Connector(type: .treedata)]
        self.outlets = [Connector(type: .orange), Connector(type: .treedata), Connector(type: .treeDiagnosis)]
    }
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        treeSourcesMap = aDecoder.decodeObject(forKey: Key.treeSourceMap.rawValue) as? [Int] ?? []
        sources = aDecoder.decodeObject(forKey: Key.sources.rawValue) as? [TreeSource] ?? [TreeSource()]
        outgroupOverride = aDecoder.decodeObject(forKey: "outgroupOverride") as? [String] ?? []
        ignoresRootOfTrees = aDecoder.decodeBool(forKey: "ignoresRootOfTrees")
        traces = aDecoder.decodeObject(forKey: "traces") as? [TreeTrace] ?? []
        if aDecoder.containsValue(forKey: "burninFraction") {
            burninFraction = aDecoder.decodeDouble(forKey: "burninFraction")
        }
        passedRun = aDecoder.decodeInteger(forKey: "passedRun")
        renewSourceKeys()
        // (a Tree Set saved before its trees could be given to a Model Tool has no outlet for them)
        if !outlets.contains(where: { $0.type == .treedata }) { outlets.append(Connector(type: .treedata)) }
        // (nor, saved before there were Diagnose tools, one for those)
        outlets = Connector.withTreeDiagnosis(outlets)
        if !outlets.contains(where: { $0.type == .treeDiagnosis }) { outlets.append(Connector(type: .treeDiagnosis)) }
    }
    
    /// Which trees came from which tool is kept by a key made from the tool as
    /// it is in memory, and by numbers worked out from that key. Neither means
    /// anything once the document has been closed and opened again: the tool
    /// has another key then, and the Tree Set would no longer know the trees
    /// as that tool's, and keep them when the tool sent new ones. So after a
    /// document is read, the keys are made anew from the tools as they are
    /// now, and the trees are matched to them again.
    private func renewSourceKeys() {
        for source in sources {
            if let tool = source.tool { source.key = tool.description }
        }
        // the trees of a source are together, the first of them marked in the map
        let starts = treeSourcesMap.indices.filter { treeSourcesMap[$0] != 0 }
        var remaining = sources.filter { $0.count > 0 }
        var renewed = Array(repeating: 0, count: treeSourcesMap.count)
        var matched = treeSourcesMap.count == trees.count && (trees.isEmpty || starts.first == 0)
            && Set(remaining.map { $0.key }).count == remaining.count
        if matched {
            for (n, start) in starts.enumerated() {
                let length = (n + 1 < starts.count ? starts[n + 1] : treeSourcesMap.count) - start
                guard let index = remaining.firstIndex(where: { $0.count == length }) else {
                    matched = false
                    break
                }
                renewed[start] = remaining[index].hashVal
                remaining.remove(at: index)
            }
            matched = matched && remaining.isEmpty
        }
        if matched {
            treeSourcesMap = renewed
            return
        }
        // What was saved does not add up (as in a document that gathered the
        // trees of several runs because of this very fault). All the trees are
        // taken to be those of the tool that is connected, so that its next
        // run replaces them.
        let owner = sources.first { $0.tool != nil }
        let key = owner?.key ?? "trees"
        sources = [TreeSource(count: trees.count, source: owner?.tool, key: key)]
        treeSourcesMap = trees.isEmpty ? [] : [key.hashValue] + Array(repeating: 0, count: trees.count - 1)
        if trees.isEmpty && owner == nil { sources = [TreeSource()] }
    }
    
    override func encode(with aCoder: NSCoder) {
        super.encode(with: aCoder)
        aCoder.encode(treeSourcesMap, forKey: Key.treeSourceMap.rawValue)
        aCoder.encode(sources, forKey: Key.sources.rawValue)
        aCoder.encode(burninFraction, forKey: "burninFraction")
        aCoder.encode(passedRun, forKey: "passedRun")
        if !traces.isEmpty { aCoder.encode(traces, forKey: "traces") }
        aCoder.encode(outgroupOverride, forKey: "outgroupOverride")
        aCoder.encode(ignoresRootOfTrees, forKey: "ignoresRootOfTrees")
    }
    
    
    /// Take the trees a tool has produced, in place of those it gave before.
    /// - Parameter runLengths: how many of the trees each run gave, if they are of several runs.
    func replaceTrees(from tool: DataTool, with newTrees: [Tree], runLengths: [Int] = []) {
        removeTreeSource(hash: tool.description.hashValue)
        trees.append(contentsOf: newTrees)
        addTreeSource(tool: tool, key: tool.description, count: newTrees.count)
        sources.first { $0.key == tool.description }?.runLengths = runLengths.reduce(0, +) == newTrees.count ? runLengths : []
    }
    
    func connectTreeData(from: DataTool) {
        trees.append(contentsOf: from.trees)
        addTreeSource(tool: from, key: from.description, count: from.trees.count)
    }
    
    func importTreesFrom(_ url: URL, trees: [Tree], overwrite: Bool) {
        if overwrite {
            emptyTreeSet()
            self.trees = trees
            
        } else {
            self.trees.append(contentsOf: trees)
            addTreeSource(tool: nil, key: url.lastPathComponent, count: trees.count)
        }
    }
    
    func addTreeSource(tool: AnyObject?, key: String, count: Int) {
        
        var inSources: Bool = false
        for s in self.sources{
            if s.key == key {
                inSources = true
                s.count = count
                break
                
            }
        }
        
        if !inSources {
            
            var index: Int = -1
            if tool != nil {
                for (i,s) in sources.enumerated() {
                    if s.key == Key.unconnected.rawValue {
                        index = i
                        break
                    }
                }
            }
            
            let newSource = TreeSource(count: count, source: tool, key: key)
            index >= 0 ? sources[index] = newSource : sources.append(newSource)
            
        }
        
        if count > 0 {
            let treesToAppend = [key.hashValue] + Array(repeating: 0, count: count-1)
            treeSourcesMap.append(contentsOf: treesToAppend)
        }
        
    }

    
    //    func printTreeSourcesMap() {
    //        var s = "##### Tree sources map #####: "
    //        for (i,v) in self.treeSourcesMap.enumerated() {
    //            s += "index \(i): tree hash \(v); "
    //        }
    //        print(s)
    //    }
    //
    
//
//    func printSources() {
//        var s = "##### Tree sources #####: "
//        for (i,v) in self.sources.enumerated() {
//            s += "index \(i): tree hash \(v.key.hashValue); "
//        }
//        print(s)
//    }
//
    func runBackgroundImportTask(url: URL) {
        runBackgroundImportTask(urls: [url])
    }

    /// Read the trees of each file, one file after another, and add them to the tool in the
    /// order of the files. A file that cannot be read is named; the others are still taken.
    func runBackgroundImportTask(urls: [URL], finished: (() -> Void)? = nil) {
        DispatchQueue.global(qos: .background).async {
            [unowned self] in
            var read: [(url: URL, trees: [Tree])] = []
            var failed: [String] = []
            for url in urls {
                do {
                    let trees = try readTreeDataTask(url)
                    if !trees.isEmpty { read.append((url, trees)) }
                } catch {
                    failed.append(url.lastPathComponent)
                }
            }
            DispatchQueue.main.async {
                for file in read { importTreesFrom(file.url, trees: file.trees, overwrite: false) }
                delegate?.endProgressIndicator()
                if !failed.isEmpty {
                    let text = read.isEmpty ? "No trees could be imported. An error occurred while parsing the file(s)."
                        : "No trees could be imported from \(failed.joined(separator: ", ")). An error occurred while parsing \(failed.count == 1 ? "the file" : "the files")."
                    runReadDataAlert(informativeText: text)
                }
                finished?()
            }
        }
    }
    
}


/// The trees an analysis sampled for one variable, of each of its runs in turn.
class TreeTrace: NSObject, NSCoding {

    /// The name of the variable, with its index if it is an element: gene_tree[3].
    let name: String
    let trees: [Tree]
    /// How many of the trees each run gave, in order.
    let runLengths: [Int]

    init(name: String, trees: [Tree], runLengths: [Int]) {
        self.name = name
        self.trees = trees
        self.runLengths = runLengths
    }

    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: "name")
        coder.encode(trees, forKey: "trees")
        coder.encode(runLengths, forKey: "runLengths")
    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: "name") as? String ?? ""
        trees = coder.decodeObject(forKey: "trees") as? [Tree] ?? []
        runLengths = coder.decodeObject(forKey: "runLengths") as? [Int] ?? []
    }
}
