import SwiftUI
import SwiftData

/// Доступ к хранилищу слов из мест, где основное окружение — база книг (например, из читалки).
@MainActor
enum AppStores {
    static var words: ModelContainer?
    /// Хранилище игры Evolution и билетов за чтение.
    static var evolution: ModelContainer?
}

struct WordsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WordCard.createdAt, order: .reverse) private var cards: [WordCard]
    @State private var search = ""
    @State private var deck: String?
    @State private var editing: WordCard?
    @State private var training: TrainingMode?

    private var decks: [String] { Array(Set(cards.map(\.deck).filter { !$0.isEmpty })).sorted() }
    private var due: [WordCard] { cards.filter { $0.isDue && !$0.isLearned && !$0.isBlank } }
    private var filtered: [WordCard] {
        cards.filter { card in
            if let deck, card.deck != deck { return false }
            if search.isEmpty { return true }
            return card.hanzi.contains(search) || card.translation.localizedCaseInsensitiveContains(search)
                || Chinese.plain(card.pinyin).contains(Chinese.plain(search))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if cards.isEmpty {
                    EmptyStateView(symbol: "character.book.closed", title: "Словарь пуст",
                                   message: "Добавляйте китайские слова с пиньинем и переводом. Приложение будет возвращать их на повторение, пока вы их не запомните.",
                                   actionTitle: "Добавить слово", action: add)
                } else {
                    list
                }
            }
            .background { AppBackground() }
            .navigationTitle("Слова")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        TextsView()
                    } label: {
                        Label("Тексты", systemImage: "doc.text")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: add) { Image(systemName: "plus") }.accessibilityLabel("Добавить слово")
                }
            }
            .sheet(item: $editing) { card in
                NavigationStack { CardEditorView(card: card, decks: decks) }
            }
            .fullScreenCover(item: $training) { mode in
                TrainingView(mode: mode, cards: sessionCards())
            }
        }
    }

    private var list: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 0) {
                        stat("\(due.count)", "к повторению")
                        stat("\(cards.filter(\.isLearned).count)", "выучено")
                        stat("\(cards.count)", "всего")
                    }
                    HStack(spacing: 10) {
                        ForEach(TrainingMode.allCases) { mode in
                            Button { training = mode } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: mode.symbol).font(.title3)
                                    Text(mode.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .foregroundStyle(.white)
                                .background(Brand.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Тренировка: \(mode.title)")
                        }
                    }
                    Text(due.isEmpty ? "На сегодня всё повторено. Можно потренироваться на любых словах." : "Тренировка начнётся со слов, которые пора повторить.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            .cardRow()

            if !decks.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button { deck = nil } label: { Chip(title: "Все", isSelected: deck == nil) }
                            ForEach(decks, id: \.self) { name in
                                Button { deck = deck == name ? nil : name } label: { Chip(title: name, isSelected: deck == name) }
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            ForEach(filtered) { card in
                Button { editing = card } label: { WordRow(card: card) }
                    .cardRow()
                    .swipeActions {
                        Button("Удалить", role: .destructive) { context.delete(card) }
                    }
            }
        }
        .screenBackground()
        .searchable(text: $search, prompt: "Иероглифы, пиньинь или перевод")
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func add() {
        let card = WordCard(deck: deck ?? "")
        context.insert(card)
        editing = card
    }

    /// До 20 карточек: сначала те, что пора повторить, затем остальные невыученные.
    private func sessionCards() -> [WordCard] {
        let pool = cards.filter { !$0.isBlank && (deck == nil || $0.deck == deck) }
        let dueNow = pool.filter { $0.isDue && !$0.isLearned }.shuffled()
        let rest = pool.filter { !($0.isDue && !$0.isLearned) }.shuffled()
        return Array((dueNow + rest).prefix(20))
    }
}

struct WordRow: View {
    let card: WordCard

    var body: some View {
        HStack(spacing: 14) {
            Text(card.hanzi.isEmpty ? "—" : card.hanzi)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(minWidth: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.pinyin).font(.subheadline).foregroundStyle(Brand.accent)
                Text(card.translation).font(.subheadline).foregroundStyle(Color.primary).lineLimit(2)
            }
            Spacer(minLength: 0)
            // Ступени запоминания.
            HStack(spacing: 3) {
                ForEach(1..<WordCard.intervals.count, id: \.self) { step in
                    Capsule().fill(step <= card.box ? Brand.sage : Color.cardStroke).frame(width: 4, height: 14)
                }
            }
            .accessibilityLabel("Ступень \(card.box) из \(WordCard.intervals.count - 1)")
        }
        .padding(.vertical, 4)
    }
}

