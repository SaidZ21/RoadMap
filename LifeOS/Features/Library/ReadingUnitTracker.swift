import SwiftUI
import SwiftData

/// Следит за текущей единицей чтения в открытой книге: прогресс, время и завершение с выдачей билета.
@MainActor
@Observable
final class ReadingUnitTracker {
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var bookUID = UUID()
    @ObservationIgnored private var bookTitle = ""
    @ObservationIgnored private var sizes: [Int] = []

    private(set) var units: [ReadingUnit] = []
    private(set) var current: ReadingUnit?
    private(set) var record: ReadingUnitRecord?
    /// Секунды, ещё не записанные в базу.
    private(set) var pendingSeconds = 0
    /// Ключ единицы, завершённой в этом сеансе чтения, — для подтверждения о билете.
    private(set) var justCompletedKey: String?

    var state: ReadingUnitState? {
        guard let current, let record else { return nil }
        return ReadingUnits.state(progress: record.furthestProgress,
                                  seconds: record.secondsSpent + pendingSeconds,
                                  required: ReadingUnits.requiredSeconds(current),
                                  completed: record.isCompleted)
    }

    func configure(book: Book, units: [ReadingUnit], sizes: [Int] = []) {
        // Нет хранилища игры — нет и единиц чтения: читалка работает как раньше.
        guard let store = AppStores.evolution else { return }
        self.context = store.mainContext
        self.bookUID = book.uid
        self.bookTitle = book.title
        self.sizes = sizes
        self.units = units
    }

    /// Заменяет набор единиц (после изменения пользовательских разделов PDF).
    func replaceUnits(_ units: [ReadingUnit], page: Int) {
        if record?.isDeleted == false { flush() } else { pendingSeconds = 0 }
        self.units = units
        current = nil
        record = nil
        movePDF(page: page)
    }

    /// Текстовая читалка: прогресс единицы — честно прочитанная доля её файлов.
    func moveEPUB(spineIndex: Int, fraction: (Int) -> Double) {
        guard enter(units.first { $0.contains(spineIndex) }), let current, let record, !record.isCompleted else { return }
        let progress = ReadingUnits.epubProgress(current, sizes: sizes, fraction: fraction)
        if progress > record.furthestProgress + 0.004 {
            record.furthestProgress = progress
            if progress >= ReadingUnits.completionThreshold { try? context?.save() }
        }
    }

    func movePDF(page: Int) {
        guard enter(units.first { $0.contains(page) }), let current, let record, !record.isCompleted else { return }
        let read = Int((record.furthestProgress * Double(current.weight)).rounded())
        let advanced = ReadingUnits.pdfAdvance(readPages: read, unit: current, page: page)
        if advanced > read { record.furthestProgress = Double(advanced) / Double(current.weight) }
    }

    /// Вызывается раз в секунду, пока книга открыта и приложение активно.
    func tick() {
        guard current != nil, let record, !record.isCompleted else { return }
        pendingSeconds += 1
        if pendingSeconds >= 10 { flush() }
    }

    func flush() {
        guard pendingSeconds > 0 else { return }
        record?.secondsSpent += pendingSeconds
        pendingSeconds = 0
        try? context?.save()
    }

    /// Книга закрывается: записать накопленное.
    func close() {
        flush()
        try? context?.save()
    }

    /// Явное подтверждение пользователя: единица завершена, выдан один билет.
    func complete() {
        guard state == .ready, let record, let context else { return }
        flush()
        if GameTicketService.complete(record, context) {
            justCompletedKey = record.unitKey
            Haptics.success()
        }
    }

    /// Переключает текущую единицу. Возвращает false, если позиция вне единиц чтения.
    private func enter(_ unit: ReadingUnit?) -> Bool {
        if unit?.key != current?.key {
            flush()
            current = unit
            record = nil
            if let unit, let context {
                record = GameTicketService.record(bookUID: bookUID, bookTitle: bookTitle, unit: unit, context)
            }
        }
        return current != nil
    }
}

