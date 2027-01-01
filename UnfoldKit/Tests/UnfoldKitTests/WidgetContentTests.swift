import Foundation
import ImageIO
import Testing
@testable import UnfoldKit

private let noon = Date(timeIntervalSince1970: 1_800_000_000)

private func book(_ id: String = "b1", place: Double = 3600, speed: Double = 1, isPlaying: Bool = false,
                  failure: String? = nil, next: [WidgetNext]? = nil) -> WidgetBook {
    WidgetBook(id: id, title: "The Long Road North", author: "A. R. Hale", place: place, duration: 36_000, speed: speed,
               isPlaying: isPlaying, written: noon, failure: failure, next: next)
}

private func minutes(_ count: Double) -> Date { noon.addingTimeInterval(count * 60) }

struct WidgetFolderTests {
    private let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "widget \(UUID().uuidString)"))

    @Test func whatIsWrittenIsReadBack() throws {
        for content in [WidgetContent.signedOut, .nothingStarted,
                        .book(book(speed: 1.5, isPlaying: true, failure: "No connection"))] {
            try folder.write(content)
            #expect(folder.read() == content)
        }
    }

    @Test func aMissingOrDamagedFileIsNothing() throws {
        #expect(folder.read() == nil)
        try folder.write(.book(book()))
        try Data("{\"book\":{\"_0\":{\"id\":\"b1\"".utf8).write(to: folder.file)
        #expect(folder.read() == nil)
        try Data().write(to: folder.file)
        #expect(folder.read() == nil)
        try folder.write(.nothingStarted)
        #expect(folder.read() == .nothingStarted)
    }

    @Test func aCoverIsKeptWhileItsBookIsOnTheWidget() throws {
        try folder.write(.book(book()))
        try folder.writeCover(Data([1]), for: "b1")
        try folder.write(.book(book(place: 4000)))
        #expect(folder.cover(for: "b1") == Data([1]))
        try folder.write(.book(book("b2")))
        #expect(folder.cover(for: "b1") == nil)
    }

    @Test func aCoverNobodyAsksForAnyMoreIsNotKept() throws {
        try folder.write(.book(book("b2")))
        try folder.writeCover(Data([1]), for: "b1")
        #expect(folder.cover(for: "b1") == nil)
    }

    /// The large widget shows four covers: the book's and those of the next three.
    @Test func theCoversOfTheNextBooksAreKeptToo() throws {
        let next = ["n1", "n2", "n3"].map { WidgetNext(id: $0, title: "Next", author: "") }
        try folder.write(.book(book(next: next)))
        for id in ["b1", "n1", "n2", "n3", "n4"] { try folder.writeCover(Data([1]), for: id) }
        #expect(["b1", "n1", "n2", "n3", "n4"].filter { folder.cover(for: $0) != nil } == ["b1", "n1", "n2", "n3"])
        // The first of them plays: its cover is there at once, and the two that left are gone.
        try folder.write(.book(book("n1", next: [next[1]])))
        #expect(["b1", "n1", "n2", "n3"].filter { folder.cover(for: $0) != nil } == ["n1", "n2"])
    }

    @Test func signingOutLeavesNothingOfTheBook() throws {
        try folder.write(.book(book()))
        try folder.writeCover(Data([1]), for: "b1")
        try folder.write(.signedOut)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.root.path(percentEncoded: false)) == ["widget.json"])
        let text = try String(contentsOf: folder.file, encoding: .utf8)
        #expect(!text.contains("Long Road") && !text.contains("b1"))
    }

    /// An id comes from the server, so it never says where a file goes.
    @Test func anIdNeverLeavesTheFolder() throws {
        let id = "../../outside"
        try folder.write(.book(book(id)))
        try folder.writeCover(Data([1]), for: id)
        #expect(folder.cover(for: id) == Data([1]))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.root.path(percentEncoded: false))
        #expect(files.count == 2)
    }

    /// The fields that may leave the app, and no other: a new one has to be added here on purpose.
    @Test func theFileHoldsTheseFieldsOnly() throws {
        try folder.write(.book(book(failure: "No connection", next: [WidgetNext(id: "n1", title: "Next", author: "A")])))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.file)) as? [String: [String: [String: Any]]])
        let fields = try #require(object["book"]?["_0"])
        #expect(Set(fields.keys) == ["id", "title", "author", "place", "duration", "speed", "isPlaying", "written", "failure", "next"])
        let next = try #require(fields["next"] as? [[String: Any]])
        #expect(next.map { Set($0.keys) } == [["id", "title", "author"]])
    }
}

