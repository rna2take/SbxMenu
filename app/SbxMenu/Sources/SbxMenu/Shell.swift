import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    let error: String
}

// 別のスレッドで読んだ出力と、時間切れの印を、受け渡す箱（読み書きは、読み終わりを待ってから）
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var _output = Data()
    private var _error = Data()
    private var _timedOut = false
    var output: Data {
        get { lock.lock(); defer { lock.unlock() }; return _output }
        set { lock.lock(); _output = newValue; lock.unlock() }
    }
    var error: Data {
        get { lock.lock(); defer { lock.unlock() }; return _error }
        set { lock.lock(); _error = newValue; lock.unlock() }
    }
    var didTimeOut: Bool { lock.lock(); defer { lock.unlock() }; return _timedOut }
    func markTimedOut() { lock.lock(); _timedOut = true; lock.unlock() }
}

enum Shell {
    // テストでは、実際には実行せずに、決めた結果を返す関数に差し替える（本番では nil）。
    // 引数は、コマンドと、標準入力に渡す文字列
    static var runner: ((String, String?) -> CommandResult)?

    // コマンドを実行するシェル（テストを Linux で動かすときは、/bin/bash に差し替える）
    static var shellPath = "/bin/zsh"

    // ログインシェル経由で実行する。メニューバーのアプリは PATH が少ないため、
    // ターミナルと同じ PATH（sbx や aws の場所）を使えるようにする。
    //
    // input を渡すと、標準入力に書く（鍵などを、コマンドの引数に書かずに渡すため）。
    // 渡さないときは、標準入力を空にする。MCP サーバーとして動いているときに、
    // 子プロセスが、ゲートウェイからのメッセージ（親の標準入力）を、読んでしまわないようにするため
    // 実行できる最長の時間（秒）。過ぎたら、止める（sbx や aws が、応答しなくなったとき、呼び出し元が、止まったままにならないため）
    static let defaultTimeout: TimeInterval = 120

    static func run(_ command: String, input: String? = nil, timeout: TimeInterval = defaultTimeout) -> CommandResult {
        if let runner = runner { return runner(command, input) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shellPath)
        process.arguments = ["-l", "-c", command]

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardInput = (input != nil) ? inputPipe : FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: "", error: "\(error)")
        }

        // 標準入力に書く（子が読まなくても、止まらないように、別のスレッドで）
        if let input = input {
            DispatchQueue.global().async {
                try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? inputPipe.fileHandleForWriting.close()
            }
        }

        // 標準出力と標準エラーは、同時に読む（片方を読み終わるまで、もう片方を読まないと、
        // 子が、パイプの容量（64KB）を超えて書いたときに、お互いに待って、止まってしまう）
        let group = DispatchGroup()
        let collected = Collected()
        group.enter()
        DispatchQueue.global().async {
            collected.output = outputPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            collected.error = errorPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        // 時間切れ: 止める。子プロセスが、パイプを握ったままのときは、読み取りを、あきらめる
        if timeout > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning {
                    collected.markTimedOut()
                    process.terminate()
                }
            }
        }
        let limit: DispatchTime = timeout > 0 ? .now() + timeout + 5 : .distantFuture
        if group.wait(timeout: limit) == .timedOut {
            try? outputPipe.fileHandleForReading.close()
            try? errorPipe.fileHandleForReading.close()
            process.terminate()
            return CommandResult(status: -2, output: "", error: "コマンドが、\(Int(timeout)) 秒たっても、終わりませんでした（止めました）")
        }
        process.waitUntilExit()

        let outputText = String(decoding: collected.output, as: UTF8.self)
        let errorText = String(decoding: collected.error, as: UTF8.self)
        if collected.didTimeOut {
            return CommandResult(status: -2, output: outputText,
                                 error: "コマンドが、\(Int(timeout)) 秒たっても、終わりませんでした（止めました）\n" + errorText)
        }
        return CommandResult(status: process.terminationStatus, output: outputText, error: errorText)
    }

    // シェルに渡す文字列を、シングルクォートで囲む
    static func quote(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "'", with: "'\\''")
        return "'" + escaped + "'"
    }
}

// sbx が、Docker にサインインしていない（ログアウトされた）状態の判定と、その案内の文
enum SbxLogin {
    static func isSignedOut(_ text: String) -> Bool {
        text.lowercased().contains("not signed in")
    }

    // Mac の画面（メニューバー）に出す文
    static let userMessage = "sbx にログインしていません。Mac のターミナルで「sbx login」を実行してください（直らなければ「sbx daemon restart」）"

    // Claude に返す文。繰り返し試したり、回避したりしないようにする
    static let claudeMessage = "Mac の sbx が、ログアウトされています。ユーザーに、Mac のターミナルで「sbx login」を実行するよう頼んでください（直らなければ「sbx daemon restart」）。ログインされるまで、同じ操作を繰り返さず、回避も、しないでください"

    // 失敗の理由を、ログアウトなら案内の文に、置き換える
    static func claudeText(_ reason: String, fallback: String) -> String {
        isSignedOut(reason) ? claudeMessage : fallback
    }
}
