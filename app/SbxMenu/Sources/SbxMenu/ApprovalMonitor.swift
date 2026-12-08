import Foundation

// sbx の承認待ちを、一定間隔で見張り、新しいものにウィンドウを出して、答えを sbx に返す。
// 今の sbx-approval-notify.sh と同じ動き:
//   - 承認待ち 1 件につきウィンドウ 1 つ。押した応答は、その 1 件にだけ適用する
//   - 一度ウィンドウを出した ID には、一覧に残っている間は、出し直さない
//   - 一覧から消えた ID は記録から消す。同じ ID の承認待ちがまた来たら、改めてウィンドウを出す
final class ApprovalMonitor {
    private let interval: TimeInterval = 3

    // 以下の状態は、メインスレッドだけで読み書きする
    private var timer: Timer?
    private var isFetching = false
    private var shownIds: Set<String> = []
    private var windows: [String: ApprovalWindowController] = [:]
    private var latestApprovals: [Approval] = []

    // ブロックされた時点で、自動で、ウィンドウを出すか。
    // 出さない（false）のが、既定。Claude が、MCP で頼んだときだけ、別のウィンドウが出る。
    // 承認待ちは、メニューバーの数に出る。メニューの「承認待ちを開く…」で、手動で開ける
    var autoShowWindows = false

    // メニューバーの表示を更新するための通知
    var onPendingCountChanged: ((Int) -> Void)?
    var onErrorChanged: ((String?) -> Void)?

    func start() {
        fetch()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.fetch()
        }
    }

    // MARK: - 承認待ちの取得

    private func fetch() {
        guard !isFetching else { return }
        isFetching = true

        DispatchQueue.global().async {
            let result = Shell.run("sbx policy approval ls --json")
            DispatchQueue.main.async {
                self.isFetching = false
                self.handleFetched(result)
            }
        }
    }

    private func handleFetched(_ result: CommandResult) {
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            if SbxLogin.isSignedOut(reason) {
                onErrorChanged?(SbxLogin.userMessage)
            } else {
                onErrorChanged?("sbx policy approval ls に失敗: \(reason)")
            }
            return
        }

        let approvals: [Approval]
        do {
            approvals = try Approval.parseList(result.output)
        } catch {
            onErrorChanged?("\(error)")
            return
        }
        onErrorChanged?(nil)

        let currentIds = Set(approvals.map { $0.id })

        // 一覧から消えた承認待ちの記録とウィンドウを片づける
        shownIds = shownIds.intersection(currentIds)
        for (id, controller) in windows where !currentIds.contains(id) {
            controller.closeBecauseResolvedElsewhere()
            windows.removeValue(forKey: id)
        }

        latestApprovals = approvals

        // 新しい承認待ちに、ウィンドウを出す（自動で出す設定のときだけ）
        if autoShowWindows {
            for approval in approvals where !shownIds.contains(approval.id) {
                shownIds.insert(approval.id)
                show(approval)
            }
        }

        onPendingCountChanged?(approvals.count)
    }

    // メニューの「承認待ちを開く…」から。今ある承認待ちのうち、ウィンドウが、まだ無いものを、開く
    func showPendingWindows() {
        for approval in latestApprovals where windows[approval.id] == nil {
            shownIds.insert(approval.id)
            show(approval)
        }
    }

    // MARK: - ウィンドウと応答

    private func show(_ approval: Approval) {
        let controller = ApprovalWindowController(approval: approval)

        controller.onAnswer = { [weak self] approval, answer in
            self?.windows.removeValue(forKey: approval.id)
            self?.respond(to: approval, with: answer)
        }
        controller.onClosedWithoutAnswer = { [weak self] approval in
            // 答えずに閉じた。承認待ちは sbx 側に残る。記録（shownIds）に残るので、ウィンドウは出し直さない
            self?.windows.removeValue(forKey: approval.id)
        }

        windows[approval.id] = controller
        controller.show()
    }

    private func respond(to approval: Approval, with answer: ApprovalAnswer) {
        // 許可: sbx が、そのサンドボックスの「ホスト名:ポート」に、許可ルールを作る
        // 拒否: 承認待ちを閉じるだけ（ルールは作られない）
        let option = (answer == .allow) ? "allow" : "dismiss"
        let command = "sbx policy approval respond \(Shell.quote(approval.id)) --option \(option)"

        DispatchQueue.global().async {
            let result = Shell.run(command)
            DispatchQueue.main.async {
                if result.status != 0 {
                    let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.onErrorChanged?("応答に失敗（\(approval.sandboxName) → \(approval.title)）: \(reason)")
                }
            }
        }
    }
}
