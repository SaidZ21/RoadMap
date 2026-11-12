import SpriteKit
import UIKit

// Управление: плавающий джойстик под пальцем и кнопка рывка в правом нижнем углу.
extension GameScene {
    private static let joystickRadius: CGFloat = 56

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isRunning, health > 0 else { return }
        for touch in touches {
            let point = touch.location(in: cam)
            if point.distance(to: dashButton.position) < 54 {
                dash()
            } else if joystickTouch == nil {
                joystickTouch = touch
                joystickOrigin = point
                joystickBase.position = point
                joystickKnob.position = point
                joystickBase.isHidden = false
                joystickKnob.isHidden = false
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = joystickTouch, touches.contains(touch) else { return }
        let point = touch.location(in: cam)
        var offset = joystickOrigin.vector(to: point)
        // Если палец ушёл за край, основание джойстика подтягивается за ним.
        if offset.length > Self.joystickRadius {
            let excess = offset.normalized * (offset.length - Self.joystickRadius)
            joystickOrigin = joystickOrigin + excess
            joystickBase.position = joystickOrigin
            offset = joystickOrigin.vector(to: point)
        }
        joystickKnob.position = point
        let strength = offset.length / Self.joystickRadius
        moveVector = strength < 0.12 ? .zero : offset.normalized * min(strength, 1)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = joystickTouch, touches.contains(touch) { releaseJoystick() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        releaseJoystick()
    }

    func releaseJoystick() {
        joystickTouch = nil
        moveVector = .zero
        joystickBase.isHidden = true
        joystickKnob.isHidden = true
    }

    /// Рывок в сторону движения: короткая неуязвимость и уход из окружения.
    func dash() {
        guard clock >= dashReadyAt, !isDashing else { return }
        dashDirection = moveVector.length > 0.1 ? moveVector.normalized : facing
        dashUntil = clock + GameBalance.dashDuration
        dashReadyAt = clock + dashCooldown
        GameAudio.play("evo_dash", on: self)
        Haptics.tap()
        for step in 0..<4 {
            let ghost = SKSpriteNode(texture: playerBody.texture)
            ghost.size = playerBody.size
            ghost.xScale = playerBody.xScale
            ghost.alpha = 0
            ghost.zPosition = playerNode.zPosition - 1
            world.addChild(ghost)
            ghost.run(.sequence([
                .wait(forDuration: Double(step) * 0.04),
                .run { [weak self, weak ghost] in
                    guard let self, let ghost else { return }
                    ghost.position = self.playerNode.position
                    ghost.alpha = 0.45
                },
                .fadeOut(withDuration: 0.25),
                .removeFromParent()
            ]))
        }
    }

    func updatePlayer(_ delta: TimeInterval) {
        let step = CGFloat(delta)
        var velocity = moveVector * moveSpeed
        if isDashing {
            velocity = dashDirection * (moveSpeed * GameBalance.dashSpeedMultiplier)
        } else if moveVector.length > 0.1 {
            facing = moveVector.normalized
        }
        playerNode.position = (playerNode.position + velocity * step).clamped(half: GameBalance.arenaHalfSize - 18)
        playerNode.zPosition = -playerNode.position.y

        // Эмодзи смотрят влево, поэтому при движении вправо спрайт отражается.
        if abs(facing.dx) > 0.15 { playerBody.xScale = facing.dx > 0 ? -1 : 1 }
        let isMoving = velocity.length > 1
        playerBody.position.y = isMoving ? abs(sin(CGFloat(clock) * 14)) * 4 : 0
        playerBody.alpha = clock < invulnerableUntil && Int(clock * 20) % 2 == 0 ? 0.35 : 1

        if regeneration > 0, health > 0, health < maxHealth {
            health = min(maxHealth, health + regeneration * step)
        }
    }

    func updateCamera() {
        var position = playerNode.position
        if clock < shakeUntil {
            position.x += CGFloat.random(in: -shakePower...shakePower)
            position.y += CGFloat.random(in: -shakePower...shakePower)
        }
        cam.position = position
    }

    func shake(_ power: CGFloat, duration: TimeInterval = 0.18) {
        shakePower = max(power, clock < shakeUntil ? shakePower : 0)
        shakeUntil = max(shakeUntil, clock + duration)
    }
}
