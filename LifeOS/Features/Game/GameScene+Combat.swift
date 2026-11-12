import SpriteKit
import UIKit

// Бой: автоматические броски, орбитальные кости, жар костра, противники и получение урона.
extension GameScene {
    // MARK: Оружие игрока

    func updateWeapons(_ delta: TimeInterval) {
        if clock >= attackReadyAt, let target = nearestEnemy(within: GameBalance.attackRange) {
            attackReadyAt = clock + attackInterval
            throwShots(at: target)
        }

        if !orbiters.isEmpty {
            orbitAngle += CGFloat(delta) * 3.2
            let radius: CGFloat = 78
            for (index, bone) in orbiters.enumerated() {
                let angle = orbitAngle + CGFloat(index) * (2 * .pi / CGFloat(orbiters.count))
                bone.position = CGPoint(x: playerNode.position.x + cos(angle) * radius,
                                        y: playerNode.position.y + sin(angle) * radius)
                bone.zRotation = angle * 2
                bone.zPosition = -bone.position.y
                for enemy in enemies where !enemy.isDead && clock >= enemy.orbitHitAt
                    && enemy.node.position.distance(to: bone.position) < enemy.spec.radius + 14 {
                    enemy.orbitHitAt = clock + 0.45
                    hit(enemy, amount: damage * 0.6)
                }
            }
        }

        if let auraNode {
            auraNode.position = playerNode.position
            auraClock += delta
            if auraClock >= 0.5 {
                auraClock = 0
                for enemy in enemies where !enemy.isDead
                    && enemy.node.position.distance(to: playerNode.position) < auraRadius + enemy.spec.radius {
                    hit(enemy, amount: auraDamage, showNumber: false)
                }
            }
        }
    }

    private func nearestEnemy(within range: CGFloat) -> EnemyUnit? {
        var best: EnemyUnit?
        var bestDistance = range
        for enemy in enemies where !enemy.isDead {
            let distance = enemy.node.position.distance(to: playerNode.position) - enemy.spec.radius
            if distance < bestDistance {
                bestDistance = distance
                best = enemy
            }
        }
        return best
    }

    private func throwShots(at target: EnemyUnit) {
        let aim = playerNode.position.vector(to: target.node.position).normalized
        guard aim.length > 0 else { return }
        let count = shotCount
        for index in 0..<count {
            let spread = (CGFloat(index) - CGFloat(count - 1) / 2) * 0.2
            let direction = aim.rotated(by: spread)
            let isCritical = Double.random(in: 0..<1) < criticalChance
            let art = GameArt.sprite(stage.weapon, size: 20)
            let node = SKSpriteNode(texture: art.texture, size: art.size)
            node.position = playerNode.position
            node.zPosition = -node.position.y + 20
            node.run(.repeatForever(.rotate(byAngle: -.pi * 2, duration: 0.35)))
            world.addChild(node)
            shots.append(Shot(node: node, velocity: direction * GameBalance.projectileSpeed,
                              damage: damage * (isCritical ? 2 : 1), isCritical: isCritical,
                              pierce: pierce, life: GameBalance.projectileLife))
        }
        GameAudio.play("evo_throw", on: self, minInterval: 0.12)
    }

    func updateShots(_ delta: TimeInterval) {
        let step = CGFloat(delta)
        for shot in shots {
            shot.life -= delta
            shot.node.position = shot.node.position + shot.velocity * step
            guard shot.life > 0 else { continue }
            for enemy in enemies where !enemy.isDead && !shot.hit.contains(ObjectIdentifier(enemy))
                && enemy.node.position.distance(to: shot.node.position) < enemy.spec.radius + 9 {
                shot.hit.insert(ObjectIdentifier(enemy))
                hit(enemy, amount: shot.damage, isCritical: shot.isCritical)
                if shot.pierceLeft > 0 {
                    shot.pierceLeft -= 1
                } else {
                    shot.life = 0
                    break
                }
            }
        }
        for shot in shots where shot.life <= 0 { shot.node.removeFromParent() }
        shots.removeAll { $0.life <= 0 }
    }