/// Полоса над панелью ридера: предложение завершить главу и подтверждение о билете.
struct ReadingUnitBar: View {
    let tracker: ReadingUnitTracker

    var body: some View {
        Group {
            if let unit = tracker.current, let state = tracker.state {
                switch state {
                case .reading(let progress):
                    // Подсказка появляется, когда единица начата: так видно, за что будет билет.
                    if progress > 0 {
                        Text("До билета: «\(unit.title)» — \(Int((progress * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.vertical, 4)
                            .padding(.horizontal, 16)
                    }
                case .needTime(let secondsLeft):
                    Label("До билета осталось \(secondsLeft) с чтения", systemImage: "hourglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                case .ready:
                    Button {
                        withAnimation(.spring(duration: 0.35)) { tracker.complete() }
                    } label: {
                        Label("\(unit.source.completeTitle) · +1 билет", systemImage: "ticket.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(.green)
                    .padding(.vertical, 8)
                case .completed:
                    if tracker.justCompletedKey == unit.key {
                        VStack(spacing: 2) {
                            Label("Билет получен", systemImage: "ticket.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                            Text("«\(unit.title)» завершено. Экспедиция ждёт в разделе «Ещё → Evolution».")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

/// Пользовательские разделы PDF без оглавления: название и диапазон страниц.
struct PDFUnitsSheet: View {
    let book: Book
    let pageCount: Int
    let currentPage: Int
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var records: [ReadingUnitRecord] = []
    @State private var title = ""
    @State private var startPage = 1
    @State private var endPage = 1
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if records.isEmpty {
                        Text("Разделов пока нет").foregroundStyle(.secondary)
                    }
                    ForEach(records) { record in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.title)
                                Text("Стр. \(record.startIndex + 1)–\(record.endIndex + 1)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if record.isCompleted {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    .accessibilityLabel("Завершён")
                            } else {
                                Text("\(Int((record.furthestProgress * 100).rounded()))%")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if !record.isCompleted {
                                Button("Удалить", role: .destructive) {
                                    context?.delete(record)
                                    reload()
                                    onChange()
                                }
                            }
                        }
                    }
                } header: {
                    Text("Разделы чтения")
                } footer: {
                    Text("В этом PDF нет оглавления, поэтому главы определить нельзя. Задайте разделы сами: за каждый дочитанный раздел выдаётся один билет на экспедицию.")
                }

                Section("Новый раздел") {
                    TextField("Название", text: $title)
                    Stepper("С страницы \(startPage)", value: $startPage, in: 1...max(pageCount, 1))
                    Stepper("По страницу \(endPage)", value: $endPage, in: 1...max(pageCount, 1))
                    if let errorText {
                        Text(errorText).font(.caption).foregroundStyle(.red)
                    }
                    Button("Добавить раздел", action: add)
                }
            }
            .navigationTitle("Разделы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .onAppear {
                reload()
                startPage = min(currentPage + 1, max(pageCount, 1))
                endPage = min(startPage + 19, max(pageCount, 1))
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var context: ModelContext? { AppStores.evolution?.mainContext }

    private func reload() {
        guard let context else { return }
        records = GameTicketService.records(bookUID: book.uid, context).filter { $0.source == .pdfCustom && !$0.isDeleted }
    }

    private func add() {
        let start = startPage - 1
        let end = endPage - 1
        if let error = ReadingUnits.customRangeError(start: start, end: end, pageCount: pageCount, existing: records.map(\.unit)) {
            errorText = error
            return
        }
        errorText = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = ReadingUnitRecord(bookUID: book.uid, unitKey: "custom:" + UUID().uuidString,
                                       title: name.isEmpty ? "Стр. \(startPage)–\(endPage)" : name,
                                       source: .pdfCustom, start: start, end: end)
        record.bookTitle = book.title
        context?.insert(record)
        try? context?.save()
        title = ""
        reload()
        startPage = min(endPage + 1, max(pageCount, 1))
        endPage = min(startPage + 19, max(pageCount, 1))
        onChange()
    }
}
