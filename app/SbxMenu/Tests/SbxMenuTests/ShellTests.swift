import Foundation
import XCTest
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 要件 R-SH-*: シェルの実行、クォート、ログアウトの判定
final class ShellTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Shell.runner = nil
        Shell.shellPath = "/bin/bash"
    }
    override func tearDown() {
        Shell.shellPath = "/bin/zsh"
        super.tearDown()
    }

    func testQuoteWrapsInSingleQuotes() {                        // R-SH-1
        XCTAssertEqual(Shell.quote("abc"), "'abc'")
        XCTAssertEqual(Shell.quote(""), "''")
    }

    func testQuoteEscapesSingleQuoteSoShellSeesOriginal() {      // R-SH-2
        for text in ["it's", "a'b'c", "$(echo x)", "`x`", "a b;c", "\"q\"", "a\\b", "新しい"] {
            let result = Shell.run("printf %s \(Shell.quote(text))")
            XCTAssertEqual(result.output, text, "入力: \(text)")
        }
    }

    func testRunCapturesStdoutStderrAndStatus() {                // R-SH-3
        let result = Shell.run("echo out; echo err >&2; exit 7")
        XCTAssertEqual(result.status, 7)
        XCTAssertEqual(result.output, "out\n")
        XCTAssertEqual(result.error, "err\n")
    }

    func testRunPassesInputToStdin() {                           // R-SH-4
        let result = Shell.run("cat", input: "secret-in-stdin")
        XCTAssertEqual(result.output, "secret-in-stdin")
    }

    func testRunWithoutInputGivesEmptyStdin() {                  // R-SH-5
        let result = Shell.run("cat")                            // 空の入力。親の標準入力を読まない
        XCTAssertEqual(result.output, "")
        XCTAssertEqual(result.status, 0)
    }

    func testRunnerOverrideIsUsedInsteadOfRealExecution() {      // R-SH-6
        Shell.runner = { command, input in CommandResult(status: 3, output: "fake:\(command):\(input ?? "-")", error: "") }
        defer { Shell.runner = nil }
        let result = Shell.run("anything", input: "in")
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.output, "fake:anything:in")
    }

    // 指摘 8: 標準エラーの出力が、パイプの容量（64KB）を超えても、止まらない
    func testRunDoesNotDeadlockOnLargeStderr() {                 // R-SH-7
        let finished = expectation(description: "finished")
        var result: CommandResult?
        DispatchQueue.global().async {
            result = Shell.run("head -c 300000 /dev/zero | tr '\\0' 'x' >&2; echo done")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 20)
        XCTAssertEqual(result?.output, "done\n")
        XCTAssertEqual(result?.error.count, 300000)
    }

    // 指摘 8: 標準出力と標準エラーの両方が大きくても、止まらない
    func testRunDoesNotDeadlockOnLargeStdoutAndStderr() {        // R-SH-8
        let finished = expectation(description: "finished")
        var result: CommandResult?
        DispatchQueue.global().async {
            result = Shell.run("(head -c 200000 /dev/zero | tr '\\0' 'e' >&2) & head -c 200000 /dev/zero | tr '\\0' 'o'; wait")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 20)
        XCTAssertEqual(result?.output.count, 200000)
        XCTAssertEqual(result?.error.count, 200000)
    }

    // 指摘 8: 応答しないコマンドで、呼び出し元が、止まったままにならない
    func testRunStopsACommandThatNeverFinishes() {                       // R-SH-10
        let started = Date()
        let result = Shell.run("sleep 30", timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertEqual(result.status, -2)
        XCTAssertTrue(result.error.contains("終わりませんでした"))
    }

    func testFastCommandsAreNotAffectedByTheTimeout() {                  // R-SH-11
        let result = Shell.run("echo ok", timeout: 5)
        XCTAssertEqual(result.output, "ok\n")
        XCTAssertEqual(result.status, 0)
    }

    func testRunReportsLaunchFailure() {                         // R-SH-9
        Shell.shellPath = "/nonexistent/shell"
        let result = Shell.run("echo x")
        XCTAssertEqual(result.status, -1)
        XCTAssertFalse(result.error.isEmpty)
    }
}

final class SbxLoginTests: XCTestCase {
    func testDetectsSignedOut() {                                // R-LOGIN-1
        XCTAssertTrue(SbxLogin.isSignedOut("error: not signed in to Docker"))
        XCTAssertTrue(SbxLogin.isSignedOut("Not Signed In"))
        XCTAssertFalse(SbxLogin.isSignedOut("some other error"))
        XCTAssertFalse(SbxLogin.isSignedOut(""))
    }

    func testClaudeTextReplacesReasonOnlyWhenSignedOut() {       // R-LOGIN-2
        XCTAssertEqual(SbxLogin.claudeText("not signed in", fallback: "x"), SbxLogin.claudeMessage)
        XCTAssertEqual(SbxLogin.claudeText("boom", fallback: "fallback text"), "fallback text")
    }

    func testMessagesTellToRunSbxLoginAndNotToRetry() {          // R-LOGIN-3
        XCTAssertTrue(SbxLogin.userMessage.contains("sbx login"))
        XCTAssertTrue(SbxLogin.claudeMessage.contains("sbx login"))
        XCTAssertTrue(SbxLogin.claudeMessage.contains("繰り返さず"))
    }
}
