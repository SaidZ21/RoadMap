import CoreGraphics
import Foundation

/// Контрольная точка забега. Физика в неё не входит: после восстановления забег
/// продолжается с начала сохранённой волны с теми же характеристиками персонажа.
struct RunSnapshot: Codable {
    var wave = 0
    var health: Double = 0
    var level = 1
    var experience = 0
    var upgrades: [String: Int] = [:]
    var elapsed: Double = 0
    var kills = 0
    var resources = 0
    /// Повышения уровня, для которых улучшение ещё не выбрано.
    var pendingLevelUps = 0
}

/// С чем персонаж выходит в экспедицию: стадия эволюции, постройки лагеря, контрольная точка.
struct RunLoadout {
    var stage = 0
    var fireLevel = 0
    var workshopLevel = 0
    var seed: UInt64 = 1
    var snapshot: RunSnapshot?
}

struct GameHUDState: Equatable {
    var health: Double = 1
    var maxHealth: Double = 1
    var level = 1
    var experience = 0
    var experienceNeeded = 1
    var wave = 1
    var totalWaves = 1
    /// Секунд до конца волны; nil — финальная волна с боссом.
    var waveSecondsLeft: Int?
    /// Доля здоровья босса; nil — босса на арене нет.
    var bossHealth: Double?
    var kills = 0
    var resources = 0
    var elapsed = 0
}

struct UpgradeOption: Identifiable {
    let spec: UpgradeSpec
    let nextLevel: Int
    var id: String { spec.id.rawValue }
}

struct RunSummary {
    var result: RunResult
    var durationSeconds: Int
    var wave: Int
    var kills: Int
    var experience: Int
    var resources: Int
}

extension CGVector {
    var length: CGFloat { (dx * dx + dy * dy).squareRoot() }
    var normalized: CGVector {
        let value = length
        return value > 0.0001 ? CGVector(dx: dx / value, dy: dy / value) : .zero
    }
    static func * (vector: CGVector, scalar: CGFloat) -> CGVector {
        CGVector(dx: vector.dx * scalar, dy: vector.dy * scalar)
    }
    func rotated(by angle: CGFloat) -> CGVector {
        CGVector(dx: dx * cos(angle) - dy * sin(angle), dy: dx * sin(angle) + dy * cos(angle))
    }
}

extension CGPoint {
    static func + (point: CGPoint, vector: CGVector) -> CGPoint {
        CGPoint(x: point.x + vector.dx, y: point.y + vector.dy)
    }
    func vector(to other: CGPoint) -> CGVector { CGVector(dx: other.x - x, dy: other.y - y) }
    func distance(to other: CGPoint) -> CGFloat { vector(to: other).length }
    /// Точка, ограниченная квадратом со стороной 2 × half вокруг начала координат.
    func clamped(half: CGFloat) -> CGPoint {
        CGPoint(x: min(max(x, -half), half), y: min(max(y, -half), half))
    }
}
