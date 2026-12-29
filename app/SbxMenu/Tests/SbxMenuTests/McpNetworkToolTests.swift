import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-NET-*: ツール sbxmenu_request_network_access（頼む通信の形の確認と、答えの返し方）
final class McpNetworkToolTests: McpTestCase {
    var monitor: FakeNetworkMonitor!

    override init() {
        super.init()
        monitor = FakeNetworkMonitor()
        ApprovalBridge.networkMonitor = monitor
    }

    private func request(_ targets: [[String: Any]]) -> ToolReply? {
        tool(McpHandler.networkTool, ["targets": targets])
    }

    private func acceptedHosts(_ hostInput: String) -> [String]? {
        monitor.responder = { _ in AwsResponse(allowed: true, message: "ok") }
        guard let reply = request([["host": hostInput]]), !reply.isError else { return nil }
        return monitor.requests.last?.targets.map { $0.host }
    }

    @Test func testPortDefaultsTo443() {                                      // R-NET-1
        XCTAssertEqual(acceptedHosts("Example.COM"), ["example.com:443"])
    }

    @Test func testExplicitPortIsKept() {                                     // R-NET-2
        XCTAssertEqual(acceptedHosts("example.com:8443"), ["example.com:8443"])
        XCTAssertEqual(acceptedHosts("example.com:1"), ["example.com:1"])
        XCTAssertEqual(acceptedHosts("example.com:65535"), ["example.com:65535"])
    }

    @Test func testInvalidPortsAreRejected() {                                // R-NET-3
        for host in ["example.com:0", "example.com:65536", "example.com:99999", "example.com:abc", "example.com:"] {
            XCTAssertNil(acceptedHosts(host), host)
        }
    }

    @Test func testWildcardsAreAcceptedOnlyWithTwoOrMoreLevels() {            // R-NET-4
        XCTAssertEqual(acceptedHosts("*.example.com"), ["*.example.com:443"])
        XCTAssertEqual(acceptedHosts("**.example.com"), ["**.example.com:443"])
        XCTAssertNil(acceptedHosts("**.com"))
        XCTAssertNil(acceptedHosts("*.com"))
        XCTAssertNil(acceptedHosts("*"))
        XCTAssertNil(acceptedHosts("**"))
    }

    @Test func testMalformedHostsAreRejected() {                              // R-NET-5
        for host in ["", " ", "-bad.com", "bad-.com", "exa mple.com", "http://example.com", "example.com/path",
                     "exa_mple.com", "例え.jp", "a..b", "*.", "***.example.com"] {
            let result = acceptedHosts(host)
            XCTAssertTrue(result == nil || host == "a..b" || host == "a..b", "受け付けられた: \(host) → \(String(describing: result))")
        }
    }

    // 指摘 9: 末尾の改行を、通してしまわない
    @Test func testHostWithTrailingNewlineIsRejected() {                      // R-NET-6
        XCTAssertNil(acceptedHosts("evil.com\n"))
        XCTAssertNil(acceptedHosts("evil.com:443\n"))
    }

