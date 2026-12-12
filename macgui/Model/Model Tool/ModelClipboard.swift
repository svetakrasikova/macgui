//
//  ModelClipboard.swift
//  macgui
//
//  Copy and paste of the parts of a model: variables and plates, with the arrows among them.
//
//  What is copied is an archive of the variables and plates themselves. What they refer to
//  outside the copy (the analysis, a variable that was not copied, an alignment) is not put
//  in the archive: a mark is put in its place, and when the parts are pasted the mark is
//  replaced by what the model pasted into has for it.
//

import Cocoa

/// What stands in an archive of copied parts for something that is not copied with them.
@objc(MacguiModelClipMark)
class ModelClipMark: NSObject, NSCoding {

    enum Kind: String { case analysis, node, matrix, other }

    let kind: Kind

    /// For an alignment: its name. For a variable: its place in `ModelClipboard.outside`.
    let name: String

    init(kind: Kind, name: String = "") {
        self.kind = kind
        self.name = name
    }

    func encode(with coder: NSCoder) {
        coder.encode(kind.rawValue, forKey: "kind")
        coder.encode(name, forKey: "name")
    }

    required init?(coder: NSCoder) {
        kind = Kind(rawValue: coder.decodeObject(forKey: "kind") as? String ?? "") ?? .other
        name = coder.decodeObject(forKey: "name") as? String ?? ""
    }
}

/// The parts of a model that were pasted.
struct PastedModelParts {
    var nodes: [ModelNode] = []
    var plates: [Plate] = []
    var isEmpty: Bool { return nodes.isEmpty && plates.isEmpty }
}

class ModelClipboard: NSObject, NSKeyedArchiverDelegate, NSKeyedUnarchiverDelegate {

    /// The kind of thing copied parts of a model are on the pasteboard.
    static let pasteboardType = NSPasteboard.PasteboardType("ucb.macgui.model-parts")

    /// The indices a plate can have, in the order they are given out.
    static let plateIndices = ["i","j","k","l","m","n","u","v","w","x","y","z","a","b","c","d","e","f","g","h","o","p","q","r","s","t"]

    private final class WeakNode {
        weak var node: ModelNode?
        init(_ node: ModelNode) { self.node = node }
    }

    /// The variables the parts copied last depend on that were not copied with them. A copy
    /// pasted into the model they are in keeps them as its parameters.
    private static var outside: [WeakNode] = []

    // MARK: - Copy

    private var copiedNodes: [ModelNode] = []
    private var copiedPlates: [Plate] = []

    /// The plates to copy when these are chosen: the plates themselves and the plates inside them.
    static func platesToCopy(_ chosen: [Plate], in model: Model) -> [Plate] {
        return model.plates.filter { plate in
            var loop: Loop? = plate
            while let current = loop {
                if chosen.contains(where: { $0 === current }) { return true }
                loop = current.outerLoop
            }
            return false
        }
    }

