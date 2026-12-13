import Foundation

enum ReplyBlock: Equatable {
    case paragraph(String)
    case heading(Int, String)
    case item(marker: String, text: String)
    case quote(String)
    case code(language: String, text: String)
    case equation(String)
    case table(headers: [String], rows: [[String]])
    case rule
}

struct ReplySection: Identifiable, Equatable {
    let id: Int
    let level: Int
    let title: String
}

enum ReplyFormatting {
    static func sections(in blocks: [ReplyBlock]) -> [ReplySection] {
        blocks.enumerated().compactMap { index, block in
            guard case .heading(let level, let title) = block else { return nil }
            return ReplySection(id: index, level: level, title: title)
        }
    }

    private static let heading = regex(#"^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?$"#)
    private static let item = regex(#"^\s*([-+*]|\d{1,9}[.)])[ \t]+(.+)$"#)
    private static let fence = regex(#"^ {0,3}(~{3,}|`{3,})[ \t]*(.*)$"#)
    private static let rule = regex(#"^ {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$"#)
    private static let separator = regex(#"^:?-{3,}:?$"#)
    private static let inlineTokens = regex(#"(`+).*?\1|(?<!\\)\$\$(.+?)\$\$|(?<!\\)\\\[(.+?)\\\]|(?<!\\)\\\((.+?)\\\)|(?<![\\$])\$(?![$\s])([^$`\n]+?)(?<![\s\\])\$(?![$\d])"#)
    private static let tableTokens = regex(#"(`+).*?\1|(?<!\\)\|"#)

    static func blocks(_ source: String) -> [ReplyBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var result: [ReplyBlock] = []
        var paragraph: [String] = []
        var index = 0
        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            result.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
            } else if let match = groups(fence, line) {
                flushParagraph()
                let marker = match[1]
                let language = match[2].split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                var body: [String] = []
                index += 1
                while index < lines.count {
                    let closing = lines[index].trimmingCharacters(in: .whitespaces)
                    if let first = marker.first, closing.hasPrefix(marker), closing.allSatisfy({ $0 == first }) { break }
                    body.append(lines[index])
                    index += 1
                }
                let text = body.joined(separator: "\n")
                if ["math", "latex", "tex"].contains(language.lowercased()) {
                    result.append(.equation(text))
                } else {
                    result.append(.code(language: language, text: text))
                }
            } else if let display = displayMath(in: lines, from: index) {
                flushParagraph()
                result.append(.equation(display.source))
                index = display.end
            } else if let match = groups(heading, line) {
                flushParagraph()
                result.append(.heading(match[1].count, match[2]))
            } else if groups(rule, line) != nil {
                flushParagraph()
                result.append(.rule)
            } else if let match = groups(item, line) {
                flushParagraph()
                var marker = match[1].first?.isNumber == true ? match[1] : "•"
                var text = match[2]
                if ["[ ] ", "[x] ", "[X] "].contains(String(text.prefix(4))) {
                    marker = text.hasPrefix("[ ]") ? "☐" : "☑"
                    text = String(text.dropFirst(4))
                }
                result.append(.item(marker: marker, text: text))
            } else if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote = [String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while index + 1 < lines.count {
                    let next = lines[index + 1].trimmingCharacters(in: .whitespaces)
                    guard next.hasPrefix(">") else { break }
                    quote.append(String(next.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                result.append(.quote(quote.joined(separator: "\n")))
            } else if index + 1 < lines.count, let headers = tableCells(line),
                      let delimiters = tableCells(lines[index + 1]), headers.count == delimiters.count,
                      delimiters.allSatisfy({ groups(separator, $0) != nil }) {
                flushParagraph()
                var rows: [[String]] = []
                index += 1
                while index + 1 < lines.count, let cells = tableCells(lines[index + 1]),
                      cells.count == headers.count {
                    rows.append(cells)
                    index += 1
                }
                result.append(.table(headers: headers, rows: rows))
            } else {
                paragraph.append(line)
            }
            index += 1
        }
        flushParagraph()
        return result
    }

    // Inline code takes precedence over math. Keep the Markdown and math in separate ranges.
    static func inlineMathRanges(_ source: String) -> [(range: Range<String.Index>, formula: String)] {
        inlineTokens.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            guard let range = Range(match.range, in: source),
                  let body = (2...5).compactMap({ Range(match.range(at: $0), in: source) }).first
            else { return nil }
            return (range, String(source[body]))
        }
    }

    static func mathSources(in blocks: [ReplyBlock]) -> [String] {
        var seen = Set<String>()
        var sources: [String] = []
        for block in blocks {
            let candidates: [String]
            switch block {
            case .equation(let source): candidates = [source]
            case .paragraph(let source), .heading(_, let source), .item(_, let source), .quote(let source):
                candidates = inlineMathRanges(source).map(\.formula)
            case .table(let headers, let rows):
                candidates = (headers + rows.flatMap { $0 }).flatMap { inlineMathRanges($0).map(\.formula) }
            default: candidates = []
            }
            for source in candidates where seen.insert(source).inserted { sources.append(source) }
        }
        return sources
    }

    static func mathWithoutComments(_ source: String) -> String {
        source.components(separatedBy: "\n").map { line in
            var escaped = false
            return String(line.prefix { character in
                if character == "%", !escaped { return false }
                escaped = character == "\\" && !escaped
                return true
            })
        }.joined(separator: "\n")
    }

    private static func displayMath(in lines: [String], from start: Int) -> (source: String, end: Int)? {
        let first = lines[start].trimmingCharacters(in: .whitespaces)
        for environment in ["equation", "equation*", "align", "align*", "gather", "gather*", "aligned", "gathered", "split", "cases", "dcases", "array", "smallmatrix", "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix"] {
            let opening = "\\begin{\(environment)}"
            let closing = "\\end{\(environment)}"
            guard first.hasPrefix(opening) else { continue }
            var pieces: [String] = []
            var environmentDepth = 0
            for index in start..<lines.count {
                let original = lines[index].trimmingCharacters(in: .whitespaces)
                if index > start, original.isEmpty { return nil }
                let line = mathWithoutComments(original).trimmingCharacters(in: .whitespaces)
                environmentDepth += line.components(separatedBy: opening).count
                    - line.components(separatedBy: closing).count
                guard environmentDepth >= 0 else { return nil }
                let content = index == start ? String(line.dropFirst(opening.count)) : line
                if environmentDepth == 0, content.hasSuffix(closing) {
                    pieces.append(String(content.dropLast(closing.count)))
                    let body = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if environment.hasPrefix("equation") { return (body, index) }
                    let name = environment.hasPrefix("gather") ? "gathered" : environment
                    return ("\\begin{\(name)}\(body)\\end{\(name)}", index)
                }
                pieces.append(content)
            }
            return nil
        }
        let pairs = [(#"$$"#, #"$$"#), (#"\["#, #"\]"#)]
        guard let (opening, closing) = pairs.first(where: { first.hasPrefix($0.0) }) else { return nil }
        var pieces: [String] = []
        for index in start..<lines.count {
            let original = lines[index].trimmingCharacters(in: .whitespaces)
            let line = mathWithoutComments(original).trimmingCharacters(in: .whitespaces)
            let content = index == start ? String(line.dropFirst(opening.count)) : line
            if content.hasSuffix(closing) {
                pieces.append(String(content.dropLast(closing.count)))
                let source = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return source.isEmpty ? nil : (source, index)
            }
            // A paragraph break after an unmatched opener should not swallow subsequent blocks.
            if index > start, original.isEmpty { return nil }
            pieces.append(content)
        }
        return nil
    }

    private static func tableCells(_ source: String) -> [String]? {
        let pipes = tableTokens.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .compactMap { match -> Range<String.Index>? in
                guard match.range(at: 1).location == NSNotFound else { return nil }
                return Range(match.range, in: source)
            }
        guard !pipes.isEmpty else { return nil }
        var cells: [String] = []
        var start = source.startIndex
        for pipe in pipes {
            cells.append(String(source[start..<pipe.lowerBound]).trimmingCharacters(in: .whitespaces))
            start = pipe.upperBound
        }
        cells.append(String(source[start...]).trimmingCharacters(in: .whitespaces))
        if cells.first == "" { cells.removeFirst() }
        if cells.last == "" { cells.removeLast() }
        return cells.count >= 2 ? cells : nil
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are constants controlled by the app.
        try! NSRegularExpression(pattern: pattern)
    }

    private static func groups(_ expression: NSRegularExpression, _ source: String) -> [String]? {
        guard let match = expression.firstMatch(in: source, range: NSRange(source.startIndex..., in: source))
        else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: source).map { String(source[$0]) } ?? ""
        }
    }
}

indirect enum Formula: Equatable {
    case text(String)
    case row([Formula])
    case fraction(Formula, Formula)
    case radical(Formula, Formula?)
    case scripts(base: Formula, lower: Formula?, upper: Formula?)
    case matrix([[Formula]], left: String, right: String, aligned: Bool)
    case accent(Formula, String)
    case boxed(Formula)
    case delimited(left: String, body: Formula, right: String)
    case stacked(base: Formula, lower: Formula?, upper: Formula?)

    var inlineText: String {
        switch self {
        case .text(let text): return text
        case .row(let elements): return elements.map(\.inlineText).joined()
        case .fraction(let top, let bottom): return "\(top.enclosed)⁄\(bottom.enclosed)"
        case .radical(let value, let index):
            return (index.map { Self.scriptText($0.inlineText, alphabet: Self.upper, prefix: "^") } ?? "") + "√" + value.enclosed
        case .scripts(let base, let lower, let upper):
            return base.enclosed
                + (lower.map { Self.scriptText($0.inlineText, alphabet: Self.lower, prefix: "_") } ?? "")
                + (upper.map { Self.scriptText($0.inlineText, alphabet: Self.upper, prefix: "^") } ?? "")
        case .matrix(let rows, let left, let right, _):
            return left + rows.map { $0.map(\.inlineText).joined(separator: ", ") }.joined(separator: "; ") + right
        case .accent(let value, let name):
            let marks = ["bar":"\u{0305}", "overline":"\u{0305}", "underline":"\u{0332}",
                         "vec":"\u{20D7}", "hat":"\u{0302}", "widehat":"\u{0302}", "dot":"\u{0307}", "ddot":"\u{0308}"]
            if value.inlineText.count == 1, let mark = marks[name] { return value.inlineText + mark }
            return "\(name)(\(value.inlineText))"
        case .boxed(let value): return value.inlineText
        case .delimited(let left, let body, let right): return left + body.inlineText + right
        case .stacked(let base, let lower, let upper):
            return base.inlineText
                + (lower.map { "_(\($0.inlineText))" } ?? "")
                + (upper.map { "^(\($0.inlineText))" } ?? "")
        }
    }

    private var enclosed: String {
        switch self {
        case .row(let items) where items.count > 1: "(\(inlineText))"
        case .fraction: "(\(inlineText))"
        case .text(let text) where text.contains(where: { $0.isWhitespace || "+−=×÷".contains($0) }):
            "(\(text))"
        default: inlineText
        }
    }

    private static let lower = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()aehijklmnoprstuvx", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"))
    private static let upper = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()in", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁱⁿ"))

    private static func scriptText(_ text: String, alphabet: [Character: Character], prefix: String) -> String {
        let converted = text.compactMap { alphabet[$0 == "−" ? "-" : $0] }
        return converted.count == text.count ? String(converted) : "\(prefix)(\(text))"
    }

    static func parse(_ source: String) -> Formula? {
        // Keep unusually large or deeply nested expressions as source text.
        guard source.count <= 4_000 else { return nil }
        var normalized = ReplyFormatting.mathWithoutComments(source).trimmingCharacters(in: .whitespacesAndNewlines)
        for (opening, closing) in [("$$", "$$"), (#"\["#, #"\]"#), (#"\("#, #"\)"#), ("$", "$")] {
            if normalized.hasPrefix(opening), normalized.hasSuffix(closing), normalized.count >= opening.count + closing.count {
                normalized = String(normalized.dropFirst(opening.count).dropLast(closing.count))
                break
            }
        }
        let characters = Array(normalized.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !characters.isEmpty else { return nil }
        var parser = FormulaParser(characters: characters)
        guard let formula = try? parser.row(until: nil, depth: 0), parser.isAtEnd else { return nil }
        return formula
    }
}

private struct FormulaParser {
    let characters: [Character]
    private var index = 0
    private enum Invalid: Error { case syntax }

    init(characters: [Character]) { self.characters = characters }
    var isAtEnd: Bool { index == characters.count }
    private var next: Character? { isAtEnd ? nil : characters[index] }

    mutating func row(until closing: Character?, depth: Int, untilRight: Bool = false) throws -> Formula {
        guard depth < 16 else { throw Invalid.syntax }
        var parts: [Formula] = []
        while let character = next, character != closing {
            if untilRight, matchesCommand("right") { break }
            if character.isWhitespace {
                index += 1
                if !parts.isEmpty, parts.last != .text(" ") { parts.append(.text(" ")) }
                continue
            }
            parts.append(try scriptedAtom(depth: depth))
        }
        if closing != nil {
            guard next == closing else { throw Invalid.syntax }
            index += 1
        }
        if parts.last == .text(" ") { parts.removeLast() }
        var merged: [Formula] = []
        var pendingText = ""
        for part in parts {
            if case .text(let value) = part {
                pendingText += value
            } else {
                if !pendingText.isEmpty { merged.append(.text(pendingText)); pendingText = "" }
                merged.append(part)
            }
        }
        if !pendingText.isEmpty { merged.append(.text(pendingText)) }
        return merged.count == 1 ? merged[0] : .row(merged)
    }

    private mutating func scriptedAtom(depth: Int) throws -> Formula {
        let base = try atom(depth: depth)
        var lower: Formula?
        var upper: Formula?
        while true {
            let beforeWhitespace = index
            skipWhitespace()
            if matchesCommand("limits") { index += 7; skipWhitespace() }
            if matchesCommand("nolimits") { index += 9; skipWhitespace() }
            if next == "_", lower == nil {
                index += 1
                lower = try argument(depth: depth)
            } else if next == "^", upper == nil {
                index += 1
                upper = try argument(depth: depth)
            } else {
                index = beforeWhitespace
                break
            }
        }
        if lower == nil && upper == nil { return base }
        return .scripts(base: base, lower: lower, upper: upper)
    }

    private mutating func argument(depth: Int) throws -> Formula {
        skipWhitespace()
        return try atom(depth: depth + 1)
    }

    private mutating func atom(depth: Int) throws -> Formula {
        guard depth < 16, let character = next, !"}_^".contains(character) else { throw Invalid.syntax }
        index += 1
        if character == "{" { return try row(until: "}", depth: depth + 1) }
        guard character == "\\" else {
            return .text(character == "-" ? "−" : String(character))
        }
        let start = index
        while let letter = next, letter.isASCII, letter.isLetter { index += 1 }
        if start == index {
            guard let literal = next, #"{ }_#$%&\,;:!|"#.contains(literal) else { throw Invalid.syntax }
            index += 1
            return .text(",;: ".contains(literal) ? " " : literal == "!" ? "" : String(literal))
        }
        let command = String(characters[start..<index])
        if let symbol = Self.symbols[command] { return .text(symbol) }
        switch command {
        case "frac", "dfrac", "tfrac":
            let top = try argument(depth: depth)
            return .fraction(top, try argument(depth: depth))
        case "binom", "dbinom", "tbinom":
            let top = try argument(depth: depth)
            let bottom = try argument(depth: depth)
            return .matrix([[top], [bottom]], left: "(", right: ")", aligned: false)
        case "begin":
            let environment = try groupSource()
            return try matrix(environment: environment, depth: depth)
        case "substack":
            let source = try groupSource()
            var parser = FormulaParser(characters: Array(#"\begin{gathered}"# + source + #"\end{gathered}"#))
            return try parser.row(until: nil, depth: depth + 1)
        case "bar", "overline", "underline", "vec", "hat", "widehat", "dot", "ddot":
            return .accent(try argument(depth: depth), command)
        case "overset", "stackrel", "underset":
            let annotation = try argument(depth: depth)
            let base = try argument(depth: depth)
            return .stacked(base: base, lower: command == "underset" ? annotation : nil,
                            upper: command == "underset" ? nil : annotation)
        case "boxed":
            return .boxed(try argument(depth: depth))
        case "sqrt":
            skipWhitespace()
            var degree: Formula?
            if next == "[" {
                index += 1
                degree = try row(until: "]", depth: depth + 1)
            }
            return .radical(try argument(depth: depth), degree)
        case "text", "textrm", "textnormal", "textbf", "textit", "operatorname":
            if command == "operatorname", next == "*" { index += 1 }
            var text = try groupSource()
            for literal in ["{", "}", "%", "&", "$", "_", "#"] {
                text = text.replacingOccurrences(of: "\\" + literal, with: literal)
            }
            return .text(text)
        case "mathrm", "mathbf", "mathit", "mathsf", "mathcal", "mathscr", "mathtt", "boldsymbol", "mathop", "mathrel":
            return try argument(depth: depth)
        case "mathbb":
            let source = try groupSource()
            let alphabet: [Character: Character] = ["R":"ℝ", "N":"ℕ", "Z":"ℤ", "Q":"ℚ", "C":"ℂ", "P":"ℙ", "H":"ℍ"]
            guard source.allSatisfy(\.isLetter) else { throw Invalid.syntax }
            return .text(String(source.map { alphabet[$0] ?? $0 }))
        case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "nonumber", "notag", "limits", "nolimits":
            return .text("")
        case "label":
            _ = try groupSource()
            return .text("")
        case "tag":
            if next == "*" { index += 1 }
            return .delimited(left: " (", body: try argument(depth: depth), right: ")")
        case "pmod":
            return .delimited(left: " (mod ", body: try argument(depth: depth), right: ")")
        case "ce":
            let source = try groupSource()
            return .text(Self.chemical(source))
        case "left":
            let left = try delimiter()
            let body = try row(until: nil, depth: depth + 1, untilRight: true)
            guard matches(#"\right"#) else { throw Invalid.syntax }
            index += 6
            return .delimited(left: left, body: body, right: try delimiter())
        case "middle", "big", "Big", "bigl", "bigr", "Bigl", "Bigr", "bigg", "Bigg", "biggl", "biggr", "Biggl", "Biggr":
            return .text(try delimiter())
        default:
            throw Invalid.syntax
        }
    }

    private func matches(_ source: String) -> Bool {
        characters[index...].starts(with: source)
    }

    private func matchesCommand(_ name: String) -> Bool {
        let command = "\\" + name
        let end = index + command.count
        return matches(command) && (end == characters.count || !characters[end].isLetter)
    }

    private mutating func delimiter() throws -> String {
        skipWhitespace()
        guard let character = next else { throw Invalid.syntax }
        if character == "\\" {
            index += 1
            if let literal = next, "{}|".contains(literal) { index += 1; return literal == "|" ? "‖" : String(literal) }
            let start = index
            while next?.isASCII == true, next?.isLetter == true { index += 1 }
            let name = String(characters[start..<index])
            guard let symbol = Self.symbols[name], ["langle", "rangle", "lvert", "rvert", "vert", "Vert", "lVert", "rVert", "lbrace", "rbrace", "lceil", "rceil", "lfloor", "rfloor"].contains(name)
            else { throw Invalid.syntax }
            return symbol
        }
        guard "()[]{}|.⟨⟩‖".contains(character) else { throw Invalid.syntax }
        index += 1
        return character == "." ? "" : String(character)
    }

    private mutating func matrix(environment: String, depth: Int) throws -> Formula {
        let delimiters: [String: (String, String)] = [
            "matrix": ("", ""), "pmatrix": ("(", ")"), "bmatrix": ("[", "]"),
            "Bmatrix": ("{", "}"), "vmatrix": ("|", "|"), "Vmatrix": ("‖", "‖"),
            "cases": ("{", ""), "dcases": ("{", ""), "array": ("", ""), "smallmatrix": ("", ""), "aligned": ("", ""), "align": ("", ""),
            "align*": ("", ""), "gathered": ("", ""), "split": ("", ""),
            "equation": ("", ""), "equation*": ("", ""), "gather": ("", ""), "gather*": ("", "")
        ]
        guard depth < 16, let (left, right) = delimiters[environment] else { throw Invalid.syntax }
        if environment == "array" {
            let columns = try groupSource()
            guard !columns.isEmpty, columns.allSatisfy({ "lcr| ".contains($0) }) else { throw Invalid.syntax }
        }
        var rows: [[Formula]] = []
        var cells: [Formula] = []
        var cellStart = index
        var braces = 0
        var nested = 0
        while let character = next {
            if matches(#"\begin{"#) {
                index += 6
                _ = try groupSource()
                nested += 1
                continue
            }
            if matches(#"\end{"#) {
                let cellEnd = index
                index += 4
                let closing = try groupSource()
                if nested > 0 { nested -= 1; continue }
                guard closing == environment, braces == 0 else { throw Invalid.syntax }
                cells.append(try matrixCell(from: cellStart, to: cellEnd, depth: depth))
                if cells != [.text("")] || rows.isEmpty { rows.append(cells) }
                guard rows.count <= 12, let columns = rows.map(\.count).max(), columns <= 8 else { throw Invalid.syntax }
                let padded = rows.map { $0 + Array(repeating: Formula.text(""), count: columns - $0.count) }
                let aligned = ["cases", "dcases", "array", "aligned", "align", "align*", "split", "gathered"].contains(environment)
                return .matrix(padded, left: left, right: right, aligned: aligned)
            }
            if braces == 0, nested == 0, character == "&" || matches(#"\\"#) {
                cells.append(try matrixCell(from: cellStart, to: index, depth: depth))
                guard cells.count <= 8 else { throw Invalid.syntax }
                if character == "&" { index += 1 }
                else {
                    rows.append(cells)
                    guard rows.count <= 12 else { throw Invalid.syntax }
                    cells = []
                    index += 2
                    skipWhitespace()
                    if next == "[" {
                        while let item = next, item != "]" { index += 1 }
                        guard next == "]" else { throw Invalid.syntax }
                        index += 1
                    }
                }
                cellStart = index
                continue
            }
            if character == "\\" { index += min(2, characters.count - index); continue }
            if character == "{" { braces += 1 }
            if character == "}" { braces -= 1 }
            guard braces >= 0 else { throw Invalid.syntax }
            index += 1
        }
        throw Invalid.syntax
    }

    private func matrixCell(from start: Int, to end: Int, depth: Int) throws -> Formula {
        let source = String(characters[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        if source.isEmpty { return .text("") }
        var parser = FormulaParser(characters: Array(source))
        return try parser.row(until: nil, depth: depth + 1)
    }

    private mutating func groupSource() throws -> String {
        skipWhitespace()
        guard next == "{" else { throw Invalid.syntax }
        index += 1
        let start = index
        var depth = 1
        while let character = next {
            if character == "\\", index + 1 < characters.count,
               "{}\\".contains(characters[index + 1]) {
                index += 2
                continue
            }
            if character == "{" { depth += 1 }
            if character == "}" { depth -= 1 }
            if depth == 0 {
                let value = String(characters[start..<index])
                index += 1
                return value
            }
            index += 1
        }
        throw Invalid.syntax
    }

    private mutating func skipWhitespace() {
        while next?.isWhitespace == true { index += 1 }
    }

    private static func chemical(_ source: String) -> String {
        let subscripts = Array("₀₁₂₃₄₅₆₇₈₉")
        var normalized = source.replacingOccurrences(of: "<=>", with: "⇌")
            .replacingOccurrences(of: "<->", with: "↔")
            .replacingOccurrences(of: "->", with: "→")
            .replacingOccurrences(of: "<-", with: "←")
        let charges = try! NSRegularExpression(pattern: #"\^(?:\{([0-9]*[+-])\}|([0-9]*[+-]))"#)
        let superscripts = Dictionary(uniqueKeysWithValues: zip("0123456789+-", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻"))
        for match in charges.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)).reversed() {
            guard let range = Range(match.range, in: normalized),
                  let body = Range(match.range(at: 1), in: normalized) ?? Range(match.range(at: 2), in: normalized)
            else { continue }
            let charge = String(normalized[body].map { superscripts[$0] ?? $0 })
            normalized.replaceSubrange(range, with: charge)
        }
        var result = ""
        var isFormula = false
        for character in normalized {
            if character.isASCII, let digit = character.wholeNumberValue, isFormula, digit < 10 {
                result.append(subscripts[digit])
            } else {
                result.append(character)
                isFormula = character.isLetter || character == ")" || character == "]"
            }
        }
        return result
    }

    private static let symbols: [String: String] = [
        "alpha":"α", "beta":"β", "gamma":"γ", "delta":"δ", "epsilon":"ε", "varepsilon":"ϵ",
        "zeta":"ζ", "eta":"η", "theta":"θ", "vartheta":"ϑ", "iota":"ι", "kappa":"κ", "lambda":"λ",
        "mu":"μ", "nu":"ν", "xi":"ξ", "pi":"π", "rho":"ρ", "sigma":"σ", "tau":"τ", "upsilon":"υ",
        "phi":"φ", "varphi":"ϕ", "chi":"χ", "psi":"ψ", "omega":"ω", "Gamma":"Γ", "Delta":"Δ",
        "Theta":"Θ", "Lambda":"Λ", "Xi":"Ξ", "Pi":"Π", "Sigma":"Σ", "Phi":"Φ", "Psi":"Ψ", "Omega":"Ω",
        "times":"×", "cdot":"·", "div":"÷", "pm":"±", "mp":"∓", "le":"≤", "leq":"≤", "ge":"≥",
        "geq":"≥", "ne":"≠", "neq":"≠", "approx":"≈", "equiv":"≡", "propto":"∝", "infty":"∞",
        "partial":"∂", "nabla":"∇", "sum":"∑", "prod":"∏", "int":"∫", "iint":"∬", "oint":"∮",
        "rightarrow":"→", "leftarrow":"←", "leftrightarrow":"↔", "to":"→", "Rightarrow":"⇒",
        "Leftarrow":"⇐", "Leftrightarrow":"⇔", "uparrow":"↑", "downarrow":"↓", "mapsto":"↦",
        "in":"∈", "notin":"∉", "subset":"⊂", "subseteq":"⊆", "supset":"⊃", "cup":"∪", "cap":"∩",
        "forall":"∀", "exists":"∃", "emptyset":"∅", "angle":"∠", "degree":"°", "circ":"°",
        "ell":"ℓ", "hbar":"ℏ", "angstrom":"Å", "ohm":"Ω", "micro":"μ", "ldots":"…", "cdots":"⋯", "langle":"⟨", "rangle":"⟩",
        "lvert":"|", "rvert":"|", "vert":"|", "Vert":"‖", "lVert":"‖", "rVert":"‖", "lbrace":"{", "rbrace":"}", "quad":"  ", "qquad":"   ",
        "sin":"sin", "cos":"cos", "tan":"tan", "log":"log", "ln":"ln", "exp":"exp", "lim":"lim",
        "arcsin":"arcsin", "arccos":"arccos", "arctan":"arctan", "cot":"cot", "sec":"sec", "csc":"csc",
        "sinh":"sinh", "cosh":"cosh", "tanh":"tanh", "min":"min", "max":"max", "sup":"sup", "inf":"inf",
        "det":"det", "gcd":"gcd", "bmod":"mod", "mod":"mod", "Pr":"Pr", "lceil":"⌈", "rceil":"⌉",
        "lfloor":"⌊", "rfloor":"⌋", "triangle":"△", "perp":"⊥", "parallel":"∥",
        "because":"∵", "therefore":"∴", "vdots":"⋮", "ddots":"⋱", "dots":"…", "setminus":"∖",
        "subsetneq":"⊊", "supseteq":"⊇", "implies":"⇒", "iff":"⇔", "gets":"←", "checkmark":"✓",
        "land":"∧", "wedge":"∧", "lor":"∨", "vee":"∨", "neg":"¬", "lnot":"¬", "nexists":"∄",
        "bigcup":"⋃", "bigcap":"⋂", "iiiint":"⨌", "iiint":"∭", "oiint":"∯", "coprod":"∐",
        "sim":"∼", "simeq":"≃", "cong":"≅", "ll":"≪", "gg":"≫", "lesssim":"≲", "gtrsim":"≳",
        "otimes":"⊗", "oplus":"⊕", "odot":"⊙", "cdotp":"·", "bullet":"•", "ast":"∗",
        "top":"⊤", "bot":"⊥", "vdash":"⊢", "models":"⊨", "aleph":"ℵ", "Re":"Re", "Im":"Im",
        "liminf":"lim inf", "limsup":"lim sup", "arg":"arg", "ker":"ker", "dim":"dim", "hom":"hom",
        "enspace":" ", "thinspace":" ", "space":" "
    ]
}
