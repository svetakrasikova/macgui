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
    
    /// Which tree is in the middle, and how many there are: "12/500". It sits
    /// just above the top right corner of the tree in the middle.
    let positionLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.textColor = .white
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.alignment = .right
        label.isHidden = true
        return label
    }()
    
    /// The text for the tree in the middle: its number and the number of trees.
    var positionText: String {
        guard !trees.isEmpty else { return "" }
        let current = min(max(Carousel?.currentItemIndex ?? 0, 0), trees.count - 1)
        return "\(current + 1)/\(trees.count)"
    }
    
    /// How much of the picture of a page is clear margin, as fractions of its
    /// size: the page itself does not fill the picture.
    private(set) lazy var pageMargins: (top: CGFloat, right: CGFloat) = {
        guard let image = carouselViewBackgroundImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return (0, 0) }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        guard width > 0, height > 0, bitmap.hasAlpha else { return (0, 0) }
        func isClear(_ x: Int, _ y: Int) -> Bool {
            // the faint shadow around the page is not the page
            return (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) < 0.5
        }
        // rows are counted from the top
        var top = 0
        while top < height && (0..<width).allSatisfy({ isClear($0, top) }) { top += 1 }
        var right = 0
        while right < width && (top..<height).allSatisfy({ isClear(width - 1 - right, $0) }) { right += 1 }
        guard top < height, right < width else { return (0, 0) }
        return (CGFloat(top) / CGFloat(height), CGFloat(right) / CGFloat(width))
    }()
    
    func updatePositionLabel() {
        guard isViewLoaded, let carousel = Carousel else { return }
        if positionLabel.superview == nil {
            positionLabel.wantsLayer = true
            view.addSubview(positionLabel, positioned: .above, relativeTo: carousel)
        }
        positionLabel.stringValue = positionText
        positionLabel.isHidden = trees.isEmpty
        positionLabel.sizeToFit()
        
        // the tree in the middle is centred in the carousel, at its own size;
        // the page it is drawn on is smaller than that, with a clear margin around it
        let treeSize = carousel.currentItemView?.frame.size ?? carouselViewBackgroundImage?.size ?? NSSize(width: 300, height: 625)
        let margins = pageMargins
        let centre = NSPoint(x: carousel.frame.midX, y: carousel.frame.midY)
        let size = positionLabel.frame.size
        // one line of the label's own font between it and the top edge of the page
        let font = positionLabel.font ?? NSFont.systemFont(ofSize: 13)
        let gap = (font.ascender - font.descender + font.leading).rounded(.up)
        let x = centre.x + treeSize.width / 2 - margins.right * treeSize.width - size.width
        let pageTop = treeSize.height / 2 - margins.top * treeSize.height     // above the centre
        var y = view.isFlipped ? centre.y - pageTop - gap - size.height : centre.y + pageTop + gap
        // if the window leaves no room above the tree, the label stays inside the window
        y = min(max(y, view.bounds.minY + 2), view.bounds.maxY - size.height - 2)
        positionLabel.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
    
    @objc(carouselCurrentItemIndexDidChange:)
    func carouselCurrentItemIndexDidChange(_ carousel: iCarousel) {
        updatePositionLabel()
    }
    
    override func viewDidLayout() {
        super.viewDidLayout()
        updatePositionLabel()
    }
    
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
        updatePositionLabel()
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
