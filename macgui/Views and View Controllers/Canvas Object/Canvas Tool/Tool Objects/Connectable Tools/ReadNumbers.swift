//
//  ReadNumbers.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/8/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ReadNumbers: DataTool {

    override var dataToolType: DataTool.DataToolType {
        return .numberData
    }
    
    init(frameOnCanvas: NSRect, analysis: Analysis) {
      
        super.init(name: ToolType.readnumbers.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        let readnumbers = Connector(type: .readnumbers)
        self.inlets = []
        self.outlets = [readnumbers]
    }
    
    
    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }
    
    
    func openFileBrowser() {
        let panel = NSOpenPanel()
        let textType : UInt32 = UInt32(NSHFSTypeCodeFromFileType("TEXT"))
        panel.allowedFileTypes = [NSFileTypeForHFSTypeCode(textType)]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.begin {
            [unowned self]
            result in
            if result == .OK {
                guard let fileURL = panel.url else { return }
                if !self.numberData.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = "The tool is not empty"
                    alert.informativeText = "Do you want to overwrite the data currently on the tool?"
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Overwrite Data")
                    alert.addButton(withTitle: "Load More Data")
                    let result = alert.runModal()
                    switch result {
                    case NSApplication.ModalResponse.alertFirstButtonReturn:
                        return
                    case NSApplication.ModalResponse.alertSecondButtonReturn:
                        self.numberData.emptyList()
                    default:
                        break
                    }
                }
                self.readFromFileURL(fileURL)
            }
        }
    }
    
    
    func readFromFileURL(_ fileURL: URL) {
        
        var successfullyReadData: Bool = true
        var message = ""
        self.delegate?.startProgressIndicator()
        DispatchQueue.global(qos: .background).async {
            do {
                let readData = try self.readNumberDataTask(fileURL)
                if !readData.isEmpty || !readData.tables.isEmpty || !readData.regionalFeatures.isEmpty || !readData.keptFiles.isEmpty {
                    DispatchQueue.main.async {
                        self.numberData.append(data: readData)
                        self.propagateNumberData(data: self.numberData)
                    }
                }
            }
            catch let error as RegionalFeatures.ReadError {
                successfullyReadData = false
                message = error.localizedDescription
            }
            catch {
                successfullyReadData = false
                message = "Error reading data from \(fileURL)"
            }
            DispatchQueue.main.async {
                self.delegate?.endProgressIndicator()
                if !successfullyReadData {
                    self.runReadDataAlert(informativeText: message)
                }
            }
        }
    }
    
    func readNumberDataTask(_ url: URL) throws -> NumberData {
        let numberData = NumberData()
        /// A file of plain rows of numbers is a table, which a model reads by
        /// the name of the file; anything else is lists of numbers, as before.
        func read(_ file: URL) throws {
            // the summary of the features of regions: kept with the files it names, which are also tables to look at
            if let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               RegionalFeatures.isSummary(text) {
                let features = try RegionalFeatures(summary: file)
                numberData.regionalFeatures.append(features)
                for table in features.tables where !numberData.tables.contains(where: { $0.fileName == table.fileName }) { numberData.tables.append(table) }
                return
            }
            // a file RevBayes has a reader of its own for (constraints on the order of node ages): kept as it is
            if let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               let kind = KeptFile.kind(of: text) {
                numberData.keptFiles.append(KeptFile(fileName: file.lastPathComponent, kind: kind, text: text))
                return
            }
            if let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               let table = NumberTable(text: text, fileName: file.lastPathComponent) {
                numberData.tables.append(table)
            } else {
                numberData.append(data: try NumberData(url: file))
            }
        }
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
            // (a summary of regional features first: the files it names are then not read a second time)
            let summaries = files.filter { file in
                guard !file.hasDirectoryPath, let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { return false }
                return RegionalFeatures.isSummary(text)
            }
            for fileURL in summaries { try read(fileURL) }
            for fileURL in files where !summaries.contains(fileURL) {
                if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                if numberData.tables.contains(where: { $0.fileName == fileURL.lastPathComponent }) { continue }
                // (among regional features, a file that is neither a table nor lists of numbers is left out: a description, say)
                if summaries.isEmpty { try read(fileURL) } else { try? read(fileURL) }
            }
        } else {
            try read(url)
        }

        print(numberData.descriptionString)
        return numberData
    }


}
