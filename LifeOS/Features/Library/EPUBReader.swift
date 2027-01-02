import SwiftUI
import SwiftData
import WebKit

struct FootnoteSheet: View {
    let note: Footnote
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(note.text)
                    .font(.body)
                    .fontDesign(.serif)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .navigationTitle(note.label.isEmpty ? "Примечание" : "Примечание \(note.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.fraction(0.4), .large])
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
    /// Листание страницами (по умолчанию) или лентой.
    @AppStorage("readerPaged") private var paged = true
    @AppStorage("readerHintSeen") private var hintSeen = false
    @State private var toast: String?
    @State private var showSettings = false
    @State private var wordToAdd: WordPick?
    @State private var log = ReadingLog()
    @State private var honestProgress = 0.0
    @State private var controller = EPUBReaderController()
    @State private var showPanel = false
    @State private var editing: Highlight?
    @AppStorage("paceSpeed") private var paceSpeed = 1.0
    @AppStorage("paceColor") private var paceColorKey = PaceColor.mint.rawValue
    @AppStorage("paceBaseWPM") private var paceBase = PaceSettings.defaultBase
    @AppStorage(PaceMarkStore.settingKey) private var rememberPlace = true

    private var theme: ReaderTheme {
        (ReaderTheme(rawValue: themeSetting) ?? .auto).resolved(colorScheme)
    }

    private var currentBookmark: Bookmark? {
        // В страницах закладка относится ровно к своей странице.
        let pages = controller.paged ? controller.pageCount : 0
        let tolerance = pages > 1 ? min(0.02, 0.5 / Double(pages - 1)) : 0.02
        return book.bookmarkList.first { $0.spineIndex == controller.spineIndex && abs($0.scroll - controller.fraction) < tolerance }
    }

    // Тело разбито на части: длинную цепочку модификаторов компилятор не успевает проверить.
    var body: some View {
        withLifecycle
    }

    private var readerContent: some View {
        ZStack {
            Color(uiColor: theme.background).ignoresSafeArea()
            EPUBWebView(webView: controller.webView)
            if controller.isLoading { ProgressView() }
            if let error = controller.loadError {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "Глава не открылась", message: error,
                               actionTitle: "Повторить") { controller.reload() }
                    .background(Color(uiColor: theme.background))
            }
        }
        .overlay(alignment: .bottomTrailing) { startOverlay }
    }

    /// «Запуск», а если есть место остановки — «Продолжить» с него и «Отсюда».
    @ViewBuilder private var startOverlay: some View {
        if controller.paceState == .off, controller.selection == nil, !controller.isLoading, controller.loadError == nil {
            Group {
                if rememberPlace, let mark = controller.paceMark {
                    // В страницах кнопки стоят в ряд на нижнем поле, чтобы не закрывать текст.
                    PaceResumeButtons(word: mark.word, onResume: { controller.paceResume() },
                                      onStartHere: { controller.paceStart() }, onClear: clearMark,
                                      horizontal: controller.paged)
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
        PaceMarkStore.clear(book.uid, .text)
        Haptics.tap()
    }

    private var withChrome: some View {
        readerContent
            .navigationTitle(controller.chapterTitle.isEmpty ? book.title : controller.chapterTitle)
            .toolbar { toolbarItems }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .toast($toast)
            .animation(.spring(duration: 0.3), value: controller.selection != nil)
            .animation(.spring(duration: 0.3), value: controller.paceState)
    }

    private var withSheets: some View {
        withChrome
            .sheet(item: $wordToAdd) { pick in
                if let words = AppStores.words {
                    QuickWordSheet(hanzi: pick.text).modelContainer(words)
                }
            }
            .sheet(isPresented: $showSettings) {
                ReaderSettingsSheet(themeSetting: $themeSetting, fontScale: $fontScale, paged: $paged)
            }
            .sheet(item: $controller.footnote) { FootnoteSheet(note: $0) }
            .sheet(isPresented: $showPanel) { panel }
            .sheet(item: $editing) { highlightSheet($0) }
            .alert("Ведущая подсветка недоступна", isPresented: $controller.paceUnsupported) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Для неё нужна iOS 18 или новее.")
            }
    }

    private var withLifecycle: some View {
        withSheets
            .onAppear(perform: start)
            .onDisappear(perform: close)
            .onChange(of: theme) { _, value in controller.setTheme(value, fontScale: fontScale) }
            .onChange(of: fontScale) { _, scale in controller.setTheme(theme, fontScale: scale) }
            .onChange(of: controller.fraction) { _, _ in savePosition() }
            // Новая глава открывается с той же доли, что и прежняя (обычно с нуля), поэтому её место пишется отдельно.
            .onChange(of: controller.isLoading) { _, loading in if !loading { savePosition() } }
            .onChange(of: controller.paceState) { _, _ in paceStateChanged() }
            .onChange(of: paceKey) { _, _ in configurePace() }
            .onChange(of: rememberPlace) { _, on in controller.setRememberPlace(on) }
            .onChange(of: paged) { _, on in controller.setPaged(on) }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showSettings = true } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("Цвет фона и размер шрифта")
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
                    rememberPlace: $rememberPlace, onToggle: togglePace, onStop: { controller.paceStop() })
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controller.selection != nil {
            SelectionBar(onHighlight: { makeHighlight(color: $0) },
                         onQuote: { perform(.favorite) },
                         onComment: { perform(.comment) },
                         onCopy: {
                             UIPasteboard.general.string = controller.selection?.text
                             controller.clearSelection()
                         },
                         onWord: (controller.selection?.text.count ?? 0) <= WordPick.maxLength ? { perform(.word) } : nil)
        } else {
            VStack(spacing: 0) {
                if !hintSeen { ReaderHint { withAnimation { hintSeen = true } } }
                chapterBar
            }
        }
    }

