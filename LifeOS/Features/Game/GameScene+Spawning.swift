import SpriteKit
import UIKit

// Волны: появление противников за краем экрана, смена волн и выход босса.
extension GameScene {
    func updateWaves(_ delta: TimeInterval) {
        guard endAt == nil else { return }
        waveClock += delta
        spawnClock += delta

        let wave = currentWave
        if spawnClock >= wave.spawnInterval {
            spawnClock = 0
            for _ in 0..<wave.batch where enemies.count < GameBalance.maxEnemies {
                spawnEnemy(pick(from: wave), at: spawnPoint())
            }
        }

        if !isBossWave, waveClock >= wave.duration {
            waveIndex += 1
            startWave(announce: true)
        }
    }

    /// Начинает текущую волну. Контрольная точка сохраняется на каждой смене волны.
    func startWave(announce: Bool) {
        waveClock = 0
        spawnClock = 0
        if isBossWave, boss == nil { spawnBoss() }
        guard announce else { return }
        GameAudio.play(isBossWave ? "evo_roar" : "evo_wave", on: self, minInterval: 0.5)
        coordinator?.sceneWaveStarted(number: waveIndex + 1, isBoss: isBossWave)
    }

    private func pick(from wave: WaveSpec) -> EnemyKind {
        let total = wave.mix.reduce(0) { $0 + $1.weight }
        var roll = Int.random(in: 0..<max(total, 1))
        for entry in wave.mix {
            if roll < entry.weight { return entry.kind }
            roll -= entry.weight
        }
        return .lizard
    }

    /// Точка за пределами экрана, но внутри арены.
    private func spawnPoint() -> CGPoint {
        let reach = (size.width * size.width + size.height * size.height).squareRoot() / 2 + 50
        let limit = GameBalance.arenaHalfSize - 24
        var best = CGPoint.zero
        var bestDistance: CGFloat = -1
        for _ in 0..<6 {
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let point = CGPoint(x: playerNode.position.x + cos(angle) * reach,
                                y: playerNode.position.y + sin(angle) * reach).clamped(half: limit)
            let distance = point.distance(to: playerNode.position)
            if distance > bestDistance {
                bestDistance = distance
                best = point
            }
            if distance >= reach * 0.8 { break }
        }
        return best
    }

    @discardableResult
    func spawnEnemy(_ kind: EnemyKind, at point: CGPoint) -> EnemyUnit {
        let enemy = EnemyUnit(kind: kind, healthScale: currentWave.healthScale)
        enemy.node.position = point
        enemy.node.zPosition = -point.y
        enemy.node.alpha = 0
        enemy.node.run(.fadeIn(withDuration: 0.25))
        if kind != .boss {
            let tilt = CGFloat.random(in: 0.05...0.1)
            enemy.node.run(.repeatForever(.sequence([.rotate(toAngle: tilt, duration: 0.22),
                                                     .rotate(toAngle: -tilt, duration: 0.22)])))
        }
        world.addChild(enemy.node)
        enemies.append(enemy)
        return enemy
    }

    private func spawnBoss() {
        // Босс выходит с той стороны арены, которая дальше от игрока.
        let half = GameBalance.arenaHalfSize - 80
        let point = CGPoint(x: playerNode.position.x > 0 ? -half : half,
                            y: (playerNode.position.y > 0 ? -half : half) * 0.5)
        let enemy = spawnEnemy(.boss, at: point)
        enemy.nextChargeAt = clock + 3.5
        enemy.nextSummonAt = clock + 6
        enemy.nextStompAt = clock + 4
        boss = enemy
        shake(6, duration: 0.5)
    }
}