    func rebuildOrbiters() {
        orbiters.forEach { $0.removeFromParent() }
        orbiters = (0..<upgradeLevel(.orbit)).map { _ in
            let bone = SKSpriteNode(texture: GameArt.emoji("🦴", size: 26))
            world.addChild(bone)
            return bone
        }
    }

    func rebuildAura() {
        auraNode?.removeFromParent()
        auraNode = nil
        guard auraRadius > 0 else { return }
        let node = SKSpriteNode(texture: GameArt.glow(radius: 64, color: UIColor(red: 1, green: 0.5, blue: 0.1, alpha: 0.55)))
        node.size = CGSize(width: auraRadius * 2, height: auraRadius * 2)
        node.zPosition = Layer.floorEffects
        node.run(.repeatForever(.sequence([.fadeAlpha(to: 0.55, duration: 0.5), .fadeAlpha(to: 1, duration: 0.5)])))
        world.addChild(node)
        auraNode = node
    }

    // MARK: Урон противникам

    func hit(_ enemy: EnemyUnit, amount: CGFloat, isCritical: Bool = false, showNumber: Bool = true) {
        guard !enemy.isDead else { return }
        enemy.health -= amount
        enemy.node.removeAction(forKey: "flash")
        enemy.node.run(.sequence([.colorize(with: .red, colorBlendFactor: 0.75, duration: 0),
                                  .wait(forDuration: 0.06),
                                  .colorize(withColorBlendFactor: 0, duration: 0.1)]), withKey: "flash")
        if showNumber { showDamage(amount, at: enemy.node.position, isCritical: isCritical) }
        GameAudio.play("evo_hit", on: self, minInterval: 0.09)
        if enemy.health <= 0 { kill(enemy) }
    }

