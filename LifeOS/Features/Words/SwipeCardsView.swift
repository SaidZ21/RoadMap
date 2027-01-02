import SwiftUI
import SwiftData

/// Карточки как в Quizlet: нажатие переворачивает, свайп вправо — «знаю», влево — «ещё учу».
/// Ответ записывается в интервальное повторение карточки (`WordCard.answer`), как и в других тренировках.
struct SwipeCardsView: View {
    let title: String
    let cards: [WordCard]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("swipeShuffle") private var shuffle = true
    @AppStorage("swipeTranslationFirst") private var translationFirst = false
    @AppStorage("swipePinyinOnFront") private var pinyinOnFront = false
    @AppStorage("swipeAutoSpeak") private var autoSpeak = false

    @State private var deck: [WordCard] = []
    @State private var index = 0
    @State private var flipped = false
    @State private var drag: CGSize = .zero
    @State private var known: [WordCard] = []
    @State private var learning: [WordCard] = []
    @State private var history: [Step] = []
    @State private var finished = false
    @State private var prepared = false
    /// Карточка, которая сейчас улетает с экрана: на неё уже ответили, второе нажатие не засчитывается.
    @State private var leaving: UUID?

    private struct Step {
        let card: WordCard
        let wasKnown: Bool
        let box: Int
        let dueAt: Date
        let reviews: Int
        let lapses: Int
    }

    private var current: WordCard? { deck.indices.contains(index) ? deck[index] : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if finished {
                    SwipeResultView(known: known.count, learning: learning.count,
                                    onRepeat: learning.isEmpty ? nil : { start(with: learning) },
                                    onRestart: { start(with: cards) },
                                    onClose: { dismiss() })
                } else if let card = current {
                    counters
                    stack(card)
                    controls
                } else {
                    EmptyStateView(symbol: "rectangle.on.rectangle.angled", title: "Нет слов", message: "Добавьте слова в набор.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background { AppBackground() }
            .navigationTitle(finished ? title : "\(min(index + 1, deck.count)) / \(deck.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
                }
                ToolbarItem(placement: .topBarTrailing) { settings }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                start(with: cards)
                if UserDefaults.standard.bool(forKey: "demoFlip") { flipped = true }
            }
        }
    }

    // MARK: Экран

    private var counters: some View {
        VStack(spacing: 10) {
            ProgressBar(progress: deck.isEmpty ? 0 : Double(index) / Double(deck.count), color: Brand.accent, height: 6)
            HStack {
                badge(learning.count, Brand.accent)
                Text("Учу").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text("Знаю").font(.subheadline).foregroundStyle(.secondary)
                badge(known.count, Brand.sage)
            }
        }
        .padding(.top, 6)
    }

    private func badge(_ value: Int, _ color: Color) -> some View {
        Text("\(value)")
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(color)
            .frame(minWidth: 32)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func stack(_ card: WordCard) -> some View {
        ZStack {
            if index + 1 < deck.count {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.card)
                    .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1) }
                    .scaleEffect(0.94)
                    .offset(y: 14)
            }
            SwipeCardFace(card: card, flipped: flipped, translationFirst: translationFirst,
                          pinyinOnFront: pinyinOnFront, drag: drag)
                .id(card.uid)
                .offset(x: drag.width, y: drag.height * 0.2)
                .rotationEffect(.degrees(Double(drag.width) / 22))
                .gesture(swipe)
                .onTapGesture { withAnimation(.spring(duration: 0.45)) { flipped.toggle() } }
        }
        .frame(maxHeight: .infinity)
    }

    private var swipe: some Gesture {
        DragGesture()
            .onChanged { drag = $0.translation }
            .onEnded { value in
                let x = value.translation.width + value.predictedEndTranslation.width * 0.25
                if abs(x) > 120 {
                    answer(known: x > 0)
                } else {
                    withAnimation(.spring(duration: 0.35)) { drag = .zero }
                }
            }
    }

    private var controls: some View {
        HStack {
            round("xmark", Brand.accent, "Ещё учу") { answer(known: false) }
            Spacer()
            Button { undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.title3.weight(.semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.card, in: Circle())
                    .overlay { Circle().strokeBorder(Color.cardStroke, lineWidth: 1) }
            }
            .disabled(history.isEmpty)
            .accessibilityLabel("Отменить")
            Spacer()
            round("checkmark", Brand.sage, "Знаю") { answer(known: true) }
        }
        .padding(.horizontal, 24)
    }

    private func round(_ symbol: String, _ color: Color, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 68, height: 68)
                .background(color.opacity(0.15), in: Circle())
        }
        .accessibilityLabel(label)
    }

    private var settings: some View {
        Menu {
            Toggle("Перемешать", systemImage: "shuffle", isOn: $shuffle)
            Toggle("Сначала перевод", systemImage: "arrow.left.arrow.right", isOn: $translationFirst)
            Toggle("Пиньинь на лицевой стороне", systemImage: "textformat", isOn: $pinyinOnFront)
            Toggle("Озвучивать автоматически", systemImage: "speaker.wave.2", isOn: $autoSpeak)
            Divider()
            Button("Начать заново", systemImage: "arrow.counterclockwise") { start(with: cards) }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .accessibilityLabel("Настройки карточек")
    }

    // MARK: Логика

    private func start(with list: [WordCard]) {
        deck = shuffle ? list.shuffled() : list
        index = 0
        flipped = false
        drag = .zero
        known = []
        learning = []
        history = []
        finished = false
        leaving = nil
        speak()
    }

    private func answer(known isKnown: Bool) {
        guard let card = current, leaving == nil else { return }
        leaving = card.uid
        history.append(Step(card: card, wasKnown: isKnown, box: card.box, dueAt: card.dueAt,
                            reviews: card.reviews, lapses: card.lapses))
        card.answer(correct: isKnown)
        ReviewLog.add()
        context.saveOrReport()
        if isKnown { known.append(card); Haptics.success() } else { learning.append(card); Haptics.tap() }
        withAnimation(.easeIn(duration: 0.2)) {
            drag = CGSize(width: isKnown ? 600 : -600, height: 0)
        } completion: {
            // За это время колоду могли начать заново.
            if leaving == card.uid { showNext() }
        }
    }

    private func showNext() {
        leaving = nil
        drag = .zero
        flipped = false
        withAnimation(.spring(duration: 0.35)) { index += 1 }
        if index >= deck.count {
            withAnimation(.spring(duration: 0.4)) { finished = true }
        } else {
            speak()
        }
    }

    private func undo() {
        guard leaving == nil, let step = history.popLast() else { return }
        step.card.box = step.box
        step.card.dueAt = step.dueAt
        step.card.reviews = step.reviews
        step.card.lapses = step.lapses
        ReviewLog.undo()
        context.saveOrReport()
        if step.wasKnown { known.removeAll { $0 == step.card } } else { learning.removeAll { $0 == step.card } }
        flipped = false
        withAnimation(.spring(duration: 0.35)) { index = max(index - 1, 0) }
    }

    private func speak() {
        guard autoSpeak, !translationFirst, let card = current else { return }
        Speaker.shared.speak(card.hanzi, card.language)
    }
}

