//
//  Tools.swift
//  macgui
//
//  Created by Svetlana Krasikova on 9/8/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// The tools, in the order they are shown on the strip of tools. The four that read files come
/// first, together. (A tool is saved by its name, not its place, so the order can change freely.)
enum ToolType: String, CaseIterable {
    // (in the order of the tool palette, left to right)
    case readdata
    case readtree
    case readtaxa
    case readnumbers
    case align
    case concatenate
    case datafilter
    case partition
    case model
    case mcmc
    case simulate
    case root
    case treeset
    case treesetsummary
    case treesetdiagnose
    case treecompare
    case alignmentcompare
    case mds
    case numberset
    case numbersetsummary
    case numbersetdiagnose
    case historyset
    case alignmentset
    case historysetsummary
    case alignmentsetsummary
    case parsimony
    case bootstrap
    case loop
}

extension CanvasViewController {
    
    func initToolObjectWithName(_ name: String, frame: NSRect, analysis: Analysis, index: String?) -> ToolObject {
        let toolType = ToolType(rawValue: name)!
        switch toolType {
        case .bootstrap:
            return Bootstrap(frameOnCanvas: frame, analysis: analysis)
        case .align:
            return Align(frameOnCanvas: frame, analysis: analysis)
        case .concatenate:
            return Concatenate(frameOnCanvas: frame, analysis: analysis)
        case .datafilter:
            return DataFilter(frameOnCanvas: frame, analysis: analysis)
        case .partition:
            return DataPartition(frameOnCanvas: frame, analysis: analysis)
        case .readdata:
            return ReadData(frameOnCanvas: frame, analysis: analysis)
        case .readtree:
            return ReadTree(frameOnCanvas: frame, analysis: analysis)
        case .readtaxa:
            return ReadTaxa(frameOnCanvas: frame, analysis: analysis)
        case .treeset:
            return TreeSet(frameOnCanvas: frame, analysis: analysis)
        case .simulate:
            return Simulate(frameOnCanvas: frame, analysis:analysis)
        case .model:
            return Model(frameOnCanvas: frame, analysis: analysis)
        case .parsimony:
            return Parsimony(frameOnCanvas: frame, analysis: analysis)
        case .loop:
            return Loop(frameOnCanvas: frame, analysis: analysis, index: index ?? "i")
        case .readnumbers:
            return ReadNumbers(frameOnCanvas: frame, analysis: analysis)
        case .mcmc:
            return MCMC(frameOnCanvas: frame, analysis: analysis)
        case .numberset:
            return NumberSet(frameOnCanvas: frame, analysis: analysis)
        case .historyset:
            return HistorySet(frameOnCanvas: frame, analysis: analysis)
        case .alignmentset:
            return AlignmentSet(frameOnCanvas: frame, analysis: analysis)
        case .historysetsummary:
            return HistorySetSummary(frameOnCanvas: frame, analysis: analysis)
        case .alignmentsetsummary:
            return AlignmentSetSummary(frameOnCanvas: frame, analysis: analysis)
        case .numbersetsummary:
            return NumberSetSummary(frameOnCanvas: frame, analysis: analysis)
        case .treesetsummary:
            return TreeSetSummary(frameOnCanvas: frame, analysis: analysis)
        case .numbersetdiagnose:
            return NumberSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        case .treesetdiagnose:
            return TreeSetDiagnose(frameOnCanvas: frame, analysis: analysis)
        case .treecompare:
            return CompareTrees(frameOnCanvas: frame, analysis: analysis)
        case .alignmentcompare:
            return CompareAlignments(frameOnCanvas: frame, analysis: analysis)
        case .mds:
            return MDSTool(frameOnCanvas: frame, analysis: analysis)
        case .root:
            return RootTool(frameOnCanvas: frame, analysis: analysis)
        }
    }
}

extension ToolType {

    /// The name of the tool as it is shown: on the canvas, in the check of the analysis, and
    /// in the tip of the tool on the strip of tools.
    var descriptiveName: String {
        switch self {
        case  .bootstrap:
            return "Bootstrap Tool"
        case .align:
            return "Sequence Alignment Tool"
        case .concatenate:
            return "Concatenate Tool"
        case .datafilter:
            return "Data Filter Tool"
        case .partition:
            return "Partition Tool"
        case .readdata:
            return "Read Data Tool"
        case .readtree:
            return "Read Tree Tool"
        case .readtaxa:
            return "Read Taxa Tool"
        case .treeset:
            return "Tree Set Tool"
        case .simulate:
            return "Data Simulation Tool"
        case .model:
            return "Statistical Model Tool"
        case .parsimony:
            return "PAUP* Tool"
        case .readnumbers:
            return "Read Numbers Tool"
        case .loop:
            return "Loop Tool"
        case .mcmc:
            return "MCMC Tool"
        case .numberset:
            return "Number Set Tool"
        case .historyset:
            return "Stochastic Mapping Tool"
        case .alignmentset:
            return "Alignment Set Tool"
        case .historysetsummary:
            return "Stochastic Mapping Summary Tool"
        case .alignmentsetsummary:
            return "Alignment Summary Tool"
        case .numbersetsummary:
            return "Number Set Summary Tool"
        case .treesetsummary:
            return "Tree Set Summary Tool"
        case .numbersetdiagnose:
            return "Number Set Diagnostic Tool"
        case .treesetdiagnose:
            return "Tree Set Diagnostic Tool"
        case .treecompare:
            return "Compare Trees Tool"
        case .alignmentcompare:
            return "Compare Alignments Tool"
        case .mds:
            return "MDS Tool"
        case .root:
            return "Root Tool"
            
        }
    }
}

extension ToolObject {
    
    func getDescriptiveNameString(name: String) -> String {
        return ToolType(rawValue: name)!.descriptiveName
    }
    
}
