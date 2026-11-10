//
//  MCMC.swift
//  macgui
//
//  Samples the posterior distribution of the model it is connected to by
//  running a Markov chain Monte Carlo analysis in the RevBayes core.
//

import Cocoa

@objcMembers
class MCMC: DataTool {

    enum Key: String {
        case generations, burnin, runs, sampleEvery
    }

    enum MCMCError: Error, LocalizedError {
        case noModel
        case nothingToSample
        case alreadyRunning

        var errorDescription: String? {
            switch self {
            case .noModel: return "Connect a Model Tool to the MCMC Tool first."
            case .nothingToSample: return "The model has no random variable that can be sampled."
            case .alreadyRunning: return "The analysis is already running."
            }
        }
    }

    override var dataToolType: DataTool.DataToolType {
        return .treeData
    }

    // MARK: - Settings

    /// The length of the chain.
    dynamic var generations: Int = 10000 {
        didSet { settingsDidChange() }
    }

    /// Generations run before sampling starts, during which the moves are tuned.
    dynamic var burnin: Int = 1000 {
        didSet { settingsDidChange() }
    }

    /// The number of independent chains.
    dynamic var runs: Int = 1 {
        didSet { settingsDidChange() }
    }

    /// A sample is written every this many generations.
    dynamic var sampleEvery: Int = 10 {
        didSet { settingsDidChange() }
    }

