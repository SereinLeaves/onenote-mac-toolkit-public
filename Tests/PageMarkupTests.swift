import Darwin
import Foundation
import WebKit

@main
struct PageMarkupTests {
    private struct TestFailure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    static func main() async throws {
        try await testLegacyRegression()
        print("旧标签、标题与 XML 回归通过")

        try await testExcludedSubtreesAndImages()
        print("head/template/script/style/hidden/aria-hidden 与图片计数通过")

        try await testUnicodeEntitiesAndEmptyFields()
        print("Unicode、实体、空字段与文本空格通过")

        try testCSVAndXMLRoundTrips()
        print("CSV/XML 空字段、引号、换行与 Unicode 往返通过")

        try await testSelectionHeadingContents()
        print("选区标题目录与 HTML 转义通过")

        try await testNoExternalLoadsOrScriptExecution()
        print("外来脚本、图片和导航未发起回环网络请求")

        try await testEmptyDocument()
        print("空文档返回空结果")
    }

    @MainActor
    private static func testLegacyRegression() async throws {
        let html = """
        <!doctype html><html><head><title>外部</title></head><body>
        <h1 id="真实"><span>标题</span> &amp; <a href="https://example.org">链接</a></h1>
        <div hidden><h2>隐藏</h2><p data-tag="hide">不可见</p></div>
        <div aria-hidden="true"><h2>隐藏</h2></div>
        <h3 data-id="目录">三<br>级</h3><h4> </h4>
        <p data-tag="to-do:completed, important">甲<span hidden>隐藏</span> 乙 &lt; 丙</p>
        <template><h2>模板</h2></template><style>noise</style>
        </body></html>
        """
        let tags = try await PageMarkup.tags(in: html)
        try expect(
            tags == [["to-do:completed", "甲 乙 < 丙"], ["important", "甲 乙 < 丙"]],
            "旧标签回归不一致：\(tags)"
        )
        let headings = try await PageMarkup.headings(in: html)
        try expect(headings.count == 2, "旧标题数量不一致：\(headings)")
        try expect(headings[0].title == "标题 & 链接" && headings[0].id == "真实", "旧 h1 不一致")
        try expect(
            headings[1].level == 3 && headings[1].title == "三 级" && headings[1].id == "目录",
            "旧 h3 不一致"
        )
        let xml = try PageMarkup.tagsXML([["提醒 & <>", "中文 <& \""]])
        let decoded = try XMLDocument(xmlString: xml, options: [])
        let names = try decoded.nodes(forXPath: "/tags/tag/name")
        let bodies = try decoded.nodes(forXPath: "/tags/tag/text")
        try expect(
            names.first?.stringValue == "提醒 & <>" && bodies.first?.stringValue == "中文 <& \"",
            "旧 XML 往返不一致"
        )
        let emptyBodyTags = try await PageMarkup.tags(in: "<html><body></body></html>")
        try expect(emptyBodyTags.isEmpty, "空 body 应无标签")
    }

    @MainActor
    private static func testExcludedSubtreesAndImages() async throws {
        let html = """
        <!doctype html><html><head>
        <title data-tag="head">头部</title>
        <script>noise</script><style>noise</style>
        </head><body>
        <template><h1>模板</h1><p data-tag="template">模板</p><img></template>
        <script><h2>脚本</h2></script><style><h2>样式</h2></style>
        <div hidden="false"><h2>隐藏属性</h2><p data-tag="hidden">隐藏</p><img></div>
        <section aria-hidden=" TrUe "><h3>无障碍隐藏</h3><p data-tag="aria">隐藏</p><img></section>
        <div aria-hidden="false"><h6>保留</h6><p data-tag="visible">可见</p><img><img></div>
        </body></html>
        """
        let result = try await PageMarkup.analyze(in: html)
        try expect(result.tags == [["visible", "可见"]], "隐藏子树标签泄漏：\(result.tags)")
        try expect(result.headings == [Heading(level: 6, title: "保留")], "隐藏子树标题泄漏：\(result.headings)")
        try expect(result.imageCount == 2, "可见图片数应为 2，实际 \(result.imageCount)")
    }

