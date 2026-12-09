//
//  RootTool.swift
//  macgui
//
//  A tool that takes the trees of the tool before it, and gives them on with another root: on
//  an outgroup, at the midpoint, or with no root at all.
//

import Cocoa

class RootTool: DataTool {

    /// What the tool does to a tree.
    enum Method: Int, CaseIterable {
        case outgroup = 0
        case midpoint = 1
        case unroot = 2

        var title: String {
            switch self {
            case .outgroup: return "Root on the outgroup"
            case .midpoint: return "Root at the midpoint"
            case .unroot: return "Remove the root"
            }
        }

        var explanation: String {
            switch self {
            case .outgroup:
                return "The root is put on the branch that separates the outgroup from the other taxa, halfway along it. If the outgroup taxa are not a group of the tree, the tree is rooted on the first of them."
            case .midpoint:
                return "The root is put halfway between the two taxa that are farthest apart, measured along the branches. If the tree has no branch lengths, every branch counts the same."
            case .unroot:
                return "The two branches at the root are made one branch, as long as the two together. A tree that has no root is passed on as it is."
            }
        }
    }

    override var dataToolType: DataTool.DataToolType {
        return .treeData
    }

    var method: Method = .outgroup { didSet { if method != oldValue { settingsDidChange() } } }

    /// The outgroup chosen on this tool, in place of the one that comes from the tools before
    /// it. Empty if none was chosen here.
    var outgroupOverride: [String] = [] { didSet { if outgroupOverride != oldValue { settingsDidChange() } } }

    func settingsDidChange() {
        passOn()
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }

    // MARK: - The trees that come in

    /// The tool that gives this one its trees.
    var source: Connectable? {
        return analysis.arrows.first { $0.type == .treedata && $0.to === self }?.from
    }

    /// The trees the tool is given, as they are now. A Tree Set gives its trees without their
    /// burn-in; a tool that sums up a Tree Set gives its one tree.
    var sourceTrees: [Tree] {
        switch source {
        case let summary as TreeSetSummary:
            // (RevBayes makes some of these trees: it is not asked while it is running a chain)
            if summary.givenTree == nil, AnalysisRunner.runningAnalysis == nil { summary.makeGivenTree() }
            return summary.givenTree.map { [$0] } ?? []
        case let set as TreeSet:
            return set.summarizedTrees
        case let tool as DataTool:
            return tool.trees
        default:
            return []
        }
    }

    /// The outgroup that comes from the tools before this one: that of the data the trees are of.
    var upstreamOutgroup: [String]? {
        return analysis.upstreamOutgroup(of: self)
    }

    /// The outgroup the trees are rooted on: the one chosen here, or the one from the tools
    /// before this one, or else the first taxon.
    var outgroup: [String] {
        let taxa = sourceTrees.first?.taxonNames ?? []
        let chosen = taxa.isEmpty ? outgroupOverride : outgroupOverride.filter { taxa.contains($0) }
        if !chosen.isEmpty { return chosen }
        if let upstream = upstreamOutgroup {
            let known = taxa.isEmpty ? upstream : upstream.filter { taxa.contains($0) }
            if !known.isEmpty { return known }
        }
        if let first = analysis.upstreamMatrix(of: self)?.getActiveTaxaNames().first, taxa.isEmpty || taxa.contains(first) { return [first] }
        return taxa.first.map { [$0] } ?? []
    }

    // MARK: - The trees that go out

    /// The trees as they were last made, with what they were made of.
    private var made: (input: [Tree], method: Method, outgroup: [String], output: [Tree])?
    private var isEncoding = false

    /// The trees of the tool before this one, with the root this tool gives them. They are
    /// worked out when they are asked for, and again only if the trees that come in, or the
    /// settings, have changed.
    override var trees: [Tree] {
        get {
            // (the trees are not saved with the tool: they are made of those of the tool before it)
            if isEncoding { return [] }
            let input = sourceTrees
            let outgroup = method == .outgroup ? self.outgroup : []
            if let made = made, made.method == method, made.outgroup == outgroup, made.input.count == input.count,
               !zip(made.input, input).contains(where: { $0 !== $1 }) {
                return made.output
            }
            let output = input.map { rerooted($0, outgroup: outgroup) }
            made = (input, method, outgroup, output)
            return output
        }
        set { }
    }

