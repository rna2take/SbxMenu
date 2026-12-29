import Foundation

// MCP サーバー（橋渡し）。標準入出力で、1 行 1 メッセージの JSON-RPC を話す。
//
// `SbxMenu --mcp --sandbox <名前>` で起動する。sbx の MCP ゲートウェイが、Mac 上で起動して、
// そのサンドボックスの Claude と、つなぐ。
//
// このプロセスは、機能を持たない。受け取ったメッセージを、サンドボックスの名前を付けて、
// メニューバーのアプリに、ソケットで渡し、返ってきた返事を、そのまま返すだけ。
// ツールの一覧、説明文、各ツールの処理は、アプリ側（McpHandler）にある。
// そのため、機能を変えたときは、アプリを再起動するだけでよく、この橋渡しの、付け直しは要らない。
//
// サンドボックスの名前は、起動時の引数（--sandbox）だけで決まる。Claude は、指定も、変更もできない。
enum McpServer {
    static func run(sandbox: String) {
        let bridge = McpBridge(sandbox: sandbox) { text in
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
        }
        bridge.run()
    }
}

// 橋渡しの本体。標準入出力の代わりに、書き込み先を、差し替えられる（テストのため）
final class McpBridge {
    private let sandbox: String
    private let write: (String) -> Void

    // アプリが止まっている間の、再接続の間隔（秒）
    var retryInterval: TimeInterval = 5

    // 出力への書き込みを、直列にする（返事と、別スレッドからの通知が、混ざらないように）
    private let outputLock = NSLock()

    // アプリが動いているかの見張りの状態（印を消すのは、見張りだけ。メッセージの送信の成功では、消さない）
    private let stateLock = NSLock()
    private var appIsDown = false
    private var lastAppStart: Double?
    private var watchStopped = false
    private var watchFd: Int32?

    // 承認を待つ呼び出しが、あとのメッセージ（ping、一覧、別の呼び出し）を、止めないよう、メッセージごとに、別のスレッドで処理する
    private let queue = DispatchQueue(label: "sbxmenu.bridge", attributes: .concurrent)

    init(sandbox: String, write: @escaping (String) -> Void) {
        self.sandbox = sandbox
        self.write = write
    }

    // 入力の終わりまで、1 行ずつ読む
    func run() {
        LocalSocket.ignoreSigpipe()
        startWatching()
        while let line = readLine() {
            handle(line: line)
        }
        stopWatching()
    }

    // 1 行を、別のスレッドで処理する（すぐに戻る）
    func handle(line: String) {
        guard !line.isEmpty, let message = LocalSocket.parse(line) else { return }
        queue.async { self.process(message) }
    }

    // 1 件のメッセージを、アプリに渡して、返事を書く（返事が来るまで、待つ）
    func process(_ message: [String: Any]) {
        guard let reply = forward(message) else { return }
        switch reply {
        case .response(let response):
            if let response = response { send(response) }
        case .appDown:
            setAppDown(true)
            if let response = McpBridge.fallback(for: message) { send(response) }
        }
    }

    // MARK: - アプリに渡す

    private enum Forwarded {
        case response([String: Any]?)   // nil は、通知（返事なし）
        case appDown
    }

    private func forward(_ message: [String: Any]) -> Forwarded? {
        guard let fd = LocalSocket.connectToApp() else { return .appDown }
        defer { close(fd) }

        guard
            let text = LocalSocket.jsonLine(["sandbox": sandbox, "message": message]),
            LocalSocket.writeLine(fd, text),
            let line = LocalSocket.readLine(fd),
            let envelope = LocalSocket.parse(line)
        else { return .appDown }

        return .response(envelope["response"] as? [String: Any])
    }

    // MARK: - アプリが動いていないときの、代わりの返事

    static let downText = "Mac のメニューバーのアプリ（SbxMenu）が、動いていません。ユーザーに、アプリの起動を頼んでください。起動すると、このサーバーの機能が、使えるようになります。"

