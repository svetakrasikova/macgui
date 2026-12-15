//
//  ModelInputTrees.swift
//  macgui
//
//  Trees as input to a model: the trees of the Read Tree tools connected to
//  the Model Tool (and the trees an earlier analysis of the document found) can be the value of a constant of the model (a tree that is
//  taken as known), or the observed value of a random variable.
//

import Foundation

extension Tree {

    /// The tree in Newick format: the names of its tips, and the lengths of
    /// its branches if it has any.
    var newick: String {
        let hasLengths = tSequence.contains { $0.ancestor != nil && $0.branchLength != 0 }
        func text(_ node: Node) -> String {
            var result = node.descendants.isEmpty
                ? TreeFileReader.plainName(node.name)
                : "(" + node.descendants.map(text).joined(separator: ",") + ")"
            if hasLengths && node.ancestor != nil {
                result += ":\(node.branchLength)"
            }
            return result
        }
        return text(root) + ";"
    }

    /// The tree as a chain can start from it, if it cannot start from the tree as it is: with a
    /// length for every branch that has none, or one of zero or less. Nil if every branch has a
    /// length above zero.
    ///
    /// A tree with no lengths at all (all the taxa at one point) has no probability under a model
    /// of how sequences change, so RevBayes finds no state to start from; and a branch of length
    /// zero is never moved by a proposal that multiplies its length. A tree with no lengths is
    /// given `Tree.startingBranchLength` on every branch; in a tree that has some, a branch
    /// without one is given a tenth of the mean of the lengths that are there.
    var newickWithStartingLengths: (newick: String, mended: Int, length: Double)? {
        let branches = tSequence.filter { $0.ancestor != nil }
        func isUsable(_ length: Double) -> Bool { return length.isFinite && length > 0 }
        let usable = branches.map { $0.branchLength }.filter(isUsable)
        guard usable.count < branches.count else { return nil }
        let length = usable.isEmpty ? Tree.startingBranchLength : usable.reduce(0, +) / Double(usable.count) / 10
        func text(_ node: Node) -> String {
            var result = node.descendants.isEmpty
                ? TreeFileReader.plainName(node.name)
                : "(" + node.descendants.map(text).joined(separator: ",") + ")"
            if node.ancestor != nil { result += ":\(isUsable(node.branchLength) ? node.branchLength : length)" }
            return result
        }
        return (text(root) + ";", branches.count - usable.count, length)
    }

    /// The tree without the tips that are not among the taxa named (names as `TreeFileReader.plainName`
    /// gives them): the tree the taxa that are kept have within this one. A node left with one
    /// branch is taken out, and the lengths of the two branches it joined are added, so the
    /// distances between the taxa that are kept stay as they were. A tree without a root (three
    /// or more branches at its base) stays without one. Nil if no tip is kept.
    func pruned(to kept: Set<String>) -> Tree? {
        func copy(_ node: Node) -> Node? {
            if node.isLeaf {
                guard kept.contains(TreeFileReader.plainName(node.name)) else { return nil }
                let leaf = Node()
                leaf.name = node.name
                leaf.branchLength = node.branchLength
                return leaf
            }
            let below = node.descendants.compactMap(copy)
            if below.isEmpty { return nil }
            if below.count == 1 {
                below[0].branchLength += node.branchLength
                return below[0]
            }
            let inner = Node()
            inner.name = node.name
            inner.branchLength = node.branchLength
            inner.descendants = below
            below.forEach { $0.ancestor = inner }
            return inner
        }
        guard let top = copy(root) else { return nil }
        top.ancestor = nil
        top.branchLength = 0
        if root.descendants.count >= 3, top.descendants.count == 2, let inner = top.descendants.first(where: { !$0.isLeaf }),
           let other = top.descendants.first(where: { $0 !== inner }) {
            other.branchLength += inner.branchLength
            top.descendants = top.descendants.flatMap { $0 === inner ? inner.descendants : [$0] }
            top.descendants.forEach { $0.ancestor = top }
        }
        return Tree(root: top)
    }

    /// The length given to every branch of a starting tree that has no lengths.
    static let startingBranchLength = 0.1

