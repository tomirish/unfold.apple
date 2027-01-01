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
        let (status, words) = try Self.python(["scripts/pick_tests.py", "check"])
        #expect(status == 0, "scripts/tests_for.txt: \(words)")
    }

    /// What both sides' tests are made of needs those of both, and how they are picked concerns all of them.
    @Test(arguments: [("UnfoldKit/Tests/UnfoldKitTests/MadeUpEbook.swift", "EbookApp | all"), ("UnfoldKit/Tests/UnfoldKitTests/Support.swift", "- | all"),
                      ("scripts/tests_for.txt", "all | all"), ("scripts/pick_tests.py", "all | all")])
    func aChangeNeedsTheTestsThatUseIt(path: String, needed: String) throws {
        let ask = """
            import sys; sys.path.insert(0, "scripts"); import pick_tests
            sides = pick_tests.needed_by(sys.argv[1], pick_tests.read_table()[0])
            print(" | ".join("all" if side is None else " ".join(sorted(side)) or "-" for side in sides))
            """
        #expect(try Self.python(["-B", "-c", ask, path]).words == needed + "\n")
    }

    /// Runs it in the repo's folder, with what it said.
    private static func python(_ arguments: [String]) throws -> (status: Int32, words: String) {
        let run = Process(), answer = Pipe()
        run.executableURL = URL(filePath: "/usr/bin/env")
        run.arguments = ["python3"] + arguments
        run.currentDirectoryURL = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL
        (run.standardOutput, run.standardError) = (answer, answer)
        try run.run()
        let words = String(decoding: answer.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        return (run.terminationStatus, words)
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
