//
//  NumberData.swift
//  macgui
//
//  Created by Svetlana Krasikova on 5/7/21.
//  Copyright © 2021 Svetlana Krasikova. All rights reserved.
//

import Cocoa


/// A table of numbers read from a file: rows of numbers separated by commas,
/// tabs or spaces, as RevBayes reads with readDataDelimitedFile. A model reads
/// such a table by the name of its file.
@objc(NumberTable)
class NumberTable: NSObject, NSCoding {

    /// The name of the file the table was read from.
    let fileName: String
    /// The titles of the columns, if the file has a first line of them.
    let header: [String]
    let rows: [[Double]]

    init(fileName: String, header: [String] = [], rows: [[Double]]) {
        self.fileName = fileName
        self.header = header
        self.rows = rows
    }

    /// The table of a text; nil if it is not rows of numbers (after a first line of titles, if there is one).
    convenience init?(text: String, fileName: String) {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { String($0) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
        guard !lines.isEmpty else { return nil }
        func cells(_ line: String) -> [String] {
            let separators: CharacterSet = line.contains(",") ? [","] : (line.contains("\t") ? ["\t"] : .whitespaces)
            return line.components(separatedBy: separators).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        var header: [String] = []
        var rows: [[Double]] = []
        for (index, line) in lines.enumerated() {
            let parts = cells(line)
            let numbers = parts.compactMap { Double($0) }
            if numbers.count == parts.count, !parts.isEmpty {
                rows.append(numbers)
            } else if index == 0 {
                header = parts
            } else if line.contains(","), !header.isEmpty, parts.count == header.count, !numbers.isEmpty {
                // a table with a column of words among its numbers (the folder of each time slice, beside
                // its ages): the words are not numbers, and the numbers stay in their columns
                rows.append(parts.map { Double($0) ?? .nan })
            } else {
                return nil
            }
        }
        guard !rows.isEmpty else { return nil }
        self.init(fileName: fileName, header: header, rows: rows)
    }

    func encode(with coder: NSCoder) {
        coder.encode(fileName, forKey: "fileName")
        coder.encode(header, forKey: "header")
        coder.encode(rows.map { $0.map { NSNumber(value: $0) } }, forKey: "rows")
    }

    required init?(coder: NSCoder) {
        fileName = coder.decodeObject(forKey: "fileName") as? String ?? ""
        header = coder.decodeObject(forKey: "header") as? [String] ?? []
        rows = (coder.decodeObject(forKey: "rows") as? [[NSNumber]] ?? []).map { $0.map { $0.doubleValue } }
    }
}

/// The features of the regions of a biogeographic analysis, as RevBayes reads
/// with readRegionalFeatures: a summary file with a line for each feature
/// (which time slice it is of, its number, whether it is of each region
/// ("within") or of each pair of regions ("between"), whether it is of kinds
/// ("categorical") or of amounts ("quantitative"), and the file it is in), and
/// those files. The files are kept as they are: RevBayes reads them when the
/// analysis runs.
@objc(RegionalFeatures)
class RegionalFeatures: NSObject, NSCoding {

    struct Feature {
        let time: Int
        let index: Int
        let relationship: String
        let type: String
        /// The file as the summary names it, and under the folder of the summary.
        let path: String
        let name: String
        /// What the file says.
        let text: String
    }

    /// The name of the summary file.
    let fileName: String
    let features: [Feature]

    /// The folder the files are written to for a model to read, beside its other data, and the summary in it.
    static let folderName = "features"
    static let summaryName = "feature_summary.csv"
    /// In the lines a model keeps for reading the features: where the summary is, and how many time slices there are.
    static let pathPlaceholder = "@features@"
    static let timesPlaceholder = "@times@"

    init(fileName: String, features: [Feature]) {
        self.fileName = fileName
        self.features = features
    }

    /// Whether a text is the summary file of regional features, by the titles of its columns.
    static func isSummary(_ text: String) -> Bool {
        let first = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map { String($0).lowercased() } ?? ""
        return first.contains("feature_path") && first.contains("feature_relationship") && first.contains("feature_type")
    }

    enum ReadError: LocalizedError {
        case notASummary
        case fileNotFound(String)
        var errorDescription: String? {
            switch self {
            case .notASummary: return "The file is not a summary of regional features."
            case .fileNotFound(let path):
                return "The summary names the file \(path), which could not be read. Choose the folder that holds the summary and the files it names."
            }
        }
    }

    /// The features of a summary file, with the files it names. The summary names them from wherever
    /// the script was run ("./data/hawaii/time1/cw_feature1.csv"): each is looked for under the folder
    /// of the summary, by as much of the end of its path as is there.
    convenience init(summary url: URL) throws {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              RegionalFeatures.isSummary(text) else { throw ReadError.notASummary }
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { String($0) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        func cells(_ line: String) -> [String] {
            let separator: Character = line.contains(",") ? "," : "\t"
            return line.split(separator: separator, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let titles = cells(lines[0]).map { $0.lowercased() }
        func column(_ title: String) -> Int? { return titles.firstIndex(of: title) }
        guard let timeAt = column("time_index"), let indexAt = column("feature_index"), let relationshipAt = column("feature_relationship"),
              let typeAt = column("feature_type"), let pathAt = column("feature_path") else { throw ReadError.notASummary }
        let folder = url.deletingLastPathComponent()
        var features: [Feature] = []
        for line in lines.dropFirst() {
            let parts = cells(line)
            guard parts.count > max(timeAt, indexAt, relationshipAt, typeAt, pathAt), let time = Int(parts[timeAt]), let index = Int(parts[indexAt]) else { continue }
            let path = parts[pathAt]
            let components = path.split(separator: "/").map { String($0) }.filter { $0 != "." && $0 != ".." }
            var found: (name: String, text: String)?
            for start in components.indices {
                let name = components[start...].joined(separator: "/")
                if let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    found = (name, text)
                    break
                }
            }
            guard let file = found else { throw ReadError.fileNotFound(path) }
            features.append(Feature(time: time, index: index, relationship: parts[relationshipAt].lowercased(), type: parts[typeAt].lowercased(),
                                    path: path, name: file.name, text: file.text))
        }
        guard !features.isEmpty else { throw ReadError.notASummary }
        self.init(fileName: url.lastPathComponent, features: features)
    }

    /// How many time slices the features are of.
    var times: Int { return features.map { $0.time }.max() ?? 0 }

    /// How many features there are of a kind in a time slice.
    func count(relationship: String, type: String, time: Int) -> Int {
        return features.filter { $0.relationship == relationship.lowercased() && $0.type == type.lowercased() && $0.time == time }.count
    }

    /// The files as tables of numbers, to look at: each by its name under the folder of the summary.
    var tables: [NumberTable] {
        return features.compactMap { NumberTable(text: $0.text, fileName: $0.name) }
    }

    /// Writes the files into a folder, with a summary that names them where they are now; gives the summary.
    /// (`namedUnder`: the folder as the summary is to name it, if not where it is: "data/features" beside a script.)
    @discardableResult
    func write(into folder: URL, namedUnder: String? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // (separated as the files themselves are)
        let separator = features.first.map { $0.text.contains(",") || !$0.text.contains("\t") } == false ? "\t" : ","
        var summary = ["time_index", "feature_index", "feature_relationship", "feature_type", "feature_path"].joined(separator: separator) + "\n"
        for (number, feature) in features.enumerated() {
            let file = folder.appendingPathComponent("feature_\(number + 1).csv")
            try feature.text.write(to: file, atomically: true, encoding: .utf8)
            let named = namedUnder.map { $0 + "/" + file.lastPathComponent } ?? file.path
            summary += [String(feature.time), String(feature.index), feature.relationship, feature.type, named].joined(separator: separator) + "\n"
        }
        let url = folder.appendingPathComponent(RegionalFeatures.summaryName)
        try summary.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func encode(with coder: NSCoder) {
        coder.encode(fileName, forKey: "fileName")
        coder.encode(features.map { [String($0.time), String($0.index), $0.relationship, $0.type, $0.path, $0.name, $0.text] }, forKey: "features")
    }

    required init?(coder: NSCoder) {
        fileName = coder.decodeObject(forKey: "fileName") as? String ?? ""
        features = (coder.decodeObject(forKey: "features") as? [[String]] ?? []).compactMap { row in
            guard row.count == 7, let time = Int(row[0]), let index = Int(row[1]) else { return nil }
            return Feature(time: time, index: index, relationship: row[2], type: row[3], path: row[4], name: row[5], text: row[6])
        }
    }
}

class NumberData: NSObject, NSCoding {

    /// The tables of numbers that were read, each by the name of its file.
    @objc dynamic var tables: [NumberTable] = []

    /// The regional features that were read: the files a summary names, to be read by RevBayes when a model that takes them is run.
    @objc dynamic var regionalFeatures: [RegionalFeatures] = []
    
    enum NumberDataError: Error {
        case DataError, FileHeaderError
    }
    enum CodingKeys: String {
        case numberLists
    }
   
    @objc dynamic var numberLists: [NumberList] = []
    
    var unnamedListsIndices: [String : Int] = [:]
    var isEmpty: Bool {
        return numberLists.isEmpty
    }
    
    func encode(with coder: NSCoder) {
        coder.encode(numberLists, forKey: CodingKeys.numberLists.rawValue)
        coder.encode(tables, forKey: "tables")
        coder.encode(regionalFeatures, forKey: "regionalFeatures")
    }
    
    var descriptionString: String {
        var str = "Number data with \(self.numberLists.count) number lists\n"
        for list in numberLists {
            str += "\(list.name)\t\(list.dimension)\t\(list.type.rawValue)\t \(list.valueList.description)\n"
        }
        return str
    }

    
    required init?(coder: NSCoder) {
        numberLists = coder.decodeObject(forKey: CodingKeys.numberLists.rawValue) as? [NumberList] ?? []
        tables = coder.decodeObject(forKey: "tables") as? [NumberTable] ?? []
        regionalFeatures = coder.decodeObject(forKey: "regionalFeatures") as? [RegionalFeatures] ?? []
    }
    
    override init() {
        super.init()
    }
    
    
    convenience init(names: [String], lists: [NumberList]) throws {
        guard names.count == lists.count else { throw NumberDataError.FileHeaderError }
        self.init()
        for (index, name) in names.enumerated() {
            let namedList = lists[index]
            namedList.name = name
            self.numberLists.append(namedList)
        }
    }

    convenience init(url: URL) throws {
        self.init()
        do {
            let d = try Data(contentsOf: url)
            if let dataToString = String(data:d, encoding: .utf8) {
                let lines = dataToString.split(separator: "\n")
                var names: [String] = []
                var lists: [NumberList] = []
                var foundNames = false
                for (rowIndex, line) in lines.enumerated() {
                    if !foundNames && line.rangeOfCharacter(from: NSCharacterSet.letters) != nil {
                        names = line.split(separator: "\t").map {String($0)}
                        foundNames = true
                    } else {
                        let splitLine = line.split(separator: "\t").map({String($0)})
                        for (columnIndex, list) in splitLine.enumerated() {
                            if rowIndex == 1 {
                                lists.append(try NumberList(dataAsString: list))
                            } else {
                                try lists[columnIndex].mergeWith(try NumberList(dataAsString: list))
                            }
                        }
                    }
                    
                }
                if names.isEmpty { names = descriptiveNames(lists: lists) }
                try self.init(names: names, lists: lists)
            }
        } catch {
            throw NumberDataError.DataError
        }
        
    }
    
    func descriptiveNames(lists: [NumberList]) -> [String] {
        var names = [String]()
        for l in lists {
            var descriptiveName = "unnamed \(l.dimensionSymbolWithType)"
            if let index = unnamedListsIndices[l.type.rawValue] {
                descriptiveName += " \(index)"
                unnamedListsIndices[l.type.rawValue]! += 1
            } else {
                unnamedListsIndices[l.type.rawValue]! = 1
                descriptiveName = " 1"
            }
            names.append(descriptiveName)
        }
        return names
    }
     
    func emptyList() {
        self.tables = []
        self.regionalFeatures = []
        self.numberLists = []
    }

    func append(data: NumberData) {
        // a table read again takes the place of the one of its name
        for table in data.tables {
            tables.removeAll { $0.fileName == table.fileName }
            tables.append(table)
        }
        // (and so do regional features read again)
        for features in data.regionalFeatures {
            regionalFeatures.removeAll { $0.fileName == features.fileName }
            regionalFeatures.append(features)
        }
        var merge = false
        for l in data.numberLists {
            for k in self.numberLists {
                if l.name == k.name && l.type == k.type {
                    k.valueList.append(contentsOf: l.valueList)
                    merge = true
                }
            }
            if !merge {
                self.numberLists.append(l)
            }
        }
    }

    


    
    
}


