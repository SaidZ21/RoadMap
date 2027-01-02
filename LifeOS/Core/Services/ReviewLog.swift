import Foundation

/// Сколько карточек повторено сегодня. Ключ прежний, чтобы счётчик не обнулился после обновления.
enum ReviewLog {
    private static func key(_ date: Date) -> String {
        "gameReviews-" + date.formatted(.iso8601.year().month().day())
    }

    static var today: Int { UserDefaults.standard.integer(forKey: key(Date())) }

    static func add() {
        UserDefaults.standard.set(today + 1, forKey: key(Date()))
    }

    /// Последний ответ отменили.
    static func undo() {
        UserDefaults.standard.set(max(today - 1, 0), forKey: key(Date()))
    }
}
