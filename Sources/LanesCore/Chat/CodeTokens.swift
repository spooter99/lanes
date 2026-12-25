import Foundation

/// Finds the words worth a colour in a piece of code: comments, text, numbers, keywords and names.
/// One pass from start to end, light enough for a long file, and close enough for reading any
/// common language. What it doesn't know stays plain.
public enum CodeTokens {
    public enum Kind: String, Sendable, CaseIterable {
        case comment, text, number, keyword
        /// A type, or anything named like one.
        case type
        /// A function being called or made.
        case call
        /// A setting's or an attribute's name: `color:` in CSS, `"name":` in JSON, `class=` in HTML.
        case key
        /// An HTML tag.
        case tag
    }

    public struct Token: Equatable, Sendable {
        public let kind: Kind
        /// Where it is, counted as NSString does.
        public let range: NSRange

        public init(_ kind: Kind, _ range: NSRange) {
            self.kind = kind
            self.range = range
        }
    }

    /// `language` is a name or a file's extension: "ts", "python", "swift".
    public static func tokens(in code: String, language: String) -> [Token] {
        guard let family = Family(language.lowercased()) else { return [] }
        var scanner = Scanner(Array(code.utf16))
        scanner.scan(family, to: scanner.source.count)
        return scanner.tokens
    }

    // MARK: Languages

    private enum Family {
        case markup, style, json, settings
        /// `oneCharacter`: '…' holds a single character (C, Rust, Go), so a lone ' isn't the start of a text.
        case program(comments: Comments, keywords: Set<String>, anyCase: Bool = false, oneCharacter: Bool = false)

        init?(_ language: String) {
            switch language {
            case "html", "htm", "xml", "svg", "vue", "svelte", "plist", "xhtml": self = .markup
            case "css", "scss", "less", "sass": self = .style
            case "json", "jsonc", "json5", "jsonl", "webmanifest": self = .json
            case "yaml", "yml", "toml", "ini", "env", "properties", "conf", "editorconfig", "gitconfig": self = .settings
            case "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts", "javascript", "typescript":
                self = .program(comments: .slashes, keywords: Words.script)
            case "swift": self = .program(comments: .slashes, keywords: Words.swift)
            case "py", "python", "pyi": self = .program(comments: .hash, keywords: Words.python)
            case "rb", "ruby", "rake", "gemspec", "pl", "perl", "r", "ex", "exs", "elixir", "nix":
                self = .program(comments: .hash, keywords: Words.ruby)
            case "sh", "bash", "zsh", "fish", "shell", "console", "makefile", "make", "mk", "dockerfile", "docker":
                self = .program(comments: .hash, keywords: Words.shell)
            case "sql", "psql", "mysql", "sqlite": self = .program(comments: .dashes, keywords: Words.sql, anyCase: true)
            case "lua", "hs", "haskell", "elm": self = .program(comments: .dashes, keywords: Words.common)
            case "", "text", "txt", "plain", "plaintext", "log", "output", "csv", "tsv", "md", "markdown", "diff", "patch", "lock": return nil
            case "php", "dart", "groovy", "gradle": self = .program(comments: .slashes, keywords: Words.common)
            default: self = .program(comments: .slashes, keywords: Words.common, oneCharacter: true)
            }
        }
    }

    private enum Comments { case slashes, hash, dashes }

    private enum Words {
        static func set(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
        static let script = set("abstract any as asserts async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface is keyof let namespace never new null number object of override private protected public readonly return satisfies set static string super switch symbol this throw true try type typeof undefined unknown var void while with yield")
        static let swift = set("actor any as associatedtype async await break case catch class continue convenience default defer deinit do dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let mutating nil nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while willSet didSet")
        static let python = set("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield")
        static let ruby = set("alias and begin break case class def defmodule defp defined do else elsif end ensure false for fn if import in inherit let library module my next nil not or raise redo require rescue retry return self sub super then true undef unless until use when while with yield TRUE FALSE NULL")
        static let shell = set("alias break case continue declare do done elif else esac eval exec exit export fi for function if in local readonly return set shift source then trap unset until while FROM RUN COPY ADD CMD ENTRYPOINT ENV ARG WORKDIR EXPOSE USER VOLUME LABEL AS ifeq ifneq ifdef endif include")
        static let sql = set("add all alter and as asc begin between by case cascade check column commit constraint create cross database default delete desc distinct drop else end exists false foreign from full function group having if in index inner insert into is join key left like limit not null offset on or order outer primary references returning right rollback select set table then transaction trigger true union unique update using values view when where with")
        static let common = set("abstract as async auto await bool boolean break byte case catch chan char class const constexpr continue crate data def default defer delete do double dyn else enum export extends extern false final finally float fn for foreach from func function get go goto guard if impl implements import in include inline instanceof int interface internal is let local long loop match mod module move mut mutable namespace new nil not null nullptr object of open operator or out override package private protected pub public readonly ref return sealed select self set short signed sizeof static string struct super switch template then this throw throws trait true try type typedef typename union unsafe unsigned use using val var virtual void volatile when where while with yield")
    }

