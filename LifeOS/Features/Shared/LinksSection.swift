import SwiftUI
import SwiftData
import QuickLook
import UniformTypeIdentifiers

/// Секция «Связи» для любой сущности: показывает связанные объекты и позволяет добавить новые.
struct LinksSection: View {
    let owner: EntityRef
    @Environment(\.modelContext) private var context
    @Query private var links: [EntityLink]
    @State private var showPicker = false

    init(owner: EntityRef) {
        self.owner = owner
        let id = owner.id
        _links = Query(filter: #Predicate<EntityLink> { $0.aID == id || $0.bID == id }, sort: \EntityLink.createdAt)
    }

    var body: some View {
        Section("Связи") {
            ForEach(links) { link in
                if let ref = link.other(than: owner.id), let info = DataService.info(ref, context) {
                    NavigationLink {
                        EntityDestination(ref: ref)
                    } label: {
                        EntityRow(info: info, kind: ref.kind)
                    }
                    .swipeActions {
                        Button("Отвязать", role: .destructive) { context.delete(link) }
                    }
                }
            }
            Button {
                showPicker = true
            } label: {
                Label("Связать с…", systemImage: "link.badge.plus")
            }
        }
        .sheet(isPresented: $showPicker) {
            LinkPicker(owner: owner)
        }
    }
}

struct EntityRow: View {
    let info: DataService.Info
    let kind: EntityKind

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: info.symbol, color: Palette.color(info.colorKey), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).lineLimit(2)
                Text(info.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct LinkPicker: View {
    let owner: EntityRef
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var kind: EntityKind = .goal
    @State private var search = ""
    @State private var candidates: [(ref: EntityRef, info: DataService.Info)] = []

    private var filtered: [(ref: EntityRef, info: DataService.Info)] {
        guard !search.isEmpty else { return candidates }
        return candidates.filter { $0.info.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Тип", selection: $kind) {
                    ForEach(EntityKind.linkable, id: \.self) { Label($0.pluralTitle, systemImage: $0.symbol).tag($0) }
                }
                if filtered.isEmpty {
                    Text("Здесь пока пусто").foregroundStyle(.secondary)
                }
                ForEach(filtered, id: \.ref) { item in
                    Button {
                        DataService.link(owner, item.ref, context)
                        Haptics.tap()
                        dismiss()
                    } label: {
                        EntityRow(info: item.info, kind: item.ref.kind)
                    }
                    .tint(.primary)
                }
            }
            .searchable(text: $search, prompt: "Поиск")
            .navigationTitle("Связать с…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
            .onAppear(perform: load)
            .onChange(of: kind) { _, _ in load() }
        }
    }

    private func load() {
        let ids: [UUID]
        switch kind {
        case .area: ids = DataService.all(Area.self, context).map(\.uid)
        case .goal: ids = DataService.all(Goal.self, context).map(\.uid)
        case .stage: ids = DataService.all(Stage.self, context).map(\.uid)
        case .task: ids = DataService.all(TaskItem.self, context).map(\.uid)
        case .event: ids = DataService.all(Event.self, context).map(\.uid)
        case .habit: ids = DataService.all(Habit.self, context).map(\.uid)
        case .book: ids = DataService.all(Book.self, context).map(\.uid)
        case .note: ids = DataService.all(Note.self, context).filter { !$0.isEmpty }.map(\.uid)
        case .highlight: ids = DataService.all(Highlight.self, context).map(\.uid)
        }
        let linked = Set(DataService.linkedRefs(for: owner.id, context).map(\.id))
        candidates = ids.filter { $0 != owner.id && !linked.contains($0) }.compactMap { id in
            let ref = EntityRef(kind: kind, id: id)
            return DataService.info(ref, context).map { (ref: ref, info: $0) }
        }
        .sorted { $0.info.title.localizedCaseInsensitiveCompare($1.info.title) == .orderedAscending }
    }
}

/// Открывает экран сущности по ссылке — так связи ведут к оригинальному объекту.
struct EntityDestination: View {
    let ref: EntityRef
    @Environment(\.modelContext) private var context

    var body: some View {
        switch ref.kind {
        case .area:
            if let area = DataService.area(ref.id, context) { AreaDetailView(area: area) } else { missing }
        case .goal:
            if let goal = DataService.goal(ref.id, context) { GoalDetailView(goal: goal) } else { missing }
        case .stage:
            if let goal = DataService.stage(ref.id, context)?.goal { GoalDetailView(goal: goal) } else { missing }
        case .task:
            if let task = DataService.task(ref.id, context) { TaskDetailView(task: task) } else { missing }
        case .event:
            if let event = DataService.event(ref.id, context) { EventEditorView(event: event) } else { missing }
        case .habit:
            if let habit = DataService.habit(ref.id, context) { HabitDetailView(habit: habit) } else { missing }
        case .book:
            if let book = DataService.book(ref.id, context) { BookDetailView(book: book) } else { missing }
        case .note:
            if let note = DataService.note(ref.id, context) { NoteEditorView(note: note) } else { missing }
        case .highlight:
            if let book = DataService.highlight(ref.id, context)?.book { BookDetailView(book: book) } else { missing }
        }
    }

    private var missing: some View {
        EmptyStateView(symbol: "questionmark.circle", title: "Объект удалён", message: "Связанный элемент больше не существует.")
    }
}

/// Секция вложений для любой сущности.
struct AttachmentsSection: View {
    let owner: EntityRef
    @Environment(\.modelContext) private var context
    @Query private var attachments: [FileAttachment]
    @State private var showImporter = false
    @State private var previewURL: URL?
    @State private var errorText: String?

    init(owner: EntityRef) {
        self.owner = owner
        let id = owner.id
        _attachments = Query(filter: #Predicate<FileAttachment> { $0.ownerID == id }, sort: \FileAttachment.createdAt)
    }

    var body: some View {
        Section("Файлы") {
            ForEach(attachments) { attachment in
                Button {
                    previewURL = attachment.url
                } label: {
                    Label(attachment.originalName, systemImage: "paperclip").lineLimit(1)
                }
                .tint(.primary)
                .swipeActions {
                    Button("Удалить", role: .destructive) { DataService.delete(attachment, context) }
                }
            }
            Button {
                showImporter = true
            } label: {
                Label("Прикрепить файл", systemImage: "plus")
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    do {
                        let file = try FileStore.importAttachment(from: url)
                        context.insert(FileAttachment(storedName: file.stored, originalName: file.original,
                                                      ownerKind: owner.kind, ownerID: owner.id))
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .quickLookPreview($previewURL)
        .alert("Не удалось прикрепить файл", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }
}

/// Поле быстрого добавления: ввод названия и Return.
struct QuickAddField: View {
    let placeholder: String
    let onSubmit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint).font(.title3)
            TextField(placeholder, text: $text)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit {
                    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    onSubmit(title)
                    text = ""
                    focused = true
                }
        }
    }
}
