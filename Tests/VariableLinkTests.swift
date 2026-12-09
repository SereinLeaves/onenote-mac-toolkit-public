import Foundation

@main
struct VariableLinkTests {
    static func main() throws {
        let home = URL(fileURLWithPath: "/Users/Tester", isDirectory: true)
        let personal = home.appendingPathComponent("OneDrive 个人", isDirectory: true)
        let business = personal.appendingPathComponent("Work", isDirectory: true)
        let roots = VariableLinks.Roots(userProfile: home, oneDrive: personal, oneDriveForBusiness: business)
        let expected = personal.appendingPathComponent("小说 50%20.txt")
        let windows = try VariableLinks.resolve(#"%onedrive%\小说 50%20.txt"#, roots: roots)
        precondition(windows?.path == expected.path)
        let root = try VariableLinks.resolve("%USERPROFILE%", roots: roots)
        precondition(root?.path == home.path)
        let ordinary = try VariableLinks.resolve("https://example.org/%20", roots: roots)
        precondition(ordinary == nil)
        precondition(VariableLinks.make(from: expected, roots: roots) == "%ONEDRIVE%/小说 50%20.txt")
        precondition(VariableLinks.make(from: business.appendingPathComponent("a"), roots: roots) == "%ONEDRIVEFORBUSINESS%/a")
        let nearby = URL(fileURLWithPath: "/Users/TesterXYZ/tree")
        precondition(VariableLinks.make(from: nearby, roots: roots) == nil)
        for malformed in ["%UNKNOWN%/note", "%ONEDRIVE%broken", "%USERPROFILE%/../escape", "%USERPROFILE%/a\u{0000}b"] {
            do {
                _ = try VariableLinks.resolve(malformed, roots: roots)
                preconditionFailure("Accepted \(malformed.debugDescription)")
            } catch { precondition(error is LocalizedError) }
        }
        do {
            _ = try VariableLinks.resolve("%ONEDRIVE%/note", roots: .init(userProfile: home, oneDrive: nil, oneDriveForBusiness: nil))
            preconditionFailure("Accepted unset root")
        } catch { precondition(error is LocalizedError) }
        let roundTrip = try VariableLinks.resolve(VariableLinks.make(from: expected, roots: roots)!, roots: roots)
        precondition(roundTrip?.path == expected.path)
        print("12 项变量路径检查通过")
    }
}
