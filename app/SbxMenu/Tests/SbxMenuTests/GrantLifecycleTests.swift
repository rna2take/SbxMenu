import Foundation
import XCTest
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 要件 R-LIFE-*: AWS の付与の、開始、更新、停止、記録、片づけ
final class GrantLifecycleTests: GrantTestCase {
    var manager: GrantManager!
    override func setUp() { super.setUp(); manager = GrantManager() }

    // --- 付与

    func testGrantWritesProfileKeepsRecordAndSchedulesRenewal() {        // R-LIFE-1
        let outcome = doGrant(manager)
        XCTAssertNotNil(outcome)
        XCTAssertNil(outcome!)                                           // エラーなし
        XCTAssertEqual(manager.grants(for: "sb1").map { $0.profile }, ["dev"])
        XCTAssertEqual(writes().count, 1)
        XCTAssertTrue(writes()[0].input?.contains("SECRET-KEY-A") == true)   // 鍵は、標準入力で渡る
        XCTAssertFalse(writes()[0].command.contains("SECRET-KEY-A"))        // コマンドの引数には、出ない
    }

    func testRecordFileNeverContainsKeyValues() {                        // R-LIFE-2
        _ = doGrant(manager)
        let text = (try? String(contentsOf: tempDir.appendingPathComponent("aws-grants.json"), encoding: .utf8)) ?? ""
        XCTAssertFalse(text.isEmpty)
        for secret in ["SECRET-KEY-A", "TOKEN-KEY-A", "KEY-A\""] { XCTAssertFalse(text.contains(secret), secret) }
        XCTAssertEqual(storedRecords().first?.profile, "dev")
    }

    func testGrantUntilMatchesRequestedMinutes() {                       // R-LIFE-3
        _ = doGrant(manager, minutes: 45)
        let until = manager.grants(for: "sb1").first?.grantUntil.timeIntervalSinceNow ?? 0
        XCTAssertEqual(until, 45 * 60, accuracy: 5)
    }

    func testAssumeRoleFailureLeavesNoRecordAndNoWrite() {               // R-LIFE-4
        assumeFails = true
        let outcome = doGrant(manager)
        XCTAssertNotNil(outcome ?? nil)
        XCTAssertEqual(manager.grants(for: "sb1").count, 0)
        XCTAssertEqual(writes().count, 0)
        XCTAssertEqual(storedRecords().count, 0)
    }

    func testWriteFailureLeavesNoRecord() {                              // R-LIFE-5
        writeFails = true
        XCTAssertNotNil(doGrant(manager) ?? nil)
        XCTAssertEqual(manager.grants(for: "sb1").count, 0)
    }

    func testSeveralProfilesInOneSandbox() {                             // R-LIFE-6
        _ = doGrant(manager, "sb1", "b-prof"); _ = doGrant(manager, "sb1", "a-prof", roleB)
        XCTAssertEqual(manager.grants(for: "sb1").map { $0.profile }, ["a-prof", "b-prof"])
    }

    func testSameProfileWithAnotherRoleReplacesTheRole() {               // R-LIFE-7
        _ = doGrant(manager, "sb1", "dev", roleA)
        _ = doGrant(manager, "sb1", "dev", roleB)
        XCTAssertEqual(manager.grants(for: "sb1").count, 1)
        XCTAssertEqual(manager.grants(for: "sb1").first?.role.name, "write")
        XCTAssertTrue(writes().last?.input?.contains("KEY-B") == true)
    }

    func testGrantsOfOtherSandboxesAreNotMixed() {                       // R-LIFE-8
        sandboxStates["sb2"] = "running"
        _ = doGrant(manager, "sb1", "dev"); _ = doGrant(manager, "sb2", "dev")
        XCTAssertEqual(manager.grants(for: "sb1").count, 1)
        XCTAssertEqual(manager.grants(for: "sb2").count, 1)
        XCTAssertEqual(manager.grants(for: "sb3").count, 0)
    }

    // 画面から付与するときも、止まっているサンドボックスを、起動しない（sbx exec は、起動してしまう）
    func testGrantToAStoppedSandboxIsRefusedWithoutTouchingIt() {         // R-LIFE-35
        sandboxStates["sb1"] = "stopped"
        let outcome = doGrant(manager)
        XCTAssertNotNil(outcome ?? nil)
        XCTAssertTrue("\((outcome ?? nil)!)".contains("止まっています"))
        XCTAssertEqual(assumeCalls().count, 0)                           // 鍵も、発行しない
        XCTAssertEqual(writes().count, 0)
        XCTAssertEqual(shell.commands(containing: "sbx exec").count, 0)
        XCTAssertEqual(manager.grants(for: "sb1").count, 0)
    }

