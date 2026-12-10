//
//  ArrowViewController.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/24/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa
import Darwin

class ArrowViewController: CanvasObjectViewController, ArrowViewDelegate {
    
    enum CodingKeys: String {
       case connection, frame
    }
    private var observers = [NSKeyValueObservation]()
    
    let preferencesManager = (NSApp.delegate as! AppDelegate).preferencesManager
    
    var connection: Connection
    var frame: NSRect
    
    var targetTool: Connectable {
        return connection.to
    }
    var sourceTool: Connectable {
        return connection.from
    }
    
    var color: NSColor {
        let chosen = (NSApp.delegate as? AppDelegate)?.preferencesManager.modelCanvasArrowColor
        return ArrowViewController.color(of: connection.type, modelArrowColor: chosen)
    }

    /// The color of an arrow: that of its kind of connection, but an arrow of the model
    /// canvas (from a parameter to a variable) has the "Arrow Color" of the settings.
    static func color(of type: ConnectorType, modelArrowColor: NSColor?) -> NSColor {
        if type == .modelParameter, let chosen = modelArrowColor { return chosen }
        return Connector.getColor(type: type)
    }
    
    var endPoint: NSPoint {
        get{
            return targetTool.frameOnCanvas.center()
        }
    }
    
    var beginPoint: NSPoint {
        get {
            return sourceTool.frameOnCanvas.center()
        }
    }
    
    private var targetToolFrame: NSRect {
        get {
            return targetTool.frameOnCanvas
        }
    }
    
    var arrowHeadParams: [String: CGFloat] {
        get {
            let end: NSPoint?
            let begin: NSPoint?
            if let targetTool = self.targetTool as? ModelNode, let shape = targetTool.nodeType, shape != PaletteVariable.VariableType.constant {
                end = findCircleIntersection(origin: endPoint, radius: targetToolFrame.size.width/2 + 1, end: beginPoint)
                begin = findCircleIntersection(origin: endPoint, radius: targetToolFrame.size.width/2 + 5, end: beginPoint)
            } else if let targetTool = self.targetTool as? ModelNode, let shape = targetTool.nodeType, shape == PaletteVariable.VariableType.constant {
                let angle = findLineAngle()
                end = findEdgePoint(angle: angle, dimension: targetToolFrame.size.width + 3)
                begin = findEdgePoint(angle: angle, dimension: targetToolFrame.size.width + 5)
            } else  {
                let angle = findLineAngle()
                end = findEdgePoint(angle: angle, dimension: targetToolFrame.size.width)
                begin = findEdgePoint(angle: angle, dimension: targetToolFrame.size.width + 5)
            }
            return [
                "endX": end!.x,
                "endY": end!.y,
                "beginX": begin!.x,
                "beginY": begin!.y,
            ]
        }
    }
    
    init(connection: Connection, frame: NSRect) {
        self.connection = connection
        self.frame = frame
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        connection = coder.decodeObject(forKey: CodingKeys.connection.rawValue) as! Connection
        frame = coder.decodeRect(forKey: CodingKeys.frame.rawValue)
        super.init(coder: coder)
    }
    
    
    override func encode(with coder: NSCoder) {
        coder.encode(connection, forKey: CodingKeys.connection.rawValue)
        coder.encode(frame, forKey: CodingKeys.frame.rawValue)
    }
    
