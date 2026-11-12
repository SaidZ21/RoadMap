import SwiftUI
import SwiftData

/// Хаб Evolution: персонаж, билеты, старт и продолжение экспедиции, лагерь, последние результаты.
/// Вход в хаб билеты не тратит — билет списывается только при старте нового забега.
struct GameHubView: View {
    @Environment(\.modelContext) fileprivate var context
    @Query private var records: [ReadingUnitRecord]
    @Query(sort: \EvolutionRun.startedAt, order: .reverse) private var runs: [EvolutionRun]
    @Query(sort: \EvolutionProfile.createdAt) private var profiles: [EvolutionProfile]
    @AppStorage(GameAudio.settingKey) private var soundOn = true
    @State fileprivate var playing: EvolutionRun?

    private var tickets: Int { records.filter(\.isTicket).count }
    private var activeRun: EvolutionRun? { runs.first(where: \.isActive) }
    private var finishedRuns: [EvolutionRun] { runs.filter { !$0.isActive } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let profile = profiles.first {
                    hero(profile)
                    expeditionCard
                    CampView(profile: profile)
                    if !finishedRuns.isEmpty { history }
                    Toggle("Звук в игре", isOn: $soundOn).card()
                    Text("Первые \(GameTicketService.trialTickets) билетов — пробные. Дальше билеты даёт чтение: дочитайте главу в библиотеке и нажмите «Завершить главу». Один билет — одна экспедиция. Билеты не сгорают.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .background { AppBackground() }
        .navigationTitle("Evolution")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = GameProgressService.profile(context)
            GameTicketService.grantTrialTickets(context)
            #if DEBUG
            startDemoRunIfAsked()
            #endif
        }
        .fullScreenCover(item: $playing) { run in
            GameSceneView(run: run)
        }
    }

    // MARK: Секции

    private func hero(_ profile: EvolutionProfile) -> some View {
        let stage = EvolutionStage.of(profile.evolutionStage)
        return VStack(spacing: 10) {
            Image(stage.image)
                .resizable().scaledToFit()
                .frame(height: 132)
                .accessibilityHidden(true)
            Text("Wild World").font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(Brand.cream.opacity(0.7))
            Text(stage.title).font(.title2.weight(.semibold)).fontDesign(.serif)
            Text(stage.detail).font(.footnote).multilineTextAlignment(.center).opacity(0.85)

            if let next = GameProgressService.nextStage(profile) {
                VStack(spacing: 6) {
                    ProgressBar(progress: Double(profile.experience) / Double(max(next.requiredExperience, 1)),
                                color: Brand.accent, height: 6)
                    Text("Опыт \(min(profile.experience, next.requiredExperience)) / \(next.requiredExperience) до стадии «\(next.title)»")
                        .font(.caption.monospacedDigit()).opacity(0.85)
                }
                .padding(.top, 4)
                if GameProgressService.canEvolve(profile) {
                    Button {
                        if GameProgressService.evolve(profile, context) { Haptics.success() }
                    } label: {
                        Label("Эволюционировать: \(next.title)", systemImage: "sparkles")
                            .font(.subheadline.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Brand.accent)
                }
            } else {
                Text("Опыт: \(profile.experience)").font(.caption.monospacedDigit()).opacity(0.85)
            }
        }
        .foregroundStyle(Brand.cream)
        .frame(maxWidth: .infinity)
        .heroCard()
        .padding(.top, 8)
    }

    private var expeditionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Билеты", systemImage: "ticket.fill").font(.headline)
                Spacer()
                Text("\(tickets)").font(.title2.weight(.heavy).monospacedDigit())
                    .foregroundStyle(tickets > 0 ? Brand.accent : Color.secondary)
            }
            if activeRun != nil {
                startButton("Продолжить экспедицию", symbol: "play.fill")
                Text("Экспедиция продолжится с начала волны, на которой вы остановились.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if tickets > 0 {
                startButton("Начать экспедицию · 1 билет", symbol: "figure.walk")
                Text("Восемь волн и тираннозавр в финале, примерно 6–7 минут.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Прочитайте главу, чтобы открыть экспедицию.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func startButton(_ title: String, symbol: String) -> some View {
        Button {
            playing = GameTicketService.startRun(context)
        } label: {
            Label(title, systemImage: symbol).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(Brand.sage)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Последние экспедиции")
            VStack(spacing: 12) {
                ForEach(finishedRuns.prefix(5)) { run in
                    HStack(spacing: 12) {
                        Text(run.result == .victory ? "🏆" : "🦴").font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(run.result.title) · волна \(run.waveReached)")
                                .font(.subheadline.weight(.medium))
                            Text("\((run.finishedAt ?? run.startedAt).relativeDay) · \(GameResultView.clock(run.durationSeconds)) · побеждено \(run.enemiesDefeated)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("+\(run.experienceEarned) оп.").font(.caption.weight(.semibold).monospacedDigit())
                            Text("+\(run.resourcesEarned) 🍖").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .card()
        }
    }
}

#if DEBUG
extension GameHubView {
    /// Только для автоматических скриншотов: `-demoRun YES` выдаёт билет и сразу начинает забег,
    /// `-demoWave N` ставит контрольную точку на волне N с несколькими улучшениями.
    fileprivate func startDemoRunIfAsked() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "demoRun"), playing == nil else { return }
        if GameTicketService.activeRun(context) == nil {
            let unit = ReadingUnit(key: "demo:" + UUID().uuidString, title: "Демо-глава", source: .epubTOC, start: 0, end: 0, weight: 1)
            let record = GameTicketService.record(bookUID: UUID(), bookTitle: "Демо", unit: unit, context)
            GameTicketService.complete(record, context)
        }
        guard let run = GameTicketService.startRun(context) else { return }
        let wave = defaults.integer(forKey: "demoWave")
        if wave > 0 {
            var snapshot = RunSnapshot()
            snapshot.wave = wave - 1
            snapshot.health = 90
            snapshot.level = 9
            snapshot.elapsed = Double(wave - 1) * 38
            snapshot.upgrades = ["damage": 2, "multishot": 1, "orbit": 2, "aura": 2, "pierce": 1]
            GameProgressService.saveCheckpoint(snapshot, run: run, context)
        }
        playing = run
    }
}
#endif

/// Вход в игру из экранов основной базы: подставляет хранилище игры.
struct EvolutionEntry: View {
    var body: some View {
        if let store = AppStores.evolution {
            GameHubView().modelContainer(store)
        } else {
            EmptyStateView(symbol: "exclamationmark.triangle", title: "Игра недоступна",
                           message: "Не удалось открыть хранилище игры.")
        }
    }
}

/// Карточка на экране «Сегодня»: билеты, активная экспедиция или подсказка прочитать главу.
/// Профиль игры она не создаёт.
struct EvolutionTodayCard: View {
    @Query private var records: [ReadingUnitRecord]
    @Query private var runs: [EvolutionRun]

    var body: some View {
        let tickets = records.filter(\.isTicket).count
        let hasActiveRun = runs.contains(where: \.isActive)
        NavigationLink {
            EvolutionEntry()
        } label: {
            HStack(spacing: 14) {
                Text("🦖")
                    .font(.system(size: 30))
                    .frame(width: 52, height: 52)
                    .background(Brand.sage.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Evolution").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    Group {
                        if hasActiveRun {
                            Text("Продолжить экспедицию")
                        } else if tickets > 0 {
                            Text("Билетов: \(tickets) · Экспедиция")
                        } else {
                            Text("Прочитайте главу, чтобы открыть экспедицию")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(hasActiveRun || tickets > 0 ? Brand.accent : Color.secondary)
                    .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}