    func testGrantToAMissingSandboxIsRefused() {                         // R-LIFE-36
        sandboxStates = [:]
        let outcome = doGrant(manager)
        XCTAssertTrue("\((outcome ?? nil) as Any)".contains("存在しません"))
        XCTAssertEqual(assumeCalls().count, 0)
    }

    func testGrantIsRefusedWhenTheSandboxStateCannotBeRead() {           // R-LIFE-37
        lsFails = true
        let outcome = doGrant(manager)
        XCTAssertNotNil(outcome ?? nil)
        XCTAssertEqual(assumeCalls().count, 0)
        XCTAssertEqual(shell.commands(containing: "sbx exec").count, 0)
    }

    // --- 停止

    func testStopOfRunningSandboxRemovesTheProfileAndTheRecord() {       // R-LIFE-9
        _ = doGrant(manager)
        var done = false
        manager.stop(sandbox: "sb1", profile: "dev") { error in XCTAssertNil(error); done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertEqual(removals().count, 1)
        XCTAssertEqual(manager.grants(for: "sb1").count, 0)
        XCTAssertEqual(storedRecords().count, 0)
    }

    func testStopOfStoppedSandboxDoesNotStartItAndKeepsACleanupRecord() {   // R-LIFE-10
        _ = doGrant(manager)
        sandboxStates["sb1"] = "stopped"
        var done = false
        manager.stop(sandbox: "sb1", profile: "dev") { _ in done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertEqual(removals().count, 0)                              // sbx exec を、実行しない（起動してしまうため）
        XCTAssertEqual(manager.pendingCleanup.count, 1)
        XCTAssertEqual(storedRecords().count, 1)                         // 記録は、残る
    }

    func testStopOfMissingSandboxJustDropsTheRecord() {                  // R-LIFE-11
        _ = doGrant(manager)
        sandboxStates = [:]
        var done = false
        manager.stop(sandbox: "sb1", profile: "dev") { error in XCTAssertNil(error); done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertEqual(removals().count, 0)
        XCTAssertEqual(manager.pendingCleanup.count, 0)
    }

    func testStopFailureKeepsACleanupRecordAndReportsTheError() {        // R-LIFE-12
        _ = doGrant(manager)
        shell.rules.insert(FakeShell.Rule(contains: "rm -f", result: CommandResult(status: 1, output: "", error: "exec died")), at: 0)
        var result: Error??
        manager.stop(sandbox: "sb1", profile: "dev") { result = .some($0) }
        XCTAssertTrue(waitUntil { result != nil })
        XCTAssertNotNil(result!)
        XCTAssertEqual(manager.pendingCleanup.count, 1)
    }

    // 指摘 7: sbx ls が、一時的に読めないだけで、鍵の更新が、止まったままにならない
    func testStopWithUnreadableSandboxListKeepsACleanupRecord() {        // R-LIFE-13
        _ = doGrant(manager)
        lsFails = true
        var done = false
        manager.stop(sandbox: "sb1", profile: "dev") { _ in done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertEqual(removals().count, 0)
        XCTAssertEqual(manager.pendingCleanup.count, 1)
    }

    // --- 片づけ待ち

    func testPendingCleanupRunsWhenTheSandboxBecomesActive() {           // R-LIFE-14
        _ = doGrant(manager)
        sandboxStates["sb1"] = "stopped"
        var stopped = false
        manager.stop(sandbox: "sb1", profile: "dev") { _ in stopped = true }
        XCTAssertTrue(waitUntil { stopped })
        sandboxStates["sb1"] = "running"
        manager.sandboxBecameActive("sb1")
        XCTAssertTrue(waitUntil { self.manager.pendingCleanup.isEmpty })
        XCTAssertEqual(removals().count, 1)
        XCTAssertEqual(storedRecords().count, 0)
    }

    func testPendingCleanupOfOtherSandboxesIsNotTouched() {              // R-LIFE-15
        persist([grant("sb1", "dev", until: -100, key: -100)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { m.pendingCleanup.count == 1 })
        m.sandboxBecameActive("sb2")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(removals().count, 0)
        XCTAssertEqual(m.pendingCleanup.count, 1)
    }

    func testCleanupSkipsAProfileThatHasBeenGrantedAgain() {              // R-LIFE-16
        persist([grant("sb1", "dev", until: -100, key: -100)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { m.pendingCleanup.count == 1 })
        _ = doGrant(m, "sb1", "dev")                                     // 新しい付与（同じプロファイル名）
        XCTAssertEqual(m.pendingCleanup.count, 0)                        // 付与で、古い片づけ待ちは、置き換わる
        m.sandboxBecameActive("sb1")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(removals().count, 0)                              // 新しいプロファイルは、消さない
    }

    func testCleanupFailureKeepsTheRecordForNextTime() {                 // R-LIFE-17
        persist([grant("sb1", "dev", until: -100, key: -100)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { m.pendingCleanup.count == 1 })
        shell.rules.insert(FakeShell.Rule(contains: "rm -f", result: CommandResult(status: 1, output: "", error: "x")), at: 0)
        m.sandboxBecameActive("sb1")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(m.pendingCleanup.count, 1)
    }

    // --- 起動時の記録の読み込み

    func testStartResumesValidGrantsAndQueuesExpiredOnesWithoutTouchingSandboxes() {   // R-LIFE-18
        persist([grant("sb1", "live", until: 3600, key: 3000), grant("sb1", "old", until: -60, key: -60)])
        let m = GrantManager(); m.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(m.grants(for: "sb1").map { $0.profile }, ["live"])
        XCTAssertEqual(m.pendingCleanup.map { $0.profile }, ["old"])
        XCTAssertEqual(shell.commands(containing: "sbx exec").count, 0)   // 起動しただけでは、サンドボックスに触れない
        XCTAssertEqual(assumeCalls().count, 0)
    }

    func testStartDropsRecordsOfSandboxesThatNoLongerExist() {           // R-LIFE-19
        persist([grant("gone", "dev", until: 3600), grant("sb1", "dev", until: 3600), grant("gone", "old", until: -10)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { m.grants(for: "gone").isEmpty && m.pendingCleanup.isEmpty })
        XCTAssertEqual(m.grants(for: "sb1").count, 1)
        XCTAssertEqual(storedRecords().map { $0.sandbox }, ["sb1"])
    }

    func testStartKeepsRecordsWhenTheSandboxListCannotBeRead() {         // R-LIFE-20
        lsFails = true
        persist([grant("gone", "dev", until: 3600)])
        let m = GrantManager(); m.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(m.grants(for: "gone").count, 1)
    }

    func testBrokenRecordFileIsIgnored() throws {                        // R-LIFE-21
        try "{ broken".write(to: tempDir.appendingPathComponent("aws-grants.json"), atomically: true, encoding: .utf8)
        let m = GrantManager(); m.start()
        XCTAssertEqual(m.grants(for: "sb1").count, 0)
    }

    func testBrokenRecordFileIsKeptAsideNotOverwritten() throws {        // R-LIFE-34
        let url = tempDir.appendingPathComponent("aws-grants.json")
        try "{ broken".write(to: url, atomically: true, encoding: .utf8)
        let m = GrantManager(); m.start()
        _ = doGrant(m)                                                   // 新しい付与で、保存される
        let names = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let kept = try names.filter { $0.hasPrefix("aws-grants.json.broken-") }
            .map { try String(contentsOf: tempDir.appendingPathComponent($0), encoding: .utf8) }
        XCTAssertEqual(kept, ["{ broken"])
    }

    // --- 付与の終わり

    func testGrantEndsAtItsTimeWithoutPolling() {                        // R-LIFE-22
        persist([grant("sb1", "dev", until: 1.5, key: 3000)])
        let m = GrantManager(); m.start()
        XCTAssertEqual(removals().count, 0)
        XCTAssertTrue(waitUntil(timeout: 8) { m.grants(for: "sb1").isEmpty })
        XCTAssertTrue(waitUntil { self.removals().count == 1 })
        XCTAssertEqual(removals().count, 1)
    }

    func testHandleWakeEndsGrantsThatExpiredWhileAsleep() {              // R-LIFE-23
        persist([grant("sb1", "dev", until: 3600, key: 3000)])
        let m = GrantManager(); m.start()
        persist([])
        // スリープの間に、付与が終わった状態にする
        let expired = GrantManager()
        persist([grant("sb1", "dev", until: -5, key: 3000)])
        expired.start()
        expired.handleWake()
        XCTAssertTrue(waitUntil { self.removals().count >= 1 || expired.pendingCleanup.count == 1 })
    }

    // --- 鍵の更新

    func testKeyIsRenewedBeforeExpiry() {                                // R-LIFE-24
        persist([grant("sb1", "dev", until: 3600, key: 60)])             // 鍵の期限まで 60 秒。余裕（120 秒以上）より短い
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { self.writes().count == 1 })
        XCTAssertEqual(assumeCalls().count, 1)
        XCTAssertTrue(waitUntil { (m.grants(for: "sb1").first?.keyExpiration.timeIntervalSinceNow ?? 0) > 3000 })
    }

    func testRenewalMarginIsOneThirdOfKeyLifetimeBetween120And600() {    // R-LIFE-25
        func margin(_ seconds: Int?) -> TimeInterval {
            GrantManager.renewMargin(GrantManager.Grant(
                sandbox: "s", profile: "p", role: RoleConfig(name: "r", arn: "a", durationSeconds: seconds),
                grantUntil: Date(), keyExpiration: Date()))
        }
        XCTAssertEqual(margin(900), 300)
        XCTAssertEqual(margin(3600), 600)
        XCTAssertEqual(margin(43200), 600)
        XCTAssertEqual(margin(300), 120)
        XCTAssertEqual(margin(nil), 600)
    }

    func testKeyWithEnoughTimeLeftIsNotRenewed() {                       // R-LIFE-26
        persist([grant("sb1", "dev", until: 3600, key: 3000)])
        let m = GrantManager(); m.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(assumeCalls().count, 0)
        XCTAssertEqual(m.grants(for: "sb1").count, 1)
    }

    func testRenewalOfStoppedSandboxWaitsAndResumesWhenActive() {        // R-LIFE-27
        sandboxStates["sb1"] = "stopped"
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { m.waiting.count == 1 })
        XCTAssertEqual(assumeCalls().count, 0)                           // 止まっているサンドボックスには、触れない
        XCTAssertEqual(shell.commands(containing: "sbx exec").count, 0)
        sandboxStates["sb1"] = "running"
        m.sandboxBecameActive("sb1")
        XCTAssertTrue(waitUntil { self.writes().count == 1 })
        XCTAssertEqual(m.waiting.count, 0)
    }

    func testRenewalOfMissingSandboxDropsTheRecord() {                   // R-LIFE-28
        sandboxStates = ["other": "running"]
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        // start 直後の、存在確認と、更新の判定の、どちらでも、記録が、捨てられる
        XCTAssertTrue(waitUntil { m.grants(for: "sb1").isEmpty })
    }

    func testRenewalFailureReportsAnErrorAndKeepsTheGrant() {            // R-LIFE-29
        assumeFails = true
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager()
        var errors: [String] = []
        m.onError = { name, _ in errors.append(name) }
        m.start()
        XCTAssertTrue(waitUntil { !errors.isEmpty })
        XCTAssertEqual(errors.first, "sb1")
        XCTAssertEqual(m.grants(for: "sb1").count, 1)
    }

    // 指摘 7: 一覧を読めなかったとき（状態が分からない）は、止まっていると決めつけて、更新を止めない
    func testRenewalIsNotParkedForeverWhenTheSandboxListIsTemporarilyUnreadable() {   // R-LIFE-30
        lsFails = true
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(m.waiting.count, 0, "MCP の呼び出しが来るまで、更新が、止まったままになる")
    }

    // 指摘 5: 更新の最中に、停止されたら、古い鍵を、書き戻さない
    func testStopDuringRenewalIsNotUndoneByTheRenewal() {                // R-LIFE-31
        assumeDelay = 0.6
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { self.assumeCalls().count == 1 })       // 更新が、始まった
        var stopped = false
        m.stop(sandbox: "sb1", profile: "dev") { _ in stopped = true }
        XCTAssertTrue(waitUntil { stopped })
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))          // 更新が、終わるのを、待つ
        let commands = shell.allCommands
        let lastRemoval = commands.lastIndex { $0.contains("rm -f") }
        let lastWrite = commands.lastIndex { $0.hasPrefix("sbx exec -i") }
        XCTAssertNotNil(lastRemoval)
        if let removal = lastRemoval, let write = lastWrite {
            XCTAssertLessThan(write, removal, "停止のあとに、鍵が、書き戻された")
        }
    }

    // 指摘 5: 更新の最中に、ロールが変わったら、古いロールの鍵で、上書きしない
    func testRoleChangeDuringRenewalIsNotOverwrittenByTheOldRole() {     // R-LIFE-32
        assumeDelay = 0.8
        delayOnlyRoleA = true                                            // 更新（ロール A）だけが、遅い
        persist([grant("sb1", "dev", roleA, until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        XCTAssertTrue(waitUntil { self.assumeCalls().count == 1 })
        var changed = false
        m.grant(sandbox: "sb1", profile: "dev", role: roleB, minutes: 60, config: (try? Config.load())!) { _ in changed = true }
        XCTAssertTrue(waitUntil(timeout: 10) { changed })
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        let lastWrite = writes().last
        XCTAssertTrue(lastWrite?.input?.contains("KEY-B") == true, "最後に書かれた鍵: \(lastWrite?.input ?? "なし")")
    }

    func testRenewalIsNotStartedTwiceForTheSameProfile() {               // R-LIFE-33
        assumeDelay = 0.4
        persist([grant("sb1", "dev", until: 3600, key: 30)])
        let m = GrantManager(); m.start()
        m.handleWake(); m.handleWake()
        XCTAssertTrue(waitUntil { self.writes().count >= 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(assumeCalls().count, 1)
    }
}