    private var panel: some View {
        ReaderPanel(book: book,
                    toc: manifest.toc.enumerated().map { ReaderTOCItem(id: $0.offset, title: $0.element.title, level: $0.element.level) },
                    onTOC: { controller.open(manifest.toc[$0.id]) },
                    onBookmark: { controller.open($0.spineIndex, then: .fraction($0.scroll)) },
                    onHighlight: { controller.show($0) })
    }

    private func highlightSheet(_ highlight: Highlight) -> some View {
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

    // MARK: Ведущая подсветка

    private var paceKey: String { "\(paceSpeed)|\(paceBase)|\(paceColorKey)" }

    private func configurePace() {
        controller.paceConfigure(wpm: Double(paceBase) * paceSpeed, color: PaceColor(rawValue: paceColorKey) ?? .mint)
    }

    private func togglePace() {
        if controller.paceState == .running { controller.pacePause() } else { controller.paceStart() }
    }

    /// Пока идёт подсветка, экран не гаснет.
    private func paceStateChanged() {
        let running: Bool = controller.paceState == .running
        UIApplication.shared.isIdleTimerDisabled = running
    }

    private func close() {
        controller.paceStop()
        UIApplication.shared.isIdleTimerDisabled = false
        savePosition(force: true)
        controller.teardown()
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
                Text(positionText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ProgressBar(progress: honestProgress, height: 3).frame(width: 160)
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

    /// Где читатель: страница главы (в режиме страниц), раздел и честно прочитанная доля книги.
    private var positionText: String {
        let percent = Int((honestProgress * 100).rounded())
        let section = controller.chapterCount > 1 ? " · раздел \(controller.spineIndex + 1) из \(controller.chapterCount)" : ""
        if controller.paged {
            return "Стр. \(controller.page + 1) из \(controller.pageCount)\(section) · \(percent)%"
        }
        return "Раздел \(controller.spineIndex + 1) из \(controller.chapterCount) · прочитано \(percent)%"
    }

    private func start() {
        guard !controller.isConfigured else { return }
        controller.configure(root: book.contentURL, manifest: manifest, theme: theme, fontScale: fontScale, paged: paged)
        configurePace()
        // Место остановки подсветки: метка появится в своей главе, «Продолжить» запустит с неё.
        controller.rememberPlace = rememberPlace
        controller.paceMark = PaceMarkStore.load(book.uid, .text)
        let uid = book.uid
        controller.onPaceMark = { PaceMarkStore.save($0, uid, .text) }
        controller.highlightsProvider = { index in
            book.highlightList.filter { $0.pageIndex < 0 && $0.spineIndex == index }
        }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
        log = ReadingLog.load(book.directory)
        honestProgress = log.progress(manifest)
        controller.readProvider = { index in log.chapter(index).read }
        controller.onRead = { spine, indexes, read, total, seconds in
            record(spine: spine, indexes: indexes, read: read, total: total, seconds: seconds)
        }
        controller.webView.onMenuAction = perform
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoSelect") {
            Task {
                // В медленном симуляторе глава грузится дольше заданной паузы: выделять можно только в готовой.
                repeat { try? await Task.sleep(for: .seconds(1)) } while controller.isLoading
                controller.demoSelect()
                if UserDefaults.standard.bool(forKey: "demoFavorite") {
                    try? await Task.sleep(for: .seconds(1))
                    perform(.favorite)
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
        guard !controller.isLoading, controller.loadError == nil, ReaderPosition.shouldSave(target) else { return }
        let moved = book.spineIndex != controller.spineIndex
            || abs(book.spineScroll - controller.fraction) >= 0.03
            || (controller.fraction >= 0.999 && book.spineScroll < 0.999)
        guard force || moved else { return }
        book.spineIndex = controller.spineIndex
        book.spineScroll = controller.fraction
    }

    /// Отчёт читалки: какие абзацы главы засчитаны как прочитанные и сколько секунд шло активное чтение.
    private func record(spine: Int, indexes: [Int], read: Int, total: Int, seconds: Int) {
        ReadingTracker.add(seconds)
        var chapter = log.chapter(spine)
        guard total > 0, indexes.count != chapter.read.count || chapter.totalWords != total else { return }
        chapter.read = indexes
        chapter.readWords = read
        chapter.totalWords = total
        log.chapters[String(spine)] = chapter
        log.save(book.directory)
        honestProgress = log.progress(manifest)
        book.updateProgress(honestProgress)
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
        guard let pick = WordPick(selection: controller.selection?.text ?? "") else {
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
            let title = controller.chapterTitle.isEmpty ? "Раздел \(controller.spineIndex + 1)" : controller.chapterTitle
            let bookmark = Bookmark(title: "\(title) · \(Int((controller.fraction * 100).rounded()))%", book: book)
            bookmark.spineIndex = controller.spineIndex
            bookmark.scroll = controller.fraction
            context.insert(bookmark)
        }
        context.saveOrReport()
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