    /// A tree without a root, written so that a tip is the first thing in it: the same tree
    /// (the same branches, of the same lengths), set down from a node that has a tip beside it.
    ///
    /// RevBayes' dnBranchRateTree takes the first group written in a sampled tree as an
    /// outgroup, and gives the tree no probability at all if that group is the one it has
    /// just undone at the root of the time tree, although the two trees are the same. A single
    /// tip is in every tree, so a sampled tree that is written tip first is always counted.
    /// A tree with a root of its own (two branches at its root) is written as it is.
    var newickTipFirst: String {
        guard root.descendants.count >= 3 else { return newick }
        let nodes = tSequence
        // the node the tree is written from: the root if it has a tip, or else the first node that has one
        guard let start = ([root] + nodes).first(where: { node in node.descendants.contains { $0.isLeaf } }) else { return newick }
        let hasLengths = nodes.contains { $0.ancestor != nil && $0.branchLength != 0 }
        /// What is beyond a node, coming to it from one of its neighbors, with the length of the branch between the two.
        func text(_ node: Node, from previous: Node?) -> String {
            var beyond = node.descendants.filter { $0 !== previous }
            if let ancestor = node.ancestor, ancestor !== previous { beyond.append(ancestor) }
            if previous == nil, let tip = beyond.firstIndex(where: { $0.isLeaf && $0.ancestor === node }) {
                beyond.insert(beyond.remove(at: tip), at: 0)
            }
            var result = beyond.isEmpty ? TreeFileReader.plainName(node.name) : "(" + beyond.map { text($0, from: node) }.joined(separator: ",") + ")"
            if hasLengths, let previous = previous {
                // (the branch is that of whichever of the two is the descendant of the other)
                result += ":\(node.ancestor === previous ? node.branchLength : previous.branchLength)"
            }
            return result
        }
        return text(start, from: nil) + ";"
    }
}

extension TypeBundle {

    /// The type of a value that stands for one of the trees given to the model.
    static let inputTreeType = "InputTree"

    /// A value that stands for the tree with the given number (from 1) among
    /// the trees given to the model.
    convenience init(inputTree number: Int, fileName: String? = nil) {
        var label = "Tree \(number)"
        if let fileName = fileName { label += " of \"\(fileName)\"" }
        self.init(value: NSNumber(value: number), type: TypeBundle.inputTreeType, dimension: 0, valueString: label)
    }

    /// The type of a value that stands for several of the trees given to the model.
    static let inputTreesType = "InputTrees"

    /// A value that stands for several of the trees given to the model: the
    /// sampled trees of an earlier analysis, say, without its burn-in.
    /// - Parameters: the number (from 1) of the first of them, how many trees
    ///   they are taken from, and that every step-th of those is taken.
    convenience init(inputTreesFrom first: Int, count: Int, step: Int = 1, fileName: String? = nil) {
        let taken = step > 1 ? "every \(step). of trees" : "Trees"
        var label = "\(taken) \(first) to \(first + max(count, 1) - 1)"
        if let fileName = fileName { label += " of \"\(fileName)\"" }
        self.init(value: [NSNumber(value: first), NSNumber(value: count), NSNumber(value: max(step, 1))] as NSArray,
                  type: TypeBundle.inputTreesType, dimension: 1, valueString: label)
    }

    /// The numbers (from 1) of the trees the value stands for, if it stands for several.
    var inputTreeNumbers: [Int]? {
        guard type == TypeBundle.inputTreesType, let parts = value as? [NSNumber], parts.count == 3 else { return nil }
        let first = parts[0].intValue, count = parts[1].intValue, step = max(parts[2].intValue, 1)
        guard first >= 1, count >= 1 else { return [] }
        return Array(stride(from: first, to: first + count, by: step))
    }

    /// The type of a value that stands for trees for each element of a variable on a plate.
    static let inputTreesByElementType = "InputTreesByElement"

    /// A value that stands for trees for each element of a variable on a plate (the trees an
    /// earlier analysis sampled for each gene, say): for each element the number of the first of
    /// its trees, how many they are taken from, and that every step-th is taken.
    convenience init(inputTreesByElement sets: [(first: Int, count: Int, step: Int)]) {
        let value = sets.map { [NSNumber(value: $0.first), NSNumber(value: $0.count), NSNumber(value: max($0.step, 1))] as NSArray } as NSArray
        self.init(value: value, type: TypeBundle.inputTreesByElementType, dimension: 2,
                  valueString: "The sampled trees of \(sets.count) variables, one for each element")
    }

