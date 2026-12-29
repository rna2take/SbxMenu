import Foundation
import Testing
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 呼ばれたコマンドの記録と、決めた結果を返す、Shell の偽物。
// ルールは、上から順に、最初に「コマンドに、この文字列が含まれる」ものを使う
final class FakeShell {
    struct Rule {
        let contains: String
        let result: CommandResult
    }
    private let lock = NSLock()
    private(set) var calls: [(command: String, input: String?)] = []
    var rules: [Rule] = []
    var fallback = CommandResult(status: 0, output: "", error: "")
    // コマンドごとに、結果を動的に決めたいとき
    var dynamic: ((String, String?) -> CommandResult?)?

    func on(_ contains: String, status: Int32 = 0, output: String = "", error: String = "") {
        rules.append(Rule(contains: contains, result: CommandResult(status: status, output: output, error: error)))
    }

    func install() {
        Shell.runner = { [self] command, input in
            lock.lock()
            calls.append((command, input))
            lock.unlock()
            if let result = dynamic?(command, input) { return result }
            if let rule = rules.first(where: { command.contains($0.contains) }) { return rule.result }
            return fallback
        }
    }

    func commands(containing text: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return calls.map { $0.command }.filter { $0.contains(text) }
    }
    var callsList: [(command: String, input: String?)] {
        lock.lock(); defer { lock.unlock() }
        return calls
    }
    var allCommands: [String] {
        lock.lock(); defer { lock.unlock() }
        return calls.map { $0.command }
    }
}

class SbxTestCase: SbxBase {
    var tempDir: URL!
    var shell: FakeShell!

    // すべてのグローバルな状態を、初期値に戻す。**各テストの開始時**に行う
    // （後片づけ（deinit）は、次のテストの開始と、重なることがあるため、頼らない）
    static func resetGlobals() {
        Shell.runner = nil
        Shell.shellPath = "/bin/zsh"
        Config.directoryOverride = nil
        ApprovalBridge.networkMonitor = nil
        ApprovalBridge.awsMonitor = nil
        ApprovalBridge.onSandboxActive = nil
    }

    override init() {
        super.init()
        SbxTestCase.resetGlobals()
        // Unix ソケットのパスの長さの上限（Mac は 104 文字）に収めるため、短い場所と名前にする
        tempDir = URL(fileURLWithPath: "/tmp").appendingPathComponent("sbxt-" + UUID().uuidString.prefix(8))
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        Config.directoryOverride = tempDir
        shell = FakeShell()
        shell.install()
    }

    // 自分が作った一時フォルダだけを、消す（グローバルな状態には、触れない）
    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // メインキューの処理（DispatchQueue.main.async）も、進めながら、条件が満たされるまで待つ
    @discardableResult
    func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            pause(0.01)
        }
        return condition()
    }

    // 設定ファイルを書く
    func writeConfig(_ json: String) {
        try? json.write(to: Config.url, atomically: true, encoding: .utf8)
    }

    static let sampleConfig = """
    {
      "roles": [
        { "name": "readonly", "arn": "arn:aws:iam::123456789012:role/agent-readonly", "durationSeconds": 3600 },
        { "name": "write", "arn": "arn:aws:iam::123456789012:role/agent-write", "durationSeconds": 900 }
      ],
      "awsProfile": null,
      "awsRegion": "ap-northeast-1",
      "defaultGrantMinutes": 60,
      "grantMinutesOptions": [15, 60, 480]
    }
    """
}
