import SwiftUI
import UIKit

/// Редактор текста заметки на UITextView с панелью форматирования Markdown над клавиатурой.
struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.text = text
        view.inputAccessoryView = context.coordinator.makeToolbar(for: view)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text { uiView.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width - 72
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, 180))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView

        init(_ parent: MarkdownTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            textView.invalidateIntrinsicContentSize()
        }

        func makeToolbar(for textView: UITextView) -> UIToolbar {
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 44))
            func item(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> UIBarButtonItem {
                let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
                item.accessibilityLabel = label
                return item
            }
            bar.items = [
                item("bold", "Жирный") { [weak self, weak textView] in self?.wrap("**", in: textView) },
                item("italic", "Курсив") { [weak self, weak textView] in self?.wrap("*", in: textView) },
                item("number", "Заголовок") { [weak self, weak textView] in self?.prefix("## ", in: textView) },
                item("list.bullet", "Список") { [weak self, weak textView] in self?.prefix("- ", in: textView) },
                item("checklist", "Чек-лист") { [weak self, weak textView] in self?.prefix("- [ ] ", in: textView) },
                item("text.quote", "Цитата") { [weak self, weak textView] in self?.prefix("> ", in: textView) },
                UIBarButtonItem.flexibleSpace(),
                item("keyboard.chevron.compact.down", "Скрыть клавиатуру") { [weak textView] in textView?.resignFirstResponder() }
            ]
            return bar
        }

        /// Оборачивает выделение маркером (или вставляет пару маркеров и ставит курсор между ними).
        private func wrap(_ marker: String, in textView: UITextView?) {
            guard let textView else { return }
            let range = textView.selectedRange
            let source = textView.text as NSString
            let selected = source.substring(with: range)
            textView.text = source.replacingCharacters(in: range, with: marker + selected + marker)
            textView.selectedRange = NSRange(location: range.location + (marker as NSString).length, length: range.length)
            textViewDidChange(textView)
        }

        /// Добавляет или снимает префикс у текущей строки.
        private func prefix(_ prefix: String, in textView: UITextView?) {
            guard let textView else { return }
            let source = textView.text as NSString
            let cursor = textView.selectedRange
            let line = source.lineRange(for: NSRange(location: cursor.location, length: 0))
            let length = (prefix as NSString).length
            if source.substring(with: line).hasPrefix(prefix) {
                textView.text = source.replacingCharacters(in: NSRange(location: line.location, length: length), with: "")
                textView.selectedRange = NSRange(location: max(cursor.location - length, line.location), length: 0)
            } else {
                textView.text = source.replacingCharacters(in: NSRange(location: line.location, length: 0), with: prefix)
                textView.selectedRange = NSRange(location: cursor.location + length, length: 0)
            }
            textViewDidChange(textView)
        }
    }
}

/// Отображение заметки: заголовки, списки, чек-листы, цитаты и строчное форматирование.
struct MarkdownView: View {
    let text: String

    private enum Block {
        case heading(Int, String)
        case bullet(String)
        case check(Bool, String)
        case quote(String)
        case paragraph(String)
        case space
    }

    private var blocks: [Block] {
        text.components(separatedBy: "\n").map { raw -> Block in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return .space }
            if line.hasPrefix("### ") { return .heading(3, String(line.dropFirst(4))) }
            if line.hasPrefix("## ") { return .heading(2, String(line.dropFirst(3))) }
            if line.hasPrefix("# ") { return .heading(1, String(line.dropFirst(2))) }
            if line.hasPrefix("- [ ] ") { return .check(false, String(line.dropFirst(6))) }
            if line.lowercased().hasPrefix("- [x] ") { return .check(true, String(line.dropFirst(6))) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { return .bullet(String(line.dropFirst(2))) }
            if line.hasPrefix("> ") { return .quote(String(line.dropFirst(2))) }
            return .paragraph(line)
        }
    }

    private func inline(_ string: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: string, options: options)) ?? AttributedString(string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let string):
                    Text(inline(string))
                        .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                        .padding(.top, 4)
                case .bullet(let string):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(string))
                    }
                case .check(let done, let string):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(done ? Color.accentColor : Color.secondary)
                        Text(inline(string)).strikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
                    }
                case .quote(let string):
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6)).frame(width: 3)
                        Text(inline(string)).italic().foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                case .paragraph(let string):
                    Text(inline(string))
                case .space:
                    Spacer().frame(height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}
