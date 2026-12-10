//
//  Loop.swift
//  macgui
//
//  Created by Svetlana Krasikova on 4/9/19.
//  Copyright © 2019 Svetlana Krasikova. All rights reserved.
//

import Cocoa

extension Notification.Name {
    /// Posted by a loop when the pass a run is on changes.
    static let loopRunStateDidChange = Notification.Name("loopRunStateDidChange")
}

@objcMembers

class Loop: ToolObject {
    
    enum CodingKeys: String {
        case outerLoop, embeddedNodes, index, upperRange
    }
  
    var outerLoop: Loop? {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    var embeddedNodes: [Connectable] = [] {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    dynamic var index: String {
        didSet {
            forgetStoppedRun()
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }
    
    dynamic var upperRange: Int = 1 {
        didSet {
            forgetStoppedRun()
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    // MARK: - The count that is typed

    /// The most passes a loop may be given. (A run is laid out pass by pass before it starts.)
    static let mostPasses = 1_000_000

    /// What to type for the count, in words.
    static let countHint = "Enter a whole number from 1 to 1,000,000."

    /// The count that a text gives, if it gives one: a whole number from 1 to the most there may be.
    static func count(from text: String) -> Int? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.range(of: "^[0-9]+$", options: .regularExpression) != nil, let count = Int(typed), count >= 1, count <= mostPasses else { return nil }
        return count
    }

    /// The count typed in the window of the loop (or of a plate of a model) is checked when
    /// the field is left: what is not a count is refused, and the field keeps what was typed.
    override func validateValue(_ ioValue: AutoreleasingUnsafeMutablePointer<AnyObject?>, forKey inKey: String) throws {
        guard inKey == CodingKeys.upperRange.rawValue else { return try super.validateValue(ioValue, forKey: inKey) }
        var count: Int? = nil
        if let text = ioValue.pointee as? String { count = Loop.count(from: text) }
        else if let number = ioValue.pointee as? NSNumber { count = Loop.count(from: number.stringValue) }
        guard let valid = count else {
            throw NSError(domain: "UserInputValidationErrorDomain", code: 0, userInfo: [NSLocalizedDescriptionKey: Loop.countHint])
        }
        ioValue.pointee = NSNumber(value: valid)
    }

    // MARK: - The pass a run is on

    /// Where a run is in the loop. It is not saved with the document.
    enum RunState: Equatable {
        case idle
        /// The run is on this pass, of so many.
        case running(pass: Int, of: Int)
        /// The run was stopped, or failed, on this pass.
        case stopped(pass: Int, of: Int)
    }

    /// Set by the run as it goes through the loop; the loop on the canvas shows it.
    var runState: RunState = .idle {
        didSet {
            if runState != oldValue {
                NotificationCenter.default.post(name: .loopRunStateDidChange, object: self)
            }
        }
    }

    /// A loop that is edited no longer says where the run before stopped.
    private func forgetStoppedRun() {
        if case .stopped = runState { runState = .idle }
    }

    /// What the loop shows on the canvas: its range, or the pass a run is on. `italic` is the
    /// place of the index in the text, which is set in italics.
    func canvasLabel(range: String) -> (text: String, italic: Int) {
        switch runState {
        case .idle:
            return ("\(index) \(Symbol.element.rawValue) \(range)", 0)
        case .running(let pass, let count):
            return ("\(index) = \(pass) of \(count)", 0)
        case .stopped(let pass, let count):
            let before = "stopped at "
            return ("\(before)\(index) = \(pass) of \(count)", before.count)
        }
    }

    /// How much of the loop a run has done: the passes that are complete, of all of them.
    /// Nil when no run is in the loop.
    var runProgress: Double? {
        guard case .running(let pass, let count) = runState, count > 0 else { return nil }
        return Double(pass - 1) / Double(count)
    }

    /// The pass of this loop that a step of a run falls in. The tools of a block of loops
    /// (a loop and those inside it) are run `flatCount` times, the innermost loop turning
    /// fastest; `flatPass` counts those from 1. `inner` is how many times the loops inside
    /// this one are passed through for each of its passes.
    func pass(atFlatPass flatPass: Int, inner: Int) -> Int {
        return ((flatPass - 1) / max(inner, 1)) % max(upperRange, 1) + 1
    }
    
    
    /// The first value of the index: 1, unless the first elements are given
    /// on their own and the loop goes on from them (x[i] from x[i-1], from 2).
    dynamic var lowerRange: Int = 1 {
        didSet {
            NotificationCenter.default.post(name: .didUpdateDocument, object: self)
        }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis, index: String){
        self.index = index
        super.init(name: ToolType.loop.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
    }
    
    
    override func encode(with coder: NSCoder) {
        coder.encode(outerLoop, forKey: CodingKeys.outerLoop.rawValue)
        coder.encode(embeddedNodes, forKey: CodingKeys.embeddedNodes.rawValue)
        coder.encode(index, forKey: CodingKeys.index.rawValue)
        coder.encode(upperRange, forKey: CodingKeys.upperRange.rawValue)
        coder.encode(lowerRange, forKey: "lowerRange")
        super.encode(with: coder)
    }
    
    required init?(coder decoder: NSCoder) {
        outerLoop = decoder.decodeObject(forKey: CodingKeys.outerLoop.rawValue) as? Loop
        embeddedNodes = decoder.decodeObject(forKey: CodingKeys.embeddedNodes.rawValue) as? [Connectable] ?? []
        index = decoder.decodeObject(forKey: CodingKeys.index.rawValue) as? String ?? "i"
        upperRange = decoder.decodeInteger(forKey: CodingKeys.upperRange.rawValue)
        lowerRange = max(decoder.decodeInteger(forKey: "lowerRange"), 1)     // (a document from before has none)
        super.init(coder: decoder)
    }
    
    func indexPath() -> String {
        var path = index
        if let outerLoop = self.outerLoop {
            path = outerLoop.indexPath() + path
            return path
        } else {
            return path
        }
    }
    
    func embedLevel() -> Int {
        guard let outerLoop = outerLoop else { return 0 }
        return outerLoop.embedLevel() + 1
    }
    
    func updateOuterLoop(_ loop: Loop?) {
        if let newOuterloop = loop {
            if outerLoop !==  newOuterloop {
                outerLoop =  newOuterloop
            }
        } else {
            outerLoop = nil
        }

    }
    
    func addEmbeddedNode(_ node: Connectable){
        if embeddedNodes.firstIndex(of: node) == nil {
            embeddedNodes.append(node)
        }
    }
    
    func removeEmbeddedNode(_ node: Connectable) {
        if let index = embeddedNodes.firstIndex(of: node) {
            embeddedNodes.remove(at: index)
        }
    }
    
    func contains(node: Connectable) -> Bool {
        return embeddedNodes.contains(node)
    }

}
