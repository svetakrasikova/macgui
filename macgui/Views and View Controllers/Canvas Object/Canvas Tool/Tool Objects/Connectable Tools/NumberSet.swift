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
        case traces, burninFraction
    }

    /// The part of each run, from its start, that is left out of the
    /// summaries as burn-in: from 0 (nothing) to 0.9.
    dynamic var burninFraction: Double = 0.1 {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
        }
    }

    /// The samples that the summaries are made from: those after the burn-in.
    var summarizedTraces: [ParameterTrace] {
        return traces.map { $0.discardingBurnin(burninFraction) }
    }

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "Numbers Tool"
        alert.informativeText = "The first part of each run can be left out of the summaries as burn-in. The samples themselves are kept."
        let field = NSTextField(string: String(format: "%.0f", burninFraction * 100))
        field.alignment = .right
        field.frame = NSRect(x: 150, y: 0, width: 50, height: 22)
        let label = NSTextField(labelWithString: "Burn-in to discard:")
        label.frame = NSRect(x: 0, y: 3, width: 145, height: 17)
        label.alignment = .right
        let percent = NSTextField(labelWithString: "% of each run")
        percent.frame = NSRect(x: 205, y: 3, width: 100, height: 17)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: 24))
        accessory.addSubview(label)
        accessory.addSubview(field)
        accessory.addSubview(percent)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.burninFraction = min(max(field.doubleValue / 100.0, 0.0), 0.9)
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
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
        if aDecoder.containsValue(forKey: Key.burninFraction.rawValue) {
            burninFraction = aDecoder.decodeDouble(forKey: Key.burninFraction.rawValue)
        }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(traces, forKey: Key.traces.rawValue)
        coder.encode(burninFraction, forKey: Key.burninFraction.rawValue)
    }

    /// The number of samples of each parameter, over all runs.
    var sampleCount: Int {
        return traces.first?.values.count ?? 0
    }
}
