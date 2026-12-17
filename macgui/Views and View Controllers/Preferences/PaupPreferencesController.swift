//
//  PaupPreferencesController.swift
//  macgui
//
//  The PAUP* tab of the Settings window. PAUP* is not part of the program: here the user
//  chooses the copy of PAUP* that is on their computer. This is done once. Until it is done,
//  the PAUP* Tool is locked.
//

import Cocoa

class PaupPreferencesController: NSViewController {

    let statusImage = NSImageView()
    let statusLabel = NSTextField(labelWithString: "")
    let pathLabel = NSTextField(labelWithString: "")
    let chooseButton = NSButton(title: "Choose PAUP*…", target: nil, action: nil)
    let forgetButton = NSButton(title: "Forget", target: nil, action: nil)

    /// (Made from the storyboard, the view is the one there; made in code, as in the tests, it is a plain one.)
    override func loadView() {
        if storyboard == nil && nibName == nil {
            view = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 300))
        } else {
            super.loadView()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        statusImage.imageScaling = .scaleProportionallyUpOrDown
        statusLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let status = NSStackView(views: [statusImage, statusLabel])
        status.orientation = .horizontal
        status.spacing = 6

        pathLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.isSelectable = true
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chooseButton.target = self
        chooseButton.action = #selector(choosePushed(_:))
        chooseButton.toolTip = "Browse for the PAUP* program on your computer"
        forgetButton.target = self
        forgetButton.action = #selector(forgetPushed(_:))
        forgetButton.toolTip = "Forget where PAUP* is. The PAUP* Tool is locked again."
        let buttons = NSStackView(views: [chooseButton, forgetButton])
        buttons.orientation = .horizontal
        buttons.spacing = 12

        let note = NSTextField(wrappingLabelWithString: "PAUP* is not part of this program. Locate the copy of PAUP* that is on your computer by choosing the PAUP* executable. You do this once, and the program remembers PAUP*'s location. Once located, the PAUP* Tool is unlocked. PAUP* is available at phylosolutions.com.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.alignment = .center

        let column = NSStackView(views: [status, pathLabel, buttons, note])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 10
        column.setCustomSpacing(16, after: pathLabel)
        column.setCustomSpacing(20, after: buttons)
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            column.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            note.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
            pathLabel.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
            statusImage.widthAnchor.constraint(equalToConstant: 18),
            statusImage.heightAnchor.constraint(equalToConstant: 18),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(showLocation), name: .paupLocationDidChange, object: nil)
        showLocation()
    }

    /// Show whether PAUP* has been chosen, and where it is.
    @objc func showLocation() {
        if let paup = PaupLocation.chosen {
            statusImage.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Chosen")
            statusImage.contentTintColor = .systemGreen
            statusLabel.stringValue = "PAUP* is chosen. The PAUP* Tool is unlocked."
            pathLabel.stringValue = (paup.path as NSString).abbreviatingWithTildeInPath
            pathLabel.toolTip = paup.path
            pathLabel.isHidden = false
            forgetButton.isEnabled = true
        } else {
            statusImage.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked")
            statusImage.contentTintColor = .secondaryLabelColor
            statusLabel.stringValue = "PAUP* has not been chosen. The PAUP* Tool is locked."
            pathLabel.stringValue = ""
            pathLabel.isHidden = true
            forgetButton.isEnabled = false
        }
    }

    @IBAction func choosePushed(_ sender: Any?) {
        let chosen = PaupLocation.choose()
        showLocation()
        // PAUP* is someone else's program: say how it is cited, as soon as it has been chosen
        if chosen { PaupLocation.showAttribution() }
    }

    @IBAction func forgetPushed(_ sender: Any?) {
        PaupLocation.forget()
        showLocation()
    }
}


/// The window that says how PAUP* is cited. It is shown when PAUP* has been chosen, under the
/// mark of PAUP* (not that of this program, as an alert would have it), and nothing else can
/// be done in the program until it is dismissed.
final class PaupAttributionWindow: NSObject {

    let panel: NSPanel
    let okButton = NSButton(title: "OK", target: nil, action: nil)
    /// The button that copies the citation.
    private(set) var copyButton: CopyButton?

    override init() {
        let width: CGFloat = 320
        let margin: CGFloat = 22
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        super.init()

        // the mark of PAUP*, on white as it was drawn (it is dark blue, and would not show on a dark window)
        let logo = NSImageView()
        logo.image = NSImage(named: "PaupLogo")
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.setAccessibilityLabel("PAUP*")
        let plate = NSBox()
        plate.boxType = .custom
        plate.borderWidth = 0
        plate.cornerRadius = 8
        plate.fillColor = .white
        plate.contentViewMargins = NSSize(width: 12, height: 8)
        plate.contentView = logo
        let logoSize = logo.image?.size ?? NSSize(width: 327, height: 142)
        let logoWidth: CGFloat = 190

        let title = NSTextField(wrappingLabelWithString: PaupLocation.attributionTitle)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.alignment = .center

        let text = NSTextField(wrappingLabelWithString: PaupLocation.attributionLead)
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.alignment = .center
        text.isSelectable = true
        // the citation, with the button that copies it
        let citationRow = Citation.row(.paup, width: width - 2 * margin)
        copyButton = Citation.copyButtons(in: citationRow).first

        okButton.target = self
        okButton.action = #selector(dismiss(_:))
        okButton.keyEquivalent = "\r"
        okButton.controlSize = .large
        okButton.bezelStyle = .rounded

        let column = NSStackView(views: [plate, title, text, citationRow, okButton])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 12
        column.setCustomSpacing(16, after: plate)
        column.setCustomSpacing(18, after: citationRow)
        column.edgeInsets = NSEdgeInsets(top: margin + 6, left: margin, bottom: margin, right: margin)
        column.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(column)
        panel.contentView = content
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: content.topAnchor),
            column.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: width),
            logo.widthAnchor.constraint(equalToConstant: logoWidth),
            logo.heightAnchor.constraint(equalToConstant: (logoWidth * logoSize.height / max(logoSize.width, 1)).rounded()),
            title.widthAnchor.constraint(equalToConstant: width - 2 * margin),
            text.widthAnchor.constraint(equalToConstant: width - 2 * margin),
            citationRow.widthAnchor.constraint(equalToConstant: width - 2 * margin),
            citationRow.heightAnchor.constraint(equalToConstant: citationRow.frame.height),
            okButton.widthAnchor.constraint(equalToConstant: width - 2 * margin),
        ])
        content.layoutSubtreeIfNeeded()
        panel.setContentSize(content.fittingSize)
    }

    /// Show the window, and wait until it is dismissed.
    func runModal() {
        panel.center()
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
    }

    @objc func dismiss(_ sender: Any?) {
        NSApp.stopModal()
    }
}
