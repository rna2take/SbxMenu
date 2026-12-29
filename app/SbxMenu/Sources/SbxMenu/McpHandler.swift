import Foundation

// MCP の機能そのもの（ツールの一覧、説明文、各ツールの処理）。メニューバーのアプリの中で動く。
//
// sbx が起動する MCP サーバー（McpServer.swift）は、橋渡しだけをして、受け取ったメッセージを、
// ソケット（AppSocket.swift）で、このアプリに渡す。機能の変更は、アプリの再起動だけで、反映される。
//
// 他のサンドボックスの情報を見せない、他のサンドボックスの権限を頼めないための作り:
//   - 対象のサンドボックスは、橋渡しの起動時の引数（--sandbox）だけで決まり、橋渡しが、付けて渡す
//   - ツールは、サンドボックスの名前を、引数に取らない（Claude が、別のサンドボックスを指定できないようにする）
enum McpHandler {
    static let policyTool = "sbxmenu_policy_status"
    static let pendingTool = "sbxmenu_list_pending_network"
    static let awsTool = "sbxmenu_request_aws_credentials"
    static let networkTool = "sbxmenu_request_network_access"

    // Claude が希望できる、許可の時間（分）の上限（1 年）。極端に大きい値を、承認の画面に、出さないため
    static let maxWishedMinutes = 525_600

    // 承認を待つ時間（設定の approvalTimeoutSeconds。省略すると 55 秒）。
    // Claude の側が、先に諦めると、返事が届かないので、長くしすぎないこと
    static var approvalTimeout: TimeInterval { Config.approvalTimeout }

