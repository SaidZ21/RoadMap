import SpriteKit
import UIKit

/// Детерминированный генератор: одна и та же экспедиция всегда получает одну и ту же арену.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Графика игры: персонаж — спрайты стадий эволюции из каталога ресурсов, противники и окружение —
/// системные эмодзи, отрисованные в текстуры, земля, свечение и тени — процедурные.
@MainActor
enum GameArt {
    private static var cache: [String: SKTexture] = [:]

    private static func cached(_ key: String, _ make: () -> SKTexture) -> SKTexture {
        if let texture = cache[key] { return texture }
        let texture = make()
        cache[key] = texture
        return texture
    }

    private static func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> SKTexture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
        return SKTexture(image: image)
    }

    static func emoji(_ text: String, size: CGFloat) -> SKTexture {
        cached("emoji|\(text)|\(Int(size))") {
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size)]
            let string = text as NSString
            let bounds = string.size(withAttributes: attributes)
            return render(CGSize(width: ceil(bounds.width), height: ceil(bounds.height))) { _ in
                string.draw(at: .zero, withAttributes: attributes)
            }
        }
    }

    /// Спрайт по имени картинки из каталога ресурсов; если такой картинки нет, имя рисуется как эмодзи.
    /// Возвращает текстуру и размер узла со стороной `size` по большей стороне.
    static func sprite(_ name: String, size: CGFloat) -> (texture: SKTexture, size: CGSize) {
        guard let image = UIImage(named: name) else {
            let texture = emoji(name, size: size)
            return (texture, texture.size())
        }
        let texture = cached("image|\(name)") { SKTexture(image: image) }
        let scale = size / max(image.size.width, image.size.height, 1)
        return (texture, CGSize(width: image.size.width * scale, height: image.size.height * scale))
    }

    /// Мягкое круглое свечение: плотное в центре, прозрачное по краю.
    static func glow(radius: CGFloat, color: UIColor) -> SKTexture {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return cached("glow|\(Int(radius))|\(Int(r * 255))|\(Int(g * 255))|\(Int(b * 255))|\(Int(a * 255))") {
            render(CGSize(width: radius * 2, height: radius * 2)) { context in
                let colors = [color.cgColor, color.withAlphaComponent(a * 0.45).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                                locations: [0, 0.45, 1]) else { return }
                let center = CGPoint(x: radius, y: radius)
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                           endRadius: radius, options: [])
            }
        }
    }

    static func disc(radius: CGFloat, fill: UIColor, stroke: UIColor? = nil) -> SKTexture {
        cached("disc|\(Int(radius))|\(fill.description)|\(stroke?.description ?? "")") {
            render(CGSize(width: radius * 2, height: radius * 2)) { context in
                let rect = CGRect(x: 1.5, y: 1.5, width: radius * 2 - 3, height: radius * 2 - 3)
                context.setFillColor(fill.cgColor)
                context.fillEllipse(in: rect)
                if let stroke {
                    context.setStrokeColor(stroke.cgColor)
                    context.setLineWidth(2)
                    context.strokeEllipse(in: rect)
                }
            }
        }
    }

    static func shadow(width: CGFloat) -> SKTexture {
        cached("shadow|\(Int(width))") {
            render(CGSize(width: width, height: width * 0.42)) { context in
                context.setFillColor(UIColor.black.withAlphaComponent(0.28).cgColor)
                context.fillEllipse(in: CGRect(x: 0, y: 0, width: width, height: width * 0.42))
            }
        }
    }

    /// Плитка травы. Пятна и травинки не доходят до краёв, поэтому плитки стыкуются без швов.
    static func ground() -> SKTexture {
        cached("ground") {
            let side: CGFloat = 256
            return render(CGSize(width: side, height: side)) { context in
                var random = SeededGenerator(seed: 20_240_611)
                context.setFillColor(UIColor(red: 0.33, green: 0.55, blue: 0.27, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                for index in 0..<18 {
                    let radius = CGFloat.random(in: 16...42, using: &random)
                    let x = CGFloat.random(in: radius...(side - radius), using: &random)
                    let y = CGFloat.random(in: radius...(side - radius), using: &random)
                    let light = index % 2 == 0
                    let tint = light ? UIColor(red: 0.45, green: 0.66, blue: 0.32, alpha: 0.28)
                                     : UIColor(red: 0.22, green: 0.42, blue: 0.2, alpha: 0.24)
                    context.setFillColor(tint.cgColor)
                    context.fillEllipse(in: CGRect(x: x - radius, y: y - radius * 0.7, width: radius * 2, height: radius * 1.4))
                }
                context.setLineCap(.round)
                context.setLineWidth(1.6)
                for _ in 0..<70 {
                    let x = CGFloat.random(in: 8...(side - 8), using: &random)
                    let y = CGFloat.random(in: 8...(side - 8), using: &random)
                    let height = CGFloat.random(in: 4...8, using: &random)
                    let dark = Bool.random(using: &random)
                    context.setStrokeColor((dark ? UIColor(red: 0.18, green: 0.38, blue: 0.17, alpha: 0.7)
                                                 : UIColor(red: 0.56, green: 0.76, blue: 0.38, alpha: 0.7)).cgColor)
                    context.move(to: CGPoint(x: x - 2.5, y: y - height))
                    context.addLine(to: CGPoint(x: x, y: y))
                    context.addLine(to: CGPoint(x: x + 2.5, y: y - height))
                    context.strokePath()
                }
                for _ in 0..<5 {
                    let x = CGFloat.random(in: 12...(side - 12), using: &random)
                    let y = CGFloat.random(in: 12...(side - 12), using: &random)
                    context.setFillColor(UIColor(red: 1, green: 0.93, blue: 0.55, alpha: 0.85).cgColor)
                    context.fillEllipse(in: CGRect(x: x, y: y, width: 3.5, height: 3.5))
                }
            }
        }
    }

    /// Затемнение по краям экрана.
    static func vignette(size: CGSize) -> SKTexture {
        render(size) { context in
            let colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0).cgColor,
                          UIColor(red: 0.02, green: 0.1, blue: 0.04, alpha: 0.5).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                            locations: [0, 0.55, 1]) else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = (size.width * size.width + size.height * size.height).squareRoot() / 2
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                       endRadius: radius, options: [.drawsAfterEndLocation])
        }
    }
}

/// Звуки игры: короткие эффекты, синтезированные скриптом tools/make_sounds.py.
@MainActor
enum GameAudio {
    static let settingKey = "evolutionSound"
    private static var lastPlayed: [String: TimeInterval] = [:]
    private static var actions: [String: SKAction] = [:]

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    static func play(_ name: String, on node: SKNode, minInterval: TimeInterval = 0.05) {
        guard isEnabled else { return }
        let now = CACurrentMediaTime()
        if let last = lastPlayed[name], now - last < minInterval { return }
        lastPlayed[name] = now
        if actions[name] == nil {
            // Отсутствующий файл привёл бы к исключению внутри SpriteKit, поэтому наличие проверяется заранее.
            guard Bundle.main.url(forResource: name, withExtension: "wav") != nil else { return }
            actions[name] = SKAction.playSoundFileNamed(name + ".wav", waitForCompletion: false)
        }
        if let action = actions[name] { node.run(action) }
    }
}
