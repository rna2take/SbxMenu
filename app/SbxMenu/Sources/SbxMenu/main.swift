import AppKit

// `--mcp --sandbox <名前>` を付けて起動したときは、メニューバーのアプリではなく、
// そのサンドボックス専用の MCP サーバーとして動く
let arguments = CommandLine.arguments

if arguments.contains("--mcp") {
    guard
        let index = arguments.firstIndex(of: "--sandbox"),
        index + 1 < arguments.count
    else {
        FileHandle.standardError.write(Data("--mcp には --sandbox <名前> が必要です\n".utf8))
        exit(2)
    }
    McpServer.run(sandbox: arguments[index + 1])
    exit(0)
}

// メニューバーだけに出るアプリ（Dock には出さない）
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
