//
//  OutgroupChooser.swift
//  macgui
//
//  Choosing the taxa of the outgroup: for an alignment, in the viewer of the
//  tool that holds it, and for a set of trees, on the Tree Set tool.
//

import Cocoa

/// A sheet with the taxa to tick as the outgroup.
class OutgroupChooser: FormSheetController {

    override class var helpAnchor: String? { return "tree-set" }

    private(set) var checkboxes: [NSButton] = []

    /// A view that lays its content out from the top, as a list is read.
    private final class TopDownView: NSView {
        override var isFlipped: Bool { return true }
    }

    /// - Parameter fallback: what the outgroup is if no taxon is ticked ("the first taxon, Human").
    init(taxa: [String], outgroup: [String], explanation: String, fallback: String) {
        super.init(title: "Outgroup", explanation: explanation, width: 420)

        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 4
        list.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        list.translatesAutoresizingMaskIntoConstraints = false
        for taxon in taxa {
            let checkbox = NSButton(checkboxWithTitle: taxon.replacingOccurrences(of: "_", with: " "), target: nil, action: nil)
            checkbox.identifier = NSUserInterfaceItemIdentifier(taxon)
            checkbox.state = outgroup.contains(taxon) ? .on : .off
            checkboxes.append(checkbox)
            list.addArrangedSubview(checkbox)
        }
        let document = TopDownView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(list)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            list.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 380),
            scroll.heightAnchor.constraint(equalToConstant: min(max(CGFloat(taxa.count) * 22 + 14, 80), 260)),
        ])
        rows.addArrangedSubview(scroll)
        let none = NSButton(title: "Clear", target: self, action: #selector(clear(_:)))
        none.controlSize = .small
        let hint = NSTextField(labelWithString: "With none ticked, the outgroup is \(fallback).")
        hint.textColor = .labelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let foot = NSStackView(views: [none, hint])
        foot.spacing = 8
        rows.addArrangedSubview(foot)
    }

    required init?(coder: NSCoder) {
        fatalError("OutgroupChooser is created in code")
    }

    @objc func clear(_ sender: Any?) {
        checkboxes.forEach { $0.state = .off }
    }

    /// The taxa that are ticked, in the order of the list.
    var chosen: [String] {
        return checkboxes.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
    }
}

extension DataMatrix {

    /// The outgroup in a few words, for a button or a line of a sheet.
    var outgroupDescription: String {
        let names = outgroup.map { $0.replacingOccurrences(of: "_", with: " ") }
        let list = names.count <= 3 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
        return hasDefaultOutgroup ? "\(list) (the first taxon)" : list
    }
}