    /// The triples (first, count, step) of a value that stands for trees for each element.
    var inputTreeSetsByElement: [(first: Int, count: Int, step: Int)]? {
        guard type == TypeBundle.inputTreesByElementType, let sets = value as? [[NSNumber]] else { return nil }
        return sets.compactMap { $0.count == 3 ? ($0[0].intValue, $0[1].intValue, max($0[2].intValue, 1)) : nil }
    }

    /// The numbers (from 1) of the trees of each element, if the value stands for trees for each element.
    var inputTreeNumbersByElement: [[Int]]? {
        return inputTreeSetsByElement?.map { set in
            set.first >= 1 && set.count >= 1 ? Array(stride(from: set.first, to: set.first + set.count, by: set.step)) : []
        }
    }

    /// The number (from 1) of the tree the value stands for, if it stands for one.
    var inputTreeNumber: Int? {
        return type == TypeBundle.inputTreeType ? (value as? NSNumber)?.intValue : nil
    }
}

extension ModelNode {

    /// Whether the variable is a tree.
    var isTree: Bool {
        return ModelRevGenerator.treeTypes.contains(node.type)
    }
}

/// A tool that gives trees to a Model Tool, with what it gives now.
struct ModelTreeSource {
    let tool: Connectable
    var trees: [Tree]
    /// The name of the file the trees were read from, if they were read from one.
    var fileName: String?
    /// Whether the trees are made by an analysis of the document (the trees a chain sampled, or a
    /// tree that sums them up): there may be none before that analysis has run, and others after
    /// it runs again.
    var isResult: Bool
    /// Whether an analysis of the document will make the trees when it is run.
    var isMadeByARun: Bool
}

extension Model {

    /// The tools that give trees to the Model Tool, in the order they were connected: Read Tree
    /// tools, and the tools that hold what an earlier analysis of the document found. A Tree Set
    /// gives its trees without their burn-in; a Tree Set Summary gives the one tree it makes of them.
    var treeSources: [ModelTreeSource] {
        func isFed(_ set: TreeSet) -> Bool {
            return analysis.arrows.contains { $0.to === set && ($0.from is MCMC || $0.from is Parsimony) }
        }
        var sources: [ModelTreeSource] = []
        for arrow in analysis.arrows where arrow.to === self && arrow.type == .treedata {
            switch arrow.from {
            case let reader as ReadTree:
                sources.append(ModelTreeSource(tool: reader, trees: reader.trees, fileName: reader.fileName, isResult: false, isMadeByARun: false))
            case let set as TreeSet where !set.traces.isEmpty:
                // (the trees of each of several variables an analysis sampled: each is a source of its own)
                for trace in set.traces {
                    sources.append(ModelTreeSource(tool: set, trees: set.summarizedTrees(of: trace), fileName: trace.name, isResult: true, isMadeByARun: isFed(set)))
                }
            case let set as TreeSet:
                sources.append(ModelTreeSource(tool: set, trees: set.summarizedTrees, fileName: nil, isResult: true, isMadeByARun: isFed(set)))
            case let summary as TreeSetSummary:
                sources.append(ModelTreeSource(tool: summary, trees: summary.givenTree.map { [$0] } ?? [], fileName: nil, isResult: true,
                                               isMadeByARun: summary.source.map(isFed) ?? false))
            case let root as RootTool:
                // (the trees of the tool before it, with another root: they are made when that tool makes its own)
                let before = root.source
                let byARun = before is Parsimony || (before as? TreeSet).map(isFed) ?? false || ((before as? TreeSetSummary)?.source).map(isFed) ?? false
                sources.append(ModelTreeSource(tool: root, trees: root.trees, fileName: (before as? ReadTree)?.fileName, isResult: !(before is ReadTree), isMadeByARun: byARun))
            case let parsimony as Parsimony:
                sources.append(ModelTreeSource(tool: parsimony, trees: parsimony.trees, fileName: nil, isResult: true, isMadeByARun: true))
            default:
                break
            }
        }
        return sources
    }

    /// Whether the model takes trees an earlier analysis of the document has yet to make: it can
    /// only be judged, and written out, once that analysis has run.
    var awaitsTreesOfARun: Bool {
        return treeSources.contains { $0.isMadeByARun && $0.trees.isEmpty }
    }

