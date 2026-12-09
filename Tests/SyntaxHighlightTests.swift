import Foundation

@main
struct SyntaxHighlightTests {
    static func main() throws {
        try escapeAndInjectionChecks()
        try optionChecks()
        try languageAndThemeChecks()
        try lexingChecks()
        print("语法高亮 \(SyntaxHighlight.Language.allCases.count) 种语言、3 主题，转义/注入/行号/空输入/一致性检查通过")
    }

    static func escapeAndInjectionChecks() throws {
        let output = SyntaxHighlight.highlight(
            #"if (a < b && c > d) { x = "他说</pre><script>alert(1)</script>"; }"#,
            language: .javascript
        )
        precondition(output.html.contains("&lt;") && output.html.contains("&amp;&amp;"))
        precondition(output.html.contains("&quot;他说&lt;/pre&gt;&lt;script&gt;alert(1)&lt;/script&gt;&quot;"))
        precondition(!output.html.contains("<script>"))
        precondition(!output.html.contains("他说</pre>"))
        precondition(!output.html.contains("alert(1)</script>"))

        // 标签源码本身也要整体转义，不允许未转义注入
        let markup = SyntaxHighlight.highlight(#"<p class='x'>&amp;</p><!-- 评 -->>"#, language: .html)
        precondition(markup.html.contains("&lt;p"))
        precondition(!markup.html.contains("<p "))
        precondition(!markup.html.contains("<!--"))
        precondition(markup.html.contains("&lt;!--"))

        let singleQuote = SyntaxHighlight.highlight("'a&#39;b'", language: .python)
        precondition(singleQuote.html.contains("&#39;"))

        // 反斜杠字符串转义不吞转义符后的字符
        let escaped = SyntaxHighlight.highlight(#""a\"b""#, language: .swift)
        precondition(escaped.plainText == #""a\"b""#)
    }

    static func optionChecks() throws {
        let code = "let a = 1\nlet b = 2"
        let withNumbers = SyntaxHighlight.highlight(code, language: .swift, options: .init(showLineNumbers: true))
        precondition(withNumbers.html.contains("sh-line-number"))
        precondition(withNumbers.html.contains(">1<") && withNumbers.html.contains(">2<"))
        let withoutNumbers = SyntaxHighlight.highlight(code, language: .swift, options: .default)
        precondition(!withoutNumbers.html.contains("sh-line-number"))

        var options = SyntaxHighlight.Options.default
        precondition(options.showLineNumbers == false && options.border == true && options.fontSize == 12)
        options.fontFamily = "Menlo <i>, monospace"
        options.fontSize = 999
        let styled = SyntaxHighlight.highlight("x", language: .c, options: options)
        precondition(styled.html.contains("font-family:Menlo &lt;i&gt;, monospace"))
        precondition(styled.html.contains("font-size:200px"))

        var bordered = SyntaxHighlight.Options.default
        bordered.border = false
        precondition(SyntaxHighlight.highlight("x", language: .c, options: bordered).html.contains("border:0"))

        // 空输入与纯换行输入
        let empty = SyntaxHighlight.highlight("", language: .python)
        precondition(empty.html.contains("<div") && empty.plainText.isEmpty)
        let blank = SyntaxHighlight.highlight("\n\n", language: .python)
        precondition(blank.plainText == "\n\n")
    }

    static func languageAndThemeChecks() throws {
        precondition(SyntaxHighlight.Language.allCases.count == 29)
        precondition(SyntaxHighlight.Theme.allCases.count == 3)
        for theme in SyntaxHighlight.Theme.allCases {
            precondition(!theme.displayName.isEmpty)
        }
        let sample = "func test() { return \"<&>\" } // 注释\n#tag 42"
        for language in SyntaxHighlight.Language.allCases {
            let output = SyntaxHighlight.highlight(sample, language: language)
            precondition(!output.html.isEmpty)
            precondition(output.html.hasPrefix("<div"))
            precondition(output.html.contains("data-language=\"\(language.displayName)\""))
            precondition(output.html.contains("&lt;"))
            precondition(output.plainText == sample)
            precondition(SyntaxHighlight.Language(displayName: language.displayName) == language)
        }
        precondition(SyntaxHighlight.Language(displayName: "js") == .javascript)
        precondition(SyntaxHighlight.Language(displayName: "PL/SQL") == .plsql)
        precondition(SyntaxHighlight.Language(displayName: "TeX/LaTeX") == .tex)
        precondition(SyntaxHighlight.Language(displayName: "Visual Basic") == .vb)
        precondition(SyntaxHighlight.Language(displayName: "batch") == .batch)
        precondition(SyntaxHighlight.Language(displayName: "NoSuchLanguage") == nil)
        precondition(SyntaxHighlight.Language(displayName: "") == nil)

        // 主题只是配色差异：正文一致，仅颜色不同
        let outputs = SyntaxHighlight.Theme.allCases.map {
            SyntaxHighlight.highlight("return 42", language: .swift, options: .init(border: false, theme: $0))
        }
        let bodies = outputs.map {
            $0.html.replacingOccurrences(of: "#[0-9A-Fa-f]{6}", with: "", options: .regularExpression)
        }
        let keywords = SyntaxHighlight.Theme.allCases.map { $0.paletteKeyword }
        precondition(Set(bodies).count == 1)
        precondition(Set(keywords).count == keywords.count)
        for output in outputs {
            precondition(output.plainText == "return 42")
        }
    }

    static func lexingChecks() throws {
        let python = SyntaxHighlight.highlight(
            """
            # 行注释
            x = "字符串" + 'b'
            if True: pass
            """,
            language: .python
        )
        precondition(python.html.contains("sh-comment"))
        precondition(python.html.contains("sh-string"))
        precondition(python.html.contains("sh-keyword"))

        let html = SyntaxHighlight.highlight(
            #"<!DOCTYPE html><body data-x="1"><!-- c --></body>"#,
            language: .html
        )
        precondition(html.html.contains("sh-markup"))
        precondition(html.html.contains("sh-comment"))
        precondition(html.html.contains("sh-string"))

        let css = SyntaxHighlight.highlight("a { color: red } /* c */", language: .css)
        precondition(css.html.contains("sh-comment"))

        let batch = SyntaxHighlight.highlight(":: 注释\nECHO ON", language: .batch)
        precondition(batch.html.contains("sh-comment") && batch.html.contains("sh-keyword"))

        // 多行块注释与未闭合字符串不崩溃
        _ = SyntaxHighlight.highlight("/* 多行\n注释 */", language: .c)
        _ = SyntaxHighlight.highlight("\"未闭合", language: .java)
        _ = SyntaxHighlight.highlight("<div 未闭合", language: .xml)

        // plainText 与原文完全一致（含制表符、CRLF、中文）
        let tricky = "a\tb\r\nc 中文 'quote' <tag> &amp;"
        for language in SyntaxHighlight.Language.allCases {
            precondition(SyntaxHighlight.highlight(tricky, language: language).plainText == tricky)
        }
    }
}

private extension SyntaxHighlight.Theme {
    var paletteKeyword: String {
        switch self {
        case .xcode: return "#9B2393"
        case .visualStudio: return "#0000FF"
        case .eclipse: return "#7F0055"
        }
    }
}
