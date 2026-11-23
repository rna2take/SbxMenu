import Foundation

// MCP サーバー（サンドボックスごとに、別のプロセス）と、メニューバーのアプリの間で、
// 「AWS の認証情報を頼む」やり取りをするための、ファイルの置き場。
// Mac の ~/Library/Application Support/SbxMenu/requests/ にあり、サンドボックスとは共有されない。
//
//   頼み:   <id>.request.json   （MCP サーバーが書く。アプリが読む）
//   返事:   <id>.response.json  （アプリが書く。MCP サーバーが読む）

struct AwsRequest: Codable {
    let id: String
    let sandbox: String   // MCP サーバーの起動時の引数で決まる。Claude は、指定できない
    let role: String      // 設定ファイルの、ロールの名前
}

struct AwsResponse: Codable {
    let allowed: Bool
    let message: String   // Claude に返す文章（鍵の値は、入れない）
}

enum RequestQueue {
    static var directory: URL {
        Config.directory.appendingPathComponent("requests")
    }

    private static func requestURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).request.json")
    }

    private static func responseURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).response.json")
    }

    // MARK: - MCP サーバー側

    static func submit(sandbox: String, role: String) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let id = UUID().uuidString
        let data = try JSONEncoder().encode(AwsRequest(id: id, sandbox: sandbox, role: role))
        try data.write(to: requestURL(id), options: .atomic)
        return id
    }

    // 返事が来るまで待つ。時間切れのときは、頼みを取り下げて、nil を返す
    static func waitForResponse(id: String, timeout: TimeInterval) -> AwsResponse? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if
                let data = try? Data(contentsOf: responseURL(id)),
                let response = try? JSONDecoder().decode(AwsResponse.self, from: data)
            {
                remove(id)
                return response
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        remove(id)
        return nil
    }

    private static func remove(_ id: String) {
        try? FileManager.default.removeItem(at: requestURL(id))
        try? FileManager.default.removeItem(at: responseURL(id))
    }

    // MARK: - アプリ側

    static func pendingRequests() -> [AwsRequest] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }

        var requests: [AwsRequest] = []
        for url in files where url.lastPathComponent.hasSuffix(".request.json") {
            if
                let data = try? Data(contentsOf: url),
                let request = try? JSONDecoder().decode(AwsRequest.self, from: data)
            {
                requests.append(request)
            }
        }
        return requests
    }

    static func respond(id: String, response: AwsResponse) {
        guard let data = try? JSONEncoder().encode(response) else { return }
        try? data.write(to: responseURL(id), options: .atomic)
    }
}
