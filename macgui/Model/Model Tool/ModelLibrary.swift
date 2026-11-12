//
//  ModelLibrary.swift
//  macgui
//
//  The ready-made models offered in the Model Tool.
//
//  A model of the library is a Rev script with a few lines about it at the
//  top:
//
//      #@ title: GTR + Gamma
//      #@ category: Nucleotide substitution models
//      #@ description: The general time-reversible model ...
//      #@ data: DNA
//      #@ version: 1
//
//  The scripts come with the program, in the folder ModelLibrary of the
//  application. The same folder, put on a web site with its index.json, is a
//  repository: the program asks it for models it does not have, or has an
//  older version of, and keeps those it downloads in its Application Support
//  folder. Where a model is both in the program and downloaded, the higher
//  version is the one offered.
//

import Cocoa
import CryptoKit

/// One model of the library.
struct LibraryModel {

    /// The name of its file, without the extension; what tells models apart.
    let id: String
    var title: String
    var category: String
    var summary: String
    /// The kind of data the model is for (DNA, Protein, ...), if it says.
    var dataType: String
    /// The kind of tree the model has to be given by a Read Tree tool: "rooted"
    /// (with branch lengths) or "time" (branch lengths in units of time). Empty if it needs none.
    var treeKind: String
    var needsTree: Bool { return !treeKind.isEmpty }
    /// Whether the model is of an alignment.
    var needsAlignment: Bool { return dataType.lowercased() != "none" }
    /// The script of a tutorial the model is, as it is written there; empty for a model written for the library.
    var source: String
    /// How many matrices the model is of, if more than one (a model of partitioned data).
    var matrixCount: Int
    var version: Int
    /// The Rev script.
    var text: String
    /// Whether it was downloaded, rather than having come with the program.
    var isDownloaded = false

    /// The lines of a script that say something about it: "#@ key: value".
    static func header(of text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#@") else { continue }
            let body = trimmed.dropFirst(2)
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if fields[key] == nil { fields[key] = value }
        }
        return fields
    }

    /// Letters, digits and a few signs: an id is used as a file name.
    static func isValid(id: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-+")
        return !id.isEmpty && id.count <= 80 && id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Nil if the text does not say what model it is.
    init?(id: String, text: String) {
        guard LibraryModel.isValid(id: id) else { return nil }
        let header = LibraryModel.header(of: text)
        guard let title = header["title"], !title.isEmpty else { return nil }
        self.id = id
        self.title = title
        self.category = header["category"].flatMap { $0.isEmpty ? nil : $0 } ?? "Other models"
        self.summary = header["description"] ?? ""
        self.dataType = header["data"] ?? ""
        self.treeKind = header["tree"] ?? ""
        self.source = header["source"] ?? ""
        self.matrixCount = max(header["matrices"].flatMap { Int($0) } ?? 1, 1)
        self.version = header["version"].flatMap { Int($0) } ?? 1
        self.text = text
    }
}

final class ModelLibrary {

    static let shared = ModelLibrary()

    /// Posted on the main thread when the models of the library have changed.
    static let didChange = Notification.Name("ModelLibraryDidChange")

    /// The address of the repository, unless the user's defaults name another (key ModelLibraryURL).
    static let defaultRepository = "https://revbayes.github.io/models/"

    enum DefaultsKey {
        static let repository = "ModelLibraryURL"
        static let checkAtStartup = "ModelLibraryCheckAtStartup"
    }

    /// The folder of models that comes with the program.
    let bundledFolder: URL?
    /// The folder models are downloaded to.
    let downloadFolder: URL

    private(set) var models: [LibraryModel] = []
    private var availability: [String: Bool] = [:]

    init(bundledFolder: URL? = Bundle.main.url(forResource: "ModelLibrary", withExtension: nil), downloadFolder: URL? = nil) {
        self.bundledFolder = bundledFolder
        if let folder = downloadFolder {
            self.downloadFolder = folder
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
            self.downloadFolder = support.appendingPathComponent("RevBayes/Models", isDirectory: true)
        }
        reload()
    }

