import Foundation

@main
struct SectionBackupTests {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("one-section-\(UUID())", isDirectory: true)
        let visible = root.appendingPathComponent("选区", isDirectory: true)
        let hidden = root.appendingPathComponent(".hidden", isDirectory: true)
        let link = root.appendingPathComponent("redirect.one")
        try files.createDirectory(at: visible, withIntermediateDirectories: true)
        try files.createDirectory(at: hidden, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let guid: [UInt8] = [228,82,92,123,140,216,167,77,174,177,83,120,208,41,150,211]
        let sample = Data(guid + Array(repeating: 0, count: 1008))
        let valid = visible.appendingPathComponent("测试.ONE")
        try sample.write(to: valid)
        try sample.write(to: hidden.appendingPathComponent("hidden.one"))
        try Data(guid).write(to: root.appendingPathComponent("short.one"))
        try Data(repeating: 0, count: 1024).write(to: root.appendingPathComponent("wrong.one"))
        try files.createSymbolicLink(at: link, withDestinationURL: valid)
        let found = try SectionBackup.sections(in: root)
        precondition(found.map { $0.resolvingSymlinksInPath().path } == [valid.resolvingSymlinksInPath().path], "\(found)")
        do {
            _ = try SectionBackup.sections(in: link)
            preconditionFailure("Accepted link as root")
        } catch {}
        print("原生分区头、隐藏/符号链接、嵌套、错误格式和长度检查通过")
    }
}
