import AppKit

// 「ブロックされた通信」の一覧の画面。sbx が持つ承認待ち（サンドボックスの通信が、ブロックされて、許可待ちになっているもの）。
// 定期的には、取りに行かない。画面を開いたとき、「更新」を押したときだけ、`sbx policy approval ls --json` を実行する。
// 各行の「許可」「拒否」で、`sbx policy approval respond` を実行する（拒否は、dismiss。拒否のルールは、作られない）
final class BlockedListWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let statusLabel = NSTextField(labelWithString: "")
    private let refreshButton = NSButton(title: "更新", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private var loading = false

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 460),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "ブロックされた通信（sbx の承認待ち）"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 480, height: 240)
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 460))

        statusLabel.frame = NSRect(x: 20, y: 424, width: 560, height: 20)
        statusLabel.autoresizingMask = [.width, .minYMargin]
        content.addSubview(statusLabel)

        refreshButton.frame = NSRect(x: 590, y: 418, width: 70, height: 28)
        refreshButton.autoresizingMask = [.minXMargin, .minYMargin]
        refreshButton.target = self
        refreshButton.action = #selector(refreshTapped)
        content.addSubview(refreshButton)

        scroll.frame = NSRect(x: 0, y: 0, width: 680, height: 410)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        // 上から、積む（行が、少ないときも、上に、詰まる）ように、上下を反転した、入れ物に、縦に並べる
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document

        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
        ])
        content.addSubview(scroll)
        window.contentView = content
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reload()
    }

    @objc private func refreshTapped() { reload() }

    // MARK: - 取得

    private func reload() {
        guard !loading else { return }
        loading = true
        refreshButton.isEnabled = false
        statusLabel.stringValue = "取得中…"
        DispatchQueue.global().async {
            let result = Shell.run("sbx policy approval ls --json")
            DispatchQueue.main.async {
                self.loading = false
                self.refreshButton.isEnabled = true
                self.apply(result)
            }
        }
    }

    private func apply(_ result: CommandResult) {
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            show(rows: [])
            statusLabel.stringValue = SbxLogin.isSignedOut(reason) ? SbxLogin.userMessage : "取得できませんでした: \(reason)"
            return
        }
        let approvals: [Approval]
        do {
            approvals = try Approval.parseList(result.output)
        } catch {
            show(rows: [])
            statusLabel.stringValue = "\(error)"
            return
        }
        show(rows: approvals)

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let time = formatter.string(from: Date())
        statusLabel.stringValue = approvals.isEmpty
            ? "ブロックされた通信は、ありません（\(time) に取得）"
            : "ブロックされた通信: \(approvals.count) 件（\(time) に取得）"
    }

    // MARK: - 行

    private func show(rows approvals: [Approval]) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for approval in approvals {
            let row = makeRow(approval)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func makeRow(_ approval: Approval) -> NSView {
        let detail = approval.detail.replacingOccurrences(of: "\n", with: " / ")
        let text = NSTextField(wrappingLabelWithString: "サンドボックス: \(approval.sandboxName)\n\(approval.title)\n\(detail)")
        text.isSelectable = true
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let allow = NSButton(title: "許可", target: self, action: #selector(allowTapped(_:)))
        allow.identifier = NSUserInterfaceItemIdentifier(approval.id)
        let deny = NSButton(title: "拒否", target: self, action: #selector(denyTapped(_:)))
        deny.identifier = NSUserInterfaceItemIdentifier(approval.id)

        // ボタンは、幅を固定して、行の右端に、そろえる。文字の欄が、残りの幅を、使う（文字の長さで、ボタンの位置が、ずれないように）
        for button in [allow, deny] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }

        let row = NSStackView(views: [text, allow, deny])
        row.orientation = .horizontal
        row.alignment = .top
        row.distribution = .fill
        row.spacing = 8
        return row
    }

    // MARK: - 答え

    @objc private func allowTapped(_ sender: NSButton) { answer(sender, option: "allow") }
    @objc private func denyTapped(_ sender: NSButton) { answer(sender, option: "dismiss") }

    private func answer(_ sender: NSButton, option: String) {
        guard let id = sender.identifier?.rawValue else { return }
        statusLabel.stringValue = "送信中…"
        DispatchQueue.global().async {
            let result = Shell.run("sbx policy approval respond \(Shell.quote(id)) --option \(option)")
            DispatchQueue.main.async {
                if result.status == 0 {
                    self.reload()
                } else {
                    let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusLabel.stringValue = SbxLogin.isSignedOut(reason) ? SbxLogin.userMessage : "応答に失敗しました: \(reason)"
                }
            }
        }
    }
}

// 上下を反転した入れ物（上から、積むため）
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
