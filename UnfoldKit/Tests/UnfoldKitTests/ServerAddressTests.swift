import Foundation
import Testing
@testable import UnfoldKit

struct ServerAddressTests {
    @Test func addsHTTPSWhenNoScheme() throws {
        let address = try ServerAddress(parsing: "  books.example.com ")
        #expect(address.url.absoluteString == "https://books.example.com/")
        #expect(address.isEncrypted)
    }

    @Test func keepsPortAndSubpath() throws {
        let address = try ServerAddress(parsing: "http://nas.local:13378/abs")
        #expect(address.url.absoluteString == "http://nas.local:13378/abs/")
        #expect(address.endpoint("api/libraries").absoluteString == "http://nas.local:13378/abs/api/libraries")
    }

    @Test func endpointAddsTheQuery() throws {
        let url = Sample.server.endpoint("api/items/x", query: [URLQueryItem(name: "expanded", value: "1")])
        #expect(url.absoluteString == "https://books.example.com/api/items/x?expanded=1")
    }

    @Test func refusesPlainHTTPOnAnInternetName() {
        #expect(throws: AddressError.plainHTTPOnInternet) { try ServerAddress(parsing: "http://books.example.com") }
        #expect(throws: AddressError.plainHTTPOnInternet) { try ServerAddress(parsing: "http://8.8.8.8") }
    }

    @Test(arguments: ["localhost", "nas.local", "nas", "10.0.0.5", "172.16.1.1", "172.31.0.1", "192.168.1.20",
                      "100.64.0.1", "127.0.0.1", "169.254.3.4", "[fe80::1]", "[fd12::5]", "[::1]"])
    func allowsPlainHTTPOnLocalNames(host: String) throws {
        let address = try ServerAddress(parsing: "http://\(host):13378")
        #expect(!address.isEncrypted)
    }

    @Test(arguments: ["172.32.0.1", "192.169.0.1", "100.128.0.1", "books.example.com"])
    func publicAddressesAreNotLocal(host: String) {
        #expect(!ServerAddress.isLocal(host))
    }

    @Test func rejectsOtherSchemes() {
        #expect(throws: AddressError.unsupportedScheme) { try ServerAddress(parsing: "ftp://books.example.com") }
    }

    @Test func rejectsEmpty() {
        #expect(throws: AddressError.empty) { try ServerAddress(parsing: "   ") }
    }
}
