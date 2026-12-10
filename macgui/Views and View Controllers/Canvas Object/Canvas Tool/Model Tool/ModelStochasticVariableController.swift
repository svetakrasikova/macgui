//
//  ModelStochasticVariableController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/24/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa


class ModelStochasticVariableController: ModelVariableController {

    
    @IBOutlet var clampArrayController: NSArrayController!
    @IBOutlet weak var clampDataSelector: NSPopUpButton!
    @IBOutlet weak var clampDataSelectorTopConstraint: NSLayoutConstraint!
    @IBOutlet weak var clampButton: NSButton!
    
    @objc dynamic var enableClamping: Bool {
        return !observedData.isEmpty
    }
    
    @objc dynamic var enableClampSelection: Bool {
        return !observedData.isEmpty
    }
    
    @IBAction func checkClampButton(_ sender: NSButton) {
        selectDataForClamping()
    }
    
    @IBAction func selectDataforClamping(_ sender: NSPopUpButton) {
        selectDataForClamping()
        
    }
    

    
    func selectDataForClamping() {
        guard let node = self.modelNode else { return }
        switch clampButton.state {
        case .on:
            if let observedData = clampArrayController.selectedObjects.first as? TypeBundle {
                node.changeObservedValueTo(observedData)
                observedNumberLists?.forEach {$0.observed = true }
                guard let size = observedData.numberBundleSize else { return }
                updatePlateRange(size, clampedRange: true)
            }
        case .off:
            // (the plates go back to one pass only if the list that was clamped had set their
            // size; a size that was typed, or that comes from the data, is left)
            if (node.observedValue as? TypeBundle)?.numberBundleSize != nil {
                updatePlateRange((1,1), clampedRange: false)
            }
            node.changeObservedValueTo(nil)
        default: break
        }
    }
    
    var observedNumberLists: [NumberList]?
    
    func updatePlateRange(_ newRange: (Int, Int), clampedRange: Bool) {
        guard let canvasVC = self.delegate as? ModelCanvasViewController else { return }
        guard let modelNode = self.modelNode else { return }
        let nodeVC = canvasVC.findVCByTool(modelNode)
        if let smallestLoopVC = nodeVC?.outerLoopViewController as? ModelCanvasPlateViewController, let plate = smallestLoopVC.loop as? Plate {
            plate.upperRange = newRange.0
            smallestLoopVC.toggleUpperRangeEdit(enable: !clampedRange)
            smallestLoopVC.view.needsLayout = true
            // (a list of one dimension says nothing of the plate around this one)
            if let outerPlate = plate.outerLoop, newRange.1 >= 1 {
                outerPlate.upperRange = newRange.1
                let outerLoopVC = canvasVC.findVCByTool(outerPlate) as? ModelCanvasPlateViewController
                outerLoopVC?.toggleUpperRangeEdit(enable: !clampedRange)
                outerLoopVC?.view.needsLayout = true
            }
        }
    }
    
    @objc dynamic var observedData: [TypeBundle] {
        var bundles: [TypeBundle] = []
        guard let modelNode = modelNode, modelNode.nodeType == .randomVariable
            else { return bundles }
        guard let variable = modelNode.node as? PaletteVariable
            else { return bundles }
        guard let nodeEmbedLevel = nodeEmbedLevel
            else { return bundles }
        guard let delegate = self.delegate as? ModelCanvasViewController, let model = delegate.model
            else { return bundles }
        if variable.type == MatrixDataType.AbstractHomologousDiscreteCharacterData.rawValue || variable.superclasses.contains(MatrixDataType.AbstractHomologousDiscreteCharacterData.rawValue) {
            for dm in model.dataMatrices where dm.dataType != .Continuous {
                bundles.append(TypeBundle(dataMatrix: dm))
            }
        } else if variable.type == "ContinuousCharacterData" {
            // continuous traits are observed as a matrix of continuous characters
            for dm in model.dataMatrices where dm.dataType == .Continuous {
                bundles.append(TypeBundle(dataMatrix: dm))
            }
        } else if modelNode.isTree {
            // a tree can be observed to be one of the trees read by a Read Tree tool
            bundles = model.inputTreeChoices()
        } else {
            var data = [NumberList]()
            
            for l in model.numberData.numberLists {
                if variable.type == l.type.rawValue && variable.dimension + nodeEmbedLevel == l.dimension {
                    data.append(l)
                }
            }
            
            guard !data.isEmpty else { return [] }
            let numberList = try! NumberList.flattenLists(lists: data)
            observedNumberLists = data
            bundles = numberList.numberBundles
        }
        return bundles
    }
    
    var nodeEmbedLevel: Int? {
        guard let modelNode = modelNode else { return nil }
        guard let delegate = self.delegate as? ModelCanvasViewController, let model = delegate.model else { return nil}
        for p in model.plates {
            if p.contains(node: modelNode) {
                return p.embedLevel() + 1
            }
        }
       return 0
    }
    
    override var distributions: [Distribution] {
        guard let delegate = self.delegate, let modelNode = self.modelNode else { return [] }
        return delegate.getDistributionsForParameter(modelNode)
    }
    
    func setClampingUI() {
        guard let node = self.modelNode else { return }
        guard enableClamping else { return }
        clampArrayController.content = observedData
        clampButton.state =  node.clamped ? .on : .off
        // show the tree the variable is observed to be
        if let number = (node.observedValue as? TypeBundle)?.inputTreeNumber, number >= 1, number <= observedData.count {
            clampArrayController.setSelectionIndex(number - 1)
        }
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        setClampingUI()
    }

   
    
}
