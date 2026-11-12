import SpriteKit
import UIKit

@MainActor
final class EnemyUnit {
    enum Mode { case chase, windup, charge }

    let kind: EnemyKind
    let spec: EnemySpec
    let node: SKSpriteNode
    let maxHealth: CGFloat
    var health: CGFloat
    var isDead = false
    var mode = Mode.chase
    var modeUntil: TimeInterval = 0
    var chargeDirection = CGVector.zero
    var attackReadyAt: TimeInterval = 0
    var orbitHitAt: TimeInterval = 0
    var nextChargeAt: TimeInterval = 0
    var nextSummonAt: TimeInterval = 0
    var nextStompAt: TimeInterval = 0
    var telegraph: SKNode?

    init(kind: EnemyKind, healthScale: CGFloat) {
        self.kind = kind
        spec = EnemySpec.of(kind)
        maxHealth = kind == .boss ? spec.health : spec.health * healthScale
        health = maxHealth
        node = SKSpriteNode(texture: GameArt.emoji(spec.emoji, size: spec.size))
        let shadow = SKSpriteNode(texture: GameArt.shadow(width: spec.size * 0.9))
        shadow.position = CGPoint(x: 0, y: -spec.size * 0.46)
        shadow.zPosition = -1
        node.addChild(shadow)
    }
}

@MainActor
final class Shot {
    let node: SKSpriteNode
    let velocity: CGVector
    let damage: CGFloat
    let isCritical: Bool
    var pierceLeft: Int
    var life: TimeInterval
    var hit = Set<ObjectIdentifier>()

    init(node: SKSpriteNode, velocity: CGVector, damage: CGFloat, isCritical: Bool, pierce: Int, life: TimeInterval) {
        self.node = node
        self.velocity = velocity
        self.damage = damage
        self.isCritical = isCritical
        self.pierceLeft = pierce
        self.life = life
    }
}

@MainActor
final class EnemyShot {
    let node: SKSpriteNode
    let velocity: CGVector
    let damage: CGFloat
    var life: TimeInterval

    init(node: SKSpriteNode, velocity: CGVector, damage: CGFloat, life: TimeInterval) {
        self.node = node
        self.velocity = velocity
        self.damage = damage
        self.life = life
    }
}

@MainActor
final class Pickup {
    enum Kind { case experience, resource, heal }

    let kind: Kind
    let node: SKSpriteNode
    var value: Int
    var isAttracted = false

    init(kind: Kind, value: Int, node: SKSpriteNode) {
        self.kind = kind
        self.value = value
        self.node = node
    }
}

/// Сцена забега: арена, персонаж, противники и игровой цикл. Долговременное состояние
/// сцена не хранит — контрольные точки и результат уходят в `GameCoordinator`.
final class GameScene: SKScene {
    enum Layer {
        static let ground: CGFloat = -100_000
        static let floorEffects: CGFloat = -99_000
        static let overlay: CGFloat = 40_000
        static let controls: CGFloat = 50_000
    }

    weak var coordinator: GameCoordinator?
    let loadout: RunLoadout
    let stage: EvolutionStage

    // Узлы
    let world = SKNode()
    let cam = SKCameraNode()
    let playerNode = SKNode()
    let playerBody: SKSpriteNode
    let joystickBase = SKSpriteNode()
    let joystickKnob = SKSpriteNode()
    let dashButton = SKNode()
    let dashLabel = SKLabelNode(fontNamed: "AvenirNext-Bold")
    let hurtFlash = SKSpriteNode(color: .red, size: CGSize(width: 10, height: 10))
    let vignette = SKSpriteNode()
    var auraNode: SKSpriteNode?
    var orbiters: [SKSpriteNode] = []

    // Состояние забега
    var isBuilt = false
    var isRunning = false
    var isFinished = false
    var clock: TimeInterval = 0
    var lastUpdate: TimeInterval = 0
    var elapsed: TimeInterval = 0
    var health: CGFloat = 0
    var maxHealth: CGFloat = 0
    var level = 1
    var experience = 0
    var pendingLevelUps = 0
    var upgrades: [UpgradeID: Int] = [:]
    var kills = 0
    var resources = 0

    // Волны
    var waveIndex = 0
    var waveClock: TimeInterval = 0
    var spawnClock: TimeInterval = 0
    var boss: EnemyUnit?
    var endAt: TimeInterval?
    var endsInVictory = false

