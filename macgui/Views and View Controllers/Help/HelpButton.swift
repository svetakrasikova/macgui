//
//  HelpButton.swift
//  macgui
//
//  The help button every window of the application has: a question mark in a
//  circle, at the lower left, that opens the page of the help book for that
//  window.
//

import Cocoa

/// The round help button of a window. It knows the place in the help book
/// (an anchor) that is about the window it is in, and opens it when pressed.
final class HelpButton: NSButton {

    /// The place in the help book the button opens: the name of an anchor in one of its pages.
    var anchor: String = ""

    /// The name the help book is registered under (the identifier in its Info.plist), as the
    /// application's own Info.plist gives it.
    static var bookName: String? {
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
    }

    /// The height of the strip at the foot of a window that holds the button.
    static let stripHeight: CGFloat = 34

    convenience init(anchor: String) {
        self.init(frame: .zero)
        self.anchor = anchor
        title = ""
        bezelStyle = .helpButton
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(showHelp(_:))
        toolTip = "Help for this window"
        setAccessibilityLabel("Help")
        translatesAutoresizingMaskIntoConstraints = false
    }

    /// Open the page of the help book that is about the window.
    @objc func showHelp(_ sender: Any?) {
        HelpButton.openHelp(at: anchor)
    }

    /// Tell the system's help service of the help book in the application, so that the search field
    /// of the Help menu finds its pages. Called when the application starts. (The pages themselves
    /// are shown in the help window of the application: see `HelpWindowController`.)
    static func registerBook() {
        guard !isRegistered else { return }
        isRegistered = NSHelpManager.shared.registerBooks(in: Bundle.main)
    }
    private static var isRegistered = false

    /// Open the help book at an anchor, in the help window of the application.
    static func openHelp(at anchor: String) {
        HelpWindowController.shared.show(anchor: anchor)
    }

    /// Make the "Help" item of the Help menu open the help window of the application, in place of
    /// the system's Help Viewer.
    static func takeOverHelpMenu() {
        guard let items = NSApp.helpMenu?.items ?? NSApp.mainMenu?.items.last?.submenu?.items else { return }
        for item in items where item.action == #selector(NSApplication.showHelp(_:)) {
            item.target = HelpWindowController.shared
            item.action = #selector(HelpWindowController.showContents(_:))
        }
    }

    /// Give a window its help button, at the lower left: what the window shows is moved up to make
    /// room for a strip along its foot, and the button stands at the left of the strip. For a
    /// window with no row of buttons of its own to put it in. Returns the button.
    @discardableResult
    static func install(in window: NSWindow, anchor: String, growing: Bool = false) -> HelpButton? {
        guard let content = window.contentView else { return nil }
        let holder = NSView(frame: content.frame)
        let button = HelpButton(anchor: anchor)
        // A window a view controller fills (one a storyboard made): the controller stays the
        // window's controller, with what it showed moved into the holder, which becomes its view.
        // (Giving the window another view directly would take the controller from it.)
        let controller = window.contentViewController
        var frame = window.frame
        // (a dialog is made taller by the strip, downward, so that what it shows keeps its size and its place)
        if growing {
            frame.size.height += stripHeight
            frame.origin.y -= stripHeight
        }
        if controller != nil { window.contentViewController = nil }
        content.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(content)
        holder.addSubview(button)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            content.topAnchor.constraint(equalTo: holder.topAnchor),
            content.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -stripHeight),
            button.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
            button.centerYAnchor.constraint(equalTo: holder.bottomAnchor, constant: -stripHeight / 2 - 1),
        ])
        if let controller = controller {
            controller.view = holder
            window.contentViewController = controller
            // (a window takes the size its controller's view asks for: it keeps the one it had)
            window.setFrame(frame, display: true)
        } else {
            window.contentView = holder
            if growing { window.setFrame(frame, display: true) }
        }
        return button
    }

    /// The help button of a window, if it has one.
    static func button(in window: NSWindow) -> HelpButton? {
        func find(_ view: NSView) -> HelpButton? {
            if let button = view as? HelpButton { return button }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    /// The anchors of the help book: every place in its pages that a window can open.
    static var anchorsInBook: Set<String> {
        guard let book = Bundle.main.url(forResource: "RevBayes", withExtension: "help"),
              let files = FileManager.default.enumerator(at: book, includingPropertiesForKeys: nil) else { return [] }
        var anchors = Set<String>()
        for case let file as URL in files where file.pathExtension == "html" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var searched = text.startIndex..<text.endIndex
            while let found = text.range(of: "<a name=\"", range: searched), let end = text[found.upperBound...].firstIndex(of: "\"") {
                anchors.insert(String(text[found.upperBound..<end]))
                searched = end..<text.endIndex
            }
        }
        return anchors
    }
}

