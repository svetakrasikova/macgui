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

        let note = NSTextField(wrappingLabelWithString: "PAUP* is not part of this program. Choose the copy of PAUP* that is on your computer: the program itself, the file that is run. You do this once. The program remembers where PAUP* is, and the PAUP* Tool is unlocked. (PAUP* is available at phylosolutions.com.)")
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
        PaupLocation.choose()
        showLocation()
    }

    @IBAction func forgetPushed(_ sender: Any?) {
        PaupLocation.forget()
        showLocation()
    }
}
