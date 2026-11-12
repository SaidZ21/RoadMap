import SwiftUI
import SwiftData
import UserNotifications

struct MoreView: View {
    @Query private var notes: [Note]
    @Query(filter: #Predicate<Highlight> { $0.isFavorite }) private var quotes: [Highlight]
    @Query private var habits: [Habit]
    @Query private var readingUnits: [ReadingUnitRecord]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Заметки", "note.text", .orange, "\(notes.count)") { NotesView() }
                    row("Избранное", "star.fill", .yellow, "\(quotes.count + notes.filter(\.isFavorite).count)") { FavoritesView() }
                    row("Привычки", "repeat", .green, "\(habits.filter { !$0.isArchived }.count)") { HabitsView() }
                    row("Аналитика", "chart.bar.xaxis", .blue, "") { AnalyticsView() }
                }
                Section {
                    row("Evolution", "pawprint.fill", .mint, "\(readingUnits.filter(\.isTicket).count)") { GameHubView() }
                } footer: {
                    Text("Игра-экспедиция. Билеты выдаются за прочитанные главы.")
                }
                Section {
                    row("Настройки", "gearshape.fill", .gray, "") { SettingsView() }
                }
            }
            .navigationTitle("Ещё")
        }
    }

    private func row<Destination: View>(_ title: String, _ symbol: String, _ color: Color, _ badge: String,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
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
