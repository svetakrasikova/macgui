//
//  RunPaup.swift
//  macgui
//
//  Created by Svetlana Krasikova on 8/12/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

extension Notification.Name {
    /// PAUP* was chosen, or forgotten: the PAUP* Tool is now unlocked, or locked.
    static let paupLocationDidChange = Notification.Name("paupLocationDidChange")
}

/// Where PAUP* is on this computer.
///
/// PAUP* is not part of the program: the person who uses the PAUP* Tool has a copy of their
/// own, and tells the program where it is, once, in the Settings window. Until then the tool
/// is locked. The program remembers the place as a bookmark, which still finds the file if it
/// is renamed or moved to another folder of the same disk.
///
/// (This is why the app does not run in the App Sandbox: a sandboxed app is not allowed to run
/// a program that is not built into it, whether the user chose it or the app made a copy.)
enum PaupLocation {

    static let defaultsKey = "paupBookmark"

    /// What to do to unlock the PAUP* Tool.
    static let advice = "Choose your copy of PAUP* in Settings, under the PAUP* tab."

    /// Whether to go on as if PAUP* had not been chosen, whatever is remembered. It is set by
    /// starting the program with REVBAYES_NO_PAUP in its environment: a way to see the program
    /// as someone without PAUP* sees it, and to check that the tests do not need PAUP*.
    static var isHidden = ProcessInfo.processInfo.environment["REVBAYES_NO_PAUP"] != nil

    /// The bookmark of the copy the user chose, as it is kept.
    static var bookmark: Data? {
        get { return UserDefaults.standard.data(forKey: defaultsKey) }
        set {
            guard newValue != bookmark else { return }
            if let data = newValue { UserDefaults.standard.set(data, forKey: defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: defaultsKey) }
            NotificationCenter.default.post(name: .paupLocationDidChange, object: nil)
        }
    }

