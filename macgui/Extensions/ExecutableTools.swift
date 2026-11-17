//
//  ExecutableTools.swift
//  macgui
//
//  Created by Svetlana Krasikova on 7/13/20.
//  Copyright © 2020 Svetlana Krasikova. All rights reserved.
//

import Foundation

enum ExecutableTool: String {
    case clustal
    case paup
    case mafft
    case tcoffee
    case muscle
    case dialign
    case probcons
}

enum RunBinaryError: Error {
    case noData
    case writeError
    case launchPathError
    /// The program does not align sequences of this kind (PROBCONS aligns proteins only).
    case wrongDataType
}
