//
//  AnalysisViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/4/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class AnalysisViewController: NSViewController {
    
    let tools: [ToolType]  = ToolType.allCases
    
    var canvasViewController: CanvasViewController? {
        return children[0] as? CanvasViewController
    }
    
    @IBOutlet weak var toolView: NSCollectionView!
    
    
    /// The lab notebook of the analysis, in the corner of the canvas.
    private(set) var notebookButton: NSButton?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerForDragAndDrop()
        addNotebookButton()
    }
    
    private func addNotebookButton() {
        let button = NSButton(image: NSImage(named: "Notebook") ?? NSImage(), target: self, action: #selector(notebookClicked(_:)))
        button.isBordered = false
        button.imageScaling = .scaleProportionallyUpOrDown
        button.toolTip = "Open the notebook of this analysis"
        button.setAccessibilityLabel("Notebook")
        button.translatesAutoresizingMaskIntoConstraints = false
        button.wantsLayer = true
        button.shadow = {
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            return shadow
        }()
        // above the canvas, in the top right corner
        view.addSubview(button, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 56),
            button.heightAnchor.constraint(equalToConstant: 56),
            button.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
        notebookButton = button
    }
    
    @objc func notebookClicked(_ sender: Any?) {
        (view.window?.windowController as? MainWindowController)?.showNotebookWindow()
    }

    func registerForDragAndDrop() {
        toolView.registerForDraggedTypes([NSPasteboard.PasteboardType.URL])
        toolView.setDraggingSourceOperationMask(.every, forLocal: true)
    }
    
// Setting up the canvas according to the selected analysis in the navigator view
    func setCanvasToDefault() {
        canvasViewController?.analysis = nil
    }
    func addAnalysisToCanvas(analysis: Analysis){
        canvasViewController?.analysis = analysis
    }
    
  
}

// MARK: - NSCollectionViewDelegate methods for handling drag from the collection view

extension AnalysisViewController: NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexes: IndexSet, with event: NSEvent) -> Bool {
        return true
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let name = tools[indexPath.item].rawValue
        return name as NSString
    }
        
}


// MARK: - NSCollectionViewDataSource methods

extension AnalysisViewController: NSCollectionViewDataSource {
    
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return ToolType.allCases.count
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tool = toolView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "Tool"), for: indexPath) as! Tool
        tool.name = tools[indexPath.item].rawValue
        tool.image = NSImage(named: tools[indexPath.item].rawValue)
        return tool
    }
    
    
}


