import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// MCP のテスト用の部品

final class FakeNetworkMonitor: NetworkApprovalSubmitting {
    private(set) var requests: [NetworkRequest] = []
    private(set) var cancelled: [String] = []
    // nil を返すと、答えが来ない（時間切れの確認用）
    var responder: ((NetworkRequest) -> AwsResponse?)? = { _ in AwsResponse(allowed: true, message: "許可しました（テスト）") }
    func submit(_ request: NetworkRequest, completion: @escaping (AwsResponse) -> Void) {
        requests.append(request)
        if let response = responder?(request) { completion(response) }
    }
    func cancel(id: String) { cancelled.append(id) }
}

final class FakeAwsMonitor: AwsApprovalSubmitting {
    private(set) var requests: [AwsRequest] = []
    private(set) var cancelled: [String] = []
    var responder: ((AwsRequest) -> AwsResponse?)? = { _ in AwsResponse(allowed: true, message: "付与しました（テスト）") }
    func submit(_ request: AwsRequest, completion: @escaping (AwsResponse) -> Void) {
        requests.append(request)
        if let response = responder?(request) { completion(response) }
    }
    func cancel(id: String) { cancelled.append(id) }
}

struct ToolReply {
    let text: String
    let isError: Bool
}

class McpTestCase: SbxTestCase {
    // メインスレッド以外で、McpHandler を呼ぶ（本番と同じ。承認の待ちで、スレッドが止まるため）。
    // 待っている間、メインスレッドは、承認の処理（DispatchQueue.main）を進める
    func call(_ message: [String: Any], sandbox: String = "sb1", timeout: TimeInterval = 10) -> [String: Any]? {
        let lock = NSLock()
        var result: [String: Any]?
        var done = false
        DispatchQueue.global().async {
            let reply = McpHandler.respond(to: message, sandbox: sandbox)
            lock.lock(); result = reply; done = true; lock.unlock()
        }
        waitUntil(timeout: timeout) { lock.lock(); defer { lock.unlock() }; return done }
        lock.lock(); defer { lock.unlock() }
        return result
    }

    func rpc(_ method: String, id: Any? = 1, params: [String: Any]? = nil, sandbox: String = "sb1") -> [String: Any]? {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id = id { message["id"] = id }
        if let params = params { message["params"] = params }
        return call(message, sandbox: sandbox)
    }

    func tool(_ name: String, _ arguments: [String: Any] = [:], sandbox: String = "sb1") -> ToolReply? {
        guard
            let reply = rpc("tools/call", params: ["name": name, "arguments": arguments], sandbox: sandbox),
            let result = reply["result"] as? [String: Any],
            let content = result["content"] as? [[String: Any]],
            let text = content.first?["text"] as? String
        else { return nil }
        return ToolReply(text: text, isError: result["isError"] as? Bool ?? false)
    }
}

// 要件 R-WIN-*: 通信の承認ウィンドウの本文（画面の見切れを、起こさない）
final class NetworkApprovalTextTests: SbxBase {
    @Test func testAllTargetsAndWarningsAreIncludedEvenAtTheMaximum() {        // R-WIN-1（指摘 2）
        let targets = (1...10).map { NetworkTarget(host: "**.site\($0).example.com:443", method: "GET", path: "/p\($0)/**") }
        let text = NetworkApprovalText.message(for: NetworkRequest(id: "r", sandbox: "box", targets: targets))
        for number in 1...10 {
            XCTAssertTrue(text.contains("site\(number).example.com"), "宛先 \(number) が、本文に無い")
        }
        XCTAssertEqual(text.components(separatedBy: "⚠").count - 1, 10)   // 警告も、10 件
    }

    @Test func testCountAndSandboxAreShown() {                                 // R-WIN-2
        let request = NetworkRequest(id: "r", sandbox: "my-box", targets: [
            NetworkTarget(host: "a.com:443", method: nil, path: nil), NetworkTarget(host: "b.com:443", method: nil, path: nil),
        ])
        let text = NetworkApprovalText.message(for: request)
        XCTAssertTrue(text.contains("my-box"))
        XCTAssertTrue(text.contains("2 件"))
    }

    @Test func testPlainHostsHaveNoWarning() {                                 // R-WIN-3
        let text = NetworkApprovalText.message(for: NetworkRequest(id: "r", sandbox: "b", targets: [NetworkTarget(host: "a.com:443", method: nil, path: nil)]))
        XCTAssertFalse(text.contains("⚠"))
    }
}

