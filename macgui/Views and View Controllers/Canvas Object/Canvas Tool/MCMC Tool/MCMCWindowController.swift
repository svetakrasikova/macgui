//
//  MCMCWindowController.swift
//  macgui
//
//  The settings of an MCMC Tool, with the controls to run the analysis and a
//  view of the Rev script and of what RevBayes prints. Built in code.
//

import Cocoa

class MCMCWindowController: NSWindowController {

    let tool: MCMC

    private let generationsField = NSTextField()
    private let burninField = NSTextField()
    private let runsField = NSTextField()
    private let sampleEveryField = NSTextField()
    private let runButton = NSButton(title: "Run", target: nil, action: nil)
    private let scriptButton = NSButton(title: "Show Rev Script", target: nil, action: nil)
    private let progressIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let logView = NSTextView()
    private var observers: [NSKeyValueObservation] = []

    init(tool: MCMC) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 380)
        super.init(window: window)
        buildContent()
        showSettings()
        observeTool()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("MCMCWindowController is created in code")
    }

    // MARK: - Layout

    private func buildContent() {

        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        formatter.allowsFloats = false
        for field in [generationsField, burninField, runsField, sampleEveryField] {
            field.formatter = formatter
            field.alignment = .right
            field.target = self
            field.action = #selector(settingEdited(_:))
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        generationsField.toolTip = "The length of the chain."
        burninField.toolTip = "Generations run before sampling starts, during which the moves are tuned."
        runsField.toolTip = "The number of independent chains."
        sampleEveryField.toolTip = "A sample is written every this many generations."

        let grid = NSGridView(views: [
            [label("Generations:"), generationsField],
            [label("Burn-in generations:"), burninField],
            [label("Number of runs:"), runsField],
            [label("Sample every:"), sampleEveryField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing

        runButton.target = self
        runButton.action = #selector(runClicked(_:))
        runButton.keyEquivalent = "\r"
        scriptButton.target = self
        scriptButton.action = #selector(showScriptClicked(_:))
        let buttons = NSStackView(views: [scriptButton, runButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        logView.isEditable = false
        logView.isRichText = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.textContainerInset = NSSize(width: 6, height: 6)
        logView.autoresizingMask = [.width]
        logView.isVerticallyResizable = true
        logView.textContainer?.widthTracksTextView = true
        let scrollView = NSScrollView()
        scrollView.documentView = logView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let top = NSStackView(views: [grid, NSView(), buttons])
        top.orientation = .horizontal
        top.alignment = .bottom

        let stack = NSStackView(views: [top, progressIndicator, statusLabel, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [top, progressIndicator, statusLabel, scrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window?.contentView = content
    }

    // MARK: - Settings

    private func showSettings() {
        generationsField.integerValue = tool.generations
        burninField.integerValue = tool.burnin
        runsField.integerValue = tool.runs
        sampleEveryField.integerValue = tool.sampleEvery
    }

    /// Take the values in the fields; out-of-range values are corrected.
    func commitSettings() {
        window?.makeFirstResponder(nil)
        let generations = max(generationsField.integerValue, 1)
        let burnin = max(burninField.integerValue, 0)
        let runs = min(max(runsField.integerValue, 1), 16)
        let sampleEvery = min(max(sampleEveryField.integerValue, 1), generations)
        if tool.generations != generations { tool.generations = generations }
        if tool.burnin != burnin { tool.burnin = burnin }
        if tool.runs != runs { tool.runs = runs }
        if tool.sampleEvery != sampleEvery { tool.sampleEvery = sampleEvery }
        showSettings()
    }

    @objc private func settingEdited(_ sender: NSTextField) {
        commitSettings()
    }

    // MARK: - Actions

    @objc private func showScriptClicked(_ sender: NSButton) {
        commitSettings()
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RevBayesGUI-mcmc")
            let script = try tool.script(outputDirectory: directory)
            tool.log = script.text
            statusLabel.stringValue = "The Rev script of the analysis. Files are written to a new folder for each run."
        } catch {
            tool.log = "The script could not be written.\n\n\(error.localizedDescription)\n"
            statusLabel.stringValue = "The model is not complete."
        }
    }

    @objc private func runClicked(_ sender: NSButton) {
        commitSettings()
        statusLabel.stringValue = "Running…"
        tool.run { [weak self] succeeded in
            guard let self = self else { return }
            if succeeded {
                self.statusLabel.stringValue = "Done: \(self.tool.trees.count) trees sampled. Results are in \(self.tool.outputDirectory?.path ?? "")"
            } else {
                self.statusLabel.stringValue = "The analysis did not finish. See the message at the end of the log."
            }
        }
    }

    // MARK: - Following the run

    private func observeTool() {
        observers = [
            tool.observe(\MCMC.log, options: [.initial, .new]) { [weak self] tool, _ in
                guard let self = self else { return }
                self.logView.string = tool.log
                self.logView.scrollToEndOfDocument(nil)
            },
            tool.observe(\MCMC.progress, options: [.initial, .new]) { [weak self] tool, _ in
                self?.progressIndicator.doubleValue = tool.progress
            },
            tool.observe(\MCMC.isRunning, options: [.initial, .new]) { [weak self] tool, _ in
                guard let self = self else { return }
                self.runButton.isEnabled = !tool.isRunning
                self.scriptButton.isEnabled = !tool.isRunning
                for field in [self.generationsField, self.burninField, self.runsField, self.sampleEveryField] {
                    field.isEnabled = !tool.isRunning
                }
            },
        ]
    }
}
