import SpriteKit
import UIKit

// Развитие внутри забега: опыт, ресурсы, лечение и выбор улучшений при повышении уровня.
extension GameScene {
    // MARK: Предметы на земле

    func dropExperience(_ value: Int, at point: CGPoint) {
        let orbs = pickups.filter { $0.kind == .experience }
        if orbs.count >= GameBalance.maxOrbs, let existing = orbs.randomElement() {
            existing.value += value
            return
        }
        dropPickup(.experience, value: value, at: point)
    }

    func dropPickup(_ kind: Pickup.Kind, value: Int, at point: CGPoint) {
        let node: SKSpriteNode
        switch kind {
        case .experience:
            node = SKSpriteNode(texture: GameArt.glow(radius: 9, color: UIColor(red: 0.45, green: 1, blue: 0.55, alpha: 1)))
            if value >= 4 { node.setScale(1.5) }
        case .resource:
            node = SKSpriteNode(texture: GameArt.emoji("🍖", size: 22))
        case .heal:
            node = SKSpriteNode(texture: GameArt.emoji("🍓", size: 22))
        }
        let scatter = CGVector(dx: CGFloat.random(in: -14...14), dy: CGFloat.random(in: -14...14))
        node.position = (point + scatter).clamped(half: GameBalance.arenaHalfSize - 14)
        node.zPosition = -node.position.y - 10
        if kind != .experience {
            node.run(.repeatForever(.sequence([.moveBy(x: 0, y: 5, duration: 0.5), .moveBy(x: 0, y: -5, duration: 0.5)])))
        }
        world.addChild(node)
        pickups.append(Pickup(kind: kind, value: value, node: node))
    }

    func updatePickups(_ delta: TimeInterval) {
        guard health > 0 else { return }
        let step = CGFloat(delta)
        let target = playerNode.position
        var collected = false
        for pickup in pickups {
            let offset = pickup.node.position.vector(to: target)
            let distance = offset.length
            if !pickup.isAttracted, distance < pickupRadius {
                pickup.isAttracted = true
                pickup.node.removeAllActions()
            }
            guard pickup.isAttracted else { continue }
            if distance < 20 {
                collect(pickup)
                collected = true
            } else {
                pickup.node.position = pickup.node.position + offset.normalized * (540 * step)
            }
        }
        if collected {
            pickups.removeAll { $0.node.parent == nil }
            checkLevelUp()
        }
    }

    private func collect(_ pickup: Pickup) {
        pickup.node.removeFromParent()
        switch pickup.kind {
        case .experience:
            experience += pickup.value
            GameAudio.play("evo_pickup", on: self, minInterval: 0.07)
        case .resource:
            resources += pickup.value
            GameAudio.play("evo_pickup", on: self, minInterval: 0.07)
        case .heal:
            health = min(maxHealth, health + CGFloat(pickup.value))
            burst(at: playerNode.position, color: UIColor(red: 0.5, green: 1, blue: 0.6, alpha: 0.9), pieces: 6, spread: 40)
        }
    }

    // MARK: Уровни и улучшения

    private func checkLevelUp() {
        var needed = GameBalance.experienceNeeded(level: level)
        while experience >= needed {
            experience -= needed
            level += 1
            pendingLevelUps += 1
            needed = GameBalance.experienceNeeded(level: level)
        }
        if pendingLevelUps > 0, isRunning, endAt == nil { presentLevelUp() }
    }

    func presentLevelUp() {
        let available = UpgradeSpec.all.filter { upgradeLevel($0.id) < $0.maxLevel }
        guard !available.isEmpty else {
            // Все улучшения взяты — уровень просто лечит.
            health = min(maxHealth, health + 25 * CGFloat(pendingLevelUps))
            pendingLevelUps = 0
            return
        }
        let options = available.shuffled().prefix(3).map { UpgradeOption(spec: $0, nextLevel: upgradeLevel($0.id) + 1) }
        setRunning(false)
        GameAudio.play("evo_levelup", on: self)
        Haptics.success()
        pushHUD()
        coordinator?.sceneLeveledUp(options: options)
    }

    /// Применяет выбранное улучшение и возвращает игру из паузы выбора.
    func apply(_ id: UpgradeID) {
        guard upgradeLevel(id) < UpgradeSpec.of(id).maxLevel else { return }
        upgrades[id] = upgradeLevel(id) + 1
        switch id {
        case .vitality:
            maxHealth += 20
            health = min(maxHealth, health + 20)
        case .orbit:
            rebuildOrbiters()
        case .aura:
            rebuildAura()
        default:
            break
        }
        burst(at: playerNode.position, color: UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 0.95), pieces: 10, spread: 60)
        pendingLevelUps = max(pendingLevelUps - 1, 0)
        pushHUD()
        if pendingLevelUps > 0 {
            presentLevelUp()
        }
    }
}