    /// Make anew the trees that sum up the trees of an earlier analysis, for the Tree Set Summary
    /// tools connected to the model. RevBayes makes some of them: this must not be asked while it
    /// is running a chain.
    func refreshSummaryTreesGiven() {
        for arrow in analysis.arrows where arrow.to === self && arrow.type == .treedata {
            (arrow.from as? TreeSetSummary)?.makeGivenTree()
        }
        rebaseTreeReferences()
        readAgainIfTreesChanged()
    }

    /// The trees given to the model, in a few characters: to tell whether they are still the
    /// trees the model was read with.
    var treesSignature: String {
        var sum: UInt64 = 5381
        var count = 0
        for tree in inputTrees {
            count += 1
            for byte in tree.newick.utf8 { sum = (sum &* 33) &+ UInt64(byte) }
        }
        return "\(count):\(sum)"
    }

    /// What the model says, as it would be written out: to tell whether it is still as its script
    /// made it. Nil if it cannot be written out now.
    var contentSignature: String? {
        return try? ModelRevGenerator(model: self, dataDirectory: URL(fileURLWithPath: "/__model_data__"), includeMoves: false).generate().text
    }

    /// A script works things out from the trees it reads: how old the root is, and so when the
    /// rates may change. In the model those are numbers, right for the trees the script was read
    /// with. When an earlier analysis of the document has made other trees since, a model that is
    /// still as its script made it is read from the script again, with the trees as they are now.
    /// (A model that has been changed by hand since is left as it is: only the numbers of its
    /// trees are brought up to date.) The variables stay where they were drawn.
    func readAgainIfTreesChanged() {
        guard let script = sourceScript, treeSources.contains(where: { $0.isResult }), !awaitsTreesOfARun,
              treesSignatureWhenRead != treesSignature else { return }
        guard signatureWhenRead == nil || signatureWhenRead == contentSignature else { return }
        let places = Dictionary(nodes.compactMap { node in node.parameterName.map { ($0, node.frameOnCanvas) } }, uniquingKeysWith: { first, _ in first })
        let names = nodes.map { $0.parameterName ?? "" }
        let plateFrames = plates.map { $0.frameOnCanvas }
        let imported = readRev(script)
        guard !imported.nodes.isEmpty, nodes.map({ $0.parameterName ?? "" }) == names else { return }
        for node in nodes {
            if let name = node.parameterName, let frame = places[name] { node.frameOnCanvas = frame }
        }
        if plates.count == plateFrames.count {
            for (plate, frame) in zip(plates, plateFrames) { plate.frameOnCanvas = frame }
        }
    }

