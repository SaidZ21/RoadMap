import SwiftUI
import SwiftData

/// Тексты для чтения на выбранном языке, разложенные по папкам.
struct TextsView: View {
    let language: StudyLanguage
    /// Показать только тексты этой папки.
    var folderID: UUID?
    @Environment(\.modelContext) private var context
    @Query(sort: \StudyText.updatedAt, order: .reverse) private var allTexts: [StudyText]
    @State private var created: StudyText?
    private var store: WordFolderStore { WordFolderStore.shared }

    private var texts: [StudyText] {
        allTexts.filter { text in
            if let folderID { return store.folder(ofText: text.uid)?.id == folderID }
            return text.language == language
        }
    }

    var body: some View {
        let texts = texts
        let loose = texts.filter { store.folder(ofText: $0.uid) == nil }
        Group {
            if texts.isEmpty {
                EmptyStateView(symbol: "doc.text", title: "Текстов пока нет",
                               message: language == .chinese
                                   ? "Вставьте китайский текст: пиньинь встанет над иероглифами, а слова можно будет открыть в словаре и добавить в карточки."
                                   : "Вставьте текст: любое слово можно будет перевести и добавить в карточки.",
                               actionTitle: "Добавить текст", action: add)
            } else {
                List {
                    if folderID == nil {
                        ForEach(store.folders.filter { folder in texts.contains { folder.textIDs.contains($0.uid) } }) { folder in
                            Section(folder.name) { rows(texts.filter { folder.textIDs.contains($0.uid) }) }
                        }
                        if !loose.isEmpty { Section("Без папки") { rows(loose) } }
                    } else {
                        rows(texts)
                    }
                }
                .screenBackground()
            }
        }
        .background { AppBackground() }
        .navigationTitle("Тексты")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(action: add) { Image(systemName: "plus") }.accessibilityLabel("Добавить текст")
        }
        .navigationDestination(item: $created) { TextReaderView(text: $0, language: language, newTextFolder: folderID) }
        .onAppear {
            // Для скриншотов CI: `-wordsScreen text` сразу открывает первый текст.
            if UserDefaults.standard.string(forKey: "wordsScreen") == "text", created == nil { created = texts.first }
        }
    }

    private func rows(_ texts: [StudyText]) -> some View {
        ForEach(texts) { text in
            NavigationLink {
                TextReaderView(text: text, language: language)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(text.title.isEmpty ? "Без названия" : text.title).font(.headline)
                    Text(text.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(.vertical, 4)
            }
            .cardRow()
            .swipeActions {
                Button("Удалить", role: .destructive) {
                    store.move(text: text.uid, to: nil)
                    context.delete(text)
                    context.saveOrReport()
                }
            }
            .contextMenu { FolderPicker(text: text) }
        }
    }

    private func add() { created = StudyText() }
}

/// Пункты меню «положить текст в папку».
private struct FolderPicker: View {
    let text: StudyText
    private var store: WordFolderStore { WordFolderStore.shared }

    var body: some View {
        let current = store.folder(ofText: text.uid)?.id
        Menu {
            Button("Без папки") { store.move(text: text.uid, to: nil) }
            ForEach(store.folders) { folder in
                Button(folder.name, systemImage: folder.id == current ? "checkmark" : folder.symbol) {
                    store.move(text: text.uid, to: folder.id)
                }
            }
        } label: {
            Label("Папка", systemImage: "folder")
        }
    }
}

/// Когда показывать пиньинь над словами.
enum ReadingAid: String, CaseIterable, Identifiable {
    case all, unknown, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "Над всеми словами"
        case .unknown: "Только над незнакомыми"
        case .none: "Не показывать"
        }
    }
}

/// Чтение текста по словам: пиньинь над иероглифами, нажатие на слово — перевод и добавление в карточки.
///
/// Новый текст экран получает ещё не записанным в базу и добавляет его сам, когда в нём что-то появилось.
struct TextReaderView: View {
    @Bindable var text: StudyText
    let language: StudyLanguage
    /// Папка, из которой создают новый текст.
    var newTextFolder: UUID?
    @Environment(\.modelContext) private var context
    @Query private var cards: [WordCard]
    @AppStorage("textPinyin") private var aid = ReadingAid.all
    @AppStorage("textSize") private var size = 24.0
    @State private var isEditing = false
    @State private var annotated: AnnotatedText?
    @State private var word: PickedWord?
    @State private var toTranslate: String?
    @State private var errorText: String?

    /// Текст ещё не в базе. Это не то же, что `modelContext == nil`: так выглядит и текст, который уже стёрли.
    @State private var isNew: Bool

    private struct PickedWord: Identifiable {
        let id = UUID()
        let text: String
    }

    init(text: StudyText, language: StudyLanguage, newTextFolder: UUID? = nil) {
        _text = Bindable(text)
        self.language = language
        self.newTextFolder = newTextFolder
        _isNew = State(initialValue: text.modelContext == nil)
    }