    @MainActor
    private static func testUnicodeEntitiesAndEmptyFields() async throws {
        let html = #"""
        <p data-tag="待办, 重要, ,空">中&amp;文 &lt;标签&gt;<br>下一<span>段</span><div>块</div>&nbsp;</p>
        <p data-tag="empty"></p>
        """#
        let rows = try await PageMarkup.tags(in: html)
        // HTML5 解析会在 <div> 前自动闭合 <p>，所以 data-tag 元素文本只到“下一段”。
        let text = "中&文 <标签> 下一段"
        try expect(
            rows == [["待办", text], ["重要", text], ["空", text], ["empty", ""]],
            "Unicode/实体/空字段/多标签不一致：\(rows)"
        )
    }

    private static func testCSVAndXMLRoundTrips() throws {
        let rows = [
            ["提醒 & <>", "中文 <& \""],
            ["", ""],
            ["多,行", "一\r\n二 \"引号\""]
        ]
        let xml = try PageMarkup.tagsXML(rows)
        let document = try XMLDocument(xmlString: xml, options: [])
        let names = try document.nodes(forXPath: "/tags/tag/name").map { $0.stringValue ?? "" }
        let bodies = try document.nodes(forXPath: "/tags/tag/text").map { $0.stringValue ?? "" }
        try expect(names == rows.map { $0[0] }, "XML name 往返不一致：\(names)")
        // XML 规范要求解析器把 CRLF 规范化为 LF，往返后换行应为 \n。
        let xmlExpected = rows.map { $0[1].replacingOccurrences(of: "\r\n", with: "\n") }
        try expect(bodies == xmlExpected, "XML text 规范化往返不一致：\(bodies)")

        let csv = PageMarkup.tagsCSV(rows)
        let decoded = try TableText.parse(csv, delimiter: ",")
        try expect(decoded == rows, "CSV 往返不一致：\(decoded)")
        try expect(PageMarkup.tagsCSV([]).isEmpty, "空 CSV 应为空字符串")
        try expect(PageMarkup.tagsCSV([[""]]) == "\r\n", "单空字段 CSV 应保留空行")
    }

    @MainActor
    private static func testSelectionHeadingContents() async throws {
        let selection = #"""
        <h1 id="a&amp;&quot;&lt;">标题 &amp; 目录</h1>
        <h2 data-id="第二部分">中<br>文</h2>
        <h2 hidden>隐藏</h2><h3> </h3><h4>无标识</h4>
        """#
        let html = try await PageMarkup.headingContentsHTML(in: selection)
        let document = try XMLDocument(xmlString: html, options: [])
        let items = try document.nodes(forXPath: "/nav/ol/li").map { $0.stringValue ?? "" }
        try expect(items == ["标题 & 目录", "中 文", "无标识"], "标题目录内容不一致：\(items)")
        let links = try document.nodes(forXPath: "/nav/ol/li/a")
        try expect(links.count == 2, "仅已有 id 的两个标题应生成选区内 fragment 链接")
        try expect(
            (links.first as? XMLElement)?.attribute(forName: "href")?.stringValue == "#a&\"<",
            "标题 id 应转义且可读回"
        )
        try expect(try document.nodes(forXPath: "/nav/ol/li/span").count == 1, "无 id 标题不应伪造 OneNote 链接")
    }

    @MainActor
    private static func testNoExternalLoadsOrScriptExecution() async throws {
        let probe = try LoopbackConnectionProbe()
        let base = "http://127.0.0.1:\(probe.port)"
        let html = """
        <h1>安全</h1><img src="\(base)/external.png">
        <script>
        window.location.href = "\(base)/navigation";
        fetch("\(base)/script-executed");
        </script>
        <p data-tag="safe">正文</p>
        """
        let result = try await PageMarkup.analyze(in: html)
        try expect(result.tags == [["safe", "正文"]], "安全输入解析结果不一致")
        try expect(result.headings.map(\.title) == ["安全"], "安全输入标题不一致")
        try expect(result.imageCount == 1, "未加载的外来图片仍应作为可见 img 计数")
        try expect(
            !probe.hasPendingConnection(milliseconds: 300),
            "检测到外来图片、脚本或导航发起了网络连接"
        )
    }

    @MainActor
    private static func testEmptyDocument() async throws {
        let result = try await PageMarkup.analyze(in: "<html><body></body></html>")
        try expect(result == PageMarkup.Analysis(tags: [], headings: [], imageCount: 0), "空文档结果应为空")
    }

    private static func expect(
        _ condition: @autoclosure () throws -> Bool,
        _ message: String
    ) throws {
        if try !condition() { throw TestFailure(description: message) }
    }
}

/// A listening loopback socket makes an unexpected resource request observable
/// without contacting any external host or adding a test dependency.
private final class LoopbackConnectionProbe {
    private let descriptor: Int32
    let port: UInt16

    init() throws {
        let made = try Self.makeListeningSocket()
        descriptor = made.descriptor
        port = made.port
    }

    private static func makeListeningSocket() throws -> (descriptor: Int32, port: UInt16) {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw ProbeFailure.operationFailed("socket") }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = Darwin.inet_addr("127.0.0.1")

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(descriptor, 8) == 0 else {
            Darwin.close(descriptor)
            throw ProbeFailure.operationFailed("bind/listen")
        }

        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.getsockname(descriptor, socketAddress, &length)
            }
        }
        guard named == 0 else {
            Darwin.close(descriptor)
            throw ProbeFailure.operationFailed("getsockname")
        }
        return (descriptor, UInt16(bigEndian: address.sin_port))
    }

    deinit {
        Darwin.close(descriptor)
    }

    func hasPendingConnection(milliseconds: Int32) -> Bool {
        var item = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let result = Darwin.poll(&item, 1, milliseconds)
        return result > 0 && (item.revents & Int16(POLLIN)) != 0
    }

    private enum ProbeFailure: Error {
        case operationFailed(String)
    }
}
