import SwiftUI
import SwiftData

/// Общие листы редактирования для экранов Roadmap.
enum RoadmapSheet: Identifiable {
    case area(Area), goal(Goal), stage(Stage), task(TaskItem)

    var id: String {
        switch self {
        case .area(let a): "a" + a.uid.uuidString
        case .goal(let g): "g" + g.uid.uuidString
        case .stage(let s): "s" + s.uid.uuidString
        case .task(let t): "t" + t.uid.uuidString
        }
    }

    @MainActor @ViewBuilder var view: some View {
        NavigationStack {
            switch self {
            case .area(let area): AreaEditorView(area: area)
            case .goal(let goal): GoalEditorView(goal: goal)
            case .stage(let stage): StageEditorView(stage: stage)
            case .task(let task): TaskDetailView(task: task)
            }
        }
    }
}

struct RoadmapView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Area.order) private var areas: [Area]
    @Query private var tasks: [TaskItem]
    @State private var sheet: RoadmapSheet?
    @State private var showArchive = false

    private var active: [Area] { areas.filter { !$0.isArchived } }
    private var archived: [Area] { areas.filter(\.isArchived) }
    private var inbox: [TaskItem] { tasks.filter { $0.goal == nil && $0.parent == nil } }

    var body: some View {
        NavigationStack {
            Group {
                if areas.isEmpty && inbox.isEmpty {
                    EmptyStateView(symbol: "map", title: "Ваша карта пуста",
                                   message: "Создайте первое направление жизни — например, здоровье, знания или карьеру. Внутри него появятся цели, этапы и задачи.",
                                   actionTitle: "Создать направление", action: addArea)
                } else {
                    list
                }
            }
            .background { AppBackground() }
            .navigationTitle("Roadmap")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Направление", systemImage: "square.stack.3d.up", action: addArea)
                        if !active.isEmpty {
                            Menu("Цель в направлении") {
                                ForEach(active) { area in
                                    Button(area.name) { addGoal(to: area) }
                                }
                            }
                        }
                        Button("Задача во «Входящие»", systemImage: "tray.and.arrow.down", action: addInboxTask)
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                    .accessibilityLabel("Добавить")
                }
            }
            .sheet(item: $sheet) { $0.view }
        }
    }

    private var list: some View {
        List {
            if !inbox.isEmpty {
                NavigationLink {
                    InboxView()
                } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "tray", color: .gray)
                        Text("Входящие").font(.headline)
                        Spacer()
                        Text("\(inbox.filter { !$0.isDone }.count)").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .cardRow()
            }

            ForEach(active) { area in
                Section {
                    ForEach(area.goalList) { goal in
                        NavigationLink {
                            GoalDetailView(goal: goal)
                        } label: {
                            GoalRow(goal: goal)
                        }
                        .cardRow()
                        .swipeActions {
                            Button("Удалить", role: .destructive) { DataService.delete(goal, context) }
                        }
                    }
                    .onMove { from, to in
                        var list = area.goalList
                        list.move(fromOffsets: from, toOffset: to)
                        for (index, goal) in list.enumerated() { goal.order = index }
                    }
                    Button {
                        addGoal(to: area)
                    } label: {
                        Label("Новая цель", systemImage: "plus").font(.subheadline.weight(.medium))
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } header: {
                    AreaHeader(area: area) { sheet = .area(area) }
                }
            }

            if !archived.isEmpty {
                Section {
                    DisclosureGroup("Архив (\(archived.count))", isExpanded: $showArchive) {
                        ForEach(archived) { area in
                            NavigationLink(area.name) { AreaDetailView(area: area) }
                        }
                    }
                    .cardRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .screenBackground()
    }

    private func addArea() {
        let area = Area(name: "", colorKey: Palette.keys[areas.count % (Palette.keys.count - 1)],
                        order: DataService.nextOrder(areas) { $0.order })
        context.insert(area)
        sheet = .area(area)
    }

    private func addGoal(to area: Area) {
        let goal = Goal(title: "", area: area, order: DataService.nextOrder(area.goalList) { $0.order })
        context.insert(goal)
        sheet = .goal(goal)
    }

    private func addInboxTask() {
        let task = TaskItem(title: "", order: DataService.nextOrder(inbox) { $0.order })
        context.insert(task)
        sheet = .task(task)
    }
}

struct AreaHeader: View {
    let area: Area
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink {
                AreaDetailView(area: area)
            } label: {
                HStack(spacing: 10) {
                    IconBadge(symbol: area.symbol, color: Palette.color(area.colorKey), size: 30)
                    Text(area.name.isEmpty ? "Без названия" : area.name)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.primary)
                }
            }
            Spacer()
            if !area.goalList.isEmpty {
                Text("\(Int((area.progress * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Palette.color(area.colorKey))
            }
            Button(action: onEdit) {
                Image(systemName: "ellipsis.circle").font(.body)
            }
            .accessibilityLabel("Изменить направление")
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }
}

struct GoalRow: View {
    let goal: Goal

    var body: some View {
        let color = Palette.color(goal.colorKey)
        HStack(spacing: 14) {
            ZStack {
                ProgressRing(progress: goal.progress, color: color, lineWidth: 5)
                Text("\(Int((goal.progress * 100).rounded()))")
                    .font(.caption2.weight(.bold).monospacedDigit())
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(goal.title.isEmpty ? "Без названия" : goal.title)
                    .font(.headline)
                    .strikethrough(goal.status == .done)
                    .foregroundStyle(goal.status == .active ? Color.primary : Color.secondary)
                HStack(spacing: 6) {
                    if goal.status != .active {
                        Label(goal.status.title, systemImage: goal.status.symbol)
                    } else if let stage = goal.currentStage {
                        Text(stage.title).lineLimit(1)
                    }
                    if let due = goal.dueDate {
                        Label(due.shortDay, systemImage: "flag")
                    }
                    if goal.priority != .none {
                        Text(goal.priority.marks).foregroundStyle(.orange).fontWeight(.bold)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

struct AreaDetailView: View {
    @Bindable var area: Area
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: RoadmapSheet?

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    ZStack {
                        ProgressRing(progress: area.progress, color: Palette.color(area.colorKey), lineWidth: 8)
                        Image(systemName: area.symbol).font(.title2).foregroundStyle(Palette.color(area.colorKey))
                    }
                    .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Int((area.progress * 100).rounded()))% выполнено").font(.headline)
                        Text("Целей: \(area.goalList.count), активных: \(area.activeGoals.count)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if !area.detail.isEmpty {
                            Text(area.detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Цели") {
                ForEach(area.goalList) { goal in
                    NavigationLink {
                        GoalDetailView(goal: goal)
                    } label: {
                        GoalRow(goal: goal)
                    }
                    .swipeActions {
                        Button("Удалить", role: .destructive) { DataService.delete(goal, context) }
                    }
                }
                Button {
                    let goal = Goal(title: "", area: area, order: DataService.nextOrder(area.goalList) { $0.order })
                    context.insert(goal)
                    sheet = .goal(goal)
                } label: {
                    Label("Новая цель", systemImage: "plus")
                }
            }
            LinksSection(owner: EntityRef(kind: .area, id: area.uid))
            AttachmentsSection(owner: EntityRef(kind: .area, id: area.uid))
        }
        .screenBackground()
        .navigationTitle(area.name.isEmpty ? "Направление" : area.name)
        .toolbar {
            Button("Изменить") { sheet = .area(area) }
        }
        .sheet(item: $sheet, onDismiss: { if area.isDeleted { dismiss() } }) { $0.view }
    }
}

struct InboxView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TaskItem.order) private var tasks: [TaskItem]
    @State private var sheet: RoadmapSheet?

    private var inbox: [TaskItem] { tasks.filter { $0.goal == nil && $0.parent == nil } }

    var body: some View {
        List {
            ForEach(inbox) { task in
                TaskRow(task: task) { sheet = .task(task) }
                    .swipeActions {
                        Button("Удалить", role: .destructive) { DataService.delete(task, context) }
                    }
            }
            QuickAddField(placeholder: "Новая задача") { title in
                context.insert(TaskItem(title: title, order: DataService.nextOrder(inbox) { $0.order }))
            }
        }
        .screenBackground()
        .navigationTitle("Входящие")
        .sheet(item: $sheet) { $0.view }
    }
}
