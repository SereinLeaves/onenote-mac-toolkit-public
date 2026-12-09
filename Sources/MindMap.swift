import AppKit
import Foundation

/// 思维导图：大纲文本 → 树 → 布局 → 图片。
/// 输入支持缩进大纲与 Markdown 标题混用；输出可直接粘贴进 OneNote。
final class MindMapNode {
    let text: String
    private(set) var children: [MindMapNode] = []

    init(_ text: String) {
        self.text = text
    }

    func add(_ child: MindMapNode) {
        children.append(child)
    }
}

enum MindMapError: LocalizedError {
    case emptyOutline

    var errorDescription: String? {
        switch self {
        case .emptyOutline:
            return "大纲内容为空：请先提供带缩进或 Markdown 标题的大纲文本。"
        }
    }
}

struct MindMapLayoutOptions {
    var fontSize: CGFloat = 13
    var padding: CGFloat = 10
    var horizontalGap: CGFloat = 36
    var verticalGap: CGFloat = 12
    var maxNodeWidth: CGFloat = 220
    var margin: CGFloat = 24
}

struct MindMapNodeLayout {
    let node: MindMapNode
    let rect: CGRect
    let depth: Int
}

struct MindMapLayout {
    let nodes: [MindMapNodeLayout]
    let edges: [(from: CGPoint, to: CGPoint)]
    let canvasSize: CGSize

    func rect(for node: MindMapNode) -> CGRect? {
        nodes.first { $0.node === node }?.rect
    }
}

struct MindMapTheme {
    let background: NSColor
    let text: NSColor
    let line: NSColor
    let nodeFills: [NSColor]

    static let light = MindMapTheme(
        background: .white,
        text: NSColor(calibratedWhite: 0.12, alpha: 1),
        line: NSColor(calibratedWhite: 0.55, alpha: 1),
        nodeFills: [
            NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.78, alpha: 0.16),
            NSColor(calibratedRed: 0.24, green: 0.62, blue: 0.52, alpha: 0.16),
            NSColor(calibratedRed: 0.78, green: 0.55, blue: 0.20, alpha: 0.16),
            NSColor(calibratedRed: 0.62, green: 0.36, blue: 0.70, alpha: 0.16),
            NSColor(calibratedRed: 0.72, green: 0.35, blue: 0.35, alpha: 0.16),
            NSColor(calibratedRed: 0.35, green: 0.42, blue: 0.72, alpha: 0.16),
        ]
    )

    static let dark = MindMapTheme(
        background: NSColor(calibratedWhite: 0.11, alpha: 1),
        text: NSColor(calibratedWhite: 0.92, alpha: 1),
        line: NSColor(calibratedWhite: 0.55, alpha: 1),
        nodeFills: [
            NSColor(calibratedRed: 0.35, green: 0.58, blue: 0.92, alpha: 0.30),
            NSColor(calibratedRed: 0.30, green: 0.72, blue: 0.60, alpha: 0.30),
            NSColor(calibratedRed: 0.88, green: 0.66, blue: 0.30, alpha: 0.30),
            NSColor(calibratedRed: 0.74, green: 0.48, blue: 0.84, alpha: 0.30),
            NSColor(calibratedRed: 0.85, green: 0.45, blue: 0.45, alpha: 0.30),
            NSColor(calibratedRed: 0.48, green: 0.54, blue: 0.85, alpha: 0.30),
        ]
    )
}

struct MindMapRenderOptions {
    var theme: MindMapTheme = .light
    var lineWidth: CGFloat = 1.6
    var cornerRadius: CGFloat = 8
    var scale: CGFloat = 2
    var fontSize: CGFloat = 13
}

enum MindMap {
    // MARK: - 解析

    /// 解析缩进大纲或 Markdown 标题；`rootTitle` 作为根节点。
    static func parseOutline(_ text: String, rootTitle: String = "思维导图") -> MindMapNode {
        let root = MindMapNode(rootTitle)
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var stack: [(depth: Int, node: MindMapNode)] = []
        // 最近一个 Markdown 标题的深度；其后的缩进列表以它为基准继续下钻。
        var headingBase: Int?

        for rawLine in lines {
            let line = rawLine.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            var depth: Int
            var content: String

            if let heading = headingLevel(trimmed) {
                // Markdown 标题：h1 为根的直接子级
                depth = max(0, heading.0 - 1)
                content = heading.1
                headingBase = depth
            } else {
                let indent = line.prefix { $0 == " " }.count
                if let base = headingBase {
                    // 标题下紧跟的列表项：基准 + 1 层，再叠加缩进
                    depth = base + 1 + indent / 2
                } else {
                    depth = indent / 2
                }
                content = trimmed
            }
            content = stripListMarker(content)
            guard !content.isEmpty else { continue }

            let node = MindMapNode(content)
            while let last = stack.last, last.depth >= depth {
                stack.removeLast()
            }
            let parent = stack.last?.node ?? root
            parent.add(node)
            stack.append((depth, node))
        }
        return root
    }

