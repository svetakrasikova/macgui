//
//  ModelToolWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 1/29/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa
import UserNotifications
import Foundation
import UserNotifications

class ModelToolWindowController: InspectorWindowController {
  
    
    enum NotificationID: String {
        case ValidityCheckNotificationID, ValidityCheckErrors, ShowIssues
    }
    
    var parameters: [PaletteCategory]?
    @IBOutlet weak var zoom: NSPopUpButton!
    @IBOutlet weak var share: NSButton!
    let un = UNUserNotificationCenter.current()
    
    @IBAction func shareClicked(_ sender: NSButton) {
        let model = "Model"
        let picker = NSSharingServicePicker(items: [model])
        picker.delegate = self
        picker.show(relativeTo: .zero, of: sender, preferredEdge: .minY)
    }
    
    /// View > Home: the middle of the graph of the model is shown.
    @IBAction func goHome(_ sender: Any?) {
        (contentViewController as? ModelToolViewController)?.canvasViewController?.goHome()
    }

    /// Edit > Select All, when nothing in the window that has a Select All of its own has the
    /// keyboard: everything on the canvas of the model is selected.
    @IBAction override func selectAll(_ sender: Any?) {
        (contentViewController as? ModelToolViewController)?.canvasViewController?.selectAll(sender)
    }

    private var modelCanvas: ModelCanvasViewController? {
        return (contentViewController as? ModelToolViewController)?.canvasViewController
    }

