import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// AWS の鍵の付与のテスト用の部品
class GrantTestCase: SbxTestCase {
    let roleA = RoleConfig(name: "readonly", arn: "arn:aws:iam::123456789012:role/role-a", durationSeconds: 3600)
    let roleB = RoleConfig(name: "write", arn: "arn:aws:iam::123456789012:role/role-b", durationSeconds: 900)
    var sandboxStates: [String: String] = ["sb1": "running"]      // sbx ls の status
    var lsFails = false                                            // sbx ls が、失敗する
    var assumeDelay: TimeInterval = 0                              // assume-role が、遅い
    var delayOnlyRoleA = false                                     // 遅いのは、ロール A だけ
    var assumeFails = false
    var writeFails = false
    var keyLifetime: TimeInterval = 3600                           // 発行する鍵の、残り時間

    // 発行する鍵の値は、ロールごとに、区別できるようにする（KEY-A、KEY-B）
    override init() {
        super.init()
        writeConfig(SbxTestCase.sampleConfig)
        shell.dynamic = { [weak self] command, input in
            guard let self = self else { return nil }   // テストが終わったあとに、遅れて呼ばれても、落ちない
            if command.hasPrefix("sbx ls --json") {
                if self.lsFails { return CommandResult(status: 1, output: "", error: "daemon down") }
                let items = self.sandboxStates.sorted { $0.key < $1.key }
                    .map { #"{"name":"\#($0.key)","status":"\#($0.value)"}"# }.joined(separator: ",")
                return CommandResult(status: 0, output: "[\(items)]", error: "")
            }
            if command.contains("aws sts assume-role") {
                if self.assumeDelay > 0 && (!self.delayOnlyRoleA || command.contains("role-a")) {
                    Thread.sleep(forTimeInterval: self.assumeDelay)
                }
                if self.assumeFails { return CommandResult(status: 255, output: "", error: "AccessDenied") }
                let key = command.contains("role-b") ? "KEY-B" : "KEY-A"
                let expiration = ISO8601DateFormatter().string(from: Date().addingTimeInterval(self.keyLifetime))
                let json = #"{"Credentials":{"AccessKeyId":"\#(key)","SecretAccessKey":"SECRET-\#(key)","SessionToken":"TOKEN-\#(key)","Expiration":"\#(expiration)"}}"#
                return CommandResult(status: 0, output: json, error: "")
            }
            if command.hasPrefix("sbx exec -i") && self.writeFails {
                return CommandResult(status: 1, output: "", error: "exec failed")
            }
            return nil
        }
    }

    func writes() -> [(command: String, input: String?)] { shell.callsList.filter { $0.command.hasPrefix("sbx exec -i") } }
    func removals() -> [String] { shell.allCommands.filter { $0.hasPrefix("sbx exec '") && $0.contains("rm -f") } }
    func assumeCalls() -> [String] { shell.commands(containing: "aws sts assume-role") }

    func storedRecords() -> [GrantManager.Grant] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("aws-grants.json")) else { return [] }
        return (try? decoder.decode([GrantManager.Grant].self, from: data)) ?? []
    }

    func persist(_ grants: [GrantManager.Grant]) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(grants).write(to: tempDir.appendingPathComponent("aws-grants.json"))
    }

    func grant(_ sandbox: String = "sb1", _ profile: String = "dev", _ role: RoleConfig? = nil,
               until: TimeInterval = 3600, key: TimeInterval = 3600) -> GrantManager.Grant {
        GrantManager.Grant(sandbox: sandbox, profile: profile, role: role ?? roleA,
                           grantUntil: Date().addingTimeInterval(until), keyExpiration: Date().addingTimeInterval(key))
    }

    func doGrant(_ manager: GrantManager, _ sandbox: String = "sb1", _ profile: String = "dev",
                 _ role: RoleConfig? = nil, minutes: Int = 60) -> Error?? {
        var outcome: Error??
        manager.grant(sandbox: sandbox, profile: profile, role: role ?? roleA, minutes: minutes,
                      config: (try? Config.load())!) { outcome = .some($0) }
        waitUntil(timeout: 10) { outcome != nil }
        return outcome
    }
}

