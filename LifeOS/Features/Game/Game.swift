import SwiftUI
import SwiftData

/// Игровой прогресс: опыт даётся за честно прочитанные минуты и за повторённые карточки.
/// Стадии персонажа — игровая условность, а не научная шкала.
enum Game {
    struct Stage {
        let name: String
        let image: String
        let threshold: Int
        let reward: String
    }

    static let stages: [Stage] = [
        Stage(name: "Предок", image: "evolution_stage_01", threshold: 0, reward: "reward_stone"),
        Stage(name: "Первые шаги", image: "evolution_stage_02", threshold: 60, reward: "reward_stone"),
        Stage(name: "Собиратель", image: "evolution_stage_03", threshold: 180, reward: "reward_amber"),
        Stage(name: "Охотник", image: "evolution_stage_04", threshold: 420, reward: "reward_gold"),
        Stage(name: "Исследователь", image: "evolution_stage_05", threshold: 900, reward: "reward_amethyst"),
        Stage(name: "Человек", image: "evolution_stage_06", threshold: 1800, reward: "reward_trophy")
    ]
    static let stepsPerStage = 5

    private static let reviewsKey = "gameReviews"
    static var reviews: Int { UserDefaults.standard.integer(forKey: reviewsKey) }

    static func addReview() {
        UserDefaults.standard.set(reviews + 1, forKey: reviewsKey)
        let key = "gameReviews-" + Date().formatted(.iso8601.year().month().day())
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }

    static var reviewsToday: Int {
        UserDefaults.standard.integer(forKey: "gameReviews-" + Date().formatted(.iso8601.year().month().day()))
    }

    struct State {
        let xp: Int
        let stageIndex: Int
        /// Продвижение внутри стадии, 0…1.
        let stageProgress: Double
        let toNext: Int?

        var stage: Stage { Game.stages[stageIndex] }
        /// Номер шага на маршруте (0 — старт).
        var step: Int {
            min(stageIndex * Game.stepsPerStage + Int(stageProgress * Double(Game.stepsPerStage)),
                Game.stages.count * Game.stepsPerStage - 1)
        }
    }

    /// 1 минута честного чтения = 1 очко, 2 повторённые карточки = 1 очко.
    static func state(readingSeconds: Int, reviews: Int = Game.reviews) -> State {
        let xp = readingSeconds / 60 + reviews / 2
        let index = stages.lastIndex { xp >= $0.threshold } ?? 0
        guard index + 1 < stages.count else {
            return State(xp: xp, stageIndex: index, stageProgress: 1, toNext: nil)
        }
        let low = stages[index].threshold, high = stages[index + 1].threshold
        return State(xp: xp, stageIndex: index, stageProgress: Double(xp - low) / Double(high - low), toNext: high - xp)
    }

    /// Поза персонажа по состоянию дня (на последней стадии — отдельные картинки).
    static func pose(_ state: State, readToday: Bool, daysIdle: Int) -> String {
        guard state.stageIndex == stages.count - 1 else { return state.stage.image }
        if daysIdle >= 2 { return "human_sleep" }
        return readToday ? "human_happy" : "human_walk"
    }
}

/// Карточка персонажа на главном экране.
struct CharacterCard: View {
    let sessions: [ReadingSession]

