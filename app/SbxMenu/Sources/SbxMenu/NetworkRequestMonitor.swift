import Foundation

// Claude からの、「通信の許可を頼む」を、受ける（MCP の処理から、submit で渡される）。
// 頼みが来たら、承認ウィンドウを出す。許可されたら、sbx に、許可のルールを足して、
// そのあとで、Claude に返事をする。ユーザーが書いたメッセージは、返事に、付ける
final class NetworkRequestMonitor: NetworkApprovalSubmitting {
    private let grants: NetworkGrantManager

    // 以下の状態は、メインスレッドだけで読み書きする
    private var windows: [String: NetworkApprovalWindowController] = [:] {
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

    init(grants: NetworkGrantManager) {
        self.grants = grants
    }

    // 頼みを受けて、ウィンドウを出す。答えが決まったら、completion を呼ぶ
    func submit(_ request: NetworkRequest, completion: @escaping (AwsResponse) -> Void) {
        completions[request.id] = completion
        handle(request)
    }

    // メニューに並べる、答え待ちの頼み（id と表示名）
    var pendingItems: [(id: String, title: String)] {
        windows.map { id, controller in
            let hosts = controller.request.targets.map { $0.host }.joined(separator: "、")
            return (id, "通信: \(controller.request.sandbox)（\(hosts)）")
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
            let hosts = controller.request.targets.map { $0.host }.joined(separator: "、")
            onExpired?("通信: \(controller.request.sandbox)（\(hosts)）")
            RequestNotifier.shared.post(
                id: "expired-" + id,
                title: "通信の許可の頼みが、時間切れで取り下げられました",
                body: "サンドボックス「\(controller.request.sandbox)」の Claude の頼み（\(hosts)）。Claude の確認に、答えてください"
            )
        }
    }

    private func handle(_ request: NetworkRequest) {
        let controller = NetworkApprovalWindowController(request: request, config: try? Config.load())

        controller.onAnswer = { [weak self] request, allowed, minutes, note in
            self?.windows.removeValue(forKey: request.id)
            guard allowed else {
                self?.respond(request, allowed: false, "ユーザーが、拒否しました", note: note)
                return
            }
            self?.grants.grant(sandbox: request.sandbox, targets: request.targets, minutes: minutes) { message, error in
                if let error = error {
                    self?.respond(request, allowed: false, SbxLogin.claudeText("\(error)", fallback: "許可に失敗しました: \(error)"), note: note)
                } else {
                    self?.respond(request, allowed: true, message ?? "許可しました。もう一度、実行してください。", note: note)
                }
            }
        }
        controller.onClosedWithoutAnswer = { [weak self] request in
            // 答えずに閉じた。待たせずに、すぐに Claude へ返す（拒否と同じ扱い）
            self?.windows.removeValue(forKey: request.id)
            self?.respond(request, allowed: false, "ユーザーが、答えずに、承認ウィンドウを閉じました。必要なら、ユーザーに、もう一度頼むかを、確認してください", note: "")
        }
        // ウィンドウは、ここでは出さない。通知をクリックしたとき（bringToFront）に出す
        windows[request.id] = controller
        RequestNotifier.shared.post(
            id: request.id,
            title: "通信の許可の頼み",
            body: "サンドボックス「\(request.sandbox)」の Claude が、通信の許可を求めています"
        )
    }

    private func respond(_ request: NetworkRequest, allowed: Bool, _ message: String, note: String) {
        let response = AwsResponse(allowed: allowed, message: ResponseText.withNote(message, note: note))
        completions.removeValue(forKey: request.id)?(response)
    }
}

enum ResponseText {
    // ユーザーが書いたメッセージを、Claude への返事の末尾に付ける
    static func withNote(_ message: String, note: String) -> String {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return message }
        return message + "\nユーザーからのメッセージ: " + trimmed
    }
}
