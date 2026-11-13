import SwiftUI
import SwiftData
import UserNotifications

@main
struct LifeOSApp: App {
    private let container: ModelContainer?
    private let loadError: String

    init() {
        do {
            let made = try AppContainer.make(inMemory: DemoMode.isActive)
            if DemoMode.isActive { MainActor.assumeIsolated { DemoMode.seed(made.mainContext) } }
            container = made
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
    @State private var tab = DemoMode.isActive ? 4 : 0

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
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { try? context.save() }
            if phase != .inactive { NotificationService.refresh(context) }
        }
    }
}
