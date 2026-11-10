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
    
    /// Tidy the graph of the model.
    @IBAction func neatenGraph(_ sender: Any?) {
        (contentViewController as? ModelToolViewController)?.canvasViewController?.neatenGraph()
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
            DispatchQueue.main.async { self.importRev(text: text, named: url.lastPathComponent, into: model) }
        }
    }
    
    func importRev(text: String, named name: String, into model: Model) {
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
        
        let alert = NSAlert()
        alert.messageText = imported.nodes.isEmpty ? "No model was found in \(name)." : "The model was read from \(name)."
        alert.informativeText = imported.nodes.isEmpty && imported.notes.isEmpty ? "The script defines no variables." : imported.summary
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
    
    
    
    @objc func changeModelZoomTitle(notification: Notification){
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



