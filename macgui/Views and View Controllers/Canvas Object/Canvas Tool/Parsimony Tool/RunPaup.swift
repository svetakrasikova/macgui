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

class RunPaup {
    
    var exeDirURL: URL
    var binaryControllers: [BinaryController] = []
    var group: DispatchGroup = DispatchGroup()
    
    init() {
        FileManager.createExeDirForTool(ExecutableTool.paup.rawValue)
        exeDirURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(ExecutableTool.paup.rawValue)
    }
    
    
    func runPaupOnDirectory(dataMatrices: [DataMatrix], options: PaupOptions, completion: @escaping ()  -> Void ) throws {
        guard !dataMatrices.isEmpty else {
            throw RunBinaryError.writeError
        }
        guard let paup = PaupLocation.url else {
            throw RunBinaryError.launchPathError
        }
        let scoped = paup.startAccessingSecurityScopedResource()
        for index in 0..<dataMatrices.count {
            group.enter()
            do {
                try runPaup(paup, dataMatrix: dataMatrices[index], options: options)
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
    
    /// Whether the search was stopped before PAUP* finished it.
    private(set) var wasStopped = false

    /// End PAUP*. The completion of the run is still called.
    func stop() {
        wasStopped = true
        for controller in binaryControllers { controller.stopBinary() }
    }

    func runPaup(_ paup: URL, dataMatrix: DataMatrix, options: PaupOptions) throws {

        let paupPath = paup.path

        let dataFileURL = FileManager.createDataFileURL(dataFileName: dataMatrix.matrixName)
        
        do {
            try dataMatrix.writeNexusFile(dataFileURL: dataFileURL)
        } catch {
            throw RunBinaryError.writeError
        }
        
        do {
            let exeFilePath = try createExeScript(dataMatrix: dataMatrix, options: options)
            let process = BinaryController()
            process.group = self.group
            self.binaryControllers.append(process)
            process.runBinary(binary: paupPath, arguments: [exeFilePath])
                   
        } catch  {
            throw RunBinaryError.writeError
        }
        
    }
    
    func createExeScript(dataMatrix: DataMatrix, options: PaupOptions) throws -> String {
      
        let fileName: String = dataMatrix.matrixName.fileName()
        let dataFileURL: URL  =  FileManager.createDataFileURL(dataFileName: dataMatrix.matrixName)
        let exeFileURL: URL = FileManager.createExeScript(dataFileName: fileName)
        let outputFileURL: URL = self.exeDirURL.appendingPathComponent(fileName)
        
        
        let paupBlock: String = """
        begin paup;
            \(options.setString())
            execute \(dataFileURL.path);
            \(options.methodsAssumptionsString())
            \(options.searchMethodString())
            Savetrees file=\(outputFileURL.path) format=altNexus replace=yes;
            quit;
        end;
        """
        
        let assumptionsBlock: String = """
        begin assumptions;
            \(options.stepMatrixString())
        end;
        """
        
        let scriptContents: String = options.psStepMatrix == PaupOptions.PSStepMatrix.no.rawValue ?  paupBlock : "\(paupBlock)\n\(assumptionsBlock)"
    
    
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
