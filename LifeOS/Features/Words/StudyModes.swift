import SwiftUI
import SwiftData

// MARK: Проверка ответа

/// Что спрашивать письменно и как проверять: для китайских слов — пиньинь (тоны не обязательны),
/// для остальных — само слово с допуском одной опечатки.
enum AnswerCheck {
    enum Result { case correct, almost, wrong }

    static func isChinese(_ card: WordCard) -> Bool { Chinese.containsHanzi(card.hanzi) }
    /// Спрашивается чтение (пиньинь), а не само слово.
    static func asksReading(_ card: WordCard) -> Bool { isChinese(card) && !card.pinyin.isEmpty }

    static func expected(_ card: WordCard) -> String {
        asksReading(card) ? card.pinyin : card.hanzi
    }

    static func placeholder(_ card: WordCard) -> String {
        asksReading(card) ? "Пиньинь, тоны можно не ставить" : "Слово"
    }

    static func check(_ input: String, _ card: WordCard) -> Result {
        let answer = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return .wrong }
        if isChinese(card) {
            if answer == card.hanzi { return .correct }
            if !card.pinyin.isEmpty, Chinese.plain(answer) == Chinese.plain(card.pinyin) { return .correct }
            return .wrong
        }
        let a = CardImportParser.normalized(answer).filter { $0.isLetter || $0.isNumber || $0 == " " }
        let b = CardImportParser.normalized(card.hanzi).filter { $0.isLetter || $0.isNumber || $0 == " " }
        if a == b { return .correct }
        return b.count >= 4 && distance(a, b) <= 1 ? .almost : .wrong
    }

    /// Расстояние Левенштейна.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[y.count]
    }

    /// До `count - 1` неправильных переводов из других карточек плюс правильный, перемешанные.
    static func options(for card: WordCard, from pool: [WordCard], count: Int = 4) -> [String] {
        let others = Array(Set(pool.map(\.translation).filter { !$0.isEmpty && $0 != card.translation })).shuffled()
        return (Array(others.prefix(count - 1)) + [card.translation]).shuffled()
    }

    static func record(_ card: WordCard, correct: Bool) {
        card.answer(correct: correct)
        ReviewLog.add()
    }
}

/// Крупная подсказка-вопрос: иероглифы (или слово) и кнопка озвучки.
struct PromptCard: View {
    let title: String
    let text: String
    var subtitle: String?
    /// Слово, которое можно озвучить; nil — кнопки нет.
    var card: WordCard?

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Spacer()
                if let card {
                    Button { Speaker.shared.speak(card.hanzi, card.language) } label: { Image(systemName: "speaker.wave.2.fill") }
                        .foregroundStyle(Brand.accent)
                        .accessibilityLabel("Произнести")
                }
            }
            Text(text)
                .font(.system(size: text.count > 8 ? 30 : 48, weight: .medium))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, minHeight: 90)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.title3).foregroundStyle(Brand.accent)
            }
        }
        .card(padding: 20, radius: 26)
    }
}

struct OptionButton: View {
    enum Look { case idle, right, wrong, dimmed }
    let text: String
    let state: Look
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if state == .right { Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage) }
                if state == .wrong { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(Color.primary)
            .padding(.vertical, 14).padding(.horizontal, 16)
            .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(border, lineWidth: state == .idle ? 1 : 2) }
            .opacity(state == .dimmed ? 0.5 : 1)
        }
        .buttonStyle(.plain)
    }

    private var background: Color {
        switch state {
        case .right: Brand.sage.opacity(0.18)
        case .wrong: Color.red.opacity(0.12)
        default: Color.card
        }
    }
    private var border: Color {
        switch state {
        case .right: Brand.sage
        case .wrong: .red
        default: Color.cardStroke
        }
    }
}

// MARK: Заучивание

/// Заучивание как в Quizlet: сначала выбор из вариантов, затем ответ письменно.
/// Ошибки возвращаются в конец раунда; слово выучено, когда отвечено верно на обоих этапах.
struct LearnView: View {
    let title: String
    let cards: [WordCard]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private struct Item {
        let card: WordCard
        var stage = 0
        var missed = false
    }

