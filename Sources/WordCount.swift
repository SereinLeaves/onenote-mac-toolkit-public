import Foundation

/// 字数统计结果。中文按「字」计，英文按「词」计，`total` 为中文圈通用口径。
struct WordCountStats: Equatable {
    /// 字符数（含空格与换行）
    let characters: Int
    /// 字符数（不含空白）
    let charactersWithoutWhitespace: Int
    /// 中文字符数（CJK 表意文字）
    let cjkCharacters: Int
    /// 英文/数字等西文单词数
    let latinWords: Int
    /// 行数（空文本为 0）
    let lines: Int
    /// 非空段落数
    let paragraphs: Int

    /// 总字数 = 中文字符 + 西文单词
    var total: Int { cjkCharacters + latinWords }
}

enum WordCount {
    private static let cjkRanges: [ClosedRange<UInt32>] = [
        0x3007...0x3007,     // 〇
        0x3400...0x4DBF,     // CJK 扩展 A
        0x4E00...0x9FFF,     // CJK 基本区
        0xF900...0xFAFF,     // 兼容表意文字
        0x20000...0x2FA1F,   // 扩展 B–F 与兼容补充
    ]

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        cjkRanges.contains { $0.contains(scalar.value) }
    }

    /// 统计纯文本。
    static func count(_ text: String) -> WordCountStats {
        var cjk = 0
        var latin = 0
        var inWord = false
        let wordScalars = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "'’-_"))

        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                cjk += 1
                inWord = false
            } else if wordScalars.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar) {
                if !inWord {
                    latin += 1
                    inWord = true
                }
            } else {
                inWord = false
            }
        }

        let lineCount = text.isEmpty
            ? 0
            : text.components(separatedBy: "\n").count
        let paragraphCount = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count

        return WordCountStats(
            characters: text.count,
            charactersWithoutWhitespace: text.reduce(into: 0) { total, character in
                if !character.isWhitespace { total += 1 }
            },
            cjkCharacters: cjk,
            latinWords: latin,
            lines: lineCount,
            paragraphs: paragraphCount
        )
    }

    /// 统计 HTML（OneNote 复制的页面内容）：剥标签、去脚本样式、解实体。
    static func countHTML(_ html: String) -> WordCountStats {
        count(plainText(fromHTML: html))
    }

    /// HTML → 纯文本：块级元素换行、行内元素保持连接、实体解码。
    static func plainText(fromHTML html: String) -> String {
        var text = html

        // 脚本与样式整体剔除
        text = text.replacingOccurrences(
            of: #"(?is)<(script|style|head)\b[^>]*>.*?</\1>"#,
            with: " ",
            options: .regularExpression
        )
        // 换行类标签
        text = text.replacingOccurrences(
            of: #"(?i)<br\s*/?>|</(p|div|li|tr|h[1-6]|blockquote|table|ul|ol|pre)>"#,
            with: "\n",
            options: .regularExpression
        )
        // 表格单元格用制表符分隔
        text = text.replacingOccurrences(
            of: #"(?i)</t[dh]>"#,
            with: "\t",
            options: .regularExpression
        )
        // 其余标签直接去掉
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        // 实体解码
        text = decodeEntities(text)
        // 去掉行尾空白（OneNote 的 HTML 常带大量缩进）
        text = text
            .components(separatedBy: "\n")
            .map { line in
                line.replacingOccurrences(of: #"[ \t\u{00A0}]+$"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"^[ \t]+"#, with: "", options: .regularExpression)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }

    /// 人类可读的统计摘要，用于对话框。
    static func summary(_ stats: WordCountStats) -> String {
        """
        总字数：\(stats.total)
        中文字符：\(stats.cjkCharacters)
        西文单词：\(stats.latinWords)
        字符（含空格）：\(stats.characters)
        字符（不含空白）：\(stats.charactersWithoutWhitespace)
        行数：\(stats.lines)
        段落数：\(stats.paragraphs)
        """
    }

    // MARK: - 实体解码

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ",
        "hellip": "…", "mdash": "—", "ndash": "–", "middot": "·",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
    ]

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        // 数字实体
        if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
            for match in matches.reversed() {
                guard let full = Range(match.range, in: result),
                      let bodyRange = Range(match.range(at: 1), in: result) else { continue }
                let body = String(result[bodyRange])
                let value: UInt32? = body.lowercased().hasPrefix("x")
                    ? UInt32(body.dropFirst(), radix: 16)
                    : UInt32(body)
                let replacement = value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
                result.replaceSubrange(full, with: replacement)
            }
        }
        // 命名实体
        if let regex = try? NSRegularExpression(pattern: #"&([A-Za-z]+);"#) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
            for match in matches.reversed() {
                guard let full = Range(match.range, in: result),
                      let nameRange = Range(match.range(at: 1), in: result) else { continue }
                guard let replacement = namedEntities[String(result[nameRange]).lowercased()] else { continue }
                result.replaceSubrange(full, with: replacement)
            }
        }
        return result
    }
}
