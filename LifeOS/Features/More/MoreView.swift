import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UserNotifications

enum MoreRoute: String, Hashable {
    case plans, notes, settings
}

struct MoreView: View {
    @Query private var notes: [Note]
    /// Открытый экран можно задать аргументом запуска `-startScreen notes` (для скриншотов в CI).
    @State private var path: [MoreRoute] = UserDefaults.standard.string(forKey: "startScreen")
        .flatMap(MoreRoute.init(rawValue:)).map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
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
                case .plans: RoadmapView()
                case .notes: NotesView()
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
    @State private var pickingBackup = false
    @State private var working: String?
    @State private var resultText: String?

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
                Text("Напоминания о задачах создаются на устройстве и работают без интернета.")
            }

            Section {
                LabeledContent("Занято на устройстве", value: storageText)
                Button("Создать резервную копию") {
                    run("Собираю копию…") { backupURL = try await BackupService.export(context) }
                }
                .disabled(working != nil)
                if let backupURL {
                    ShareLink(item: backupURL) { Label("Сохранить или отправить файл", systemImage: "square.and.arrow.up") }
                }
                Button("Восстановить из копии") { pickingBackup = true }
                    .disabled(working != nil)
                if let working {
                    HStack(spacing: 10) { ProgressView(); Text(working).foregroundStyle(.secondary) }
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
                Text("Все данные хранятся только на этом телефоне. В копию входит всё: книги с файлами и местом чтения, цитаты, слова, тексты, папки, заметки, планы и настройки. Сохраните файл вне телефона. Восстановление добавляет недостающее и не трогает то, что уже есть.")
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
        .fileImporter(isPresented: $pickingBackup, allowedContentTypes: [.zip, .json]) { result in
            switch result {
            case .success(let url):
                run("Восстанавливаю…") {
                    let added = try await BackupService.restore(from: url, into: context)
                    resultText = added == 0 ? "Всё из этой копии уже есть на телефоне." : "Добавлено записей: \(added)."
                }
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .alert("Копия восстановлена", isPresented: Binding(get: { resultText != nil }, set: { if !$0 { resultText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resultText ?? "")
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    /// Долгая работа с копией: показывает, что происходит, и сообщает об ошибке.
    private func run(_ title: String, _ action: @escaping @MainActor () async throws -> Void) {
        working = title
        Task {
            do { try await action() } catch { errorText = error.localizedDescription }
            working = nil
        }
    }
}
