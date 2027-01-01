import SwiftUI
import SwiftData

struct NotesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var search = ""
    @State private var kind: NoteKind?
    @State private var tag: String?
    @State private var creating: Note?

    private var allTags: [String] {
        Array(Set(notes.flatMap(\.tags))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var filtered: [Note] {
        notes.filter { note in
            if let kind, note.kind != kind { return false }
            if let tag, !note.tags.contains(tag) { return false }
            if search.isEmpty { return true }
            return note.title.localizedCaseInsensitiveContains(search)
                || note.body.localizedCaseInsensitiveContains(search)
                || note.tags.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        .sorted { ($0.isPinned ? 1 : 0) > ($1.isPinned ? 1 : 0) }
    }

    var body: some View {
        Group {
            if notes.isEmpty {
                EmptyStateView(symbol: "note.text", title: "Заметок пока нет",
                               message: "Записывайте мысли, идеи и конспекты. Заметку можно связать с книгой, целью или задачей.",
                               actionTitle: "Новая заметка") { create(.note) }
            } else {
                List {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button { kind = nil; tag = nil } label: { Chip(title: "Все", isSelected: kind == nil && tag == nil) }
                                ForEach(NoteKind.allCases, id: \.self) { value in
                                    Button { kind = kind == value ? nil : value } label: {
                                        Chip(title: value.title, symbol: value.symbol, isSelected: kind == value)
                                    }
                                }
                                ForEach(allTags, id: \.self) { value in
                                    Button { tag = tag == value ? nil : value } label: {
                                        Chip(title: "#" + value, isSelected: tag == value, color: .orange)
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }

                    ForEach(filtered) { note in
                        NavigationLink {
                            NoteEditorView(note: note)
                        } label: {
                            NoteRow(note: note)
                        }
                        .cardRow()
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) { DataService.delete(note, context) }
                        }
                        .swipeActions(edge: .leading) {
                            Button(note.isFavorite ? "Убрать" : "В избранное", systemImage: "star") { note.isFavorite.toggle() }.tint(.yellow)
                            Button(note.isPinned ? "Открепить" : "Закрепить", systemImage: "pin") { note.isPinned.toggle() }.tint(.orange)
                        }
                    }
                    if filtered.isEmpty {
                        Text("Ничего не найдено").foregroundStyle(.secondary).listRowBackground(Color.clear)
                    }
                }
                .screenBackground()
                .searchable(text: $search, prompt: "Поиск по заметкам и тегам")
            }
        }
        .background { AppBackground() }
        .navigationTitle("Заметки")
        .toolbar {
            Menu {
                ForEach(NoteKind.allCases, id: \.self) { value in
                    Button(value.title, systemImage: value.symbol) { create(value) }
                }
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("Новая заметка")
        }
        .sheet(item: $creating) { note in
            NavigationStack { NoteEditorView(note: note, isModal: true) }
        }
    }

    private func create(_ kind: NoteKind) {
        let note = Note(kind: kind)
        context.insert(note)
        creating = note
    }
}

struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if note.isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
                Text(note.displayTitle).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                if note.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
            }
            if !note.body.isEmpty, !note.title.isEmpty {
                Text(note.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack(spacing: 8) {
                Label(note.kind.title, systemImage: note.kind.symbol)
                Text(note.updatedAt.formatted(date: .abbreviated, time: .omitted))
                ForEach(note.tags.prefix(3), id: \.self) { Text("#" + $0).foregroundStyle(.orange) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}

struct NoteEditorView: View {
    @Bindable var note: Note
    var isModal = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var preview = false
    @State private var newTag = ""
    @State private var deleted = false

    private var owner: EntityRef { EntityRef(kind: .note, id: note.uid) }

    var body: some View {
        Form {
            Section {
                TextField("Заголовок", text: $note.title, axis: .vertical)
                    .font(.title2.weight(.bold))
                if note.kind == .material {
                    TextField("Ссылка на источник", text: $note.sourceURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let url = URL(string: note.sourceURL), url.scheme?.hasPrefix("http") == true {
                        Link(destination: url) { Label("Открыть источник", systemImage: "safari") }
                    }
                }
                if preview {
                    if note.body.isEmpty {
                        Text("Пусто").foregroundStyle(.secondary)
                    } else {
                        MarkdownView(text: note.body)
                    }
                } else {
                    MarkdownTextView(text: $note.body)
                        .overlay(alignment: .topLeading) {
                            if note.body.isEmpty {
                                Text("Текст заметки").foregroundStyle(.tertiary).padding(.top, 8).allowsHitTesting(false)
                            }
                        }
                }
            } footer: {
                Text("\(note.kind.title) · изменено \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
            }

            Section("Теги") {
                if !note.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(note.tags, id: \.self) { tag in
                                Button {
                                    note.tags.removeAll { $0 == tag }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("#" + tag)
                                        Image(systemName: "xmark").font(.caption2)
                                    }
                                    .font(.subheadline)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.orange)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Убрать тег \(tag)")
                            }
                        }
                    }
                }
                TextField("Добавить тег", text: $newTag)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(addTag)
            }

            LinksSection(owner: owner)
            AttachmentsSection(owner: owner)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isModal {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { preview.toggle() } label: { Image(systemName: preview ? "pencil" : "eye") }
                    .accessibilityLabel(preview ? "Редактировать" : "Просмотр")
                Button { note.isFavorite.toggle(); Haptics.tap() } label: {
                    Image(systemName: note.isFavorite ? "star.fill" : "star").foregroundStyle(.yellow)
                }
                .accessibilityLabel("Избранное")
                Menu {
                    Picker("Тип", selection: $note.kind) {
                        ForEach(NoteKind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    Button(note.isPinned ? "Открепить" : "Закрепить", systemImage: "pin") { note.isPinned.toggle() }
                    Button("Удалить", systemImage: "trash", role: .destructive) {
                        deleted = true
                        DataService.delete(note, context)
                        dismiss()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Действия с заметкой")
            }
        }
        .onChange(of: note.body) { _, _ in note.updatedAt = Date() }
        .onChange(of: note.title) { _, _ in note.updatedAt = Date() }
        .onDisappear {
            // Пустая заметка без связей и файлов не сохраняется.
            guard !deleted, !note.isDeleted, note.isEmpty, note.tags.isEmpty else { return }
            if DataService.links(for: note.uid, context).isEmpty { DataService.delete(note, context) }
        }
    }

    private func addTag() {
        let tag = newTag.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#"))).lowercased()
        if !tag.isEmpty, !note.tags.contains(tag) { note.tags.append(tag) }
        newTag = ""
    }
}
