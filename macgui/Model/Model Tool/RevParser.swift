//
//  RevParser.swift
//  macgui
//
//  Reads the text of a Rev script into statements and expressions. Only the
//  shape of the language is dealt with here; what the statements mean for a
//  model is the business of RevModelReader.
//

import Foundation

/// An expression of the Rev language.
indirect enum RevExpr {
    case number(Double, isInteger: Bool)
    case string(String)
    case bool(Bool)
    case name(String)
    /// `base[index]`
    case index(RevExpr, RevExpr)
    /// `base.member`
    case member(RevExpr, String)
    /// `callee(arguments)`
    case call(RevExpr, [RevArgument])
    case unary(String, RevExpr)
    case binary(String, RevExpr, RevExpr)
    /// `[a, b, c]`
    case vector([RevExpr])
}

struct RevArgument {
    var label: String?
    var value: RevExpr
}

/// A statement of a Rev script.
struct RevStatement {

    enum Kind {
        /// `target <- value`, `target ~ value`, `target := value`, `target = value`
        case assignment(target: RevExpr, op: String, value: RevExpr)
        /// `for (index in range) { body }`
        case loop(index: String, range: RevExpr, body: [RevStatement])
        /// `if (condition) { then } else { otherwise }`
        case conditional(condition: RevExpr, then: [RevStatement], otherwise: [RevStatement])
        /// An expression on its own, such as `x.clamp(data)`.
        case expression(RevExpr)
        /// Something that could not be read, or is not dealt with (if, while, function definitions).
        case other(reason: String)
    }

    var kind: Kind
    /// The line the statement starts on, counted from 1.
    var line: Int
    /// The statement as it is written in the script (its first line, for a loop).
    var text: String
}

struct RevParser {

    // MARK: - Tokens

    private enum Token: Equatable {
        case number(String)
        case string(String)
        case name(String)
        case symbol(String)
        case newline
    }

    private struct Located {
        var token: Token
        var line: Int
    }

    private struct ParseError: Error {
        var reason: String
    }

    private var tokens: [Located] = []
    private var position = 0
    private var sourceLines: [String] = []

    private static let symbols = ["<-&", "<-", ":=", "==", "!=", "<=", ">=", "&&", "||", "++", "--", "+=", "-=", "*=", "/=", "->",
                                  "~", "=", "+", "-", "*", "/", "^", "%", "(", ")", "[", "]", "{", "}", ",", ";", ":", ".", "!", "<", ">", "&", "|"]

    private static func tokenize(_ text: String) -> [Located] {
        var result: [Located] = []
        let characters = Array(text)
        var i = 0
        var line = 1
        var depth = 0       // inside ( ) or [ ] a statement runs on over line ends
        func isNameStart(_ c: Character) -> Bool { return c.isASCII && (c.isLetter || c == "_") }
        func isNamePart(_ c: Character) -> Bool { return c.isASCII && (c.isLetter || c.isNumber || c == "_") }

        while i < characters.count {
            let c = characters[i]
            if c == "\n" {
                if depth == 0 { result.append(Located(token: .newline, line: line)) }
                line += 1
                i += 1
            } else if c == " " || c == "\t" || c == "\r" {
                i += 1
            } else if c == "#" {
                while i < characters.count && characters[i] != "\n" { i += 1 }
            } else if c == "\"" {
                var value = ""
                i += 1
                while i < characters.count && characters[i] != "\"" {
                    if characters[i] == "\\" && i + 1 < characters.count {
                        i += 1
                    }
                    if characters[i] == "\n" { line += 1 }
                    value.append(characters[i])
                    i += 1
                }
                i += 1
                result.append(Located(token: .string(value), line: line))
            } else if c.isNumber || (c == "." && i + 1 < characters.count && characters[i + 1].isNumber) {
                var value = ""
                while i < characters.count && (characters[i].isNumber || characters[i] == ".") {
                    value.append(characters[i])
                    i += 1
                }
                if i < characters.count && (characters[i] == "e" || characters[i] == "E") {
                    var j = i + 1
                    if j < characters.count && (characters[j] == "+" || characters[j] == "-") { j += 1 }
                    if j < characters.count && characters[j].isNumber {
                        while i < j { value.append(characters[i]); i += 1 }
                        while i < characters.count && characters[i].isNumber { value.append(characters[i]); i += 1 }
                    }
                }
                result.append(Located(token: .number(value), line: line))
            } else if isNameStart(c) {
                var value = ""
                while i < characters.count && isNamePart(characters[i]) {
                    value.append(characters[i])
                    i += 1
                }
                result.append(Located(token: .name(value), line: line))
            } else {
                var matched: String?
                for symbol in symbols {
                    let end = i + symbol.count
                    if end <= characters.count && String(characters[i..<end]) == symbol {
                        matched = symbol
                        break
                    }
                }
                if let symbol = matched {
                    if symbol == "(" || symbol == "[" { depth += 1 }
                    if symbol == ")" || symbol == "]" { depth = max(depth - 1, 0) }
                    if symbol == "{" || symbol == "}" { depth = 0 }
                    result.append(Located(token: .symbol(symbol), line: line))
                    i += symbol.count
                } else {
                    result.append(Located(token: .symbol(String(c)), line: line))
                    i += 1
                }
            }
        }
        result.append(Located(token: .newline, line: line))
        return result
    }

