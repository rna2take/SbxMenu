import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-ENV-*: サンドボックスの中の AWS のプロファイル（credential_process）の書き込みと削除。
// サンドボックスの中で動くスクリプトを、ここでは、手元の bash で、一時フォルダを HOME にして、実際に動かす
final class SandboxEnvTests: SbxTestCase {
    let credentials = IssuedCredentials(
        accessKeyId: "TESTACCESSKEYID00000", secretAccessKey: "secret/value+x", sessionToken: "token=",
        expiration: Date(timeIntervalSince1970: 1_800_000_000)
    )

    var home: URL { tempDir.appendingPathComponent("home") }
    var configURL: URL { home.appendingPathComponent(".aws/config") }
    func jsonURL(_ profile: String) -> URL { home.appendingPathComponent(".aws/sbxmenu/\(profile).json") }

    override init() {
        super.init()
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    @discardableResult
    func run(_ script: String, input: String? = nil) -> (status: Int32, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let stdin = Pipe(); let stderr = Pipe()
        process.standardInput = stdin
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        try? process.run()
        if let input = input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: errorData, as: UTF8.self))
    }

    func write(_ profile: String, region: String? = nil, json: String = "{\"k\":1}") -> (status: Int32, error: String) {
        run(SandboxEnv.writeScript(profile: profile, region: region), input: json)
    }

    func config() -> String { (try? String(contentsOf: configURL, encoding: .utf8)) ?? "" }

    // --- プロファイル名

    @Test func testProfileNameValidation() {                                  // R-ENV-1
        for name in ["dev", "default", "a-b_c", String(repeating: "x", count: 32)] {
            XCTAssertTrue(SandboxEnv.isValidProfileName(name), name)
        }
        for name in ["", "a b", "a.b", "a/b", "a;b", "$(x)", "日本", String(repeating: "x", count: 33), "x\n", "\nx", "a\nb"] {
            XCTAssertFalse(SandboxEnv.isValidProfileName(name), name.debugDescription)   // 末尾の改行も、不可（指摘 9）
        }
    }

    // --- 鍵の JSON

    @Test func testCredentialJSONHasAwsCredentialProcessShape() throws {      // R-ENV-2
        let json = try JSONSerialization.jsonObject(with: Data(SandboxEnv.credentialJSON(credentials).utf8)) as? [String: Any]
        XCTAssertEqual(json?["Version"] as? Int, 1)
        XCTAssertEqual(json?["AccessKeyId"] as? String, "TESTACCESSKEYID00000")
        XCTAssertEqual(json?["SecretAccessKey"] as? String, "secret/value+x")
        XCTAssertEqual(json?["SessionToken"] as? String, "token=")
        XCTAssertEqual(json?["Expiration"] as? String, "2027-01-15T08:00:00Z")
    }

    // --- 書き込み

    @Test func testWriteCreatesJsonAndConfigBlock() {                         // R-ENV-3
        let result = write("dev", region: "ap-northeast-1", json: "{\"x\":1}")
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertEqual(try? String(contentsOf: jsonURL("dev"), encoding: .utf8), "{\"x\":1}")
        let text = config()
        XCTAssertTrue(text.contains("# >>> sbxmenu profile dev >>>"))
        XCTAssertTrue(text.contains("[profile dev]"))
        XCTAssertTrue(text.contains("credential_process = cat \(home.path)/.aws/sbxmenu/dev.json"))
        XCTAssertTrue(text.contains("region = ap-northeast-1"))
        XCTAssertTrue(text.contains("# <<< sbxmenu profile dev <<<"))
    }

    @Test func testWriteWithoutRegionWritesNoRegionLine() {                   // R-ENV-4
        _ = write("dev")
        XCTAssertFalse(config().contains("region"))
    }

    @Test func testDefaultProfileUsesDefaultHeader() {                        // R-ENV-5
        _ = write("default")
        XCTAssertTrue(config().contains("[default]"))
        XCTAssertFalse(config().contains("[profile default]"))
    }

    @Test func testJsonIsOwnerOnlyAndDirectoryIs700() throws {                // R-ENV-6
        _ = write("dev")
        let jsonMode = (try FileManager.default.attributesOfItem(atPath: jsonURL("dev").path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(jsonMode, 0o600)
        let dirMode = (try FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(".aws/sbxmenu").path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirMode, 0o700)
    }

    @Test func testOtherSettingsInConfigAreKept() throws {                    // R-ENV-7
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        try "[profile mine]\nregion = us-east-1\n".write(to: configURL, atomically: true, encoding: .utf8)
        _ = write("dev")
        XCTAssertTrue(config().contains("[profile mine]\nregion = us-east-1"))
        XCTAssertTrue(config().contains("[profile dev]"))
    }

    @Test func testRewritingReplacesOnlyOwnBlock() {                          // R-ENV-8
        _ = write("dev", region: "us-east-1")
        _ = write("dev", region: "ap-northeast-1")
        let text = config()
        XCTAssertEqual(text.components(separatedBy: "[profile dev]").count - 1, 1)
        XCTAssertTrue(text.contains("ap-northeast-1"))
        XCTAssertFalse(text.contains("us-east-1"))
    }

    @Test func testSeveralProfilesCoexist() {                                 // R-ENV-9
        _ = write("a"); _ = write("b")
        XCTAssertTrue(config().contains("[profile a]"))
        XCTAssertTrue(config().contains("[profile b]"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL("a").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL("b").path))
    }

    @Test func testForeignProfileWithSameNameIsNotOverwritten() throws {      // R-ENV-10
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        let original = "[profile dev]\naws_access_key_id = THEIRS\n"
        try original.write(to: configURL, atomically: true, encoding: .utf8)
        let result = write("dev")
        XCTAssertEqual(result.status, 3)
        XCTAssertTrue(result.error.contains("すでにあります"))
        XCTAssertEqual(config(), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL("dev").path))
    }

    @Test func testWriteProfileRejectsInvalidNameWithoutRunningAnything() {   // R-ENV-11
        XCTAssertThrowsError(try SandboxEnv.writeProfile(sandbox: "sb", profile: "a b", credentials: credentials, region: nil))
        XCTAssertThrowsError(try SandboxEnv.writeProfile(sandbox: "sb", profile: "x\n", credentials: credentials, region: nil))
        XCTAssertEqual(shell.allCommands.count, 0)
    }

    @Test func testWriteProfileSendsKeyViaStdinNotCommandLine() throws {      // R-ENV-12
        try SandboxEnv.writeProfile(sandbox: "box", profile: "dev", credentials: credentials, region: nil)
        let call = shell.allCommands.first ?? ""
        XCTAssertTrue(call.hasPrefix("sbx exec -i 'box' bash -c"))
        XCTAssertFalse(call.contains("secret/value+x"))
        XCTAssertFalse(call.contains("TESTACCESSKEYID00000"))
    }

    @Test func testWriteProfileReportsFailure() {                             // R-ENV-13
        shell.on("sbx exec", status: 1, error: "no such sandbox")
        XCTAssertThrowsError(try SandboxEnv.writeProfile(sandbox: "box", profile: "dev", credentials: credentials, region: nil)) {
            XCTAssertTrue("\($0)".contains("no such sandbox") || ($0 as? AppError)?.message.contains("no such sandbox") == true)
        }
    }

    // --- 削除

    @Test func testRemoveDeletesJsonAndOwnBlockOnly() throws {                // R-ENV-14
        _ = write("dev"); _ = write("keep")
        let result = run(SandboxEnv.removeScript(profile: "dev"))
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL("dev").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL("keep").path))
        XCTAssertFalse(config().contains("profile dev"))
        XCTAssertTrue(config().contains("[profile keep]"))
    }

    @Test func testRemoveWorksWhenNothingExists() {                           // R-ENV-15
        XCTAssertEqual(run(SandboxEnv.removeScript(profile: "dev")).status, 0)
    }

    @Test func testRemoveKeepsUserContentAroundTheBlock() throws {            // R-ENV-16
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        try "[profile before]\nregion = a\n".write(to: configURL, atomically: true, encoding: .utf8)
        _ = write("dev")
        var text = config(); text += "[profile after]\nregion = b\n"
        try text.write(to: configURL, atomically: true, encoding: .utf8)
        _ = run(SandboxEnv.removeScript(profile: "dev"))
        XCTAssertTrue(config().contains("[profile before]"))
        XCTAssertTrue(config().contains("[profile after]"))
    }

    // 指摘（軽微）: 終わりの目印が、なくなっていても、以降の、ユーザーの設定を、消さない
    @Test func testRemoveDoesNotEatTheRestOfTheFileWhenEndMarkerIsMissing() throws {   // R-ENV-17
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        let broken = """
        [profile before]
        region = a
        # >>> sbxmenu profile dev >>>
        [profile dev]
        credential_process = cat x
        [profile after]
        region = b
        """
        try broken.write(to: configURL, atomically: true, encoding: .utf8)
        _ = run(SandboxEnv.removeScript(profile: "dev"))
        XCTAssertTrue(config().contains("[profile after]"), "終わりの目印が無いと、以降が消える")
        XCTAssertTrue(config().contains("[profile before]"))
    }

    @Test func testWriteDoesNotEatTheRestOfTheFileWhenEndMarkerIsMissing() throws {    // R-ENV-18
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".aws"), withIntermediateDirectories: true)
        try "# >>> sbxmenu profile dev >>>\n[profile dev]\n[profile after]\nregion = b\n".write(to: configURL, atomically: true, encoding: .utf8)
        _ = write("dev")
        XCTAssertTrue(config().contains("[profile after]"))
    }

    @Test func testRemoveProfileIgnoresInvalidNameAndUsesNonInteractiveExec() throws {   // R-ENV-19
        try SandboxEnv.removeProfile(sandbox: "sb", profile: "bad name")
        XCTAssertEqual(shell.allCommands.count, 0)
        try SandboxEnv.removeProfile(sandbox: "box", profile: "dev")
        XCTAssertTrue(shell.allCommands.first?.hasPrefix("sbx exec 'box' bash -c") == true)
    }

    @Test func testRemoveProfileReportsFailure() {                            // R-ENV-20
        shell.on("sbx exec", status: 1, error: "nope")
        XCTAssertThrowsError(try SandboxEnv.removeProfile(sandbox: "box", profile: "dev"))
    }
}
}
