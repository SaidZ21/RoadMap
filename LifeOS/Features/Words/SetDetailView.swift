import SwiftUI
import SwiftData

struct SetDetailView: View {
    @Bindable var set: StudySet
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var filter: Filter = .all
    @State private var search = ""
    @State private var editing = false
    @State private var importing = false
    @State private var addingCard = false
    @State private var editingCard: Flashcard?
    @State private var studying = false
    @State private var confirmDelete = false
    @State private var demoHandled = false

    enum Filter: Hashable {
        case all, starred
        case mastery(CardMastery)
    }

    private var visibleCards: [Flashcard] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        return set.cardList.filter { card in
            switch filter {
            case .all: break
            case .starred: if !card.isStarred { return false }
            case .mastery(let value): if card.mastery != value { return false }
            }
            guard !needle.isEmpty else { return true }
            return card.term.localizedCaseInsensitiveContains(needle)
                || card.definition.localizedCaseInsensitiveContains(needle)
                || card.transcription.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        List {
            Section { SetHeader(set: set) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

            Section { actions }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

            Section {
                filterChips
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                ForEach(visibleCards) { card in
                    CardRow(card: card, termLanguage: set.termLanguage)
                        .contentShape(Rectangle())
                        .onTapGesture { editingCard = card }
                        .cardRow()
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) { context.delete(card) }
                        }
                        .swipeActions(edge: .leading) {
                            Button(card.isStarred ? "Убрать" : "Отметить", systemImage: "star") { card.isStarred.toggle() }
                                .tint(.yellow)
                        }
                }
                if visibleCards.isEmpty {
                    Text(set.cardList.isEmpty ? "Карточек пока нет — добавьте слова списком или по одному." : "Ничего не найдено")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            } header: {
                Text("Карточки · \(set.cardList.count)")
            }
        }
        .screenBackground()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Поиск в наборе")
        .navigationTitle(set.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarMenu }
        .sheet(isPresented: $editing) { SetEditorView(set: set) }
        .sheet(isPresented: $importing) { BulkImportView(target: set) }
        .sheet(isPresented: $addingCard) { CardEditorView(set: set, card: nil) }
        .sheet(item: $editingCard) { CardEditorView(set: set, card: $0) }
        .fullScreenCover(isPresented: $studying) { FlashcardsView(set: set) }
        .confirmationDialog("Удалить набор «\(set.displayTitle)» и все карточки?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                context.delete(set)
                dismiss()
            }
        }
        .onAppear(perform: handleDemo)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                studying = true
            } label: {
                Label("Карточки", systemImage: "rectangle.on.rectangle.angled")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(.white)
                    .background(Palette.color(set.colorKey).gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.borderless)
            .disabled(set.cardList.isEmpty)
            .opacity(set.cardList.isEmpty ? 0.5 : 1)

            HStack(spacing: 10) {
                smallAction("Списком", "text.badge.plus") { importing = true }
                smallAction("Слово", "plus") { addingCard = true }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private func smallAction(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.borderless)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все", nil, .all, .accentColor)
                ForEach(CardMastery.allCases, id: \.self) { value in
                    chip(value.title, nil, .mastery(value), Palette.color(value.colorKey))
                }
                chip("Отмеченные", "star.fill", .starred, .yellow)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, _ symbol: String?, _ value: Filter, _ color: Color) -> some View {
        Button { filter = value } label: { Chip(title: title, symbol: symbol, isSelected: filter == value, color: color) }
            .buttonStyle(.borderless)
    }

    private var toolbarMenu: some View {
        Menu {
            Button("Изменить набор", systemImage: "pencil") { editing = true }
            ShareLink(item: CardImportParser.export(set.cardList.map { ($0.term, $0.definition) })) {
                Label("Поделиться как текст", systemImage: "square.and.arrow.up")
            }
            Button("Сбросить прогресс", systemImage: "arrow.counterclockwise") {
                for card in set.cardList { card.level = 0 }
            }
            Button("Удалить набор", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func handleDemo() {
        guard !demoHandled, let screen = DemoMode.screen else { return }
        demoHandled = true
        switch screen {
        case "flashcards", "flip": studying = true
        case "add": addingCard = true
        default: break
        }
    }
}

private struct SetHeader: View {
    let set: StudySet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(set.displayTitle).font(.title2.weight(.bold))
                if !set.detail.isEmpty {
                    Text(set.detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Label("\(StudyLanguage.title(set.termLanguage)) → \(StudyLanguage.title(set.definitionLanguage))",
                      systemImage: "speaker.wave.2")
                ForEach(set.folderList) { folder in
                    Label(folder.displayName, systemImage: "folder")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            HStack(spacing: 0) {
                ForEach(CardMastery.allCases.reversed(), id: \.self) { value in
                    VStack(spacing: 2) {
                        Text("\(set.count(value))").font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Palette.color(value.colorKey))
                        Text(value.title).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            MasteryBar(set: set)
        }
        .card()
        .padding(.horizontal, 20)
    }
}

struct CardRow: View {
    let card: Flashcard
    let termLanguage: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(Palette.color(card.mastery.colorKey)).frame(width: 8, height: 8).padding(.top, 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.term).font(.title3.weight(.medium))
                if !card.transcription.isEmpty {
                    Text(card.transcription).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(card.definition).font(.subheadline)
                if !card.example.isEmpty {
                    Text(card.example).font(.caption).foregroundStyle(.secondary).italic()
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                Button {
                    SpeechService.shared.speak(card.term, language: termLanguage)
                } label: {
                    Image(systemName: "speaker.wave.2").font(.subheadline)
                }
                .accessibilityLabel("Озвучить")
                Button {
                    card.isStarred.toggle()
                } label: {
                    Image(systemName: card.isStarred ? "star.fill" : "star").font(.subheadline)
                        .foregroundStyle(card.isStarred ? Color.yellow : Color.secondary)
                }
                .accessibilityLabel(card.isStarred ? "Снять отметку" : "Отметить")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
