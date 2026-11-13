//
//  ModelInputTrees.swift
//  macgui
//
//  Trees as input to a model: the trees of the Read Tree tools connected to
//  the Model Tool can be the value of a constant of the model (a tree that is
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

extension Model {

    /// The Read Tree tools connected to the Model Tool, in the order they were connected.
    var treeSources: [ReadTree] {
        return analysis.arrows.filter { $0.to === self && $0.type == .treedata }.compactMap { $0.from as? ReadTree }
    }

    /// The trees given to the model by the Read Tree tools connected to it.
    /// The tables of numbers of the Read Numbers tools connected to the model, each by the name of its file.
    var inputTables: [NumberTable] {
        var found: [NumberTable] = []
        for arrow in analysis.arrows where arrow.to === self {
            guard let reader = arrow.from as? ReadNumbers else { continue }
            for table in reader.numberData.tables where !found.contains(where: { $0.fileName == table.fileName }) { found.append(table) }
        }
        return found
    }

    var inputTrees: [Tree] {
        return treeSources.flatMap { $0.trees }
    }

    /// A value for each tree given to the model, for a menu to choose from.
    /// A long list of trees is cut short.
    func inputTreeChoices(limit: Int = 200) -> [TypeBundle] {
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
