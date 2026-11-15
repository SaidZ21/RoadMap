import SwiftUI
import SwiftData
import PDFKit

struct StoredRect: Codable {
    var p: Int
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

private final class PDFTapHandler: NSObject, UIGestureRecognizerDelegate {
    var onTap: ((CGPoint) -> Void)?
    var onUserTouch: (() -> Void)?

    @objc func handle(_ gesture: UITapGestureRecognizer) {
        onTap?(gesture.location(in: gesture.view))
    }

    /// Пользователь начал листать или масштабировать — ведущая подсветка встаёт на паузу.
    @objc func handlePan(_ gesture: UIGestureRecognizer) {
        if gesture.state == .began { onUserTouch?() }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// PDFView с дополнительными пунктами в системном меню выделенного текста.
final class ReaderPDFView: PDFView {
    var onMenuAction: ((String) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.insertChild(ReaderMenu.make { [weak self] in self?.onMenuAction?($0) }, atStartOfMenu: .standardEdit)
    }
}

struct PDFSearchHit: Identifiable {
    let id: Int
    let page: Int
    let snippet: String
    let selection: PDFSelection
}

/// Управляет PDFView: загрузка документа, позиция, выделение и аннотации-подсветки.
/// Подсветки хранятся в SwiftData и накладываются на страницы при открытии — исходный файл не меняется.
@MainActor
@Observable
final class PDFReaderController {
    let pdfView = ReaderPDFView()
    private let tapHandler = PDFTapHandler()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var onTapHighlight: ((UUID) -> Void)?

    var pageIndex = 0
    var pageCount = 0
    var selectedText = ""
    var isLoaded = false
    var failed = false
    var outline: [(title: String, level: Int, page: Int)] = []

    // Ведущая подсветка
    var paceState = PaceState.off
    var paceMessage: String?
    @ObservationIgnored private var paceTask: Task<Void, Never>?
    @ObservationIgnored private var paceWPM = 200.0
    @ObservationIgnored private var paceColor = PaceColor.mint
    @ObservationIgnored private var paceDark = false
    @ObservationIgnored private var pacePage = 0
    @ObservationIgnored private var paceWord = 0
    @ObservationIgnored private var paceWords: [Int: [NSRange]] = [:]
    @ObservationIgnored private var panHooked = false
    /// Место остановки подсветки (страница и номер слова) и настройка «Запоминать, где остановился».
    var paceMark: PaceMark?
    @ObservationIgnored var rememberPlace = true
    @ObservationIgnored var onPaceMark: ((PaceMark) -> Void)?

    init() {
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = UIColor(Color.screen)
        pdfView.pageShadowsEnabled = false

        let tap = UITapGestureRecognizer(target: tapHandler, action: #selector(PDFTapHandler.handle(_:)))
        tap.delegate = tapHandler
        pdfView.addGestureRecognizer(tap)
        tapHandler.onTap = { [weak self] point in self?.handleTap(at: point) }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .PDFViewPageChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageChanged() }
        })
        observers.append(center.addObserver(forName: .PDFViewSelectionChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionChanged() }
        })
    }

    func teardown() {
        paceStop()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        pdfView.document = nil
    }

    /// Документ открывается вне главного потока; PDFKit подгружает страницы по мере прокрутки.
    func load(url: URL, startPage: Int, highlights: [Highlight]) {
        Task {
            let document = await Task.detached(priority: .userInitiated) { PDFDocument(url: url) }.value
            guard let document, document.pageCount > 0 else {
                failed = true
                return
            }
            pdfView.document = document
            pageCount = document.pageCount
            outline = Self.flatten(document)
            for highlight in highlights { addAnnotations(for: highlight) }
            isLoaded = true
            let index = min(max(startPage, 0), document.pageCount - 1)
            pageIndex = index
            DispatchQueue.main.async { [weak self] in
                self?.go(toPage: index)
                self?.showMark()
            }
        }
    }

