import SwiftUI
import SwiftData

/// Все слова языка одним списком: отбор по набору, поиск, перенос и удаление пачкой.
struct AllWordsView: View {
    let language: StudyLanguage
    @Environment(\.modelContext) private var context
    @Query(sort: \WordCard.createdAt, order: .reverse) private var allCards: [WordCard]
    @State private var search = ""
    @State private var deck: String?
    @State private var editing: WordCard?
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var moving = false
    @State private var confirmDelete = false

    private var cards: [WordCard] { allCards.filter { !$0.isBlank && $0.language == language } }
    private var allDecks: [String] { DeckSummary.make(allCards).map(\.name).filter { !$0.isEmpty } }

    var body: some View {
        let cards = cards
        let decks = DeckSummary.make(cards).map(\.name).filter { !$0.isEmpty }
        let visible = WordSearch.filter(cards, query: search).filter { deck == nil || $0.deck == deck }
        List {
            if decks.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button { deck = nil } label: { Chip(title: "Все", isSelected: deck == nil) }
                        ForEach(decks, id: \.self) { name in
                            Button { deck = deck == name ? nil : name } label: { Chip(title: name, isSelected: deck == name) }
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(visible) { card in wordRow(card) }
            } header: {
                wordsHeader("Слова · \(visible.count)", visible: visible)
            }
        }
        .screenBackground()
        .searchable(text: $search, prompt: "Слово, \(language == .chinese ? "пиньинь" : "транскрипция") или перевод")
        .navigationTitle("Все слова")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { card in
            NavigationStack { CardEditorView(card: card, decks: allDecks) }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar(visible) }
        }
        .sheet(isPresented: $moving, onDismiss: { if !selecting { selection = [] } }) {
            MoveWordsSheet(cards: selectedCards, decks: allDecks) {
                selection = []
                selecting = false
            }
        }
        .confirmationDialog("Удалить выбранные слова (\(selection.count))?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                for card in selectedCards { context.delete(card) }
                context.saveOrReport()
                selection = []
                selecting = false
            }
        }
    }

    /// Строка слова: в режиме выбора — с отметкой, иначе открывает карточку.
    private func wordRow(_ card: WordCard) -> some View {
        let isSelected = selection.contains(card.uid)
        return Button {
            if selecting {
                if isSelected { selection.remove(card.uid) } else { selection.insert(card.uid) }
                Haptics.tap()
            } else {
                editing = card
            }
        } label: {
            HStack(spacing: 12) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Brand.accent : Color.secondary)
                        .accessibilityHidden(true)
                }
                WordRow(card: card)
            }
        }
        .cardRow()
        .accessibilityAddTraits(selecting && isSelected ? .isSelected : [])
        .swipeActions {
            if !selecting {
                Button("Удалить", role: .destructive) {
                    context.delete(card)
                    context.saveOrReport()
                }
                Button("Перенести", systemImage: "folder") {
                    selection = [card.uid]
                    moving = true
                }
                .tint(Brand.accent)
            }
        }
    }

    private func wordsHeader(_ title: String, visible: [WordCard]) -> some View {
        HStack {
            Text(title)
            Spacer()
            if !visible.isEmpty {
                Button(selecting ? "Готово" : "Выбрать") {
                    withAnimation {
                        selecting.toggle()
                        if !selecting { selection = [] }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.accent)
                .textCase(nil)
            }
        }
    }

    private var selectedCards: [WordCard] { allCards.filter { selection.contains($0.uid) } }

    private func selectionBar(_ visible: [WordCard]) -> some View {
        let allSelected = !visible.isEmpty && visible.allSatisfy { selection.contains($0.uid) }
        return VStack(spacing: 10) {
            Text(selection.isEmpty ? "Отметьте слова" : "Выбрано: \(selection.count)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button(allSelected ? "Снять все" : "Выбрать все") {
                    if allSelected {
                        selection.subtract(visible.map(\.uid))
                    } else {
                        selection.formUnion(visible.map(\.uid))
                    }
                }
                .buttonStyle(.bordered)
                Button {
                    moving = true
                } label: {
                    Label("В папку / набор", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.accent)
                .disabled(selection.isEmpty)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(selection.isEmpty)
                .accessibilityLabel("Удалить выбранные")
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
