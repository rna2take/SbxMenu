import Foundation

// Claude からの、「AWS の認証情報を頼む」を、受ける（MCP の処理から、submit で渡される）。
// 頼みが来たら、承認ウィンドウを出す（「常に許可」済みなら、出さずに許可する）。
// 許可されたら、鍵を発行して、サンドボックスに書き込み、そのあとで、Claude に返事をする
final class AwsRequestMonitor: AwsApprovalSubmitting {
    private let grants: GrantManager

    // 以下の状態は、メインスレッドだけで読み書きする
    private var windows: [String: AwsApprovalWindowController] = [:] {
        didSet {
            for id in Set(oldValue.keys).subtracting(windows.keys) { RequestNotifier.shared.remove(id: id) }
            onCountChanged?(windows.count)
        }
    }
    private var completions: [String: (AwsResponse) -> Void] = [:]

    // あなたの答えを待っている、承認ウィンドウの数。変わったときに、呼ばれる（メニューバーの件数に使う）
    var onCountChanged: ((Int) -> Void)?
    // 答えられないまま、取り下げた頼み（時間切れなど）。表示用の文を渡す
    var onExpired: ((String) -> Void)?
    var pendingCount: Int { windows.count }

    init(grants: GrantManager) {
        self.grants = grants
    }

    // 頼みを受けて、ウィンドウを出す（「常に許可」済みなら、出さずに許可する）。答えが決まったら、completion を呼ぶ
    func submit(_ request: AwsRequest, completion: @escaping (AwsResponse) -> Void) {
        completions[request.id] = completion
        handle(request)
    }

    // メニューに並べる、答え待ちの頼み（id と表示名）
    var pendingItems: [(id: String, title: String)] {
        windows.map { id, controller in
            (id, "AWS: \(controller.request.sandbox)（プロファイル \(controller.request.profile)）")
        }.sorted { $0.title < $1.title }
    }

    // 通知がクリックされたとき、その頼みのウィンドウを前面に出す
    func bringToFront(id: String) {
        windows[id]?.show()
    }

    // 頼みの取り下げ（Claude の側が、待ちきれずに諦めたとき）。ウィンドウだけを閉じる
    func cancel(id: String) {
        completions.removeValue(forKey: id)
        if let controller = windows.removeValue(forKey: id) {
            controller.closeBecauseResolvedElsewhere()
            // 答えられないまま取り下げた。ウィンドウと通知は消えるので、新しい通知で知らせる（残る）
            onExpired?("AWS: \(controller.request.sandbox)（プロファイル \(controller.request.profile)）")
            RequestNotifier.shared.post(
                id: "expired-" + id,
                title: "AWS の認証情報の頼みが、時間切れで取り下げられました",
                body: "サンドボックス「\(controller.request.sandbox)」の Claude の頼み（ロール \(controller.request.role)）。Claude の確認に、答えてください"
            )
        }
    }

    private func complete(_ id: String, _ response: AwsResponse) {
        completions.removeValue(forKey: id)?(response)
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

        if let entry = AlwaysAllowStore.entry(sandbox: request.sandbox, profile: request.profile, role: request.role) {
            execute(request, role: role, minutes: entry.minutes, config: config)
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
        // ウィンドウは、ここでは出さない。通知をクリックしたとき（bringToFront）に出す
        windows[request.id] = controller
        RequestNotifier.shared.post(
            id: request.id,
            title: "AWS の認証情報の頼み",
            body: "サンドボックス「\(request.sandbox)」の Claude が、ロール「\(request.role)」を求めています"
        )
    }

    private func execute(
        _ request: AwsRequest,
        role: RoleConfig,
        minutes: Int,
        config: Config,
        rememberAlways: Bool = false,
        note: String = ""
    ) {
        grants.grant(sandbox: request.sandbox, profile: request.profile, role: role, minutes: minutes, config: config) { error in
            if let error = error {
                self.deny(request, "付与に失敗しました（「常に許可」は、記憶していません）: \(error)", note: note)
            } else {
                if rememberAlways {
                    AlwaysAllowStore.add(sandbox: request.sandbox, profile: request.profile, role: request.role, minutes: minutes)
                }
                let message = "AWS の認証情報を付与しました（プロファイル: \(request.profile)、ロール: \(role.name)、\(Config.label(minutes: minutes))）。"
                    + "サンドボックスの ~/.aws/config に、プロファイル「\(request.profile)」が作られました。"
                    + "AWS CLI は、aws --profile \(request.profile) …、または、環境変数 AWS_PROFILE=\(request.profile) で、SDK は、AWS_PROFILE=\(request.profile) で、使えます。"
                    + "環境変数に、鍵は、出していません。期限の前に、自動で更新されます。鍵の値は、ここには返しません。"
                self.complete(
                    request.id,
                    AwsResponse(allowed: true, message: ResponseText.withNote(message, note: note))
                )
            }
        }
    }

    private func deny(_ request: AwsRequest, _ reason: String, note: String = "") {
        complete(
            request.id,
            AwsResponse(allowed: false, message: ResponseText.withNote(reason, note: note))
        )
    }
}
