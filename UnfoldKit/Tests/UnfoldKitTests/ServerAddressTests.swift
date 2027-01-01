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

struct SignInLinkTests {
    @Test(arguments: [("books.example.com", "books.example.com"), ("books.example.com:13378", "books.example.com:13378"),
                      ("books.example.com:13378/abs", "books.example.com:13378/abs"), ("books.example.com/abs/", "books.example.com/abs"),
                      ("https://books.example.com", "books.example.com"), ("https%3A%2F%2Fbooks.example.com%2Fabs", "books.example.com/abs"),
                      ("192.0.2.1:13378", "192.0.2.1:13378")])
    func fillsInAPlainAddress(server: String, field: String) throws {
        #expect(SignInLink.address(in: try #require(URL(string: "audiolibrary://signin?server=\(server)"))) == field)
    }

    @Test(arguments: ["", "%20", "http://books.example.com", "ftp://books.example.com", "javascript:alert(1)", "file:///etc", "//books.example.com",
                      "demo@books.example.com", "demo:pw@books.example.com", "https://demo:pw@books.example.com", "demo%40books.example.com",
                      "demo%2540books.example.com", "books.example.com%3Fa=b", "books.example.com%23a", "books.example.com%5Ca", "books.example.com/../a",
                      "books.example.com%0Aa", "books%20example.com", "books.example.com:", "books.example.com:0", "books.example.com:99999",
                      "books.example.com:a", "b%D0%BEoks.example.com", "books.example.com%00", "/abs", String(repeating: "a", count: 201)])
    func refusesAnythingElse(server: String) throws {
        #expect(SignInLink.address(in: try #require(URL(string: "audiolibrary://signin?server=\(server)"))) == nil)
    }

    @Test(arguments: ["audiolibrary://signin", "audiolibrary://signin?server", "audiolibrary://signin?host=books.example.com",
                      "audiolibrary://signin?server=books.example.com&username=demo", "audiolibrary://signin?server=a.example.com&server=b.example.com",
                      "audiolibrary://signin/a?server=books.example.com", "audiolibrary://demo:pw@signin?server=books.example.com",
                      "audiolibrary://signin:1?server=books.example.com", "audiolibrary://signin?server=books.example.com#a",
                      "audiolibrary://book?server=books.example.com", "audiolibrary:signin?server=books.example.com",
                      "unfold://signin?server=books.example.com", "https://signin?server=books.example.com"])
    func refusesAnotherLink(link: String) throws {
        #expect(SignInLink.address(in: try #require(URL(string: link))) == nil)
    }
}