    // MARK: - Statements

    /// The statements of a script.
    static func parse(_ script: String) -> [RevStatement] {
        // (a file from Windows ends its lines with a return and a line feed, which Swift takes as one character)
        let text = script.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var parser = RevParser()
        parser.tokens = tokenize(text)
        parser.sourceLines = text.components(separatedBy: "\n")
        var statements: [RevStatement] = []
        while parser.position < parser.tokens.count {
            if let statement = parser.statement() {
                statements.append(statement)
            }
        }
        return statements
    }

    private var current: Token? {
        return position < tokens.count ? tokens[position].token : nil
    }

    private var currentLine: Int {
        return position < tokens.count ? tokens[position].line : (tokens.last?.line ?? 1)
    }

    private func isSymbol(_ symbol: String) -> Bool {
        return current == .symbol(symbol)
    }

    private mutating func accept(_ symbol: String) -> Bool {
        if isSymbol(symbol) {
            position += 1
            return true
        }
        return false
    }

    private mutating func expect(_ symbol: String) throws {
        if !accept(symbol) { throw ParseError(reason: "A \"\(symbol)\" was expected.") }
    }

    private mutating func skipNewlines() {
        while current == .newline || isSymbol(";") { position += 1 }
    }

    private func source(line: Int) -> String {
        guard line >= 1 && line <= sourceLines.count else { return "" }
        return sourceLines[line - 1].trimmingCharacters(in: .whitespaces)
    }

    /// The next statement, or nil at a closing brace or the end.
    private mutating func statement() -> RevStatement? {
        skipNewlines()
        guard let token = current else { return nil }
        let line = currentLine
        let text = source(line: line)

        if token == .symbol("}") {
            position += 1       // a brace without its opening: pass over it
            return nil
        }

        do {
            if token == .name("for") {
                position += 1
                try expect("(")
                guard case .name(let index)? = current else { throw ParseError(reason: "The loop has no index.") }
                position += 1
                guard current == .name("in") else { throw ParseError(reason: "The loop has no range.") }
                position += 1
                let range = try expression()
                try expect(")")
                let body = try block()
                return RevStatement(kind: .loop(index: index, range: range, body: body), line: line, text: text)
            }
            if token == .name("if") || token == .name("while") {
                position += 1
                try expect("(")
                let condition = try expression()
                try expect(")")
                let then = try block()
                var otherwise: [RevStatement] = []
                var chained = false
                var mark = position
                skipNewlines()
                if current != .name("else") { position = mark }
                while current == .name("else") {
                    position += 1
                    if current == .name("if") {
                        chained = true
                        position += 1
                        try expect("(")
                        _ = try expression()
                        try expect(")")
                    }
                    otherwise = try block()
                    mark = position
                    skipNewlines()
                    if current != .name("else") { position = mark }
                }
                if token == .name("if") && !chained {
                    return RevStatement(kind: .conditional(condition: condition, then: then, otherwise: otherwise), line: line, text: text)
                }
                let word = token == .name("if") ? "Conditions (if)" : "Loops with a condition (while)"
                return RevStatement(kind: .other(reason: "\(word) cannot be shown in a model graph."), line: line, text: text)
            }
            if token == .name("function") {
                while let t = current, t != .symbol("{"), t != .newline { _ = t; position += 1 }
                if isSymbol("{") { _ = try block() }
                return RevStatement(kind: .other(reason: "Functions written in the script cannot be shown in a model graph."), line: line, text: text)
            }

            // x++ on its own is x = x + 1 (and so for --)
            if case .name(let counted)? = current, position + 1 < tokens.count,
               tokens[position + 1].token == .symbol("++") || tokens[position + 1].token == .symbol("--"),
               position + 2 >= tokens.count || tokens[position + 2].token == .newline || tokens[position + 2].token == .symbol(";") || tokens[position + 2].token == .symbol("}") {
                let op = tokens[position + 1].token == .symbol("++") ? "+" : "-"
                position += 2
                try endOfStatement()
                return RevStatement(kind: .assignment(target: .name(counted), op: "=", value: .binary(op, .name(counted), .number(1, isInteger: true))), line: line, text: text)
            }
            let left = try expression()
            for op in ["<-&", "<-", ":=", "~", "="] where isSymbol(op) {
                position += 1
                let value = try expression()
                try endOfStatement()
                return RevStatement(kind: .assignment(target: left, op: op == "<-&" ? "<-" : op, value: value), line: line, text: text)
            }
            // ++x and x++ on their own are x = x + 1 (and so for --)
            if case .unary(let op, .name(let counted)) = left, op == "++" || op == "--", current == nil || current == .newline || isSymbol(";") || isSymbol("}") {
                try endOfStatement()
                return RevStatement(kind: .assignment(target: .name(counted), op: "=", value: .binary(String(op.prefix(1)), .name(counted), .number(1, isInteger: true))), line: line, text: text)
            }
            if case .name(let counted) = left, isSymbol("++") || isSymbol("--") {
                let op = isSymbol("++") ? "+" : "-"
                position += 1
                try endOfStatement()
                return RevStatement(kind: .assignment(target: .name(counted), op: "=", value: .binary(op, .name(counted), .number(1, isInteger: true))), line: line, text: text)
            }
            // x += e is x = x + e (and so for -=, *=, /=)
            for op in ["+=", "-=", "*=", "/="] where isSymbol(op) {
                position += 1
                let value = try expression()
                try endOfStatement()
                return RevStatement(kind: .assignment(target: left, op: "=", value: .binary(String(op.prefix(1)), left, value)), line: line, text: text)
            }
            try endOfStatement()
            return RevStatement(kind: .expression(left), line: line, text: text)
        } catch {
            // pass over the rest of the line and carry on with the next
            while let t = current, t != .newline { _ = t; position += 1 }
            let reason = (error as? ParseError)?.reason ?? "The statement could not be read."
            return RevStatement(kind: .other(reason: reason), line: line, text: text)
        }
    }

