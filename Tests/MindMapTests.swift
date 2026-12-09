import AppKit
import Foundation

@main
struct MindMapTests {
    static func main() throws {
        try testParseIndent()
        try testParseHeadings()
        try testParseMarkersAndEmpty()
        try testLayoutGeometry()
        try testRender()
        try testEndToEnd()
        print("MindMapTests：解析/布局/渲染/端到端检查通过")
    }

    private static func testParseIndent() throws {
        let root = MindMap.parseOutline("""
            - 计划
              - 第一步
                - 细节
              - 第二步
            - 复盘
            """)
        precondition(root.children.count == 2, "顶层应有两个分支")
        precondition(root.children[0].text == "计划")
        precondition(root.children[0].children.count == 2)
        precondition(root.children[0].children[0].children.first?.text == "细节")
        precondition(root.children[1].text == "复盘")
    }

    private static func testParseHeadings() throws {
        let root = MindMap.parseOutline("""
            # 主题一
            ## 子题 A
            ### 要点
            ## 子题 B
            # 主题二
            """, rootTitle: "总览")
        precondition(root.text == "总览")
        precondition(root.children.count == 2)
        precondition(root.children[0].children.count == 2, "\(root.children[0].children.map(\.text))")
        precondition(root.children[0].children[0].children.first?.text == "要点")
        precondition(root.children[1].text == "主题二")

        // 标题 + 无序列表混用：列表项应挂在最近的标题下，而不是根节点
        let mixed = MindMap.parseOutline("""
            # 论文写作
            ## 选题
            - 研究问题
            - 文献综述
            ## 材料
            - 一手材料
            """, rootTitle: "总览")
        precondition(mixed.children.count == 1, "根下应只有一个分支：\(mixed.children.map(\.text))")
        let branches = mixed.children[0].children
        precondition(branches.count == 2, "\(branches.map(\.text))")
        precondition(branches[0].children.map(\.text) == ["研究问题", "文献综述"], "\(branches[0].children.map(\.text))")
        precondition(branches[1].children.map(\.text) == ["一手材料"])
    }

    private static func testParseMarkersAndEmpty() throws {
        let root = MindMap.parseOutline("""
            1. 有序一
            2) 有序二
            * 星号
            + 加号
            """)
        let texts = root.children.map(\.text)
        precondition(texts == ["有序一", "有序二", "星号", "加号"], "\(texts)")

        let empty = MindMap.parseOutline("   \n\n  ")
        precondition(empty.children.isEmpty)
    }

    private static func testLayoutGeometry() throws {
        let root = MindMap.parseOutline("""
            分支一
              - A
              - B
              - C
            分支二
              - D
            """)
        let layout = MindMap.layout(root)
        precondition(layout.nodes.count == 7, "根 + 6 个节点，实际 \(layout.nodes.count)")
        precondition(layout.edges.count == 6, "每个非根节点一条边，实际 \(layout.edges.count)")
        precondition(layout.canvasSize.width > 200)
        precondition(layout.canvasSize.height > 100)

        // 任意两个节点矩形不相交
        for i in 0..<layout.nodes.count {
            for j in (i + 1)..<layout.nodes.count {
                let a = layout.nodes[i].rect.insetBy(dx: 0.5, dy: 0.5)
                let b = layout.nodes[j].rect.insetBy(dx: 0.5, dy: 0.5)
                precondition(!a.intersects(b), "节点 \(i) 与 \(j) 重叠：\(a) / \(b)")
            }
        }
        // 子节点在父节点右侧
        for item in layout.nodes where item.depth > 0 {
            precondition(item.rect.minX >= 0)
        }
        let rootRect = layout.rect(for: root)!
        for child in root.children {
            let childRect = layout.rect(for: child)!
            precondition(childRect.minX > rootRect.maxX, "子节点应在父节点右侧")
        }
        // 留白
        precondition(layout.nodes.map(\.rect.minX).min()! >= 24 - 0.01)
        precondition(layout.nodes.map(\.rect.minY).min()! >= 24 - 0.01)
    }

    private static func testRender() throws {
        let root = MindMap.parseOutline("中心\n  - 左\n  - 右")
        let layout = MindMap.layout(root)
        let image = MindMap.render(layout)
        precondition(image.size.width > 0 && image.size.height > 0)
        guard let rep = image.representations.first as? NSBitmapImageRep else {
            preconditionFailure("应包含位图表示")
        }
        precondition(rep.pixelsWide == Int((layout.canvasSize.width * 2).rounded()), "\(rep.pixelsWide) vs \(layout.canvasSize.width)")
        precondition(rep.pixelsHigh == Int((layout.canvasSize.height * 2).rounded()))
        precondition(MindMap.pngData(from: image) != nil)
    }

    private static func testEndToEnd() throws {
        do {
            _ = try MindMap.makeFromOutline("  \n\n")
            preconditionFailure("空大纲应抛错")
        } catch let error as MindMapError {
            precondition(error.errorDescription?.contains("为空") == true)
        }
        let result = try MindMap.makeFromOutline("# 项目\n## 阶段一\n- 任务\n## 阶段二")
        precondition(result.branchCount == 1, "h1 是唯一顶层分支，实际 \(result.branchCount)")
        precondition(result.nodeCount == 5, "根+h1+两个 h2+一个任务，实际 \(result.nodeCount)")
        precondition(result.html.contains("data:image/png;base64,"))
        precondition(result.outlineText.contains("阶段一"))
        precondition(result.image.size.width > 0)
    }
}
