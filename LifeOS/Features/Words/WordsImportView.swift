import SwiftUI
import SwiftData
import UIKit

/// Добавление слов списком, как «Импорт» в Quizlet: вставили текст — получили карточки.
/// Строка «# Тема» начинает новый набор; пустой пиньинь подставляется по иероглифам.
struct WordsImportView: View {
    var targetDeck: String?
    var folderID: UUID?
    /// Папка, выбранная заранее; её можно сменить.
    var suggestedFolder: UUID?
    /// Раздел, из которого открыт импорт.
    var language: StudyLanguage?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var existing: [WordCard]

    @State private var text = ""
    @State private var options = CardImportParser.Options()
    @State private var manualSeparators = false
    @State private var parsed: [CardImportParser.Card] = []
    @State private var deckChoice = ""
    @State private var newDeck = ""
    @State private var chosenFolder: UUID?
    @State private var autoPinyin = true
    @State private var skipDuplicates = true
    @State private var loaded = false

    static let sample = """
    # Приветствия
    你好 - nǐ hǎo - здравствуй
    谢谢 - xièxie - спасибо
    再见 - zàijiàn - до свидания
    # Еда
    米饭 - mǐfàn - варёный рис
    面条 - лапша
    """

    private var store: WordFolderStore { WordFolderStore.shared }
    private var existingDecks: [String] { DeckSummary.make(existing).map(\.name).filter { !$0.isEmpty } }
    private var topics: [String] {
        var seen: [String] = []
        for card in parsed { if let topic = card.topic, !seen.contains(topic) { seen.append(topic) } }
        return seen
    }
    private var mainDeck: String {
        if let targetDeck { return targetDeck }
        if !deckChoice.isEmpty { return deckChoice }
        let typed = newDeck.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? "Новый набор" : typed
    }

    /// Слова, которые уже есть в словаре, и повторы внутри вставленного текста.
    private var duplicateIDs: Set<UUID> {
        var keys = Set(existing.map { CardImportParser.normalized($0.hanzi) })
        var result = Set<UUID>()
        for card in parsed where card.isValid {
            let key = CardImportParser.normalized(card.term)
            if keys.contains(key) { result.insert(card.id) }
            keys.insert(key)
        }
        return result
    }