    /// Edit > Copy, Cut and Paste, when no text is being edited: the selected variables and
    /// plates of the model are copied, and pasted into this model or another.
    @IBAction func copy(_ sender: Any?) { modelCanvas?.copySelection() }
    @IBAction func cut(_ sender: Any?) { modelCanvas?.cutSelection() }
    @IBAction func paste(_ sender: Any?) { modelCanvas?.pasteParts() }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)), #selector(cut(_:)): return modelCanvas?.canCopy ?? false
        case #selector(paste(_:)): return modelCanvas?.canPaste ?? false
        default: return true
        }
    }

    /// Tidy the graph of the model.
    @IBAction func neatenGraph(_ sender: Any?) {
        (contentViewController as? ModelToolViewController)?.canvasViewController?.neatenGraph()
    }
    
    // MARK: - The library of models
    
    /// Show the ready-made models, by category, to choose one from.
    @IBAction func showModelLibrary(_ sender: Any?) {
        let library = ModelLibrary.shared
        let menu = NSMenu(title: "Models")
        menu.autoenablesItems = false
        for (category, models) in library.categories {
            menu.addItem(NSMenuItem.sectionHeader(title: category))
            for model in models {
                let item = NSMenuItem(title: model.title, action: #selector(loadLibraryModel(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = model.id
                item.indentationLevel = 1
                if library.isAvailable(model) {
                    item.toolTip = model.summary
                } else {
                    item.isEnabled = false
                    item.toolTip = "This model uses parts of RevBayes that this version of the program does not have."
                }
                menu.addItem(item)
            }
        }
        if library.models.isEmpty {
            let none = NSMenuItem(title: "No Models", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        menu.addItem(.separator())
        let check = NSMenuItem(title: "Check for New Models", action: #selector(checkForNewModels(_:)), keyEquivalent: "")
        check.target = self
        menu.addItem(check)
        let atStartup = NSMenuItem(title: "Check When RevBayes Starts", action: #selector(toggleModelCheckAtStartup(_:)), keyEquivalent: "")
        atStartup.target = self
        atStartup.state = library.checksAtStartup ? .on : .off
        menu.addItem(atStartup)
        
        if let button = sender as? NSView {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        } else if let view = window?.contentView {
            menu.popUp(positioning: nil, at: NSPoint(x: 20, y: view.bounds.height - 20), in: view)
        }
    }
    
    @objc func loadLibraryModel(_ sender: NSMenuItem) {
        guard let model = self.tool as? Model, let id = sender.representedObject as? String,
              let chosen = ModelLibrary.shared.model(withID: id) else { return }
        importRev(text: chosen.text, named: chosen.title, into: model, fromLibrary: true)
    }
    
    @objc func toggleModelCheckAtStartup(_ sender: NSMenuItem) {
        ModelLibrary.shared.checksAtStartup.toggle()
    }
    
    @objc func checkForNewModels(_ sender: Any?) {
        Task { @MainActor in
            let alert = NSAlert()
            do {
                let count = try await ModelLibrary.shared.refresh()
                alert.messageText = count == 0 ? "The models are up to date." : (count == 1 ? "1 new model was downloaded." : "\(count) new models were downloaded.")
            } catch {
                alert.messageText = "The model repository could not be reached."
                alert.informativeText = error.localizedDescription
            }
            if let window = self.window {
                alert.beginSheetModal(for: window, completionHandler: nil)
            } else {
                alert.runModal()
            }
        }
    }
    
    // MARK: - Rev scripts
    
    /// Read a Rev script and draw the model it describes.
    @IBAction func importRev(_ sender: Any?) {
        guard let model = self.tool as? Model, let window = self.window else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose a Rev script. The model it describes is drawn in the Model Tool."
        panel.prompt = "Import"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                NSAlert.runInfoAlert(message: "The file could not be read.", infoText: url.lastPathComponent)
                return
            }
            DispatchQueue.main.async { self.importRev(text: self.withSourcedScripts(text, of: url), named: url.lastPathComponent, into: model) }
        }
    }

    /// The text of a script with the scripts it reads by source(...) written
    /// into it. A tutorial keeps its model in several scripts, and names them
    /// from the folder RevBayes is run in (source("scripts/model.Rev")): they
    /// are looked for from the folder of the script and the two above it.
    /// The app may read only what the user chose, so if a sourced script
    /// cannot be read, the user is asked for the folder they are found from.
    func withSourcedScripts(_ text: String, of url: URL) -> String {
        let folder = url.deletingLastPathComponent()
        var roots = [folder, folder.deletingLastPathComponent(), folder.deletingLastPathComponent().deletingLastPathComponent()]
        var read = RevSources.inlined(text, roots: roots)
        guard !read.missing.isEmpty else { return read.text }
        let panel = NSOpenPanel()
        let names = read.missing.prefix(3).joined(separator: ", ") + (read.missing.count > 3 ? " and \(read.missing.count - 3) more" : "")
        panel.message = "\(url.lastPathComponent) reads other scripts (\(names)). Choose the folder they are found from: for a tutorial, the folder that holds its scripts folder."
        panel.prompt = "Read From Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder.deletingLastPathComponent()
        guard panel.runModal() == .OK, let chosen = panel.url else { return read.text }
        roots.insert(chosen, at: 0)
        read = RevSources.inlined(text, roots: roots)
        if !read.missing.isEmpty {
            NSAlert.runInfoAlert(message: "Some of the scripts it reads were not found.", infoText: "What they define will be missing from the model:\n\n" + read.missing.joined(separator: "\n"))
        }
        return read.text
    }
    
    func importRev(text: String, named name: String, into model: Model, fromLibrary: Bool = false) {
        if !model.nodes.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Replace the model with the one in \(name)?"
            alert.informativeText = "The variables and plates that are in the Model Tool now will be removed."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let canvas = (contentViewController as? ModelToolViewController)?.canvasViewController
        let imported = model.readRev(text, canvas: canvas?.canvasView.bounds.size ?? NSSize(width: 800, height: 800))
        if !imported.nodes.isEmpty {
            canvas?.resetCanvasView()
        }
        // what the script says of the analysis goes to the MCMC Tools the model is connected to
        var summaryToolsAdded = 0
        var settingsNote = ""
        if !imported.nodes.isEmpty, let settings = model.scriptAnalysis {
            // An MCMC Tool that is as it was made takes them. One whose settings have been changed is asked about.
            let outcome = model.giveScriptAnalysis(settings) { changed in
                let alert = NSAlert()
                alert.messageText = changed == 1 ? "Replace the settings of the MCMC Tool with those of \(name)?"
                    : "Replace the settings of the \(changed) MCMC Tools with those of \(name)?"
                alert.informativeText = "The script says how its chain is run: its length, the number of runs and chains, what is recorded and how often. "
                    + (changed == 1 ? "The MCMC Tool connected to the Model Tool has settings that were changed." : "The MCMC Tools connected to the Model Tool have settings that were changed.")
                    + " What the script does not say is left as it is."
                alert.addButton(withTitle: "Replace")
                alert.addButton(withTitle: "Keep Mine")
                return alert.runModal() == .alertFirstButtonReturn
            }
            if outcome.taken > 0 {
                settingsNote = outcome.taken == 1 ? "The MCMC Tool took the settings of the chain from the script." : "\(outcome.taken) MCMC Tools took the settings of the chain from the script."
            }
            if outcome.kept > 0 {
                settingsNote += (settingsNote.isEmpty ? "" : " ") + (outcome.kept == 1 ? "The settings of the MCMC Tool were kept." : "The settings of \(outcome.kept) MCMC Tools were kept.")
            }
            for arrow in model.analysis.arrows where arrow.from === model {
                guard let sampler = arrow.to as? MCMC else { continue }
                // the trees the script makes of its samples after the chain: a Tree Set and its summaries, in the workspace
                summaryToolsAdded += sampler.addTreeSummaryTools(for: settings).count
            }
            if summaryToolsAdded > 0 { NotificationCenter.default.post(name: .didUpdateAnalysis, object: model.analysis) }
        }
        
        // A model of the library is known to be drawn whole. All there can be
        // to say is that it is waiting for its data.
        if fromLibrary, !imported.nodes.isEmpty, imported.problems.isEmpty {
            guard !imported.notes.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "“\(name)” is ready, except for its data."
            var steps = "Connect an alignment to the Model Tool. The taxa and the number of branches are then taken from it."
            if !imported.unclampedVariables.isEmpty {
                let names = imported.unclampedVariables.joined(separator: ", ")
                steps += "\n\nThen open \(names) and set its observed value to the alignment."
            }
            alert.informativeText = steps
            alert.runModal()
            return
        }
        
        let alert = NSAlert()
        alert.messageText = imported.nodes.isEmpty ? "No model was found in \(name)." : "The model was read from \(name)."
        alert.informativeText = imported.nodes.isEmpty && imported.notes.isEmpty ? "The script defines no variables." : imported.summary
        if !settingsNote.isEmpty { alert.informativeText += "\n\n" + settingsNote }
        if summaryToolsAdded > 0 {
            alert.informativeText += "\n\nThe script sums up the sampled trees after its chain. A Tree Set tool and \(summaryToolsAdded - 1 == 1 ? "a Tree Set Summary tool" : "\(summaryToolsAdded - 1) Tree Set Summary tools") for that were added to the workspace, after the MCMC Tool."
        }
        if !imported.notes.isEmpty {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 220))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let textView = NSTextView(frame: scroll.bounds)
            textView.isEditable = false
            textView.autoresizingMask = [.width]
            textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            textView.textContainerInset = NSSize(width: 4, height: 6)
            textView.string = imported.notesText
            scroll.documentView = textView
            alert.accessoryView = scroll
        }
        alert.runModal()
    }
    
    /// Write the model as a Rev script, in a folder with the alignments it reads.
    /// Open the window the graph of the model is printed from (the Print button of the toolbar).
    @IBAction func printModel(_ sender: Any?) {
        guard let model = self.tool as? Model else { return }
        ModelPrintWindowController.show(model: model, title: model.analysis.name)
    }

    /// Print in the File menu, while the Model Tool is in front.
    @IBAction func printDocument(_ sender: Any?) {
        printModel(sender)
    }

    @IBAction func exportRev(_ sender: Any?) {
        guard let model = self.tool as? Model, let window = self.window else { return }
        do {
            _ = try model.revScript()
        } catch {
            NSAlert.runInfoAlert(message: "The model cannot be written as a Rev script yet.", infoText: error.localizedDescription)
            return
        }
        let panel = NSSavePanel()
        panel.message = "A folder of this name is made, holding the Rev script and the alignments it reads."
        panel.prompt = "Export"
        panel.nameFieldLabel = "Export As:"
        panel.nameFieldStringValue = "model"
        panel.beginSheetModal(for: window) { response in
            // the URL is used just as the panel gave it: that is the item the app was given leave to write
            guard response == .OK, let folder = panel.url else { return }
            let name = folder.deletingPathExtension().lastPathComponent
            do {
                let file = try model.exportRev(toFolder: folder, name: name)
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } catch {
                DispatchQueue.main.async { self.exportRevIntoChosenFolder(model: model, name: name, failure: error) }
            }
        }
    }
    
    /// If the folder could not be made where the user named it, have them
    /// choose a folder to put it in: the app may write freely inside a folder
    /// that was chosen.
    private func exportRevIntoChosenFolder(model: Model, name: String, failure: Error) {
        guard let window = self.window else { return }
        let panel = NSOpenPanel()
        panel.message = "The folder could not be made there (\(failure.localizedDescription)) Choose the folder to put “\(name)” in."
        panel.prompt = "Export Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let parent = panel.url else { return }
            do {
                let file = try model.exportRev(toFolder: parent.appendingPathComponent(name), name: name)
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } catch {
                DispatchQueue.main.async {
                    NSAlert.runInfoAlert(message: "The model could not be exported.", infoText: error.localizedDescription)
                }
            }
        }
    }
    
    @IBAction func checkModelClicked(_ sender: NSButton) {
        // validate the model tool, show the succeed message like in Xcode build or fail message, possibly highlight the problematic nodes, add a button to see the log of active issues
        guard let model = self.tool as? Model else { return }
        if let isValid = model.isValid() {
            validityCheckNotification(isValid: isValid)
        } else {
            NSAlert.runInfoAlert(message: "Model is empty.", infoText: nil)
        }
        
    }
    
    func validityCheckNotification(isValid: Bool) {
        un.requestAuthorization(options: [.alert, .sound, ], completionHandler: {(authorized, error) in
            if authorized {
                print("Authorized")
            } else if !authorized {
                print("Not authorized")
            } else {
                print(error?.localizedDescription as Any)
            }
        })
        
        un.getNotificationSettings { (settings) in
            if settings.authorizationStatus == .authorized {
                let content = UNMutableNotificationContent()
                content.body = isValid ? "Model Check Succeeded"  : "Model Check Failed"
                content.sound = .default
              
                let id = NotificationID.ValidityCheckNotificationID.rawValue
                content.categoryIdentifier = NotificationID.ValidityCheckErrors.rawValue
                
                
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
                let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                
                if !isValid {
                    let showIssues = UNNotificationAction(identifier: NotificationID.ShowIssues.rawValue, title: "Show Issues", options: [])
                    let category = UNNotificationCategory(identifier: NotificationID.ValidityCheckErrors.rawValue, actions: [showIssues], intentIdentifiers: [], options: [])
                    self.un.setNotificationCategories([category])
                }
                
                self.un.add(request) {(error) in
                    if error != nil { print(error?.localizedDescription as Any)}
                }
            }
            
        }
    }
    
    

    weak var canvas: NSSplitViewItem? {
        if let canvas = (contentViewController as? ModelToolViewController)?.splitViewItems[1] {
            return canvas
        }
        return nil
    }
    
    weak var palette: NSSplitViewItem? {
        if let palette = (contentViewController as? ModelToolViewController)?.splitViewItems[0] {
            return palette
        }
        return nil
    }
    
    weak var issuesLog: NSSplitViewItem? {
        if let issuesLog = (contentViewController as? ModelToolViewController)?.splitViewItems[1] {
            return issuesLog
        }
        return nil
    }
    
    
    
    // MARK: - Zoom In, Zoom Out and Actual Size of the View menu

    @IBAction func zoomIn(_ sender: Any?) { (contentViewController as? ModelToolViewController)?.canvasViewController?.zoomIn(sender) }
    @IBAction func zoomOut(_ sender: Any?) { (contentViewController as? ModelToolViewController)?.canvasViewController?.zoomOut(sender) }
    @IBAction func actualSize(_ sender: Any?) { (contentViewController as? ModelToolViewController)?.canvasViewController?.actualSize(sender) }

    @objc func changeModelZoomTitle(notification: Notification){
        // (of the canvas of this window, not of another window's)
        if let canvas = notification.object as? NSViewController, canvas.isViewLoaded, let other = canvas.view.window, other !== window { return }
        let userInfo = notification.userInfo! as! [String : Float]
        let magnification = userInfo["magnification"]!/0.015
        let title = String(format:"%.0f", magnification)
        zoom.setTitle("\(title)%")
    }
    
    
    override func windowDidLoad() {
        super.windowDidLoad()
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(changeModelZoomTitle(notification:)),
                                               name: .didChangeMagnification,
                                               object: nil)
        
        ModelNotificationActionHandler.sharedNotificationActionHandler.delegate = self
        // (the size button of the storyboard ends at 400%)
        if let zoom = zoom, zoom.itemTitles.last == "400%" { zoom.addItem(withTitle: "500%") }
        addDimensionsButton()
    }

    /// A button in the bar of the window for the taxa and the sites the model has of its own
    /// (see `Model.editOwnDimensions`): what a model that is connected to no data is simulated with.
    private func addDimensionsButton() {
        guard let window = window else { return }
        let button = NSButton(title: "Taxa and Sites…", target: self, action: #selector(editOwnDimensions(_:)))
        button.bezelStyle = .texturedRounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        button.toolTip = "The taxa and the number of sites the model has when no data is connected to it: for simulating data"
        button.sizeToFit()
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: button.frame.width + 12, height: max(button.frame.height, 22)))
        button.frame.origin = NSPoint(x: 0, y: ((holder.frame.height - button.frame.height) / 2).rounded())
        holder.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
    }

    @IBAction func editOwnDimensions(_ sender: Any?) {
        (tool as? Model)?.editOwnDimensions(in: window)
    }
    
}


extension ModelToolWindowController: NSSharingServicePickerDelegate {
    
    
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any], proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        
        guard let image = NSImage(named: "BlankDocument") else {
            return proposedServices
        }
        var share = proposedServices
        
        let copyModelService = NSSharingService(title: "Export", image: image, alternateImage: image, handler: {
            if let text = items.first as? String {
                // TODO: implement export model
                print("\(text)")
            }
        })
        
        share.insert(copyModelService, at: 0)
        
        return share
        
    }
}

extension ModelToolWindowController: ModelNotificationDelegate {
    
    func showIssues() {
        self.collapseRightSidebar(NSButton())
    }
    
}



