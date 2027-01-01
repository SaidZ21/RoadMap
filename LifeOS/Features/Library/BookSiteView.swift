import SwiftUI
import SwiftData
import WebKit

/// Сайт, где книги раздают бесплатно и с разрешения правообладателей, либо магазин, где лежат уже купленные.
struct BookSite: Identifiable, Hashable {
    let title: String
    let about: String
    let symbol: String
    let address: String
    var id: String { address }
    var url: URL? { URL(string: address) }

    static let all = [
        BookSite(title: "Всенаука", about: "современный научпоп на русском: права выкуплены, книги раздаются бесплатно",
                 symbol: "atom", address: "https://vsenauka.ru/knigi/besplatnyie-knigi.html"),
        BookSite(title: "ЛитРес", about: "в меню есть раздел бесплатных книг; со своим входом скачиваются и ваши покупки",
                 symbol: "cart", address: "https://www.litres.ru/"),
        BookSite(title: "Lib.ru: Классика", about: "самое большое собрание русской классики и старых переводов",
                 symbol: "books.vertical", address: "http://az.lib.ru/"),
        BookSite(title: "Милитера", about: "военная история, мемуары и дневники",
                 symbol: "shield", address: "http://militera.lib.ru/"),
        BookSite(title: "Национальная электронная библиотека", about: "сканы и тексты из российских библиотек",
                 symbol: "building.columns", address: "https://rusneb.ru/"),
        BookSite(title: "Standard Ebooks", about: "английская классика в аккуратной вёрстке — для чтения на английском",
                 symbol: "globe", address: "https://standardebooks.org/ebooks"),
    ]
}

/// Браузер для сайтов с книгами: загрузка файла книги перехватывается и сразу импортируется на полку.
struct BookSiteView: View {
    let site: BookSite
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var browser = BookBrowser()

    var body: some View {
        NavigationStack {
            BrowserWebView(webView: browser.webView)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if browser.isLoading { ProgressView().progressViewStyle(.linear).tint(Brand.accent) }
                }
                .safeAreaInset(edge: .bottom) { statusBar }
                .navigationTitle(browser.host.isEmpty ? site.title : browser.host)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }
                            .disabled(!browser.canGoBack).accessibilityLabel("Назад")
                        Button { browser.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Обновить")
                    }
                }
        }
        .onAppear {
            browser.onFile = { file in
                let book = try await Bookshelf.add(file: file, to: context)
                Haptics.success()
                return book.title
            }
            if let url = site.url, browser.webView.url == nil { browser.webView.load(URLRequest(url: url)) }
        }
    }

    @ViewBuilder private var statusBar: some View {
        if let status = browser.status {
            HStack(spacing: 10) {
                switch status {
                case .downloading(let name):
                    ProgressView()
                    Text("Скачиваю «\(name)»…")
                case .added(let title):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage)
                    Text("«\(title)» — в библиотеке")
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(message)
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .lineLimit(3)
            .padding(14)
            .background(.bar)
        }
    }
}

private struct BrowserWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
@Observable
final class BookBrowser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    enum Status: Equatable {
        case downloading(String), added(String), failed(String)
    }

    private(set) var status: Status?
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var host = ""
    @ObservationIgnored let webView = WKWebView()
    /// Ставит скачанный файл на полку и возвращает название книги.
    @ObservationIgnored var onFile: ((URL) async throws -> String)?
    @ObservationIgnored private var files: [ObjectIdentifier: URL] = [:]

    override init() {
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    nonisolated private static let bookExtensions: Set<String> = ["epub", "fb2", "fbz", "zip", "pdf", "docx", "rtf"]
    nonisolated private static let bookTypes: Set<String> = ["application/epub+zip", "application/pdf", "application/zip", "application/x-zip-compressed",
                                                 "application/x-fictionbook+xml", "application/fb2", "application/octet-stream"]

    /// Файл книги, а не страница сайта.
    nonisolated static func isBook(name: String?, mimeType: String?) -> Bool {
        if let mimeType = mimeType?.lowercased(), mimeType.hasPrefix("text/html") || mimeType.hasPrefix("image/") { return false }
        if let name, bookExtensions.contains((name as NSString).pathExtension.lowercased()) { return true }
        return mimeType.map { bookTypes.contains($0.lowercased()) } ?? false
    }

    // MARK: Страницы

    private func update() {
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        host = webView.url?.host() ?? ""
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { update() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { update() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { update() }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        update()
        let code = (error as NSError).code
        // Отмена и превращение перехода в загрузку файла — не ошибки.
        if code != NSURLErrorCancelled, code != 102 { status = .failed("Сайт не открылся: \(error.localizedDescription)") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        let response = navigationResponse.response
        let isBook = Self.isBook(name: response.suggestedFilename, mimeType: response.mimeType)
        decisionHandler(isBook || !navigationResponse.canShowMIMEType ? .download : .allow)
    }

    /// Ссылки «в новой вкладке» открываются здесь же.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(navigationAction.request)
        return nil
    }

    // MARK: Загрузка

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent((suggestedFilename as NSString).lastPathComponent)
            files[ObjectIdentifier(download)] = file
            status = .downloading(suggestedFilename)
            completionHandler(file)
        } catch {
            status = .failed(error.localizedDescription)
            completionHandler(nil)
        }
        update()
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = files.removeValue(forKey: ObjectIdentifier(download)) else { return }
        Task {
            do {
                if let title = try await onFile?(file) { status = .added(title) }
            } catch {
                status = .failed("Файл скачан, но это не книга: \(error.localizedDescription)")
            }
            FileStore.remove(file.deletingLastPathComponent())
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let file = files.removeValue(forKey: ObjectIdentifier(download)) { FileStore.remove(file.deletingLastPathComponent()) }
        status = .failed("Не скачалось: \(error.localizedDescription)")
    }
}
