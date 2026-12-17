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
    static let attributionLead = "PAUP* is a separate program written by Dr. David Swofford. If you publish any analysis that uses the PAUP* tool, make certain to properly cite the program:"
    static let attributionText = attributionLead + "\n\n" + citation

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
        // PAUP* prints the log likelihood with its sign turned (-ln L, a positive number). It is
        // shown here as it is: lnL, a negative number, as the RevBayes tools give it.
        let byLikelihood = isByLikelihood(text)
        return found.map { line in
            if line.hasPrefix(negativeLogLikelihood) {
                let rest = line.dropFirst(negativeLogLikelihood.count).split(separator: " ").map { negated(String($0)) }
                return ([logLikelihood] + rest).joined(separator: "  ")
            }
            if byLikelihood, line.hasPrefix(bestScore), let equals = line.range(of: "= ") {
                return "\(logLikelihood) of best tree(s) found = " + negated(String(line[equals.upperBound...]))
            }
            return line
        }
    }

    /// What PAUP* calls the score of a tree by likelihood, and what it is called here.
    static let negativeLogLikelihood = "-ln L"
    static let logLikelihood = "lnL"
    private static let bestScore = "Score of best tree(s) found"

    /// Whether what PAUP* printed is of trees judged by likelihood.
    static func isByLikelihood(_ text: String) -> Bool {
        return text.contains(negativeLogLikelihood) || text.range(of: #"criterion\s*=\s*likelihood"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A number PAUP* printed, with its sign turned. What is not a number is left as it is.
    static func negated(_ value: String) -> String {
        guard let number = Double(value), number != 0 else { return value }
        return value.hasPrefix("-") ? String(value.dropFirst()) : "-" + value
    }
}

/// The table PAUP* prints when it scores trees: a column for each tree, and a row for the
/// score and for each estimate of a parameter of the model.
struct PaupScores {

    /// The numbers of the trees, as PAUP* gives them.
    var trees: [String] = []
    /// What each row is of, and its value for each tree.
    var rows: [(name: String, values: [String])] = []

    var isEmpty: Bool { return rows.isEmpty }

    /// The last table of scores in what PAUP* printed. (A table of many trees is printed in
    /// pieces, each of some of the trees: the pieces are put side by side.)
    init(in text: String) {
        let lines = text.components(separatedBy: "\n")
        // the last place PAUP* began to print scores
        let start = lines.lastIndex { $0.range(of: #"scores (of|for) tree|^Lengths of trees"#, options: [.regularExpression, .caseInsensitive]) != nil } ?? 0
        var index = start
        var order: [String] = []
        var valuesByName: [String: [String]] = [:]
        while index < lines.count {
            let header = lines[index].split(separator: " ").map(String.init)
            guard header.first == "Tree", header.count > 1,
                  header.dropFirst().allSatisfy({ $0 == "#" || Int($0) != nil }), header.last != "#" else { index += 1; continue }
            let numbers = header.dropFirst().filter { $0 != "#" }
            let before = trees.count
            trees += numbers
            // (a line of dashes is under the numbers of the trees, in most of the tables)
            index += index + 1 < lines.count && lines[index + 1].hasPrefix("---") ? 2 : 1
            var section = ""
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                let line = lines[index]
                index += 1
                let parts = line.split(separator: " ").map(String.init)
                // (a line that names what the lines under it are of: "Base frequencies:")
                if line.hasSuffix(":") { section = String(line.dropLast()).trimmingCharacters(in: .whitespaces); continue }
                guard parts.count > numbers.count else { continue }
                if !line.hasPrefix(" ") { section = "" }
                let label = parts.dropLast(numbers.count).joined(separator: " ")
                let name = section.isEmpty ? label : "\(section): \(label)"
                if valuesByName[name] == nil { order.append(name); valuesByName[name] = [String](repeating: "", count: before) }
                valuesByName[name]? += Array(parts.suffix(numbers.count))
            }
            // (a row that a piece did not have is empty there)
            for name in order {
                let have = valuesByName[name]?.count ?? 0
                if have < trees.count { valuesByName[name]? += [String](repeating: "", count: trees.count - have) }
            }
        }
        // (the log likelihood as it is, and not with its sign turned as PAUP* prints it)
        rows = order.map { name in
            let values = valuesByName[name] ?? []
            guard name.hasPrefix(PaupOutput.negativeLogLikelihood) else { return (name, values) }
            return (PaupOutput.logLikelihood + name.dropFirst(PaupOutput.negativeLogLikelihood.count), values.map { PaupOutput.negated($0) })
        }
    }

    /// The table as text, with tabs between its columns.
    var tabText: String {
        let head = (["", ] + trees.map { "Tree \($0)" }).joined(separator: "\t")
        return ([head] + rows.map { ([$0.name] + $0.values).joined(separator: "\t") }).joined(separator: "\n")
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
    /// The trees PAUP* saved for the step, as the tool keeps them. Neighbor joining makes a
    /// tree without a root, and PAUP* writes it with two branches at its base (the first
    /// taxon, and the rest): it is kept with three, as a tree without a root is.
    func kept(_ trees: [Tree]) -> [Tree] {
        guard options.searchMethod == PaupOptions.SearchMethod.neighborJoining.rawValue else { return trees }
        return trees.map { $0.unrooted() }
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
    
    /// The folder of the files of this run: the data and the commands PAUP* reads, and what it
    /// prints and saves. Each run has a folder of its own, so that a run does not empty or
    /// write over the files of another that is going on at the same time (in another document,
    /// or in another copy of the program). It is removed when the run is done with.
    let workURL: URL

    init() {
        workURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("paup-runs").appendingPathComponent(UUID().uuidString)
        // (the trees PAUP* saves are in a folder of their own: every file there is read as a result)
        exeDirURL = workURL.appendingPathComponent(ExecutableTool.paup.rawValue)
        try? FileManager.default.createDirectory(at: exeDirURL, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: workURL)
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
        matrixFileNames = dataMatrices.map { $0.matrixName.fileName() }
        // (the distances of an earlier session are not those of this one)
        for (index, step) in steps.enumerated() {
            guard case .distances = step.kind else { continue }
            for fileName in matrixFileNames { try? FileManager.default.removeItem(at: distancesURL(ofStep: index, fileName: fileName)) }
        }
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
    
    /// For an alignment that a Partition tool has cut (by its name): the block of sets that is
    /// written after its data, which tells PAUP* of the subsets as a character partition.
    var setsBlocks: [String: String] = [:]

    /// For an alignment that a Partition tool has cut (by its name): the names of its subsets,
    /// as they are written in the block of sets. A tool that names the partition as its model
    /// partition has PAUP* make a model for each.
    var subsetNames: [String: [String]] = [:]

    /// The names of the files of the matrices PAUP* was started on.
    private(set) var matrixFileNames: [String] = []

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
        return workURL.appendingPathComponent("paup-output-\(fileName).txt")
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

        do {
            try writeDataFile(of: dataMatrix)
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
    
    /// Write the file PAUP* reads an alignment from: the alignment and, if a Partition tool
    /// has cut it, its subsets as character sets and a character partition.
    @discardableResult
    func writeDataFile(of dataMatrix: DataMatrix) throws -> URL {
        let dataFileURL = workURL.appendingPathComponent(dataMatrix.matrixName)
        try dataMatrix.writeNexusFile(dataFileURL: dataFileURL)
        if let sets = setsBlocks[dataMatrix.matrixName] {
            let written = try String(contentsOf: dataFileURL, encoding: .utf8)
            try (written + sets).write(to: dataFileURL, atomically: true, encoding: .utf8)
        }
        return dataFileURL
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
        return workURL.appendingPathComponent("paup-given-\(step + 1)-\(fileName).tre")
    }

    /// The file PAUP* saves the distances of a step in, for a matrix.
    func distancesURL(ofStep step: Int, fileName: String) -> URL {
        return workURL.appendingPathComponent("paup-distances-\(step + 1)-\(fileName).txt")
    }

    /// The distances PAUP* saved for a step: a table for each matrix it was started on that
    /// it saved one for, in the order of the matrices.
    func distances(ofStep step: Int) -> [PaupDistanceMatrix] {
        return matrixFileNames.compactMap { fileName in
            guard let text = try? String(contentsOf: distancesURL(ofStep: step, fileName: fileName), encoding: .utf8) else { return nil }
            return PaupDistanceMatrix(tabText: text, title: fileName)
        }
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
        let dataFileURL: URL = workURL.appendingPathComponent(dataMatrix.matrixName)

        var commands: [String] = []
        // (whether PAUP* has been told to change the characters by a step matrix)
        var usesStepMatrix = false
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
                let earlier = steps[..<index].filter { $0.setsAssumptions }.map { $0.options }
                // (a model partition of the subsets of a Partition tool: a model for each subset, first)
                let models = options.modelPartitionString(subsets: subsetNames[dataMatrix.matrixName] ?? [], after: earlier)
                if !models.isEmpty { commands.append(models) }
                commands.append(options.methodsAssumptionsString(after: earlier, distancePart: step.distancePart))
                // The step matrix of parsimony, for DNA or RNA data: its rows and columns are the four
                // bases. A tool that sets parsimony without one takes away that of a tool before it.
                if options.criterion == PaupOptions.Criteria.parsimony.rawValue {
                    if options.asksForStepMatrix && dataMatrix.dataType.hasFourBases {
                        commands.append(options.stepMatrixString(for: dataMatrix.dataType))
                        usesStepMatrix = true
                    } else if usesStepMatrix {
                        commands.append(PaupOptions.noStepMatrixString)
                        usesStepMatrix = false
                    }
                }
            }
            if case .distances = step.kind {
                commands.append(options.dsetString(part: .measure))
                commands.append("ShowDist;")
                // (and saved as a table, for the tool to keep: what is printed is in pieces, for reading)
                commands.append("SaveDist file=\(distancesURL(ofStep: index, fileName: fileName).path) format=tabText triangle=both diagonal=yes undefined=asterisk replace=yes;")
            }
            if step.savesTrees {
                var criterion = options.criterion
                if case .action(let inherited) = step.kind { criterion = inherited }
                let treesInMemory = steps[..<index].contains { $0.savesTrees } || !step.givenTrees.isEmpty
                let method = options.searchMethodString(treesInMemory: treesInMemory, criterion: criterion)
                if options.searchMethod == PaupOptions.SearchMethod.neighborJoining.rawValue {
                    // Neighbor joining makes a tree with branch lengths, and a model can start from
                    // them. The NJ command writes the tree itself, with those lengths: Savetrees
                    // would write the lengths of the criterion in force (parsimony's, say) instead.
                    commands.append(String(method.dropLast()) + " TreeFile=\(outputFileURL.path) Replace=yes;")
                } else {
                    // PAUP* does not start a search from rooted trees (a tree that was given with a
                    // root, and scored): the trees in memory lose their roots first. (PAUP* passes
                    // over the command when they have none.)
                    if options.isSearch && treesInMemory { commands.append("DerootTrees;") }
                    commands.append(method)
                    // (a search says only the score of the best tree: the trees it found are scored, so that
                    // the tool can show the score of each and, with likelihood, the estimates of the model)
                    if options.isSearch { commands.append(PaupOptions.scoresString(criterion: criterion)) }
                    // The trees are saved with their branch lengths, by the criterion in force: those
                    // PAUP* estimated for likelihood and the distance criterion, and the numbers of
                    // changes for parsimony (placed on the tree as the Criterion tool says).
                    commands.append("Savetrees file=\(outputFileURL.path) format=altNexus brLens=yes replace=yes;")
                }
            }
        }
        commands.append("quit;")
        return "begin paup;\n" + commands.map { "    " + $0 }.joined(separator: "\n") + "\nend;"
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
        let exeFileURL: URL = workURL.appendingPathComponent("execute_" + fileName)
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


// MARK: - Distances

/// The distances between the taxa of a matrix, as PAUP* worked them out for a Distance Matrix
/// tool. It is read from, and kept as, the table PAUP* saves: the names of the taxa across the
/// top, and a row for each taxon, with tabs between.
struct PaupDistanceMatrix {

    /// What the distances are of: the name of the matrix.
    var title: String
    var names: [String] = []
    /// The distance between each two taxa. Nil where PAUP* could give none (the two share no sites).
    var values: [[Double?]] = []

    init?(tabText text: String, title: String) {
        self.title = title
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        names = Array(lines[0].components(separatedBy: "\t").dropFirst())
        for line in lines.dropFirst() {
            let fields = line.components(separatedBy: "\t")
            guard fields.count == names.count + 1 else { return nil }
            // (PAUP* writes a distance it could not work out as a zero with a minus sign)
            values.append(fields.dropFirst().map { $0.hasPrefix("-") ? nil : Double($0) })
        }
        guard !names.isEmpty, values.count == names.count else { return nil }
    }

    var hasUndefined: Bool { return values.contains { $0.contains { $0 == nil } } }

    static func text(_ value: Double?) -> String {
        return value.map { String(format: "%.5f", $0) } ?? "–"
    }

    /// The table as text, with tabs between its columns: as it is kept, copied and exported.
    var tabText: String {
        var rows = [([""] + names).joined(separator: "\t")]
        for (name, row) in zip(names, values) {
            rows.append(([name] + row.map { $0.map { String(format: "%.8f", $0) } ?? "-0.00000000" }).joined(separator: "\t"))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
