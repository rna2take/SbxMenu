import AppKit

// 選択とコピーができる、テキストの表示。エラーの内容などを、画面に出すために使う
enum TextDialog {
    static func show(title: String, text: String) {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 260))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 260))
        textView.isEditable = false
        textView.isSelectable = true
        textView.string = text
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        scroll.documentView = textView

        let alert = NSAlert()
        alert.messageText = title
        alert.accessoryView = scroll
        alert.addButton(withTitle: "閉じる")

        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
