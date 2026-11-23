import AppKit

enum AwsAnswer {
    case allow          // 選んだ時間だけ許可
    case allowAlways    // このサンドボックスと、このロールの組み合わせを、常に許可
    case deny
}

// 「サンドボックス X が、ロール Y の権限を求めています」の、承認ウィンドウ。
// 通信の承認と同じく、頼み 1 件につき、ウィンドウ 1 つ（ダイアログにせず、ほかを止めない）
final class AwsApprovalWindowController: NSObject, NSWindowDelegate {
    let request: AwsRequest

    var onAnswer: ((AwsRequest, AwsAnswer, Int) -> Void)?
    var onClosedWithoutAnswer: ((AwsRequest) -> Void)?

    private let window: NSWindow
    private let minutesPopup = NSPopUpButton(frame: NSRect(x: 150, y: 70, width: 160, height: 26), pullsDown: false)
    private let options: [Int]
    private let defaultMinutes: Int
    private var finished = false

    init(request: AwsRequest, config: Config) {
        self.request = request
        self.options = config.minutesOptions
        self.defaultMinutes = config.defaultMinutes
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "AWS の認証情報の承認"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 230))

        let message = "サンドボックス「\(request.sandbox)」の Claude が、\nロール「\(request.role)」の AWS の一時的な認証情報を、求めています。"
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = NSRect(x: 20, y: 120, width: 480, height: 90)
        label.isSelectable = true
        content.addSubview(label)

        let timeLabel = NSTextField(labelWithString: "許可する時間:")
        timeLabel.frame = NSRect(x: 20, y: 74, width: 120, height: 20)
        content.addSubview(timeLabel)

        minutesPopup.addItems(withTitles: options.map { Config.label(minutes: $0) })
        if let index = options.firstIndex(of: defaultMinutes) {
            minutesPopup.selectItem(at: index)
        }
        content.addSubview(minutesPopup)

        let denyButton = NSButton(title: "拒否", target: self, action: #selector(denyTapped))
        denyButton.frame = NSRect(x: 20, y: 20, width: 100, height: 32)
        content.addSubview(denyButton)

        let alwaysButton = NSButton(title: "常に許可", target: self, action: #selector(alwaysTapped))
        alwaysButton.frame = NSRect(x: 270, y: 20, width: 110, height: 32)
        content.addSubview(alwaysButton)

        let allowButton = NSButton(title: "許可", target: self, action: #selector(allowTapped))
        allowButton.frame = NSRect(x: 390, y: 20, width: 110, height: 32)
        allowButton.keyEquivalent = "\r"
        content.addSubview(allowButton)

        window.contentView = content
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // 頼みが取り下げられたとき（Claude の側が、待ちきれずに諦めたとき）、ウィンドウだけを閉じる
    func closeBecauseResolvedElsewhere() {
        finished = true
        window.close()
    }

    private var selectedMinutes: Int {
        let index = minutesPopup.indexOfSelectedItem
        return (index >= 0 && index < options.count) ? options[index] : defaultMinutes
    }

    @objc private func allowTapped() { finish(.allow) }
    @objc private func alwaysTapped() { finish(.allowAlways) }
    @objc private func denyTapped() { finish(.deny) }

    private func finish(_ answer: AwsAnswer) {
        finished = true
        let minutes = (answer == .allowAlways) ? defaultMinutes : selectedMinutes
        window.close()
        onAnswer?(request, answer, minutes)
    }

    func windowWillClose(_ notification: Notification) {
        if !finished {
            finished = true
            onClosedWithoutAnswer?(request)
        }
    }
}
