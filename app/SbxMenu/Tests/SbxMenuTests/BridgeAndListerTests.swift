import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-BRG-*: 承認の橋渡し（MCP の処理 → 承認の監視 → ユーザーの答え）
final class ApprovalBridgeTests: SbxTestCase {
    let request = NetworkRequest(id: "r1", sandbox: "sb", targets: [NetworkTarget(host: "a.com:443", method: nil, path: nil)])

    @Test func testResponseFromTheMonitorIsReturned() {                        // R-BRG-1
        let monitor = FakeNetworkMonitor()
        ApprovalBridge.networkMonitor = monitor
        var response: AwsResponse?
        let done = expectation(description: "done")
        DispatchQueue.global().async {
            response = ApprovalBridge.requestNetwork(self.request, timeout: 5)
            done.fulfill()
        }
        waitUntil { response != nil }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(response?.allowed, true)
        XCTAssertEqual(monitor.requests.first?.id, "r1")
        XCTAssertEqual(monitor.cancelled.count, 0)
    }

    @Test func testTimeoutReturnsNilAndCancelsTheRequest() {                   // R-BRG-2
        let monitor = FakeNetworkMonitor()
        monitor.responder = { _ in nil }
        ApprovalBridge.networkMonitor = monitor
        var response: AwsResponse??
        DispatchQueue.global().async { response = .some(ApprovalBridge.requestNetwork(self.request, timeout: 0.5)) }
        XCTAssertTrue(waitUntil { response != nil })
        XCTAssertNil(response!)
        XCTAssertTrue(waitUntil { monitor.cancelled == ["r1"] })
    }

    @Test func testZeroOrNegativeTimeoutWaitsUntilTheAnswerArrives() {         // R-BRG-3
        let monitor = FakeNetworkMonitor()
        var stored: ((AwsResponse) -> Void)?
        let lock = NSLock()
        let capturing = CapturingMonitor { completion in lock.lock(); stored = completion; lock.unlock() }
        _ = monitor
        ApprovalBridge.networkMonitor = capturing
        var response: AwsResponse??
        DispatchQueue.global().async { response = .some(ApprovalBridge.requestNetwork(self.request, timeout: 0)) }
        pause(1.0)           // 1 秒たっても、返らない
        XCTAssertNil(response)
        lock.lock(); let completion = stored; lock.unlock()
        completion?(AwsResponse(allowed: false, message: "later"))
        XCTAssertTrue(waitUntil { response != nil })
        XCTAssertEqual(response??.message, "later")
        XCTAssertEqual(capturing.cancelledCount, 0)
    }

    @Test func testAwsRequestsUseTheAwsMonitor() {                             // R-BRG-4
        let monitor = FakeAwsMonitor()
        ApprovalBridge.awsMonitor = monitor
        var response: AwsResponse?
        DispatchQueue.global().async {
            response = ApprovalBridge.requestAws(AwsRequest(id: "a1", sandbox: "sb", profile: "p", role: "r", minutes: nil), timeout: 5)
        }
        XCTAssertTrue(waitUntil { response != nil })
        XCTAssertEqual(monitor.requests.first?.id, "a1")
    }

    @Test func testNoMonitorMeansNoAnswer() {                                  // R-BRG-5
        ApprovalBridge.networkMonitor = nil
        var response: AwsResponse??
        DispatchQueue.global().async { response = .some(ApprovalBridge.requestNetwork(self.request, timeout: 0.3)) }
        XCTAssertTrue(waitUntil { response != nil })
        XCTAssertNil(response!)
    }
}

final class CapturingMonitor: NetworkApprovalSubmitting {
    private let onSubmit: (@escaping (AwsResponse) -> Void) -> Void
    private(set) var cancelledCount = 0
    init(_ onSubmit: @escaping (@escaping (AwsResponse) -> Void) -> Void) { self.onSubmit = onSubmit }
    func submit(_ request: NetworkRequest, completion: @escaping (AwsResponse) -> Void) { onSubmit(completion) }
    func cancel(id: String) { cancelledCount += 1 }
}

// 要件 R-LS-*: サンドボックスの一覧（sbx ls --json）の読み取りと、状態の判定
final class SandboxListerTests: SbxTestCase {
    func ls(_ json: String, status: Int32 = 0) { shell.rules.removeAll(); shell.on("sbx ls --json", status: status, output: json) }

