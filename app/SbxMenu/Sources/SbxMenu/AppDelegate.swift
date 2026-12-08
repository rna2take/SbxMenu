import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "起動中…", action: nil, keyEquivalent: "")

    private let monitor = ApprovalMonitor()
    private let grants = GrantManager()
    private lazy var awsRequestMonitor = AwsRequestMonitor(grants: grants)
    private let networkGrants = NetworkGrantManager()
    private lazy var networkRequestMonitor = NetworkRequestMonitor(grants: networkGrants)
    private lazy var awsWindow = AwsWindowController(grants: grants)
    private let socketServer = AppSocketServer()

    private var pendingCount = 0
    private var approvalError: String?
    private var awsError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "sbx"

        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "承認待ちを開く…", #selector(openPendingWindows))
        addAction(to: menu, "AWS の認証情報の付与…", #selector(openAwsWindow))
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "診断: sbx ls の出力を表示", #selector(showSandboxDiagnostics))
        addAction(to: menu, "設定ファイルを開く", #selector(openConfig))
        menu.addItem(NSMenuItem.separator())
        addAction(to: menu, "終了", #selector(quit), key: "q")
        statusItem.menu = menu

        monitor.onPendingCountChanged = { [weak self] count in
            self?.pendingCount = count
            self?.updateDisplay()
        }
        monitor.onErrorChanged = { [weak self] message in
            self?.approvalError = message
            self?.updateDisplay()
        }
        monitor.start()

        grants.onError = { [weak self] name, error in
            self?.awsError = "AWS の鍵の更新に失敗（\(name)）: \(error)"
            self?.updateDisplay()
        }
        grants.startTimer()

        networkGrants.onError = { [weak self] name, error in
            self?.awsError = "通信の許可の取り消しに失敗（\(name)）: \(error)"
            self?.updateDisplay()
        }
        networkGrants.startTimer()

        // MCP の頼みを受ける（橋渡しのプロセスから、ソケットで届く）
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
        if let message = approvalError ?? awsError {
            statusItem.button?.title = "sbx ⚠"
            statusLine.title = message
        } else if pendingCount > 0 {
            statusItem.button?.title = "sbx \(pendingCount)"
            statusLine.title = "承認待ち: \(pendingCount) 件"
        } else {
            statusItem.button?.title = "sbx"
            statusLine.title = "承認待ちはありません"
        }
    }

    // MARK: - メニューの操作

    @objc private func openPendingWindows() {
        monitor.showPendingWindows()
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

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