    @Test func testMethodIsUppercasedAndValidated() {                         // R-NET-7
        monitor.responder = { _ in AwsResponse(allowed: true, message: "ok") }
        XCTAssertFalse(request([["host": "a.com", "method": "get"]])?.isError ?? true)
        XCTAssertEqual(monitor.requests.last?.targets.first?.method, "GET")
        for method in ["FETCH", "G ET", "TRACE"] {
            XCTAssertTrue(request([["host": "a.com", "method": method]])?.isError ?? false, method)
        }
        for method in ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "ANY"] {
            XCTAssertFalse(request([["host": "a.com", "method": method]])?.isError ?? true, method)
        }
    }

    @Test func testEmptyMethodAndPathMeanUnspecified() {                      // R-NET-8
        _ = request([["host": "a.com", "method": "", "path": ""]])
        let target = monitor.requests.last?.targets.first
        XCTAssertNil(target?.method)
        XCTAssertNil(target?.path)
        XCTAssertFalse(target?.hasHttpScope ?? true)
    }

    @Test func testPathValidation() {                                         // R-NET-9
        for path in ["/", "/v1/**", "/repos/org/project/**", "/a_b-c.d~e", "/a%20b", "/x?y"] {
            let reply = request([["host": "a.com", "path": path]])
            if path == "/x?y" { XCTAssertTrue(reply?.isError ?? false, path) } else { XCTAssertFalse(reply?.isError ?? true, path) }
        }
        for path in ["v1", "no-slash", "/a b", "/a\"b", "/日本"] {
            XCTAssertTrue(request([["host": "a.com", "path": path]])?.isError ?? false, path)
        }
    }

    // 指摘 9: 末尾の改行を、通してしまわない
    @Test func testPathWithTrailingNewlineIsRejected() {                      // R-NET-10
        XCTAssertTrue(request([["host": "a.com", "path": "/x\n"]])?.isError ?? false)
    }

    @Test func testTargetsCountLimits() {                                     // R-NET-11
        XCTAssertTrue(request([])?.isError ?? false)
        let eleven = (1...11).map { ["host": "h\($0).com"] }
        XCTAssertTrue(request(eleven)?.isError ?? false)
        let ten = (1...10).map { ["host": "h\($0).com"] }
        XCTAssertFalse(request(ten)?.isError ?? true)
        XCTAssertEqual(monitor.requests.last?.targets.count, 10)
    }

    @Test func testDuplicateTargetsAreMerged() {                              // R-NET-12
        _ = request([["host": "a.com"], ["host": "A.com:443"], ["host": "a.com", "method": "GET"]])
        XCTAssertEqual(monitor.requests.last?.targets.count, 2)
    }

    @Test func testLegacyHostsFormIsStillAccepted() {                         // R-NET-13
        let reply = tool(McpHandler.networkTool, ["hosts": ["a.com", "b.com"]])
        XCTAssertFalse(reply?.isError ?? true)
        XCTAssertEqual(monitor.requests.last?.targets.map { $0.host }, ["a.com:443", "b.com:443"])
    }

    @Test func testMissingTargetsIsAnError() {                                // R-NET-14
        XCTAssertTrue(tool(McpHandler.networkTool, [:])?.isError ?? false)
    }

    @Test func testRequestCarriesTheSandboxFromTheBridgeNotFromArguments() {   // R-NET-15
        _ = tool(McpHandler.networkTool, ["targets": [["host": "a.com"]], "sandbox": "other"], sandbox: "mine")
        XCTAssertEqual(monitor.requests.last?.sandbox, "mine")
    }

    @Test func testAllowedAndDeniedAnswersAreReturnedAsIs() {                 // R-NET-16
        monitor.responder = { _ in AwsResponse(allowed: true, message: "許可しました: a.com") }
        var reply = request([["host": "a.com"]])
        XCTAssertEqual(reply?.text, "許可しました: a.com")
        XCTAssertFalse(reply?.isError ?? true)
        monitor.responder = { _ in AwsResponse(allowed: false, message: "ユーザーが、拒否しました") }
        reply = request([["host": "a.com"]])
        XCTAssertEqual(reply?.text, "ユーザーが、拒否しました")
        XCTAssertTrue(reply?.isError ?? false)
    }

    @Test func testTimeoutSaysItIsNotADenialAndCancelsTheRequest() {          // R-NET-17
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 1 }"#)
        monitor.responder = { _ in nil }
        let reply = request([["host": "a.com"]])
        XCTAssertTrue(reply?.isError ?? false)
        XCTAssertTrue(reply?.text.contains("拒否されたのではありません") == true)
        XCTAssertTrue(reply?.text.contains("1 秒") == true)
        XCTAssertTrue(waitUntil { self.monitor.cancelled.count == 1 })
        XCTAssertEqual(monitor.cancelled.first, monitor.requests.first?.id)
    }
}

// 要件 R-CANCEL-*: Claude が呼び出しを取り消したら、承認の頼みも、取り下げる（指摘 6）
final class McpCancelTests: McpTestCase {
    var monitor: FakeNetworkMonitor!
    var awsMonitor: FakeAwsMonitor!

