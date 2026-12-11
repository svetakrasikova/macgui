//
//  InspectorViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 11/13/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class MatrixInspectorViewController: NSSplitViewController, MatrixNavigatorViewControllerDelegate, InfoInspectorDelegate {
    
    
    var dataMatrices: [DataMatrix]?
    
    @IBOutlet weak var inspectorSplitView: NSSplitView!
    
    var selectedMatrixIndex: Int? {
        didSet{
            if let infoInspector = self.infoInspector {
                setInfoInspectorValues(inspector: infoInspector)
            }
        }
    }

    
    var matrixNavigator: MatrixNavigatorViewController? {
        for item in splitViewItems {
            if let matrixNavigator = item.viewController as? MatrixNavigatorViewController {
                return matrixNavigator
            }
        }
        return nil
    }
    
    var matrixViewer: MatrixViewController? {
        for item in splitViewItems {
            if let matrixViewer = item.viewController as? MatrixViewController {
                matrixViewer.dataMatrices = self.dataMatrices
                return matrixViewer
            }
        }
        return nil
    }
    
    var infoInspector: InfoInspector? {
        for item in splitViewItems {
            if let infoInspector = item.viewController as? InfoInspector {
                return infoInspector
            }
            
        }
        return nil
    }
    
    // MARK: - MatrixNavigatorViewControllerDelegate
    
    func matrixNavigatorViewController(selectedMatrixIndex: Int) {
        self.selectedMatrixIndex = selectedMatrixIndex
        matrixViewer?.showSelectedMatrix(matrixIndex: selectedMatrixIndex)
        updateOutgroupButton()
      }
    
    
    // MARK: - InfoInspectorDelegate
    
    func setInfoInspectorValues(inspector: InfoInspector) {
        if let index = self.selectedMatrixIndex, let selectedMatrix = self.dataMatrices?[index] {
            inspector.dataType.stringValue = selectedMatrix.dataType.rawValue
            inspector.numberOfCharacters.stringValue = selectedMatrix.numberOfCharactersToString(numberOfCharacters: selectedMatrix.getNumCharacters())
            inspector.numberOfTaxa.integerValue = selectedMatrix.numTaxa
            inspector.numberOfExcludedCharacters.integerValue = selectedMatrix.getDeletedCharacters().count
            inspector.numberOfExcludedTaxa.integerValue = selectedMatrix.getDeletedTaxaNames().count
            if selectedMatrix.homologyEstablished {
                inspector.sequencesAligned.stringValue = "Yes"
            } else {
                inspector.sequencesAligned.stringValue = "No"
            }
        }
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        
        matrixNavigator?.delegate = self
        
        infoInspector?.delegate = self
        
        if let inspectorWC = view.window?.windowController as? InspectorWindowController {
            self.dataMatrices = inspectorWC.dataMatrices
        }
        
    }
    
    // MARK: - Outgroup
    
    /// In the title bar of the viewer: the outgroup of the alignment that is shown, and the way to choose it.
    let outgroupButton = NSButton(title: "Outgroup…", target: nil, action: nil)
    private var outgroupChooser: OutgroupChooser?
    
    /// The alignment that is shown.
    var selectedMatrix: DataMatrix? {
        guard let matrices = dataMatrices, !matrices.isEmpty else { return nil }
        let index = selectedMatrixIndex ?? 0
        return index >= 0 && index < matrices.count ? matrices[index] : matrices[0]
    }
    
    private func installOutgroupButton() {
        guard outgroupButton.superview == nil, let window = view.window else { return }
        outgroupButton.target = self
        outgroupButton.action = #selector(chooseOutgroup(_:))
        outgroupButton.bezelStyle = .texturedRounded
        outgroupButton.toolTip = "The taxa of the outgroup: used to root trees of these data throughout the analysis"
        let accessory = NSTitlebarAccessoryViewController()
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        outgroupButton.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(outgroupButton)
        NSLayoutConstraint.activate([
            outgroupButton.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -10),
            outgroupButton.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            outgroupButton.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
        ])
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
    }
    
    func updateOutgroupButton() {
        guard let matrix = selectedMatrix else {
            outgroupButton.isHidden = true
            return
        }
        outgroupButton.isHidden = false
        outgroupButton.title = "Outgroup: \(matrix.outgroupDescription)…"
        // (a button in the title bar is drawn dimmed; this one is to be read, so it is drawn as other text is)
        outgroupButton.attributedTitle = NSAttributedString(string: outgroupButton.title, attributes: [
            .foregroundColor: NSColor.labelColor, .font: outgroupButton.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)])
    }
    
    /// Take a choice of outgroup for the alignment that is shown.
    func setOutgroup(_ taxa: [String], of matrix: DataMatrix) {
        guard matrix.outgroupTaxa != taxa else { return }
        matrix.outgroupTaxa = taxa
        // (the tools after this one that make alignments of their own from this one make them again)
        ((view.window?.windowController as? InspectorWindowController)?.tool as? DataTool)?.passOnAlignedDataAgain()
        NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
        updateOutgroupButton()
    }
    
    @objc func chooseOutgroup(_ sender: Any?) {
        guard let matrix = selectedMatrix, let window = view.window else { return }
        let taxa = matrix.getActiveTaxaNames()
        let first = taxa.first.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "the first taxon"
        let chooser = OutgroupChooser(taxa: taxa, outgroup: matrix.hasDefaultOutgroup ? [] : matrix.outgroup,
                                      explanation: "Tick the taxa of the outgroup of “\(matrix.matrixName)”. Trees of these data are rooted on it: in the model, where the tree can be told its outgroup, in the viewer of a Tree Set, and in a consensus. A Tree Set can be given another outgroup of its own.",
                                      fallback: "the first taxon, \(first)")
        chooser.helpButton?.anchor = "matrix-inspector"    // (shown from here, its help is the page about this window)
        outgroupChooser = chooser
        chooser.begin(on: window) { [weak self] in
            self?.setOutgroup(chooser.chosen, of: matrix)
            self?.outgroupChooser = nil
            return true
        }
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        installOutgroupButton()
        updateOutgroupButton()
        if let dataMatrices = self.dataMatrices {
            let position: CGFloat = String.lengthOfLongestString(dataMatrices.map { $0.matrixName }, fontSize: 13.0)
            inspectorSplitView.setPosition(position, ofDividerAt: 0)
        }
       
    }
   
    
    
}
