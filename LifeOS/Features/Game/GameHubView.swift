import SwiftUI
import SwiftData

/// Хаб Evolution: персонаж, билеты, старт и продолжение экспедиции, лагерь, последние результаты.
/// Вход в хаб билеты не тратит — билет списывается только при старте нового забега.
struct GameHubView: View {
    @Environment(\.modelContext) private var context
    @Query private var records: [ReadingUnitRecord]
    @Query(sort: \EvolutionRun.startedAt, order: .reverse) private var runs: [EvolutionRun]
    @Query(sort: \EvolutionProfile.createdAt) private var profiles: [EvolutionProfile]
    @AppStorage(GameAudio.settingKey) private var soundOn = true
    @State private var playing: EvolutionRun?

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
                    Text("Билеты выдаются за чтение: дочитайте главу в библиотеке и нажмите «Завершить главу». Один билет — одна экспедиция. Билеты не сгорают.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .background(Color.screen.ignoresSafeArea())
        .navigationTitle("Evolution")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { _ = GameProgressService.profile(context) }
        .fullScreenCover(item: $playing) { run in
            GameSceneView(run: run)
        }
    }

    // MARK: Секции

    private func hero(_ profile: EvolutionProfile) -> some View {
        let stage = EvolutionStage.of(profile.evolutionStage)
        return VStack(spacing: 12) {
            ZStack {
                Text("🌴").font(.system(size: 54)).offset(x: -96, y: 6).opacity(0.9)
                Text("🌿").font(.system(size: 34)).offset(x: 92, y: 30).opacity(0.9)
                Text("🌋").font(.system(size: 44)).offset(x: 100, y: -22).opacity(0.75)
                Circle().fill(.white.opacity(0.16)).frame(width: 128, height: 128)
                Text(stage.emoji).font(.system(size: 84))
            }
            .frame(height: 136)
            .accessibilityHidden(true)

            Text("Wild World").font(.caption.weight(.heavy)).textCase(.uppercase).tracking(2).opacity(0.7)
            Text(stage.title).font(.title2.weight(.heavy))
            Text(stage.detail).font(.footnote).multilineTextAlignment(.center).opacity(0.85)

            if let next = GameProgressService.nextStage(profile) {
                VStack(spacing: 6) {
                    ProgressBar(progress: Double(profile.experience) / Double(max(next.requiredExperience, 1)), color: .yellow)
                    Text("Опыт \(min(profile.experience, next.requiredExperience)) / \(next.requiredExperience) до стадии «\(next.title)»")
                        .font(.caption.monospacedDigit()).opacity(0.85)
                }
                if GameProgressService.canEvolve(profile) {
                    Button {
                        if GameProgressService.evolve(profile, context) { Haptics.success() }
                    } label: {
                        Label("Эволюционировать: \(next.emoji) \(next.title)", systemImage: "sparkles")
                            .font(.subheadline.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(.yellow)
                    .foregroundStyle(.black)
                }
            } else {
                Text("Опыт: \(profile.experience)").font(.caption.monospacedDigit()).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [Color(red: 0.07, green: 0.36, blue: 0.2), Color(red: 0.16, green: 0.55, blue: 0.3),
                                    Color(red: 0.55, green: 0.62, blue: 0.2)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.top, 8)
    }

    private var expeditionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Билеты", systemImage: "ticket.fill").font(.headline)
                Spacer()
                Text("\(tickets)").font(.title2.weight(.heavy).monospacedDigit())
                    .foregroundStyle(tickets > 0 ? Color.green : Color.secondary)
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
        .tint(.green)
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

/// Карточка на экране «Сегодня»: билеты, активная экспедиция или подсказка прочитать главу.
/// Профиль игры она не создаёт.
struct EvolutionTodayCard: View {
    @Query private var records: [ReadingUnitRecord]
    @Query private var runs: [EvolutionRun]

    var body: some View {
        let tickets = records.filter(\.isTicket).count
        let hasActiveRun = runs.contains(where: \.isActive)
        NavigationLink {
            GameHubView()
        } label: {
            HStack(spacing: 14) {
                Text("🦖")
                    .font(.system(size: 30))
                    .frame(width: 52, height: 52)
                    .background(Color.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                    .foregroundStyle(hasActiveRun || tickets > 0 ? Color.green : Color.secondary)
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
