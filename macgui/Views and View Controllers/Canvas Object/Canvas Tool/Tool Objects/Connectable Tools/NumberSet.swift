//
//  NumberSet.swift
//  macgui
//
//  The Numbers tool: collects the sampled values of the parameters of an
//  analysis (everything an MCMC Tool samples that is not a tree).
//

import Cocoa

extension ConnectorType {
    /// The connection that carries sampled parameters from an MCMC Tool to a Numbers tool.
    static let parameterSamples: ConnectorType = .magenta
}

@objcMembers
class NumberSet: Connectable {

    enum Key: String {
        case traces
    }

    /// The sampled parameters, in the order of the columns of the log.
    dynamic var traces: [ParameterTrace] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
        }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.numberset.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .parameterSamples)]
        self.outlets = []
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        traces = aDecoder.decodeObject(forKey: Key.traces.rawValue) as? [ParameterTrace] ?? []
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(traces, forKey: Key.traces.rawValue)
    }

    /// The number of samples of each parameter, over all runs.
    var sampleCount: Int {
        return traces.first?.values.count ?? 0
    }
}
