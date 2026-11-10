import SwiftUI
import SwiftData

struct TodayView: View {
    private enum Sheet: Identifiable {
        case task(TaskItem), event(Event, Date?), note(Note), habit(Habit)

        var id: String {
            switch self {
            case .task(let t): "t" + t.uid.uuidString
            case .event(let e, _): "e" + e.uid.uuidString
            case .note(let n): "n" + n.uid.uuidString
            case .habit(let h): "h" + h.uid.uuidString
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Query private var events: [Event]
    @Query private var allTasks: [TaskItem]
    @Query private var goals: [Goal]
    @Query private var stages: [Stage]
    @Query(sort: \Habit.order) private var allHabits: [Habit]
    @Query private var books: [Book]
    @Query private var sessions: [ReadingSession]
    @Query(filter: #Predicate<Highlight> { $0.isFavorite }, sort: \Highlight.createdAt) private var quotes: [Highlight]
    @State private var sheet: Sheet?
    @State private var reading: ReaderRequest?
    @State private var quoteDetail: Highlight?
    @State private var now = Date()

    private var today: Date { now.startOfDay }
    private var tasks: [TaskItem] { allTasks.filter { $0.parent == nil } }
    private var habits: [Habit] { allHabits.filter { !$0.isArchived && HabitEngine.isDue($0, on: today) } }

    private var schedule: [AgendaItem] {
        Agenda.items(on: today, events: events, tasks: tasks, goals: goals, stages: stages).filter { $0.start != nil }
    }
    private var allDay: [AgendaItem] {
        Agenda.items(on: today, events: events, tasks: [], goals: goals, stages: stages).filter { $0.start == nil }
    }
    private var todayTasks: [TaskItem] {
        tasks.filter { !$0.isPaused && ($0.belongs(to: today) || $0.isOverdue(asOf: now)) }
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                if lhs.priorityRaw != rhs.priorityRaw { return lhs.priorityRaw > rhs.priorityRaw }
                return (lhs.scheduledAt ?? .distantFuture) < (rhs.scheduledAt ?? .distantFuture)
            }
    }
    private var upcoming: [(day: Date, item: AgendaItem)] {
        Agenda.upcoming(after: today, days: 14, limit: 5, events: events, tasks: tasks, goals: goals, stages: stages)
    }
    private var currentBook: Book? {
        books.filter { $0.status == .reading && $0.lastOpenedAt != nil }
            .max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    private var doneCount: Int {
        todayTasks.filter(\.isDone).count + habits.filter { HabitEngine.isDone($0, on: today) }.count
    }
    private var totalCount: Int {
        todayTasks.count + habits.filter { HabitEngine.isDone($0, on: today) || HabitEngine.isPending($0, on: today) }.count
    }
    private var isEmptySystem: Bool {
        events.isEmpty && allTasks.isEmpty && goals.isEmpty && allHabits.isEmpty && books.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    quickActions

                    if isEmptySystem {
                        welcome
                    } else {
                        if let quote = quoteOfTheDay {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle("Цитата дня")
                                Button { quoteDetail = quote } label: { QuoteCard(highlight: quote, lineLimit: 6) }
                                    .buttonStyle(.plain)
                            }
                        }
                        if !allDay.isEmpty || !schedule.isEmpty { scheduleSection }
                        tasksSection
                        if !habits.isEmpty { habitsSection }
                        if let book = currentBook {
                            ContinueReadingCard(book: book) { reading = ReaderRequest(book: book) }
                        }
                        if !books.isEmpty { ReadingGoalCard(sessions: sessions) }
                        if !goals.filter({ $0.status == .active }).isEmpty { goalsSection }
                        if !upcoming.isEmpty { upcomingSection }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .background { AppBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $sheet) { sheet in
                NavigationStack {
                    switch sheet {
                    case .task(let task): TaskDetailView(task: task)
                    case .event(let event, let day): EventEditorView(event: event, occurrenceDay: day)
                    case .note(let note): NoteEditorView(note: note, isModal: true)
                    case .habit(let habit): HabitEditorView(habit: habit)
                    }
                }
            }
            .fullScreenCover(item: $reading) { ReaderView(request: $0) }
            .sheet(item: $quoteDetail) { quote in
                QuoteDetailView(highlight: quote) {
                    guard let book = quote.book else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        reading = ReaderRequest(book: book, target: .highlight(quote))
                    }
                }
            }
            .onAppear { now = Date() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in now = Date() }
        }
    }

    // MARK: Секции

    /// Избранная цитата, которая меняется раз в день.
    private var quoteOfTheDay: Highlight? {
        guard !quotes.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
        return quotes[day % quotes.count]
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(greeting).font(.largeTitle.weight(.bold)).foregroundStyle(.white)
                Text(summaryText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer(minLength: 0)
            if totalCount > 0 {
                ZStack {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 9)
                    Circle()
                        .trim(from: 0, to: max(0.001, Double(doneCount) / Double(totalCount)))
                        .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(duration: 0.6), value: doneCount)
                    Text("\(Int((Double(doneCount) / Double(totalCount) * 100).rounded()))%")
                        .font(.headline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .frame(width: 76, height: 76)
                .accessibilityLabel("Выполнено \(doneCount) из \(totalCount)")
            }
        }
        .heroCard(padding: 22)
        .padding(.top, 8)
    }

    private var summaryText: String {
        if totalCount == 0 { return "Ваш день пока свободен" }
        if doneCount == totalCount { return "Всё на сегодня выполнено" }
        return "Выполнено \(doneCount) из \(totalCount)"
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: now) {
        case 5..<12: "Доброе утро"
        case 12..<18: "Добрый день"
        case 18..<23: "Добрый вечер"
        default: "Доброй ночи"
        }
    }

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                quickButton("Задача", "checkmark.circle", .blue) {
                    let task = TaskItem(title: "")
                    task.scheduledAt = today
                    context.insert(task)
                    sheet = .task(task)
                }
                quickButton("Событие", "calendar.badge.plus", .red) {
                    let cal = Calendar.current
                    let hour = min(cal.component(.hour, from: Date()) + 1, 23)
                    let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: today) ?? today
                    let event = Event(title: "", start: start, end: start.addingTimeInterval(3600))
                    context.insert(event)
                    sheet = .event(event, nil)
                }
                quickButton("Заметка", "square.and.pencil", .orange) {
                    let note = Note(kind: .note)
                    context.insert(note)
                    sheet = .note(note)
                }
                quickButton("Мысль", "lightbulb", .yellow) {
                    let note = Note(kind: .thought)
                    note.isFavorite = true
                    context.insert(note)
                    sheet = .note(note)
                }
                quickButton("Привычка", "repeat", .green) {
                    let habit = Habit(name: "", order: DataService.nextOrder(allHabits) { $0.order })
                    context.insert(habit)
                    sheet = .habit(habit)
                }
            }
        }
    }

    private func quickButton(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: color.opacity(0.35), radius: 8, y: 4)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.primary)
                    .lineLimit(1).fixedSize()
            }
            .frame(width: 76)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ваша система пока пуста").font(.title3.weight(.semibold))
            Text("Здесь нет ничего предустановленного — вы строите её сами. С чего можно начать:")
                .font(.subheadline).foregroundStyle(.secondary)
            welcomeRow("map", "Создайте направление и первую цель во вкладке Roadmap")
            welcomeRow("repeat", "Добавьте привычку, которую хотите выполнять регулярно")
            welcomeRow("calendar", "Запланируйте событие или задачу на сегодня")
            welcomeRow("books.vertical", "Импортируйте книгу в формате EPUB или PDF")
        }
        .card(padding: 20)
    }

    private func welcomeRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 24)
            Text(text).font(.subheadline)
        }
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Расписание")
            VStack(spacing: 12) {
                ForEach(allDay + schedule) { item in
                    AgendaRow(item: item) { open(item) }
                }
            }
            .card()
        }
    }

    private var tasksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Задачи")
            VStack(spacing: 12) {
                if todayTasks.isEmpty {
                    Text("На сегодня задач нет").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(todayTasks) { task in
                    TaskRow(task: task, showContext: true) { sheet = .task(task) }
                }
            }
            .card()
        }
    }

    private var habitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Привычки")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(habits) { habit in
                        HabitTile(habit: habit, day: today)
                    }
                }
            }
        }
    }

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Прогресс целей")
            VStack(spacing: 14) {
                ForEach(goals.filter { $0.status == .active }.sorted { $0.progress > $1.progress }.prefix(4)) { goal in
                    NavigationLink {
                        GoalDetailView(goal: goal)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(goal.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                                Spacer()
                                Text("\(Int((goal.progress * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            ProgressBar(progress: goal.progress, color: Palette.color(goal.colorKey))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Ближайшее")
            VStack(spacing: 12) {
                ForEach(upcoming, id: \.item.id) { entry in
                    HStack(alignment: .top, spacing: 12) {
                        Text(entry.day.relativeDay)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 74, alignment: .leading)
                            .padding(.top, 10)
                        AgendaRow(item: entry.item) { open(entry.item, day: entry.day) }
                    }
                }
            }
            .card()
        }
    }

    private func open(_ item: AgendaItem, day: Date? = nil) {
        switch item {
        case .event(let occurrence): sheet = .event(occurrence.event, day ?? today)
        case .task(let task): sheet = .task(task)
        case .deadline: break
        }
    }
}

/// Плитка привычки на главном экране: одно касание — отметка за день.
struct HabitTile: View {
    let habit: Habit
    let day: Date
    @Environment(\.modelContext) private var context

    var body: some View {
        let done = HabitEngine.isDone(habit, on: day)
        let color = Palette.color(habit.colorKey)
        Button {
            DataService.toggle(habit, on: day, context)
            if done { Haptics.tap() } else { Haptics.success() }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(done ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.14)))
                    Image(systemName: done ? "checkmark" : habit.symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(done ? Color.white : color)
                }
                .frame(width: 56, height: 56)
                Text(habit.name)
                    .font(.caption)
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 76)
            }
            .animation(.spring(duration: 0.3), value: done)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(habit.name)
        .accessibilityValue(done ? "выполнено" : "не выполнено")
    }
}
