import AppKit

/// 剪贴板内容的表现层：表格样式、图片查看窗口和日期/时间格式的默认值。
enum ClipboardPresentation {
    static let dateFormatKey = "dateFormatPattern"
    static let timeFormatKey = "timeFormatPattern"
    static let legacyDateFormatKey = "dateFormat"
    static let defaultDateFormat = "yyyy-MM-dd"
    static let defaultTimeFormat = "HH:mm:ss"

    // MARK: - 表格

    private static let border = "border:1px solid #8C8C8C;padding:4px 8px;"

    /// 生成带边框、表头和隔行底色的 HTML 表格。首行作为表头，空字段与列数保持不变。
    static func styledTable(_ rows: [[String]]) -> String {
        let columns = rows.map(\.count).max() ?? 0
        guard !rows.isEmpty, columns > 0 else { return "" }
        var html = "<table style=\"border-collapse:collapse;\(border)\">"
        for (index, row) in rows.enumerated() {
            let isHeader = index == 0
            let cells = (0..<columns).map { column -> String in
                let value = column < row.count ? escaped(row[column], lineBreak: "<br>") : ""
                if isHeader {
                    return "<th style=\"\(border)background:#D9E2F3;font-weight:bold;text-align:left;\">\(value)</th>"
                }
                let background = index % 2 == 0 ? "background:#F2F2F2;" : ""
                return "<td style=\"\(border)\(background)\">\(value)</td>"
            }
            html += "<tr>" + cells.joined() + "</tr>"
        }
        return html + "</table>"
    }

    private static func escaped(_ value: String, lineBreak: String) -> String {
        var text = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        text = text.replacingOccurrences(of: "&", with: "&amp;")
        text = text.replacingOccurrences(of: "<", with: "&lt;")
        text = text.replacingOccurrences(of: ">", with: "&gt;")
        text = text.replacingOccurrences(of: "\"", with: "&quot;")
        text = text.replacingOccurrences(of: "'", with: "&#39;")
        return text.replacingOccurrences(of: "\n", with: lineBreak)
    }

    // MARK: - 图片

    /// 可关闭、可缩放、按原始像素比例显示图片的窗口；大图由滚动视图查看四周。
    @MainActor
    static func imageWindow(for image: NSImage, title: String = "剪贴板图片") -> NSWindowController {
        let natural = image.size.width > 0 && image.size.height > 0
            ? image.size
            : NSSize(width: 480, height: 360)
        let visible = NSScreen.main?.visibleFrame.size ?? natural
        let content = NSSize(
            width: min(natural.width, max(160, visible.width - 80)),
            height: min(natural.height, max(120, visible.height - 120))
        )
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: content))
        scroll.hasHorizontalScroller = natural.width > content.width
        scroll.hasVerticalScroller = natural.height > content.height
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let imageView = NSImageView(frame: NSRect(
            x: 0,
            y: 0,
            width: max(natural.width, content.width),
            height: max(natural.height, content.height)
        ))
        imageView.image = image
        imageView.imageScaling = .scaleNone
        scroll.documentView = imageView
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: content),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(title)（\(Int(natural.width)) × \(Int(natural.height))）"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = scroll
        return NSWindowController(window: window)
    }
}