    // Управление и способности
    var joystickTouch: UITouch?
    var joystickOrigin = CGPoint.zero
    var moveVector = CGVector.zero
    var facing = CGVector(dx: 1, dy: 0)
    var dashDirection = CGVector.zero
    var dashUntil: TimeInterval = 0
    var dashReadyAt: TimeInterval = 0
    var invulnerableUntil: TimeInterval = 0
    var attackReadyAt: TimeInterval = 0.4
    var auraClock: TimeInterval = 0
    var orbitAngle: CGFloat = 0
    var shakeUntil: TimeInterval = 0
    var shakePower: CGFloat = 0
    var hudClock: TimeInterval = 0
    var floatingLabels = 0
    var bottomInset: CGFloat = 0 {
        didSet { layoutControls() }
    }

    // Объекты арены
    var enemies: [EnemyUnit] = []
    var shots: [Shot] = []
    var enemyShots: [EnemyShot] = []
    var pickups: [Pickup] = []

    init(loadout: RunLoadout) {
        self.loadout = loadout
        let stage = EvolutionStage.of(loadout.stage)
        self.stage = stage
        let body = GameArt.sprite(stage.image, size: 60)
        playerBody = SKSpriteNode(texture: body.texture, size: body.size)
        super.init(size: CGSize(width: 390, height: 844))
        scaleMode = .resizeFill
        backgroundColor = UIColor(red: 0.1, green: 0.22, blue: 0.11, alpha: 1)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("GameScene создаётся только из кода")
    }

    // MARK: Характеристики с учётом улучшений

    func upgradeLevel(_ id: UpgradeID) -> Int { upgrades[id] ?? 0 }

    var damage: CGFloat {
        GameBalance.baseDamage * stage.damageMultiplier
            * (1 + 0.08 * CGFloat(loadout.workshopLevel))
            * (1 + 0.25 * CGFloat(upgradeLevel(.damage)))
    }
    var attackInterval: TimeInterval { GameBalance.attackInterval * pow(0.88, Double(upgradeLevel(.haste))) }
    var shotCount: Int { 1 + upgradeLevel(.multishot) }
    var pierce: Int { stage.bonusPierce + upgradeLevel(.pierce) }
    var moveSpeed: CGFloat { GameBalance.playerSpeed * stage.speedMultiplier * (1 + 0.1 * CGFloat(upgradeLevel(.speed))) }
    var pickupRadius: CGFloat { GameBalance.pickupRadius * (1 + 0.35 * CGFloat(upgradeLevel(.magnet))) }
    var regeneration: CGFloat { 0.6 * CGFloat(upgradeLevel(.regen)) }
    var dashCooldown: TimeInterval { GameBalance.dashCooldown * pow(0.8, Double(upgradeLevel(.dash))) }
    var criticalChance: Double { 0.1 * Double(upgradeLevel(.crit)) }
    var auraRadius: CGFloat { upgradeLevel(.aura) == 0 ? 0 : 62 + 14 * CGFloat(upgradeLevel(.aura)) }
    var auraDamage: CGFloat { (2 + 2.5 * CGFloat(upgradeLevel(.aura))) * damage / GameBalance.baseDamage }
    var isDashing: Bool { clock < dashUntil }
    var currentWave: WaveSpec { waveIndex < GameBalance.waves.count ? GameBalance.waves[waveIndex] : GameBalance.bossWave }
    var isBossWave: Bool { waveIndex >= GameBalance.waves.count }

    // MARK: Жизненный цикл

    override func didMove(to view: SKView) {
        view.isMultipleTouchEnabled = true
        guard !isBuilt else { return }
        isBuilt = true
        buildArena()
        buildPlayer()
        buildControls()
        restore(loadout.snapshot)
        startWave(announce: true)
        pushHUD()
        setRunning(coordinator?.phase == .playing)
        if isRunning, pendingLevelUps > 0 { presentLevelUp() }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        layoutControls()
    }

    override func update(_ currentTime: TimeInterval) {
        let delta = lastUpdate == 0 ? 0 : min(currentTime - lastUpdate, 1.0 / 30.0)
        lastUpdate = currentTime
        guard isBuilt, isRunning, !isFinished, delta > 0 else { return }
        clock += delta
        elapsed += delta

        updatePlayer(delta)
        updateWeapons(delta)
        updateShots(delta)
        updateEnemies(delta)
        updateEnemyShots(delta)
        updatePickups(delta)
        updateWaves(delta)
        updateCamera()

        hudClock += delta
        if hudClock >= 0.1 {
            hudClock = 0
            pushHUD()
        }
        if let endAt, clock >= endAt { finish() }
    }

