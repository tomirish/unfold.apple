#if DEBUG
import Foundation
import UnfoldKit

/// Sample books for SwiftUI previews and screenshots: made up, served with no network.
struct PreviewTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let path = request.url?.path() ?? ""
        let json: String
        if path.hasSuffix("/status") {
            json = #"{"app":"audiobookshelf","serverVersion":"2.39.0","isInit":true,"authMethods":["local"]}"#
        } else if path.hasSuffix("/api/libraries") {
            json = #"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#
        } else if path.hasSuffix("/api/me/items-in-progress") {
            json = #"{"libraryItems":[\#(PreviewData.items[0]),\#(PreviewData.items[1])]}"#
        } else if path.hasSuffix("/api/me") {
            json = #"{"mediaProgress":[{"libraryItemId":"b1","currentTime":30420,"duration":66120,"isFinished":false},{"libraryItemId":"b2","currentTime":38890,"duration":53280,"isFinished":false},{"libraryItemId":"b3","currentTime":25920,"duration":25920,"isFinished":true}]}"#
        } else if path.hasSuffix("/items") {
            json = #"{"results":[\#(PreviewData.items.joined(separator: ","))],"total":\#(PreviewData.items.count)}"#
        } else if path.hasPrefix("/api/items/"), !path.hasSuffix("/cover"), let id = path.split(separator: "/").last,
                  let item = PreviewData.items.first(where: { $0.contains(#""id":"\#(id)""#) }) {
            json = item
        } else {
            return HTTPResponse(status: 404, body: Data())
        }
        return HTTPResponse(status: 200, body: Data(json.utf8))
    }
}

enum PreviewData {
    static let credentials = Credentials(server: try! ServerAddress(parsing: "books.example.com"), userID: "preview",
                                         username: "demo", isAdmin: false, accessToken: "preview", refreshToken: "preview")

    static let items: [String] = [
        item("b1", "The Long Road North", "A. R. Hale", "Marcus Webb", 66120,
             "A railway engineer walks the last stretch of an abandoned northern line to bring her brother home before the first snow closes the pass."),
        item("b2", "The Glass Orchard", "Lena Sorensen", "Clare Doyle", 53280,
             "An orchard that only fruits in a frost, and the family that has tended it for six generations."),
        item("b3", "Field Notes", "June Okafor", "Bea Hart", 25920,
             "A year of walking the same five miles of river, written down one season at a time."),
        item("b4", "Quiet Engines", "Devin Park", "Jon Ruiz", 34800,
             "How small, overlooked machines kept a city running through its hardest winter."),
        item("b5", "Salt and Iron", "Mara Quinn", "Ada Lin", 39900,
             "Two rival shipbuilding families share one harbor town and one very old secret."),
    ]

    private static func item(_ id: String, _ title: String, _ author: String, _ narrator: String,
                             _ duration: Int, _ about: String) -> String {
        #"{"id":"\#(id)","media":{"metadata":{"title":"\#(title)","authorName":"\#(author)","narratorName":"\#(narrator)","description":"\#(about)"},"duration":\#(duration)}}"#
    }

    @MainActor static func client() -> ABSClient {
        let transport = PreviewTransport()
        return ABSClient(server: credentials.server,
                         keeper: TokenKeeper(store: InMemorySecretStore(credentials), transport: transport),
                         transport: transport)
    }

    @MainActor static func app() -> AppModel {
        AppModel(store: InMemorySecretStore(credentials), transport: PreviewTransport())
    }
}
#endif