struct CardEditorView: View {
    @Bindable var card: WordCard
    var decks: [String] = []
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Слово") {
                HStack {
                    TextField("汉字", text: $card.hanzi).font(.system(size: 30, weight: .medium))
                    Button { Speaker.shared.speak(card.hanzi) } label: { Image(systemName: "speaker.wave.2") }
                        .buttonStyle(.borderless)
                        .disabled(card.hanzi.isEmpty)
                        .accessibilityLabel("Произнести")
                }
                TextField("Пиньинь: nǐ hǎo или ni3 hao3", text: $card.pinyin)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Button("Цифры → тоны") { card.pinyin = Chinese.toneMarks(card.pinyin) }
                        .disabled(!card.pinyin.contains(where: \.isNumber))
                    Spacer()
                    Button("Подставить по иероглифам") { card.pinyin = Chinese.pinyin(for: card.hanzi) }
                        .disabled(!Chinese.containsHanzi(card.hanzi))
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                TextField("Перевод", text: $card.translation, axis: .vertical)
            }
            Section("Пример и заметка") {
                TextField("Пример предложения", text: $card.example, axis: .vertical).lineLimit(1...4)
                TextField("Заметка", text: $card.note, axis: .vertical).lineLimit(1...4)
            }
            Section("Колода") {
                TextField("Название колоды", text: $card.deck)
                if !decks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(decks, id: \.self) { name in
                                Button { card.deck = name } label: { Chip(title: name, isSelected: card.deck == name) }
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section {
                LabeledContent("Ступень запоминания", value: "\(card.box) из \(WordCard.intervals.count - 1)")
                LabeledContent("Повторений", value: "\(card.reviews)")
                Button("Начать учить заново") {
                    card.box = 0
                    card.dueAt = Date()
                }
                Button("Удалить слово", role: .destructive) {
                    context.delete(card)
                    dismiss()
                }
            }
        }
        .screenBackground()
        .navigationTitle("Слово")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() }.fontWeight(.semibold) }
        }
        .onDisappear {
            if !card.isDeleted, card.isBlank { context.delete(card) }
            try? context.save()
        }
    }
}

/// Быстрое добавление слова из читалки или текста.
struct QuickWordSheet: View {
    let hanzi: String
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [WordCard]
    @State private var pinyin = ""
    @State private var translation = ""

    private var existing: WordCard? { cards.first { $0.hanzi == hanzi } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(hanzi).font(.system(size: 34, weight: .medium))
                        Spacer()
                        Button { Speaker.shared.speak(hanzi) } label: { Image(systemName: "speaker.wave.2") }
                            .accessibilityLabel("Произнести")
                    }
                    TextField("Пиньинь", text: $pinyin).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Перевод", text: $translation, axis: .vertical)
                } footer: {
                    if existing != nil { Text("Это слово уже есть в словаре — перевод обновится.") }
                }
            }
            .navigationTitle("В слова")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        let card = existing ?? WordCard(hanzi: hanzi)
                        card.pinyin = pinyin
                        card.translation = translation
                        if existing == nil { context.insert(card) }
                        try? context.save()
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                pinyin = existing?.pinyin ?? Chinese.pinyin(for: hanzi)
                translation = existing?.translation ?? ""
            }
        }
        .presentationDetents([.medium])
    }
}
