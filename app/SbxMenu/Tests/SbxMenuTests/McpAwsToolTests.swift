import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-AWS-*: ツール sbxmenu_request_aws_credentials
final class McpAwsToolTests: McpTestCase {
    var monitor: FakeAwsMonitor!

    override init() {
        super.init()
        writeConfig(SbxTestCase.sampleConfig)
        monitor = FakeAwsMonitor()
        ApprovalBridge.awsMonitor = monitor
    }

    private func request(_ args: [String: Any], sandbox: String = "sb1") -> ToolReply? {
        tool(McpHandler.awsTool, args, sandbox: sandbox)
    }

    @Test func testProfileAndRoleAreRequired() {                              // R-AWS-1
        XCTAssertTrue(request(["role": "readonly"])?.isError ?? false)
        XCTAssertTrue(request(["profile": "dev"])?.isError ?? false)
        XCTAssertTrue(request(["profile": "", "role": "readonly"])?.isError ?? false)
        XCTAssertTrue(request(["profile": "dev", "role": ""])?.isError ?? false)
        XCTAssertEqual(monitor.requests.count, 0)                       // 承認の画面に、出ない
    }

    @Test func testProfileNameIsNeverDefaultedToDefault() {                   // R-AWS-2
        let reply = request(["role": "readonly"])
        XCTAssertTrue(reply?.isError ?? false)
        XCTAssertTrue(reply?.text.contains("省略は、できません") == true)
    }

    @Test func testProfileNameValidation() {                                  // R-AWS-3
        for name in ["dev", "dev-write", "a_b", "A1", "default", String(repeating: "a", count: 32)] {
            XCTAssertFalse(request(["profile": name, "role": "readonly"])?.isError ?? true, name)
        }
        for name in ["a b", "a/b", "a.b", "日本語", "a;b", "a\nb", String(repeating: "a", count: 33), "x\n"] {
            XCTAssertTrue(request(["profile": name, "role": "readonly"])?.isError ?? false, "受け付けられた: \(name.debugDescription)")
        }
    }

    @Test func testUnknownRoleIsRejectedWithTheListOfRoles() {                // R-AWS-4
        let reply = request(["profile": "dev", "role": "admin"])
        XCTAssertTrue(reply?.isError ?? false)
        XCTAssertTrue(reply?.text.contains("readonly") == true)
        XCTAssertEqual(monitor.requests.count, 0)
    }

    @Test func testRoleIsRejectedWhenConfigIsMissing() {                      // R-AWS-5
        try? FileManager.default.removeItem(at: Config.url)
        XCTAssertTrue(request(["profile": "dev", "role": "readonly"])?.isError ?? false)
    }

    @Test func testValidRequestReachesApprovalWithAllFields() {               // R-AWS-6
        _ = request(["profile": "dev", "role": "write", "minutes": 30], sandbox: "box")
        let sent = monitor.requests.last
        XCTAssertEqual(sent?.sandbox, "box")
        XCTAssertEqual(sent?.profile, "dev")
        XCTAssertEqual(sent?.role, "write")
        XCTAssertEqual(sent?.minutes, 30)
    }

    @Test func testMinutesIsOptional() {                                      // R-AWS-7
        _ = request(["profile": "dev", "role": "write"])
        XCTAssertNil(monitor.requests.last?.minutes)
    }

    @Test func testMinutesMustBeAPositiveInteger() {                          // R-AWS-8
        for value in [0, -1, -100] as [Any] {
            XCTAssertTrue(request(["profile": "dev", "role": "write", "minutes": value])?.isError ?? false, "\(value)")
        }
        for value in ["30", 1.5, true] as [Any] {
            XCTAssertTrue(request(["profile": "dev", "role": "write", "minutes": value])?.isError ?? false, "\(value)")
        }
        XCTAssertEqual(monitor.requests.count, 0)
    }

    // 指摘 1: 極端に大きい分数で、アプリが落ちない（承認の画面に、出す前に、断る）
    @Test func testAbsurdlyLargeMinutesAreRejectedBeforeApproval() {           // R-AWS-9
        for value in [Int.max, Int.max / 2, 10_000_000_000] {
            let reply = request(["profile": "dev", "role": "write", "minutes": value])
            XCTAssertTrue(reply?.isError ?? false, "\(value)")
        }
        XCTAssertEqual(monitor.requests.count, 0)
    }

    @Test func testReasonableLargeMinutesAreAccepted() {                       // R-AWS-10
        XCTAssertFalse(request(["profile": "dev", "role": "write", "minutes": 1440])?.isError ?? true)
        XCTAssertFalse(request(["profile": "dev", "role": "write", "minutes": 10080])?.isError ?? true)
    }

    @Test func testAnswersAreReturnedAsIs() {                                 // R-AWS-11
        monitor.responder = { _ in AwsResponse(allowed: false, message: "ユーザーが、拒否しました") }
        let denied = request(["profile": "dev", "role": "write"])
        XCTAssertEqual(denied?.text, "ユーザーが、拒否しました")
        XCTAssertTrue(denied?.isError ?? false)
        monitor.responder = { _ in AwsResponse(allowed: true, message: "付与しました") }
        XCTAssertFalse(request(["profile": "dev", "role": "write"])?.isError ?? true)
    }

    @Test func testTimeoutSaysItIsNotADenial() {                              // R-AWS-12
        writeConfig(#"{ "roles": [ { "name": "readonly", "arn": "arn:aws:iam::123456789012:role/r" } ], "approvalTimeoutSeconds": 1 }"#)
        monitor.responder = { _ in nil }
        let reply = request(["profile": "dev", "role": "readonly"])
        XCTAssertTrue(reply?.text.contains("拒否されたのではありません") == true)
        XCTAssertTrue(waitUntil { self.monitor.cancelled.count == 1 })
    }

    @Test func testKeyValuesNeverAppearInReplies() {                          // R-AWS-13
        monitor.responder = { _ in AwsResponse(allowed: true, message: "付与しました") }
        let reply = request(["profile": "dev", "role": "write"])
        XCTAssertFalse(reply?.text.contains("SecretAccessKey") == true)
        XCTAssertFalse(reply?.text.contains("SessionToken") == true)
    }
}
}