    func go(toPage index: Int) {
        guard let document = pdfView.document, let page = document.page(at: min(max(index, 0), document.pageCount - 1)) else { return }
        pdfView.go(to: page)
    }

    func go(to highlight: Highlight) {
        // Выделения, сделанные в режиме «Текст», не привязаны к странице оригинала.
        guard highlight.pageIndex >= 0, let document = pdfView.document, let page = document.page(at: highlight.pageIndex) else { return }
        if let rect = rects(of: highlight).first(where: { $0.p == highlight.pageIndex }) {
            pdfView.go(to: CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h), on: page)
        } else {
            pdfView.go(to: page)
        }
    }

    func chapterTitle(forPage index: Int) -> String {
        outline.last { $0.page <= index }?.title ?? ""
    }

    private func pageChanged() {
        guard let page = pdfView.currentPage, let document = pdfView.document else { return }
        pageIndex = document.index(for: page)
    }

    /// Поиск по тексту книги вне главного потока; не более 200 совпадений.
    func search(_ text: String) async -> [PDFSearchHit] {
        guard let document = pdfView.document, text.count >= 2 else { return [] }
        return await Task.detached(priority: .userInitiated) { () -> [PDFSearchHit] in
            let found = document.findString(text, withOptions: [.caseInsensitive, .diacriticInsensitive])
            return found.prefix(200).enumerated().map { index, selection -> PDFSearchHit in
                let page = selection.pages.first.map { document.index(for: $0) } ?? 0
                let context = (selection.copy() as? PDFSelection) ?? selection
                context.extend(atStart: 30)
                context.extend(atEnd: 60)
                let snippet = (context.string ?? "").replacingOccurrences(of: "\n", with: " ")
                return PDFSearchHit(id: index, page: page, snippet: snippet, selection: selection)
            }
        }.value
    }

    func show(_ hit: PDFSearchHit) {
        pdfView.go(to: hit.selection)
        pdfView.setCurrentSelection(hit.selection, animate: true)
        selectionChanged()
    }

    #if DEBUG
    /// Программное выделение для автоматических скриншотов.
    func demoSelect() {
        guard let page = pdfView.currentPage, let selection = page.selection(for: NSRange(location: 0, length: 80)) else { return }
        pdfView.setCurrentSelection(selection, animate: false)
        selectionChanged()
    }
    #endif

    func selectionChanged() {
        selectedText = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func clearSelection() {
        pdfView.clearSelection()
        selectedText = ""
    }

    /// Текст и прямоугольники текущего выделения (по строкам, в координатах страниц).
    func currentSelection() -> (text: String, page: Int, rects: [StoredRect])? {
        guard let selection = pdfView.currentSelection, let document = pdfView.document,
              let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        var rects: [StoredRect] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 0.5, bounds.height > 0.5 else { continue }
                rects.append(StoredRect(p: document.index(for: page), x: bounds.origin.x, y: bounds.origin.y,
                                        w: bounds.width, h: bounds.height))
            }
        }
        guard let first = rects.first else { return nil }
        return (text, first.p, rects)
    }

    private func rects(of highlight: Highlight) -> [StoredRect] {
        guard let data = highlight.rectsData else { return [] }
        return (try? JSONDecoder().decode([StoredRect].self, from: data)) ?? []
    }

    func addAnnotations(for highlight: Highlight) {
        guard let document = pdfView.document else { return }
        let color = Palette.highlightUIColor(highlight.colorKey).withAlphaComponent(0.4)
        for rect in rects(of: highlight) {
            guard let page = document.page(at: rect.p) else { continue }
            let annotation = PDFAnnotation(bounds: CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h),
                                           forType: .highlight, withProperties: nil)
            annotation.color = color
            annotation.userName = highlight.uid.uuidString
            page.addAnnotation(annotation)
        }
    }

    func removeAnnotations(for highlight: Highlight) {
        guard let document = pdfView.document else { return }
        let name = highlight.uid.uuidString
        for index in Set(rects(of: highlight).map(\.p)) {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.userName == name {
                page.removeAnnotation(annotation)
            }
        }
    }

    private func handleTap(at point: CGPoint) {
        guard let page = pdfView.page(for: point, nearest: false) else { return }
        let location = pdfView.convert(point, to: page)
        if let name = page.annotation(at: location)?.userName, let id = UUID(uuidString: name) {
            onTapHighlight?(id)
        }
    }

    // MARK: Ведущая подсветка

    func paceConfigure(wpm: Double, color: PaceColor, dark: Bool) {
        paceWPM = wpm
        paceColor = color
        paceDark = dark
    }

    func paceStart() {
        guard let document = pdfView.document, paceState != .running else { return }
        hookUserScrolling()
        clearSelection()
        if paceState == .off || !isPaceWordVisible() {
            guard let start = firstVisibleWord(in: document) else {
                paceMessage = "В этом PDF нет текстового слоя (например, это скан), поэтому подсветке не за чем следовать."
                return
            }
            (pacePage, paceWord) = start
        }
        paceState = .running
        paceTask?.cancel()
        paceTask = Task { [weak self] in await self?.paceLoop() }
    }

    func pacePause() {
        guard paceState == .running else { return }
        paceTask?.cancel()
        paceTask = nil
        paceState = .paused
        saveMark()
    }

    func paceStop() {
        let wasActive = paceState != .off
        paceTask?.cancel()
        paceTask = nil
        paceState = .off
        pdfView.highlightedSelections = nil
        // Выключили подсветку — на её месте остаётся метка, чтобы знать, откуда продолжить.
        if wasActive { saveMark() }
        showMark()
    }

    /// Продолжить с места остановки.
    func paceResume() {
        guard let mark = paceMark, let document = pdfView.document, paceState != .running,
              mark.spine < document.pageCount else { return }
        hookUserScrolling()
        clearSelection()
        pacePage = mark.spine
        paceWord = mark.offset
        if let page = document.page(at: pacePage) { pdfView.go(to: page) }
        paceState = .running
        paceTask?.cancel()
        paceTask = Task { [weak self] in await self?.paceLoop() }
    }

    func setRememberPlace(_ on: Bool) {
        rememberPlace = on
        guard paceState == .off else { return }
        if on { showMark() } else { pdfView.highlightedSelections = nil }
    }

    func clearPaceMark() {
        paceMark = nil
        if paceState == .off { pdfView.highlightedSelections = nil }
    }

    private func saveMark() {
        guard rememberPlace, let document = pdfView.document, pacePage < document.pageCount else { return }
        let words = words(onPage: pacePage, document)
        guard paceWord < words.count else { return }
        let text = (document.page(at: pacePage)?.string as NSString?)?.substring(with: words[paceWord]) ?? ""
        let mark = PaceMark(spine: pacePage, offset: paceWord, word: text)
        paceMark = mark
        onPaceMark?(mark)
    }

    /// Метка: строка, где остановилась подсветка, подсвечена фирменным цветом.
    func showMark() {
        guard paceState == .off else { return }
        guard rememberPlace, let mark = paceMark, let document = pdfView.document,
              let page = document.page(at: mark.spine) else {
            pdfView.highlightedSelections = nil
            return
        }
        let words = words(onPage: mark.spine, document)
        guard mark.offset < words.count, let word = page.selection(for: words[mark.offset]) else {
            pdfView.highlightedSelections = nil
            return
        }
        let line = word.copy() as? PDFSelection ?? word
        line.extendForLineBoundaries()
        line.color = UIColor(Brand.accent).withAlphaComponent(0.22)
        pdfView.highlightedSelections = [line]
    }

    private func paceLoop() async {
        while !Task.isCancelled, paceState == .running {
            guard let document = pdfView.document else { break }
            guard pacePage < document.pageCount else {
                paceStop()
                break
            }
            let words = words(onPage: pacePage, document)
            guard paceWord < words.count, let page = document.page(at: pacePage) else {
                pacePage += 1
                paceWord = 0
                continue
            }
            guard let selection = page.selection(for: words[paceWord]),
                  !selection.bounds(for: page).isEmpty else {
                paceWord += 1
                continue
            }
            paint(selection, on: page)
            let text = selection.string ?? ""
            if paceWord % 20 == 0 { saveMark() }
            try? await Task.sleep(for: .seconds(PaceTiming.duration(of: text, wpm: paceWPM)))
            if Task.isCancelled { break }
            paceWord += 1
        }
    }

    private func paint(_ word: PDFSelection, on page: PDFPage) {
        let line = word.copy() as? PDFSelection ?? word
        line.extendForLineBoundaries()
        line.color = paceColor.lineColor(dark: paceDark)
        word.color = paceColor.wordColor(dark: paceDark)
        pdfView.highlightedSelections = [line, word]

        // Текущая строка держится в верхней трети экрана.
        let rect = pdfView.convert(word.bounds(for: page), from: page)
        let height = pdfView.bounds.height
        guard rect.maxY > height * 0.62 || rect.minY < height * 0.12 else { return }
        if let scroll = scrollView {
            let delta = rect.minY - height * 0.3
            let maxY = max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let y = min(max(scroll.contentOffset.y + delta, -scroll.adjustedContentInset.top), maxY)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
        } else {
            pdfView.go(to: line.bounds(for: page).insetBy(dx: 0, dy: -height * 0.3), on: page)
        }
    }

    /// Слова страницы как диапазоны в её тексте; иероглифы — по одному.
    private func words(onPage index: Int, _ document: PDFDocument) -> [NSRange] {
        if let cached = paceWords[index] { return cached }
        var ranges: [NSRange] = []
        if let text = document.page(at: index)?.string,
           let regex = try? NSRegularExpression(pattern: PaceTiming.wordPattern) {
            ranges = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
        }
        paceWords[index] = ranges
        return ranges
    }

    /// Первое слово ниже верхнего края экрана на текущей странице (или на следующих, если там текста нет).
    private func firstVisibleWord(in document: PDFDocument) -> (Int, Int)? {
        guard let current = pdfView.currentPage else { return nil }
        let startIndex = document.index(for: current)
        let topY = pdfView.convert(CGPoint(x: pdfView.bounds.midX, y: pdfView.safeAreaInsets.top + 8), to: current).y
        for index in startIndex..<min(startIndex + 8, document.pageCount) {
            guard let page = document.page(at: index) else { continue }
            let words = words(onPage: index, document)
            guard !words.isEmpty else { continue }
            if index != startIndex { return (index, 0) }
            // Координаты страницы PDF растут вверх: видимые слова лежат ниже topY.
            for (offset, range) in words.enumerated() {
                if let bounds = page.selection(for: range)?.bounds(for: page), !bounds.isEmpty, bounds.maxY <= topY + 2 {
                    return (index, offset)
                }
            }
            return (index, 0)
        }
        return nil
    }

    private func isPaceWordVisible() -> Bool {
        guard let document = pdfView.document, let page = document.page(at: pacePage) else { return false }
        let words = words(onPage: pacePage, document)
        guard paceWord < words.count, let selection = page.selection(for: words[paceWord]) else { return false }
        let rect = pdfView.convert(selection.bounds(for: page), from: page)
        return pdfView.bounds.intersects(rect)
    }

    private var scrollView: UIScrollView? {
        pdfView.subviews.first { $0 is UIScrollView } as? UIScrollView
    }

    private func hookUserScrolling() {
        guard !panHooked, let scroll = scrollView else { return }
        panHooked = true
        tapHandler.onUserTouch = { [weak self] in self?.pacePause() }
        scroll.panGestureRecognizer.addTarget(tapHandler, action: #selector(PDFTapHandler.handlePan(_:)))
        scroll.pinchGestureRecognizer?.addTarget(tapHandler, action: #selector(PDFTapHandler.handlePan(_:)))
    }

    private static func flatten(_ document: PDFDocument) -> [(title: String, level: Int, page: Int)] {
        var result: [(title: String, level: Int, page: Int)] = []
        func walk(_ node: PDFOutline, level: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                if let page = child.destination?.page {
                    result.append((title: child.label ?? "", level: level, page: document.index(for: page)))
                }
                if level < 4 { walk(child, level: level + 1) }
            }
        }
        if let root = document.outlineRoot { walk(root, level: 0) }
        return result
    }
}

