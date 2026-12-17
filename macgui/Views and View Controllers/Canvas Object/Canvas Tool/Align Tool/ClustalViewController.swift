//
//  ClustalViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/16/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ClustalViewController: NSViewController {
    
    @objc dynamic var options: ClustalOmegaOptions? {
        didSet { showOrder() }
    }

    /// The Order pop-up is not bound to the options: it is set to show the order they have.
    private func showOrder() {
        guard isViewLoaded, let options = options else { return }
        func popUp(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton, button.action == #selector(selectOrder(_:)) { return button }
            for subview in view.subviews { if let found = popUp(in: subview) { return found } }
            return nil
        }
        popUp(in: view)?.selectItem(at: options.order == .aligned ? 0 : 1)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        showOrder()
    }

    @IBAction func selectOrder(_ sender: NSPopUpButton) {
        if sender.indexOfSelectedItem == 0 {
            self.options?.order = ClustalOmegaOptions.Order.aligned
        } else if  sender.indexOfSelectedItem == 1 {
            self.options?.order = ClustalOmegaOptions.Order.input
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
}

// MARK: - The form of a method's options

/// One option, as the form shows it.
struct OptionField {
    enum Kind {
        /// One of a list: the value is its place in the list.
        case choice([String])
        /// A whole number between two bounds.
        case whole(Int, Int)
        /// A number between two bounds.
        case number(Double, Double)
        /// Yes or no.
        case toggle
        /// Text.
        case text
    }
    let key: String
    let label: String
    let kind: Kind
    let help: String
}

/// The tab of a method: a form with a control for each of its options, made here and not in
/// the storyboard. It shows and changes the options it is given, which are a copy of the tool's.
class OptionsFormViewController: NSViewController {

    let method: Align.Method
    let fields: [OptionField]
    let note: String

    var options: AlignmentOptionSet? {
        didSet { show() }
    }

    private var controls: [NSControl] = []
    /// The button that copies the citation of the program.
    private(set) var copyButton: CopyButton?

    init(method: Align.Method) {
        self.method = method
        let form = AlignOptionForms.form(of: method)
        fields = form.fields
        note = RunAlignment.canRun(method) ? form.note
            : "\(Align.title(of: method)) cannot be run on this computer: the program in the application is for a Mac with Apple silicon."
        super.init(nibName: nil, bundle: nil)
        title = Align.title(of: method)
    }

    required init?(coder: NSCoder) {
        fatalError("the form is made in code")
    }

    override func loadView() {
        var rows: [[NSView]] = []
        for field in fields {
            let control: NSControl
            switch field.kind {
            case .choice(let titles):
                let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
                popUp.addItems(withTitles: titles)
                control = popUp
            case .whole(let least, let most):
                let text = NSTextField(string: "")
                let formatter = NumberFormatter()
                formatter.allowsFloats = false
                formatter.minimum = NSNumber(value: least)
                formatter.maximum = NSNumber(value: most)
                text.formatter = formatter
                text.widthAnchor.constraint(equalToConstant: 70).isActive = true
                control = text
            case .number(let least, let most):
                let text = NSTextField(string: "")
                let formatter = NumberFormatter()
                formatter.numberStyle = .decimal
                formatter.usesGroupingSeparator = false
                formatter.maximumFractionDigits = 4
                formatter.minimum = NSNumber(value: least)
                formatter.maximum = NSNumber(value: most)
                text.formatter = formatter
                text.widthAnchor.constraint(equalToConstant: 70).isActive = true
                control = text
            case .toggle:
                control = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            case .text:
                let text = NSTextField(string: "")
                text.placeholderString = "as on the command line"
                text.widthAnchor.constraint(equalToConstant: 230).isActive = true
                control = text
            }
            control.controlSize = .small
            control.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            control.target = self
            control.action = #selector(changed(_:))
            control.toolTip = field.help
            control.isEnabled = RunAlignment.canRun(method)
            control.setAccessibilityLabel(field.label)
            controls.append(control)
            let label = NSTextField(labelWithString: field.label)
            label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            label.toolTip = field.help
            rows.append([label, control])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.rowAlignment = .firstBaseline
        let noteLabel = NSTextField(wrappingLabelWithString: note)
        noteLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        noteLabel.textColor = NSColor.labelColor
        noteLabel.preferredMaxLayoutWidth = 420
        var parts: [NSView] = [grid, noteLabel]
        // the paper of the program, with the button that copies the citation
        if let citation = Citation.of(method) {
            let cite = Citation.accessory([citation], introduction: "If you publish an alignment made by \(Align.title(of: method)), cite:", width: 420)
            cite.widthAnchor.constraint(equalToConstant: cite.frame.width).isActive = true
            cite.heightAnchor.constraint(equalToConstant: cite.frame.height).isActive = true
            copyButton = Citation.copyButtons(in: cite).first
            parts.append(cite)
        }
        let stack = NSStackView(views: parts)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 320))
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
        ])
        self.view = view
        show()
    }

    /// The height the form needs to show every option.
    var neededHeight: CGFloat {
        return view.fittingSize.height
    }

    /// Show what the options hold.
    private func show() {
        guard isViewLoaded, let options = options else { return }
        for (field, control) in zip(fields, controls) {
            let value = options.optionValue(field.key)
            switch field.kind {
            case .choice(let titles):
                (control as? NSPopUpButton)?.selectItem(at: min(max(value as? Int ?? 0, 0), titles.count - 1))
            case .whole: control.integerValue = value as? Int ?? 0
            case .number: control.doubleValue = value as? Double ?? 0
            case .toggle: (control as? NSButton)?.state = (value as? Bool ?? false) ? .on : .off
            case .text: control.stringValue = value as? String ?? ""
            }
        }
    }

    /// Give the options what the controls show. (Also called before the window gives the
    /// options to the tool: a number that is being typed is taken.)
    @objc func changed(_ sender: Any?) {
        guard isViewLoaded, let options = options else { return }
        for (field, control) in zip(fields, controls) {
            switch field.kind {
            case .choice: options.setOptionValue((control as? NSPopUpButton)?.indexOfSelectedItem ?? 0, for: field.key)
            case .whole(let least, let most): options.setOptionValue(min(max(control.integerValue, least), most), for: field.key)
            case .number(let least, let most): options.setOptionValue(min(max(control.doubleValue, least), most), for: field.key)
            case .toggle: options.setOptionValue((control as? NSButton)?.state == .on, for: field.key)
            case .text: options.setOptionValue(control.stringValue, for: field.key)
            }
        }
    }

    /// The control of an option.
    func control(of key: String) -> NSControl? {
        _ = view
        return fields.firstIndex { $0.key == key }.map { controls[$0] }
    }
}

