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
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Self.configureAppearance()
    }

    /// Скруглённый шрифт в заголовках навигации — в тон остальному интерфейсу.
    private static func configureAppearance() {
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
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

    var body: some View {
        TabView(selection: $tab) {
            TodayView()
                .tabItem { Label("Сегодня", systemImage: "sun.max") }
                .tag(0)
            RoadmapView()
                .tabItem { Label("Roadmap", systemImage: "map") }
                .tag(1)
            CalendarView()
                .tabItem { Label("Календарь", systemImage: "calendar") }
                .tag(2)
            LibraryView()
                .tabItem { Label("Библиотека", systemImage: "books.vertical") }
                .tag(3)
            MoreView()
                .tabItem { Label("Ещё", systemImage: "ellipsis.circle") }
                .tag(4)
        }
        .fontDesign(.rounded)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { try? context.save() }
            if phase != .inactive { NotificationService.refresh(context) }
        }
        .task {
            // Автосохранение SwiftData срабатывает не сразу; при принудительном закрытии приложения
            // свежие изменения терялись, поэтому несохранённое записывается каждые две секунды.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if context.hasChanges { try? context.save() }
            }
        }
        #if DEBUG
        .task {
            // Демо-данные появляются только в отладочной сборке и только по аргументу `-seedDemo YES`.
            if UserDefaults.standard.bool(forKey: "seedDemo") { await DemoData.seedIfEmpty(context) }
        }
        #endif
    }
}
