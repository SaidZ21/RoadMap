import SwiftUI
import WebKit

/// WKWebView с дополнительными пунктами в системном меню выделенного текста.
final class ReaderWebView: WKWebView {
    var onMenuAction: ((ReaderAction) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.insertChild(ReaderMenu.make { [weak self] in self?.onMenuAction?($0) }, atStartOfMenu: .standardEdit)
    }
}

struct EPUBSelection: Equatable {
    var start: Int
    var end: Int
    var text: String
}

enum EPUBPending {
    case fraction(Double)
    case highlight(UUID)
    case anchor(String)
}

/// Сноска, открытая из текста: показывается поверх страницы.
struct Footnote: Identifiable {
    let id = UUID()
    let label: String
    let text: String
}

@MainActor
private final class EPUBBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var owner: EPUBReaderController?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        owner?.handle(body)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.didFinish(navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        owner?.didFail(navigation, error)
    }

    /// Файла главы нет или он не читается: до `didFail` дело не доходит.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        owner?.didFail(navigation, error)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            owner?.follow(url)
            return .cancel
        }
        return .allow
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        owner?.reload()
    }
}

/// Управляет показом EPUB: одна глава — один документ WKWebView, который листается страницами
/// (колонки CSS во всю ширину экрана; жесты и перелистывание ведёт скрипт, длинная глава делится
/// на части) или прокручивается лентой. Позиция хранится как номер главы и доля пройденного в ней,
/// выделения — как смещения в тексте главы.
@MainActor
@Observable
final class EPUBReaderController {
    let webView: ReaderWebView
    private let bridge = EPUBBridge()
    @ObservationIgnored private var manifest = EPUBManifest(spine: [], sizes: [], toc: [])
    @ObservationIgnored private var root = URL(fileURLWithPath: "/")
    @ObservationIgnored private var pending = EPUBPending.fraction(0)
    @ObservationIgnored private var theme = ReaderTheme.light
    @ObservationIgnored private var fontScale = 100
    @ObservationIgnored var highlightsProvider: ((Int) -> [Highlight])?
    @ObservationIgnored var onTapHighlight: ((UUID) -> Void)?
    /// Уже прочитанные абзацы главы (для восстановления) и отчёт о новых.
    @ObservationIgnored var readProvider: ((Int) -> [Int])?
    @ObservationIgnored var onRead: ((Int, [Int], Int, Int, Int) -> Void)?

    var spineIndex = 0
    var fraction = 0.0
    var selection: EPUBSelection?
    private(set) var isLoading = true
    /// Почему глава не открылась; nil — открылась или ещё грузится.
    private(set) var loadError: String?
    /// Загрузка текущей главы. События прежних загрузок (прерванных новой) пропускаются.
    @ObservationIgnored private var navigation: WKNavigation?
    private(set) var isConfigured = false
    var paceState = PaceState.off
    var paceUnsupported = false
    @ObservationIgnored private var paceWPM = 200.0
    @ObservationIgnored private var paceColor = PaceColor.mint
    /// Продолжить подсветку с начала следующей главы после её загрузки.
    @ObservationIgnored private var paceContinueOnLoad = false
    /// Место остановки подсветки и настройка «Запоминать, где остановился».
    var paceMark: PaceMark?
    @ObservationIgnored var rememberPlace = true
    @ObservationIgnored var onPaceMark: ((PaceMark) -> Void)?
    /// Запустить подсветку с этого смещения, когда загрузится глава с меткой.
    @ObservationIgnored private var paceStartOffsetOnLoad: Int?
    /// Листание страницами (true) или лентой; страница главы и их число.
    private(set) var paged = true
    var page = 0
    var pageCount = 1
    /// Открытая сноска.
    var footnote: Footnote?
    @ObservationIgnored private var defaultInsetBehavior = UIScrollView.ContentInsetAdjustmentBehavior.automatic
    @ObservationIgnored private var defaultBounceVertical = false
    /// Нижнее поле страницы: на нём стоят кнопки ведущей подсветки, текст под ними не прячется.
    static let pageBottomInset = 68

    /// Скрипт читалки. Он лежит в самой сборке, поэтому его отсутствие — ошибка сборки, а не книги.
    nonisolated static func readerScript() -> String {
        guard let url = Bundle.main.url(forResource: "reader", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("В сборке нет reader.js")
        }
        return script
    }

