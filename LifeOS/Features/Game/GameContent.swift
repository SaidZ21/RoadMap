import CoreGraphics
import Foundation

// Весь контент и баланс Evolution собраны в этом файле: противники, волны, улучшения, лагерь, эволюция.

enum EnemyKind: String, Codable, Sendable {
    case lizard, boar, croc, boss
}

struct EnemySpec {
    let emoji: String
    let name: String
    let health: CGFloat
    let speed: CGFloat
    let damage: CGFloat
    /// Радиус столкновения.
    let radius: CGFloat
    /// Размер спрайта.
    let size: CGFloat
    let experience: Int
    /// Вероятность выпадения ресурса.
    let lootChance: Double

    static func of(_ kind: EnemyKind) -> EnemySpec {
        switch kind {
        case .lizard:
            EnemySpec(emoji: "🦎", name: "Ящер", health: 10, speed: 96, damage: 6, radius: 14, size: 32, experience: 1, lootChance: 0.07)
        case .boar:
            EnemySpec(emoji: "🐗", name: "Кабан", health: 34, speed: 72, damage: 10, radius: 19, size: 42, experience: 2, lootChance: 0.14)
        case .croc:
            EnemySpec(emoji: "🐊", name: "Крокодил", health: 95, speed: 46, damage: 18, radius: 24, size: 54, experience: 4, lootChance: 0.3)
        case .boss:
            EnemySpec(emoji: "🦖", name: "Тираннозавр", health: 3200, speed: 58, damage: 24, radius: 52, size: 120, experience: 40, lootChance: 1)
        }
    }
}

struct WaveSpec {
    let duration: TimeInterval
    /// Секунд между появлениями группы.
    let spawnInterval: TimeInterval
    /// Противников в группе.
    let batch: Int
    /// Состав: вид и его вес при случайном выборе.
    let mix: [(kind: EnemyKind, weight: Int)]
    let healthScale: CGFloat
}

enum UpgradeID: String, Codable, CaseIterable, Sendable {
    case damage, haste, multishot, pierce, speed, vitality, magnet, orbit, aura, regen, dash, crit
}

struct UpgradeSpec: Identifiable {
    let id: UpgradeID
    let emoji: String
    let title: String
    let detail: String
    let maxLevel: Int

    static let all: [UpgradeSpec] = [
        UpgradeSpec(id: .damage, emoji: "🪨", title: "Острый камень", detail: "+25% к урону бросков", maxLevel: 5),
        UpgradeSpec(id: .haste, emoji: "💪", title: "Быстрые руки", detail: "Броски на 12% чаще", maxLevel: 5),
        UpgradeSpec(id: .multishot, emoji: "✌️", title: "Двойной бросок", detail: "+1 снаряд за бросок", maxLevel: 3),
        UpgradeSpec(id: .pierce, emoji: "🎯", title: "Пробивание", detail: "Снаряд проходит ещё через одного врага", maxLevel: 3),
        UpgradeSpec(id: .speed, emoji: "🦶", title: "Быстрые ноги", detail: "+10% к скорости бега", maxLevel: 4),
        UpgradeSpec(id: .vitality, emoji: "❤️", title: "Толстая шкура", detail: "+20 к здоровью и лечение на 20", maxLevel: 5),
        UpgradeSpec(id: .magnet, emoji: "🧲", title: "Собиратель", detail: "+35% к радиусу сбора", maxLevel: 3),
        UpgradeSpec(id: .orbit, emoji: "🦴", title: "Костяной вихрь", detail: "Ещё одна кость кружит вокруг и бьёт врагов", maxLevel: 3),
        UpgradeSpec(id: .aura, emoji: "🔥", title: "Жар костра", detail: "Огонь обжигает врагов рядом; сильнее и шире с каждым уровнем", maxLevel: 4),
        UpgradeSpec(id: .regen, emoji: "🌿", title: "Целебные травы", detail: "+0,6 здоровья в секунду", maxLevel: 3),
        UpgradeSpec(id: .dash, emoji: "💨", title: "Ловкость", detail: "Рывок восстанавливается на 20% быстрее", maxLevel: 3),
        UpgradeSpec(id: .crit, emoji: "⚡️", title: "Первобытная ярость", detail: "+10% шанс двойного урона", maxLevel: 4)
    ]

    static func of(_ id: UpgradeID) -> UpgradeSpec { all.first { $0.id == id } ?? all[0] }
}

enum CampBuilding: String, CaseIterable, Identifiable, Sendable {
    case fire, workshop, shelter

    var id: String { rawValue }
    static let maxLevel = 5
    private static let costs = [30, 60, 100, 150, 220]

    var emoji: String {
        switch self {
        case .fire: "🔥"
        case .workshop: "🪓"
        case .shelter: "🛖"
        }
    }

    var title: String {
        switch self {
        case .fire: "Костёр"
        case .workshop: "Мастерская"
        case .shelter: "Убежище"
        }
    }

    var detail: String {
        switch self {
        case .fire: "+12 к здоровью в экспедиции за уровень"
        case .workshop: "+8% к урону за уровень"
        case .shelter: "Сохраняет больше ресурсов при поражении: +10% за уровень"
        }
    }

    func effect(level: Int) -> String {
        switch self {
        case .fire: "+\(level * 12) здоровья"
        case .workshop: "+\(level * 8)% урона"
        case .shelter: "\(Int((GameBalance.keptOnDefeat(shelterLevel: level) * 100).rounded()))% ресурсов при поражении"
        }
    }