    /// The part of a line from `a` to `b` that lies in a rectangle, as the fractions of the way along
    /// it where it comes in and goes out; nil if it misses the rectangle.
    static func part(ofLineFrom a: NSPoint, to b: NSPoint, in rect: NSRect) -> (from: CGFloat, to: CGFloat)? {
        var from: CGFloat = 0, to: CGFloat = 1
        let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - rect.minX), (dx, rect.maxX - a.x), (-dy, a.y - rect.minY), (dy, rect.maxY - a.y)] {
            if p == 0 {
                if q < 0 { return nil }
            } else {
                let r = q / p
                if p < 0 { from = max(from, r) } else { to = min(to, r) }
            }
        }
        return from <= to ? (from, to) : nil
    }

    /// An arrow's view covers the whole canvas, so that it can be drawn anywhere on it: what a box
    /// dragged on the canvas has to touch is the arrow itself, the line between its two tools where
    /// it shows (not where it runs under them: a box around a tool does not take the arrows of the tool).
    override func isTouched(by box: NSRect) -> Bool {
        let a = beginPoint, b = endPoint
        guard let crossed = ArrowViewController.part(ofLineFrom: a, to: b, in: box) else { return false }
        let leaves = ArrowViewController.part(ofLineFrom: a, to: b, in: sourceTool.frameOnCanvas)?.to ?? 0
        let arrives = ArrowViewController.part(ofLineFrom: a, to: b, in: targetTool.frameOnCanvas)?.from ?? 1
        guard leaves < arrives else { return false }
        return crossed.from < arrives && crossed.to > leaves
    }

    func ownedBy(tool: ToolObject) -> Bool{
        if self.targetTool  === tool || self.sourceTool === tool {
            return true
        }
        return false
    }
    
    func willDeleteView(){
        
        if let targetTool = targetTool as? DataTool, let sourceTool = sourceTool as? DataTool {
            // (a Model Tool keeps the data of the Read Data tools that are still connected to it)
            targetTool.propagateAlignedData(data: targetTool.takesDataOfEveryConnectedTool ? targetTool.alignedDataComingIn(without: sourceTool) : [])
            targetTool.propagateUnalignedData()
            targetTool.propagateNumberData()
            targetTool.propagateTreeData(source: sourceTool, removeSource: true)
        }
        
        if let targetNode = targetTool as? ModelNode, let sourceNode = sourceTool as? ModelNode {
            targetNode.removeNodeFromParameters(sourceNode)
        }
        
        targetTool.removeNeighbor(connectionType: connection.type, linkType: LinkType.inlet)
        sourceTool.removeNeighbor(connectionType: connection.type, linkType: LinkType.outlet)
    }

    func clearSublayers(){
        if let sublayers = view.layer?.sublayers {
            for sublayer in sublayers {
                sublayer.removeFromSuperlayer()
            }
        }
    }
    
    func drawArrow(width: CGFloat, highlight: Bool){
        clearSublayers()
        let arrowLayer = CAShapeLayer()
        arrowLayer.strokeColor = color.cgColor
        arrowLayer.lineWidth = width
        if highlight {
            arrowLayer.shadowOpacity = 0.7
            arrowLayer.shadowRadius = 10.0
        }
        
        let combined = CGMutablePath()
        combined.addPath(createLinePath())
        combined.addPath(createHeadPath(width: width))
        arrowLayer.path = combined
        view.layer?.addSublayer(arrowLayer)
        
    }
    
    
    func updateArrowInLayer(selected: Bool){
        if selected {
           drawArrow(width: 3.0, highlight: true)
        } else {
            drawArrow(width: 2.0, highlight: false)
        }
    }
    
    
    func setClickArea(){
        let path = CGMutablePath()
        path.addLines(between: [beginPoint, endPoint])
        (self.view as! ArrowView).clickArea = path.copy(strokingWithWidth: 15, lineCap: CGLineCap.round, lineJoin: CGLineJoin.round, miterLimit: 1)    }
    
    override func loadView() {
        self.view = ArrowView(frame: frame)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(NSWindowDelegate.windowDidResize(_:)), name: NSWindow.didResizeNotification, object: nil)
        (self.view as! ArrowView).arrowViewDelegate = self
        view.wantsLayer = true
        view.unregisterDraggedTypes()
        drawArrow(width: 2.0, highlight: false)
        setClickArea()
        observeEndPointChanges()
    }
    
    
    override func windowDidResize(_ notification: Notification) {
        if let canvasView = view.superview as? GenericCanvasView {
            view.setFrameSize(canvasView.frame.size)
        }
    }
    
    func observeEndPointChanges(){
        observers = [
            sourceTool.observe(\Connectable.frameOnCanvas, options: [.old, .new]) {tool, change in
                self.view.needsDisplay = true},
            
            targetTool.observe(\Connectable.frameOnCanvas, options: [.old, .new]) {tool, change in
                self.view.needsDisplay = true}] 
    }
    
}

