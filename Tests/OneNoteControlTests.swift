import AppKit
import Foundation

@main
struct OneNoteControlTests {
    static func main() throws {
        try testClipboardSnapshotRoundtrip()
        try testEmptySnapshotRestoresEmpty()
        try testErrorMessages()
        print("OneNoteControlTests：剪贴板快照恢复与错误指引检查通过")
    }

    /// 快照 → 改写 → 恢复，多类型（string + html）条目应逐字节还原。
    private static func testClipboardSnapshotRoundtrip() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("OneNoteToolkit.OneNoteControlTests.\(UUID().uuidString)"))
        let original = NSPasteboardItem()
        original.setString("第一段 <原始> 内容", forType: .string)
        original.setString("<p>第一段 &lt;原始&gt; 内容</p>", forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([original])

        let snapshot = OneNoteControl.snapshotClipboard(of: pasteboard)
        precondition(snapshot.items.count == 1)

        // 覆盖成完全不同的内容，模拟捕获流程对剪贴板的占用。
        let replacement = NSPasteboardItem()
        replacement.setString("捕获的整页内容", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([replacement])
        precondition(pasteboard.string(forType: .string) == "捕获的整页内容")

        OneNoteControl.restoreClipboard(snapshot, to: pasteboard)
        precondition(pasteboard.pasteboardItems?.count == 1)
        precondition(pasteboard.string(forType: .string) == "第一段 <原始> 内容")
        precondition(pasteboard.string(forType: .html) == "<p>第一段 &lt;原始&gt; 内容</p>")
    }

    /// 空剪贴板快照恢复后仍是空。
    private static func testEmptySnapshotRestoresEmpty() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("OneNoteToolkit.OneNoteControlTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        let snapshot = OneNoteControl.snapshotClipboard(of: pasteboard)
        precondition(snapshot.items.isEmpty)
        let filler = NSPasteboardItem()
        filler.setString("占位", forType: .string)
        pasteboard.writeObjects([filler])
        OneNoteControl.restoreClipboard(snapshot, to: pasteboard)
        precondition(pasteboard.pasteboardItems?.isEmpty != false)
    }

    /// 三类错误都必须携带用户可执行的指引，不允许裸抛。
    private static func testErrorMessages() throws {
        for error in [
            OneNoteControlError.oneNoteMissing,
            .accessibilityDenied,
            .windowUnavailable("测试"),
            .noPageContent,
        ] {
            let message = error.errorDescription ?? ""
            precondition(!message.isEmpty, "错误 \(error) 缺少说明")
        }
        precondition(OneNoteControlError.accessibilityDenied.errorDescription?.contains("辅助功能") == true)
        precondition(OneNoteControlError.noPageContent.errorDescription?.contains("页面") == true)
        // 只读探测在任何环境都不应崩溃。
        _ = OneNoteControl.isAccessibilityGranted
    }
}
