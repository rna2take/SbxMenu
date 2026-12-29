import Foundation
import XCTest
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 要件 R-APR-*: sbx policy approval ls --json の読み取り
final class ApprovalTests: XCTestCase {
    func testEmptyOutputAndNullAndEmptyArrayAreZeroItems() throws {   // R-APR-1
        XCTAssertEqual(try Approval.parseList("").count, 0)
        XCTAssertEqual(try Approval.parseList("  \n").count, 0)
        XCTAssertEqual(try Approval.parseList("null").count, 0)
        XCTAssertEqual(try Approval.parseList("[]").count, 0)
    }

    func testParsesFields() throws {                             // R-APR-2
        let json = #"[{"id":"a1","sandbox_name":"sb1","title":"GET example.org:443/x","detail":"d1"}]"#
        let items = try Approval.parseList(json)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].id, "a1")
        XCTAssertEqual(items[0].sandboxName, "sb1")
        XCTAssertEqual(items[0].title, "GET example.org:443/x")
        XCTAssertEqual(items[0].detail, "d1")
    }

    func testMissingFieldsGetPlaceholders() throws {             // R-APR-3
        let items = try Approval.parseList(#"[{"id":"a1"}]"#)
        XCTAssertEqual(items[0].sandboxName, "(不明)")
        XCTAssertEqual(items[0].title, "(不明)")
        XCTAssertEqual(items[0].detail, "")
    }

    func testItemsWithoutIdAreSkipped() throws {                 // R-APR-4
        let items = try Approval.parseList(#"[{"title":"x"},{"id":"ok"}]"#)
        XCTAssertEqual(items.map { $0.id }, ["ok"])
    }

    func testInvalidJSONAndWrongShapeThrow() {                   // R-APR-5
        XCTAssertThrowsError(try Approval.parseList("{ broken"))
        XCTAssertThrowsError(try Approval.parseList(#"{"id":"a"}"#))
        XCTAssertThrowsError(try Approval.parseList("42"))
    }
}

// 要件 R-NT-*: 通信の対象（NetworkTarget）の表示と警告
final class NetworkTargetTests: XCTestCase {
    func testLabelAndScope() {                                   // R-NT-1
        let plain = NetworkTarget(host: "example.com:443", method: nil, path: nil)
        XCTAssertFalse(plain.hasHttpScope)
        XCTAssertEqual(plain.label, "example.com:443")
        let scoped = NetworkTarget(host: "example.com:443", method: "GET", path: "/a/**")
        XCTAssertTrue(scoped.hasHttpScope)
        XCTAssertEqual(scoped.label, "example.com:443  GET /a/**")
        XCTAssertEqual(NetworkTarget(host: "h:443", method: nil, path: "/p").label, "h:443  ANY /p")
        XCTAssertEqual(NetworkTarget(host: "h:443", method: "POST", path: nil).label, "h:443  POST /**")
    }

    func testWildcardWarnings() {                                // R-NT-2
        XCTAssertNil(NetworkTarget(host: "example.com:443", method: nil, path: nil).warning)
        let one = NetworkTarget(host: "*.example.com:443", method: nil, path: nil).warning
        XCTAssertTrue(one?.contains("1 階層") == true)
        let many = NetworkTarget(host: "**.example.com:443", method: nil, path: nil).warning
        XCTAssertTrue(many?.contains("何階層でも") == true)
    }
}