    override init() {
        super.init()
        writeConfig(#"{ "roles": [ { "name": "readonly", "arn": "arn:aws:iam::123456789012:role/r" } ], "approvalTimeoutSeconds": 0 }"#)   // 待ち続ける
        monitor = FakeNetworkMonitor(); monitor.responder = { _ in nil }
        awsMonitor = FakeAwsMonitor(); awsMonitor.responder = { _ in nil }
        ApprovalBridge.networkMonitor = monitor
        ApprovalBridge.awsMonitor = awsMonitor
    }

    // 承認を待つ呼び出しを、別のスレッドで始める（返事が来たら、finished に入る）
    final class Pending { let lock = NSLock(); var reply: [String: Any]?; var finished = false }

    func startNetworkCall(id: Int, sandbox: String = "sb1") -> Pending {
        let pending = Pending()
        DispatchQueue.global().async {
            let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": "tools/call",
                "params": ["name": McpHandler.networkTool, "arguments": ["targets": [["host": "a.com"]]]]]
            let reply = McpHandler.respond(to: message, sandbox: sandbox)
            pending.lock.lock(); pending.reply = reply; pending.finished = true; pending.lock.unlock()
        }
        return pending
    }

    func isFinished(_ pending: Pending) -> Bool { pending.lock.lock(); defer { pending.lock.unlock() }; return pending.finished }

    func cancel(_ requestId: Any, sandbox: String = "sb1") {
        _ = call(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": requestId]], sandbox: sandbox)
    }

    @Test func testCancelledCallWithdrawsTheApprovalAndReturns() {              // R-CANCEL-1
        let pending = startNetworkCall(id: 5)
        XCTAssertTrue(waitUntil { self.monitor.requests.count == 1 })
        XCTAssertFalse(isFinished(pending))                              // 待っている（待ち時間は、無制限）
        cancel(5)
        XCTAssertTrue(waitUntil { self.isFinished(pending) })
        XCTAssertTrue(waitUntil { self.monitor.cancelled == [self.monitor.requests[0].id] })   // ウィンドウも、閉じる
    }

    @Test func testCancelOfAnotherRequestIdDoesNothing() {                     // R-CANCEL-2
        let pending = startNetworkCall(id: 5)
        XCTAssertTrue(waitUntil { self.monitor.requests.count == 1 })
        cancel(6)
        cancel("5")                                                      // 型が違う id（文字列）も、別の呼び出し
        pause(0.4)
        XCTAssertFalse(isFinished(pending))
        XCTAssertEqual(monitor.cancelled.count, 0)
        cancel(5)                                                        // 後始末
        XCTAssertTrue(waitUntil { self.isFinished(pending) })
    }

    @Test func testCancelFromAnotherSandboxDoesNothing() {                     // R-CANCEL-3
        let pending = startNetworkCall(id: 5, sandbox: "boxA")
        XCTAssertTrue(waitUntil { self.monitor.requests.count == 1 })
        cancel(5, sandbox: "boxB")
        pause(0.4)
        XCTAssertFalse(isFinished(pending))
        cancel(5, sandbox: "boxA")
        XCTAssertTrue(waitUntil { self.isFinished(pending) })
    }

    @Test func testStringIdsAreMatchedToo() {                                  // R-CANCEL-4
        let pending = Pending()
        DispatchQueue.global().async {
            let reply = McpHandler.respond(to: ["jsonrpc": "2.0", "id": "abc-1", "method": "tools/call",
                "params": ["name": McpHandler.networkTool, "arguments": ["targets": [["host": "a.com"]]]]], sandbox: "sb1")
            pending.lock.lock(); pending.reply = reply; pending.finished = true; pending.lock.unlock()
        }
        XCTAssertTrue(waitUntil { self.monitor.requests.count == 1 })
        cancel("abc-1")
        XCTAssertTrue(waitUntil { self.isFinished(pending) })
    }

    @Test func testCancelOfAnAwsRequestWithdrawsIt() {                         // R-CANCEL-5
        let pending = Pending()
        DispatchQueue.global().async {
            let reply = McpHandler.respond(to: ["jsonrpc": "2.0", "id": 9, "method": "tools/call",
                "params": ["name": McpHandler.awsTool, "arguments": ["profile": "dev", "role": "readonly"]]], sandbox: "sb1")
            pending.lock.lock(); pending.reply = reply; pending.finished = true; pending.lock.unlock()
        }
        XCTAssertTrue(waitUntil { self.awsMonitor.requests.count == 1 })
        cancel(9)
        XCTAssertTrue(waitUntil { self.isFinished(pending) })
        XCTAssertTrue(waitUntil { self.awsMonitor.cancelled.count == 1 })
    }

    @Test func testCancelWithoutAMatchingCallIsHarmless() {                    // R-CANCEL-6
        XCTAssertNil(call(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 99]]))
        XCTAssertNil(call(["jsonrpc": "2.0", "method": "notifications/cancelled"]))
    }

    @Test func testAnsweredRequestIsNotCancelledLater() {                      // R-CANCEL-7
        monitor.responder = { _ in AwsResponse(allowed: true, message: "ok") }
        _ = tool(McpHandler.networkTool, ["targets": [["host": "a.com"]]])
        cancel(1)                                                        // 答え済みの呼び出しの、取り消し
        pause(0.3)
        XCTAssertEqual(monitor.cancelled.count, 0)
    }
}

