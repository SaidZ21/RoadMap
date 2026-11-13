import SwiftUI
import SwiftData

enum TrainingMode: String, CaseIterable, Identifiable {
    case flip, choice, typing
    var id: String { rawValue }
    var title: String {
        switch self {
        case .flip: "Карточки"
        case .choice: "Выбор"
        case .typing: "Пиньинь"
        }
    }
    var symbol: String {
        switch self {
        case .flip: "rectangle.on.rectangle.angled"
        case .choice: "square.grid.2x2"
        case .typing: "keyboard"
        }
    }
}

/// Тренировка слов: перевернуть карточку, выбрать перевод из четырёх или набрать пиньинь.
struct TrainingView: View {
    let mode: TrainingMode
    /// Список фиксируется при старте: экран, открывший тренировку, перерисовывается после каждого ответа
    /// и передаёт заново перемешанный список — без фиксации номер карточки указывал бы на другое слово,
    /// а варианты ответа оставались от предыдущего.
    @State private var cards: [WordCard]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var correctCount = 0
    @State private var revealed = false
    @State private var picked: String?
    @State private var typed = ""
    @State private var options: [String] = []
    @FocusState private var typing: Bool

    init(mode: TrainingMode, cards: [WordCard]) {
        self.mode = mode
        _cards = State(initialValue: cards)
    }

    private var current: WordCard? { cards.indices.contains(index) ? cards[index] : nil }
    /// Для выбора из четырёх нужно минимум четыре разных перевода.
    private var effectiveMode: TrainingMode {
        mode == .choice && Set(cards.map(\.translation).filter { !$0.isEmpty }).count < 4 ? .flip : mode
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let card = current {
                    VStack(spacing: 8) {
                        ProgressBar(progress: Double(index) / Double(max(cards.count, 1)), color: Brand.accent, height: 6)
                        HStack {
                            Text(effectiveMode.title)
                            Spacer()
                            Label("\(correctCount)", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.sage)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                    ScrollView {
                        VStack(spacing: 14) {
                            cardFace(card)
                            controls(card)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    finish
                }
            }
            .padding(20)
            .background { AppBackground() }
            .navigationTitle(current == nil ? "Готово" : "\(index + 1) из \(cards.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть тренировку")
                }
            }
            .onAppear(perform: prepare)
        }
    }

    private func cardFace(_ card: WordCard) -> some View {
        let speak = Chinese.containsHanzi(card.hanzi) ? card.hanzi : nil
        return VStack(spacing: 12) {
            switch effectiveMode {
            case .flip:
                PromptCard(title: revealed ? "Ответ" : "Вспомните перевод", text: card.hanzi,
                           subtitle: revealed ? card.pinyin : nil, speak: speak)
                if revealed {
                    answerCard(card)
                } else {
                    Text("Нажмите на карточку, чтобы увидеть ответ")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case .choice:
                PromptCard(title: "Выберите перевод", text: card.hanzi,
                           subtitle: revealed ? card.pinyin : nil, speak: speak)
            case .typing:
                PromptCard(title: "Напишите пиньинь", text: card.hanzi, subtitle: nil, speak: speak)
                Text(card.translation).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if effectiveMode == .flip, !revealed { withAnimation { revealed = true } } }
    }

    private func answerCard(_ card: WordCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.translation).font(.title3.weight(.medium))
            if !card.example.isEmpty {
                Text(card.example).font(.callout).foregroundStyle(.secondary)
            }
        }
        .card(padding: 18, radius: 20)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder
    private func controls(_ card: WordCard) -> some View {
        switch effectiveMode {
        case .flip:
            if revealed {
                HStack(spacing: 12) {
                    Button("Не помню") { answer(card, correct: false) }.buttonStyle(.bordered).controlSize(.large).frame(maxWidth: .infinity)
                    Button("Помню") { answer(card, correct: true) }.buttonStyle(GradientButtonStyle())
                }
            } else {
                Button("Показать ответ") { withAnimation { revealed = true } }.buttonStyle(GradientButtonStyle())
            }
        case .choice:
            VStack(spacing: 10) {
                ForEach(options, id: \.self) { option in
                    OptionButton(text: option, state: optionState(option, card)) {
                        guard picked == nil else { return }
                        picked = option
                        withAnimation { revealed = true }
                        let right = option == card.translation
                        if right { Haptics.success() } else { Haptics.tap() }
                        DispatchQueue.main.asyncAfter(deadline: .now() + (right ? 0.8 : 1.8)) { answer(card, correct: right) }
                    }
                }
            }
        case .typing:
            if revealed {
                let right = Chinese.plain(typed) == Chinese.plain(card.pinyin)
                Label(right ? "Верно" : "Правильно: \(card.pinyin)", systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(right ? Brand.sage : Color.red)
                Button("Дальше") { answer(card, correct: right) }.buttonStyle(GradientButtonStyle())
            } else {
                TextField("Пиньинь без тонов, например nihao", text: $typed)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing)
                    .padding(14)
                    .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .onSubmit { revealed = true }
                Button("Проверить") { revealed = true }.buttonStyle(GradientButtonStyle()).disabled(typed.isEmpty)
            }
        }
    }

    private func optionState(_ option: String, _ card: WordCard) -> OptionButton.Look {
        guard picked != nil else { return .idle }
        if option == card.translation { return .right }
        return option == picked ? .wrong : .dimmed
    }

    private var finish: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(cards.isEmpty ? "human_think" : "human_happy").resizable().scaledToFit().frame(height: 180)
            Text(cards.isEmpty ? "Нет слов для тренировки" : "Тренировка окончена")
                .font(.title2.weight(.semibold)).fontDesign(.serif)
            if !cards.isEmpty {
                Text("Верно \(correctCount) из \(cards.count)").font(.title3).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Готово") { dismiss() }.buttonStyle(GradientButtonStyle())
        }
    }

