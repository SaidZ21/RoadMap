import SwiftUI
import SwiftData

/// Набор, выбранный для слова.
enum DeckChoice: Hashable {
    /// «Без набора».
    case loose
    case existing(String)
    /// Новый набор; имя вводят отдельно.
    case new

    /// Набор по имени из карточки: пустое имя — слово вне наборов.
    init(name: String) { self = name.isEmpty ? .loose : .existing(name) }
}

/// Куда положить слово: папка и набор внутри неё. Папка хранит наборы, слово лежит в наборе,
/// поэтому выбор папки без набора невозможен — для пустой папки предлагается новый набор с её именем.
struct WordDestination: Equatable {
    var folderID: UUID?
    var deck: DeckChoice = .loose
    /// Имя для `.new`.
    var newDeck: String = ""

    /// Итоговое имя набора.
    var resolvedDeck: String {
        switch deck {
        case .loose: ""
        case .existing(let name): name
        case .new: newDeck.trimmingCharacters(in: .whitespaces)
        }
    }

    var isValid: Bool { deck != .new || !resolvedDeck.isEmpty }

    /// Текущее место набора `deck`.
    @MainActor
    static func of(deck: String) -> WordDestination {
        WordDestination(folderID: WordFolderStore.shared.folder(of: deck)?.id, deck: DeckChoice(name: deck))
    }

    /// Папка без выбранного набора: первый её набор, а если их нет — новый набор с именем папки.
    @MainActor
    static func inFolder(_ folderID: UUID, existing decks: [String]) -> WordDestination {
        var value = WordDestination(folderID: folderID)
        value.adjustDeck(existing: decks)
        return value
    }

    /// Наборы, которые можно выбрать в текущей папке (или вне папок).
    @MainActor
    func availableDecks(existing decks: [String]) -> [String] {
        let store = WordFolderStore.shared
        if let folderID, let folder = store.folder(id: folderID) {
            return folder.decks.filter { !$0.isEmpty && decks.contains($0) }
        }
        return decks.filter { !$0.isEmpty && store.folder(of: $0) == nil }
    }

    /// После смены папки набор должен быть из этой папки.
    @MainActor
    mutating func adjustDeck(existing decks: [String]) {
        let options = availableDecks(existing: decks)
        if case .existing(let name) = deck, options.contains(name) { return }
        guard deck != .new else { return }
        guard let folderID else {
            deck = .loose
            return
        }
        if let first = options.first {
            deck = .existing(first)
        } else {
            deck = .new
            if newDeck.isEmpty { newDeck = WordFolderStore.shared.folder(id: folderID)?.name ?? "" }
        }
    }

    /// Место для нового слова раздела `language`, если папку не выбрали.
    @MainActor
    mutating func placeInSection(_ language: StudyLanguage, cards: [WordCard], existing decks: [String]) {
        guard folderID == nil, deck == .loose || deck == .new,
              let folder = WordFolderStore.shared.requiredFolder(language, cards: cards) else { return }
        folderID = folder
        adjustDeck(existing: decks)
    }

    /// Кладёт слова в набор и набор — в выбранную папку.
    @MainActor
    func apply(to cards: [WordCard]) {
        let name = resolvedDeck
        for card in cards { card.deck = name }
        guard !name.isEmpty else { return }
        let store = WordFolderStore.shared
        if let folderID {
            if store.folder(of: name)?.id != folderID { store.move(deck: name, to: folderID) }
        } else if deck == .new {
            store.move(deck: name, to: nil)
        }
    }

    /// Сохраняет слово, найденное в словаре или выделенное в книге. Новое слово попадает в раздел своего языка;
    /// у слова, которое уже было, набор меняется, только если его выбрали.
    @MainActor
    mutating func save(_ card: WordCard, language: StudyLanguage, cards: [WordCard], in context: ModelContext) -> Bool {
        let isNew = card.modelContext == nil
        if isNew { context.insert(card) }
        if isNew || card.deck.isEmpty { placeInSection(language, cards: cards, existing: DeckSummary.names(cards)) }
        if isNew || !resolvedDeck.isEmpty { apply(to: [card]) }
        return context.saveOrReport()
    }
}

/// Выбор папки и набора. Работает и в `Form`, и в обычной карточке.
struct WordDestinationPicker: View {
    @Binding var destination: WordDestination
    /// Имена всех существующих наборов.
    let decks: [String]
    private var store: WordFolderStore { WordFolderStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Папка", systemImage: "folder") {
                Picker("Папка", selection: $destination.folderID) {
                    Text("Без папки").tag(UUID?.none)
                    ForEach(store.folders) { folder in
                        Label(folder.name, systemImage: folder.symbol).tag(Optional(folder.id))
                    }
                }
            }
            row("Набор", systemImage: "rectangle.stack") {
                Picker("Набор", selection: $destination.deck) {
                    if destination.folderID == nil { Text("Без набора").tag(DeckChoice.loose) }
                    ForEach(destination.availableDecks(existing: decks), id: \.self) { Text($0).tag(DeckChoice.existing($0)) }
                    Text("Новый набор…").tag(DeckChoice.new)
                }
            }
            if destination.deck == .new {
                TextField("Название набора", text: $destination.newDeck)
                    .padding(12)
                    .background(Color.screen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .onChange(of: destination.folderID) { _, _ in destination.adjustDeck(existing: decks) }
    }

    private func row<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Label(title, systemImage: systemImage).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            content().labelsHidden().pickerStyle(.menu).tint(Brand.accent)
        }
    }
}

/// Перенос выбранных слов в папку и набор.
struct MoveWordsSheet: View {
    let cards: [WordCard]
    let decks: [String]
    var onDone: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var destination = WordDestination()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    WordDestinationPicker(destination: $destination, decks: decks)
                } footer: {
                    Text("Слова окажутся в выбранном наборе; набор — в выбранной папке.")
                }
            }
            .screenBackground()
            .navigationTitle(cards.count == 1 ? "Перенести слово" : "Перенести слова · \(cards.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Перенести") {
                        destination.apply(to: cards)
                        context.saveOrReport()
                        Haptics.success()
                        onDone()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!destination.isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