    /// Стоимость следующего уровня; nil — постройка улучшена полностью.
    func cost(level: Int) -> Int? {
        level < Self.maxLevel ? Self.costs[level] : nil
    }
}

struct EvolutionStage {
    /// Картинка персонажа из каталога ресурсов (смотрит вправо).
    let image: String
    /// Снаряд: имя картинки или эмодзи.
    let weapon: String
    let title: String
    let detail: String
    /// Опыт профиля, необходимый для перехода на эту стадию.
    let requiredExperience: Int
    let damageMultiplier: CGFloat
    let speedMultiplier: CGFloat
    let bonusPierce: Int

    /// Стадии, реализованные в игре. Следующие (поселенец, мастер, исследователь) появятся с новым контентом.
    static let all: [EvolutionStage] = [
        EvolutionStage(image: "evolution_stage_01", weapon: "reward_stone", title: "Ранний предок",
                       detail: "Бросает камни в ближайшего врага.",
                       requiredExperience: 0, damageMultiplier: 1, speedMultiplier: 1, bonusPierce: 0),
        EvolutionStage(image: "evolution_stage_04", weapon: "🦴", title: "Первобытный охотник",
                       detail: "Костяные дротики: +15% урона, +10% скорости, снаряд пробивает ещё одного врага.",
                       requiredExperience: 800, damageMultiplier: 1.15, speedMultiplier: 1.1, bonusPierce: 1)
    ]

    static func of(_ index: Int) -> EvolutionStage { all[min(max(index, 0), all.count - 1)] }
}

enum GameBalance {
    // Арена
    static let arenaHalfSize: CGFloat = 720
    static let maxEnemies = 70
    static let maxOrbs = 140

    // Игрок
    static let playerHealth: CGFloat = 100
    static let playerSpeed: CGFloat = 165
    static let playerRadius: CGFloat = 15
    static let hurtInvulnerability: TimeInterval = 0.55
    static let pickupRadius: CGFloat = 70

    // Оружие
    static let baseDamage: CGFloat = 12
    static let attackInterval: TimeInterval = 0.8
    static let attackRange: CGFloat = 380
    static let projectileSpeed: CGFloat = 430
    static let projectileLife: TimeInterval = 1.1

    // Рывок
    static let dashCooldown: TimeInterval = 4
    static let dashDuration: TimeInterval = 0.18
    static let dashSpeedMultiplier: CGFloat = 4.2

    // Волны: восемь обычных (5 минут 4 секунды) и финальная с боссом. Поток здоровья противников
    // в секунду растёт от ~9 в первой волне до ~110 в восьмой — вслед за ожидаемым уроном персонажа.
    static let waves: [WaveSpec] = [
        WaveSpec(duration: 38, spawnInterval: 1.1, batch: 1, mix: [(.lizard, 1)], healthScale: 1),
        WaveSpec(duration: 38, spawnInterval: 1.0, batch: 1, mix: [(.lizard, 4), (.boar, 1)], healthScale: 1.1),
        WaveSpec(duration: 38, spawnInterval: 1.8, batch: 2, mix: [(.lizard, 3), (.boar, 2)], healthScale: 1.2),
        WaveSpec(duration: 38, spawnInterval: 2.2, batch: 2, mix: [(.lizard, 3), (.boar, 2), (.croc, 1)], healthScale: 1.3),
        WaveSpec(duration: 38, spawnInterval: 2.0, batch: 2, mix: [(.lizard, 2), (.boar, 3), (.croc, 1)], healthScale: 1.45),
        WaveSpec(duration: 38, spawnInterval: 2.1, batch: 2, mix: [(.lizard, 2), (.boar, 3), (.croc, 2)], healthScale: 1.6),
        WaveSpec(duration: 38, spawnInterval: 2.5, batch: 3, mix: [(.lizard, 3), (.boar, 3), (.croc, 2)], healthScale: 1.8),
        WaveSpec(duration: 38, spawnInterval: 2.8, batch: 3, mix: [(.lizard, 2), (.boar, 3), (.croc, 3)], healthScale: 2.0)
    ]
    /// Свита босса в финальной волне.
    static let bossWave = WaveSpec(duration: .infinity, spawnInterval: 3.0, batch: 1, mix: [(.lizard, 3), (.boar, 1)], healthScale: 1.8)
    static var totalWaves: Int { waves.count + 1 }

    /// Опыт забега, нужный для перехода с уровня `level` на следующий.
    static func experienceNeeded(level: Int) -> Int { 4 + level * 3 }

    // Награды
    static let victoryExperience = 150
    static let bossResources = 30

    static func experienceReward(kills: Int, wave: Int, victory: Bool) -> Int {
        kills + wave * 10 + (victory ? victoryExperience : 0)
    }

    /// Доля собранных ресурсов, которая остаётся после поражения.
    static func keptOnDefeat(shelterLevel: Int) -> Double {
        min(1, 0.5 + 0.1 * Double(shelterLevel))
    }

    static func resourcesReward(collected: Int, victory: Bool, shelterLevel: Int) -> Int {
        victory ? collected : Int((Double(collected) * keptOnDefeat(shelterLevel: shelterLevel)).rounded(.up))
    }
}
