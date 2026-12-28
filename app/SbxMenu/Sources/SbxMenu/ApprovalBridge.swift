import Foundation

// MCP の処理（承認を待つので、メインスレッド以外）から、承認の監視（メインスレッド）に、
// 頼みを渡して、ユーザーの答えが来るまで待つ。時間内に答えがなければ、頼みを取り下げて、nil を返す
enum ApprovalBridge {
    // アプリの起動時に、AppDelegate が、設定する（メインスレッドで）
    static var networkMonitor: NetworkRequestMonitor?
    static var awsMonitor: AwsRequestMonitor?

    // サンドボックスから、MCP の呼び出しが来たときの、通知（= そのサンドボックスは、動いている）。メインスレッドで呼ぶ
    static var onSandboxActive: ((String) -> Void)?

    private final class Box {
        let lock = NSLock()
        var value: AwsResponse?
        func set(_ response: AwsResponse) { lock.lock(); value = response; lock.unlock() }
        func get() -> AwsResponse? { lock.lock(); defer { lock.unlock() }; return value }
    }

    static func requestNetwork(_ request: NetworkRequest, timeout: TimeInterval) -> AwsResponse? {
        wait(
            timeout: timeout,
            submit: { completion in networkMonitor?.submit(request, completion: completion) },
            cancel: { networkMonitor?.cancel(id: request.id) }
        )
    }

    static func requestAws(_ request: AwsRequest, timeout: TimeInterval) -> AwsResponse? {
        wait(
            timeout: timeout,
            submit: { completion in awsMonitor?.submit(request, completion: completion) },
            cancel: { awsMonitor?.cancel(id: request.id) }
        )
    }

    private static func wait(
        timeout: TimeInterval,
        submit: @escaping (@escaping (AwsResponse) -> Void) -> Void,
        cancel: @escaping () -> Void
    ) -> AwsResponse? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        DispatchQueue.main.async {
            submit { response in
                box.set(response)
                semaphore.signal()
            }
        }
        // 0 以下は、答えが来るまで、待ち続ける
        let limit: DispatchTime = timeout > 0 ? .now() + timeout : .distantFuture
        if semaphore.wait(timeout: limit) == .timedOut {
            DispatchQueue.main.async { cancel() }
        }
        return box.get()
    }
}
