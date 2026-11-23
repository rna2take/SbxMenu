import AppKit

enum ApprovalAnswer {
    case allow
    case deny
}

// 承認待ち 1 件につき、ウィンドウ 1 つ。
// ダイアログ（モーダル）にしないのは、1 件の確認待ちが、ほかの承認待ちを止めないようにするため
final class ApprovalWindowController: NSObject, NSWindowDelegate {
    let approval: Approval

    // ボタンが押されたとき
    var onAnswer: ((Approval, ApprovalAnswer) -> Void)?
    // 答えずに閉じられたとき（承認待ちは sbx 側に残る）
    var onClosedWithoutAnswer: ((Approval) -> Void)?

    private let window: NSWindow
    private var finished = false

    init(approval: Approval) {
        self.approval = approval
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 190),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "sbx 通信承認"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))

        let label = NSTextField(wrappingLabelWithString: approval.message)
        label.frame = NSRect(x: 20, y: 70, width: 440, height: 100)
        label.isSelectable = true
        content.addSubview(label)

        let denyButton = NSButton(title: "拒否", target: self, action: #selector(denyTapped))
        denyButton.frame = NSRect(x: 250, y: 20, width: 100, height: 32)
        content.addSubview(denyButton)

        let allowButton = NSButton(title: "許可", target: self, action: #selector(allowTapped))
        allowButton.frame = NSRect(x: 360, y: 20, width: 100, height: 32)
        allowButton.keyEquivalent = "\r"   // Enter で「許可」
        content.addSubview(allowButton)

        window.contentView = content
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // 別の場所（ターミナルなど）で応答されて、承認待ちが一覧から消えたとき、ウィンドウだけを閉じる
    func closeBecauseResolvedElsewhere() {
        finished = true
        window.close()
    }

    @objc private func allowTapped() {
        finish(with: .allow)
    }

    @objc private func denyTapped() {
        finish(with: .deny)
    }

    private func finish(with answer: ApprovalAnswer) {
        finished = true
        window.close()
        onAnswer?(approval, answer)
    }

    func windowWillClose(_ notification: Notification) {
        if !finished {
            finished = true
            onClosedWithoutAnswer?(approval)
        }
    }
}
