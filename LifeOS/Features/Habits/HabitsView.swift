import SwiftUI
import SwiftData

struct HabitsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Habit.order) private var habits: [Habit]
    @State private var editing: Habit?

    private var active: [Habit] { habits.filter { !$0.isArchived } }
    private var archived: [Habit] { habits.filter(\.isArchived) }

    var body: some View {
        Group {
            if habits.isEmpty {
                EmptyStateView(symbol: "repeat", title: "Привычек пока нет",
                               message: "Добавьте действие, которое хотите выполнять регулярно, и отмечайте его каждый день.",
                               actionTitle: "Добавить привычку", action: add)
            } else {
                List {
                    ForEach(active) { habit in
                        NavigationLink {
                            HabitDetailView(habit: habit)
                        } label: {
                            HabitWeekRow(habit: habit)
                        }
                        .cardRow()
                        .swipeActions {
                            Button("Удалить", role: .destructive) { DataService.delete(habit, context) }
                            Button("В архив") { habit.isArchived = true }
                        }
                    }
                    .onMove { from, to in
                        var list = active
                        list.move(fromOffsets: from, toOffset: to)
                        for (index, habit) in list.enumerated() { habit.order = index }
                    }
                    if !archived.isEmpty {
                        Section("Архив") {
                            ForEach(archived) { habit in
                                NavigationLink {
                                    HabitDetailView(habit: habit)
                                } label: {
                                    Label(habit.name, systemImage: habit.symbol).foregroundStyle(.secondary)
                                }
                                .swipeActions {
                                    Button("Вернуть") { habit.isArchived = false }.tint(.green)
                                }
                            }
                        }
                    }
                }
                .screenBackground()
            }
        }
        .background { AppBackground() }
        .navigationTitle("Привычки")
        .toolbar {
            Button(action: add) { Image(systemName: "plus.circle.fill").font(.title3) }
                .accessibilityLabel("Добавить привычку")
        }
        .sheet(item: $editing) { habit in
            NavigationStack { HabitEditorView(habit: habit) }
        }
    }

    private func add() {
        let habit = Habit(name: "", order: DataService.nextOrder(habits) { $0.order })
        context.insert(habit)
        editing = habit
    }
}

/// Привычка с отметками за текущую неделю.
struct HabitWeekRow: View {
    let habit: Habit
    @Environment(\.modelContext) private var context