    /// One tree with the root the tool gives it.
    private func rerooted(_ tree: Tree, outgroup: [String]) -> Tree {
        switch method {
        case .outgroup: return tree.rooted(onOutgroup: outgroup)
        case .midpoint: return tree.rootedAtMidpoint()
        case .unroot: return tree.unrooted()
        }
    }

    /// Gives the trees to the Tree Sets connected to the tool, in place of those it gave them
    /// before. (The other tools ask for the trees when they need them.)
    func passOn() {
        guard let analysis = analysisIfStillThere, !isPassingOn else { return }
        let sets = analysis.arrows.filter { $0.from === self }.compactMap { $0.to as? TreeSet }
        guard !sets.isEmpty else { return }
        isPassingOn = true
        defer { isPassingOn = false }
        let trees = self.trees
        for set in sets { set.replaceTrees(from: self, with: trees) }
    }

    private var isPassingOn = false
    /// Whether the trees that come in changed while a chain was filling the Tree Set they come from.
    private var awaitsEndOfRun = false

    private func observe() {
        NotificationCenter.default.addObserver(self, selector: #selector(somethingChanged(_:)), name: .didUpdateDocument, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(runChanged(_:)), name: .analysisRunDidChange, object: nil)
    }

    /// The tool before this one has changed: its trees may be others now.
    @objc private func somethingChanged(_ notification: Notification) {
        guard let analysis = analysisIfStillThere, let changed = notification.object as AnyObject?, !isPassingOn else { return }
        guard let source = analysis.arrows.first(where: { $0.type == .treedata && $0.to === self })?.from, source === changed else { return }
        // (a Tree Set that a chain is filling changes with every sample: its trees are passed on when the run is over)
        if source is TreeSet, AnalysisRunner.runningAnalysis != nil {
            awaitsEndOfRun = true
            return
        }
        passOn()
    }

    @objc private func runChanged(_ notification: Notification) {
        guard awaitsEndOfRun, AnalysisRunner.runningAnalysis == nil else { return }
        awaitsEndOfRun = false
        passOn()
    }

    // MARK: - Making and saving

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.root.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = [Connector(type: .treedata)]
        self.outlets = [Connector(type: .treedata)]
        observe()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        method = Method(rawValue: aDecoder.decodeInteger(forKey: "rootMethod")) ?? .outgroup
        outgroupOverride = aDecoder.decodeObject(forKey: "outgroupOverride") as? [String] ?? []
        observe()
    }

