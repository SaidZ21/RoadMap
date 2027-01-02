import SwiftUI
import SwiftData
import UIKit

/// Что можно сделать с выделенным в книге текстом.
enum ReaderAction {
    case favorite, highlight, comment, word
}

/// Слово или короткая фраза, которую из книги добавляют в карточки.
struct WordPick: Identifiable {
    /// Длиннее — уже предложение: для иероглифов и для букв предел разный.
    static let maxLength = 40
    private static let maxHanzi = 12
    static let hint = "Выделите одно слово или короткую фразу"

    let id = UUID()
    let text: String

    init?(selection: String) {
        text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= (Chinese.containsHanzi(text) ? Self.maxHanzi : Self.maxLength) else { return nil }
    }
}

/// Пункты, которые добавляются в системное меню выделенного текста в ридерах.
enum ReaderMenu {
    static func make(_ handler: @escaping (ReaderAction) -> Void) -> UIMenu {
        UIMenu(title: "", options: .displayInline, children: [
            UIAction(title: "В избранное", image: UIImage(systemName: "star")) { _ in handler(.favorite) },
            UIAction(title: "Выделить", image: UIImage(systemName: "highlighter")) { _ in handler(.highlight) },
            UIAction(title: "Заметка", image: UIImage(systemName: "text.bubble")) { _ in handler(.comment) },
            UIAction(title: "В слова", image: UIImage(systemName: "character.book.closed")) { _ in handler(.word) }
        ])
    }
}

/// Панель действий над выделенным текстом. Главная кнопка — сохранить цитату в избранное.
struct SelectionBar: View {
    let onHighlight: (String) -> Void
    let onQuote: () -> Void
    let onComment: () -> Void
    let onCopy: () -> Void
    /// Показывается, когда выделено слово или короткая фраза.
    var onWord: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Button(action: onQuote) {
                Label("Сохранить в избранное", systemImage: "star.fill")
            }
            .buttonStyle(GradientButtonStyle())

