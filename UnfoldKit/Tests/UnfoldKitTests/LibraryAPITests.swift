import Foundation
import Testing
@testable import UnfoldKit

struct LibraryAPITests {
    private func client(_ net: FakeTransport) -> ABSClient {
        ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                  transport: net)
    }

    @Test func keepsOnlyBookLibraries() async throws {
        let body = Data(#"{"libraries":[{"id":"a","name":"Audiobooks","mediaType":"book"},{"id":"p","name":"Podcasts","mediaType":"podcast"}]}"#.utf8)
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: body) }
        #expect(try await client(net).libraries().map(\.id) == ["a"])
    }

    @Test func asksForTitleOrderMinifiedPages() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("items-page-0")) }
        let page = try await client(net).items(in: "lib", page: 0, limit: 1)
        let url = try #require(net.requests.first?.url)
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.path() == "/api/libraries/lib/items")
        #expect(query["sort"] == "media.metadata.title" && query["minified"] == "1")
        #expect(query["limit"] == "1" && query["page"] == "0")
        #expect(page.total == 2 && page.books.count == 1)
        #expect(net.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
    }

    @Test func loadsEveryPageUntilTotal() async throws {
        let net = FakeTransport { request in
            let page = request.url?.query()?.contains("page=1") == true ? "items-page-1" : "items-page-0"
            return HTTPResponse(status: 200, body: try Fixture.data(page))
        }
        let books = try await client(net).allBooks(in: "lib", pageSize: 1)
        #expect(books.map(\.title) == ["A Short Tone", "Three Parts"])
        #expect(books.map(\.author) == ["Ada Example", "Ben Example"])
        #expect(net.requests.count == 2)
    }

    @Test func decodesRecordedInProgressItems() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("items-in-progress")) }
        let books = try await client(net).itemsInProgress()
        #expect(books.map(\.title) == ["Three Parts"])
        #expect(books.first?.duration ?? 0 > 180)
    }

    @Test func readsProgressFromMe() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("me")) }
        let progress = try await client(net).progress()
        // Three Parts was played and synced; A Short Tone was played offline and sent as a local session.
        #expect(progress.count == 2)
        #expect(progress["0e2e3f90-fccd-4b3d-8d8c-d001f8da2473"]?.currentTime == 61.5)
    }

    @Test func decodesTheExpandedBook() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("item-expanded")) }
        let book = try await client(net).book("x")
        #expect(book.title == "Three Parts" && book.author == "Ben Example")
        #expect(abs(book.duration - 180.114286) < 0.001)
        #expect(book.progress?.currentTime == 61.5)
        let query = net.requests.first?.url?.query() ?? ""
        #expect(query.contains("expanded=1") && query.contains("include=progress"))
    }

    @Test func aServerErrorIsReported() async {
        let net = FakeTransport { _ in HTTPResponse(status: 500, body: Data()) }
        await #expect(throws: ABSError.server(500)) { try await client(net).libraries() }
    }
}
