import Foundation
import Testing

// XCTest の関数と、同じ形の、確認用の関数。Swift Testing の上で動く。
// （Xcode が入っていない Mac（コマンドラインツールだけ）でも、`swift test` が動くようにするため。
//   Swift Testing は、Swift の道具に、含まれている）
//
// 失敗は、呼び出した場所（ファイルと行）で、報告する

private func here(_ fileID: String, _ filePath: String, _ line: Int, _ column: Int) -> SourceLocation {
    SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
}

private func fail(_ text: String, _ message: String, _ at: SourceLocation) {
    Issue.record(Comment(rawValue: message.isEmpty ? text : "\(text) - \(message)"), sourceLocation: at)
}

func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                   fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do { if try !expression() { fail("XCTAssertTrue failed", message(), at) } }
    catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                    fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do { if try expression() { fail("XCTAssertFalse failed", message(), at) } }
    catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                  fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do {
        let x = try a(), y = try b()
        if x != y { fail("XCTAssertEqual failed: (\(x)) is not equal to (\(y))", message(), at) }
    } catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertEqual<T: FloatingPoint>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, accuracy: T, _ message: @autoclosure () -> String = "",
                                      fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do {
        let x = try a(), y = try b()
        if !(abs(x - y) <= accuracy) { fail("XCTAssertEqual failed: (\(x)) is not equal to (\(y)) +/- (\(accuracy))", message(), at) }
    } catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertNotEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                     fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do {
        let x = try a(), y = try b()
        if x == y { fail("XCTAssertNotEqual failed: (\(x)) is equal to (\(y))", message(), at) }
    } catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                  fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do { if let value = try expression() { fail("XCTAssertNil failed: \"\(value)\"", message(), at) } }
    catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertNotNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                     fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do { if try expression() == nil { fail("XCTAssertNotNil failed", message(), at) } }
    catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertLessThan<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                      fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do {
        let x = try a(), y = try b()
        if !(x < y) { fail("XCTAssertLessThan failed: (\(x)) is not less than (\(y))", message(), at) }
    } catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertLessThanOrEqual<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                             fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do {
        let x = try a(), y = try b()
        if !(x <= y) { fail("XCTAssertLessThanOrEqual failed: (\(x)) is not less than or equal to (\(y))", message(), at) }
    } catch { Issue.record(error, sourceLocation: at) }
}

func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                             fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column,
                             _ errorHandler: (Error) -> Void = { _ in }) {
    let at = here(fileID, filePath, line, column)
    do {
        _ = try expression()
        fail("XCTAssertThrowsError failed: did not throw an error", message(), at)
    } catch { errorHandler(error) }
}

func XCTAssertNoThrow<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                         fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
    let at = here(fileID, filePath, line, column)
    do { _ = try expression() }
    catch { fail("XCTAssertNoThrow failed: threw error \"\(error)\"", message(), at) }
}

// 別のスレッドの処理が、終わるのを待つ印（XCTest の expectation の代わり）
final class TestExpectation {
    let semaphore = DispatchSemaphore(value: 0)
    let description: String
    init(_ description: String) { self.description = description }
    func fulfill() { semaphore.signal() }
}

// すべてのテストの、親。テストは、グローバルな状態（Shell の差し替え、設定の保存先、承認の監視）を、
// 差し替えるため、**1 つずつ、順番に**、実行する。（.serialized は、中のすべての入れ子に、適用される）
@Suite(.serialized)
enum AllTests {}

// すべてのテストの、土台。
// アプリの処理は、DispatchQueue.main を使う。テストの本体は、メインスレッドでは動かさず（メインキューを、占めてしまうため）、
// 待つときは、sleep を繰り返す。メインキューは、Swift Testing を動かしているメインスレッドが、進める
class SbxBase {
    init() {}

    // 指定した時間、何もせずに、待つ（メインキューの処理は、別のスレッドが、進める）
    func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    func expectation(description: String) -> TestExpectation { TestExpectation(description) }

    func wait(for expectations: [TestExpectation], timeout: TimeInterval,
              fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) {
        for item in expectations where item.semaphore.wait(timeout: .now() + timeout) == .timedOut {
            fail("待ちが、\(Int(timeout)) 秒で、終わりませんでした", item.description, here(fileID, filePath, line, column))
        }
    }
}