    // 1 件のメッセージを処理して、返事を返す（通知には、nil）。
    // ツールの処理は、承認を待つ間、スレッドを止める。呼ぶのは、メインスレッド以外から
    static func respond(to message: [String: Any], sandbox: String) -> [String: Any]? {
        // 以下の reply / replyError / send は、このスレッドの、置き場に、返事を入れる
        Thread.current.threadDictionary["mcpReply"] = nil
        handle(message, sandbox: sandbox)
        let result = Thread.current.threadDictionary["mcpReply"] as? [String: Any]
        Thread.current.threadDictionary["mcpReply"] = nil
        return result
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
                "capabilities": ["tools": ["listChanged": true]],
                "serverInfo": ["name": "sbx-status", "version": "0.2.0"],
                "instructions": instructions(sandbox: sandbox),
            ])

        case "ping":
            reply(id, [String: Any]())

        case "notifications/cancelled":
            // Claude が、呼び出しを取り消した。承認を待っているなら、その頼みを、すぐに取り下げる
            let params = message["params"] as? [String: Any]
            if let requestId = params?["requestId"] {
                ApprovalBridge.cancelRequest(key: ApprovalBridge.callKey(sandbox: sandbox, id: requestId))
            }

        case "tools/list":
            reply(id, ["tools": tools(sandbox: sandbox)])

        case "tools/call":
            let params = message["params"] as? [String: Any]
            let name = params?["name"] as? String
            let arguments = params?["arguments"] as? [String: Any] ?? [:]
            switch name {
            case policyTool:
                callPolicyStatus(id, sandbox: sandbox)
            case pendingTool:
                callListPendingNetwork(id, sandbox: sandbox)
            case awsTool:
                callRequestAwsCredentials(id, sandbox: sandbox, arguments: arguments)
            case networkTool:
                callRequestNetworkAccess(id, sandbox: sandbox, arguments: arguments)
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

    // MARK: - サーバーの説明（instructions）
    //
    // Claude Code は、セッションの開始時に、この説明を読む（上限 4,096 文字）。
    // 「いつ、このサーバーのツールを使うか」を、背景つきで、Claude に伝えるためのもの。
    // 存在するツールだけを案内する（まだ作っていないツールは、書かない）

    private static func instructions(sandbox: String) -> String {
        """
        このサーバーは、Docker Sandboxes（sbx）のサンドボックス「\(sandbox)」のために、登録された MCP サーバーです。Mac 上のアプリ（SbxMenu）が動かしています。
        あなたは、そのサンドボックスの中で動いている可能性があります（このサーバーは、確認できません）。

        【外への通信】
        サンドボックスの中では、許可されていない宛先への通信は、ブロックされます。HTTP 403 と、「Approval required for <ホスト>:<ポート>」で返ることがあります。
        - 通信が失敗したとき、または、ブロックされているか分からないときは、\(pendingTool) で、このサンドボックスの承認待ちを、確認する。載っている宛先は、ブロックされている。
        - ブロックされていたら、\(networkTool) で、その通信を、頼む。複数あれば、まとめて、1回で頼む。ユーザーが、Mac のアプリの画面で、許可（時間を選ぶ）か拒否を決める。許可されたら、もう一度、実行する。
        - 頼む範囲は、できるだけ狭くする。ホスト:ポートに加えて、HTTP のメソッドとパスで、狭められる（例: GET /repos/org/project/**）。ドメインのワイルドカード（*.example.com）は、本当に必要なときだけ使う。
        - ユーザーが、メッセージを、書くことがある。返事に、含まれるので、読んで、従う。
        - 今、このサンドボックスで許可されている宛先を知りたいときは、\(policyTool) を呼ぶ。
        - 拒否された、または、答えがなかったときは、ユーザーの承認なしに、別のホストを試すなどの回避は、しない。ユーザーに、確認する。

        【AWS を使うとき】
        AWS CLI や SDK で、AWS を使う前に、\(awsTool) を呼べる。プロファイル名（profile）と、ロール（role）の、両方を、必ず指定する。プロファイル名は、あなたが決める（英数字と - _ だけ、32 文字まで）。Mac のアプリで、ユーザーが、許可か拒否を決める（承認の画面に、プロファイル名も、出る）。
        - 許可されると、このサンドボックスの ~/.aws/config に、そのプロファイルが作られる。環境変数には、鍵は出ない。使うときは、aws --profile <プロファイル名> …、または、AWS_PROFILE=<プロファイル名> を付ける。プロファイル名を付けないコマンドには、この鍵は使われない（default を指定したときだけ、付けなくても、使われる）。
        - ロールが違えば、プロファイル名を分けて、頼む。同じプロファイル名で頼み直すと、そのプロファイルが、別のロールに、変わる。
        - 使う時間の見込みがあれば、minutes（分）で、希望を伝えられる。承認の画面の、初期値になる。決めるのは、ユーザー（変えられる）。
        - 鍵の値を、表示したり、ファイルや会話に書き出したりしない（ファイルを、cat などで、読まない）。
        - 拒否された、または、答えがなかったときは、別の方法で、鍵を取ろうとしない。ユーザーに、確認する。
        - 付与には、時間の上限がある。時間が過ぎると、プロファイルは消える。続けて使うときは、もう一度、呼ぶ。鍵は、期限の前に、自動で更新される（AWS CLI と SDK が、自分で読み直す）。
        - AWS の宛先（sts、s3 など）への通信も、ブロックされることがある。その場合は、上の、外への通信の手順に従う。

        【ツールがエラーを返したとき】
        「Mac のアプリが、動いていません」「sbx にログインしていません」などを返したら、ユーザーに、対応を頼む。同じ操作を、繰り返さない。
        """
    }

    // MARK: - ツールの一覧

    private static func tools(sandbox: String) -> [[String: Any]] {
        let roleNames = ((try? Config.load())?.roles.map { $0.name }) ?? []

        let policy: [String: Any] = [
            "name": policyTool,
            "description": "このサンドボックス（\(sandbox)）に適用されているポリシーの一覧を返す。許可されている宛先を知りたいときに使う。ほかのサンドボックスの情報は、返さない。",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ]

        // 設定を読めないときは、enum を付けない（空の enum は、どのロールも、選べなくなるため）
        var roleSchema: [String: Any] = ["type": "string", "description": "ロールの名前"]
        if !roleNames.isEmpty { roleSchema["enum"] = roleNames }

        let aws: [String: Any] = [
            "name": awsTool,
            "description": "このサンドボックス（\(sandbox)）で、AWS CLI や SDK を使うための、一時的な認証情報を頼む。プロファイル名と、ロールの、両方を、指定する（省略は、できない）。Mac のアプリの画面で、ユーザーが、許可か拒否を決める。許可されると、このサンドボックスの ~/.aws/config に、そのプロファイルが作られる。使うときは、aws --profile <プロファイル名> …、または、AWS_PROFILE=<プロファイル名>。鍵の値は、返さない。期限の前に、自動で更新される。AWS を使う前に、まず、これを呼ぶ。使えるロール: \(roleNames.joined(separator: "、"))",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "profile": [
                        "type": "string",
                        "description": "サンドボックスの中の、AWS のプロファイル名。あなたが決める。英数字と - _ だけ、32 文字まで。ロールが違えば、別の名前にする。例: readonly、dev-write",
                        "pattern": "^[A-Za-z0-9_-]{1,32}$",
                    ] as [String: Any],
                    "minutes": [
                        "type": "integer",
                        "minimum": 1,
                        "maximum": maxWishedMinutes,
                        "description": "希望する許可の時間（分）。省略できる。承認ウィンドウの、入力欄の初期値になる。決めるのは、ユーザー（変えられる）",
                    ] as [String: Any],
                    "role": roleSchema,
                ] as [String: Any],
                "required": ["profile", "role"],
            ] as [String: Any],
        ]

        let pending: [String: Any] = [
            "name": pendingTool,
            "description": "このサンドボックス（\(sandbox)）の、通信の承認待ちの一覧を返す。通信が、失敗したとき、または、ブロックされているか分からないときに、呼ぶ。載っている宛先は、ブロックされていて、ユーザーの承認を待っている。拒否されたものは、一覧から消える（もう一度、実行すれば、また載る）。ほかのサンドボックスの分は、返さない。",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ]

        let network: [String: Any] = [
            "name": networkTool,
            "description": "このサンドボックス（\(sandbox)）から、外への通信が、ブロックされたときに、その通信を、許可してほしいと、頼む。Mac のアプリの画面で、ユーザーが、許可（時間を選ぶ）か拒否を決め、メッセージを、書くことがある。許可の範囲は、ホスト:ポートを基本に、ドメインのワイルドカード（*.example.com は 1 階層、**.example.com は何階層でも）と、HTTP のメソッドとパスで、狭められる。できるだけ、狭い範囲で、頼む。複数は、まとめて、1回で、頼む（ウィンドウは、1つ）。許可されたら、もう一度、実行する。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "targets": [
                        "type": "array",
                        "minItems": 1,
                        "maxItems": 10,
                        "description": "頼む通信の一覧",
                        "items": [
                            "type": "object",
                            "properties": [
                                "host": [
                                    "type": "string",
                                    "description": "ホスト、または、ホスト:ポート（ポートを省略すると 443）。例: registry.npmjs.org、api.github.com:443、*.example.com",
                                ] as [String: Any],
                                "method": [
                                    "type": "string",
                                    "description": "HTTP のメソッド（GET、POST、PUT、PATCH、DELETE、HEAD、OPTIONS、ANY）。省略すると、指定なし",
                                ] as [String: Any],
                                "path": [
                                    "type": "string",
                                    "description": "HTTP のパス（/ で始める）。* は 1 階層、** は何階層でも。例: /v1/**、/repos/org/project/**。省略すると、指定なし",
                                ] as [String: Any],
                            ] as [String: Any],
                            "required": ["host"],
                        ] as [String: Any],
                    ] as [String: Any],
                ] as [String: Any],
                "required": ["targets"],
            ] as [String: Any],
        ]

        return [pending, network, policy, aws]
    }

    // MARK: - ツールの実行

    private static func callPolicyStatus(_ id: Any?, sandbox: String) {
        let result = Shell.run("sbx policy ls \(Shell.quote(sandbox)) --wide")
        let text = result.status == 0
            ? result.output
            : SbxLogin.claudeText(result.error, fallback: "sbx policy ls に失敗しました: \(result.error)")
        replyText(id, text, isError: result.status != 0)
    }

    // このサンドボックスの、通信の承認待ちだけを返す（ほかのサンドボックスの分は、返さない）
    private static func callListPendingNetwork(_ id: Any?, sandbox: String) {
        let result = Shell.run("sbx policy approval ls --json")
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            replyText(id, SbxLogin.claudeText(reason, fallback: "sbx policy approval ls に失敗しました: \(reason)"), isError: true)
            return
        }

        let approvals: [Approval]
        do {
            approvals = try Approval.parseList(result.output).filter { $0.sandboxName == sandbox }
        } catch {
            replyText(id, "承認待ちの一覧を読めませんでした: \(error)", isError: true)
            return
        }

        if approvals.isEmpty {
            replyText(id, "このサンドボックス（\(sandbox)）の、通信の承認待ちは、ありません。", isError: false)
            return
        }

        var lines = ["このサンドボックス（\(sandbox)）の、通信の承認待ち: \(approvals.count) 件"]
        for approval in approvals {
            let detail = approval.detail.replacingOccurrences(of: "\n", with: " / ")
            lines.append("- \(approval.title)（\(detail)）")
        }
        lines.append("承認は、ユーザーが、Mac のアプリの画面で行う。承認されたあとで、もう一度、実行する。")
        replyText(id, lines.joined(separator: "\n"), isError: false)
    }

    // 宛先の形を、確認して、ポートを補う。
    //   - 「ホスト」「ホスト:ポート」、または、先頭が「*.」「**.」のワイルドカード
    //   - ワイルドカードは、ドメインが、2 階層以上のときだけ（**.com や、全ホストは、受け付けない）
    private static func normalizeHost(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        // 各ラベル（. で区切った部分）は、英数字で始まり、英数字で終わる（途中は - も可）。末尾の改行は、通さない（\\z）
        let label = "[a-z0-9]([a-z0-9-]*[a-z0-9])?"
        let pattern = "^(\\*{1,2}\\.)?\(label)(\\.\(label))*(:[0-9]{1,5})?\\z"
        guard trimmed.range(of: pattern, options: .regularExpression) != nil else { return nil }

        var name = trimmed
        var port: String?
        if let colon = trimmed.lastIndex(of: ":") {
            name = String(trimmed[..<colon])
            let portText = String(trimmed[trimmed.index(after: colon)...])
            guard let number = Int(portText), (1...65535).contains(number) else { return nil }
            port = portText
        }

        if name.hasPrefix("*") {
            let domain = name.drop(while: { $0 == "*" }).dropFirst()   // 先頭の「*.」「**.」を除く
            guard domain.contains(".") else { return nil }               // 「**.com」のような、広すぎるものは、不可
        }
        return name + ":" + (port ?? "443")
    }

    private static let allowedMethods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "ANY"]

    private static func normalizeMethod(_ text: String) -> String? {
        let upper = text.trimmingCharacters(in: .whitespaces).uppercased()
        return allowedMethods.contains(upper) ? upper : nil
    }

    // パスは、/ で始まり、使える文字だけで、できていること
    private static func isValidPath(_ text: String) -> Bool {
        text.range(of: "^/[A-Za-z0-9._~!$&'()*+,;=:@%/-]*\\z", options: .regularExpression) != nil
    }

    // 引数から、頼む通信の一覧を、作る。形が、正しくないときは、理由を、返す
    private static func parseTargets(_ arguments: [String: Any]) -> (targets: [NetworkTarget], error: String?) {
        var raw: [[String: Any]] = []
        if let list = arguments["targets"] as? [[String: Any]] {
            raw = list
        } else if let hosts = arguments["hosts"] as? [String] {
            raw = hosts.map { ["host": $0] }   // 古い形（hosts だけ）も、受け付ける
        }
        guard !raw.isEmpty else { return ([], "targets に、頼む通信の一覧を、指定してください") }
        guard raw.count <= 10 else { return ([], "一度に頼める通信は、10 個までです") }

        var targets: [NetworkTarget] = []
        for item in raw {
            guard let hostText = item["host"] as? String, let host = normalizeHost(hostText) else {
                return ([], "host の形が、正しくありません: \(item["host"] ?? "(なし)")（「ホスト」「ホスト:ポート」、または、*.example.com の形。全ホストや、**.com のような、広すぎるものは、使えません）")
            }

            var method: String?
            if let methodText = item["method"] as? String, !methodText.isEmpty {
                guard let normalized = normalizeMethod(methodText) else {
                    return ([], "method が、正しくありません: \(methodText)（GET、POST、PUT、PATCH、DELETE、HEAD、OPTIONS、ANY のどれか）")
                }
                method = normalized
            }

            var path: String?
            if let pathText = item["path"] as? String, !pathText.isEmpty {
                guard isValidPath(pathText) else {
                    return ([], "path が、正しくありません: \(pathText)（/ で始めて、使える文字は、英数字と、._~!$&'()*+,;=:@%/- です）")
                }
                path = pathText
            }

            let target = NetworkTarget(host: host, method: method, path: path)
            if !targets.contains(where: { $0.label == target.label }) { targets.append(target) }
        }
        return (targets, nil)
    }

    private static func callRequestNetworkAccess(_ id: Any?, sandbox: String, arguments: [String: Any]) {
        let parsed = parseTargets(arguments)
        if let error = parsed.error {
            replyText(id, error, isError: true)
            return
        }

        let request = NetworkRequest(id: UUID().uuidString, sandbox: sandbox, targets: parsed.targets)
        let key = id.map { ApprovalBridge.callKey(sandbox: sandbox, id: $0) }
        guard let response = ApprovalBridge.requestNetwork(request, timeout: approvalTimeout, key: key) else {
            replyText(
                id,
                "ユーザーの返事が、時間内（\(Int(approvalTimeout)) 秒）にありませんでした。拒否されたのではありません。間に合わなかっただけの可能性があります。承認ウィンドウは、閉じました。もう一度頼むかを、ユーザーに確認してください（確認せずに、自分で頼み直さない）。",
                isError: true
            )
            return
        }
        replyText(id, response.message, isError: !response.allowed)
    }

    private static func callRequestAwsCredentials(_ id: Any?, sandbox: String, arguments: [String: Any]) {
        // プロファイル名は、必須。省略したときに、default などに、補わない
        guard let profile = arguments["profile"] as? String, !profile.isEmpty else {
            replyText(id, "profile（プロファイル名）を指定してください。英数字と - _ だけ、32 文字まで。省略は、できません", isError: true)
            return
        }
        guard SandboxEnv.isValidProfileName(profile) else {
            replyText(id, "profile の形が、正しくありません: \(profile)（英数字と - _ だけ、32 文字まで）", isError: true)
            return
        }
        guard let role = arguments["role"] as? String, !role.isEmpty else {
            replyText(id, "role を指定してください", isError: true)
            return
        }
        guard let config = try? Config.load(), config.roles.contains(where: { $0.name == role }) else {
            let names = ((try? Config.load())?.roles.map { $0.name }) ?? []
            replyText(id, "ロール「\(role)」は、設定にありません。使えるロール: \(names.joined(separator: "、"))", isError: true)
            return
        }

        // ユーザーが、アプリの画面で、答えるまで待つ
        // 希望の時間（分）は、任意。あるときは、1 以上の整数
        var wishedMinutes: Int?
        if let raw = arguments["minutes"], !(raw is NSNull) {
            guard let value = raw as? Int, value >= 1, value <= maxWishedMinutes else {
                replyText(id, "minutes は、1 以上 \(maxWishedMinutes) 以下の整数（分）で、指定してください: \(raw)", isError: true)
                return
            }
            wishedMinutes = value
        }
        let request = AwsRequest(id: UUID().uuidString, sandbox: sandbox, profile: profile, role: role, minutes: wishedMinutes)
        let key = id.map { ApprovalBridge.callKey(sandbox: sandbox, id: $0) }
        guard let response = ApprovalBridge.requestAws(request, timeout: approvalTimeout, key: key) else {
            replyText(
                id,
                "ユーザーの返事が、時間内（\(Int(approvalTimeout)) 秒）にありませんでした。拒否されたのではありません。間に合わなかっただけの可能性があります。承認ウィンドウは、閉じました。もう一度頼むかを、ユーザーに確認してください（確認せずに、自分で頼み直さない）。",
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
        Thread.current.threadDictionary["mcpReply"] = object
    }
}
