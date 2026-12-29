import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// すべてのテストは、AllTests の中に入れて、1 つずつ、順番に、実行する（グローバルな状態を、差し替えるため）
extension AllTests {

// 要件 R-AAS-*: 「常に許可」の記録
final class AlwaysAllowStoreTests: SbxTestCase {
    @Test func testEmptyWhenNoFile() {                                 // R-AAS-1
        XCTAssertEqual(AlwaysAllowStore.load().count, 0)
        XCTAssertNil(AlwaysAllowStore.entry(sandbox: "s", profile: "p", role: "r"))
    }

    @Test func testAddAndFind() {                                      // R-AAS-2
        AlwaysAllowStore.add(sandbox: "s", profile: "p", role: "r", minutes: 60)
        let entry = AlwaysAllowStore.entry(sandbox: "s", profile: "p", role: "r")
        XCTAssertEqual(entry?.minutes, 60)
        XCTAssertNil(AlwaysAllowStore.entry(sandbox: "s", profile: "p", role: "other"))
        XCTAssertNil(AlwaysAllowStore.entry(sandbox: "s", profile: "other", role: "r"))
        XCTAssertNil(AlwaysAllowStore.entry(sandbox: "other", profile: "p", role: "r"))
    }

    @Test func testAddingSameCombinationDoesNotChangeMinutes() {       // R-AAS-3
        AlwaysAllowStore.add(sandbox: "s", profile: "p", role: "r", minutes: 60)
        AlwaysAllowStore.add(sandbox: "s", profile: "p", role: "r", minutes: 999)
        XCTAssertEqual(AlwaysAllowStore.load().count, 1)
        XCTAssertEqual(AlwaysAllowStore.load()[0].minutes, 60)
    }

    @Test func testSetMinutesChangesOnlyThatEntry() {                  // R-AAS-4
        AlwaysAllowStore.add(sandbox: "s", profile: "p1", role: "r", minutes: 60)
        AlwaysAllowStore.add(sandbox: "s", profile: "p2", role: "r", minutes: 60)
        let first = AlwaysAllowStore.entry(sandbox: "s", profile: "p1", role: "r")!
        AlwaysAllowStore.setMinutes(120, for: first)
        XCTAssertEqual(AlwaysAllowStore.entry(sandbox: "s", profile: "p1", role: "r")?.minutes, 120)
        XCTAssertEqual(AlwaysAllowStore.entry(sandbox: "s", profile: "p2", role: "r")?.minutes, 60)
    }

    @Test func testRemove() {                                          // R-AAS-5
        AlwaysAllowStore.add(sandbox: "s", profile: "p", role: "r", minutes: 60)
        AlwaysAllowStore.remove(AlwaysAllowStore.load()[0])
        XCTAssertEqual(AlwaysAllowStore.load().count, 0)
    }

    @Test func testPruneRemovesEntriesOfMissingSandboxesAndReturnsThem() {   // R-AAS-6
        AlwaysAllowStore.add(sandbox: "alive", profile: "p", role: "r", minutes: 60)
        AlwaysAllowStore.add(sandbox: "gone", profile: "p", role: "r", minutes: 60)
        let removed = AlwaysAllowStore.prune(existing: ["alive"])
        XCTAssertEqual(removed.map { $0.sandbox }, ["gone"])
        XCTAssertEqual(AlwaysAllowStore.load().map { $0.sandbox }, ["alive"])
    }

    @Test func testPruneKeepsFileWhenNothingToRemove() {               // R-AAS-7
        AlwaysAllowStore.add(sandbox: "alive", profile: "p", role: "r", minutes: 60)
        XCTAssertEqual(AlwaysAllowStore.prune(existing: ["alive"]).count, 0)
        XCTAssertEqual(AlwaysAllowStore.load().count, 1)
    }

    // 指摘（軽微）: 読めないファイルがあるとき、次の保存で、中身を、空で上書きしてしまわない
    @Test func testBrokenFileIsNotOverwrittenByLaterSave() throws {    // R-AAS-8
        try "{ broken".write(to: AlwaysAllowStore.url, atomically: true, encoding: .utf8)
        AlwaysAllowStore.add(sandbox: "s", profile: "p", role: "r", minutes: 60)
        let backup = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        // 壊れたファイルの内容は、どこかに残る（上書きで失われない）
        let contents = try backup.map { try String(contentsOf: tempDir.appendingPathComponent($0), encoding: .utf8) }
        XCTAssertTrue(contents.contains(where: { $0.contains("{ broken") }), "壊れた記録が、失われた")
    }
}
}
