import SwiftUI
import UIKit

enum Palette {
    static let keys = ["blue", "indigo", "purple", "pink", "red", "orange", "yellow", "green", "mint", "teal", "cyan", "brown", "gray"]

    static func color(_ key: String) -> Color {
        switch key {
        case "blue": .blue
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "mint": .mint
        case "teal": .teal
        case "cyan": .cyan
        case "brown": .brown
        default: .gray
        }
    }

    static let highlightKeys = ["yellow", "green", "blue", "pink", "purple"]

    /// Цвет выделения в формате CSS для EPUB.
    static func highlightCSS(_ key: String) -> String {
        switch key {
        case "green": "rgba(52, 199, 89, 0.38)"
        case "blue": "rgba(10, 132, 255, 0.32)"
        case "pink": "rgba(255, 55, 95, 0.32)"
        case "purple": "rgba(175, 82, 222, 0.34)"
        default: "rgba(255, 204, 0, 0.45)"
        }
    }

    static func highlightUIColor(_ key: String) -> UIColor {
        switch key {
        case "green": UIColor.systemGreen
        case "blue": UIColor.systemBlue
        case "pink": UIColor.systemPink
        case "purple": UIColor.systemPurple
        default: UIColor.systemYellow
        }
    }
}

enum Symbols {
    static let areas = ["square.stack.3d.up", "book", "figure.run", "brain.head.profile", "briefcase", "banknote", "heart",
                        "globe", "graduationcap", "paintpalette", "music.note", "leaf", "house", "person.2", "sparkles", "hammer"]
    static let habits = ["checkmark", "book", "figure.run", "drop", "bed.double", "leaf", "brain.head.profile", "pencil",
                         "dumbbell", "fork.knife", "sun.max", "moon", "heart", "pills", "character.book.closed", "figure.mind.and.body"]
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

extension Color {
    static let screen = Color(.systemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Оформление строки List в виде отдельной карточки.
    func cardRow() -> some View {
        self.listRowSeparator(.hidden)
            .listRowBackground(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.card)
                    .padding(.vertical, 3)
            )
    }

    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden).background(Color.screen.ignoresSafeArea())
    }
}

struct ProgressRing: View {
    var progress: Double
    var color: Color = .accentColor
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.6), value: progress)
        }
        .accessibilityElement()
        .accessibilityLabel("Прогресс")
        .accessibilityValue("\(Int((progress * 100).rounded())) процентов")
    }
}

struct ProgressBar: View {
    var progress: Double
    var color: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                Capsule().fill(color.gradient)
                    .frame(width: max(height, geo.size.width * min(max(progress, 0), 1)))
                    .opacity(progress > 0 ? 1 : 0)
                    .animation(.spring(duration: 0.5), value: progress)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            trailing
        }
        .padding(.horizontal, 4)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct IconBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct Chip: View {
    let title: String
    var symbol: String?
    var isSelected: Bool = false
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.caption) }
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .background(isSelected ? AnyShapeStyle(color) : AnyShapeStyle(Color.card), in: Capsule())
    }
}

/// Кружок-отметка для задач и привычек.
struct CheckCircle: View {
    let isOn: Bool
    var color: Color = .accentColor
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().strokeBorder(isOn ? color : Color.secondary.opacity(0.4), lineWidth: 2)
            if isOn {
                Circle().fill(color)
                Image(systemName: "checkmark").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .animation(.spring(duration: 0.3), value: isOn)
    }
}

struct ColorPickerRow: View {
    @Binding var selection: String
    var keys: [String] = Palette.keys

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(keys, id: \.self) { key in
                    Circle()
                        .fill(Palette.color(key))
                        .frame(width: 30, height: 30)
                        .overlay {
                            if key == selection {
                                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                            }
                        }
                        .onTapGesture { selection = key }
                        .accessibilityLabel(key)
                        .accessibilityAddTraits(key == selection ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

struct SymbolPickerRow: View {
    @Binding var selection: String
    let symbols: [String]
    var color: Color = .accentColor

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(symbols, id: \.self) { symbol in
                    Image(systemName: symbol)
                        .font(.body.weight(.medium))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(symbol == selection ? Color.white : Color.primary)
                        .background(symbol == selection ? AnyShapeStyle(color) : AnyShapeStyle(Color(.tertiarySystemFill)),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture { selection = symbol }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// Необязательная дата в форме: переключатель + выбор.
struct OptionalDatePicker: View {
    let title: String
    @Binding var date: Date?
    var components: DatePickerComponents = .date
    var defaultDate: Date = Date()

    var body: some View {
        Toggle(title, isOn: Binding(
            get: { date != nil },
            set: { date = $0 ? (date ?? defaultDate) : nil }
        ))
        if let current = date {
            DatePicker(title, selection: Binding(get: { current }, set: { date = $0 }), displayedComponents: components)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

extension Date {
    var shortDay: String { formatted(.dateTime.day().month(.abbreviated)) }
    var timeText: String { formatted(date: .omitted, time: .shortened) }
    var relativeDay: String {
        let cal = Calendar.current
        if cal.isDateInToday(self) { return "Сегодня" }
        if cal.isDateInTomorrow(self) { return "Завтра" }
        if cal.isDateInYesterday(self) { return "Вчера" }
        return formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

func durationText(seconds: Int) -> String {
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) мин" }
    let rest = minutes % 60
    return rest == 0 ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(rest) мин"
}