    private func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
    }

    // MARK: - State of the run (not saved)

    dynamic var isRunning: Bool = false

    /// From 0 to 1.
    dynamic var progress: Double = 0.0

    /// The script that was run and what RevBayes printed.
    dynamic var log: String = ""

    /// Where the files of the last run are.
    private(set) var outputDirectory: URL?

    private var progressTimer: Timer?

    // MARK: - Life cycle

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.mcmc.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .purple)]
        self.outlets = [Connector(type: .treedata)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: Key.generations.rawValue) {
            generations = aDecoder.decodeInteger(forKey: Key.generations.rawValue)
            burnin = aDecoder.decodeInteger(forKey: Key.burnin.rawValue)
            runs = aDecoder.decodeInteger(forKey: Key.runs.rawValue)
            sampleEvery = aDecoder.decodeInteger(forKey: Key.sampleEvery.rawValue)
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(generations, forKey: Key.generations.rawValue)
        coder.encode(burnin, forKey: Key.burnin.rawValue)
        coder.encode(runs, forKey: Key.runs.rawValue)
        coder.encode(sampleEvery, forKey: Key.sampleEvery.rawValue)
    }

    // MARK: - The model

    /// The Model Tool connected to the inlet.
    var model: Model? {
        for connection in analysis.arrows where connection.to === self {
            if let model = connection.from as? Model {
                return model
            }
        }
        return nil
    }

    // MARK: - The script

    struct Script {
        var text: String
        var dataFiles: [(matrix: DataMatrix, url: URL)]
        var variablesWithoutMoves: [String]
        var hasTree: Bool
    }

    static let outputPrefix = "samples"

    /// The complete Rev script of the analysis: data, model, moves, monitors and the run.
    func script(outputDirectory: URL) throws -> Script {

        guard let model = self.model else { throw MCMCError.noModel }
        let modelScript = try ModelRevGenerator(model: model, dataDirectory: outputDirectory).generate()
        guard modelScript.lines.contains(where: { $0.contains("moves.append(") }) else { throw MCMCError.nothingToSample }

        let every = max(sampleEvery, 1)
        let length = max(generations, 1)
        func file(_ ext: String) -> String {
            return ModelRevGenerator.quoted(outputDirectory.appendingPathComponent("\(MCMC.outputPrefix).\(ext)").path)
        }

        var lines: [String] = []
        lines.append("# Written by the RevBayes GUI")
        lines.append("clear()")
        lines.append("")
        lines.append("# The model")
        lines.append(contentsOf: modelScript.lines)
        lines.append("mymodel = model(\(modelScript.anyVariable))")
        lines.append("")
        lines.append("# What is recorded")
        lines.append("monitors = VectorMonitors()")
        lines.append("monitors.append( mnModel(filename=\(file("log")), printgen=\(every)) )")
        if let tree = modelScript.treeVariable {
            lines.append("monitors.append( mnFile(filename=\(file("trees")), printgen=\(every), \(tree)) )")
        }
        lines.append("monitors.append( mnScreen(printgen=\(max(every, length / 20))) )")
        lines.append("")
        lines.append("# The analysis")
        lines.append("mymcmc = mcmc(mymodel, monitors, moves, nruns=\(max(runs, 1)), combine=\"none\")")
        if burnin > 0 {
            lines.append("mymcmc.burnin(generations=\(burnin), tuningInterval=\(max(burnin / 10, 1)))")
        }
        lines.append("mymcmc.run(generations=\(length))")

        return Script(text: lines.joined(separator: "\n") + "\n",
                      dataFiles: modelScript.dataFiles,
                      variablesWithoutMoves: modelScript.variablesWithoutMoves,
                      hasTree: modelScript.treeVariable != nil)
    }

    // MARK: - Running

    /// Writes the script and its data to a new directory. Returns the script file.
    func prepareRun() throws -> (scriptFile: URL, script: Script) {

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-mcmc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = try self.script(outputDirectory: directory)
        for (matrix, url) in script.dataFiles {
            try matrix.writeNexusFile(dataFileURL: url)
        }
        let scriptFile = directory.appendingPathComponent("analysis.Rev")
        try script.text.write(to: scriptFile, atomically: true, encoding: .utf8)
        outputDirectory = directory
        return (scriptFile, script)
    }

    /// Run the script in the core. Blocks until the analysis is done; returns
    /// whether it succeeded and what RevBayes printed.
    func runInCore(scriptFile: URL) -> (succeeded: Bool, output: String) {
        _ = revbayesBridge.takeOutput()
        let result = revbayesBridge.sourceFile(scriptFile.path)
        return (result == 0, revbayesBridge.takeOutput() ?? "")
    }

    /// Start the analysis in the background. `completion` is called on the main thread.
    func run(completion: ((Bool) -> Void)? = nil) {

        guard !isRunning else {
            completion?(false)
            return
        }

        let scriptFile: URL
        do {
            let prepared = try prepareRun()
            scriptFile = prepared.scriptFile
            log = prepared.script.text + "\n"
            if !prepared.script.variablesWithoutMoves.isEmpty {
                log += "Warning: no move is known for \(prepared.script.variablesWithoutMoves.joined(separator: ", ")), so it will keep its starting value.\n\n"
            }
        } catch {
            log = "The analysis could not be started.\n\n\(error.localizedDescription)\n"
            completion?(false)
            return
        }

        isRunning = true
        progress = 0.0
        delegate?.startProgressIndicator()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateProgress()
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let (succeeded, output) = self.runInCore(scriptFile: scriptFile)
            let trees = succeeded ? self.readSampledTrees() : []
            DispatchQueue.main.async {
                self.progressTimer?.invalidate()
                self.progressTimer = nil
                self.log += output
                self.log += succeeded ? "\nThe analysis is complete: \(trees.count) trees were sampled.\n" : "\nThe analysis stopped with an error.\n"
                self.progress = succeeded ? 1.0 : self.progress
                self.isRunning = false
                self.delegate?.endProgressIndicator()
                if succeeded {
                    self.trees = trees
                    self.sendTreesToConnectedTools()
                }
                completion?(succeeded)
            }
        }
    }

    /// Give the sampled trees to the Tree Set tools connected to the outlet,
    /// replacing the trees of an earlier run.
    func sendTreesToConnectedTools() {
        for connection in analysis.arrows where connection.type == .treedata && connection.from === self {
            guard let treeSet = connection.to as? TreeSet else { continue }
            treeSet.removeTreeSource(hash: self.description.hashValue)
            treeSet.connectTreeData(from: self)
        }
    }

    /// Show what RevBayes has printed so far and how far the chain has got.
    private func updateProgress() {
        log += revbayesBridge.takeOutput() ?? ""
        guard let logFile = outputFiles(withExtension: "log").first,
              let contents = try? String(contentsOf: logFile, encoding: .utf8) else { return }
        let samples = contents.split(separator: "\n").filter { !$0.hasPrefix("#") }.count - 1   // without the header
        let expected = max(generations, 1) / max(sampleEvery, 1) + 1
        progress = min(max(Double(samples) / Double(expected), 0.0), 1.0)
    }

    // MARK: - Results

    /// The files of the last run with the given extension, one per chain.
    func outputFiles(withExtension ext: String) -> [URL] {
        guard let directory = outputDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == ext && $0.lastPathComponent.hasPrefix(MCMC.outputPrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The trees sampled by the last run.
    func readSampledTrees() -> [Tree] {
        var trees: [Tree] = []
        for file in outputFiles(withExtension: "trees") {
            guard let contents = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for newick in MCMC.newickStrings(inTreeTrace: contents) {
                if let tree = try? Tree(newickString: newick) {
                    trees.append(tree)
                }
            }
        }
        return trees
    }

    /// RevBayes writes sampled trees as a table with the tree in the last
    /// column, in Newick format with a comment such as [&index=3] on each node.
    class func newickStrings(inTreeTrace contents: String) -> [String] {
        var strings: [String] = []
        for line in contents.split(separator: "\n") {
            guard !line.hasPrefix("#"), let last = line.split(separator: "\t").last else { continue }
            var newick = ""
            var depth = 0
            for character in last {
                if character == "[" {
                    depth += 1
                } else if character == "]" {
                    depth = max(depth - 1, 0)
                } else if depth == 0 {
                    newick.append(character)
                }
            }
            newick = newick.trimmingCharacters(in: .whitespaces)
            if newick.hasPrefix("(") && newick.hasSuffix(";") {
                strings.append(newick)
            }
        }
        return strings
    }
}
