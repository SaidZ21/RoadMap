import SwiftUI
import SwiftData

/// Общая панель редактора: «Готово» закрывает лист; пустой новый объект удаляется при закрытии.
private struct EditorChrome: ViewModifier {
    let title: String
    let isValid: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .screenBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.fontWeight(.semibold).disabled(!isValid)
                }
            }
    }
}

extension View {
    func editorChrome(_ title: String, isValid: Bool = true) -> some View {
        modifier(EditorChrome(title: title, isValid: isValid))
    }
}

private func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

struct AreaEditorView: View {
    @Bindable var area: Area
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                TextField("Название направления", text: $area.name)
                    .font(.title3.weight(.semibold))
                TextField("Описание", text: $area.detail, axis: .vertical).lineLimit(1...5)
            }
            Section("Цвет") { ColorPickerRow(selection: $area.colorKey) }
            Section("Значок") {
                SymbolPickerRow(selection: $area.symbol, symbols: Symbols.areas, color: Palette.color(area.colorKey))
            }
            Section {
                Toggle("В архиве", isOn: $area.isArchived)
                Button("Удалить направление", role: .destructive) { confirmDelete = true }
            }
        }
        .editorChrome("Направление", isValid: !isBlank(area.name))
        .interactiveDismissDisabled(isBlank(area.name))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank(area.name) {
                    Button("Отмена") { DataService.delete(area, context); dismiss() }
                }
            }
        }
        .confirmationDialog("Удалить направление со всеми целями и задачами?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { DataService.delete(area, context); dismiss() }
        }
    }
}

struct GoalEditorView: View {
    @Bindable var goal: Goal
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Area.order) private var areas: [Area]

    var body: some View {
        Form {
            Section {
                TextField("Название цели", text: $goal.title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                TextField("Зачем мне это? Критерий достижения", text: $goal.detail, axis: .vertical).lineLimit(2...8)
            }
            Section {
                Picker("Направление", selection: $goal.area) {
                    ForEach(areas) { Text($0.name).tag(Optional($0)) }
                }
                Picker("Статус", selection: $goal.status) {
                    ForEach(ItemStatus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Приоритет", selection: $goal.priority) {
                    ForEach(Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                OptionalDatePicker(title: "Срок", date: $goal.dueDate)
            }
        }
        .editorChrome("Цель", isValid: !isBlank(goal.title))
        .interactiveDismissDisabled(isBlank(goal.title))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank(goal.title) {
                    Button("Отмена") { DataService.delete(goal, context); dismiss() }
                }
            }
        }
    }
}

struct StageEditorView: View {
    @Bindable var stage: Stage
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField("Название этапа", text: $stage.title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                TextField("Критерий завершения, заметки", text: $stage.detail, axis: .vertical).lineLimit(2...8)
            }
            Section {
                Picker("Статус", selection: $stage.status) {
                    ForEach(ItemStatus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                OptionalDatePicker(title: "Срок", date: $stage.dueDate)
            }
            LinksSection(owner: EntityRef(kind: .stage, id: stage.uid))
            AttachmentsSection(owner: EntityRef(kind: .stage, id: stage.uid))
        }
        .editorChrome("Этап", isValid: !isBlank(stage.title))
        .interactiveDismissDisabled(isBlank(stage.title))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank(stage.title) {
                    Button("Отмена") { DataService.delete(stage, context); dismiss() }
                }
            }
        }
    }
}

struct TaskDetailView: View {
    @Bindable var task: TaskItem
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Goal.order) private var goals: [Goal]

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        task.setDone(!task.isDone)
                        Haptics.tap()
                    } label: {
                        CheckCircle(isOn: task.isDone, color: Palette.color(task.colorKey))
                    }
                    .buttonStyle(.borderless)
                    TextField("Что нужно сделать", text: $task.title, axis: .vertical)
                        .font(.title3.weight(.semibold))
                }
                TextField("Заметки", text: $task.detail, axis: .vertical).lineLimit(2...10)
            }

            Section("Когда") {
                OptionalDatePicker(title: "Запланировать", date: $task.scheduledAt,
                                   components: task.hasTime ? [.date, .hourAndMinute] : [.date],
                                   defaultDate: Date().startOfDay)
                if task.scheduledAt != nil {
                    Toggle("Указать время", isOn: $task.hasTime)
                    if task.hasTime {
                        Stepper("Длительность: \(task.durationMinutes) мин", value: $task.durationMinutes, in: 5...600, step: 5)
                    }
                    Toggle("Напомнить", isOn: $task.reminder)
                }
                OptionalDatePicker(title: "Крайний срок", date: $task.dueDate)
            }

            Section("Roadmap") {
                Picker("Цель", selection: $task.goal) {
                    Text("Входящие").tag(Optional<Goal>.none)
                    ForEach(goals) { goal in
                        Text(goal.title.isEmpty ? "Без названия" : goal.title).tag(Optional(goal))
                    }
                }
                .onChange(of: task.goal) { _, newGoal in
                    if task.stage?.goal?.uid != newGoal?.uid { task.stage = nil }
                }
                if let goal = task.goal, !goal.stageList.isEmpty {
                    Picker("Этап", selection: $task.stage) {
                        Text("Без этапа").tag(Optional<Stage>.none)
                        ForEach(goal.stageList) { stage in
                            Text(stage.title.isEmpty ? "Этап" : stage.title).tag(Optional(stage))
                        }
                    }
                }
                Picker("Приоритет", selection: $task.priority) {
                    ForEach(Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("На паузе", isOn: $task.isPaused)
            }

            if task.parent == nil {
                Section("Подзадачи") {
                    ForEach(task.subtaskList) { sub in
                        SubtaskRow(task: sub)
                            .swipeActions {
                                Button("Удалить", role: .destructive) { DataService.delete(sub, context) }
                            }
                    }
                    QuickAddField(placeholder: "Новая подзадача") { title in
                        let sub = TaskItem(title: title, order: DataService.nextOrder(task.subtaskList) { $0.order })
                        sub.parent = task
                        context.insert(sub)
                    }
                }
            }

            LinksSection(owner: EntityRef(kind: .task, id: task.uid))
            AttachmentsSection(owner: EntityRef(kind: .task, id: task.uid))

            Section {
                Button("Удалить задачу", role: .destructive) {
                    DataService.delete(task, context)
                    dismiss()
                }
            }
        }
        .editorChrome("Задача", isValid: !isBlank(task.title))
        .interactiveDismissDisabled(isBlank(task.title))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank(task.title) {
                    Button("Отмена") { DataService.delete(task, context); dismiss() }
                }
            }
        }
        .onDisappear { NotificationService.refresh(context) }
    }
}

private struct SubtaskRow: View {
    @Bindable var task: TaskItem

    var body: some View {
        HStack(spacing: 12) {
            Button {
                task.setDone(!task.isDone)
                Haptics.tap()
            } label: {
                CheckCircle(isOn: task.isDone, size: 22)
            }
            .buttonStyle(.borderless)
            TextField("Подзадача", text: $task.title)
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
        }
    }
}
