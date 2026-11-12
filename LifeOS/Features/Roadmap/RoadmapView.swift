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

/// Планы: простой список целей и «Входящие». Направления больше не используются.
struct RoadmapView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Goal.order) private var goals: [Goal]
    @Query private var tasks: [TaskItem]
    @State private var sheet: RoadmapSheet?

    private var inbox: [TaskItem] { tasks.filter { $0.goal == nil && $0.parent == nil } }

    var body: some View {
        Group {
            if goals.isEmpty && inbox.isEmpty {
                EmptyStateView(symbol: "map", title: "Планов пока нет",
                               message: "Запишите цель или желание и разбейте его на шаги.",
                               actionTitle: "Добавить цель", action: addGoal)
            } else {
                List {
                    if !inbox.isEmpty {
                        NavigationLink {
                            InboxView()
                        } label: {
                            HStack(spacing: 12) {
                                IconBadge(symbol: "tray", color: Brand.accent)
                                Text("Задачи без цели").font(.headline)
                                Spacer()
                                Text("\(inbox.filter { !$0.isDone }.count)").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .cardRow()
                    }
                    ForEach(goals) { goal in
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
                        var list = goals
                        list.move(fromOffsets: from, toOffset: to)
                        for (index, goal) in list.enumerated() { goal.order = index }
                    }
                }
                .screenBackground()
            }
        }
        .background { AppBackground() }
        .navigationTitle("Планы")
        .toolbar {
            Menu {
                Button("Цель", systemImage: "target", action: addGoal)
                Button("Задача", systemImage: "checkmark.circle") {
                    let task = TaskItem(title: "", order: DataService.nextOrder(inbox) { $0.order })
                    context.insert(task)
                    sheet = .task(task)
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Добавить")
        }
        .sheet(item: $sheet) { $0.view }
    }

    private func addGoal() {
        let goal = Goal(title: "", area: nil, order: DataService.nextOrder(goals) { $0.order })
        context.insert(goal)
        sheet = .goal(goal)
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
