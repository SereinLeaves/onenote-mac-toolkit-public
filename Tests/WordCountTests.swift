import Foundation

@main
struct WordCountTests {
    static func main() throws {
        try testEmpty()
        try testChinese()
        try testMixed()
        try testPunctuation()
        try testHTML()
        try testEntities()
        try testScriptsStripped()
        try testSummary()
        print("WordCountTests：中英文/HTML/实体/摘要检查通过")
    }

    private static func testEmpty() throws {
        let stats = WordCount.count("")
        precondition(stats.total == 0)
        precondition(stats.characters == 0)
        precondition(stats.lines == 0)
        precondition(stats.paragraphs == 0)
    }

    private static func testChinese() throws {
        let stats = WordCount.count("你好世界")
        precondition(stats.cjkCharacters == 4, "\(stats)")
        precondition(stats.latinWords == 0)
        precondition(stats.total == 4)
        precondition(stats.charactersWithoutWhitespace == 4)
    }

    private static func testMixed() throws {
        let stats = WordCount.count("中文 English words 123")
        precondition(stats.cjkCharacters == 2, "\(stats)")
        precondition(stats.latinWords == 3, "英文单词应识别为 3 个：\(stats)")
        precondition(stats.total == 5)

        let multiline = WordCount.count("第一行\n\n第二行\n")
        precondition(multiline.lines == 4, "\(multiline.lines)")
        precondition(multiline.paragraphs == 2)
    }

    private static func testPunctuation() throws {
        let stats = WordCount.count("你好，世界！Hello, world.")
        precondition(stats.cjkCharacters == 4, "标点不计入中文字符：\(stats)")
        precondition(stats.latinWords == 2)
    }

    private static func testHTML() throws {
        let html = "<p>你好</p><p>hello world</p><div>第三段</div>"
        let stats = WordCount.countHTML(html)
        precondition(stats.cjkCharacters == 5, "\(stats)")
        precondition(stats.latinWords == 2)
        let text = WordCount.plainText(fromHTML: html)
        precondition(!text.contains("<"), text)
        precondition(text.contains("你好"))
        precondition(text.contains("hello world"))
    }

    private static func testEntities() throws {
        let text = WordCount.plainText(fromHTML: "A&amp;B &lt;C&gt; &#20013; &#x6587; &quot;引号&quot;")
        precondition(text.contains("A&B"), text)
        precondition(text.contains("<C>"), text)
        precondition(text.contains("中"), text)
        precondition(text.contains("文"), text)
        precondition(text.contains("\"引号\""), text)
    }

    private static func testScriptsStripped() throws {
        let html = "<style>p{color:red}</style><script>var a=1</script><p>正文</p>"
        let stats = WordCount.countHTML(html)
        precondition(stats.cjkCharacters == 2, "脚本样式不应计入：\(stats)")
        precondition(stats.latinWords == 0, "\(stats)")
    }

    private static func testSummary() throws {
        let summary = WordCount.summary(WordCount.count("中 English"))
        precondition(summary.contains("总字数"))
        precondition(summary.contains("2"))
    }
}