    private mutating func endOfStatement() throws {
        if current == nil || current == .newline || isSymbol(";") || isSymbol("}") { return }
        throw ParseError(reason: "The statement could not be read.")
    }

    private mutating func block() throws -> [RevStatement] {
        skipNewlines()
        var body: [RevStatement] = []
        if accept("{") {
            while true {
                skipNewlines()
                if current == nil { throw ParseError(reason: "A \"}\" is missing.") }
                if accept("}") { break }
                if let statement = statement() { body.append(statement) }
            }
        } else if let statement = statement() {
            body.append(statement)
        }
        return body
    }

    // MARK: - Expressions

    private static let precedence: [String: Int] = ["||": 1, "|": 1, "&&": 2, "&": 2,
                                                    "==": 3, "!=": 3, "<": 3, ">": 3, "<=": 3, ">=": 3,
                                                    "+": 4, "-": 4, "*": 5, "/": 5, "%": 5, ":": 6, "^": 8]

    private mutating func expression(minimum: Int = 1) throws -> RevExpr {
        var left = try unary()
        while case .symbol(let op)? = current, let level = RevParser.precedence[op], level >= minimum {
            position += 1
            // ^ groups to the right, the others to the left
            let right = try expression(minimum: op == "^" ? level : level + 1)
            left = .binary(op, left, right)
        }
        return left
    }

    private mutating func unary() throws -> RevExpr {
        // ++x and --x: the variable, counted up or down by one
        if accept("++") { return .unary("++", try expression(minimum: 7)) }
        if accept("--") { return .unary("--", try expression(minimum: 7)) }
        if accept("-") { return .unary("-", try expression(minimum: 7)) }
        if accept("+") { return try expression(minimum: 7) }
        if accept("!") { return .unary("!", try expression(minimum: 7)) }
        return try postfix()
    }

    private mutating func postfix() throws -> RevExpr {
        var value = try primary()
        while true {
            if accept("(") {
                var arguments: [RevArgument] = []
                if !accept(")") {
                    repeat {
                        var label: String?
                        if case .name(let name)? = current, position + 1 < tokens.count, tokens[position + 1].token == .symbol("=") {
                            label = name
                            position += 2
                        }
                        arguments.append(RevArgument(label: label, value: try expression()))
                    } while accept(",")
                    try expect(")")
                }
                value = .call(value, arguments)
            } else if accept("[") {
                let index = try expression()
                try expect("]")
                value = .index(value, index)
            } else if accept("++") || accept("--") {
                // counting up or down as it is used (moves[i++] = ...): the value is what it was
                continue
            } else if isSymbol("."), position + 1 < tokens.count, case .name(let member) = tokens[position + 1].token {
                position += 2
                value = .member(value, member)
            } else {
                return value
            }
        }
    }