private struct PDFKitView: UIViewRepresentable {
    let pdfView: PDFView
    func makeUIView(context: Context) -> PDFView { pdfView }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

struct PDFReaderView: View {
    @Bindable var book: Book
    let target: ReaderTarget?
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var controller = PDFReaderController()
    @State private var tracker = ReadingUnitTracker()
    @State private var hasOutlineUnits = true
    @State private var showUnits = false
    @State private var showPanel = false
    @State private var editing: Highlight?
    @State private var sliderValue = 0.0
    @State private var isScrubbing = false
    @State private var showSearch = false
    @State private var toast: String?
    @AppStorage("readerHintSeen") private var hintSeen = false
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("paceSpeed") private var paceSpeed = 1.0
    @AppStorage("paceColor") private var paceColorKey = PaceColor.mint.rawValue
    @AppStorage("paceBaseWPM") private var paceBase = PaceSettings.defaultBase
    @AppStorage(PaceMarkStore.settingKey) private var rememberPlace = true

    private var currentBookmark: Bookmark? {
        book.bookmarkList.first { $0.pageIndex == controller.pageIndex }
    }

    // Тело разбито на части: длинную цепочку модификаторов компилятор не успевает проверить.
    var body: some View {
        withLifecycle
    }

    private var readerContent: some View {
        ZStack {
            Color.screen.ignoresSafeArea()
            if controller.failed {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "Не удалось открыть PDF", message: "Файл повреждён или не поддерживается.")
            } else {
                PDFKitView(pdfView: controller.pdfView)
                if !controller.isLoaded { ProgressView() }
            }
        }
        .overlay(alignment: .bottomTrailing) { startOverlay }
    }

