import SwiftUI
import SwiftData

/// Поиск слова некитайского языка: перевод системным переводчиком, для английского — ещё транскрипция,
/// толкования и примеры. Слово сразу добавляется в карточки.
struct TranslationSearchView: View {
    let language: StudyLanguage
    var initialQuery = ""
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [WordCard]
    @State private var query = ""
    @State private var word = ""
    @State private var translation = ""
    @State private var toTranslate: String?
    @State private var translationError: String?
    @State private var entry: EnglishDictionary.Entry?
    @State private var entryError: String?
    @State private var destination = WordDestination()
    @State private var added = false
    @FocusState private var focused: Bool

    private var decks: [String] { DeckSummary.make(cards).map(\.name).filter { !$0.isEmpty } }
    private var existing: WordCard? { cards.first { $0.hanzi.localizedCaseInsensitiveCompare(word) == .orderedSame } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DictionaryField(placeholder: "\(language.title): слово или фраза", text: $query, focused: $focused) { search(query) }
                    if word.isEmpty {
                        Text("Перевод делает сам iPhone, без интернета. При первом слове он предложит скачать язык.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        wordCard
                        if let entry { meanings(entry) }
                        if let entryError { Text(entryError).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { AppBackground() }
            .navigationTitle("Словарь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .systemTranslation($toTranslate, from: language) { result in
                switch result {
                case .success(let value): translation = value
                case .failure(let error): translationError = "Перевод не получился: \(error.localizedDescription). Впишите его сами."
                }
            }
            .onAppear {
                let store = WordFolderStore.shared
                if let folder = store.folders(language, cards: cards).first?.id {
                    destination = .inFolder(folder, existing: decks)
                }
                // `-bkrsQuery` — для скриншотов CI.
                query = initialQuery.isEmpty ? UserDefaults.standard.string(forKey: "bkrsQuery") ?? "" : initialQuery
                if query.isEmpty { focused = true } else { search(query) }
            }
        }
    }

    private var wordCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(word).font(.largeTitle.weight(.medium)).textSelection(.enabled)
                Spacer()
                Button { Speaker.shared.speak(word, language) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .foregroundStyle(Brand.accent).accessibilityLabel("Произнести")
            }
            if let entry, !entry.phonetic.isEmpty { Text(entry.phonetic).font(.title3).foregroundStyle(Brand.accent) }
            if let translationError { Text(translationError).font(.footnote).foregroundStyle(.secondary) }
            if added {
                Label("Добавлено", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Brand.sage)
            } else {
                TextField(toTranslate == nil ? "Перевод" : "Перевожу…", text: $translation, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(12)
                    .background(Color.screen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                WordDestinationPicker(destination: $destination, decks: decks)
                Button(existing == nil ? "Добавить в слова" : "Обновить слово", action: add)
                    .buttonStyle(GradientButtonStyle())
                    .disabled(translation.trimmingCharacters(in: .whitespaces).isEmpty || !destination.isValid)
            }
        }
        .card()
    }

    private func meanings(_ entry: EnglishDictionary.Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(entry.meanings.enumerated()), id: \.offset) { _, meaning in
                VStack(alignment: .leading, spacing: 6) {
                    Text(meaning.partOfSpeech).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.accent)
                    ForEach(Array(meaning.definitions.prefix(4).enumerated()), id: \.offset) { index, definition in
                        Text("\(index + 1). \(definition)").font(.subheadline)
                    }
                }
            }
            if !entry.examples.isEmpty {
                Divider()
                ForEach(Array(entry.examples.prefix(4).enumerated()), id: \.offset) { _, example in
                    Text(example).font(.callout).fontDesign(.serif).foregroundStyle(.secondary)
                }
            }
        }
        .card()
    }

    private func search(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        focused = false
        word = clean
        translation = existing?.translation ?? ""
        translationError = nil
        entry = nil
        entryError = nil
        added = false
        if translation.isEmpty { toTranslate = clean }
        guard language == .english, !clean.contains(" ") else { return }
        Task {
            do {
                let found = try await EnglishDictionary.search(clean)
                if word == clean { entry = found }
            } catch {
                if word == clean { entryError = "Толкование: \(error.localizedDescription)" }
            }
        }
    }

    private func add() {
        let card = existing ?? WordCard(hanzi: word)
        if card.pinyin.isEmpty { card.pinyin = entry?.phonetic ?? "" }
        card.translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if card.example.isEmpty { card.example = entry?.examples.first ?? "" }
        if card.note.isEmpty { card.note = entry?.summary ?? "" }
        if existing == nil { context.insert(card) }
        if existing == nil || card.deck.isEmpty { destination.placeInSection(language, cards: cards, existing: decks) }
        destination.apply(to: [card])
        added = context.saveOrReport()
        if added { Haptics.success() }
    }
}

/// Строка ввода для поиска в словаре.
struct DictionaryField: View {
    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let onSearch: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .focused(focused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit(onSearch)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Очистить")
            }
        }
        .card(padding: 14, radius: 16)
    }
}
