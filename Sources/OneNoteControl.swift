import AppKit
import ApplicationServices
import Foundation

/// 驱动本机 OneNote 应用：全屏切换与整页捕获。
///
/// 实现只用两项系统能力，**不依赖 Apple Events / 自动化授权**：
/// - 辅助功能（Accessibility）：AX API 读写窗口属性、CGEvent 发送按键
/// - NSRunningApplication：激活应用、读取进程
///
/// 之所以不用 AppleScript + System Events：那需要额外的「自动化」授权，
/// 而本应用是 ad-hoc 签名，自动化授权被拒绝时只会得到
/// “Not authorized to send Apple events to System Events”，体验更差。
enum OneNoteControlError: LocalizedError {
    case oneNoteMissing
    case accessibilityDenied
    case windowUnavailable(String)
    case noPageContent

    var errorDescription: String? {
        switch self {
        case .oneNoteMissing:
            return "找不到本机 OneNote 应用。"
        case .accessibilityDenied:
            return """
                需要辅助功能授权：系统设置 → 隐私与安全性 → 辅助功能，\
                勾选「OneNote 工具箱」后重试（已为你打开设置面板）。
                """
        case .windowUnavailable(let detail):
            return "无法访问 OneNote 窗口：\(detail)。请确认 OneNote 已打开且有一个可见页面。"
        case .noPageContent:
            return "没有捕获到页面内容：请确认 OneNote 已打开并停留在某个页面上。"
        }
    }
}

enum OneNoteControl {
    private static let oneNoteBundleID = "com.microsoft.onenote.mac"
    private static let fullScreenAttribute = "AXFullScreen" as CFString

    /// 是否已获得辅助功能授权（只读探测，不弹窗）。
    static var isAccessibilityGranted: Bool { AXIsProcessTrusted() }

    /// 触发系统授权弹窗：把本应用加入辅助功能白名单（用户仍需手动勾选）。
    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 打开系统设置的辅助功能面板，供用户手动授权。
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 应用与窗口

