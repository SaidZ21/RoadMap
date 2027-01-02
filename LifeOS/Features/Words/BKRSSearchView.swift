import SwiftUI
import SwiftData

/// Поиск слова в онлайн-словаре 大БКРС и добавление его в свои слова (в выбранный набор).
struct BKRSSearchView: View {
    var initialQuery = ""
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [WordCard]
    @AppStorage("quickWordDeck") private var lastDeck = ""

    @State private var query = ""
    @State private var phase: Phase = .idle
    /// Новый запрос отменяет прежний: иначе запоздавший ответ показал бы чужую статью.
    @State private var searching: Task<Void, Never>?
    @State private var translation = ""
    @State private var destination = WordDestination()
    @State private var addedWord: String?
    @State private var example = ""
    @State private var history = SearchHistory.items
    @State private var started = false
    /// Сайт словаря открыт в окне: там можно пройти проверку, после закрытия поиск повторяется.
    @State private var site: BookSite?
    @FocusState private var searchFocused: Bool

    enum Phase {
        case idle
        case loading
        case found(BKRSService.Entry, related: [String])
        case matches(BKRSService.MatchKind, [BKRSService.Match], related: [String], phrase: BKRSService.Entry?)
        case notFound(related: [String])
        case failed(String)
    }

    private var decks: [String] { DeckSummary.names(cards) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DictionaryField(placeholder: "Иероглифы, пиньинь или русское слово", text: $query, focused: $searchFocused) { search(query) }
                    content
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { AppBackground() }
            .navigationTitle("Словарь 大БКРС")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .sheet(item: $site, onDismiss: { search(query) }) { BookSiteView(site: $0) }
            .onAppear {
                guard !started else { return }
                started = true
                destination = .of(deck: decks.contains(lastDeck) ? lastDeck : "")
                let preset = initialQuery.isEmpty ? (UserDefaults.standard.string(forKey: "bkrsQuery") ?? "") : initialQuery
                if preset.isEmpty {
                    searchFocused = true
                } else {
                    query = preset
                    search(preset)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .idle:
            if history.isEmpty {
                EmptyStateView(symbol: "character.book.closed", title: "Словарь 大БКРС",
                               message: "Ищет на bkrs.info по иероглифам, пиньиню и по-русски. Открытые статьи сохраняются и видны без интернета.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Недавние").font(.headline)
                        Spacer()
                        Button("Очистить") {
                            SearchHistory.clear()
                            history = []
                        }
                        .font(.subheadline)
                    }
                    relatedChips(history)
                }
                .card()
            }
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Ищу на bkrs.info…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label("Не получилось", systemImage: "exclamationmark.triangle").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                Button("Повторить") { search(query) }.buttonStyle(.bordered)
                if let url = BKRSService.pageURL(for: query) {
                    Button("Открыть bkrs.info") {
                        site = BookSite(title: "bkrs.info", about: "", symbol: "globe", address: url.absoluteString)
                    }
                    .font(.subheadline)
                }
            }
            .card()
        case .matches(let kind, let items, let related, let phrase):
            matchesContent(kind, items, related: related, phrase: phrase)
        case .notFound(let related):
            VStack(alignment: .leading, spacing: 12) {
                Text("Такого слова в словаре нет").font(.headline)
                if !related.isEmpty {
                    Text("Возможно, вы искали:").font(.subheadline).foregroundStyle(.secondary)
                    relatedChips(related)
                }
            }
            .card()
        case .found(let entry, let related):
            entryCard(entry)
            if entry.isChinese {
                addCard(entry)
            } else if !entry.chinese.isEmpty {
                matchesCard(title: "По-китайски", subtitle: "Нажмите на слово, чтобы открыть его статью и добавить в карточки.",
                            items: entry.chinese)
            }
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Похожие слова").font(.headline)
                    relatedChips(related)
                }
                .card()
            }
        }
    }

    private func entryCard(_ entry: BKRSService.Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.headword).font(.system(size: 40, weight: .medium)).textSelection(.enabled)
                Spacer()
                if Chinese.containsHanzi(entry.headword) {
                    Button { Speaker.shared.speak(entry.headword) } label: { Image(systemName: "speaker.wave.2.fill") }
                        .foregroundStyle(Brand.accent)
                        .accessibilityLabel("Произнести")
                }
            }
            if !entry.pinyin.isEmpty {
                Text(entry.pinyin).font(.title3).foregroundStyle(Brand.accent).textSelection(.enabled)
            }
            Divider()
            HTMLText(html: entry.meaningHTML, fallback: entry.meaningText)
                .textSelection(.enabled)
            Link(destination: entry.sourceURL) {
                Label("Открыть на bkrs.info", systemImage: "safari").font(.subheadline)
            }
        }
        .card()
    }

    @ViewBuilder
    private func addCard(_ entry: BKRSService.Entry) -> some View {
        let existing = cards.first { $0.hanzi == entry.headword }
        VStack(alignment: .leading, spacing: 12) {
            if let existing, addedWord != entry.headword {
                Label("Уже в словах" + (existing.deck.isEmpty ? "" : " · набор «\(existing.deck)»"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.sage)
            }
            if addedWord == entry.headword {
                Label("Добавлено" + (chosenDeck.isEmpty ? "" : " в «\(chosenDeck)»"), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Brand.sage)
            } else {
                Text("Перевод на карточке").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                TextField("Короткий перевод", text: $translation, axis: .vertical)
                    .lineLimit(1...3)
                    .padding(12)
                    .background(Color.screen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                picks("Значения", DictionaryText.senses(entry.meaningText), isOn: { chosenSenses.contains($0) }, toggle: toggleSense)
                picks("Пример на карточку", DictionaryText.examples(entry.meaningText), isOn: { example == $0 }) { value in
                    example = example == value ? "" : value
                }
                WordDestinationPicker(destination: $destination, decks: decks)
                Button(existing == nil ? "Добавить в слова" : "Обновить слово") { add(entry, existing: existing) }
                    .buttonStyle(GradientButtonStyle())
                    .disabled(translation.trimmingCharacters(in: .whitespaces).isEmpty || !destination.isValid)
            }
        }
        .card()
    }

    @ViewBuilder
    private func matchesContent(_ kind: BKRSService.MatchKind, _ items: [BKRSService.Match],
                                related: [String], phrase: BKRSService.Entry?) -> some View {
        switch kind {
        case .chineseForRussian:
            matchesCard(title: "«\(query)» по-китайски",
                        subtitle: "Отдельной статьи нет — вот китайские слова, в переводе которых это встречается. Нажмите на слово, чтобы открыть статью и добавить в карточки.",
                        items: items)
        case .wordByWord:
            matchesCard(title: "Пословный перевод",
                        subtitle: "Фразы целиком в словаре нет — перевод по частям. Нажмите на часть, чтобы открыть её статью.",
                        items: items)
            if let phrase { addCard(phrase) }
        }
        if !related.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Похожие слова").font(.headline)
                relatedChips(related)
            }
            .card()
        }
    }

    /// Список китайских слов: иероглифы, пиньинь, перевод; нажатие открывает статью слова.
    private func matchesCard(title: String, subtitle: String, items: [BKRSService.Match]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            ForEach(items) { item in
                Divider()
                matchRow(item)
            }
        }
        .card()
    }

    private func matchRow(_ item: BKRSService.Match) -> some View {
        Button {
            query = item.hanzi
            search(item.hanzi)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.hanzi).font(.title3.weight(.medium)).foregroundStyle(Color.primary)
                    if !item.pinyin.isEmpty {
                        Text(item.pinyin).font(.subheadline).foregroundStyle(Brand.accent)
                    }
                }
                .frame(minWidth: 64, alignment: .leading)
                if !item.meaning.isEmpty {
                    Text(item.meaning).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading).lineLimit(3)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.hanzi) \(item.pinyin) \(item.meaning)")
        .accessibilityHint("Открыть статью слова")
    }

    /// Значения, которые уже стоят в поле перевода.
    private var chosenSenses: [String] {
        translation.components(separatedBy: "; ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func toggleSense(_ sense: String) {
        var senses = chosenSenses
        if let index = senses.firstIndex(of: sense) { senses.remove(at: index) } else { senses.append(sense) }
        translation = senses.joined(separator: "; ")
    }

    /// Строки статьи, которые одним нажатием попадают на карточку.
    @ViewBuilder
    private func picks(_ title: String, _ items: [String], isOn: @escaping (String) -> Bool, toggle: @escaping (String) -> Void) -> some View {
        if !items.isEmpty {
            DisclosureGroup("\(title) · \(items.count)") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items.prefix(20), id: \.self) { item in
                        Button { toggle(item) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: isOn(item) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isOn(item) ? Brand.sage : Color.secondary)
                                Text(item).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .font(.subheadline)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
            .font(.subheadline.weight(.medium))
            .tint(Brand.accent)
        }
    }

    private var chosenDeck: String { destination.resolvedDeck }

    private func relatedChips(_ words: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(words, id: \.self) { word in
                Button {
                    query = word
                    search(word)
                } label: {
                    Chip(title: word, color: Brand.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Действия

    private func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchFocused = false
        phase = .loading
        addedWord = nil
        example = ""
        SearchHistory.add(trimmed)
        history = SearchHistory.items
        searching?.cancel()
        searching = Task {
            do {
                let result = try await BKRSService.search(trimmed)
                guard !Task.isCancelled else { return }
                switch result {
                case .found(let entry, let related):
                    translation = entry.isChinese ? DictionaryText.short(entry.meaningText) : ""
                    phase = .found(entry, related: related)
                case .matches(let kind, let items, let related, let url):
                    // Китайскую фразу без статьи тоже можно добавить: пиньинь и перевод собираются по частям.
                    var phrase: BKRSService.Entry?
                    if kind == .wordByWord, Chinese.containsHanzi(trimmed) {
                        let entry = BKRSService.phraseEntry(trimmed, from: items, sourceURL: url)
                        translation = BKRSService.phraseTranslation(items)
                        phrase = entry
                    }
                    phase = .matches(kind, items, related: related, phrase: phrase)
                case .notFound(let related):
                    phase = .notFound(related: related)
                }
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func add(_ entry: BKRSService.Entry, existing: WordCard?) {
        let card = existing ?? WordCard(hanzi: entry.headword)
        card.pinyin = entry.pinyin
        card.translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if !example.isEmpty { card.example = example }
        if card.note.isEmpty { card.note = entry.meaningText }
        let saved = destination.save(card, language: .chinese, cards: cards, in: context)
        lastDeck = chosenDeck
        guard saved else { return }
        addedWord = entry.headword
        Haptics.success()
    }
}

extension BKRSService {
    /// Статья для фразы, которой нет в словаре целиком: пиньинь и перевод частей.
    static func phraseEntry(_ phrase: String, from parts: [Match], sourceURL: URL) -> Entry {
        let pinyin = parts.map(\.pinyin).filter { !$0.isEmpty }.joined(separator: " ")
        let meaning = parts.map { "\($0.hanzi): \(DictionaryText.short($0.meaning))" }.joined(separator: "\n")
        return Entry(headword: phrase, pinyin: pinyin, meaningHTML: "", meaningText: meaning, sourceURL: sourceURL)
    }

    /// Короткий перевод фразы по частям: «кошечка + бодрый, энергичный + а?».
    static func phraseTranslation(_ parts: [Match]) -> String {
        parts.map { DictionaryText.short($0.meaning) }.filter { !$0.isEmpty }.joined(separator: " + ")
    }
}

/// HTML-фрагмент статьи словаря системными средствами; при сбое — обычный текст.
struct HTMLText: View {
    let html: String
    let fallback: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var rendered: AttributedString?

    var body: some View {
        Group {
            if let rendered { Text(rendered) } else { Text(fallback) }
        }
        .font(.body)
        .onAppear(perform: render)
        .onChange(of: html) { render() }
        .onChange(of: colorScheme) { render() }
    }

    private func render() {
        let color = colorScheme == .dark ? "#FFFFFF" : "#2D2722"
        let page = """
        <meta charset="utf-8">
        <style>
        body { font: -apple-system-body; font-size: 17px; color: \(color); }
        a { color: inherit; text-decoration: none; }
        </style>
        <body>\(html)</body>
        """
        guard let data = page.data(using: .utf8),
              let attributed = try? NSAttributedString(
                  data: data,
                  options: [.documentType: NSAttributedString.DocumentType.html,
                            .characterEncoding: String.Encoding.utf8.rawValue],
                  documentAttributes: nil) else {
            rendered = nil
            return
        }
        rendered = AttributedString(attributed)
    }
}
