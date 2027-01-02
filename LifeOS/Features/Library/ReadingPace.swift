import SwiftUI
import UIKit

/// Ведущая подсветка при чтении: по строке идёт цветная полоса, текущее слово подсвечено сильнее.
/// Темп задаётся в словах в минуту (база) × множитель скорости; длинные слова и знаки препинания
/// получают больше времени, как при естественном чтении.
enum PaceState: Equatable {
    case off, running, paused
}

enum PaceSettings {
    static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 2]
    static let baseOptions: [Int] = [150, 200, 250, 300]
    static let defaultBase = 200

    static func speedTitle(_ speed: Double) -> String {
        speed == speed.rounded() ? "\(Int(speed))×" : "\(speed.formatted(.number.precision(.fractionLength(0...2))))×"
    }
}

/// Цвета подбирались для долгого чтения: низкая насыщенность и прозрачность, чтобы не слепить
/// и не снижать контраст букв. По умолчанию — мятный: к зелёно-голубому глаз наиболее чувствителен,
/// поэтому даже слабый оттенок хорошо заметен и не утомляет; он также не путается с жёлтыми выделениями.
enum PaceColor: String, CaseIterable, Identifiable {
    case mint, sand, sky

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mint: "Мята (рекомендуется)"
        case .sand: "Песок — тёплый"
        case .sky: "Небо — спокойный"
        }
    }

    private func rgb(dark: Bool) -> (Double, Double, Double) {
        switch self {
        case .mint: dark ? (102, 224, 180) : (38, 178, 136)
        case .sand: dark ? (255, 200, 120) : (240, 160, 40)
        case .sky: dark ? (125, 182, 255) : (64, 140, 255)
        }
    }

    /// Полоса текущей строки — едва заметный фон.
    func lineAlpha(dark: Bool) -> Double { dark ? 0.22 : 0.17 }
    /// Текущее слово — отчётливее, но буквы остаются контрастными.
    func wordAlpha(dark: Bool) -> Double { dark ? 0.36 : 0.34 }

    func lineCSS(dark: Bool) -> String { css(dark: dark, alpha: lineAlpha(dark: dark)) }
    func wordCSS(dark: Bool) -> String { css(dark: dark, alpha: wordAlpha(dark: dark)) }

    func lineColor(dark: Bool) -> UIColor { uiColor(dark: dark, alpha: lineAlpha(dark: dark)) }
    func wordColor(dark: Bool) -> UIColor { uiColor(dark: dark, alpha: wordAlpha(dark: dark)) }

    var swatch: Color {
        let (r, g, b) = rgb(dark: false)
        return Color(red: r / 255, green: g / 255, blue: b / 255)
    }

    private func css(dark: Bool, alpha: Double) -> String {
        let (r, g, b) = rgb(dark: dark)
        return "rgba(\(Int(r)), \(Int(g)), \(Int(b)), \(alpha))"
    }

    private func uiColor(dark: Bool, alpha: Double) -> UIColor {
        let (r, g, b) = rgb(dark: dark)
        return UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: alpha)
    }
}

enum PaceTiming {
    /// Время показа слова в секундах. Та же формула продублирована в скрипте EPUB-ридера.
    static func duration(of word: String, wpm: Double) -> Double {
        let base = 60.0 / max(wpm, 30)
        var factor = word.unicodeScalars.contains(where: isCJK) ? 0.55 : min(1.8, max(0.6, 0.55 + Double(word.count) * 0.075))
        if let last = word.last {
            if ".!?…。！？".contains(last) { factor += 0.9 } else if ",;:—–，；：、)".contains(last) { factor += 0.35 }
        }
        return base * factor
    }

    /// Слова для ведущей подсветки: иероглифы по одному, остальное — по пробелам.
    /// Возвращает места слов в тексте (в единицах UTF-16, как их понимает PDFKit).
    static func words(in text: String) -> [NSRange] {
        var words: [NSRange] = []
        var position = 0, start = 0
        func endWord() {
            if position > start { words.append(NSRange(location: start, length: position - start)) }
        }
        for scalar in text.unicodeScalars {
            let length = UTF16.width(scalar)
            if isCJK(scalar) {
                endWord()
                words.append(NSRange(location: position, length: length))
                start = position + length
            } else if scalar.properties.isWhitespace {
                endWord()
                start = position + length
            }
            position += length
        }
        endWord()
        return words
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x9FFF, 0xF900...0xFAFF, 0x3040...0x30FF: true
        default: false
        }
    }
}

// MARK: Место остановки

/// Где остановилась ведущая подсветка. В текстовом ридере (EPUB и PDF в режиме «Текст»): глава и смещение
/// слова в её тексте; в постраничном PDF: страница и номер слова на ней.
struct PaceMark: Codable, Equatable {
    var spine: Int
    var offset: Int
    var word: String = ""
}

