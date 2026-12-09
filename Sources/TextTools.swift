import Foundation

enum TextTools {
    private static let han = try! NSRegularExpression(pattern: #"^\p{sc=Han}$"#)
    private static let westernWord = try! NSRegularExpression(pattern: #"(?:(?!\p{sc=Han})\p{L}|\p{M})+"#)

    struct Count: Equatable {
        let paragraphs: Int
        let han: Int
        let otherWords: Int
        let characters: Int
        let nonWhitespace: Int
    }

    static func count(_ text: String) -> Count {
        let hanCount = text.reduce(into: 0) { total, character in
            guard let scalar = character.unicodeScalars.first else { return }
            let value = String(scalar)
            if han.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil {
                total += 1
            }
        }
        let otherWords = westernWord.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .filter { match in
                guard let range = Range(match.range, in: text) else { return false }
                return text[range].unicodeScalars.contains { CharacterSet.letters.contains($0) }
            }.count
        return Count(
            paragraphs: text.split(whereSeparator: \.isNewline).filter { $0.contains(where: { !$0.isWhitespace }) }.count,
            han: hanCount,
            otherWords: otherWords,
            characters: text.count,
            nonWhitespace: text.filter { !$0.isWhitespace }.count
        )
    }

    static func toggleCase(_ text: String) -> String {
        text.map { $0.isUppercase ? $0.lowercased() : $0.uppercased() }.joined()
    }

    static func cleanOCR(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?<=\p{sc=Han})[ \t\u3000]+(?=\p{sc=Han})"#,
            with: "", options: .regularExpression
        )
    }

    static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func tableHTML(_ rows: [[String]]) -> String {
        let body = rows.map { row in
            "<tr>" + row.map { cell in
                let lines = cell.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                return "<td style=\"border:1px solid #888;padding:4px\">" +
                    lines.map { escapeHTML(String($0)) }.joined(separator: "<br>") + "</td>"
            }.joined() + "</tr>"
        }.joined()
        return "<table style=\"border-collapse:collapse\">\(body)</table>"
    }

    static func textHTML(_ value: String) -> String {
        value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { "<p>\(escapeHTML(String($0)))</p>" }.joined()
    }

    static func documentHTML(_ body: String) -> String {
        "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>\(body)</body></html>"
    }

    static func month(_ date: Date, calendar: Calendar) -> [[String]] {
        guard let interval = calendar.dateInterval(of: .month, for: date),
              let days = calendar.range(of: .day, in: .month, for: date) else { return [] }
        let weekday = calendar.component(.weekday, from: interval.start)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let header = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
        var values = Array(repeating: "", count: offset) + days.map(String.init)
        while values.count % 7 != 0 { values.append("") }
        return [header] + stride(from: 0, to: values.count, by: 7).map {
            Array(values[$0..<$0 + 7])
        }
    }

    static func expandTemplate(_ template: String, date: Date, timeZone: TimeZone = .current) -> String {
        let formats = [
            "Year": "yyyy", "Month": "MM", "Day": "dd", "MonthName": "MMMM",
            "WeekDayName": "EEEE", "Date": "yyyy-MM-dd", "DateTime": "yyyy-MM-dd HH:mm:ss",
            "UTCDateTime": "yyyy-MM-dd'T'HH:mm:ss'Z'", "TimeZone": "ZZZZZ",
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        return formats.reduce(template) { value, item in
            formatter.timeZone = item.key == "UTCDateTime" ? .gmt : timeZone
            formatter.dateFormat = item.value
            return value.replacingOccurrences(of: "<<\(item.key)>>", with: formatter.string(from: date))
        }
    }
}
