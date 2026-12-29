import Foundation

// アプリが、二重に起動しないようにする（ロックファイル）。
// 2 つ目が、1 つ目の通信口（app.sock）を、奪って、1 つ目を、誰からも、届かない状態にしてしまうのを、防ぐ。
// ロックは、プロセスが終わる（落ちる、も含む）と、OS が、自動で外す
final class SingleInstance {
    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    // ロックを取る。すでに、ほかのプロセスが持っているときは nil
    static func acquire(in directory: URL, name: String = "app.lock") -> SingleInstance? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(name).path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        return SingleInstance(fd: fd)
    }

    // ロックを手放す（終了のとき。テストの後片づけ）
    func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit { release() }
}
