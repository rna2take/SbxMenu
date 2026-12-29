import Foundation

// MCP の処理（McpHandler）と、承認の監視（AwsRequestMonitor、NetworkRequestMonitor）が、やり取りする型。
// 以前は、ファイルで頼みと返事を渡していたが、今は、アプリの中で、直接渡す

struct AwsRequest: Codable {
    let id: String
    let sandbox: String   // 橋渡しの起動時の引数で決まる。Claude は、指定できない
    let profile: String   // サンドボックスの中の、AWS のプロファイル名。Claude が、必ず、指定する（省略は、できない）
    let role: String      // 設定ファイルの、ロールの名前
    let minutes: Int?     // Claude の希望する、許可の時間（分）。承認ウィンドウの初期値になる。決めるのは、ユーザー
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
    let sandbox: String          // 橋渡しの起動時の引数で決まる。Claude は、指定できない
    let targets: [NetworkTarget] // 形を確認して、ポートなどを補ったもの
}

// 通信の承認ウィンドウに出す、本文。すべての宛先（と、ワイルドカードの警告）を、省略せずに、出す
enum NetworkApprovalText {
    static func message(for request: NetworkRequest) -> String {
        var lines: [String] = []
        for target in request.targets {
            lines.append("・\(target.label)")
            if let warning = target.warning { lines.append("    \(warning)") }
        }
        return "サンドボックス「\(request.sandbox)」の Claude が、\n次の通信（\(request.targets.count) 件）を、求めています。\n\n" + lines.joined(separator: "\n")
    }
}

struct AwsResponse: Codable {
    let allowed: Bool
    let message: String   // Claude に返す文章（鍵の値は、入れない）
}
