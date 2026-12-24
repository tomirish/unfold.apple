import SwiftUI
import Testing
import UIKit
import WidgetKit
@testable import Unfold
@testable import UnfoldKit

/// A widget that fails stays a grey placeholder. Whatever the app left behind, or didn't, there is
/// an answer at once, and it reads as a book or as a line that says what to do.
@MainActor
struct WidgetAnswerTests {
    private let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "Widget \(UUID().uuidString)"))
    private var provider: BookProvider { BookProvider(folder: folder) }

    private func book(title: String = "Three Parts", isPlaying: Bool = false) -> WidgetBook {
        WidgetBook(id: "b1", title: title, author: "Ben Example", place: 5000, duration: 36_000, speed: 1, isPlaying: isPlaying, written: .now)
    }

    private func picture(_ width: Int, _ height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.8) {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    @Test func withNoFileItAsksToBeOpenedAndLooksAgainSoon() {
        for provider in [provider, BookProvider(folder: nil)] {
            let now = Date.now
            let timeline = provider.timeline(from: now)
            #expect(timeline.entries.count == 1 && timeline.entries[0].content == nil)
            #expect(timeline.policy == .after(now + 900))
        }
    }

    @Test func aFileOrCoverThatCannotBeReadIsNoCrash() throws {
        try folder.write(.book(book()))
        try folder.writeCover(Data("no picture".utf8), for: "b1")
        let entry = try #require(provider.timeline(from: .now).entries.first)
        #expect(entry.content?.book?.title == "Three Parts" && entry.cover == nil)
        try Data("damaged".utf8).write(to: folder.file)
        #expect(provider.timeline(from: .now).entries.first?.content == nil)
        // Before the first unlock after a restart the file is there and can't be opened.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.file.path(percentEncoded: false))
        #expect(provider.timeline(from: .now).entries.first?.content == nil)
    }

    @Test func theGalleryAlwaysShowsABook() throws {
        #expect(provider.snapshot(isPreview: true).content?.book != nil)
        try folder.write(.signedOut)
        #expect(provider.snapshot(isPreview: true).content?.book != nil)
        #expect(provider.snapshot(isPreview: false).content == .signedOut)
    }

    /// The next books' covers are small: their places are.
    @Test func theNextBooksHaveTheirCovers() throws {
        var book = book()
        book.next = ["n1", "n2", "n3"].map { WidgetNext(id: $0, title: "Next \($0)", author: "Ben Example") }
        try folder.write(.book(book))
        for id in ["b1", "n1", "n3"] { try folder.writeCover(picture(480, 480), for: id) }
        for entry in [provider.snapshot(isPreview: false), try #require(provider.timeline(from: .now).entries.first)] {
            #expect(entry.cover != nil && Set(entry.nextCovers.keys) == ["n1", "n3"])
            #expect(entry.nextCovers.values.allSatisfy { $0.width == 160 })
        }
    }

    /// The system ends a widget at 30 MB. A cover from an older Unfold, or a strange one, is no reason.
    @Test func aHugeCoverStaysSmallInMemory() throws {
        var book = book(isPlaying: true)
        book.next = ["n1", "n2", "n3"].map { WidgetNext(id: $0, title: "Next", author: "") }
        try folder.write(.book(book))
        for id in ["b1", "n1", "n2", "n3"] { try folder.writeCover(picture(6000, 6000), for: id) }
        let before = Self.footprint()
        let timeline = provider.timeline(from: .now)
        let used = Self.footprint() - before
        print("WIDGETMEMORY \(used / 1024) KB for \(timeline.entries.count) entries")
        #expect(timeline.entries.count == 13)
        #expect(timeline.entries.allSatisfy { ($0.cover?.image.width ?? 0) <= 480 && $0.cover != nil && $0.nextCovers.count == 3 })
        #expect(used < 15_000_000)
    }

    @Test func theAppLeavesASquareCoverWhateverItsShape() throws {
        for (width, height) in [(4000, 300), (300, 4000), (100, 100), (900, 1400)] {
            let cover = try #require(UIImage(data: picture(width, height)))
            let small = try #require(UIImage(data: WidgetBridge.small(cover))?.cgImage)
            #expect(small.width == small.height && small.width <= 480)
        }
    }

    /// Bytes this process holds, as the system counts them against its limit.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.phys_footprint)
    }
}
