//
//  ReadTaxa.swift
//  macgui
//
//  A tool that reads a table of taxa with their ages (the fossils and the
//  living species of an analysis of dated trees, or sequences sampled at
//  different times), and gives it to the Model Tool connected to it.
//

import Cocoa

/// A taxon with the age it was sampled at, or the range its age lies in.
@objc(TaxonAge)
class TaxonAge: NSObject, NSCoding {

    let name: String
    let minAge: Double
    let maxAge: Double
    /// The species the taxon (an individual that was sampled) is of, if the table says.
    let species: String?

    init(name: String, minAge: Double, maxAge: Double, species: String? = nil) {
        self.name = name
        self.minAge = minAge
        self.maxAge = maxAge
        self.species = species
    }

    func encode(with coder: NSCoder) {
        coder.encode(name, forKey: "name")
        coder.encode(minAge, forKey: "minAge")
        coder.encode(maxAge, forKey: "maxAge")
        if let species = species { coder.encode(species, forKey: "species") }
    }

    required init?(coder: NSCoder) {
        name = coder.decodeObject(forKey: "name") as? String ?? ""
        minAge = coder.decodeDouble(forKey: "minAge")
        maxAge = coder.decodeDouble(forKey: "maxAge")
        species = coder.decodeObject(forKey: "species") as? String
    }

