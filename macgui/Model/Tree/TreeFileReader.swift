//
//  TreeFileReader.swift
//  macgui
//
//  Reads the trees of a file. Three kinds of file are understood: a NEXUS file
//  with a block of trees (with or without a table of names), a file of trees
//  in Newick format, and a table of sampled trees as RevBayes writes it, with
//  the tree in the last column.
//

import Foundation

enum TreeFileReader {

    enum ReadError: LocalizedError {
        case unreadable(String)
        case noTrees(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "The file \"\(name)\" could not be read as text."
            case .noTrees(let name): return "No trees were found in the file \"\(name)\"."
            }
        }
    }

    /// The trees of a file, or of every file of a folder.
    static func trees(at url: URL) throws -> [Tree] {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                .filter { !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let found = files.flatMap { (try? trees(inFile: $0)) ?? [] }
            if found.isEmpty { throw ReadError.noTrees(url.lastPathComponent) }
            return found
        }
        return try trees(inFile: url)
    }

    private static func trees(inFile url: URL) throws -> [Tree] {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ReadError.unreadable(url.lastPathComponent)
        }
        let found = trees(in: text)
        if found.isEmpty { throw ReadError.noTrees(url.lastPathComponent) }
        return found
    }

    /// The trees written in a text.
    static func trees(in text: String) -> [Tree] {
        return newickStrings(in: text).compactMap { try? Tree(newickString: $0) }
    }

    /// The trees of a text, each as a plain Newick string: the names of the
    /// tips and the lengths of the branches, and nothing else.
    static func newickStrings(in text: String) -> [String] {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("#nexus") {
            return nexusTrees(in: text)
        }
        // a table of sampled trees has the tree in its last column
        let lines = text.split(separator: "\n").map { line -> Substring in
            if line.hasPrefix("#") { return "" }
            return line.contains("\t") ? (line.split(separator: "\t").last ?? "") : line
        }
        return commands(in: lines.joined(separator: "\n")).compactMap { plainNewick($0 + ";", names: [:]) }
    }

    // MARK: - NEXUS

    private static func nexusTrees(in text: String) -> [String] {
        var result: [String] = []
        var names: [String: String] = [:]
        var inTrees = false
        for command in commands(in: text) {
            var trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            // the first line of the file has no semicolon after it
            if trimmed.lowercased().hasPrefix("#nexus") {
                trimmed = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("begin") {
                inTrees = lower.dropFirst(5).trimmingCharacters(in: .whitespaces).hasPrefix("trees")
                names = [:]
            } else if lower == "end" || lower == "endblock" {
                inTrees = false
            } else if inTrees && lower.hasPrefix("translate") {
                for pair in split(String(trimmed.dropFirst(9)), at: ",") {
                    let words = labels(in: pair)
                    if words.count >= 2 { names[words[0]] = words[1] }
                }
            } else if inTrees && (lower.hasPrefix("tree") || lower.hasPrefix("utree")), let equals = trimmed.firstIndex(of: "=") {
                if let newick = plainNewick(String(trimmed[trimmed.index(after: equals)...]) + ";", names: names) {
                    result.append(newick)
                }
            }
        }
        return result
    }

    // MARK: - Pieces of text

    /// The text without its comments (in square brackets), cut at the
    /// semicolons. Quoted names are left whole.
    private static func commands(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var comment = 0
        var quote: Character?
        for character in text {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
            } else if comment > 0 {
                if character == "[" { comment += 1 }
                if character == "]" { comment -= 1 }
            } else if character == "[" {
                comment = 1
            } else if character == "'" || character == "\"" {
                quote = character
                current.append(character)
            } else if character == ";" {
                result.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        return result
    }

    private static func split(_ text: String, at separator: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        for character in text {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
                current.append(character)
            } else if character == separator {
                result.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        result.append(current)
        return result
    }

    /// The words of a text, a quoted name counting as one word.
    private static func labels(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var quoted = false
        func close() {
            if !current.isEmpty || quoted { result.append(current) }
            current = ""
            quoted = false
        }
        for character in text {
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                quoted = true
            } else if character.isWhitespace {
                close()
            } else {
                current.append(character)
            }
        }
        close()
        return result
    }

    /// A name as it can stand in a plain Newick string.
    static func plainName(_ name: String) -> String {
        let cleaned = String(name.trimmingCharacters(in: .whitespaces).map { character -> Character in
            return character.isWhitespace || "(),:;[]'\"".contains(character) ? "_" : character
        })
        return cleaned.isEmpty ? "_" : cleaned
    }

    /// A tree with only the names of its tips and the lengths of its branches.
    /// Names are looked up in the table of the file, if it has one; names and
    /// values written on the inner nodes (support values, for one) are left out.
    private static func plainNewick(_ raw: String, names: [String: String]) -> String? {
        guard let start = raw.firstIndex(of: "(") else { return nil }
        var result = ""
        var word = ""
        var wordWasQuoted = false
        var quote: Character?
        var previous: Character = " "       // the last of ( ) , : written or met
        var depth = 0

        func closeWord() {
            let text = wordWasQuoted ? word : word.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { word = ""; wordWasQuoted = false }
            guard !text.isEmpty else { return }
            if depth == 0 {
                // a name or a length on the root, which has no branch
                previous = "x"
            } else if previous == ":" {
                // the length of a branch, if it is a number
                if let length = Double(text), length.isFinite { result += ":\(text)" }
                previous = "x"
            } else if previous == ")" {
                // a name or a value on an inner node
            } else if previous == "(" || previous == "," {
                result += plainName(names[text] ?? text)
                previous = "x"
            }
        }

        for character in raw[start...] {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
                continue
            }
            switch character {
            case "'", "\"":
                quote = character
                wordWasQuoted = true
            case "(":
                closeWord()
                depth += 1
                result.append(character)
                previous = character
            case ")":
                closeWord()
                depth -= 1
                if depth < 0 { return nil }
                result.append(character)
                previous = character
            case ",":
                closeWord()
                result.append(character)
                previous = character
            case ":":
                closeWord()
                previous = character
            case ";":
                closeWord()
                result.append(character)
                guard depth == 0, NewickString.check(result) else { return nil }
                // a tree needs tips: "();" and the like are not trees
                return result.contains(where: { !"(),:;".contains($0) }) ? result : nil
            default:
                if !wordWasQuoted && character.isWhitespace && word.isEmpty { continue }
                word.append(character)
            }
        }
        return nil
    }
}