    /// «Запуск», а если есть место остановки — «Продолжить» с него и «Отсюда».
    @ViewBuilder private var startOverlay: some View {
        if controller.isLoaded, controller.paceState == .off, controller.selectedText.isEmpty {
            Group {
                if rememberPlace, let mark = controller.paceMark {
                    PaceResumeButtons(word: mark.word, onResume: { controller.paceResume() },
                                      onStartHere: { controller.paceStart() }, onClear: clearMark)
                } else {
                    PaceStartButton { controller.paceStart() }
                }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 12)
            .transition(.scale.combined(with: .opacity))
        }
    }

    private func clearMark() {
        controller.clearPaceMark()
        PaceMarkStore.clear(book.uid, .page)
        Haptics.tap()
    }

    private var withChrome: some View {
        readerContent
            .navigationTitle(book.title)
            .toolbar { toolbarItems }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .toast($toast)
            .animation(.spring(duration: 0.3), value: controller.selectedText.isEmpty)
            .animation(.spring(duration: 0.3), value: controller.paceState)
    }

    private var withSheets: some View {
        withChrome
            .sheet(isPresented: $showSearch) {
                PDFSearchSheet(controller: controller)
            }
            .sheet(isPresented: $showUnits) {
                PDFUnitsSheet(book: book, pageCount: controller.pageCount, currentPage: controller.pageIndex) {
                    tracker.replaceUnits(customUnits(), page: controller.pageIndex)
                }
            }
            .sheet(isPresented: $showPanel) { panel }
            .sheet(item: $editing) { highlightSheet($0) }
            .alert("Ведущая подсветка", isPresented: paceMessageShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(controller.paceMessage ?? "")
            }
    }

