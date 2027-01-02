import SwiftUI
import SwiftData
import PDFKit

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
    @State private var showPanel = false
    @State private var editing: Highlight?
    @State private var wordToAdd: WordPick?
    @State private var sliderValue = 0.0
    @State private var isScrubbing = false
    @State private var jumpedBySlider = false
    @State private var lastTurn = Date()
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
            .sheet(item: $wordToAdd) { pick in
                if let words = AppStores.words {
                    QuickWordSheet(hanzi: pick.text).modelContainer(words)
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
            .onAppear(perform: start)
            .onDisappear(perform: close)
            .onChange(of: controller.pageIndex) { _, index in pageChanged(index) }
            .onChange(of: controller.paceState) { _, _ in paceStateChanged() }
            .onChange(of: paceKey) { _, _ in configurePace() }
            .onChange(of: rememberPlace) { _, on in controller.setRememberPlace(on) }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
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
                         onQuote: { perform(.favorite) },
                         onComment: { perform(.comment) },
                         onCopy: {
                             UIPasteboard.general.string = controller.selectedText
                             controller.clearSelection()
                         },
                         onWord: controller.selectedText.count <= WordPick.maxLength ? { perform(.word) } : nil)
        } else if controller.isLoaded {
            VStack(spacing: 0) {
                if !hintSeen { ReaderHint { withAnimation { hintSeen = true } } }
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
        // Страница, которую не листали пять минут, — телефон отложили, а не читают.
        guard scenePhase == .active, controller.isLoaded, Date().timeIntervalSince(lastTurn) < 300 else { return }
        ReadingTracker.add(1)
    }

    private func pageChanged(_ index: Int) {
        guard controller.isLoaded else { return }
        lastTurn = Date()
        if ReaderPosition.shouldSave(target) {
            book.pdfPage = index
            // Перелистнуть в конец ползунком — ещё не дочитать.
            book.updateProgress(Double(index + 1) / Double(max(controller.pageCount, 1)), mayFinish: !jumpedBySlider)
        }
        jumpedBySlider = false
        if !isScrubbing { sliderValue = Double(index) }
    }

    private func close() {
        UIApplication.shared.isIdleTimerDisabled = false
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
                    guard !active, Int(sliderValue) != controller.pageIndex else { return }
                    jumpedBySlider = true
                    controller.go(toPage: Int(sliderValue))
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
        controller.pdfView.onMenuAction = perform
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoSelect") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                controller.demoSelect()
                if UserDefaults.standard.bool(forKey: "demoFavorite") {
                    try? await Task.sleep(for: .seconds(1))
                    perform(.favorite)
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
        controller.load(url: book.fileURL, startPage: page, highlights: book.highlightList, target: jump)
    }

    private func perform(_ action: ReaderAction) {
        switch action {
        case .favorite: makeHighlight(color: Palette.defaultHighlight, favorite: true)
        case .highlight: makeHighlight(color: Palette.defaultHighlight)
        case .comment: makeHighlight(color: Palette.defaultHighlight, edit: true)
        case .word: addWord()
        }
    }

    private func addWord() {
        guard let pick = WordPick(selection: controller.selectedText) else {
            toast = WordPick.hint
            return
        }
        controller.clearSelection()
        wordToAdd = pick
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
        context.saveOrReport()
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
        context.saveOrReport()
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
                guard query.count >= 2 else { hits = []; isSearching = false; return }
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
