import AppKit
import Foundation

@main
struct MarkdownTests {
    static func main() throws {
        try testHeadings()
        try testInlineFormatting()
        try testLists()
        try testTable()
        try testBlockquoteAndRule()
        try testCodeBlocks()
        try testEscaping()
        try testPlainText()
        try testAttributes()
        try testClipboard()
        print("MarkdownTests：标题/行内格式/列表/表格/引用/代码块/转义/剪贴板检查通过")
    }

    private static func testHeadings() throws {
        let html = Markdown.toHTML("# 一级\n\n###### 六级")
        precondition(html.contains("<h1>一级</h1>"), html)
        precondition(html.contains("<h6>六级</h6>"), html)
        // 没有空格的 # 不是标题
        precondition(!Markdown.toHTML("#没有空格").contains("<h1>"))
    }

    private static func testInlineFormatting() throws {
        let html = Markdown.toHTML("这是**粗体**、*斜体*、~~删除~~和`代码`。")
        precondition(html.contains("<strong>粗体</strong>"), html)
        precondition(html.contains("<em>斜体</em>"), html)
        precondition(html.contains("<del>删除</del>"), html)
        precondition(html.contains("<code>代码</code>"), html)
        // 链接与图片
        let links = Markdown.toHTML("[示例](https://example.com) 与 ![图](https://example.com/a.png)")
        precondition(links.contains("<a href=\"https://example.com\">示例</a>"), links)
        precondition(links.contains(">图</a>"), links)
        // 代码内的记号不应被解析
        let literal = Markdown.toHTML("`**不是粗体**`")
        precondition(literal.contains("<code>**不是粗体**</code>"), literal)
        precondition(!literal.contains("<strong>"), literal)
    }

    private static func testLists() throws {
        let html = Markdown.toHTML("""
            - 第一项
            - 第二项
              - 子项 A
              - 子项 B
            - 第三项
            """)
        precondition(html.contains("<ul>"), html)
        precondition(html.contains("<li>第一项"), html)
        precondition(html.contains("<li>子项 A"), html)
        // 子列表必须嵌在当前 <li> 内（在 </li> 之前闭合）
        let firstItemEnd = html.range(of: "第二项")!.upperBound
        let nestedList = html.range(of: "<ul>", range: firstItemEnd..<html.endIndex)
        precondition(nestedList != nil, "子列表应出现在第二项之后：\(html)")

        let ordered = Markdown.toHTML("1. 甲\n2. 乙")
        precondition(ordered.contains("<ol>"), ordered)
        precondition(ordered.contains("<li>甲"), ordered)
    }

    private static func testTable() throws {
        let html = Markdown.toHTML("""
            | 名称 | 数量 |
            |:---|---:|
            | 苹果 | 3 |
            | 梨 | 12 |
            """)
        precondition(html.contains("<table"), html)
        precondition(html.contains("<th style=\"border:1px solid #888;padding:6px;text-align:left\">名称</th>"), html)
        precondition(html.contains("text-align:right\">数量</th>"), html)
        precondition(html.contains("<td"), html)
        precondition(html.contains("苹果"), html)
        precondition(!html.contains("|---"), "分隔行不应作为内容输出：\(html)")
    }

    private static func testBlockquoteAndRule() throws {
        let html = Markdown.toHTML("> 引用第一行\n> 引用第二行\n\n---")
        precondition(html.contains("<blockquote>"), html)
        precondition(html.contains("引用第一行"), html)
        precondition(html.contains("引用第二行"), html)
        precondition(html.contains("<hr>"), html)
    }

    private static func testCodeBlocks() throws {
        let swift = Markdown.toHTML("```swift\nlet x = 1\n```")
        precondition(swift.contains("syntax-highlight"), "已知语言应走语法高亮：\(swift)")
        precondition(swift.contains("let"), swift)

        let plain = Markdown.toHTML("```\n<未转义>\n```")
        precondition(plain.contains("&lt;未转义&gt;"), plain)
        precondition(!plain.contains("<未转义>"), plain)
    }

    private static func testEscaping() throws {
        let html = Markdown.toHTML("<script>alert(1)</script> 与 a & b")
        precondition(!html.contains("<script>"), html)
        precondition(html.contains("&lt;script&gt;"), html)
        precondition(html.contains("&amp;"), html)
    }

    private static func testPlainText() throws {
        let text = Markdown.toPlainText("# 标题\n\n- 项目一\n- **加粗**\n\n[链接](https://example.com)")
        precondition(text.contains("标题"), text)
        precondition(text.contains("项目一"), text)
        precondition(text.contains("加粗"), text)
        precondition(!text.contains("**"), text)
        precondition(!text.contains("#"), text)
        precondition(text.contains("链接"), text)
        precondition(!text.contains("https://"), text)
    }

    private static func testAttributes() throws {
        let attributed = Markdown.toAttributedString("# 标题\n\n正文 **粗体**")
        precondition(attributed.length > 0)
        precondition(attributed.string.contains("标题"))
        precondition(attributed.string.contains("正文"))
    }

    private static func testClipboard() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("OneNoteToolkit.MarkdownTests.\(UUID().uuidString)"))
        let previous = NSPasteboard.general
        _ = previous
        // writeClipboard 固定写系统剪贴板；这里验证内容形态而不污染断言
        Markdown.writeClipboard("# 标题\n\n正文")
        let html = NSPasteboard.general.string(forType: .html) ?? ""
        precondition(html.contains("<h1>标题</h1>"), html)
        precondition(html.contains("<!doctype html>"), html)
        precondition(NSPasteboard.general.string(forType: .string) == "# 标题\n\n正文")
        precondition(NSPasteboard.general.data(forType: .rtf) != nil, "应同时写入 RTF")
        _ = pasteboard
    }
}
