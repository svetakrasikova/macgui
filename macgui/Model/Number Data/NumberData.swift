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

class NumberData: NSObject, NSCoding {

    /// The tables of numbers that were read, each by the name of its file.
    @objc dynamic var tables: [NumberTable] = []
    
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
        self.numberLists = []
    }

    func append(data: NumberData) {
        // a table read again takes the place of the one of its name
        for table in data.tables {
            tables.removeAll { $0.fileName == table.fileName }
            tables.append(table)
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


