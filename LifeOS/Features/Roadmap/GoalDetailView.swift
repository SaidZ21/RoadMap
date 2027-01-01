import SwiftUI
import SwiftData

struct TaskRow: View {
    @Bindable var task: TaskItem
    var showContext = false
    let onOpen: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                task.setDone(!task.isDone)
                if task.isDone { Haptics.success() } else { Haptics.tap() }
            } label: {
                CheckCircle(isOn: task.isDone, color: Palette.color(task.colorKey))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(task.isDone ? "Отметить невыполненной" : "Отметить выполненной")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title.isEmpty ? "Без названия" : task.title)
                        .strikethrough(task.isDone)
                        .foregroundStyle(task.isDone || task.isPaused ? Color.secondary : Color.primary)
                        .multilineTextAlignment(.leading)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(task.isOverdue() ? Color.red : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var meta: String {
        var parts: [String] = []
        if task.isPaused { parts.append("Пауза") }
        if let date = task.scheduledAt {
            parts.append(date.relativeDay + (task.hasTime ? ", " + date.timeText : ""))
        }
        if let due = task.dueDate { parts.append("срок " + due.shortDay) }
        if task.priority != .none { parts.append(task.priority.marks) }
        let subs = task.subtaskList
        if !subs.isEmpty { parts.append("\(subs.filter(\.isDone).count)/\(subs.count)") }
        if showContext, !task.contextTitle.isEmpty { parts.append(task.contextTitle) }
        return parts.joined(separator: " · ")
    }
}

struct GoalDetailView: View {
    @Bindable var goal: Goal
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: RoadmapSheet?
    @State private var stageToDelete: Stage?
    @State private var confirmDelete = false

    private var color: Color { Palette.color(goal.colorKey) }

    var body: some View {
        List {
            Section { header }

            ForEach(goal.stageList) { stage in
                Section {
                    taskRows(stage.taskList, stage: stage)
                } header: {
                    stageHeader(stage)
                }
            }

            Section {
                taskRows(goal.looseTasks, stage: nil)
            } header: {
                if !goal.stageList.isEmpty { Text("Без этапа") }
            }

            Section {
                Button {
                    let stage = Stage(title: "", goal: goal, order: DataService.nextOrder(goal.stageList) { $0.order })
                    context.insert(stage)
                    sheet = .stage(stage)
                } label: {
                    Label("Добавить этап", systemImage: "flag.badge.plus")
                }
            }

            LinksSection(owner: EntityRef(kind: .goal, id: goal.uid))
            AttachmentsSection(owner: EntityRef(kind: .goal, id: goal.uid))
        }
        .screenBackground()
        .navigationTitle(goal.title.isEmpty ? "Цель" : goal.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Изменить", systemImage: "pencil") { sheet = .goal(goal) }
                Picker("Статус", selection: $goal.status) {
                    ForEach(ItemStatus.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Button("Удалить цель", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Действия с целью")
        }
        .sheet(item: $sheet) { $0.view }
        .confirmationDialog("Удалить цель вместе с этапами и задачами?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                DataService.delete(goal, context)
                dismiss()
            }
        }
        .confirmationDialog("Удалить этап вместе с задачами?", isPresented: Binding(get: { stageToDelete != nil }, set: { if !$0 { stageToDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let stage = stageToDelete { DataService.delete(stage, context) }
                stageToDelete = nil
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    ProgressRing(progress: goal.progress, color: color, lineWidth: 9)
                    Text("\(Int((goal.progress * 100).rounded()))%").font(.headline.monospacedDigit())
                }
                .frame(width: 78, height: 78)
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal.title.isEmpty ? "Без названия" : goal.title).font(.title3.weight(.bold))
                    if let area = goal.area {
                        Label(area.name, systemImage: area.symbol).font(.subheadline).foregroundStyle(color)
                    }
                    HStack(spacing: 10) {
                        Label(goal.status.title, systemImage: goal.status.symbol)
                        if let due = goal.dueDate { Label(due.shortDay, systemImage: "flag") }
                        if goal.priority != .none { Text(goal.priority.marks).foregroundStyle(.orange).bold() }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            if !goal.detail.isEmpty {
                Text(goal.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            let done = goal.topTasks.filter(\.isDone).count
            Text("Выполнено задач: \(done) из \(goal.topTasks.count)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private func stageHeader(_ stage: Stage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: stage.status == .done ? "checkmark.seal.fill" : stage.status == .paused ? "pause.circle" : "flag.fill")
                .foregroundStyle(stage.status == .done ? Color.green : color)
            VStack(alignment: .leading, spacing: 1) {
                Text(stage.title.isEmpty ? "Этап" : stage.title)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                if let due = stage.dueDate {
                    Text("до " + due.shortDay).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            let tasks = stage.taskList
            if !tasks.isEmpty {
                Text("\(tasks.filter(\.isDone).count)/\(tasks.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Menu {
                Button("Изменить", systemImage: "pencil") { sheet = .stage(stage) }
                if stage.status != .done {
                    Button("Завершить этап", systemImage: "checkmark.seal") { stage.status = .done; Haptics.success() }
                }
                if stage.status != .paused {
                    Button("Поставить на паузу", systemImage: "pause.circle") { stage.status = .paused }
                }
                if stage.status != .active {
                    Button("Вернуть в работу", systemImage: "play.circle") { stage.status = .active }
                }
                Button("Выше", systemImage: "arrow.up") { move(stage, by: -1) }
                Button("Ниже", systemImage: "arrow.down") { move(stage, by: 1) }
                Button("Удалить", systemImage: "trash", role: .destructive) { stageToDelete = stage }
            } label: {
                Image(systemName: "ellipsis").padding(6)
            }
            .accessibilityLabel("Действия с этапом")
        }
        .textCase(nil)
    }

    @ViewBuilder
    private func taskRows(_ tasks: [TaskItem], stage: Stage?) -> some View {
        ForEach(tasks) { task in
            TaskRow(task: task) { sheet = .task(task) }
                .swipeActions {
                    Button("Удалить", role: .destructive) { DataService.delete(task, context) }
                }
                .contextMenu {
                    Menu("Переместить в этап") {
                        if task.stage != nil {
                            Button("Без этапа") { task.stage = nil }
                        }
                        ForEach(goal.stageList.filter { $0.uid != task.stage?.uid }) { target in
                            Button(target.title.isEmpty ? "Этап" : target.title) {
                                task.stage = target
                                task.order = DataService.nextOrder(target.taskList) { $0.order }
                            }
                        }
                    }
                    Button("На сегодня", systemImage: "sun.max") { task.scheduledAt = Date().startOfDay; task.hasTime = false }
                    Button("На завтра", systemImage: "sunrise") { task.scheduledAt = Date().startOfDay.adding(days: 1); task.hasTime = false }
                    Button(task.isPaused ? "Снять с паузы" : "На паузу", systemImage: "pause.circle") { task.isPaused.toggle() }
                }
        }
        .onMove { from, to in
            var list = tasks
            list.move(fromOffsets: from, toOffset: to)
            for (index, task) in list.enumerated() { task.order = index }
        }
        QuickAddField(placeholder: "Новая задача") { title in
            context.insert(TaskItem(title: title, goal: goal, stage: stage, order: DataService.nextOrder(tasks) { $0.order }))
        }
    }

    private func move(_ stage: Stage, by offset: Int) {
        var list = goal.stageList
        guard let index = list.firstIndex(where: { $0.uid == stage.uid }) else { return }
        let target = index + offset
        guard list.indices.contains(target) else { return }
        list.swapAt(index, target)
        for (i, item) in list.enumerated() { item.order = i }
    }
}