            HStack(spacing: 0) {
                ForEach(Palette.highlightKeys, id: \.self) { key in
                    Button { onHighlight(key) } label: {
                        Circle()
                            .fill(Color(uiColor: Palette.highlightUIColor(key)))
                            .frame(width: 30, height: 30)
                            .overlay { Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5) }
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Выделить цветом \(key)")
                }
                Divider().frame(height: 26).padding(.horizontal, 4)
                Button(action: onComment) {
                    Image(systemName: "text.bubble").font(.title3).frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Выделить с заметкой")
                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc").font(.title3).frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Скопировать")
                if let onWord {
                    Button(action: onWord) {
                        Image(systemName: "character.book.closed").font(.title3).frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Добавить в слова")
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Подсказка в ридере, пока пользователь ни разу не выделял текст.
struct ReaderHint: View {
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.tap.fill").foregroundStyle(.white)
            Text("Удерживайте палец на тексте, чтобы выделить его и сохранить цитату в избранное")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.white.opacity(0.9)).padding(6)
            }
            .accessibilityLabel("Скрыть подсказку")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

enum ReadingStats {
    static func seconds(on day: Date, _ sessions: [ReadingSession]) -> Int {
        sessions.filter { $0.day.isSameDay(as: day) }.map(\.seconds).reduce(0, +)
    }

    /// Сколько дней подряд было чтение (сегодняшний день не обрывает серию, пока не закончился).
    static func streak(_ sessions: [ReadingSession]) -> Int {
        let days = Set(sessions.filter { $0.seconds > 0 }.map { $0.day.startOfDay })
        var day = Date().startOfDay
        if !days.contains(day) { day = day.adding(days: -1) }
        var count = 0
        while days.contains(day), count < 3650 {
            count += 1
            day = day.adding(days: -1)
        }
        return count
    }
}

/// Дневная цель чтения: кольцо, минуты за сегодня и серия дней.
struct ReadingGoalCard: View {
    let sessions: [ReadingSession]
    @AppStorage("readingGoalMinutes") private var goal = 20

    var body: some View {
        let minutes = ReadingStats.seconds(on: Date(), sessions) / 60
        let streak = ReadingStats.streak(sessions)
        HStack(spacing: 16) {
            ZStack {
                ProgressRing(progress: Double(minutes) / Double(max(goal, 1)), color: Brand.sage, lineWidth: 7)
                Image(systemName: "book.fill").foregroundStyle(Brand.sage)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("Чтение сегодня").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Text("\(minutes) из \(goal) мин").font(.title3.weight(.bold).monospacedDigit())
            }
            Spacer()
            if streak > 0 {
                VStack(spacing: 2) {
                    Label("\(streak)", systemImage: "flame.fill")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.orange)
                    Text(streak == 1 ? "день" : "дн. подряд").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Карточка цитаты: оформление зависит от цвета выделения.
struct QuoteCard: View {
    let highlight: Highlight
    var lineLimit: Int? = 9

    var body: some View {
        let tint = Color(uiColor: Palette.highlightUIColor(highlight.colorKey))
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "quote.opening")
                .font(.title2.weight(.bold))
                .foregroundStyle(tint)
            Text(highlight.text)
                .font(.title3)
                .fontDesign(.serif)
                .lineSpacing(5)
                .multilineTextAlignment(.leading)
                .lineLimit(lineLimit)
                .foregroundStyle(Color.primary)
            if !highlight.comment.isEmpty {
                Label(highlight.comment, systemImage: "text.bubble")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 10) {
                if let book = highlight.book {
                    CoverView(book: book).frame(width: 26)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(highlight.book?.title ?? "Книга удалена").font(.caption.weight(.semibold)).lineLimit(1)
                    let detail = [highlight.book?.author ?? "", highlight.locationTitle].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Картинка цитаты для отправки: рисуется вне экрана и передаётся в системное меню «Поделиться».
struct QuoteShareCard: View {
    let text: String
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Image(systemName: "quote.opening").font(.system(size: 54, weight: .bold)).foregroundStyle(.white.opacity(0.9))
            Text(text)
                .font(.system(size: 40, weight: .medium, design: .serif))
                .lineSpacing(8)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if !source.isEmpty {
                Text(source).font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(64)
        .frame(width: 1080, alignment: .leading)
        .background(Brand.gradient)
    }
}

extension View {
    /// Лист цитаты, из которого можно перейти к её месту в книге. Книга открывается, когда лист закрылся:
    /// пока он на экране, iOS второй экран не покажет.
    func quoteSheet(_ quote: Binding<Highlight?>, opensIn reading: Binding<ReaderRequest?>) -> some View {
        modifier(QuoteSheet(quote: quote, reading: reading))
    }
}

private struct QuoteSheet: ViewModifier {
    @Binding var quote: Highlight?
    @Binding var reading: ReaderRequest?
    @State private var opening: ReaderRequest?

    func body(content: Content) -> some View {
        content.sheet(item: $quote) {
            reading = opening
            opening = nil
        } content: { highlight in
            QuoteDetailView(highlight: highlight) {
                opening = highlight.book.map { ReaderRequest(book: $0, target: .highlight(highlight)) }
            }
        }
    }
}

/// Экран цитаты: комментарий, переход к месту в книге, отправка картинкой.
struct QuoteDetailView: View {
    @Bindable var highlight: Highlight
    let onOpenInBook: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shareImage: Image?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    QuoteCard(highlight: highlight, lineLimit: nil)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Моя заметка").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                        TextField("Что я думаю об этой цитате", text: $highlight.comment, axis: .vertical).lineLimit(2...8)
                    }
                    .card()

                    if highlight.book != nil {
                        Button {
                            onOpenInBook()
                            dismiss()
                        } label: {
                            Label("Открыть в книге", systemImage: "book")
                        }
                        .buttonStyle(GradientButtonStyle())
                    }

                    HStack(spacing: 12) {
                        if let shareImage {
                            ShareLink(item: shareImage, preview: SharePreview("Цитата", image: shareImage)) {
                                actionLabel("Поделиться", "square.and.arrow.up")
                            }
                        }
                        Button {
                            UIPasteboard.general.string = highlight.text
                            copied = true
                            Haptics.tap()
                        } label: {
                            actionLabel(copied ? "Скопировано" : "Копировать", copied ? "checkmark" : "doc.on.doc")
                        }
                        Button {
                            highlight.isFavorite.toggle()
                            Haptics.tap()
                        } label: {
                            actionLabel(highlight.isFavorite ? "Убрать" : "В избранное", highlight.isFavorite ? "star.slash" : "star")
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background { AppBackground() }
            .navigationTitle("Цитата")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .task {
                let renderer = ImageRenderer(content: QuoteShareCard(text: highlight.text, source: highlight.sourceTitle))
                renderer.scale = 1
                if let image = renderer.uiImage { shareImage = Image(uiImage: image) }
            }
        }
    }

    private func actionLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(.tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.cardStroke, lineWidth: 1) }
    }
}