    private static func oneNoteApplication() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: oneNoteBundleID).first
    }

    /// 把 OneNote 带到前台并等待其真正成为前台应用。
    /// 仅靠 NSRunningApplication.activate 在部分系统状态下不生效（激活请求被忽略），
    /// 因此叠加 AX 聚焦：Raise 窗口 → 设应用聚焦窗口 → 设系统聚焦应用，最后轮询验证。
    static func activateOneNote(timeout: TimeInterval = 2.5) throws {
        guard let app = oneNoteApplication() else { throw OneNoteControlError.oneNoteMissing }
        app.activate(options: [.activateIgnoringOtherApps])
        Thread.sleep(forTimeInterval: 0.2)

        // AX 强制聚焦：对无障碍授权的应用始终有效，不依赖前台切换动画。
        if let window = try? oneNoteWindow() {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            if let pid = oneNoteApplication()?.processIdentifier {
                let appElement = AXUIElementCreateApplication(pid)
                AXUIElementSetAttributeValue(
                    appElement, kAXFocusedWindowAttribute as CFString, window
                )
                AXUIElementSetAttributeValue(
                    AXUIElementCreateSystemWide(),
                    kAXFocusedApplicationAttribute as CFString,
                    appElement
                )
            }
        }

        // 轮询验证：frontmost 必须真的是 OneNote，否则按键会打到别的应用。
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier
                == app.processIdentifier { return }
            app.activate(options: [.activateIgnoringOtherApps])
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw OneNoteControlError.windowUnavailable(
            "OneNote 无法成为前台应用（当前前台：\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "未知")）"
        )
    }

    private static func oneNoteWindow() throws -> AXUIElement {
        guard let pid = oneNoteApplication()?.processIdentifier else {
            throw OneNoteControlError.oneNoteMissing
        }
        let appElement = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue)
        guard status == .success else {
            throw OneNoteControlError.windowUnavailable("读取窗口列表失败（AXError \(status.rawValue)）")
        }
        guard let windows = windowsValue as? [AXUIElement], let first = windows.first else {
            throw OneNoteControlError.windowUnavailable("OneNote 没有打开的窗口")
        }
        return first
    }

    /// 当前是否全屏。
    /// 主判据用窗口尺寸与屏幕尺寸比对（客观可观），AXFullScreen 属性只作辅助——
    /// 实测 OneNote 会忽略对该属性的写入，属性值不一定反映真实状态。
    static func isFullScreen() -> Bool {
        guard let window = try? oneNoteWindow() else { return false }
        if let frame = windowFrame(of: window), let screen = NSScreen.main?.frame,
           abs(frame.width - screen.width) < 2, abs(frame.height - screen.height) < 2 {
            return true
        }
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, fullScreenAttribute, &value) == .success,
           let flag = value as? Bool {
            return flag
        }
        return false
    }

    /// 读取 AX 窗口的屏幕坐标矩形。
    private static func windowFrame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(positionValue, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(sizeValue, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    /// 一键切换 OneNote 窗口全屏。
    ///
    /// 实测事实：直接写 `AXFullScreen` 属性会返回 success，但 OneNote 忽略该写入、
    /// 窗口毫无变化。因此以系统标准快捷键 ⌃⌘F 为主通道，写完读回状态校验，
    /// 校验不一致时才回退到 AX 属性写入。
    static func toggleFullScreen() throws {
        guard isAccessibilityGranted else { throw OneNoteControlError.accessibilityDenied }
        guard let pid = oneNoteApplication()?.processIdentifier else {
            throw OneNoteControlError.oneNoteMissing
        }
        try activateOneNote()
        Thread.sleep(forTimeInterval: 0.4)

        let before = isFullScreen()
        pressControlCommandF(to: pid)
        if waitForFullScreenChange(from: before, timeout: 2.5) { return }

        // 回退：直接写 AX 属性
        let window = try oneNoteWindow()
        AXUIElementSetAttributeValue(window, fullScreenAttribute, (!before) as CFTypeRef)
        if waitForFullScreenChange(from: before, timeout: 1.5) { return }

        throw OneNoteControlError.windowUnavailable("OneNote 未响应全屏切换")
    }

    /// 等待窗口全屏状态翻转，返回是否成功。
    private static func waitForFullScreenChange(from before: Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.12)
            if isFullScreen() != before { return true }
        }
        return false
    }

    private static func pressControlCommandF(to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        // keyCode 3 = "F"
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 3, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 3, keyDown: false) else { return }
        down.flags = [.maskControl, .maskCommand]
        up.flags = [.maskControl, .maskCommand]
        down.postToPid(pid)
        up.postToPid(pid)
    }

    // MARK: - 按键（CGEvent，需辅助功能）

    private enum KeyCode {
        static let a: CGKeyCode = 0
        static let c: CGKeyCode = 8
        static let escape: CGKeyCode = 53
    }

    /// 无修饰键的定向按键（如 Esc 取消选择）。
    private static func pressKey(_ keyCode: CGKeyCode, to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.postToPid(pid)
        up.postToPid(pid)
    }

    /// 定向投递 ⌘+键 到 OneNote 进程，不依赖事件 tap 的全局路由。
    /// （比 post(tap:.cghidEventTap) 稳：即使前台切换有延迟，按键也只会到达 OneNote。）
    private static func pressCommand(_ keyCode: CGKeyCode, to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
    }

    /// 在 OneNote 窗口的指定相对位置点一下（0–1 归一化坐标），把光标放进该处文本容器。
    private static func clickPageCanvas(at normalized: CGPoint = CGPoint(x: 0.65, y: 0.5)) {
        guard let window = try? oneNoteWindow(), let frame = windowFrame(of: window) else { return }
        // AX 坐标为左上原点；右侧 2/3 的中部通常是正文画布，左侧是分区/页面列表。
        let target = CGPoint(
            x: frame.origin.x + frame.width * normalized.x,
            y: frame.origin.y + frame.height * normalized.y
        )
        guard let pid = oneNoteApplication()?.processIdentifier else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: target, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: target, mouseButton: .left) else { return }
        move.postToPid(pid)
        down.postToPid(pid)
        up.postToPid(pid)
    }

    // MARK: - 剪贴板快照（捕获整页前后保护用户原剪贴板）

    /// 记录系统剪贴板每个条目的全部类型与数据，便于捕获后原样恢复。
    struct ClipboardSnapshot {
        let items: [[(NSPasteboard.PasteboardType, Data)]]
    }

    static func snapshotClipboard(of pasteboard: NSPasteboard = .general) -> ClipboardSnapshot {
        let items: [[(NSPasteboard.PasteboardType, Data)]] = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type -> (NSPasteboard.PasteboardType, Data)? in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        } ?? []
        return ClipboardSnapshot(items: items)
    }

    static func restoreClipboard(_ snapshot: ClipboardSnapshot, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }
        let objects = snapshot.items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(objects)
    }

    /// 捕获 OneNote 当前页面正文：点击正文 → ⌘A 全选当前容器 → ⌘C 复制 → 读剪贴板。
    /// 返回 (HTML, 纯文本)。用户原剪贴板内容会在结束时恢复。
    ///
    /// 为什么要先点击：OneNote 的 ⌘A 只作用于“当前所在的文本容器”，
    /// 光标停在标题上就会只选中标题。先点正文区域可把光标放进正文本框。
    /// 页面版式不固定，因此按多个候选位置依次尝试，取文字最多的结果。
    static func captureFullPage(timeout: TimeInterval = 4) throws -> (html: String?, text: String?) {
        guard isAccessibilityGranted else { throw OneNoteControlError.accessibilityDenied }
        let candidates = [
            CGPoint(x: 0.55, y: 0.42),
            CGPoint(x: 0.65, y: 0.5),
            CGPoint(x: 0.5, y: 0.6),
        ]
        var best: (html: String?, text: String?)?
        var lastError: Error = OneNoteControlError.noPageContent

        for point in candidates {
            do {
                try activateOneNote()
                clickPageCanvas(at: point)
                Thread.sleep(forTimeInterval: 0.3)
                let result = try captureAttempt(timeout: timeout)
                let length = (result.text ?? "").count
                if length > (best?.text ?? "").count { best = result }
                // 已经拿到像正文的篇幅就不再换位置尝试
                if length >= 40 { break }
            } catch {
                lastError = error
            }
        }
        if let best { return best }
        throw lastError
    }

    private static func captureAttempt(timeout: TimeInterval) throws -> (html: String?, text: String?) {
        guard isAccessibilityGranted else { throw OneNoteControlError.accessibilityDenied }
        guard let pid = oneNoteApplication()?.processIdentifier else {
            throw OneNoteControlError.oneNoteMissing
        }
        let snapshot = snapshotClipboard()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let baseline = pasteboard.changeCount
        do {
            // 实测：OneNote 的 ⌘A 只作用于当前容器，没有“整页全选”。
            //   · 光标在正文里 → 选中该文本框全部文字（本应用采用这条）
            //   · 先 Esc 退出编辑态再 ⌘A → 只选中页面标题
            // 因此统计口径是“当前页正文文本框”，不含页标题与日期行，UI 已如实标注。
            pressCommand(KeyCode.a, to: pid)
            Thread.sleep(forTimeInterval: 0.4)
            pressCommand(KeyCode.c, to: pid)

            let deadline = Date().addingTimeInterval(timeout)
            var captured = false
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.15)
                let changed = pasteboard.changeCount != baseline
                if changed,
                   pasteboard.string(forType: .html) != nil || pasteboard.string(forType: .string) != nil {
                    captured = true
                    break
                }
            }
            let html = pasteboard.string(forType: .html)
            let text = pasteboard.string(forType: .string)
            // 取消全选，避免页面上残留整片高亮选中态
            pressKey(KeyCode.escape, to: pid)
            restoreClipboard(snapshot)
            guard captured, html != nil || text != nil else {
                throw OneNoteControlError.noPageContent
            }
            return (html, text)
        } catch {
            restoreClipboard(snapshot)
            throw error
        }
    }
}
