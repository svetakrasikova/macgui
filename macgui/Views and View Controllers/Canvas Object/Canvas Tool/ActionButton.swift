//
//  InfoButton.swift
//  macgui
//
//  Created by Svetlana Krasikova on 6/27/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ActionButton: NSButton {

    enum ButtonState {
        case idle
        case pressed
        case highlighted
    }
    
    enum ActionButtonType {
        case Info
        case Inspector
        case Default
    }
    
    enum Appearance {
        static let dark = NSColor.darkGray
        static let light = NSColor.lightGray
        static let gray = NSColor.systemGray
        static let clear = NSColor.clear
    }
    
    override var isHidden: Bool {
        didSet {
            if let delegate = self.delegate as? CanvasToolViewController, delegate.isDisplayDataTool() {
                needsLayout = true
            }
        }
        
    }
    
    private let shapeLayer = CAShapeLayer()
    
    var buttonState: ButtonState = .idle { didSet { needsLayout = true } }
    
    var mouseIsInside = false
    
    var labelColor: NSColor? = NSColor.white

    /// Whether the button shows when the pointer is not over it: its letter in grey, which
    /// turns white on a grey disc when the pointer is over it. (Otherwise the letter has the
    /// colour of the label, which on a pale loop is white, and cannot be seen.)
    var isAlwaysVisible = false { didSet { needsLayout = true } }

    /// The colour of the letter, for the state the button is in.
    private var infoColor: NSColor? {
        guard isAlwaysVisible else { return labelColor }
        return buttonState == .idle ? Appearance.gray : NSColor.white
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // what the button shows is drawn when it is laid out, which may have been before it was in a window
        needsLayout = true
    }
    
    var buttonType: ActionButtonType {
        switch tag {
        case 0:
            return .Info
        case 1:
            return .Inspector
        default:
            return .Default
        }
    }
    
    weak var delegate: ActionButtonDelegate?
    
    private var observers = [NSKeyValueObservation]()
    
    func observeDataChange(){
        if let toolVC = self.delegate as? CanvasToolViewController, toolVC.isDisplayDataTool(){
            let tool = toolVC.tool as! DataTool
            self.observers = [
                tool.observe(\DataTool.unalignedDataMatrices, options: [.initial]) {(tool, change) in
                if self.buttonType == .Inspector {
                    guard tool.dataToolType == .matrixData else  { return }
                    if tool.dataMatrices.isEmpty { self.isHidden = true} else { self.isHidden = false }
                    }
                },
                tool.observe(\DataTool.alignedDataMatrices, options: [.initial]) {(tool, change) in
                if self.buttonType == .Inspector {
                    guard tool.dataToolType == .matrixData else  { return }
                    if tool.dataMatrices.isEmpty { self.isHidden = true} else { self.isHidden = false }
                    }
                },
                tool.observe(\DataTool.trees, options: [.initial]) {(tool, change) in
                if self.buttonType == .Inspector {
                    guard tool.dataToolType == .treeData else  { return }
                    if tool.trees.isEmpty { self.isHidden = true} else { self.isHidden = false }
                    }
                },
                tool.observe(\DataTool.numberData.numberLists, options: [.initial]) {(tool, change) in
                if self.buttonType == .Inspector {
                    guard tool.dataToolType == .numberData else  { return }
                    self.isHidden = tool.numberData.isEmpty && tool.numberData.tables.isEmpty
                    }
                },
                tool.observe(\DataTool.numberData.tables, options: [.initial]) {(tool, change) in
                if self.buttonType == .Inspector {
                    guard tool.dataToolType == .numberData else  { return }
                    self.isHidden = tool.numberData.isEmpty && tool.numberData.tables.isEmpty
                    }
                },
            ]
       }
    }
    
    override func mouseEntered(with event: NSEvent) {
        // only for the button's own tracking area: the pointer is over the button itself
        guard event.trackingArea?.owner === self || event.trackingArea == nil && isPointerInside else { return }
        mouseIsInside = true
        buttonState = .highlighted
    }
    
    /// Whether the pointer is over the button now.
    var isPointerInside: Bool {
        guard let window = self.window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    
    /// The pointer has left the tool the button is on, so it is not over the button either.
    func pointerLeftTool() {
        mouseIsInside = false
        buttonState = .idle
    }
    
    override func mouseExited(with event: NSEvent) {
        mouseIsInside = false
        buttonState = .idle
    }

    override func mouseDown(with event: NSEvent) {
        buttonState = .pressed
    }
    
    
    override func mouseUp(with event: NSEvent) {
        if mouseIsInside {
            delegate?.actionButtonClicked(self)
            
        } else {
            buttonState = .idle
        }
    }
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    required init?(coder decoder: NSCoder) {
        super.init(coder: decoder)
        commonInit()
    }
    
    private func commonInit() {
        wantsLayer = true
        observeDataChange()
    }
   
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // one tracking area, the size of the button
        for area in trackingAreas where area.owner === self {
            removeTrackingArea(area)
        }
        self.addTrackingArea(NSTrackingArea(rect: self.bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil))
    }
    override func makeBackingLayer() -> CALayer {
        return shapeLayer
    }
    
    override func layout() {
        super.layout()
        setAppearanceForState()
        shapeLayer.path = CGPath(ellipseIn: bounds, transform: nil)
        switch buttonType {
        case .Info:
            let backingScaleFactor = self.window?.backingScaleFactor ?? 2.0
            shapeLayer.contentsScale = backingScaleFactor * 4
            addInfoLabel(scaleFactor: backingScaleFactor * 4)
        case .Inspector:
            addMagnifierImage()
        default:
            addDefaultImage()
        }
    }
    
    
    /// The layer that shows the letter. There is one, however often the button is laid out.
    private var infoLayer: CATextLayer?

    private func addInfoLabel(scaleFactor: CGFloat) {
        let textLayer = infoLayer ?? CATextLayer()
        infoLayer = textLayer
        textLayer.frame = bounds
        textLayer.contentsScale = scaleFactor
        textLayer.font = "Hoefler Text" as CFTypeRef
        textLayer.foregroundColor = self.infoColor?.cgColor
        textLayer.fontSize = 7 * bounds.height / 8      // in proportion to the button
        textLayer.string = "i"
        textLayer.allowsFontSubpixelQuantization = true
        textLayer.position = bounds.center()
        textLayer.alignmentMode = .center;
        if textLayer.superlayer !== shapeLayer { shapeLayer.addSublayer(textLayer) }
    }
   
    /// The layer that shows the magnifying glass. There is one, however often the button is laid out.
    private var magnifierLayer: CALayer?
    
    private func addMagnifierImage() {
        guard !isHidden else { return }
        let imageLayer = magnifierLayer ?? CALayer()
        if magnifierLayer == nil {
            imageLayer.backgroundColor = NSColor.clear.cgColor
            imageLayer.contentsGravity = .resizeAspect
            shapeLayer.addSublayer(imageLayer)
            magnifierLayer = imageLayer
        }
        let scale = (self.window?.backingScaleFactor ?? 2.0) * 4
        imageLayer.frame = bounds
        imageLayer.contentsScale = scale
        if let image = NSImage(named: "Magnifier") {
            imageLayer.contents = image.layerContents(forContentsScale: scale)
        }
    }
    
    private func addDefaultImage() {
        let imageLayer = CALayer()
        imageLayer.backgroundColor = NSColor.clear.cgColor
        imageLayer.frame = bounds
        imageLayer.contents = NSImage(named: "AppIcon")
        shapeLayer.addSublayer(imageLayer)
    }
    
    private func setAppearanceForState() {
        shapeLayer.strokeColor = nil
        shapeLayer.lineWidth = 0
        if isAlwaysVisible {
            switch buttonState {
            case .pressed: shapeLayer.fillColor = Appearance.dark.cgColor
            case .highlighted: shapeLayer.fillColor = Appearance.gray.cgColor
            case .idle: shapeLayer.fillColor = Appearance.clear.cgColor
            }
            return
        }
        switch buttonState {
        case .pressed:
            shapeLayer.fillColor = (labelColor?.isLight() ?? true) ? Appearance.dark.cgColor : Appearance.gray.cgColor
        case .highlighted:
            shapeLayer.fillColor = (labelColor?.isLight() ?? true) ? Appearance.dark.cgColor : Appearance.light.cgColor
        case .idle:
            shapeLayer.fillColor = Appearance.clear.cgColor
        }
    }
}

protocol ActionButtonDelegate: AnyObject {
    func actionButtonClicked(_ button: ActionButton)
}


