//
//  ConnectorItemArrowView.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/2/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ConnectorItemArrowView: ConnectorItemView {

    private let arrowLayer = CAShapeLayer()

    /// Whether an arrow is joined to the connector and it can take no other: it is drawn faint.
    var isTaken = false { didSet { if isTaken != oldValue { setAppearanceForState() } } }
    static let takenOpacity: CGFloat = 0.3
    
    override func layout() {
        super.layout()
        setAppearanceForState()
    }
    
    /// Draw the connector: in the color and the shape of its kind.
    func drawArrow(type: ConnectorType) {
        connectorType = type
        connectionColor = Connector.getColor(type: type)
        arrowLayer.strokeColor = NSColor.darkGray.cgColor
        arrowLayer.lineWidth = 0.5
        arrowLayer.path = Connector.path(of: Connector.describe(type: type).shape, in: CGRect(origin: .zero, size: frame.size))
        shapeLayer.addSublayer(arrowLayer)
        setAppearanceForState()
    }
    
    private func setAppearanceForState() {
        switch state {
        case .source:
            arrowLayer.fillColor = NSColor.gray.cgColor
        case .target:
            arrowLayer.fillColor = NSColor.gray.cgColor
        default:
            arrowLayer.fillColor = (isTaken ? connectionColor?.withAlphaComponent(ConnectorItemArrowView.takenOpacity) : connectionColor)?.cgColor
        }
    }
}
