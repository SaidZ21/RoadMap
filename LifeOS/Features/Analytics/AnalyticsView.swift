import SwiftUI
import SwiftData
import Charts

struct AnalyticsView: View {
    private enum Period: String, CaseIterable {
        case week = "Неделя", month = "Месяц"
        var days: Int { self == .week ? 7 : 30 }
    }

    private struct DayValue: Identifiable {
        let day: Date
        let value: Double
        var id: Date { day }
    }

    private struct HabitRate: Identifiable {
        let id: UUID
        let name: String
        let rate: Double
        let color: Color
    }

    @Query private var tasks: [TaskItem]
    @Query(sort: \Goal.order) private var goals: [Goal]
    @Query(sort: \Habit.order) private var habits: [Habit]
    @Query private var sessions: [ReadingSession]
    @Query private var books: [Book]
    @Query private var highlights: [Highlight]
    @State private var period: Period = .week

    private var today: Date { Date().startOfDay }
    private var start: Date { today.adding(days: -(period.days - 1)) }
    private var previousStart: Date { start.adding(days: -period.days) }
    private var days: [Date] { (0..<period.days).map { start.adding(days: $0) } }
    private var activeHabits: [Habit] { habits.filter { !$0.isArchived } }

    private func tasksDone(from: Date, days: Int) -> Int {
        let end = from.adding(days: days)
        return tasks.filter { task in
            guard task.isDone, let date = task.completedAt else { return false }
            return date >= from && date < end
        }.count
    }

    private func readingSeconds(from: Date, days: Int) -> Int {
        let end = from.adding(days: days)
        return sessions.filter { $0.day >= from && $0.day < end }.map(\.seconds).reduce(0, +)
    }

    private func habitRate(from: Date, days: Int) -> Double {
        let list = activeHabits
        guard !list.isEmpty else { return 0 }
        let to = from.adding(days: days - 1)
        return list.map { HabitEngine.rate($0, from: from, to: to) }.reduce(0, +) / Double(list.count)
    }

    private var taskSeries: [DayValue] {
        let cal = Calendar.current
        var counts: [Date: Int] = [:]
        for task in tasks where task.isDone {
            if let date = task.completedAt { counts[cal.startOfDay(for: date), default: 0] += 1 }
        }
        return days.map { DayValue(day: $0, value: Double(counts[$0] ?? 0)) }
    }

    private var readingSeries: [DayValue] {
        var totals: [Date: Int] = [:]
        for session in sessions { totals[session.day.startOfDay, default: 0] += session.seconds }
        return days.map { DayValue(day: $0, value: Double(totals[$0] ?? 0) / 60) }
    }

    private var habitRates: [HabitRate] {
        activeHabits.map {
            HabitRate(id: $0.uid, name: $0.name, rate: HabitEngine.rate($0, from: start, to: today), color: Palette.color($0.colorKey))
        }
    }

    private var hasData: Bool {
        !tasks.isEmpty || !habits.isEmpty || !sessions.isEmpty || !goals.isEmpty || !books.isEmpty
    }

    var body: some View {
        ScrollView {
            if hasData {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Период", selection: $period) {
                        ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    summary

                    chartCard("Выполненные задачи", series: taskSeries, color: .blue, unit: "")
                    if !activeHabits.isEmpty { habitsCard }
                    chartCard("Чтение, минут в день", series: readingSeries, color: .orange, unit: "мин")
                    if !goals.isEmpty { goalsCard }
                    if !books.isEmpty { readingCard }
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            } else {
                EmptyStateView(symbol: "chart.bar.xaxis", title: "Пока нечего анализировать",
                               message: "Статистика появится, когда вы начнёте отмечать задачи и привычки и читать книги.")
                    .padding(.top, 60)
            }
        }
        .background(Color.screen.ignoresSafeArea())
        .navigationTitle("Аналитика")
    }

    private var summary: some View {
        let done = tasksDone(from: start, days: period.days)
        let donePrev = tasksDone(from: previousStart, days: period.days)
        let rate = habitRate(from: start, days: period.days)
        let ratePrev = habitRate(from: previousStart, days: period.days)
        let read = readingSeconds(from: start, days: period.days)
        let readPrev = readingSeconds(from: previousStart, days: period.days)
        let end = today.adding(days: 1)
        let quotes = highlights.filter { $0.createdAt >= start && $0.createdAt < end }.count
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            StatCard(title: "Задач выполнено", value: "\(done)", delta: Double(done - donePrev), deltaText: signed(done - donePrev), symbol: "checkmark.circle.fill", color: .blue)
            StatCard(title: "Регулярность привычек", value: "\(Int((rate * 100).rounded()))%", delta: rate - ratePrev,
                     deltaText: signed(Int(((rate - ratePrev) * 100).rounded())) + " п.п.", symbol: "repeat", color: .green)
            StatCard(title: "Время чтения", value: durationText(seconds: read), delta: Double(read - readPrev),
                     deltaText: signed((read - readPrev) / 60) + " мин", symbol: "book.fill", color: .orange)
            StatCard(title: "Новых выделений", value: "\(quotes)", delta: 0, deltaText: "", symbol: "quote.opening", color: .purple)
        }
    }

    private func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

    private func chartCard(_ title: String, series: [DayValue], color: Color, unit: String) -> some View {
        let total = series.map(\.value).reduce(0, +)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Text("всего \(Int(total.rounded()))\(unit.isEmpty ? "" : " " + unit)").font(.caption).foregroundStyle(.secondary)
            }
            Chart(series) { point in
                BarMark(x: .value("День", point.day, unit: .day), y: .value(title, point.value))
                    .foregroundStyle(color.gradient)
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: period == .week ? 1 : 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: period == .week ? Date.FormatStyle.dateTime.weekday(.abbreviated) : Date.FormatStyle.dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: 160)
            .accessibilityLabel(title)
        }
        .card()
    }

    private var habitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Регулярность привычек").font(.headline)
            ForEach(habitRates) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.name).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text("\(Int((item.rate * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressBar(progress: item.rate, color: item.color)
                }
            }
        }
        .card()
    }

    private var goalsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Прогресс целей").font(.headline)
            ForEach(goals.filter { $0.status != .paused }) { goal in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        if goal.status == .done { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.caption) }
                        Text(goal.title).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text("\(goal.topTasks.filter(\.isDone).count)/\(goal.topTasks.count)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressBar(progress: goal.progress, color: Palette.color(goal.colorKey))
                }
            }
        }
        .card()
    }

    private var readingCard: some View {
        let end = today.adding(days: 1)
        let finished = books.filter { book in
            guard let date = book.finishedAt else { return false }
            return date >= start && date < end
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Библиотека").font(.headline)
            LabeledContent("Всего книг", value: "\(books.count)")
            LabeledContent("Читаю сейчас", value: "\(books.filter { $0.status == .reading }.count)")
            LabeledContent("Прочитано за период", value: "\(finished.count)")
            LabeledContent("Прочитано всего", value: "\(books.filter { $0.status == .finished }.count)")
            LabeledContent("Цитат в избранном", value: "\(highlights.filter(\.isFavorite).count)")
        }
        .font(.subheadline)
        .card()
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let delta: Double
    let deltaText: String
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color)
            Text(value).font(.title2.weight(.bold).monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if !deltaText.isEmpty {
                Label(deltaText, systemImage: delta > 0 ? "arrow.up.right" : delta < 0 ? "arrow.down.right" : "equal")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(delta > 0 ? Color.green : delta < 0 ? Color.red : Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}
