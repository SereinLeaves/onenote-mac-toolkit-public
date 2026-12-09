import Foundation

/// 本地归档工具：`.onepkg` 解包与笔记本文件夹的 ZIP 备份/恢复。
///
/// 使用 macOS 自带的 `/usr/bin/bsdtar`（libarchive，可读 CAB/ZIP），不安装依赖。
/// 解包和恢复都写入用户选择位置下的**新建子文件夹**，从不覆盖已有文件，
/// 也不会修改或删除原归档。
enum ArchiveTools {

    struct Entry: Equatable {
        let path: String
        let isDirectory: Bool
        let size: Int
    }

    struct Report {
        let folder: URL
        let entryCount: Int
        let oneFileCount: Int
        let verifiedOneCount: Int
        let warnings: [String]
    }

    enum Failure: LocalizedError {
        case toolMissing
        case notAFile(String)
        case unreadableArchive(String)
        case commandFailed(String)
        case cannotCreateDestination(String)
        case noNotebookContent

        var errorDescription: String? {
            switch self {
            case .toolMissing: return "系统缺少 /usr/bin/bsdtar，无法处理归档。"
            case .notAFile(let name): return "“\(name)”不是可读取的本地文件。"
            case .unreadableArchive(let name): return "无法读取归档“\(name)”，文件可能损坏或格式不受支持。"
            case .commandFailed(let message): return "归档操作失败：\(message)"
            case .cannotCreateDestination(let name): return "无法创建解包目录“\(name)”。"
            case .noNotebookContent: return "归档里没有找到 .one 或 .onetoc2 文件。"
            }
        }
    }

    private static let tar = "/usr/bin/bsdtar"

    // MARK: - 查询

    /// 列出归档条目（CAB 或 ZIP）。只读取，不解包。
    static func list(_ archive: URL) throws -> [Entry] {
        try validate(file: archive)
        let names = try run(["tf", archive.path]).split(separator: "\n", omittingEmptySubsequences: true)
        var entries: [Entry] = []
        entries.reserveCapacity(names.count)
        for name in names {
            let path = String(name)
            let isDirectory = path.hasSuffix("/")
            entries.append(Entry(path: path, isDirectory: isDirectory, size: 0))
        }
        return entries
    }

    // MARK: - 解包

    /// 把 `.onepkg`（或 ZIP）解包到 `parent` 下新建的子文件夹。
    ///
    /// bsdtar 默认拒绝绝对路径和 `..` 条目；解包后再检查符号链接等非普通文件，
    /// 只报告，不删除用户可见目录中的任何内容。
    static func extract(_ archive: URL, into parent: URL) throws -> Report {
        try validate(file: archive)
        let destination = try makeUniqueDirectory(in: parent, prefix: "解包结果")
        let output = try run(["xf", archive.path, "-C", destination.path, "--no-same-owner"])
        _ = output // 正常解包没有标准输出

        var warnings: [String] = []
        var oneFiles = 0
        var otherEntries = 0
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        if let enumerator = FileManager.default.enumerator(
            at: destination, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isSymbolicLink == true {
                    warnings.append("跳过统计符号链接：\(url.lastPathComponent)")
                    continue
                }
                if values.isDirectory == true { continue }
                guard values.isRegularFile == true else {
                    warnings.append("存在特殊文件：\(url.lastPathComponent)")
                    continue
                }
                otherEntries += 1
                if url.pathExtension.lowercased() == "one" { oneFiles += 1 }
            }
        }
        let verified = (try? SectionBackup.sections(in: destination).count) ?? 0
        if oneFiles == 0 && verified == 0 {
            throw Failure.noNotebookContent
        }
        return Report(
            folder: destination,
            entryCount: otherEntries,
            oneFileCount: oneFiles,
            verifiedOneCount: verified,
            warnings: warnings
        )
    }

    // MARK: - 备份与恢复

    /// 把用户选择的笔记本文件夹打包为 ZIP，返回写入的字节数。
    static func backup(folder: URL, to zip: URL) throws -> Int {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw Failure.notAFile(folder.lastPathComponent)
        }
        if FileManager.default.fileExists(atPath: zip.path) {
            throw Failure.commandFailed("目标文件已存在，未覆盖：\(zip.lastPathComponent)")
        }
        _ = try run(["a", "-cf", zip.path, "-C", folder.deletingLastPathComponent().path, folder.lastPathComponent])
        let attributes = try? FileManager.default.attributesOfItem(atPath: zip.path)
        return (attributes?[.size] as? Int) ?? 0
    }

    /// 从 ZIP 备份恢复到 `parent` 下新建的子文件夹，不覆盖任何已有内容。
    static func restore(zip: URL, into parent: URL) throws -> Report {
        try extract(zip, into: parent)
    }

    // MARK: - 内部

    private static func validate(file: URL) throws {
        guard file.isFileURL, FileManager.default.fileExists(atPath: file.path) else {
            throw Failure.notAFile(file.lastPathComponent)
        }
    }

    private static func makeUniqueDirectory(in parent: URL, prefix: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        for attempt in 0..<100 {
            let name = attempt == 0 ? "\(prefix)-\(stamp)" : "\(prefix)-\(stamp)-\(attempt)"
            let candidate = parent.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) { continue }
            do { try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false) }
            catch { throw Failure.cannotCreateDestination(name) }
            return candidate
        }
        throw Failure.cannotCreateDestination("\(prefix)-\(stamp)")
    }

    private static func run(_ arguments: [String]) throws -> String {
        guard FileManager.default.isExecutableFile(atPath: tar) else { throw Failure.toolMissing }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tar)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() }
        catch { throw Failure.commandFailed(error.localizedDescription) }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"
            throw Failure.unreadableArchive(message.isEmpty ? "bsdtar 退出码 \(process.terminationStatus)" : message)
        }
        return String(data: outputData, encoding: .utf8) ?? ""
    }
}
