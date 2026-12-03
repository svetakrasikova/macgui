//
//  HelpWindowController.swift
//  macgui
//
//  The help window of the application. The pages of the help book are shown
//  here, in a window of the application itself, and are read straight from
//  the application bundle.
//
//  (The system's Help Viewer is not used for this. It is sandboxed, and it
//  refuses to load a help book that it is handed in a place it may not read,
//  which is what happens to the book of a sandboxed application that is not
//  in the Applications folder: the pages then come up blank.)
//

import Cocoa
import WebKit

/// The panel the help is shown in. It goes on working while an alert or another dialog is up,
/// so that the help of a dialog can be read and scrolled with the dialog still open.
final class HelpPanel: NSPanel {
    override var canBecomeMain: Bool { return true }
}

final class HelpWindowController: NSWindowController {

    static let shared = HelpWindowController()

    let webView: WKWebView
    private let history = NSSegmentedControl(images: [], trackingMode: .momentary, target: nil, action: nil)
    private let navigator = HelpNavigator()
    private var titleWatcher: NSKeyValueObservation?
    private var historyWatchers: [NSKeyValueObservation] = []

    /// The page last asked for (with the anchor in it as the fragment).
    private(set) var shownURL: URL?
    /// Whether the page last asked for has finished loading.
    private(set) var isLoaded = false

    /// The folder of the help book that holds its pages.
    static var pagesFolder: URL? {
        guard let book = Bundle.main.url(forResource: "RevBayes", withExtension: "help") else { return nil }
        let resources = book.appendingPathComponent("Contents/Resources")
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        for name in [language, "en"] {
            let folder = resources.appendingPathComponent(name + ".lproj")
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) { return folder }
        }
        return nil
    }

    /// The page of the help book an anchor is in, with the anchor as the fragment. Nil if no page has it.
    static func page(of anchor: String) -> URL? {
        guard let folder = pagesFolder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        let wanted = "<a name=\"" + anchor + "\""
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "html" {
            guard let text = try? String(contentsOf: file, encoding: .utf8), text.contains(wanted) else { continue }
            var parts = URLComponents(url: file, resolvingAgainstBaseURL: false)
            parts?.fragment = anchor
            return parts?.url ?? file
        }
        return nil
    }

    private init() {
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 720, height: 600), configuration: WKWebViewConfiguration())
        let panel = HelpPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        panel.title = "RevBayes Help"
        panel.isFloatingPanel = false
        panel.worksWhenModal = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 420, height: 300)
        super.init(window: panel)

        history.segmentCount = 2
        history.setImage(NSImage(named: NSImage.goBackTemplateName), forSegment: 0)
        history.setImage(NSImage(named: NSImage.goForwardTemplateName), forSegment: 1)
        history.setToolTip("Back", forSegment: 0)
        history.setToolTip("Forward", forSegment: 1)
        history.target = self
        history.action = #selector(goBackOrForward(_:))
        history.setAccessibilityLabel("Back and forward")
        let home = NSButton(title: "Contents", target: self, action: #selector(showContents(_:)))
        home.bezelStyle = .rounded
        home.toolTip = "The first page of the help"
        let bar = NSStackView(views: [history, home, NSView()])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)

        navigator.finished = { [weak self] in self?.isLoaded = true }
        webView.navigationDelegate = navigator
        webView.allowsBackForwardNavigationGestures = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
        for view in [bar, webView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        panel.contentView = content
        panel.center()
        panel.setFrameAutosaveName("RevBayesHelpWindow")

        titleWatcher = webView.observe(\.title) { [weak self] view, _ in
            let title = view.title ?? ""
            self?.window?.title = title.isEmpty ? "RevBayes Help" : title
        }
        historyWatchers = [
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.updateHistoryButtons() },
            webView.observe(\.canGoForward) { [weak self] _, _ in self?.updateHistoryButtons() },
        ]
        updateHistoryButtons()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateHistoryButtons() {
        history.setEnabled(webView.canGoBack, forSegment: 0)
        history.setEnabled(webView.canGoForward, forSegment: 1)
    }

    /// Show the page an anchor is in, at the anchor. An anchor no page has opens the first page.
    /// Returns whether there was a page to show.
    @discardableResult
    func show(anchor: String) -> Bool {
        guard let folder = HelpWindowController.pagesFolder else { NSSound.beep(); return false }
        let url = HelpWindowController.page(of: anchor) ?? folder.appendingPathComponent("index.html")
        shownURL = url
        isLoaded = false
        webView.loadFileURL(url, allowingReadAccessTo: folder)
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    @objc func showContents(_ sender: Any?) {
        show(anchor: "top")
    }

    @objc private func goBackOrForward(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 { webView.goBack() } else { webView.goForward() }
    }
}

/// Decides what the help window loads. (Kept apart from the window's controller, and private, so
/// that nothing of WebKit is in the part of the application that its Objective-C code sees.)
private final class HelpNavigator: NSObject, WKNavigationDelegate {

    var finished: (() -> Void)?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished?()
    }

    /// The pages of the book are shown in the window. A link to anywhere else (a web site) is opened in the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if url.isFileURL || url.scheme == "about" {
            decisionHandler(.allow)
        } else {
            if navigationAction.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }
}

/// Opens the page of the help book an alert is about, in the help window, when the help button of the alert is pressed.
final class AlertHelp: NSObject, NSAlertDelegate {
    let anchor: String
    init(anchor: String) { self.anchor = anchor }

    func alertShowHelp(_ alert: NSAlert) -> Bool {
        HelpButton.openHelp(at: anchor)
        return true
    }
}
