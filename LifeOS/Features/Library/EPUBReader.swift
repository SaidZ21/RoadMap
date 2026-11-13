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

  window.lifeosSetTheme = function (dark, scale) {
    var fg = dark ? '#E8E8ED' : '#1C1C1E';
    var bg = dark ? '#000000' : '#FFFFFF';
    var link = dark ? '#6EA8FF' : '#0A60FF';
    var css = 'html{-webkit-text-size-adjust:' + scale + '% !important;background:' + bg + ' !important;}' +
      'body{background:' + bg + ' !important;color:' + fg + ' !important;margin:0 !important;' +
      'padding:16px 20px 140px 20px !important;line-height:1.6 !important;word-wrap:break-word;' +
      'overflow-wrap:break-word;max-width:100% !important;width:auto !important;height:auto !important;' +
      '-webkit-column-count:auto !important;-webkit-user-select:text;}' +
      'img,svg,video{max-width:100% !important;height:auto !important;}' +
      'pre{white-space:pre-wrap;}table{max-width:100%;}' +
      'a{color:' + link + ' !important;}' +
      '.lifeos-hl{border-radius:3px;cursor:pointer;}';
    if (dark) {
      css += 'body *:not(.lifeos-hl):not(a){color:' + fg + ' !important;background-color:transparent !important;}';
    }
    style.textContent = css;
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
    PACE.dirty = true;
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
    PACE.dirty = true;
    var spans = document.querySelectorAll('[data-hid="' + id + '"]');
    for (var i = 0; i < spans.length; i++) {
      var span = spans[i], parent = span.parentNode;
      while (span.firstChild) { parent.insertBefore(span.firstChild, span); }
      parent.removeChild(span);
      parent.normalize();
    }
  };
  // Ведущая подсветка. Использует CSS Custom Highlight API: DOM книги не меняется,
  // поэтому смещения сохранённых выделений остаются верными.
  var paceStyle = document.createElement('style');
  head.appendChild(paceStyle);
  var CJK = '㐀-鿿豈-﫿぀-ヿ';
  var WORD_RE = new RegExp('[' + CJK + ']|[^\\s' + CJK + ']+', 'g');
  var CJK_RE = new RegExp('[' + CJK + ']');
  var PACE = { words: null, idx: -1, timer: null, running: false, wpm: 200, dirty: true };

  function paceSupported() { return !!(window.CSS && CSS.highlights && window.Highlight); }

  function paceBuild() {
    var words = [], offset = 0, node;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: function (n) {
        var p = n.parentNode ? n.parentNode.nodeName : '';
        return (p === 'SCRIPT' || p === 'STYLE' || p === 'NOSCRIPT' || p === 'TITLE') ? 2 : 1;
      }
    });
    while ((node = walker.nextNode())) {
      var text = node.data, m;
      WORD_RE.lastIndex = 0;
      while ((m = WORD_RE.exec(text))) {
        words.push({ node: node, start: m.index, end: m.index + m[0].length, text: m[0], offset: offset + m.index });
      }
      offset += text.length;
    }
    // После перестройки (DOM менялся из-за выделений) позиция восстанавливается по смещению в тексте.
    if (PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) {
      var target = PACE.words[PACE.idx].offset, found = 0;
      for (var i = 0; i < words.length; i++) { if (words[i].offset <= target) { found = i; } else { break; } }
      PACE.idx = found;
    }
    PACE.words = words;
    PACE.dirty = false;
  }

  function paceRange(w) {
    var r = document.createRange();
    r.setStart(w.node, w.start);
    r.setEnd(w.node, w.end);
    return r;
  }
  function paceRect(i) {
    var rect = paceRange(PACE.words[i]).getBoundingClientRect();
    return (rect.width > 0 && rect.height > 0) ? rect : null;
  }
  function sameLine(a, b) {
    return a && b && Math.abs((a.top + a.bottom) / 2 - (b.top + b.bottom) / 2) < Math.min(a.height, b.height) * 0.6;
  }

  function paceDuration(w) {
    var base = 60000 / Math.max(PACE.wpm, 30);
    var len = w.text.length, f;
    f = CJK_RE.test(w.text) ? 0.55 : Math.min(1.8, Math.max(0.6, 0.55 + len * 0.075));
    var last = w.text.charAt(len - 1);
    if ('.!?…。！？'.indexOf(last) >= 0) { f += 0.9; } else if (',;:—–，；：、)'.indexOf(last) >= 0) { f += 0.35; }
    return base * f;
  }

  function paceClear() {
    if (!paceSupported()) { return; }
    CSS.highlights.delete('lifeos-pace-line');
    CSS.highlights.delete('lifeos-pace-word');
  }

  function pacePaint(i, rect) {
    var words = PACE.words, first = i, last = i, k;
    for (k = i - 1; k >= 0 && k > i - 80; k--) {
      var rk = paceRect(k);
      if (!rk) { continue; }
      if (!sameLine(rk, rect)) { break; }
      first = k;
    }
    for (k = i + 1; k < words.length && k < i + 80; k++) {
      var rn = paceRect(k);
      if (!rn) { continue; }
      if (!sameLine(rn, rect)) { break; }
      last = k;
    }
    var line = document.createRange();
    line.setStart(words[first].node, words[first].start);
    line.setEnd(words[last].node, words[last].end);
    CSS.highlights.set('lifeos-pace-line', new Highlight(line));
    CSS.highlights.set('lifeos-pace-word', new Highlight(paceRange(words[i])));

    // Текущая строка держится в верхней трети экрана.
    var h = window.innerHeight;
    if (rect.bottom > h * 0.62 || rect.top < h * 0.12) {
      window.scrollTo({ top: Math.max(0, window.scrollY + rect.top - h * 0.3), behavior: 'smooth' });
    }
  }

  function paceStep() {
    if (!PACE.running) { return; }
    if (PACE.dirty || !PACE.words) { paceBuild(); }
    var words = PACE.words, rect = null;
    while (PACE.idx < words.length && !(rect = paceRect(PACE.idx))) { PACE.idx++; }
    if (PACE.idx >= words.length) {
      PACE.running = false;
      paceClear();
      post({ type: 'pace', state: 'end' });
      return;
    }
    pacePaint(PACE.idx, rect);
    PACE.timer = setTimeout(function () { PACE.idx++; paceStep(); }, paceDuration(words[PACE.idx]));
  }

  // Первое слово, видимое сверху экрана (слова идут сверху вниз — бинарный поиск).
  function paceFirstVisible() {
    var words = PACE.words, lo = 0, hi = words.length - 1, ans = words.length;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1, j = mid, rect = null;
      while (j <= hi && !(rect = paceRect(j))) { j++; }
      if (!rect) { hi = mid - 1; continue; }
      if (rect.bottom > 8) { ans = j; hi = mid - 1; } else { lo = j + 1; }
    }
    return ans;
  }

  window.lifeosPaceStyle = function (lineColor, wordColor) {
    paceStyle.textContent = '::highlight(lifeos-pace-line){background-color:' + lineColor + ';}' +
      '::highlight(lifeos-pace-word){background-color:' + wordColor + ';border-radius:3px;}';
  };
  window.lifeosPaceStart = function (wpm, fromTop) {
    if (!paceSupported()) { post({ type: 'pace', state: 'unsupported' }); return; }
    clearTimeout(PACE.timer);
    PACE.wpm = wpm;
    if (PACE.dirty || !PACE.words) { paceBuild(); }
    if (fromTop) {
      PACE.idx = 0;
    } else {
      // Продолжить с текущего слова, если оно на экране; иначе — с первого видимого.
      var rect = (PACE.idx >= 0 && PACE.idx < PACE.words.length) ? paceRect(PACE.idx) : null;
      if (!rect || rect.bottom < 0 || rect.top > window.innerHeight) { PACE.idx = paceFirstVisible(); }
    }
    PACE.running = true;
    post({ type: 'pace', state: 'running' });
    paceStep();
  };
  window.lifeosPacePause = function () {
    clearTimeout(PACE.timer);
    if (PACE.running) { PACE.running = false; post({ type: 'pace', state: 'paused' }); }
  };
  window.lifeosPaceStop = function () {
    clearTimeout(PACE.timer);
    PACE.running = false;
    paceClear();
  };
  window.lifeosPaceSpeed = function (wpm) { PACE.wpm = wpm; };
  // Касание экрана во время чтения ставит подсветку на паузу (пользователь листает или выделяет).
  document.addEventListener('touchstart', function () {
    if (PACE.running) { window.lifeosPacePause(); }
  }, { passive: true });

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
    let webView: WKWebView
    private let bridge = EPUBBridge()
    @ObservationIgnored private var manifest = EPUBManifest(spine: [], sizes: [], toc: [])
    @ObservationIgnored private var root = URL(fileURLWithPath: "/")
    @ObservationIgnored private var pending = EPUBPending.fraction(0)
    @ObservationIgnored private var dark = false
    @ObservationIgnored private var fontScale = 100
    @ObservationIgnored var highlightsProvider: ((Int) -> [Highlight])?
    @ObservationIgnored var onTapHighlight: ((UUID) -> Void)?

    var spineIndex = 0
    var fraction = 0.0
    var selection: EPUBSelection?
    var isLoading = true
    private(set) var isConfigured = false
    var paceState = PaceState.off
    var paceUnsupported = false
    @ObservationIgnored private var paceWPM = 200.0
    @ObservationIgnored private var paceColor = PaceColor.mint
    /// Продолжить подсветку с начала следующей главы после её загрузки.
    @ObservationIgnored private var paceContinueOnLoad = false

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: epubScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.allowsLinkPreview = false
        configuration.userContentController.add(bridge, name: "lifeos")
        webView.navigationDelegate = bridge
        bridge.owner = self
    }

    func configure(root: URL, manifest: EPUBManifest, dark: Bool, fontScale: Int) {
        self.root = root.resolvingSymlinksInPath()
        self.manifest = manifest
        self.dark = dark
        self.fontScale = fontScale
        isConfigured = true
    }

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

    func setTheme(dark: Bool, fontScale: Int) {
        self.dark = dark
        self.fontScale = fontScale
        // Смена размера шрифта меняет высоту страницы — позиция восстанавливается по доле.
        // Во время ведущей подсветки прокруткой управляет она сама.
        let scroll = paceState == .running ? "" : "lifeosScrollTo(\(fraction));"
        run("lifeosSetTheme(\(dark), \(fontScale)); \(paceStyleScript)\(scroll)")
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

    func paceStop() {
        paceContinueOnLoad = false
        paceState = .off
        run("lifeosPaceStop();")
    }

    private var paceStyleScript: String {
        "lifeosPaceStyle(\(Self.quote(paceColor.lineCSS(dark: dark))), \(Self.quote(paceColor.wordCSS(dark: dark))));"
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
        var script = "lifeosSetTheme(\(dark), \(fontScale));"
        let highlights = (highlightsProvider?(spineIndex) ?? []).map(Self.payload)
        script += "lifeosApplyAll(\(Self.json(highlights)));"
        switch pending {
        case .fraction(let value): script += "lifeosScrollTo(\(value));"
        case .highlight(let id): script += "lifeosScrollToHighlight(\(Self.quote(id.uuidString)));"
        case .anchor(let name): script += "lifeosScrollToAnchor(\(Self.quote(name)));"
        }
        script += "lifeosReport();"
        script += paceStyleScript
        if paceContinueOnLoad {
            paceContinueOnLoad = false
            script += "lifeosPaceStart(\(paceWPM), true);"
        } else if paceState != .off {
            paceState = .off
        }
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
        case "pace":
            switch body["state"] as? String {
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
    @State private var controller = EPUBReaderController()
    @State private var showPanel = false
    @State private var editing: Highlight?
    @AppStorage("paceSpeed") private var paceSpeed = 1.0
    @AppStorage("paceColor") private var paceColorKey = PaceColor.mint.rawValue
    @AppStorage("paceBaseWPM") private var paceBase = PaceSettings.defaultBase

    private var currentBookmark: Bookmark? {
        book.bookmarkList.first { $0.spineIndex == controller.spineIndex && abs($0.scroll - controller.fraction) < 0.02 }
    }

    var body: some View {
        content
            .navigationTitle(controller.chapterTitle.isEmpty ? book.title : controller.chapterTitle)
            .toolbar { toolbarItems }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .animation(.spring(duration: 0.3), value: controller.selection != nil)
            .animation(.spring(duration: 0.3), value: controller.paceState)
            .modifier(sheets)
            .modifier(lifecycle)
    }

    private var content: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            EPUBWebView(webView: controller.webView)
            if controller.isLoading { ProgressView() }
        }
        .overlay(alignment: .bottomTrailing) {
            if controller.paceState == .off, controller.selection == nil, !controller.isLoading {
                PaceStartButton { controller.paceStart() }
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Крупнее", systemImage: "textformat.size.larger") { fontScale = min(fontScale + 10, 220) }
                Button("Мельче", systemImage: "textformat.size.smaller") { fontScale = max(fontScale - 10, 70) }
                Button("Стандартный размер") { fontScale = 100 }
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

    @ViewBuilder private var bottomBar: some View {
        if controller.paceState != .off {
            PaceBar(state: controller.paceState, speed: $paceSpeed, colorKey: $paceColorKey, baseWPM: $paceBase,
                    onToggle: { controller.paceState == .running ? controller.pacePause() : controller.paceStart() },
                    onStop: { controller.paceStop() })
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controller.selection != nil {
            SelectionBar(onHighlight: { makeHighlight(color: $0) },
                         onQuote: { makeHighlight(color: "yellow", favorite: true) },
                         onComment: { makeHighlight(color: "yellow", edit: true) },
                         onCopy: {
                             UIPasteboard.general.string = controller.selection?.text
                             controller.clearSelection()
                         })
        } else {
            chapterBar
        }
    }

    private var sheets: EPUBSheets {
        EPUBSheets(book: book, manifest: manifest, controller: controller, showPanel: $showPanel, editing: $editing,
                   onDeleteHighlight: { DataService.delete($0, context) })
    }

    private var lifecycle: EPUBLifecycle {
        EPUBLifecycle(controller: controller, colorScheme: colorScheme, fontScale: fontScale,
                      paceSpeed: paceSpeed, paceBase: paceBase, paceColorKey: paceColorKey,
                      onStart: start, onConfigurePace: configurePace, onSavePosition: savePosition)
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

    private func configurePace() {
        controller.paceConfigure(wpm: Double(paceBase) * paceSpeed, color: PaceColor(rawValue: paceColorKey) ?? .mint)
    }

    private func start() {
        guard !controller.isConfigured else { return }
        controller.configure(root: book.contentURL, manifest: manifest, dark: colorScheme == .dark, fontScale: fontScale)
        configurePace()
        controller.highlightsProvider = { index in
            book.highlightList.filter { $0.pageIndex < 0 && $0.spineIndex == index }
        }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
        switch target {
        case .highlight(let highlight):
            controller.open(highlight.spineIndex, then: .highlight(highlight.uid))
        case .bookmark(let bookmark):
            controller.open(bookmark.spineIndex, then: .fraction(bookmark.scroll))
        case nil:
            controller.open(min(book.spineIndex, manifest.spine.count - 1), then: .fraction(book.spineScroll))
        }
    }

    private func savePosition() {
        guard !controller.isLoading else { return }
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
        if favorite { Haptics.success() } else { Haptics.tap() }
        if edit { editing = highlight }
    }
}

/// Листы ридера и предупреждение о ведущей подсветке — вынесены, чтобы body проверялся компилятором быстро.
private struct EPUBSheets: ViewModifier {
    let book: Book
    let manifest: EPUBManifest
    @Bindable var controller: EPUBReaderController
    @Binding var showPanel: Bool
    @Binding var editing: Highlight?
    let onDeleteHighlight: (Highlight) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Ведущая подсветка недоступна", isPresented: $controller.paceUnsupported) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Для неё нужна iOS 18 или новее.")
            }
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
                                   onDeleteHighlight(highlight)
                               })
            }
    }
}

