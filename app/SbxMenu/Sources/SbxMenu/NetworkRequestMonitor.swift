import Foundation

// Claude からの、「通信の許可を頼む」を、見張る。
// 頼みが来たら、承認ウィンドウを出す。許可されたら、sbx に、許可のルールを足して、
// そのあとで、Claude に返事をする。ユーザーが書いたメッセージは、返事に、付ける
final class NetworkRequestMonitor {
    private let grants: NetworkGrantManager
    private var timer: Timer?

    // 以下の状態は、メインスレッドだけで読み書きする
    private var handledIds: Set<String> = []
    private var windows: [String: NetworkApprovalWindowController] = [:]

    init(grants: NetworkGrantManager) {
        self.grants = grants
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let requests = RequestQueue.pendingNetworkRequests()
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
        windows[request.id] = controller
        controller.show()
    }

    private func respond(_ request: NetworkRequest, allowed: Bool, _ message: String, note: String) {
        RequestQueue.respond(
            id: request.id,
            response: AwsResponse(allowed: allowed, message: ResponseText.withNote(message, note: note))
        )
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
