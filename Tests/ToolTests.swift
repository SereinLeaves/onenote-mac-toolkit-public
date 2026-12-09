import Foundation

@main
struct ToolTests {
    static func main() throws {
        let csvCases: [(String, Character, [[String]])] = [
            ("", ",", []),
            ("a,b,\r\n,x,y\r\n", ",", [["a", "b", ""], ["", "x", "y"]]),
            ("a\nb\rc\r\n\n", ",", [["a"], ["b"], ["c"], [""]]),
            ("\"a|b\"|\"双\"\"引\"|\"两\r\n行\"|", "|", [["a|b", "双\"引", "两\r\n行", ""]]),
            ("a\t\t中\t", "\t", [["a", "", "中", ""]]),
        ]
        for (source, delimiter, expected) in csvCases {
            let parsed = try TableText.parse(source, delimiter: delimiter)
            precondition(parsed == expected)
            let encoded = TableText.encode(parsed, delimiter: delimiter)
            precondition(encoded.isEmpty || encoded.hasSuffix("\r\n"))
            let roundTrip = try TableText.parse(encoded, delimiter: delimiter)
            precondition(roundTrip == expected)
        }
        for malformed in ["a\"b,c", "\"first", "\"a\"suffix", "\"a\"\""] {
            do {
                _ = try TableText.parse(malformed, delimiter: ",")
                preconditionFailure("Accepted malformed CSV")
            } catch {}
        }
        for delimiter: Character in ["\r\n", "\""] {
            do {
                _ = try TableText.parse("a", delimiter: delimiter)
                preconditionFailure("Accepted invalid delimiter")
            } catch {}
        }
        let count = TextTools.count("你好，World!\n𠀀 e\u{301}")
        precondition(count == .init(paragraphs: 2, han: 3, otherWords: 2, characters: 13, nonWhitespace: 11))
        precondition(TextTools.toggleCase("Ab甲Z") == "aB甲z")
        precondition(TextTools.cleanOCR("甲 乙　丙\n丁 hello world") == "甲乙丙\n丁 hello world")
        precondition(TextTools.tableHTML([["<&", "a\nb"]]).contains("&lt;&amp;"))
        precondition(TextTools.tableHTML([["a\nb"]]).contains("a<br>b"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        let date = calendar.date(from: DateComponents(year: 2024, month: 2, day: 1))!
        let month = TextTools.month(date, calendar: calendar)
        precondition(month[1] == ["", "", "", "1", "2", "3", "4"])
        precondition(month.flatMap { $0 }.contains("29"))
        precondition(TextTools.expandTemplate("<<Date>> / <<UTCDateTime>>", date: date, timeZone: .gmt)
            == "2024-02-01 / 2024-02-01T00:00:00Z")
        print("CSV 11 项，字数、大小写、OCR 清理、HTML、日历与模板 8 项检查通过")
    }
}
