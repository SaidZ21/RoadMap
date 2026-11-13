import SwiftUI
import SwiftData
import UIKit

/// Массовое добавление слов: вставляете текст — получаете карточки.
/// Строка «# Тема» начинает новый набор, поэтому одной вставкой можно разложить слова по темам.
struct BulkImportView: View {
    var target: StudySet?
    var folder: StudyFolder?
    var initialText: String = ""

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudySet.updatedAt, order: .reverse) private var sets: [StudySet]
    @Query(sort: \StudyFolder.order) private var folders: [StudyFolder]

    @State private var text = ""
    @State private var options = CardImportParser.Options()
    @State private var manualSeparators = false
    @State private var parsed: [CardImportParser.Card] = []
    @State private var destinationID: UUID?
    @State private var folderID: UUID?
    @State private var newTitle = ""
    @State private var skipDuplicates = true
    @State private var loaded = false

    static let sample = """
    # Приветствия
    你好 - nǐ hǎo - здравствуй
    谢谢 - xièxie - спасибо
    再见 - zàijiàn - до свидания
    # Еда
    米饭 - mǐfàn - варёный рис
    面条 - miàntiáo - лапша
    """

    private var destination: StudySet? { target ?? sets.first { $0.uid == destinationID } }
    private var topics: [String] {
        var seen: [String] = []
        for card in parsed { if let topic = card.topic, !seen.contains(topic) { seen.append(topic) } }
        return seen
    }

    /// Пустые и уже существующие в наборе карточки, а также повторы внутри вставленного текста.
    private var duplicateIDs: Set<UUID> {
        var keys = Set<String>()
        if let destination { keys = Set(destination.cardList.map { CardImportParser.normalized($0.term) }) }
        var result = Set<UUID>()
        for card in parsed where card.isValid {
            let key = (card.topic ?? "") + "\u{1}" + CardImportParser.normalized(card.term)
            let plain = CardImportParser.normalized(card.term)
            if (card.topic == nil && keys.contains(plain)) || keys.contains(key) { result.insert(card.id) }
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
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("слово - перевод\nword - translation\n# Новая тема\n你好 - nǐ hǎo - привет")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 10) {
                pill("Вставить", "doc.on.clipboard") {
                    if let value = UIPasteboard.general.string { text = text.isEmpty ? value : text + "\n" + value }
                }
                pill("Пример", "lightbulb") { text = Self.sample }
                if !text.isEmpty {
                    pill("Очистить", "xmark") { text = "" }
                }
            }
        } header: {
            Text("Текст")
        } footer: {
            Text("Каждая строка — карточка. Строка «# Тема» начинает отдельный набор. Подходит текст из Quizlet, Excel, Google Таблиц и заметок.")
        }
    }

    private var separatorSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Между словом и переводом").font(.subheadline.weight(.medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CardImportParser.TermSeparator.allCases) { value in
                            Button {
                                manualSeparators = true
                                options.term = value
                            } label: {
                                Chip(title: value.title, isSelected: options.term == value)
                            }
                        }
                    }
                }
                .buttonStyle(.borderless)
                if options.term == .custom {
                    TextField("Свой разделитель, например  |  или \\t", text: $options.customTerm)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Между карточками").font(.subheadline.weight(.medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CardImportParser.CardSeparator.allCases) { value in
                            Button {
                                manualSeparators = true
                                options.card = value
                            } label: {
                                Chip(title: value.title, isSelected: options.card == value)
                            }
                        }
                    }
                }
                .buttonStyle(.borderless)
                if options.card == .custom {
                    TextField("Свой разделитель карточек", text: $options.customCard)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            Toggle("2-й столбец — пиньинь / транскрипция", isOn: Binding(
                get: { options.transcription },
                set: { manualSeparators = true; options.transcription = $0 }
            ))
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

    @ViewBuilder
    private var destinationSection: some View {
        Section {
            if let target {
                LabeledContent("Набор", value: target.displayTitle)
            } else {
                Picker("Набор", selection: $destinationID) {
                    Text("Новый набор").tag(UUID?.none)
                    ForEach(sets) { Text($0.displayTitle).tag(Optional($0.uid)) }
                }
                if destinationID == nil {
                    TextField("Название нового набора", text: $newTitle)
                }
                Picker("Папка", selection: $folderID) {
                    Text("Без папки").tag(UUID?.none)
                    ForEach(folders) { Text($0.displayName).tag(Optional($0.uid)) }
                }
            }
        } header: {
            Text("Куда добавить")
        } footer: {
            if !topics.isEmpty {
                Text(topicsFooter)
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
                    summary("\(parsed.count - invalid)", "карточек", .green)
                    if invalid > 0 { summary("\(invalid)", "с ошибкой", .red) }
                    if !dupes.isEmpty { summary("\(dupes.count)", "повторов", .orange) }
                }
                if !dupes.isEmpty {
                    Toggle("Пропускать повторы", isOn: $skipDuplicates)
                }
                ForEach(Array(parsed.prefix(300).enumerated()), id: \.element.id) { index, card in
                    previewRow(index + 1, card, isDuplicate: dupes.contains(card.id))
                }
                if parsed.count > 300 {
                    Text("…и ещё \(parsed.count - 300)").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Предпросмотр")
        }
    }

    private func previewRow(_ number: Int, _ card: CardImportParser.Card, isDuplicate: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 26, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(card.term.isEmpty ? "нет термина" : card.term)
                        .font(.body.weight(.medium))
                        .foregroundStyle(card.term.isEmpty ? Color.red : Color.primary)
                    if !card.transcription.isEmpty {
                        Text(card.transcription).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(card.definition.isEmpty ? "нет перевода — проверьте разделитель" : card.definition)
                    .font(.subheadline)
                    .foregroundStyle(card.definition.isEmpty ? Color.red : Color.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                if let topic = card.topic {
                    Text(topic).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12), in: Capsule()).foregroundStyle(.tint)
                }
                if isDuplicate {
                    Text("повтор").font(.caption2.weight(.medium)).foregroundStyle(.orange)
                }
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
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.borderless)
    }

    // MARK: Логика

    private var selectedFolder: StudyFolder? {
        if let target { return target.folderList.first }
        return folders.first { $0.uid == folderID }
    }
    private var topicsFooter: String {
        let place = selectedFolder.map { " в папке «\($0.displayName)»" } ?? ""
        return "Темы из текста станут отдельными наборами" + place + ": " + topics.joined(separator: ", ")
            + ". Если набор с таким названием уже есть, слова добавятся в него."
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        folderID = folder?.uid
        if DemoMode.screen == "import" {
            text = Self.sample
            folderID = folders.first?.uid
        } else if !initialText.isEmpty {
            text = initialText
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
        let cards = toImport
        let groups = Dictionary(grouping: cards) { $0.topic ?? "" }
        let language = StudyLanguage.guess(cards.map(\.term))
        let homeFolder = selectedFolder

        func makeSet(_ title: String) -> StudySet {
            let set = StudySet(title: title)
            set.termLanguage = language
            if let homeFolder { set.folders = [homeFolder] }
            context.insert(set)
            return set
        }

        if let rest = groups[""], !rest.isEmpty {
            let main = destination ?? makeSet(newTitle.trimmingCharacters(in: .whitespaces).isEmpty ? "Новый набор" : newTitle)
            main.append(rest, context: context)
        }
        for topic in topics {
            guard let items = groups[topic], !items.isEmpty else { continue }
            let pool = homeFolder?.setList ?? sets
            let set = pool.first { CardImportParser.normalized($0.title) == CardImportParser.normalized(topic) } ?? makeSet(topic)
            set.append(items, context: context)
        }
        Haptics.success()
        dismiss()
    }
}
