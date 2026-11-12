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
    @Query(filter: #Predicate<Note> { $0.isFavorite }, sort: \Note.createdAt) private var favoriteNotes: [Note]
    @State private var quoteDetail: Highlight?
    @State private var shuffle = 0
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                            .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text(greeting).font(.largeTitle.weight(.semibold)).fontDesign(.serif)
                    }
                    .padding(.top, 8)

                    NavigationLink {
                        RouteView()
                    } label: {
                        CharacterCard(sessions: sessions)
                    }
                    .buttonStyle(.plain)

                    if let book = currentBook {
                        ContinueReadingCard(book: book) { reading = ReaderRequest(book: book) }
                    }
                    if !books.isEmpty { ReadingGoalCard(sessions: sessions) }
                    if !books.isEmpty, let game = AppStores.evolution {
                        EvolutionTodayCard().modelContainer(game)
                    }
                    if let words = AppStores.words {
                        WordsDueCard().modelContainer(words)
                    }
                    if !dailyPicks.isEmpty { dailySection }
                    quickActions
                    if !todayTasks.isEmpty { tasksSection }
                    if books.isEmpty && dailyPicks.isEmpty { welcome }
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

    private enum Pick: Identifiable {
        case quote(Highlight)
        case note(Note)
        var id: UUID {
            switch self {
            case .quote(let h): h.uid
            case .note(let n): n.uid
            }
        }
    }

    /// Случайная подборка из избранного: цитаты из книг и собственные мысли.
    /// Набор зависит от даты, поэтому в течение дня он один и тот же, а назавтра — новый.
    /// Кнопка «Другие» перемешивает подборку заново.
    private var dailyPicks: [Pick] {
        var pool: [Pick] = quotes.map(Pick.quote) + favoriteNotes.filter { !$0.isEmpty }.map(Pick.note)
        guard !pool.isEmpty else { return [] }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
        var state = UInt64(truncatingIfNeeded: day) &* 6364136223846793005 &+ UInt64(shuffle) &* 1442695040888963407 &+ 1
        var result: [Pick] = []
        while !pool.isEmpty, result.count < 3 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            result.append(pool.remove(at: Int((state >> 33) % UInt64(pool.count))))
        }
        return result
    }

    private var dailySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Из избранного") {
                if quotes.count + favoriteNotes.count > 3 {
                    Button {
                        withAnimation { shuffle += 1 }
                        Haptics.tap()
                    } label: {
                        Label("Другие", systemImage: "shuffle").font(.subheadline.weight(.medium))
                    }
                }
            }
            ForEach(dailyPicks) { pick in
                switch pick {
                case .quote(let quote):
                    Button { quoteDetail = quote } label: { QuoteCard(highlight: quote, lineLimit: 6) }
                        .buttonStyle(.plain)
                case .note(let note):
                    Button { sheet = .note(note) } label: { ThoughtCard(note: note) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(greeting).font(.title.weight(.semibold)).fontDesign(.serif).foregroundStyle(Brand.cream)
                    .lineLimit(1).minimumScaleFactor(0.8)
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
                        .stroke(Brand.accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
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
        HStack(spacing: 10) {
            quickButton("Задача", "checkmark.circle") {
                let task = TaskItem(title: "")
                task.scheduledAt = today
                context.insert(task)
                sheet = .task(task)
            }
            quickButton("Заметка", "square.and.pencil") {
                let note = Note(kind: .note)
                context.insert(note)
                sheet = .note(note)
            }
            quickButton("Мысль", "lightbulb") {
                let note = Note(kind: .thought)
                note.isFavorite = true
                context.insert(note)
                sheet = .note(note)
            }
        }
    }

    /// Единый стиль быстрых действий: спокойная плитка с акцентным значком.
    private func quickButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Brand.accent)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1) }
        }
        .buttonStyle(.plain)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("С чего начать").font(.title3.weight(.semibold)).fontDesign(.serif)
            welcomeRow("books.vertical", "Импортируйте книгу в формате EPUB или PDF во вкладке «Библиотека»")
            welcomeRow("star", "Выделяйте в книге важное и сохраняйте цитаты в избранное")
            welcomeRow("character.book.closed", "Добавляйте китайские слова во вкладке «Слова» и повторяйте их")
            welcomeRow("figure.walk", "Честное чтение и повторение слов двигают персонажа по маршруту")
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
            SectionTitle("Расписание") {
                NavigationLink {
                    CalendarView()
                } label: {
                    Label("Календарь", systemImage: "calendar").font(.subheadline.weight(.medium))
                }
            }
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

/// Карточка собственной мысли или идеи в подборке дня.
struct ThoughtCard: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(note.kind.title, systemImage: note.kind.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.accent)
            if !note.title.isEmpty {
                Text(note.title).font(.headline).multilineTextAlignment(.leading)
            }
            if !note.body.isEmpty {
                Text(note.body)
                    .font(.title3)
                    .fontDesign(.serif)
                    .lineSpacing(5)
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
            }
        }
        .foregroundStyle(Color.primary)
        .card(padding: 18, radius: 22)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Сколько слов ждёт повторения; открывает тренировку. Работает в окружении хранилища слов.
struct WordsDueCard: View {
    @Query private var cards: [WordCard]
    @State private var training = false

    var body: some View {
        let due = cards.filter { $0.isDue && !$0.isLearned && !$0.isBlank }
        if !cards.isEmpty {
            Button { training = true } label: {
                HStack(spacing: 14) {
                    Text("字").font(.system(size: 26, weight: .semibold)).foregroundStyle(Brand.accent)
                        .frame(width: 56, height: 56)
                        .background(Brand.accent.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Слова").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                        Text(due.isEmpty ? "Всё повторено" : "К повторению: \(due.count)")
                            .font(.title3.weight(.bold)).foregroundStyle(Color.primary)
                    }
                    Spacer()
                    if Game.reviewsToday > 0 {
                        Text("сегодня \(Game.reviewsToday)").font(.caption).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .card()
            }
            .buttonStyle(.plain)
            .fullScreenCover(isPresented: $training) {
                TrainingView(mode: .flip, cards: Array((due.isEmpty ? cards.filter { !$0.isBlank } : due).shuffled().prefix(20)))
            }
        }
    }
}