    private var toImport: [CardImportParser.Card] {
        let dupes = skipDuplicates ? duplicateIDs : []
        return parsed.filter { $0.isValid && !dupes.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form {
                textSection
                separatorSection
                destinationSection
                previewSection
            }
            .screenBackground()
            .navigationTitle("Добавить списком")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить \(toImport.count)", action: importCards)
                        .fontWeight(.semibold)
                        .disabled(toImport.isEmpty)
                }
            }
            .onAppear(perform: load)
            .onChange(of: text) { _, _ in reparse(detect: !manualSeparators) }
            .onChange(of: options) { _, _ in reparse(detect: false) }
        }
    }

    // MARK: Секции

    private var textSection: some View {
        Section {
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(minHeight: 170)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("你好 - nǐ hǎo - привет\n谢谢 - спасибо\n# Новая тема\nword - слово")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 8) {
                pill("Вставить", "doc.on.clipboard") {
                    if let value = UIPasteboard.general.string { text = text.isEmpty ? value : text + "\n" + value }
                }
                pill("Пример", "lightbulb") { text = Self.sample }
                if !text.isEmpty { pill("Очистить", "xmark") { text = "" } }
            }
        } header: {
            Text("Текст")
        } footer: {
            Text("Каждая строка — слово. «# Тема» начинает отдельный набор. Подходит текст из Quizlet, Excel, Google Таблиц и заметок.")
        }
    }

    private var separatorSection: some View {
        Section {
            separatorRow("Между словом и переводом", CardImportParser.TermSeparator.allCases, options.term) {
                manualSeparators = true
                options.term = $0
            }
            if options.term == .custom {
                TextField("Свой разделитель, например  |", text: $options.customTerm)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            separatorRow("Между словами", CardImportParser.CardSeparator.allCases, options.card) {
                manualSeparators = true
                options.card = $0
            }
            if options.card == .custom {
                TextField("Свой разделитель слов", text: $options.customCard)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Toggle("2-й столбец — пиньинь или транскрипция", isOn: Binding(
                get: { options.transcription },
                set: { manualSeparators = true; options.transcription = $0 }
            ))
            Toggle("Подставлять пиньинь, если не указан", isOn: $autoPinyin)
            Toggle("Поменять местами слово и перевод", isOn: $options.swap)
        } header: {
            HStack {
                Text("Разделители")
                Spacer()
                if !manualSeparators && !text.isEmpty {
                    Label("определены автоматически", systemImage: "wand.and.stars").textCase(nil)
                }
            }
        }
    }

    private func separatorRow<T: Identifiable & Equatable>(_ title: String, _ values: [T], _ selected: T,
                                                           select: @escaping (T) -> Void) -> some View
        where T: RawRepresentable, T.RawValue == String {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(values) { value in
                        Button { select(value) } label: {
                            Chip(title: Self.separatorTitle(value.rawValue), isSelected: value == selected, color: Brand.accent)
                        }
                    }
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private static func separatorTitle(_ raw: String) -> String {
        if let value = CardImportParser.TermSeparator(rawValue: raw) { return value.title }
        if let value = CardImportParser.CardSeparator(rawValue: raw) { return value.title }
        return raw
    }

    private var destinationSection: some View {
        Section {
            if let targetDeck {
                LabeledContent("Набор", value: targetDeck.isEmpty ? "Без набора" : targetDeck)
            } else {
                Picker("Набор", selection: $deckChoice) {
                    Text("Новый набор").tag("")
                    ForEach(existingDecks, id: \.self) { Text($0).tag($0) }
                }
                if deckChoice.isEmpty {
                    TextField("Название нового набора", text: $newDeck)
                }
                Picker("Папка", selection: $chosenFolder) {
                    Text("Без папки").tag(UUID?.none)
                    ForEach(store.folders) { Text($0.name).tag(Optional($0.id)) }
                }
            }
        } header: {
            Text("Куда добавить")
        } footer: {
            if !topics.isEmpty {
                Text("Темы станут отдельными наборами: " + topics.joined(separator: ", ")
                     + ". Если набор с таким названием уже есть, слова добавятся в него.")
            }
        }
    }

    private var previewSection: some View {
        let dupes = duplicateIDs
        let invalid = parsed.filter { !$0.isValid }.count
        return Section {
            if parsed.isEmpty {
                Text("Вставьте текст — здесь появятся карточки").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 14) {
                    summary("\(parsed.count - invalid)", "слов", Brand.sage)
                    if invalid > 0 { summary("\(invalid)", "с ошибкой", .red) }
                    if !dupes.isEmpty { summary("\(dupes.count)", "уже есть", Brand.accent) }
                }
                if !dupes.isEmpty {
                    Toggle("Пропускать слова, которые уже есть", isOn: $skipDuplicates)
                }
                ForEach(Array(parsed.prefix(300).enumerated()), id: \.element.id) { index, card in
                    row(index + 1, card, isDuplicate: dupes.contains(card.id))
                }
                if parsed.count > 300 {
                    Text("…и ещё \(parsed.count - 300)").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Предпросмотр")
        }
    }

    private func row(_ number: Int, _ card: CardImportParser.Card, isDuplicate: Bool) -> some View {
        let pinyin = Self.pinyin(for: card, auto: autoPinyin)
        return HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 26, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(card.term.isEmpty ? "нет слова" : card.term)
                        .font(.body.weight(.medium))
                        .foregroundStyle(card.term.isEmpty ? Color.red : Color.primary)
                    if !pinyin.isEmpty {
                        Text(pinyin).font(.caption).foregroundStyle(Brand.accent)
                    }
                }
                Text(card.definition.isEmpty ? "нет перевода — проверьте разделитель" : card.definition)
                    .font(.subheadline)
                    .foregroundStyle(card.definition.isEmpty ? Color.red : Color.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                if let topic = card.topic {
                    Text(topic).font(.caption2.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Brand.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(Brand.accent)
                }
                if isDuplicate { Text("уже есть").font(.caption2.weight(.medium)).foregroundStyle(Brand.accent) }
            }
        }
        .opacity(isDuplicate && skipDuplicates ? 0.45 : 1)
    }

    private func summary(_ value: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func pill(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.cardStroke.opacity(0.5), in: Capsule())
        }
        .buttonStyle(.borderless)
    }

    // MARK: Логика

    /// Пиньинь из текста (цифры тонов → знаки) или по иероглифам; для не-китайских слов — как есть.
    static func pinyin(for card: CardImportParser.Card, auto: Bool) -> String {
        guard Chinese.containsHanzi(card.term) else { return card.transcription }
        if !card.transcription.isEmpty { return Chinese.toneMarks(card.transcription) }
        return auto ? Chinese.pinyin(for: card.term) : ""
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        chosenFolder = folderID ?? suggestedFolder
        if UserDefaults.standard.string(forKey: "wordsScreen") == "import" {
            text = Self.sample
            chosenFolder = store.folders.first?.id
        }
    }

    private func reparse(detect: Bool) {
        if detect {
            var detected = CardImportParser.detect(text)
            detected.swap = options.swap
            detected.customTerm = options.customTerm
            detected.customCard = options.customCard
            if detected != options {
                options = detected
                return
            }
        }
        parsed = CardImportParser.parse(text, options)
    }

    private func importCards() {
        var folder = folderID ?? chosenFolder ?? (targetDeck.flatMap { store.folder(of: $0)?.id })
        if folder == nil, targetDeck == nil, let language {
            folder = store.requiredFolder(language, cards: (try? context.fetch(FetchDescriptor<WordCard>())) ?? [])
        }
        var touched: [String] = []
        for item in toImport {
            let deck = item.topic ?? mainDeck
            let card = WordCard(hanzi: item.term, pinyin: Self.pinyin(for: item, auto: autoPinyin),
                                translation: item.definition, deck: deck)
            context.insert(card)
            if !touched.contains(deck) { touched.append(deck) }
        }
        if let folder {
            for deck in touched where store.folder(of: deck) == nil { store.move(deck: deck, to: folder) }
        }
        context.saveOrReport()
        Haptics.success()
        dismiss()
    }
}
