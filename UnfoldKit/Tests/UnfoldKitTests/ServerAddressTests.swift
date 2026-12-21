import Foundation
import Testing
@testable import UnfoldKit

struct ServerAddressTests {
    @Test func addsHTTPSWhenNoScheme() throws {
        let address = try ServerAddress(parsing: "  books.example.com ")
        #expect(address.url.absoluteString == "https://books.example.com/")
    }

    @Test func keepsPortAndSubpath() throws {
        let address = try ServerAddress(parsing: "https://nas.local:13378/abs")
        #expect(address.url.absoluteString == "https://nas.local:13378/abs/")
        #expect(address.endpoint("api/libraries").absoluteString == "https://nas.local:13378/abs/api/libraries")
    }

    @Test func endpointAddsTheQuery() throws {
        let url = Sample.server.endpoint("api/items/x", query: [URLQueryItem(name: "expanded", value: "1")])
        #expect(url.absoluteString == "https://books.example.com/api/items/x?expanded=1")
    }

    @Test(arguments: ["http://books.example.com", "http://8.8.8.8", "http://nas.local:13378", "http://192.168.1.20",
                      "http://localhost:13378", "HTTP://10.0.0.5", "ftp://books.example.com"])
    func refusesAnythingButHTTPS(text: String) {
        #expect(throws: AddressError.notHTTPS) { try ServerAddress(parsing: text) }
    }

    @Test func rejectsEmpty() {
        #expect(throws: AddressError.empty) { try ServerAddress(parsing: "   ") }
    }

    @Test func aSavedAddressRoundTripsAndPlainHTTPIsRefused() throws {
        let saved = try JSONEncoder().encode(Sample.server)
        #expect(try JSONDecoder().decode(ServerAddress.self, from: saved) == Sample.server)
        let old = Data(#"{"url":"http:\/\/nas.local:13378\/"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ServerAddress.self, from: old) }
    }
}
