import SwiftUI
import SwiftData

struct CardEditorView: View {
    @Bindable var card: WordCard
    var decks: [String] = []
    /// Для нового слова из папки: слово сразу попадёт в эту папку.
    var initialFolder: UUID?
    /// Язык раздела, из которого создают пустую карточку: по ещё не введённому слову его не определить.
    var newCardLanguage: StudyLanguage?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var destination = WordDestination()
    @State private var destinationReady = false
    @State private var isNew = false
    /// После удаления к карточке обращаться нельзя: база могла уже стереть её данные.
    @State private var deleted = false

    private var language: StudyLanguage {
        if let id = destination.folderID, let language = WordFolderStore.shared.folder(id: id)?.language { return language }
        return card.hanzi.isEmpty ? newCardLanguage ?? .chinese : card.language
    }

    var body: some View {
        if !deleted { form }
    }

    private var form: some View {
        Form {
            Section("Слово") {
                HStack {
                    TextField(language.wordPlaceholder, text: $card.hanzi).font(.system(size: 30, weight: .medium))
                    Button { Speaker.shared.speak(card.hanzi, language) } label: { Image(systemName: "speaker.wave.2") }
                        .buttonStyle(.borderless)
                        .disabled(card.hanzi.isEmpty)
                        .accessibilityLabel("Произнести")
                }
                TextField(language == .chinese ? "Пиньинь: nǐ hǎo или ni3 hao3" : language.transcriptionTitle, text: $card.pinyin)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if language == .chinese {
                    HStack {
                        Button("Цифры → тоны") { card.pinyin = Chinese.toneMarks(card.pinyin) }
                            .disabled(!card.pinyin.contains(where: \.isNumber))
                        Spacer()
                        Button("Подставить по иероглифам") { card.pinyin = Chinese.pinyin(for: card.hanzi) }
                            .disabled(!Chinese.containsHanzi(card.hanzi))
                    }
                    .font(.footnote)
                    .buttonStyle(.borderless)
                }
                TextField("Перевод", text: $card.translation, axis: .vertical)
            }
            Section("Пример и заметка") {
                TextField("Пример предложения", text: $card.example, axis: .vertical).lineLimit(1...4)
                TextField("Заметка", text: $card.note, axis: .vertical).lineLimit(1...4)
            }
            Section("Куда добавить") {
                WordDestinationPicker(destination: $destination, decks: decks)
            }
            Section {
                LabeledContent("Ступень запоминания", value: "\(card.box) из \(WordCard.intervals.count - 1)")
                LabeledContent("Повторений", value: "\(card.reviews)")
                Button("Начать учить заново") {
                    card.box = 0
                    card.dueAt = Date()
                }
                Button("Удалить слово", role: .destructive) {
                    deleted = true
                    context.delete(card)
                    dismiss()
                }
            }
        }
        .screenBackground()
        .navigationTitle("Слово")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() }.fontWeight(.semibold) }
        }
        .onAppear {
            guard !destinationReady else { return }
            destinationReady = true
            isNew = card.isBlank
            if let initialFolder, card.deck.isEmpty {
                destination = .inFolder(initialFolder, existing: decks)
            } else {
                destination = .of(deck: card.deck)
            }
        }
        .onDisappear {
            if deleted {
                // Осталось только сохранить удаление.
            } else if card.isBlank {
                context.delete(card)
            } else if destination.isValid {
                if isNew, let newCardLanguage {
                    destination.placeInSection(newCardLanguage, cards: (try? context.fetch(FetchDescriptor<WordCard>())) ?? [], existing: decks)
                }
                destination.apply(to: [card])
            }
            context.saveOrReport()
        }
    }
}

/// Быстрое добавление слова из читалки или текста.
struct QuickWordSheet: View {
    let hanzi: String
    var language: StudyLanguage