/// Метки хранятся отдельно для текстового и постраничного режима: у одного PDF они не совпадают.
enum PaceMarkStore {
    enum Kind: String { case text, page }

    /// Настройка «Запоминать, где остановился» (по умолчанию включена).
    static let settingKey = "paceRememberPlace"

    private static func key(_ uid: UUID, _ kind: Kind) -> String { "paceMark.\(kind.rawValue).\(uid.uuidString)" }

    static func load(_ uid: UUID, _ kind: Kind) -> PaceMark? {
        guard let data = UserDefaults.standard.data(forKey: key(uid, kind)) else { return nil }
        return try? JSONDecoder().decode(PaceMark.self, from: data)
    }

    static func save(_ mark: PaceMark, _ uid: UUID, _ kind: Kind) {
        guard let data = try? JSONEncoder().encode(mark) else { return }
        UserDefaults.standard.set(data, forKey: key(uid, kind))
    }

    static func clear(_ uid: UUID, _ kind: Kind? = nil) {
        for item in kind.map({ [$0] }) ?? [.text, .page] {
            UserDefaults.standard.removeObject(forKey: key(uid, item))
        }
    }

    /// Цвета метки: строка слегка подсвечена фирменным цветом и подчёркнута, на поле — полоса.
    static func bandCSS(dark: Bool) -> String { dark ? "rgba(224, 145, 112, 0.16)" : "rgba(181, 89, 60, 0.10)" }
    static func accentCSS(dark: Bool) -> String { dark ? "rgb(224, 145, 112)" : "rgb(181, 89, 60)" }
}

/// Кнопки поверх ридера, когда есть метка: продолжить с неё или начать с текущего экрана.
struct PaceResumeButtons: View {
    let word: String
    let onResume: () -> Void
    let onStartHere: () -> Void
    let onClear: () -> Void
    /// В ряд (режим страниц: кнопки на нижнем поле страницы) или столбиком.
    var horizontal = false

    var body: some View {
        let layout = horizontal ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
                                : AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
        layout {
            Button(action: onStartHere) {
                Label("Отсюда", systemImage: "play")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Подсветка начнётся с первой строки на экране")

            Button(action: onResume) {
                VStack(alignment: .leading, spacing: 1) {
                    Label("Продолжить", systemImage: "bookmark.fill")
                        .font(.subheadline.weight(.semibold))
                    if !word.isEmpty {
                        Text("с «\(word)»").font(.caption2).opacity(0.85).lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Brand.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            .accessibilityLabel("Продолжить с места остановки")
            .contextMenu {
                Button("Убрать отметку", systemImage: "bookmark.slash", role: .destructive, action: onClear)
            }
        }
    }
}

/// Кнопка «Запуск» поверх ридера.
struct PaceStartButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Запуск", systemImage: "play.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .accessibilityHint("Ведущая подсветка пойдёт по тексту слово за словом")
    }
}

/// Панель управления ведущей подсветкой: пауза, скорость, цвет и базовый темп, остановка.
struct PaceBar: View {
    let state: PaceState
    @Binding var speed: Double
    @Binding var colorKey: String
    @Binding var baseWPM: Int
    @Binding var rememberPlace: Bool
    let onToggle: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(PaceSettings.speeds, id: \.self) { value in
                    Button {
                        speed = value
                        Haptics.tap()
                    } label: {
                        Text(PaceSettings.speedTitle(value))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(speed == value ? Color.white : Color.primary)
                            .background(speed == value ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(Color(.tertiarySystemFill)),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Скорость \(PaceSettings.speedTitle(value))")
                    .accessibilityAddTraits(speed == value ? .isSelected : [])
                }
            }

            HStack(spacing: 14) {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.body)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Остановить")

                Button(action: onToggle) {
                    Image(systemName: state == .running ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Brand.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(state == .running ? "Пауза" : "Продолжить")

                Menu {
                    Picker("Цвет подсветки", selection: $colorKey) {
                        ForEach(PaceColor.allCases) { color in
                            Text(color.title).tag(color.rawValue)
                        }
                    }
                    Picker("Темп на 1×", selection: $baseWPM) {
                        ForEach(PaceSettings.baseOptions, id: \.self) { value in
                            Text("\(value) слов/мин").tag(value)
                        }
                    }
                    Toggle("Запоминать, где остановился", systemImage: "bookmark", isOn: $rememberPlace)
                } label: {
                    Circle()
                        .fill((PaceColor(rawValue: colorKey) ?? .mint).swatch.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel("Цвет и темп")
            }

            Text(statusText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private var statusText: String {
        let wpm = Int((Double(baseWPM) * speed).rounded())
        let prefix = state == .paused ? "Пауза · " : ""
        return "\(prefix)≈ \(wpm) слов/мин · коснитесь текста, чтобы остановиться"
    }
}
