import SwiftUI
import SwiftData

/// Поиск слова в онлайн-словаре 大БКРС и добавление результата в свой словарь.
struct BKRSSearchView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var saved: [VocabularyWord]

    @State private var query = ""
    @State private var phase: Phase = .idle
    @FocusState private var searchFocused: Bool

    enum Phase {
        case idle
        case loading
        case found(BKRSService.Entry, related: [String])
        case notFound(related: [String])
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField
                    content
                }
                .padding()
            }
            .background(Color.screen.ignoresSafeArea())
            .navigationTitle("Поиск в БКРС")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear { searchFocused = true }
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
        .padding(12)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .idle:
            EmptyStateView(symbol: "character.book.closed",
                           title: "Онлайн-словарь 大БКРС",
                           message: "Слово ищется на bkrs.info, результат показывается как на сайте. Нужен интернет.")
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Ищу на bkrs.info…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label("Ошибка", systemImage: "exclamationmark.triangle").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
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
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Похожие слова").font(.headline)
                    relatedChips(related)
                }
                .card()
            }
        }
    }

    // MARK: Статья

    private func entryCard(_ entry: BKRSService.Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.headword)
                .font(.system(size: 40, weight: .medium))
                .textSelection(.enabled)
            if !entry.pinyin.isEmpty {
                Text(entry.pinyin)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Divider()
            HTMLText(html: entry.meaningHTML, fallback: entry.meaningText)
                .textSelection(.enabled)

            addButton(entry)

            Link(destination: entry.sourceURL) {
                Label("Открыть на bkrs.info", systemImage: "safari")
                    .font(.subheadline)
            }
        }
        .card()
    }

    @ViewBuilder private func addButton(_ entry: BKRSService.Entry) -> some View {
        if saved.contains(where: { $0.headword == entry.headword }) {
            Label("Уже в словаре", systemImage: "checkmark.circle.fill")
                .font(.body.weight(.medium))
                .foregroundStyle(.green)
        } else {
            Button {
                add(entry)
            } label: {
                Label("Добавить в словарь", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
    }

    private func relatedChips(_ words: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(words, id: \.self) { word in
                Button {
                    query = word
                    search(word)
                } label: {
                    Chip(title: word)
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
        Task {
            do {
                switch try await BKRSService.search(trimmed) {
                case .found(let entry, let related): phase = .found(entry, related: related)
                case .notFound(let related): phase = .notFound(related: related)
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func add(_ entry: BKRSService.Entry) {
        let word = VocabularyWord(headword: entry.headword,
                                  pinyin: entry.pinyin,
                                  meaningHTML: entry.meaningHTML,
                                  meaningText: entry.meaningText,
                                  sourceURL: entry.sourceURL.absoluteString)
        context.insert(word)
        try? context.save()
        Haptics.success()
    }
}

/// Отображение HTML-фрагмента статьи словаря системными средствами (без сторонних библиотек).
/// При сбое разбора показывает заранее извлечённый обычный текст.
struct HTMLText: View {
    let html: String
    let fallback: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var rendered: AttributedString?

    var body: some View {
        Group {
            if let rendered {
                Text(rendered)
            } else {
                Text(fallback)
            }
        }
        .font(.body)
        .onAppear(perform: render)
        .onChange(of: html) { render() }
        .onChange(of: colorScheme) { render() }
    }

    private func render() {
        let color = colorScheme == .dark ? "#FFFFFF" : "#000000"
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