    /// The trees given to the model are known to its variables by their numbers, counted through
    /// the tools in order. When a tool holds another number of trees than it did (an analysis was
    /// run again, with a longer chain), the numbers are brought up to date: a tree keeps its place
    /// among the trees of its tool, and trees that were taken through to the last of a tool are
    /// still taken through to its last. Nothing is done while a tool that held trees is empty
    /// (its analysis is being run again).
    func rebaseTreeReferences() {
        let sources = treeSources
        let now = sources.map { $0.trees.count }
        guard !treeLayout.isEmpty, treeLayout.count == now.count else {
            if treeLayout != now { treeLayout = now }
            return
        }
        guard treeLayout != now else { return }
        guard !zip(treeLayout, now).contains(where: { $0 > 0 && $1 == 0 }) else { return }
        let old = treeLayout
        // where a tree is: its tool, and its place among the trees of that tool
        func place(_ number: Int) -> (source: Int, offset: Int)? {
            var before = 0
            for (index, count) in old.enumerated() {
                if number > before && number <= before + count { return (index, number - before) }
                before += count
            }
            return nil
        }
        func start(_ source: Int) -> Int { return now[..<source].reduce(0, +) }
        func moved(_ number: Int) -> Int {
            guard let at = place(number) else { return number }
            return start(at.source) + min(at.offset, max(now[at.source], 1))
        }
        func renewed(_ bundle: TypeBundle?) -> TypeBundle? {
            guard let bundle = bundle else { return nil }
            if let number = bundle.inputTreeNumber {
                let to = moved(number)
                guard to != number, let at = place(number) else { return nil }
                return TypeBundle(inputTree: to, fileName: sources[at.source].fileName)
            }
            if bundle.type == TypeBundle.inputTreesType, let parts = bundle.value as? [NSNumber], parts.count == 3 {
                let first = parts[0].intValue, count = parts[1].intValue, step = parts[2].intValue
                guard let at = place(first) else { return nil }
                let offset = min(at.offset, max(now[at.source], 1))
                let left = now[at.source] - offset + 1
                let throughLast = at.offset - 1 + count == old[at.source]
                return TypeBundle(inputTreesFrom: start(at.source) + offset, count: max(throughLast ? left : min(count, left), 1), step: step,
                                  fileName: sources[at.source].fileName)
            }
            if let sets = bundle.inputTreeSetsByElement {
                var renewedSets: [(first: Int, count: Int, step: Int)] = []
                for set in sets {
                    guard let at = place(set.first) else { return nil }
                    let offset = min(at.offset, max(now[at.source], 1))
                    let left = now[at.source] - offset + 1
                    let throughLast = at.offset - 1 + set.count == old[at.source]
                    renewedSets.append((start(at.source) + offset, max(throughLast ? left : min(set.count, left), 1), set.step))
                }
                return TypeBundle(inputTreesByElement: renewedSets)
            }
            return nil
        }
        for node in nodes {
            if let value = renewed(node.constantValue as? TypeBundle) { node.constantValue = value }
            if let value = renewed(node.observedValue as? TypeBundle) { node.observedValue = value }
            if let value = renewed(node.startingValue) { node.startingValue = value }
            // (the taxa of a tree, where a distribution written out as text is given them)
            node.distributionParameters = node.distributionParameters.map { parameter in
                guard let literal = parameter as? RevLiteral, literal.text.contains(ModelRevGenerator.treeTaxaPrefix) else { return parameter }
                var text = "", rest = Substring(literal.text)
                while let found = rest.range(of: ModelRevGenerator.treeTaxaPrefix) {
                    text += rest[..<found.upperBound]
                    rest = rest[found.upperBound...]
                    let digits = rest.prefix { $0.isNumber }
                    if let number = Int(digits) {
                        text += String(moved(number))
                        rest = rest.dropFirst(digits.count)
                    }
                }
                text += rest
                return text == literal.text ? literal : RevLiteral(text: text, nodes: literal.nodes)
            }
        }
        if matchesTaxaToTree >= 1 { matchesTaxaToTree = moved(matchesTaxaToTree) }
        treeLayout = now
    }

    /// The tables of numbers of the Read Numbers tools connected to the model, each by the name of its file.
    var inputTables: [NumberTable] {
        var found: [NumberTable] = []
        for arrow in analysis.arrows where arrow.to === self {
            guard let reader = arrow.from as? ReadNumbers else { continue }
            for table in reader.numberData.tables where !found.contains(where: { $0.fileName == table.fileName }) { found.append(table) }
        }
        return found
    }

    /// The regional features of the Read Numbers tools connected to the model: the first that were read.
    var inputFeatures: RegionalFeatures? {
        for arrow in analysis.arrows where arrow.to === self {
            if let features = (arrow.from as? ReadNumbers)?.numberData.regionalFeatures.first { return features }
        }
        return nil
    }

    /// The files the Read Numbers tools connected to the model keep for RevBayes to read, each by the name of its file.
    var inputKeptFiles: [KeptFile] {
        var found: [KeptFile] = []
        for arrow in analysis.arrows where arrow.to === self {
            guard let reader = arrow.from as? ReadNumbers else { continue }
            for file in reader.numberData.keptFiles where !found.contains(where: { $0.fileName == file.fileName }) { found.append(file) }
        }
        return found
    }

    /// The trees given to the model by the tools connected to it.
    var inputTrees: [Tree] {
        return treeSources.flatMap { $0.trees }
    }

    /// A value for each tree given to the model, for a menu to choose from.
    /// A long list of trees is cut short.
    func inputTreeChoices(limit: Int = 200) -> [TypeBundle] {
        rebaseTreeReferences()      // (the numbers the variables hold are those of the trees as they are now)
        var choices: [TypeBundle] = []
        for source in treeSources {
            for _ in source.trees where choices.count < limit {
                choices.append(TypeBundle(inputTree: choices.count + 1, fileName: source.fileName))
            }
        }
        return choices
    }

    /// The tree a value stands for, if it is there.
    func inputTree(_ bundle: TypeBundle?) -> Tree? {
        guard let number = bundle?.inputTreeNumber else { return nil }
        let trees = inputTrees
        return number >= 1 && number <= trees.count ? trees[number - 1] : nil
    }
}
