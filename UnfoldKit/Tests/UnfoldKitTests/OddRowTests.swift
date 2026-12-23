import Foundation
import Testing
@testable import UnfoldKit

/// Audiobookshelf can send null for a progress row's book and length, on rows it migrated.
struct OddRowTests {
    private static let me = Data("""
    {"mediaProgress":[
      {"libraryItemId":"good","currentTime":3600,"duration":7200,"isFinished":false,"lastUpdate":1766400000000},
      {"libraryItemId":null,"currentTime":10,"duration":20,"isFinished":false,"lastUpdate":1766400000000},
      {"libraryItemId":"no-length","currentTime":40,"duration":null,"isFinished":false},
      {"libraryItemId":"broken","currentTime":"soon"}],
     "bookmarks":[
      {"libraryItemId":"good","time":61.5,"title":"Here","createdAt":1766400000000},
      {"libraryItemId":null,"time":5,"title":"Nowhere"}]}
    """.utf8)

    private func client(_ body: Data) -> ABSClient {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: body) }
        return ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                         transport: net)
    }

    @Test func oneOddProgressRowDoesNotHideTheOthers() async throws {
        let progress = try await client(Self.me).progress()
        #expect(Set(progress.keys) == ["good", "no-length"])
        #expect(progress["good"]?.currentTime == 3600)
        #expect(progress["good"]?.lastUpdate == 1_766_400_000_000)
        #expect(progress["no-length"]?.duration == nil)
    }

    @Test func oneOddRowDoesNotHideTheBookmarks() async throws {
        #expect(try await client(Self.me).bookmarks().map(\.title) == ["Here"])
    }

    @Test func aBookOpensWhateverItsProgressRowHolds() async throws {
        func item(_ progress: String) -> Data {
            Data(#"{"id":"b1","media":{"metadata":{"title":"Three Parts"}},"userMediaProgress":\#(progress)}"#.utf8)
        }
        let nulls = try await client(item(#"{"libraryItemId":null,"currentTime":9,"duration":null,"isFinished":false}"#)).book("b1")
        #expect(nulls.progress?.currentTime == 9)
        #expect(try await client(item(#"{"currentTime":"soon"}"#)).book("b1").progress == nil)
        #expect(try await client(item("null")).book("b1").progress == nil)
    }
}

struct PlainTextTests {
    @Test(arguments: [
        ("<p>A railway <b>engineer</b> walks home.</p>\n<p>Snow &amp; ice.</p>", "A railway engineer walks home.\n\nSnow & ice."),
        ("One<br>two<br />three", "One\ntwo\nthree"),
        ("<ul><li>First</li><li>Second</li></ul>", "• First\n• Second"),
        ("<div class=\"a\">It&#8217;s &#x201C;here&#x201D;&nbsp;now&hellip;</div>", "It\u{2019}s \u{201C}here\u{201D} now…"),
        ("Already plain.\n\nWhere a < b and c > d; R&D &unknown; stays.", "Already plain.\n\nWhere a < b and c > d; R&D &unknown; stays."),
        ("&lt;b&gt; is how bold is written", "<b> is how bold is written"),
        ("", ""),
    ])
    func descriptionsReadAsText(html: String, text: String) {
        #expect(PlainText.from(html: html) == text)
    }

    @Test func aBooksDescriptionIsText() throws {
        let raw = #"{"id":"b1","media":{"metadata":{"title":"Three Parts","description":"<p>One.</p><p>Two.</p>"}}}"#
        #expect(try JSONDecoder().decode(RawItem.self, from: Data(raw.utf8)).book.summary == "One.\n\nTwo.")
    }
}
