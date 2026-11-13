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
    @State private var translation = ""
    @State private var deck = ""
    @State private var newDeck = ""
    @State private var addedWord: String?
    @State private var started = false
    @FocusState private var searchFocused: Bool

    enum Phase {
        case idle
        case loading
        case found(BKRSService.Entry, related: [String])
        case notFound(related: [String])
        case failed(String)
    }

    private static let newDeckTag = "\u{1}new"
    private var decks: [String] { DeckSummary.make(cards).map(\.name).filter { !$0.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField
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
            .onAppear {
                guard !started else { return }
                started = true
                deck = decks.contains(lastDeck) ? lastDeck : ""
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

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Иероглифы, пиньинь или русское слово", text: $query)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { search(query) }
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Очистить")
            }
        }
        .card(padding: 14, radius: 16)
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .idle:
            EmptyStateView(symbol: "character.book.closed", title: "Онлайн-словарь 大БКРС",
                           message: "Слово ищется на bkrs.info, статья показывается как на сайте. Найденное слово можно сразу добавить в набор. Нужен интернет.")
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
                    Link("Открыть запрос на bkrs.info", destination: url).font(.subheadline)
                }
            }
            .card()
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
            addCard(entry)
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
                Picker("Набор", selection: $deck) {
                    Text("Без набора").tag("")
                    ForEach(decks, id: \.self) { Text($0).tag($0) }
                    Text("Новый набор…").tag(Self.newDeckTag)
                }
                if deck == Self.newDeckTag {
                    TextField("Название набора", text: $newDeck)
                        .padding(12)
                        .background(Color.screen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Button(existing == nil ? "Добавить в слова" : "Обновить слово") { add(entry, existing: existing) }
                    .buttonStyle(GradientButtonStyle())
                    .disabled(translation.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .card()
    }

    private var chosenDeck: String {
        deck == Self.newDeckTag ? newDeck.trimmingCharacters(in: .whitespaces) : deck
    }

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
        Task {
            do {
                switch try await BKRSService.search(trimmed) {
                case .found(let entry, let related):
                    translation = BKRSService.shortMeaning(entry.meaningText)
                    phase = .found(entry, related: related)
                case .notFound(let related):
                    phase = .notFound(related: related)
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func add(_ entry: BKRSService.Entry, existing: WordCard?) {
        let card = existing ?? WordCard(hanzi: entry.headword)
        card.pinyin = entry.pinyin
        card.translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if card.note.isEmpty { card.note = entry.meaningText }
        if existing == nil || !chosenDeck.isEmpty { card.deck = chosenDeck }
        if existing == nil { context.insert(card) }
        lastDeck = chosenDeck
        try? context.save()
        addedWord = entry.headword
        Haptics.success()
    }
}

extension BKRSService {
    /// Короткий перевод для карточки: первые значения статьи без нумерации и помет, до ~60 символов.
    static func shortMeaning(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var parts: [String] = []
        for line in lines {
            var value = line.replacingOccurrences(of: #"^(\d+[).]|[IVX]+\.?|[а-я]\))\s*"#, with: "", options: .regularExpression)
            value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            // Пропускаем строки-примеры с иероглифами: на карточке нужен сам перевод.
            if value.isEmpty || Chinese.containsHanzi(value) { continue }
            parts.append(value)
            if parts.joined(separator: "; ").count >= 40 { break }
        }
        let joined = parts.joined(separator: "; ")
        return joined.count > 80 ? String(joined.prefix(80)) + "…" : joined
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
