import AppKit

enum AwsAnswer {
    case allow          // 選んだ時間だけ許可
    case allowAlways    // このサンドボックスと、このロールの組み合わせを、常に許可
    case deny
}

// 「サンドボックス X が、ロール Y の権限を求めています」の、承認ウィンドウ。
// 通信の承認と同じく、頼み 1 件につき、ウィンドウ 1 つ（ダイアログにせず、ほかを止めない）。
// ユーザーは、Claude への、メッセージを、書ける
final class AwsApprovalWindowController: NSObject, NSWindowDelegate {
    let request: AwsRequest

    // 引数: 頼み、答え、許可の時間（分）、Claude へのメッセージ
    var onAnswer: ((AwsRequest, AwsAnswer, Int, String) -> Void)?
    var onClosedWithoutAnswer: ((AwsRequest) -> Void)?

    private let window: NSWindow
    private let minutesPopup = NSPopUpButton(frame: NSRect(x: 150, y: 76, width: 160, height: 26), pullsDown: false)
    private let noteField = NSTextField(frame: NSRect(x: 20, y: 116, width: 480, height: 24))
    private let options: [Int]
    private let defaultMinutes: Int
    private var finished = false

    init(request: AwsRequest, config: Config) {
        self.request = request
        self.options = config.minutesOptions
        self.defaultMinutes = config.defaultMinutes
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 270),
            styleWith: [.titled, .closable]
        )
        super.init()

        window.title = "AWS の認証情報の承認"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 270))

        let message = "サンドボックス「\(request.sandbox)」の Claude が、\nロール「\(request.role)」の AWS の一時的な認証情報を、\nプロファイル「\(request.profile)」として、求めています。"
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = NSRect(x: 20, y: 176, width: 480, height: 70)
        label.isSelectable = true
        content.addSubview(label)

        let noteLabel = NSTextField(labelWithString: "Claude へのメッセージ（任意。拒否の理由、許可のときの注意など）:")
        noteLabel.frame = NSRect(x: 20, y: 146, width: 480, height: 20)
        content.addSubview(noteLabel)
        noteField.placeholderString = "例: 読み取りだけにしてください"
        content.addSubview(noteField)

        let timeLabel = NSTextField(labelWithString: "許可する時間:")
        timeLabel.frame = NSRect(x: 20, y: 80, width: 120, height: 20)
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
        let note = noteField.stringValue
        window.close()
        onAnswer?(request, answer, minutes, note)
    }

    func windowWillClose(_ notification: Notification) {
        if !finished {
            finished = true
            onClosedWithoutAnswer?(request)
        }
    }
}
