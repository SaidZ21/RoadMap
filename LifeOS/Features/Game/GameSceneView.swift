import SwiftUI
import SwiftData
import SpriteKit

/// Экран забега. Координатор и сцена создаются один раз при появлении экрана.
struct GameSceneView: View {
    let run: EvolutionRun
    @Environment(\.modelContext) private var context
    @State private var coordinator: GameCoordinator?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let coordinator {
                GamePlayView(coordinator: coordinator)
            }
        }
        .onAppear {
            if coordinator == nil {
                coordinator = GameCoordinator(run: run, profile: GameProgressService.profile(context), context: context)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .bottom)
    }
}

private struct GamePlayView: View {
    let coordinator: GameCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmGiveUp = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                SpriteView(scene: coordinator.scene, preferredFramesPerSecond: 60)
                    .ignoresSafeArea()
                GameHUDView(coordinator: coordinator)
                overlay
            }
            .onAppear { coordinator.scene.bottomInset = geometry.safeAreaInsets.bottom }
            .onChange(of: geometry.safeAreaInsets.bottom) { _, inset in coordinator.scene.bottomInset = inset }
        }
        .animation(.easeOut(duration: 0.2), value: coordinator.phase)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { coordinator.suspend() }
        }
        .onDisappear { coordinator.suspend() }
        .confirmationDialog("Отступить из экспедиции?", isPresented: $confirmGiveUp, titleVisibility: .visible) {
            Button("Отступить", role: .destructive) { coordinator.giveUp() }
        } message: {
            Text("Забег закончится как поражение. Билет уже потрачен.")
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch coordinator.phase {
        case .playing:
            EmptyView()
        case .paused:
            dimmed { pauseCard }
        case .levelUp:
            dimmed { levelUpCard }
        case .finished:
            dimmed {
                if let summary = coordinator.summary {
                    GameResultView(summary: summary) { dismiss() }
                }
            }
        }
    }

    private func dimmed<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            content().padding(24)
        }
        .transition(.opacity)
    }

    private var pauseCard: some View {
        VStack(spacing: 14) {
            Text("Пауза").font(.title2.weight(.bold))
            Text("Волна \(coordinator.hud.wave) из \(coordinator.hud.totalWaves) · уровень \(coordinator.hud.level)")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { coordinator.resume() } label: {
                Text("Продолжить").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.sage)
            Button { dismiss() } label: {
                Text("Выйти в лагерь").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            Text("Экспедицию можно продолжить позже с начала текущей волны — билет повторно не тратится.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Отступить", role: .destructive) { confirmGiveUp = true }
                .font(.subheadline)
        }
        .padding(22)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var levelUpCard: some View {
        VStack(spacing: 12) {
            Text("Новый уровень!").font(.title2.weight(.heavy)).foregroundStyle(.white)
            Text("Выберите улучшение").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            ForEach(coordinator.options) { option in
                Button { coordinator.choose(option) } label: {
                    HStack(spacing: 14) {
                        Text(option.spec.emoji).font(.system(size: 36))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.spec.title).font(.headline).foregroundStyle(Color.primary)
                            Text(option.spec.detail).font(.footnote).foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Text("\(option.nextLevel)/\(option.spec.maxLevel)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.green.opacity(0.2), in: Capsule())
                            .foregroundStyle(.green)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 380)
    }
}
