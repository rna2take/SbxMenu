import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    let error: String
}

enum Shell {
    // ログインシェル経由で実行する。メニューバーのアプリは PATH が少ないため、
    // ターミナルと同じ PATH（sbx の場所）を使えるようにする
    static func run(_ command: String) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", command]

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: "", error: "\(error)")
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