    /// The copy the user chose, if one was chosen and it is still there.
    static var chosen: URL? {
        guard !isHidden, let bookmark = bookmark else { return nil }
        var isStale = false
        let url = (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale))
            ?? (try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale))
        guard let found = url else { return nil }
        let scoped = found.startAccessingSecurityScopedResource()
        defer { if scoped { found.stopAccessingSecurityScopedResource() } }
        guard isProgram(found) else { return nil }
        return found
    }

    /// The PAUP* to search with, if there is one.
    static var url: URL? {
        return chosen
    }

    /// Whether the PAUP* Tool can be used.
    static var isAvailable: Bool {
        return url != nil
    }

    /// Whether the file is one that can be run: a file, not a folder, that someone is allowed
    /// to run.
    static func isProgram(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
        guard let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber else { return false }
        return permissions.intValue & 0o111 != 0
    }

    /// Start the program, to see that it can be run from this app, and end it. Returns what
    /// went wrong, or nil if it was started. (PAUP* that is given nothing to read quits.)
    static func problemStarting(_ url: URL) -> String? {
        let process = Process()
        process.executableURL = url
        process.arguments = []
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do {
            try process.run()
        } catch {
            return error.localizedDescription
        }
        if ended.wait(timeout: .now() + 3) == .timedOut {
            // still running: it was started, which is all that is asked
            process.terminate()
            return nil
        }
        if process.terminationReason == .uncaughtSignal {
            return "The system stopped it as soon as it was started (signal \(process.terminationStatus))."
        }
        return nil
    }

    /// Remember where PAUP* is.
    static func remember(_ url: URL) throws {
        guard isProgram(url) else { throw RunBinaryError.launchPathError }
        bookmark = try (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? url.bookmarkData()
    }

    /// Forget where PAUP* is. The PAUP* Tool is locked again.
    static func forget() {
        bookmark = nil
    }

    /// Let the user browse for PAUP*, and remember the file that is chosen. Returns whether
    /// one was chosen.
    @discardableResult
    static func choose() -> Bool {
        while true {
            let panel = NSOpenPanel()
            panel.message = "Choose the PAUP* program."
            panel.prompt = "Choose"
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.treatsFilePackagesAsDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            let wrong = NSAlert()
            if !isProgram(url) {
                wrong.messageText = "“\(url.lastPathComponent)” is not a program."
                wrong.informativeText = "Choose the PAUP* program itself: the file that is run, not the folder or the disk image it came in."
            } else if let problem = problemStarting(url) {
                wrong.messageText = "“\(url.lastPathComponent)” could not be started."
                wrong.informativeText = problem
            } else {
                do {
                    try remember(url)
                    return true
                } catch {
                    wrong.messageText = "The program could not remember where “\(url.lastPathComponent)” is."
                    wrong.informativeText = error.localizedDescription
                }
            }
            wrong.addButton(withTitle: "Choose Again")
            wrong.addButton(withTitle: "Cancel")
            guard wrong.runModal() == .alertFirstButtonReturn else { return false }
        }
    }

    /// How PAUP* is cited.
    static let citation = "Swofford, D. L. 2003. PAUP*. Phylogenetic Analysis Using Parsimony (and Other Methods). Version 4. Sinauer Associates, Sunderland, Massachusetts."

    /// What the user is told about giving credit for PAUP*.
    static let attributionTitle = "Proper attribution of the PAUP* program"
    static let attributionText = "PAUP* is a separate program written by Dr. David Swofford. If you publish any analysis that uses the PAUP* tool, make certain to properly cite the program:\n\n" + citation

    /// Tell the user how to give credit for PAUP*. It is shown when PAUP* has been chosen, and
    /// nothing else can be done in the program until it is dismissed.
    static func showAttribution() {
        PaupAttributionWindow().runModal()
    }

    /// Tell the user that the PAUP* Tool is locked, and how to unlock it.
    static func showLockedAlert() {
        let alert = NSAlert()
        alert.messageText = "The PAUP* Tool is locked."
        alert.informativeText = "PAUP* is not part of this program. " + advice
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// What PAUP* prints, and what is read from it.
enum PaupOutput {

    /// What PAUP* is made to print where a step of a session begins.
    static func marker(ofStep step: Int) -> String { return "===== macgui step \(step + 1) =====" }

    /// What PAUP* printed, step by step. What it printed before the first step (who it is, the
    /// data it read) is with the first step. A step PAUP* did not get to has nothing.
    static func split(_ text: String, steps count: Int) -> [String] {
        var parts = [String](repeating: "", count: count)
        var current = 0
        var lines: [String] = []
        func close() {
            parts[current] = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            lines = []
        }
        for line in text.components(separatedBy: "\n") {
            if let step = (0..<count).first(where: { line.contains(marker(ofStep: $0)) }), step >= current {
                if step > current { close(); current = step }
                continue
            }
            lines.append(line)
        }
        close()
        return parts
    }

    /// Which steps PAUP* came to: those whose mark it printed. (A step that only sets
    /// something can leave nothing else in what PAUP* printed.)
    static func reached(_ text: String, steps count: Int) -> [Bool] {
        return (0..<count).map { text.contains(marker(ofStep: $0)) }
    }

    /// The error PAUP* stopped at, if it stopped at one: what it said of it.
    static func problem(in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let first = lines.firstIndex(where: { $0.hasPrefix("Error(#") }) else { return nil }
        var said: [String] = []
        for line in lines[first...] {
            // (what follows is of the file it was reading, or of the prompt it then gave)
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix("Error occurred while") { break }
            if line.hasPrefix("Error(#161)") { break }
            said.append(line.trimmingCharacters(in: .whitespaces))
        }
        let message = said.joined(separator: " ")
        if let colon = message.range(of: "): ") { return String(message[colon.upperBound...]) }
        return message
    }

    /// The lines of what PAUP* printed that say what came of a step: the score, the number of
    /// trees, the time.
    static func results(in text: String) -> [String] {
        let wanted = ["Score of best tree", "Number of trees retained", "-ln L", "Tree length", "Length ", "Time used", "Neighbor-joining", "tree saved to", "trees saved to"]
        var found: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard wanted.contains(where: { trimmed.hasPrefix($0) }) || trimmed.range(of: #"^\d+ trees? saved to"#, options: .regularExpression) != nil else { continue }
            // (where the trees were saved is of no interest: that they were is)
            if let saved = trimmed.range(of: " saved to file") { found.append(String(trimmed[..<saved.lowerBound]) + " passed on") }
            else { found.append(trimmed.replacingOccurrences(of: #"\s{2,}"#, with: "  ", options: .regularExpression)) }
        }
        return found
    }
}

/// One step of a session of PAUP*: what a tool asks, and the trees it was given by a tool
/// that is not of the session (a Read Tree tool, a Tree Set), which PAUP* reads before it.
struct PaupStep {
    /// What the step is of what a tool can ask.
    enum Kind {
        /// The criterion and its details are set, and PAUP* then works on trees by them: a
        /// step that is the whole of an analysis.
        case combined
        /// The criterion and its details are set, for the steps after this one.
        case assumptions
        /// PAUP* works on trees (a search, a tree by neighbor joining, a score), by the
        /// criterion that a step before this one set.
        case action(criterion: Int)
        /// How the distances are calculated is set, and PAUP* calculates and shows them.
        case distances
    }
    var options: PaupOptions
    var givenTrees: [Tree] = []
    var kind: Kind = .combined
    /// The part of the distance settings a step that sets the criterion sends.
    var distancePart: PaupOptions.DistancePart = .all

    var setsAssumptions: Bool {
        switch kind {
        case .combined, .assumptions: return true
        case .action, .distances: return false
        }
    }
    /// Whether PAUP* saves the trees it holds when the step is done.
    var savesTrees: Bool {
        switch kind {
        case .combined, .action: return true
        case .assumptions, .distances: return false
        }
    }
}

class RunPaup {
    
    var exeDirURL: URL
    var binaryControllers: [BinaryController] = []
    var group: DispatchGroup = DispatchGroup()
    
    init() {
        FileManager.createExeDirForTool(ExecutableTool.paup.rawValue)
        exeDirURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(ExecutableTool.paup.rawValue)
    }
    
    
    func runPaupOnDirectory(dataMatrices: [DataMatrix], options: PaupOptions, completion: @escaping ()  -> Void ) throws {
        try runPaupOnDirectory(dataMatrices: dataMatrices, steps: [PaupStep(options: options)], completion: completion)
    }

    /// Where PAUP* saves the trees it holds after a step of a session of a number of steps.
    /// (A session of one step saves them where a search always has.)
    func treesURL(ofStep step: Int, of count: Int) -> URL {
        return count == 1 ? exeDirURL : exeDirURL.appendingPathComponent("step\(step + 1)")
    }

    /// Run PAUP* once on each matrix. PAUP* reads the matrix, and does the steps in turn, in
    /// the one session: what it holds in memory after a step is there for the next.
    func runPaupOnDirectory(dataMatrices: [DataMatrix], steps: [PaupStep], completion: @escaping ()  -> Void ) throws {
        guard !dataMatrices.isEmpty, !steps.isEmpty else {
            throw RunBinaryError.writeError
        }
        matrixCount = dataMatrices.count
        if steps.count > 1 {
            for step in steps.indices {
                // (emptied of the trees of an earlier session)
                let folder = treesURL(ofStep: step, of: steps.count)
                try? FileManager.default.removeItem(at: folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }
        guard let paup = PaupLocation.url else {
            throw RunBinaryError.launchPathError
        }
        let scoped = paup.startAccessingSecurityScopedResource()
        for index in 0..<dataMatrices.count {
            group.enter()
            do {
                try runPaup(paup, dataMatrix: dataMatrices[index], steps: steps)
            } catch {
                group.leave()
                if scoped { paup.stopAccessingSecurityScopedResource() }
                throw error
            }
        }
        group.notify(queue: .main) {
            if scoped { paup.stopAccessingSecurityScopedResource() }
            completion()
        }
    }
    
    /// How many matrices PAUP* was started on.
    private(set) var matrixCount = 0

    /// How many steps of a session of `count` steps PAUP* has done so far: it saves its trees
    /// at the end of each step, so a step is done when its trees are there for every matrix.
    func stepsDone(of count: Int) -> Int {
        return stepsDone(of: [PaupStep](repeating: PaupStep(options: PaupOptions()), count: count))
    }

    /// (A step that saves no trees takes no time to speak of: it is done when PAUP* comes to it.)
    func stepsDone(of steps: [PaupStep]) -> Int {
        let count = steps.count
        guard count > 1 else { return 0 }
        var done = 0
        for step in 0..<count {
            if !steps[step].savesTrees { done += 1; continue }
            let saved = (try? FileManager.default.contentsOfDirectory(atPath: treesURL(ofStep: step, of: count).path))?.filter { !$0.hasPrefix(".") }.count ?? 0
            if saved < max(matrixCount, 1) { break }
            done += 1
        }
        return done
    }

    /// The files of what PAUP* printed, one for each matrix, in the order of the matrices.
    private(set) var outputURLs: [URL] = []

    func outputURL(fileName: String) -> URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("paup-output-\(fileName).txt")
    }

    /// What PAUP* printed for each step of a session of `count` steps. (With a number of
    /// matrices, what it printed for each, one after the other.)
    func output(ofSteps count: Int) -> [String] {
        var parts = [String](repeating: "", count: count)
        for url in outputURLs {
            guard let data = try? Data(contentsOf: url) else { continue }
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            for (index, part) in PaupOutput.split(text, steps: count).enumerated() where !part.isEmpty {
                parts[index] += (parts[index].isEmpty ? "" : "\n") + part
            }
        }
        return parts
    }

    /// Which steps of a session of `count` steps PAUP* came to, for every matrix.
    func reached(ofSteps count: Int) -> [Bool] {
        var all = [Bool](repeating: !outputURLs.isEmpty, count: count)
        for url in outputURLs {
            let data = (try? Data(contentsOf: url)) ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            for (index, was) in PaupOutput.reached(text, steps: count).enumerated() where !was { all[index] = false }
        }
        return all
    }

    /// Whether the search was stopped before PAUP* finished it.
    private(set) var wasStopped = false

    /// End PAUP*. The completion of the run is still called.
    func stop() {
        wasStopped = true
        for controller in binaryControllers { controller.stopBinary() }
    }

    func runPaup(_ paup: URL, dataMatrix: DataMatrix, steps: [PaupStep]) throws {

        let paupPath = paup.path

        let dataFileURL = FileManager.createDataFileURL(dataFileName: dataMatrix.matrixName)
        
        do {
            try dataMatrix.writeNexusFile(dataFileURL: dataFileURL)
        } catch {
            throw RunBinaryError.writeError
        }
        
        do {
            let exeFilePath = try createExeScript(dataMatrix: dataMatrix, steps: steps)
            let process = BinaryController()
            process.group = self.group
            self.binaryControllers.append(process)
            // PAUP* that stops at an error asks for a command to be typed. It is given nothing
            // to read, so that it quits instead of waiting, and the run ends.
            // What PAUP* prints is kept in a file, to be shown with the tools when it has ended.
            // (It prints its errors there as well as to its standard error.)
            let log = outputURL(fileName: dataMatrix.matrixName.fileName())
            outputURLs.append(log)
            process.runBinary(binary: paupPath, arguments: [exeFilePath], outputFile: log, closesInput: true)
                   
        } catch  {
            throw RunBinaryError.writeError
        }
        
    }
    
    func createExeScript(dataMatrix: DataMatrix, options: PaupOptions) throws -> String {
        return try createExeScript(dataMatrix: dataMatrix, steps: [PaupStep(options: options)])
    }

    /// What PAUP* is given to read for a matrix: the commands of each step, in turn.
    func script(dataMatrix: DataMatrix, steps: [PaupOptions]) -> String {
        return script(dataMatrix: dataMatrix, steps: steps.map { PaupStep(options: $0) })
    }

    /// The file of the trees a step was given, for PAUP* to read. (Not among the files PAUP*
    /// saves its trees in: every file there is read as a result.)
    func givenTreesURL(ofStep step: Int, fileName: String) -> URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("paup-given-\(step + 1)-\(fileName).tre")
    }

    /// The trees a step was given, as a file PAUP* reads.
    static func treesFile(_ trees: [Tree]) -> String {
        var text = "#NEXUS\nbegin trees;\n"
        for (index, tree) in trees.enumerated() {
            text += "    tree given_\(index + 1) = [&\(tree.isRooted ? "R" : "U")] \(tree.newick)\n"
        }
        return text + "end;\n"
    }

    func script(dataMatrix: DataMatrix, steps: [PaupStep]) -> String {

        let fileName: String = dataMatrix.matrixName.fileName()
        let dataFileURL: URL  =  FileManager.createDataFileURL(dataFileName: dataMatrix.matrixName)

        var commands: [String] = []
        for (index, step) in steps.enumerated() {
            let options = step.options
            // (a comment PAUP* prints: what it prints after it is of this step)
            commands.append("[!\(PaupOutput.marker(ofStep: index))]")
            let outputFileURL = treesURL(ofStep: index, of: steps.count).appendingPathComponent(fileName)
            // (how PAUP* behaves is set before anything else; the criterion where a step sets it)
            if step.setsAssumptions { commands.append(options.setString()) }
            else if index == 0 { commands.append(PaupOptions.generalSetString() + ";") }
            // (the data is read once, after the settings of the first step)
            if index == 0 { commands.append("execute \(dataFileURL.path);") }
            // the trees the step was given take the place of those in memory
            if !step.givenTrees.isEmpty {
                commands.append("GetTrees file=\(givenTreesURL(ofStep: index, fileName: fileName).path) Mode=3;")
            }
            if step.setsAssumptions {
                commands.append(options.methodsAssumptionsString(after: steps[..<index].filter { $0.setsAssumptions }.map { $0.options }, distancePart: step.distancePart))
            }
            if case .distances = step.kind {
                commands.append(options.dsetString(part: .measure))
                commands.append("ShowDist;")
            }
            if step.savesTrees {
                var criterion = options.criterion
                if case .action(let inherited) = step.kind { criterion = inherited }
                let treesInMemory = steps[..<index].contains { $0.savesTrees } || !step.givenTrees.isEmpty
                commands.append(options.searchMethodString(treesInMemory: treesInMemory, criterion: criterion))
                commands.append("Savetrees file=\(outputFileURL.path) format=altNexus replace=yes;")
            }
        }
        commands.append("quit;")
        var script = "begin paup;\n" + commands.map { "    " + $0 }.joined(separator: "\n") + "\nend;"

        for options in steps.filter({ $0.setsAssumptions }).map({ $0.options }) where options.psStepMatrix != PaupOptions.PSStepMatrix.no.rawValue {
            script += """

            begin assumptions;
                \(options.stepMatrixString())
            end;
            """
        }
        return script
    }

    func createExeScript(dataMatrix: DataMatrix, steps: [PaupStep]) throws -> String {

        let fileName: String = dataMatrix.matrixName.fileName()
        for (index, step) in steps.enumerated() where !step.givenTrees.isEmpty {
            do {
                try RunPaup.treesFile(step.givenTrees).write(to: givenTreesURL(ofStep: index, fileName: fileName), atomically: true, encoding: .utf8)
            } catch {
                throw RunBinaryError.writeError
            }
        }
        let exeFileURL: URL = FileManager.createExeScript(dataFileName: fileName)
        let scriptContents = script(dataMatrix: dataMatrix, steps: steps)

        let data = NSData(data: scriptContents.data(using:String.Encoding.utf8, allowLossyConversion:false)!)
        do {
            try data.write(to: exeFileURL, options: .atomic)
        }
        catch {
            throw RunBinaryError.writeError
        }
        
        return exeFileURL.path
    }
    
}