    private func prepare() {
        revealed = false
        picked = nil
        typed = ""
        guard let card = current else { return }
        if effectiveMode == .choice {
            let others = Array(Set(cards.map(\.translation).filter { !$0.isEmpty && $0 != card.translation })).shuffled().prefix(3)
            options = (Array(others) + [card.translation]).shuffled()
        }
        typing = effectiveMode == .typing
    }

    private func answer(_ card: WordCard, correct: Bool) {
        card.answer(correct: correct)
        if correct { correctCount += 1 }
        Game.addReview()
        try? context.save()
        withAnimation { index += 1 }
        prepare()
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

struct TextsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \StudyText.updatedAt, order: .reverse) private var texts: [StudyText]
    @State private var created: StudyText?

    var body: some View {
        Group {
            if texts.isEmpty {
                EmptyStateView(symbol: "doc.text", title: "Текстов пока нет",
                               message: "Вставьте китайский текст — его можно читать по словам, смотреть пиньинь и добавлять слова в карточки.",
                               actionTitle: "Добавить текст", action: add)
            } else {
                List {
                    ForEach(texts) { text in
                        NavigationLink {
                            TextReaderView(text: text)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(text.title.isEmpty ? "Без названия" : text.title).font(.headline)
                                Text(text.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 4)
                        }
                        .cardRow()
                        .swipeActions {
                            Button("Удалить", role: .destructive) { context.delete(text) }
                        }
                    }
                }
                .screenBackground()
            }
        }
        .background { AppBackground() }
        .navigationTitle("Тексты")
        .toolbar {
            Button(action: add) { Image(systemName: "plus") }.accessibilityLabel("Добавить текст")
        }
        .navigationDestination(item: $created) { TextReaderView(text: $0, startEditing: true) }
    }

    private func add() {
        let text = StudyText()
        context.insert(text)
        created = text
    }
}

/// Чтение китайского текста по словам: нажатие показывает пиньинь и позволяет добавить слово в карточки.
struct TextReaderView: View {
    @Bindable var text: StudyText
    var startEditing = false
    @Environment(\.modelContext) private var context
    @Query private var cards: [WordCard]
    @State private var isEditing = false
    @State private var showPinyin = false
    @State private var word: PickedWord?

    private struct PickedWord: Identifiable {
        let id = UUID()
        let hanzi: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isEditing {
                    TextField("Название", text: $text.title).font(.title3.weight(.semibold))
                        .padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    TextEditor(text: $text.body)
                        .font(.title3)
                        .frame(minHeight: 260)
                        .scrollContentBackground(.hidden)
                        .padding(8).background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    TextField("Перевод (необязательно)", text: $text.translation, axis: .vertical).lineLimit(2...10)
                        .padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    let known = Set(cards.map(\.hanzi))
                    FlowLayout {
                        ForEach(Chinese.tokens(text.body)) { token in
                            if token.isWord {
                                Button { word = PickedWord(hanzi: token.text) } label: {
                                    VStack(spacing: 0) {
                                        if showPinyin {
                                            Text(Chinese.pinyin(for: token.text)).font(.caption2).foregroundStyle(Brand.accent)
                                        }
                                        Text(token.text).font(.title2)
                                            .foregroundStyle(Color.primary)
                                            .underline(known.contains(token.text), color: Brand.sage)
                                    }
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(token.text.replacingOccurrences(of: "\n", with: " ")).font(.title2)
                            }
                        }
                    }
                    if !text.translation.isEmpty {
                        Text(text.translation).font(.callout).foregroundStyle(.secondary).card()
                    }
                    Text("Нажмите на слово, чтобы увидеть пиньинь и добавить его в карточки. Подчёркнутые слова уже есть в словаре.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .background { AppBackground() }
        .navigationTitle(text.title.isEmpty ? "Текст" : text.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !isEditing {
                    Button { showPinyin.toggle() } label: { Image(systemName: showPinyin ? "textformat.abc.dottedunderline" : "textformat.abc") }
                        .accessibilityLabel(showPinyin ? "Скрыть пиньинь" : "Показать пиньинь над словами")
                    Button { Speaker.shared.speak(text.body) } label: { Image(systemName: "speaker.wave.2") }
                        .accessibilityLabel("Прочитать вслух")
                }
                Button(isEditing ? "Готово" : "Изменить") {
                    isEditing.toggle()
                    text.updatedAt = Date()
                    try? context.save()
                }
            }
        }
        .sheet(item: $word) { QuickWordSheet(hanzi: $0.hanzi) }
        .onAppear { if startEditing || text.body.isEmpty { isEditing = true } }
        .onDisappear {
            if !text.isDeleted, text.title.isEmpty, text.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { context.delete(text) }
            try? context.save()
        }
    }
}
