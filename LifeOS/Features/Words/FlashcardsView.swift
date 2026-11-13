import SwiftUI
import SwiftData

/// Режим «Карточки»: нажатие переворачивает, свайп вправо — «знаю», влево — «ещё учу».
struct FlashcardsView: View {
    let set: StudySet
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("flashcardsShuffle") private var shuffle = false
    @AppStorage("flashcardsDefinitionFirst") private var definitionFirst = false
    @AppStorage("flashcardsAutoSpeak") private var autoSpeak = false

    @State private var deck: [Flashcard] = []
    @State private var index = 0
    @State private var flipped = false
    @State private var drag: CGSize = .zero
    @State private var known: [Flashcard] = []
    @State private var learning: [Flashcard] = []
    @State private var history: [Step] = []
    @State private var startedAt = Date()
    @State private var finished = false
    @State private var prepared = false

    private struct Step {
        let card: Flashcard
        let wasKnown: Bool
        let level: Int
        let reviews: Int
        let lapses: Int
        let lastReviewedAt: Date?
    }

    private var current: Flashcard? { index < deck.count ? deck[index] : nil }
    private var accent: Color { Palette.color(set.colorKey) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if finished {
                    FlashcardsResultView(known: known.count, learning: learning.count,
                                         onRepeatLearning: learning.isEmpty ? nil : { start(with: learning) },
                                         onRestart: { start(with: set.cardList) },
                                         onClose: { dismiss() })
                } else if let card = current {
                    counters
                    cardStack(card)
                    controls
                } else {
                    EmptyStateView(symbol: "rectangle.on.rectangle.angled", title: "Нет карточек", message: "Добавьте слова в набор.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.screen.ignoresSafeArea())
            .navigationTitle(finished ? set.displayTitle : "\(min(index + 1, deck.count)) / \(deck.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { finish(close: true) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Закрыть")
                }
                ToolbarItem(placement: .topBarTrailing) { settingsMenu }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                start(with: set.cardList)
                if DemoMode.screen == "flip" { flipped = true }
            }
        }
    }

    // MARK: Части экрана

    private var counters: some View {
        VStack(spacing: 10) {
            ProgressBar(progress: deck.isEmpty ? 0 : Double(index) / Double(deck.count), color: accent)
            HStack {
                counter(learning.count, "Учу", .orange, alignment: .leading)
                Spacer()
                counter(known.count, "Знаю", .green, alignment: .trailing)
            }
        }
        .padding(.top, 6)
    }

    private func counter(_ value: Int, _ title: String, _ color: Color, alignment: HorizontalAlignment) -> some View {
        HStack(spacing: 6) {
            if alignment == .trailing { Text(title).font(.subheadline).foregroundStyle(.secondary) }
            Text("\(value)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(color)
                .frame(minWidth: 30)
                .padding(.vertical, 4)
                .background(color.opacity(0.14), in: Capsule())
            if alignment == .leading { Text(title).font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    private func cardStack(_ card: Flashcard) -> some View {
        ZStack {
            if index + 1 < deck.count {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.card)
                    .scaleEffect(0.94)
                    .offset(y: 14)
                    .opacity(0.7)
            }
            FlipCard(card: card, set: set, flipped: flipped, definitionFirst: definitionFirst, drag: drag)
                .id(card.uid)
                .offset(x: drag.width, y: drag.height * 0.2)
                .rotationEffect(.degrees(Double(drag.width) / 22))
                .gesture(swipe)
                .onTapGesture {
                    withAnimation(.spring(duration: 0.45)) { flipped.toggle() }
                }
                .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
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
        HStack(spacing: 0) {
            roundButton("xmark", .orange, "Ещё учу") { answer(known: false) }
            Spacer()
            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.title3.weight(.semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.card, in: Circle())
            }
            .disabled(history.isEmpty)
            .accessibilityLabel("Отменить")
            Spacer()
            roundButton("checkmark", .green, "Знаю") { answer(known: true) }
        }
        .padding(.horizontal, 24)
    }

    private func roundButton(_ symbol: String, _ color: Color, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 68, height: 68)
                .background(color.opacity(0.15), in: Circle())
        }
        .accessibilityLabel(label)
    }

    private var settingsMenu: some View {
        Menu {
            Toggle("Перемешать", systemImage: "shuffle", isOn: $shuffle)
            Toggle("Сначала перевод", systemImage: "arrow.left.arrow.right", isOn: $definitionFirst)
            Toggle("Озвучивать автоматически", systemImage: "speaker.wave.2", isOn: $autoSpeak)
            Divider()
            Button("Начать заново", systemImage: "arrow.counterclockwise") { start(with: set.cardList) }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .onChange(of: shuffle) { _, _ in start(with: set.cardList) }
    }

    // MARK: Логика

    private func start(with cards: [Flashcard]) {
        deck = shuffle ? cards.shuffled() : cards
        index = 0
        flipped = false
        drag = .zero
        known = []
        learning = []
        history = []
        startedAt = Date()
        finished = false
        speakCurrent()
    }

    private func answer(known isKnown: Bool) {
        guard let card = current else { return }
        history.append(Step(card: card, wasKnown: isKnown, level: card.level, reviews: card.reviews,
                            lapses: card.lapses, lastReviewedAt: card.lastReviewedAt))
        card.mark(known: isKnown)
        if isKnown { known.append(card) } else { learning.append(card) }
        if isKnown { Haptics.success() } else { Haptics.tap() }
        withAnimation(.easeIn(duration: 0.2)) {
            drag = CGSize(width: isKnown ? 600 : -600, height: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            drag = .zero
            flipped = false
            withAnimation(.spring(duration: 0.35)) { index += 1 }
            if index >= deck.count { finish(close: false) } else { speakCurrent() }
        }
    }

    private func undo() {
        guard let step = history.popLast() else { return }
        step.card.level = step.level
        step.card.reviews = step.reviews
        step.card.lapses = step.lapses
        step.card.lastReviewedAt = step.lastReviewedAt
        if step.wasKnown { known.removeAll { $0 == step.card } } else { learning.removeAll { $0 == step.card } }
        flipped = false
        withAnimation(.spring(duration: 0.35)) { index = max(index - 1, 0) }
    }

    private func finish(close: Bool) {
        let seen = known.count + learning.count
        if seen > 0 {
            set.lastStudiedAt = Date()
            context.insert(StudyLog(mode: .flashcards, setID: set.uid, seen: seen, correct: known.count,
                                    seconds: Int(Date().timeIntervalSince(startedAt))))
        }
        if close {
            dismiss()
        } else {
            withAnimation(.spring(duration: 0.4)) { finished = true }
        }
    }

    private func speakCurrent() {
        guard autoSpeak, let card = current else { return }
        if definitionFirst {
            SpeechService.shared.speak(card.definition, language: set.definitionLanguage)
        } else {
            SpeechService.shared.speak(card.term, language: set.termLanguage)
        }
    }
}

/// Двусторонняя карточка с 3D-переворотом.
private struct FlipCard: View {
    let card: Flashcard
    let set: StudySet
    let flipped: Bool
    let definitionFirst: Bool
    let drag: CGSize

    var body: some View {
        ZStack {
            face(isFront: true)
                .opacity(flipped ? 0 : 1)
            face(isFront: false)
                .opacity(flipped ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
        }
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .overlay(alignment: .top) { swipeBadge }
    }

    private func face(isFront: Bool) -> some View {
        let showTerm = isFront != definitionFirst
        return VStack(spacing: 14) {
            HStack {
                Text(showTerm ? "Термин" : "Определение")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Button {
                    card.isStarred.toggle()
                } label: {
                    Image(systemName: card.isStarred ? "star.fill" : "star")
                        .foregroundStyle(card.isStarred ? Color.yellow : Color.secondary)
                }
                Button {
                    if showTerm {
                        SpeechService.shared.speak(card.term, language: set.termLanguage)
                    } else {
                        SpeechService.shared.speak(card.definition, language: set.definitionLanguage)
                    }
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                }
                .accessibilityLabel("Озвучить")
            }
            .font(.title3)
            Spacer()
            if showTerm {
                Text(card.term)
                    .font(.system(size: card.term.count > 12 ? 34 : 54, weight: .medium))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                if !card.transcription.isEmpty {
                    Text(card.transcription).font(.title2).foregroundStyle(.secondary)
                }
            } else {
                Text(card.definition)
                    .font(.system(size: card.definition.count > 30 ? 24 : 32, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                if !card.example.isEmpty {
                    Text(card.example).font(.body).italic().foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            Spacer()
            Text("Нажмите, чтобы перевернуть")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.card)
                .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
        )
    }

    @ViewBuilder
    private var swipeBadge: some View {
        let x = drag.width
        if abs(x) > 20 {
            let isKnown = x > 0
            Text(isKnown ? "ЗНАЮ" : "ЕЩЁ УЧУ")
                .font(.headline.weight(.heavy))
                .foregroundStyle(isKnown ? Color.green : Color.orange)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background((isKnown ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                .opacity(min(Double(abs(x)) / 120, 1))
                .padding(.top, 60)
        }
    }
}

private struct FlashcardsResultView: View {
    let known: Int
    let learning: Int
    let onRepeatLearning: (() -> Void)?
    let onRestart: () -> Void
    let onClose: () -> Void

    var body: some View {
        let total = max(known + learning, 1)
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                ProgressRing(progress: Double(known) / Double(total), color: .green, lineWidth: 14)
                VStack(spacing: 2) {
                    Text("\(Int((Double(known) / Double(total) * 100).rounded()))%").font(.largeTitle.weight(.bold).monospacedDigit())
                    Text("знаю").foregroundStyle(.secondary)
                }
            }
            .frame(width: 170, height: 170)
            Text(learning == 0 ? "Отлично! Все карточки выучены" : "Хороший результат!").font(.title2.weight(.bold))
            HStack(spacing: 30) {
                VStack { Text("\(known)").font(.title.weight(.semibold)).foregroundStyle(.green); Text("Знаю").foregroundStyle(.secondary) }
                VStack { Text("\(learning)").font(.title.weight(.semibold)).foregroundStyle(.orange); Text("Учу").foregroundStyle(.secondary) }
            }
            Spacer()
            VStack(spacing: 10) {
                if let onRepeatLearning {
                    Button(action: onRepeatLearning) {
                        Text("Повторить «Учу» (\(learning))").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(action: onRestart) {
                    Text("Начать заново").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                Button("Готово", action: onClose).padding(.top, 4)
            }
            .buttonBorderShape(.roundedRectangle(radius: 16))
        }
    }
}