extension ArrowViewController {
    
    func createLinePath() -> CGMutablePath {
        let path = CGMutablePath()
        let endOfLine = CGPoint(x: arrowHeadParams["beginX"]!, y: arrowHeadParams["beginY"]!)
        path.addLines(between: [beginPoint, endOfLine])
        return path
    }
    
    func createHeadPath(width: CGFloat)-> CGPath {
        let end = CGPoint(x: arrowHeadParams["endX"]!, y: arrowHeadParams["endY"]!)
        let begin = CGPoint(x: arrowHeadParams["beginX"]!, y: arrowHeadParams["beginY"]!)
        let path = arrow(from: begin, to: end, tailWidth: 0.0, headWidth: width + 1.5, headLength: 3.0)
        return path
    }
    
    func arrow(from start: CGPoint, to end: CGPoint, tailWidth: CGFloat, headWidth: CGFloat, headLength: CGFloat) -> CGMutablePath {
        let length = hypot(end.x - start.x, end.y - start.y)
        let tailLength = length - headLength
        
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { return CGPoint(x: x, y: y) }
        let points: [CGPoint] = [
            p(0, -tailWidth / 2),
            p(tailLength, -tailWidth / 2),
            p(tailLength, -headWidth / 2),
            p(length, 0),
            p(tailLength, headWidth / 2),
            p(tailLength, tailWidth / 2),
            p(0, tailWidth / 2)
        ]
        
        let cosine = (end.x - start.x) / length
        let sine = (end.y - start.y) / length
        let transform = CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: start.x, ty: start.y)
        
        let path = CGMutablePath()
        path.addLines(between: points, transform: transform)
        path.closeSubpath()
    
        return path
    }
    
    func findEdgePoint(angle: CGFloat, dimension: CGFloat) -> CGPoint {
        let intersection: CGPoint
        
        let xRad = dimension/2
        let yRad = dimension/2
        
        let tangent = tan(angle)
        let y = xRad * CGFloat(tangent)
        
        if abs(y) <= yRad {
        
            if angle < CGFloat.pi / 2 || angle > 3 * CGFloat.pi / 2 {
                intersection = CGPoint(x: xRad, y: y)
            } else {
                intersection = CGPoint(x: -xRad, y: -y)
            }
        } else {

            let x = yRad / CGFloat(tangent)
            
            if angle < CGFloat.pi {
                intersection = CGPoint(x: x, y: yRad)
            } else {
                intersection = CGPoint(x: -x, y: -yRad)
            }
        }
        let convertedIntersection = CGPoint(x: endPoint.x+intersection.x, y: endPoint.y+intersection.y)
        return convertedIntersection
    }
    
    func findCircleIntersection(origin: NSPoint, radius: CGFloat, end: NSPoint) -> CGPoint {
        var vector = NSPoint(x: end.x - origin.x, y: end.y - origin.y)
        let length = sqrt(vector.x*vector.x + vector.y*vector.y)
        guard length > 0 else { return NSZeroPoint }
        vector = NSPoint(x: vector.x/length, y: vector.y/length)
        let intersection = NSPoint(x: origin.x + vector.x*radius, y: origin.y + vector.y*radius)
        return intersection
    }
    
    
    func findLineAngle() -> CGFloat {
        let fromPoint = endPoint
        let toPoint = beginPoint
        let dx: CGFloat = toPoint.x - fromPoint.x
        let dy: CGFloat = toPoint.y - fromPoint.y
        let twoPi = 2 * CGFloat.pi
        let radians = (atan2(dy, dx) + twoPi).truncatingRemainder(dividingBy: twoPi)
        return radians
    }
    
   
    
}
