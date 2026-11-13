import SwiftUI
import SwiftData

/// Раздел «Слова»: наборы карточек (как в Quizlet) и сохранённые слова из словаря БКРС.
struct WordsHubView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case sets, dictionary
        var id: String { rawValue }
        var title: String { self == .sets ? "Наборы" : "Словарь" }
    }

    @AppStorage("wordsSegment") private var segment: Segment = .sets

    var body: some View {
        Group {
            switch segment {
            case .sets: StudySetsHomeView()
            case .dictionary: DictionaryView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Раздел", selection: $segment) {
                ForEach(Segment.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.screen)
        }
        .background(Color.screen.ignoresSafeArea())
        .navigationTitle("Слова")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Главная наборов: сводка, папки, все наборы.
struct StudySetsHomeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \StudyFolder.order) private var folders: [StudyFolder]
    @Query(sort: \StudySet.updatedAt, order: .reverse) private var sets: [StudySet]
    @Query private var cards: [Flashcard]

    @State private var newSet = false
    @State private var newFolder = false
    @State private var importing = false
    @State private var fromDictionary = false
    @State private var openFolder: StudyFolder?
    @State private var openSet: StudySet?
    @State private var demoHandled = false

    var body: some View {
        Group {
            if sets.isEmpty && folders.isEmpty {
                ScrollView {
                    EmptyStateView(symbol: "rectangle.on.rectangle.angled",
                                   title: "Наборов пока нет",
                                   message: "Вставьте список слов текстом — каждая строка станет карточкой. Наборы можно раскладывать по папкам и темам.",
                                   actionTitle: "Добавить слова текстом") { importing = true }
                        .padding(.top, 40)
                }
            } else {
                list
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
        .sheet(isPresented: $importing) { BulkImportView() }
        .sheet(isPresented: $newSet) { SetEditorView(set: nil) { openSet = $0 } }
        .sheet(isPresented: $newFolder) { FolderEditorView(folder: nil) }
        .sheet(isPresented: $fromDictionary) { SetFromDictionaryView { openSet = $0 } }
        .navigationDestination(item: $openFolder) { FolderDetailView(folder: $0) }
        .navigationDestination(item: $openSet) { SetDetailView(set: $0) }
        .onAppear(perform: handleDemo)
    }

    private var list: some View {
        List {
            Section { StudySummaryCard(cards: cards) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

            if !folders.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(folders) { folder in
                                Button { openFolder = folder } label: { FolderTile(folder: folder) }
                                    .buttonStyle(.plain)
                            }
                            Button { newFolder = true } label: { NewFolderTile() }
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 20)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Папки")
                }
            }

            Section {
                ForEach(sets) { set in
                    Button { openSet = set } label: { StudySetRow(set: set) }
                        .buttonStyle(.plain)
                        .cardRow()
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) { context.delete(set) }
                        }
                }
            } header: {
                Text("Все наборы · \(sets.count)")
            }
        }
        .screenBackground()
    }

    private var addMenu: some View {
        Menu {
            Button("Добавить слова текстом", systemImage: "text.badge.plus") { importing = true }
            Button("Новый набор", systemImage: "rectangle.stack.badge.plus") { newSet = true }
            Button("Новая папка", systemImage: "folder.badge.plus") { newFolder = true }
            Button("Набор из словаря", systemImage: "character.book.closed") { fromDictionary = true }
        } label: {
            Image(systemName: "plus.circle.fill").font(.title3)
        }
        .accessibilityLabel("Добавить")
    }

    private func handleDemo() {
        guard !demoHandled, let screen = DemoMode.screen else { return }
        demoHandled = true
        switch screen {
        case "folder": openFolder = folders.first
        case "set", "flashcards", "flip", "add": openSet = sets.first { $0.title == DemoMode.mainSetTitle } ?? sets.first
        case "import": importing = true
        default: break
        }
    }
}

struct StudySummaryCard: View {
    let cards: [Flashcard]

    var body: some View {
        let known = cards.filter { $0.mastery == .known }.count
        let learning = cards.filter { $0.mastery == .learning }.count
        let share = cards.isEmpty ? 0 : Double(known) / Double(cards.count)
        HStack(spacing: 18) {
            ZStack {
                ProgressRing(progress: share, color: .green, lineWidth: 9)
                VStack(spacing: 0) {
                    Text("\(Int((share * 100).rounded()))%").font(.headline.monospacedDigit())
                    Text("знаю").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 8) {
                Text("\(cards.count) карточек").font(.title3.weight(.semibold))
                HStack(spacing: 14) {
                    stat(known, "Знаю", .green)
                    stat(learning, "Учу", .orange)
                    stat(cards.count - known - learning, "Новые", .gray)
                }
            }
            Spacer(minLength: 0)
        }
        .card()
        .padding(.horizontal, 20)
    }

    private func stat(_ value: Int, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct FolderTile: View {
    let folder: StudyFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(symbol: folder.symbol, color: Palette.color(folder.colorKey), size: 38)
            Text(folder.displayName).font(.subheadline.weight(.semibold)).lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text("\(folder.setList.count) наб. · \(folder.cardCount) сл.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 150, height: 132, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct NewFolderTile: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.badge.plus").font(.title2)
            Text("Папка").font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.tint)
        .frame(width: 100, height: 132)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }
}

struct StudySetRow: View {
    let set: StudySet

    var body: some View {
        let count = set.cardList.count
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 3).fill(Palette.color(set.colorKey).gradient).frame(width: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(set.displayTitle).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(count) карт.")
                    Text("·")
                    Text("\(StudyLanguage.short(set.termLanguage)) → \(StudyLanguage.short(set.definitionLanguage))")
                    if let folder = set.folderList.first {
                        Text("·")
                        Label(folder.displayName, systemImage: "folder").labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                MasteryBar(set: set)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// Полоса: доля выученных, изучаемых и новых карточек.
struct MasteryBar: View {
    let set: StudySet

    var body: some View {
        let list = set.cardList
        let total = max(list.count, 1)
        let known = list.filter { $0.mastery == .known }.count
        let learning = list.filter { $0.mastery == .learning }.count
        GeometryReader { geo in
            HStack(spacing: 2) {
                if known > 0 { Capsule().fill(Color.green).frame(width: geo.size.width * CGFloat(known) / CGFloat(total)) }
                if learning > 0 { Capsule().fill(Color.orange).frame(width: geo.size.width * CGFloat(learning) / CGFloat(total)) }
                Capsule().fill(Color.secondary.opacity(0.18))
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Знаю \(known) из \(list.count)")
    }
}
