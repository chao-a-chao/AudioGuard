import Foundation
import UserNotifications

/// 通知发送：优先使用系统通知中心（需要 App Bundle 且用户授权），
/// 不可用时自动降级为 osascript，保证提醒一定能弹出来。
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private var unAvailable = false
    private var authorized = false
    private var authDetermined = false
    private let debug = ProcessInfo.processInfo.environment["AUDIOGUARD_DEBUG"] != nil

    private func log(_ message: String) {
        if debug { FileHandle.standardError.write(("[Notifier] " + message + "\n").data(using: .utf8)!) }
    }

    func setup() {
        guard Bundle.main.bundleIdentifier != nil else {
            unAvailable = true
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.authorized = granted
                self?.authDetermined = true
                self?.log("requestAuthorization granted=\(granted)")
                if !granted { self?.unAvailable = true }
            }
        }
    }

    func send(title: String, body: String) {
        if unAvailable {
            fallback(title: title, body: body)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard error != nil else {
                self?.log("delivered via UN: \(title)")
                return
            }
            self?.log("UN add failed: \(error!.localizedDescription) -> fallback osascript")
            DispatchQueue.main.async {
                if let self = self, self.authDetermined && !self.authorized {
                    self.unAvailable = true
                }
                self?.fallback(title: title, body: body)
            }
        }
    }

    private func fallback(title: String, body: String) {
        let escape: (String) -> String = { text in
            text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
        }
        let script = "display notification \"\(escape(body))\" with title \"\(escape(title))\" sound name \"Glass\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try? process.run()
    }

    // App 在前台（菜单栏 App 始终算前台）时也展示横幅
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