    /// An archive of the variables and plates, with the variables on the plates and the arrows
    /// among all of them.
    static func archive(nodes chosenNodes: [ModelNode], plates chosenPlates: [Plate], of model: Model) -> Data? {
        let plates = platesToCopy(chosenPlates, in: model)
        var nodes = model.nodes.filter { node in
            chosenNodes.contains { $0 === node } || plates.contains { $0.embeddedNodes.contains { $0 === node } }
        }
        nodes = nodes.filter { model.nodes.contains($0) }
        guard !nodes.isEmpty || !plates.isEmpty else { return nil }

        let clipboard = ModelClipboard()
        clipboard.copiedNodes = nodes
        clipboard.copiedPlates = plates
        outside = []

        func isCopied(_ tool: AnyObject) -> Bool { return nodes.contains { $0 === tool } }
        let edges = model.edges.filter { isCopied($0.to) && isCopied($0.from) }

        // the arrows that come from a variable that is not copied
        var outsideEdges: [[String]] = []
        for edge in model.edges where isCopied(edge.to) && !isCopied(edge.from) {
            guard let from = edge.from as? ModelNode, let to = nodes.firstIndex(where: { $0 === edge.to }) else { continue }
            outsideEdges.append([String(clipboard.place(ofOutside: from)), String(to), edge.type.rawValue])
        }

        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.delegate = clipboard
        archiver.encode(nodes, forKey: "nodes")
        archiver.encode(plates, forKey: "plates")
        archiver.encode(edges, forKey: "edges")
        archiver.encode(outsideEdges, forKey: "outsideEdges")
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private func place(ofOutside node: ModelNode) -> Int {
        if let index = ModelClipboard.outside.firstIndex(where: { $0.node === node }) { return index }
        ModelClipboard.outside.append(WeakNode(node))
        return ModelClipboard.outside.count - 1
    }

    func archiver(_ archiver: NSKeyedArchiver, willEncode object: Any) -> Any? {
        if object is Analysis { return ModelClipMark(kind: .analysis) }
        if let matrix = object as? DataMatrix { return ModelClipMark(kind: .matrix, name: matrix.matrixName) }
        if let node = object as? ModelNode {
            if copiedNodes.contains(where: { $0 === node }) { return node }
            return ModelClipMark(kind: .node, name: String(place(ofOutside: node)))
        }
        if let loop = object as? Loop {
            return copiedPlates.contains(where: { $0 === loop }) ? loop : ModelClipMark(kind: .other)
        }
        if object is ToolObject { return ModelClipMark(kind: .other) }
        return object
    }

    // MARK: - Paste

    private var target: Model?

    /// What stands, while an archive is read, for a variable the model pasted into does not have.
    private var missing: ModelNode?

    func unarchiver(_ unarchiver: NSKeyedUnarchiver, didDecode object: Any?) -> Any? {
        guard let mark = object as? ModelClipMark, let target = target else { return object }
        switch mark.kind {
        case .analysis:
            return ModelClipboard.inPlace(target.analysis)
        case .matrix:
            guard let matrix = target.matrix(named: mark.name) else { return mark }
            return ModelClipboard.inPlace(matrix)
        case .node:
            if let index = Int(mark.name), ModelClipboard.outside.indices.contains(index),
               let node = ModelClipboard.outside[index].node, target.nodes.contains(node) {
                return ModelClipboard.inPlace(node)
            }
            return missing.map { ModelClipboard.inPlace($0) }
        case .other:
            return mark
        }
    }

    /// An object to give the unarchiver in place of the one it read. The unarchiver takes what
    /// it is given as its own and lets go of it when it is done, but an object given from Swift
    /// is not handed over as owned: without a hold of its own here, an analysis given in place
    /// of a mark was let go once too often with each paste, and was gone at the second.
    /// (testPastingNeitherLetsGoOfTheAnalysisNorKeepsIt checks both sides of this.)
    private static func inPlace(_ object: AnyObject) -> AnyObject {
        _ = Unmanaged.passRetained(object)
        return object
    }

    /// Add the parts of an archive to a model, moved by the offset. A variable whose name the
    /// model already has is given another. A parameter that was a variable that is not copied
    /// stays if the model has that variable (the parts are pasted into the model they were
    /// copied from), and is otherwise left to be chosen.
    @discardableResult
    static func paste(_ data: Data, into model: Model, offset: NSPoint = .zero) -> PastedModelParts {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return PastedModelParts() }
        unarchiver.requiresSecureCoding = false
        let clipboard = ModelClipboard()
        clipboard.target = model
        let missing = ModelNode(name: "", frameOnCanvas: .zero, analysis: model.analysis, node: PaletteVariable())
        clipboard.missing = missing
        unarchiver.delegate = clipboard
        let nodes = unarchiver.decodeObject(forKey: "nodes") as? [ModelNode] ?? []
        let plates = unarchiver.decodeObject(forKey: "plates") as? [Plate] ?? []
        let edges = unarchiver.decodeObject(forKey: "edges") as? [Connection] ?? []
        let outsideEdges = unarchiver.decodeObject(forKey: "outsideEdges") as? [[String]] ?? []
        unarchiver.finishDecoding()
        guard !nodes.isEmpty || !plates.isEmpty else { return PastedModelParts() }

        // names the model does not have yet
        var taken = Set(model.nodes.compactMap { $0.parameterName })
        var renamed: [(from: String, to: String)] = []
        for node in nodes {
            guard let name = node.parameterName, !name.isEmpty else { continue }
            if taken.contains(name) {
                let other = freeName(like: name, taken: taken)
                renamed.append((name, other))
                node.parameterName = other
                taken.insert(other)
            } else {
                taken.insert(name)
            }
        }
        var usedIndices = Set(model.plates.map { $0.index })
        for plate in plates {
            if usedIndices.contains(plate.index), let free = plateIndices.first(where: { !usedIndices.contains($0) }) {
                plate.index = free
            }
            usedIndices.insert(plate.index)
        }

        func isMissing(_ node: ModelNode) -> Bool { return node === missing }
        func text(_ text: String) -> String { return rename(text, renamed) }
        func literal(_ literal: RevLiteral) -> RevLiteral {
            return RevLiteral(text: text(literal.text), nodes: literal.nodes.filter { !isMissing($0) })
        }

        for node in nodes {
            node.frameOnCanvas = node.frameOnCanvas.offsetBy(dx: offset.x, dy: offset.y)
            if node.distributionParameters.contains(where: { ($0 as? ModelNode).map(isMissing) ?? ($0 is RevLiteral) }) {
                node.distributionParameters = node.distributionParameters.map { value -> Any in
                    if let parent = value as? ModelNode { return isMissing(parent) ? 0 : parent }
                    if let value = value as? RevLiteral { return literal(value) }
                    return value
                }
            }
            if let value = node.constantValue as? RevLiteral { node.constantValue = literal(value) }
            if let transform = node.distributionTransform { node.distributionTransform = literal(transform) }
            if let alternative = node.alternative {
                node.alternative = RevAlternative(condition: text(alternative.condition), otherwise: text(alternative.otherwise),
                                                  nodes: alternative.nodes.filter { !isMissing($0) }, countsDown: alternative.countsDown)
            }
            if let block = node.revBlock {
                node.revBlock = RevBlock(lines: block.lines.map(text), nodes: block.nodes.filter { !isMissing($0) })
            }
            // data the model pasted into does not have is not observed
            if let observed = node.observedValue as? TypeBundle, observed.value is ModelClipMark {
                node.changeObservedValueTo(nil)
            }
            if let starting = node.startingValue, starting.value is ModelClipMark { node.startingValue = nil }
            // a variable copied without its plate is not on one
            if !plates.contains(where: { $0.embeddedNodes.contains { $0 === node } }) {
                node.updateLoopEmbedLevel(loopIndexPath: nil)
            }
            // the connectors are taken again by the arrows that are pasted
            for connector in node.inlets + node.outlets { connector.isConnected = false }
        }
        for plate in plates {
            plate.frameOnCanvas = plate.frameOnCanvas.offsetBy(dx: offset.x, dy: offset.y)
            plate.embeddedNodes = plate.embeddedNodes.filter { embedded in nodes.contains { $0 === embedded } }
        }

        model.nodes.append(contentsOf: nodes)
        model.plates.append(contentsOf: plates)
        for edge in edges {
            guard nodes.contains(where: { $0 === edge.to }), nodes.contains(where: { $0 === edge.from }) else { continue }
            edge.to.addNeighbor(connectionType: edge.type, linkType: .inlet)
            edge.from.addNeighbor(connectionType: edge.type, linkType: .outlet)
            model.edges.append(edge)
        }
        for entry in outsideEdges where entry.count == 3 {
            guard let place = Int(entry[0]), outside.indices.contains(place), let from = outside[place].node, model.nodes.contains(from),
                  let index = Int(entry[1]), nodes.indices.contains(index), let type = ConnectorType(rawValue: entry[2]),
                  !model.edges.contains(where: { $0.from === from && $0.to === nodes[index] }),
                  let edge = Connection(to: nodes[index], from: from, type: type) else { continue }
            model.edges.append(edge)
        }
        model.restoreMissingEdges()
        return PastedModelParts(nodes: nodes, plates: plates)
    }

