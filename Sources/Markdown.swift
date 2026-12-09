import AppKit
import Foundation

/// 轻量 Markdown → HTML / 富文本转换，供 OneNote 粘贴使用。
/// 支持的子集（够日常笔记用，不追求 CommonMark 全集）：
/// 标题、粗体、斜体、删除线、行内代码、围栏代码块（有语言时调用语法高亮）、
/// 无序/有序列表（多级嵌套）、引用、GFM 表格、水平线、链接、图片（降级为链接）。
enum Markdown {
    // MARK: - 公开 API

    /// 生成 HTML 片段（不含 html/body 外壳）。
    static func toHTML(_ markdown: String) -> String {
        render(normalizeNewlines(markdown))
    }

    /// 生成 HTML 文档（可直接写入剪贴板 public.html）。
    static func toDocumentHTML(_ markdown: String) -> String {
        TextTools.documentHTML(toHTML(markdown))
    }

    /// 生成富文本，供 RTF 剪贴板使用。
    static func toAttributedString(_ markdown: String) -> NSAttributedString {
        let html = toDocumentHTML(markdown)
        guard let data = html.data(using: .utf8),
              let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
              ) else {
            return NSAttributedString(string: toPlainText(markdown))
        }
        return attributed
    }

    /// 去掉 Markdown 记号，保留可读纯文本（也用于字数统计）。
    static func toPlainText(_ markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        for rawLine in normalizeNewlines(markdown).components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if isFence(trimmed) { inFence.toggle(); continue }
            if inFence { lines.append(rawLine); continue }
            if isTableSeparator(trimmed) { continue }
            if isHorizontalRule(trimmed) { continue }
            var line = rawLine
            line = line.replacingOccurrences(of: #"^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"^\s*>\s?"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"^\s*([-*+]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(\*\*|__|~~|`)(.+?)\1"#, with: "$2", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(\*|_)([^*_]+)\1"#, with: "$2", options: .regularExpression)
            if line.contains("|") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let cells = splitCells(line)
                if cells.count > 1 { line = cells.joined(separator: "\t") }
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// 把 Markdown 以「纯文本 + RTF + HTML」三种形式写入系统剪贴板。
    static func writeClipboard(_ markdown: String) {
        let item = NSPasteboardItem()
        item.setString(markdown, forType: .string)
        item.setString(toDocumentHTML(markdown), forType: .html)
        let attributed = toAttributedString(markdown)
        if attributed.length > 0,
           let rtf = try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
           ) {
            item.setData(rtf, forType: .rtf)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    // MARK: - 渲染主体

    private static func render(_ source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        var output: [String] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var lists: [ListContext] = []
        var index = 0

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            output.append("<p>" + joinParagraph(paragraph) + "</p>")
            paragraph.removeAll()
        }

        func flushQuote() {
            guard !quote.isEmpty else { return }
            output.append("<blockquote><p>" + quote.map { inline($0) }.joined(separator: "<br>") + "</p></blockquote>")
            quote.removeAll()
        }

        func closeLists() {
            while let context = lists.popLast() {
                if context.openItem { output.append("</li>") }
                output.append("</\(context.tag)>")
            }
        }

        func flushAll() {
            flushParagraph()
            flushQuote()
            closeLists()
        }

        while index < lines.count {
            let rawLine = lines[index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // 围栏代码块
            if isFence(trimmed) {
                flushAll()
                let language = String(trimmed.drop(while: { $0 == "`" || $0 == "~" }))
                    .trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if isFence(candidate) { break }
                    code.append(lines[index])
                    index += 1
                }
                output.append(codeBlock(code.joined(separator: "\n"), language: language))
                index += 1
                continue
            }

            // 空行
            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                closeLists()
                index += 1
                continue
            }

            // 标题
            if let heading = matchGroups(#"^(#{1,6})\s+(.*?)\s*#*$"#, in: trimmed) {
                flushAll()
                let level = heading[1].count
                output.append("<h\(level)>\(inline(heading[2]))</h\(level)>")
                index += 1
                continue
            }

            // 水平线
            if isHorizontalRule(trimmed) {
                flushAll()
                output.append("<hr>")
                index += 1
                continue
            }

            // 表格：当前行有竖线，且下一行是分隔行
            if trimmed.contains("|"), index + 1 < lines.count,
               isTableSeparator(lines[index + 1].trimmingCharacters(in: .whitespaces)) {
                flushAll()
                let header = splitCells(trimmed)
                let alignments = splitCells(lines[index + 1].trimmingCharacters(in: .whitespaces)).map(alignment(of:))
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") { break }
                    rows.append(splitCells(rowLine))
                    index += 1
                }
                output.append(tableHTML(header: header, rows: rows, alignments: alignments))
                continue
            }

            // 引用
            if trimmed.hasPrefix(">") {
                flushParagraph()
                closeLists()
                var content = trimmed.dropFirst()
                if content.hasPrefix(" ") { content = content.dropFirst() }
                quote.append(String(content))
                index += 1
                continue
            }
            flushQuote()

            // 列表
            if let item = matchGroups(#"^(\s*)([-*+]|\d+[.)])\s+(.*)$"#, in: rawLine) {
                flushParagraph()
                let indent = item[1].replacingOccurrences(of: "\t", with: "  ").count
                let ordered = item[2].first.map(\.isNumber) ?? false
                appendListItem(
                    inline(item[3]), indent: indent, ordered: ordered,
                    lists: &lists, output: &output
                )
                index += 1
                continue
            }

            // 普通段落行
            if !lists.isEmpty { closeLists() }
            paragraph.append(trimmed)
            index += 1
        }

        flushAll()
        return output.joined(separator: "\n")
    }

    // MARK: - 列表

    private struct ListContext {
        let tag: String
        let indent: Int
        var openItem: Bool
    }

    private static func appendListItem(
        _ content: String, indent: Int, ordered: Bool,
        lists: inout [ListContext], output: inout [String]
    ) {
        let tag = ordered ? "ol" : "ul"
        // 回退到合适层级
        while let last = lists.last, indent < last.indent {
            if last.openItem { output.append("</li>") }
            output.append("</\(last.tag)>")
            lists.removeLast()
        }
        if let last = lists.last, indent > last.indent {
            // 在当前条目内展开子列表
            if !last.openItem { output.append("<li>"); lists[lists.count - 1].openItem = true }
            lists.append(ListContext(tag: tag, indent: indent, openItem: false))
            output.append("<\(tag)>")
        } else if let last = lists.last, indent == last.indent {
            if last.tag != tag {
                if last.openItem { output.append("</li>") }
                output.append("</\(last.tag)>")
                lists.removeLast()
                lists.append(ListContext(tag: tag, indent: indent, openItem: false))
                output.append("<\(tag)>")
            } else if last.openItem {
                output.append("</li>")
            }
        } else {
            lists.append(ListContext(tag: tag, indent: indent, openItem: false))
            output.append("<\(tag)>")
        }
        output.append("<li>\(content)")
        lists[lists.count - 1].openItem = true
    }

    // MARK: - 表格

    private static func tableHTML(header: [String], rows: [[String]], alignments: [String]) -> String {
        func cell(_ tag: String, _ text: String, _ index: Int) -> String {
            let align = index < alignments.count ? alignments[index] : "left"
            return "<\(tag) style=\"border:1px solid #888;padding:6px;text-align:\(align)\">\(inline(text))</\(tag)>"
        }
        let head = "<thead><tr>" + header.enumerated().map { cell("th", $0.element, $0.offset) }.joined() + "</tr></thead>"
        let body = rows.map { row in
            "<tr>" + row.enumerated().map { cell("td", $0.element, $0.offset) }.joined() + "</tr>"
        }.joined()
        return "<table style=\"border-collapse:collapse\">\(head)<tbody>\(body)</tbody></table>"
    }

    private static func alignment(of separator: String) -> String {
        let value = separator.trimmingCharacters(in: .whitespaces)
        let left = value.hasPrefix(":")
        let right = value.hasSuffix(":")
        switch (left, right) {
        case (true, true): return "center"
        case (false, true): return "right"
        default: return "left"
        }
    }

    private static func splitCells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("-"), line.contains("|") || line.filter({ $0 == "-" }).count >= 3 else { return false }
        let allowed = CharacterSet(charactersIn: "|-: \t")
        guard line.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let cells = splitCells(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let body = cell.replacingOccurrences(of: ":", with: "")
            return body.count >= 3 && body.allSatisfy { $0 == "-" }
        }
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }
    }

    private static func isFence(_ line: String) -> Bool {
        line.hasPrefix("```") || line.hasPrefix("~~~")
    }

    // MARK: - 代码块

    private static func codeBlock(_ code: String, language: String) -> String {
        if !language.isEmpty, let known = SyntaxHighlight.Language(displayName: language) {
            return SyntaxHighlight.highlight(code, language: known, options: .init(showLineNumbers: false)).html
        }
        return "<pre style=\"font-family:Menlo,monospace;font-size:12px;background:#f5f5f7;padding:8px\"><code>" +
            TextTools.escapeHTML(code) + "</code></pre>"
    }

    // MARK: - 行内格式

    static func inline(_ raw: String) -> String {
        var text = raw
        var codes: [String] = []

        // 1. 先把行内代码抽出来，避免其中记号被当作格式
        text = replaceMatches(#"`([^`]+)`"#, in: text) { groups in
            codes.append("<code>\(TextTools.escapeHTML(groups[1]))</code>")
            return "\u{1}\(codes.count - 1)\u{1}"
        }

        // 2. 转义其余正文
        text = TextTools.escapeHTML(text)

        // 3. 图片（无法内联网络图片，降级为链接）
        text = replaceMatches(#"!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#, in: text) { groups in
            let label = groups[1].isEmpty ? groups[2] : groups[1]
            return "<a href=\"\(groups[2])\">\(label)</a>"
        }

        // 4. 链接
        text = replaceMatches(#"\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#, in: text) { groups in
            "<a href=\"\(groups[2])\">\(groups[1])</a>"
        }

        // 5. 粗体 / 删除线
        text = replaceMatches(#"\*\*([^*]+)\*\*"#, in: text) { "<strong>\($0[1])</strong>" }
        text = replaceMatches(#"__([^_]+)__"#, in: text) { "<strong>\($0[1])</strong>" }
        text = replaceMatches(#"~~([^~]+)~~"#, in: text) { "<del>\($0[1])</del>" }

        // 6. 斜体
        text = replaceMatches(#"\*([^*\n]+)\*"#, in: text) { "<em>\($0[1])</em>" }
        text = replaceMatches(#"(?<![\p{L}\p{N}_])_([^_\n]+)_(?![\p{L}\p{N}_])"#, in: text) { "<em>\($0[1])</em>" }

        // 7. 还原行内代码
        for (offset, code) in codes.enumerated() {
            text = text.replacingOccurrences(of: "\u{1}\(offset)\u{1}", with: code)
        }
        return text
    }

    // MARK: - 工具

    private static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func joinParagraph(_ lines: [String]) -> String {
        var result = ""
        var previous: String?
        for line in lines {
            let rendered = inline(line)
            if result.isEmpty {
                result = rendered
            } else if let previous, needsSpace(between: previous, and: line) {
                result += " " + rendered
            } else {
                result += rendered
            }
            previous = line
        }
        return result
    }

    /// 中文与中文之间不补空格，其余按英文习惯补一个空格。
    private static func needsSpace(between left: String, and right: String) -> Bool {
        guard let last = left.last, let first = right.first else { return false }
        return !(isCJK(last) || isCJK(first))
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x3000...0x303F).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
            || (0xFF00...0xFFEF).contains(scalar.value)
    }

    private static func matchGroups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        var groups: [String] = []
        for index in 0..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: text) {
                groups.append(String(text[range]))
            } else {
                groups.append("")
            }
        }
        return groups
    }

    private static func replaceMatches(
        _ pattern: String, in text: String, _ transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var groups: [String] = []
            for index in 0..<match.numberOfRanges {
                if let groupRange = Range(match.range(at: index), in: result) {
                    groups.append(String(result[groupRange]))
                } else {
                    groups.append("")
                }
            }
            result.replaceSubrange(range, with: transform(groups))
        }
        return result
    }
}
