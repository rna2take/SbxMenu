import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-GRANT-*（通信）: sbx に許可ルールを足す処理（apply）と、時間つきの許可の記録
final class NetworkApplyTests: SbxTestCase {
    // sbx の許可ルールの、偽物。allow のたびに、新しい ID が増える
    final class FakeRules {
        private let lock = NSLock()
        private(set) var ids: [String] = []
        private var counter = 0
        var failOn: ((String) -> Bool)?
        var slowAllowSeconds: TimeInterval = 0

        func handle(_ command: String) -> CommandResult? {
            if command.contains("policy ls") && command.contains("-q") {
                lock.lock(); defer { lock.unlock() }
                return CommandResult(status: 0, output: ids.joined(separator: "\n"), error: "")
            }
            if command.contains("policy allow network") || command.contains("--option allow") {
                if slowAllowSeconds > 0 { Thread.sleep(forTimeInterval: slowAllowSeconds) }
                if failOn?(command) == true { return CommandResult(status: 1, output: "", error: "rejected") }
                lock.lock(); counter += 1; ids.append("rule\(counter)"); lock.unlock()
                return CommandResult(status: 0, output: "", error: "")
            }
            if command.contains("policy approval ls --json") { return CommandResult(status: 0, output: "[]", error: "") }
            if command.contains("policy rm network") {
                lock.lock()
                if let range = command.range(of: "--id '"), let end = command[range.upperBound...].firstIndex(of: "'") {
                    let id = String(command[range.upperBound..<end]); ids.removeAll { $0 == id }
                }
                lock.unlock()
                return CommandResult(status: 0, output: "", error: "")
            }
            return nil
        }
    }

    var rules: FakeRules!

    override init() {
        super.init()
        rules = FakeRules()
        shell.dynamic = { [weak self] command, _ in self?.rules.handle(command) }
    }

    func target(_ host: String, _ method: String? = nil, _ path: String? = nil) -> NetworkTarget {
        NetworkTarget(host: host, method: method, path: path)
    }