    /// Запускает или останавливает игровой цикл вместе с анимациями арены.
    func setRunning(_ value: Bool) {
        guard !isFinished else { return }
        isRunning = value
        world.isPaused = !value
        if !value { releaseJoystick() }
    }

    private func finish() {
        isFinished = true
        isRunning = false
        world.isPaused = true
        releaseJoystick()
        pushHUD()
        coordinator?.sceneFinished(victory: endsInVictory)
    }

    // MARK: Построение сцены

    private func buildArena() {
        addChild(world)
        addChild(cam)
        camera = cam

        let half = GameBalance.arenaHalfSize
        let tile = GameArt.ground()
        let side: CGFloat = 256
        let count = Int(((half + 520) / side).rounded(.up))
        for column in -count..<count {
            for row in -count..<count {
                let sprite = SKSpriteNode(texture: tile, size: CGSize(width: side, height: side))
                sprite.anchorPoint = .zero
                sprite.position = CGPoint(x: CGFloat(column) * side, y: CGFloat(row) * side)
                sprite.zPosition = Layer.ground
                world.addChild(sprite)
            }
        }

        // За пределами арены — тёмная чаща.
        let outer = CGFloat(count) * side
        let band = outer - half
        for (x, y, width, height) in [(-outer, half, outer * 2, band), (-outer, -outer, outer * 2, band),
                                      (-outer, -half, band, half * 2), (half, -half, band, half * 2)] {
            let shade = SKSpriteNode(color: UIColor(red: 0.03, green: 0.13, blue: 0.06, alpha: 0.5),
                                     size: CGSize(width: width, height: height))
            shade.anchorPoint = .zero
            shade.position = CGPoint(x: x, y: y)
            shade.zPosition = Layer.ground + 1
            world.addChild(shade)
        }

        var random = SeededGenerator(seed: loadout.seed)
        let trees = ["🌴", "🌳", "🌴", "🌲"]
        for ring in 0..<3 {
            let distance = half + 26 + CGFloat(ring) * 44
            var offset = -distance
            while offset <= distance {
                for point in [CGPoint(x: offset, y: distance), CGPoint(x: offset, y: -distance),
                              CGPoint(x: distance, y: offset), CGPoint(x: -distance, y: offset)] {
                    let size = CGFloat.random(in: 52...74, using: &random)
                    let tree = SKSpriteNode(texture: GameArt.emoji(trees.randomElement(using: &random) ?? "🌴", size: size))
                    tree.position = CGPoint(x: point.x + CGFloat.random(in: -12...12, using: &random),
                                            y: point.y + CGFloat.random(in: -12...12, using: &random))
                    tree.zPosition = -tree.position.y
                    world.addChild(tree)
                }
                offset += CGFloat.random(in: 40...58, using: &random)
            }
        }

        let decor = ["🌿", "🌱", "🍄", "🌺", "🪨", "🪵", "🌾", "🌿", "🌱"]
        for _ in 0..<80 {
            let point = CGPoint(x: CGFloat.random(in: -half...half, using: &random),
                                y: CGFloat.random(in: -half...half, using: &random))
            guard point.distance(to: .zero) > 70 else { continue }
            let item = SKSpriteNode(texture: GameArt.emoji(decor.randomElement(using: &random) ?? "🌿",
                                                           size: CGFloat.random(in: 20...34, using: &random)))
            item.position = point
            item.zPosition = -point.y - 30
            world.addChild(item)
        }

        let dust = SKEmitterNode()
        dust.particleTexture = GameArt.glow(radius: 6, color: UIColor(red: 1, green: 0.97, blue: 0.7, alpha: 0.9))
        dust.particleBirthRate = 5
        dust.particleLifetime = 7
        dust.particlePositionRange = CGVector(dx: 900, dy: 1300)
        dust.particleSpeed = 14
        dust.particleSpeedRange = 10
        dust.emissionAngle = .pi / 2
        dust.emissionAngleRange = .pi
        dust.particleAlpha = 0
        dust.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.5, 0], times: [0, 0.5, 1])
        dust.particleScale = 0.5
        dust.particleScaleRange = 0.3
        dust.targetNode = world
        dust.zPosition = Layer.overlay - 10
        cam.addChild(dust)
    }

    private func buildPlayer() {
        let shadow = SKSpriteNode(texture: GameArt.shadow(width: 44))
        shadow.position = CGPoint(x: 0, y: -27)
        shadow.zPosition = -1
        playerNode.addChild(shadow)
        playerNode.addChild(playerBody)
        playerNode.position = .zero
        world.addChild(playerNode)
        maxHealth = GameBalance.playerHealth + 12 * CGFloat(loadout.fireLevel)
        health = maxHealth
    }

    private func buildControls() {
        joystickBase.texture = GameArt.disc(radius: 56, fill: UIColor.white.withAlphaComponent(0.12),
                                            stroke: UIColor.white.withAlphaComponent(0.35))
        joystickBase.size = CGSize(width: 112, height: 112)
        joystickKnob.texture = GameArt.disc(radius: 26, fill: UIColor.white.withAlphaComponent(0.45))
        joystickKnob.size = CGSize(width: 52, height: 52)
        for node in [joystickBase, joystickKnob] {
            node.zPosition = Layer.controls
            node.isHidden = true
            cam.addChild(node)
        }

        let plate = SKSpriteNode(texture: GameArt.disc(radius: 38, fill: UIColor.black.withAlphaComponent(0.35),
                                                       stroke: UIColor.white.withAlphaComponent(0.6)))
        let icon = SKSpriteNode(texture: GameArt.emoji("💨", size: 34))
        dashLabel.fontSize = 22
        dashLabel.fontColor = .white
        dashLabel.verticalAlignmentMode = .center
        dashLabel.zPosition = 2
        icon.zPosition = 1
        icon.name = "icon"
        dashButton.addChild(plate)
        dashButton.addChild(icon)
        dashButton.addChild(dashLabel)
        dashButton.zPosition = Layer.controls
        cam.addChild(dashButton)

        hurtFlash.alpha = 0
        hurtFlash.zPosition = Layer.overlay + 1
        cam.addChild(hurtFlash)
        vignette.zPosition = Layer.overlay
        cam.addChild(vignette)
        layoutControls()
    }

    func layoutControls() {
        guard isBuilt, size.width > 0, size.height > 0 else { return }
        dashButton.position = CGPoint(x: size.width / 2 - 66, y: -size.height / 2 + 96 + bottomInset)
        hurtFlash.size = size
        vignette.texture = GameArt.vignette(size: size)
        vignette.size = size
    }

    private func restore(_ snapshot: RunSnapshot?) {
        guard let snapshot else { return }
        waveIndex = min(max(snapshot.wave, 0), GameBalance.waves.count)
        level = max(snapshot.level, 1)
        experience = max(snapshot.experience, 0)
        elapsed = snapshot.elapsed
        kills = snapshot.kills
        resources = snapshot.resources
        pendingLevelUps = max(snapshot.pendingLevelUps, 0)
        for (key, value) in snapshot.upgrades {
            if let id = UpgradeID(rawValue: key) { upgrades[id] = min(value, UpgradeSpec.of(id).maxLevel) }
        }
        maxHealth += 20 * CGFloat(upgradeLevel(.vitality))
        health = min(max(CGFloat(snapshot.health), 1), maxHealth)
        rebuildOrbiters()
        rebuildAura()
    }

    func makeSnapshot() -> RunSnapshot {
        var snapshot = RunSnapshot()
        snapshot.wave = waveIndex
        snapshot.health = Double(health)
        snapshot.level = level
        snapshot.experience = experience
        snapshot.elapsed = elapsed
        snapshot.kills = kills
        snapshot.resources = resources
        snapshot.pendingLevelUps = pendingLevelUps
        for (id, value) in upgrades { snapshot.upgrades[id.rawValue] = value }
        return snapshot
    }

    func pushHUD() {
        var state = GameHUDState()
        state.health = Double(max(health, 0))
        state.maxHealth = Double(maxHealth)
        state.level = level
        state.experience = experience
        state.experienceNeeded = GameBalance.experienceNeeded(level: level)
        state.wave = waveIndex + 1
        state.totalWaves = GameBalance.totalWaves
        state.waveSecondsLeft = isBossWave ? nil : max(Int((currentWave.duration - waveClock).rounded(.up)), 0)
        if let boss, !boss.isDead { state.bossHealth = Double(boss.health / boss.maxHealth) }
        state.kills = kills
        state.resources = resources
        state.elapsed = Int(elapsed)
        coordinator?.sceneHUD(state)

        let cooldown = dashReadyAt - clock
        dashLabel.text = cooldown > 0 ? String(Int(cooldown.rounded(.up))) : ""
        dashButton.alpha = cooldown > 0 ? 0.45 : 1
        dashButton.childNode(withName: "icon")?.alpha = cooldown > 0 ? 0.25 : 1
    }
}
