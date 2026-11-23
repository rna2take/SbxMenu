import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "起動中…", action: nil, keyEquivalent: "")
    private let monitor = ApprovalMonitor()

    private var pendingCount = 0
    private var errorMessage: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "sbx"

        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu

        monitor.onPendingCountChanged = { [weak self] count in
            self?.pendingCount = count
            self?.updateDisplay()
        }
        monitor.onErrorChanged = { [weak self] message in
            self?.errorMessage = message
            self?.updateDisplay()
        }
        monitor.start()
    }

    private func updateDisplay() {
        if let message = errorMessage {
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

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
