import AppKit
import UserNotifications

extension Fleet: UNUserNotificationCenterDelegate {
    func setAlerts(_ enabled: Bool) {
        guard !requestingAlerts else { return }
        requestingAlerts = true
        Task {
            defer { requestingAlerts = false }
            do {
                if enabled {
                    let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    guard allowed else {
                        notice = "Allow SWE Factory in System Settings → Notifications, then enable job alerts again."
                        return
                    }
                }
                alertsEnabled = enabled
                UserDefaults.standard.set(enabled, forKey: "JobAlerts")
            } catch {
                notice = "Could not change job notifications. " + error.localizedDescription
            }
        }
    }

    func notify(_ event: JobEvent, on mac: Mac) {
        let content = UNMutableNotificationContent()
        content.title = event.message
        content.body = [mac.name, event.target.issue].filter { !$0.isEmpty }.joined(separator: " · ")
        guard let target = try? JSONEncoder().encode(event.target) else { return }
        content.userInfo = ["mac": mac.id, "target": target]
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { notice = "Job notification failed. " + error.localizedDescription }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let host = info["mac"] as? String, let data = info["target"] as? Data,
              let target = try? JSONDecoder().decode(JobReference.self, from: data) else { return }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
            reveal(target.id, on: host, verifying: target)
        }
    }
}
