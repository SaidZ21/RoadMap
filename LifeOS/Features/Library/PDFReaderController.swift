import SwiftUI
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
    var onMenuAction: ((ReaderAction) -> Void)?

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
    /// `target` — выделение, на котором книгу открыли: к нему переходим сразу, как документ готов.
    func load(url: URL, startPage: Int, highlights: [Highlight], target: Highlight?) {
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
                if let target { self?.go(to: target) } else { self?.go(toPage: index) }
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
        let ranges = PaceTiming.words(in: document.page(at: index)?.string ?? "")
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
