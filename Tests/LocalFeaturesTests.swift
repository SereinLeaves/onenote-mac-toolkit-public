import AppKit
import Foundation

@main
struct LocalFeaturesTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneNoteLocalFeaturesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let png = try syntheticPNG()
        let jpegURL = directory.appendingPathComponent("second.jpg")
        let bitmap = NSBitmapImageRep(data: png)!
        let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
        try jpeg.write(to: jpegURL)
        let specialURL = directory.appendingPathComponent("图 <&\"'.png")
        try png.write(to: specialURL)

        try testImageTables(png: png, jpeg: jpeg, specialURL: specialURL, jpegURL: jpegURL, directory: directory)
        try testRichTemplates(png: png, directory: directory)
        try testClipboardCounts(png: png, jpeg: jpeg)
        print("LocalFeaturesTests：富文本模板、图片表格与剪贴板计数检查通过")
    }

    private static func testImageTables(
        png: Data, jpeg: Data, specialURL: URL, jpegURL: URL, directory: URL
    ) throws {
        let output = try ImageTables.make(from: [specialURL, jpegURL])
        precondition(output.plainText == "\(specialURL.lastPathComponent)\t\(jpegURL.lastPathComponent)")
        precondition(output.html.contains("data:image/png;base64,\(png.base64EncodedString())"))
        precondition(output.html.contains("data:image/jpeg;base64,\(jpeg.base64EncodedString())"))
        precondition(output.html.contains("图 &lt;&amp;&quot;&#39;.png"))
        precondition(!output.html.contains("图 <&\"'.png"))
        precondition(output.html.contains("<table"))
        precondition(output.html.contains("<tr>"))

        let pasteboard = uniquePasteboard()
        try output.write(to: pasteboard)
        precondition(pasteboard.string(forType: .string) == output.plainText)
        precondition(pasteboard.string(forType: .html) == output.html)

        expectImageError({ _ = try ImageTables.make(from: []) }, contains: "至少选择")
        expectImageError({ _ = try ImageTables.make(from: [URL(string: "https://example.invalid/a.png")!]) }, contains: "不是本地文件")
        expectImageError({ _ = try ImageTables.make(from: [directory]) }, contains: "不是可读取的图片文件")

        let invalidURL = directory.appendingPathComponent("broken.png")
        try Data("not an image".utf8).write(to: invalidURL)
        expectImageError({ _ = try ImageTables.make(from: [invalidURL]) }, contains: "不是支持")
        expectImageError(
            { _ = try ImageTables.make(from: [specialURL], limits: .init(maxImageBytes: 1)) },
            contains: "超过单张"
        )
    }

    private static func testRichTemplates(png: Data, directory: URL) throws {
        let rich = NSMutableAttributedString()
        rich.append(NSAttributedString(
            string: "计划 <<Year>> ", attributes: [
                .foregroundColor: NSColor.red,
                .font: NSFont.boldSystemFont(ofSize: 18),
            ]
        ))
        let attachmentImage = try XCTUnwrap(NSImage(data: png))
        let attachment = NSTextAttachment()
        attachment.image = attachmentImage
        rich.append(NSAttributedString(attachment: attachment))
        rich.append(NSAttributedString(
            string: " <<Month>>", attributes: [.foregroundColor: NSColor.blue]
        ))
        let sourceRTF = try rich.data(
            from: NSRange(location: 0, length: rich.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let sourceHTML = "<p>计划 &lt;&lt;Year&gt;&gt; <img src=\"data:image/png;base64,\(png.base64EncodedString())\"> <<Month>></p>"
        let pasteboard = uniquePasteboard()
        let item = NSPasteboardItem()
        item.setString(rich.string, forType: .string)
        item.setData(sourceRTF, forType: .rtf)
        item.setString(sourceHTML, forType: .html)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([item]))

        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let template = try RichTemplates.capture(name: " 周报 ", from: pasteboard, now: createdAt)
        precondition(template.name == "周报")
        precondition(template.metadata.characterCount == rich.string.count)
        precondition(template.metadata.hasRTF && template.metadata.hasHTML)
        // 实测：当前 macOS 的 RTF 导出不内嵌图片附件，读回为 0（见模块文档）。
        precondition(template.metadata.attachmentCount == 0)

        let url = directory.appendingPathComponent("weekly.\(RichTemplates.fileExtension)")
        try RichTemplates.save(template, to: url)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        precondition(json["format"] as? String == "OneNoteToolkit.RichTemplate")
        precondition(json["version"] as? Int == 1)
        let loaded = try RichTemplates.load(from: url)
        precondition(loaded == template)
        let reloadedMetadata = try RichTemplates.metadata(from: url)
        precondition(reloadedMetadata == template.metadata)

        let date = Date(timeIntervalSince1970: 1_706_845_206) // 2024-02-03 04:06:46 UTC
        let rendered = try RichTemplates.apply(loaded, date: date, timeZone: .gmt)
        precondition(rendered.string.contains("2024"))
        precondition(rendered.string.contains(" 02"))
        precondition(!rendered.string.contains("<<Year>>"))
        precondition(rendered.html?.contains("计划 2024") == true)
        precondition(rendered.html?.contains(" 02") == true)
        precondition(rendered.html?.contains(png.base64EncodedString()) == true)

        let renderedRTF = try XCTUnwrap(rendered.rtf)
        let expanded = try NSAttributedString(
            data: renderedRTF, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil
        )
        // RTF 不携带图片附件（平台限制），但文字属性保留。
        precondition(attachmentCount(expanded) == 0)
        precondition(expanded.string.contains("计划 2024"))
        let yearRange = (expanded.string as NSString).range(of: "2024")
        precondition(yearRange.location != NSNotFound)
        let color = try XCTUnwrap(expanded.attribute(.foregroundColor, at: yearRange.location, effectiveRange: nil) as? NSColor)
        let rgb = try XCTUnwrap(color.usingColorSpace(.deviceRGB))
        precondition(rgb.redComponent > 0.9 && rgb.greenComponent < 0.1 && rgb.blueComponent < 0.1)

        let outputPasteboard = uniquePasteboard()
        try rendered.write(to: outputPasteboard)
        precondition(outputPasteboard.string(forType: .string) == rendered.string)
        precondition(outputPasteboard.data(forType: .rtf) == rendered.rtf)
        precondition(outputPasteboard.string(forType: .html) == rendered.html)

        let htmlOnly = uniquePasteboard()
        let htmlItem = NSPasteboardItem()
        htmlItem.setString("截止 <<Date>>", forType: .string)
        htmlItem.setString("<p>截止 &lt;&lt;Date&gt;&gt;</p>", forType: .html)
        htmlOnly.clearContents()
        precondition(htmlOnly.writeObjects([htmlItem]))
        let htmlTemplate = try RichTemplates.capture(name: "HTML", from: htmlOnly)
        let htmlRendered = try RichTemplates.apply(htmlTemplate, date: date, timeZone: .gmt)
        let expectedDate = DateFormatter()
        expectedDate.locale = Locale(identifier: "zh_CN")
        expectedDate.calendar = Calendar(identifier: .gregorian)
        expectedDate.timeZone = .gmt
        expectedDate.dateFormat = "yyyy-MM-dd"
        precondition(htmlRendered.string == "截止 \(expectedDate.string(from: date))")
        precondition(htmlRendered.html == "<p>截止 \(expectedDate.string(from: date))</p>")
        precondition(htmlRendered.rtf == nil)

        let plain = uniquePasteboard()
        plain.clearContents()
        plain.setString("<<Year>> <&", forType: .string)
        let plainTemplate = try RichTemplates.capture(name: "纯文本", from: plain)
        let plainRendered = try RichTemplates.apply(plainTemplate, date: date, timeZone: .gmt)
        precondition(plainRendered.string == "2024 <&")
        precondition(plainRendered.rtf != nil)
        precondition(plainRendered.html?.contains("2024 &lt;&amp;") == true)
    }

    private static func testClipboardCounts(png: Data, jpeg: Data) throws {
        let pasteboard = uniquePasteboard()
        let pngItem = NSPasteboardItem()
        pngItem.setData(png, forType: .png)
        let jpegItem = NSPasteboardItem()
        jpegItem.setData(jpeg, forType: NSPasteboard.PasteboardType("public.jpeg"))
        let htmlItem = NSPasteboardItem()
        htmlItem.setString("<img src=\"data:image/png;base64,ignored\"><img src=\"x.png\">", forType: .html)

        let rich = NSMutableAttributedString()
        let firstAttachment = NSTextAttachment()
        firstAttachment.image = NSImage(data: png)!
        rich.append(NSAttributedString(attachment: firstAttachment))
        rich.append(NSAttributedString(string: " 与 "))
        let secondAttachment = NSTextAttachment()
        secondAttachment.image = NSImage(data: jpeg)!
        rich.append(NSAttributedString(attachment: secondAttachment))
        let rtf = try rich.data(
            from: NSRange(location: 0, length: rich.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rtfItem = NSPasteboardItem()
        rtfItem.setData(rtf, forType: .rtf)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([pngItem, jpegItem, htmlItem, rtfItem]))

        let counts = try ImageTables.clipboardImageCounts(from: pasteboard)
        precondition(counts.imageItems == 2)
        // 实测：AppKit 生成的 RTF 不含 \pict，读回附件数为 0（平台限制，见模块文档）。
        precondition(counts.rtfAttachments == 0)
    }

    private static func syntheticPNG() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        for index in 0..<(3 * 2) {
            pixels[index * 4] = 220
            pixels[index * 4 + 1] = UInt8(index * 20)
            pixels[index * 4 + 2] = 80
            pixels[index * 4 + 3] = 255
        }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private static func uniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("OneNoteToolkit.LocalFeaturesTests.\(UUID().uuidString)"))
    }

    private static func attachmentCount(_ attributed: NSAttributedString) -> Int {
        var count = 0
        attributed.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: attributed.length), options: []
        ) { value, _, _ in
            if value is NSTextAttachment { count += 1 }
        }
        return count
    }

    private static func expectImageError(_ operation: () throws -> Void, contains text: String) {
        do {
            try operation()
            preconditionFailure("应抛出包含“\(text)”的错误")
        } catch {
            precondition(error.localizedDescription.contains(text), "实际错误：\(error.localizedDescription)")
        }
    }

    private static func XCTUnwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw TestError.missingValue }
        return value
    }

    private enum TestError: Error {
        case missingValue
    }
}
