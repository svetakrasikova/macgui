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
    private let tuningField = NSTextField()
    private let chainsField = NSTextField()
    private let heatStepField = NSTextField()
    private let swapEveryField = NSTextField()
    private let stopESSField = NSTextField()
    private let checkpointField = NSTextField()
    private let threadsField = NSTextField()
    /// The variables that are left out of the file of the parameters, with commas between them.
    let excludeField = NSTextField()
    private let resumeCheckbox = NSButton(checkboxWithTitle: "Continue the last run from its checkpoint", target: nil, action: nil)
    private let ignoreDataCheckbox = NSButton(checkboxWithTitle: "Sample the priors alone (leave the data out)", target: nil, action: nil)
    private let stopPSRFField = NSTextField()
    private let stopMinutesField = NSTextField()
    private let checkEveryField = NSTextField()
    private var stopFields: [NSTextField] { return [stopESSField, stopPSRFField, stopMinutesField, checkEveryField] }
    // the marginal likelihood
    private let marginalCheckbox = NSButton(checkboxWithTitle: "Estimate the marginal likelihood", target: nil, action: nil)
    private let marginalOnlyCheckbox = NSButton(checkboxWithTitle: "Do this in place of sampling the chain", target: nil, action: nil)
    private let stonesField = NSTextField()
    private let stoneGenerationsField = NSTextField()
    private let stoneBurninField = NSTextField()
    private let stoneSampleField = NSTextField()
    private let marginalResultLabel = NSTextField(labelWithString: "")
    /// Said while the chain is not sampled: which settings are then not used.
    private let chainNote = NSTextField(wrappingLabelWithString: MCMCWindowController.chainNoteText)
    private let monitorsNote = NSTextField(wrappingLabelWithString: "The chain is not sampled (see Model Testing), so the monitors are not used.")
    static let chainNoteText = "The chain is not sampled, so its settings are not used: the generations, the burn-in, the runs and chains, the rules to stop by, the monitors, and the simulation of data from the posterior."
    // data simulated from the posterior
    private let simulateCheckbox = NSButton(checkboxWithTitle: "Simulate data from the posterior", target: nil, action: nil)
    private let thinningField = NSTextField()
    private let simulatedLabel = NSTextField(labelWithString: "")
    private let testsView = NSTextView()
    private let testsScrollView = NSScrollView()
    private let movesTable = NSTableView()
    private let observedLabel = NSTextField(wrappingLabelWithString: "")
    private let monitorsTable = NSTableView()
    private var sampledVariables: [SampledVariable] = []
    private let scriptButton = NSButton(title: "Show Rev Script", target: nil, action: nil)
    private let revealFolderButton = NSButton(title: "Show in Finder", target: nil, action: nil)
    private let folderLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    let logView = NSTextView()
    private var observers: [NSKeyValueObservation] = []

    override func showWindow(_ sender: Any?) {
        reloadMoves()
        super.showWindow(sender)
    }

    init(tool: MCMC) {
        self.tool = tool
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tool.descriptiveName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 380)
        super.init(window: window)
        buildContent()
        showSettings()
        reloadMoves()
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
        checkpointField.placeholderString = "never"
        checkpointField.toolTip = "Every how many generations the state of the chain is written to a file among the files of the run. A run that was stopped, or was cut short when the application quit, can then be taken up again from where its state was last written. Leave it empty to write none."
        threadsField.toolTip = MCMC.coreHasThreads
            ? "The number of threads RevBayes calculates on at the same time, from 1 to \(MCMC.mostThreads), the number of processors of this computer (RevBayes' option numThreads). Only the calculations of RevBayes that are written for several threads are faster with more: those of the TKF91 model (dnPhyloTKF91) and of the Poisson Indel Process (dnPhyloPIP). The results do not depend on the number."
            : "The version of RevBayes this program was built with calculates on one thread."
        resumeCheckbox.target = self
        resumeCheckbox.action = #selector(resumeClicked(_:))
        resumeCheckbox.toolTip = "The next time the analysis is run, the chain goes on from where its state was last written, adding to what the last run sampled, and without a new burn-in. It can be chosen when the last run wrote its state and has generations left to run."
        for field in [generationsField, burninField, runsField, chainsField, swapEveryField, checkpointField, threadsField] {
            field.formatter = formatter
            field.alignment = .right
            field.target = self
            field.action = #selector(settingEdited(_:))
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        tuningField.delegate = self
        let heatFormatter = NumberFormatter()
        heatFormatter.numberStyle = .decimal
        heatFormatter.minimum = 0
        heatFormatter.maximumFractionDigits = 4
        // (no separator of thousands: the field is read back from its text, and "1,000" would be read as 1)
        heatFormatter.usesGroupingSeparator = false
        heatStepField.formatter = heatFormatter
        heatStepField.alignment = .right
        heatStepField.target = self
        heatStepField.action = #selector(settingEdited(_:))
        heatStepField.delegate = self
        heatStepField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        // rules to stop by: an empty field is a rule that is not asked for
        for field in [stopESSField, stopPSRFField, stopMinutesField] {
            let amount = NumberFormatter()
            amount.numberStyle = .decimal
            amount.minimum = 0
            amount.maximumFractionDigits = 4
            amount.usesGroupingSeparator = false
            field.formatter = amount
            field.placeholderString = "not asked for"
        }
        checkEveryField.formatter = formatter
        for field in stopFields {
            field.alignment = .right
            field.target = self
            field.action = #selector(settingEdited(_:))
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        stopESSField.toolTip = "Stop the chain before its last generation once the smallest effective sample size among the parameters reaches this (RevBayes' srMinESS). Leave it empty to run every generation. With several rules about convergence, the chain stops when all of them are met."
        stopPSRFField.toolTip = "Stop the chain once the potential scale reduction factor of every parameter, between the runs, has fallen to this: 1.01, say (RevBayes' srGelmanRubin). It takes two runs or more. Leave it empty for no such rule."
        stopMinutesField.toolTip = "Stop the chain after this many minutes of sampling, whether or not it has converged (RevBayes' srMaxTime). Leave it empty for no limit."
        checkEveryField.toolTip = "Every how many generations RevBayes looks whether the chain has converged, which means reading all it has sampled so far. It is rounded up to a whole number of samples."
        chainsField.toolTip = "The chains in each run. With more than one, the run is Metropolis-coupled (mcmcmc): the first chain samples the posterior and is the one recorded; the others sample a flattened (heated) copy of it and swap places with it now and then, which helps it across valleys. Each chain is as much work as a run. From 1 to \(MCMC.mostChains)."
        heatStepField.toolTip = "How much hotter each chain is than the one before it (deltaHeat): chain i has heat 1 / (1 + step \u{00D7} (i \u{2212} 1)). Used with more than one chain in a run."
        swapEveryField.toolTip = "Every how many generations two chains are asked to swap places. Used with more than one chain in a run."
        generationsField.toolTip = "The length of the chain."
        burninField.toolTip = "Generations run before sampling starts, during which the moves are tuned."
        runsField.toolTip = "The number of independent runs of the chain, from 1 to \(MCMC.mostRuns)."
        tuningField.formatter = formatter
        tuningField.alignment = .right
        tuningField.target = self
        tuningField.action = #selector(settingEdited(_:))
        tuningField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        tuningField.toolTip = "How often, in generations of burn-in, the moves are tuned. Leave it empty to tune them ten times in the burn-in. What is tuned in burn-in is held fixed while the chain is sampled."

        // The settings in groups, each under its heading: the chain itself on the left; on the right
        // what only some analyses use (several chains in a run, and stopping early).
        func group(_ title: String, _ rows: [[NSView]], labelWidth: CGFloat? = nil, below: NSView? = nil) -> NSView {
            let heading = NSTextField(labelWithString: title)
            heading.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
            heading.textColor = .labelColor
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 8
            grid.columnSpacing = 8
            grid.column(at: 0).xPlacement = .trailing
            // (groups one above the other have their fields in one line)
            if let width = labelWidth { grid.column(at: 0).width = width }
            let stack = NSStackView(views: [heading, grid] + (below.map { [$0] } ?? []))
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
            // (as tall as what is in it, and no taller: a shorter group beside a longer one is not pulled apart)
            stack.setHuggingPriority(.required, for: .vertical)
            return stack
        }
        ignoreDataCheckbox.target = self
        ignoreDataCheckbox.action = #selector(ignoreDataClicked(_:))
        ignoreDataCheckbox.toolTip = "Run the chain with what the model is observed to be left out of the reckoning (RevBayes' mymodel.ignoreAllData()), so that it samples the priors by themselves. What comes out is then not the posterior: use it to see what the priors say before the data are taken in."
        let chainGroup = group("The chain", [
            [label("Generations:"), generationsField],
            [label("Burn-in generations:"), burninField],
            [label("Tune the moves every:"), tuningField],
            [label("Number of runs:"), runsField],
            [label("Write a checkpoint every:"), checkpointField],
            [label("Threads:"), threadsField],
        ], below: { () -> NSView in
            let boxes = NSStackView(views: [ignoreDataCheckbox, resumeCheckbox])
            boxes.orientation = .vertical
            boxes.alignment = .leading
            boxes.spacing = 6
            return boxes
        }())
        let heatedGroup = group("Heated chains (Metropolis coupling)", [
            [label("Chains in each run:"), chainsField],
            [label("Heat step between chains:"), heatStepField],
            [label("Swap chains every:"), swapEveryField],
        ], labelWidth: 200)
        let stopGroup = group("Stop before the last generation when", [
            [label("the smallest ESS reaches:"), stopESSField],
            [label("the PSRF between runs falls to:"), stopPSRFField],
            [label("this many minutes have passed:"), stopMinutesField],
            [label("Look every (generations):"), checkEveryField],
        ], labelWidth: 200)
        let extras = NSStackView(views: [heatedGroup, stopGroup])
        extras.orientation = .vertical
        extras.alignment = .leading
        extras.spacing = 16
        // (the shorter side keeps its things together at the top: what is left over is below them)
        let slack = NSView()
        slack.setContentHuggingPriority(.defaultLow, for: .vertical)
        let basics = NSStackView(views: [chainGroup, slack])
        basics.orientation = .vertical
        basics.alignment = .leading
        basics.spacing = 0
        let grid = NSStackView(views: [basics, extras])
        grid.orientation = .horizontal
        grid.alignment = .top
        grid.spacing = 28

        scriptButton.target = self
        scriptButton.action = #selector(showScriptClicked(_:))
        let buttons = NSStackView(views: [scriptButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        statusLabel.textColor = .labelColor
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

        // where the files of a run are kept
        let chooseFolder = NSButton(title: "Choose\u{2026}", target: self, action: #selector(chooseFolderClicked(_:)))
        let clearFolder = NSButton(title: "Use a Temporary Folder", target: self, action: #selector(clearFolderClicked(_:)))
        let revealFolder = revealFolderButton
        revealFolder.target = self
        revealFolder.action = #selector(revealFolderClicked(_:))
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let folderRow = NSStackView(views: [NSTextField(labelWithString: "Files of a run are kept in:"), folderLabel, NSView(), chooseFolder, clearFolder, revealFolder])
        folderRow.orientation = .horizontal
        folderRow.spacing = 8

        let stack = NSStackView(views: [top, folderRow, progressIndicator, statusLabel, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [top, folderRow, progressIndicator, statusLabel, scrollView] as [NSView] {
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

        let tabView = NSTabView()
        tabView.delegate = self
        for (title, view) in [("Settings", content), ("Moves", buildMovesTab()), ("Monitors", buildMonitorsTab()), ("Model Testing", buildMarginalTab())] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = view
            tabView.addTabViewItem(item)
        }
        window?.contentView = tabView
        // (the window is given its help button here, as it is made: it is a window that has one however it is first shown)
        if let window = window { HelpButton.giveButton(to: window) }
    }

    // MARK: - Marginal likelihood tab

    private func buildMarginalTab() -> NSView {
        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        formatter.allowsFloats = false
        for field in [stonesField, stoneGenerationsField, stoneBurninField, stoneSampleField] {
            field.formatter = formatter
            field.alignment = .right
            field.target = self
            field.action = #selector(marginalEdited(_:))
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        for box in [marginalCheckbox, marginalOnlyCheckbox] {
            box.target = self
            box.action = #selector(marginalEdited(_:))
        }
        stonesField.toolTip = "The number of chains between the posterior and the prior (RevBayes' cats)."
        stoneGenerationsField.toolTip = "The length of the chain on each stone."
        stoneBurninField.toolTip = "Generations run before the first stone, during which the moves are tuned."
        stoneSampleField.toolTip = "How often the likelihood is recorded on each stone, in generations."
        let about = NSTextField(wrappingLabelWithString: "The marginal likelihood of the model, for comparing models by their Bayes factors, is estimated by a power posterior analysis: a series of chains (stones) from the posterior to the prior. It is run after the chain has been sampled, with the moves of the Moves tab, and is summed up by stepping-stone sampling and by path sampling. It takes as long as the number of stones times their length, and cannot be stopped part of the way.")
        about.textColor = .labelColor
        let grid = NSGridView(views: [
            [label("Stones:"), stonesField],
            [label("Generations on each stone:"), stoneGenerationsField],
            [label("Burn-in generations:"), stoneBurninField],
            [label("Record the likelihood every:"), stoneSampleField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        marginalResultLabel.isSelectable = true
        // data simulated from the posterior
        let aboutSimulation = NSTextField(wrappingLabelWithString: "Posterior predictive simulation, for judging how well the model fits: once the chain has been sampled, the observed variables of the model are drawn anew for samples of the chain, and each draw is written as a data set into the folder \(MCMC.simulationFolderName) of the files of the run. Choose a folder for the files of a run in the Settings tab to keep them.")
        aboutSimulation.textColor = .labelColor
        simulateCheckbox.target = self
        simulateCheckbox.action = #selector(marginalEdited(_:))
        thinningField.formatter = formatter
        thinningField.alignment = .right
        thinningField.target = self
        thinningField.action = #selector(marginalEdited(_:))
        thinningField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        thinningField.toolTip = "A data set is simulated from every sample of the chain with this number between them (RevBayes' thinning)."
        let simulationGrid = NSGridView(views: [[label("Use one sample of the chain in every:"), thinningField]])
        simulationGrid.columnSpacing = 8
        let line = NSBox()
        line.boxType = .separator
        // how the observed data compare with the simulated data
        testsView.isEditable = false
        testsView.isRichText = false
        testsView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        testsView.textContainerInset = NSSize(width: 6, height: 6)
        testsView.autoresizingMask = [.width]
        testsView.isVerticallyResizable = true
        testsView.textContainer?.widthTracksTextView = true
        testsScrollView.documentView = testsView
        testsScrollView.hasVerticalScroller = true
        testsScrollView.borderType = .bezelBorder
        testsScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        testsScrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        let stack = NSStackView(views: [about, marginalCheckbox, marginalOnlyCheckbox, chainNote, grid, marginalResultLabel, line, aboutSimulation, simulateCheckbox, simulationGrid, simulatedLabel, testsScrollView])
        for view in [line, aboutSimulation, testsScrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        about.translatesAutoresizingMaskIntoConstraints = false
        about.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return content
    }

    /// The tests of the model as a table to read: for each statistic, the observed value, the
    /// middle of the simulated values, the two one-tailed p-values, the two-tailed one and the effect size.
    static func text(of tests: [MCMC.PredictiveTest]) -> String {
        guard !tests.isEmpty else { return "" }
        func number(_ value: Double) -> String {
            if value.isInfinite { return "inf" }
            return abs(value) >= 1000 || value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.4f", value)
        }
        let width = (tests.map { $0.statistic.count }.max() ?? 10) + 2
        func row(_ cells: [String]) -> String {
            return cells[0].padding(toLength: width, withPad: " ", startingAt: 0) + cells.dropFirst().map { String(repeating: " ", count: max(12 - $0.count, 1)) + $0 }.joined()
        }
        var lines = [row(["Statistic", "Observed", "Sim. median", "Lower p", "Upper p", "Two-tailed", "Effect size"])]
        for test in tests {
            lines.append(row([test.statistic, number(test.observed), number(test.simulatedMedian), number(test.lower), number(test.upper), number(test.twoTailed), number(test.effectSize)])
                         + (test.twoTailed < 0.05 ? "  *" : ""))
        }
        return lines.joined(separator: "\n") + "\n\n* the observed value is unusual among the simulated ones (two-tailed p below 0.05)\n"
    }

    private func showMarginal() {
        let setting = tool.marginal
        marginalCheckbox.state = setting.isEnabled ? .on : .off
        marginalOnlyCheckbox.state = setting.insteadOfChain ? .on : .off
        stonesField.integerValue = setting.stones
        stoneGenerationsField.integerValue = setting.generations
        stoneBurninField.integerValue = setting.burnin
        stoneSampleField.integerValue = setting.sampleEvery
        for control in [marginalOnlyCheckbox, stonesField, stoneGenerationsField, stoneBurninField, stoneSampleField] as [NSControl] {
            control.isEnabled = setting.isEnabled && !tool.isRunning
        }
        marginalCheckbox.isEnabled = !tool.isRunning
        simulateCheckbox.state = tool.simulatesFromPosterior ? .on : .off
        thinningField.integerValue = tool.simulationThinning
        showWhichSettingsApply()
        simulatedLabel.stringValue = tool.simulatedDataSetCount > 0 ? "The last run simulated \(tool.simulatedDataSetCount) data sets." : ""
        testsView.string = MCMCWindowController.text(of: tool.predictiveTests)
        testsScrollView.isHidden = tool.predictiveTests.isEmpty
        marginalResultLabel.stringValue = tool.marginalLikelihoodText.map { "Last estimate of the marginal likelihood (log): \($0)" } ?? "No estimate yet."
    }

    /// The fields of the chain, which are of no use while the chain is not sampled.
    var chainControls: [NSControl] {
        return [generationsField, burninField, runsField, tuningField, chainsField, heatStepField, swapEveryField,
                stopESSField, stopPSRFField, stopMinutesField, checkEveryField, checkpointField, simulateCheckbox, thinningField, monitorsTable]
    }

    /// Enable the settings that are used. With the marginal likelihood estimated in place of
    /// sampling the chain, the chain is not run: its settings, the monitors and the simulation
    /// from the posterior cannot be changed, and a note says why.
    func showWhichSettingsApply() {
        let free = !tool.isRunning, sampled = tool.samplesChain
        for field in [generationsField, burninField, runsField, tuningField, chainsField, stopESSField, stopPSRFField, stopMinutesField, checkpointField] {
            field.isEnabled = free && sampled
        }
        threadsField.isEnabled = free && MCMC.coreHasThreads
        excludeField.isEnabled = free && sampled
        heatStepField.isEnabled = free && sampled && tool.isCoupled
        swapEveryField.isEnabled = free && sampled && tool.isCoupled
        checkEveryField.isEnabled = free && sampled && tool.hasConvergenceRules
        simulateCheckbox.isEnabled = free && sampled
        thinningField.isEnabled = free && sampled && tool.simulatesFromPosterior
        monitorsTable.isEnabled = sampled
        chainNote.isHidden = sampled
        monitorsNote.isHidden = sampled
    }

    /// Take the settings of the marginal likelihood from the tab; out-of-range values are corrected.
    func commitMarginal() {
        let setting = MarginalLikelihoodSetting()
        setting.isEnabled = marginalCheckbox.state == .on
        setting.insteadOfChain = marginalOnlyCheckbox.state == .on
        setting.stones = min(max(stonesField.integerValue, 2), 1000)
        setting.generations = max(stoneGenerationsField.integerValue, 1)
        setting.burnin = max(stoneBurninField.integerValue, 0)
        setting.sampleEvery = max(stoneSampleField.integerValue, 1)
        setting.alpha = tool.marginal.alpha
        tool.marginal = setting
        let simulates = simulateCheckbox.state == .on, thinning = max(thinningField.integerValue, 1)
        if tool.simulatesFromPosterior != simulates { tool.simulatesFromPosterior = simulates }
        if tool.simulationThinning != thinning { tool.simulationThinning = thinning }
        showMarginal()
    }

    @objc private func marginalEdited(_ sender: Any?) {
        commitMarginal()
    }

    // MARK: - Moves tab

    /// Options as they are written into the script: no weight (that has its
    /// own column), and no commas left over at the ends.
    static func tidyOptions(_ text: String) -> String {
        let parts = text.split(separator: ",", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix("weight=") }
        return parts.joined(separator: ", ")
    }

    private enum Column: String {
        case enabled, variable, move, weight, options, monitor, every
    }

    private func column(_ id: Column, _ title: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id.rawValue))
        column.title = title
        column.width = width
        return column
    }

    private func scrollView(around table: NSTableView) -> NSScrollView {
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        return scrollView
    }

    private func tab(_ views: [NSView], stretching stretched: NSView) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stretched.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        stretched.setContentHuggingPriority(.defaultLow, for: .vertical)
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private func buildMovesTab() -> NSView {
        movesTable.addTableColumn(column(.enabled, "Use", width: 34))
        movesTable.addTableColumn(column(.variable, "Variable", width: 130))
        movesTable.addTableColumn(column(.move, "Move", width: 230))
        movesTable.addTableColumn(column(.weight, "Weight", width: 70))
        movesTable.addTableColumn(column(.options, "Options", width: 220))
        let scrollView = self.scrollView(around: movesTable)

        let explanation = NSTextField(wrappingLabelWithString: "Each random variable of the model is updated by the moves listed for it. The weight is how often a move is tried in each generation, relative to the others. A variable on a plate has one row for all its elements. Options are any other arguments a move is given, written as in Rev: tune=TRUE, lambda=0.5.")
        explanation.textColor = .labelColor
        explanation.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        let add = NSButton(title: "Add Move", target: self, action: #selector(addMoveClicked(_:)))
        add.toolTip = "Add a move for any of the variables that are sampled."
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeMoveClicked(_:)))
        let reset = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetMovesClicked(_:)))
        let addJoint = NSButton(title: "Add Move on Several Variables\u{2026}", target: self, action: #selector(addJointMoveClicked(_:)))
        addJoint.toolTip = "A move that changes several variables together, such as mvUpDownScale."
        let buttons = NSStackView(views: [add, addJoint, remove, NSView(), reset])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false
        observedLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        observedLabel.textColor = .systemOrange
        observedLabel.isHidden = true
        let view = tab([explanation, scrollView, observedLabel, buttons], stretching: scrollView)
        observedLabel.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        buttons.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        explanation.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        return view
    }

    private func buildMonitorsTab() -> NSView {
        monitorsTable.addTableColumn(column(.enabled, "Use", width: 34))
        monitorsTable.addTableColumn(column(.monitor, "Records", width: 360))
        monitorsTable.addTableColumn(column(.every, "Every (generations)", width: 130))
        let scrollView = self.scrollView(around: monitorsTable)
        let explanation = NSTextField(wrappingLabelWithString: "What the analysis records while it runs. Parameters go to a Numbers tool and trees to a Tree Set tool, if one is connected to the matching outlet of the MCMC Tool.")
        explanation.textColor = .labelColor
        explanation.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let addMonitor = NSButton(title: "Add Monitor\u{2026}", target: self, action: #selector(addMonitorClicked(_:)))
        addMonitor.toolTip = "Add one of RevBayes' other monitors."
        let removeMonitor = NSButton(title: "Remove", target: self, action: #selector(removeMonitorClicked(_:)))
        removeMonitor.toolTip = "Remove the selected monitor. The first three can be switched off but not removed. The stochastic mappings are recorded for a Stochastic Mapping Tool: disconnect that tool to leave them out."
        let buttons = NSStackView(views: [addMonitor, removeMonitor, NSView()])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false
        // the variables that are left out of the file of the parameters
        excludeField.placeholderString = "none"
        excludeField.toolTip = "The variables of the model that the monitor for the parameters does not save, with commas between the names (the argument \"exclude\" of mnModel). Use this for a variable that is a vector of very many numbers, such as the exchange rates of a model with many states. You can save such a variable to a file of its own with Add Monitor and mnFile."
        excludeField.target = self
        excludeField.action = #selector(excludeEdited(_:))
        let excludeLabel = NSTextField(labelWithString: "Leave out of the parameters:")
        let excludeRow = NSStackView(views: [excludeLabel, excludeField])
        excludeRow.orientation = .horizontal
        excludeRow.translatesAutoresizingMaskIntoConstraints = false
        excludeLabel.setContentHuggingPriority(.required, for: .horizontal)
        monitorsNote.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        monitorsNote.isHidden = true
        let view = tab([explanation, monitorsNote, scrollView, excludeRow, buttons], stretching: scrollView)
        excludeRow.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        monitorsNote.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        explanation.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        buttons.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true
        return view
    }

    // MARK: - Moves on several variables, and other monitors

    private var editor: FormSheetController?

    @objc private func addJointMoveClicked(_ sender: Any?) {
        guard let window = self.window else { return }
        reloadMoves()
        let editor = JointMoveEditor(variables: sampledVariables)
        self.editor = editor
        editor.begin(on: window) { [weak self, weak editor] in
            guard let self = self, let setting = editor?.setting else {
                NSSound.beep()
                return false
            }
            self.tool.jointMoves = self.tool.jointMoves + [setting]
            self.movesTable.reloadData()
            return true
        }
    }

    @objc private func addMonitorClicked(_ sender: Any?) {
        guard let window = self.window else { return }
        let editor = CustomMonitorEditor(modelVariables: tool.modelVariables(), every: tool.monitor(.parameters).every)
        self.editor = editor
        editor.begin(on: window) { [weak self, weak editor] in
            guard let self = self, let setting = editor?.setting else { return false }
            guard setting.missingArguments.isEmpty else {
                let alert = NSAlert()
                alert.messageText = "\(setting.revName) needs a value for \(setting.missingArguments.joined(separator: ", "))."
                alert.runModal()
                return false
            }
            self.tool.customMonitors = self.tool.customMonitors + [setting]
            self.monitorsTable.reloadData()
            return true
        }
    }

    /// Take the variables that are left out of the file of the parameters as they are typed.
    @objc func excludeEdited(_ sender: Any?) {
        commitSettings()
    }

    @objc private func removeMonitorClicked(_ sender: Any?) {
        let index = monitorsTable.selectedRow - tool.monitors.count
        guard index >= 0, index < tool.customMonitors.count else {
            NSSound.beep()
            return
        }
        var monitors = tool.customMonitors
        monitors.remove(at: index)
        tool.customMonitors = monitors
        monitorsTable.reloadData()
    }

    /// Read the model again, in case it changed since the window was opened.
    func reloadMoves() {
        sampledVariables = tool.updateMoves()
        movesTable.reloadData()
        monitorsTable.reloadData()
        observedLabel.stringValue = observedVariablesNote
        observedLabel.isHidden = observedLabel.stringValue.isEmpty
    }

    /// Random variables that are observed are not sampled, and so have no
    /// moves. It is said here, because a variable that was clamped by mistake
    /// (a tree clamped to the tree it was meant to start from, say) is
    /// otherwise just missing from the table.
    var observedVariablesNote: String {
        guard let model = tool.model else { return "" }
        let observed = model.nodes.filter { $0.nodeType == .randomVariable && $0.observedValue != nil }
        guard !observed.isEmpty else { return "" }
        let parts = observed.map { node -> String in
            let name = node.parameterName ?? "?"
            let value = (node.observedValue as? TypeBundle)?.valueString ?? ""
            return value.isEmpty ? name : "\(name) (clamped to \(value))"
        }
        return "Not sampled, because observed: " + parts.joined(separator: ", ")
            + ". An observed variable keeps the value it is clamped to and has no moves. To sample one, open it in the Model Tool and turn off \"Clamp to\"."
    }

    private func variable(named name: String) -> SampledVariable? {
        return sampledVariables.first { $0.name == name }
    }

    /// The moves that can be chosen for a row: those RevBayes has for the
    /// variable's type, and the current one even if it is not among them.
    func moveChoices(for setting: MoveSetting) -> [String] {
        var choices: [String] = []
        if let variable = variable(named: setting.variable) {
            choices = RevBayesCatalog.shared.moveNames(forType: variable.type, dimension: variable.dimension)
        }
        if !choices.contains(setting.revName) {
            choices.insert(setting.revName, at: 0)
        }
        return choices
    }

    /// Add Move offers every variable that is sampled, so that a variable
    /// that has no move at all (none was known for it, or all were removed)
    /// can be given one. The variable of the selected row comes first.
    @objc private func addMoveClicked(_ sender: NSButton) {
        sampledVariables = tool.updateMoves()
        guard !sampledVariables.isEmpty else {
            NSSound.beep()
            return
        }
        let row = movesTable.selectedRow
        let selected = row >= 0 && row < tool.moves.count ? tool.moves[row].variable : nil
        if sampledVariables.count == 1 {
            addMove(forVariable: sampledVariables[0].name)
            return
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(for variable: SampledVariable) -> NSMenuItem {
            let count = tool.moves.filter { $0.variable == variable.name }.count
            let type = variable.type + String(repeating: "[]", count: variable.dimension)
            let moves = count == 0 ? "no moves yet" : (count == 1 ? "1 move" : "\(count) moves")
            let item = NSMenuItem(title: "\(variable.name)   (\(type), \(moves))", action: #selector(addMoveChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = variable.name
            item.isEnabled = !moveChoices(for: MoveSetting(variable: variable.name, revName: "", weight: 1.0)).filter({ !$0.isEmpty }).isEmpty
            return item
        }
        let heading = NSMenuItem(title: "Add a move for:", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        if let name = selected, let variable = variable(named: name) {
            menu.addItem(item(for: variable))
            menu.addItem(.separator())
        }
        for variable in sampledVariables where variable.name != selected {
            menu.addItem(item(for: variable))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func addMoveChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        addMove(forVariable: name)
    }

    /// Give a variable another move: the first RevBayes has for its type that it does not have yet.
    @discardableResult
    func addMove(forVariable variableName: String) -> MoveSetting? {
        if sampledVariables.isEmpty { sampledVariables = tool.updateMoves() }
        guard variable(named: variableName) != nil else { return nil }
        let template = MoveSetting(variable: variableName, revName: "", weight: 1.0)
        let used = Set(tool.moves.filter { $0.variable == variableName }.map { $0.revName })
        let choices = moveChoices(for: template).filter { !$0.isEmpty }
        guard let revName = choices.first(where: { !used.contains($0) }) ?? choices.first else {
            NSSound.beep()
            return nil
        }
        template.revName = revName
        var moves = tool.moves
        // after the variable's other moves; or, if it has none, where its moves belong in the order of the variables
        var insertAt = moves.count
        if let last = moves.lastIndex(where: { $0.variable == variableName }) {
            insertAt = last + 1
        } else if let position = sampledVariables.firstIndex(where: { $0.name == variableName }) {
            let later = Set(sampledVariables[(position + 1)...].map { $0.name })
            insertAt = moves.firstIndex { later.contains($0.variable) } ?? moves.count
        }
        moves.insert(template, at: insertAt)
        tool.moves = moves
        movesTable.reloadData()
        movesTable.selectRowIndexes(IndexSet(integer: insertAt), byExtendingSelection: false)
        movesTable.scrollRowToVisible(insertAt)
        return template
    }

    @objc private func removeMoveClicked(_ sender: NSButton) {
        let row = movesTable.selectedRow
        if row >= tool.moves.count, row - tool.moves.count < tool.jointMoves.count {
            var joint = tool.jointMoves
            joint.remove(at: row - tool.moves.count)
            tool.jointMoves = joint
            movesTable.reloadData()
            return
        }
        guard row >= 0, row < tool.moves.count else { return }
        var moves = tool.moves
        moves.remove(at: row)
        tool.moves = moves
        movesTable.reloadData()
    }

    @objc private func resetMovesClicked(_ sender: NSButton) {
        tool.resetMoves()
        reloadMoves()
    }

    /// The weight of a move that is typed in a cell: a number, 0 or more (0 leaves the move
    /// out). What is not a number leaves the weight as it was: a cell asked for its number
    /// would give 0 for it, and the move would be left out.
    static func weight(typed text: String, keeping weight: Double) -> Double {
        return TypedNumber.number(text).map { max($0, 0) } ?? weight
    }

    /// The generations between two samples of a monitor that are typed in a cell: a whole
    /// number, 1 or more. What is not one ("10,000", a word) leaves the number as it was.
    static func every(typed text: String, keeping every: Int) -> Int {
        return TypedNumber.whole(text).map { max($0, 1) } ?? every
    }

    @objc private func cellEdited(_ sender: NSControl) {
        guard let table = sender.enclosingTableView else { return }
        let row = table.row(for: sender)
        let column = table.column(for: sender)
        guard row >= 0, column >= 0, let id = Column(rawValue: table.tableColumns[column].identifier.rawValue) else { return }

        if table === movesTable, row >= tool.moves.count, row - tool.moves.count < tool.jointMoves.count {
            let setting = tool.jointMoves[row - tool.moves.count]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .weight: setting.weight = MCMCWindowController.weight(typed: sender.stringValue, keeping: setting.weight)
            default: break
            }
        } else if table === monitorsTable, isAlignmentsRow(row) {
            if id == .every, let every = tool.alignmentsEvery {
                let typed = MCMCWindowController.every(typed: sender.stringValue, keeping: every)
                for set in tool.alignmentSets { set.every = typed }
            }
        } else if table === monitorsTable, isMappingsRow(row) {
            if id == .every, let every = tool.historiesEvery {
                let typed = MCMCWindowController.every(typed: sender.stringValue, keeping: every)
                for set in tool.historySets { set.every = typed }
            }
        } else if table === monitorsTable, row >= tool.monitors.count, row - tool.monitors.count < tool.customMonitors.count {
            let setting = tool.customMonitors[row - tool.monitors.count]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .every: setting.every = MCMCWindowController.every(typed: sender.stringValue, keeping: setting.every)
            default: break
            }
        } else if table === movesTable, row < tool.moves.count {
            let setting = tool.moves[row]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .move:
                let chosen = (sender as? NSPopUpButton)?.titleOfSelectedItem ?? setting.revName
                // the options were those of the move that was there
                if chosen != setting.revName { setting.options = "" }
                setting.revName = chosen
            case .weight: setting.weight = MCMCWindowController.weight(typed: sender.stringValue, keeping: setting.weight)
            case .options: setting.options = MCMCWindowController.tidyOptions(sender.stringValue)
            default: break
            }
        } else if table === monitorsTable, row < tool.monitors.count {
            let setting = tool.monitors[row]
            switch id {
            case .enabled: setting.isEnabled = (sender as? NSButton)?.state == .on
            case .every: setting.every = MCMCWindowController.every(typed: sender.stringValue, keeping: setting.every)
            default: break
            }
        }
        tool.settingsChanged()
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    // MARK: - Settings

    @objc private func chooseFolderClicked(_ sender: NSButton) {
        guard let window = self.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Each run is kept in a folder of its own inside the folder you choose."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.tool.setOutputFolder(url)
            self?.showSettings()
        }
    }

    @objc private func clearFolderClicked(_ sender: NSButton) {
        tool.setOutputFolder(nil)
        showSettings()
    }

    /// The folder that Show in Finder opens: where the last run was copied to,
    /// else the folder the run writes to, else the folder chosen for the runs.
    private var folderToReveal: URL? {
        return [tool.savedRunFolder, tool.outputDirectory, tool.outputFolder]
            .compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @objc private func revealFolderClicked(_ sender: NSButton) {
        if let folder = folderToReveal {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
        showRevealFolderButton()
    }

    private func showRevealFolderButton() {
        let folder = folderToReveal
        revealFolderButton.isEnabled = folder != nil
        revealFolderButton.toolTip = folder?.path ?? "There are no files yet. They are written when the analysis is run."
    }

    private func showSettings() {
        folderLabel.stringValue = tool.outputFolder?.path ?? "a temporary folder"
        folderLabel.toolTip = folderLabel.stringValue
        showRevealFolderButton()
        generationsField.integerValue = tool.generations
        burninField.integerValue = tool.burnin
        runsField.integerValue = tool.runs
        chainsField.integerValue = tool.chains
        heatStepField.doubleValue = tool.heatStep
        swapEveryField.integerValue = tool.swapEvery
        ignoreDataCheckbox.state = tool.ignoresData ? .on : .off
        ignoreDataCheckbox.isEnabled = !tool.isRunning
        checkpointField.stringValue = tool.checkpointEvery > 0 ? String(tool.checkpointEvery) : ""
        threadsField.integerValue = MCMC.coreHasThreads ? tool.threads : 1
        excludeField.stringValue = tool.parametersExclude.joined(separator: ", ")
        showResume()
        func amount(_ value: Double) -> String { return value > 0 ? ModelRevGenerator.number(value) : "" }
        stopESSField.stringValue = amount(tool.stopAtESS)
        stopPSRFField.stringValue = amount(tool.stopAtPSRF)
        stopMinutesField.stringValue = amount(tool.stopAfterMinutes)
        checkEveryField.integerValue = tool.effectiveCheckEvery
        checkEveryField.isEnabled = tool.hasConvergenceRules && !tool.isRunning
        // (the heat and the swaps are of a run with several chains)
        heatStepField.isEnabled = tool.isCoupled && !tool.isRunning
        swapEveryField.isEnabled = tool.isCoupled && !tool.isRunning
        // empty means the tool chooses; what it chooses is shown in gray
        tuningField.stringValue = tool.tuningInterval > 0 ? String(tool.effectiveTuningInterval) : ""
        tuningField.placeholderString = tool.burnin > 0 ? "\(tool.effectiveTuningInterval) (automatic)" : "no burn-in"
        showMarginal()
    }

    /// Take the values in the fields; out-of-range values are corrected.
    func commitSettings() {
        window?.makeFirstResponder(nil)
        takeSettings()
        showSettings()
    }

    /// Give the tool the values that are in the fields, as they are typed: an analysis that is
    /// started while a field is still being edited (from the menu, or the main window) is run
    /// with what the field says. The fields themselves are left as they are.
    func takeSettings() {
        guard !tool.isRunning else { return }
        let generations = max(generationsField.integerValue, 1)
        let burnin = max(burninField.integerValue, 0)
        let runs = min(max(runsField.integerValue, 1), MCMC.mostRuns)
        if tool.generations != generations { tool.generations = generations }
        if tool.burnin != burnin { tool.burnin = burnin }
        if tool.runs != runs { tool.runs = runs }
        let chains = min(max(chainsField.integerValue, 1), MCMC.mostChains)
        if tool.chains != chains { tool.chains = chains }
        // The heat step is read from the text itself. Asking the field for its number while it is
        // being edited makes the field write the number back, which takes away a decimal point that
        // has just been typed ("0." becomes "0"). What is not yet a number above 0 is left alone.
        let stepText = (heatStepField.currentEditor()?.string ?? heatStepField.stringValue).trimmingCharacters(in: .whitespaces)
        if let step = Double(stepText.replacingOccurrences(of: ",", with: ".")), step > 0, step.isFinite {
            if tool.heatStep != step { tool.heatStep = step }
        }
        let swap = max(swapEveryField.integerValue, 1)
        if tool.swapEvery != swap { tool.swapEvery = swap }
        // (the heat and the swaps are of a run with several chains)
        heatStepField.isEnabled = tool.isCoupled && tool.samplesChain
        swapEveryField.isEnabled = tool.isCoupled && tool.samplesChain
        func typed(_ field: NSTextField) -> Double {
            let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespaces)
            return max(Double(text.replacingOccurrences(of: ",", with: ".")) ?? field.doubleValue, 0)
        }
        func isEmpty(_ field: NSTextField) -> Bool { return (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespaces).isEmpty }
        let ess = isEmpty(stopESSField) ? 0 : typed(stopESSField)
        let psrf = isEmpty(stopPSRFField) ? 0 : typed(stopPSRFField)
        let minutes = isEmpty(stopMinutesField) ? 0 : typed(stopMinutesField)
        if tool.stopAtESS != ess { tool.stopAtESS = ess }
        if tool.stopAtPSRF != psrf { tool.stopAtPSRF = psrf }
        if tool.stopAfterMinutes != minutes { tool.stopAfterMinutes = minutes }
        let look = max(checkEveryField.integerValue, 1)
        if look != tool.effectiveCheckEvery { tool.checkEvery = look }
        checkEveryField.isEnabled = tool.hasConvergenceRules && tool.samplesChain
        let typedCheckpoint = (checkpointField.currentEditor()?.string ?? checkpointField.stringValue).trimmingCharacters(in: .whitespaces)
        let checkpoint = typedCheckpoint.isEmpty ? 0 : max(Int(typedCheckpoint) ?? checkpointField.integerValue, 0)
        if tool.checkpointEvery != checkpoint { tool.checkpointEvery = checkpoint }
        let excluded = MonitorSetting.names(typed: excludeField.currentEditor()?.string ?? excludeField.stringValue)
        if tool.parametersExclude != excluded { tool.parametersExclude = excluded }
        if MCMC.coreHasThreads {
            let threads = min(max(threadsField.integerValue, 1), MCMC.mostThreads)
            if tool.threads != threads { tool.threads = threads }
        }
        let tuning = tuningField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : max(tuningField.integerValue, 0)
        if tool.tuningInterval != tuning { tool.tuningInterval = tuning }
    }

    @objc private func settingEdited(_ sender: NSTextField) {
        commitSettings()
    }

    /// Whether the last run can be taken up again, and from where.
    private func showResume() {
        let can = tool.canResume
        if !can, tool.resumesNextRun { tool.resumesNextRun = false }
        resumeCheckbox.isEnabled = can
        resumeCheckbox.state = tool.resumesNextRun && can ? .on : .off
        resumeCheckbox.title = can ? "Continue the last run from its checkpoint (generation \(tool.checkpointGeneration ?? 0))" : "Continue the last run from its checkpoint"
    }

    @objc private func resumeClicked(_ sender: NSButton) {
        guard tool.canResume else { showResume(); return }
        tool.resumesNextRun = sender.state == .on
    }

    @objc private func ignoreDataClicked(_ sender: NSButton) {
        guard !tool.isRunning else { return }
        tool.ignoresData = sender.state == .on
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

    // MARK: - Following the run

    /// Shows the log of the tool. When the log is the text that is shown with more after it,
    /// only what was added is added to the text: the text is not set again, which made a long
    /// log (the script of a large model is in it) go blank for a moment each time. The whole
    /// text is set only when the log is another text (a new run). The view is moved to the end
    /// only if the end was in view: someone who has scrolled back to read is left there.
    func showLog(_ log: String) {
        guard let storage = logView.textStorage else { return }
        let new = log as NSString
        if new.isEqual(to: storage.string) { return }
        if storage.length > 0, new.length > storage.length, new.hasPrefix(storage.string) {
            let atEnd = logEndIsInView
            let attributes = storage.attributes(at: storage.length - 1, effectiveRange: nil)
            storage.append(NSAttributedString(string: new.substring(from: storage.length), attributes: attributes))
            if atEnd { showEndOfLog() } else { layOutLogInView() }
        } else {
            logView.string = log
            showEndOfLog()
        }
    }

    /// Moves the view to the end of the log, with the text there laid out. (The length of a long
    /// text is a guess until its end is laid out, so the end is looked for once more after that.)
    private func showEndOfLog() {
        for _ in 0..<2 {
            let length = logView.frame.height
            logView.scrollToEndOfDocument(nil)
            layOutLogInView()
            if logView.frame.height == length { break }
        }
    }

    /// Lays out the text of the log that is in view now, so that it is not drawn as an empty
    /// view until the text system gets to it.
    private func layOutLogInView() {
        logView.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    /// True if the end of the log is in view (or the view is not in a scroll view yet).
    var logEndIsInView: Bool {
        guard let clip = logView.enclosingScrollView?.contentView else { return true }
        return clip.bounds.maxY >= logView.frame.maxY - 30
    }

    private func observeTool() {
        observers = [
            tool.observe(\MCMC.log, options: [.initial, .new]) { [weak self] tool, _ in
                self?.showLog(tool.log)
            },
            tool.observe(\MCMC.progress, options: [.initial, .new]) { [weak self] tool, _ in
                self?.progressIndicator.doubleValue = tool.progress
            },
            tool.observe(\MCMC.isRunning, options: [.initial, .new]) { [weak self] tool, _ in
                guard let self = self else { return }
                if tool.isRunning {
                    self.statusLabel.stringValue = "The analysis is running. Use Stop Analysis in the main window to end it early."
                } else if tool.progress >= 1.0 {
                    self.statusLabel.stringValue = "Done: \(tool.sampledTreeCount) trees and \(tool.sampledParameterCount) parameters sampled. Files are in \(tool.outputDirectory?.path ?? "")"
                } else {
                    self.statusLabel.stringValue = "The chain is run when the analysis is run (Run Analysis in the main window)."
                }
                self.scriptButton.isEnabled = !tool.isRunning
                self.showRevealFolderButton()
                for field in [self.generationsField, self.burninField, self.runsField, self.tuningField, self.chainsField,
                              self.stopESSField, self.stopPSRFField, self.stopMinutesField] {
                    field.isEnabled = !tool.isRunning
                }
                self.checkEveryField.isEnabled = tool.hasConvergenceRules && !tool.isRunning
                self.ignoreDataCheckbox.isEnabled = !tool.isRunning
                self.checkpointField.isEnabled = !tool.isRunning
                self.threadsField.isEnabled = !tool.isRunning && MCMC.coreHasThreads
                self.excludeField.isEnabled = !tool.isRunning && tool.samplesChain
                self.showResume()
                self.heatStepField.isEnabled = tool.isCoupled && !tool.isRunning
                self.swapEveryField.isEnabled = tool.isCoupled && !tool.isRunning
                self.showMarginal()
            },
        ]
    }
}

// MARK: - Tables of moves and monitors

extension MCMCWindowController: NSTextFieldDelegate {

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, ([generationsField, burninField, runsField, tuningField, chainsField, heatStepField, swapEveryField, checkpointField, threadsField] + stopFields).contains(field) else { return }
        // (an empty field is being typed in: it is not yet a number to take)
        let typed = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespaces)
        if typed.isEmpty && field !== tuningField && ![stopESSField, stopPSRFField, stopMinutesField, checkpointField].contains(field) { return }
        takeSettings()
        // the runs and the chains in a run are from 1 to the most there may be: a number outside that is put right as it is typed
        if field === runsField, Int(typed) != tool.runs { show(tool.runs, in: field) }
        if field === chainsField, Int(typed) != tool.chains { show(tool.chains, in: field) }
        if field === threadsField, MCMC.coreHasThreads, Int(typed) != tool.threads { show(tool.threads, in: field) }
    }

    /// Put a number in a field, also while the field is being edited.
    private func show(_ value: Int, in field: NSTextField) {
        guard !tool.isRunning else { return }
        if let editor = field.currentEditor() {
            editor.string = String(value)
            editor.selectedRange = NSRange(location: editor.string.count, length: 0)
        } else {
            field.integerValue = value
        }
    }
}

extension MCMCWindowController: NSTableViewDataSource, NSTableViewDelegate, NSTabViewDelegate {

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        reloadMoves()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === movesTable ? tool.moves.count + tool.jointMoves.count : tool.monitors.count + tool.customMonitors.count + (tool.modelHasHistories ? 1 : 0) + (tool.listsMappingsMonitor ? 1 : 0)
    }

    /// The row of the monitors that stands for the stochastic mappings (mnTKF91StochasticMap, or
    /// mnCTMCStochasticMap for a fixed alignment): the last, for a model with an alignment that is
    /// sampled, and for a model with a fixed alignment once a Stochastic Mapping Tool is connected.
    /// The monitor is written for a Stochastic Mapping Tool that is connected, and is recorded as
    /// often as that tool asks.
    func isMappingsRow(_ row: Int) -> Bool {
        return tool.listsMappingsMonitor && row == tool.monitors.count + tool.customMonitors.count + (tool.modelHasHistories ? 1 : 0)
    }

    /// The row that stands for the sampled alignments (mnAlignment), before that of the mappings:
    /// the monitor is written for an Alignment Set Tool that is connected.
    func isAlignmentsRow(_ row: Int) -> Bool {
        return tool.modelHasHistories && row == tool.monitors.count + tool.customMonitors.count
    }
    static let alignmentsMonitorText = "Sampled alignments: The alignment of each alignment variable that is sampled, for the Alignment Set Tool (mnAlignment)."
    static let alignmentsMonitorNeedsTool = " It is recorded when an Alignment Set Tool is connected to the blue square outlet of the MCMC Tool."
    static let mappingsMonitorText = "Stochastic mappings: The insertions, deletions and substitutions of each alignment, for the Stochastic Mapping Tool (mnTKF91StochasticMap)."
    static let fixedMappingsMonitorText = "Stochastic mappings: The substitutions at each site of each alignment, for the Stochastic Mapping Tool (mnCTMCStochasticMap)."
    static let bothMappingsMonitorText = "Stochastic mappings: The insertions, deletions and substitutions of each alignment that is sampled, and the substitutions at each site of each other alignment, for the Stochastic Mapping Tool (mnTKF91StochasticMap, mnCTMCStochasticMap)."
    /// The text of the row of the mappings, for the kinds of alignment the model has.
    static func mappingsMonitorText(sampled: Bool, fixed: Bool) -> String {
        if sampled && fixed { return bothMappingsMonitorText }
        return fixed ? fixedMappingsMonitorText : mappingsMonitorText
    }
    static let mappingsMonitorNeedsTool = " It is recorded when a Stochastic Mapping Tool is connected to the black triangle outlet of the MCMC Tool."

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn = tableColumn, let id = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }
        let isMoves = tableView === movesTable
        func plainField(_ text: String, toolTip: String? = nil) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = toolTip ?? text
            return field
        }
        func editableField(_ text: String) -> NSTextField {
            let field = NSTextField(string: text)
            field.alignment = .right
            field.target = self
            field.action = #selector(cellEdited(_:))
            return field
        }
        func checkbox(_ on: Bool) -> NSButton {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(cellEdited(_:)))
            box.state = on ? .on : .off
            return box
        }
        // rows after the ordinary ones: moves on several variables, and added monitors
        if isMoves, row >= tool.moves.count {
            guard row - tool.moves.count < tool.jointMoves.count else { return nil }
            let joint = tool.jointMoves[row - tool.moves.count]
            switch id {
            case .enabled: return checkbox(joint.isEnabled)
            case .variable: return plainField(joint.summary)
            case .move: return plainField(joint.revName, toolTip: JointMoveSetting.kinds.first { $0.revName == joint.revName }?.explanation)
            case .weight: return editableField(ModelRevGenerator.number(joint.weight))
            default: return nil
            }
        }
        if !isMoves, isAlignmentsRow(row) {
            let joined = !tool.alignmentSets.isEmpty
            switch id {
            case .enabled:
                let box = checkbox(joined)
                box.isEnabled = false
                box.toolTip = joined ? "An Alignment Set Tool is connected: the alignments are recorded." : "No Alignment Set Tool is connected: the alignments are not recorded."
                return box
            case .monitor: return plainField(MCMCWindowController.alignmentsMonitorText + (joined ? "" : MCMCWindowController.alignmentsMonitorNeedsTool))
            case .every: return joined ? editableField(String(tool.alignmentsEvery ?? 1)) : plainField("")
            default: return nil
            }
        }
        if !isMoves, isMappingsRow(row) {
            let joined = !tool.historySets.isEmpty
            let text = MCMCWindowController.mappingsMonitorText(sampled: tool.modelHasHistories, fixed: tool.modelHasFixedHistories) + (joined ? "" : MCMCWindowController.mappingsMonitorNeedsTool)
            switch id {
            case .enabled:
                let box = checkbox(joined)
                box.isEnabled = false
                box.toolTip = joined ? "A Stochastic Mapping Tool is connected: the mappings are recorded." : "No Stochastic Mapping Tool is connected: the mappings are not recorded."
                return box
            case .monitor: return plainField(text)
            case .every: return joined ? editableField(String(tool.historiesEvery ?? 1)) : plainField("")
            default: return nil
            }
        }
        if !isMoves, row >= tool.monitors.count {
            guard row - tool.monitors.count < tool.customMonitors.count else { return nil }
            let custom = tool.customMonitors[row - tool.monitors.count]
            switch id {
            case .enabled: return checkbox(custom.isEnabled)
            case .monitor: return plainField(custom.summary, toolTip: custom.definition?.descriptiveString)
            case .every: return editableField(String(custom.every))
            default: return nil
            }
        }
        guard row < (isMoves ? tool.moves.count : tool.monitors.count) else { return nil }
        let move = isMoves ? tool.moves[row] : nil
        let monitor = isMoves ? nil : tool.monitors[row]

        func textField(_ text: String, editable: Bool) -> NSTextField {
            let field = NSTextField(string: text)
            field.isBordered = editable
            field.drawsBackground = editable
            field.isEditable = editable
            field.lineBreakMode = .byTruncatingTail
            if editable {
                field.alignment = .right
                field.target = self
                field.action = #selector(cellEdited(_:))
            }
            return field
        }

        switch id {
        case .enabled:
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(cellEdited(_:)))
            box.state = (move?.isEnabled ?? monitor?.isEnabled ?? false) ? .on : .off
            return box
        case .variable:
            // name the variable on its first row only, so its moves read as a group
            let isFirst = row == 0 || tool.moves[row - 1].variable != move!.variable
            let field = textField(isFirst ? move!.variable : "", editable: false)
            if let variable = variable(named: move!.variable) {
                field.toolTip = variable.type + String(repeating: "[]", count: variable.dimension)
            }
            return field
        case .move:
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.isBordered = false
            popup.addItems(withTitles: moveChoices(for: move!))
            popup.selectItem(withTitle: move!.revName)
            popup.target = self
            popup.action = #selector(cellEdited(_:))
            popup.toolTip = RevBayesCatalog.shared.moves.first { $0.revName == move!.revName }?.descriptiveString
            return popup
        case .weight:
            let field = textField(ModelRevGenerator.number(move!.weight), editable: true)
            return field
        case .options:
            let field = textField(move!.options, editable: true)
            field.alignment = .left
            field.placeholderString = "none"
            // what the move can be told, besides the variable and the weight
            let others = (RevBayesCatalog.shared.moves.first { $0.revName == move!.revName }?.parameters ?? []).dropFirst()
                .filter { $0.name != "weight" }.map { "\($0.name) (\($0.type)\(String(repeating: "[]", count: $0.dimension)))" }
            field.toolTip = others.isEmpty ? "This move takes no other arguments."
                : "Other arguments of \(move!.revName), written as in Rev and separated by commas: " + others.joined(separator: ", ") + "."
            return field
        case .monitor:
            let field = textField("\(monitor!.kind.title): \(monitor!.kind.explanation)", editable: false)
            field.toolTip = monitor!.kind.explanation
            return field
        case .every:
            return textField(String(monitor!.every), editable: true)
        }
    }
}

private extension NSView {
    var enclosingTableView: NSTableView? {
        var view = superview
        while let current = view {
            if let table = current as? NSTableView { return table }
            view = current.superview
        }
        return nil
    }
}

