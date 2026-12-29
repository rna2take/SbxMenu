import Foundation
import XCTest
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 出力（標準出力の代わり）を、集める
final class OutputCollector {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    var objects: [[String: Any]] { all.compactMap { LocalSocket.parse($0) } }
}

// 要件 R-SOCK-*: アプリ側のソケット（橋渡しとの通信口）
final class AppSocketTests: SbxTestCase {
    var server: AppSocketServer!

    override func setUp() {
        super.setUp()
        server = AppSocketServer()
        XCTAssertTrue(server.start())
    }

    override func tearDown() {
        server.stop()
        super.tearDown()
    }

    // 1 件を送って、返事の 1 行を、受け取る（メインスレッドは、待っている間も、進める）
    func exchange(_ text: String, timeout: TimeInterval = 10) -> String? {
        let lock = NSLock()
        var result: String??
        DispatchQueue.global().async {
            var reply: String?
            if let fd = LocalSocket.connectToApp() {
                if LocalSocket.writeLine(fd, text) { reply = LocalSocket.readLine(fd) }
                close(fd)
            }
            lock.lock(); result = .some(reply); lock.unlock()
        }
        waitUntil(timeout: timeout) { lock.lock(); defer { lock.unlock() }; return result != nil }
        lock.lock(); defer { lock.unlock() }
        return result ?? nil
    }

    func envelope(_ message: [String: Any], sandbox: String = "sb1") -> String {
        LocalSocket.jsonLine(["sandbox": sandbox, "message": message])!
    }

    func testPingRoundTrip() {                                           // R-SOCK-1
        let reply = exchange(envelope(["jsonrpc": "2.0", "id": 7, "method": "ping"]))
        let response = (reply.flatMap { LocalSocket.parse($0) })?["response"] as? [String: Any]
        XCTAssertEqual(response?["id"] as? Int, 7)
        XCTAssertNotNil(response?["result"])
    }

    func testNotificationsGetAnEmptyEnvelope() {                         // R-SOCK-2
        let reply = exchange(envelope(["jsonrpc": "2.0", "method": "notifications/initialized"]))
        let parsed = reply.flatMap { LocalSocket.parse($0) }
        XCTAssertNotNil(parsed)
        XCTAssertNil(parsed?["response"])
    }

