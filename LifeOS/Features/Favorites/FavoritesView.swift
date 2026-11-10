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
                EmptyStateView(symbol: "star", title: "В избранном пусто",
                               message: "Сохраняйте цитаты во время чтения, записывайте собственные мысли и идеи — всё важное соберётся здесь.",
                               actionTitle: "Записать мысль") { create(.thought) }
            } else {
                List {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Filter.allCases, id: \.self) { value in
                                    Button { filter = value } label: { Chip(title: value.rawValue, isSelected: filter == value, color: .yellow) }
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }

                    ForEach(items) { item in
                        switch item {
                        case .quote(let highlight):
                            Button {
                                if let book = highlight.book { reading = ReaderRequest(book: book, target: .highlight(highlight)) }
                            } label: {
                                QuoteCard(highlight: highlight)
                            }
                            .buttonStyle(.plain)
                            .cardRow()
                            .swipeActions {
                                Button("Убрать", systemImage: "star.slash") { highlight.isFavorite = false }.tint(.gray)
                            }
                        case .note(let note):
                            NavigationLink {
                                NoteEditorView(note: note)
                            } label: {
                                NoteRow(note: note)
                            }
                            .cardRow()
                            .swipeActions {
                                Button("Убрать", systemImage: "star.slash") { note.isFavorite = false }.tint(.gray)
                            }
                        }
                    }
                    if items.isEmpty {
                        Text("Ничего не найдено").foregroundStyle(.secondary).listRowBackground(Color.clear)
                    }
                }
                .screenBackground()
                .searchable(text: $search, prompt: "Поиск в избранном")
            }
        }
        .background(Color.screen.ignoresSafeArea())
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
        .fullScreenCover(item: $reading) { ReaderView(request: $0) }
    }

    private func create(_ kind: NoteKind) {
        let note = Note(kind: kind)
        note.isFavorite = true
        context.insert(note)
        creating = note
    }
}

struct QuoteCard: View {
    let highlight: Highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "quote.opening")
                .font(.title3)
                .foregroundStyle(Color(uiColor: Palette.highlightUIColor(highlight.colorKey)))
            Text(highlight.text)
                .font(.system(.body, design: .serif))
                .italic()
                .multilineTextAlignment(.leading)
                .lineLimit(12)
            if !highlight.comment.isEmpty {
                Text(highlight.comment).font(.footnote).foregroundStyle(.secondary)
            }
            if !highlight.sourceTitle.isEmpty {
                Text(highlight.sourceTitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
