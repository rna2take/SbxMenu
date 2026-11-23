import Foundation

// MCP サーバー（標準入出力。1 行 1 メッセージの JSON-RPC）
//
// `SbxMenu --mcp --sandbox <名前>` で起動する。sbx の MCP ゲートウェイが、Mac 上で起動して、
// そのサンドボックスの Claude に、ツールを見せる。
//
// 他のサンドボックスの情報を見せないための作り:
//   - 見せるサンドボックスは、起動時の引数（--sandbox）だけで決める
//   - ツールは、引数を受け取らない（Claude が、別のサンドボックスを指定できないようにする）
enum McpServer {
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
                "serverInfo": ["name": "sbx-status", "version": "0.1.0"],
            ])

        case "ping":
            reply(id, [String: Any]())

        case "tools/list":
            reply(id, ["tools": [[
                "name": "sbxmenu_policy_status",
                "description": "このサンドボックス（\(sandbox)）に適用されているポリシーの一覧を返す。許可されている宛先を知りたいときに使う。ほかのサンドボックスの情報は、返さない。",
                "inputSchema": ["type": "object", "properties": [String: Any]()],
            ] as [String: Any]]])

        case "tools/call":
            let params = message["params"] as? [String: Any]
            let name = params?["name"] as? String
            if name == "sbxmenu_policy_status" {
                let result = Shell.run("sbx policy ls \(Shell.quote(sandbox)) --wide")
                let text = result.status == 0
                    ? result.output
                    : "sbx policy ls に失敗しました: \(result.error)"
                reply(id, [
                    "content": [["type": "text", "text": text]],
                    "isError": result.status != 0,
                ])
            } else {
                replyError(id, code: -32602, message: "未知のツールです: \(name ?? "(なし)")")
            }

        default:
            // 通知（id なし）には、返事をしない
            if id != nil {
                replyError(id, code: -32601, message: "未対応のメソッドです: \(method)")
            }
        }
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