    init(hanzi: String, language: StudyLanguage? = nil) {
        self.hanzi = hanzi
        self.language = language ?? .detect(hanzi)
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [WordCard]
    @State private var pinyin = ""
    @State private var translation = ""
    @State private var destination = WordDestination()
    @State private var lookup: Lookup = .idle
    @State private var fullMeaning = ""
    @State private var example = ""
    @State private var toTranslate: String?

    enum Lookup: Equatable { case idle, loading, failed(String) }

    /// Последний выбранный набор: слова из одной книги удобно складывать в одно место.
    @AppStorage("quickWordDeck") private var lastDeck = ""

    private var existing: WordCard? { cards.first { $0.hanzi == hanzi } }
    private var decks: [String] { DeckSummary.make(cards).map(\.name).filter { !$0.isEmpty } }
    private var isChinese: Bool { language == .chinese }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(hanzi).font(.system(size: 34, weight: .medium))
                        Spacer()
                        Button { Speaker.shared.speak(hanzi, language) } label: { Image(systemName: "speaker.wave.2") }
                            .accessibilityLabel("Произнести")
                    }
                    TextField(language.transcriptionTitle, text: $pinyin)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Перевод", text: $translation, axis: .vertical)
                    Button {
                        fill()
                    } label: {
                        HStack {
                            Label(lookup == .loading ? "Ищу…" : isChinese ? "Перевод из словаря БКРС" : "Перевести", systemImage: "magnifyingglass")
                            if lookup == .loading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(lookup == .loading)
                } footer: {
                    if case let .failed(message) = lookup {
                        Text(message).foregroundStyle(.red)
                    } else if existing != nil {
                        Text("Это слово уже есть в словаре — перевод обновится.")
                    }
                }
                Section("Куда добавить") {
                    WordDestinationPicker(destination: $destination, decks: decks)
                }
            }
            .systemTranslation($toTranslate, from: language) { result in
                switch result {
                case .success(let value):
                    translation = value
                    lookup = .idle
                case .failure(let error):
                    lookup = .failed(error.localizedDescription)
                }
            }
            .navigationTitle("В слова")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        let card = existing ?? WordCard(hanzi: hanzi)
                        card.pinyin = isChinese ? Chinese.toneMarks(pinyin) : pinyin
                        card.translation = translation
                        if card.example.isEmpty { card.example = example }
                        if card.note.isEmpty, !fullMeaning.isEmpty { card.note = fullMeaning }
                        if existing == nil { context.insert(card) }
                        if existing == nil || !destination.resolvedDeck.isEmpty { destination.apply(to: [card]) }
                        lastDeck = destination.resolvedDeck
                        context.saveOrReport()
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!destination.isValid)
                }
            }
            .onAppear {
                pinyin = existing?.pinyin ?? (isChinese ? Chinese.pinyin(for: hanzi) : "")
                translation = existing?.translation ?? ""
                destination = .of(deck: existing?.deck ?? (decks.contains(lastDeck) ? lastDeck : ""))
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func fill() {
        if isChinese { return fillFromBKRS() }
        lookup = .loading
        toTranslate = hanzi
        guard language == .english else { return }
        Task {
            // Транскрипция и толкование — дополнение к переводу: без них карточка тоже годится.
            guard let entry = try? await EnglishDictionary.search(hanzi) else { return }
            if pinyin.isEmpty { pinyin = entry.phonetic }
            fullMeaning = entry.summary
            example = entry.examples.first ?? ""
        }
    }

    private func fillFromBKRS() {
        lookup = .loading
        Task {
            do {
                switch try await BKRSService.search(hanzi) {
                case .found(let entry, _):
                    if !entry.pinyin.isEmpty { pinyin = entry.pinyin }
                    translation = DictionaryText.short(entry.meaningText)
                    fullMeaning = entry.meaningText
                    example = DictionaryText.examples(entry.meaningText).first ?? ""
                    lookup = .idle
                case .matches(.wordByWord, let parts, _, let url):
                    let entry = BKRSService.phraseEntry(hanzi, from: parts, sourceURL: url)
                    if !entry.pinyin.isEmpty { pinyin = entry.pinyin }
                    translation = BKRSService.phraseTranslation(parts)
                    fullMeaning = entry.meaningText
                    lookup = .idle
                case .matches, .notFound:
                    lookup = .failed("В БКРС нет такого слова — впишите перевод сами.")
                }
            } catch {
                lookup = .failed(error.localizedDescription)
            }
        }
    }
}
