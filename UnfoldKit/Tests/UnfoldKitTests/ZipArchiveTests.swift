import Foundation
import Testing
@testable import UnfoldKit

struct ZipArchiveTests {
    private let text = Data(String(repeating: "The road ended where the map said it would. ", count: 200).utf8)

    private func archive(_ entries: MadeUpZip.Entry..., limits: ZipArchive.Limits = .init()) throws -> ZipArchive {
        try ZipArchive(MadeUpZip(entries: entries).data, limits: limits)
    }

    @Test func itReadsWhatIsPackedAndWhatIsNot() throws {
        let zip = try archive(.init(name: "a/one.txt", data: text), .init(name: "two.txt", data: text, isDeflated: false), .init(name: "empty", data: Data()))
        #expect(try zip.read("a/one.txt") == text && zip.read("two.txt") == text && zip.read("empty").isEmpty)
        #expect(zip.size(of: "a/one.txt") == text.count && zip.has("two.txt") && !zip.has("three.txt"))
        #expect(throws: ZipArchive.Problem.noSuchEntry) { try zip.read("three.txt") }
    }

    @Test func aFileOfTheSystemsOwnZipIsRead() throws {
        #if os(macOS)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "in"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try text.write(to: folder.appending(path: "in/one.txt"))
        let zip = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-c", "-k", folder.appending(path: "in").path, folder.appending(path: "x.zip").path])
        zip.waitUntilExit()
        #expect(try ZipArchive(url: folder.appending(path: "x.zip")).read("one.txt") == text)
        #endif
    }

    /// Nothing is ever written from the archive, and such a name isn't even known.
    @Test(arguments: ["../outside.txt", "a/../../outside.txt", "/etc/hosts", "a\\b.txt", "a/./b", "a//b", "a\u{0}b", "folder/"])
    func aNameThatLeadsElsewhereIsLeftOut(name: String) throws {
        let zip = try archive(.init(name: name, data: text), .init(name: "good.txt", data: text))
        #expect(!zip.has(name) && zip.has("good.txt"))
        #expect(throws: ZipArchive.Problem.noSuchEntry) { try zip.read(name) }
    }

    @Test func theFirstOfTwoWithOneNameCounts() throws {
        let zip = try archive(.init(name: "a", data: Data("first".utf8)), .init(name: "a", data: Data("second".utf8)))
        #expect(try zip.read("a") == Data("first".utf8))
    }

    @Test func thereAreLimits() throws {
        let one = MadeUpZip.Entry(name: "a", data: text), other = MadeUpZip.Entry(name: "b", data: text)
        #expect(throws: ZipArchive.Problem.tooLarge) { try archive(one, other, limits: .init(entries: 1)) }
        #expect(throws: ZipArchive.Problem.tooLarge) { try archive(one, limits: .init(entry: text.count - 1)) }
        #expect(throws: ZipArchive.Problem.tooLarge) { try archive(one, other, limits: .init(total: text.count * 2 - 1)) }
        #expect(throws: Never.self) { try archive(one, other, limits: .init(entries: 2, entry: text.count, total: text.count * 2)) }
    }

    /// Two megabytes of nothing in two thousand bytes.
    @Test func aZipBombIsRefused() throws {
        #expect(throws: ZipArchive.Problem.tooLarge) { try archive(.init(name: "bomb", data: Data(count: 2_000_000))) }
    }

    /// It says it is small, or large, and is neither.
    @Test(arguments: [10, 8_799, 8_801, 90_000]) func anEntryThatLiesAboutItsSizeIsDamaged(size: Int) throws {
        try #require(text.count == 8_800)
        let zip = try archive(.init(name: "a", data: text, size: size))
        #expect(throws: ZipArchive.Problem.damaged) { try zip.read("a") }
        let plain = try archive(.init(name: "a", data: text, isDeflated: false, size: size))
        #expect(throws: ZipArchive.Problem.damaged) { try plain.read("a") }
    }

    @Test func anEncryptedEntryIsNotRead() throws {
        let zip = try archive(.init(name: "a", data: text, isEncrypted: true))
        #expect(throws: ZipArchive.Problem.encrypted) { try zip.read("a") }
    }

    /// Cut off anywhere, or with any byte changed, it is refused or read, and never more than that.
    @Test func aDamagedFileIsNoCrash() throws {
        let whole = MadeUpZip(entries: [.init(name: "a/one.txt", data: text), .init(name: "two.txt", data: Data("two".utf8), isDeflated: false)]).data
        for length in 0..<whole.count { #expect(throws: ZipArchive.Problem.damaged) { try ZipArchive(whole.prefix(length)) } }
        for at in whole.indices {
            for value in [0, 0x7F, 0xFF] as [UInt8] {
                var changed = whole
                changed[at] = value
                guard let zip = try? ZipArchive(changed) else { continue }
                _ = try? zip.read("a/one.txt")
                _ = try? zip.read("two.txt")
            }
        }
    }
}
