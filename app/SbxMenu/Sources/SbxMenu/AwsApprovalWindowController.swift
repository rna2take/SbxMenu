import AppKit

enum AwsAnswer {
    case allow          // 入力した時間だけ許可
    case allowAlways    // このサンドボックスと、プロファイルと、ロールの組み合わせを、常に許可
    case deny
}

// 「サンドボックス X が、ロール Y の権限を、プロファイル Z として、求めています」の、承認ウィンドウ。
// 通信の承認と同じく、頼み 1 件につき、ウィンドウ 1 つ（ダイアログにせず、ほかを止めない）。
//
// 使う人の流れ: 読んで、たいていは、時間を変えずに「許可」（Enter でも押せる）。変えるときだけ、時間の欄を触る。
//   - 許可する時間は、値（整数）と、単位（分、時間、日）で、入力する。値の横の矢印で、1 ずつ増減できる
//   - 初期値は、Claude の希望。なければ、設定の既定。割り切れる、最も大きい単位で出す（120 分 → 2 時間）
//   - 入力が不正なときだけ、赤字で知らせて、「許可」を押せなくする
final class AwsApprovalWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let request: AwsRequest

    // 引数: 頼み、答え、許可の時間（分）、Claude へのメッセージ
    var onAnswer: ((AwsRequest, AwsAnswer, Int, String) -> Void)?
    var onClosedWithoutAnswer: ((AwsRequest) -> Void)?

    private static let stepperMax = 1_000_000.0

    private let window: NSWindow
    private let valueField = NSTextField(frame: NSRect(x: 120, y: 106, width: 64, height: 24))
    private let stepper = NSStepper(frame: NSRect(x: 188, y: 104, width: 19, height: 28))
    private let unitPopup = NSPopUpButton(frame: NSRect(x: 214, y: 105, width: 80, height: 26), pullsDown: false)
    private let errorLabel = NSTextField(labelWithString: "")
    private let noteField = NSTextField(frame: NSRect(x: 20, y: 146, width: 480, height: 24))
    private let allowButton = NSButton(title: "許可", target: nil, action: nil)
    private let defaultMinutes: Int
    private var finished = false

    init(request: AwsRequest, config: Config) {
        self.request = request
        self.defaultMinutes = config.defaultMinutes
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 300),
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
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 300))

        let message = "サンドボックス「\(request.sandbox)」の Claude が、\nロール「\(request.role)」の AWS の一時的な認証情報を、\nプロファイル「\(request.profile)」として、求めています。"
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = NSRect(x: 20, y: 206, width: 480, height: 70)
        label.isSelectable = true
        content.addSubview(label)

        let noteLabel = NSTextField(labelWithString: "Claude へのメッセージ（任意。拒否の理由、許可のときの注意など）:")
        noteLabel.frame = NSRect(x: 20, y: 176, width: 480, height: 20)
        content.addSubview(noteLabel)
        noteField.placeholderString = "例: 読み取りだけにしてください"
        content.addSubview(noteField)

        // 許可する時間: 値、増減の矢印、単位
        let timeLabel = NSTextField(labelWithString: "許可する時間:")
        timeLabel.frame = NSRect(x: 20, y: 110, width: 100, height: 20)
        content.addSubview(timeLabel)

        let initial = DurationUnit.split(minutes: request.minutes ?? defaultMinutes)
        valueField.stringValue = String(initial.value)
        valueField.alignment = .right
        valueField.delegate = self
        content.addSubview(valueField)

        stepper.minValue = 1
        stepper.maxValue = AwsApprovalWindowController.stepperMax
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepperChanged)
        content.addSubview(stepper)

        unitPopup.addItems(withTitles: DurationUnit.allCases.map { $0.title })
        if let index = DurationUnit.allCases.firstIndex(of: initial.unit) {
            unitPopup.selectItem(at: index)
        }
        unitPopup.target = self
        unitPopup.action = #selector(unitChanged)
        content.addSubview(unitPopup)

        errorLabel.frame = NSRect(x: 304, y: 110, width: 196, height: 20)
        errorLabel.textColor = .systemRed
        content.addSubview(errorLabel)

        // Claude の希望（あるときだけ）。決めるのは、ユーザー
        if let wished = request.minutes {
            let hint = NSTextField(labelWithString: "Claude の希望: \(DurationUnit.label(minutes: wished))")
            hint.frame = NSRect(x: 120, y: 82, width: 380, height: 18)
            hint.font = NSFont.systemFont(ofSize: 11)
            hint.textColor = .secondaryLabelColor
            content.addSubview(hint)
        }

        let denyButton = NSButton(title: "拒否", target: self, action: #selector(denyTapped))
        denyButton.frame = NSRect(x: 20, y: 20, width: 100, height: 32)
        content.addSubview(denyButton)

        let alwaysButton = NSButton(title: "常に許可", target: self, action: #selector(alwaysTapped))
        alwaysButton.frame = NSRect(x: 270, y: 20, width: 110, height: 32)
        content.addSubview(alwaysButton)

        // 「常に許可」の意味を、ボタンの上に書く。入力した時間ではなく、設定の既定の時間で、毎回、許可する
        let alwaysNote = NSTextField(
            wrappingLabelWithString: "「常に許可」は、同じ頼み（サンドボックス、プロファイル、ロールが同じ）を、今後、確認なしで、\(DurationUnit.label(minutes: defaultMinutes))ずつ、許可します。時間は、あとから、「AWS の認証情報の付与…」の表で、変えられます"
        )
        alwaysNote.frame = NSRect(x: 20, y: 54, width: 480, height: 28)
        alwaysNote.font = NSFont.systemFont(ofSize: 11)
        alwaysNote.textColor = .secondaryLabelColor
        content.addSubview(alwaysNote)

        allowButton.target = self
        allowButton.action = #selector(allowTapped)
        allowButton.frame = NSRect(x: 390, y: 20, width: 110, height: 32)
        allowButton.keyEquivalent = "\r"
        content.addSubview(allowButton)

        window.contentView = content
        refresh()
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        // 時間の欄ではなく、「許可」に、カーソルを置く（たいていは、時間を変えずに、許可するため）
        window.makeFirstResponder(allowButton)
        NSApp.activate(ignoringOtherApps: true)
    }

    // 頼みが取り下げられたとき（Claude の側が、待ちきれずに諦めたとき）、ウィンドウだけを閉じる
    func closeBecauseResolvedElsewhere() {
        finished = true
        window.close()
    }

    private var selectedUnit: DurationUnit {
        let index = unitPopup.indexOfSelectedItem
        return (index >= 0 && index < DurationUnit.allCases.count) ? DurationUnit.allCases[index] : .minute
    }

    // 入力された時間（分）。値が 1 以上の整数で、分に直しても、あふれないときだけ、有効
    private var enteredMinutes: Int? {
        let text = valueField.stringValue.trimmingCharacters(in: .whitespaces)
        guard let value = Int(text) else { return nil }
        return DurationUnit.minutes(value: value, unit: selectedUnit)
    }

    // 入力が不正なときだけ、赤字で知らせて、「許可」ボタンを、押せなくする。矢印の位置も、合わせる
    private func refresh() {
        if let value = Int(valueField.stringValue.trimmingCharacters(in: .whitespaces)) {
            stepper.doubleValue = min(max(Double(value), 1), AwsApprovalWindowController.stepperMax)
        }
        if enteredMinutes != nil {
            errorLabel.stringValue = ""
            allowButton.isEnabled = true
        } else {
            errorLabel.stringValue = "1 以上の整数を入力してください"
            allowButton.isEnabled = false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        refresh()
    }

    @objc private func stepperChanged() {
        valueField.stringValue = String(Int(stepper.doubleValue))
        refresh()
    }

    @objc private func unitChanged() {
        refresh()
    }

    @objc private func allowTapped() { finish(.allow) }
    @objc private func alwaysTapped() { finish(.allowAlways) }
    @objc private func denyTapped() { finish(.deny) }

    private func finish(_ answer: AwsAnswer) {
        // 「許可」は、入力が有効なときだけ押せる。「常に許可」は、設定の既定の時間
        let minutes: Int
        switch answer {
        case .allow:
            guard let entered = enteredMinutes else { return }
            minutes = entered
        case .allowAlways, .deny:
            minutes = defaultMinutes
        }
        finished = true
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
