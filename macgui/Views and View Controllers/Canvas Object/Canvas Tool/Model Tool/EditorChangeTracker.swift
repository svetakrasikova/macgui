//
//  EditorChangeTracker.swift
//  macgui
//
//  The editors of the parts of a model (a constant, a random variable, a
//  function, a plate) share one way of closing:
//
//    no changes    Done
//    changes       Discard    Save
//
//  "Changes" means that what the editor shows differs from what the part held
//  when the editor was opened. It is worked out by comparison each time
//  something happens, not kept as a flag, so changing a value and changing it
//  back leaves no changes.
//

import Cocoa

final class EditorChangeTracker: NSObject, NSWindowDelegate {

    private weak var controller: NSViewController?

    /// Whether the part differs from what it held when the editor was opened.
    private let differsFromSnapshot: () -> Bool
    /// Apply what the editor shows to the part. Returns false, having said why, if it cannot be applied.
    private let apply: () -> Bool
    /// Put the part back as it was when the editor was opened.
    private let restore: () -> Void

    private(set) weak var saveButton: NSButton?
    private(set) weak var discardButton: NSButton?

    /// A text field of the editor is being typed in and has not been taken yet.
    private var isTyping = false
    private var isClosing = false

    init(controller: NSViewController, differsFromSnapshot: @escaping () -> Bool, apply: @escaping () -> Bool, restore: @escaping () -> Void) {
        self.controller = controller
        self.differsFromSnapshot = differsFromSnapshot
        self.apply = apply
        self.restore = restore
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var hasChanges: Bool {
        return isTyping || differsFromSnapshot()
    }

    // MARK: - Setting up

    /// Find the two buttons of the editor (whatever the storyboard called them)
    /// and follow everything that can change what the editor shows.
    func begin(saveAction: Selector, discardActions: [Selector]) {
        guard let controller = controller else { return }
        isTyping = false
        isClosing = false
        if saveButton == nil || discardButton == nil {
            for button in EditorChangeTracker.buttons(in: controller.view) {
                guard let action = button.action else { continue }
                if action == saveAction {
                    saveButton = button
                } else if discardActions.contains(action) {
                    discardButton = button
                }
            }
        }
        saveButton?.target = self
        saveButton?.action = #selector(saveOrDone(_:))
        saveButton?.keyEquivalent = "\r"
        discardButton?.target = self
        discardButton?.action = #selector(discard(_:))
        discardButton?.title = "Discard"
        discardButton?.keyEquivalent = ""

        let center = NotificationCenter.default
        center.removeObserver(self)
        center.addObserver(self, selector: #selector(textChanged(_:)), name: NSControl.textDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(textEnded(_:)), name: NSControl.textDidEndEditingNotification, object: nil)
        center.addObserver(self, selector: #selector(somethingChanged(_:)), name: NSMenu.didSendActionNotification, object: nil)
        center.addObserver(self, selector: #selector(somethingChanged(_:)), name: .didUpdateDocument, object: nil)
        refresh()
    }

    /// Call when the editor's window is on screen: its close button then asks about changes too.
    func attachToWindow() {
        controller?.view.window?.delegate = self
        refresh()
    }

    func end() {
        NotificationCenter.default.removeObserver(self)
    }

    private class func buttons(in view: NSView) -> [NSButton] {
        var found: [NSButton] = []
        for subview in view.subviews {
            if let button = subview as? NSButton, !(subview is NSPopUpButton), !(subview is HelpButton) {
                found.append(button)
            }
            found.append(contentsOf: buttons(in: subview))
        }
        return found
    }

    private func isInEditor(_ object: Any?) -> Bool {
        guard let view = object as? NSView, let root = controller?.view else { return false }
        return view.isDescendant(of: root)
    }

    // MARK: - Following changes

    @objc private func textChanged(_ notification: Notification) {
        guard isInEditor(notification.object) else { return }
        isTyping = true
        refresh()
    }

    @objc private func textEnded(_ notification: Notification) {
        guard isInEditor(notification.object) else { return }
        isTyping = false
        refreshSoon()
    }

    @objc private func somethingChanged(_ notification: Notification) {
        refreshSoon()
    }

    /// Changes arrive in bursts, and some before the value they announce is in place.
    func refreshSoon() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refresh), object: nil)
        perform(#selector(refresh), with: nil, afterDelay: 0)
    }

    /// Show Done, or Discard and Save, according to whether there are changes.
    @objc func refresh() {
        guard !isClosing else { return }
        let changed = hasChanges
        saveButton?.title = changed ? "Save" : "Done"
        discardButton?.isHidden = !changed
        controller?.view.window?.isDocumentEdited = changed
    }

    // MARK: - Closing

    /// Save (if there are changes) or Done (if there are none).
    @objc func saveOrDone(_ sender: Any?) {
        guard let controller = controller else { return }
        // take what is being typed
        controller.view.window?.makeFirstResponder(nil)
        isTyping = false
        guard apply() else {
            refresh()
            return
        }
        close()
        NotificationCenter.default.post(name: .didUpdateDocument, object: nil)
    }

    /// Put the part back as it was and close.
    @objc func discard(_ sender: Any?) {
        controller?.view.window?.makeFirstResponder(nil)
        isTyping = false
        restore()
        close()
    }

    /// Escape closes an editor that has no changes; with changes a choice has to be made.
    func escape() {
        if !hasChanges {
            close()
        } else {
            NSSound.beep()
        }
    }

    private func close() {
        guard let controller = controller, !isClosing else { return }
        isClosing = true
        end()
        controller.view.window?.isDocumentEdited = false
        if controller.presentingViewController != nil {
            controller.dismiss(controller)
        } else {
            controller.view.window?.close()
        }
    }

    /// The window's own close button.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isClosing, hasChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes?"
        alert.informativeText = "The changes are lost if you do not save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: saveOrDone(nil)
        case .alertSecondButtonReturn: discard(nil)
        default: break
        }
        return false
    }

    // MARK: - Comparing

    /// Whether two values held by a part of a model are the same.
    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (nil, _), (_, nil): return false
        case let (x as NSObject, y as NSObject): return x === y || x.isEqual(y)
        default: return false
        }
    }
}