// MARK: - Which page each window opens, and where its button goes

/// The help of every window of the application, in one place: which page of the help book is
/// about it, and where its help button stands. A window gets its button the first time it comes
/// to the front (see `HelpButton.giveButton(to:)`), so a new window needs no more than a line here.
enum HelpTopics {

    /// Where the help button of a window stands.
    enum Place {
        /// In a strip of its own along the foot of the window, at the left: what the window shows is moved up to make room.
        case strip
        /// The same for a dialog, which is as large as what it shows: the dialog is made taller by the
        /// strip, so that what it shows keeps its size. (The corner of a dialog is not always free
        /// for the button: some have a button of their own there.)
        case dialog
    }

    /// By the class of the window's controller.
    static let ofWindowControllers: [String: (anchor: String, place: Place)] = [
        "ModelToolWindowController": ("model-tool", .strip),
        "MCMCWindowController": ("mcmc-tool", .strip),
        "NotebookWindowController": ("notebook", .strip),
        "TreeInspectorWindowController": ("tree-viewer", .strip),
        "TreePrintWindowController": ("print-tree", .strip),
        "ModelPrintWindowController": ("print-model", .strip),
        "NumberSetWindowController": ("number-set", .strip),
        "HistorySetWindowController": ("history-set", .strip),
        "AlignmentSetWindowController": ("alignment-set", .strip),
        "HistorySetSummaryWindowController": ("mapping-summary", .strip),
        "AlignmentSetSummaryWindowController": ("alignment-summary", .strip),
        "NumberSetSummaryWindowController": ("number-set-summary", .strip),
        "DiagnosisWindowController": ("diagnose", .strip),
        "CompareTreesWindowController": ("compare-trees", .strip),
        "MDSWindowController": ("mds", .strip),
        "ParameterDistributionWindowController": ("parameter-plots", .strip),
        "SamplePlotWindowController": ("parameter-plots", .strip),
        "JointPlotWindowController": ("parameter-plots", .strip),
        "ComparisonWindowController": ("parameter-plots", .strip),
        "NumberTablesWindowController": ("read-numbers", .strip),
        "TablessWindowController": ("parsimony", .strip),
        "TutorialsWindowController": ("workspace-tutorials", .strip),
    ]

    /// By the class of the view controller that fills the window (or of one inside it): the
    /// windows a storyboard makes, and the dialogs.
    static let ofViewControllers: [String: (anchor: String, place: Place)] = [
        "MatrixInspectorViewController": ("matrix-inspector", .strip),
        "ReadNumbersViewController": ("read-numbers", .strip),
        "LoopController": ("loop", .dialog),
        "ModelPlateController": ("model-plates", .dialog),
        "TreePlateController": ("model-plates", .dialog),
        "ModelConstantController": ("model-variables", .dialog),
        "ModelDeterministicVariableController": ("model-variables", .dialog),
        "ModelStochasticVariableController": ("model-variables", .dialog),
        "TreeTopologyController": ("model-variables", .dialog),
        "PreferencesViewController": ("preferences", .dialog),
        "MainCanvasPreferencesController": ("preferences", .dialog),
        "ModelCanvasPreferencesController": ("preferences", .dialog),
        "AlignToolViewController": ("align", .dialog),
        "ClustalViewController": ("align", .dialog),
        "TreeSetToolViewController": ("tree-set", .dialog),
        "PaupOverviewViewController": ("parsimony", .dialog),
        "PaupSearchMethodViewController": ("parsimony", .dialog),
        "PaupSearchOptionsViewController": ("parsimony", .dialog),
        "PaupParsimonyOptionsViewController": ("parsimony", .dialog),
        "PaupLikelihoodOptionsViewController": ("parsimony-likelihood", .dialog),
        "PaupOutputViewController": ("parsimony-output", .dialog),
        "PaupDistanceOptionsViewController": ("parsimony", .dialog),
    ]

