import SwiftUI
import SwiftData
import WebKit

/// Скрипт, внедряемый в каждую главу: оформление, отслеживание позиции и выделения,
/// наложение сохранённых подсветок по смещениям в тексте главы.
private let epubScript = #"""
(function () {
  if (window.lifeosReady) { return; }
  window.lifeosReady = true;
  var post = function (m) { try { window.webkit.messageHandlers.lifeos.postMessage(m); } catch (e) {} };
  var head = document.head || document.getElementsByTagName('head')[0] || document.documentElement;
  var meta = document.createElement('meta');
  meta.setAttribute('name', 'viewport');
  meta.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no');
  head.appendChild(meta);
  var style = document.createElement('style');
  head.appendChild(style);

  window.lifeosSetTheme = function (theme, scale) {
    var dark = theme === 'dark';
    var fg = dark ? '#E9E3D8' : (theme === 'sepia' ? '#3B2F20' : '#2D2722');
    var bg = dark ? '#1B1916' : (theme === 'sepia' ? '#F1E6CC' : '#FCF9F3');
    var link = dark ? '#E0906F' : '#B5593C';
    var css = 'html{-webkit-text-size-adjust:' + scale + '% !important;background:' + bg + ' !important;}' +
      'body{background:' + bg + ' !important;color:' + fg + ' !important;margin:0 !important;' +
      'padding:16px 22px 220px 22px !important;line-height:1.65 !important;word-wrap:break-word;' +
      'overflow-wrap:break-word;max-width:100% !important;width:auto !important;height:auto !important;' +
      '-webkit-column-count:auto !important;-webkit-user-select:text;font-family:ui-serif,"New York",Georgia,serif;}' +
      'img,svg,video{max-width:100% !important;height:auto !important;}' +
      'pre{white-space:pre-wrap;}table{max-width:100%;}' +
      'a{color:' + link + ' !important;}' +
      '::selection{background:rgba(181,89,60,0.28);}' +
      '.lifeos-hl{border-radius:3px;cursor:pointer;}';
    if (theme !== 'light') {
      css += 'body *:not(.lifeos-hl):not(a){color:' + fg + ' !important;background-color:transparent !important;}';
    }
    style.textContent = css;
  };

  // Только для автоматических скриншотов: выделяет начало первого длинного абзаца.
  window.lifeosDemoSelect = function () {
    var ps = document.getElementsByTagName('p');
    for (var i = 0; i < ps.length; i++) {
      var node = ps[i].firstChild;
      if (node && node.nodeType === 3 && node.data.length > 70) {
        var r = document.createRange();
        r.setStart(node, 0);
        r.setEnd(node, Math.min(node.data.length, 96));
        var sel = window.getSelection();
        sel.removeAllRanges();
        sel.addRange(r);
        post({ type: 'selection', info: selectionInfo() });
        return;
      }
    }
  };

  function maxScroll() { return document.documentElement.scrollHeight - window.innerHeight; }
  function fraction() {
    var max = maxScroll();
    return max <= 4 ? 1 : Math.min(1, Math.max(0, window.scrollY / max));
  }
  window.lifeosReport = function () { post({ type: 'scroll', fraction: fraction() }); };
  window.lifeosScrollTo = function (f) { window.scrollTo(0, Math.max(0, maxScroll()) * f); };
  window.lifeosScrollToHighlight = function (id) {
    var el = document.querySelector('[data-hid="' + id + '"]');
    if (el) { el.scrollIntoView({ block: 'center' }); }
  };
  window.lifeosScrollToAnchor = function (id) {
    var el = document.getElementById(id) || document.getElementsByName(id)[0];
    if (el) { el.scrollIntoView(); }
  };

  var scrollTimer = null;
  window.addEventListener('scroll', function () {
    if (scrollTimer) { return; }
    scrollTimer = setTimeout(function () { scrollTimer = null; window.lifeosReport(); }, 250);
  }, { passive: true });

  function selectionInfo() {
    var s = window.getSelection();
    if (!s || s.isCollapsed || s.rangeCount === 0) { return null; }
    var r = s.getRangeAt(0);
    var text = r.toString();
    if (!text || !text.trim()) { return null; }
    var pre = document.createRange();
    pre.selectNodeContents(document.body);
    pre.setEnd(r.startContainer, r.startOffset);
    var start = pre.toString().length;
    return { start: start, end: start + text.length, text: text };
  }
  var selectionTimer = null;
  document.addEventListener('selectionchange', function () {
    clearTimeout(selectionTimer);
    selectionTimer = setTimeout(function () { post({ type: 'selection', info: selectionInfo() }); }, 200);
  });
  window.lifeosClearSelection = function () { var s = window.getSelection(); if (s) { s.removeAllRanges(); } };

  window.lifeosApply = function (h) {
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    var pos = 0, node, targets = [];
    while ((node = walker.nextNode())) {
      var len = node.data.length, ns = pos, ne = pos + len;
      if (ne > h.start && ns < h.end) {
        targets.push({ node: node, from: Math.max(0, h.start - ns), to: Math.min(len, h.end - ns) });
      }
      pos = ne;
      if (pos >= h.end) { break; }
    }
    targets.forEach(function (t) {
      var n = t.node;
      if (t.to < n.data.length) { n.splitText(t.to); }
      if (t.from > 0) { n = n.splitText(t.from); }
      var span = document.createElement('span');
      span.className = 'lifeos-hl';
      span.setAttribute('data-hid', h.id);
      span.style.setProperty('background-color', h.color, 'important');
      n.parentNode.insertBefore(span, n);
      span.appendChild(n);
    });
  };
  window.lifeosApplyAll = function (list) { list.forEach(window.lifeosApply); };
  window.lifeosRemove = function (id) {
    var spans = document.querySelectorAll('[data-hid="' + id + '"]');
    for (var i = 0; i < spans.length; i++) {
      var span = spans[i], parent = span.parentNode;
      while (span.firstChild) { parent.insertBefore(span.firstChild, span); }
      parent.removeChild(span);
      parent.normalize();
    }
  };
  document.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== document.body) {
      if (el.getAttribute && el.getAttribute('data-hid')) {
        post({ type: 'tap', id: el.getAttribute('data-hid') });
        return;
      }
      el = el.parentNode;
    }
  });
})();
"""#

/// WKWebView с дополнительными пунктами в системном меню выделенного текста.
final class ReaderWebView: WKWebView {
    var onMenuAction: ((String) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.insertChild(ReaderMenu.make { [weak self] in self?.onMenuAction?($0) }, atStartOfMenu: .standardEdit)
    }
}

enum ReaderTheme: String, CaseIterable {
    case auto, light, sepia, dark

    var title: String {
        switch self {
        case .auto: "Как в системе"
        case .light: "Светлая"
        case .sepia: "Сепия"
        case .dark: "Тёмная"
        }
    }

    func resolved(_ scheme: ColorScheme) -> ReaderTheme {
        self == .auto ? (scheme == .dark ? .dark : .light) : self
    }

    var background: UIColor {
        switch self {
        case .dark: UIColor(red: 0.106, green: 0.098, blue: 0.086, alpha: 1)
        case .sepia: UIColor(red: 0.945, green: 0.902, blue: 0.80, alpha: 1)
        default: UIColor(red: 0.988, green: 0.976, blue: 0.953, alpha: 1)
        }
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

@MainActor
private final class EPUBBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var owner: EPUBReaderController?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        owner?.handle(body)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.didFinishLoading()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        owner?.isLoading = false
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

/// Управляет показом EPUB: одна глава — одна страница WKWebView с вертикальной прокруткой.
/// Позиция хранится как номер главы и доля прокрутки, выделения — как смещения в тексте главы.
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

    var spineIndex = 0
    var fraction = 0.0
    var selection: EPUBSelection?
    var isLoading = true
    private(set) var isConfigured = false

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: epubScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = ReaderWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.allowsLinkPreview = false
        configuration.userContentController.add(bridge, name: "lifeos")
        webView.navigationDelegate = bridge
        bridge.owner = self
    }

    func configure(root: URL, manifest: EPUBManifest, theme: ReaderTheme, fontScale: Int) {
        self.root = root.resolvingSymlinksInPath()
        self.manifest = manifest
        self.theme = theme
        self.fontScale = fontScale
        applyBackground()
        isConfigured = true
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
        self.pending = pending
        webView.loadFileURL(root.appendingPathComponent(manifest.spine[index]), allowingReadAccessTo: root)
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
        // Смена размера шрифта меняет высоту страницы — позиция восстанавливается по доле.
        run("lifeosSetTheme('\(theme.rawValue)', \(fontScale)); lifeosScrollTo(\(fraction));")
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

    fileprivate func didFinishLoading() {
        var script = "lifeosSetTheme('\(theme.rawValue)', \(fontScale));"
        let highlights = (highlightsProvider?(spineIndex) ?? []).map(Self.payload)
        script += "lifeosApplyAll(\(Self.json(highlights)));"
        switch pending {
        case .fraction(let value): script += "lifeosScrollTo(\(value));"
        case .highlight(let id): script += "lifeosScrollToHighlight(\(Self.quote(id.uuidString)));"
        case .anchor(let name): script += "lifeosScrollToAnchor(\(Self.quote(name)));"
        }
        script += "lifeosReport();"
        isLoading = false
        run(script)
    }

    fileprivate func handle(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "scroll":
            guard !isLoading, let value = (body["fraction"] as? NSNumber)?.doubleValue else { return }
            fraction = value
        case "selection":
            if let info = body["info"] as? [String: Any],
               let start = (info["start"] as? NSNumber)?.intValue,
               let end = (info["end"] as? NSNumber)?.intValue,
               let text = info["text"] as? String, end > start {
                selection = EPUBSelection(start: start, end: end, text: text)
            } else {
                selection = nil
            }
        case "tap":
            if let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)) { onTapHighlight?(id) }
        default:
            break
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

private struct EPUBWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct EPUBReaderView: View {
    @Bindable var book: Book
    let manifest: EPUBManifest
    let target: ReaderTarget?
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("epubFontScale") private var fontScale = 100
    @AppStorage("epubTheme") private var themeSetting = ReaderTheme.auto.rawValue
    @AppStorage("readerHintSeen") private var hintSeen = false
    @State private var toast: String?
    @State private var controller = EPUBReaderController()
    @State private var showPanel = false
    @State private var editing: Highlight?

    private var theme: ReaderTheme {
        (ReaderTheme(rawValue: themeSetting) ?? .auto).resolved(colorScheme)
    }

    private var currentBookmark: Bookmark? {
        book.bookmarkList.first { $0.spineIndex == controller.spineIndex && abs($0.scroll - controller.fraction) < 0.02 }
    }

    var body: some View {
        ZStack {
            Color(uiColor: theme.background).ignoresSafeArea()
            EPUBWebView(webView: controller.webView)
            if controller.isLoading { ProgressView() }
        }
        .navigationTitle(controller.chapterTitle.isEmpty ? book.title : controller.chapterTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Крупнее", systemImage: "textformat.size.larger") { fontScale = min(fontScale + 10, 220) }
                    Button("Мельче", systemImage: "textformat.size.smaller") { fontScale = max(fontScale - 10, 70) }
                    Button("Стандартный размер") { fontScale = 100 }
                    Picker("Тема", selection: $themeSetting) {
                        ForEach(ReaderTheme.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("Размер шрифта")
                Button(action: toggleBookmark) {
                    Image(systemName: currentBookmark == nil ? "bookmark" : "bookmark.fill")
                }
                .accessibilityLabel(currentBookmark == nil ? "Добавить закладку" : "Убрать закладку")
                Button { showPanel = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Оглавление, закладки и выделения")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if controller.selection != nil {
                SelectionBar(onHighlight: { makeHighlight(color: $0) },
                             onQuote: { makeHighlight(color: "yellow", favorite: true) },
                             onComment: { makeHighlight(color: "yellow", edit: true) },
                             onCopy: {
                                 UIPasteboard.general.string = controller.selection?.text
                                 controller.clearSelection()
                             })
            } else {
                VStack(spacing: 0) {
                    if !hintSeen { ReaderHint { withAnimation { hintSeen = true } } }
                    chapterBar
                }
            }
        }
        .toast($toast)
        .animation(.spring(duration: 0.3), value: controller.selection != nil)
        .sheet(isPresented: $showPanel) {
            ReaderPanel(book: book,
                        toc: manifest.toc.enumerated().map { ReaderTOCItem(id: $0.offset, title: $0.element.title, level: $0.element.level) },
                        onTOC: { controller.open(manifest.toc[$0.id]) },
                        onBookmark: { controller.open($0.spineIndex, then: .fraction($0.scroll)) },
                        onHighlight: { controller.show($0) })
        }
        .sheet(item: $editing) { highlight in
            HighlightSheet(highlight: highlight,
                           onColorChange: {
                               controller.remove(highlight)
                               controller.apply(highlight)
                           },
                           onDelete: {
                               controller.remove(highlight)
                               DataService.delete(highlight, context)
                           })
        }
        .onAppear(perform: start)
        .onDisappear {
            savePosition(force: true)
            controller.teardown()
        }
        .onChange(of: theme) { _, value in controller.setTheme(value, fontScale: fontScale) }
        .onChange(of: fontScale) { _, scale in controller.setTheme(theme, fontScale: scale) }
        .onChange(of: controller.fraction) { _, _ in savePosition() }
        .onChange(of: controller.spineIndex) { _, _ in savePosition() }
    }

    private var chapterBar: some View {
        HStack {
            Button { controller.open(controller.spineIndex - 1) } label: {
                Image(systemName: "chevron.left").padding(8)
            }
            .disabled(controller.spineIndex == 0)
            .accessibilityLabel("Предыдущая глава")
            Spacer()
            VStack(spacing: 4) {
                Text("Раздел \(controller.spineIndex + 1) из \(controller.chapterCount) · \(Int((controller.progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                ProgressBar(progress: controller.progress, height: 3).frame(width: 160)
            }
            Spacer()
            Button { controller.open(controller.spineIndex + 1) } label: {
                Image(systemName: "chevron.right").padding(8)
            }
            .disabled(controller.spineIndex >= controller.chapterCount - 1)
            .accessibilityLabel("Следующая глава")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func start() {
        guard !controller.isConfigured else { return }
        controller.configure(root: book.contentURL, manifest: manifest, theme: theme, fontScale: fontScale)
        controller.highlightsProvider = { index in
            book.highlightList.filter { $0.pageIndex < 0 && $0.spineIndex == index }
        }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
        controller.webView.onMenuAction = { action in
            switch action {
            case "favorite": makeHighlight(color: "yellow", favorite: true)
            case "comment": makeHighlight(color: "yellow", edit: true)
            default: makeHighlight(color: "yellow")
            }
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoSelect") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                controller.demoSelect()
                if UserDefaults.standard.bool(forKey: "demoFavorite") {
                    try? await Task.sleep(for: .seconds(1))
                    makeHighlight(color: "yellow", favorite: true)
                }
            }
        }
        #endif
        switch target {
        case .highlight(let highlight):
            controller.open(highlight.spineIndex, then: .highlight(highlight.uid))
        case .bookmark(let bookmark):
            controller.open(bookmark.spineIndex, then: .fraction(bookmark.scroll))
        case nil:
            controller.open(min(book.spineIndex, manifest.spine.count - 1), then: .fraction(book.spineScroll))
        }
    }

    /// Позиция пишется в базу не на каждое событие прокрутки, а при заметном сдвиге и при закрытии книги:
    /// иначе экраны под ридером перерисовываются несколько раз в секунду.
    private func savePosition(force: Bool = false) {
        guard !controller.isLoading else { return }
        let moved = book.spineIndex != controller.spineIndex
            || abs(book.spineScroll - controller.fraction) >= 0.03
            || (controller.fraction >= 0.999 && book.spineScroll < 0.999)
        guard force || moved else { return }
        book.spineIndex = controller.spineIndex
        book.spineScroll = controller.fraction
        book.updateProgress(controller.progress)
    }

    private func toggleBookmark() {
        if let bookmark = currentBookmark {
            context.delete(bookmark)
        } else {
            let title = controller.chapterTitle.isEmpty ? "Раздел \(controller.spineIndex + 1)" : controller.chapterTitle
            let bookmark = Bookmark(title: "\(title) · \(Int((controller.fraction * 100).rounded()))%", book: book)
            bookmark.spineIndex = controller.spineIndex
            bookmark.scroll = controller.fraction
            context.insert(bookmark)
        }
        try? context.save()
        Haptics.tap()
    }

    private func makeHighlight(color: String, favorite: Bool = false, edit: Bool = false) {
        guard let selection = controller.selection else { return }
        let text = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let highlight = Highlight(text: text, colorKey: color, book: book)
        highlight.pageIndex = -1
        highlight.spineIndex = controller.spineIndex
        highlight.startOffset = selection.start
        highlight.endOffset = selection.end
        highlight.chapter = controller.chapterTitle
        highlight.isFavorite = favorite
        context.insert(highlight)
        controller.apply(highlight)
        controller.clearSelection()
        try? context.save()
        hintSeen = true
        if favorite {
            Haptics.success()
            toast = "Цитата сохранена в избранное"
        } else {
            Haptics.tap()
        }
        if edit { editing = highlight }
    }
}