    // MARK: Reading

    private struct Scanner {
        let source: [UInt16]
        var tokens: [Token] = []
        private var at = 0

        init(_ source: [UInt16]) { self.source = source }

        mutating func scan(_ family: Family, to end: Int) {
            switch family {
            case .markup: markup(to: end)
            case .style: style(to: end)
            case .json: json(to: end)
            case .settings: settings(to: end)
            case .program(let comments, let keywords, let anyCase, let oneCharacter): program(comments, keywords, anyCase, oneCharacter, to: end)
            }
            at = max(at, end)
        }

        // MARK: Programs

        private mutating func program(_ comments: Comments, _ keywords: Set<String>, _ anyCase: Bool, _ oneCharacter: Bool = false, to end: Int) {
            while at < end {
                let c = source[at]
                if comment(comments, to: end) { continue }
                if c == .quote || c == .apostrophe || c == .backtick {
                    // A lifetime in Rust, or a lone apostrophe: only text when it closes where it should.
                    if c == .apostrophe, !closesOnLine(c, to: oneCharacter ? min(end, at + 12) : end, atOnce: oneCharacter) { at += 1; continue }
                    string(c, manyLines: c == .backtick, to: end)
                } else if c.isDigit, at == 0 || !source[at - 1].isWord {
                    number(to: end)
                } else if c == .dollar, comments == .hash, at + 1 < end, source[at + 1].isWord || source[at + 1] == .openBrace {
                    let start = at
                    at += source[at + 1] == .openBrace ? 2 : 1
                    while at < end, source[at].isWord { at += 1 }
                    if at < end, source[start + 1] == .openBrace, source[at] == .closeBrace { at += 1 }
                    add(.key, from: start)
                } else if c == .at, at + 1 < end, source[at + 1].isLetter {
                    let start = at
                    at += 1
                    while at < end, source[at].isWord { at += 1 }
                    add(.keyword, from: start)
                } else if c.isLetter {
                    word(keywords, anyCase, to: end)
                } else {
                    at += 1
                }
            }
        }

        private mutating func word(_ keywords: Set<String>, _ anyCase: Bool, to end: Int) {
            let start = at
            var hasLower = false
            while at < end, source[at].isWord {
                if source[at].isLower { hasLower = true }
                at += 1
            }
            let text = String(decoding: source[start..<at], as: UTF16.self)
            // After a dot it's a name, whatever it's called: `list.default`, `item.in`.
            let named = start > 0 && source[start - 1] == .dot
            if !named, keywords.contains(anyCase ? text.lowercased() : text) {
                add(.keyword, from: start)
            } else if source[start].isUpper, hasLower {
                add(.type, from: start)
            } else if at < end, source[at] == .openParen {
                add(.call, from: start)
            }
        }

        private mutating func comment(_ style: Comments, to end: Int) -> Bool {
            let c = source[at], next = at + 1 < end ? source[at + 1] : 0
            switch style {
            case .slashes where c == .slash && next == .slash, .dashes where c == .dash && next == .dash: break
            case .slashes where c == .slash && next == .star, .dashes where c == .slash && next == .star:
                block(ending: [.star, .slash], .comment, to: end)
                return true
            // In a shell, "#" starts a comment only after a space: `$#`, `a#b` are words.
            case .hash where c == .hash && (at == 0 || source[at - 1].isSpace): break
            default: return false
            }
            let start = at
            while at < end, source[at] != .newline { at += 1 }
            add(.comment, from: start)
            return true
        }

        // MARK: Settings and data

        private mutating func json(to end: Int) {
            while at < end {
                let c = source[at]
                if comment(.slashes, to: end) { continue }
                if c == .quote {
                    let start = at
                    skipString(c, manyLines: false, to: end)
                    var after = at
                    while after < end, source[after].isSpace { after += 1 }
                    add(after < end && source[after] == .colon ? .key : .text, from: start)
                } else if c.isDigit || (c == .dash && at + 1 < end && source[at + 1].isDigit) {
                    number(to: end)
                } else if c.isLetter {
                    let start = at
                    while at < end, source[at].isWord { at += 1 }
                    if ["true", "false", "null"].contains(String(decoding: source[start..<at], as: UTF16.self)) { add(.keyword, from: start) }
                } else {
                    at += 1
                }
            }
        }

