import SwiftUI
import SwiftData

/// Лагерь: три постройки с постоянными улучшениями за ресурсы из экспедиций.
struct CampView: View {
    @Bindable var profile: EvolutionProfile
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Лагерь") {
                Text("🍖 \(profile.resources)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            VStack(spacing: 12) {
                ForEach(CampBuilding.allCases) { building in
                    row(building)
                }
            }
            .card()
        }
    }

    private func row(_ building: CampBuilding) -> some View {
        let level = GameProgressService.level(of: building, profile)
        return HStack(spacing: 12) {
            Text(building.emoji)
                .font(.system(size: 30))
                .frame(width: 50, height: 50)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(building.title).font(.subheadline.weight(.semibold))
                    HStack(spacing: 3) {
                        ForEach(0..<CampBuilding.maxLevel, id: \.self) { index in
                            Circle()
                                .fill(index < level ? Color.orange : Color.secondary.opacity(0.25))
                                .frame(width: 6, height: 6)
                        }
                    }
                    .accessibilityLabel("Уровень \(level) из \(CampBuilding.maxLevel)")
                }
                Text(level == 0 ? building.detail : "Сейчас: \(building.effect(level: level))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let cost = building.cost(level: level) {
                Button {
                    if GameProgressService.upgrade(building, profile, context) { Haptics.success() }
                } label: {
                    Text("🍖 \(cost)").font(.caption.weight(.bold).monospacedDigit())
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.orange)
                .disabled(profile.resources < cost)
                .accessibilityLabel("Улучшить \(building.title) за \(cost) ресурсов")
            } else {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.orange)
                    .accessibilityLabel("Улучшено полностью")
            }
        }
    }
}