    @Test func testPermanentGrantUsesAllowAndRecordsNothing() throws {         // R-GRANT-N1
        let result = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: nil)
        XCTAssertEqual(shell.commands(containing: "policy allow network"), ["sbx policy allow network --sandbox 'sb' 'a.com:443'"])
        XCTAssertEqual(result.newRules.count, 0)
        XCTAssertTrue(result.message.contains("ずっと"))
    }

    @Test func testTimedGrantRecordsTheNewRuleIdWithExpiry() throws {          // R-GRANT-N2
        let before = Date()
        let result = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: 15)
        XCTAssertEqual(result.newRules.count, 1)
        XCTAssertEqual(result.newRules.first?.ruleId, "rule1")
        XCTAssertEqual(result.newRules.first?.sandbox, "sb")
        XCTAssertEqual(result.newRules.first?.resource, "a.com:443")
        let expiry = result.newRules.first?.expiresAt.timeIntervalSince(before) ?? 0
        XCTAssertEqual(expiry, 15 * 60, accuracy: 5)
        XCTAssertTrue(result.message.contains("15 分"))
    }

    @Test func testRulesThatExistedBeforeAreNotRecorded() throws {             // R-GRANT-N3
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("old.com:443")], minutes: nil)   // rule1（前からある）
        let result = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("new.com:443")], minutes: 10)
        XCTAssertEqual(result.newRules.map { $0.ruleId }, ["rule2"])
    }

    @Test func testHttpScopeUsesMethodAndPath() throws {                       // R-GRANT-N4
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [
            target("a.com:443", "GET", "/x/**"), target("b.com:443", nil, "/p"), target("c.com:443", "POST", nil),
        ], minutes: nil)
        let cmds = shell.commands(containing: "policy allow network")
        XCTAssertEqual(cmds[0], "sbx policy allow network --sandbox 'sb' 'a.com:443' --method 'GET' --path '/x/**'")
        XCTAssertEqual(cmds[1], "sbx policy allow network --sandbox 'sb' 'b.com:443' --method 'ANY' --path '/p'")
        XCTAssertEqual(cmds[2], "sbx policy allow network --sandbox 'sb' 'c.com:443' --method 'POST' --path '/**'")
    }

    @Test func testExistingPendingApprovalIsAnsweredInsteadOfAddingARule() throws {   // R-GRANT-N5
        shell.dynamic = { [weak self] command, _ in
            guard let self = self else { return nil }   // テストが終わったあとに、遅れて呼ばれても、落ちない
            if command.contains("policy approval ls --json") {
                return CommandResult(status: 0, output: #"[{"id":"ap9","sandbox_name":"sb","title":"a.com:443","detail":""}]"#, error: "")
            }
            return self.rules.handle(command)
        }
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: nil)
        XCTAssertEqual(shell.commands(containing: "approval respond"), ["sbx policy approval respond 'ap9' --option allow"])
        XCTAssertEqual(shell.commands(containing: "policy allow network").count, 0)
    }

    @Test func testPendingOfAnotherSandboxIsNotAnswered() throws {            // R-GRANT-N6
        shell.dynamic = { [weak self] command, _ in
            guard let self = self else { return nil }   // テストが終わったあとに、遅れて呼ばれても、落ちない
            if command.contains("policy approval ls --json") {
                return CommandResult(status: 0, output: #"[{"id":"ap9","sandbox_name":"other","title":"a.com:443","detail":""}]"#, error: "")
            }
            return self.rules.handle(command)
        }
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: nil)
        XCTAssertEqual(shell.commands(containing: "approval respond").count, 0)
        XCTAssertEqual(shell.commands(containing: "policy allow network").count, 1)
    }

    @Test func testScopedTargetAddsARuleEvenIfAPendingApprovalExists() throws {   // R-GRANT-N7
        shell.dynamic = { [weak self] command, _ in
            guard let self = self else { return nil }   // テストが終わったあとに、遅れて呼ばれても、落ちない
            if command.contains("policy approval ls --json") {
                return CommandResult(status: 0, output: #"[{"id":"ap9","sandbox_name":"sb","title":"a.com:443","detail":""}]"#, error: "")
            }
            return self.rules.handle(command)
        }
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443", "GET", "/x")], minutes: nil)
        XCTAssertEqual(shell.commands(containing: "approval respond").count, 0)
        XCTAssertEqual(shell.commands(containing: "--method 'GET' --path '/x'").count, 1)
    }

    @Test func testFailureMessageNamesTheTargetAndReason() {                   // R-GRANT-N8
        rules.failOn = { _ in true }
        XCTAssertThrowsError(try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: nil)) {
            let text = ($0 as? AppError)?.message ?? "\($0)"
            XCTAssertTrue(text.contains("a.com:443") && text.contains("rejected"), text)
        }
    }

    @Test func testFailingToListRuleIdsIsAnError() {                           // R-GRANT-N9
        shell.dynamic = { command, _ in
            command.contains("policy ls") ? CommandResult(status: 1, output: "", error: "ls failed") : nil
        }
        XCTAssertThrowsError(try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: 5))
    }

    @Test func testTimedGrantWithoutANewIdSaysTheGrantIsPermanent() throws {   // R-GRANT-N10
        shell.dynamic = { command, _ in
            if command.contains("policy ls") && command.contains("-q") { return CommandResult(status: 0, output: "same", error: "") }
            if command.contains("policy allow network") { return CommandResult(status: 0, output: "", error: "") }
            if command.contains("approval ls") { return CommandResult(status: 0, output: "[]", error: "") }
            return nil
        }
        let result = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("a.com:443")], minutes: 5)
        XCTAssertEqual(result.newRules.count, 0)
        XCTAssertTrue(result.message.contains("ずっと続きます"))
    }

    // 指摘 3: 複数の対象の途中で失敗したら、すでに足した分を、残さない（期限なしで残らない）
    @Test func testPartialFailureDoesNotLeaveEarlierRulesBehind() {            // R-GRANT-N11
        rules.failOn = { $0.contains("'c.com:443'") }
        XCTAssertThrowsError(try NetworkGrantManager.apply(
            sandbox: "sb", targets: [target("a.com:443"), target("b.com:443"), target("c.com:443")], minutes: 15
        ))
        XCTAssertEqual(rules.ids, [], "失敗したあとに、ルールが、残った: \(rules.ids)")
    }

    @Test func testPartialFailureAlsoRollsBackPermanentGrants() {              // R-GRANT-N12
        rules.failOn = { $0.contains("'b.com:443'") }
        XCTAssertThrowsError(try NetworkGrantManager.apply(
            sandbox: "sb", targets: [target("a.com:443"), target("b.com:443")], minutes: nil
        ))
        XCTAssertEqual(rules.ids, [])
    }

    @Test func testRollbackDoesNotRemoveRulesThatExistedBefore() throws {      // R-GRANT-N13
        _ = try NetworkGrantManager.apply(sandbox: "sb", targets: [target("keep.com:443")], minutes: nil)   // rule1
        rules.failOn = { $0.contains("'b.com:443'") }
        XCTAssertThrowsError(try NetworkGrantManager.apply(
            sandbox: "sb", targets: [target("a.com:443"), target("b.com:443")], minutes: 5
        ))
        XCTAssertEqual(rules.ids, ["rule1"])
    }

    // 指摘 4: 同じサンドボックスへの許可が、同時に走っても、それぞれが、自分のルールだけを、記録する
    @Test func testConcurrentGrantsRecordOnlyTheirOwnRules() {                 // R-GRANT-N14
        rules.slowAllowSeconds = 0.3
        let manager = NetworkGrantManager()
        var messages: [String] = []
        manager.grant(sandbox: "sb", targets: [target("a.com:443")], minutes: 15) { m, _ in messages.append(m ?? "") }
        manager.grant(sandbox: "sb", targets: [target("b.com:443")], minutes: 30) { m, _ in messages.append(m ?? "") }
        XCTAssertTrue(waitUntil(timeout: 15) { messages.count == 2 })
        XCTAssertEqual(manager.rules.count, 2, "記録: \(manager.rules.map { "\($0.resource)=\($0.ruleId)" })")
        XCTAssertEqual(Set(manager.rules.map { $0.ruleId }).count, 2)
        for rule in manager.rules {
            if rule.resource == "a.com:443" { XCTAssertEqual(rule.expiresAt.timeIntervalSinceNow, 15 * 60, accuracy: 10) }
            if rule.resource == "b.com:443" { XCTAssertEqual(rule.expiresAt.timeIntervalSinceNow, 30 * 60, accuracy: 10) }
        }
    }

    // 巻き戻しで、取り消せなかったルールは、記録して、あとで、取り消しを、やり直す
    @Test func testRollbackThatFailsIsRecordedForRetry() {                     // R-GRANT-N17
        rules.failOn = { $0.contains("'b.com:443'") }
        let inner = shell.dynamic
        var rmFails = true
        shell.dynamic = { command, input in
            if command.contains("policy rm network") && rmFails { return CommandResult(status: 1, output: "", error: "daemon down") }
            return inner?(command, input)
        }
        let manager = NetworkGrantManager()
        var done = false
        manager.grant(sandbox: "sb", targets: [target("a.com:443"), target("b.com:443")], minutes: 15) { _, _ in done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertEqual(manager.rules.count, 1)                           // 残ったルールが、記録された
        XCTAssertEqual(manager.rules.first?.ruleId, "rule1")
        XCTAssertLessThanOrEqual(manager.rules.first?.expiresAt.timeIntervalSinceNow ?? 1, 0)   // すぐに、取り消しの対象になる
    }

    // 巻き戻しのとき、ルールの一覧を読めなかったら、取り消せたか分からないと、伝える（黙って、残さない）
    @Test func testRollbackThatCannotListRulesTellsTheUser() {                 // R-GRANT-N18
        rules.failOn = { $0.contains("'b.com:443'") }
        let inner = shell.dynamic
        var allowCount = 0
        shell.dynamic = { command, input in
            if command.contains("policy allow network") { allowCount += 1 }
            // 最初の一覧（足す前）は、読める。失敗したあとの、一覧は、読めない
            if command.contains("policy ls") && allowCount >= 2 { return CommandResult(status: 1, output: "", error: "ls failed") }
            return inner?(command, input)
        }
        XCTAssertThrowsError(try NetworkGrantManager.apply(
            sandbox: "sb", targets: [target("a.com:443"), target("b.com:443")], minutes: 15
        )) {
            let text = "\($0)"
            XCTAssertTrue(text.contains("確認できませんでした"), text)
            XCTAssertTrue(text.contains("sbx policy ls sb"), text)
        }
    }

    @Test func testRollbackRetriesListingBeforeGivingUp() {                    // R-GRANT-N19
        rules.failOn = { $0.contains("'b.com:443'") }
        let inner = shell.dynamic
        var allowCount = 0
        var listFailuresLeft = 1                                         // 1 回だけ、失敗する
        shell.dynamic = { command, input in
            if command.contains("policy allow network") { allowCount += 1 }
            if command.contains("policy ls") && allowCount >= 2 && listFailuresLeft > 0 {
                listFailuresLeft -= 1
                return CommandResult(status: 1, output: "", error: "temporary")
            }
            return inner?(command, input)
        }
        XCTAssertThrowsError(try NetworkGrantManager.apply(
            sandbox: "sb", targets: [target("a.com:443"), target("b.com:443")], minutes: 15
        )) { XCTAssertFalse("\($0)".contains("確認できませんでした")) }
        XCTAssertEqual(rules.ids, [])                                    // 再試行で、取り消せた
    }

    @Test func testGrantRecordsRulesToDiskAndCallsCompletionOnMain() {         // R-GRANT-N15
        let manager = NetworkGrantManager()
        var done = false
        // メインキューの上で動いているかを、確かめる（Thread.isMainThread は、環境によって、メインキューと、一致しない）
        let key = DispatchSpecificKey<Bool>()
        DispatchQueue.main.setSpecific(key: key, value: true)
        manager.grant(sandbox: "sb", targets: [target("a.com:443")], minutes: 15) { message, error in
            XCTAssertEqual(DispatchQueue.getSpecific(key: key), true, "完了の通知が、メインキューで、呼ばれなかった")
            XCTAssertNil(error)
            XCTAssertNotNil(message)
            done = true
        }
        XCTAssertTrue(waitUntil { done })
        let saved = try? JSONDecoder().decode([NetworkGrantManager.TimedRule].self, from: Data(contentsOf: tempDir.appendingPathComponent("timed-rules.json")))
        XCTAssertEqual(saved?.count, 1)
    }

    @Test func testGrantFailureCallsCompletionWithErrorAndRecordsNothing() {   // R-GRANT-N16
        rules.failOn = { _ in true }
        let manager = NetworkGrantManager()
        var failure: Error?
        var done = false
        manager.grant(sandbox: "sb", targets: [target("a.com:443")], minutes: 15) { _, error in failure = error; done = true }
        XCTAssertTrue(waitUntil { done })
        XCTAssertNotNil(failure)
        XCTAssertEqual(manager.rules.count, 0)
    }
}

