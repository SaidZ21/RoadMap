import SwiftUI
import UIKit
import SwiftData
import UserNotifications

@main
struct LifeOSApp: App {
    private let container: ModelContainer?
    private let loadError: String

    init() {
        do {
            container = try AppContainer.make()
            loadError = ""
        } catch {
            container = nil
            loadError = error.localizedDescription
        }
        AppStores.words = try? WordsContainer.make()
        AppStores.evolution = try? EvolutionContainer.make()
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Self.configureAppearance()
    }

    /// Шрифт с засечками в заголовках навигации — «книжный» характер интерфейса.
    private static func configureAppearance() {
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: rounded(34, .bold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: rounded(17, .semibold)]
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                RootView().modelContainer(container)
            } else {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "Не удалось открыть базу данных", message: loadError)
            }
        }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = "system"
    /// Стартовая вкладка; задаётся аргументом запуска `-startTab N` (используется для скриншотов в CI).
    @State private var tab = UserDefaults.standard.integer(forKey: "startTab")
    @State private var openError: String?

    @ViewBuilder private var wordsTab: some View {
        if let words = AppStores.words {
            WordsView().modelContainer(words)
        } else {
            EmptyStateView(symbol: "exclamationmark.triangle", title: "Словарь недоступен", message: "Не удалось открыть хранилище слов.")
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            TodayView()
                .tabItem { Label("Сегодня", systemImage: "sun.max") }
                .tag(0)
            LibraryView()
                .tabItem { Label("Библиотека", systemImage: "books.vertical") }
                .tag(1)
            wordsTab
                .tabItem { Label("Слова", systemImage: "character.book.closed") }
                .tag(2)
            NavigationStack { FavoritesView() }
                .tabItem { Label("Избранное", systemImage: "star") }
                .tag(3)
            MoreView()
                .tabItem { Label("Ещё", systemImage: "ellipsis.circle") }
                .tag(4)
        }
        .onOpenURL { url in
            // Книга, открытая из «Файлов», Safari или мессенджера через «Открыть в Life OS».
            Task {
                do {
                    let imported = try await BookImporter.importBook(from: url)
                    let book = Book(uid: imported.uid, title: imported.title, author: imported.author, format: imported.format)
                    book.fileName = imported.fileName
                    book.coverName = imported.coverName
                    book.pageCount = imported.pageCount
                    context.insert(book)
                    try? context.save()
                    tab = 1
                } catch {
                    openError = error.localizedDescription
                }
            }
        }
        .alert("Не удалось открыть файл", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(openError ?? "")
        }
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { try? context.save() }
            if phase != .inactive { NotificationService.refresh(context) }
        }
        .task {
            // Автосохранение SwiftData срабатывает не сразу; при принудительном закрытии приложения
            // свежие изменения терялись, поэтому несохранённое записывается каждые две секунды.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if context.hasChanges { try? context.save() }
            }
        }
        .task { StarterBooks.removeUntouchedIfNeeded(context) }
        #if DEBUG
        .task {
            // Демо-данные появляются только в отладочной сборке и только по аргументу `-seedDemo YES`.
            if UserDefaults.standard.bool(forKey: "seedDemo") { await DemoData.seedIfEmpty(context) }
        }
        #endif
    }
}
