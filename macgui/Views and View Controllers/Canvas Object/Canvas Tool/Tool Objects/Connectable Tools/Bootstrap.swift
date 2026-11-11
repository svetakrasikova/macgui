//
//  Bootstrap.swift
//  macgui
//
//  Created by Svetlana Krasikova on 2/3/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

/// Resamples the columns of an alignment with replacement, giving an alignment
/// of the same size (a bootstrap replicate). Inside a loop it gives a new
/// replicate on every pass.
class Bootstrap: DataTool {

    enum BootstrapError: Error, LocalizedError {
        case noData
        case unsupportedData(String)

        var errorDescription: String? {
            switch self {
            case .noData: return "There is no alignment to resample."
            case .unsupportedData(let type): return "Alignments of \(type) data cannot be resampled yet."
            }
        }
    }

    override var dataToolType: DataTool.DataToolType {
        return .matrixData
    }

    /// The alignments that arrive at the inlet. What the tool passes on is
    /// these until it is run, and a resampled copy of each afterwards.
    private(set) var sourceMatrices: [DataMatrix] = []

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.bootstrap.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: ConnectorType.alignedData)]
        self.outlets = [Connector(type: ConnectorType.alignedData)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        sourceMatrices = aDecoder.decodeObject(forKey: "sourceMatrices") as? [DataMatrix] ?? []
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(sourceMatrices, forKey: "sourceMatrices")
    }

    /// Data arriving from the tool before this one.
    override func propagateAlignedData(data: [DataMatrix] = []) {
        sourceMatrices = data
        super.propagateAlignedData(data: data)
    }

    /// Make a new replicate of every alignment and pass it on.
    func resample(using generator: inout RandomNumberGenerator) throws {
        guard !sourceMatrices.isEmpty else { throw BootstrapError.noData }
        let replicates = try sourceMatrices.map { try Bootstrap.replicate(of: $0, using: &generator) }
        super.propagateAlignedData(data: replicates)
    }

    func resample() throws {
        var generator: RandomNumberGenerator = SystemRandomNumberGenerator()
        try resample(using: &generator)
    }

    /// An alignment with the same taxa and number of sites as `matrix`, whose
    /// sites are drawn at random, with replacement, from its sites.
    class func replicate(of matrix: DataMatrix, using generator: inout RandomNumberGenerator) throws -> DataMatrix {
        let names = matrix.getActiveTaxaNames()
        var rows: [String: [Character]] = [:]
        for name in names {
            rows[name] = Array(matrix.getTaxonData(name: name)?.characterDataString() ?? "")
        }
        let length = rows.values.map { $0.count }.min() ?? 0
        guard length > 0 else { throw BootstrapError.noData }
        let columns = (0..<length).map { _ in Int.random(in: 0..<length, using: &generator) }

        // the replicate keeps the name of the alignment, so that a model that
        // refers to the alignment by name takes the replicate in its place
        let replicate = DataMatrix(name: matrix.matrixName)
        replicate.dataFileName = matrix.dataFileName
        replicate.stateLabels = matrix.stateLabels
        replicate.outgroupTaxa = matrix.outgroupTaxa
        for name in names {
            let row = rows[name]!
            let resampled = String(columns.map { row[$0] })
            let taxonData: TaxonData
            switch matrix.dataType {
            case .DNA: taxonData = try TaxonDataDNA(taxonName: name, nucleotideString: resampled)
            case .RNA: taxonData = try TaxonDataRNA(taxonName: name, nucleotideString: resampled)
            case .Protein: taxonData = try TaxonDataProtein(taxonName: name, aminoAcidString: resampled)
            default: throw BootstrapError.unsupportedData(matrix.dataType.rawValue)
            }
            try replicate.addTaxonData(taxonData: taxonData)
        }
        return replicate
    }
}
