import AppKit
import Foundation

/// 本地多图横向表格，以及不解析 HTML 的剪贴板图片计数。
public enum ImageTables {
    public struct Limits {
        public let maxImages: Int
        public let maxImageBytes: Int
        public let maxTotalBytes: Int

        public init(maxImages: Int = 50, maxImageBytes: Int = 20 * 1024 * 1024, maxTotalBytes: Int = 100 * 1024 * 1024) {
            self.maxImages = maxImages
            self.maxImageBytes = maxImageBytes
            self.maxTotalBytes = maxTotalBytes
        }
    }

    public struct Output {
        public let html: String
        public let plainText: String

        public func write(to pasteboard: NSPasteboard = .general) throws {
            let item = NSPasteboardItem()
            item.setString(plainText, forType: .string)
            item.setString(html, forType: .html)
            pasteboard.clearContents()
            guard pasteboard.writeObjects([item]) else { throw ImageTableError.clipboardWriteFailed }
        }
    }

    /// 直接图片与 RTF 内嵌附件分开报告，避免把同一内容的不同表示重复相加。
    public struct ClipboardImageCounts: Equatable {
        public let imageItems: Int
        public let rtfAttachments: Int
    }

    private struct Image {
        let name: String
        let data: Data
        let mimeType: String
        let image: NSImage
    }

    /// 生成单个 HTML 文件即可显示的横向表格，图片以 data URL 内嵌。
    ///
    /// 说明：AppKit 的 RTF 导出不会把 NSTextAttachment 图片写入 \pict 字段
    ///（实测 3×2 PNG 往返后附件数为 0），因此富文本形式只提供 HTML。
    public static func make(
        from urls: [URL], limits: Limits = Limits()
    ) throws -> Output {
        guard limits.maxImages > 0, limits.maxImageBytes > 0, limits.maxTotalBytes > 0 else {
            throw ImageTableError.invalidLimits
        }
        guard !urls.isEmpty else { throw ImageTableError.noImages }
        guard urls.count <= limits.maxImages else { throw ImageTableError.tooManyImages(limits.maxImages) }

        var totalBytes = 0
        let images = try urls.map { url -> Image in
            guard url.isFileURL else { throw ImageTableError.notLocalFile(url.lastPathComponent) }
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) }
            catch { throw ImageTableError.readFailed(url.lastPathComponent) }
            guard values.isDirectory != true else { throw ImageTableError.notImageFile(url.lastPathComponent) }
            if let size = values.fileSize, size > limits.maxImageBytes {
                throw ImageTableError.imageTooLarge(url.lastPathComponent, limits.maxImageBytes)
            }