    init() {
        let configuration = WKWebViewConfiguration()
        // Скрипты самой книги не выполняются: чужому коду нечего делать рядом с нашими данными.
        // Скрипт читалки и вызовы `run` этой настройкой не затрагиваются.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.readerScript(), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = ReaderWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.allowsLinkPreview = false
        configuration.userContentController.add(bridge, name: "lifeos")
        webView.navigationDelegate = bridge
        defaultInsetBehavior = webView.scrollView.contentInsetAdjustmentBehavior
        defaultBounceVertical = webView.scrollView.alwaysBounceVertical
        bridge.owner = self
    }

    func configure(root: URL, manifest: EPUBManifest, theme: ReaderTheme, fontScale: Int, paged: Bool) {
        self.root = root.resolvingSymlinksInPath()
        self.manifest = manifest
        self.theme = theme
        self.fontScale = fontScale
        self.paged = paged
        applyBackground()
        applyScrollStyle()
        isConfigured = true
    }

    /// Прокрутка WebView под вид листания. В страницах собственная прокрутка выключена: страницу
    /// за пальцем ведёт скрипт, поэтому вертикальный свайп или инерция не уводят с места.
    private func applyScrollStyle() {
        let scroll = webView.scrollView
        scroll.isPagingEnabled = false
        scroll.isScrollEnabled = !paged
        scroll.bounces = !paged
        scroll.contentInsetAdjustmentBehavior = paged ? .never : defaultInsetBehavior
        scroll.alwaysBounceHorizontal = false
        scroll.alwaysBounceVertical = paged ? false : defaultBounceVertical
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = !paged
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 1
    }

    func setPaged(_ on: Bool) {
        guard on != paged else { return }
        paged = on
        applyScrollStyle()
        if !on {
            page = 0
            pageCount = 1
        }
        run("lifeosSetLayout(\(on), \(Self.pageBottomInset)); lifeosReport();")
    }

    /// Край главы в режиме страниц (свайп или касание за последней/первой страницей): соседняя глава,
    /// назад — с её последней страницы.
    private func crossEdge(_ delta: Int) {
        guard paged else { return }
        if delta > 0, spineIndex < chapterCount - 1 {
            open(spineIndex + 1)
        } else if delta < 0, spineIndex > 0 {
            open(spineIndex - 1, then: .fraction(1))
        }
    }

    private func applyBackground() {
        webView.backgroundColor = theme.background
        webView.scrollView.backgroundColor = theme.background
        webView.underPageBackgroundColor = theme.background
    }

    #if DEBUG
    func demoSelect() { run("lifeosDemoSelect()") }
    #endif

