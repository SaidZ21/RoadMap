import SwiftUI
import SwiftData

/// Единое избранное. Ничего не копируется: здесь показываются сами цитаты (выделения в книгах)
/// и заметки с отметкой «избранное», поэтому каждая запись ведёт к оригиналу.
struct FavoritesView: View {
    private enum Filter: String, CaseIterable {
        case all = "Все", quotes = "Цитаты", thoughts = "Мысли", ideas = "Идеи", notes = "Заметки", materials = "Материалы"
    }

    private enum Item: Identifiable {
        case quote(Highlight)
        case note(Note)

        var id: UUID {
            switch self {
            case .quote(let h): h.uid
            case .note(let n): n.uid
            }
        }
        var date: Date {
            switch self {
            case .quote(let h): h.createdAt
            case .note(let n): n.updatedAt
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Highlight> { $0.isFavorite }) private var quotes: [Highlight]
    @Query(filter: #Predicate<Note> { $0.isFavorite }) private var notes: [Note]
    @State private var filter: Filter = .all
    @State private var search = ""
    @State private var reading: ReaderRequest?
    @State private var creating: Note?
    @State private var detail: Highlight?

    private var items: [Item] {
        var list: [Item] = []
        if filter == .all || filter == .quotes { list += quotes.map(Item.quote) }
        let kind: NoteKind?
        switch filter {
        case .thoughts: kind = NoteKind.thought
        case .ideas: kind = NoteKind.idea
        case .notes: kind = NoteKind.note
        case .materials: kind = NoteKind.material
        default: kind = nil
        }
        if filter != .quotes {
            list += notes.filter { kind == nil || $0.kind == kind }.map(Item.note)
        }
        if !search.isEmpty {
            list = list.filter { item in
                switch item {
                case .quote(let h):
                    return h.text.localizedCaseInsensitiveContains(search) || h.comment.localizedCaseInsensitiveContains(search)
                        || h.sourceTitle.localizedCaseInsensitiveContains(search)
                case .note(let n):
                    return n.title.localizedCaseInsensitiveContains(search) || n.body.localizedCaseInsensitiveContains(search)
                }
            }
        }
        return list.sorted { $0.date > $1.date }
    }

    var body: some View {
        Group {
            if quotes.isEmpty && notes.isEmpty {
                EmptyStateView(symbol: "star.fill", title: "Здесь будут ваши цитаты",
                               message: "Откройте книгу, удерживайте палец на тексте и нажмите «Сохранить в избранное». Сюда же попадают ваши мысли и идеи.",
                               actionTitle: "Записать мысль") { create(.thought) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Filter.allCases, id: \.self) { value in
                                    Button { withAnimation { filter = value } } label: {
                                        Chip(title: value.rawValue, isSelected: filter == value)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(items) { item in
                            switch item {
                            case .quote(let highlight):
                                Button { detail = highlight } label: { QuoteCard(highlight: highlight) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Открыть в книге", systemImage: "book") { open(highlight) }
                                        Button("Копировать", systemImage: "doc.on.doc") { UIPasteboard.general.string = highlight.text }
                                        Button("Убрать из избранного", systemImage: "star.slash") { highlight.isFavorite = false }
                                    }
                            case .note(let note):
                                NavigationLink {
                                    NoteEditorView(note: note)
                                } label: {
                                    NoteRow(note: note).card()
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Убрать из избранного", systemImage: "star.slash") { note.isFavorite = false }
                                }
                            }
                        }
                        if items.isEmpty {
                            Text("Ничего не найдено").foregroundStyle(.secondary).padding(.top, 24)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .searchable(text: $search, prompt: "Поиск в избранном")
            }
        }
        .background { AppBackground() }
        .navigationTitle("Избранное")
        .toolbar {
            Menu {
                Button("Мысль", systemImage: NoteKind.thought.symbol) { create(.thought) }
                Button("Идея", systemImage: NoteKind.idea.symbol) { create(.idea) }
                Button("Материал", systemImage: NoteKind.material.symbol) { create(.material) }
            } label: {
                Image(systemName: "plus.circle.fill").font(.title3)
            }
            .accessibilityLabel("Добавить в избранное")
        }
        .sheet(item: $creating) { note in
            NavigationStack { NoteEditorView(note: note, isModal: true) }
        }
        .sheet(item: $detail) { highlight in
            QuoteDetailView(highlight: highlight) { open(highlight, delayed: true) }
        }
        .fullScreenCover(item: $reading) { ReaderView(request: $0) }
    }

    private func open(_ highlight: Highlight, delayed: Bool = false) {
        guard let book = highlight.book else { return }
        let request = ReaderRequest(book: book, target: .highlight(highlight))
        if delayed {
            // Ридер открывается после того, как закроется лист с цитатой.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { reading = request }
        } else {
            reading = request
        }
    }

    private func create(_ kind: NoteKind) {
        let note = Note(kind: kind)
        note.isFavorite = true
        context.insert(note)
        creating = note
    }
}