    private static func headingLevel(_ line: String) -> (Int, String)? {
        var count = 0
        var rest = Substring(line)
        while rest.first == "#" {
            count += 1
            rest = rest.dropFirst()
        }
        guard (1...6).contains(count), rest.first == " " else { return nil }
        return (count, String(rest.drop(while: { $0 == " " })))
    }

    private static func stripListMarker(_ text: String) -> String {
        var value = text
        for prefix in ["- ", "* ", "+ "] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        // 「1. 」「2) 」这类有序列表符号
        if let match = value.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
            value = String(value[match.upperBound...])
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    /// 导出为缩进大纲文本（用于剪贴板纯文本降级）。
    static func outlineText(_ root: MindMapNode) -> String {
        var lines: [String] = [root.text]
        func walk(_ node: MindMapNode, depth: Int) {
            for child in node.children {
                lines.append(String(repeating: "  ", count: depth) + "- " + child.text)
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 1)
        return lines.joined(separator: "\n")
    }

    /// 顶层分支（根的直接子节点），用于摘要展示。
    static func topLevelBranches(_ root: MindMapNode) -> [MindMapNode] {
        root.children
    }

    // MARK: - 布局

    private static func font(for options: MindMapLayoutOptions) -> NSFont {
        .systemFont(ofSize: options.fontSize)
    }

    private static func measuredSize(_ node: MindMapNode, options: MindMapLayoutOptions) -> CGSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: font(for: options)]
        let constraint = CGSize(width: options.maxNodeWidth - options.padding * 2, height: .greatestFiniteMagnitude)
        let bounding = (node.text as NSString).boundingRect(
            with: constraint,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let width = min(options.maxNodeWidth, ceil(bounding.width) + options.padding * 2)
        let height = ceil(bounding.height) + options.padding * 2
        return CGSize(width: max(width, options.padding * 2 + 16), height: max(height, options.padding * 2 + 18))
    }

    static func layout(_ root: MindMapNode, options: MindMapLayoutOptions = .init()) -> MindMapLayout {
        var sizes: [ObjectIdentifier: CGSize] = [:]
        func size(_ node: MindMapNode) -> CGSize {
            let key = ObjectIdentifier(node)
            if let cached = sizes[key] { return cached }
            let value = measuredSize(node, options: options)
            sizes[key] = value
            return value
        }

        var nodes: [MindMapNodeLayout] = []
        var edges: [(from: CGPoint, to: CGPoint)] = []
        var cursorY: CGFloat = 0

        @discardableResult
        func place(_ node: MindMapNode, depth: Int, x: CGFloat) -> CGRect {
            let nodeSize = size(node)
            let childRects = node.children.map { child -> CGRect in
                place(child, depth: depth + 1, x: x + nodeSize.width + options.horizontalGap)
            }
            let rect: CGRect
            if childRects.isEmpty {
                rect = CGRect(x: x, y: cursorY, width: nodeSize.width, height: nodeSize.height)
                cursorY += nodeSize.height + options.verticalGap
            } else {
                let firstMid = childRects.first!.midY
                let lastMid = childRects.last!.midY
                rect = CGRect(
                    x: x, y: (firstMid + lastMid) / 2 - nodeSize.height / 2,
                    width: nodeSize.width, height: nodeSize.height
                )
                let subtreeBottom = max(rect.maxY, childRects.last!.maxY)
                cursorY = max(cursorY, subtreeBottom + options.verticalGap)
            }
            nodes.append(MindMapNodeLayout(node: node, rect: rect, depth: depth))
            for childRect in childRects {
                edges.append((
                    from: CGPoint(x: rect.maxX, y: rect.midY),
                    to: CGPoint(x: childRect.minX, y: childRect.midY)
                ))
            }
            return rect
        }

        place(root, depth: 0, x: 0)

        // 统一平移，使左上角留出边距；同时把 y 轴翻转成自上而下的阅读顺序
        let minX = nodes.map(\.rect.minX).min() ?? 0
        let minY = nodes.map(\.rect.minY).min() ?? 0
        let maxY = nodes.map(\.rect.maxY).max() ?? 0
        let shiftX = options.margin - minX
        func mirroredY(_ rect: CGRect) -> CGFloat {
            maxY + options.margin - rect.maxY
        }
        let shiftedNodes = nodes.map { item in
            MindMapNodeLayout(
                node: item.node,
                rect: CGRect(
                    x: item.rect.minX + shiftX,
                    y: mirroredY(item.rect),
                    width: item.rect.width,
                    height: item.rect.height
                ),
                depth: item.depth
            )
        }
        let shiftedEdges = edges.map { edge in
            (from: CGPoint(x: edge.from.x + shiftX, y: maxY + options.margin - edge.from.y),
             to: CGPoint(x: edge.to.x + shiftX, y: maxY + options.margin - edge.to.y))
        }
        _ = minY
        let maxX = shiftedNodes.map(\.rect.maxX).max() ?? 0
        let bottom = shiftedNodes.map(\.rect.maxY).max() ?? 0
        return MindMapLayout(
            nodes: shiftedNodes,
            edges: shiftedEdges,
            canvasSize: CGSize(width: maxX + options.margin, height: bottom + options.margin)
        )
    }

    // MARK: - 渲染

    static func render(_ layout: MindMapLayout, options: MindMapRenderOptions = .init()) -> NSImage {
        let pointSize = layout.canvasSize
        let scale = max(1, options.scale)
        let pixelWidth = max(1, Int((pointSize.width * scale).rounded()))
        let pixelHeight = max(1, Int((pointSize.height * scale).rounded()))

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) ?? NSBitmapImageRep()
        rep.size = pointSize

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            options.theme.background.setFill()
            NSRect(origin: .zero, size: pointSize).fill()

            // 连接线
            options.theme.line.setStroke()
            for edge in layout.edges {
                let path = NSBezierPath()
                path.lineWidth = options.lineWidth
                path.move(to: edge.from)
                let midX = (edge.from.x + edge.to.x) / 2
                path.curve(
                    to: edge.to,
                    controlPoint1: CGPoint(x: midX, y: edge.from.y),
                    controlPoint2: CGPoint(x: midX, y: edge.to.y)
                )
                path.stroke()
            }

            // 节点
            let textFont = NSFont.systemFont(ofSize: options.fontSize)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: textFont,
                .foregroundColor: options.theme.text,
                .paragraphStyle: paragraph,
            ]
            for item in layout.nodes {
                let fill = options.theme.nodeFills[item.depth % options.theme.nodeFills.count]
                fill.setFill()
                options.theme.line.withAlphaComponent(item.depth == 0 ? 0.9 : 0.35).setStroke()
                let path = NSBezierPath(roundedRect: item.rect, xRadius: options.cornerRadius, yRadius: options.cornerRadius)
                path.lineWidth = item.depth == 0 ? 1.8 : 1
                path.fill()
                path.stroke()

                let textRect = item.rect.insetBy(dx: 8, dy: 6)
                (item.node.text as NSString).draw(
                    with: textRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes
                )
            }
            context.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: pointSize)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - 一站式

    struct Result {
        let image: NSImage
        let html: String
        let outlineText: String
        let branchCount: Int
        let nodeCount: Int
    }

    /// 节点总数（含根）。
    static func countNodes(_ root: MindMapNode) -> Int {
        1 + root.children.reduce(0) { $0 + countNodes($1) }
    }

    static func makeFromOutline(
        _ text: String,
        rootTitle: String = "思维导图",
        layoutOptions: MindMapLayoutOptions = .init(),
        renderOptions: MindMapRenderOptions = .init()
    ) throws -> Result {
        let root = parseOutline(text, rootTitle: rootTitle)
        guard !root.children.isEmpty else { throw MindMapError.emptyOutline }
        let layout = layout(root, options: layoutOptions)
        let image = render(layout, options: renderOptions)
        guard let png = pngData(from: image) else { throw MindMapError.emptyOutline }
        let outline = outlineText(root)
        let html = "<div><img src=\"data:image/png;base64,\(png.base64EncodedString())\" style=\"max-width:100%\"></div>"
        return Result(
            image: image, html: html, outlineText: outline,
            branchCount: root.children.count, nodeCount: countNodes(root)
        )
    }

    static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// 图片 + 纯文本大纲 + 内嵌图片的 HTML 一起写入剪贴板。
    static func writeClipboard(_ result: Result) {
        let item = NSPasteboardItem()
        item.setString(result.outlineText, forType: .string)
        item.setString(result.html, forType: .html)
        if let png = pngData(from: result.image) {
            item.setData(png, forType: .png)
            item.setData(png, forType: .tiff)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }
}
