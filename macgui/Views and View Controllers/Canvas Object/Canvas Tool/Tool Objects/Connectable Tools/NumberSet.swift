//
//  NumberSet.swift
//  macgui
//
//  The Number Set tool: collects the sampled values of the parameters of an
//  analysis (everything an MCMC Tool samples that is not a tree), shows them
//  as they were sampled, and sets how much of each run is burn-in. Summaries
//  are made by the Number Set Summary tool connected to it.
//

import Cocoa

extension ConnectorType {
    /// The connection that carries sampled parameters from an MCMC Tool to a Numbers tool.
    static let parameterSamples: ConnectorType = .magenta
}

@objcMembers
class NumberSet: Connectable {

    enum Key: String {
        case traces, burninFraction, passedRun
    }

    /// The part of each run, from its start, that is left out of the
    /// summaries as burn-in: from 0 (nothing) to 0.9.
    dynamic var burninFraction: Double = 0.1 {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    /// Which run of a chain is passed on to the tools after this one: 0 for all of them, or
    /// the number of one run (1 for the first). A parameter that has no such run is passed on
    /// whole. The samples of the other runs are kept, and shown in the viewer.
    dynamic var passedRun: Int = 0 {
        didSet { if passedRun != oldValue { NotificationCenter.default.post(name: .didUpdateDocument, object: self) } }
    }

    /// The runs there are, in words: "2 runs of 1001 samples each". Nil unless there are several.
    var runsDescription: String? {
        guard let lengths = traces.max(by: { $0.runs.count < $1.runs.count })?.runs.map({ $0.count }), lengths.count > 1 else { return nil }
        if Set(lengths).count == 1 { return "\(lengths.count) runs of \(lengths[0]) \(lengths[0] == 1 ? "sample" : "samples") each" }
        let listed = lengths.count <= 6 ? lengths.dropLast().map { String($0) }.joined(separator: ", ") + " and \(lengths[lengths.count - 1])"
                                        : "\(lengths.min() ?? 0) to \(lengths.max() ?? 0)"
        return "\(lengths.count) runs of \(listed) samples"
    }

    /// How many runs the parameters were sampled in.
    var runCount: Int {
        return traces.map { $0.runs.count }.max() ?? 0
    }

    /// The samples that the summaries are made from: those after the burn-in, of the runs that are passed on.
    var summarizedTraces: [ParameterTrace] {
        return passedTraces.map { $0.discardingBurnin(burninFraction) }
    }

    /// The samples of the runs that are passed on, with their burn-in: what the tools after
    /// this one work from (they leave the burn-in out themselves).
    var passedTraces: [ParameterTrace] {
        let run = passedRun
        guard run >= 1 else { return traces }
        return traces.map { run <= $0.runs.count ? ParameterTrace(name: $0.name, runs: [$0.runs[run - 1]]) : $0 }
    }

    /// Ask for the settings of the tool (the information button).
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = "Number Set Tool"
        alert.informativeText = "The first part of each run is burn-in: it is not passed on to a Number Set Summary tool. The samples themselves are kept, and shown in gray in the viewer. The tools after this one are given the samples of all the runs of the chain, or of one run only."
        let field = NSTextField(string: TypedNumber.percent(burninFraction))
        field.alignment = .right
        field.frame = NSRect(x: 150, y: 0, width: 50, height: 22)
        let label = NSTextField(labelWithString: "Burn-in to discard:")
        label.frame = NSRect(x: 0, y: 3, width: 145, height: 17)
        label.alignment = .right
        let percent = NSTextField(labelWithString: "% of each run")
        percent.frame = NSRect(x: 205, y: 3, width: 100, height: 17)
        // which run is passed on
        let runs = runCount
        if let described = runsDescription { alert.informativeText += "\n\nThe set holds \(described)." }
        let runsLabel = NSTextField(labelWithString: "Pass on:")
        runsLabel.frame = NSRect(x: 0, y: 5, width: 145, height: 17)
        runsLabel.alignment = .right
        let runsPopUp = NSPopUpButton(frame: NSRect(x: 148, y: 0, width: 240, height: 26), pullsDown: false)
        runsPopUp.addItem(withTitle: runs > 1 ? "All \(runs) runs" : "All runs")
        for run in 1...max(runs > 1 ? runs : 0, passedRun, 1) where runs > 1 || passedRun >= 1 {
            runsPopUp.addItem(withTitle: run <= runs ? "Run \(run) only" : "Run \(run) only (no such run now)")
        }
        runsPopUp.selectItem(at: min(max(passedRun, 0), runsPopUp.numberOfItems - 1))
        runsPopUp.isEnabled = runsPopUp.numberOfItems > 1
        for view in [label, field, percent] { view.frame.origin.y += 32 }
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 390, height: 56))
        accessory.addSubview(label)
        accessory.addSubview(field)
        accessory.addSubview(percent)
        accessory.addSubview(runsLabel)
        accessory.addSubview(runsPopUp)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            // (what is not a number leaves the burn-in as it was)
            if let typed = field.typedNumber { self?.burninFraction = min(max(typed / 100.0, 0.0), 0.9) }
            self?.passedRun = max(runsPopUp.indexOfSelectedItem, 0)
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
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.numberset.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .parameterSamples)]
        self.outlets = [Connector(type: .numberSummary), Connector(type: .diagnosis)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        traces = aDecoder.decodeObject(forKey: Key.traces.rawValue) as? [ParameterTrace] ?? []
        if aDecoder.containsValue(forKey: Key.burninFraction.rawValue) {
            burninFraction = aDecoder.decodeDouble(forKey: Key.burninFraction.rawValue)
        }
        passedRun = aDecoder.decodeInteger(forKey: Key.passedRun.rawValue)
        // a tool saved before its samples could be passed on has no outlet
        if !outlets.contains(where: { $0.type == .numberSummary }) {
            outlets.append(Connector(type: .numberSummary))
        }
        // (nor, saved before there were Diagnose tools, one for those)
        if !outlets.contains(where: { $0.type == .diagnosis }) { outlets.append(Connector(type: .diagnosis)) }
    }

    override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(traces, forKey: Key.traces.rawValue)
        coder.encode(burninFraction, forKey: Key.burninFraction.rawValue)
        coder.encode(passedRun, forKey: Key.passedRun.rawValue)
    }

    /// The number of samples of each parameter, over all runs.
    var sampleCount: Int {
        return traces.first?.values.count ?? 0
    }
}
