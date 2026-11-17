//
//  Simulate.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/3/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// Simulates an alignment from the model of the Model Tool connected to it.
/// The parameters are drawn from their prior distributions and the character
/// data from the model given those parameters; the alignment is passed on.
/// Inside a loop it gives a new alignment on every pass.
///
/// The model need not be connected to data: it can have taxa of its own, and its variable
/// of character data, which is not observed, a number of sites (see `Model.usesOwnTaxa`).
/// The values the data were simulated with (the tree, and the parameters that were drawn)
/// are kept, and given to a Tree Set and a Number Set tool connected to the tool.
class Simulate: DataTool {

    /// How many data sets are simulated, each from a new draw of the parameters.
    var replicates = 1 {
        didSet { if replicates != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The number of sites to simulate, in place of what the model says. Zero for what the model says.
    var sitesOverride = 0 {
        didSet { if sitesOverride != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The values the parameters had in the last simulation: one for each data set.
    private(set) var trueValues: [ParameterTrace] = []

    enum SimulateError: Error, LocalizedError {
        case noModel
        case noDataVariable
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noModel: return "No Model Tool is connected to its inlet."
            case .noDataVariable: return "The model has no random variable of character data to simulate."
            case .failed(let output): return "RevBayes could not simulate the data.\n\(output)"
            }
        }
    }

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.simulate.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .purple)]
        self.outlets = [Connector(type: .alignedData), Connector(type: .treedata), Connector(type: .parameterSamples)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // a tool saved before it could be connected to a model has no inlet
        if !inlets.contains(where: { $0.type == .purple }) {
            inlets.append(Connector(type: .purple))
        }
        // nor outlets for the tree and the values the data were simulated with
        for type in [ConnectorType.treedata, .parameterSamples] where !outlets.contains(where: { $0.type == type }) {
            outlets.append(Connector(type: type))
        }
        replicates = max(aDecoder.decodeInteger(forKey: "replicates"), 1)
        sitesOverride = max(aDecoder.decodeInteger(forKey: "sitesOverride"), 0)
        trueValues = aDecoder.decodeObject(forKey: "trueValues") as? [ParameterTrace] ?? []
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(replicates, forKey: "replicates")
        coder.encode(sitesOverride, forKey: "sitesOverride")
        coder.encode(trueValues, forKey: "trueValues")
    }

    /// The Model Tool connected to the inlet.
    var model: Model? {
        for connection in analysis.arrows where connection.to === self {
            if let model = connection.from as? Model {
                return model
            }
        }
        return nil
    }

    /// What has to be put right before the tool can run. Empty if it is ready.
    func settingsProblems() -> [String] {
        guard let model = self.model else { return [SimulateError.noModel.localizedDescription] }
        guard model.isResolved else { return [] }      // the Model Tool reports that itself
        if (try? script(outputDirectory: FileManager.default.temporaryDirectory)) == nil {
            return [SimulateError.noDataVariable.localizedDescription]
        }
        return []
    }

    static let outputFileName = "simulated.nex"
    static let treeFileName = "simulated.tre"
    static let valuesFileName = "simulated.values"

    /// The Rev script that builds the model without its observations and writes out the data it
    /// draws, with the tree and the values of the parameters they were drawn with.
    func script(outputDirectory: URL) throws -> (text: String, dataFiles: [(matrix: DataMatrix, url: URL)], output: URL) {
        guard let model = self.model else { throw SimulateError.noModel }
        let generator = ModelRevGenerator(model: model, dataDirectory: outputDirectory, includeMoves: false)
        generator.ignoreObservations = true
        generator.simulatedSites = sitesOverride > 0 ? sitesOverride : nil
        let modelScript = try generator.generate()
        guard let variable = modelScript.dataVariables.first else { throw SimulateError.noDataVariable }
        try modelScript.writeTreeFiles()
        let output = outputDirectory.appendingPathComponent(Simulate.outputFileName)
        var lines = ["# Written by the RevBayes GUI", "clear()", ""]
        lines.append(contentsOf: modelScript.lines)
        lines.append("writeNexus(filename=\(ModelRevGenerator.quoted(output.path)), \(variable))")
        // the tree the data evolved on
        if let tree = Simulate.treeVariable(of: variable, in: modelScript) {
            let file = outputDirectory.appendingPathComponent(Simulate.treeFileName)
            lines.append("write(\(tree), filename=\(ModelRevGenerator.quoted(file.path)))")
        }
        // and the values that were drawn for the parameters: a name and a value on each line
        let values = outputDirectory.appendingPathComponent(Simulate.valuesFileName)
        for sampled in modelScript.sampledVariables where !modelScript.dataVariables.contains(sampled.name)
            && !ModelRevGenerator.treeTypes.contains(sampled.type) && Simulate.numberTypes.contains(sampled.type) {
            lines.append("write(\"\(sampled.name)\", \(sampled.name), \"\\n\", filename=\(ModelRevGenerator.quoted(values.path)), append=TRUE, separator=\"\\t\")")
        }
        return (lines.joined(separator: "\n") + "\n", modelScript.dataFiles, output)
    }