    var body: some View {
        let color = Palette.color(habit.colorKey)
        let start = Date().startOfWeek
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(symbol: habit.symbol, color: color, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(habit.name.isEmpty ? "Без названия" : habit.name).font(.headline)
                    Text(HabitText.frequency(habit)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                let streak = HabitEngine.streak(habit)
                if streak > 0 {
                    Label("\(streak)", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Серия \(streak)")
                }
            }
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = start.adding(days: offset)
                    let done = HabitEngine.isDone(habit, on: day)
                    let due = HabitEngine.isDue(habit, on: day)
                    VStack(spacing: 4) {
                        Text(Weekdays.shortName(day.weekday)).font(.caption2).foregroundStyle(day.isToday ? color : Color.secondary)
                        Button {
                            DataService.toggle(habit, on: day, context)
                            Haptics.tap()
                        } label: {
                            CheckCircle(isOn: done, color: color, size: 28).opacity(due || done ? 1 : 0.3)
                        }
                        .buttonStyle(.borderless)
                        .disabled(day > Date())
                        .accessibilityLabel(day.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue(done ? "выполнено" : "не выполнено")
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

enum HabitText {
    static func frequency(_ habit: Habit) -> String {
        switch habit.frequency {
        case .daily:
            return "Каждый день"
        case .weekdays:
            let names = Weekdays.ordered.filter { habit.weekdays.contains($0) }.map(Weekdays.name)
            return names.isEmpty ? "Каждый день" : names.joined(separator: ", ")
        case .perWeek:
            return "\(HabitEngine.doneCount(habit, inWeekOf: Date())) из \(habit.timesPerWeek) на этой неделе"
        }
    }
}

struct HabitEditorView: View {
    @Bindable var habit: Habit
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private var isBlank: Bool { habit.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var reminderTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: habit.reminderHour, minute: habit.reminderMinute, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                habit.reminderHour = c.hour ?? 9
                habit.reminderMinute = c.minute ?? 0
            }
        )
    }

    var body: some View {
        Form {
            Section {
                TextField("Название привычки", text: $habit.name).font(.title3.weight(.semibold))
            }
            Section("Периодичность") {
                Picker("Как часто", selection: $habit.frequency) {
                    ForEach(HabitFrequency.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if habit.frequency == .weekdays {
                    WeekdayPicker(selection: $habit.weekdays, color: Palette.color(habit.colorKey))
                }
                if habit.frequency == .perWeek {
                    Stepper("Раз в неделю: \(habit.timesPerWeek)", value: $habit.timesPerWeek, in: 1...7)
                }
            }
            Section("Напоминание") {
                Toggle("Напоминать", isOn: $habit.reminderOn)
                if habit.reminderOn {
                    DatePicker("Время", selection: reminderTime, displayedComponents: .hourAndMinute)
                }
            }
            Section("Цвет") { ColorPickerRow(selection: $habit.colorKey) }
            Section("Значок") {
                SymbolPickerRow(selection: $habit.symbol, symbols: Symbols.habits, color: Palette.color(habit.colorKey))
            }
            Section {
                Toggle("В архиве", isOn: $habit.isArchived)
                Button("Удалить привычку", role: .destructive) {
                    DataService.delete(habit, context)
                    dismiss()
                }
            }
        }
        .editorChrome("Привычка", isValid: !isBlank)
        .interactiveDismissDisabled(isBlank)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank {
                    Button("Отмена") { DataService.delete(habit, context); dismiss() }
                }
            }
        }
        .onChange(of: habit.reminderOn) { _, on in
            if on { Task { _ = await NotificationService.requestAuthorization() } }
        }
        .onDisappear { NotificationService.refresh(context) }
    }
}

struct HabitDetailView: View {
    @Bindable var habit: Habit
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    private let weeks = 12

    var body: some View {
        let color = Palette.color(habit.colorKey)
        let today = Date().startOfDay
        List {
            Section {
                HStack(spacing: 0) {
                    stat("\(HabitEngine.streak(habit))", "Серия")
                    stat("\(Int((HabitEngine.rate(habit, from: today.adding(days: -29), to: today) * 100).rounded()))%", "За 30 дней")
                    stat("\(habit.logList.count)", "Всего")
                }
                .padding(.vertical, 6)
            }

            Section("Эта неделя") {
                HabitWeekRow(habit: habit)
            }

            Section("Последние \(weeks) недель") {
                let first = today.startOfWeek.adding(days: -7 * (weeks - 1))
                let done = Set(habit.logList.map { $0.day.startOfDay })
                HStack(alignment: .top, spacing: 4) {
                    ForEach(0..<weeks, id: \.self) { week in
                        VStack(spacing: 4) {
                            ForEach(0..<7, id: \.self) { weekday in
                                let day = first.adding(days: week * 7 + weekday)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(done.contains(day) ? AnyShapeStyle(color) : AnyShapeStyle(Color(.tertiarySystemFill)))
                                    .opacity(day > today ? 0.3 : 1)
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement()
                .accessibilityLabel("Календарь выполнения за \(weeks) недель")
            }

            LinksSection(owner: EntityRef(kind: .habit, id: habit.uid))
        }
        .screenBackground()
        .navigationTitle(habit.name.isEmpty ? "Привычка" : habit.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Изменить") { editing = true }
        }
        .sheet(isPresented: $editing, onDismiss: { if habit.isDeleted { dismiss() } }) {
            NavigationStack { HabitEditorView(habit: habit) }
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
