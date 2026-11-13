import SwiftUI
import SwiftData

/// Доступ к хранилищу слов из мест, где основное окружение — база книг (например, из читалки).
@MainActor
enum AppStores {
    static var words: ModelContainer?
    /// Хранилище игры Evolution и билетов за чтение.
    static var evolution: ModelContainer?
}

struct WordsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WordCard.createdAt, order: .reverse) private var cards: [WordCard]
    @State private var search = ""
    @State private var deck: String?
    @State private var editing: WordCard?
    @State private var training: TrainingMode?
    @State private var importing = false
    @State private var searchingBKRS = false
    @State private var newFolder = false
    @State private var route: WordsRoute?
    @State private var demoHandled = false
    @State private var bkrsQuery = ""
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var moving = false
    @State private var confirmDelete = false
    private var folderStore: WordFolderStore { WordFolderStore.shared }
    private var deckSummaries: [DeckSummary] { DeckSummary.make(cards) }

    private var decks: [String] { Array(Set(cards.map(\.deck).filter { !$0.isEmpty })).sorted() }
    private var due: [WordCard] { cards.filter { $0.isDue && !$0.isLearned && !$0.isBlank } }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [WordCard] {
        cards.filter { card in
            if let deck, card.deck != deck { return false }
            return true
        }
    }
    /// Поиск по своим словам: иероглифы, перевод или пиньинь (без тонов и пробелов: «nihao» найдёт «nǐ hǎo»).
    private var searchResults: [WordCard] {
        let text = query
        guard !text.isEmpty else { return [] }
        let plain = Chinese.plain(text)
        return cards.filter { card in
            !card.isBlank && (card.hanzi.contains(text)
                || card.translation.localizedCaseInsensitiveContains(text)
                || (!plain.isEmpty && Chinese.plain(card.pinyin).contains(plain))
                || (!card.deck.isEmpty && card.deck.localizedCaseInsensitiveContains(text)))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if cards.isEmpty {
                    EmptyStateView(symbol: "character.book.closed", title: "Словарь пуст",
                                   message: "Вставьте список слов текстом — каждая строка станет карточкой, пиньинь подставится сам. Слова можно разложить по наборам и папкам.",
                                   actionTitle: "Добавить слова списком") { importing = true }
                } else {
                    list
                }
            }
            .background { AppBackground() }
            .navigationTitle("Слова")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        TextsView()
                    } label: {
                        Label("Тексты", systemImage: "doc.text")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { openBKRS() } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("Найти слово в БКРС")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Найти в словаре БКРС", systemImage: "magnifyingglass") { openBKRS() }
                        Button("Добавить списком", systemImage: "text.badge.plus") { importing = true }
                        Button("Одно слово", systemImage: "plus") { add() }
                        Button("Новая папка", systemImage: "folder.badge.plus") { newFolder = true }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Добавить")
                }
            }
            .sheet(item: $editing) { card in
                NavigationStack { CardEditorView(card: card, decks: decks) }
            }
            .fullScreenCover(item: $training) { mode in
                TrainingView(mode: mode, cards: sessionCards())
            }
            .sheet(isPresented: $importing) { WordsImportView() }
            .sheet(isPresented: $searchingBKRS) { BKRSSearchView(initialQuery: bkrsQuery) }
            .sheet(isPresented: $newFolder) { WordFolderEditor(folder: nil) { route = .folder($0.id) } }
            .navigationDestination(item: $route) { route in
                switch route {
                case .deck(let name): DeckDetailView(deckName: name)
                case .folder(let id): WordFolderDetailView(folderID: id)
                }
            }
            .onAppear(perform: openDemoScreen)
        }
    }

    /// Экран для скриншотов CI: `-wordsScreen import|folder|deck|swipe` (вместе с `-startTab 2`).
    private func openDemoScreen() {
        guard !demoHandled, let screen = UserDefaults.standard.string(forKey: "wordsScreen") else { return }
        demoHandled = true
        switch screen {
        case "import": importing = true
        case "bkrs": searchingBKRS = true
        case "folder": route = folderStore.folders.first.map { .folder($0.id) }
        case "deck", "swipe", "learn", "test", "match": route = deckSummaries.first.map { .deck($0.name) }
        default: break
        }
    }

    private var foldersSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(folderStore.folders) { folder in
                        Button { route = .folder(folder.id) } label: {
                            FolderTile(folder: folder, wordCount: cards.filter { folder.decks.contains($0.deck) && !$0.isBlank }.count)
                        }
                        .buttonStyle(.plain)
                    }
                    Button { newFolder = true } label: { NewFolderTile() }
                        .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("Папки")
        }
    }

    private var decksSection: some View {
        Section {
            ForEach(deckSummaries) { deck in
                Button { route = .deck(deck.name) } label: {
                    DeckRow(deck: deck, folderName: folderStore.folder(of: deck.name)?.name)
                }
                .buttonStyle(.plain)
                .cardRow()
            }
            Button { importing = true } label: {
                Label("Добавить слова списком", systemImage: "text.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .cardRow()
        } header: {
            Text("Наборы · \(deckSummaries.count)")
        }
    }

    private var list: some View {
        List {
            if query.isEmpty { overview } else { searchSections }
        }
        .screenBackground()
        .searchable(text: $search, prompt: "Мои слова: иероглифы, пиньинь, перевод")
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .sheet(isPresented: $moving, onDismiss: { if !selecting { selection = [] } }) {
            MoveWordsSheet(cards: selectedCards, decks: decks) {
                selection = []
                selecting = false
            }
        }
        .confirmationDialog("Удалить выбранные слова (\(selection.count))?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                for card in selectedCards { context.delete(card) }
                try? context.save()
                selection = []
                selecting = false
            }
        }
    }

    @ViewBuilder private var overview: some View {
        Section {
            Button { openBKRS() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Brand.accent)
                    Text("Найти слово в словаре 大БКРС").foregroundStyle(.secondary)
                    Spacer()
                    Text("bkrs.info").font(.caption).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .cardRow()

        trainingSection
        foldersSection
        decksSection

        if !decks.isEmpty {
            Section {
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
        }

        Section {
            ForEach(filtered) { card in wordRow(card) }
        } header: {
            wordsHeader("Все слова · \(filtered.count)", visible: filtered)
        }
    }

    private var trainingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 0) {
                    stat("\(due.count)", "к повторению")
                    stat("\(cards.filter(\.isLearned).count)", "выучено")
                    stat("\(cards.count)", "всего")
                }
                HStack(spacing: 10) {
                    ForEach(TrainingMode.allCases) { mode in
                        Button { training = mode } label: {
                            VStack(spacing: 6) {
                                Image(systemName: mode.symbol).font(.title3)
                                Text(mode.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white)
                            .background(Brand.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Тренировка: \(mode.title)")
                    }
                }
                Text(due.isEmpty ? "На сегодня всё повторено. Можно потренироваться на любых словах." : "Тренировка начнётся со слов, которые пора повторить.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        .cardRow()
    }

    @ViewBuilder private var searchSections: some View {
        let results = searchResults
        Section {
            if results.isEmpty {
                Text("Среди ваших слов «\(query)» нет.").foregroundStyle(.secondary).cardRow()
            }
            ForEach(results) { card in wordRow(card) }
        } header: {
            wordsHeader("Мои слова · \(results.count)", visible: results)
        }
        Section {
            Button { openBKRS(query) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "character.book.closed").foregroundStyle(Brand.accent)
                    Text("Найти «\(query)» в словаре 大БКРС").foregroundStyle(Color.primary).lineLimit(2)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .cardRow()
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
                Button("Удалить", role: .destructive) { context.delete(card) }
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

    private var selectedCards: [WordCard] { cards.filter { selection.contains($0.uid) } }

    private var selectionBar: some View {
        let visible = query.isEmpty ? filtered : searchResults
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

    private func openBKRS(_ text: String = "") {
        bkrsQuery = text
        searchingBKRS = true
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func add() {
        let card = WordCard(deck: deck ?? "")
        context.insert(card)
        editing = card
    }

    /// До 20 карточек: сначала те, что пора повторить, затем остальные невыученные.
    private func sessionCards() -> [WordCard] {
        let pool = cards.filter { !$0.isBlank && (deck == nil || $0.deck == deck) }
        let dueNow = pool.filter { $0.isDue && !$0.isLearned }.shuffled()
        let rest = pool.filter { !($0.isDue && !$0.isLearned) }.shuffled()
        return Array((dueNow + rest).prefix(20))
    }
}

enum WordsRoute: Hashable {
    case deck(String)
    case folder(UUID)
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

struct CardEditorView: View {
    @Bindable var card: WordCard
    var decks: [String] = []
    /// Для нового слова из папки: слово сразу попадёт в эту папку.
    var initialFolder: UUID?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var destination = WordDestination()
    @State private var destinationReady = false

    var body: some View {
        Form {
            Section("Слово") {
                HStack {
                    TextField("汉字", text: $card.hanzi).font(.system(size: 30, weight: .medium))
                    Button { Speaker.shared.speak(card.hanzi) } label: { Image(systemName: "speaker.wave.2") }
                        .buttonStyle(.borderless)
                        .disabled(card.hanzi.isEmpty)
                        .accessibilityLabel("Произнести")
                }
                TextField("Пиньинь: nǐ hǎo или ni3 hao3", text: $card.pinyin)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Button("Цифры → тоны") { card.pinyin = Chinese.toneMarks(card.pinyin) }
                        .disabled(!card.pinyin.contains(where: \.isNumber))
                    Spacer()
                    Button("Подставить по иероглифам") { card.pinyin = Chinese.pinyin(for: card.hanzi) }
                        .disabled(!Chinese.containsHanzi(card.hanzi))
                }
                .font(.footnote)
                .buttonStyle(.borderless)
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
            if let initialFolder, card.deck.isEmpty {
                destination = .inFolder(initialFolder, existing: decks)
            } else {
                destination = .of(deck: card.deck)
            }
        }
        .onDisappear {
            if !card.isDeleted, card.isBlank {
                context.delete(card)
            } else if !card.isDeleted, destination.isValid {
                destination.apply(to: [card])
            }
            try? context.save()
        }
    }
}

/// Быстрое добавление слова из читалки или текста.
struct QuickWordSheet: View {
    let hanzi: String
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [WordCard]
    @State private var pinyin = ""
    @State private var translation = ""
    @State private var destination = WordDestination()
    @State private var lookup: Lookup = .idle
    @State private var fullMeaning = ""

    enum Lookup: Equatable { case idle, loading, failed(String) }

    /// Последний выбранный набор: слова из одной книги удобно складывать в одно место.
    @AppStorage("quickWordDeck") private var lastDeck = ""

    private var existing: WordCard? { cards.first { $0.hanzi == hanzi } }
    private var decks: [String] { DeckSummary.make(cards).map(\.name).filter { !$0.isEmpty } }
    private var isChinese: Bool { Chinese.containsHanzi(hanzi) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(hanzi).font(.system(size: 34, weight: .medium))
                        Spacer()
                        Button { Speaker.shared.speak(hanzi) } label: { Image(systemName: "speaker.wave.2") }
                            .accessibilityLabel("Произнести")
                    }
                    TextField(isChinese ? "Пиньинь" : "Транскрипция (необязательно)", text: $pinyin)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Перевод", text: $translation, axis: .vertical)
                    Button {
                        fillFromBKRS()
                    } label: {
                        HStack {
                            Label(lookup == .loading ? "Ищу на bkrs.info…" : "Перевод из словаря БКРС", systemImage: "magnifyingglass")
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
            .navigationTitle("В слова")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        let card = existing ?? WordCard(hanzi: hanzi)
                        card.pinyin = isChinese ? Chinese.toneMarks(pinyin) : pinyin
                        card.translation = translation
                        if card.note.isEmpty, !fullMeaning.isEmpty { card.note = fullMeaning }
                        if existing == nil { context.insert(card) }
                        if existing == nil || !destination.resolvedDeck.isEmpty { destination.apply(to: [card]) }
                        lastDeck = destination.resolvedDeck
                        try? context.save()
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

    private func fillFromBKRS() {
        lookup = .loading
        Task {
            do {
                switch try await BKRSService.search(hanzi) {
                case .found(let entry, _):
                    if !entry.pinyin.isEmpty { pinyin = entry.pinyin }
                    translation = BKRSService.shortMeaning(entry.meaningText)
                    fullMeaning = entry.meaningText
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
