import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    let error: String
}

enum Shell {
    // ログインシェル経由で実行する。メニューバーのアプリは PATH が少ないため、
    // ターミナルと同じ PATH（sbx や aws の場所）を使えるようにする。
    //
    // input を渡すと、標準入力に書く（鍵などを、コマンドの引数に書かずに渡すため）。
    // 渡さないときは、標準入力を空にする。MCP サーバーとして動いているときに、
    // 子プロセスが、ゲートウェイからのメッセージ（親の標準入力）を、読んでしまわないようにするため
    static func run(_ command: String, input: String? = nil) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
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

        if let input = input {
            try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? inputPipe.fileHandleForWriting.close()
        }

        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return CommandResult(
            status: process.terminationStatus,
            output: String(decoding: outputData, as: UTF8.self),
            error: String(decoding: errorData, as: UTF8.self)
        )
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
