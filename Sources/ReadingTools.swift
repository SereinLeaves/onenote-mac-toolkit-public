import Foundation

/// 本地文本处理工具：OCR 段落恢复与普通话拼音注音。
/// 仅依赖 Foundation，不访问磁盘、网络，也不调用外部命令。
enum ReadingTools {

    // MARK: - OCR 段落恢复

    /// 把逐行 OCR 文本还原成段落。
    ///
    /// 规则：
    /// - 统一 CRLF / CR / LF 为 LF，输入行首行尾的空白（空格、Tab、全角空格）会被裁掉；
    /// - 空行是明确的分段标记；
    /// - 段内相邻行遇到下面任一情况就另起一段：
    ///   1. 已累积文本以终止标点（。！？.!?）结尾，允许中间黏着闭合引号或右括号；
    ///   2. 新行以列表编号或项目符号开头（`1.`、`1、`、`(1)`、`①`、`- `、`• ` 等）；
    /// - 拼合时中日韩字符相邻不补空格，拉丁字母/数字相邻补一个空格，其余组合直接相连；
    ///   行内既有空格原样保留。
    ///
    /// 不猜测字形、不重排内容。空白输入返回空字符串。
    static func restoreOCRParagraphs(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var paragraphs: [String] = []
        var current: String?

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                if let paragraph = current {
                    paragraphs.append(paragraph)
                    current = nil
                }
                continue
            }

            if let paragraph = current {
                if shouldBreak(before: line, after: paragraph) {
                    paragraphs.append(paragraph)
                    current = line
                } else {
                    current = join(paragraph, line)
                }
            } else {
                current = line
            }
        }

        if let paragraph = current {
            paragraphs.append(paragraph)
        }

        return paragraphs.joined(separator: "\n")
    }

    // MARK: - 普通话拼音注音

    /// 生成 “原文（拼音）” 形式的注音文本。
    ///
    /// 使用 Foundation 的 `.mandarinToLatin` 对整句一次性转写，原文保持不变。
    /// 这里声明的只是普通话拼音（Hanyu Pinyin）转写，不声称适用于日语、英语、
    /// 法语、德语等其他语言，也不提供原生的 ruby（振假名/注音）标注能力。
    /// 文本不含汉字时返回 nil。
    static func pinyinAnnotation(_ text: String) -> String? {
        guard text.contains(where: isHan) else { return nil }
        let pinyin = text.applyingTransform(.mandarinToLatin, reverse: false) ?? text
        return "\(text)（\(pinyin)）"
    }

    // MARK: - 内部辅助

    /// 判断在已累积的段落之后，新行是否应当另起一段。
    private static func shouldBreak(before line: String, after paragraph: String) -> Bool {
        if startsWithListMarker(line) { return true }
        if endsWithTerminator(paragraph) { return true }
        return false
    }

    /// 已累积文本是否以终止标点结尾（跳过黏在标点后的闭合引号/右括号）。
    private static func endsWithTerminator(_ text: String) -> Bool {
        var index = text.endIndex
        while index > text.startIndex {
            let previous = text.index(before: index)
            let character = text[previous]
            if closingMarks.contains(character) {
                index = previous
                continue
            }
            return terminators.contains(character)
        }
        return false
    }

    /// 拼接同一段落内的两行：仅当接缝两侧都是拉丁字母/数字时补一个空格。
    private static func join(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first else {
            return head + tail
        }
        if isLatinOrDigit(last), isLatinOrDigit(first) {
            return head + " " + tail
        }
        return head + tail
    }

    /// 新行是否以列表编号或项目符号开头。
    private static func startsWithListMarker(_ line: String) -> Bool {
        let characters = Array(line)
        guard let first = characters.first else { return false }

        // 圈码编号：①-⑳、⑴-⒇
        if let scalar = first.unicodeScalars.first?.value {
            if (0x2460...0x2473).contains(scalar) { return true }
            if (0x2474...0x2487).contains(scalar) { return true }
        }

        // 项目符号
        if bulletMarks.contains(first) { return true }
        if let scalar = first.unicodeScalars.first?.value,
           scalar == 0x2D || scalar == 0x2A || scalar == 0x2B { // - * +
            if characters.count == 1 { return true }
            return isWhitespace(characters[1])
        }

        // 括号编号：(1) （1）
        if first == "(" || first == "（" {
            var index = 1
            var hasDigit = false
            while index < characters.count, characters[index].isNumber {
                hasDigit = true
                index += 1
            }
            guard hasDigit, index < characters.count else { return false }
            return characters[index] == ")" || characters[index] == "）"
        }

        // 汉字序号：一、二、
        if chineseOrdinals.contains(first) {
            return characters.count > 1 && characters[1] == "、"
        }

        // 阿拉伯数字或单个拉丁字母 + 分隔符：1. 1) 1、1． a. A)
        var index = 0
        if first.isNumber {
            while index < characters.count, characters[index].isNumber { index += 1 }
        } else if first.isLetter, first.isASCII {
            index = 1
        } else {
            return false
        }
        guard index < characters.count else { return false }

        let separator = characters[index]
        switch separator {
        case ".":
            // 要求点号后是空白或行尾，避免把 “3.14”“a.b” 误判成编号
            return index + 1 >= characters.count || isWhitespace(characters[index + 1])
        case ")", "、", "．", "）":
            return true
        default:
            return false
        }
    }

    private static func isWhitespace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{3000}"
    }

    /// 拉丁字母或阿拉伯数字（含常见拉丁扩展区）。
    private static func isLatinOrDigit(_ character: Character) -> Bool {
        for scalar in character.unicodeScalars {
            let value = scalar.value
            if (0x30...0x39).contains(value) { return true }   // 0-9
            if (0x41...0x5A).contains(value) { return true }   // A-Z
            if (0x61...0x7A).contains(value) { return true }   // a-z
            if (0x00C0...0x024F).contains(value) { return true } // 拉丁扩展
            return false
        }
        return false
    }

    /// 是否为汉字（用于判断是否需要拼音转写）。
    private static func isHan(_ character: Character) -> Bool {
        for scalar in character.unicodeScalars {
            let value = scalar.value
            if (0x4E00...0x9FFF).contains(value) { return true }   // 基本区
            if (0x3400...0x4DBF).contains(value) { return true }   // 扩展 A
            if (0xF900...0xFAFF).contains(value) { return true }   // 兼容区
            if (0x2E80...0x2EFF).contains(value) { return true }   // 部首补充
            if (0x3005...0x3007).contains(value) { return true }   // 々〆〇
            if (0x20000...0x2FA1F).contains(value) { return true } // 扩展 B 及以后
        }
        return false
    }

    private static let terminators: Set<Character> = ["。", "！", "？", ".", "!", "?"]

    private static let closingMarks: Set<Character> = [
        "\"", "'", "”", "’", "」", "』", "）", ")", "】", "》", "〉", "〕", "｝", "}"
    ]

    private static let bulletMarks: Set<Character> = [
        "•", "·", "▪", "◦", "‣", "●", "○", "■", "□", "◆", "◇", "※"
    ]

    private static let chineseOrdinals: Set<Character> = [
        "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"
    ]
}
