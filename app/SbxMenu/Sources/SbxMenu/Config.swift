import Foundation

struct RoleConfig: Codable {
    let name: String            // 画面と、MCP のツールで使う名前
    let arn: String             // IAM ロールの ARN
    let durationSeconds: Int?   // 鍵 1 つの期限（秒）。省略すると 3600。最小は 900
}

struct Config: Codable {
    let roles: [RoleConfig]
    let awsProfile: String?             // assume-role を呼ぶ側の AWS プロファイル。省略すると既定
    let awsRegion: String?              // サンドボックスに設定する AWS_REGION。省略すると設定しない
    let defaultGrantMinutes: Int?       // 「常に許可」のときの、付与の時間（分）。省略すると 60
    let grantMinutesOptions: [Int]?     // 承認ウィンドウで選べる、付与の時間（分）。省略すると 15, 60, 480
    let approvalTimeoutSeconds: Int?    // 承認を待つ時間（秒）。省略すると 55。過ぎると、頼みを取り下げる。0 以下は、待ち続ける

    // テストでは、一時フォルダに差し替える（本番では nil）
    static var directoryOverride: URL?

    static var directory: URL {
        if let override = directoryOverride { return override }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SbxMenu")
    }

    static var url: URL {
        directory.appendingPathComponent("config.json")
    }

    static let example = """
    {
      "roles": [
        { "name": "readonly", "arn": "arn:aws:iam::123456789012:role/agent-readonly", "durationSeconds": 3600 },
        { "name": "write", "arn": "arn:aws:iam::123456789012:role/agent-write", "durationSeconds": 900 }
      ],
      "awsProfile": null,
      "awsRegion": null,
      "defaultGrantMinutes": 60,
      "grantMinutesOptions": [15, 60, 480]
    }
    """

    static func load() throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AppError(message: "設定ファイルがありません: \(url.path)")
        }
        let data = try Data(contentsOf: url)
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            throw AppError(message: "設定ファイルを読めません: \(error)")
        }
    }

    // 設定ファイルがなければ、例を書き出す
    static func createExampleIfMissing() throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try example.write(to: url, atomically: true, encoding: .utf8)
    }

    var minutesOptions: [Int] { grantMinutesOptions ?? [15, 60, 480] }
    var defaultMinutes: Int { defaultGrantMinutes ?? 60 }

    // 承認を待つ時間（秒）。省略、または、設定ファイルを読めないときは、55 秒（Claude 側の呼び出しが、約 60 秒で切れるため、その少し前）。0 以下は、答えが来るまで待ち続ける
    static var approvalTimeout: TimeInterval {
        if let seconds = (try? load())?.approvalTimeoutSeconds { return TimeInterval(seconds) }
        return 55
    }

    // 時間の表示（15 分、1 時間、8 時間）
    static func label(minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 { return "\(minutes / 60) 時間" }
        return "\(minutes) 分"
    }
}
