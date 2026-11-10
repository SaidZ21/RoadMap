import Foundation

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
    func adding(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }
    func adding(months: Int) -> Date { Calendar.current.date(byAdding: .month, value: months, to: self) ?? self }
    func isSameDay(as other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }
    var isToday: Bool { Calendar.current.isDateInToday(self) }
    /// 1 = воскресенье … 7 = суббота (как в Calendar).
    var weekday: Int { Calendar.current.component(.weekday, from: self) }
    var startOfWeek: Date { Calendar.current.dateInterval(of: .weekOfYear, for: self)?.start ?? startOfDay }
    var startOfMonth: Date { Calendar.current.dateInterval(of: .month, for: self)?.start ?? startOfDay }

    /// Переносит время суток из `time` на этот день.
    func settingTime(from time: Date) -> Date {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: self) ?? self
    }
}

enum Weekdays {
    /// Номера дней недели в порядке локали (с учётом первого дня недели).
    static var ordered: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }
    static func shortName(_ weekday: Int) -> String {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        return symbols.indices.contains(weekday - 1) ? symbols[weekday - 1].uppercased() : ""
    }
    static func name(_ weekday: Int) -> String {
        let symbols = Calendar.current.shortStandaloneWeekdaySymbols
        return symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : ""
    }
}

/// Правило повторения. Экземпляры не хранятся в базе, а вычисляются для нужного дня.
struct RecurrenceRule: Sendable {
    var frequency: Recurrence
    var interval: Int
    var weekdays: [Int]
    var start: Date
    var until: Date?
    var skipped: [Date]

    func occurs(on day: Date, calendar cal: Calendar = .current) -> Bool {
        let day = cal.startOfDay(for: day)
        let first = cal.startOfDay(for: start)
        guard day >= first else { return false }
        if let until, day > cal.startOfDay(for: until) { return false }
        if skipped.contains(where: { cal.isDate($0, inSameDayAs: day) }) { return false }
        let step = max(interval, 1)

        switch frequency {
        case .none:
            return day == first
        case .daily:
            let days = cal.dateComponents([.day], from: first, to: day).day ?? 0
            return days % step == 0
        case .weekly:
            let wd = cal.component(.weekday, from: day)
            let allowed = weekdays.isEmpty ? [cal.component(.weekday, from: first)] : weekdays
            guard allowed.contains(wd) else { return false }
            guard let w0 = cal.dateInterval(of: .weekOfYear, for: first)?.start,
                  let w1 = cal.dateInterval(of: .weekOfYear, for: day)?.start else { return false }
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: w0), to: cal.startOfDay(for: w1)).day ?? 0
            // Округление защищает от сдвига на час при переходе на летнее время.
            let weeks = Int((Double(days) / 7).rounded())
            return weeks % step == 0
        case .monthly:
            let a = cal.dateComponents([.year, .month, .day], from: first)
            let b = cal.dateComponents([.year, .month, .day], from: day)
            let months = ((b.year ?? 0) - (a.year ?? 0)) * 12 + ((b.month ?? 0) - (a.month ?? 0))
            guard months >= 0, months % step == 0 else { return false }
            let daysInMonth = cal.range(of: .day, in: .month, for: day)?.count ?? 31
            return b.day == min(a.day ?? 1, daysInMonth)
        case .yearly:
            let a = cal.dateComponents([.year, .month, .day], from: first)
            let b = cal.dateComponents([.year, .month, .day], from: day)
            let years = (b.year ?? 0) - (a.year ?? 0)
            guard years >= 0, years % step == 0, a.month == b.month else { return false }
            let daysInMonth = cal.range(of: .day, in: .month, for: day)?.count ?? 31
            return b.day == min(a.day ?? 1, daysInMonth)
        }
    }

    var summary: String {
        guard frequency != .none else { return frequency.title }
        var text = interval > 1 ? "Каждые \(interval) \(frequency.unit)" : frequency.title
        if frequency == .weekly, !weekdays.isEmpty {
            let names = Weekdays.ordered.filter { weekdays.contains($0) }.map(Weekdays.name)
            text += ": " + names.joined(separator: ", ")
        }
        return text
    }
}
