import Foundation

enum TableText {
    private enum ParseError: LocalizedError {
        case invalidDelimiter
        case unclosedQuote
        case quoteInUnquotedField
        case invalidCharacterAfterQuote

        var errorDescription: String? {
            switch self {
            case .invalidDelimiter:
                return "分隔符不能是双引号或换行符。"
            case .unclosedQuote:
                return "存在未闭合的双引号。"
            case .quoteInUnquotedField:
                return "未加引号的字段中出现了双引号。"
            case .invalidCharacterAfterQuote:
                return "结束引号后出现了非法字符。"
            }
        }
    }

    static func parse(_ text: String, delimiter: Character) throws -> [[String]] {
        guard delimiter != "\"" && !isNewline(delimiter) else {
            throw ParseError.invalidDelimiter
        }

        guard !text.isEmpty else {
            return []
        }

        enum State {
            case unquoted
            case quoted
            case afterQuote
        }

        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var state = State.unquoted
        var hasPendingRow = true

        for character in text {
            switch state {
            case .unquoted:
                if character == delimiter {
                    row.append(field)
                    field = ""
                    hasPendingRow = true
                } else if isNewline(character) {
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    hasPendingRow = false
                } else if character == "\"" {
                    guard field.isEmpty else {
                        throw ParseError.quoteInUnquotedField
                    }
                    state = .quoted
                    hasPendingRow = true
                } else {
                    field.append(character)
                    hasPendingRow = true
                }

            case .quoted:
                if character == "\"" {
                    state = .afterQuote
                } else {
                    field.append(character)
                }
                hasPendingRow = true

            case .afterQuote:
                if character == "\"" {
                    field.append("\"")
                    state = .quoted
                    hasPendingRow = true
                } else if character == delimiter {
                    row.append(field)
                    field = ""
                    state = .unquoted
                    hasPendingRow = true
                } else if isNewline(character) {
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    state = .unquoted
                    hasPendingRow = false
                } else {
                    throw ParseError.invalidCharacterAfterQuote
                }
            }
        }

        if case .quoted = state {
            throw ParseError.unclosedQuote
        }

        if hasPendingRow {
            row.append(field)
            rows.append(row)
        }

        return rows
    }

    static func encode(_ rows: [[String]], delimiter: Character) -> String {
        guard !rows.isEmpty else {
            return ""
        }

        var result = ""
        for row in rows {
            let cells = row.isEmpty ? [""] : row
            for (index, cell) in cells.enumerated() {
                if index > 0 {
                    result.append(delimiter)
                }
                result.append(contentsOf: encodeField(cell, delimiter: delimiter))
            }
            result.append(contentsOf: "\r\n")
        }
        return result
    }

    private static func encodeField(_ field: String, delimiter: Character) -> String {
        let needsQuoting = field.contains(delimiter)
            || field.contains(where: { $0 == "\"" || isNewline($0) })

        guard needsQuoting else {
            return field
        }

        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + escaped + "\""
    }

    private static func isNewline(_ character: Character) -> Bool {
        // Swift may treat a CRLF pair as one Character.
        return character == "\n" || character == "\r" || character == "\r\n"
    }
}
