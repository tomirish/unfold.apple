import Foundation
import Testing

struct BuildScriptTests {
    private static let prefix = "env -u OP_SERVICE_ACCOUNT_TOKEN "

    /// The calls to Xcode and Swift in a script, comments left out, without `env -u` in front.
    private static func bareCalls(in script: String) throws -> [String] {
        let call = try Regex(#"(^|[\s;|&(!])(\S*/)?(xcodebuild|swift\s+(build|test|run|package))(\s|$)"#)
        return script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("#") }
            .filter { $0.replacing(prefix + "xcodebuild", with: "").replacing(prefix + "swift", with: "").contains(call) }
    }

    /// Xcode writes its whole environment into its build folder, and the 1Password token with it.
    @Test func noBuildIsGivenThe1PasswordToken() throws {
        let scripts = URL(filePath: #filePath).appending(path: "../../../../scripts").standardizedFileURL
        let all = try FileManager.default.contentsOfDirectory(at: scripts, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sh" }
        #expect(all.count >= 4)
        for script in all {
            let bare = try Self.bareCalls(in: String(contentsOf: script, encoding: .utf8))
            #expect(bare.isEmpty, "\(script.lastPathComponent) needs \"\(Self.prefix)\" before: \(bare)")
        }
    }

    /// A new file with no row would have a release run every test, and a new test file would run in no release.
    @Test func everyFileIsInTheTableOfTests() throws {
        let picker = URL(filePath: #filePath).appending(path: "../../../../scripts/pick_tests.py").standardizedFileURL
        let check = Process(), answer = Pipe()
        check.executableURL = URL(filePath: "/usr/bin/env")
        check.arguments = ["python3", picker.path(percentEncoded: false), "check"]
        (check.standardOutput, check.standardError) = (answer, answer)
        try check.run()
        let words = String(decoding: answer.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check.waitUntilExit()
        #expect(check.terminationStatus == 0, "scripts/tests_for.txt: \(words)")
    }

    @Test func aBareCallIsFound() throws {
        for line in ["xcodebuild build", "if ! swift test --package-path X || ! scripts/test_app.sh; then", "A=1 xcodebuild archive",
                     "/usr/bin/xcodebuild test", "x=$(xcodebuild -version)", "  swift build", "env -u OP_SERVICE_ACCOUNT_TOKEN true; swift run"] {
            #expect(try Self.bareCalls(in: line).count == 1, "\(line)")
        }
        for line in ["env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild build", "# xcodebuild build", "xcrun simctl list",
                     "if ! env -u OP_SERVICE_ACCOUNT_TOKEN swift test; then"] {
            #expect(try Self.bareCalls(in: line).isEmpty, "\(line)")
        }
    }
}
