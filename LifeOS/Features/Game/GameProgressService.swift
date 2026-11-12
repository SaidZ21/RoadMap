import Foundation
import SwiftData

/// Мета-прогресс Evolution: профиль, завершение забега с наградами, лагерь и эволюция.
@MainActor
enum GameProgressService {
    static func existingProfile(_ c: ModelContext) -> EvolutionProfile? {
        DataService.all(EvolutionProfile.self, c).min { $0.createdAt < $1.createdAt }
    }

    /// Профиль создаётся только при первом входе в игру.
    static func profile(_ c: ModelContext) -> EvolutionProfile {
        if let existing = existingProfile(c) { return existing }
        let profile = EvolutionProfile()
        c.insert(profile)
        try? c.save()
        return profile
    }

    static func loadout(for run: EvolutionRun, profile: EvolutionProfile) -> RunLoadout {
        let camp = profile.campLevels
        return RunLoadout(stage: profile.evolutionStage,
                          fireLevel: camp[CampBuilding.fire.rawValue] ?? 0,
                          workshopLevel: camp[CampBuilding.workshop.rawValue] ?? 0,
                          seed: withUnsafeBytes(of: run.uid.uuid) { $0.load(as: UInt64.self) },
                          snapshot: snapshot(of: run))
    }

    static func snapshot(of run: EvolutionRun) -> RunSnapshot? {
        guard let data = run.saveStateData else { return nil }
        return try? JSONDecoder().decode(RunSnapshot.self, from: data)
    }

    static func saveCheckpoint(_ snapshot: RunSnapshot, run: EvolutionRun, _ c: ModelContext) {
        guard run.isActive else { return }
        run.saveStateData = try? JSONEncoder().encode(snapshot)
        run.waveReached = snapshot.wave + 1
        run.enemiesDefeated = snapshot.kills
        run.durationSeconds = Int(snapshot.elapsed)
        try? c.save()
    }

    static func summary(of run: EvolutionRun) -> RunSummary {
        RunSummary(result: run.result, durationSeconds: run.durationSeconds, wave: run.waveReached,
                   kills: run.enemiesDefeated, experience: run.experienceEarned, resources: run.resourcesEarned)
    }

    /// Завершает забег и начисляет награды. Для уже завершённого забега ничего не меняет,
    /// поэтому награды нельзя получить дважды.
    @discardableResult
    static func finish(_ run: EvolutionRun, result: RunResult, final: RunSnapshot, _ c: ModelContext) -> RunSummary {
        guard run.isActive, result != .active else { return summary(of: run) }
        let profile = Self.profile(c)
        let victory = result == .victory
        let shelter = profile.campLevels[CampBuilding.shelter.rawValue] ?? 0
        let wave = final.wave + 1

        run.result = result
        run.finishedAt = Date()
        run.durationSeconds = Int(final.elapsed)
        run.waveReached = wave
        run.enemiesDefeated = final.kills
        run.experienceEarned = GameBalance.experienceReward(kills: final.kills, wave: wave, victory: victory)
        run.resourcesEarned = GameBalance.resourcesReward(collected: final.resources, victory: victory, shelterLevel: shelter)
        run.saveStateData = nil

        profile.experience += run.experienceEarned
        profile.resources += run.resourcesEarned
        profile.updatedAt = Date()
        try? c.save()
        return summary(of: run)
    }

    // MARK: Лагерь и эволюция

    static func level(of building: CampBuilding, _ profile: EvolutionProfile) -> Int {
        profile.campLevels[building.rawValue] ?? 0
    }

    @discardableResult
    static func upgrade(_ building: CampBuilding, _ profile: EvolutionProfile, _ c: ModelContext) -> Bool {
        let current = level(of: building, profile)
        guard let cost = building.cost(level: current), profile.resources >= cost else { return false }
        profile.resources -= cost
        var levels = profile.campLevels
        levels[building.rawValue] = current + 1
        profile.campLevels = levels
        try? c.save()
        return true
    }

    /// Следующая стадия эволюции, если она есть в игре.
    static func nextStage(_ profile: EvolutionProfile) -> EvolutionStage? {
        let next = profile.evolutionStage + 1
        return next < EvolutionStage.all.count ? EvolutionStage.all[next] : nil
    }

    static func canEvolve(_ profile: EvolutionProfile) -> Bool {
        guard let next = nextStage(profile) else { return false }
        return profile.experience >= next.requiredExperience
    }

    @discardableResult
    static func evolve(_ profile: EvolutionProfile, _ c: ModelContext) -> Bool {
        guard canEvolve(profile) else { return false }
        profile.evolutionStage += 1
        profile.updatedAt = Date()
        try? c.save()
        return true
    }
}