struct WidgetTimelineTests {
    @Test func aPausedBookStaysAsItIs() {
        #expect(WidgetContent.book(book()).entries(from: minutes(90)) == [.init(date: minutes(90), content: .book(book()))])
        #expect(WidgetContent.signedOut.entries(from: noon) == [.init(date: noon, content: .signedOut)])
    }

    @Test func aPlayingBookStepsEveryFiveMinutesForAnHour() throws {
        let entries = WidgetContent.book(book(speed: 1.5, isPlaying: true)).entries(from: noon)
        #expect(entries.map(\.date) == stride(from: 0.0, through: 60, by: 5).map(minutes))
        let second = try #require(entries[1].content.book)
        #expect(second.isPlaying && second.place == 3600 + 300 * 1.5)
        let next = [WidgetNext(id: "n1", title: "N", author: "")]
        #expect(WidgetContent.book(book(isPlaying: true, next: next)).entries(from: noon).allSatisfy { $0.content.book?.next == next })
        // Five minutes of listening are five minutes less to go, whatever the speed.
        #expect(abs(book(speed: 1.5).remaining - second.remaining - 300) < 0.001)
    }

    /// Nobody renewed it for an hour, so Unfold is gone: the button says Play, at the last place known.
    @Test func theLastEntryOffersPlay() throws {
        let entries = WidgetContent.book(book(isPlaying: true)).entries(from: minutes(12))
        #expect(entries.first?.date == minutes(12) && entries.first?.content.book?.place == 3600 + 720)
        #expect(entries.dropLast().allSatisfy { $0.content.book?.isPlaying == true })
        let last = try #require(entries.last)
        #expect(last.date == minutes(60) && last.content.book?.isPlaying == false && last.content.book?.place == 3600)
        // Asking again later does not start another hour.
        let later = WidgetContent.book(book(isPlaying: true)).entries(from: minutes(200))
        #expect(later.count == 1 && later[0].content.book?.isPlaying == false)
    }

    @Test func thePlaceNeverPassesTheEnd() {
        let entries = WidgetContent.book(book(place: 35_900, isPlaying: true)).entries(from: noon)
        #expect(entries.allSatisfy { ($0.content.book?.remaining ?? -1) >= 0 })
        #expect(entries[1].content.book?.remaining == 0)
    }

    /// Every number the file can hold gives a short list of entries and text that can be drawn.
    @Test(arguments: [0, -1, 1e-300, 1e300, 1.5]) func noNumberStopsAWidget(number: Double) {
        for odd in [WidgetBook(id: "", title: "", author: "", place: number, duration: 1e300, speed: number, isPlaying: true, written: noon),
                    WidgetBook(id: "", title: "", author: "", place: 1e300, duration: number, speed: 1, isPlaying: true,
                               written: Date(timeIntervalSince1970: number.isFinite ? min(number, 1e11) : 0))] {
            for now in [noon, minutes(-1e7), minutes(1e7)] {
                let entries = WidgetContent.book(odd).entries(from: now)
                #expect((1...14).contains(entries.count))
                for shown in entries.compactMap(\.content.book) {
                    #expect(!shown.left.isEmpty && !shown.hoursLeft.isEmpty && (0...1).contains(shown.heard))
                }
            }
        }
    }

    @Test func aClockSetBackMovesNothingBack() {
        #expect(WidgetContent.book(book(isPlaying: true)).entries(from: minutes(-30)).first?.content.book?.place == 3600)
    }

    @Test func aFailureIsSaidForFiveMinutes() {
        let entries = WidgetContent.book(book(failure: "No connection")).entries(from: minutes(1))
        #expect(entries.map(\.date) == [minutes(1), minutes(5)])
        #expect(entries.map(\.content.book?.failure) == ["No connection", nil])
        #expect(WidgetContent.book(book(failure: "No connection")).entries(from: minutes(6)).map(\.content.book?.failure) == [nil])
    }
}