// 要件 R-EXP-*: 時間つきの許可の、期限での取り消し（イベント駆動。定期的な確認はしない）
final class NetworkExpiryTests: SbxTestCase {
    func writeRules(_ rules: [NetworkGrantManager.TimedRule]) {
        try? JSONEncoder().encode(rules).write(to: tempDir.appendingPathComponent("timed-rules.json"))
    }
    func rule(_ id: String, in seconds: TimeInterval, sandbox: String = "sb") -> NetworkGrantManager.TimedRule {
        NetworkGrantManager.TimedRule(sandbox: sandbox, ruleId: id, resource: "a.com:443", expiresAt: Date().addingTimeInterval(seconds))
    }
    func sbxLs(_ names: [String]) {
        let items = names.map { #"{"name":"\#($0)","status":"running"}"# }.joined(separator: ",")
        shell.on("sbx ls --json", output: "[\(items)]")
    }

    @Test func testRulesAreLoadedFromDiskAtInit() {                            // R-EXP-1
        writeRules([rule("r1", in: 3600), rule("r2", in: 7200)])
        XCTAssertEqual(NetworkGrantManager().rules.map { $0.ruleId }, ["r1", "r2"])
    }

    @Test func testExpiredRuleIsRemovedAtStartWithForce() {                    // R-EXP-2
        writeRules([rule("r1", in: -10)])
        let manager = NetworkGrantManager()
        manager.start()
        XCTAssertTrue(waitUntil { manager.rules.isEmpty })
        XCTAssertEqual(shell.commands(containing: "policy rm network"), ["sbx policy rm network --force --sandbox 'sb' --id 'r1'"])
        let saved = try? JSONDecoder().decode([NetworkGrantManager.TimedRule].self, from: Data(contentsOf: tempDir.appendingPathComponent("timed-rules.json")))
        XCTAssertEqual(saved?.count, 0)
    }

    @Test func testFutureRuleIsNotRemoved() {                                  // R-EXP-3
        writeRules([rule("r1", in: 3600)])
        let manager = NetworkGrantManager()
        manager.start()
        pause(0.3)
        XCTAssertEqual(manager.rules.count, 1)
        XCTAssertEqual(shell.commands(containing: "policy rm network").count, 0)
    }

    @Test func testTimerFiresAtTheExpiryTimeWithoutPolling() {                 // R-EXP-4
        writeRules([rule("r1", in: 1.5)])
        let manager = NetworkGrantManager()
        manager.start()
        XCTAssertEqual(shell.commands(containing: "policy rm network").count, 0)
        XCTAssertTrue(waitUntil(timeout: 6) { manager.rules.isEmpty })
        XCTAssertEqual(shell.commands(containing: "policy rm network").count, 1)   // ちょうど 1 回だけ
    }

    @Test func testMostUrgentRuleIsHandledFirstThenTheNext() {                 // R-EXP-5
        writeRules([rule("late", in: 3.0), rule("early", in: 1.0)])
        let manager = NetworkGrantManager()
        manager.start()
        XCTAssertTrue(waitUntil(timeout: 8) { manager.rules.isEmpty })
        let order = shell.commands(containing: "policy rm network").map { $0.contains("'early'") ? "early" : "late" }
        XCTAssertEqual(order, ["early", "late"])
    }

    @Test func testHandleWakeRemovesRulesThatExpiredWhileAsleep() {            // R-EXP-6
        writeRules([rule("r1", in: 3600)])
        let manager = NetworkGrantManager()
        manager.start()
        writeRules([])
        // スリープの間に期限が過ぎた状態を、作る
        let expired = NetworkGrantManager.TimedRule(sandbox: "sb", ruleId: "r9", resource: "x", expiresAt: Date().addingTimeInterval(-5))
        writeRules([expired])
        let second = NetworkGrantManager()
        second.handleWake()
        XCTAssertTrue(waitUntil { second.rules.isEmpty })
        XCTAssertEqual(shell.commands(containing: "'r9'").count, 1)
    }

    @Test func testRuleAlreadyGoneIsDroppedFromTheRecord() {                   // R-EXP-7
        shell.on("policy rm network", status: 1, error: "rule not found")
        writeRules([rule("r1", in: -1)])
        let manager = NetworkGrantManager()
        var errors = 0
        manager.onError = { _, _ in errors += 1 }
        manager.start()
        XCTAssertTrue(waitUntil { manager.rules.isEmpty })
        XCTAssertEqual(errors, 0)
    }

    @Test func testFailureKeepsTheRecordReportsAnErrorAndRetries() {           // R-EXP-8
        shell.on("policy rm network", status: 1, error: "daemon down")
        sbxLs(["sb"])                                                    // サンドボックスは、ある
        writeRules([rule("r1", in: -1)])
        let manager = NetworkGrantManager()
        var errors: [String] = []
        manager.onError = { name, _ in errors.append(name) }
        manager.start()
        XCTAssertTrue(waitUntil { !errors.isEmpty })
        XCTAssertEqual(manager.rules.count, 1)                           // 消えるまで、記録は残る
        XCTAssertEqual(errors.first, "sb")
    }

    @Test func testRuleOfDeletedSandboxIsDropped() {                           // R-EXP-9
        shell.on("policy rm network", status: 1, error: "no such sandbox")
        sbxLs(["other"])                                                 // sb は、一覧に無い
        writeRules([rule("r1", in: -1)])
        let manager = NetworkGrantManager()
        manager.start()
        XCTAssertTrue(waitUntil { manager.rules.isEmpty })
    }

    @Test func testBrokenRecordFileIsKeptAside() throws {                      // R-EXP-12
        let url = tempDir.appendingPathComponent("timed-rules.json")
        try "{ broken".write(to: url, atomically: true, encoding: .utf8)
        _ = NetworkGrantManager()
        let names = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("timed-rules.json.broken-") })
    }

    @Test func testSameRuleIsNotRemovedTwiceAtTheSameTime() {                  // R-EXP-10
        var slow = true
        shell.dynamic = { command, _ in
            if command.contains("policy rm network") { if slow { Thread.sleep(forTimeInterval: 0.4) }; return CommandResult(status: 0, output: "", error: "") }
            return nil
        }
        writeRules([rule("r1", in: -1)])
        let manager = NetworkGrantManager()
        manager.start()
        manager.handleWake()
        manager.handleWake()
        XCTAssertTrue(waitUntil { manager.rules.isEmpty })
        slow = false
        XCTAssertEqual(shell.commands(containing: "policy rm network").count, 1)
    }

    @Test func testBrokenRecordFileIsTreatedAsEmpty() throws {                 // R-EXP-11
        try "{ broken".write(to: tempDir.appendingPathComponent("timed-rules.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(NetworkGrantManager().rules.count, 0)
    }
}
}