    var body: some View {
        ScrollView {
            if isEditing { editor } else { reader }
        }
        .background { AppBackground() }
        .navigationTitle(text.title.isEmpty ? "Текст" : text.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !isEditing, !isNew { readingMenu }
                Button(isEditing ? "Готово" : "Изменить", action: toggleEditing)
            }
        }
        .sheet(item: $word) { QuickWordSheet(hanzi: $0.text, language: language) }
        .systemTranslation($toTranslate, from: language) { result in
            switch result {
            case .success(let value):
                text.translation = value
                context.saveOrReport()
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .alert("Перевод не получился", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .task(id: isEditing) { await annotate() }
        .onAppear { if text.body.isEmpty { isEditing = true } }
        .onDisappear {
            guard isNew || text.modelContext != nil else { return }
            if isBlank { remove() } else { save() }
        }
    }

    private var isBlank: Bool {
        text.title.isEmpty && text.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        if isNew {
            isNew = false
            context.insert(text)
            if let folder = newTextFolder ?? WordFolderStore.shared.requiredFolder(language, cards: cards) {
                WordFolderStore.shared.move(text: text.uid, to: folder)
            }
        }
        context.saveOrReport()
    }

    private func remove() {
        guard !isNew else { return }
        WordFolderStore.shared.move(text: text.uid, to: nil)
        context.delete(text)
        context.saveOrReport()
    }

    // MARK: Чтение

    private var reader: some View {
        let known = Set(cards.map { $0.hanzi.lowercased() })
        return LazyVStack(alignment: .leading, spacing: size * 0.8) {
            if let annotated {
                ForEach(annotated.paragraphs) { paragraph in
                    FlowLayout(spacing: language == .chinese ? 3 : 0, lineSpacing: size * 0.35) {
                        ForEach(paragraph.words) { item in
                            wordView(item, isKnown: known.contains(item.text.lowercased()))
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if !text.translation.isEmpty {
                Text(text.translation).font(.callout).foregroundStyle(.secondary).card()
            }
            Text("Нажмите на слово, чтобы перевести его и добавить в карточки. Подчёркнутые слова уже есть в ваших карточках.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
    }

    private func wordView(_ item: AnnotatedText.Word, isKnown: Bool) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 1) {
                ForEach(Array(item.units.enumerated()), id: \.offset) { _, unit in
                    VStack(spacing: 1) {
                        if language == .chinese, aid != .none {
                            // Место под пиньинь есть и у знакомых слов: строки остаются ровными.
                            Text(aid == .unknown && isKnown || unit.reading.isEmpty ? " " : unit.reading)
                                .font(.system(size: size * 0.48))
                                .foregroundStyle(Brand.accent)
                                .fixedSize()
                        }
                        Text(unit.text).font(.system(size: size)).fixedSize()
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if isKnown, item.isWord { Rectangle().fill(Brand.sage).frame(height: 1.5).offset(y: 2) }
            }
            if !item.trailing.isEmpty { Text(item.trailing).font(.system(size: size)).fixedSize() }
        }
        .contentShape(Rectangle())
        .onTapGesture { if item.isWord { word = PickedWord(text: item.text) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.text)
        .accessibilityAddTraits(item.isWord ? .isButton : [])
    }

    private var readingMenu: some View {
        Menu {
            if language == .chinese {
                Picker("Пиньинь", selection: $aid) {
                    ForEach(ReadingAid.allCases) { Text($0.title).tag($0) }
                }
            }
            Button("Крупнее", systemImage: "textformat.size.larger") { size = min(size + 2, 40) }
            Button("Мельче", systemImage: "textformat.size.smaller") { size = max(size - 2, 16) }
            Button("Прочитать вслух", systemImage: "speaker.wave.2") { Speaker.shared.speak(text.body, language) }
            Button("Перевести текст", systemImage: "translate") { toTranslate = text.body }
            FolderPicker(text: text)
        } label: {
            Image(systemName: "textformat")
        }
        .accessibilityLabel("Вид и действия")
    }

    private func annotate() async {
        guard !isEditing else { return }
        let body = text.body, language = language
        let readings = Dictionary(cards.map { ($0.hanzi, $0.pinyin) }, uniquingKeysWith: { first, _ in first })
        annotated = await Task.detached(priority: .userInitiated) {
            AnnotatedText(body, language: language, readings: readings)
        }.value
    }

    // MARK: Правка

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Название", text: $text.title).font(.title3.weight(.semibold)).modifier(FieldBackground())
            TextEditor(text: $text.body)
                .font(.title3)
                .frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .modifier(FieldBackground())
            TextField("Перевод (необязательно)", text: $text.translation, axis: .vertical).lineLimit(2...10).modifier(FieldBackground())
        }
        .padding()
    }

    private struct FieldBackground: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func toggleEditing() {
        isEditing.toggle()
        text.updatedAt = Date()
        if !isBlank { save() }
    }
}

/// Перенос слов по строкам для китайского текста.
struct FlowLayout: Layout {
    var spacing: CGFloat = 2
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += line + lineSpacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += line + lineSpacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
