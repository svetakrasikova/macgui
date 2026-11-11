//
//  ReadTree.swift
//  macgui
//
//  A tool that reads the trees of a file, and gives them to the tools
//  connected to it.
//

import Cocoa

class ReadTree: DataTool {

    override var dataToolType: DataTool.DataToolType {
        return .treeData
    }

    /// The name of the file the trees were read from.
    @objc dynamic var fileName: String? {
        didSet { NotificationCenter.default.post(name: .didUpdateDocument, object: self) }
    }

    init(frameOnCanvas: NSRect, analysis: Analysis) {
        super.init(name: ToolType.readtree.rawValue, frameOnCanvas: frameOnCanvas, analysis: analysis)
        self.inlets = []
        self.outlets = [Connector(type: .treedata)]
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        fileName = aDecoder.decodeObject(forKey: "fileName") as? String
    }

    override func encode(with aCoder: NSCoder) {
        super.encode(with: aCoder)
        aCoder.encode(fileName, forKey: "fileName")
    }

    /// Whether the trees have a root of their own.
    var treesAreRooted: Bool {
        return trees.first?.isRooted ?? false
    }

    /// What the tool holds, in a few words.
    var summary: String {
        guard !trees.isEmpty else { return "No trees have been read in." }
        let count = trees.count == 1 ? "1 tree" : "\(trees.count) trees"
        let tips = trees[0].taxonNames.count
        let kind = treesAreRooted ? "rooted" : "unrooted"
        let file = fileName.map { " from \"\($0)\"" } ?? ""
        return "\(count)\(file), \(kind), of \(tips) taxa"
    }

    // MARK: - Reading

    func openFileBrowser() {
        let panel = NSOpenPanel()
        panel.message = "Choose a file of trees (NEXUS, Newick, or trees sampled by RevBayes), or a folder of such files."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.begin { [weak self] result in
            guard let self = self, result == .OK, let url = panel.url else { return }
            if !self.trees.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Do you want to replace the trees currently on this tool?"
                alert.informativeText = "The tool holds \(self.summary). Reading a file replaces them, here and in the tools connected to this one."
                alert.addButton(withTitle: "Replace")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() != .alertFirstButtonReturn { return }
            }
            self.readFromFileURL(url)
        }
    }

    /// Reads the trees of a file away from the main thread, and takes them.
    func readFromFileURL(_ url: URL, completion: ((Error?) -> Void)? = nil) {
        delegate?.startProgressIndicator()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try TreeFileReader.trees(at: url) }
            DispatchQueue.main.async {
                self.delegate?.endProgressIndicator()
                switch result {
                case .success(let trees):
                    self.take(trees, from: url)
                    completion?(nil)
                case .failure(let error):
                    if completion == nil {
                        self.runReadDataAlert(informativeText: error.localizedDescription)
                    }
                    completion?(error)
                }
            }
        }
    }

    /// Reads the trees of a file and takes them, or says why it cannot.
    func read(_ url: URL) throws {
        take(try TreeFileReader.trees(at: url), from: url)
    }

    /// Holds the trees, and gives them to the Tree Sets connected to the
    /// tool, in place of those it gave them before.
    func take(_ newTrees: [Tree], from url: URL?) {
        trees = newTrees
        fileName = url?.lastPathComponent
        for connection in analysis.arrows where connection.from === self {
            (connection.to as? TreeSet)?.replaceTrees(from: self, with: newTrees)
        }
        NotificationCenter.default.post(name: .didUpdateDocument, object: self)
    }
}