        private mutating func settings(to end: Int) {
            while at < end {
                // A line at a time: `name: value`, `name = value`, `[section]`.
                var lineEnd = at
                while lineEnd < end, source[lineEnd] != .newline { lineEnd += 1 }
                while at < lineEnd, source[at].isSpace || source[at] == .dash { at += 1 }
                if at < lineEnd, source[at] == .openBracket, let close = source[at..<lineEnd].firstIndex(of: .closeBracket) {
                    let start = at
                    at = close + 1
                    add(.type, from: start)
                } else if at < lineEnd, source[at] != .hash, source[at] != .quote, source[at] != .apostrophe {
                    let start = at
                    var name = at
                    while name < lineEnd, source[name].isWord || source[name] == .dash || source[name] == .dot || source[name] == .slash { name += 1 }
                    var sign = name
                    while sign < lineEnd, source[sign].isSpace { sign += 1 }
                    if name > start, sign < lineEnd, source[sign] == .colon || source[sign] == .equals {
                        at = name
                        add(.key, from: start)
                    }
                }
                program(.hash, ["true", "false", "null", "yes", "no", "on", "off"], false, to: lineEnd)
                at = lineEnd + 1
            }
        }

        // MARK: Pages

        private mutating func style(to end: Int) {
            var depth = 0
            while at < end {
                let c = source[at]
                if comment(.slashes, to: end) { continue }
                switch c {
                case .quote, .apostrophe: string(c, manyLines: false, to: end)
                case .openBrace: depth += 1; at += 1
                case .closeBrace: depth = max(0, depth - 1); at += 1
                case .hash where depth > 0:
                    let start = at
                    at += 1
                    while at < end, source[at].isWord { at += 1 }
                    add(.number, from: start)
                case .at:
                    let start = at
                    at += 1
                    while at < end, source[at].isWord || source[at] == .dash { at += 1 }
                    add(.keyword, from: start)
                case _ where c.isDigit && (at == 0 || !(source[at - 1].isWord || source[at - 1] == .dash && at > 1 && source[at - 2].isWord)):
                    number(to: end)
                    // Its unit.
                    let start = at
                    while at < end, source[at].isLetter || source[at] == .percent { at += 1 }
                    if at > start { add(.number, from: start) }
                case _ where c.isLetter || c == .dash:
                    let start = at
                    while at < end, source[at].isWord || source[at] == .dash { at += 1 }
                    if at < end, source[at] == .openParen { add(.call, from: start) }
                    else if depth > 0, at < end, source[at] == .colon, isDeclaration(from: start) { add(.key, from: start) }
                    else if depth == 0 { add(.tag, from: start) }
                default: at += 1
                }
            }
        }

        /// `color:` after a brace, a semicolon or a line's start, rather than `a:hover`.
        private func isDeclaration(from start: Int) -> Bool {
            var before = start - 1
            while before >= 0, source[before].isSpace { before -= 1 }
            return before < 0 || [.openBrace, .semicolon, .slash].contains(source[before])
        }

        private mutating func markup(to end: Int) {
            while at < end {
                guard source[at] == .less else { at += 1; continue }
                if matches("<!--") {
                    block(ending: [.dash, .dash, .greater], .comment, to: end)
                    continue
                }
                let start = at
                at += 1
                if at < end, source[at] == .slash || source[at] == .bang || source[at] == .question { at += 1 }
                guard at < end, source[at].isLetter else { continue }
                let nameStart = at
                while at < end, source[at].isWord || source[at] == .dash || source[at] == .colon { at += 1 }
                let name = String(decoding: source[nameStart..<at], as: UTF16.self).lowercased()
                add(.tag, from: start)
                // Its attributes, to the closing bracket.
                while at < end, source[at] != .greater {
                    let c = source[at]
                    if c == .quote || c == .apostrophe {
                        string(c, manyLines: true, to: end)
                    } else if c.isLetter || c == .at || c == .colon {
                        let word = at
                        while at < end, source[at].isWord || [.dash, .colon, .at, .dot].contains(source[at]) { at += 1 }
                        add(.key, from: word)
                    } else {
                        at += 1
                    }
                }
                if at < end {
                    let close = at > start && source[at - 1] == .slash ? at - 1 : at
                    at += 1
                    add(.tag, from: close)
                }
                // What's inside a style or a script has a language of its own.
                if source[start + 1] != .slash, name == "style" || name == "script" {
                    let inside = close(of: name, to: end)
                    scan(name == "style" ? .style : .program(comments: .slashes, keywords: Words.script), to: inside)
                    at = inside
                }
            }
        }

