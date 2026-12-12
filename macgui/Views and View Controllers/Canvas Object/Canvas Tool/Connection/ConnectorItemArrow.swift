//
//  ConnectorItem.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/21/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

class ConnectorItemArrow: ConnectorItem {
    
    override var connector: Connector? {
        didSet{
            guard isViewLoaded else { return }
            if let type = connector?.type {
                if let view = self.view as? ConnectorItemArrowView {
                    view.isTaken = connector?.isConnected == true
                    view.drawArrow(type: type)
                }
            }
        }
    }
    
}
