import SwiftUI
import SwiftData

enum TrainingMode: String, CaseIterable, Identifiable {
    case flip, choice, typing
    var id: String { rawValue }
    func title(_ language: StudyLanguage) -> String {
        switch self {
        case .flip: "Карточки"
        case .choice: "Выбор"
        case .typing: language == .chinese ? "Пиньинь" : "Написание"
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
                            Text(effectiveMode.title(current?.language ?? .chinese))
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
        VStack(spacing: 12) {
            switch effectiveMode {
            case .flip:
                PromptCard(title: revealed ? "Ответ" : "Вспомните перевод", text: card.hanzi,
                           subtitle: revealed ? card.pinyin : nil, card: card)
                if revealed {
                    answerCard(card)
                } else {
                    Text("Нажмите на карточку, чтобы увидеть ответ")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case .choice:
                PromptCard(title: "Выберите перевод", text: card.hanzi,
                           subtitle: revealed ? card.pinyin : nil, card: card)
            case .typing:
                if AnswerCheck.asksReading(card) {
                    PromptCard(title: "Напишите пиньинь", text: card.hanzi, subtitle: nil, card: card)
                    Text(card.translation).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    // Слово — это ответ, поэтому показывается и не озвучивается только перевод.
                    PromptCard(title: "Напишите слово", text: card.translation, subtitle: nil)
                }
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
                let result = AnswerCheck.check(typed, card)
                let right = result != .wrong
                Label(result == .correct ? "Верно" : "Правильно: \(AnswerCheck.expected(card))", systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(right ? Brand.sage : Color.red)
                Button("Дальше") { answer(card, correct: right) }.buttonStyle(GradientButtonStyle())
            } else {
                TextField(AnswerCheck.placeholder(card), text: $typed)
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
            Image(systemName: cards.isEmpty ? "tray" : "checkmark.seal").font(.system(size: 64)).foregroundStyle(Brand.sage)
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
        ReviewLog.add()
        context.saveOrReport()
        withAnimation { index += 1 }
        prepare()
    }
}
