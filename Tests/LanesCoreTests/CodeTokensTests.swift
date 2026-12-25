import Foundation
import Testing
@testable import LanesCore

@Suite("Colouring code")
struct CodeTokensTests {
    /// Each coloured piece as "kind:text", in order.
    private func pieces(_ code: String, _ language: String) -> [String] {
        CodeTokens.tokens(in: code, language: language).map { "\($0.kind.rawValue):\((code as NSString).substring(with: $0.range))" }
    }

    @Test func typeScript() {
        #expect(pieces("const sum = add(1.5, 'it\\'s') // one", "ts") == ["keyword:const", "call:add", "number:1.5", "text:'it\\'s'", "comment:// one"])
        #expect(pieces("list.default()", "ts") == ["call:default"], "a keyword after a dot is a name")
        #expect(pieces("let x: Line = `a\nb`", "ts") == ["keyword:let", "type:Line", "text:`a\nb`"])
    }

    @Test func textThatNeverCloses() {
        #expect(pieces("a = \"open\nlet b", "js") == ["text:\"open", "keyword:let"])
        #expect(pieces("fn f<'a>(x: &'a str) { '\\n' 'b' }", "rs") == ["keyword:fn", "text:'\\n'", "text:'b'"])
        #expect(pieces("/* never closed", "swift") == ["comment:/* never closed"])
        #expect(pieces("\"\\", "js") == ["text:\"\\"])
    }

    @Test func pythonAndShell() {
        #expect(pieces("def go(self):  # note\n  \"\"\"two\nlines\"\"\"", "python") == ["keyword:def", "call:go", "keyword:self", "comment:# note", "text:\"\"\"two\nlines\"\"\""])
        #expect(pieces("echo $HOME ${name} a#b", "bash") == ["key:$HOME", "key:${name}"])
    }

    @Test func dataAndSettings() {
        #expect(pieces("{\"a\": \"b\", \"n\": -2, \"on\": true}", "json") == ["key:\"a\"", "text:\"b\"", "key:\"n\"", "number:-2", "key:\"on\"", "keyword:true"])
        #expect(pieces("name: shop # x\n[tool]\nport = 80", "yaml") == ["key:name", "comment:# x", "type:[tool]", "key:port", "number:80"])
        #expect(pieces("SELECT id FROM t -- all", "sql") == ["keyword:SELECT", "keyword:FROM", "comment:-- all"])
    }

    @Test func pagesAndStyles() {
        #expect(pieces("<p class=\"a\">if</p><!-- x -->", "html") == ["tag:<p", "key:class", "text:\"a\"", "tag:>", "tag:</p", "tag:>", "comment:<!-- x -->"])
        #expect(pieces("<style>b{color:#fff}</style>", "html") == ["tag:<style", "tag:>", "tag:b", "key:color", "number:#fff", "tag:</style", "tag:>"])
        #expect(pieces("a{margin:0 4px;width:calc(1px)}", "css") == ["tag:a", "key:margin", "number:0", "number:4", "number:px", "key:width", "call:calc", "number:1", "number:px"])
    }

    @Test func plainTextStaysPlain() {
        #expect(pieces("if this is a note", "md") == [])
        #expect(pieces("if this", "") == [])
    }

    @Test func rangesStayInside() {
        for code in ["", "'", "\"", "<", "<!--", "</", "$", "@", "#", "-", "\\", "a{b:", "{\"a", "'''", "🙂 'é' let", "<style", "<script>x"] {
            for language in ["ts", "py", "sh", "json", "yaml", "css", "html", "sql", "swift", "rs"] {
                for token in CodeTokens.tokens(in: code, language: language) {
                    #expect(NSMaxRange(token.range) <= code.utf16.count, "\(language): \(code)")
                    #expect(token.range.length > 0)
                }
            }
        }
    }
}