    private var withLifecycle: some View {
        withSheets
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in tick() }
            .onChange(of: controller.isLoaded) { _, loaded in
                if loaded { setupUnits() }
            }
            .onAppear(perform: start)
            .onDisappear(perform: close)
            .onChange(of: controller.pageIndex) { _, index in pageChanged(index) }
            .onChange(of: controller.paceState) { _, _ in paceStateChanged() }
            .onChange(of: paceKey) { _, _ in configurePace() }
            .onChange(of: rememberPlace) { _, on in controller.setRememberPlace(on) }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if controller.isLoaded, !hasOutlineUnits, AppStores.evolution != nil {
                Button { showUnits = true } label: { Image(systemName: "ticket") }
                    .accessibilityLabel("Разделы чтения для билетов")
            }
            Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Поиск по книге")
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
                    rememberPlace: $rememberPlace,
                    onToggle: togglePace, onStop: { controller.paceStop() })
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if !controller.selectedText.isEmpty {
            SelectionBar(onHighlight: { makeHighlight(color: $0) },
                         onQuote: { makeHighlight(color: "yellow", favorite: true) },
                         onComment: { makeHighlight(color: "yellow", edit: true) },
                         onCopy: {
                             UIPasteboard.general.string = controller.selectedText
                             controller.clearSelection()
                         })
        } else if controller.isLoaded {
            VStack(spacing: 0) {
                if !hintSeen { ReaderHint { withAnimation { hintSeen = true } } }
                ReadingUnitBar(tracker: tracker)
                pageBar
            }
        }
    }

    private var panel: some View {
        ReaderPanel(book: book,
                    toc: controller.outline.enumerated().map { ReaderTOCItem(id: $0.offset, title: $0.element.title, level: $0.element.level) },
                    onTOC: { controller.go(toPage: controller.outline[$0.id].page) },
                    onBookmark: { controller.go(toPage: $0.pageIndex) },
                    onHighlight: { controller.go(to: $0) })
    }

    private func highlightSheet(_ highlight: Highlight) -> some View {
        HighlightSheet(highlight: highlight,
                       onColorChange: {
                           controller.removeAnnotations(for: highlight)
                           controller.addAnnotations(for: highlight)
                       },
                       onDelete: {
                           controller.removeAnnotations(for: highlight)
                           DataService.delete(highlight, context)
                       })
    }

    private var paceMessageShown: Binding<Bool> {
        Binding(get: { controller.paceMessage != nil }, set: { if !$0 { controller.paceMessage = nil } })
    }

    private func tick() {
        if scenePhase == .active, controller.isLoaded { tracker.tick() }
    }

    private func pageChanged(_ index: Int) {
        guard controller.isLoaded else { return }
        tracker.movePDF(page: index)
        book.pdfPage = index
        book.updateProgress(Double(index + 1) / Double(max(controller.pageCount, 1)))
        if !isScrubbing { sliderValue = Double(index) }
    }

    private func close() {
        UIApplication.shared.isIdleTimerDisabled = false
        tracker.close()
        controller.teardown()
    }

    // MARK: Ведущая подсветка

    private var paceKey: String { "\(paceSpeed)|\(paceBase)|\(paceColorKey)|\(colorScheme == .dark)" }

    private func configurePace() {
        let dark: Bool = colorScheme == .dark
        controller.paceConfigure(wpm: Double(paceBase) * paceSpeed, color: PaceColor(rawValue: paceColorKey) ?? .mint, dark: dark)
    }

    private func togglePace() {
        if controller.paceState == .running { controller.pacePause() } else { controller.paceStart() }
    }

    /// Пока идёт подсветка, экран не гаснет.
    private func paceStateChanged() {
        let running: Bool = controller.paceState == .running
        UIApplication.shared.isIdleTimerDisabled = running
    }

    private var pageBar: some View {
        VStack(spacing: 4) {
            if controller.pageCount > 1 {
                Slider(value: $sliderValue, in: 0...Double(controller.pageCount - 1), step: 1) { active in
                    isScrubbing = active
                    if !active { controller.go(toPage: Int(sliderValue)) }
                }
                .accessibilityLabel("Страница")
            }
            Text("Страница \((isScrubbing ? Int(sliderValue) : controller.pageIndex) + 1) из \(controller.pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func start() {
        configurePace()
        guard !controller.isLoaded else { return }
        // Место остановки подсветки: метка появится после загрузки документа.
        controller.rememberPlace = rememberPlace
        controller.paceMark = PaceMarkStore.load(book.uid, .page)
        let uid = book.uid
        controller.onPaceMark = { PaceMarkStore.save($0, uid, .page) }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
        controller.pdfView.onMenuAction = { action in
            switch action {
            case "favorite": makeHighlight(color: "yellow", favorite: true)
            case "comment": makeHighlight(color: "yellow", edit: true)
            default: makeHighlight(color: "yellow")
            }
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoSelect") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                controller.demoSelect()
                if UserDefaults.standard.bool(forKey: "demoFavorite") {
                    try? await Task.sleep(for: .seconds(1))
                    makeHighlight(color: "yellow", favorite: true)
                }
            }
        }
        #endif
        var page = book.pdfPage
        var jump: Highlight?
        switch target {
        case .highlight(let highlight): page = highlight.pageIndex; jump = highlight
        case .bookmark(let bookmark): page = bookmark.pageIndex
        case nil: break
        }
        sliderValue = Double(page)
        controller.load(url: book.fileURL, startPage: page, highlights: book.highlightList)
        if let jump {
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                controller.go(to: jump)
            }
        }
    }

    /// Главы берутся из оглавления PDF; если его нет — из разделов, заданных пользователем.
    private func setupUnits() {
        let outline = ReadingUnits.pdfOutline(controller.outline, pageCount: controller.pageCount)
        hasOutlineUnits = !outline.isEmpty
        tracker.configure(book: book, units: outline.isEmpty ? customUnits() : outline)
        tracker.movePDF(page: controller.pageIndex)
    }

    private func customUnits() -> [ReadingUnit] {
        guard let game = AppStores.evolution?.mainContext else { return [] }
        return GameTicketService.records(bookUID: book.uid, game)
            .filter { $0.source == .pdfCustom && !$0.isDeleted }
            .map(\.unit)
    }

    private func toggleBookmark() {
        if let bookmark = currentBookmark {
            context.delete(bookmark)
        } else {
            let bookmark = Bookmark(title: "Страница \(controller.pageIndex + 1)", book: book)
            let chapter = controller.chapterTitle(forPage: controller.pageIndex)
            if !chapter.isEmpty { bookmark.title += " · " + chapter }
            bookmark.pageIndex = controller.pageIndex
            context.insert(bookmark)
        }
        try? context.save()
        Haptics.tap()
    }

    private func makeHighlight(color: String, favorite: Bool = false, edit: Bool = false) {
        guard let selection = controller.currentSelection() else { return }
        let highlight = Highlight(text: selection.text, colorKey: color, book: book)
        highlight.pageIndex = selection.page
        highlight.chapter = controller.chapterTitle(forPage: selection.page)
        highlight.rectsData = try? JSONEncoder().encode(selection.rects)
        highlight.isFavorite = favorite
        context.insert(highlight)
        controller.addAnnotations(for: highlight)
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

struct PDFSearchSheet: View {
    let controller: PDFReaderController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [PDFSearchHit] = []
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    HStack { ProgressView(); Text("Поиск…").foregroundStyle(.secondary) }
                } else if hits.isEmpty, query.count >= 2 {
                    Text("Ничего не найдено").foregroundStyle(.secondary)
                }
                ForEach(hits) { hit in
                    Button {
                        dismiss()
                        controller.show(hit)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.snippet).font(.subheadline).lineLimit(3).multilineTextAlignment(.leading)
                            Text("Страница \(hit.page + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Слово или фраза")
            .navigationTitle("Поиск по книге")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .task(id: query) {
                guard query.count >= 2 else { hits = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                isSearching = true
                let found = await controller.search(query)
                guard !Task.isCancelled else { return }
                hits = found
                isSearching = false
            }
        }
    }
}