struct WidgetBookTests {
    @Test func timeLeftIsAtTheBooksSpeed() {
        #expect(book(speed: 1.5).left == hard("6 h left"))
        #expect(book().left == hard("9 h left"))
        let unknown = WidgetBook(id: "b1", title: "Made Up", author: "", place: 60, duration: 0, speed: 1, isPlaying: false, written: minutes(0))
        #expect(unknown.left == "In Progress")
        // One not begun has its length, at any speed.
        #expect(book(place: 0, speed: 1.5).left == hard("10 h") && book(place: 0, speed: 1.5).hoursLeft == "10 h")
        #expect(!book(place: 0).isBegun && book().isBegun)
        #expect(book().hoursLeft == "9 h")
        #expect(book(place: 34_200).hoursLeft == hard("30 min"))
        #expect(book(place: 32_460).hoursLeft == hard("59 min"))
        #expect(book(place: 32_401).hoursLeft == "1 h")
    }

    /// A widget may still read the file an older or newer Unfold wrote.
    @Test func aFieldAddedLaterDoesNotStopTheFile() throws {
        let data = Data(#"{"book":{"_0":{"id":"b1","title":"Tidewater","author":"","place":1,"duration":2,"speed":1,"isPlaying":false,"written":0,"later":[1]}}}"#.utf8)
        #expect(try JSONDecoder().decode(WidgetContent.self, from: data).book?.title == "Tidewater")
    }

    /// The file of an Unfold from before the large widget.
    @Test func aFileWithNoNextBooksIsStillRead() throws {
        let data = Data(#"{"book":{"_0":{"id":"b1","title":"Tidewater","author":"","place":1,"duration":2,"speed":1,"isPlaying":true,"written":0}}}"#.utf8)
        let book = try #require(try JSONDecoder().decode(WidgetContent.self, from: data).book)
        #expect(book.id == "b1" && book.next == nil)
    }

    @Test func aFailureIsCutToItsFirstSentence() {
        #expect(WidgetBook.short("No connection. Downloaded books play without one.") == "No connection")
        #expect(WidgetBook.short("Couldn't play this book.") == "Couldn't play this book")
        #expect(WidgetBook.short("The audio file ends early: part of this book is missing. Your place is kept.") == "The audio file ends early")
    }

    @Test func writtenAgainOnlyForNews() {
        func again(_ new: WidgetBook, minutes count: Double) -> Bool {
            var new = new
            new.written = minutes(count)
            return WidgetContent.book(new).isNews(after: .book(book(isPlaying: true)))
        }
        #expect(!again(book(place: 3900, isPlaying: true), minutes: 5))
        #expect(again(book(place: 4500, isPlaying: true), minutes: 5))
        #expect(again(book(place: 3900, isPlaying: false), minutes: 5))
        #expect(again(book(place: 3900, speed: 2, isPlaying: true), minutes: 5))
        #expect(again(book("b2", place: 3900, isPlaying: true), minutes: 5))
        #expect(again(book(place: 5400, isPlaying: true), minutes: 30))
        // Another order of what is next, whether the book plays or not.
        #expect(again(book(place: 3900, isPlaying: true, next: [WidgetNext(id: "n1", title: "N", author: "")]), minutes: 5))
        #expect(!WidgetContent.signedOut.isNews(after: .signedOut) && WidgetContent.signedOut.isNews(after: nil))
        #expect(!WidgetContent.book(book()).isNews(after: .book(book())))
    }
}

struct CoverTintTests {
    @Test func aBrightColourIsDarkenedForWhiteText() {
        let tint = CoverTint(red: 0.9, green: 0.1, blue: 0.1)
        #expect(tint.hue == 0 && tint.saturation == 0.6 && tint.brightness == 0.32)
        #expect(CoverTint(cover: Data()) == nil)
        #expect(CoverTint(cover: Data("no picture".utf8)) == nil)
    }

    /// Half red, half blue: the average is both.
    @Test func theColourIsTheAverageOfTheWholeCover() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.8, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        context.setFillColor(red: 0, green: 0, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 600, width: 800, height: 600))
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(file))
        let tint = try #require(CoverTint(cover: data as Data)), expected = CoverTint(red: 0.4, green: 0, blue: 0.2)
        #expect(abs(tint.hue - expected.hue) < 0.02 && abs(tint.brightness - expected.brightness) < 0.02)
        #expect(CoverTint.picture(data as Data, pixels: 480)?.height == 480)
    }
}
