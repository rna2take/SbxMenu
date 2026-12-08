import Foundation

// Claude からの、「AWS の認証情報を頼む」を、見張る。
// 頼みが来たら、承認ウィンドウを出す（「常に許可」済みなら、出さずに許可する）。
// 許可されたら、鍵を発行して、サンドボックスに書き込み、そのあとで、Claude に返事をする
final class AwsRequestMonitor {
    private let grants: GrantManager
    private var timer: Timer?

    // 以下の状態は、メインスレッドだけで読み書きする
    private var handledIds: Set<String> = []
    private var windows: [String: AwsApprovalWindowController] = [:]

    init(grants: GrantManager) {
        self.grants = grants
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let requests = RequestQueue.pendingRequests()
        let currentIds = Set(requests.map { $0.id })

        // 取り下げられた頼みの、ウィンドウを閉じる
        handledIds = handledIds.intersection(currentIds)
        for (id, controller) in windows where !currentIds.contains(id) {
            controller.closeBecauseResolvedElsewhere()
            windows.removeValue(forKey: id)
        }

        for request in requests where !handledIds.contains(request.id) {
            handledIds.insert(request.id)
            handle(request)
        }
    }

    private func handle(_ request: AwsRequest) {
        let config: Config
        do {
            config = try Config.load()
        } catch {
            deny(request, "アプリの設定ファイルを読めません: \(error)")
            return
        }
        guard let role = config.roles.first(where: { $0.name == request.role }) else {
            deny(request, "ロール「\(request.role)」は、アプリの設定にありません")
            return
        }

        if AlwaysAllowStore.contains(sandbox: request.sandbox, role: request.role) {
            execute(request, role: role, minutes: config.defaultMinutes, config: config)
            return
        }

        let controller = AwsApprovalWindowController(request: request, config: config)
        controller.onAnswer = { [weak self] request, answer, minutes, note in
            self?.windows.removeValue(forKey: request.id)
            switch answer {
            case .deny:
                self?.deny(request, "ユーザーが、拒否しました", note: note)
            case .allow:
                self?.execute(request, role: role, minutes: minutes, config: config, note: note)
            case .allowAlways:
                // 付与が成功したときだけ、記憶する（動かない付与を、常に許可にしないため）
                self?.execute(request, role: role, minutes: minutes, config: config, rememberAlways: true, note: note)
            }
        }
        controller.onClosedWithoutAnswer = { [weak self] request in
            // 答えずに閉じた。AWS の承認には、あとで別の場所で答える手段がないため、
            // 待たせずに、すぐに Claude へ返す（拒否と同じ扱い。記憶はしない）
            self?.windows.removeValue(forKey: request.id)
            self?.deny(request, "ユーザーが、答えずに、承認ウィンドウを閉じました。必要なら、ユーザーに、もう一度頼むかを、確認してください")
        }
        windows[request.id] = controller
        controller.show()
    }

    private func execute(
        _ request: AwsRequest,
        role: RoleConfig,
        minutes: Int,
        config: Config,
        rememberAlways: Bool = false,
        note: String = ""
    ) {
        grants.grant(sandbox: request.sandbox, role: role, minutes: minutes, config: config) { error in
            if let error = error {
                self.deny(request, "付与に失敗しました（「常に許可」は、記憶していません）: \(error)", note: note)
            } else {
                if rememberAlways {
                    AlwaysAllowStore.add(sandbox: request.sandbox, role: request.role)
                }
                let message = "AWS の認証情報を付与しました（ロール: \(role.name)、\(Config.label(minutes: minutes))）。"
                    + "このサンドボックスの環境変数 AWS_ACCESS_KEY_ID、AWS_SECRET_ACCESS_KEY、AWS_SESSION_TOKEN が設定されました。"
                    + "次に実行する Bash コマンドから、AWS CLI と SDK で使えます。"
                    + "期限の前に、自動で更新されます。鍵の値は、ここには返しません。"
                RequestQueue.respond(
                    id: request.id,
                    response: AwsResponse(allowed: true, message: ResponseText.withNote(message, note: note))
                )
            }
        }
    }

    private func deny(_ request: AwsRequest, _ reason: String, note: String = "") {
        RequestQueue.respond(
            id: request.id,
            response: AwsResponse(allowed: false, message: ResponseText.withNote(reason, note: note))
        )
    }
}