    enum ReadError: LocalizedError {
        case unreadable(String)
        case noHeading(String)
        case badLine(String, Int)
        case noTaxa(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let file): return "The file \"\(file)\" could not be read as text."
            case .noHeading(let file): return "The file \"\(file)\" does not start with the headings of a table of taxa: \"taxon\" and \"age\", or \"taxon\", \"min_age\" and \"max_age\", or \"taxon\" and \"species\"."
            case .badLine(let file, let line): return "Line \(line) of \"\(file)\" does not give a taxon and its age."
            case .noTaxa(let file): return "No taxa were found in the file \"\(file)\"."
            }
        }
    }

    /// The taxa of a table as RevBayes reads it (readTaxonData): a line of
    /// headings, "taxon" with "age" or with "min_age" and "max_age", then a
    /// line for each taxon, the columns separated by tabs or spaces.
    static func table(in text: String, fileName: String = "") throws -> [TaxonAge] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var taxa: [TaxonAge] = []
        var columns: (name: Int, min: Int?, max: Int?, age: Int?, species: Int?)?
        for (number, line) in lines.enumerated() {
            let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "," }).map(String.init)
            guard !fields.isEmpty, !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { continue }
            guard let found = columns else {
                let headings = fields.map { $0.lowercased() }
                guard let name = headings.firstIndex(where: { $0 == "taxon" || $0 == "taxa" || $0 == "name" }) else { throw ReadError.noHeading(fileName) }
                let age = headings.firstIndex(of: "age")
                let min = headings.firstIndex(where: { $0 == "min_age" || $0 == "min" })
                let max = headings.firstIndex(where: { $0 == "max_age" || $0 == "max" })
                // (a table of which species each individual is of may give no ages: they are all of the present)
                let species = headings.firstIndex(of: "species")
                guard age != nil || (min != nil && max != nil) || species != nil else { throw ReadError.noHeading(fileName) }
                columns = (name, min, max, age, species)
                continue
            }
            func value(_ index: Int?) -> Double? {
                guard let index = index, index < fields.count else { return nil }
                return Double(fields[index])
            }
            guard found.name < fields.count else { throw ReadError.badLine(fileName, number + 1) }
            let species = found.species.flatMap { $0 < fields.count ? fields[$0] : nil }
            if let age = value(found.age) {
                taxa.append(TaxonAge(name: fields[found.name], minAge: age, maxAge: age, species: species))
            } else if let low = value(found.min), let high = value(found.max) {
                taxa.append(TaxonAge(name: fields[found.name], minAge: Swift.min(low, high), maxAge: Swift.max(low, high), species: species))
            } else if found.age == nil, found.min == nil, found.max == nil, let species = species {
                taxa.append(TaxonAge(name: fields[found.name], minAge: 0, maxAge: 0, species: species))
            } else {
                throw ReadError.badLine(fileName, number + 1)
            }
        }
        if taxa.isEmpty { throw ReadError.noTaxa(fileName) }
        return taxa
    }

    /// The taxa as a table for RevBayes to read.
    static func tableText(of taxa: [TaxonAge]) -> String {
        // (the species of each, if the table names them; the ages are always written: RevBayes asks for them)
        let hasSpecies = taxa.contains { $0.species != nil }
        var lines = ["taxon" + (hasSpecies ? "\tspecies" : "") + "\tmin_age\tmax_age"]
        for taxon in taxa {
            lines.append(taxon.name + (hasSpecies ? "\t\(taxon.species ?? taxon.name)" : "") + "\t\(taxon.minAge)\t\(taxon.maxAge)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

class ReadTaxa: Connectable {

    /// The taxa that were read.
    @objc dynamic var taxa: [TaxonAge] = [] {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    /// The name of the file they were read from.
    @objc dynamic var fileName: String? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.readtaxa.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = []
        self.outlets = [Connector(type: .taxa)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        taxa = aDecoder.decodeObject(forKey: "taxa") as? [TaxonAge] ?? []
        fileName = aDecoder.decodeObject(forKey: "fileName") as? String
    }

    override func encode(with aCoder: NSCoder) {
        super.encode(with: aCoder)
        aCoder.encode(taxa, forKey: "taxa")
        aCoder.encode(fileName, forKey: "fileName")
    }

    /// How many of the taxa are sampled in the past: fossils, or old samples.
    var pastCount: Int {
        return taxa.filter { $0.maxAge > 0 }.count
    }

    /// What the tool holds, in a few words.
    var summary: String {
        guard !taxa.isEmpty else { return "No taxa have been read in." }
        let file = fileName.map { " from \"\($0)\"" } ?? ""
        // (a table of which species each individual is of)
        let species = Set(taxa.compactMap { $0.species })
        if !species.isEmpty, pastCount == 0 { return "\(taxa.count) taxa\(file), of \(species.count) species" }
        let oldest = taxa.map { $0.maxAge }.max() ?? 0
        return "\(taxa.count) taxa\(file), \(pastCount) of them sampled in the past (the oldest at \(String(format: "%g", oldest)))"
    }

    func openFileBrowser() {
        let panel = NSOpenPanel()
        panel.message = "Choose a table of taxa and their ages: a text file with the headings \"taxon\" and \"age\", or \"taxon\", \"min_age\" and \"max_age\"."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] result in
            guard let self = self, result == .OK, let url = panel.url else { return }
            do {
                try self.read(url)
            } catch {
                NSAlert.runInfoAlert(message: "Problem Reading Taxa", infoText: error.localizedDescription)
            }
        }
    }

    /// Reads the taxa of a file and takes them, or says why it cannot.
    func read(_ url: URL) throws {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw TaxonAge.ReadError.unreadable(url.lastPathComponent)
        }
        taxa = try TaxonAge.table(in: text, fileName: url.lastPathComponent)
        fileName = url.lastPathComponent
    }

    /// A window that lists the taxa and their ages.
    func makeViewer() -> NSWindowController {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 460),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Taxa" + (fileName.map { ": \($0)" } ?? "")
        window.isReleasedWhenClosed = false
        let text = NSTextView()
        text.isEditable = false
        text.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textContainerInset = NSSize(width: 8, height: 8)
        let width = (taxa.map { $0.name.count }.max() ?? 5) + 2
        let hasSpecies = taxa.contains { $0.species != nil }
        var lines = ["taxon".padding(toLength: width, withPad: " ", startingAt: 0) + "youngest    oldest" + (hasSpecies ? "  species" : ""), ""]
        for taxon in taxa {
            lines.append(taxon.name.padding(toLength: width, withPad: " ", startingAt: 0)
                         + String(format: "%8g  %8g", taxon.minAge, taxon.maxAge) + (hasSpecies ? "  \(taxon.species ?? "")" : ""))
        }
        text.string = lines.joined(separator: "\n")
        text.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        window.contentView = scroll
        window.center()
        return NSWindowController(window: window)
    }
}

extension Model {

    /// The Read Taxa tools connected to the Model Tool.
    var taxaSources: [ReadTaxa] {
        return analysis.arrows.filter { $0.to === self && $0.type == .taxa }.compactMap { $0.from as? ReadTaxa }
    }

    /// The taxa with ages given to the model by the Read Taxa tool connected to it.
    /// When nothing gives the model its taxa and it has taxa of its own, they are these: of
    /// the present, like the taxa of a table without ages.
    var inputTaxa: [TaxonAge] {
        let read = taxaSources.flatMap { $0.taxa }
        if read.isEmpty, usesOwnTaxa {
            return ownTaxa.map { TaxonAge(name: $0, minAge: 0, maxAge: 0) }
        }
        return read
    }
}
