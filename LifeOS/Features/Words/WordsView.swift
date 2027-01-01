import SwiftUI
import SwiftData

enum WordsRoute: Hashable {
    case deck(String)
    case folder(UUID)
    case texts
    case allWords
}

/// Поиск по своим словам: слово, перевод, набор или транскрипция (пиньинь — без тонов и пробелов: «nihao» найдёт «nǐ hǎo»).
enum WordSearch {
    static func filter(_ cards: [WordCard], query: String) -> [WordCard] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return cards }
        let plain = Chinese.plain(text)
        return cards.filter { card in
            card.hanzi.localizedCaseInsensitiveContains(text)
                || card.translation.localizedCaseInsensitiveContains(text)
                || card.deck.localizedCaseInsensitiveContains(text)
                || (!plain.isEmpty && Chinese.plain(card.pinyin).contains(plain))
        }
    }
}

/// Раздел «Слова»: для выбранного языка — словарь, повторение, папки, наборы и тексты.
struct WordsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WordCard.createdAt, order: .reverse) private var allCards: [WordCard]
    @Query private var allTexts: [StudyText]
    @AppStorage("studyLanguage") private var language = StudyLanguage.chinese
    @State private var search = ""
    @State private var editing: WordCard?
    @State private var training: TrainingMode?
    @State private var importing = false
    @State private var lookingUp = false
    @State private var lookupQuery = ""
    @State private var newFolder = false
    @State private var folderForNew: UUID?
    @State private var path: [WordsRoute] = []
    @State private var demoHandled = false
    private var folderStore: WordFolderStore { WordFolderStore.shared }

    private var cards: [WordCard] { allCards.filter { !$0.isBlank && $0.language == language } }
    private var allDecks: [String] { DeckSummary.make(allCards).map(\.name).filter { !$0.isEmpty } }
    private var folders: [WordFolder] { folderStore.folders(language, cards: allCards) }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty { overview } else { searchSections }
            }
            .screenBackground()
            .searchable(text: $search, prompt: "Мои слова")
            .navigationTitle("Слова")
            .toolbar { addMenu }
            .sheet(item: $editing) { card in
                NavigationStack { CardEditorView(card: card, decks: allDecks, initialFolder: card.isBlank ? folderForNew : nil, newCardLanguage: language) }
            }
            .fullScreenCover(item: $training) { mode in
                TrainingView(mode: mode, cards: trainingSession(cards))
            }
            .sheet(isPresented: $importing) { WordsImportView(suggestedFolder: folderForNew, language: language) }
            .sheet(isPresented: $lookingUp) { DictionarySheet(language: language, query: lookupQuery) }
            .sheet(isPresented: $newFolder) {
                WordFolderEditor(folder: nil, language: language) { path.append(.folder($0.id)) }
            }
            .navigationDestination(for: WordsRoute.self) { route in
                switch route {
                case .deck(let name): DeckDetailView(deckName: name)
                case .folder(let id): WordFolderDetailView(folderID: id)
                case .texts: TextsView(language: language)
                case .allWords: AllWordsView(language: language)
                }
            }
            .onAppear(perform: openDemoScreen)
        }
    }

    private var addMenu: some View {
        Menu {
            Button("Найти в словаре", systemImage: "magnifyingglass") { lookUp() }
            Button("Добавить списком", systemImage: "text.badge.plus", action: startImport)
            Button("Одно слово", systemImage: "plus") {
                folderForNew = folderStore.sectionFolder(language, cards: allCards)
                let card = WordCard()
                context.insert(card)
                editing = card
            }
            Button("Новая папка", systemImage: "folder.badge.plus") { newFolder = true }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Добавить")
    }

    // MARK: Обзор

    @ViewBuilder private var overview: some View {
        let cards = cards
        let decks = DeckSummary.make(cards)
        let folders = folders
        let inFolders = Set(folders.flatMap(\.decks))
        let loose = decks.filter { !inFolders.contains($0.name) }

        languagePicker
        Section {
            Button { lookUp() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Brand.accent)
                    Text(language == .chinese ? "Найти слово в словаре 大БКРС" : "Найти и перевести слово").foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .cardRow()

        if cards.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Слов пока нет").font(.headline)
                    Text("Найдите слово в словаре, вставьте готовый список или выделите слово в книге.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Добавить списком", action: startImport).buttonStyle(.bordered).tint(Brand.accent)
                }
                .padding(.vertical, 6)
            }
            .cardRow()
        } else {
            trainingSection(cards)
        }

        Section("Папки") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(folders) { folder in
                        Button { path.append(.folder(folder.id)) } label: {
                            FolderTile(folder: folder, wordCount: cards.filter { folder.decks.contains($0.deck) }.count)
                        }
                        .buttonStyle(.plain)
                    }
                    Button { newFolder = true } label: { NewFolderTile() }.buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }

        if !loose.isEmpty {
            Section("Наборы вне папок") {
                ForEach(loose) { deck in
                    Button { path.append(.deck(deck.name)) } label: { DeckRow(deck: deck) }
                        .buttonStyle(.plain)
                        .cardRow()
                }
            }
        }

        Section {
            link(.texts, "Тексты", "doc.text", count: allTexts.filter { $0.language == language }.count)
            link(.allWords, "Все слова", "list.bullet", count: cards.count)
        }
    }

    private var languagePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StudyLanguage.allCases) { item in
                    Button { language = item } label: { Chip(title: item.title, isSelected: item == language) }
                }
            }
            .buttonStyle(.borderless)
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func link(_ route: WordsRoute, _ title: String, _ symbol: String, count: Int) -> some View {
        NavigationLink(value: route) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.vertical, 4)
        }
        .cardRow()
    }

    private func trainingSection(_ cards: [WordCard]) -> some View {
        let due = cards.filter { $0.isDue && !$0.isLearned }.count
        return Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 0) {
                    stat(due, "к повторению")
                    stat(cards.filter(\.isLearned).count, "выучено")
                    stat(cards.count, "всего")
                }
                HStack(spacing: 10) {
                    ForEach(TrainingMode.allCases) { mode in
                        Button { training = mode } label: {
                            VStack(spacing: 6) {
                                Image(systemName: mode.symbol).font(.title3)
                                Text(mode.title(language)).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white)
                            .background(Brand.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Text(due == 0 ? "На сегодня всё повторено." : "Тренировка начнётся со слов, которые пора повторить.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        .cardRow()
    }

    private func stat(_ value: Int, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title2.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Поиск

    @ViewBuilder private var searchSections: some View {
        let results = WordSearch.filter(cards, query: query)
        Section {
            Button { lookUp(query) } label: {
                Label("Найти «\(query)» в словаре", systemImage: "character.book.closed").lineLimit(2).padding(.vertical, 6)
            }
        }
        .cardRow()
        Section("Мои слова · \(results.count)") {
            if results.isEmpty {
                Text("Среди ваших слов «\(query)» нет.").foregroundStyle(.secondary).cardRow()
            }
            ForEach(results) { card in
                Button { editing = card } label: { WordRow(card: card) }.cardRow()
            }
        }
    }

    private func startImport() {
        folderForNew = folderStore.sectionFolder(language, cards: allCards)
        importing = true
    }

    private func lookUp(_ text: String = "") {
        lookupQuery = text
        lookingUp = true
    }

    /// Экран для скриншотов CI: `-wordsScreen import|folder|deck|swipe|text` (вместе с `-startTab 2`).
    private func openDemoScreen() {
        guard !demoHandled, let screen = UserDefaults.standard.string(forKey: "wordsScreen") else { return }
        demoHandled = true
        switch screen {
        case "import": importing = true
        case "bkrs": lookUp()
        case "folder": path = folders.first.map { [.folder($0.id)] } ?? []
        case "texts", "text": path = [.texts]
        case "deck", "swipe", "learn", "test", "match": path = DeckSummary.make(cards).first.map { [.deck($0.name)] } ?? []
        default: break
        }
    }
}

/// Словарь для языка: для китайского — 大БКРС, для остальных — системный перевод и, для английского, толковый словарь.
struct DictionarySheet: View {
    let language: StudyLanguage
    var query = ""

    var body: some View {
        if language == .chinese {
            BKRSSearchView(initialQuery: query)
        } else {
            TranslationSearchView(language: language, initialQuery: query)
        }
    }
}

struct WordRow: View {
    let card: WordCard

    var body: some View {
        HStack(spacing: 14) {
            Text(card.hanzi.isEmpty ? "—" : card.hanzi)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(minWidth: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.pinyin).font(.subheadline).foregroundStyle(Brand.accent)
                Text(card.translation).font(.subheadline).foregroundStyle(Color.primary).lineLimit(2)
            }
            Spacer(minLength: 0)
            // Ступени запоминания.
            HStack(spacing: 3) {
                ForEach(1..<WordCard.intervals.count, id: \.self) { step in
                    Capsule().fill(step <= card.box ? Brand.sage : Color.cardStroke).frame(width: 4, height: 14)
                }
            }
            .accessibilityLabel("Ступень \(card.box) из \(WordCard.intervals.count - 1)")
        }
        .padding(.vertical, 4)
    }
}
