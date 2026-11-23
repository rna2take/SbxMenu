import Foundation

// MCP サーバー（標準入出力。1 行 1 メッセージの JSON-RPC）
//
// `SbxMenu --mcp --sandbox <名前>` で起動する。sbx の MCP ゲートウェイが、Mac 上で起動して、
// そのサンドボックスの Claude に、ツールを見せる。
//
// 他のサンドボックスの情報を見せない、他のサンドボックスの権限を頼めないための作り:
//   - 対象のサンドボックスは、起動時の引数（--sandbox）だけで決める
//   - ツールは、サンドボックスの名前を、引数に取らない（Claude が、別のサンドボックスを指定できないようにする）
enum McpServer {
    static let policyTool = "sbxmenu_policy_status"
    static let awsTool = "sbxmenu_request_aws_credentials"

    // 承認を待つ時間。Claude の側が、先に諦めないよう、長すぎない時間にする
    static let approvalTimeout: TimeInterval = 100

    static func run(sandbox: String) {
        while let line = readLine() {
            guard
                !line.isEmpty,
                let data = line.data(using: .utf8),
                let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            handle(message, sandbox: sandbox)
        }
    }

    private static func handle(_ message: [String: Any], sandbox: String) {
        guard let method = message["method"] as? String else { return }   // 応答は読み飛ばす
        let id = message["id"]                                            // 通知には id がない

        switch method {
        case "initialize":
            let params = message["params"] as? [String: Any]
            let version = params?["protocolVersion"] as? String ?? "2024-11-05"
            reply(id, [
                "protocolVersion": version,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "sbx-status", "version": "0.2.0"],
            ])

        case "ping":
            reply(id, [String: Any]())

        case "tools/list":
            reply(id, ["tools": tools(sandbox: sandbox)])

        case "tools/call":
            let params = message["params"] as? [String: Any]
            let name = params?["name"] as? String
            let arguments = params?["arguments"] as? [String: Any] ?? [:]
            switch name {
            case policyTool:
                callPolicyStatus(id, sandbox: sandbox)
            case awsTool:
                callRequestAwsCredentials(id, sandbox: sandbox, arguments: arguments)
            default:
                replyError(id, code: -32602, message: "未知のツールです: \(name ?? "(なし)")")
            }

        default:
            // 通知（id なし）には、返事をしない
            if id != nil {
                replyError(id, code: -32601, message: "未対応のメソッドです: \(method)")
            }
        }
    }

    // MARK: - ツールの一覧

    private static func tools(sandbox: String) -> [[String: Any]] {
        let roleNames = ((try? Config.load())?.roles.map { $0.name }) ?? []

        let policy: [String: Any] = [
            "name": policyTool,
            "description": "このサンドボックス（\(sandbox)）に適用されているポリシーの一覧を返す。許可されている宛先を知りたいときに使う。ほかのサンドボックスの情報は、返さない。",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ]

        let aws: [String: Any] = [
            "name": awsTool,
            "description": "このサンドボックス（\(sandbox)）で、AWS CLI や SDK を使うための、一時的な認証情報を頼む。Mac のアプリの画面で、ユーザーが、許可か拒否を決める。許可されると、このサンドボックスの環境変数（AWS_ACCESS_KEY_ID、AWS_SECRET_ACCESS_KEY、AWS_SESSION_TOKEN）が設定され、次に実行する Bash コマンドから使える。鍵の値は、返さない。期限の前に、自動で更新される。AWS を使う前に、まず、これを呼ぶ。使えるロール: \(roleNames.joined(separator: "、"))",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "role": [
                        "type": "string",
                        "description": "ロールの名前",
                        "enum": roleNames,
                    ] as [String: Any],
                ] as [String: Any],
                "required": ["role"],
            ] as [String: Any],
        ]

        return [policy, aws]
    }

    // MARK: - ツールの実行

    private static func callPolicyStatus(_ id: Any?, sandbox: String) {
        let result = Shell.run("sbx policy ls \(Shell.quote(sandbox)) --wide")
        let text = result.status == 0
            ? result.output
            : "sbx policy ls に失敗しました: \(result.error)"
        replyText(id, text, isError: result.status != 0)
    }

    private static func callRequestAwsCredentials(_ id: Any?, sandbox: String, arguments: [String: Any]) {
        guard let role = arguments["role"] as? String, !role.isEmpty else {
            replyText(id, "role を指定してください", isError: true)
            return
        }
        guard let config = try? Config.load(), config.roles.contains(where: { $0.name == role }) else {
            let names = ((try? Config.load())?.roles.map { $0.name }) ?? []
            replyText(id, "ロール「\(role)」は、設定にありません。使えるロール: \(names.joined(separator: "、"))", isError: true)
            return
        }

        let requestId: String
        do {
            requestId = try RequestQueue.submit(sandbox: sandbox, role: role)
        } catch {
            replyText(id, "頼みを、アプリに渡せませんでした: \(error)", isError: true)
            return
        }

        // ユーザーが、アプリの画面で、答えるまで待つ
        guard let response = RequestQueue.waitForResponse(id: requestId, timeout: approvalTimeout) else {
            replyText(
                id,
                "ユーザーの返事が、時間内（\(Int(approvalTimeout)) 秒）にありませんでした。アプリが動いているか、承認ウィンドウが出ているかを、ユーザーに確認してください。",
                isError: true
            )
            return
        }
        replyText(id, response.message, isError: !response.allowed)
    }

    // MARK: - 返事

    private static func replyText(_ id: Any?, _ text: String, isError: Bool) {
        reply(id, [
            "content": [["type": "text", "text": text]],
            "isError": isError,
        ])
    }

    private static func reply(_ id: Any?, _ result: [String: Any]) {
        guard let id = id else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func replyError(_ id: Any?, code: Int, message: String) {
        guard let id = id else { return }
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private static func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}
