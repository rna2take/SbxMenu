import Foundation

// MCP の処理（承認を待つので、メインスレッド以外）から、承認の監視（メインスレッド）に、
// 頼みを渡して、ユーザーの答えが来るまで待つ。時間内に答えがなければ、頼みを取り下げて、nil を返す
// 承認の頼みを受ける側（本番は、承認ウィンドウを出す監視。テストでは、決めた答えを返す偽物）
protocol NetworkApprovalSubmitting: AnyObject {
    func submit(_ request: NetworkRequest, completion: @escaping (AwsResponse) -> Void)
    func cancel(id: String)
}

protocol AwsApprovalSubmitting: AnyObject {
    func submit(_ request: AwsRequest, completion: @escaping (AwsResponse) -> Void)
    func cancel(id: String)
}

enum ApprovalBridge {
    // アプリの起動時に、AppDelegate が、設定する（メインスレッドで）
    static var networkMonitor: NetworkApprovalSubmitting?
    static var awsMonitor: AwsApprovalSubmitting?

    // サンドボックスから、MCP の呼び出しが来たときの、通知（= そのサンドボックスは、動いている）。メインスレッドで呼ぶ
    static var onSandboxActive: ((String) -> Void)?

    private final class Box {
        let lock = NSLock()
        var value: AwsResponse?
        var cancelled = false
        func set(_ response: AwsResponse) { lock.lock(); value = response; lock.unlock() }
        func get() -> AwsResponse? { lock.lock(); defer { lock.unlock() }; return value }
        func markCancelled() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    // 答えを待っている呼び出し（キーは、サンドボックスと、MCP の呼び出しの id の組）。
    // Claude が、呼び出しを取り消した（notifications/cancelled）とき、その頼みを、すぐに取り下げるために使う
    private static let inflightLock = NSLock()
    private static var inflight: [String: () -> Void] = [:]

    // id の型も、キーに含める（数の 5 と、文字列の "5" は、別の呼び出し）
    static func callKey(sandbox: String, id: Any) -> String {
        let text: String
        if let number = id as? Int { text = "i:\(number)" }
        else if let string = id as? String { text = "s:" + string }
        else { text = "o:\(id)" }
        return sandbox + "\u{1F}" + text
    }

    // 待っている呼び出しを、取り消す（なければ、何もしない）
    static func cancelRequest(key: String) {
        inflightLock.lock()
        let action = inflight.removeValue(forKey: key)
        inflightLock.unlock()
        action?()
    }

    static func requestNetwork(_ request: NetworkRequest, timeout: TimeInterval, key: String? = nil) -> AwsResponse? {
        // 頼んだ時点の監視を、取り下げにも使う（あとから、差し替えられた別の監視に、取り下げを送らないため）
        let monitor = networkMonitor
        return wait(
            timeout: timeout,
            key: key,
            submit: { completion in monitor?.submit(request, completion: completion) },
            cancel: { monitor?.cancel(id: request.id) }
        )
    }

    static func requestAws(_ request: AwsRequest, timeout: TimeInterval, key: String? = nil) -> AwsResponse? {
        let monitor = awsMonitor
        return wait(
            timeout: timeout,
            key: key,
            submit: { completion in monitor?.submit(request, completion: completion) },
            cancel: { monitor?.cancel(id: request.id) }
        )
    }

    private static func wait(
        timeout: TimeInterval,
        key: String?,
        submit: @escaping (@escaping (AwsResponse) -> Void) -> Void,
        cancel: @escaping () -> Void
    ) -> AwsResponse? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        if let key = key {
            inflightLock.lock()
            inflight[key] = { box.markCancelled(); semaphore.signal() }
            inflightLock.unlock()
        }
        defer {
            if let key = key { inflightLock.lock(); inflight.removeValue(forKey: key); inflightLock.unlock() }
        }
        DispatchQueue.main.async {
            submit { response in
                box.set(response)
                semaphore.signal()
            }
        }
        // 0 以下は、答えが来るまで、待ち続ける
        let limit: DispatchTime = timeout > 0 ? .now() + timeout : .distantFuture
        let timedOut = semaphore.wait(timeout: limit) == .timedOut
        if timedOut || (box.isCancelled && box.get() == nil) {
            DispatchQueue.main.async { cancel() }
        }
        return box.get()
    }
}
