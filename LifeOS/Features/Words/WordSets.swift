import SwiftUI
import SwiftData

/// Сводка по набору (колоде) для списков.
struct DeckSummary: Identifiable, Hashable {
    let name: String
    let total: Int
    let learned: Int
    let learning: Int
    var id: String { name }
    var newCount: Int { total - learned - learning }
    var title: String { name.isEmpty ? "Без набора" : name }

    static func make(_ cards: [WordCard]) -> [DeckSummary] {
        let groups = Dictionary(grouping: cards.filter { !$0.isBlank }, by: \.deck)
        return groups.map { name, list in
            DeckSummary(name: name, total: list.count,
                        learned: list.filter(\.isLearned).count,
                        learning: list.filter { $0.box > 0 && !$0.isLearned }.count)
        }
        .sorted { lhs, rhs in
            if lhs.name.isEmpty != rhs.name.isEmpty { return !lhs.name.isEmpty }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

extension DeckSummary {
    /// Имена всех наборов, в которых есть слова.
    static func names(_ cards: [WordCard]) -> [String] { make(cards).map(\.name).filter { !$0.isEmpty } }
}

/// До 20 карточек: сначала те, что пора повторить, затем остальные невыученные.
func trainingSession(_ pool: [WordCard]) -> [WordCard] {
    let usable = pool.filter { !$0.isBlank }
    let dueNow = usable.filter { $0.isDue && !$0.isLearned }.shuffled()
    let rest = usable.filter { !($0.isDue && !$0.isLearned) }.shuffled()
    return Array((dueNow + rest).prefix(20))
}

// MARK: Строки и плитки

struct DeckRow: View {
    let deck: DeckSummary
    var folderName: String?

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(deck.title).font(.headline).foregroundStyle(Color.primary).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(deck.total) сл.")
                    Text("·")
                    Text("выучено \(deck.learned)")
                    if let folderName {
                        Text("·")
                        Label(folderName, systemImage: "folder")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                DeckProgressBar(deck: deck)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct DeckProgressBar: View {
    let deck: DeckSummary

    var body: some View {
        let total = CGFloat(max(deck.total, 1))
        GeometryReader { geo in
            HStack(spacing: 2) {
                if deck.learned > 0 { Capsule().fill(Brand.sage).frame(width: geo.size.width * CGFloat(deck.learned) / total) }
                if deck.learning > 0 { Capsule().fill(Brand.accent).frame(width: geo.size.width * CGFloat(deck.learning) / total) }
                Capsule().fill(Color.cardStroke)
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Выучено \(deck.learned) из \(deck.total)")
    }
}

struct FolderTile: View {
    let folder: WordFolder
    let wordCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(symbol: folder.symbol, color: Palette.color(folder.colorKey), size: 38)
            Text(folder.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text("\(folder.decks.count) наб. · \(wordCount) сл." + (folder.textIDs.isEmpty ? "" : " · \(folder.textIDs.count) т.")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 122, height: 112, alignment: .topLeading)
        .card(padding: 14, radius: 20)
    }
}

struct NewFolderTile: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.badge.plus").font(.title2)
            Text("Папка").font(.subheadline.weight(.medium))
        }
        .foregroundStyle(Brand.accent)
        .frame(width: 96, height: 140)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Brand.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }
}

// MARK: Набор

struct DeckDetailView: View {
    let deckName: String
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WordCard.createdAt) private var allCards: [WordCard]
    @State private var name: String
    @State private var editing: WordCard?
    @State private var importing = false
    @State private var swipe: SwipeSession?
    @State private var training: TrainingMode?
    @State private var activity: DeckActivity?
    @State private var renaming = false
    @State private var newName = ""
    @State private var mergeTarget: String?
    @State private var confirmDelete = false
    @State private var confirmRestart = false
    @State private var demoHandled = false
    private var folders: WordFolderStore { WordFolderStore.shared }

    init(deckName: String) {
        self.deckName = deckName
        _name = State(initialValue: deckName)
    }

    private var cards: [WordCard] { allCards.filter { $0.deck == name && !$0.isBlank } }
    private var summary: DeckSummary { DeckSummary.make(cards).first ?? DeckSummary(name: name, total: 0, learned: 0, learning: 0) }
    private var title: String { name.isEmpty ? "Без набора" : name }
    private var language: StudyLanguage { folders.language(deck: name, sample: cards.first?.hanzi ?? "") }

    var body: some View {
        List {
            Section { header }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            Section { actions }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            Section {
                ForEach(cards) { card in
                    Button { editing = card } label: { WordRow(card: card) }
                        .cardRow()
                        .swipeActions {
                            Button("Удалить", role: .destructive) {
                                context.delete(card)
                                context.saveOrReport()
                            }
                        }
                }
            } header: {
                Text("Слова · \(cards.count)")
            }
        }
        .screenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu }
        .sheet(item: $editing) { card in
            NavigationStack { CardEditorView(card: card, decks: DeckSummary.names(allCards), newCardLanguage: language) }
        }
        .sheet(isPresented: $importing) { WordsImportView(targetDeck: name) }
        .fullScreenCover(item: $swipe) { session in
            SwipeCardsView(title: title, cards: session.cards)
        }
        .fullScreenCover(item: $training) { mode in
            TrainingView(mode: mode, cards: trainingSession(cards))
        }
        .fullScreenCover(item: $activity) { activity in
            switch activity {
            case .learn: LearnView(title: title, cards: cards)
            case .test: WordTestView(title: title, cards: cards)
            case .match: MatchGameView(title: title, cards: cards)
            }
        }
        .alert("Название набора", isPresented: $renaming) {
            TextField("Название", text: $newName)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить", action: requestRename)
        }
        .confirmationDialog("Набор «\(mergeTarget ?? "")» уже есть. Объединить с ним?", isPresented: Binding(
            get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } }), titleVisibility: .visible) {
            Button("Объединить") { if let mergeTarget { rename(to: mergeTarget) } }
        } message: {
            Text("Слова обоих наборов окажутся вместе, разделить их обратно автоматически нельзя.")
        }
        .confirmationDialog("Удалить набор «\(title)» и все его слова (\(cards.count))?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                for card in cards { context.delete(card) }
                folders.move(deck: name, to: nil)
                context.saveOrReport()
                dismiss()
            }
        }
        .confirmationDialog("Сбросить выученное во всём наборе (\(cards.count))?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Начать заново", role: .destructive) {
                for card in cards {
                    card.box = 0
                    card.dueAt = Date()
                }
                context.saveOrReport()
            }
        }
        .onAppear {
            guard !demoHandled else { return }
            demoHandled = true
            switch UserDefaults.standard.string(forKey: "wordsScreen") {
            case "swipe": swipe = SwipeSession(cards: cards)
            case "learn": activity = .learn
            case "test": activity = .test
            case "match": activity = .match
            default: break
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.bold))
                if let folder = folders.folder(of: name) {
                    Label(folder.name, systemImage: "folder").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 0) {
                stat(summary.learned, "Выучено", Brand.sage)
                stat(summary.learning, "Учу", Brand.accent)
                stat(summary.newCount, "Новые", .secondary)
            }
            DeckProgressBar(deck: summary)
        }
        .card(padding: 18)
        .padding(.vertical, 4)
    }

    private func stat(_ value: Int, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                swipe = SwipeSession(cards: cards)
            } label: {
                Label("Карточки", systemImage: "rectangle.on.rectangle.angled")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundStyle(Brand.cream)
                    .background(Brand.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.borderless)
            .disabled(cards.isEmpty)

            HStack(spacing: 10) {
                small("Заучивание", "brain.head.profile") { activity = .learn }
                small("Тест", "checklist") { activity = .test }
                small("Подбор", "square.grid.3x2") { activity = .match }
            }
            HStack(spacing: 10) {
                small("Выбор", "square.grid.2x2") { training = .choice }
                small(TrainingMode.typing.title(language), "keyboard") { training = .typing }
                small("Списком", "text.badge.plus") { importing = true }
                small("Слово", "plus") { addWord() }
            }
        }
        .padding(.vertical, 4)
    }

    private func small(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .foregroundStyle(Brand.accent)
            .card(padding: 0, radius: 16)
        }
        .buttonStyle(.borderless)
    }

    private var menu: some View {
        Menu {
            Button("Переименовать", systemImage: "pencil") {
                newName = name
                renaming = true
            }
            Menu {
                Button("Без папки") { folders.move(deck: name, to: nil) }
                ForEach(folders.folders) { folder in
                    Button(folder.name, systemImage: folders.folder(of: name)?.id == folder.id ? "checkmark" : folder.symbol) {
                        folders.move(deck: name, to: folder.id)
                    }
                }
            } label: {
                Label("Папка", systemImage: "folder")
            }
            ShareLink(item: cards.map { "\($0.hanzi)\t\($0.pinyin)\t\($0.translation)" }.joined(separator: "\n")) {
                Label("Поделиться как текст", systemImage: "square.and.arrow.up")
            }
            Button("Начать учить заново", systemImage: "arrow.counterclockwise") { confirmRestart = true }
            Button("Удалить набор", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Действия с набором")
    }

    private func addWord() {
        editing = WordCard(deck: name)
    }

    private func requestRename() {
        let value = newName.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value != name else { return }
        if allCards.contains(where: { $0.deck == value }) { mergeTarget = value } else { rename(to: value) }
    }

    private func rename(to value: String) {
        for card in cards { card.deck = value }
        folders.rename(deck: name, to: value)
        MatchRecord.move(from: name, to: value)
        context.saveOrReport()
        name = value
    }
}

enum DeckActivity: String, Identifiable {
    case learn, test, match
    var id: String { rawValue }
}

/// Обёртка, чтобы показать полноэкранную тренировку по списку карточек.
struct SwipeSession: Identifiable {
    let id = UUID()
    let cards: [WordCard]
}

// MARK: Папка

struct WordFolderDetailView: View {
    let folderID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var cards: [WordCard]
    @State private var newCard: WordCard?
    @State private var editingCard: WordCard?
    @State private var moving: SwipeSession?
    @State private var editing = false
    @State private var importing = false
    @State private var confirmDelete = false
    @State private var openDeck: String?
    private var store: WordFolderStore { WordFolderStore.shared }

    /// Слова всех наборов папки, новые сверху.
    private var folderCards: [WordCard] {
        guard let folder = store.folder(id: folderID) else { return [] }
        return cards.filter { !$0.isBlank && folder.decks.contains($0.deck) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var language: StudyLanguage {
        store.folder(id: folderID).map { store.language(of: $0, cards: cards) } ?? .chinese
    }

    private var allDeckNames: [String] { DeckSummary.names(cards) }

    var body: some View {
        let folder = store.folder(id: folderID)
        let decks = DeckSummary.make(cards).filter { folder?.decks.contains($0.name) == true }
        List {
            Section {
                HStack(spacing: 14) {
                    IconBadge(symbol: folder?.symbol ?? "folder", color: Palette.color(folder?.colorKey ?? "red"), size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder?.name ?? "").font(.title2.weight(.bold))
                        Text(Plural.ru(decks.count, "набор", "набора", "наборов") + " · "
                             + Plural.ru(decks.reduce(0) { $0 + $1.total }, "слово", "слова", "слов"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)

            Section {
                HStack(spacing: 10) {
                    Button(action: addWord) {
                        Label("Слово", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(.white)
                            .background(Brand.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.borderless)
                    Button { importing = true } label: {
                        Label("Списком", systemImage: "text.badge.plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(Brand.cream)
                            .background(Brand.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.borderless)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text(decks.isEmpty
                     ? "Слово попадёт в новый набор «\(folder?.name ?? "")» в этой папке. Строки «# Тема» в списке создадут отдельные наборы."
                     : "Строки «# Тема» в списке создадут отдельные наборы в этой папке.")
            }

            Section {
                if decks.isEmpty {
                    Text("В папке пока нет модулей.").foregroundStyle(.secondary)
                }
                ForEach(decks) { deck in
                    Button { openDeck = deck.name } label: { DeckRow(deck: deck) }
                        .buttonStyle(.plain)
                        .cardRow()
                        .swipeActions {
                            Button("Убрать", systemImage: "folder.badge.minus") { store.move(deck: deck.name, to: nil) }
                                .tint(Brand.accent)
                        }
                }
            } header: {
                Text("Наборы")
            }

            Section {
                NavigationLink {
                    TextsView(language: language, folderID: folderID)
                } label: {
                    HStack {
                        Label("Тексты", systemImage: "doc.text")
                        Spacer()
                        Text("\(folder?.textIDs.count ?? 0)").foregroundStyle(.secondary)
                    }
                }
                .cardRow()
            }

            wordsSection
        }
        .screenBackground()
        .modifier(FolderWordSheets(editingCard: $editingCard, moving: $moving, decks: allDeckNames))
        .navigationTitle(folder?.name ?? "Папка")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Изменить папку", systemImage: "pencil") { editing = true }
                Button("Удалить папку", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Действия с папкой")
        }
        .navigationDestination(item: $openDeck) { DeckDetailView(deckName: $0) }
        .sheet(item: $newCard) { card in
            NavigationStack {
                CardEditorView(card: card, decks: DeckSummary.names(cards), initialFolder: folderID, newCardLanguage: language)
            }
        }
        .sheet(isPresented: $editing) { WordFolderEditor(folder: folder, language: language) }
        .sheet(isPresented: $importing) { WordsImportView(folderID: folderID) }
        .confirmationDialog("Удалить папку?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить папку", role: .destructive) {
                store.delete(folderID)
                dismiss()
            }
        } message: {
            Text(language.isDetectable
                 ? "Наборы и слова останутся в разделе «Слова»."
                 : "Наборы и слова останутся, но окажутся в разделе «Английский»: язык слов с латиницей приложение узнаёт по папке.")
        }
    }
}

extension WordFolderDetailView {
    /// Все слова папки: нажатие открывает карточку, свайп — перенос или удаление.
    @ViewBuilder fileprivate var wordsSection: some View {
        let list = folderCards
        Section {
            if list.isEmpty {
                Text("Слов пока нет — добавьте слово или список.").foregroundStyle(.secondary)
            }
            ForEach(list) { card in
                Button { editingCard = card } label: { FolderWordRow(card: card) }
                    .buttonStyle(.plain)
                    .cardRow()
                    .swipeActions {
                        Button("Удалить", role: .destructive) {
                            context.delete(card)
                            context.saveOrReport()
                        }
                        Button("Перенести", systemImage: "folder") { moving = SwipeSession(cards: [card]) }
                            .tint(Brand.accent)
                    }
            }
        } header: {
            Text("Слова · \(list.count)")
        }
    }

    fileprivate func addWord() {
        newCard = WordCard()
    }
}

/// Слово в списке папки: как в общем списке, плюс набор, в котором оно лежит.
private struct FolderWordRow: View {
    let card: WordCard

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WordRow(card: card)
            if !card.deck.isEmpty {
                Label(card.deck, systemImage: "rectangle.stack")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 2)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Листы экрана папки для слов: карточка слова и перенос.
private struct FolderWordSheets: ViewModifier {
    @Binding var editingCard: WordCard?
    @Binding var moving: SwipeSession?
    let decks: [String]

    func body(content: Content) -> some View {
        content
            .sheet(item: $editingCard) { card in
                NavigationStack { CardEditorView(card: card, decks: decks) }
            }
            .sheet(item: $moving) { session in
                MoveWordsSheet(cards: session.cards, decks: decks)
            }
    }
}

struct WordFolderEditor: View {
    let folder: WordFolder?
    /// Язык новой папки: раздел, из которого её создают.
    var language: StudyLanguage?
    var onCreate: ((WordFolder) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorKey = "red"
    @State private var symbol = "folder"
    @State private var chosenLanguage = StudyLanguage.chinese

    private static let symbols = ["folder", "character.book.closed", "graduationcap", "book", "globe", "airplane",
                                  "fork.knife", "house", "briefcase", "heart", "brain.head.profile", "star"]

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Название, например «HSK 1»", text: $name) }
                Section {
                    Picker("Язык", selection: $chosenLanguage) {
                        ForEach(StudyLanguage.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("От языка зависят озвучка, словарь и раздел, в котором видна папка.")
                }
                Section("Цвет") { ColorPickerRow(selection: $colorKey) }
                Section("Значок") { SymbolPickerRow(selection: $symbol, symbols: Self.symbols, color: Palette.color(colorKey)) }
            }
            .screenBackground()
            .navigationTitle(folder == nil ? "Новая папка" : "Папка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово", action: save)
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard let folder else {
                    chosenLanguage = language ?? .chinese
                    return
                }
                chosenLanguage = language ?? folder.language ?? .chinese
                name = folder.name
                colorKey = folder.colorKey
                symbol = folder.symbol
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        var value = folder ?? WordFolder(name: "")
        value.name = name.trimmingCharacters(in: .whitespaces)
        value.colorKey = colorKey
        value.symbol = symbol
        value.language = chosenLanguage
        WordFolderStore.shared.upsert(value)
        dismiss()
        if folder == nil { onCreate?(value) }
    }
}
