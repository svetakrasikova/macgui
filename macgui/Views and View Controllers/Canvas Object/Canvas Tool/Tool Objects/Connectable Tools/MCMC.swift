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
        case generations, burnin, runs, sampleEvery, moves, variablesWithMoves, monitors, parameterTraces, outputFolderBookmark, jointMoves, customMonitors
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

    /// How often, in generations of burn-in, the moves are tuned. Zero leaves
    /// it to the tool: a tenth of the burn-in, so that they are tuned ten times.
    dynamic var tuningInterval: Int = 0 {
        didSet { settingsDidChange() }
    }

    /// How often the moves are tuned in burn-in, as it is run.
    var effectiveTuningInterval: Int {
        let automatic = max(burnin / 10, 1)
        guard tuningInterval > 0 else { return automatic }
        return burnin > 0 ? min(tuningInterval, burnin) : tuningInterval
    }

    /// The number of independent chains.
    dynamic var runs: Int = 1 {
        didSet { settingsDidChange() }
    }

    /// How often the parameters and the trees are sampled. Each monitor can
    /// also be given its own interval.
    var sampleEvery: Int {
        get {
            return monitor(.parameters).every
        }
        set {
            monitor(.parameters).every = max(newValue, 1)
            monitor(.trees).every = max(newValue, 1)
            settingsDidChange()
        }
    }

    /// The folder the files of each run are copied to, as a bookmark that the
    /// sandbox lets the app use again after a restart. Without one the files
    /// stay in a temporary folder.
    dynamic var outputFolderBookmark: Data? {
        didSet { settingsDidChange() }
    }

    /// The folder chosen for the files of the runs, if there is one and it can still be reached.
    var outputFolder: URL? {
        guard let bookmark = outputFolderBookmark else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    func setOutputFolder(_ url: URL?) {
        guard let url = url else {
            outputFolderBookmark = nil
            return
        }
        outputFolderBookmark = (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData())
    }

    /// Where the files of the last run were copied to, if they were.
    private(set) var savedRunFolder: URL?

    /// Copy the files of the run (script, data, log, trees) into a new,
    /// dated folder inside the chosen folder. Returns that folder.
    @discardableResult
    func copyRunFilesToOutputFolder() -> URL? {
        guard let source = outputDirectory, let folder = outputFolder else { return nil }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = (analysis.name.isEmpty ? "Analysis" : analysis.name).replacingOccurrences(of: "/", with: "-")
        let destination = folder.appendingPathComponent("\(name) \(formatter.string(from: Date()))")
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) where file.lastPathComponent != "setup.Rev" {
                try FileManager.default.copyItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent))
            }
            savedRunFolder = destination
            return destination
        } catch {
            log += "\nThe files of the run could not be copied to \(folder.path): \(error.localizedDescription)\n"
            return nil
        }
    }

    /// The seed of the random number generator, to make a run repeatable. Not
    /// saved and not yet offered in the window: a run normally uses a new seed.
    var seed: Int?

    /// What is recorded during the analysis: one setting of each kind.
    dynamic var monitors: [MonitorSetting] = MCMC.defaultMonitors() {
        didSet { settingsDidChange() }
    }

    class func defaultMonitors(every: Int = 10) -> [MonitorSetting] {
        return [MonitorSetting(kind: .parameters, every: every),
                MonitorSetting(kind: .trees, every: every),
                MonitorSetting(kind: .screen, every: max(every * 10, 100))]
    }

    func monitor(_ kind: MonitorSetting.Kind) -> MonitorSetting {
        if let setting = monitors.first(where: { $0.kind == kind }) {
            return setting
        }
        let setting = MCMC.defaultMonitors().first { $0.kind == kind }!
        monitors.append(setting)
        return setting
    }

    /// The moves of the analysis. See `updateMoves()`.
    dynamic var moves: [MoveSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Moves that act on several variables at once.
    dynamic var jointMoves: [JointMoveSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Monitors from RevBayes' list, besides the three that are always offered.
    dynamic var customMonitors: [CustomMonitorSetting] = [] {
        didSet { settingsDidChange() }
    }

    /// Whether the settings are still those a new MCMC Tool has: nothing the user chose would be lost by replacing them.
    var hasDefaultSettings: Bool {
        return generations == 10000 && burnin == 1000 && runs == 1 && tuningInterval == 0 && jointMoves.isEmpty && customMonitors.isEmpty
    }

    /// Take up what a script says of the analysis: the length of the chain and its burn-in, the
    /// number of chains, how often things are recorded, the further monitors and the joint moves.
    /// What the script does not say is left as it is.
    func adopt(_ settings: RevAnalysisSettings) {
        if let value = settings.generations, value > 0 { generations = value }
        if let value = settings.burnin, value >= 0 { burnin = value }
        if let value = settings.tuningInterval, value > 0 { tuningInterval = value }
        if let value = settings.runs, value >= 1 { runs = value }
        if let value = settings.parametersEvery, value >= 1 { monitor(.parameters).every = value }
        if let value = settings.treesEvery, value >= 1 { monitor(.trees).every = value }
        if let value = settings.screenEvery, value >= 1 { monitor(.screen).every = value }
        if !settings.customMonitors.isEmpty {
            customMonitors = settings.customMonitors.map { CustomMonitorSetting(revName: $0.revName, every: $0.every, arguments: $0.arguments, isEnabled: $0.isEnabled) }
        }
        if !settings.jointMoves.isEmpty {
            jointMoves = settings.jointMoves.map { JointMoveSetting(revName: $0.revName, weight: $0.weight, variables: $0.variables, directions: $0.directions, isEnabled: $0.isEnabled) }
        }
        settingsDidChange()
    }

    /// The Rev name and type of every variable of the connected model.
    func modelVariables() -> [(name: String, type: String)] {
        guard let model = self.model else { return [] }
        let generator = ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false)
        return (try? generator.generate().variables) ?? []
    }

    /// The variables that have been given their default moves. A variable in
    /// this list without moves is one the user removed the moves of.
    private var variablesWithMoves: [String] = []

    func settingsChanged() {
        settingsDidChange()
    }

    private func settingsDidChange() {
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    // MARK: - State of the run (not saved)

    dynamic var isRunning: Bool = false

    /// From 0 to 1.
    dynamic var progress: Double = 0.0

    /// The script that was run and what RevBayes printed.
    dynamic var log: String = ""

    /// How many trees and parameters the last run sampled. The samples
    /// themselves are not kept here: they are handed to the Tree Set and
    /// Number Set tools connected to the outlets, which hold and save them.
    private(set) var sampledTreeCount = 0
    private(set) var sampledParameterCount = 0

    /// Where the files of the last run are.
    private(set) var outputDirectory: URL?

    private var progressTimer: Timer?

    // MARK: - Life cycle

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.mcmc.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .purple)]
        self.outlets = [Connector(type: .treedata), Connector(type: .parameterSamples)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        if aDecoder.containsValue(forKey: Key.generations.rawValue) {
            generations = aDecoder.decodeInteger(forKey: Key.generations.rawValue)
            burnin = aDecoder.decodeInteger(forKey: Key.burnin.rawValue)
            runs = aDecoder.decodeInteger(forKey: Key.runs.rawValue)
            tuningInterval = aDecoder.decodeInteger(forKey: "tuningInterval")
            if let monitors = aDecoder.decodeObject(forKey: Key.monitors.rawValue) as? [MonitorSetting], !monitors.isEmpty {
                self.monitors = monitors
            } else {
                self.monitors = MCMC.defaultMonitors(every: max(aDecoder.decodeInteger(forKey: Key.sampleEvery.rawValue), 1))
            }
            moves = aDecoder.decodeObject(forKey: Key.moves.rawValue) as? [MoveSetting] ?? []
            variablesWithMoves = aDecoder.decodeObject(forKey: Key.variablesWithMoves.rawValue) as? [String] ?? []
            // (documents of earlier versions held the sampled parameters here as well; they are in the Number Set)
            trees = []
            outputFolderBookmark = aDecoder.decodeObject(forKey: Key.outputFolderBookmark.rawValue) as? Data
            jointMoves = aDecoder.decodeObject(forKey: Key.jointMoves.rawValue) as? [JointMoveSetting] ?? []
            customMonitors = aDecoder.decodeObject(forKey: Key.customMonitors.rawValue) as? [CustomMonitorSetting] ?? []
        }
        // a tool saved before parameters were sent on has only the tree outlet
        if !outlets.contains(where: { $0.type == .parameterSamples }) {
            outlets.append(Connector(type: .parameterSamples))
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(generations, forKey: Key.generations.rawValue)
        coder.encode(burnin, forKey: Key.burnin.rawValue)
        coder.encode(runs, forKey: Key.runs.rawValue)
        coder.encode(tuningInterval, forKey: "tuningInterval")
        coder.encode(sampleEvery, forKey: Key.sampleEvery.rawValue)
        coder.encode(monitors, forKey: Key.monitors.rawValue)
        coder.encode(moves, forKey: Key.moves.rawValue)
        coder.encode(variablesWithMoves, forKey: Key.variablesWithMoves.rawValue)
        coder.encode(outputFolderBookmark, forKey: Key.outputFolderBookmark.rawValue)
        coder.encode(jointMoves, forKey: Key.jointMoves.rawValue)
        coder.encode(customMonitors, forKey: Key.customMonitors.rawValue)
    }

    // MARK: - Moves

    /// The random variables of the connected model that the analysis samples.
    func sampledVariables() -> [SampledVariable] {
        guard let model = self.model else { return [] }
        let generator = ModelRevGenerator(model: model, dataDirectory: FileManager.default.temporaryDirectory, includeMoves: false)
        return (try? generator.generate().sampledVariables) ?? []
    }

    /// Bring the moves in line with the model: a variable that is new gets its
    /// default moves, and the moves of a variable that is gone are dropped.
    /// Moves the user changed or removed are left as they are.
    @discardableResult
    func updateMoves() -> [SampledVariable] {
        let variables = sampledVariables()
        guard model != nil, !variables.isEmpty || moves.isEmpty else { return variables }
        let names = Set(variables.map { $0.name })
        var updated = moves.filter { names.contains($0.variable) }
        var known = variablesWithMoves.filter { names.contains($0) }
        for variable in variables where !known.contains(variable.name) {
            known.append(variable.name)
            for move in variable.defaultMoves {
                updated.append(MoveSetting(variable: variable.name, revName: move.revName, weight: move.weight, options: move.options, onWhole: move.onWhole))
            }
        }
        // keep the moves in the order of the variables
        let order = Dictionary(uniqueKeysWithValues: variables.enumerated().map { ($1.name, $0) })
        updated = updated.enumerated().sorted {
            let a = order[$0.element.variable] ?? 0, b = order[$1.element.variable] ?? 0
            return a == b ? $0.offset < $1.offset : a < b
        }.map { $0.element }
        if updated.count != moves.count || known != variablesWithMoves || zip(updated, moves).contains(where: { $0 !== $1 }) {
            variablesWithMoves = known
            moves = updated
        }
        return variables
    }

    /// Discard the user's changes and give every variable its default moves.
    func resetMoves() {
        variablesWithMoves = []
        moves = []
        updateMoves()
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
        /// The whole analysis, as it would be run from the command line.
        var text: String
        /// Everything up to and including the creation of the mcmc object. The
        /// GUI runs this and then asks for the chain a segment at a time.
        var setupText: String
        /// The interval at which moves are tuned during burn-in.
        var tuningInterval: Int
        var dataFiles: [(matrix: DataMatrix, url: URL)]
        var variablesWithoutMoves: [String]
        var hasTree: Bool
    }

    static let outputPrefix = "samples"
    /// The monitors that record states for the nodes of a tree, and the file the tree is written to for summing them up.
    static let stateMonitors: Set<String> = ["mnJointConditionalAncestralState", "mnStochasticCharacterMap"]
    static let stateTreeFileName = "samples_state_tree.txt"

    /// The complete Rev script of the analysis: data, model, moves, monitors and the run.
    func script(outputDirectory: URL) throws -> Script {

        guard let model = self.model else { throw MCMCError.noModel }
        updateMoves()
        let generator = ModelRevGenerator(model: model, dataDirectory: outputDirectory)
        var chosen: [String: [MoveChoice]] = [:]
        for name in variablesWithMoves {
            chosen[name] = moves.filter { $0.variable == name && $0.isEnabled && $0.weight > 0 }.map { ($0.revName, $0.weight, $0.options, $0.onWhole) }
        }
        generator.chosenMoves = chosen
        let modelScript = try generator.generate()
        guard modelScript.lines.contains(where: { $0.contains("moves.append(") }) else { throw MCMCError.nothingToSample }

        let length = max(generations, 1)
        func file(_ ext: String) -> String {
            return ModelRevGenerator.quoted(outputDirectory.appendingPathComponent("\(MCMC.outputPrefix).\(ext)").path)
        }

        var lines: [String] = []
        lines.append("# Written by the RevBayes GUI")
        lines.append("clear()")
        // (the seed of this tool, or else the one the script the model was read from asked for)
        if let seed = seed ?? modelScript.seed {
            lines.append("seed(\(seed))")
        }
        lines.append("")
        lines.append("# The model")
        lines.append(contentsOf: modelScript.lines)
        // moves on several variables together; a variable that has left the model is left out
        let sampled = Set(modelScript.sampledVariables.map { $0.name })
        var jointLines: [String] = []
        for (index, move) in jointMoves.enumerated() where move.isEnabled && move.weight > 0 {
            let members = zip(move.variables, move.directions).filter { sampled.contains($0.0) }
            guard members.count >= 2 else { continue }
            let name = "joint_move_\(index + 1)"
            jointLines.append("\(name) = \(move.revName)(weight=\(ModelRevGenerator.number(move.weight)))")
            for (variable, up) in members {
                let direction = move.hasDirection ? ", up=\(up ? "TRUE" : "FALSE")" : ""
                if let range = modelScript.elementRanges[variable] {
                    // a variable on a plate is given element by element: together its elements are not one variable of RevBayes
                    jointLines.append("for (\(range.index) in \(range.first):\(range.last)) {")
                    jointLines.append("    \(name).addVariable(\(variable)[\(range.index)]\(direction))")
                    jointLines.append("}")
                } else {
                    jointLines.append("\(name).addVariable(\(variable)\(direction))")
                }
            }
            jointLines.append("moves.append( \(name) )")
        }
        if !jointLines.isEmpty {
            lines.append("# Moves on several variables together")
            lines.append(contentsOf: jointLines)
            lines.append("")
        }
        lines.append("mymodel = model(\(modelScript.anyVariable))")
        // The states recorded for the nodes of a tree are summed up on that
        // tree afterwards (in a Tree Set Summary tool): a tree that is not
        // sampled is written beside them, with the numbers of its nodes.
        let stateMonitors = customMonitors.filter { $0.isEnabled && $0.missingArguments.isEmpty && MCMC.stateMonitors.contains($0.revName) }
        if !stateMonitors.isEmpty {
            let named = stateMonitors.compactMap { monitor in ["tree", "cdbdp", "glhbdsp"].compactMap { monitor.arguments[$0] }.first { !$0.isEmpty } }.first
            let tree = named ?? modelScript.variables.first { $0.type.hasSuffix("Tree") }?.name
            if let tree = tree, tree != modelScript.treeVariable {
                lines.append("write(\(tree), filename=\(ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(MCMC.stateTreeFileName).path)))")
            }
        }
        lines.append("")
        lines.append("# What is recorded")
        lines.append("monitors = VectorMonitors()")
        let parameters = monitor(.parameters), trees = monitor(.trees), screen = monitor(.screen)
        if parameters.isEnabled {
            lines.append("monitors.append( mnModel(filename=\(file("log")), printgen=\(max(parameters.every, 1))) )")
        }
        if trees.isEnabled, let tree = modelScript.treeVariable {
            lines.append("monitors.append( mnFile(filename=\(file("trees")), printgen=\(max(trees.every, 1)), \(tree)) )")
        }
        if screen.isEnabled {
            lines.append("monitors.append( mnScreen(printgen=\(max(screen.every, 1))) )")
        }
        for (index, custom) in customMonitors.enumerated() where custom.isEnabled && custom.missingArguments.isEmpty {
            var arguments: [String] = []
            for parameter in custom.editableParameters {
                guard let value = custom.arguments[parameter.name], !value.isEmpty else { continue }
                // (further variables to record, which RevBayes takes without a name)
                arguments.append(parameter.isEllipsis ? value : "\(parameter.name)=\(parameter.type == "String" ? ModelRevGenerator.quoted(value) : value)")
            }
            let name = "\(MCMC.outputPrefix)_\(custom.revName)_\(index + 1).txt"   // not .log: those are read as parameter samples
            arguments.append("filename=\(ModelRevGenerator.quoted(outputDirectory.appendingPathComponent(name).path))")
            arguments.append("printgen=\(max(custom.every, 1))")
            lines.append("monitors.append( \(custom.revName)(\(arguments.joined(separator: ", "))) )")
        }
        lines.append("")
        lines.append("# The analysis")
        lines.append("mymcmc = mcmc(mymodel, monitors, moves, nruns=\(max(runs, 1)), combine=\"none\")")
        // the GUI reports progress itself, segment by segment; RevBayes' screen
        // monitor would print its heading again for every segment
        let setupText = lines.filter { !$0.contains("mnScreen(") }.joined(separator: "\n") + "\n"
        let tuningInterval = effectiveTuningInterval
        if burnin > 0 {
            lines.append("mymcmc.burnin(generations=\(burnin), tuningInterval=\(tuningInterval))")
        }
        lines.append("mymcmc.run(generations=\(length))")

        // the trees the model reads are written where the script looks for them
        try modelScript.writeTreeFiles()

        return Script(text: lines.joined(separator: "\n") + "\n",
                      setupText: setupText,
                      tuningInterval: tuningInterval,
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
            try matrix.writeDataFile(dataFileURL: url)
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

    enum RunOutcome: Equatable {
        case finished
        /// Stopped by the user; the samples taken so far are kept.
        case stopped
        case failed(String)
    }

    /// The most generations run in one segment. The length is otherwise chosen
    /// so that a segment takes about a third of a second.
    var longestSegment: Int = 100_000

    private let cancelLock = NSLock()
    private var cancelRequested = false

    /// Ask a running analysis to stop. It stops at the end of the segment of
    /// the chain it is on, which is a fraction of a second of work.
    func cancel() {
        cancelLock.lock()
        cancelRequested = true
        cancelLock.unlock()
    }

    private var isCancelled: Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelRequested
    }

    /// The samples of earlier passes, when the tool is run repeatedly in a
    /// loop, and what was last handed on. They are held only while the
    /// analysis is running, so that each pass can add to the ones before.
    private var earlierTrees: [Tree] = []
    private var earlierTraces: [ParameterTrace] = []
    private var deliveredTrees: [Tree] = []
    private var deliveredTraces: [ParameterTrace] = []
    private var earlierRunLengths: [Int] = []
    private var deliveredRunLengths: [Int] = []

    /// Keep the samples taken so far, so that the next run adds to them: for
    /// the second and later passes of a loop.
    func keepResultsForNextRun() {
        earlierTrees = deliveredTrees
        earlierTraces = deliveredTraces
        earlierRunLengths = deliveredRunLengths
    }

    /// Let go of the samples held while the analysis was running: the tools
    /// that collect them have them.
    func releaseResults() {
        earlierTrees = []
        earlierTraces = []
        deliveredTrees = []
        deliveredTraces = []
        earlierRunLengths = []
        deliveredRunLengths = []
    }

    /// Forget the samples of an earlier run, on the tools that collect them.
    func clearResults() {
        releaseResults()
        sampledTreeCount = 0
        sampledParameterCount = 0
        progress = 0.0
        for connection in analysis.arrows where connection.from === self {
            if let treeSet = connection.to as? TreeSet {
                treeSet.removeTreeSource(hash: self.description.hashValue)
            } else if let numbers = connection.to as? NumberSet {
                numbers.traces = []
            }
        }
    }

    /// One command to the core. Returns whether it succeeded.
    private func send(_ command: String) -> Bool {
        return revbayesBridge.sendParser(command) == 0
    }

    /// Run the analysis in the background. `completion` is called on the main thread.
    ///
    /// The chain is run as a series of short segments. RevBayes continues the
    /// chain from where it is each time ("Appending to previous MCMC
    /// simulation"), so it is one chain with every generation sampled once.
    /// It is not draw for draw the chain a single call would give, because
    /// RevBayes rebuilds its random schedule of moves on each call. Between
    /// segments the progress and the samples so far are passed on, and a
    /// request to stop is honoured.
    func run(completion: ((RunOutcome) -> Void)? = nil) {

        guard !isRunning else {
            completion?(.failed(MCMCError.alreadyRunning.localizedDescription))
            return
        }

        let setupFile: URL
        let script: Script
        do {
            let prepared = try prepareRun()
            script = prepared.script
            setupFile = prepared.scriptFile.deletingLastPathComponent().appendingPathComponent("setup.Rev")
            try script.setupText.write(to: setupFile, atomically: true, encoding: .utf8)
            log = script.text + "\n"
            if !script.variablesWithoutMoves.isEmpty {
                log += "Warning: no move is used for \(script.variablesWithoutMoves.joined(separator: ", ")), so it will keep its starting value.\n\n"
            }
        } catch {
            log = "The analysis could not be started.\n\n\(error.localizedDescription)\n"
            completion?(.failed(error.localizedDescription))
            return
        }

        cancelLock.lock()
        cancelRequested = false
        cancelLock.unlock()
        isRunning = true
        progress = 0.0
        // (the bar says that the chain is running, and how far it is: no spinner as well)
        delegate?.showProgress(0.0)
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.log += self.revbayesBridge.takeOutput() ?? ""
        }

        let burnin = max(self.burnin, 0)
        let generations = max(self.generations, 1)
        let total = Double(burnin + generations)

        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.revbayesBridge.takeOutput()
            var outcome: RunOutcome = .finished
            var setupOutput = ""
            if self.revbayesBridge.sourceFile(setupFile.path) != 0 {
                setupOutput = self.revbayesBridge.takeOutput() ?? ""
                outcome = .failed("RevBayes could not set up the analysis.\n\n" + MCMC.errorReport(in: setupOutput))
            }

            // the length of a segment is adjusted to take about a third of a second
            var segment = 20
            var lastResults = Date.distantPast
            let reportEvery = self.monitor(.screen).isEnabled ? max(self.monitor(.screen).every, 1) : 0
            func runSegments(of length: Int, done alreadyDone: Int, multipleOf unit: Int, andOneMore: Bool = false, phase: String, command: (Int, Int) -> String) {
                var done = 0
                var reported = 0
                while done < length, outcome == .finished {
                    if self.isCancelled {
                        outcome = .stopped
                        break
                    }
                    var n = min(max(segment / unit, 1) * unit + (andOneMore ? 1 : 0), length - done)
                    if n <= 0 { n = length - done }
                    let started = Date()
                    // RevBayes describes the run once, with the first segment
                    if !self.send(command(n, done == 0 ? 1 : 0)) {
                        let output = self.revbayesBridge.takeOutput() ?? ""
                        setupOutput += output
                        outcome = .failed("RevBayes reported an error while the chain was running.\n\n" + MCMC.errorReport(in: output))
                        break
                    }
                    done += n
                    let elapsed = max(Date().timeIntervalSince(started), 0.001)
                    segment = min(max(Int(Double(n) * 0.33 / elapsed), 1), max(self.longestSegment, 1))

                    let fraction = Double(alreadyDone + done) / total
                    let sampling = alreadyDone > 0 || burnin == 0
                    var trees: [[Tree]]?
                    var traces: [ParameterTrace]?
                    if sampling, Date().timeIntervalSince(lastResults) > 1.0, done < length {
                        lastResults = Date()
                        trees = self.readSampledTreesByRun()
                        traces = self.readSampledParameters()
                    }
                    var report: String?
                    if reportEvery > 0, done / reportEvery > reported || done == length {
                        reported = done / reportEvery
                        report = "   \(phase): generation \(done) of \(length)\n"
                    }
                    DispatchQueue.main.async {
                        self.progress = fraction
                        self.delegate?.showProgress(fraction)
                        if let report = report {
                            self.log += (self.revbayesBridge.takeOutput() ?? "") + report
                        }
                        if let trees = trees, let traces = traces {
                            self.deliver(treeRuns: trees, traces: traces)
                        }
                    }
                }
            }

            if outcome == .finished, burnin > 0 {
                // Whole tuning intervals, and one generation more. RevBayes
                // does not tune the moves at the last generation of a burn-in,
                // and counts what the moves did from the start of each one: a
                // piece of exactly one interval would never be tuned at all.
                // With a generation to spare, every interval of a piece ends
                // in a tuning, with a whole interval behind it to go by.
                runSegments(of: burnin, done: 0, multipleOf: script.tuningInterval, andOneMore: true, phase: "Burn-in") {
                    "mymcmc.burnin(generations=\($0), tuningInterval=\(script.tuningInterval), verbose=\($1))"
                }
            }
            if outcome == .finished {
                runSegments(of: generations, done: burnin, multipleOf: 1, phase: "Sampling") { "mymcmc.run(generations=\($0), verbose=\($1))" }
            }

            let output = setupOutput + (self.revbayesBridge.takeOutput() ?? "")
            let treeRuns = self.readSampledTreesByRun()
            let trees = treeRuns.flatMap { $0 }
            let traces = self.readSampledParameters()
            DispatchQueue.main.async {
                self.progressTimer?.invalidate()
                self.progressTimer = nil
                self.log += output
                switch outcome {
                case .finished:
                    self.progress = 1.0
                    self.log += "\nThe analysis is complete: \(trees.count) trees and \(traces.count) parameters were sampled.\n"
                case .stopped:
                    self.log += "\nThe analysis was stopped. The \(trees.count) trees sampled so far are kept.\n"
                case .failed:
                    self.log += "\nThe analysis stopped with an error.\n"
                }
                self.isRunning = false
                self.delegate?.showProgress(nil)
                if let saved = self.copyRunFilesToOutputFolder() {
                    self.log += "The files of the run are in \(saved.path)\n"
                }
                if case .failed = outcome {
                    // the samples of a failed run are not passed on
                } else {
                    self.deliver(treeRuns: treeRuns, traces: traces)
                    NotificationCenter.default.post(name: .didUpdateDocument, object: self)
                }
                completion?(outcome)
            }
        }
    }

    /// What RevBayes said went wrong, taken from what it printed: its error
    /// message and the statement it could not carry out.
    class func errorReport(in output: String) -> String {
        var lines: [String] = []
        var inError = false
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Error") || trimmed.hasPrefix("The statement that failed") {
                inError = true
            } else if trimmed.isEmpty {
                inError = false
            }
            if inError && !trimmed.isEmpty {
                lines.append(trimmed)
            }
        }
        var report = lines.joined(separator: "\n").replacingOccurrences(of: "Error:\t", with: "Error: ")
        // A tree is drawn from the priors when its variable is made, before the observed tree is set.
        // With wide priors RevBayes can fail to draw one; another start usually finds one.
        if report.contains("tree could not be simulated") {
            report += "\nRevBayes draws a tree from the priors before the observed tree is set, and this time it found none. Running the analysis again usually works."
        }
        return report.isEmpty ? "RevBayes gave no reason. The log of the MCMC Tool has what it printed." : report
    }

    /// Take the samples read from the files of the run and pass them on.
    private func deliver(treeRuns: [[Tree]], traces: [ParameterTrace]) {
        deliveredTrees = earlierTrees + treeRuns.flatMap { $0 }
        deliveredRunLengths = earlierRunLengths + treeRuns.map { $0.count }
        // each pass of a loop adds its runs to those of the passes before
        var combined = earlierTraces.map { ParameterTrace(name: $0.name, runs: $0.runs) }
        for trace in traces {
            if let existing = combined.first(where: { $0.name == trace.name }) {
                existing.runs.append(contentsOf: trace.runs)
            } else {
                combined.append(trace)
            }
        }
        deliveredTraces = combined
        sampledTreeCount = deliveredTrees.count
        sampledParameterCount = combined.count
        sendTreesToConnectedTools()
        sendParametersToConnectedTools()
    }

    /// Add the tools that sum up the sampled trees as a script does after its
    /// chain: a Tree Set tool that collects the trees, with the burn-in the
    /// script reads them with, and a Tree Set Summary tool for each tree the
    /// script makes of them (mapTree, mccTree, consensusTree). The tools are
    /// put to the right of this one. Returns them, the Tree Set first; none if
    /// the script makes no such tree.
    @discardableResult
    func addTreeSummaryTools(for settings: RevAnalysisSettings) -> [ToolObject] {
        guard !settings.treeSummaries.isEmpty else { return [] }
        let frame = frameOnCanvas
        // (a tool for each kind of tree; a script may make the same kind for several characters)
        let treeSet = TreeSet(frameOnCanvas: frame.offsetBy(dx: 200, dy: 0), analysis: analysis)
        guard let arrow = Connection(to: treeSet, from: self, type: .treedata) else { return [] }
        analysis.arrows.append(arrow)
        // RevBayes' readTreeTrace leaves out the first quarter of the trees unless told otherwise
        var fraction = 0.25
        if let written = settings.treeSummaries.compactMap({ $0["burnin"] }).first, let number = Double(written) {
            if number < 1 {
                fraction = number
            } else {
                // a number of trees: as a share of those the chain is to give
                let sampled = Double(generations) / Double(max(monitor(.trees).every, 1))
                fraction = sampled > 0 ? min(number / sampled, 0.99) : fraction
            }
        }
        treeSet.burninFraction = fraction
        var tools: [ToolObject] = [treeSet]
        for (row, written) in settings.treeSummaries.enumerated() {
            guard let kind = TreeSetSummary.Kind(revName: written["kind"] ?? "") else { continue }
            let summary = TreeSetSummary(frameOnCanvas: frame.offsetBy(dx: 400, dy: CGFloat(row) * 110), analysis: analysis)
            summary.kind = kind
            var options: [String] = []
            for option in (written["options"] ?? "").components(separatedBy: ", ") where !option.isEmpty {
                if kind == .consensus {
                    // the consensus is worked out here: only how many of the trees a group has to be in is taken
                    if option.hasPrefix("cutoff="), let cutoff = Double(option.dropFirst(7)) { summary.threshold = TreeSetSummary.acceptable(cutoff) }
                } else {
                    options.append(option)
                }
            }
            summary.options = options.joined(separator: ", ")
            guard let arrow = Connection(to: summary, from: treeSet, type: .treeSummary) else { continue }
            analysis.arrows.append(arrow)
            tools.append(summary)
        }
        analysis.tools.append(contentsOf: tools)
        return tools
    }

    /// What has to be put right before the tool can run. Empty if it is ready.
    func settingsProblems() -> [String] {
        guard let model = self.model else { return ["No Model Tool is connected to its inlet."] }
        var problems: [String] = []
        if generations < 1 { problems.append("The number of generations must be at least 1.") }
        if runs < 1 { problems.append("The number of runs must be at least 1.") }
        if !monitors.contains(where: { $0.isEnabled && $0.kind != .screen }) {
            problems.append("No monitor is switched on, so nothing would be recorded.")
        }
        for custom in customMonitors where custom.isEnabled && !custom.missingArguments.isEmpty {
            problems.append("\(custom.revName) needs a value for \(custom.missingArguments.joined(separator: ", ")).")
        }
        // the moves can only be judged if the model is complete; if it is
        // not, the Model Tool reports that itself
        guard model.isResolved else { return problems }
        let variables = updateMoves()
        if variables.isEmpty {
            problems.append("The model has no random variable to sample.")
        }
        let jointlyMoved = Set(jointMoves.filter { $0.isEnabled && $0.weight > 0 && $0.variables.count >= 2 }.flatMap { $0.variables })
        for variable in variables where !jointlyMoved.contains(variable.name) && !moves.contains(where: { $0.variable == variable.name && $0.isEnabled && $0.weight > 0 }) {
            problems.append("No move is switched on for \(variable.name).")
        }
        return problems
    }

    /// Give the sampled trees to the Tree Set tools connected to the outlet,
    /// replacing the trees of an earlier run.
    func sendTreesToConnectedTools() {
        for connection in analysis.arrows where connection.type == .treedata && connection.from === self {
            guard let treeSet = connection.to as? TreeSet else { continue }
            treeSet.replaceTrees(from: self, with: deliveredTrees, runLengths: deliveredRunLengths)
        }
    }

    /// Give the sampled parameters to the Numbers tools connected to the outlet.
    func sendParametersToConnectedTools() {
        for connection in analysis.arrows where connection.type == .parameterSamples && connection.from === self {
            (connection.to as? NumberSet)?.traces = deliveredTraces
        }
    }

    // MARK: - Results

    /// The files of the last run with the given extension, one per chain.
    func outputFiles(withExtension ext: String, in folder: URL? = nil) -> [URL] {
        guard let directory = folder ?? outputDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == ext && $0.lastPathComponent.hasPrefix(MCMC.outputPrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The trees sampled by the last run.
    func readSampledTrees() -> [Tree] {
        return readSampledTreesByRun().flatMap { $0 }
    }

    /// The trees sampled by the last run, run by run (RevBayes writes a file for each).
    /// If the tree of the model is not sampled but a monitor writes it with
    /// values on its branches (mnExtNewick, with the rates of a relaxed model,
    /// say), the trees are those: each keeps what RevBayes wrote on it.
    /// - Parameter folder: the folder of the run, if it is not that of the tool's last run.
    func readSampledTreesByRun(in folder: URL? = nil) -> [[Tree]] {
        var files = outputFiles(withExtension: "trees", in: folder)
        if files.isEmpty {
            let prefix = "\(MCMC.outputPrefix)_mnExtNewick_"
            let written = outputFiles(withExtension: "txt", in: folder).filter { $0.lastPathComponent.hasPrefix(prefix) }
            // (of the first such monitor, if there are several)
            if let first = written.first?.lastPathComponent.dropFirst(prefix.count).prefix(while: { $0.isNumber }) {
                files = written.filter { $0.lastPathComponent.dropFirst(prefix.count).prefix(while: { $0.isNumber }) == first }
            }
        }
        var runs: [[Tree]] = []
        for file in files {
            guard let contents = try? String(contentsOf: file, encoding: .utf8) else { continue }
            runs.append(MCMC.trees(inTrace: contents))
        }
        return runs
    }

    /// The trees of a table of sampled trees, as RevBayes writes it. They are
    /// read as any file of trees is (a rooted tree is written with a length
    /// on its root, which the plain reader of trees does not take); a tree
    /// with values on its nodes besides their numbers keeps the text it was read from.
    class func trees(inTrace contents: String) -> [Tree] {
        guard contents.range(of: #"\[&(?!index=\d+\])"#, options: .regularExpression) != nil else {
            return TreeFileReader.trees(in: contents)
        }
        var trees: [Tree] = []
        for line in contents.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) where !line.hasPrefix("#") {
            guard let last = line.split(separator: "\t").last, last.hasPrefix("("), let tree = TreeFileReader.trees(in: String(last)).first else { continue }
            tree.annotatedNewick = String(last).trimmingCharacters(in: .whitespaces)
            trees.append(tree)
        }
        return trees
    }

    /// The parameters sampled by the last run.
    func readSampledParameters() -> [ParameterTrace] {
        let logs = outputFiles(withExtension: "log").compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        return ParameterTrace.traces(fromLogs: logs)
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
