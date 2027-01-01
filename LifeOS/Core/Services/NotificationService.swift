import Foundation
import SwiftData
import UserNotifications

/// Локальные напоминания. Все запросы пересоздаются целиком: по одному на задачу с напоминанием. Так не превышается системный лимит в 64 уведомления.
@MainActor
enum NotificationService {
    private static let limit = 60

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func isAuthorized() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    private struct Planned {
        let id: String
        let title: String
        let body: String
        let components: DateComponents
        let repeats: Bool
        let sortDate: Date
    }

    static func refresh(_ context: ModelContext) {
        let enabled = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true
        let planned = enabled ? plan(context) : []
        Task {
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            guard !planned.isEmpty, await isAuthorized() else { return }
            for item in planned {
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.body
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: item.components, repeats: item.repeats)
                try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
            }
        }
    }

    private static func plan(_ context: ModelContext) -> [Planned] {
        let cal = Calendar.current
        let now = Date()
        var oneOff: [Planned] = []

        for task in DataService.all(TaskItem.self, context) where task.reminder && !task.isDone && !task.isPaused {
            guard let date = task.scheduledAt else { continue }
            let fire = task.hasTime ? date : (cal.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date)
            guard fire > now else { continue }
            oneOff.append(Planned(id: "task-\(task.uid.uuidString)", title: task.title,
                                  body: task.contextTitle.isEmpty ? "Задача" : task.contextTitle,
                                  components: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                                  repeats: false, sortDate: fire))
        }

        oneOff.sort { $0.sortDate < $1.sortDate }
        return Array(oneOff.prefix(limit))
    }
}

/// Показывает баннер, даже когда приложение открыто.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
