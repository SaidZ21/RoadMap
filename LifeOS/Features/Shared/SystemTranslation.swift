import SwiftUI
import Translation

/// Перевод на русский системным переводчиком iOS. Работает на устройстве; при первом переводе с языка
/// система предлагает скачать его. В симуляторе Apple перевод не поддерживает.
private struct SystemTranslation: ViewModifier {
    @Binding var text: String?
    let language: StudyLanguage
    let onResult: (Result<String, Error>) -> Void
    @State private var configuration: TranslationSession.Configuration?

    private var source: Locale.Language { Locale.Language(identifier: language == .chinese ? "zh-Hans" : language.rawValue) }

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                guard let request = text else { return }
                do {
                    let response = try await session.translate(request)
                    onResult(.success(response.targetText))
                } catch {
                    onResult(.failure(error))
                }
                // Пока шёл перевод, могли попросить другой текст.
                if text == request { text = nil }
            }
            .onChange(of: text) { _, value in
                guard value != nil else { return }
                if configuration?.source == source {
                    configuration?.invalidate()
                } else {
                    configuration = .init(source: source, target: Locale.Language(identifier: "ru"))
                }
            }
    }
}

extension View {
    /// Переводит текст, как только он появляется в `text`; по окончании `text` сбрасывается.
    func systemTranslation(_ text: Binding<String?>, from language: StudyLanguage,
                           onResult: @escaping (Result<String, Error>) -> Void) -> some View {
        modifier(SystemTranslation(text: text, language: language, onResult: onResult))
    }
}
