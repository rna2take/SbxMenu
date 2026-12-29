import Foundation
#if canImport(Darwin)
import Darwin
private let socketStream = SOCK_STREAM
#else
import Glibc
private let socketStream = Int32(SOCK_STREAM.rawValue)
#endif

// 本物の bind / listen / connect（Mac は Darwin、Linux は Glibc の同名の関数）
private func systemBind(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
    #if canImport(Darwin)
    return Darwin.bind(fd, address, length)
    #else
    return Glibc.bind(fd, address, length)
    #endif
}

private func systemListen(_ fd: Int32, _ backlog: Int32) -> Int32 {
    #if canImport(Darwin)
    return Darwin.listen(fd, backlog)
    #else
    return Glibc.listen(fd, backlog)
    #endif
}

private func systemConnect(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
    #if canImport(Darwin)
    return Darwin.connect(fd, address, length)
    #else
    return Glibc.connect(fd, address, length)
    #endif
}

// MCP サーバー（橋渡し。サンドボックスごとに別のプロセス）と、メニューバーのアプリの、通信口。
// Mac の中だけの、ソケット（Unix ドメインソケット）で、1 行 1 メッセージの JSON をやり取りする。
//
//   場所: ~/Library/Application Support/SbxMenu/app.sock
//   権限: 所有者（このユーザー）だけが、読み書きできる（0600）
//
// 橋渡し → アプリ（1 行）:
//   {"sandbox": "<名前>", "message": <MCP の JSON-RPC メッセージ>}
//   {"watch": true}                           （アプリの見張り。起動時刻を、1 回返して、接続を、つないだままにする）
// アプリ → 橋渡し（1 行）:
//   {"response": <JSON-RPC の返事>}           （通知には、response がない）
//   {"appStart": <アプリの起動時刻>}           （watch への返事）
enum LocalSocket {
    static var path: String {
        Config.directory.appendingPathComponent("app.sock").path
    }

    // 切れたソケットへの書き込みで、プロセスが落ちないようにする
    static func ignoreSigpipe() {
        signal(SIGPIPE, SIG_IGN)
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)   // 末尾の NUL を含む
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count <= capacity else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = byte }
            }
        }
        return addr
    }

    private static func withSockaddr<T>(_ addr: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    // アプリ側: 待ち受けを始める。失敗したら nil
    static func makeListener() -> Int32? {
        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        guard var addr = address(path) else { return nil }
        unlink(path)   // 前回の、残りを消す
        let fd = socket(AF_UNIX, socketStream, 0)
        guard fd >= 0 else { return nil }
        let bound = withSockaddr(&addr) { systemBind(fd, $0, $1) }
        guard bound == 0 else { close(fd); return nil }
        chmod(path, 0o600)
        guard systemListen(fd, 16) == 0 else { close(fd); return nil }
        return fd
    }

    // 橋渡し側: アプリに、つなぐ。アプリが動いていなければ nil
    static func connectToApp() -> Int32? {
        guard var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, socketStream, 0)
        guard fd >= 0 else { return nil }
        let result = withSockaddr(&addr) { systemConnect(fd, $0, $1) }
        guard result == 0 else { close(fd); return nil }
        return fd
    }

    // 1 行（改行まで）を読む。つながりが切れたときは、nil
    static func readLine(_ fd: Int32) -> String? {
        var data = Data()
        var byte: UInt8 = 0
        while true {
            let count = read(fd, &byte, 1)
            if count <= 0 { return data.isEmpty ? nil : String(data: data, encoding: .utf8) }
            if byte == 10 { return String(data: data, encoding: .utf8) }
            data.append(byte)
        }
    }

    static func writeLine(_ fd: Int32, _ text: String) -> Bool {
        let bytes = Array((text + "\n").utf8)
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if count <= 0 { return false }
            offset += count
        }
        return true
    }

    static func jsonLine(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func parse(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

// アプリ側の、待ち受け。つながりごとに、別のスレッドで、1 件を処理する
// （承認を待つ間も、ほかの呼び出しを、止めないため）
final class AppSocketServer {
    // アプリが、起動した時刻。橋渡しが、アプリの再起動に、気づくために使う
    static let startedAt = Date().timeIntervalSince1970

    private let lock = NSLock()
    private var listener: Int32?
    private var socketPath: String?          // 開始したときのパス（止めるときに、設定が変わっていても、同じものを消す）
    private var watchers: Set<Int32> = []   // 橋渡しの見張りの接続（止めるとき、切って、アプリの終了を、橋渡しに、伝える）

    // 待ち受けを始める。開けなかったときは false
    @discardableResult
    func start() -> Bool {
        LocalSocket.ignoreSigpipe()
        guard let listener = LocalSocket.makeListener() else {
            NSLog("SbxMenu: ソケットを開けませんでした（\(LocalSocket.path)）")
            return false
        }
        lock.lock(); self.listener = listener; socketPath = LocalSocket.path; lock.unlock()
        DispatchQueue.global().async {
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    break
                }
                DispatchQueue.global().async { self.serve(client) }
            }
        }
        return true
    }

    // 待ち受けを止めて、見張りの接続を、切る（アプリが、終了したときと、同じ状態になる）
    func stop() {
        lock.lock()
        let fd = listener
        listener = nil
        let open = watchers
        let path = socketPath
        socketPath = nil
        lock.unlock()
        if let fd = fd {
            shutdown(fd, Int32(SHUT_RDWR))
            close(fd)
        }
        for watcher in open { shutdown(watcher, Int32(SHUT_RDWR)) }
        if let path = path { unlink(path) }
    }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        guard let line = LocalSocket.readLine(fd), let envelope = LocalSocket.parse(line) else { return }

        var out: [String: Any] = [:]
        if envelope["watch"] != nil {
            // 橋渡しの見張り: 起動時刻を、1 回返して、接続を、つないだままにする（相手が、閉じるまで、待つ）。
            // アプリが、止まると、接続が、切れる。橋渡しは、それを、イベントとして、受け取る
            lock.lock(); watchers.insert(fd); lock.unlock()
            defer { lock.lock(); watchers.remove(fd); lock.unlock() }
            out["appStart"] = AppSocketServer.startedAt
            if let text = LocalSocket.jsonLine(out) {
                _ = LocalSocket.writeLine(fd, text)
            }
            var byte: UInt8 = 0
            while read(fd, &byte, 1) > 0 {}
            return
        } else if
            let sandbox = envelope["sandbox"] as? String,
            let message = envelope["message"] as? [String: Any]
        {
            // この呼び出しが来た = そのサンドボックスは、動いている。片づけ待ちを、消す機会にする
            DispatchQueue.main.async { ApprovalBridge.onSandboxActive?(sandbox) }
            if let response = McpHandler.respond(to: message, sandbox: sandbox) {
                out["response"] = response
            }
        } else {
            return
        }
        if let text = LocalSocket.jsonLine(out) {
            _ = LocalSocket.writeLine(fd, text)
        }
    }
}
