import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "起動中…", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "ログイン時に自動起動", action: #selector(toggleLoginItem), keyEquivalent: "")

    private let grants = GrantManager()
    private lazy var awsRequestMonitor = AwsRequestMonitor(grants: grants)
    private let networkGrants = NetworkGrantManager()
    private lazy var networkRequestMonitor = NetworkRequestMonitor(grants: networkGrants)
    private lazy var awsWindow = AwsWindowController(grants: grants)
    private lazy var blockedWindow = BlockedListWindowController()
    private let socketServer = AppSocketServer()
    private var wakeObserver: NSObjectProtocol?
    private var singleInstance: SingleInstance?

    // あなたの答えを待っている、Claude の頼み（承認ウィンドウ）の数。頼みが来た、答えた、取り下げられたとき、に、イベントで変わる
    private static let pendingItemTag = 9001
    // 答えられないまま取り下げた頼み（時間切れなど）。メニューを開いて、閉じると、消える
    private var expired: [String] = []
    private var pendingCount = 0
    private var signInError: String?     // sbx がログアウトされているときの案内（メニューを開いたときに確認する）
    private var awsError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 二重に起動しない（2 つ目が、1 つ目の通信口を、奪ってしまうため）
        guard let instance = SingleInstance.acquire(in: Config.directory) else {
            TextDialog.show(
                title: "SbxMenu は、すでに動いています",
                text: "メニューバーに、すでに SbxMenu があります。二重には、起動できないため、この SbxMenu は、終了します。"
            )
            NSApp.terminate(nil)
            return
        }
        singleInstance = instance

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "sbx"

        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "ブロックされた通信を開く…", #selector(openBlockedList))
        addAction(to: menu, "AWS の認証情報の付与…", #selector(openAwsWindow))
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "診断: sbx ls の出力を表示", #selector(showSandboxDiagnostics))
        addAction(to: menu, "設定ファイルを開く", #selector(openConfig))
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "終了", #selector(quit), key: "q")
        menu.delegate = self
        statusItem.menu = menu
        updateLoginItem()

        // 件数: 承認ウィンドウが、開いている数（通信の許可と、AWS の鍵の、合計）
        let updateCount: (Int) -> Void = { [weak self] _ in
            guard let self = self else { return }
            self.pendingCount = self.awsRequestMonitor.pendingCount + self.networkRequestMonitor.pendingCount
            self.updateDisplay()
        }
        let onExpired: (String) -> Void = { [weak self] text in
            self?.expired.append(text)
            self?.updateDisplay()
        }
        awsRequestMonitor.onExpired = onExpired
        networkRequestMonitor.onExpired = onExpired
        awsRequestMonitor.onCountChanged = updateCount
        networkRequestMonitor.onCountChanged = updateCount

        // 通知: Claude の頼みを知らせる。クリックで、その承認ウィンドウを前面に出す
        RequestNotifier.shared.onClick = { [weak self] id in
            self?.awsRequestMonitor.bringToFront(id: id)
            self?.networkRequestMonitor.bringToFront(id: id)
        }
        RequestNotifier.shared.start()

        grants.onError = { [weak self] name, error in
            self?.awsError = "AWS の鍵の更新に失敗（\(name)）: \(error)"
            self?.updateDisplay()
        }
        // 存在しないサンドボックスの「常に許可」を消す（確実に読めたときだけ）
        DispatchQueue.global().async {
            if let existing = SandboxLister.existingNames() {
                _ = AlwaysAllowStore.prune(existing: existing)
            }
        }

        grants.start()

        networkGrants.onError = { [weak self] name, error in
            self?.awsError = "通信の許可の取り消しに失敗（\(name)）: \(error)"
            self?.updateDisplay()
        }
        networkGrants.start()

        // スリープから起きたとき、スリープの間に過ぎた期限を、すぐに処理する
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.grants.handleWake()
            self?.networkGrants.handleWake()
        }

        // MCP の頼みを受ける（橋渡しのプロセスから、ソケットで届く）
        ApprovalBridge.onSandboxActive = { [weak self] name in self?.grants.sandboxBecameActive(name) }
        ApprovalBridge.awsMonitor = awsRequestMonitor
        ApprovalBridge.networkMonitor = networkRequestMonitor
        socketServer.start()
    }

    private func addAction(to menu: NSMenu, _ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    // MARK: - メニューバーの表示

    private func updateDisplay() {
        // アイコン: sbx、⚠（エラー）、答え待ちの件数、⏱ と時間切れの件数（メニューを開いて、閉じるまで）。
        // エラーがあっても、件数と ⏱ は隠さない（頼みを見逃さないため）
        let error = signInError ?? awsError
        var title = "sbx"
        if error != nil { title += " ⚠" }
        if pendingCount > 0 { title += " \(pendingCount)" }
        if !expired.isEmpty { title += " ⏱\(expired.count)" }
        statusItem.button?.title = title

        if let message = error {
            statusLine.title = message
        } else {
            let expiredNote = expired.isEmpty ? "" : "（時間切れで取り下げた頼み: \(expired.count) 件）"
            statusLine.title = (pendingCount > 0 ? "許可待ち（Claude の頼み）: \(pendingCount) 件" : "許可待ちはありません") + expiredNote
        }
    }

    // MARK: - メニューの操作

    // ブロックされた通信（sbx の承認待ち）の一覧。開いたときだけ、取りに行く
    @objc private func openBlockedList() {
        blockedWindow.show()
    }

    @objc private func openAwsWindow() {
        awsError = nil
        updateDisplay()
        awsWindow.show()
    }

    @objc private func showSandboxDiagnostics() {
        DispatchQueue.global().async {
            let output = SandboxLister.rawOutput()
            DispatchQueue.main.async {
                TextDialog.show(title: "sbx ls --json の出力", text: output)
            }
        }
    }

    @objc private func openConfig() {
        do {
            try Config.createExampleIfMissing()
            NSWorkspace.shared.open(Config.url)
        } catch {
            TextDialog.show(title: "設定ファイルを開けません", text: "\(error)")
        }
    }

    // MARK: - ログイン時の自動起動（SMAppService.mainApp。macOS 13 以降）

    // メニューを開くたびに、状態を読み直す（システム設定で、変えられた場合に、合わせるため）
    func menuNeedsUpdate(_ menu: NSMenu) {
        updatePendingItems(in: menu)
        updateLoginItem()
        checkSignIn()
    }

    // 答えを待っている頼みを、メニューに並べる（押すと、その承認ウィンドウが前面に出る）
    private func updatePendingItems(in menu: NSMenu) {
        for item in menu.items where item.tag == AppDelegate.pendingItemTag { menu.removeItem(item) }
        let items = awsRequestMonitor.pendingItems.map { (id: $0.id, title: $0.title) }
            + networkRequestMonitor.pendingItems.map { (id: $0.id, title: $0.title) }
        var index = 1
        for entry in items {
            let item = NSMenuItem(title: "許可待ち: " + entry.title, action: #selector(openPending(_:)), keyEquivalent: "")
            item.target = self
            item.tag = AppDelegate.pendingItemTag
            item.representedObject = entry.id
            menu.insertItem(item, at: index)
            index += 1
        }
        for text in expired {
            let item = NSMenuItem(title: "時間切れで取り下げた頼み: " + text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.tag = AppDelegate.pendingItemTag
            menu.insertItem(item, at: index)
            index += 1
        }
    }

    // メニューを閉じたら、時間切れの表示を消す（メニューで、見たことになるため）
    func menuDidClose(_ menu: NSMenu) {
        guard !expired.isEmpty else { return }
        expired.removeAll()
        updateDisplay()
    }

    @objc private func openPending(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        awsRequestMonitor.bringToFront(id: id)
        networkRequestMonitor.bringToFront(id: id)
    }

    // sbx がログアウトされていないかを、メニューを開いたときに、確認する（定期的には、確認しない）
    private func checkSignIn() {
        DispatchQueue.global().async {
            let result = Shell.run("sbx ls -q")
            let signedOut = result.status != 0 && SbxLogin.isSignedOut(result.error)
            DispatchQueue.main.async {
                self.signInError = signedOut ? SbxLogin.userMessage : nil
                self.updateDisplay()
            }
        }
    }

    private func updateLoginItem() {
        switch SMAppService.mainApp.status {
        case .enabled:
            loginItem.state = .on
            loginItem.title = "ログイン時に自動起動"
        case .requiresApproval:
            loginItem.state = .mixed
            loginItem.title = "ログイン時に自動起動（システム設定で、許可が必要）"
        case .notRegistered, .notFound:
            loginItem.state = .off
            loginItem.title = "ログイン時に自動起動"
        @unknown default:
            loginItem.state = .off
            loginItem.title = "ログイン時に自動起動"
        }
    }

    // 登録済みなら解除、未登録なら登録、許可待ちなら、システム設定の、ログイン項目を開く
    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
            }
        } catch {
            TextDialog.show(
                title: "ログイン時の自動起動を、切り替えられません",
                text: "\(error)\n\n（.app ではなく、実行ファイルを直接動かしているときは、失敗する可能性があります）"
            )
        }
        updateLoginItem()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
