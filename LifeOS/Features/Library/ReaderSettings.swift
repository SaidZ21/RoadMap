import SwiftUI

/// Фон страницы при чтении.
enum ReaderTheme: String, CaseIterable {
    case auto, light, white, sepia, gray, green, blue, dark, black

    var title: String {
        switch self {
        case .auto: "Авто"
        case .light: "Бумага"
        case .white: "Белый"
        case .sepia: "Сепия"
        case .gray: "Серый"
        case .green: "Зелёный"
        case .blue: "Голубой"
        case .dark: "Ночь"
        case .black: "Чёрный"
        }
    }

    func resolved(_ scheme: ColorScheme) -> ReaderTheme {
        self == .auto ? (scheme == .dark ? .dark : .light) : self
    }

    /// Фон, текст, ссылки (hex).
    private var colors: (bg: String, fg: String, link: String) {
        switch self {
        case .auto, .light: ("#FCF9F3", "#2D2722", "#B5593C")
        case .white: ("#FFFFFF", "#1C1C1E", "#B5593C")
        case .sepia: ("#F1E6CC", "#3B2F20", "#9A4A2F")
        case .gray: ("#E4E2DD", "#2A2927", "#9A4A2F")
        case .green: ("#DCE8D5", "#23301F", "#7A4A2A")
        case .blue: ("#DDE7F0", "#1F2A36", "#8A4A30")
        case .dark: ("#1B1916", "#E9E3D8", "#E0906F")
        case .black: ("#000000", "#D8D8D8", "#E0906F")
        }
    }

    var isDark: Bool { self == .dark || self == .black }

    /// Аргументы для lifeosSetTheme: цвета и нужно ли перекрашивать собственные цвета книги.
    var scriptArguments: String {
        let c = colors
        let force = self != .light && self != .white && self != .auto
        return "'\(c.bg)', '\(c.fg)', '\(c.link)', \(force)"
    }

    var background: UIColor {
        let hex = colors.bg.dropFirst()
        let value = UInt32(hex, radix: 16) ?? 0xFFFFFF
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// Настройки чтения: цвет фона, размер шрифта и вид листания.
struct ReaderSettingsSheet: View {
    @Binding var themeSetting: String
    @Binding var fontScale: Int
    /// Листание страницами или лентой (только для текстовой читалки).
    var paged: Binding<Bool>?
    @AppStorage(PaceMarkStore.settingKey) private var rememberPlace = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Цвет фона").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                        ForEach(ReaderTheme.allCases, id: \.self) { theme in
                            let selected = themeSetting == theme.rawValue
                            Button {
                                themeSetting = theme.rawValue
                                Haptics.tap()
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        if theme == .auto {
                                            Circle().fill(LinearGradient(colors: [Color(uiColor: ReaderTheme.light.background), Color(uiColor: ReaderTheme.dark.background)],
                                                                         startPoint: .leading, endPoint: .trailing))
                                        } else {
                                            Circle().fill(Color(uiColor: theme.background))
                                        }
                                        Text("Аа").font(.callout.weight(.medium)).fontDesign(.serif)
                                            .foregroundStyle(theme.isDark ? Color.white : Color.black)
                                            .opacity(theme == .auto ? 0 : 1)
                                    }
                                    .frame(width: 48, height: 48)
                                    .overlay { Circle().strokeBorder(selected ? Brand.accent : Color.secondary.opacity(0.3), lineWidth: selected ? 3 : 1) }
                                    Text(theme.title).font(.caption2).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Фон: \(theme.title)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Размер шрифта").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { fontScale = max(fontScale - 10, 70) } label: {
                            Text("А").font(.callout).frame(maxWidth: .infinity).padding(.vertical, 12)
                        }
                        .accessibilityLabel("Мельче")
                        Text("\(fontScale)%").font(.subheadline.monospacedDigit()).frame(width: 56)
                        Button { fontScale = min(fontScale + 10, 220) } label: {
                            Text("А").font(.title2).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .accessibilityLabel("Крупнее")
                    }
                    .buttonStyle(.bordered)
                }
                if let paged {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Листание").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Picker("Листание", selection: paged) {
                            Text("Страницы").tag(true)
                            Text("Лента").tag(false)
                        }
                        .pickerStyle(.segmented)
                        Text(paged.wrappedValue
                             ? "Как в бумажной книге: свайп или касание края экрана — следующая страница, в конце главы — следующая глава."
                             : "Глава прокручивается сверху вниз одной длинной страницей.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $rememberPlace) {
                        Label("Запоминать, где остановился", systemImage: "bookmark")
                    }
                    .tint(Brand.accent)
                    Text("Ведущая подсветка оставит метку там, где вы её остановили, а «Продолжить» запустит её с этого места.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Настройки чтения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.height(paged == nil ? 500 : 620), .large])
    }
}
