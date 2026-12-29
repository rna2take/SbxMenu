import AppKit

// 「サンドボックス X の Claude が、次の宛先への通信を、求めています」の、承認ウィンドウ。
// 宛先は、まとめて、1 つのウィンドウに出す（毎回、出るのを、減らすため）。
// ユーザーは、範囲を、狭められない（許可か拒否だけ）。代わりに、Claude への、メッセージを、書ける
final class NetworkApprovalWindowController: NSObject, NSWindowDelegate {
    let request: NetworkRequest

    // 引数: 頼み、許可か、許可の時間（nil は、ずっと）、Claude へのメッセージ
    var onAnswer: ((NetworkRequest, Bool, Int?, String) -> Void)?
    var onClosedWithoutAnswer: ((NetworkRequest) -> Void)?

    private let window: NSWindow
    private let minutesPopup = NSPopUpButton(frame: NSRect(x: 150, y: 76, width: 160, height: 26), pullsDown: false)
    private let noteField = NSTextField(frame: NSRect(x: 20, y: 116, width: 480, height: 24))
    private let options: [Int]
    private let defaultMinutes: Int
    private var finished = false

    init(request: NetworkRequest, config: Config?) {
        self.request = request
        self.options = config?.minutesOptions ?? [15, 60, 480]
        self.defaultMinutes = config?.defaultMinutes ?? 60
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
            styleWith: [.titled, .closable]
        )
        super.init()

        window.title = "通信の承認"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 380))

        // 宛先が多いとき（最大 10 件。警告の行も付く）も、見切れないよう、スクロールできる欄に出す
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 176, width: 480, height: 184))
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 184))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.string = NetworkApprovalText.message(for: request)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        scroll.documentView = textView
        content.addSubview(scroll)

        let noteLabel = NSTextField(labelWithString: "Claude へのメッセージ（任意。拒否の理由、許可のときの注意など）:")
        noteLabel.frame = NSRect(x: 20, y: 146, width: 480, height: 20)
        content.addSubview(noteLabel)
        noteField.placeholderString = "例: 今回は、このホストだけにしてください"
        content.addSubview(noteField)

        let timeLabel = NSTextField(labelWithString: "許可する時間:")
        timeLabel.frame = NSRect(x: 20, y: 80, width: 120, height: 20)
        content.addSubview(timeLabel)

        minutesPopup.addItems(withTitles: options.map { Config.label(minutes: $0) } + ["ずっと"])
        if let index = options.firstIndex(of: defaultMinutes) {
            minutesPopup.selectItem(at: index)
        }
        content.addSubview(minutesPopup)

        let denyButton = NSButton(title: "拒否", target: self, action: #selector(denyTapped))
        denyButton.frame = NSRect(x: 20, y: 20, width: 100, height: 32)
        content.addSubview(denyButton)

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

    // 頼みが取り下げられたとき、ウィンドウだけを閉じる
    func closeBecauseResolvedElsewhere() {
        finished = true
        window.close()
    }

    @objc private func allowTapped() {
        finished = true
        let index = minutesPopup.indexOfSelectedItem
        let minutes: Int? = (index >= 0 && index < options.count) ? options[index] : nil   // 最後の「ずっと」は nil
        let note = noteField.stringValue
        window.close()
        onAnswer?(request, true, minutes, note)
    }

    @objc private func denyTapped() {
        finished = true
        let note = noteField.stringValue
        window.close()
        onAnswer?(request, false, nil, note)
    }

    func windowWillClose(_ notification: Notification) {
        if !finished {
            finished = true
            onClosedWithoutAnswer?(request)
        }
    }
}

extension NSWindow {
    // 画面の、枠つきのウィンドウを、作る
    convenience init(contentRect: NSRect, styleWith styleMask: NSWindow.StyleMask) {
        self.init(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false)
    }
}
