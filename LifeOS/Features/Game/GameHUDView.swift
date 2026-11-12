import SwiftUI

/// Верхняя панель забега: здоровье, опыт, волна, босс. Обновляется отдельно от сцены.
struct GameHUDView: View {
    let coordinator: GameCoordinator

    var body: some View {
        let hud = coordinator.hud
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Button { coordinator.pause() } label: {
                    Image(systemName: "pause.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Пауза")

                VStack(spacing: 5) {
                    bar(value: hud.health / max(hud.maxHealth, 1), colors: [.red, .orange], height: 14) {
                        Text("\(Int(hud.health.rounded(.up))) / \(Int(hud.maxHealth))")
                            .font(.system(size: 10, weight: .heavy).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    bar(value: Double(hud.experience) / Double(max(hud.experienceNeeded, 1)), colors: [.green, .mint], height: 7) {
                        EmptyView()
                    }
                }
                .padding(.top, 4)

                Text("Ур. \(hud.level)")
                    .font(.subheadline.weight(.heavy).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.4), in: Capsule())
            }

            HStack(spacing: 8) {
                chip(hud.waveSecondsLeft.map { "Волна \(hud.wave)/\(hud.totalWaves) · \($0) с" } ?? "Финальная волна")
                Spacer()
                chip("🍖 \(hud.resources)")
                chip("☠️ \(hud.kills)")
            }
            .allowsHitTesting(false)

            if let boss = hud.bossHealth {
                VStack(spacing: 3) {
                    Text("🦖 Тираннозавр").font(.caption.weight(.heavy)).foregroundStyle(.white)
                    bar(value: boss, colors: [.purple, .pink], height: 12) { EmptyView() }
                }
                .padding(.horizontal, 30)
                .allowsHitTesting(false)
            }

            if let banner = coordinator.banner {
                Text(banner)
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 3)
                    .padding(.top, 30)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .animation(.spring(duration: 0.35), value: coordinator.banner)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.4), in: Capsule())
    }

    private func bar<Label: View>(value: Double, colors: [Color], height: CGFloat,
                                  @ViewBuilder label: () -> Label) -> some View {
        let caption = label()
        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.45))
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geometry.size.width * min(max(value, 0), 1)))
                    .opacity(value > 0 ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: value)
            }
            .overlay { caption }
        }
        .frame(height: height)
        .allowsHitTesting(false)
    }
}