// 要件 R-MCP-*: MCP のプロトコル（initialize、ping、tools/list、tools/call）
final class McpProtocolTests: McpTestCase {
    @Test func testInitializeEchoesProtocolVersionAndAdvertisesTools() {      // R-MCP-1
        let reply = rpc("initialize", params: ["protocolVersion": "2025-06-18"])
        let result = reply?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2025-06-18")
        let caps = result?["capabilities"] as? [String: Any]
        XCTAssertNotNil(caps?["tools"])
        XCTAssertEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "sbx-status")
        XCTAssertEqual(reply?["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(reply?["id"] as? Int, 1)
    }

    @Test func testInitializeUsesDefaultVersionWhenMissing() {                // R-MCP-2
        let result = rpc("initialize")?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2024-11-05")
    }

    @Test func testInstructionsMentionSandboxAndAllSections() {               // R-MCP-3
        let result = rpc("initialize", sandbox: "my-box")?["result"] as? [String: Any]
        let text = result?["instructions"] as? String ?? ""
        XCTAssertTrue(text.contains("my-box"))
        for section in ["【外への通信】", "【AWS を使うとき】", "【ツールがエラーを返したとき】"] {
            XCTAssertTrue(text.contains(section), "節がない: \(section)")
        }
        for name in [McpHandler.pendingTool, McpHandler.networkTool, McpHandler.policyTool, McpHandler.awsTool] {
            XCTAssertTrue(text.contains(name), "ツール名が説明にない: \(name)")
        }
    }

    @Test func testInstructionsFitWithinClaudeCodeLimit() {                   // R-MCP-4（4,096 文字を超えると、切られる）
        let text = (rpc("initialize")?["result"] as? [String: Any])?["instructions"] as? String ?? ""
        XCTAssertLessThanOrEqual(text.count, 4096)
    }

    @Test func testPingReturnsEmptyResult() {                                 // R-MCP-5
        let reply = rpc("ping", id: "abc")
        XCTAssertEqual(reply?["id"] as? String, "abc")
        XCTAssertNotNil(reply?["result"])
        XCTAssertNil(reply?["error"])
    }

    @Test func testToolsListHasExactlyFourTools() {                           // R-MCP-6
        writeConfig(SbxTestCase.sampleConfig)
        let tools = ((rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), [
            "sbxmenu_policy_status", "sbxmenu_list_pending_network",
            "sbxmenu_request_aws_credentials", "sbxmenu_request_network_access",
        ])
        XCTAssertEqual(tools.count, 4)
    }

    @Test func testNoToolTakesASandboxArgument() {                            // R-MCP-7（別のサンドボックスを指定できない）
        writeConfig(SbxTestCase.sampleConfig)
        let tools = ((rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        for tool in tools {
            let schema = tool["inputSchema"] as? [String: Any]
            let properties = (schema?["properties"] as? [String: Any]) ?? [:]
            XCTAssertFalse(properties.keys.contains(where: { $0.lowercased().contains("sandbox") }), "\(tool["name"] ?? "")")
        }
    }

    @Test func testAwsToolSchema() {                                          // R-MCP-8
        writeConfig(SbxTestCase.sampleConfig)
        let tools = ((rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        let aws = tools.first { $0["name"] as? String == McpHandler.awsTool }
        let schema = aws?["inputSchema"] as? [String: Any]
        XCTAssertEqual(Set((schema?["required"] as? [String]) ?? []), ["profile", "role"])
        let props = schema?["properties"] as? [String: Any]
        XCTAssertEqual((props?["role"] as? [String: Any])?["enum"] as? [String], ["readonly", "write"])
        XCTAssertEqual((props?["profile"] as? [String: Any])?["pattern"] as? String, "^[A-Za-z0-9_-]{1,32}$")
        XCTAssertEqual((props?["minutes"] as? [String: Any])?["minimum"] as? Int, 1)
    }

    @Test func testNetworkToolSchema() {                                      // R-MCP-9
        writeConfig(SbxTestCase.sampleConfig)
        let tools = ((rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        let net = tools.first { $0["name"] as? String == McpHandler.networkTool }
        let targets = ((net?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["targets"] as? [String: Any]
        XCTAssertEqual(targets?["minItems"] as? Int, 1)
        XCTAssertEqual(targets?["maxItems"] as? Int, 10)
    }

    // 指摘（軽微）: 設定を読めないとき、role の enum が空（[]）になると、どのロールも、選べなくなる
    @Test func testAwsToolDoesNotAdvertiseEmptyRoleEnumWhenConfigIsMissing() {   // R-MCP-10
        let tools = ((rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        let aws = tools.first { $0["name"] as? String == McpHandler.awsTool }
        let props = (aws?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        let roleEnum = (props?["role"] as? [String: Any])?["enum"] as? [String]
        XCTAssertTrue(roleEnum == nil || !(roleEnum!.isEmpty), "role の enum が、空")
    }

    @Test func testUnknownToolIsAnError() {                                   // R-MCP-11
        let reply = rpc("tools/call", params: ["name": "nope", "arguments": [String: Any]()])
        XCTAssertEqual((reply?["error"] as? [String: Any])?["code"] as? Int, -32602)
    }

    @Test func testUnknownMethodWithIdIsAnError() {                           // R-MCP-12
        let reply = rpc("resources/list")
        XCTAssertEqual((reply?["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    @Test func testNotificationsGetNoReply() {                                // R-MCP-13
        XCTAssertNil(rpc("notifications/initialized", id: nil))
        XCTAssertNil(rpc("something/else", id: nil))
    }

    @Test func testMessageWithoutMethodIsIgnored() {                          // R-MCP-14
        XCTAssertNil(call(["jsonrpc": "2.0", "id": 5, "result": [String: Any]()]))
    }

    @Test func testReplyIdIsTheRequestId() {                                  // R-MCP-15
        XCTAssertEqual(rpc("ping", id: 42)?["id"] as? Int, 42)
        XCTAssertEqual(rpc("ping", id: "x-1")?["id"] as? String, "x-1")
    }
}
}