    /// The kinds of variable whose values are numbers, which are kept.
    static let numberTypes: Set<String> = ["Real", "RealPos", "Probability", "Natural", "Integer", "Simplex"]

    /// The tree a variable of character data evolves on: the variable given as its tree, or
    /// else the only tree of the model.
    static func treeVariable(of dataVariable: String, in script: ModelRevScript) -> String? {
        for line in script.lines where line.trimmingCharacters(in: .whitespaces).hasPrefix("\(dataVariable) ~") || line.contains("\(dataVariable)[") && line.contains("~") {
            if let found = line.range(of: #"tree=([A-Za-z_][A-Za-z0-9_.]*(\[[^\]]*\])?)"#, options: .regularExpression) {
                return String(line[found].dropFirst("tree=".count))
            }
        }
        let trees = script.variables.filter { ModelRevGenerator.treeTypes.contains($0.type) }
        return trees.count == 1 ? trees[0].name : nil
    }

    /// The values in a file the script wrote: a name, and a number or a vector of numbers
    /// ("[ 0.1, 0.2 ]"), on each line. The elements of a vector are named name[1], name[2], ….
    static func values(inFile text: String) -> [(name: String, value: Double)] {
        var found: [(String, Double)] = []
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let numbers = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts[1].hasPrefix("[") {
                for (index, number) in numbers.enumerated() { found.append(("\(parts[0])[\(index + 1)]", number)) }
            } else if let number = numbers.first {
                found.append((parts[0], number))
            }
        }
        return found
    }

    /// What one simulation gives.
    struct Draw {
        var matrices: [DataMatrix]
        var tree: Tree?
        var values: [(name: String, value: Double)]
    }

    /// Simulate one data set. Blocks while RevBayes works; call it off the main thread.
    func drawInCore() throws -> Draw {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-simulate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = try self.script(outputDirectory: directory)
        for (matrix, url) in script.dataFiles {
            try matrix.writeDataFile(dataFileURL: url)
        }
        let scriptFile = directory.appendingPathComponent("simulate.Rev")
        try script.text.write(to: scriptFile, atomically: true, encoding: .utf8)
        _ = revbayesBridge.takeOutput()
        guard revbayesBridge.sourceFile(scriptFile.path) == 0, FileManager.default.fileExists(atPath: script.output.path) else {
            throw SimulateError.failed(revbayesBridge.takeOutput() ?? "")
        }
        let matrices = try readMatrixDataTask(script.output)
        // simulated data are of the taxa of the model's data, and have their outgroup
        let source = analysis.arrows.filter { $0.to === self }.compactMap { ($0.from as? DataTool)?.dataMatrices.first }.first
        for matrix in matrices {
            matrix.matrixName = "simulated"
            matrix.outgroupTaxa = source?.outgroupTaxa ?? []
        }
        var tree: Tree?
        if let newick = try? String(contentsOf: directory.appendingPathComponent(Simulate.treeFileName), encoding: .utf8) {
            // (RevBayes writes the number of each node in square brackets, which are not part of the tree)
            let plain = newick.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
            tree = try? Tree(newickString: plain.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let written = (try? String(contentsOf: directory.appendingPathComponent(Simulate.valuesFileName), encoding: .utf8)) ?? ""
        return Draw(matrices: matrices, tree: tree, values: Simulate.values(inFile: written))
    }

    /// Simulate the data sets (as many as `replicates`), each from a new draw of the
    /// parameters. Blocks while RevBayes works; call it off the main thread.
    func simulateAll() throws -> (matrices: [DataMatrix], trees: [Tree], values: [ParameterTrace]) {
        var matrices: [DataMatrix] = []
        var trees: [Tree] = []
        var names: [String] = []
        var values: [String: [Double]] = [:]
        let count = max(replicates, 1)
        for replicate in 1...count {
            let draw = try drawInCore()
            for matrix in draw.matrices {
                if count > 1 { matrix.matrixName = "simulated_\(replicate)" }
                matrices.append(matrix)
            }
            if let tree = draw.tree { trees.append(tree) }
            for (name, value) in draw.values {
                if values[name] == nil { names.append(name) }
                values[name, default: []].append(value)
            }
        }
        // (a value for every data set, or the parameter is left out: a vector whose length changed)
        let traces = names.filter { values[$0]?.count == count }.map { ParameterTrace(name: $0, runs: [values[$0] ?? []]) }
        return (matrices, trees, traces)
    }

    /// Simulate an alignment and pass it on. Blocks while RevBayes works; call it off the main thread.
    func simulateInCore() throws -> [DataMatrix] {
        return try drawInCore().matrices
    }

    /// Give the tree and the values of the last simulation to the Tree Set and Number Set tools connected to the tool.
    func sendTrueValuesToConnectedTools() {
        for connection in analysis.arrows where connection.from === self {
            if connection.type == .treedata, let treeSet = connection.to as? TreeSet {
                treeSet.replaceTrees(from: self, with: trees)
            } else if connection.type == .parameterSamples, let numbers = connection.to as? NumberSet {
                numbers.traces = trueValues
            }
        }
    }

    // MARK: - Settings

    /// What the model connected to the tool will be simulated with, in words.
    var summary: String {
        guard let model = self.model else { return "No Model Tool is connected to the tool." }
        var lines = [model.taxaSourceSummary]
        if sitesOverride > 0 {
            lines.append("The sequences have \(sitesOverride) sites.")
        } else if model.dataMatrices.isEmpty {
            lines.append("The sequences have the number of sites the model says: \(model.ownSites), unless its variable says otherwise.")
        } else {
            lines.append("The sequences have as many sites as the data the model is connected to.")
        }
        lines.append("Parameters that are random variables are drawn anew for each data set; to simulate with a value of your choosing, make the parameter a constant in the model.")
        return lines.joined(separator: " ")
    }

    /// Choose how many data sets are simulated, and of how many sites.
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "Simulate"
        alert.informativeText = "Data are simulated from the model of the Model Tool connected to the tool: the parameters are drawn from their prior distributions, and the sequences from the model with those values. The tree and the values that were drawn are given to a Tree Set and a Number Set tool connected to the tool.\n\n\(summary)"
        func label(_ text: String, _ y: CGFloat) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            label.frame = NSRect(x: 0, y: y + 3, width: 170, height: 17)
            return label
        }
        let countField = NSTextField(string: String(replicates))
        countField.frame = NSRect(x: 175, y: 31, width: 70, height: 22)
        let sitesField = NSTextField(string: sitesOverride > 0 ? String(sitesOverride) : "")
        sitesField.placeholderString = "as the model"
        sitesField.frame = NSRect(x: 175, y: 0, width: 110, height: 22)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 56))
        for view in [label("Number of data sets:", 31), countField, label("Number of sites:", 0), sitesField] as [NSView] {
            accessory.addSubview(view)
        }
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if model != nil { alert.addButton(withTitle: "Taxa and Sites of the Model…") }
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response != .alertSecondButtonReturn, let self = self else { return }
            self.replicates = min(max(countField.integerValue, 1), 10000)
            self.sitesOverride = min(max(sitesField.integerValue, 0), 100_000_000)
            if response == .alertThirdButtonReturn {
                // (after this sheet has gone)
                DispatchQueue.main.async { self.model?.editOwnDimensions(in: window) }
            }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    /// Simulate in the background; `completion` is called on the main thread with an error message, or nil.
    func run(completion: @escaping (String?) -> Void) {
        delegate?.startProgressIndicator()
        DispatchQueue.global(qos: .userInitiated).async {
            var matrices: [DataMatrix] = []
            var trees: [Tree] = []
            var values: [ParameterTrace] = []
            var message: String?
            do {
                (matrices, trees, values) = try self.simulateAll()
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.delegate?.endProgressIndicator()
                if message == nil {
                    self.trees = trees
                    self.trueValues = values
                    self.propagateAlignedData(data: matrices)
                    self.sendTrueValuesToConnectedTools()
                }
                completion(message)
            }
        }
    }
}