            let data: Data
            do { data = try Data(contentsOf: url) }
            catch { throw ImageTableError.readFailed(url.lastPathComponent) }
            guard !data.isEmpty else { throw ImageTableError.emptyImage(url.lastPathComponent) }
            guard data.count <= limits.maxImageBytes else {
                throw ImageTableError.imageTooLarge(url.lastPathComponent, limits.maxImageBytes)
            }
            guard data.count <= limits.maxTotalBytes - totalBytes else {
                throw ImageTableError.totalTooLarge(limits.maxTotalBytes)
            }
            totalBytes += data.count
            guard let mimeType = detectMIMEType(data) else {
                throw ImageTableError.unsupportedImage(url.lastPathComponent)
            }
            guard let image = NSImage(data: data), !image.representations.isEmpty else {
                throw ImageTableError.invalidImage(url.lastPathComponent)
            }
            return Image(name: url.lastPathComponent, data: data, mimeType: mimeType, image: image)
        }

        let html = makeHTML(images)
        let plainText = images.map { plainName($0.name) }.joined(separator: "\t")
        return Output(html: html, plainText: plainText)
    }

    public static func copy(
        from urls: [URL], limits: Limits = Limits(),
        to pasteboard: NSPasteboard = .general
    ) throws {
        try make(from: urls, limits: limits).write(to: pasteboard)
    }

    /// 每个剪贴板项目的直接图片最多计一次；RTF 附件逐个数，不查看 HTML。
    public static func clipboardImageCounts(from pasteboard: NSPasteboard = .general) throws -> ClipboardImageCounts {
        var imageItems = 0
        var rtfAttachments = 0
        for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
            if item.availableType(from: clipboardImageTypes) != nil { imageItems += 1 }
            guard let data = item.data(forType: .rtf), !data.isEmpty else { continue }
            let attributed: NSAttributedString
            do {
                attributed = try NSAttributedString(
                    data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                    documentAttributes: nil
                )
            } catch {
                throw ImageTableError.invalidClipboardRTF(index + 1)
            }
            attributed.enumerateAttribute(
                .attachment, in: NSRange(location: 0, length: attributed.length), options: []
            ) { value, _, _ in
                if value is NSTextAttachment { rtfAttachments += 1 }
            }
        }
        return ClipboardImageCounts(imageItems: imageItems, rtfAttachments: rtfAttachments)
    }

    private static let clipboardImageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff,
        NSPasteboard.PasteboardType("public.image"),
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("com.compuserve.gif"),
        NSPasteboard.PasteboardType("public.gif"),
        NSPasteboard.PasteboardType("com.microsoft.bmp"),
        NSPasteboard.PasteboardType("public.webp"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("public.heif"),
    ]

    private static func makeHTML(_ images: [Image]) -> String {
        let cells = images.map { image -> String in
            let name = escapeHTML(image.name)
            let dataURL = "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"
            return "<td style=\"border:1px solid #888;padding:8px;text-align:center;vertical-align:top\">"
                + "<img src=\"\(dataURL)\" alt=\"\(name)\" style=\"max-width:240px;max-height:180px\">"
                + "<br>\(name)</td>"
        }.joined()
        return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>"
            + "<table style=\"border-collapse:collapse\"><tr>\(cells)</tr></table></body></html>"
    }

    /// RTF 使用 AppKit 原生文本表和图片附件，不生成或执行任何归档对象。
    private static func makeRTF(_ images: [Image]) throws -> Data {
        let table = NSTextTable()
        table.numberOfColumns = images.count
        table.collapsesBorders = false
        table.hidesEmptyCells = false
        let result = NSMutableAttributedString()

        for (column, image) in images.enumerated() {
            let block = NSTextTableBlock(
                table: table, startingRow: 0, rowSpan: 1,
                startingColumn: column, columnSpan: 1
            )
            block.setBorderColor(.gray)
            let style = NSMutableParagraphStyle()
            style.textBlocks = [block]

            let attachment = NSTextAttachment()
            attachment.image = image.image
            attachment.bounds = CGRect(origin: .zero, size: attachmentSize(for: image.image))
            let cell = NSMutableAttributedString()
            cell.append(NSAttributedString(attachment: attachment))
            cell.append(NSAttributedString(string: " \(image.name)\n"))
            cell.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: cell.length))
            result.append(cell)
        }

        do {
            return try result.data(
                from: NSRange(location: 0, length: result.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
        } catch {
            throw ImageTableError.rtfGenerationFailed
        }
    }

    private static func attachmentSize(for image: NSImage) -> NSSize {
        let original = image.size
        guard original.width > 0, original.height > 0 else { return NSSize(width: 160, height: 120) }
        let scale = min(1, min(160 / original.width, 120 / original.height))
        return NSSize(width: original.width * scale, height: original.height * scale)
    }

    private static func detectMIMEType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        func hasPrefix(_ prefix: [UInt8]) -> Bool { bytes.starts(with: prefix) }
        if hasPrefix([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "image/png" }
        if hasPrefix([0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if hasPrefix(Array("GIF87a".utf8)) || hasPrefix(Array("GIF89a".utf8)) { return "image/gif" }
        if hasPrefix([0x42, 0x4D]) { return "image/bmp" }
        if hasPrefix([0x49, 0x49, 0x2A, 0x00]) || hasPrefix([0x4D, 0x4D, 0x00, 0x2A]) { return "image/tiff" }
        if bytes.count >= 12, hasPrefix(Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return "image/webp"
        }
        return nil
    }

    private static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func plainName(_ value: String) -> String {
        value.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

public enum ImageTableError: LocalizedError {
    case invalidLimits
    case noImages
    case tooManyImages(Int)
    case notLocalFile(String)
    case notImageFile(String)
    case readFailed(String)
    case emptyImage(String)
    case imageTooLarge(String, Int)
    case totalTooLarge(Int)
    case unsupportedImage(String)
    case invalidImage(String)
    case invalidClipboardRTF(Int)
    case rtfGenerationFailed
    case clipboardWriteFailed

    public var errorDescription: String? {
        switch self {
        case .invalidLimits: return "图片数量或文件大小限制必须大于零。"
        case .noImages: return "请至少选择一张本地图片。"
        case .tooManyImages(let limit): return "图片数量超过限制，一次最多处理 \(limit) 张。"
        case .notLocalFile(let name): return "“\(name)”不是本地文件，已停止生成图片表格。"
        case .notImageFile(let name): return "“\(name)”不是可读取的图片文件。"
        case .readFailed(let name): return "无法读取图片“\(name)”，请检查文件是否存在及是否允许访问。"
        case .emptyImage(let name): return "图片“\(name)”是空文件。"
        case .imageTooLarge(let name, let limit): return "图片“\(name)”超过单张 \(limit) 字节的限制。"
        case .totalTooLarge(let limit): return "图片总大小超过 \(limit) 字节的限制。"
        case .unsupportedImage(let name): return "“\(name)”不是支持的 PNG、JPEG、GIF、BMP、TIFF 或 WebP 图片。"
        case .invalidImage(let name): return "“\(name)”的图片内容已损坏或无法由 AppKit 解码。"
        case .invalidClipboardRTF(let index): return "剪贴板第 \(index) 个项目包含无法读取的 RTF，无法统计其中的图片附件。"
        case .rtfGenerationFailed: return "无法生成带图片附件的 RTF 表格。"
        case .clipboardWriteFailed: return "无法将图片表格写入剪贴板。"
        }
    }
}
