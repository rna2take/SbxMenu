import Foundation

// MCP サーバー（サンドボックスごとに、別のプロセス）と、メニューバーのアプリの間で、
// 「AWS の認証情報を頼む」「通信の許可を頼む」やり取りをするための、ファイルの置き場。
// Mac の ~/Library/Application Support/SbxMenu/requests/ にあり、サンドボックスとは共有されない。
//
//   頼み（AWS）:   <id>.request.json      （MCP サーバーが書く。アプリが読む）
//   頼み（通信）:  <id>.netrequest.json   （同上）
//   返事:          <id>.response.json     （アプリが書く。MCP サーバーが読む）

struct AwsRequest: Codable {
    let id: String
    let sandbox: String   // MCP サーバーの起動時の引数で決まる。Claude は、指定できない
    let role: String      // 設定ファイルの、ロールの名前
}

// 許可を頼む、通信の範囲（1 つ分）。Claude が指定する。許可するかは、ユーザーが決める
struct NetworkTarget: Codable {
    let host: String       // 「ホスト:ポート」。先頭が「*.」または「**.」の、ワイルドカードも、可
    let method: String?    // GET など。nil は、指定なし
    let path: String?      // /v1/** など。nil は、指定なし

    var hasHttpScope: Bool { method != nil || path != nil }

    // ホストの部分（ポートを除く）
    private var hostWithoutPort: String {
        if let colon = host.lastIndex(of: ":") { return String(host[..<colon]) }
        return host
    }

    // 画面と、Claude への返事に出す、表示
    var label: String {
        var text = host
        if hasHttpScope { text += "  \(method ?? "ANY") \(path ?? "/**")" }
        return text
    }

    // 範囲が、広いときの警告（ワイルドカードのとき）
    var warning: String? {
        let name = hostWithoutPort
        if name.hasPrefix("**.") {
            return "⚠ 「\(name)」は、\(name.dropFirst(3)) の、すべてのサブドメイン（何階層でも）を、含みます"
        }
        if name.hasPrefix("*.") {
            return "⚠ 「\(name)」は、\(name.dropFirst(2)) の、サブドメイン（1 階層）すべてを、含みます"
        }
        return nil
    }
}

struct NetworkRequest: Codable {
    let id: String
    let sandbox: String          // MCP サーバーの起動時の引数で決まる。Claude は、指定できない
    let targets: [NetworkTarget] // MCP サーバーが、形を確認して、ポートなどを補ったもの
}

struct AwsResponse: Codable {
    let allowed: Bool
    let message: String   // Claude に返す文章（鍵の値は、入れない）
}

enum RequestQueue {
    static var directory: URL {
        Config.directory.appendingPathComponent("requests")
    }

    private static func awsRequestURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).request.json")
    }

    private static func networkRequestURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).netrequest.json")
    }

    private static func responseURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).response.json")
    }

    private static func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    // MARK: - MCP サーバー側

    static func submit(sandbox: String, role: String) throws -> String {
        try prepareDirectory()
        let id = UUID().uuidString
        let data = try JSONEncoder().encode(AwsRequest(id: id, sandbox: sandbox, role: role))
        try data.write(to: awsRequestURL(id), options: .atomic)
        return id
    }

    static func submitNetwork(sandbox: String, targets: [NetworkTarget]) throws -> String {
        try prepareDirectory()
        let id = UUID().uuidString
        let data = try JSONEncoder().encode(NetworkRequest(id: id, sandbox: sandbox, targets: targets))
        try data.write(to: networkRequestURL(id), options: .atomic)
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
        try? FileManager.default.removeItem(at: awsRequestURL(id))
        try? FileManager.default.removeItem(at: networkRequestURL(id))
        try? FileManager.default.removeItem(at: responseURL(id))
    }

    // MARK: - アプリ側

    private static func files(withSuffix suffix: String) -> [URL] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        return files.filter { $0.lastPathComponent.hasSuffix(suffix) }
    }

    static func pendingRequests() -> [AwsRequest] {
        files(withSuffix: ".request.json").compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(AwsRequest.self, from: data)
        }
    }

    static func pendingNetworkRequests() -> [NetworkRequest] {
        files(withSuffix: ".netrequest.json").compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(NetworkRequest.self, from: data)
        }
    }

    static func respond(id: String, response: AwsResponse) {
        guard let data = try? JSONEncoder().encode(response) else { return }
        try? data.write(to: responseURL(id), options: .atomic)
    }
}
