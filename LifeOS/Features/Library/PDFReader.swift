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

    @objc func handle(_ gesture: UITapGestureRecognizer) {
        onTap?(gesture.location(in: gesture.view))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Управляет PDFView: загрузка документа, позиция, выделение и аннотации-подсветки.
/// Подсветки хранятся в SwiftData и накладываются на страницы при открытии — исходный файл не меняется.
@MainActor
@Observable
final class PDFReaderController {
    let pdfView = PDFView()
    private let tapHandler = PDFTapHandler()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var onTapHighlight: ((UUID) -> Void)?

    var pageIndex = 0
    var pageCount = 0
    var selectedText = ""
    var isLoaded = false
    var failed = false
    var outline: [(title: String, level: Int, page: Int)] = []

    init() {
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .secondarySystemBackground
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
            DispatchQueue.main.async { [weak self] in self?.go(toPage: index) }
        }
    }

    func go(toPage index: Int) {
        guard let document = pdfView.document, let page = document.page(at: min(max(index, 0), document.pageCount - 1)) else { return }
        pdfView.go(to: page)
    }

    func go(to highlight: Highlight) {
        guard let document = pdfView.document, let page = document.page(at: highlight.pageIndex) else { return }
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

    private func selectionChanged() {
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

    private var currentBookmark: Bookmark? {
        book.bookmarkList.first { $0.pageIndex == controller.pageIndex }
    }

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground).ignoresSafeArea()
            if controller.failed {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "Не удалось открыть PDF", message: "Файл повреждён или не поддерживается.")
            } else {
                PDFKitView(pdfView: controller.pdfView)
                if !controller.isLoaded { ProgressView() }
            }
        }
        .navigationTitle(book.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if controller.isLoaded, !hasOutlineUnits {
                    Button { showUnits = true } label: { Image(systemName: "ticket") }
                        .accessibilityLabel("Разделы чтения для билетов")
                }
                Button(action: toggleBookmark) {
                    Image(systemName: currentBookmark == nil ? "bookmark" : "bookmark.fill")
                }
                .accessibilityLabel(currentBookmark == nil ? "Добавить закладку" : "Убрать закладку")
                Button { showPanel = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Оглавление, закладки и выделения")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !controller.selectedText.isEmpty {
                SelectionBar(onHighlight: { makeHighlight(color: $0) },
                             onQuote: { makeHighlight(color: "yellow", favorite: true) },
                             onComment: { makeHighlight(color: "yellow", edit: true) },
                             onCopy: {
                                 UIPasteboard.general.string = controller.selectedText
                                 controller.clearSelection()
                             })
            } else if controller.isLoaded {
                VStack(spacing: 0) {
                    ReadingUnitBar(tracker: tracker)
                    pageBar
                }
            }
        }
        .animation(.spring(duration: 0.3), value: controller.selectedText.isEmpty)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if scenePhase == .active, controller.isLoaded { tracker.tick() }
        }
        .sheet(isPresented: $showUnits) {
            PDFUnitsSheet(book: book, pageCount: controller.pageCount, currentPage: controller.pageIndex) {
                tracker.replaceUnits(customUnits(), page: controller.pageIndex)
            }
        }
        .onChange(of: controller.isLoaded) { _, loaded in
            if loaded { setupUnits() }
        }
        .sheet(isPresented: $showPanel) {
            ReaderPanel(book: book,
                        toc: controller.outline.enumerated().map { ReaderTOCItem(id: $0.offset, title: $0.element.title, level: $0.element.level) },
                        onTOC: { controller.go(toPage: controller.outline[$0.id].page) },
                        onBookmark: { controller.go(toPage: $0.pageIndex) },
                        onHighlight: { controller.go(to: $0) })
        }
        .sheet(item: $editing) { highlight in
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
        .onAppear(perform: start)
        .onDisappear {
            tracker.flush()
            controller.teardown()
        }
        .onChange(of: controller.pageIndex) { _, index in
            guard controller.isLoaded else { return }
            tracker.movePDF(page: index)
            book.pdfPage = index
            book.updateProgress(Double(index + 1) / Double(max(controller.pageCount, 1)))
            if !isScrubbing { sliderValue = Double(index) }
        }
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
        guard !controller.isLoaded else { return }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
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
        tracker.configure(book: book, units: outline.isEmpty ? customUnits() : outline, context: context)
        tracker.movePDF(page: controller.pageIndex)
    }

    private func customUnits() -> [ReadingUnit] {
        GameTicketService.records(bookUID: book.uid, context)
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
        if favorite { Haptics.success() } else { Haptics.tap() }
        if edit { editing = highlight }
    }
}