// 要件 R-KEY-*: 鍵の発行（assume-role）
final class GrantIssueTests: GrantTestCase {
    @Test func testAssumeRoleCommand() throws {                                // R-KEY-1
        _ = try GrantManager.issue(role: roleA, sandbox: "my-box", config: try Config.load(), remainingSeconds: 7200)
        let command = assumeCalls().first ?? ""
        XCTAssertTrue(command.contains("--role-arn 'arn:aws:iam::123456789012:role/role-a'"))
        XCTAssertTrue(command.contains("--role-session-name 'sbx-my-box'"))
        XCTAssertTrue(command.contains("--region 'ap-northeast-1'"))
        XCTAssertTrue(command.contains("--output json"))
        XCTAssertFalse(command.contains("--profile"))                    // awsProfile が null のとき
    }

    @Test func testCallerProfileIsPassedWhenConfigured() throws {              // R-KEY-2
        writeConfig(#"{ "roles": [], "awsProfile": "my-admin" }"#)
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200)
        XCTAssertTrue(assumeCalls().first?.contains("--profile 'my-admin'") == true)
    }

    @Test func testSessionNameIsSanitized() throws {                           // R-KEY-3
        _ = try GrantManager.issue(role: roleA, sandbox: "a b/c;d", config: try Config.load(), remainingSeconds: 7200)
        XCTAssertTrue(assumeCalls().first?.contains("--role-session-name 'sbx-a-b-c-d'") == true)
    }

    @Test func testDurationIsTheRolesDurationWhenGrantIsLongEnough() throws {   // R-KEY-4
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200)
        XCTAssertTrue(assumeCalls().first?.contains("--duration-seconds 3600") == true)
    }

    @Test func testDurationIsCutToRemainingGrantTimeButNotBelow900() throws {   // R-KEY-5
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 1200)
        XCTAssertTrue(assumeCalls().last?.contains("--duration-seconds 1200") == true)
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 100)
        XCTAssertTrue(assumeCalls().last?.contains("--duration-seconds 900") == true)
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: -50)
        XCTAssertTrue(assumeCalls().last?.contains("--duration-seconds 900") == true)
    }

    @Test func testDefaultRoleDurationIs3600() throws {                        // R-KEY-6
        let role = RoleConfig(name: "x", arn: "arn:aws:iam::123456789012:role/role-a", durationSeconds: nil)
        _ = try GrantManager.issue(role: role, sandbox: "b", config: try Config.load(), remainingSeconds: 99999)
        XCTAssertTrue(assumeCalls().last?.contains("--duration-seconds 3600") == true)
    }

    // 指摘 1: 付与の残り時間が、極端に大きくても、落ちない
    @Test func testHugeRemainingTimeDoesNotCrash() throws {                    // R-KEY-7
        for remaining in [1e12, 1e19, 1e300, Double.greatestFiniteMagnitude, Double.infinity] {
            _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: remaining)
            XCTAssertTrue(assumeCalls().last?.contains("--duration-seconds 3600") == true, "\(remaining)")
        }
    }

    @Test func testNaNRemainingTimeDoesNotCrash() throws {                     // R-KEY-8
        _ = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: Double.nan)
        XCTAssertNotNil(assumeCalls().last)
    }

    @Test func testParsesCredentialsAndFractionalExpiration() throws {         // R-KEY-9
        shell.dynamic = nil
        shell.on("aws sts assume-role", output: #"{"Credentials":{"AccessKeyId":"K","SecretAccessKey":"S","SessionToken":"T","Expiration":"2027-01-01T00:00:00.123Z"}}"#)
        let issued = try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200)
        XCTAssertEqual(issued.accessKeyId, "K")
        XCTAssertEqual(issued.secretAccessKey, "S")
        XCTAssertEqual(issued.sessionToken, "T")
        XCTAssertEqual(issued.expiration.timeIntervalSince1970, 1_798_761_600.123, accuracy: 0.01)
    }

    @Test func testAssumeRoleFailureIsAnErrorWithTheReason() {                 // R-KEY-10
        assumeFails = true
        XCTAssertThrowsError(try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200)) {
            XCTAssertTrue(($0 as? AppError)?.message.contains("AccessDenied") == true)
        }
    }

    @Test func testUnreadableOutputIsAnError() {                               // R-KEY-11
        shell.dynamic = nil
        shell.on("aws sts assume-role", output: "not json")
        XCTAssertThrowsError(try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200))
        shell.rules.removeAll()
        shell.on("aws sts assume-role", output: #"{"Credentials":{"AccessKeyId":"K"}}"#)
        XCTAssertThrowsError(try GrantManager.issue(role: roleA, sandbox: "b", config: try Config.load(), remainingSeconds: 7200))
    }
}
}