    private func showDamage(_ amount: CGFloat, at point: CGPoint, isCritical: Bool) {
        guard floatingLabels < 28 else { return }
        floatingLabels += 1
        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.text = String(Int(amount.rounded()))
        label.fontSize = isCritical ? 21 : 15
        label.fontColor = isCritical ? UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1) : .white
        label.position = CGPoint(x: point.x + CGFloat.random(in: -10...10), y: point.y + 18)
        label.zPosition = Layer.overlay - 100
        world.addChild(label)
        label.run(.sequence([
            .group([.moveBy(x: 0, y: 34, duration: 0.5), .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.25)])]),
            .run { [weak self] in self?.floatingLabels -= 1 },
            .removeFromParent()
        ]))
    }

    private func kill(_ enemy: EnemyUnit) {
        enemy.isDead = true
        enemy.telegraph?.removeFromParent()
        kills += 1
        let position = enemy.node.position
        enemy.node.removeAllActions()
        enemy.node.run(.sequence([.group([.scale(to: 0.2, duration: 0.16), .fadeOut(withDuration: 0.16)]), .removeFromParent()]))
        burst(at: position, color: UIColor(red: 1, green: 0.95, blue: 0.8, alpha: 0.9), pieces: enemy.kind == .boss ? 16 : 5,
              spread: enemy.spec.size)

        dropExperience(enemy.spec.experience, at: position)
        if Double.random(in: 0..<1) < enemy.spec.lootChance {
            dropPickup(.resource, value: enemy.kind == .boss ? GameBalance.bossResources : 1, at: position)
        }
        if Double.random(in: 0..<1) < (enemy.kind == .croc ? 0.06 : 0.012) {
            dropPickup(.heal, value: 25, at: position)
        }

        if enemy.kind == .boss {
            boss = nil
            for other in enemies where !other.isDead { kill(other) }
            enemyShots.forEach { $0.node.removeFromParent() }
            enemyShots.removeAll()
            shake(10, duration: 0.6)
            Haptics.success()
            endsInVictory = true
            endAt = clock + 1.6
        }
    }

    func burst(at point: CGPoint, color: UIColor, pieces: Int, spread: CGFloat) {
        let texture = GameArt.glow(radius: 8, color: color)
        for _ in 0..<pieces {
            let piece = SKSpriteNode(texture: texture)
            piece.position = point
            piece.zPosition = -point.y + 40
            world.addChild(piece)
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let distance = CGFloat.random(in: spread * 0.4...spread)
            piece.run(.sequence([
                .group([.moveBy(x: cos(angle) * distance, y: sin(angle) * distance, duration: 0.3),
                        .fadeOut(withDuration: 0.3), .scale(to: 0.3, duration: 0.3)]),
                .removeFromParent()
            ]))
        }
    }

    // MARK: Противники

    func updateEnemies(_ delta: TimeInterval) {
        let step = CGFloat(delta)
        let target = playerNode.position
        for enemy in enemies where !enemy.isDead {
            let toPlayer = enemy.node.position.vector(to: target)
            let distance = toPlayer.length
            var velocity = CGVector.zero

            switch enemy.mode {
            case .chase:
                velocity = toPlayer.normalized * enemy.spec.speed
                if enemy.kind == .boar, clock >= enemy.nextChargeAt, distance < 230, distance > 70 {
                    beginWindup(enemy, direction: toPlayer.normalized, duration: 0.45)
                } else if enemy.kind == .boss {
                    updateBoss(enemy, toPlayer: toPlayer)
                }
            case .windup:
                if clock >= enemy.modeUntil {
                    enemy.mode = .charge
                    enemy.modeUntil = clock + (enemy.kind == .boss ? 0.75 : 0.45)
                    enemy.telegraph?.removeFromParent()
                    enemy.telegraph = nil
                }
            case .charge:
                velocity = enemy.chargeDirection * (enemy.kind == .boss ? 430 : enemy.spec.speed * 3.4)
                if clock >= enemy.modeUntil {
                    enemy.mode = .chase
                    let enraged = enemy.health < enemy.maxHealth / 2
                    enemy.nextChargeAt = clock + (enemy.kind == .boss ? (enraged ? 3.8 : 5.5) : 4)
                }
            }

            enemy.node.position = (enemy.node.position + velocity * step).clamped(half: GameBalance.arenaHalfSize - 10)
            enemy.node.zPosition = -enemy.node.position.y
            if abs(velocity.dx) > 1 { enemy.node.xScale = velocity.dx > 0 ? -1 : 1 }

            if distance < enemy.spec.radius + GameBalance.playerRadius, clock >= enemy.attackReadyAt {
                enemy.attackReadyAt = clock + 0.7
                hurtPlayer(enemy.spec.damage * (enemy.mode == .charge ? 1.5 : 1))
            }
        }

        // Противники расталкивают друг друга, чтобы не сливаться в одну точку.
        let alive = enemies.filter { !$0.isDead && $0.mode != .charge }
        for first in 0..<alive.count {
            for second in (first + 1)..<alive.count {
                let a = alive[first], b = alive[second]
                let offset = a.node.position.vector(to: b.node.position)
                let minimum = (a.spec.radius + b.spec.radius) * 0.85
                let distance = offset.length
                guard distance < minimum, distance > 0.01 else { continue }
                let push = offset.normalized * ((minimum - distance) * 0.5)
                if a.kind != .boss { a.node.position = a.node.position + push * -1 }
                if b.kind != .boss { b.node.position = b.node.position + push }
            }
        }
        enemies.removeAll { $0.isDead }
    }

    private func beginWindup(_ enemy: EnemyUnit, direction: CGVector, duration: TimeInterval) {
        enemy.mode = .windup
        enemy.modeUntil = clock + duration
        enemy.chargeDirection = direction
        enemy.node.run(.sequence([.scaleY(to: 0.8, duration: duration * 0.6), .scaleY(to: 1, duration: duration * 0.4)]))
        guard enemy.kind == .boss else { return }

        // Красная полоса показывает, куда босс побежит.
        let length: CGFloat = 430 * 0.75
        let stripe = SKSpriteNode(color: UIColor(red: 1, green: 0.15, blue: 0.1, alpha: 0.3),
                                  size: CGSize(width: length, height: enemy.spec.radius * 2))
        stripe.anchorPoint = CGPoint(x: 0, y: 0.5)
        stripe.position = enemy.node.position
        stripe.zRotation = atan2(direction.dy, direction.dx)
        stripe.zPosition = Layer.floorEffects + 1
        stripe.run(.repeatForever(.sequence([.fadeAlpha(to: 0.4, duration: 0.15), .fadeAlpha(to: 1, duration: 0.15)])))
        world.addChild(stripe)
        enemy.telegraph = stripe
    }

    private func updateBoss(_ enemy: EnemyUnit, toPlayer: CGVector) {
        let enraged = enemy.health < enemy.maxHealth / 2
        if clock >= enemy.nextChargeAt {
            beginWindup(enemy, direction: toPlayer.normalized, duration: 0.9)
            GameAudio.play("evo_roar", on: self, minInterval: 1)
        } else if clock >= enemy.nextSummonAt {
            enemy.nextSummonAt = clock + 9
            for index in 0..<4 {
                let angle = CGFloat(index) * .pi / 2 + .pi / 4
                let point = CGPoint(x: enemy.node.position.x + cos(angle) * 90, y: enemy.node.position.y + sin(angle) * 90)
                spawnEnemy(.lizard, at: point.clamped(half: GameBalance.arenaHalfSize - 20))
            }
        } else if enraged, clock >= enemy.nextStompAt {
            enemy.nextStompAt = clock + 5
            shake(7, duration: 0.3)
            let texture = GameArt.glow(radius: 12, color: UIColor(red: 1, green: 0.3, blue: 0.15, alpha: 1))
            for index in 0..<12 {
                let angle = CGFloat(index) * (2 * .pi / 12)
                let node = SKSpriteNode(texture: texture)
                node.position = enemy.node.position
                node.zPosition = -node.position.y + 30
                world.addChild(node)
                enemyShots.append(EnemyShot(node: node, velocity: CGVector(dx: cos(angle), dy: sin(angle)) * 165,
                                            damage: 12, life: 3.2))
            }
        }
    }

    func updateEnemyShots(_ delta: TimeInterval) {
        let step = CGFloat(delta)
        for shot in enemyShots {
            shot.life -= delta
            shot.node.position = shot.node.position + shot.velocity * step
            if shot.life > 0, shot.node.position.distance(to: playerNode.position) < GameBalance.playerRadius + 9 {
                shot.life = 0
                hurtPlayer(shot.damage)
            }
        }
        for shot in enemyShots where shot.life <= 0 { shot.node.removeFromParent() }
        enemyShots.removeAll { $0.life <= 0 }
    }

    // MARK: Урон игроку

    func hurtPlayer(_ amount: CGFloat) {
        guard clock >= invulnerableUntil, !isDashing, endAt == nil else { return }
        health -= amount
        invulnerableUntil = clock + GameBalance.hurtInvulnerability
        shake(5)
        hurtFlash.removeAllActions()
        hurtFlash.alpha = 0.28
        hurtFlash.run(.fadeOut(withDuration: 0.3))
        GameAudio.play("evo_hurt", on: self, minInterval: 0.2)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        if health <= 0 {
            health = 0
            endsInVictory = false
            endAt = clock + 0.9
            playerBody.run(.group([.rotate(byAngle: .pi / 2, duration: 0.3), .fadeAlpha(to: 0.4, duration: 0.6)]))
            moveVector = .zero
            releaseJoystick()
        }
    }
}