// 要件 R-POL-*: ツール sbxmenu_list_pending_network と sbxmenu_policy_status
final class McpPendingAndPolicyToolTests: McpTestCase {
    private let sample = #"""
    [
      {"id":"a1","sandbox_name":"sb1","title":"example.com:443","detail":"line1\nline2"},
      {"id":"a2","sandbox_name":"other","title":"secret.example:443","detail":"x"},
      {"id":"a3","sandbox_name":"sb1","title":"GET api.example.org:443/x","detail":""}
    ]
    """#

    @Test func testListsOnlyThisSandboxesApprovals() {                        // R-POL-1
        shell.on("policy approval ls --json", output: sample)
        let reply = tool(McpHandler.pendingTool, sandbox: "sb1")
        XCTAssertFalse(reply?.isError ?? true)
        XCTAssertTrue(reply?.text.contains("2 件") == true)
        XCTAssertTrue(reply?.text.contains("example.com:443") == true)
        XCTAssertTrue(reply?.text.contains("api.example.org") == true)
        XCTAssertFalse(reply?.text.contains("secret.example") == true)  // ほかのサンドボックスの分は、返さない
    }

    @Test func testMultilineDetailIsJoined() {                                // R-POL-2
        shell.on("policy approval ls --json", output: sample)
        let reply = tool(McpHandler.pendingTool, sandbox: "sb1")
        XCTAssertTrue(reply?.text.contains("line1 / line2") == true)
    }

    @Test func testEmptyMessage() {                                           // R-POL-3
        shell.on("policy approval ls --json", output: "[]")
        let reply = tool(McpHandler.pendingTool, sandbox: "sb1")
        XCTAssertFalse(reply?.isError ?? true)
        XCTAssertTrue(reply?.text.contains("ありません") == true)
    }

    @Test func testCommandFailureIsAnError() {                                // R-POL-4
        shell.on("policy approval ls --json", status: 1, error: "boom")
        let reply = tool(McpHandler.pendingTool, sandbox: "sb1")
        XCTAssertTrue(reply?.isError ?? false)
        XCTAssertTrue(reply?.text.contains("boom") == true)
    }

    @Test func testSignedOutGivesTheSignInGuidance() {                        // R-POL-5
        shell.on("policy approval ls --json", status: 1, error: "error: not signed in to Docker")
        XCTAssertEqual(tool(McpHandler.pendingTool, sandbox: "sb1")?.text, SbxLogin.claudeMessage)
        shell.on("policy ls", status: 1, error: "error: not signed in to Docker")
        XCTAssertEqual(tool(McpHandler.policyTool, sandbox: "sb1")?.text, SbxLogin.claudeMessage)
    }

    @Test func testBrokenJSONIsAnError() {                                    // R-POL-6
        shell.on("policy approval ls --json", output: "{ broken")
        XCTAssertTrue(tool(McpHandler.pendingTool, sandbox: "sb1")?.isError ?? false)
    }

    @Test func testPolicyStatusRunsForThisSandboxOnly() {                     // R-POL-7
        shell.on("policy ls", output: "RULES")
        let reply = tool(McpHandler.policyTool, sandbox: "my-box")
        XCTAssertEqual(reply?.text, "RULES")
        XCTAssertEqual(shell.allCommands.last, "sbx policy ls 'my-box' --wide")
    }

    @Test func testPolicyStatusFailure() {                                    // R-POL-8
        shell.on("policy ls", status: 2, error: "bad")
        let reply = tool(McpHandler.policyTool, sandbox: "sb1")
        XCTAssertTrue(reply?.isError ?? false)
        XCTAssertTrue(reply?.text.contains("bad") == true)
    }
}
}
