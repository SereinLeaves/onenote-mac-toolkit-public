import AppKit
import UniformTypeIdentifiers
import Vision
import OSLog

@MainActor
final class Toolkit: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let rulers = Rulers()
    private var favorites: [Favorite] = []
    private var imageWindow: NSWindowController?
    private var controlWindow: NSWindowController?
    private let launchedAt = Date()
    private let logger = Logger(subsystem: "local.onenote-toolkit", category: "startup")
    private var toolboxVersion: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else { return "无法读取" }
        return version
    }
    private var dateFormat: String {
        let defaults = UserDefaults.standard
        return defaults.string(forKey: ClipboardPresentation.dateFormatKey)
            ?? defaults.string(forKey: ClipboardPresentation.legacyDateFormatKey)
            ?? ClipboardPresentation.defaultDateFormat
    }
    private var timeFormat: String {
        let defaults = UserDefaults.standard
        return defaults.string(forKey: ClipboardPresentation.timeFormatKey)
            ?? defaults.string(forKey: "timeFormat")
            ?? ClipboardPresentation.defaultTimeFormat
    }
    private static let oneDriveRootKey = "variableLinkOneDriveRoot"
    private static let oneDriveForBusinessRootKey = "variableLinkOneDriveForBusinessRoot"

    private struct Favorite: Codable {
        let label: String
        let url: URL
        let kind: String
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        logger.notice("applicationDidFinishLaunching")
        if let data = UserDefaults.standard.data(forKey: "favorites") {
            do { favorites = try JSONDecoder().decode([Favorite].self, from: data) }
            catch {
                favorites = []
                logger.error("Favorites could not be decoded; using an empty list")
            }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "OneNote 工具箱") {
            item.button?.image = image
            item.button?.imagePosition = .imageOnly
        } else {
            item.button?.title = "笔记"
        }
        item.button?.toolTip = "OneNote 工具箱"
        statusItem = item
        rebuildMenu()
        if CommandLine.arguments.contains("--selftest") || Self.consumeSelfTestFlag() { runSelfTest() }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.logger.notice("Status item ready; visible=\(self.statusItem?.isVisible ?? false)")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControlPanel()
        return false
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        add("显示工具箱窗口", to: menu, #selector(showControlPanel))
        add("打开 OneNote", to: menu, #selector(openOneNote))
        group("插入", in: menu, actions: [
            ("复制日期", #selector(copyDate)), ("复制时间", #selector(copyTime)),
            ("复制日期和时间", #selector(copyDateTime)), ("日期和时间格式…", #selector(setDateTimeFormat)),
            ("复制本月日历", #selector(copyThisMonth)), ("复制上月日历", #selector(copyLastMonth)),
            ("复制下月日历", #selector(copyNextMonth)), ("复制指定月份日历…", #selector(copyCustomMonth)),
            ("复制指定年份日历…", #selector(copyYear)), ("切换日历周起始日", #selector(toggleFirstWeekday)),
            ("复制分隔线", #selector(copyLine)), ("将剪贴板保存为文字模板…", #selector(saveTemplate)),
            ("打开并复制文字模板…", #selector(loadTemplate)),
            ("将剪贴板保存为富文本模板…", #selector(saveRichTemplate)),
            ("应用富文本模板到剪贴板…", #selector(applyRichTemplate)),
            ("生成选区标题目录", #selector(copyHeadingContents)),
        ])
        let highlightMenu = NSMenu()
        for language in SyntaxHighlight.Language.allCases {
            let item = add(language.displayName, to: highlightMenu, #selector(highlightClipboardCode))
            item.representedObject = language.rawValue
        }
        attach("高亮剪贴板代码", submenu: highlightMenu, to: menu)
        group("编辑", in: menu, actions: [
            ("统计剪贴板文字", #selector(countText)), ("转换为纯文本", #selector(plainText)),
            ("转换为小写", #selector(lowercase)), ("转换为大写", #selector(uppercase)),
            ("单词首字母大写", #selector(capitalize)), ("交换大小写", #selector(toggleCase)),
            ("在剪贴板文字中查找替换…", #selector(replaceText)),
            ("统计剪贴板图片数", #selector(countClipboardImages)),
            ("查看已复制图片", #selector(showImage)),
            ("识别剪贴板图片文字", #selector(recognizeImage)),
            ("整理剪贴板中的 OCR 文字", #selector(cleanOCR)),
            ("恢复 OCR 段落", #selector(restoreOCRParagraphs)),
            ("复制普通话拼音注释", #selector(copyPinyin)),
            ("裁剪剪贴板图片…", #selector(cropImage)),
        ])
        let tagsMenu = NSMenu()
        add("将剪贴板标签导出为 CSV…", to: tagsMenu, #selector(exportTagsCSV))
        add("将剪贴板标签导出为 XML…", to: tagsMenu, #selector(exportTagsXML))
        attach("标签", submenu: tagsMenu, to: menu)
        group("表格", in: menu, actions: [
            ("将剪贴板文本转换为表格…", #selector(textToTable)),
            ("将已复制表格转换为文本…", #selector(tableToText)),
            ("查看已复制表格行列数", #selector(tableInfo)),
            ("给已复制表格应用样式", #selector(styleTable)),
            ("将已复制表格另存为 CSV…", #selector(saveCSV)),
            ("用本地图片生成表格…", #selector(makeImageTable)),
        ])
        group("导出", in: menu, actions: [
            ("将已复制内容另存为 HTML…", #selector(saveHTML)),
            ("将已复制文字另存为 Word…", #selector(saveWord)),
        ])
        group("OneNote 快捷", in: menu, actions: [
            ("一键切换 OneNote 全屏", #selector(toggleOneNoteFullScreen)),
            ("统计当前页面正文字数", #selector(countPageWords)),
            ("用当前页面标题生成思维导图…", #selector(mindMapFromPage)),
            ("检查辅助功能授权…", #selector(checkAccessibility)),
        ])
        group("Markdown 与思维导图", in: menu, actions: [
            ("将剪贴板 Markdown 转为 OneNote 富文本", #selector(markdownToNote)),
            ("生成思维导图（剪贴板大纲）…", #selector(mindMapFromClipboard)),
        ])
        group("绘图", in: menu, actions: [
            ("打开横尺", #selector(openHorizontalRuler)), ("打开竖尺", #selector(openVerticalRuler)),
            ("隐藏所有标尺", #selector(hideRulers)), ("显示所有标尺", #selector(showRulers)),
            ("关闭所有标尺", #selector(closeRulers)),
        ])
        let links = NSMenu()
        add("打开剪贴板中的 OneNote 或本地文件链接", to: links, #selector(openLink))
        add("生成变量链接…", to: links, #selector(copyVariableLink))
        add("设置个人 OneDrive 根目录…", to: links, #selector(setOneDriveRoot))
        add("设置工作 OneDrive 根目录…", to: links, #selector(setOneDriveForBusinessRoot))
        add("收藏剪贴板中的页面链接…", to: links, #selector(savePageLink))
        add("收藏剪贴板中的分区链接…", to: links, #selector(saveSectionLink))
        if !favorites.isEmpty {
            links.addItem(.separator())
            for kind in ["页面", "分区"] {
                let entries = NSMenu()
                for favorite in favorites where favorite.kind == kind {
                    add(favorite.label, to: entries, #selector(openFavorite)).representedObject = favorite.url
                }
                if !entries.items.isEmpty { attach("收藏的" + kind, submenu: entries, to: links) }
            }
            add("移除收藏…", to: links, #selector(removeFavorite))
        }
        attach("链接和收藏", submenu: links, to: menu)
        group("维护", in: menu, actions: [
            ("在 Finder 打开 OneNote 数据目录", #selector(openOneNoteDataDirectory)),
            ("检查选中的 .one 备份目录…", #selector(inspectBackupDirectory)),
            ("解包 .onepkg 文件…", #selector(extractOnePackage)),
            ("备份笔记本文件夹为 ZIP…", #selector(backupNotebookFolder)),
            ("从 ZIP 备份恢复到新文件夹…", #selector(restoreNotebookBackup)),
            ("导出工具箱诊断摘要…", #selector(exportDiagnostics)),
        ])
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
    }

    @discardableResult
    private func add(_ title: String, to menu: NSMenu, _ action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func attach(_ title: String, submenu: NSMenu, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    private func group(_ title: String, in menu: NSMenu, actions: [(String, Selector)]) {
        let submenu = NSMenu()
        for (label, action) in actions { add(label, to: submenu, action) }
        attach(title, submenu: submenu, to: menu)
    }

    @objc private func showControlPanel() {
        controlWindow?.close()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 260),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OneNote 工具箱"
        window.isReleasedWhenClosed = false
        let stack = NSStackView(frame: NSRect(x: 24, y: 24, width: 422, height: 212))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        let heading = NSTextField(labelWithString: "OneNote 工具箱已运行")
        heading.font = .boldSystemFont(ofSize: 20)
        stack.addArrangedSubview(heading)
        let explanation = NSTextField(wrappingLabelWithString: "从屏幕顶部菜单栏的笔记图标使用全部功能。文字、表格和图片工具先在 OneNote 复制内容，处理后再粘贴。再次双击应用也会打开这个窗口。")
        explanation.widthAnchor.constraint(equalToConstant: 410).isActive = true
        stack.addArrangedSubview(explanation)
        let status = NSTextField(labelWithString: "菜单栏入口：\(statusItem?.isVisible == true ? "系统报告可见" : "可能被系统隐藏；可从本窗口使用常用入口")")
        stack.addArrangedSubview(status)
        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 12
        for (title, action) in [("打开 OneNote", #selector(openOneNote)), ("导出诊断摘要…", #selector(exportDiagnostics))] {
            let button = NSButton(title: title, target: self, action: action)
            buttons.addArrangedSubview(button)
        }
        stack.addArrangedSubview(buttons)
        window.contentView = stack
        window.center()
        let controller = NSWindowController(window: window)
        controlWindow = controller
        NSApp.activate()
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private func alert(_ title: String, _ details: String = "") {
        NSApp.activate()
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = details
        dialog.addButton(withTitle: "好")
        dialog.runModal()
    }

    private func input(_ title: String, fields: [(String, String)]) -> [String]? {
        NSApp.activate()
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.addButton(withTitle: "继续")
        dialog.addButton(withTitle: "取消")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        let inputs = fields.map { (label, initial) in
            let field = NSTextField(string: initial)
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            let caption = NSTextField(labelWithString: label)
            field.setAccessibilityLabel(label)
            stack.addArrangedSubview(caption)
            stack.addArrangedSubview(field)
            return field
        }
        stack.frame.size = stack.fittingSize
        dialog.accessoryView = stack
        dialog.window.initialFirstResponder = inputs.first
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        return inputs.map(\.stringValue)
    }

    private func clipboardText() -> String? {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            alert("剪贴板没有文字", "请先在 OneNote 复制要处理的内容。")
            return nil
        }
        return text
    }

    private func copy(_ text: String, html: String? = nil) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let html { item.setString(TextTools.documentHTML(html), forType: .html) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    private func transform(_ apply: (String) -> String) {
        if let text = clipboardText() { copy(apply(text)) }
    }

    @objc private func openOneNote() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.onenote.mac") else {
            alert("找不到 OneNote"); return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
            if let error {
                Task { @MainActor in self?.alert("无法打开 OneNote", error.localizedDescription) }
            }
        }
    }

    @objc private func openHorizontalRuler() { rulers.add(vertical: false) }
    @objc private func openVerticalRuler() { rulers.add(vertical: true) }
    @objc private func hideRulers() { rulers.hideAll() }
    @objc private func showRulers() { rulers.showAll() }
    @objc private func closeRulers() { rulers.closeAll() }

    private func copyFormattedDate(_ pattern: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        copy(formatter.string(from: Date()))
    }

    @objc private func copyDate() { copyFormattedDate(dateFormat) }
    @objc private func copyTime() { copyFormattedDate(timeFormat) }
    @objc private func copyDateTime() { copyFormattedDate(dateFormat + " " + timeFormat) }
    @objc private func setDateTimeFormat() {
        guard let fields = input("日期和时间格式", fields: [
            ("日期格式，例如 yyyy-MM-dd", dateFormat),
            ("时间格式，例如 HH:mm:ss", timeFormat),
        ]), fields.count == 2 else { return }
        let date = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let time = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !date.isEmpty, !time.isEmpty else { alert("请输入日期和时间格式"); return }
        UserDefaults.standard.set(date, forKey: ClipboardPresentation.dateFormatKey)
        UserDefaults.standard.set(time, forKey: ClipboardPresentation.timeFormatKey)
    }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "zh_CN")
        value.firstWeekday = UserDefaults.standard.bool(forKey: "sundayFirst") ? 1 : 2
        return value
    }

    private func copyCalendar(_ dates: [Date]) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy年M月"
        let months = dates.map { date in (formatter.string(from: date), TextTools.month(date, calendar: calendar)) }
        let text = months.map { title, rows in
            title + "\n" + rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let html = months.map { "<p><b>\($0.0)</b></p>" + TextTools.tableHTML($0.1) }.joined()
        copy(text, html: html)
    }

    private func copyMonth(offset: Int) {
        if let date = calendar.date(byAdding: .month, value: offset, to: Date()) { copyCalendar([date]) }
    }
    @objc private func copyThisMonth() { copyMonth(offset: 0) }
    @objc private func copyLastMonth() { copyMonth(offset: -1) }
    @objc private func copyNextMonth() { copyMonth(offset: 1) }
    @objc private func copyCustomMonth() {
        let now = calendar.dateComponents([.year, .month], from: Date())
        guard let fields = input("指定月份", fields: [("年", String(now.year ?? 2026)), ("月", String(now.month ?? 1))]) else { return }
        guard let year = Int(fields[0]), (1...9999).contains(year),
              let month = Int(fields[1]), (1...12).contains(month),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else {
            alert("请输入有效年份和月份"); return
        }
        copyCalendar([date])
    }

    @objc private func copyYear() {
        guard let field = input("指定年份", fields: [("年", String(calendar.component(.year, from: Date())))])?.first else { return }
        guard let year = Int(field), (1...9999).contains(year) else { alert("请输入有效年份"); return }
        copyCalendar((1...12).compactMap {
            calendar.date(from: DateComponents(year: year, month: $0, day: 1))
        })
    }

    @objc private func toggleFirstWeekday() {
        let sunday = !UserDefaults.standard.bool(forKey: "sundayFirst")
        UserDefaults.standard.set(sunday, forKey: "sundayFirst")
        alert(sunday ? "日历从周日开始" : "日历从周一开始")
    }

    @objc private func copyLine() { copy("────────────────", html: "<hr>") }
    @objc private func plainText() { transform { $0 } }
    @objc private func lowercase() { transform { $0.lowercased() } }
    @objc private func uppercase() { transform { $0.uppercased() } }
    @objc private func capitalize() { transform { $0.capitalized } }
    @objc private func toggleCase() { transform(TextTools.toggleCase) }

    @objc private func countText() {
        guard let text = clipboardText() else { return }
        let count = TextTools.count(text)
        alert("剪贴板字数", """
            汉字：\(count.han)
            其他文字的词数：\(count.otherWords)
            非空白字符：\(count.nonWhitespace)
            字符（含空白）：\(count.characters)
            非空段落：\(count.paragraphs)
            """)
    }

    @objc private func replaceText() {
        guard let text = clipboardText(),
              let fields = input("替换剪贴板中的全部匹配", fields: [("查找", ""), ("替换为", "")]),
              !fields[0].isEmpty else { return }
        copy(text.replacingOccurrences(of: fields[0], with: fields[1]))
    }

    @objc private func showImage() {
        let pasteboard = NSPasteboard.general
        guard let image = (pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage)
            ?? NSImage(pasteboard: pasteboard) else {
            alert("剪贴板没有图片", "请先复制图片。")
            return
        }
        imageWindow?.close()
        let controller = ClipboardPresentation.imageWindow(for: image)
        imageWindow = controller
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func recognizeImage() {
        guard let image = NSImage(pasteboard: .general), let data = image.tiffRepresentation else {
            alert("剪贴板没有图片", "请先复制图片。")
            return
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        do {
            try VNImageRequestHandler(data: data).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            guard !lines.isEmpty else { alert("图片里没有识别到文字"); return }
            copy(lines.joined(separator: "\n"))
            alert("已复制识别结果", "识别到 \(lines.count) 行。")
        } catch { alert("无法识别图片", error.localizedDescription) }
    }

    @objc private func cleanOCR() { transform(TextTools.cleanOCR) }

    @objc private func restoreOCRParagraphs() {
        guard let text = clipboardText() else { return }
        let restored = ReadingTools.restoreOCRParagraphs(text)
        guard !restored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert("没有可恢复的 OCR 段落", "剪贴板文字里没有可整理的换行内容。")
            return
        }
        copy(restored)
        alert("已复制恢复段落后的文字")
    }

    @objc private func copyPinyin() {
        guard let text = clipboardText() else { return }
        guard let annotated = ReadingTools.pinyinAnnotation(text) else {
            alert("剪贴板没有中文", "普通话拼音注释只适用于中文内容，请先复制中文文字。")
            return
        }
        copy(annotated)
        alert("已复制普通话拼音注释")
    }

    @objc private func cropImage() {
        guard let image = NSImage(pasteboard: .general),
              let original = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            alert("剪贴板没有图片"); return
        }
        guard let fields = input("裁剪图片（\(original.width) × \(original.height) 像素）",
                                 fields: ["左", "上", "右", "下"].map { ($0 + "侧裁掉的像素", "0") }) else { return }
        let margins = fields.compactMap(Int.init)
        guard margins.count == 4, margins.allSatisfy({ $0 >= 0 }),
              margins[0] < original.width, margins[1] < original.height,
              margins[2] < original.width - margins[0], margins[3] < original.height - margins[1],
              let cropped = original.cropping(to: CGRect(
                x: margins[0], y: margins[1],
                width: original.width - margins[0] - margins[2],
                height: original.height - margins[1] - margins[3]
              )),
              let png = NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]) else {
            alert("请输入有效裁剪范围"); return
        }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        alert("已复制裁剪后的图片")
    }

    private func save(_ text: String, as filename: String) {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { alert("保存失败", error.localizedDescription) }
    }

    @objc private func saveTemplate() {
        if let text = clipboardText() { save(text, as: "OneNote 模板.txt") }
    }

    // MARK: - 富文本模板

    @objc private func saveRichTemplate() {
        guard let fields = input("保存富文本模板", fields: [("模板名称", "")]),
              let name = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return }
        let template: RichTemplates.Template
        do { template = try RichTemplates.capture(name: name) }
        catch {
            alert("无法保存模板", error.localizedDescription)
            return
        }
        NSApp.activate()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(RichTemplates.fileExtension)"
        panel.message = "模板保存为本地 JSON 文件，包含文字、RTF 和 HTML"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try RichTemplates.save(template, to: url) }
        catch { alert("无法保存模板", error.localizedDescription) }
    }

    @objc private func applyRichTemplate() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: RichTemplates.fileExtension) ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let template = try RichTemplates.load(from: url)
            try RichTemplates.copy(template, date: Date())
            alert("已复制模板内容", "“\(template.name)”已展开日期变量并写入剪贴板，可在 OneNote 粘贴。")
        } catch { alert("无法应用模板", error.localizedDescription) }
    }

    // MARK: - 页面标记（标签、标题目录、图片数）

    private func clipboardHTML() -> String? {
        guard let html = NSPasteboard.general.string(forType: .html),
              !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert("剪贴板没有 HTML 内容", "请先在 OneNote 复制包含标签或标题的页面内容。")
            return nil
        }
        return html
    }

    @objc private func exportTagsCSV() {
        guard let html = clipboardHTML() else { return }
        Task { @MainActor in
            do {
                let rows = try await PageMarkup.tags(in: html)
                guard !rows.isEmpty else { alert("没有找到标签", "剪贴板的 HTML 内容里没有可见的 OneNote 标签。"); return }
                save(PageMarkup.tagsCSV(rows), as: "OneNote 标签.csv")
            } catch { alert("无法解析标签", error.localizedDescription) }
        }
    }

    @objc private func exportTagsXML() {
        guard let html = clipboardHTML() else { return }
        Task { @MainActor in
            do {
                let rows = try await PageMarkup.tags(in: html)
                guard !rows.isEmpty else { alert("没有找到标签", "剪贴板的 HTML 内容里没有可见的 OneNote 标签。"); return }
                save(try PageMarkup.tagsXML(rows), as: "OneNote 标签.xml")
            } catch { alert("无法解析标签", error.localizedDescription) }
        }
    }

    @objc private func copyHeadingContents() {
        guard let html = clipboardHTML() else { return }
        Task { @MainActor in
            do {
                let headings = try await PageMarkup.headings(in: html)
                guard !headings.isEmpty else { alert("没有找到标题", "剪贴板的 HTML 内容里没有可见的 h1–h6 标题。"); return }
                let contents = try await PageMarkup.headingContentsHTML(in: html)
                let text = headings.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
                    .joined(separator: "\n")
                copy(text, html: contents)
                alert("已复制标题目录", "共 \(headings.count) 个标题。目录链接只在导出的 HTML 里有效，不能跳转 OneNote 原文。")
            } catch { alert("无法生成目录", error.localizedDescription) }
        }
    }

    @objc private func countClipboardImages() {
        let counts: ImageTables.ClipboardImageCounts
        do { counts = try ImageTables.clipboardImageCounts() }
        catch {
            alert("无法统计图片", error.localizedDescription)
            return
        }
        guard let html = NSPasteboard.general.string(forType: .html), !html.isEmpty else {
            alert("剪贴板图片统计", """
                直接图片项目：\(counts.imageItems)
                RTF 内嵌图片附件：\(counts.rtfAttachments)
                """)
            return
        }
        Task { @MainActor in
            do {
                let htmlImages = try await PageMarkup.imageCount(in: html)
                alert("剪贴板图片统计", """
                    直接图片项目：\(counts.imageItems)
                    RTF 内嵌图片附件：\(counts.rtfAttachments)
                    HTML 中的图片标签：\(htmlImages)
                    """)
            } catch { alert("无法解析 HTML 图片", error.localizedDescription) }
        }
    }

    // MARK: - 代码高亮

    @objc private func highlightClipboardCode(_ sender: NSMenuItem) {
        guard let code = clipboardText(),
              let rawValue = sender.representedObject as? String,
              let language = SyntaxHighlight.Language(rawValue: rawValue) else { return }
        let output = SyntaxHighlight.highlight(code, language: language, options: .init(showLineNumbers: true))
        copy(code, html: TextTools.documentHTML(output.html))
        alert("已复制高亮代码", "已生成 \(language.displayName) 高亮，回到 OneNote 直接粘贴即可。")
    }

    // MARK: - 图片表格

    @objc private func makeImageTable() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "选择要排成表格的本地图片（PNG、JPEG、GIF、BMP、TIFF、WebP）"
        panel.prompt = "生成表格"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        do {
            try ImageTables.copy(from: panel.urls)
            alert("已复制图片表格", "共 \(panel.urls.count) 张图片。回到 OneNote 粘贴为表格，图片以 HTML 内嵌方式携带。")
        } catch { alert("无法生成图片表格", error.localizedDescription) }
    }

    @objc private func loadTemplate() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { copy(TextTools.expandTemplate(try String(contentsOf: url, encoding: .utf8), date: Date())) }
        catch { alert("无法读取文字模板", error.localizedDescription) }
    }

    @objc private func saveHTML() {
        if let html = NSPasteboard.general.string(forType: .html) {
            save(html, as: "OneNote 选中内容.html")
        } else if let text = clipboardText() {
            save(TextTools.documentHTML(TextTools.textHTML(text)), as: "OneNote 选中内容.html")
        }
    }

    @objc private func saveWord() {
        guard let text = clipboardText() else { return }
        let clipboard = NSPasteboard.general
        let richText = clipboard.data(forType: .rtf)
        NSApp.activate()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OneNote 选中文字.docx"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let contents = richText.flatMap {
                try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            } ?? NSAttributedString(string: text)
            let data = try contents.data(
                from: NSRange(location: 0, length: contents.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
            )
            try data.write(to: url, options: .atomic)
        } catch { alert("无法保存 Word 文件", error.localizedDescription) }
    }

    private func delimiter() -> Character? {
        guard let field = input("指定分隔符", fields: [("输入一个字符，或输入 \\t 表示制表符", "\\t")])?.first else { return nil }
        guard field.count == 1 || field == "\\t", field != "\"", field.first?.isNewline == false else {
            alert("请输入一个分隔符"); return nil
        }
        return field == "\\t" ? "\t" : field.first
    }

    private func cellRows() throws -> [[String]] {
        if let data = NSPasteboard.general.data(forType: .html),
           let document = try? XMLDocument(data: data, options: [.documentTidyHTML]),
           let table = try document.nodes(forXPath: "(//table)[1]").first {
            let nodes = try table.nodes(forXPath: "./tr | ./thead/tr | ./tbody/tr | ./tfoot/tr")
            let rows = try nodes.map { row in
                try row.nodes(forXPath: "./th | ./td").map { $0.stringValue ?? "" }
            }
            if !rows.isEmpty { return rows }
        }
        guard let text = clipboardText() else { return [] }
        return try TableText.parse(text, delimiter: "\t")
    }

    @objc private func textToTable() {
        guard let text = clipboardText(), let delimiter = delimiter() else { return }
        do {
            let rows = try TableText.parse(text, delimiter: delimiter)
            guard !rows.isEmpty else { return }
            copy(TableText.encode(rows, delimiter: "\t"), html: TextTools.tableHTML(rows))
        } catch { alert("无法转换表格", error.localizedDescription) }
    }

    @objc private func tableToText() {
        guard let delimiter = delimiter() else { return }
        do {
            let rows = try cellRows()
            if !rows.isEmpty { copy(TableText.encode(rows, delimiter: delimiter)) }
        } catch { alert("无法读取表格", error.localizedDescription) }
    }

    @objc private func tableInfo() {
        do {
            let rows = try cellRows()
            if !rows.isEmpty {
                alert("已复制表格", "\(rows.count) 行 · 最宽一行 \(rows.map(\.count).max() ?? 0) 列")
            }
        } catch { alert("无法读取表格", error.localizedDescription) }
    }

    @objc private func styleTable() {
        do {
            let rows = try cellRows()
            guard !rows.isEmpty else { return }
            copy(TableText.encode(rows, delimiter: "\t"), html: ClipboardPresentation.styledTable(rows))
        } catch { alert("无法读取表格", error.localizedDescription) }
    }

    @objc private func saveCSV() {
        do {
            let rows = try cellRows()
            if !rows.isEmpty { save("\u{FEFF}" + TableText.encode(rows, delimiter: ","), as: "OneNote 表格.csv") }
        } catch { alert("无法读取表格", error.localizedDescription) }
    }

    private var linkRoots: VariableLinks.Roots {
        func storedRoot(_ key: String) -> URL? {
            guard let path = UserDefaults.standard.string(forKey: key), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return VariableLinks.Roots(
            userProfile: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
            oneDrive: storedRoot(Self.oneDriveRootKey),
            oneDriveForBusiness: storedRoot(Self.oneDriveForBusinessRootKey)
        )
    }

    private func copiedLink() -> URL? {
        guard let source = clipboardText()?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        do {
            if let resolved = try VariableLinks.resolve(source, roots: linkRoots) { return resolved }
        } catch {
            alert("无法解析变量链接", error.localizedDescription)
            return nil
        }
        if source.hasPrefix("/") || source.hasPrefix("~/") {
            return URL(fileURLWithPath: (source as NSString).expandingTildeInPath)
        }
        if let url = URL(string: source),
           ["onenote", "https", "http", "file"].contains(url.scheme?.lowercased() ?? "") {
            return url
        }
        alert("无法识别剪贴板链接")
        return nil
    }

    @objc private func openLink() {
        if let url = copiedLink(), !NSWorkspace.shared.open(url) { alert("无法打开链接") }
    }

    @objc private func copyVariableLink() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择要生成变量链接的文件或文件夹"
        panel.prompt = "生成链接"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let link = VariableLinks.make(from: url, roots: linkRoots) else {
            alert("无法生成变量链接", """
                所选项目不在 %USERPROFILE%、%ONEDRIVE% 或 %ONEDRIVEFORBUSINESS% 的根目录内。
                如需要，请先在“链接和收藏”菜单里设置 OneDrive 根目录。
                """)
            return
        }
        copy(link)
        alert("已复制变量链接", link)
    }

    private func chooseRoot(_ title: String, key: String) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择\(title)"
        panel.prompt = "设为根目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: key)
        alert("已设置\(title)", url.path)
    }

    @objc private func setOneDriveRoot() {
        chooseRoot("个人 OneDrive 根目录", key: Self.oneDriveRootKey)
    }

    @objc private func setOneDriveForBusinessRoot() {
        chooseRoot("工作 OneDrive 根目录", key: Self.oneDriveForBusinessRootKey)
    }

    private func persistFavorites(_ updated: [Favorite]) {
        do {
            let data = try JSONEncoder().encode(updated)
            UserDefaults.standard.set(data, forKey: "favorites")
            favorites = updated
            rebuildMenu()
        } catch { alert("无法保存收藏", error.localizedDescription) }
    }

    private func addFavorite(kind: String) {
        guard let url = copiedLink(),
              let label = input("收藏\(kind)", fields: [("名称", "")])?.first,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let unique = favorites.filter { $0.url != url || $0.kind != kind }
        persistFavorites(unique + [Favorite(label: label, url: url, kind: kind)])
    }
    @objc private func savePageLink() { addFavorite(kind: "页面") }
    @objc private func saveSectionLink() { addFavorite(kind: "分区") }
    @objc private func openFavorite(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL, !NSWorkspace.shared.open(url) { alert("无法打开收藏链接") }
    }

    @objc private func removeFavorite() {
        NSApp.activate()
        let dialog = NSAlert()
        dialog.messageText = "移除收藏"
        let choices = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 285, height: 28))
        for (index, item) in favorites.enumerated() {
            choices.addItem(withTitle: "\(index + 1). \(item.kind) · \(item.label)")
        }
        dialog.accessoryView = choices
        dialog.addButton(withTitle: "移除")
        dialog.addButton(withTitle: "取消")
        guard dialog.runModal() == .alertFirstButtonReturn, favorites.indices.contains(choices.indexOfSelectedItem) else { return }
        var updated = favorites
        updated.remove(at: choices.indexOfSelectedItem)
        persistFavorites(updated)
    }

    // MARK: - OneNote 快捷（全屏 / 授权 / 整页捕获）

    // MARK: - 自检（仅用于验收：--selftest 参数或 /tmp 标记文件）

    /// 通过标记文件触发自检：`open` 启动时不保证透传 --args，用文件更可靠。
    private static func consumeSelfTestFlag() -> Bool {
        let flag = "/tmp/onenote-toolkit-selftest.flag"
        guard FileManager.default.fileExists(atPath: flag) else { return false }
        try? FileManager.default.removeItem(atPath: flag)
        return true
    }

    private static func selfTestRequestsFullScreen() -> Bool {
        FileManager.default.fileExists(atPath: "/tmp/onenote-toolkit-selftest-fullscreen.flag")
            || CommandLine.arguments.contains("--fullscreen")
    }

    private func runSelfTest() {
        var report: [String] = [
            "version=\(toolboxVersion)",
            "accessibilityTrusted=\(OneNoteControl.isAccessibilityGranted)",
            "oneNoteRunning=\(NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.microsoft.onenote.mac" })",
        ]
        if CommandLine.arguments.contains("--prompt") {
            report.append("prompted=\(OneNoteControl.requestAccessibilityPrompt())")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            do {
                let capture = try OneNoteControl.captureFullPage()
                let stats = capture.html.map { WordCount.countHTML($0) }
                    ?? WordCount.count(capture.text ?? "")
                report.append("capture=OK htmlBytes=\(capture.html?.count ?? 0) textBytes=\(capture.text?.count ?? 0)")
                report.append("wordcount total=\(stats.total) cjk=\(stats.cjkCharacters) latin=\(stats.latinWords) lines=\(stats.lines)")
            } catch {
                report.append("capture=FAIL \(error.localizedDescription)")
            }
            if Self.selfTestRequestsFullScreen() {
                let marker = "/tmp/onenote-toolkit-fullscreen.on"
                do {
                    try OneNoteControl.toggleFullScreen()
                    report.append("fullscreen=toggled isFullScreen=\(OneNoteControl.isFullScreen())")
                    // 标记文件供外部截图定位全屏保持窗口
                    try? "".write(toFile: marker, atomically: true, encoding: .utf8)
                    Thread.sleep(forTimeInterval: 3.0)
                    try OneNoteControl.toggleFullScreen()
                    try? FileManager.default.removeItem(atPath: marker)
                    report.append("fullscreen=restored isFullScreen=\(OneNoteControl.isFullScreen())")
                } catch {
                    try? FileManager.default.removeItem(atPath: marker)
                    report.append("fullscreen=FAIL \(error.localizedDescription)")
                }
            }
            let path = "/tmp/onenote-toolkit-selftest.txt"
            try? report.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            self.logger.notice("selftest finished: \(report.joined(separator: " | "))")
        }
    }

    @objc private func toggleOneNoteFullScreen() {
        do {
            try OneNoteControl.toggleFullScreen()
        } catch {
            handleControlError(error, retry: #selector(toggleOneNoteFullScreen))
        }
    }

    @objc private func checkAccessibility() {
        if OneNoteControl.isAccessibilityGranted {
            alert("辅助功能已授权", "全屏切换与整页捕获可以正常使用。")
        } else {
            NSApp.activate()
            let dialog = NSAlert()
            dialog.messageText = "尚未获得辅助功能授权"
            dialog.informativeText = """
                全屏切换、整页字数统计和整页思维导图需要驱动 OneNote 界面。
                请在“系统设置 → 隐私与安全性 → 辅助功能”中勾选「OneNote 工具箱」，然后重试。
                """
            dialog.addButton(withTitle: "打开系统设置")
            dialog.addButton(withTitle: "稍后")
            if dialog.runModal() == .alertFirstButtonReturn {
                OneNoteControl.openAccessibilitySettings()
            }
        }
    }

    private func handleControlError(_ error: Error, retry: Selector) {
        NSApp.activate()
        if case OneNoteControlError.accessibilityDenied = error {
            // 先让系统把本应用登记进辅助功能列表，用户只需勾选。
            OneNoteControl.requestAccessibilityPrompt()
        }
        let dialog = NSAlert()
        dialog.messageText = "操作未完成"
        dialog.informativeText = error.localizedDescription
        dialog.addButton(withTitle: "重试")
        dialog.addButton(withTitle: "打开系统设置")
        dialog.addButton(withTitle: "取消")
        switch dialog.runModal() {
        case .alertFirstButtonReturn:
            NSApp.perform(retry, with: nil, afterDelay: 0.6)
        case .alertSecondButtonReturn:
            OneNoteControl.openAccessibilitySettings()
        default:
            break
        }
    }

    // MARK: - Markdown 与思维导图

    @objc private func markdownToNote() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert("剪贴板没有文字", "请先复制 Markdown 文本。")
            return
        }
        Markdown.writeClipboard(text)
        alert("已转换为富文本", "Markdown 已转成 HTML + RTF 写入剪贴板，回到 OneNote 直接粘贴即可保留标题、列表和表格。")
    }

    @objc private func mindMapFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert("剪贴板没有大纲", "请先复制缩进大纲或 Markdown 标题文本。")
            return
        }
        guard let fields = input("生成思维导图", fields: [("中心主题", "思维导图")]),
              let title = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return }
        do {
            let result = try MindMap.makeFromOutline(text, rootTitle: title)
            MindMap.writeClipboard(result)
            alert("已生成思维导图", "顶层分支 \(result.branchCount) 个。图片与大纲已写入剪贴板，可在 OneNote 粘贴。")
        } catch { alert("无法生成思维导图", error.localizedDescription) }
    }

    @objc private func countPageWords() {
        do {
            let capture = try OneNoteControl.captureFullPage()
            let stats: WordCountStats
            if let html = capture.html, !html.isEmpty {
                stats = WordCount.countHTML(html)
            } else if let text = capture.text {
                stats = WordCount.count(text)
            } else {
                throw OneNoteControlError.noPageContent
            }
            alert("当前页面正文字数", WordCount.summary(stats) + "\n\n统计口径：OneNote 的「全选」只作用于当前文本容器，因此不含页标题与日期行。")
        } catch { handleControlError(error, retry: #selector(countPageWords)) }
    }

    @objc private func mindMapFromPage() {
        let capture: (html: String?, text: String?)
        do { capture = try OneNoteControl.captureFullPage() }
        catch {
            handleControlError(error, retry: #selector(mindMapFromPage))
            return
        }
        guard let html = capture.html, !html.isEmpty else {
            alert("无法读取页面结构", "OneNote 没有把页面内容以 HTML 放进剪贴板，改用剪贴板大纲方式。")
            return
        }
        Task { @MainActor in
            do {
                let headings = try await PageMarkup.headings(in: html)
                let outline: String
                if headings.isEmpty {
                    guard let text = capture.text, !text.isEmpty else {
                        alert("当前页面没有标题", "可在页面上使用标题样式后重试，或改用“生成思维导图（剪贴板大纲）”。")
                        return
                    }
                    outline = text.split(separator: "\n").prefix(12).map(String.init).joined(separator: "\n")
                } else {
                    outline = headings.map { String(repeating: "#", count: max(1, min(6, $0.level))) + " " + $0.title }
                        .joined(separator: "\n")
                }
                guard let fields = input("用页面标题生成思维导图", fields: [("中心主题", "页面")]),
                      let title = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else { return }
                let result = try MindMap.makeFromOutline(outline, rootTitle: title)
                MindMap.writeClipboard(result)
                alert("已生成思维导图", "依据页面结构生成，顶层分支 \(result.branchCount) 个。图片与大纲已写入剪贴板。")
            } catch { alert("无法生成思维导图", error.localizedDescription) }
        }
    }

    // MARK: - 维护

    private var oneNoteDataDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(
                "Library/Containers/com.microsoft.onenote.mac/Data/Library/Application Support/Microsoft User Data/OneNote",
                isDirectory: true
            )
    }

    @objc private func openOneNoteDataDirectory() {
        let directory = oneNoteDataDirectory
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            alert("找不到 OneNote 数据目录", "请先启动 OneNote，并确认已在本机打开过笔记本。")
            return
        }
        if !NSWorkspace.shared.open(directory) {
            alert("无法在 Finder 打开 OneNote 数据目录")
        }
    }

    @objc private func inspectBackupDirectory() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择一个包含 .one 备份文件的文件夹（只读检查，不会修改任何内容）"
        panel.prompt = "检查"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let sections = try SectionBackup.sections(in: url)
            guard !sections.isEmpty else {
                alert("没有找到 .one 备份文件", "所选目录中没有通过文件头核对的 .one 文件。\n\n本次只核对了文件头，不能证明备份可以恢复。")
                return
            }
            let limit = 8
            let listing = sections.prefix(limit).map { "• " + $0.lastPathComponent }.joined(separator: "\n")
            let remainder = sections.count > limit ? "\n…另有 \(sections.count - limit) 个文件未列出。" : ""
            alert("找到 \(sections.count) 个 .one 备份文件", listing + remainder
                + "\n\n本次只核对了文件头，不能证明备份可以恢复。全程只读，未修改任何文件。")
        } catch {
            alert("无法检查所选目录", error.localizedDescription)
        }
    }

    private var oneNoteApplication: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.onenote.mac")
    }

    private func oneNoteVersion(_ application: URL?) -> String {
        guard let application,
              let bundle = Bundle(url: application),
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else { return "无法读取" }
        return version
    }

    // MARK: - 归档与备份

    private func chooseFile(message: String, extensions: [String] = []) -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = message
        if !extensions.isEmpty {
            panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func chooseDirectory(message: String) -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = message
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func describe(_ report: ArchiveTools.Report) -> String {
        var lines = [
            "解包目录：\(report.folder.path)",
            "普通文件：\(report.entryCount) 个",
            ".one 文件：\(report.oneFileCount) 个（通过文件头核对 \(report.verifiedOneCount) 个）",
            "",
            "文件头核对不等于可恢复；本工具不会改动 OneNote 数据或原归档。",
        ]
        if !report.warnings.isEmpty {
            lines.append("")
            lines.append(contentsOf: report.warnings.prefix(6))
        }
        return lines.joined(separator: "\n")
    }

    @objc private func extractOnePackage() {
        guard let archive = chooseFile(message: "选择要解包的 .onepkg 或 ZIP 文件", extensions: ["onepkg", "zip"]) else { return }
        guard let parent = chooseDirectory(message: "选择解包结果的保存位置") else { return }
        do {
            let report = try ArchiveTools.extract(archive, into: parent)
            alert("解包完成", describe(report))
        } catch { alert("无法解包", error.localizedDescription) }
    }

    @objc private func backupNotebookFolder() {
        guard let folder = chooseDirectory(message: "选择要备份的笔记本文件夹") else { return }
        NSApp.activate()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(folder.lastPathComponent)-备份.zip"
        panel.message = "备份为 ZIP 文件，可复制到其他位置保存"
        guard panel.runModal() == .OK, let zip = panel.url else { return }
        do {
            let bytes = try ArchiveTools.backup(folder: folder, to: zip)
            alert("备份完成", "已写入 \(zip.path)\n大小：\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))")
        } catch { alert("无法备份", error.localizedDescription) }
    }

    @objc private func restoreNotebookBackup() {
        guard let zip = chooseFile(message: "选择要恢复的 ZIP 备份", extensions: ["zip"]) else { return }
        guard let parent = chooseDirectory(message: "选择恢复位置（会新建子文件夹，不覆盖已有内容）") else { return }
        do {
            let report = try ArchiveTools.restore(zip: zip, into: parent)
            alert("恢复完成", describe(report))
        } catch { alert("无法恢复", error.localizedDescription) }
    }

    @objc private func exportDiagnostics() {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let application = oneNoteApplication
        let elapsed = max(0, Int(Date().timeIntervalSince(launchedAt)))
        let summary = """
            OneNote 工具箱诊断摘要
            工具箱版本：\(toolboxVersion)
            系统版本：macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)
            OneNote 安装：\(application == nil ? "未检测到" : "已安装")
            OneNote 应用版本：\(oneNoteVersion(application))
            程序运行时长：\(elapsed / 3600) 小时 \((elapsed % 3600) / 60) 分钟 \(elapsed % 60) 秒
            菜单栏状态项已创建：\(statusItem == nil ? "否" : "是")
            菜单栏状态项可见：\(statusItem?.isVisible == true ? "是" : "否（可能被系统或菜单栏管理工具隐藏）")

            本摘要只包含以上信息，不含笔记内容、账户或任何个人资料。启动事件记录在 macOS 统一日志中， subsystem 为 local.onenote-toolkit。
            """
        save(summary, as: "OneNote 工具箱诊断摘要.txt")
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let toolkit = Toolkit()
    app.setActivationPolicy(.accessory)
    app.delegate = toolkit
    withExtendedLifetime(toolkit) { app.run() }
}