        private func close(of tag: String, to end: Int) -> Int {
            let closing = Array("</\(tag)".utf16)
            var i = at
            while i + closing.count <= end {
                if source[i] == .less, zip(source[i..<(i + closing.count)], closing).allSatisfy({ $0 == $1 || $0 | 0x20 == $1 }) { return i }
                i += 1
            }
            return end
        }

        // MARK: Pieces

        private mutating func add(_ kind: Kind, from start: Int) {
            tokens.append(Token(kind, NSRange(location: start, length: at - start)))
        }

        private func matches(_ text: String) -> Bool {
            let wanted = Array(text.utf16)
            return at + wanted.count <= source.count && source[at..<(at + wanted.count)].elementsEqual(wanted)
        }

        private mutating func block(ending: [UInt16], _ kind: Kind, to end: Int) {
            let start = at
            at += 2
            while at < end {
                if at + ending.count <= end, source[at..<(at + ending.count)].elementsEqual(ending) { at += ending.count; break }
                at += 1
            }
            add(kind, from: start)
        }

        private mutating func string(_ quote: UInt16, manyLines: Bool, to end: Int) {
            let start = at
            // """ in Swift and Python: to the next three.
            if quote != .backtick, at + 2 < end, source[at + 1] == quote, source[at + 2] == quote {
                at += 3
                while at < end, !(at + 2 < end && source[at] == quote && source[at + 1] == quote && source[at + 2] == quote) { at += 1 }
                at = min(end, at + 3)
            } else {
                skipString(quote, manyLines: manyLines, to: end)
            }
            add(.text, from: start)
        }

        private mutating func skipString(_ quote: UInt16, manyLines: Bool, to end: Int) {
            at += 1
            while at < end {
                let c = source[at]
                if c == .backslash { at += 2; continue }
                if c == .newline, !manyLines { return }
                at += 1
                if c == quote { return }
            }
            at = min(at, end)
        }

        /// `atOnce`: after a single character, or an escape such as '\n'.
        private func closesOnLine(_ quote: UInt16, to end: Int, atOnce: Bool) -> Bool {
            var i = at + 1
            if atOnce, i + 1 < end, source[i] != .backslash { return source[i + 1] == quote }
            while i < end, source[i] != .newline {
                if source[i] == .backslash { i += 2; continue }
                if source[i] == quote { return true }
                i += 1
            }
            return false
        }

        private mutating func number(to end: Int) {
            let start = at
            at += 1
            while at < end, source[at].isHex || source[at] == .dot && at + 1 < end && source[at + 1].isDigit || [0x78, 0x6F, 0x5F].contains(source[at]) { at += 1 }
            add(.number, from: start)
        }
    }
}

private extension UInt16 {
    static let quote: UInt16 = 0x22, apostrophe: UInt16 = 0x27, backtick: UInt16 = 0x60, backslash: UInt16 = 0x5C
    static let slash: UInt16 = 0x2F, star: UInt16 = 0x2A, hash: UInt16 = 0x23, dash: UInt16 = 0x2D, dot: UInt16 = 0x2E
    static let colon: UInt16 = 0x3A, semicolon: UInt16 = 0x3B, equals: UInt16 = 0x3D, at: UInt16 = 0x40, dollar: UInt16 = 0x24
    static let less: UInt16 = 0x3C, greater: UInt16 = 0x3E, bang: UInt16 = 0x21, question: UInt16 = 0x3F, percent: UInt16 = 0x25
    static let openParen: UInt16 = 0x28, openBrace: UInt16 = 0x7B, closeBrace: UInt16 = 0x7D
    static let openBracket: UInt16 = 0x5B, closeBracket: UInt16 = 0x5D, newline: UInt16 = 0x0A

    var isDigit: Bool { self >= 0x30 && self <= 0x39 }
    var isUpper: Bool { self >= 0x41 && self <= 0x5A }
    var isLower: Bool { self >= 0x61 && self <= 0x7A }
    var isHex: Bool { isDigit || (self >= 0x41 && self <= 0x46) || (self >= 0x61 && self <= 0x66) }
    /// A letter in any script, or an underscore.
    var isLetter: Bool { isUpper || isLower || self == 0x5F || self > 0xBF }
    var isWord: Bool { isLetter || isDigit }
    var isSpace: Bool { self == 0x20 || self == 0x09 || self == 0x0A || self == 0x0D }
}
