import Foundation
import UserNotifications

// Claude の頼みが来たことを、通知センターで知らせる（承認ウィンドウに、気づいてもらうため）。
// 通知をクリックすると、その頼みの承認ウィンドウを、前面に出す。
// 頼みが、答えられた、取り下げられた、ウィンドウが閉じられたときは、通知も消す。
// 通知は、.app として起動したときだけ、使える（素のバイナリ、橋渡しのプロセスでは、何もしない）
final class RequestNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = RequestNotifier()

    // 通知をクリックしたとき（頼みの id）。メインスレッドで呼ばれる
    var onClick: ((String) -> Void)?

    private var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    // 起動時に、1 度だけ呼ぶ。通知の許可を、求める（初回だけ、macOS が確認を出す）
    func start() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(id: String, title: String, body: String) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func remove(id: String) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.removePendingNotificationRequests(withIdentifiers: [id])
    }

    // アプリが、前面にあるときも、通知を出す
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async { [weak self] in self?.onClick?(id) }
        completionHandler()
    }
}
