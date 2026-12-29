import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-CFG-*: 設定ファイル（config.json）
final class ConfigTests: SbxTestCase {
    @Test func testDefaultsWhenOptionalKeysAreOmitted() throws {       // R-CFG-1
        writeConfig(#"{ "roles": [] }"#)
        let config = try Config.load()
        XCTAssertEqual(config.defaultMinutes, 60)
        XCTAssertEqual(config.minutesOptions, [15, 60, 480])
        XCTAssertNil(config.awsProfile)
        XCTAssertNil(config.awsRegion)
    }

    @Test func testExplicitValuesAreUsed() throws {                    // R-CFG-2
        writeConfig(SbxTestCase.sampleConfig)
        let config = try Config.load()
        XCTAssertEqual(config.roles.map { $0.name }, ["readonly", "write"])
        XCTAssertEqual(config.roles[1].durationSeconds, 900)
        XCTAssertEqual(config.awsRegion, "ap-northeast-1")
        XCTAssertEqual(config.defaultMinutes, 60)
    }

    @Test func testLoadFailsWhenFileIsMissing() {                      // R-CFG-3
        XCTAssertThrowsError(try Config.load())
    }

    @Test func testLoadFailsOnBrokenJSON() {                           // R-CFG-4
        writeConfig("{ not json")
        XCTAssertThrowsError(try Config.load())
    }

    @Test func testExampleConfigIsValidAndIsCreatedOnlyIfMissing() throws {   // R-CFG-5
        try Config.createExampleIfMissing()
        XCTAssertNoThrow(try Config.load())
        writeConfig(#"{ "roles": [] }"#)
        try Config.createExampleIfMissing()                      // 既存のファイルは、上書きしない
        XCTAssertEqual(try Config.load().roles.count, 0)
    }

    @Test func testApprovalTimeoutDefaultIs55Seconds() {               // R-CFG-6
        XCTAssertEqual(Config.approvalTimeout, 55)               // 設定ファイルが無い
        writeConfig(#"{ "roles": [] }"#)
        XCTAssertEqual(Config.approvalTimeout, 55)               // 省略
        writeConfig("{ not json")
        XCTAssertEqual(Config.approvalTimeout, 55)               // 読めない
    }

    @Test func testApprovalTimeoutFromConfigAndZeroMeansWaitForever() {   // R-CFG-7
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 20 }"#)
        XCTAssertEqual(Config.approvalTimeout, 20)
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": 0 }"#)
        XCTAssertEqual(Config.approvalTimeout, 0)
        writeConfig(#"{ "roles": [], "approvalTimeoutSeconds": -5 }"#)
        XCTAssertLessThanOrEqual(Config.approvalTimeout, 0)
    }

    @Test func testLabel() {                                           // R-CFG-8
        XCTAssertEqual(Config.label(minutes: 15), "15 分")
        XCTAssertEqual(Config.label(minutes: 60), "1 時間")
        XCTAssertEqual(Config.label(minutes: 480), "8 時間")
        XCTAssertEqual(Config.label(minutes: 90), "90 分")
    }
}
}