    /// A name like the one given that is not taken: x_2, x_3, ...; for a variable that was
    /// never named (Parameter 3), the next number that is free.
    static func freeName(like name: String, taken: Set<String>) -> String {
        let unnamed = "Parameter "
        if name.hasPrefix(unnamed), Int(name.dropFirst(unnamed.count)) != nil {
            var number = 1
            while taken.contains(unnamed + String(number)) { number += 1 }
            return unnamed + String(number)
        }
        var base = name
        if let underscore = name.lastIndex(of: "_"), Int(name[name.index(after: underscore)...]) != nil {
            base = String(name[..<underscore])
        }
        var number = 2
        while taken.contains("\(base)_\(number)") { number += 1 }
        return "\(base)_\(number)"
    }

    /// Rev text with the names of the variables that were given other names changed to them.
    static func rename(_ text: String, _ renamed: [(from: String, to: String)]) -> String {
        guard !renamed.isEmpty else { return text }
        let names = renamed.map { NSRegularExpression.escapedPattern(for: $0.from) }.joined(separator: "|")
        guard let pattern = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_.])(\(names))(?![A-Za-z0-9_])") else { return text }
        var result = ""
        var position = text.startIndex
        let whole = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[position..<range.lowerBound]
            let name = String(text[range])
            result += renamed.first { $0.from == name }?.to ?? name
            position = range.upperBound
        }
        result += text[position...]
        return result
    }
}