    // MARK: - The models

    private static func models(in folder: URL?, downloaded: Bool) -> [LibraryModel] {
        guard let folder = folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var list: [LibraryModel] = []
        for file in files where file.pathExtension.lowercased() == "rev" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  var model = LibraryModel(id: file.deletingPathExtension().lastPathComponent, text: text) else { continue }
            model.isDownloaded = downloaded
            list.append(model)
        }
        return list
    }

    static let categoryOrder = ["Nucleotide substitution models", "Protein substitution models", "Time trees and clocks"]

    /// Read the models again from the two folders.
    func reload() {
        var byID: [String: LibraryModel] = [:]
        for model in ModelLibrary.models(in: bundledFolder, downloaded: false) {
            byID[model.id] = model
        }
        for model in ModelLibrary.models(in: downloadFolder, downloaded: true) {
            // a downloaded model replaces the one that came with the program only if it is newer
            if let present = byID[model.id], present.version >= model.version { continue }
            byID[model.id] = model
        }
        models = byID.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        availability = [:]
    }

    func model(withID id: String) -> LibraryModel? {
        return models.first { $0.id == id }
    }

    /// The models by category: the usual categories first, then any others by name.
    var categories: [(name: String, models: [LibraryModel])] {
        let names = Set(models.map { $0.category })
        let ordered = ModelLibrary.categoryOrder.filter { names.contains($0) }
            + names.subtracting(ModelLibrary.categoryOrder).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return ordered.map { name in (name, models.filter { $0.category == name }) }
    }

    /// Whether the model can be drawn with the RevBayes this program was built
    /// with: a model written for a later RevBayes may use distributions or
    /// functions this one does not have.
    func isAvailable(_ model: LibraryModel) -> Bool {
        if let known = availability[model.id] { return known }
        let imported = RevModelReader(analysis: Analysis(name: "Model library"), matrices: []).read(model.text)
        let available = !imported.nodes.isEmpty && imported.problems.isEmpty
        availability[model.id] = available
        return available
    }

    // MARK: - The repository

    var repositoryURL: URL? {
        let address = UserDefaults.standard.string(forKey: DefaultsKey.repository) ?? ModelLibrary.defaultRepository
        return URL(string: address.hasSuffix("/") ? address : address + "/")
    }

    /// Whether to look for new models when the program starts. On, unless the user turned it off.
    var checksAtStartup: Bool {
        get { return UserDefaults.standard.object(forKey: DefaultsKey.checkAtStartup) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.checkAtStartup) }
    }

    /// The list of models a repository offers (its index.json).
    struct Index: Codable {
        struct Entry: Codable {
            var id: String
            var file: String
            var version: Int
            var sha256: String
        }
        var models: [Entry]
    }

    enum RefreshError: Error, LocalizedError {
        case noRepository
        case notAnIndex
        var errorDescription: String? {
            switch self {
            case .noRepository: return "No address is set for the model repository."
            case .notAnIndex: return "The model repository did not answer with a list of models."
            }
        }
    }

    static func sha256(_ data: Data) -> String {
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Ask the repository for its models and download those that are new, or
    /// newer than the ones here. Returns how many were downloaded. A model
    /// that does not arrive whole, or is not what the index says, is left out.
    @discardableResult
    func refresh(from repository: URL? = nil) async throws -> Int {
        guard let base = repository ?? repositoryURL else { throw RefreshError.noRepository }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)

        func fetch(_ name: String) async throws -> Data {
            guard let url = URL(string: name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name, relativeTo: base) else { throw RefreshError.notAnIndex }
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw RefreshError.notAnIndex }
            return data
        }

        guard let index = try? JSONDecoder().decode(Index.self, from: try await fetch("index.json")) else { throw RefreshError.notAnIndex }

        let present = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0.version) })
        var downloaded = 0
        for entry in index.models {
            // only names of files in the repository's own folder
            guard LibraryModel.isValid(id: entry.id), entry.file == entry.id + ".Rev" else { continue }
            if let version = present[entry.id], version >= entry.version { continue }
            guard let data = try? await fetch(entry.file), data.count < 1_000_000,
                  ModelLibrary.sha256(data) == entry.sha256.lowercased(),
                  let text = String(data: data, encoding: .utf8),
                  LibraryModel(id: entry.id, text: text) != nil else { continue }
            do {
                try FileManager.default.createDirectory(at: downloadFolder, withIntermediateDirectories: true)
                try data.write(to: downloadFolder.appendingPathComponent(entry.file), options: .atomic)
                downloaded += 1
            } catch {
                continue
            }
        }
        if downloaded > 0 {
            await MainActor.run {
                self.reload()
                NotificationCenter.default.post(name: ModelLibrary.didChange, object: self)
            }
        }
        return downloaded
    }

    /// Look for new models without holding anything up; if the repository
    /// cannot be reached, nothing happens.
    func refreshAtStartupIfWanted() {
        guard checksAtStartup, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        Task.detached(priority: .utility) {
            _ = try? await self.refresh()
        }
    }
}