private struct SwipeCardFace: View {
    let card: WordCard
    let flipped: Bool
    let translationFirst: Bool
    let pinyinOnFront: Bool
    let drag: CGSize

    var body: some View {
        ZStack {
            side(front: true).opacity(flipped ? 0 : 1)
            side(front: false).opacity(flipped ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
        }
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .overlay(alignment: .top) { label }
    }

    private func side(front: Bool) -> some View {
        let showWord = front != translationFirst
        return VStack(spacing: 14) {
            HStack {
                Text(showWord ? "Слово" : "Перевод")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Spacer()
                Button { Speaker.shared.speak(card.hanzi, card.language) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .font(.title3)
                    .foregroundStyle(Brand.accent)
                    .accessibilityLabel("Произнести")
            }
            Spacer()
            if showWord {
                Text(card.hanzi)
                    .font(.system(size: card.hanzi.count > 6 ? 40 : 64, weight: .medium))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                if pinyinOnFront || !front, !card.pinyin.isEmpty {
                    Text(card.pinyin).font(.title2).foregroundStyle(Brand.accent)
                }
            } else {
                Text(card.translation)
                    .font(.system(size: card.translation.count > 30 ? 24 : 32, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                if !front, !card.pinyin.isEmpty {
                    Text("\(card.hanzi) · \(card.pinyin)").font(.title3).foregroundStyle(Brand.accent)
                }
                if !card.example.isEmpty {
                    Text(card.example).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            Spacer()
            Text("Нажмите, чтобы перевернуть").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.card)
        }
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1) }
    }

    @ViewBuilder
    private var label: some View {
        if abs(drag.width) > 20 {
            let isKnown = drag.width > 0
            Text(isKnown ? "ЗНАЮ" : "ЕЩЁ УЧУ")
                .font(.headline.weight(.heavy))
                .foregroundStyle(isKnown ? Brand.sage : Brand.accent)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background((isKnown ? Brand.sage : Brand.accent).opacity(0.15), in: Capsule())
                .opacity(min(Double(abs(drag.width)) / 120, 1))
                .padding(.top, 60)
        }
    }
}

private struct SwipeResultView: View {
    let known: Int
    let learning: Int
    let onRepeat: (() -> Void)?
    let onRestart: () -> Void
    let onClose: () -> Void

    var body: some View {
        let share = Double(known) / Double(max(known + learning, 1))
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                ProgressRing(progress: share, color: Brand.sage, lineWidth: 14)
                VStack(spacing: 2) {
                    Text("\(Int((share * 100).rounded()))%").font(.largeTitle.weight(.bold).monospacedDigit())
                    Text("знаю").foregroundStyle(.secondary)
                }
            }
            .frame(width: 170, height: 170)
            Text(learning == 0 ? "Все слова знакомы!" : "Хороший результат").font(.title2.weight(.bold))
            HStack(spacing: 30) {
                VStack { Text("\(known)").font(.title.weight(.semibold)).foregroundStyle(Brand.sage); Text("Знаю").foregroundStyle(.secondary) }
                VStack { Text("\(learning)").font(.title.weight(.semibold)).foregroundStyle(Brand.accent); Text("Учу").foregroundStyle(.secondary) }
            }
            Spacer()
            VStack(spacing: 10) {
                if let onRepeat {
                    Button("Повторить «Учу» (\(learning))", action: onRepeat).buttonStyle(GradientButtonStyle())
                }
                Button(action: onRestart) { Text("Начать заново").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).controlSize(.large)
                Button("Готово", action: onClose).padding(.top, 4)
            }
        }
    }
}
