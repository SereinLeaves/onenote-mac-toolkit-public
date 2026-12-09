import Foundation

@main
struct ArchiveToolsTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneNoteArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let notebook = root.appendingPathComponent("我的笔记本", isDirectory: true)
        let sectionGroup = notebook.appendingPathComponent("分区组", isDirectory: true)
        try FileManager.default.createDirectory(at: sectionGroup, withIntermediateDirectories: true)
        let guid: [UInt8] = [228, 82, 92, 123, 140, 216, 167, 77, 174, 177, 83, 120, 208, 41, 150, 211]
        let fakeOne = Data(guid + Array(repeating: 0, count: 1008))
        try fakeOne.write(to: notebook.appendingPathComponent("分区.one"))
        try fakeOne.write(to: sectionGroup.appendingPathComponent("子分区.one"))
        try Data("notebook toc".utf8).write(to: notebook.appendingPathComponent("Open Notebook.onetoc2"))
        try Data("说明".utf8).write(to: notebook.appendingPathComponent("说明.txt"))

        let zip = root.appendingPathComponent("备份.zip")
        let bytes = try ArchiveTools.backup(folder: notebook, to: zip)
        precondition(bytes > 0)
        do {
            _ = try ArchiveTools.backup(folder: notebook, to: zip)
            preconditionFailure("已存在的目标文件不应被覆盖")
        } catch {}

        let entries = try ArchiveTools.list(zip)
        precondition(entries.contains { $0.path.hasSuffix("分区.one") }, "\(entries)")
        precondition(entries.contains { $0.isDirectory && $0.path.contains("分区组") }, "\(entries)")

        let extractionRoot = root.appendingPathComponent("解包根目录", isDirectory: true)
        try FileManager.default.createDirectory(at: extractionRoot, withIntermediateDirectories: true)
        let first = try ArchiveTools.extract(zip, into: extractionRoot)
        precondition(first.oneFileCount == 2, "\(first)")
        // SectionBackup 只核对 OneStore 文件头，能通过不代表可恢复。
        precondition(first.verifiedOneCount == 2, "\(first)")

        let second = try ArchiveTools.restore(zip: zip, into: extractionRoot)
        precondition(second.folder != first.folder, "重复解包必须使用新目录")
        let firstContents = try FileManager.default.contentsOfDirectory(at: first.folder, includingPropertiesForKeys: nil)
        let secondContents = try FileManager.default.contentsOfDirectory(at: second.folder, includingPropertiesForKeys: nil)
        precondition(!firstContents.isEmpty && !secondContents.isEmpty)

        let restoredText = second.folder.appendingPathComponent("我的笔记本/说明.txt")
        let text = try String(contentsOf: restoredText, encoding: .utf8)
        precondition(text == "说明")

        let missing = root.appendingPathComponent("不存在.zip")
        do {
            _ = try ArchiveTools.list(missing)
            preconditionFailure("不存在的文件应报错")
        } catch {}

        let garbage = root.appendingPathComponent("坏文件.zip")
        try Data("not an archive".utf8).write(to: garbage)
        do {
            _ = try ArchiveTools.list(garbage)
            preconditionFailure("损坏归档应报错")
        } catch {}

        print("onepkg/ZIP 列表、解包、备份、恢复与拒绝覆盖检查通过")
    }
}
