//
//  TreeViewOptions.swift
//  macgui
//
//  How the viewers of trees draw them. A viewer and the close-up it opens
//  share one of these; the tool the trees are of keeps what was chosen.
//

import Cocoa

final class TreeViewOptions {

    /// Whether branches are drawn as long as their lengths say.
    var drawsBranchLengths: Bool {
        didSet { if drawsBranchLengths != oldValue { onChange?(self) } }
    }

    /// Called when an option is changed, so that it can be kept.
    var onChange: ((TreeViewOptions) -> Void)?

    init(drawsBranchLengths: Bool = false, onChange: ((TreeViewOptions) -> Void)? = nil) {
        self.drawsBranchLengths = drawsBranchLengths
        self.onChange = onChange
    }

    /// A checkbox for drawing branch lengths to scale.
    static func branchLengthCheckbox(target: AnyObject, action: Selector, onDark: Bool) -> NSButton {
        let box = NSButton(checkboxWithTitle: "Branch lengths to scale", target: target, action: action)
        box.toolTip = "Draw each branch as long as its length says. Without it, every tip is drawn at the same height."
        // drawn for the background it is on, whatever the appearance of the system: white on the
        // dark of the viewer, black on the white of the close-up (and dimmed only when it cannot be used)
        box.appearance = NSAppearance(named: onDark ? .darkAqua : .aqua)
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    /// A round length for a scale bar: about a fifth of the height of the tree.
    static func scaleLength(forHeight height: Double) -> Double {
        guard height > 0, height.isFinite else { return 0 }
        let target = height / 5
        let power = pow(10, floor(log10(target)))
        for step in [5.0, 2.0, 1.0] where step * power <= target { return step * power }
        return power
    }
}
