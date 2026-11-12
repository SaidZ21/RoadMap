import SwiftUI

/// Итог забега. Показывает уже начисленные награды: повторное открытие ничего не добавляет.
struct GameResultView: View {
    let summary: RunSummary
    let onClose: () -> Void

    private var isVictory: Bool { summary.result == .victory }

    var body: some View {
        VStack(spacing: 16) {
            Text(isVictory ? "🏆" : "🦴").font(.system(size: 64))
            Text(summary.result.title)
                .font(.system(size: 32, weight: .black, design: .rounded))
            Text(isVictory ? "Тираннозавр повержен. Племя ликует!"
                           : "Джунгли оказались сильнее. Награда за пройденное сохранена.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)

            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    stat("Время", GameResultView.clock(summary.durationSeconds))
                    stat("Волна", "\(summary.wave) из \(GameBalance.totalWaves)")
                }
                GridRow {
                    stat("Побеждено", "\(summary.kills)")
                    stat("Опыт", "+\(summary.experience)")
                }
                GridRow {
                    stat("Ресурсы", "+\(summary.resources) 🍖")
                        .gridCellColumns(2)
                }
            }

            Button(action: onClose) {
                Text("В лагерь").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.sage)
        }
        .padding(24)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