// MARK: - Where the variables are drawn

/// The places of the variables and plates of a model, kept in a Rev script as
/// lines the Rev language passes over:
///
///     #@ node: kappa 120 480
///     #@ plate: i 300 200 100 100
///
struct RevLayout {

    var nodes: [String: NSPoint] = [:]
    var plates: [String: NSRect] = [:]

    var isEmpty: Bool { return nodes.isEmpty && plates.isEmpty }

    init(model: Model, names: [ObjectIdentifier: String]) {
        for node in model.nodes {
            if let name = names[ObjectIdentifier(node)] { nodes[name] = node.frameOnCanvas.origin }
        }
        for plate in model.plates {
            plates[plate.index] = plate.frameOnCanvas
        }
    }

    init(text: String) {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#@") else { continue }
            let words = trimmed.dropFirst(2).split(separator: " ").map(String.init)
            guard let kind = words.first else { continue }
            let numbers = words.dropFirst(2).compactMap { Double($0) }.map { CGFloat($0) }
            if kind == "node:", words.count == 4, numbers.count == 2 {
                nodes[words[1]] = NSPoint(x: numbers[0], y: numbers[1])
            } else if kind == "plate:", words.count == 6, numbers.count == 4, numbers[2] > 0, numbers[3] > 0 {
                plates[words[1]] = NSRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            }
        }
    }

    /// The lines to put in a script.
    func lines(nodeOrder: [String]) -> [String] {
        func whole(_ value: CGFloat) -> String { return String(Int(value.rounded())) }
        var lines: [String] = []
        for name in nodeOrder {
            if let point = nodes[name] { lines.append("#@ node: \(name) \(whole(point.x)) \(whole(point.y))") }
        }
        for (index, frame) in plates.sorted(by: { $0.key < $1.key }) {
            lines.append("#@ plate: \(index) \(whole(frame.minX)) \(whole(frame.minY)) \(whole(frame.width)) \(whole(frame.height))")
        }
        return lines
    }

    /// Put the variables and plates of a model where the layout says.
    /// Returns false, changing nothing, if the layout is not of this model.
    @discardableResult
    func apply(to model: Model) -> Bool {
        var frames: [(ModelNode, NSRect)] = []
        for node in model.nodes {
            guard let name = node.parameterName, let origin = nodes[ModelRevGenerator.identifier(from: name)] else { return false }
            frames.append((node, NSRect(origin: origin, size: node.frameOnCanvas.size)))
        }
        guard model.plates.allSatisfy({ plates[$0.index] != nil }) else { return false }
        for (node, frame) in frames { node.frameOnCanvas = frame }
        for plate in model.plates {
            if let frame = plates[plate.index] { plate.frameOnCanvas = frame }
        }
        return true
    }
}