    @Test func testStateRunningStoppedMissing() {                              // R-LS-1
        ls(#"[{"name":"a","status":"running"},{"name":"b","status":"stopped"}]"#)
        XCTAssertEqual(SandboxLister.state(of: "a"), .running)
        XCTAssertEqual(SandboxLister.state(of: "b"), .notRunning)
        XCTAssertEqual(SandboxLister.state(of: "c"), .missing)
    }

    @Test func testStatusIsCaseInsensitiveAndAnythingButRunningIsNotRunning() {   // R-LS-2
        ls(#"[{"name":"a","Status":"RUNNING"},{"name":"b","status":"creating"}]"#)
        XCTAssertEqual(SandboxLister.state(of: "a"), .running)
        XCTAssertEqual(SandboxLister.state(of: "b"), .notRunning)
    }

    @Test func testUnknownWhenStatusFieldIsMissingOrListUnreadable() {         // R-LS-3
        ls(#"[{"name":"a"}]"#)
        XCTAssertEqual(SandboxLister.state(of: "a"), .unknown)
        ls("", status: 1)
        XCTAssertEqual(SandboxLister.state(of: "a"), .unknown)
        ls("{ broken")
        XCTAssertEqual(SandboxLister.state(of: "a"), .unknown)
    }

    @Test func testExistingNamesIsNilUnlessReadReliably() {                    // R-LS-4
        ls(#"[{"name":"a","status":"running"},{"name":"b","status":"stopped"}]"#)
        XCTAssertEqual(SandboxLister.existingNames(), ["a", "b"])
        ls("", status: 1);               XCTAssertNil(SandboxLister.existingNames())
        ls("{ broken");                  XCTAssertNil(SandboxLister.existingNames())
        ls(#"[{"status":"running"}]"#);  XCTAssertNil(SandboxLister.existingNames())   // 名前が読めない項目がある
    }

    @Test func testEmptyListMeansNoSandboxes() {                               // R-LS-5
        for text in ["", "[]", "null"] {
            ls(text)
            XCTAssertEqual(SandboxLister.existingNames(), [], text)
            XCTAssertEqual(SandboxLister.state(of: "a"), .missing)
        }
    }

    @Test func testIsGoneOnlyWhenListIsReadableAndLacksTheName() {             // R-LS-6
        ls(#"[{"name":"a","status":"running"}]"#)
        XCTAssertFalse(SandboxLister.isGone("a"))
        XCTAssertTrue(SandboxLister.isGone("zzz"))
        ls("", status: 1)
        XCTAssertFalse(SandboxLister.isGone("zzz"))                      // 読めないときは、消えたと決めつけない
    }

    @Test func testListReadsNameAndWorkspace() throws {                        // R-LS-7
        ls(#"[{"name":"a","workspace":"/w/a"},{"Name":"b","workspaces":["/w/b"]}]"#)
        let list = try SandboxLister.list()
        XCTAssertEqual(list.map { $0.name }, ["a", "b"])
        XCTAssertEqual(list.map { $0.workspace }, ["/w/a", "/w/b"])
    }

    // 画面を開くときに、sbx ls を、2 回、実行しない
    @Test func testSnapshotRunsSbxLsOnlyOnce() throws {                        // R-LS-10
        ls(#"[{"name":"a","workspace":"/w/a","status":"running"},{"name":"b","status":"stopped"}]"#)
        let snapshot = try SandboxLister.snapshot()
        XCTAssertEqual(snapshot.sandboxes.map { $0.name }, ["a", "b"])
        XCTAssertEqual(snapshot.existing, ["a", "b"])
        XCTAssertEqual(shell.commands(containing: "sbx ls").count, 1)
    }

    @Test func testSnapshotExistingIsNilWhenAnItemHasNoName() throws {         // R-LS-11
        ls(#"[{"name":"a"},{"status":"x"}]"#)
        let snapshot = try SandboxLister.snapshot()
        XCTAssertEqual(snapshot.sandboxes.map { $0.name }, ["a"])        // 画面には、読めたものを出す
        XCTAssertNil(snapshot.existing)                                  // 消す判断には、使わない
    }

    @Test func testSnapshotOfEmptyOutputIsEmptyAndReliable() throws {          // R-LS-12
        for text in ["", "[]", "null"] {
            ls(text)
            let snapshot = try SandboxLister.snapshot()
            XCTAssertEqual(snapshot.sandboxes.count, 0, text)
            XCTAssertEqual(snapshot.existing, [], text)
        }
    }

    @Test func testListThrowsOnFailure() {                                     // R-LS-8
        ls("", status: 1)
        XCTAssertThrowsError(try SandboxLister.list())
        ls("{ broken")
        XCTAssertThrowsError(try SandboxLister.list())
    }

    @Test func testListAcceptsObjectWrappingAnArray() throws {                 // R-LS-9
        ls(#"{"sandboxes":[{"name":"a"}]}"#)
        XCTAssertEqual(try SandboxLister.list().map { $0.name }, ["a"])
    }
}
}
