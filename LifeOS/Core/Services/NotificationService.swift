import Foundation
import SwiftData
import UserNotifications

/// Локальные напоминания. Все запросы пересоздаются целиком: на ближайшие дни для событий и задач,
/// повторяющимися триггерами для привычек. Так не превышается системный лимит в 64 уведомления.
@MainActor
enum NotificationService {
    private static let horizonDays = 10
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
        var repeating: [Planned] = []
        var oneOff: [Planned] = []

        for habit in DataService.all(Habit.self, context) where habit.reminderOn && !habit.isArchived {
            let days: [Int?] = habit.frequency == .weekdays && !habit.weekdays.isEmpty ? habit.weekdays.map { Optional($0) } : [nil]
            for weekday in days {
                var c = DateComponents()
                c.hour = habit.reminderHour
                c.minute = habit.reminderMinute
                c.weekday = weekday
                repeating.append(Planned(id: "habit-\(habit.uid.uuidString)-\(weekday ?? 0)", title: habit.name,
                                         body: "Время для привычки", components: c, repeats: true, sortDate: now))
            }
        }

        let events = DataService.all(Event.self, context).filter { $0.reminderMinutes >= 0 }
        for offset in 0..<horizonDays {
            let day = now.startOfDay.adding(days: offset)
            for event in events {
                guard let occurrence = Agenda.occurrence(of: event, on: day, calendar: cal) else { continue }
                let base = event.isAllDay ? day.settingTime(from: cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day) : occurrence.start
                let fire = base.addingTimeInterval(TimeInterval(-event.reminderMinutes * 60))
                guard fire > now else { continue }
                let body = event.isAllDay ? "Сегодня" : occurrence.start.formatted(date: .omitted, time: .shortened)
                oneOff.append(Planned(id: "event-\(occurrence.id)", title: event.title, body: body,
                                      components: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                                      repeats: false, sortDate: fire))
            }
        }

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
        return Array((repeating + oneOff).prefix(limit))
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
