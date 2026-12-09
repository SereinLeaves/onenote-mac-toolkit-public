import AppKit

@main
struct ClipboardPresentationTests {
    static func main() throws {
        let rows = [["甲<&", "乙"], ["换\r\n行", ""], ["末", "尾"]]
        let html = ClipboardPresentation.styledTable(rows)
        let doc = try XMLDocument(xmlString: html.replacingOccurrences(of: "<br>", with: "<br/>"), options: [])
        let headings = try doc.nodes(forXPath: "/table/tr[1]/th")
        precondition(headings.map { $0.stringValue ?? "" } == rows[0])
        let cells = try doc.nodes(forXPath: "/table/tr/td")
        precondition(cells.count == 4 && cells[1].stringValue == "")
        precondition(html.contains("换<br>行") && html.contains("#F2F2F2"))
        let tricky = [["制\t表", "行\r\n尾"], [""]]
        let parsed = try TableText.parse(TableText.encode(tricky, delimiter: "\t"), delimiter: "\t")
        precondition(parsed == tricky)
        print("表头、隔行色、HTML 转义、空单元格、多行和 TSV 往返通过")
    }
}