    override func encode(with aCoder: NSCoder) {
        isEncoding = true
        super.encode(with: aCoder)
        isEncoding = false
        aCoder.encode(method.rawValue, forKey: "rootMethod")
        aCoder.encode(outgroupOverride, forKey: "outgroupOverride")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - What the tool says of itself

    var connectionProblems: [String] {
        return source == nil ? ["No tool with trees is connected to its inlet."] : []
    }

    /// The outgroup in words: "Human, Chimp (from the data)".
    var outgroupDescription: String {
        let names = outgroup.map { $0.replacingOccurrences(of: "_", with: " ") }
        let list = names.isEmpty ? "none" : (names.count <= 3 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more")
        let taxa = sourceTrees.first?.taxonNames ?? []
        let chosenHere = !(taxa.isEmpty ? outgroupOverride : outgroupOverride.filter { taxa.contains($0) }).isEmpty
        let from = names.isEmpty ? "" : (chosenHere ? " (chosen here)" : (upstreamOutgroup != nil ? " (from the data)" : " (the first taxon)"))
        return list + from
    }

    // MARK: - Settings

    /// The settings of the tool (its information button): what it does to the trees, and the outgroup.
    func editSettings(in window: NSWindow?) {
        let alert = NSAlert()
        HelpButton.addHelp(to: alert, anchor: HelpTopics.anchor(of: self))
        alert.messageText = descriptiveName
        alert.informativeText = "This tool changes where the root of each tree is. The trees are passed on to the tools connected to the red outlet. You can see the trees by pressing the magnifying glass on the tool."
        let settings = RootToolSettingsController(tool: self)
        settings.alertWindow = alert.window
        alert.accessoryView = settings.view
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response != .alertFirstButtonReturn { settings.restore() }
        }
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

/// The settings of a Root Tool. A setting is taken up as soon as it is changed; Cancel puts
/// them back.
class RootToolSettingsController: NSObject {

    let tool: RootTool
    let methodPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let explanationLabel = NSTextField(wrappingLabelWithString: "")
    let outgroupLabel = NSTextField(labelWithString: "")
    let chooseOutgroupButton = NSButton(title: "Choose…", target: nil, action: nil)
    let useDataOutgroupButton = NSButton(title: "Use the Data's", target: nil, action: nil)
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 150))
    weak var alertWindow: NSWindow?
    private var outgroupChooser: OutgroupChooser?
    private let before: (method: RootTool.Method, outgroup: [String])

    init(tool: RootTool) {
        self.tool = tool
        before = (tool.method, tool.outgroupOverride)
        super.init()
        for method in RootTool.Method.allCases {
            methodPopUp.addItem(withTitle: method.title)
            methodPopUp.lastItem?.tag = method.rawValue
        }
        methodPopUp.toolTip = "What the tool does to each tree"
        methodPopUp.target = self
        methodPopUp.action = #selector(changed(_:))
        chooseOutgroupButton.target = self
        chooseOutgroupButton.action = #selector(chooseOutgroup(_:))
        chooseOutgroupButton.toolTip = "Choose the taxa to root the trees on."
        useDataOutgroupButton.target = self
        useDataOutgroupButton.action = #selector(useDataOutgroup(_:))
        useDataOutgroupButton.toolTip = "Go back to the outgroup that comes with the data."
        for button in [chooseOutgroupButton, useDataOutgroupButton] { button.controlSize = .small; button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize) }
        explanationLabel.textColor = .secondaryLabelColor
        explanationLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        outgroupLabel.lineBreakMode = .byTruncatingTail
        outgroupLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let methodRow = NSStackView(views: [NSTextField(labelWithString: "Rooting:"), methodPopUp])
        methodRow.orientation = .horizontal
        methodRow.spacing = 8
        let outgroupRow = NSStackView(views: [outgroupLabel, chooseOutgroupButton, useDataOutgroupButton])
        outgroupRow.orientation = .horizontal
        outgroupRow.spacing = 8
        let stack = NSStackView(views: [methodRow, explanationLabel, outgroupRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        // (room for the longest of the explanations, so that the sheet does not change its size)
        explanationLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
        outgroupRow.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
        ])
        show()
    }

    /// The controls as the tool is set.
    func show() {
        methodPopUp.selectItem(withTag: tool.method.rawValue)
        explanationLabel.stringValue = tool.method.explanation
        let usesOutgroup = tool.method == .outgroup
        outgroupLabel.stringValue = "Outgroup: \(tool.outgroupDescription)"
        outgroupLabel.textColor = usesOutgroup ? .labelColor : .disabledControlTextColor
        chooseOutgroupButton.isEnabled = usesOutgroup && !tool.sourceTrees.isEmpty
        useDataOutgroupButton.isEnabled = usesOutgroup && !tool.outgroupOverride.isEmpty
    }

    @objc func changed(_ sender: Any?) {
        tool.method = RootTool.Method(rawValue: methodPopUp.selectedTag()) ?? .outgroup
        show()
    }

    @objc func chooseOutgroup(_ sender: Any?) {
        guard let window = alertWindow ?? view.window, let taxa = tool.sourceTrees.first?.taxonNames else { return }
        let fallback = (tool.upstreamOutgroup ?? []).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
        let chooser = OutgroupChooser(taxa: taxa.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, outgroup: tool.outgroupOverride,
                                      explanation: "Tick the taxa to root the trees on, in place of the outgroup that comes with the data.",
                                      fallback: fallback.isEmpty ? "the first taxon" : "the one of the data, \(fallback)")
        outgroupChooser = chooser
        chooser.begin(on: window) { [weak self] in
            self?.tool.outgroupOverride = chooser.chosen
            self?.outgroupChooser = nil
            self?.show()
            return true
        }
    }

    @objc func useDataOutgroup(_ sender: Any?) {
        tool.outgroupOverride = []
        show()
    }

    /// The tool as it was before the settings were opened.
    func restore() {
        tool.method = before.method
        tool.outgroupOverride = before.outgroup
    }
}