    private mutating func primary() throws -> RevExpr {
        guard let token = current else { throw ParseError(reason: "The statement ends too soon.") }
        position += 1
        switch token {
        case .number(let text):
            guard let value = Double(text) else { throw ParseError(reason: "\"\(text)\" is not a number.") }
            return .number(value, isInteger: !text.contains(".") && !text.lowercased().contains("e"))
        case .string(let text):
            return .string(text)
        case .name(let name):
            if name == "TRUE" || name == "true" { return .bool(true) }
            if name == "FALSE" || name == "false" { return .bool(false) }
            return .name(name)
        case .symbol("("):
            let inner = try expression()
            try expect(")")
            return inner
        case .symbol("["):
            var elements: [RevExpr] = []
            if !accept("]") {
                repeat { elements.append(try expression()) } while accept(",")
                try expect("]")
            }
            return .vector(elements)
        default:
            position -= 1
            throw ParseError(reason: "The statement could not be read.")
        }
    }
}


// MARK: - Scripts that read other scripts

/// A Rev script with the scripts it reads by source(...) written into it, so
/// that the whole of a model kept in several files can be read as one text.
enum RevSources {

    /// The text a simple expression of a script stands for: words in quotes and names of
    /// words given before, joined by +. Nil if it is anything else.
    static func joinedWords(_ expression: String, known: [String: String]) -> String? {
        var result = ""
        // (a + inside quotes is part of the word: model_name = "MkVP+G")
        var pieces: [String] = [""]
        var quoted = false
        for character in expression {
            if character == "\"" { quoted.toggle() }
            if character == "+" && !quoted { pieces.append("") } else { pieces[pieces.count - 1].append(character) }
        }
        for piece in pieces {
            let part = piece.trimmingCharacters(in: .whitespaces)
            if part.hasPrefix("\""), part.hasSuffix("\""), part.count >= 2, !part.dropFirst().dropLast().contains("\"") {
                result += part.dropFirst().dropLast()
            } else if let word = known[part] {
                result += word
            } else {
                return nil
            }
        }
        return result
    }

    /// The words a script gives names to, where a word may be put together from
    /// words named before: geo_fn = "data/hawaii"; times_fn = geo_fn + ".times.txt".
    static func words(in text: String) -> [String: String] {
        var known: [String: String] = [:]
        for line in text.components(separatedBy: "\n") {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if let comment = trimmed.range(of: "#") { trimmed = trimmed[..<comment.lowerBound].trimmingCharacters(in: .whitespaces) }
            for op in ["<-", "="] {
                guard let found = trimmed.range(of: op) else { continue }
                let name = trimmed[..<found.lowerBound].trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) else { continue }
                if let word = joinedWords(String(trimmed[found.upperBound...]), known: known) { known[name] = word }
                break
            }
        }
        return known
    }

    /// The text of a script with the scripts it sources written into it.
    /// The name of a sourced file may be put together from words the script
    /// gave names to before (source("scripts/" + model_name + ".Rev"), or
    /// source(model_file_name)). A sourced file is looked for from each of
    /// the folders given, in turn.
    /// - Returns: the text, and the files that are sourced but were not found (or may not be read).
    static func inlined(_ text: String, roots: [URL]) -> (text: String, missing: [String]) {
        var known: [String: String] = [:]
        var missing: [String] = []
        let result = inlined(text, roots: roots, depth: 0, known: &known, missing: &missing)
        return (result, missing)
    }

    private static func inlined(_ text: String, roots: [URL], depth: Int, known: inout [String: String], missing: inout [String]) -> String {
        guard depth < 4 else { return text }
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if let comment = trimmed.range(of: "#") { trimmed = trimmed[..<comment.lowerBound].trimmingCharacters(in: .whitespaces) }
            if trimmed.hasSuffix(";") { trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces) }
            if trimmed.hasPrefix("source("), let close = trimmed.lastIndex(of: ")"),
               let path = joinedWords(String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 7)..<close]), known: known) {
                var found: String?
                for root in roots {
                    let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
                    if let data = try? Data(contentsOf: file), let sourced = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                        found = sourced
                        break
                    }
                }
                if let sourced = found {
                    lines.append("# (from \(path))")
                    lines.append(inlined(sourced, roots: roots, depth: depth + 1, known: &known, missing: &missing))
                    continue
                }
                if !missing.contains(path) { missing.append(path) }
            }
            // a word that is given a name: NAME = "word" + OTHER
            for op in ["<-", "="] {
                guard let found = trimmed.range(of: op) else { continue }
                let name = trimmed[..<found.lowerBound].trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) else { continue }
                if let word = joinedWords(String(trimmed[found.upperBound...]), known: known) { known[name] = word }
                break
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
