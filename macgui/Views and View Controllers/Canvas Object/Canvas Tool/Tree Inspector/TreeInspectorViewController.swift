//
//  TreeInspectorViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 10/14/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class TreeInspectorViewController: NSViewController, iCarouselDelegate, iCarouselDataSource, TreeSetViewDelegate, NSComboBoxDataSource, NSComboBoxDelegate {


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
    
    // MARK: - Going to a tree by its number
    
    /// In the top right corner of the window: type the number of a tree, or
    /// choose it from the list, to bring that tree to the middle.
    let treeSelector: NSComboBox = {
        let box = NSComboBox()
        box.usesDataSource = true       // the numbers are made as they are asked for, however many trees there are
        box.completes = false
        box.numberOfVisibleItems = 14
        box.alignment = .right
        box.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        box.toolTip = "Go to a tree: type its number, or choose it from the list. Trees of several runs of a chain are numbered by run: 2:15 is tree 15 of run 2."
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }()
    
    let treeSelectorLabel: NSTextField = {
        let label = NSTextField(labelWithString: "Go to tree:")
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    // MARK: - Options

    /// How the trees are drawn; those of the window, kept by the tool.
    var options: TreeViewOptions {
        return (view.window?.windowController as? TreeInspectorWindowController)?.options ?? fallbackOptions
    }
    private let fallbackOptions = TreeViewOptions()

    /// In the top left corner of the window.
    private(set) lazy var branchLengthBox: NSButton = TreeViewOptions.branchLengthCheckbox(target: self, action: #selector(branchLengthsToggled(_:)), onDark: true)

    private func installOptions() {
        guard let carousel = Carousel else { return }
        if branchLengthBox.superview == nil {
            view.addSubview(branchLengthBox, positioned: .above, relativeTo: carousel)
            NSLayoutConstraint.activate([
                branchLengthBox.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
                branchLengthBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            ])
        }
        branchLengthBox.state = options.drawsBranchLengths ? .on : .off
        let any = trees.first?.hasBranchLengths ?? false
        branchLengthBox.isEnabled = any
        branchLengthBox.isHidden = trees.isEmpty
        if !any { branchLengthBox.toolTip = "These trees have no branch lengths." }
    }

    @objc func branchLengthsToggled(_ sender: NSButton) {
        setDrawsBranchLengths(sender.state == .on)
    }

    /// Draw the branches by their lengths, or all tips at one height; the choice is kept.
    func setDrawsBranchLengths(_ flag: Bool) {
        options.drawsBranchLengths = flag
        branchLengthBox.state = flag ? .on : .off
        for tree in drawnTrees.values { tree.drawsBranchLengths = flag }
        // The trees in sight are drawn again where they are. (The carousel is
        // not asked to load them anew: it takes its views away to do that, and
        // puts them back only when it is next scrolled.)
        redrawVisibleTrees()
        closeUpWindowController?.setDrawsBranchLengths(flag)
    }

    /// Draw again the trees the carousel is showing, as the viewer is now set.
    func redrawVisibleTrees() {
        guard let carousel = Carousel else { return }
        for case let treeView as TreeSetView in carousel.visibleItemViews {
            treeView.tree.drawsBranchLengths = options.drawsBranchLengths
            treeView.needsDisplay = true
            treeView.displayIfNeeded()
        }
    }

    private func installTreeSelector() {
        guard treeSelector.superview == nil, let carousel = Carousel else { return }
        treeSelector.dataSource = self
        treeSelector.delegate = self
        treeSelector.target = self
        treeSelector.action = #selector(treeNumberEntered(_:))
        view.addSubview(treeSelector, positioned: .above, relativeTo: carousel)
        view.addSubview(treeSelectorLabel, positioned: .above, relativeTo: carousel)
        NSLayoutConstraint.activate([
            treeSelector.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            treeSelector.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            treeSelector.widthAnchor.constraint(equalToConstant: 104),
            treeSelectorLabel.trailingAnchor.constraint(equalTo: treeSelector.leadingAnchor, constant: -8),
            treeSelectorLabel.centerYAnchor.constraint(equalTo: treeSelector.centerYAnchor),
        ])
    }
    
    /// Show in the selector the number of the tree in the middle.
    private func updateTreeSelector() {
        treeSelector.isHidden = trees.isEmpty
        treeSelectorLabel.isHidden = trees.isEmpty
        guard !trees.isEmpty, let carousel = Carousel else { return }
        // (not while the user is typing a number in it)
        if treeSelector.currentEditor() == nil || view.window?.firstResponder !== treeSelector.currentEditor() {
            treeSelector.stringValue = treeLabel(at: min(max(carousel.currentItemIndex, 0), trees.count - 1))
        }
    }

    /// How a tree is named in the selector: its number, or, among trees of several runs of a
    /// chain, its run and its number in that run ("2:15").
    func treeLabel(at index: Int) -> String {
        if let place = runPlace(ofTreeAt: index) { return "\(place.run):\(place.place)" }
        return "\(index + 1)"
    }

    /// The number (from 1) of the tree that is named so: "15", or "2:15" for tree 15 of run 2.
    func treeNumber(named text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 1, let number = parts[0] { return number }
        guard parts.count == 2, let run = parts[0], let place = parts[1],
              let index = (view.window?.windowController as? TreeInspectorWindowController)?.indexOfRunPlace?(run, place) else { return nil }
        return index + 1
    }
    
    /// Bring a tree to the middle, by its number (counted from 1). A number
    /// past either end goes to that end. Returns the number it went to.
    @discardableResult
    func goToTree(number: Int) -> Int {
        guard !trees.isEmpty, let carousel = Carousel else { return 0 }
        let index = min(max(number, 1), trees.count) - 1
        // a short way is scrolled, so that the eye can follow; a long way is jumped
        carousel.scrollToItem(at: index, animated: abs(index - carousel.currentItemIndex) <= 12)
        treeSelector.stringValue = treeLabel(at: index)
        updatePositionLabel()
        return index + 1
    }
    
    /// A number was typed and Return pressed, or a number was chosen from the list.
    @objc func treeNumberEntered(_ sender: Any?) {
        let text = treeSelector.stringValue.trimmingCharacters(in: .whitespaces)
        if let number = treeNumber(named: text) {
            goToTree(number: number)
        } else {
            // not a number: put back the tree that is showing
            NSSound.beep()
            treeSelector.stringValue = treeLabel(at: min(max(Carousel.currentItemIndex, 0), max(trees.count - 1, 0)))
        }
        view.window?.makeFirstResponder(Carousel)
    }
    
    func numberOfItems(in comboBox: NSComboBox) -> Int {
        return trees.count
    }
    
    func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
        return treeLabel(at: index)
    }
    
    func comboBox(_ comboBox: NSComboBox, indexOfItemWithStringValue string: String) -> Int {
        guard let number = treeNumber(named: string), number >= 1, number <= trees.count else { return NSNotFound }
        return number - 1
    }
    
    func comboBoxSelectionDidChange(_ notification: Notification) {
        let index = treeSelector.indexOfSelectedItem
        if index >= 0 { goToTree(number: index + 1) }
    }
    
    /// The trees as they are drawn (rooted as the tool says), worked out as they are come to.
    private var drawnTrees: [ObjectIdentifier: Tree] = [:]
    
    /// The tree to draw for a tree of the list.
    func drawn(_ tree: Tree) -> Tree {
        let made: Tree
        if let known = drawnTrees[ObjectIdentifier(tree)] {
            made = known
        } else {
            let display = (view.window?.windowController as? TreeInspectorWindowController)?.displayTree
            made = display?(tree) ?? tree
            drawnTrees[ObjectIdentifier(tree)] = made
        }
        // with its branches by their lengths, or not, as the viewer is set
        made.drawsBranchLengths = options.drawsBranchLengths
        return made
    }
    
    /// The color of the number of a tree that is in the burn-in.
    static let burninColor = NSColor(white: 0.55, alpha: 1.0)
    
    /// Whether the tree in the middle is in the burn-in of its run.
    var currentTreeIsBurnin: Bool {
        guard !trees.isEmpty, let carousel = Carousel,
              let isBurnin = (view.window?.windowController as? TreeInspectorWindowController)?.isBurnin else { return false }
        return isBurnin(min(max(carousel.currentItemIndex, 0), trees.count - 1))
    }
    
    /// Whether the tree in the middle is of a run that the Tree Set does not pass on.
    var currentTreeIsLeftOut: Bool {
        guard !trees.isEmpty, let carousel = Carousel,
              let isLeftOut = (view.window?.windowController as? TreeInspectorWindowController)?.isLeftOut else { return false }
        return isLeftOut(min(max(carousel.currentItemIndex, 0), trees.count - 1))
    }

    /// Which run of a chain a tree is of, and where in it, if the trees are of several runs.
    func runPlace(ofTreeAt index: Int) -> (run: Int, place: Int, length: Int)? {
        return (view.window?.windowController as? TreeInspectorWindowController)?.runPlace?(index)
    }

    /// The text for the tree in the middle: its number and the number of trees; with trees of
    /// several runs, the run and its number in that run.
    var positionText: String {
        guard !trees.isEmpty else { return "" }
        let current = min(max(Carousel?.currentItemIndex ?? 0, 0), trees.count - 1)
        if let place = runPlace(ofTreeAt: current) { return "Run \(place.run): \(place.place)/\(place.length)" }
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
        // the number of a tree of the burn-in is gray
        // (and that of a tree of a run that is not passed on)
        let inBurnin = currentTreeIsBurnin, leftOut = currentTreeIsLeftOut
        positionLabel.textColor = inBurnin || leftOut ? TreeInspectorViewController.burninColor : .white
        positionLabel.toolTip = leftOut ? "This tree is of a run that the Tree Set tool does not pass on: another run was chosen there."
            : (inBurnin ? "This tree is in the burn-in set on the Tree Set tool: it is not passed on to a Tree Set Summary tool." : nil)
        positionLabel.sizeToFit()
        
        // the tree in the middle is centered in the carousel, at its own size;
        // the page it is drawn on is smaller than that, with a clear margin around it
        let treeSize = carousel.currentItemView?.frame.size ?? carouselViewBackgroundImage?.size ?? NSSize(width: 300, height: 625)
        let margins = pageMargins
        // (worked out in the view the label is in, which is not always the one the carousel is in:
        // the window's help button puts a holder around the carousel)
        let host = positionLabel.superview ?? view
        let center = host.convert(NSPoint(x: carousel.bounds.midX, y: carousel.bounds.midY), from: carousel)
        let size = positionLabel.frame.size
        // one line of the label's own font between it and the top edge of the page
        let font = positionLabel.font ?? NSFont.systemFont(ofSize: 13)
        let gap = (font.ascender - font.descender + font.leading).rounded(.up)
        let x = center.x + treeSize.width / 2 - margins.right * treeSize.width - size.width
        let pageTop = treeSize.height / 2 - margins.top * treeSize.height     // above the center
        var y = host.isFlipped ? center.y - pageTop - gap - size.height : center.y + pageTop + gap
        // if the window leaves no room above the tree, the label stays inside the window
        y = min(max(y, host.bounds.minY + 2), host.bounds.maxY - size.height - 2)
        positionLabel.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
    
    @objc(carouselCurrentItemIndexDidChange:)
    func carouselCurrentItemIndexDidChange(_ carousel: iCarousel) {
        updatePositionLabel()
        updateTreeSelector()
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
        let shown = drawn(tree)
        if let open = closeUpWindowController {
            if open.tree === shown { return open }
            open.dismiss(nil)
        }
        var title = "Tree"
        if let index = trees.firstIndex(where: { $0 === tree }) {
            title = "Tree \(index + 1) of \(trees.count)"
            if let place = runPlace(ofTreeAt: index) { title = "Run \(place.run), tree \(place.place) of \(place.length)" }
            if abs(tree.weight - 1) > 1e-9 { title += String(format: " (weight %.3g)", tree.weight) }
        }
        let controller = TreeCloseUpWindowController(tree: shown, title: title, options: options)
        // (the option is changed in the close-up: the small trees behind it follow, not only
        // those that are scrolled to later)
        controller.onDrawsBranchLengthsChosen = { [weak self] flag in self?.setDrawsBranchLengths(flag) }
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

    
    // MARK: - Following a tool that is being given more trees

    private var treesWaiting: [Tree]?

    /// The tool has other trees than are shown: usually the same ones and more, as a chain that is
    /// running samples them. The tree in the middle stays in the middle, wherever it now is in
    /// the list. While the trees are being moved (swiped, or coasting) nothing is changed; the
    /// new list is taken when they come to rest.
    func show(moreTrees new: [Tree]) {
        guard isViewLoaded, let carousel = Carousel else {
            trees = new
            return
        }
        if carousel.isDragging || carousel.isDecelerating || carousel.isScrolling {
            treesWaiting = new
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showTreesThatWaited), object: nil)
            perform(#selector(showTreesThatWaited), with: nil, afterDelay: 0.3)
            return
        }
        treesWaiting = nil
        let old = trees
        guard new.count != old.count || new.last !== old.last || new.first !== old.first else { return }
        let middle = old.isEmpty ? 0 : min(max(carousel.currentItemIndex, 0), old.count - 1)
        // where the tree in the middle is now: trees are only ever added, so it is where it was or further on
        var index: Int?
        if !old.isEmpty, middle < new.count {
            index = new[middle...].firstIndex { $0 === old[middle] }
        }
        trees = new
        if index == nil {
            // other trees altogether (the analysis was run again): from the start, with nothing kept
            drawnTrees = [:]
        }
        let target = min(index ?? 0, max(new.count - 1, 0))
        // If the trees in sight are where they were, and the end of the list is out of sight, the
        // carousel only needs to know that there are more: nothing is drawn again.
        let shown = (carousel.indexesForVisibleItems as? [NSNumber])?.map { $0.intValue } ?? []
        let unmoved = index == middle && !shown.isEmpty && shown.allSatisfy { $0 < old.count && $0 < new.count && old[$0] === new[$0] }
        if unmoved, let last = shown.max(), last + 4 < old.count {
            carousel.setValue(NSNumber(value: new.count), forKey: "numberOfItems")
        } else {
            carousel.reloadData()
            if new.count > 0 { carousel.scrollToItem(at: target, animated: false) }
            // (the carousel takes its views away to load them anew, and puts them back when it is laid out)
            carousel.resizeSubviews(withOldSize: carousel.bounds.size)
        }
        treeSelector.noteNumberOfItemsChanged()
        installOptions()
        updatePositionLabel()
        updateTreeSelector()
    }

    @objc private func showTreesThatWaited() {
        if let waiting = treesWaiting { show(moreTrees: waiting) }
    }

//    MARK: - iCarouselDataSource
    
    func numberOfItems(in carousel: iCarousel) -> Int {
        return trees.count
    }
    
    func carousel(_ carousel: iCarousel, viewForItemAt index: Int, reusing view: NSView?) -> NSView {

        // a view that has scrolled out of sight is used again for the next tree
        if let treeView = view as? TreeSetView {
            treeView.tree = drawn(trees[index])
            treeView.needsDisplay = true
            return treeView
        }
        let treeView = TreeSetView(image: carouselViewBackgroundImage!, tree: drawn(trees[index]))
        treeView.delegate = self
        return treeView
        
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
        guard let inspectorWC = view.window?.windowController as? TreeInspectorWindowController, let trees = inspectorWC.trees else { return }
        self.trees = trees
        drawnTrees = [:]
        Carousel.type = .coverFlow2
        Carousel.reloadData()
        // a quick swipe coasts through several trees before it stops
        Carousel.decelerationRate = 0.95
        Carousel.bounces = true
        installTreeSelector()
        installOptions()
        treeSelector.reloadData()
        updatePositionLabel()
        updateTreeSelector()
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
