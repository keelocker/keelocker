import Darwin
import Foundation
import XCTest
@testable import KeeLockerBrowserProtocol

final class BrowserProtocolTests: XCTestCase {
    func testEmptyFieldsDoNotOfferClipboardActions() {
        XCTAssertFalse(BrowserEntryField(id: "username", name: "Username", value: "").canCopy)
        XCTAssertTrue(BrowserEntryField(id: "password", name: "Password", value: " ", isSensitive: true).canCopy)
    }

    func testOriginsMatchExactSchemeHostAndPort() {
        XCTAssertEqual(BrowserOrigin.canonical("https://EXAMPLE.com:443/login?q=private"), "https://example.com")
        XCTAssertEqual(BrowserOrigin.canonical("https://example.com:8443/a"), "https://example.com:8443")
        XCTAssertNotEqual(BrowserOrigin.canonical("https://sub.example.com"), BrowserOrigin.canonical("https://example.com"))
        XCTAssertNotEqual(BrowserOrigin.canonical("https://example.com.evil.test"), BrowserOrigin.canonical("https://example.com"))
        XCTAssertNil(BrowserOrigin.canonical("https://user:password@example.com"))
        XCTAssertNil(BrowserOrigin.canonical("http://example.com"))
        XCTAssertNil(BrowserOrigin.canonical("file:///tmp/form.html"))
        XCTAssertNil(BrowserOrigin.canonical("javascript:alert(1)"))
        XCTAssertEqual(BrowserOrigin.canonical("http://localhost:8123/login"), "http://localhost:8123")
        XCTAssertEqual(BrowserOrigin.canonical("http://127.0.0.1:8123"), "http://127.0.0.1:8123")
    }

    func testRequestsRejectBadVersionAndMalformedToken() throws {
        var request = BrowserRequest(command: .find, token: String(repeating: "a", count: 64), origin: "https://example.com")
        XCTAssertTrue(request.isValid)
        request.version = 2
        XCTAssertFalse(request.isValid)
        request.version = 1
        request.token = String(repeating: "z", count: 64)
        XCTAssertFalse(request.isValid)
        request.token = "abc"
        XCTAssertFalse(request.isValid)
        let malformed = Data("{\"command\":\"dumpVault\"}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(BrowserRequest.self, from: malformed))
    }

    func testFramingRoundTripAndEOF() throws {
        var descriptors: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&descriptors), 0)
        defer { close(descriptors[0]) }
        let data = Data("{\"synthetic\":true}".utf8)
        try BrowserTransport.writeFrame(data, to: descriptors[1])
        close(descriptors[1])
        XCTAssertEqual(try BrowserTransport.readFrame(descriptors[0]), data)
        XCTAssertNil(try BrowserTransport.readFrame(descriptors[0]))
    }

    func testUsernameOnlyCommandDecodesWithoutChangingCredentialCommand() throws {
        let request = BrowserRequest(command: .credential, token: String(repeating: "a", count: 64),
                                     origin: "https://example.com", selection: UUID())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        object["command"] = "username"
        let decoded = try JSONDecoder().decode(BrowserRequest.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.command.rawValue, "username")
        XCTAssertEqual(decoded.selection, request.selection)
        XCTAssertTrue(decoded.isValid)
    }

    func testFramingRejectsOversizedAndTruncatedInput() throws {
        for size: UInt32 in [0, UInt32(BrowserTransport.maximumBytes + 1), 100] {
            var descriptors: [Int32] = [0, 0]
            XCTAssertEqual(pipe(&descriptors), 0)
            var header = size
            withUnsafeBytes(of: &header) { _ = Darwin.write(descriptors[1], $0.baseAddress!, 4) }
            close(descriptors[1])
            XCTAssertThrowsError(try BrowserTransport.readFrame(descriptors[0]))
            close(descriptors[0])
        }
        XCTAssertThrowsError(try BrowserTransport.writeFrame(Data(count: BrowserTransport.maximumBytes + 1), to: -1))
    }
}
