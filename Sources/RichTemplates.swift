import AppKit
import Foundation

/// 可独立使用的富文本模板捕获、持久化、展开与剪贴板输出。
///
/// 限制：实测当前 macOS 的 AppKit RTF 导出不会把 NSTextAttachment 图片写成
/// \pict（读回附件数为 0），因此从 RTF 捕获的模板只保留文字与文字属性，
/// 图片只存在于 HTML 形式（data URL 原样保存）。
public enum RichTemplates {
    public static let fileExtension = "onenoterichtemplate"

    /// 单个模板的全部内容。Data 由 Codable 编成 base64，不归档 AppKit 对象。
    public struct Template: Codable, Equatable {
        public let id: UUID
        public let name: String
        public let createdAt: Date
        public let updatedAt: Date
        public let string: String
        public let rtf: Data?
        public let html: String?
        public let attachmentCount: Int

        fileprivate init(
            id: UUID = UUID(), name: String, createdAt: Date, updatedAt: Date,
            string: String, rtf: Data?, html: String?, attachmentCount: Int
        ) {
            self.id = id
            self.name = name
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.string = string
            self.rtf = rtf
            self.html = html
            self.attachmentCount = attachmentCount
        }

        public var metadata: Metadata {
            Metadata(
                id: id, name: name, createdAt: createdAt, updatedAt: updatedAt,
                characterCount: string.count, hasRTF: rtf != nil, hasHTML: html != nil,
                attachmentCount: attachmentCount
            )
        }
    }

    /// 模板列表可直接展示的元数据，不需要把 RTF 转成属性字符串。
    public struct Metadata: Equatable {
        public let id: UUID
        public let name: String
        public let createdAt: Date
        public let updatedAt: Date
        public let characterCount: Int
        public let hasRTF: Bool
        public let hasHTML: Bool
        public let attachmentCount: Int
    }

    /// 一次展开的结果，三种剪贴板表示来自同一份内容。
    public struct Rendered {
        public let string: String
        public let rtf: Data?
        public let html: String?

        public func write(to pasteboard: NSPasteboard = .general) throws {
            let item = NSPasteboardItem()
            item.setString(string, forType: .string)
            if let rtf { item.setData(rtf, forType: .rtf) }
            if let html { item.setString(html, forType: .html) }
            pasteboard.clearContents()
            guard pasteboard.writeObjects([item]) else { throw RichTemplateError.clipboardWriteFailed }
        }
    }

    private struct Envelope: Codable {
        let format: String
        let version: Int
        let template: Template
    }

    private static let format = "OneNoteToolkit.RichTemplate"
    private static let version = 1
    private static let variableNames = [
        "Year", "Month", "Day", "MonthName", "WeekDayName", "Date",
        "DateTime", "UTCDateTime", "TimeZone",
    ]

    /// 捕获剪贴板的文字、RTF 与 HTML；HTML 只原样保存，不解析或加载其中资源。
    public static func capture(
        name: String, from pasteboard: NSPasteboard = .general, now: Date = Date()
    ) throws -> Template {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw RichTemplateError.invalidName }