    static func fallback(for message: [String: Any]) -> [String: Any]? {
        guard let method = message["method"] as? String, let id = message["id"] else { return nil }

        let result: [String: Any]
        switch method {
        case "initialize":
            let params = message["params"] as? [String: Any]
            result = [
                "protocolVersion": params?["protocolVersion"] as? String ?? "2024-11-05",
                "capabilities": ["tools": ["listChanged": true]],
                "serverInfo": ["name": "sbx-status", "version": "0.3.0"],
                "instructions": downText,
            ]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": [[String: Any]]()]
        case "tools/call":
            result = ["content": [["type": "text", "text": downText]], "isError": true]
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "未対応のメソッドです: \(method)"]]
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    // MARK: - アプリの見張り（常時接続）
    //
    // アプリと、つなぎっぱなしにして、接続が、切れたこと（アプリの終了、再起動、落ちた）を、イベントとして、受け取る。
    // アプリが、動いている間は、定期的な処理は、ない。アプリが、止まっている間だけ、再接続を、試す（5 秒おき）。
    // アプリが、止まっていた状態から戻ったとき、または、再起動されたとき（機能が、変わったかもしれない）に、
    // Claude に、ツールの一覧が変わったことを、知らせる（tools/list_changed）

    private func setAppDown(_ down: Bool) {
        stateLock.lock()
        appIsDown = down
        stateLock.unlock()
    }

    private var isWatchStopped: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return watchStopped
    }

    private func setWatchFd(_ fd: Int32?) {
        stateLock.lock(); watchFd = fd; stateLock.unlock()
    }

    func startWatching() {
        let thread = Thread { [self] in
            while !isWatchStopped {
                if let fd = LocalSocket.connectToApp() {
                    setWatchFd(fd)
                    watch(fd)          // 切れるまで、ここで待つ
                    setWatchFd(nil)
                    close(fd)
                    setAppDown(true)   // 切れた（アプリが、止まった）
                    // すぐに、再接続を、試す（再起動が、速いとき、取りこぼさないため）
                    Thread.sleep(forTimeInterval: 0.02)
                    continue
                }
                setAppDown(true)
                // アプリが、止まっている間だけ、再接続を、試す（止められたら、すぐに終わる）
                var waited: TimeInterval = 0
                while waited < retryInterval && !isWatchStopped {
                    Thread.sleep(forTimeInterval: 0.05)
                    waited += 0.05
                }
            }
        }
        thread.start()
    }

    // 見張りを止める（入力が、終わったとき。テストの後片づけ）
    func stopWatching() {
        stateLock.lock()
        watchStopped = true
        let fd = watchFd
        stateLock.unlock()
        if let fd = fd { shutdown(fd, Int32(SHUT_RDWR)) }
    }

    // つないだ接続で、アプリの起動時刻を、受け取り、そのあとは、接続が、切れるまで、待つ
    private func watch(_ fd: Int32) {
        guard
            LocalSocket.writeLine(fd, "{\"watch\":true}"),
            let line = LocalSocket.readLine(fd),
            let envelope = LocalSocket.parse(line),
            let started = envelope["appStart"] as? Double
        else { return }

        stateLock.lock()
        let wasDown = appIsDown
        let previous = lastAppStart
        // 止まっていた状態から戻った、または、起動時刻が変わった（再起動された）
        let notify = wasDown || (previous != nil && previous != started)
        appIsDown = false
        lastAppStart = started
        stateLock.unlock()

        if notify {
            send(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"])
        }

        // アプリは、この接続に、何も送らない。接続が、切れる（read が 0 以下を返す）まで、待つ
        var byte: UInt8 = 0
        while read(fd, &byte, 1) > 0 {}
    }

    // MARK: - 出力

    private func send(_ object: [String: Any]) {
        guard let text = LocalSocket.jsonLine(object) else { return }
        outputLock.lock()
        write(text)
        outputLock.unlock()
    }
}
