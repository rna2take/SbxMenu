import AppKit

// メニューバーだけに出るアプリ（Dock には出さない）
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
