import SwiftUI
import SwiftData

enum CalendarSheet: Identifiable {
    case event(Event, Date?)
    case task(TaskItem)

    var id: String {
        switch self {
        case .event(let e, _): "e" + e.uid.uuidString
        case .task(let t): "t" + t.uid.uuidString
        }
    }

    @MainActor @ViewBuilder var view: some View {
        NavigationStack {
            switch self {
            case .event(let event, let day): EventEditorView(event: event, occurrenceDay: day)
            case .task(let task): TaskDetailView(task: task)
            }
        }
    }

    static func from(_ item: AgendaItem, day: Date) -> CalendarSheet? {
        switch item {
        case .event(let occurrence): return CalendarSheet.event(occurrence.event, day)
        case .task(let task): return CalendarSheet.task(task)
        case .deadline: return nil
        }
    }
}

/// Строка единой повестки: событие, задача или срок.
struct AgendaRow: View {
    let item: AgendaItem
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Palette.color(item.colorKey)).frame(width: 4, height: 36)
            if case .task(let task) = item {
                Button {
                    task.setDone(!task.isDone)
                    if task.isDone { Haptics.success() } else { Haptics.tap() }
                } label: {
                    CheckCircle(isOn: task.isDone, color: Palette.color(item.colorKey), size: 24)
                }
                .buttonStyle(.borderless)
            }
            Button(action: onOpen) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title.isEmpty ? "Без названия" : item.title)
                            .strikethrough(item.isDone)
                            .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                            .multilineTextAlignment(.leading)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if case .deadline = item {
                        Image(systemName: "flag.fill").foregroundStyle(Palette.color(item.colorKey)).font(.caption)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }

    private var subtitle: String {
        switch item {
        case .event(let o):
            if o.event.isAllDay { return "Весь день" }
            return o.start.timeText + " – " + o.end.timeText
        case .task(let t):
            var parts: [String] = []
            if t.hasTime, let date = t.scheduledAt { parts.append(date.timeText) }
            parts.append(t.contextTitle.isEmpty ? "Задача" : t.contextTitle)
            return parts.joined(separator: " · ")
        case .deadline:
            return "Срок"
        }
    }
}

struct CalendarView: View {
    enum Mode: String, CaseIterable {
        case day = "День", week = "Неделя", month = "Месяц"
    }

    @Environment(\.modelContext) private var context
    @Query private var events: [Event]
    @Query private var tasks: [TaskItem]
    @Query private var goals: [Goal]
    @Query private var stages: [Stage]
    @Query(sort: \Habit.order) private var habits: [Habit]
    @State private var mode: Mode = .month
    @State private var selected = Date().startOfDay
    @State private var sheet: CalendarSheet?