    var body: some View {
        let seconds = sessions.map(\.seconds).reduce(0, +)
        let state = Game.state(readingSeconds: seconds)
        let today = ReadingStats.seconds(on: Date(), sessions)
        let lastDay = sessions.map(\.day).max()
        let idle = lastDay.map { Calendar.current.dateComponents([.day], from: $0.startOfDay, to: Date().startOfDay).day ?? 0 } ?? 0
        HStack(spacing: 14) {
            Image(Game.pose(state, readToday: today > 0 || Game.reviewsToday > 0, daysIdle: idle))
                .resizable().scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Стадия \(state.stageIndex + 1) из \(Game.stages.count)".uppercased())
                    .font(.caption.weight(.bold)).foregroundStyle(Brand.cream.opacity(0.7))
                Text(state.stage.name).font(.title2.weight(.semibold)).fontDesign(.serif).foregroundStyle(Brand.cream)
                ProgressBar(progress: state.stageProgress, color: Brand.accent, height: 6)
                Text(state.toNext.map { "До следующей стадии: \($0) очк." } ?? "Маршрут пройден")
                    .font(.caption).foregroundStyle(Brand.cream.opacity(0.8))
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Brand.cream.opacity(0.5))
        }
        .heroCard(padding: 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Маршрут: стадия \(state.stage.name), \(state.xp) очков")
    }
}

/// Маршрут: извилистая тропа с отметками, персонаж стоит на текущей.
struct RouteView: View {
    @Query private var sessions: [ReadingSession]

    private let rowHeight: CGFloat = 76
    private let pattern: [CGFloat] = [0.22, 0.5, 0.78, 0.5]

    var body: some View {
        let seconds = sessions.map(\.seconds).reduce(0, +)
        let state = Game.state(readingSeconds: seconds)
        let total = Game.stages.count * Game.stepsPerStage
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    summary(state, minutes: seconds / 60)
                    GeometryReader { geo in
                        let width = geo.size.width
                        // Тропа идёт снизу вверх: старт внизу, цель наверху.
                        let points = (0..<total).map { step -> CGPoint in
                            CGPoint(x: width * pattern[step % pattern.count], y: CGFloat(total - 1 - step) * rowHeight + rowHeight / 2)
                        }
                        ZStack(alignment: .topLeading) {
                            Path { path in
                                path.move(to: points[0])
                                for point in points.dropFirst() { path.addLine(to: point) }
                            }
                            .stroke(Color.cardStroke, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round, dash: [2, 12]))
                            Path { path in
                                path.move(to: points[0])
                                for point in points.prefix(state.step + 1).dropFirst() { path.addLine(to: point) }
                            }
                            .stroke(Brand.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))

                            ForEach(0..<total, id: \.self) { step in
                                let isStageStart = step % Game.stepsPerStage == 0
                                let stage = Game.stages[step / Game.stepsPerStage]
                                let reached = step <= state.step
                                ZStack {
                                    Circle().fill(reached ? Brand.accent : Color.card)
                                        .frame(width: isStageStart ? 26 : 16, height: isStageStart ? 26 : 16)
                                        .overlay { Circle().strokeBorder(reached ? Brand.accent : Color.cardStroke, lineWidth: 2) }
                                    if isStageStart {
                                        HStack(spacing: 6) {
                                            Image(stage.reward).resizable().scaledToFit().frame(width: 26, height: 26)
                                                .opacity(reached ? 1 : 0.35)
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(stage.name).font(.caption.weight(.semibold))
                                                Text("\(stage.threshold) очк.").font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                        .fixedSize()
                                        .offset(x: points[step].x > width / 2 ? -86 : 86)
                                    }
                                }
                                .position(points[step])
                                .id(step)
                            }
                            Image(state.stage.image)
                                .resizable().scaledToFit()
                                .frame(width: 84, height: 84)
                                .position(x: points[state.step].x, y: points[state.step].y - 46)
                                .accessibilityLabel("Персонаж: \(state.stage.name)")
                        }
                    }
                    .frame(height: CGFloat(total) * rowHeight)
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .onAppear { proxy.scrollTo(state.step, anchor: .center) }
        }
        .background { AppBackground() }
        .navigationTitle("Маршрут")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ state: Game.State, minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                stat("\(state.xp)", "очков")
                stat("\(minutes)", "мин чтения")
                stat("\(Game.reviews)", "карточек")
            }
            Text("Очки даются за честно прочитанные минуты (1 минута — 1 очко) и за повторение слов (2 карточки — 1 очко). Пролистанный текст не засчитывается.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
