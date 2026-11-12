import SwiftUI
import SwiftData

/// Связывает сцену SpriteKit с интерфейсом SwiftUI и базой: состояние экрана забега,
/// контрольные точки, завершение с начислением наград.
@MainActor
@Observable
final class GameCoordinator {
    enum Phase: Equatable {
        case playing, paused, levelUp, finished
    }

    private(set) var phase = Phase.playing
    private(set) var hud = GameHUDState()
    private(set) var options: [UpgradeOption] = []
    private(set) var banner: String?
    private(set) var summary: RunSummary?

    @ObservationIgnored let scene: GameScene
    @ObservationIgnored private let run: EvolutionRun
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var bannerTask: Task<Void, Never>?

    init(run: EvolutionRun, profile: EvolutionProfile, context: ModelContext) {
        self.run = run
        self.context = context
        scene = GameScene(loadout: GameProgressService.loadout(for: run, profile: profile))
        scene.coordinator = self
        if !run.isActive {
            summary = GameProgressService.summary(of: run)
            phase = .finished
        }
    }

    // MARK: Действия игрока

    func pause() {
        guard phase == .playing else { return }
        phase = .paused
        scene.setRunning(false)
        checkpoint()
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .playing
        scene.setRunning(true)
    }

    func choose(_ option: UpgradeOption) {
        guard phase == .levelUp else { return }
        phase = .playing
        options = []
        // Сцена может сразу предложить следующий выбор, если уровней накопилось несколько.
        scene.apply(option.spec.id)
        if phase == .playing {
            scene.setRunning(true)
            checkpoint()
        }
    }

    /// Отступление: забег заканчивается как поражение, собранное засчитывается по тем же правилам.
    func giveUp() {
        guard phase == .paused else { return }
        complete(.abandoned)
    }

    /// Приложение уходит в фон или экран закрывается: пауза и контрольная точка.
    func suspend() {
        switch phase {
        case .playing: pause()
        case .paused, .levelUp: checkpoint()
        case .finished: break
        }
    }

    // MARK: События сцены

    func sceneHUD(_ state: GameHUDState) {
        if state != hud { hud = state }
    }

    func sceneLeveledUp(options: [UpgradeOption]) {
        self.options = options
        phase = .levelUp
    }

    func sceneWaveStarted(number: Int, isBoss: Bool) {
        checkpoint()
        show(banner: isBoss ? "Тираннозавр!" : "Волна \(number)")
    }

    func sceneFinished(victory: Bool) {
        complete(victory ? .victory : .defeat)
    }

    // MARK: Сохранение

    private func checkpoint() {
        guard phase != .finished else { return }
        GameProgressService.saveCheckpoint(scene.makeSnapshot(), run: run, context)
    }

    private func complete(_ result: RunResult) {
        guard phase != .finished else { return }
        scene.setRunning(false)
        summary = GameProgressService.finish(run, result: result, final: scene.makeSnapshot(), context)
        phase = .finished
        GameAudio.play(result == .victory ? "evo_victory" : "evo_defeat", on: scene, minInterval: 1)
    }

    private func show(banner text: String) {
        bannerTask?.cancel()
        banner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { self?.banner = nil }
        }
    }
}
