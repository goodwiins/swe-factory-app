import AppKit
import UserNotifications

extension Fleet: UNUserNotificationCenterDelegate {
    func setAlerts(_ enabled: Bool, independent: Bool = false) {
        guard !requestingAlerts else { return }
        requestingAlerts = true
        Task {
            defer { requestingAlerts = false }
            do {
                if enabled {
                    let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    guard allowed else {
                        notice = "Allow SWE Factory in System Settings → Notifications, then enable alerts again."
                        return
                    }
                }
                if independent { agentAlertsEnabled = enabled } else { alertsEnabled = enabled }
                UserDefaults.standard.set(enabled, forKey: independent ? "AgentAlerts" : "JobAlerts")
            } catch {
                notice = "Could not change notifications. " + error.localizedDescription
            }
        }
    }

    func notify(_ event: JobEvent, on mac: Mac) {
        let content = UNMutableNotificationContent()
        content.title = event.message
        content.body = [mac.name, event.target.issue].filter { !$0.isEmpty }.joined(separator: " · ")
        guard let target = try? JSONEncoder().encode(event.target) else { return }
        content.userInfo = ["mac": mac.id, "target": target]
        deliver(content)
    }

    func notify(_ event: AgentAlert, on mac: Mac) {
        let content = UNMutableNotificationContent()
        content.title = event.blocked ? "Agent needs input" : "Agent finished"
        content.body = mac.name
        guard let target = try? JSONEncoder().encode(event) else { return }
        content.userInfo = ["mac": mac.id, "agent": target]
        deliver(content)
    }

    private func deliver(_ content: UNMutableNotificationContent) {
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { notice = "Notification failed. " + error.localizedDescription }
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
              let host = info["mac"] as? String else { return }
        let job = (info["target"] as? Data).flatMap { try? JSONDecoder().decode(JobReference.self, from: $0) }
        let agent = (info["agent"] as? Data).flatMap { try? JSONDecoder().decode(AgentAlert.self, from: $0) }
        guard job != nil || agent != nil else { return }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
            if let agent { inspectAgent(agent, on: host) }
            else if let job { reveal(job.id, on: host, verifying: job) }
        }
    }
}