    /// The page about a tool, by the tool's kind.
    static let ofTools: [ToolType: String] = [
        .readdata: "read-data", .readtree: "read-tree", .readtaxa: "read-taxa", .readnumbers: "read-numbers",
        .align: "align", .concatenate: "concatenate", .datafilter: "data-filter", .partition: "partition", .bootstrap: "bootstrap", .model: "model-tool",
        .simulate: "simulate", .treeset: "tree-set", .parsimony: "parsimony", .loop: "loop", .mcmc: "mcmc-tool",
        .numberset: "number-set", .numbersetsummary: "number-set-summary", .treesetsummary: "tree-set-summary",
        .numbersetdiagnose: "diagnose", .treesetdiagnose: "diagnose", .treecompare: "compare-trees", .alignmentcompare: "compare-alignments", .mds: "mds", .root: "root-tool", .historyset: "history-set", .alignmentset: "alignment-set", .historysetsummary: "mapping-summary", .alignmentsetsummary: "alignment-summary",
    ]

    static func anchor(of tool: ToolObject?) -> String? {
        guard let name = tool?.name, let type = ToolType(rawValue: name) else { return nil }
        return ofTools[type]
    }

    /// Every page a window or an alert can open: each has to be in the help book.
    static var allAnchors: Set<String> {
        return Set(ofWindowControllers.values.map { $0.anchor } + ofViewControllers.values.map { $0.anchor } + ofTools.values + ["workspace", "top"])
    }

    private static func name(_ object: AnyObject) -> String {
        return String(describing: type(of: object))
    }

    /// The help of a window: the page about it and where its button goes. Nil for a window that
    /// has none of its own (an alert, an open or save panel, a popover).
    static func help(for window: NSWindow) -> (anchor: String, place: Place)? {
        if let controller = window.windowController, let found = ofWindowControllers[name(controller)] { return found }
        // what fills the window, and what is inside that (a split or tab view holds further controllers)
        var waiting: [NSViewController] = window.contentViewController.map { [$0] } ?? []
        var looked = 0
        while !waiting.isEmpty, looked < 40 {
            let controller = waiting.removeFirst()
            looked += 1
            if let found = ofViewControllers[name(controller)] { return found }
            // the settings of a tool, in the dialog all tools without a window of their own share
            if let sheet = controller as? SheetViewController, let anchor = anchor(of: sheet.tool) { return (anchor, .dialog) }
            waiting.append(contentsOf: controller.children)
        }
        return nil
    }
}

private var alertHelpKey: UInt8 = 0

extension HelpButton {

    /// Give a window its help button, if it is one that has help and it has none yet. Called
    /// whenever a window comes to the front.
    static func giveButton(to window: NSWindow) {
        // (a sheet is left as it is: what it shows cannot be moved into a holder while it is up, and
        // comes out blank. A window shown as a sheet has its help button among its own controls.)
        guard !window.isSheet, window.sheetParent == nil else { return }
        guard HelpButton.button(in: window) == nil, let help = HelpTopics.help(for: window) else { return }
        install(in: window, anchor: help.anchor, growing: help.place == .dialog)
    }

    /// Start giving every window of the application its help button as it comes to the front.
    static func watchWindows() {
        guard watcher == nil else { return }
        watcher = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { notification in
            if let window = notification.object as? NSWindow { giveButton(to: window) }
        }
    }
    private static var watcher: NSObjectProtocol?

    /// Give an alert that holds the settings of a tool the standard help button of alerts, opening a page of the help book.
    static func addHelp(to alert: NSAlert, anchor: String?) {
        guard let anchor = anchor else { return }
        alert.showsHelp = true
        alert.helpAnchor = NSHelpManager.AnchorName(anchor)
        // (the press of the button is answered here, so that the page opens in the help window of
        // the application. The alert keeps the object that answers alive for as long as it lives.)
        guard alert.delegate == nil else { return }
        let help = AlertHelp(anchor: anchor)
        objc_setAssociatedObject(alert, &alertHelpKey, help, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        alert.delegate = help
    }
}