/// The options each method shows, and the note beneath them.
enum AlignOptionForms {

    static let orders = ["Input", "Aligned"]
    static let other = OptionField(key: "extraArguments", label: "Other Arguments", kind: .text,
                                   help: "Arguments given to the program after those of the options above, as they are typed on a command line.")

    static func form(of method: Align.Method) -> (fields: [OptionField], note: String) {
        switch method {
        case .mafft:
            return ([
                OptionField(key: "strategy", label: "Strategy", kind: .choice(MafftOptions.Strategy.allCases.map { $0.title }),
                            help: "How MAFFT aligns, from the fastest to the most exact."),
                OptionField(key: "sequenceType", label: "Sequence Type", kind: .choice(MafftOptions.sequenceTypes),
                            help: "Auto lets MAFFT tell nucleotides from amino acids."),
                OptionField(key: "order", label: "Order", kind: .choice(orders), help: "The order of the sequences in the alignment: as they were given, or as they were aligned."),
                OptionField(key: "maxIterations", label: "MAX Refinement Cycles", kind: .whole(0, 1000),
                            help: "0 leaves it to the strategy: none for FFT-NS-2, 2 for FFT-NS-i, up to 1000 for the others."),
                OptionField(key: "gapOpening", label: "Gap Opening Penalty", kind: .number(0, 100), help: "MAFFT's own is 1.53."),
                OptionField(key: "gapExtension", label: "Gap Extension Penalty", kind: .number(0, 100), help: "The offset, which works like a gap extension penalty. MAFFT's own is 0."),
                OptionField(key: "proteinMatrix", label: "Protein Matrix", kind: .choice(MafftOptions.proteinMatrices.map { $0.title }),
                            help: "The scoring matrix for amino acids."),
                OptionField(key: "nucleotideMatrix", label: "Nucleotide Matrix", kind: .choice(MafftOptions.nucleotideMatrices.map { $0.title }),
                            help: "The scoring matrix for nucleotides: a lower PAM suits sequences that are much alike."),
                OptionField(key: "adjustsDirection", label: "Adjust Direction", kind: .toggle,
                            help: "Turn round nucleotide sequences that run the other way (reverse complement) before aligning them."),
                OptionField(key: "leavesGappyRegions", label: "Leave Gappy Regions", kind: .toggle,
                            help: "Score gaps as versions before 7.110 did, which put fewer gaps into regions rich in gaps."),
                OptionField(key: "threads", label: "Threads", kind: .whole(0, 64), help: "0 uses as many as there are processors."),
                other], "Hold the pointer over an option to read what it does.")
        case .muscle:
            return ([
                OptionField(key: "order", label: "Order", kind: .choice(orders), help: "The order of the sequences in the alignment: as they were given, or as MUSCLE's tree has them."),
                OptionField(key: "sequenceType", label: "Sequence Type", kind: .choice(MuscleOptions.sequenceTypes.map { $0.title }), help: "Auto lets MUSCLE tell."),
                OptionField(key: "maxIterations", label: "MAX Iterations", kind: .whole(0, 1000), help: "0 leaves it to MUSCLE: as many as it needs, up to 16. 2 is fast."),
                OptionField(key: "findsDiagonals", label: "Find Diagonals First", kind: .toggle, help: "Faster for sequences that are much alike."),
                OptionField(key: "clustering", label: "Guide Tree", kind: .choice(MuscleOptions.clusterings.map { $0.title }), help: "How the guide tree is built from the distances."),
                OptionField(key: "gapOpening", label: "Gap Opening Penalty", kind: .number(0, 10000), help: "0 leaves it to MUSCLE, which chooses it from the kind of sequences."),
                OptionField(key: "gapExtension", label: "Gap Extension Penalty", kind: .number(0, 10000), help: "0 leaves it to MUSCLE."),
                OptionField(key: "maxHours", label: "MAX Hours", kind: .number(0, 1000), help: "MUSCLE stops refining after this long and writes the alignment it has. 0 sets no limit."),
                other], "Hold the pointer over an option to read what it does.")
        case .tcoffee:
            return ([
                OptionField(key: "order", label: "Order", kind: .choice(orders), help: "The order of the sequences in the alignment."),
                OptionField(key: "sequenceType", label: "Sequence Type", kind: .choice(TCoffeeOptions.sequenceTypes), help: "Auto lets T-Coffee tell."),
                OptionField(key: "method", label: "Pairwise Method", kind: .choice(TCoffeeOptions.methods.map { $0.title }),
                            help: "How the pairs of sequences are aligned, from which the alignment of them all is put together."),
                OptionField(key: "tree", label: "Guide Tree", kind: .choice(TCoffeeOptions.trees), help: "How the guide tree is built."),
                OptionField(key: "gapOpening", label: "Gap Opening Penalty", kind: .number(0, 10000), help: "0 is T-Coffee's own: its scores already count against gaps."),
                OptionField(key: "gapExtension", label: "Gap Extension Penalty", kind: .number(0, 10000), help: "0 is T-Coffee's own."),
                OptionField(key: "cores", label: "Processors", kind: .whole(0, 64), help: "0 uses all there are."),
                other], "T-Coffee is slow: it compares every pair of sequences before it aligns them. Thirty sequences of 1,200 bases take about five minutes. Stop ends it.")
        case .dialign:
            return ([
                OptionField(key: "sensitivity", label: "Sensitivity", kind: .choice(DialignOptions.sensitivities),
                            help: "With reduced sensitivity, fewer short stretches that may be alike by chance are aligned."),
                OptionField(key: "isFast", label: "Fast Mode", kind: .toggle, help: "Much faster and less sensitive. It sets the sensitivity itself."),
                OptionField(key: "usesOverlapWeights", label: "Overlap Weights", kind: .toggle, help: "Slower, and better for few sequences."),
                OptionField(key: "proteinMatrix", label: "Protein Matrix", kind: .choice(DialignOptions.proteinMatrices.map { $0.title }), help: "The scoring matrix for amino acids."),
                OptionField(key: "thresholdWeight", label: "Threshold Weight", kind: .number(0, 1000), help: "Stretches that weigh less than this are not considered. 0 considers all."),
                other], "DIALIGN aligns the stretches the sequences share and leaves the rest unaligned, which suits sequences that are alike only in places. The sequences are written in the order they were given in. Thirty sequences of 1,200 bases take about a minute.")
        case .probcons:
            return ([
                OptionField(key: "order", label: "Order", kind: .choice(orders), help: "The order of the sequences in the alignment."),
                OptionField(key: "consistency", label: "Consistency Passes", kind: .whole(0, 5), help: "Passes of the consistency transformation. PROBCONS's own is 2."),
                OptionField(key: "refinement", label: "Refinement Passes", kind: .whole(0, 1000), help: "Passes of iterative refinement. PROBCONS's own is 100."),
                OptionField(key: "preTraining", label: "Pre-training Rounds", kind: .whole(0, 20), help: "Rounds of training of the parameters on the sequences themselves. PROBCONS's own is 0."),
                other], "PROBCONS aligns protein sequences only.")
        default:
            return ([
                OptionField(key: "sequenceType", label: "Sequence Type", kind: .choice(ClustalOmegaOptions.sequenceTypes.map { $0.title }), help: "Auto lets Clustal tell."),
                OptionField(key: "order", label: "Order", kind: .choice(["Aligned", "Input"]), help: "The order of the sequences in the alignment: as Clustal's guide tree has them, or as they were given."),
                OptionField(key: "dealign", label: "De-align Input Sequences", kind: .toggle, help: "Take the gaps out of sequences that come with gaps before aligning them."),
                OptionField(key: "mbedClusteringGuideTree", label: "mBed Clustering for the Guide Tree", kind: .toggle,
                            help: "Fast clustering, which Clustal uses unless this is off; then it compares every pair of sequences, which is slow for many."),
                OptionField(key: "mbedClusteringIteration", label: "mBed Clustering in Iterations", kind: .toggle, help: "The same, for the guide trees of iterations."),
                OptionField(key: "clusterSize", label: "mBed Cluster Size", kind: .whole(0, 100000), help: "The most sequences in a cluster of the guide tree. 0 leaves it to Clustal (100)."),
                OptionField(key: "numberCombinedIter", label: "Combined Iterations", kind: .whole(0, 5), help: "Rounds in which the guide tree and the profile are made again from the alignment. 0 makes none."),
                OptionField(key: "maxGuideTreeIter", label: "MAX Guide Tree Iterations", kind: .whole(0, 5), help: "The most of the iterations in which the guide tree is made again. 0 sets no limit of its own."),
                OptionField(key: "maxHMMIter", label: "MAX HMM Iterations", kind: .whole(0, 5), help: "The most of the iterations in which the profile is made again. 0 sets no limit of its own."),
                OptionField(key: "usesKimura", label: "Kimura Distance Correction", kind: .toggle, help: "Correct the distances of aligned sequences for multiple changes (in iterations)."),
                OptionField(key: "threads", label: "Threads", kind: .whole(0, 64), help: "0 leaves it to Clustal."),
                other], "Hold the pointer over an option to read what it does.")
        }
    }
}
