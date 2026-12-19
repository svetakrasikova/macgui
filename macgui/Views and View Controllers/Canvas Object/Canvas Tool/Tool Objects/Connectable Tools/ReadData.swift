//
//  ReadData.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/6/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa


class ReadData: DataTool {

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }
    
    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.readdata.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        
        let green = Connector(type: .alignedData)
        let blue = Connector(type: .unalignedData)
        self.inlets = []
        self.outlets = [green, blue]
    }
    
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }
    
    
    /// Take the data away, leaving the tool connected as it is: the tools after it are left
    /// without data too, until files are read into the tool again.
    func removeData() {
        unalignedDataMatrices = []
        alignedDataMatrices = []
        propagateData()
    }

    /// The information button: read files into the tool. A tool that has data asks first
    /// whether to read other files in their place, or to take the data away.
    func readOrRemoveData() {
        guard !dataMatrices.isEmpty else { openFileBrowser(); return }
        let alert = NSAlert()
        let count = dataMatrices.count
        alert.messageText = "The tool has \(count == 1 ? "a data matrix" : "\(count) data matrices")."
        alert.informativeText = "Reading files replaces the data on the tool. Removing the data leaves the tool empty but connected as it is: an analysis saved so can be given to others, who read their own data into the tool."
        alert.addButton(withTitle: "Read Files…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Data")
        // (states that are numbers can be given names: the phonemes of cognate data, for example)
        if !matricesWithNumberedStates.isEmpty {
            alert.informativeText += "\n\n" + stateNamesNote
            alert.addButton(withTitle: "State Names…")
        }
        switch alert.runModal() {
        case .alertFirstButtonReturn: openFileBrowser(replacingWithoutAsking: true)
        case .alertThirdButtonReturn: removeData()
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1): chooseStateNames()
        default: break
        }
    }

    // MARK: - The names of the states

    /// The matrices whose states are numbers, which can be given names.
    var matricesWithNumberedStates: [DataMatrix] {
        return (unalignedDataMatrices + alignedDataMatrices).filter { $0.dataType == .NaturalNumbers && !$0.isAlleleCounts }
    }

    /// What the tool says of the names of its states.
    var stateNamesNote: String {
        let named = matricesWithNumberedStates.filter { !$0.stateNames.isEmpty }
        if let first = named.first {
            let shown = first.stateNames.prefix(8).joined(separator: " ")
            return "The states have names (\(first.stateNames.count) names: \(shown)\(first.stateNames.count > 8 ? " …" : "")). Choose State Names to read other names from a file."
        }
        return "The states of the data are numbers. If they stand for symbols (the phonemes of cognate data, for example), choose State Names to read the names from a file: on each line the number of a state, a tab, and its name."
    }

    /// Ask for a file of state names and give the names to the matrices of the tool.
    func chooseStateNames() {
        let panel = NSOpenPanel()
        panel.message = "Choose the file of state names: on each line the number of a state, a tab, and its name."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [unowned self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try self.readStateNames(from: url)
            } catch {
                NSAlert.runInfoAlert(message: "Problem Reading State Names", infoText: error.localizedDescription)
            }
        }
    }

    /// Read a file of state names and give the names to every matrix of the tool whose states are
    /// numbers. If the names do not do for one of the matrices, none is changed.
    func readStateNames(from url: URL) throws {
        let names = try DataMatrix.readStateNames(at: url)
        let matrices = matricesWithNumberedStates
        guard !matrices.isEmpty else { throw DataMatrix.StateNamesError(message: "The tool has no data whose states are numbers.") }
        let before = matrices.map { ($0.stateNames, $0.stateLabels) }
        do {
            for matrix in matrices { try matrix.setStateNames(names) }
        } catch {
            for (matrix, was) in zip(matrices, before) { matrix.stateNames = was.0; matrix.stateLabels = was.1 }
            throw error
        }
        propagateData()
        NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
    }

    func openFileBrowser(replacingWithoutAsking: Bool = false) {
        let panel = NSOpenPanel()
        let textType : UInt32 = UInt32(NSHFSTypeCodeFromFileType("TEXT"))
        panel.allowedFileTypes = ["nex", "phy", "fasta", "fas", "in", "tsv", "csv", "txt", NSFileTypeForHFSTypeCode(textType)]
        // (several files, or folders, can be chosen at once)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.begin {
            [unowned self]
            result in
            if result == .OK {
                let chosen = panel.urls
                guard !chosen.isEmpty else { return }
                if !self.unalignedDataMatrices.isEmpty && !replacingWithoutAsking {
                    let alert = NSAlert()
                    alert.messageText = "Warning: Do you want to overwrite the data currently on this tool?"
                    alert.informativeText = "Reading in data will delete the information currently on this tool."
                    alert.addButton(withTitle: "Overwrite")
                    alert.addButton(withTitle: "Cancel")
                    let result = alert.runModal()
                           switch result {
                           case NSApplication.ModalResponse.alertFirstButtonReturn:
                            self.unalignedDataMatrices = []
                           default: return
                           }
                }
                do {
                    try self.readFromFileURLs(chosen)
                }
                catch {
                
                }
            }
        }
    }
    
    
    /// What is said of the files of a folder that were passed over.
    static func skippedFilesMessage(read: Int, skipped: [String]) -> String {
        let shown = skipped.prefix(12).joined(separator: ", ")
        let more = skipped.count > 12 ? ", and \(skipped.count - 12) more" : ""
        let matrices = read == 1 ? "1 data matrix was" : "\(read) data matrices were"
        let files = skipped.count == 1 ? "1 file was" : "\(skipped.count) files were"
        return "\(matrices) read. \(files) passed over, as holding no data the program can read: \(shown)\(more)."
    }

    /// Tell the user which files of a folder were not read.
    func runSkippedFilesAlert(read: Int, skipped: [String], folder: URL?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = folder.map { "Some files of “\($0.lastPathComponent)” were not read" } ?? "Some of the files were not read"
        alert.informativeText = ReadData.skippedFilesMessage(read: read, skipped: skipped)
        alert.runModal()
    }

    func readFromFileURL(_ fileURL: URL) throws {
        try readFromFileURLs([fileURL])
    }

    /// Read the files that were chosen: one file or folder, or several.
    func readFromFileURLs(_ urls: [URL]) throws {
        guard let fileURL = urls.first else { return }
        var readMatrices: [DataMatrix] = []
        var successfullyReadData: Bool = true
        var message = ""
        self.delegate?.startProgressIndicator()
        DispatchQueue.global(qos: .background).async {
            do {
                try readMatrices = urls.count == 1 ? self.readMatrixDataTask(fileURL) : self.readMatrixData(from: urls)
                if !readMatrices.isEmpty {
                    DispatchQueue.main.async {
                        // What is read takes the place of everything the tool had. (A tool of a
                        // tutorial, and one whose data were set by an analysis that was read, has
                        // its data as alignments: those would otherwise stay, be shown in place
                        // of what was read, and be passed on with it.)
                        self.alignedDataMatrices = []
                        self.unalignedDataMatrices = readMatrices
                        self.propagateData()
                    }
                }
            }
            catch {
                successfullyReadData = false
                message = urls.count == 1 ? "Error parsing data at \(fileURL)" : "None of the \(urls.count) files that were chosen could be read as data."
            }
            let skipped = self.skippedFiles
            DispatchQueue.main.async {
                self.delegate?.endProgressIndicator()
                if !successfullyReadData {
                    self.runReadDataAlert(informativeText: message)
                } else if !skipped.isEmpty {
                    self.runSkippedFilesAlert(read: readMatrices.count, skipped: skipped, folder: urls.count == 1 ? fileURL : nil)
                }
            }
        }
        
    }

    
    
}




