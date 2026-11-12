import SwiftUI
import SwiftData
import UserNotifications

enum MoreRoute: String, Hashable {
    case route, evolution, plans, calendar, notes, favorites, habits, analytics, settings
}

struct MoreView: View {
    @Query private var notes: [Note]
    @Query(filter: #Predicate<Highlight> { $0.isFavorite }) private var quotes: [Highlight]
    @Query private var habits: [Habit]
    /// Открытый экран можно задать аргументом запуска `-startScreen notes` (для скриншотов в CI).
    @State private var path: [MoreRoute] = UserDefaults.standard.string(forKey: "startScreen")
        .flatMap(MoreRoute.init(rawValue:)).map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    row(.route, "Маршрут", "figure.walk", .brown, "")
                    row(.evolution, "Evolution", "pawprint.fill", .green, "")
                    row(.plans, "Планы", "map", .orange, "")
                    row(.notes, "Заметки", "note.text", .orange, "\(notes.count)")
                }
                Section {
                    row(.settings, "Настройки", "gearshape.fill", .gray, "")
                }
            }
            .screenBackground()
            .navigationTitle("Ещё")
            .navigationDestination(for: MoreRoute.self) { route in
                switch route {
                case .route: RouteView()
                case .evolution: EvolutionEntry()
                case .plans: RoadmapView()
                case .calendar: CalendarView()
                case .notes: NotesView()
                case .favorites: FavoritesView()
                case .habits: HabitsView()
                case .analytics: AnalyticsView()
                case .settings: SettingsView()
                }
            }
        }
    }

    private func row(_ route: MoreRoute, _ title: String, _ symbol: String, _ color: Color, _ badge: String) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                IconBadge(symbol: symbol, color: color, size: 34)
                Text(title).font(.body.weight(.medium))
                Spacer()
                Text(badge).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.vertical, 4)
        }
    }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("notificationsEnabled") private var notificationsEnabled = true
    @AppStorage("readingGoalMinutes") private var readingGoal = 20
    @State private var authorized: Bool?
    @State private var storageText = "…"
    @State private var backupURL: URL?
    @State private var errorText: String?
    @State private var confirmWipe = false

    var body: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $appearance) {
                    Text("Системная").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }
            }

            Section("Чтение") {
                Stepper("Цель: \(readingGoal) мин в день", value: $readingGoal, in: 5...240, step: 5)
            }

            Section {
                Toggle("Напоминания", isOn: $notificationsEnabled)
                if notificationsEnabled, authorized == false {
                    Button("Разрешить уведомления в Настройках iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            } header: {
                Text("Уведомления")
            } footer: {
                Text("Напоминания о событиях, задачах и привычках создаются на устройстве и работают без интернета.")
            }

            Section {
                LabeledContent("Занято на устройстве", value: storageText)
                Button("Создать резервную копию (JSON)") {
                    do {
                        backupURL = try BackupService.export(context)
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
                if let backupURL {
                    ShareLink(item: backupURL) { Label("Сохранить или отправить файл", systemImage: "square.and.arrow.up") }
                }
                Button("Удалить все данные", role: .destructive) { confirmWipe = true }
                #if DEBUG
                Button("Заполнить демо-данными (только отладка)") {
                    Task { await DemoData.seedIfEmpty(context) }
                }
                #endif
            } header: {
                Text("Данные")
            } footer: {
                Text("Все данные хранятся только на этом устройстве. Резервная копия содержит цели, задачи, события, привычки, заметки, выделения, связи, завершённые главы с билетами и прогресс Evolution — без файлов книг и вложений.")
            }

            Section("О приложении") {
                LabeledContent("Версия", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                Text("Personal Life OS — личная система целей, знаний и времени. Без аккаунтов, серверов и предустановленного содержимого.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .screenBackground()
        .navigationTitle("Настройки")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            authorized = await NotificationService.isAuthorized()
            let size = await Task.detached(priority: .utility) { FileStore.directorySize(FileStore.root) }.value
            storageText = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        }
        .onChange(of: notificationsEnabled) { _, enabled in
            Task {
                if enabled { authorized = await NotificationService.requestAuthorization() }
                NotificationService.refresh(context)
            }
        }
        .confirmationDialog("Удалить все данные без возможности восстановления?", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) {
                DataService.deleteEverything(context)
                backupURL = nil
            }
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }
}
