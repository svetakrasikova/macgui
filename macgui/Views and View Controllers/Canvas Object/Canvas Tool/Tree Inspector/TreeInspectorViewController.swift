//
//  TreeInspectorViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 10/14/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TreeInspectorViewController: NSViewController, iCarouselDelegate, iCarouselDataSource, TreeSetViewDelegate {


    @IBOutlet var Carousel: iCarousel!
    
    let carouselViewBackgroundImage = NSImage(named: "page300x625")

    var trees: [Tree] = []
    
    /// The close-up that is open, if one is.
    private(set) var closeUpWindowController: TreeCloseUpWindowController?
    
    /// The carousel reports clicks on its trees itself: the trees are drawn in
    /// perspective, so a click does not reach the view of a tree directly.
    @objc(carousel:didSelectItemAtIndex:)
    func carousel(_ carousel: iCarousel, didSelectItemAt index: Int) {
        if carousel.lastClickCount == 2, index >= 0, index < trees.count {
            showCloseUp(of: trees[index])
        }
    }
    
    /// Show a large view of one tree, which can be zoomed and scrolled. It is
    /// a sheet on the tree viewer and has to be dismissed before going on.
    @discardableResult
    func showCloseUp(of tree: Tree) -> TreeCloseUpWindowController {
        // one close-up at a time; asking again for the tree that is showing changes nothing
        if let open = closeUpWindowController {
            if open.tree === tree { return open }
            open.dismiss(nil)
        }
        var title = "Tree"
        if let index = trees.firstIndex(where: { $0 === tree }) {
            title = "Tree \(index + 1) of \(trees.count)"
        }
        let controller = TreeCloseUpWindowController(tree: tree, title: title)
        closeUpWindowController = controller
        if let parent = view.window, let sheet = controller.window {
            // nearly as large as the viewer
            let size = NSSize(width: max(parent.frame.width - 40, 480), height: max(parent.frame.height - 80, 360))
            sheet.setContentSize(size)
            controller.fillWindow()     // at its final size before it appears
            controller.treeView.display()  // and already drawn, so that the sheet opens showing this tree
            parent.beginSheet(sheet) { [weak self] _ in
                self?.closeUpWindowController = nil
            }
        } else {
            controller.showWindow(self)
        }
        return controller
    }

    
//    MARK: - iCarouselDataSource
    
    func numberOfItems(in carousel: iCarousel) -> Int {
        return trees.count
    }
    
    func carousel(_ carousel: iCarousel, viewForItemAt index: Int, reusing view: NSView?) -> NSView {

        // a view that has scrolled out of sight is used again for the next tree
        if let treeView = view as? TreeSetView {
            treeView.tree = trees[index]
            treeView.needsDisplay = true
            return treeView
        }
        let treeView = TreeSetView(image: carouselViewBackgroundImage!, tree: trees[index])
        treeView.delegate = self
        return treeView
        
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        guard let inspectorWC = view.window?.windowController as? TreeInspectorWindowController, let trees = inspectorWC.trees else { return }
        self.trees = trees
        Carousel.type = .coverFlow2
        Carousel.reloadData()
        // a quick swipe coasts through several trees before it stops
        Carousel.decelerationRate = 0.95
        Carousel.bounces = true
        
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        Carousel.reloadData()
        Carousel.type = .coverFlow2
    }
    
//  MARK: -- TreeSetViewDelegate
    
    func biggestNameRect(attributes: [NSAttributedString.Key : Any], tree: Tree) -> NSRect {
        var biggestNameRect: NSRect = NSZeroRect
        
        
        for node in tree.tSequence {
            if node.isLeaf {
                let taxonName = TreeSetView.displayName(node.name)
                let attributedString = NSAttributedString(string: taxonName, attributes: attributes)
                let textSize = attributedString.boundingRect(with: NSMakeSize(1e10, 1e10), options: [.usesLineFragmentOrigin], context: nil)
                if textSize.size.width > biggestNameRect.size.width {
                    biggestNameRect.size.width = textSize.size.width
                }
                if textSize.size.height > biggestNameRect.size.height {
                    biggestNameRect.size.height = textSize.size.height
                }
            }
        }
        
        return biggestNameRect
    }
    
    func nodesWithCoordinates(tree: Tree) -> [Node]? {
        
        tree.layOutIfNeeded()
        return tree.tSequence
    }

    
}
