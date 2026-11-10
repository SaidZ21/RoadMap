import SwiftUI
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

    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("Сегодня", systemImage: "sun.max") }
            RoadmapView()
                .tabItem { Label("Roadmap", systemImage: "map") }
            CalendarView()
                .tabItem { Label("Календарь", systemImage: "calendar") }
            LibraryView()
                .tabItem { Label("Библиотека", systemImage: "books.vertical") }
            MoreView()
                .tabItem { Label("Ещё", systemImage: "ellipsis.circle") }
        }
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { try? context.save() }
            if phase != .inactive { NotificationService.refresh(context) }
        }
    }
}
