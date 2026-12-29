import Foundation

// 指定した時刻に、1 回だけ、メインキューで動く、タイマー。仕掛け直すと、前のものは、取り消される。
//
// 時計の時刻（wall clock）で、時刻を指定する。Mac が、スリープしている間も、時計は進むため、
// スリープの間に、時刻が過ぎたものは、起きたときに、すぐに、動く（期限を、取りこぼさない）。
// メインキューで動くため、アプリでも、テストでも、メインキューが動いていれば、動く（RunLoop に、頼らない）
final class OneShotTimer {
    private var source: DispatchSourceTimer?

    // メインキューから、呼ぶ
    func schedule(at date: Date, _ handler: @escaping () -> Void) {
        cancel()
        let newSource = DispatchSource.makeTimerSource(queue: .main)
        let delay = max(0, date.timeIntervalSinceNow)
        newSource.schedule(wallDeadline: .now() + delay)
        newSource.setEventHandler(handler: handler)
        newSource.resume()
        source = newSource
    }

    func cancel() {
        source?.cancel()
        source = nil
    }

    deinit { cancel() }
}