        let rtf = pasteboard.data(forType: .rtf).flatMap { $0.isEmpty ? nil : $0 }
        var attachmentCount = 0
        var richString: String?
        if let rtf {
            let attributed = try decodeRTF(rtf)
            richString = attributed.string
            attachmentCount = countAttachments(in: attributed)
        }
        let string = pasteboard.string(forType: .string) ?? richString ?? ""
        let html = pasteboard.string(forType: .html).flatMap { $0.isEmpty ? nil : $0 }
        guard !string.isEmpty || rtf != nil || html != nil else { throw RichTemplateError.emptyContent }
        return Template(
            name: trimmedName, createdAt: now, updatedAt: now,
            string: string, rtf: rtf, html: html, attachmentCount: attachmentCount
        )
    }

    /// 原子写入一个独立的 JSON 模板文件。
    public static func save(_ template: Template, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(Envelope(format: format, version: version, template: template))
            try data.write(to: url, options: .atomic)
        } catch {
            throw RichTemplateError.writeFailed(url.lastPathComponent)
        }
    }

    /// 从本地 JSON 文件读回模板，不使用 NSKeyedUnarchiver。
    public static func load(from url: URL) throws -> Template {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch { throw RichTemplateError.readFailed(url.lastPathComponent) }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let envelope = try decoder.decode(Envelope.self, from: data)
            guard envelope.format == format else { throw RichTemplateError.invalidFile }
            guard envelope.version == version else { throw RichTemplateError.unsupportedVersion(envelope.version) }
            try validate(envelope.template)
            return envelope.template
        } catch let error as RichTemplateError {
            throw error
        } catch {
            throw RichTemplateError.invalidFile
        }
    }

    public static func metadata(from url: URL) throws -> Metadata {
        try load(from: url).metadata
    }

    /// 展开既有日期变量。RTF 通过属性字符串替换，保留文字属性与 NSTextAttachment。
    public static func apply(
        _ template: Template, date: Date, timeZone: TimeZone = .current
    ) throws -> Rendered {
        if let rtf = template.rtf {
            let attributed = try decodeRTF(rtf)
            let expanded = NSMutableAttributedString(attributedString: attributed)
            expandVariables(in: expanded, date: date, timeZone: timeZone)
            let expandedRTF = try encodeRTF(expanded)
            let html = template.html.map { expandHTML($0, date: date, timeZone: timeZone) }
                ?? exportHTML(expanded)
                ?? plainHTML(expanded.string)
            return Rendered(string: expanded.string, rtf: expandedRTF, html: html)
        }

        let string = TextTools.expandTemplate(template.string, date: date, timeZone: timeZone)
        if let html = template.html {
            return Rendered(
                string: string, rtf: nil,
                html: expandHTML(html, date: date, timeZone: timeZone)
            )
        }

        let expanded = NSMutableAttributedString(string: string)
        return Rendered(string: string, rtf: try encodeRTF(expanded), html: plainHTML(string))
    }

    public static func copy(
        _ template: Template, date: Date, timeZone: TimeZone = .current,
        to pasteboard: NSPasteboard = .general
    ) throws {
        try apply(template, date: date, timeZone: timeZone).write(to: pasteboard)
    }

    private static func validate(_ template: Template) throws {
        guard !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RichTemplateError.invalidName
        }
        guard !template.string.isEmpty || template.rtf != nil || template.html != nil else {
            throw RichTemplateError.emptyContent
        }
        guard template.attachmentCount >= 0 else { throw RichTemplateError.invalidFile }
    }

    private static func decodeRTF(_ data: Data) throws -> NSAttributedString {
        do {
            return try NSAttributedString(
                data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            )
        } catch {
            throw RichTemplateError.invalidRTF
        }
    }

    private static func encodeRTF(_ attributed: NSAttributedString) throws -> Data {
        do {
            return try attributed.data(
                from: NSRange(location: 0, length: attributed.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
        } catch {
            throw RichTemplateError.richTextExportFailed
        }
    }

    private static func exportHTML(_ attributed: NSAttributedString) -> String? {
        guard let data = try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.html]
        ) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func expandVariables(
        in attributed: NSMutableAttributedString, date: Date, timeZone: TimeZone
    ) {
        for name in variableNames {
            let token = "<<\(name)>>"
            let replacement = TextTools.expandTemplate(token, date: date, timeZone: timeZone)
            while let range = attributed.string.range(of: token) {
                attributed.replaceCharacters(in: NSRange(range, in: attributed.string), with: replacement)
            }
        }
    }

    /// HTML 不做 DOM 解析；同时处理文字节点中常见的尖括号实体形式。
    private static func expandHTML(_ html: String, date: Date, timeZone: TimeZone) -> String {
        var result = TextTools.expandTemplate(html, date: date, timeZone: timeZone)
        for name in variableNames {
            let replacement = TextTools.expandTemplate("<<\(name)>>", date: date, timeZone: timeZone)
            result = result.replacingOccurrences(of: "&lt;&lt;\(name)&gt;&gt;", with: replacement)
        }
        return result
    }

    private static func countAttachments(in attributed: NSAttributedString) -> Int {
        var count = 0
        attributed.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: attributed.length), options: []
        ) { value, _, _ in
            if value is NSTextAttachment { count += 1 }
        }
        return count
    }

    private static func plainHTML(_ string: String) -> String {
        let escaped = string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
        let body = escaped.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { "<p>\($0)</p>" }.joined()
        return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>\(body)</body></html>"
    }
}

public enum RichTemplateError: LocalizedError {
    case invalidName
    case emptyContent
    case invalidFile
    case unsupportedVersion(Int)
    case invalidRTF
    case richTextExportFailed
    case readFailed(String)
    case writeFailed(String)
    case clipboardWriteFailed

    public var errorDescription: String? {
        switch self {
        case .invalidName: return "模板名称不能为空。"
        case .emptyContent: return "剪贴板没有可保存的文字、RTF 或 HTML。"
        case .invalidFile: return "这不是有效的 OneNote 富文本模板文件。"
        case .unsupportedVersion(let version): return "模板文件版本 \(version) 不受支持。"
        case .invalidRTF: return "无法读取模板中的 RTF 内容。"
        case .richTextExportFailed: return "无法生成展开后的 RTF 内容。"
        case .readFailed(let name): return "无法读取模板文件“\(name)”。"
        case .writeFailed(let name): return "无法保存模板文件“\(name)”。"
        case .clipboardWriteFailed: return "无法将展开后的模板写入剪贴板。"
        }
    }
}
