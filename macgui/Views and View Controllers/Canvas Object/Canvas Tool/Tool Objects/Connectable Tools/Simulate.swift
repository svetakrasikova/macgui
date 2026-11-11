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
class Simulate: DataTool {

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
        self.outlets = [Connector(type: .alignedData)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        // a tool saved before it could be connected to a model has no inlet
        if !inlets.contains(where: { $0.type == .purple }) {
            inlets.append(Connector(type: .purple))
        }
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

    /// The Rev script that builds the model without its observations and writes out the data it draws.
    func script(outputDirectory: URL) throws -> (text: String, dataFiles: [(matrix: DataMatrix, url: URL)], output: URL) {
        guard let model = self.model else { throw SimulateError.noModel }
        let generator = ModelRevGenerator(model: model, dataDirectory: outputDirectory, includeMoves: false)
        generator.ignoreObservations = true
        let modelScript = try generator.generate()
        guard let variable = modelScript.dataVariables.first else { throw SimulateError.noDataVariable }
        try modelScript.writeTreeFiles()
        let output = outputDirectory.appendingPathComponent(Simulate.outputFileName)
        var lines = ["# Written by the RevBayes GUI", "clear()", ""]
        lines.append(contentsOf: modelScript.lines)
        lines.append("writeNexus(filename=\(ModelRevGenerator.quoted(output.path)), \(variable))")
        return (lines.joined(separator: "\n") + "\n", modelScript.dataFiles, output)
    }

    /// Simulate an alignment and pass it on. Blocks while RevBayes works; call it off the main thread.
    func simulateInCore() throws -> [DataMatrix] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-simulate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = try self.script(outputDirectory: directory)
        for (matrix, url) in script.dataFiles {
            try matrix.writeNexusFile(dataFileURL: url)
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
        return matrices
    }

    /// Simulate in the background; `completion` is called on the main thread with an error message, or nil.
    func run(completion: @escaping (String?) -> Void) {
        delegate?.startProgressIndicator()
        DispatchQueue.global(qos: .userInitiated).async {
            var matrices: [DataMatrix] = []
            var message: String?
            do {
                matrices = try self.simulateInCore()
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.delegate?.endProgressIndicator()
                if message == nil {
                    self.propagateAlignedData(data: matrices)
                }
                completion(message)
            }
        }
    }
}
