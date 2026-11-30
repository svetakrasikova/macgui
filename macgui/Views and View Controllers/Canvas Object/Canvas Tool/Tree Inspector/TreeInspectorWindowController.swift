//
//  TreeInspectorWindowController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 10/14/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TreeInspectorWindowController: NSWindowController {
    
    
    let verticalCoverage: CGFloat = 0.95
    let widthToHeightRatio: CGFloat = 0.75
    var trees: [Tree]?
    /// Says of a tree, by its place in the list, whether it is in the burn-in of its run.
    var isBurnin: ((Int) -> Bool)?
    /// Says of a tree whether it is of a run the Tree Set does not pass on.
    var isLeftOut: ((Int) -> Bool)?
    /// Says of a tree which run of a chain it is of, where it is in that run, and how long the run is (if there are several runs).
    var runPlace: ((Int) -> (run: Int, place: Int, length: Int)?)?
    /// Gives the place in the list of the tree at a place in a run (both from 1).
    var indexOfRunPlace: ((Int, Int) -> Int?)?
    /// Gives the tree to draw for a tree of the list: the tree rooted as it is to be shown.
    var displayTree: ((Tree) -> Tree)?
    /// How the trees are drawn.
    var options = TreeViewOptions()
    /// The watch kept on the tool whose trees are shown, while it is being given more of them.
    var treesObservation: NSKeyValueObservation?
    private var changeIsPending = false

    /// The tool has other trees than it had (a chain that is running has sampled more): show them,
    /// with the tree that is in the middle still in the middle. What the tool does to its list in
    /// one go (taking the old ones out, putting the new ones in) is seen once, when it is done.
    func treesMayHaveChanged(_ current: @escaping () -> (trees: [Tree], isBurnin: ((Int) -> Bool)?)) {
        guard !changeIsPending else { return }
        changeIsPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.changeIsPending = false
            let now = current()
            self.trees = now.trees
            self.isBurnin = now.isBurnin
            (self.contentViewController as? TreeInspectorViewController)?.show(moreTrees: now.trees)
        }
    }

    var toolType: String? {
        didSet {
            self.window?.title = (toolType ?? "Tree") + " Viewer"
        }
    }
    
    override func windowDidLoad() {
        super.windowDidLoad()
        adjustFrame(verticalCoverage: verticalCoverage, widthToHeightRatio: widthToHeightRatio)
    }
    
    func adjustFrame(verticalCoverage: CGFloat, widthToHeightRatio: CGFloat) {
        if let screenRect: NSRect = NSScreen.main?.visibleFrame, var frame = window?.frame {
            let height = screenRect.size.height * verticalCoverage
            frame.size.height = screenRect.size.height * verticalCoverage
            frame.size.width = height  * widthToHeightRatio
            window?.setFrame(frame, display: true)
        }
    }

}