    private func items(on day: Date) -> [AgendaItem] {
        Agenda.items(on: day, events: events, tasks: tasks.filter { $0.parent == nil }, goals: goals, stages: stages)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Режим", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)

                periodHeader

                switch mode {
                case .day:
                    DayTimelineView(day: selected, items: items(on: selected)) { open($0) }
                case .week:
                    weekView
                case .month:
                    monthView
                }
            }
            .background(Color.screen.ignoresSafeArea())
            .navigationTitle("Календарь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Сегодня") { withAnimation { selected = Date().startOfDay } }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Событие", systemImage: "calendar.badge.plus", action: addEvent)
                        Button("Задача", systemImage: "checkmark.circle", action: addTask)
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                    .accessibilityLabel("Добавить")
                }
            }
            .sheet(item: $sheet) { $0.view }
        }
    }

    private var periodHeader: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").padding(8) }
                .accessibilityLabel("Назад")
            Spacer()
            Text(periodTitle).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right").padding(8) }
                .accessibilityLabel("Вперёд")
        }
        .padding(.horizontal, 8)
    }

    private var periodTitle: String {
        switch mode {
        case .day:
            return selected.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized
        case .week:
            let start = selected.startOfWeek
            return start.shortDay + " – " + start.adding(days: 6).shortDay
        case .month:
            return selected.formatted(.dateTime.month(.wide).year()).capitalized
        }
    }

    private func shift(_ direction: Int) {
        withAnimation(.easeInOut(duration: 0.2)) {
            switch mode {
            case .day: selected = selected.adding(days: direction)
            case .week: selected = selected.adding(days: 7 * direction)
            case .month: selected = selected.adding(months: direction).startOfDay
            }
        }
    }

    // MARK: Месяц

    private var monthView: some View {
        let first = selected.startOfMonth.startOfWeek
        let days = (0..<42).map { first.adding(days: $0) }
        let month = Calendar.current.component(.month, from: selected)
        return ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    HStack(spacing: 0) {
                        ForEach(Weekdays.ordered, id: \.self) { day in
                            Text(Weekdays.shortName(day)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                        ForEach(days, id: \.self) { day in
                            DayCell(day: day, isSelected: day.isSameDay(as: selected),
                                    isDimmed: Calendar.current.component(.month, from: day) != month,
                                    colors: dotColors(on: day))
                                .onTapGesture { selected = day }
                        }
                    }
                }
                .card(padding: 12)

                dayAgenda(selected)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
    }

    private func dotColors(on day: Date) -> [Color] {
        var keys: [String] = []
        for item in items(on: day) where !keys.contains(item.colorKey) {
            keys.append(item.colorKey)
            if keys.count == 3 { break }
        }
        return keys.map(Palette.color)
    }

    // MARK: Неделя

    private var weekView: some View {
        let start = selected.startOfWeek
        return ScrollView {
            VStack(spacing: 12) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = start.adding(days: offset)
                    let list = items(on: day)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(day.formatted(.dateTime.weekday(.wide)).capitalized)
                                .font(.headline)
                                .foregroundStyle(day.isToday ? Color.accentColor : Color.primary)
                            Text(day.shortDay).font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                selected = day
                                mode = .day
                            } label: {
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                            .accessibilityLabel("Открыть день")
                        }
                        if list.isEmpty {
                            Text("Свободно").font(.subheadline).foregroundStyle(.tertiary)
                        } else {
                            ForEach(list) { item in
                                AgendaRow(item: item) { open(item, day: day) }
                            }
                        }
                    }
                    .card()
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
    }

    // MARK: Повестка дня

    @ViewBuilder
    private func dayAgenda(_ day: Date) -> some View {
        let list = items(on: day)
        let dueHabits = habits.filter { !$0.isArchived && HabitEngine.isDue($0, on: day) }
        VStack(alignment: .leading, spacing: 12) {
            Text(day.relativeDay).font(.headline)
            if list.isEmpty && dueHabits.isEmpty {
                Text("На этот день ничего не запланировано").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(list) { item in
                AgendaRow(item: item) { open(item, day: day) }
            }
        }
        .card()

        if !dueHabits.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Привычки").font(.headline)
                ForEach(dueHabits) { habit in
                    HStack(spacing: 12) {
                        Button {
                            DataService.toggle(habit, on: day, context)
                            Haptics.tap()
                        } label: {
                            CheckCircle(isOn: HabitEngine.isDone(habit, on: day), color: Palette.color(habit.colorKey), size: 24)
                        }
                        .buttonStyle(.borderless)
                        .disabled(day > Date())
                        Label(habit.name, systemImage: habit.symbol)
                        Spacer()
                    }
                }
            }
            .card()
        }
    }

    // MARK: Действия

    private func open(_ item: AgendaItem, day: Date? = nil) {
        sheet = CalendarSheet.from(item, day: day ?? selected)
    }

    private func addEvent() {
        let cal = Calendar.current
        let hour = min(cal.component(.hour, from: Date()) + 1, 23)
        let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: selected) ?? selected
        let event = Event(title: "", start: start, end: start.addingTimeInterval(3600))
        context.insert(event)
        sheet = .event(event, nil)
    }

    private func addTask() {
        let task = TaskItem(title: "")
        task.scheduledAt = selected
        context.insert(task)
        sheet = .task(task)
    }
}

private struct DayCell: View {
    let day: Date
    let isSelected: Bool
    let isDimmed: Bool
    let colors: [Color]

