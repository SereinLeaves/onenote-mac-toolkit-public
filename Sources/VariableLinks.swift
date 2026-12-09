import Foundation

/// 变量路径链接：在 "%USERPROFILE%/…"、"%ONEDRIVE%/…" 这类写法和本地 file URL 之间互转。
/// 只处理字符串与 URL，不读写磁盘，也不猜测用户的云盘目录或账户。
enum VariableLinks {
    struct Roots {
        let userProfile: URL
        let oneDrive: URL?
        let oneDriveForBusiness: URL?

        init(userProfile: URL, oneDrive: URL? = nil, oneDriveForBusiness: URL? = nil) {
            self.userProfile = userProfile
            self.oneDrive = oneDrive
            self.oneDriveForBusiness = oneDriveForBusiness
        }
    }

    enum Failure: LocalizedError {
        case invalidSyntax(String)
        case unknownVariable(String)
        case missingRoot(String)
        case escapingRoot

        var errorDescription: String? {
            switch self {
            case .invalidSyntax(let reason):
                return reason
            case .unknownVariable(let name):
                return "未知的路径变量 %\(name)%。只支持 %USERPROFILE%、%ONEDRIVE% 和 %ONEDRIVEFORBUSINESS%。"
            case .missingRoot(let title):
                return "尚未设置\(title)。请在“链接和收藏”菜单里选择该根目录后再试。"
            case .escapingRoot:
                return "链接路径不能包含“..”，也不能超出对应的根目录。"
            }
        }
    }

    private static let userProfileVariable = "USERPROFILE"
    private static let oneDriveVariable = "ONEDRIVE"
    private static let oneDriveForBusinessVariable = "ONEDRIVEFORBUSINESS"

    // MARK: - 变量 → 本地路径

    /// 解析变量链接。普通 URL 或普通路径返回 nil；变量语法错误、根目录未配置、越界则抛错。
    static func resolve(_ source: String, roots: Roots) throws -> URL? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard !text.contains("\0") else { throw Failure.invalidSyntax("链接不能包含空字符（NUL）。") }
        guard let parsed = try parse(text) else { return nil }

        var url: URL
        switch parsed.variable {
        case userProfileVariable:
            url = roots.userProfile
        case oneDriveVariable:
            guard let configured = roots.oneDrive else {
                throw Failure.missingRoot("个人 OneDrive 根目录（%ONEDRIVE%）")
            }
            url = configured
        case oneDriveForBusinessVariable:
            guard let configured = roots.oneDriveForBusiness else {
                throw Failure.missingRoot("工作 OneDrive 根目录（%ONEDRIVEFORBUSINESS%）")
            }
            url = configured
        default:
            throw Failure.unknownVariable(parsed.variable)
        }

        url = url.standardizedFileURL
        if !url.isFileURL { url = URL(fileURLWithPath: url.path) }
        let rootComponents = url.pathComponents
        for component in parsed.components {
            url = url.appendingPathComponent(component)
        }
        let resultComponents = url.standardizedFileURL.pathComponents
        guard resultComponents.count >= rootComponents.count,
              Array(resultComponents.prefix(rootComponents.count)) == rootComponents else {
            throw Failure.escapingRoot
        }
        return url
    }

    /// 只识别 "%NAME%/…"、"%NAME%\…" 或 "%NAME%" 这几种写法，其他形式返回 nil（交给普通路径处理）。
    private static func parse(_ text: String) throws -> Parsed? {
        guard text.hasPrefix("%") else { return nil }
        let rest = text.dropFirst()
        guard let close = rest.firstIndex(of: "%") else { return nil }
        let token = String(rest[rest.startIndex..<close])
        guard !token.isEmpty else { return nil }
        // "%20"、"E4" 这类百分号转义按字面路径处理，不做 URL 解码。
        guard !isPercentEscape(token) else { return nil }
        guard isVariableName(token) else { return nil }

        let remainder = rest[rest.index(after: close)...]
        if let first = remainder.first, first != "/", first != "\\" {
            throw Failure.invalidSyntax("路径变量必须作为完整的开头路径段，例如 %\(token.uppercased())/文件名。")
        }

        var components: [String] = []
        for piece in remainder.split(whereSeparator: { $0 == "/" || $0 == "\\" }) {
            let component = String(piece)
            if component == "." { continue }
            guard component != ".." else { throw Failure.escapingRoot }
            components.append(component)
        }
        return Parsed(variable: token.uppercased(), components: components)
    }

    private static func isPercentEscape(_ token: String) -> Bool {
        token.count == 2 && token.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    private static func isVariableName(_ token: String) -> Bool {
        guard let first = token.first, first.isASCII, first.isLetter || first == "_" else { return false }
        return token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    private struct Parsed {
        let variable: String
        let components: [String]
    }

    // MARK: - 本地路径 → 变量

    /// 按最长的路径段前缀匹配根目录，输出正斜杠形式；不在任何根目录下返回 nil。
    static func make(from file: URL, roots: Roots) -> String? {
        guard file.isFileURL, !file.path.contains("\0") else { return nil }
        let target = file.standardizedFileURL.pathComponents
        guard !target.isEmpty else { return nil }

        var best: (variable: String, depth: Int)?
        for candidate in candidates(roots) {
            let root = candidate.url.standardizedFileURL.pathComponents
            guard root.count > 1, root != ["/"], root.count <= target.count else { continue }
            guard Array(target.prefix(root.count)) == root else { continue }
            if best.map({ root.count > $0.depth }) ?? true {
                best = (candidate.variable, root.count)
            }
        }
        guard let best else { return nil }

        let rest = target.dropFirst(best.depth)
        let head = "%" + best.variable + "%"
        return rest.isEmpty ? head : head + "/" + rest.joined(separator: "/")
    }

    private static func candidates(_ roots: Roots) -> [(variable: String, url: URL)] {
        var list: [(variable: String, url: URL)] = [(userProfileVariable, roots.userProfile)]
        if let oneDrive = roots.oneDrive { list.append((oneDriveVariable, oneDrive)) }
        if let business = roots.oneDriveForBusiness { list.append((oneDriveForBusinessVariable, business)) }
        return list
    }
}