    func testGarbageAndIncompleteEnvelopesGetNoAnswer() {                // R-SOCK-3
        XCTAssertNil(exchange("not json at all"))
        XCTAssertNil(exchange(#"{"message":{"method":"ping","id":1}}"#))            // sandbox が無い
        XCTAssertNil(exchange(#"{"sandbox":"sb1"}"#))                                // message が無い
    }

    func testTheSandboxComesFromTheEnvelopeAndIsolatesTheAnswer() {      // R-SOCK-4
        shell.on("policy approval ls --json", output: #"[{"id":"a","sandbox_name":"boxA","title":"A.com:443","detail":""},{"id":"b","sandbox_name":"boxB","title":"B.com:443","detail":""}]"#)
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                       "params": ["name": McpHandler.pendingTool, "arguments": [String: Any]()]]
        func text(_ sandbox: String) -> String {
            let reply = exchange(envelope(message, sandbox: sandbox))
            let response = (reply.flatMap { LocalSocket.parse($0) })?["response"] as? [String: Any]
            let content = ((response?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first
            return content?["text"] as? String ?? ""
        }
        let a = text("boxA"), b = text("boxB")
        XCTAssertTrue(a.contains("A.com") && !a.contains("B.com"), a)
        XCTAssertTrue(b.contains("B.com") && !b.contains("A.com"), b)
    }

    func testSandboxActiveIsReportedOnEveryCall() {                      // R-SOCK-5
        var seen: [String] = []
        ApprovalBridge.onSandboxActive = { seen.append($0) }
        _ = exchange(envelope(["jsonrpc": "2.0", "id": 1, "method": "ping"], sandbox: "boxX"))
        XCTAssertTrue(waitUntil { seen == ["boxX"] })
    }

    func testWatchReturnsStartTimeAndStaysOpenUntilTheAppStops() {       // R-SOCK-6
        let lock = NSLock()
        var first: String?
        var closedAfterStop = false
        DispatchQueue.global().async {
            guard let fd = LocalSocket.connectToApp() else { return }
            _ = LocalSocket.writeLine(fd, #"{"watch":true}"#)
            let line = LocalSocket.readLine(fd)
            lock.lock(); first = line; lock.unlock()
            _ = LocalSocket.readLine(fd)            // アプリが止まると、ここが、終わる
            lock.lock(); closedAfterStop = true; lock.unlock()
            close(fd)
        }
        XCTAssertTrue(waitUntil { lock.lock(); defer { lock.unlock() }; return first != nil })
        let started = (first.flatMap { LocalSocket.parse($0) })?["appStart"] as? Double
        XCTAssertEqual(started ?? 0, AppSocketServer.startedAt, accuracy: 0.001)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        lock.lock(); XCTAssertFalse(closedAfterStop, "アプリが動いている間は、つないだままのはず"); lock.unlock()
        server.stop()
        XCTAssertTrue(waitUntil { lock.lock(); defer { lock.unlock() }; return closedAfterStop })
    }

    func testStopMakesTheAppUnreachable() {                              // R-SOCK-7
        XCTAssertNotNil(LocalSocket.connectToApp().map { close($0); return 1 })
        server.stop()
        XCTAssertNil(LocalSocket.connectToApp())
    }

    func testSocketFileIsOwnerOnly() throws {                            // R-SOCK-8
        let mode = (try FileManager.default.attributesOfItem(atPath: LocalSocket.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
    }

    func testStaleSocketFileFromAPreviousRunIsReplaced() {               // R-SOCK-9
        server.stop()
        FileManager.default.createFile(atPath: LocalSocket.path, contents: Data("stale".utf8))
        let again = AppSocketServer()
        XCTAssertTrue(again.start())
        XCTAssertNotNil(LocalSocket.connectToApp().map { close($0); return 1 })
        again.stop()
    }

    func testLineHelpersRoundTrip() {                                    // R-SOCK-10
        let json = LocalSocket.jsonLine(["b": 1, "a": "x"])
        XCTAssertEqual(json, #"{"a":"x","b":1}"#)                        // キーの順は、固定
        XCTAssertEqual(LocalSocket.parse(json!)?["a"] as? String, "x")
        XCTAssertNil(LocalSocket.parse("{ broken"))
        XCTAssertNil(LocalSocket.parse("[1,2]"))
    }
}

final class AppSocketPathTests: SbxTestCase {
    func testTooLongPathIsRefusedInsteadOfCrashing() {                   // R-SOCK-11
        Config.directoryOverride = tempDir.appendingPathComponent(String(repeating: "x", count: 200))
        XCTAssertNil(LocalSocket.makeListener())
        XCTAssertNil(LocalSocket.connectToApp())
    }

    func testNoAppMeansNoConnection() {                                  // R-SOCK-12
        XCTAssertNil(LocalSocket.connectToApp())
    }
}

// 要件 R-BR-*: 橋渡し（MCP のメッセージを、アプリに渡す）
final class McpBridgeTests: SbxTestCase {
    var server: AppSocketServer?
    var bridge: McpBridge!
    var output: OutputCollector!

    override func setUp() {
        super.setUp()
        output = OutputCollector()
        bridge = McpBridge(sandbox: "boxA") { [output] in output!.add($0) }
        bridge.retryInterval = 0.1
    }

    override func tearDown() {
        bridge.stopWatching()
        server?.stop()
        super.tearDown()
    }

    func startApp() { server = AppSocketServer(); XCTAssertTrue(server!.start()) }

    func line(_ object: [String: Any]) -> String { LocalSocket.jsonLine(object)! }

    // --- アプリが動いていないとき

    func testAppDownGivesFallbackAnswers() {                             // R-BR-1
        bridge.process(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        bridge.process(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        bridge.process(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
        bridge.process(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "x"]])
        bridge.process(["jsonrpc": "2.0", "id": 5, "method": "resources/list"])
        let replies = output.objects
        XCTAssertEqual(replies.count, 5)
        let initialize = replies[0]["result"] as? [String: Any]
        XCTAssertEqual(initialize?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual(initialize?["instructions"] as? String, McpBridge.downText)
        XCTAssertEqual(((replies[2]["result"] as? [String: Any])?["tools"] as? [Any])?.count, 0)
        let call = replies[3]["result"] as? [String: Any]
        XCTAssertEqual(call?["isError"] as? Bool, true)
        XCTAssertTrue((((call?["content"] as? [[String: Any]])?.first?["text"]) as? String)?.contains("動いていません") == true)
        XCTAssertEqual((replies[4]["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testAppDownGivesNoAnswerToNotifications() {                     // R-BR-2
        bridge.process(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertEqual(output.all.count, 0)
    }

    // --- アプリが動いているとき

    func testForwardsToTheAppAndWritesTheAnswer() {                      // R-BR-3
        startApp()
        bridge.process(["jsonrpc": "2.0", "id": 9, "method": "ping"])
        XCTAssertEqual(output.objects.first?["id"] as? Int, 9)
        XCTAssertNotNil(output.objects.first?["result"])
    }

    func testTheBridgesSandboxIsUsedNotOneInTheMessage() {               // R-BR-4
        shell.on("policy approval ls --json", output: #"[{"id":"a","sandbox_name":"boxA","title":"mine.com:443","detail":""},{"id":"b","sandbox_name":"boxB","title":"other.com:443","detail":""}]"#)
        startApp()
        bridge.process(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "sandbox": "boxB",
                        "params": ["name": McpHandler.pendingTool, "arguments": ["sandbox": "boxB"]]])
        let text = ((((output.objects.first?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"]) as? String ?? ""
        XCTAssertTrue(text.contains("mine.com") && !text.contains("other.com"), text)
    }

    func testNotificationsToTheAppProduceNoOutput() {                    // R-BR-5
        startApp()
        bridge.process(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertEqual(output.all.count, 0)
    }

    func testEmptyAndBrokenLinesAreIgnored() {                           // R-BR-6
        startApp()
        bridge.handle(line: "")
        bridge.handle(line: "not json")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(output.all.count, 0)
    }

    // 指摘 6: 承認を待っている呼び出しが、あとのメッセージ（ping など）を、止めない
    func testAPendingApprovalDoesNotBlockLaterMessages() {               // R-BR-7
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 3 }"#)
        let monitor = FakeNetworkMonitor()
        monitor.responder = { _ in nil }                                 // 答えない
        ApprovalBridge.networkMonitor = monitor
        startApp()
        bridge.handle(line: line(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                  "params": ["name": McpHandler.networkTool, "arguments": ["targets": [["host": "a.com"]]]]]))
        XCTAssertTrue(waitUntil { monitor.requests.count == 1 })         // 承認待ちが、始まった
        let startedPing = Date()
        bridge.handle(line: line(["jsonrpc": "2.0", "id": 2, "method": "ping"]))
        XCTAssertTrue(waitUntil(timeout: 2) { self.output.objects.contains { $0["id"] as? Int == 2 } }, "ping が、承認待ちの後ろで、止まった")
        XCTAssertLessThan(Date().timeIntervalSince(startedPing), 2)
        XCTAssertFalse(output.objects.contains { $0["id"] as? Int == 1 })   // 承認待ちの呼び出しは、まだ終わっていない
        XCTAssertTrue(waitUntil(timeout: 8) { self.output.objects.contains { $0["id"] as? Int == 1 } })
    }

    func testTwoApprovalsCanBeWaitedForAtTheSameTime() {                 // R-BR-8
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 3 }"#)
        let monitor = FakeNetworkMonitor()
        monitor.responder = { _ in nil }
        ApprovalBridge.networkMonitor = monitor
        startApp()
        for id in [1, 2] {
            bridge.handle(line: line(["jsonrpc": "2.0", "id": id, "method": "tools/call",
                                      "params": ["name": McpHandler.networkTool, "arguments": ["targets": [["host": "h\(id).com"]]]]]))
        }
        XCTAssertTrue(waitUntil(timeout: 2) { monitor.requests.count == 2 })   // 2 件目も、すぐに、承認待ちになる
    }

    // 指摘 6: Claude が、承認待ちの呼び出しを取り消したら、橋渡しを通って、アプリの承認の頼みも、取り下げられる
    func testCancelNotificationThroughTheBridgeWithdrawsTheApproval() {   // R-BR-13
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 0 }"#)    // 待ち続ける
        let monitor = FakeNetworkMonitor()
        monitor.responder = { _ in nil }
        ApprovalBridge.networkMonitor = monitor
        startApp()
        bridge.handle(line: line(["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                                  "params": ["name": McpHandler.networkTool, "arguments": ["targets": [["host": "a.com"]]]]]))
        XCTAssertTrue(waitUntil { monitor.requests.count == 1 })
        bridge.handle(line: line(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 3]]))
        XCTAssertTrue(waitUntil(timeout: 5) { monitor.cancelled.count == 1 })
        XCTAssertTrue(waitUntil(timeout: 5) { self.output.objects.contains { $0["id"] as? Int == 3 } })   // 待っていた呼び出しも、終わる
    }

    // --- アプリの見張り

    func testNoNotificationWhenTheAppWasAlreadyRunning() {               // R-BR-9
        startApp()
        bridge.startWatching()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(output.all.filter { $0.contains("list_changed") }.count, 0)
    }

    func testListChangedIsSentWhenTheAppComesBack() {                    // R-BR-10
        bridge.startWatching()                                           // アプリは、まだ動いていない
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        startApp()
        XCTAssertTrue(waitUntil(timeout: 5) { self.output.objects.contains { $0["method"] as? String == "notifications/tools/list_changed" } })
        XCTAssertEqual(output.all.filter { $0.contains("list_changed") }.count, 1)
    }

    func testListChangedIsSentWhenTheAppRestartsWithoutTheBridgeRestarting() {   // R-BR-11
        startApp()
        bridge.startWatching()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        server?.stop()                                                   // アプリの終了
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // 止まっている間の呼び出しは、代わりの返事になる
        bridge.process(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        XCTAssertEqual(output.objects.filter { $0["id"] as? Int == 1 }.count, 1)
        startApp()                                                       // アプリの再起動
        XCTAssertTrue(waitUntil(timeout: 5) { self.output.all.contains { $0.contains("list_changed") } })
        XCTAssertEqual(output.all.filter { $0.contains("list_changed") }.count, 1)
        // 戻ったあとの呼び出しは、ふつうに、アプリに届く
        bridge.process(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        XCTAssertNotNil(output.objects.first { $0["id"] as? Int == 2 }?["result"])
    }

    func testStopWatchingEndsTheWatcher() {                              // R-BR-12
        startApp()
        bridge.startWatching()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        bridge.stopWatching()
        server?.stop()
        startApp()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(output.all.filter { $0.contains("list_changed") }.count, 0)   // 止めたあとは、通知しない
    }
}

// 要件 R-ONE-*: アプリの二重起動の防止
final class SingleInstanceTests: SbxTestCase {
    func testOnlyOneInstanceCanHoldTheLock() {                           // R-ONE-1
        let first = SingleInstance.acquire(in: tempDir)
        XCTAssertNotNil(first)
        XCTAssertNil(SingleInstance.acquire(in: tempDir))
        first?.release()
        let third = SingleInstance.acquire(in: tempDir)
        XCTAssertNotNil(third)
        third?.release()
    }

    func testLockIsReleasedWhenTheHolderGoesAway() {                     // R-ONE-2
        var holder: SingleInstance? = SingleInstance.acquire(in: tempDir)
        XCTAssertNotNil(holder)
        holder = nil
        XCTAssertNotNil(SingleInstance.acquire(in: tempDir))
    }

    func testDifferentDirectoriesAreIndependent() {                      // R-ONE-3
        let other = tempDir.appendingPathComponent("other")
        let a = SingleInstance.acquire(in: tempDir)
        let b = SingleInstance.acquire(in: other)
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        a?.release(); b?.release()
    }

    func testDirectoryIsCreatedWhenMissing() {                           // R-ONE-4
        let nested = tempDir.appendingPathComponent("a/b/c")
        XCTAssertNotNil(SingleInstance.acquire(in: nested))
    }

    func testSeparateProcessCannotTakeTheLock() throws {                 // R-ONE-5
        let holder = SingleInstance.acquire(in: tempDir)
        defer { holder?.release() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/flock")
        process.arguments = ["-n", tempDir.appendingPathComponent("app.lock").path, "-c", "true"]
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/flock") else { throw XCTSkip("flock コマンドが無い") }
        try process.run(); process.waitUntilExit()
        XCTAssertNotEqual(process.terminationStatus, 0, "別のプロセスが、ロックを取れてしまった")
    }
}