    func teardown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "lifeos")
        webView.stopLoading()
    }

    var chapterCount: Int { manifest.spine.count }
    var chapterTitle: String { manifest.title(forSpine: spineIndex) }
    var progress: Double { manifest.progress(spineIndex: spineIndex, fraction: fraction) }

    func open(_ index: Int, then pending: EPUBPending = .fraction(0)) {
        guard manifest.spine.indices.contains(index) else { return }
        spineIndex = index
        if case .fraction(let value) = pending { fraction = value } else { fraction = 0 }
        selection = nil
        isLoading = true
        loadError = nil
        self.pending = pending
        navigation = webView.loadFileURL(root.appendingPathComponent(manifest.spine[index]), allowingReadAccessTo: root)
    }

    func reload() {
        open(spineIndex, then: .fraction(fraction))
    }

    func open(_ entry: TOCEntry) {
        guard let index = manifest.spine.firstIndex(of: entry.path) else { return }
        if index == spineIndex, !isLoading {
            run(entry.fragment.isEmpty ? "lifeosScrollTo(0)" : "lifeosScrollToAnchor(\(Self.quote(entry.fragment)))")
        } else {
            open(index, then: entry.fragment.isEmpty ? .fraction(0) : .anchor(entry.fragment))
        }
    }

    func show(_ highlight: Highlight) {
        if highlight.spineIndex == spineIndex, !isLoading {
            run("lifeosScrollToHighlight(\(Self.quote(highlight.uid.uuidString)))")
        } else {
            open(highlight.spineIndex, then: .highlight(highlight.uid))
        }
    }

    func setTheme(_ theme: ReaderTheme, fontScale: Int) {
        self.theme = theme
        self.fontScale = fontScale
        applyBackground()
        // Смена размера шрифта меняет раскладку — место чтения скрипт восстанавливает сам,
        // по первому слову на экране.
        run("lifeosSetTheme(\(theme.scriptArguments), \(fontScale)); \(paceStyleScript)\(markScript) lifeosReport();")
    }

    // MARK: Ведущая подсветка

    func paceConfigure(wpm: Double, color: PaceColor) {
        paceWPM = wpm
        paceColor = color
        run(paceStyleScript + "lifeosPaceSpeed(\(wpm));")
    }

    func paceStart() {
        guard !isLoading else { return }
        clearSelection()
        run(paceStyleScript + "lifeosPaceStart(\(paceWPM), false);")
    }

    func pacePause() {
        run("lifeosPacePause();")
    }

    /// Продолжить с места остановки: в этой главе — сразу, в другой — после её загрузки.
    func paceResume() {
        guard let mark = paceMark, !isLoading else { return }
        clearSelection()
        if mark.spine == spineIndex {
            run(paceStyleScript + "lifeosPaceStartAt(\(paceWPM), \(mark.offset));")
        } else {
            paceStartOffsetOnLoad = mark.offset
            open(mark.spine)
        }
    }

    func setRememberPlace(_ on: Bool) {
        rememberPlace = on
        run(on ? markScript : "lifeosPaceClearMark();")
    }

    func clearPaceMark() {
        paceMark = nil
        run("lifeosPaceClearMark();")
    }

    /// Показать метку, если она в открытой главе.
    private var markScript: String {
        let dark = theme.isDark
        var script = "lifeosPaceMarkStyle(\(Self.quote(PaceMarkStore.bandCSS(dark: dark))), \(Self.quote(PaceMarkStore.accentCSS(dark: dark))));"
        if rememberPlace, let mark = paceMark, mark.spine == spineIndex {
            script += "lifeosPaceSetMark(\(mark.offset), true);"
        } else if rememberPlace {
            // Метки в этой главе нет, но запоминание включено: метка появится, когда подсветку выключат.
            script += "lifeosPaceSetMark(-1, true);"
        } else {
            script += "lifeosPaceClearMark();"
        }
        return script
    }

    func paceStop() {
        paceContinueOnLoad = false
        paceStartOffsetOnLoad = nil
        paceState = .off
        // Метку на месте остановки рисует сам скрипт, если запоминание включено.
        run("lifeosPaceStop();" + (rememberPlace ? "" : "lifeosPaceClearMark();"))
    }

    private var paceStyleScript: String {
        let dark = theme.isDark
        return "lifeosPaceStyle(\(Self.quote(paceColor.lineCSS(dark: dark))), \(Self.quote(paceColor.wordCSS(dark: dark))), \(dark));"
    }

    func apply(_ highlight: Highlight) {
        run("lifeosApply(\(Self.json(Self.payload(highlight))))")
    }

    func remove(_ highlight: Highlight) {
        run("lifeosRemove(\(Self.quote(highlight.uid.uuidString)))")
    }

    func clearSelection() {
        selection = nil
        run("lifeosClearSelection()")
    }

    // MARK: События из WebView

    fileprivate func didFail(_ navigation: WKNavigation?, _ error: Error) {
        guard navigation === self.navigation else { return }
        isLoading = false
        loadError = error.localizedDescription
        paceState = .off
        paceContinueOnLoad = false
        paceStartOffsetOnLoad = nil
    }

    fileprivate func didFinish(_ navigation: WKNavigation?) {
        guard navigation === self.navigation else { return }
        applyScrollStyle()
        var script = "lifeosSetLayout(\(paged), \(Self.pageBottomInset));"
        script += "lifeosSetTheme(\(theme.scriptArguments), \(fontScale));"
        let highlights = (highlightsProvider?(spineIndex) ?? []).map(Self.payload)
        script += "lifeosApplyAll(\(Self.json(highlights)));"
        switch pending {
        case .fraction(let value): script += "lifeosScrollTo(\(value));"
        case .highlight(let id): script += "lifeosScrollToHighlight(\(Self.quote(id.uuidString)));"
        case .anchor(let name): script += "lifeosScrollToAnchor(\(Self.quote(name)));"
        }
        script += "lifeosReport();"
        script += "lifeosSetRead(\(Self.json(readProvider?(spineIndex) ?? [])));"
        script += paceStyleScript
        script += markScript
        if paceContinueOnLoad {
            paceContinueOnLoad = false
            script += "lifeosPaceStart(\(paceWPM), true);"
        } else if let offset = paceStartOffsetOnLoad {
            paceStartOffsetOnLoad = nil
            script += "lifeosPaceStartAt(\(paceWPM), \(offset));"
        } else if paceState != .off {
            paceState = .off
        }
        isLoading = false
        run(script)
    }

    fileprivate func handle(_ body: [String: Any]) {
        // Пока грузится новая глава, сообщения шлёт ещё прежняя: её прочитанные абзацы и место остановки
        // записались бы в новую.
        guard !isLoading, let type = body["type"] as? String else { return }
        switch type {
        case "scroll":
            guard let value = (body["fraction"] as? NSNumber)?.doubleValue else { return }
            fraction = value
            let pages = max((body["pages"] as? NSNumber)?.intValue ?? 0, 1)
            let current = min(max((body["page"] as? NSNumber)?.intValue ?? 0, 0), pages - 1)
            if pageCount != pages { pageCount = pages }
            if page != current { page = current }
        case "edge":
            crossEdge((body["delta"] as? NSNumber)?.intValue ?? 0)
        case "note":
            if let text = body["text"] as? String, !text.isEmpty {
                footnote = Footnote(label: body["label"] as? String ?? "", text: text)
            }
        case "selection":
            if let info = body["info"] as? [String: Any],
               let start = (info["start"] as? NSNumber)?.intValue,
               let end = (info["end"] as? NSNumber)?.intValue,
               let text = info["text"] as? String, end > start {
                selection = EPUBSelection(start: start, end: end, text: text)
            } else {
                selection = nil
            }
        case "read":
            let indexes = (body["indexes"] as? [NSNumber])?.map(\.intValue) ?? []
            let read = (body["readWords"] as? NSNumber)?.intValue ?? 0
            let total = (body["totalWords"] as? NSNumber)?.intValue ?? 0
            let seconds = (body["seconds"] as? NSNumber)?.intValue ?? 0
            onRead?(spineIndex, indexes, read, total, seconds)
        case "tap":
            if let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)) { onTapHighlight?(id) }
        case "pace":
            handlePace(body["state"] as? String)
        case "paceMark":
            guard rememberPlace, let offset = (body["offset"] as? NSNumber)?.intValue else { return }
            let mark = PaceMark(spine: spineIndex, offset: offset, word: body["word"] as? String ?? "")
            paceMark = mark
            onPaceMark?(mark)
        default:
            break
        }
    }

    private func handlePace(_ state: String?) {
        switch state {
        case "running": paceState = .running
        case "paused": paceState = .paused
        case "unsupported":
            paceState = .off
            paceUnsupported = true
        case "end":
            // Глава дочитана — переходим к следующей и продолжаем с её начала.
            if spineIndex < chapterCount - 1 {
                paceContinueOnLoad = true
                open(spineIndex + 1)
            } else {
                paceState = .off
            }
        default: break
        }
    }

    /// Внутренние ссылки книги ведут к главам, внешние открываются в браузере.
    fileprivate func follow(_ url: URL) {
        guard url.isFileURL else {
            if url.scheme?.hasPrefix("http") == true { UIApplication.shared.open(url) }
            return
        }
        let path = url.resolvingSymlinksInPath().path
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard path.hasPrefix(base) else { return }
        let relative = String(path.dropFirst(base.count))
        open(TOCEntry(title: "", path: relative, fragment: url.fragment ?? "", level: 0))
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func payload(_ highlight: Highlight) -> [String: Any] {
        ["id": highlight.uid.uuidString, "start": highlight.startOffset, "end": highlight.endOffset,
         "color": Palette.highlightCSS(highlight.colorKey)]
    }

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return "null" }
        return string
    }

    private static func quote(_ string: String) -> String {
        let encoded = json([string])
        return String(encoded.dropFirst().dropLast())
    }
}