/// Реакции ридера на появление, тему, шрифт, настройки подсветки и прокрутку.
private struct EPUBLifecycle: ViewModifier {
    let controller: EPUBReaderController
    let colorScheme: ColorScheme
    let fontScale: Int
    let paceSpeed: Double
    let paceBase: Int
    let paceColorKey: String
    let onStart: () -> Void
    let onConfigurePace: () -> Void
    let onSavePosition: () -> Void

    private var paceKey: String { "\(paceSpeed)|\(paceBase)|\(paceColorKey)" }
    private var themeKey: String { "\(colorScheme == .dark)|\(fontScale)" }
    private var positionKey: String { "\(controller.spineIndex)|\(controller.fraction)" }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: onStart)
            .onDisappear(perform: disappear)
            .onChange(of: controller.paceState, paceStateChanged)
            .onChange(of: paceKey, onConfigurePace)
            .onChange(of: themeKey, applyTheme)
            .onChange(of: positionKey, onSavePosition)
    }

    private func disappear() {
        controller.paceStop()
        UIApplication.shared.isIdleTimerDisabled = false
        controller.teardown()
    }

    /// Пока идёт подсветка, экран не гаснет.
    private func paceStateChanged() {
        let running: Bool = controller.paceState == .running
        UIApplication.shared.isIdleTimerDisabled = running
    }

    private func applyTheme() {
        let dark: Bool = colorScheme == .dark
        controller.setTheme(dark: dark, fontScale: fontScale)
    }
}