    var body: some View {
        VStack(spacing: 3) {
            Text("\(Calendar.current.component(.day, from: day))")
                .font(.callout.weight(day.isToday ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.white : day.isToday ? Color.accentColor : isDimmed ? Color.secondary.opacity(0.5) : Color.primary)
                .frame(width: 34, height: 34)
                .background(isSelected ? Color.accentColor : Color.clear, in: Circle())
            HStack(spacing: 3) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                    Circle().fill(color).frame(width: 5, height: 5)
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// День в виде временной шкалы с раскладкой пересекающихся событий по колонкам.
struct DayTimelineView: View {
    let day: Date
    let items: [AgendaItem]
    let onOpen: (AgendaItem) -> Void

    private let hourHeight: CGFloat = 56
    private let gutter: CGFloat = 52

    private struct Placed: Identifiable {
        let item: AgendaItem
        let startMinute: Int
        let endMinute: Int
        var column = 0
        var columns = 1
        var id: String { item.id }
    }

    private var untimed: [AgendaItem] { items.filter { $0.start == nil } }

    private var placed: [Placed] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        var list: [Placed] = items.compactMap { item -> Placed? in
            guard let start = item.start else { return nil }
            let s = max(Int(start.timeIntervalSince(dayStart) / 60), 0)
            let e = min(max(Int((item.end ?? start).timeIntervalSince(dayStart) / 60), s + 25), 24 * 60)
            return Placed(item: item, startMinute: min(s, 24 * 60 - 25), endMinute: e)
        }
        .sorted { $0.startMinute < $1.startMinute }

        // Группы пересекающихся элементов делят ширину поровну.
        var cluster: [Int] = []
        var clusterEnd = 0
        var columnEnds: [Int] = []
        func flush() {
            for index in cluster { list[index].columns = max(columnEnds.count, 1) }
            cluster = []
            columnEnds = []
        }
        for index in list.indices {
            if !cluster.isEmpty, list[index].startMinute >= clusterEnd { flush() }
            if let free = columnEnds.firstIndex(where: { $0 <= list[index].startMinute }) {
                list[index].column = free
                columnEnds[free] = list[index].endMinute
            } else {
                list[index].column = columnEnds.count
                columnEnds.append(list[index].endMinute)
            }
            cluster.append(index)
            clusterEnd = max(cluster.count == 1 ? 0 : clusterEnd, list[index].endMinute)
        }
        flush()
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            if !untimed.isEmpty {
                VStack(spacing: 10) {
                    ForEach(untimed) { item in
                        AgendaRow(item: item) { onOpen(item) }
                    }
                }
                .card(padding: 12)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            HStack(alignment: .top, spacing: 8) {
                                Text(String(format: "%02d:00", hour))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: gutter - 12, alignment: .trailing)
                                    .offset(y: -6)
                                Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5)
                            }
                            .frame(height: hourHeight, alignment: .top)
                            .id(hour)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        GeometryReader { geo in
                            let width = max(geo.size.width - gutter - 12, 10)
                            ZStack(alignment: .topLeading) {
                                ForEach(placed) { block in
                                    let w = width / CGFloat(block.columns)
                                    TimelineBlock(item: block.item)
                                        .frame(width: w - 3, height: max(CGFloat(block.endMinute - block.startMinute) / 60 * hourHeight - 2, 22))
                                        .offset(x: gutter + CGFloat(block.column) * w,
                                                y: CGFloat(block.startMinute) / 60 * hourHeight)
                                        .onTapGesture { onOpen(block.item) }
                                }
                                if day.isToday {
                                    let minutes = CGFloat(Date().timeIntervalSince(day.startOfDay) / 60)
                                    HStack(spacing: 0) {
                                        Circle().fill(.red).frame(width: 7, height: 7)
                                        Rectangle().fill(.red).frame(height: 1)
                                    }
                                    .offset(x: gutter - 4, y: minutes / 60 * hourHeight - 3.5)
                                    .accessibilityHidden(true)
                                }
                            }
                        }
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    let hour = day.isToday ? Calendar.current.component(.hour, from: Date()) : 8
                    proxy.scrollTo(max(hour - 1, 0), anchor: .top)
                }
            }
        }
    }
}

private struct TimelineBlock: View {
    let item: AgendaItem

    var body: some View {
        let color = Palette.color(item.colorKey)
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? "Без названия" : item.title)
                    .font(.caption.weight(.semibold))
                    .strikethrough(item.isDone)
                    .lineLimit(2)
                if let start = item.start {
                    Text(start.timeText).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
