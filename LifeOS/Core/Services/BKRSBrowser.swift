import Foundation
import WebKit

/// Загружает страницу словаря настоящим браузером, невидимо для пользователя: скрипты сайта выполняются сами.
/// Cookie общие с браузером на экране, поэтому проверка, пройденная там вручную, действует и здесь.
@MainActor
final class BKRSBrowser {
    private let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

    /// Ждёт, пока на странице появится статья: сайт может перезагрузить страницу сам.
    func result(for query: String, url: URL, timeout: Duration = .seconds(30)) async throws -> BKRSService.SearchResult {
        webView.load(URLRequest(url: url))
        defer { webView.stopLoading() }
        let deadline = ContinuousClock.now + timeout
        var failure = BKRSService.SearchError.unrecognizedPage("")
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
            // Не ждём картинки и счётчики сайта: статья готова, как только разобрана сама страница.
            let script = "document.readyState === 'loading' ? null : document.documentElement.outerHTML"
            guard let html = try? await webView.evaluateJavaScript(script) as? String else { continue }
            do {
                return try BKRSPage.parse(html, query: query, url: url)
            } catch let error as BKRSService.SearchError {
                failure = error
            }
        }
        throw failure
    }
}