    private enum Phase: Equatable {
        case question
        case feedback(correct: Bool, almost: Bool)
        case roundDone
        case finished
    }

    @State private var items: [Item] = []
    @State private var queue: [Int] = []
    @State private var roundCards: [Int] = []
    @State private var round = 1
    @State private var phase: Phase = .question
    @State private var options: [String] = []
    @State private var picked: String?
    @State private var typed = ""
    @State private var prepared = false
    @FocusState private var typing: Bool

    private var canChoose: Bool { Set(cards.map(\.translation).filter { !$0.isEmpty }).count >= 2 }
    private var currentIndex: Int? { queue.first }
    private var progress: Double {
        guard !items.isEmpty else { return 0 }
        return Double(items.reduce(0) { $0 + $1.stage }) / Double(items.count * 2)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                header
                switch phase {
                case .question, .feedback:
                    if let index = currentIndex { question(index) }
                case .roundDone:
                    roundSummary
                case .finished:
                    finished
                }
            }
            .padding(20)
            .background { AppBackground() }
            .navigationTitle("Заучивание")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { close() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
                }
            }
            .onAppear(perform: start)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            ProgressBar(progress: progress, color: Brand.sage, height: 8)
            HStack {
                Text("Раунд \(round)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("Выучено \(items.filter { $0.stage >= 2 }.count) из \(items.count)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func question(_ index: Int) -> some View {
        let item = items[index]
        let card = item.card
        let written = item.stage >= 1 || !canChoose
        ScrollView {
            VStack(spacing: 14) {
                if written {
                    PromptCard(title: "Напишите", text: card.translation)
                    writtenAnswer(card)
                } else {
                    PromptCard(title: "Выберите перевод", text: card.hanzi, card: card)
                    ForEach(options, id: \.self) { option in
                        OptionButton(text: option, state: optionState(option, card)) { choose(option, index) }
                    }
                }
                feedback(card, index: index)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func writtenAnswer(_ card: WordCard) -> some View {
        if case .feedback = phase {
            EmptyView()
        } else {
            TextField(AnswerCheck.placeholder(card), text: $typed)
                .font(.title3)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($typing)
                .padding(16)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1) }
                .onSubmit { submitWritten() }
            HStack(spacing: 10) {
                Button("Не знаю") { submitWritten(giveUp: true) }
                    .buttonStyle(.bordered).controlSize(.large)
                Button("Ответить") { submitWritten() }
                    .buttonStyle(GradientButtonStyle())
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder
    private func feedback(_ card: WordCard, index: Int) -> some View {
        if case let .feedback(correct, almost) = phase {
            VStack(alignment: .leading, spacing: 10) {
                Label(correct ? (almost ? "Почти верно — проверьте написание" : "Верно!") : "Пока не запомнили",
                      systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(correct ? Brand.sage : .red)
                if !correct || almost {
                    if !typed.isEmpty, !correct {
                        Text("Ваш ответ: \(typed)").foregroundStyle(.secondary).strikethrough()
                    }
                    Text("\(card.hanzi)  \(card.pinyin)").font(.title3.weight(.semibold))
                    Text(card.translation).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if !correct, items[index].stage >= 1, !typed.isEmpty {
                        Button("Я ответил верно") { override(index) }.buttonStyle(.bordered).controlSize(.large)
                    }
                    Button("Продолжить") { next() }.buttonStyle(GradientButtonStyle())
                }
            }
            .card(padding: 18)
        }
    }

    private var roundSummary: some View {
        VStack(spacing: 14) {
            Text("Раунд \(round) пройден").font(.title2.weight(.bold)).fontDesign(.serif)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(roundCards, id: \.self) { index in
                        let item = items[index]
                        HStack {
                            Text(item.card.hanzi).font(.title3.weight(.medium))
                            Text(item.card.translation).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Image(systemName: item.stage >= 2 ? "checkmark.seal.fill" : "circle.lefthalf.filled")
                                .foregroundStyle(item.stage >= 2 ? Brand.sage : Brand.accent)
                        }
                        .card(padding: 12, radius: 16)
                    }
                }
            }
            Button("Следующий раунд") { nextRound() }.buttonStyle(GradientButtonStyle())
        }
    }

    private var finished: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal").font(.system(size: 64)).foregroundStyle(Brand.sage)
            Text("Все слова выучены!").font(.title2.weight(.bold)).fontDesign(.serif)
            Text("\(Plural.ru(items.count, "слово", "слова", "слов")), без ошибок с первого раза: \(items.filter { !$0.missed }.count)")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Пройти ещё раз") { prepared = false; start() }.buttonStyle(.bordered).controlSize(.large)
            Button("Готово") { close() }.buttonStyle(GradientButtonStyle())
        }
    }

    private func optionState(_ option: String, _ card: WordCard) -> OptionButton.Look {
        guard let picked else { return .idle }
        if option == card.translation { return .right }
        return option == picked ? .wrong : .dimmed
    }

    // MARK: Логика

    private func start() {
        guard !prepared else { return }
        prepared = true
        items = cards.filter { !$0.isBlank }.shuffled().map { Item(card: $0) }
        round = 1
        nextRound(first: true)
    }

    private func nextRound(first: Bool = false) {
        if !first { round += 1 }
        let pending = items.indices.filter { items[$0].stage < 2 }
        guard !pending.isEmpty else { phase = .finished; return }
        // Сначала начатые слова, затем новые; не больше 7 за раунд.
        let ordered = pending.filter { items[$0].stage == 1 } + pending.filter { items[$0].stage == 0 }
        roundCards = Array(ordered.prefix(7))
        queue = roundCards
        phase = .question
        prepareQuestion()
    }

    private func prepareQuestion() {
        picked = nil
        typed = ""
        guard let index = currentIndex else { return }
        let item = items[index]
        if item.stage == 0, canChoose {
            options = AnswerCheck.options(for: item.card, from: cards)
            typing = false
        } else {
            typing = true
        }
    }

    private func choose(_ option: String, _ index: Int) {
        guard picked == nil, phase == .question else { return }
        picked = option
        grade(index, correct: option == items[index].card.translation, almost: false)
    }

    private func submitWritten(giveUp: Bool = false) {
        guard let index = currentIndex, phase == .question else { return }
        let result = giveUp ? .wrong : AnswerCheck.check(typed, items[index].card)
        grade(index, correct: result != .wrong, almost: result == .almost)
    }

    private func grade(_ index: Int, correct: Bool, almost: Bool) {
        typing = false
        if correct {
            items[index].stage += 1
            Haptics.success()
            if items[index].stage >= 2 {
                if !items[index].missed { AnswerCheck.record(items[index].card, correct: true) }
                context.saveOrReport()
            }
        } else {
            if !items[index].missed { AnswerCheck.record(items[index].card, correct: false) }
            items[index].missed = true
            Haptics.tap()
        }
        phase = .feedback(correct: correct, almost: almost)
        if correct && !almost {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if case .feedback(true, false) = phase, queue.first == index { next() }
            }
        }
    }

    private func override(_ index: Int) {
        items[index].stage += 1
        next()
    }

    private func next() {
        guard let index = queue.first else { return }
        queue.removeFirst()
        if items[index].stage < 2, case .feedback(false, _) = phase { queue.append(index) }
        if queue.isEmpty {
            context.saveOrReport()
            phase = items.allSatisfy({ $0.stage >= 2 }) ? .finished : .roundDone
        } else {
            phase = .question
            prepareQuestion()
        }
    }

    private func close() {
        context.saveOrReport()
        dismiss()
    }
}

// MARK: Тест

/// Тест как в Quizlet: вопросы разных типов на одной странице, проверка в конце и оценка.
struct WordTestView: View {
    let title: String
    let cards: [WordCard]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private enum Kind { case trueFalse(shown: String, isTrue: Bool), choice([String]), written }
    private struct Question: Identifiable {
        let id = UUID()
        let card: WordCard
        let kind: Kind
    }

    @State private var count = 10
    @State private var useTrueFalse = true
    @State private var useChoice = true
    @State private var useWritten = true
    @State private var questions: [Question]?
    @State private var answers: [UUID: String] = [:]
    @State private var submitted = false
    @State private var prepared = false

    private var usable: [WordCard] { cards.filter { !$0.isBlank } }

    var body: some View {
        NavigationStack {
            Group {
                if let questions {
                    testPage(questions)
                } else {
                    setup
                }
            }
            .background { AppBackground() }
            .navigationTitle(title.isEmpty ? "Тест" : "Тест · \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                count = min(10, usable.count)
                if UserDefaults.standard.string(forKey: "wordsScreen") == "test" { generate() }
            }
        }
    }

    private var setup: some View {
        Form {
            Section {
                Stepper("Вопросов: \(count)", value: $count, in: min(1, usable.count)...max(usable.count, 1))
            } footer: {
                Text("В наборе " + Plural.ru(usable.count, "слово", "слова", "слов") + ".")
            }
            Section("Типы вопросов") {
                Toggle("Верно / неверно", isOn: $useTrueFalse)
                Toggle("Выбор из вариантов", isOn: $useChoice)
                Toggle("Письменный ответ", isOn: $useWritten)
            }
            Section {
                Button("Начать тест", action: generate)
                    .buttonStyle(GradientButtonStyle())
                    .disabled(usable.isEmpty || !(useTrueFalse || useChoice || useWritten))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func testPage(_ questions: [Question]) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if submitted { result(questions) }
                ForEach(Array(questions.enumerated()), id: \.element.id) { number, question in
                    questionCard(question, number: number + 1, total: questions.count)
                }
                if submitted {
                    HStack(spacing: 10) {
                        Button("Новый тест") { self.questions = nil; submitted = false; answers = [:] }
                            .buttonStyle(.bordered).controlSize(.large)
                        Button("Готово") { dismiss() }.buttonStyle(GradientButtonStyle())
                    }
                } else {
                    Button("Проверить ответы") { submit(questions) }
                        .buttonStyle(GradientButtonStyle())
                    Text("Отвечено \(answers.count) из \(questions.count)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func result(_ questions: [Question]) -> some View {
        let right = questions.filter { isCorrect($0) }.count
        let share = Double(right) / Double(max(questions.count, 1))
        return HStack(spacing: 18) {
            ZStack {
                ProgressRing(progress: share, color: Brand.sage, lineWidth: 10)
                Text("\(Int((share * 100).rounded()))%").font(.title3.weight(.bold).monospacedDigit())
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(share >= 0.9 ? "Отлично!" : share >= 0.6 ? "Хорошо" : "Есть над чем поработать")
                    .font(.title3.weight(.bold)).fontDesign(.serif)
                Text("Верно \(right) из \(questions.count)").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .card(padding: 18)
    }

    @ViewBuilder
    private func questionCard(_ question: Question, number: Int, total: Int) -> some View {
        let card = question.card
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kindTitle(question.kind)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Spacer()
                Text("\(number) из \(total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            switch question.kind {
            case let .trueFalse(shown, _):
                Text(card.hanzi).font(.system(size: 34, weight: .medium))
                Text("значит «\(shown)»?").font(.title3)
                HStack(spacing: 10) {
                    choiceButton(question, "Верно", value: "true")
                    choiceButton(question, "Неверно", value: "false")
                }
            case let .choice(options):
                Text(card.hanzi).font(.system(size: 34, weight: .medium))
                ForEach(options, id: \.self) { option in choiceButton(question, option, value: option) }
            case .written:
                Text(card.translation).font(.title2.weight(.semibold)).fontDesign(.serif)
                TextField(AnswerCheck.placeholder(card), text: Binding(
                    get: { answers[question.id] ?? "" },
                    set: { answers[question.id] = $0.isEmpty ? nil : $0 }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(submitted)
                .padding(12)
                .background(Color.screen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if submitted {
                let right = isCorrect(question)
                Label(right ? "Верно" : "Правильно: \(card.hanzi)  \(card.pinyin) — \(card.translation)",
                      systemImage: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(right ? Brand.sage : .red)
            }
        }
        .card(padding: 18)
    }

    private func choiceButton(_ question: Question, _ title: String, value: String) -> some View {
        let selected = answers[question.id] == value
        let state: OptionButton.Look
        if submitted {
            let rightValue = correctValue(question)
            state = value == rightValue ? .right : (selected ? .wrong : .dimmed)
        } else {
            state = selected ? .right : .idle
        }
        return OptionButton(text: title, state: state) {
            guard !submitted else { return }
            answers[question.id] = value
            Haptics.tap()
        }
    }

    private func kindTitle(_ kind: Kind) -> String {
        switch kind {
        case .trueFalse: "Верно или нет"
        case .choice: "Выберите перевод"
        case .written: "Напишите"
        }
    }

    private func correctValue(_ question: Question) -> String {
        switch question.kind {
        case let .trueFalse(_, isTrue): isTrue ? "true" : "false"
        case .choice: question.card.translation
        case .written: AnswerCheck.expected(question.card)
        }
    }

    private func isCorrect(_ question: Question) -> Bool {
        guard let answer = answers[question.id] else { return false }
        if case .written = question.kind { return AnswerCheck.check(answer, question.card) != .wrong }
        return answer == correctValue(question)
    }

    private func generate() {
        let translations = Set(usable.map(\.translation).filter { !$0.isEmpty })
        var kinds: [Int] = []
        if useTrueFalse, translations.count >= 2 { kinds.append(0) }
        if useChoice, translations.count >= 2 { kinds.append(1) }
        if useWritten || kinds.isEmpty { kinds.append(2) }
        let picked = usable.shuffled().prefix(max(count, 1))
        questions = picked.enumerated().map { offset, card -> Question in
            switch kinds[offset % kinds.count] {
            case 0:
                let isTrue = Bool.random()
                let wrong = translations.filter { $0 != card.translation }.randomElement() ?? card.translation
                return Question(card: card, kind: .trueFalse(shown: isTrue ? card.translation : wrong, isTrue: isTrue || wrong == card.translation))
            case 1:
                return Question(card: card, kind: .choice(AnswerCheck.options(for: card, from: usable)))
            default:
                return Question(card: card, kind: .written)
            }
        }
        .shuffled()
        answers = [:]
        submitted = false
    }

    private func submit(_ questions: [Question]) {
        for question in questions { AnswerCheck.record(question.card, correct: isCorrect(question)) }
        context.saveOrReport()
        withAnimation { submitted = true }
        Haptics.success()
    }
}

// MARK: Подбор

/// Подбор: соединить слова с переводами как можно быстрее. Ошибка добавляет секунду.
struct MatchGameView: View {
    let title: String
    let cards: [WordCard]
    @Environment(\.dismiss) private var dismiss

    private struct Tile: Identifiable {
        let id = UUID()
        let pair: UUID
        let text: String
        let isWord: Bool
    }

    @State private var tiles: [Tile] = []
    @State private var matched: Set<UUID> = []
    @State private var selected: UUID?
    @State private var wrong: Set<UUID> = []
    @State private var startedAt: Date?
    @State private var penalty: Double = 0
    @State private var result: Double?
    @State private var prepared = false

    private var playable: [WordCard] { MatchDeal.playable(cards) }
    private var recordKey: String { MatchRecord.key(title) }
    private var best: Double? {
        let value = UserDefaults.standard.double(forKey: recordKey)
        return value > 0 ? value : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let result {
                    finish(result)
                } else if let startedAt {
                    timer(startedAt)
                    grid
                } else {
                    intro
                }
            }
            .padding(20)
            .background { AppBackground() }
            .navigationTitle("Подбор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                if UserDefaults.standard.string(forKey: "wordsScreen") == "match" { start() }
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "square.grid.3x2.fill").font(.system(size: 54)).foregroundStyle(Brand.accent)
            Text("Соедините слова с переводами").font(.title2.weight(.bold)).fontDesign(.serif).multilineTextAlignment(.center)
            Text("Нажмите на слово, затем на его перевод. Каждая ошибка — плюс секунда.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let best { Label("Рекорд: \(format(best))", systemImage: "trophy.fill").foregroundStyle(Brand.accent) }
            Spacer()
            Button("Начать", action: start).buttonStyle(GradientButtonStyle()).disabled(playable.count < 2)
        }
    }

    private func timer(_ start: Date) -> some View {
        TimelineView(.periodic(from: start, by: 0.1)) { context in
            HStack {
                Label(format(context.date.timeIntervalSince(start) + penalty), systemImage: "stopwatch")
                    .font(.title3.weight(.semibold).monospacedDigit())
                Spacer()
                if let best { Text("рекорд \(format(best))").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(tiles) { tile in
                let done = matched.contains(tile.pair)
                Button { tap(tile) } label: {
                    Text(tile.text)
                        .font(tile.isWord ? .title2.weight(.medium) : .subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Color.primary)
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .background(tileColor(tile), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(selected == tile.id ? Brand.accent : Color.cardStroke, lineWidth: selected == tile.id ? 2 : 1)
                        }
                }
                .buttonStyle(.plain)
                .opacity(done ? 0 : 1)
                .scaleEffect(done ? 0.8 : 1)
                .disabled(done)
                .animation(.spring(duration: 0.3), value: done)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func finish(_ time: Double) -> some View {
        let isRecord = best.map { time <= $0 } ?? true
        return VStack(spacing: 16) {
            Spacer()
            Image(systemName: isRecord ? "trophy.fill" : "stopwatch.fill").font(.system(size: 60)).foregroundStyle(Brand.accent)
            Text(format(time)).font(.system(size: 48, weight: .bold).monospacedDigit())
            Text(isRecord ? "Новый рекорд!" : "Рекорд: \(format(best ?? time))").font(.title3).foregroundStyle(.secondary)
            Spacer()
            Button("Ещё раз", action: start).buttonStyle(GradientButtonStyle())
            Button("Готово") { dismiss() }.padding(.top, 4)
        }
    }

    private func tileColor(_ tile: Tile) -> Color {
        if wrong.contains(tile.id) { return Color.red.opacity(0.18) }
        if selected == tile.id { return Brand.accent.opacity(0.12) }
        return Color.card
    }

    private func start() {
        let chosen = playable.shuffled().prefix(6)
        tiles = chosen.flatMap { card in
            [Tile(pair: card.uid, text: card.hanzi, isWord: true), Tile(pair: card.uid, text: card.translation, isWord: false)]
        }
        .shuffled()
        matched = []
        selected = nil
        wrong = []
        penalty = 0
        result = nil
        startedAt = Date()
    }

    private func tap(_ tile: Tile) {
        guard let current = selected, let first = tiles.first(where: { $0.id == current }) else {
            selected = tile.id
            Haptics.tap()
            return
        }
        if first.id == tile.id { selected = nil; return }
        if first.pair == tile.pair && first.isWord != tile.isWord {
            matched.insert(tile.pair)
            selected = nil
            Haptics.success()
            if matched.count * 2 == tiles.count, let startedAt { finishGame(Date().timeIntervalSince(startedAt) + penalty) }
        } else {
            wrong = [first.id, tile.id]
            selected = nil
            penalty += 1
            Haptics.tap()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { wrong = [] }
        }
    }

    private func finishGame(_ time: Double) {
        if best.map({ time < $0 }) ?? true { UserDefaults.standard.set(time, forKey: recordKey) }
        withAnimation(.spring(duration: 0.4)) { result = time }
    }

    private func format(_ seconds: Double) -> String {
        String(format: "%.1f с", seconds)
    }
}

enum MatchDeal {
    /// Слова, у которых пара однозначна: из двух плиток с одинаковым переводом верной оказалась бы только одна,
    /// и правильный ответ засчитывался бы как ошибка.
    static func playable(_ cards: [WordCard]) -> [WordCard] {
        var words = Set<String>(), translations = Set<String>()
        return cards.filter { card in
            guard !card.hanzi.isEmpty, !card.translation.isEmpty, !words.contains(card.hanzi),
                  !translations.contains(card.translation) else { return false }
            words.insert(card.hanzi)
            translations.insert(card.translation)
            return true
        }
    }
}

/// Рекорд «Подбора» привязан к имени набора: при переименовании переезжает, при слиянии остаётся лучшее время.
enum MatchRecord {
    static func key(_ deck: String) -> String { "matchBest." + deck }

    static func move(from old: String, to new: String, _ defaults: UserDefaults = .standard) {
        let record = defaults.double(forKey: key(old)), existing = defaults.double(forKey: key(new))
        defaults.removeObject(forKey: key(old))
        guard record > 0 else { return }
        defaults.set(existing > 0 ? min(record, existing) : record, forKey: key(new))
    }
}
