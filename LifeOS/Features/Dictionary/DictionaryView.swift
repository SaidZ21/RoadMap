import SwiftUI
import SwiftData

/// Мой китайский словарь: слова, добавленные из поиска по БКРС.
struct DictionaryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \VocabularyWord.createdAt, order: .reverse) private var words: [VocabularyWord]
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var onlyFavorites = false

    private var filtered: [VocabularyWord] {
        var result = words
        if onlyFavorites { result = result.filter(\.isFavorite) }
        let needle = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return result }
        return result.filter {
            $0.headword.lowercased().contains(needle)
                || $0.pinyin.lowercased().contains(needle)
                || $0.meaningText.lowercased().contains(needle)
                || $0.comment.lowercased().contains(needle)
        }
    }

    var body: some View {
        Group {
            if words.isEmpty {
                EmptyStateView(symbol: "character.book.closed",
                               title: "Словарь пуст",
                               message: "Найдите слово в онлайн-словаре 大БКРС и добавьте его сюда.",
                               actionTitle: "Найти слово") { showSearch = true }
            } else {
                List {
                    ForEach(filtered) { word in
                        NavigationLink {
                            WordDetailView(word: word)
                        } label: {
                            WordRow(word: word)
                        }
                        .cardRow()
                        .swipeActions(edge: .leading) {
                            Button {
                                word.isFavorite.toggle()
                            } label: {
                                Image(systemName: word.isFavorite ? "star.slash" : "star.fill")
                            }
                            .tint(.yellow)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                context.delete(word)
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .screenBackground()
                .searchable(text: $searchText, prompt: "Поиск среди сохранённых")
                .overlay {
                    if filtered.isEmpty {
                        EmptyStateView(symbol: "magnifyingglass", title: "Ничего не найдено",
                                       message: onlyFavorites ? "Среди избранных слов совпадений нет." : "Попробуйте изменить запрос.")
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    onlyFavorites.toggle()
                } label: {
                    Image(systemName: onlyFavorites ? "star.fill" : "star")
                }
                .accessibilityLabel("Только избранные")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSearch = true
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .accessibilityLabel("Найти слово в БКРС")
            }
        }
        .sheet(isPresented: $showSearch) { BKRSSearchView() }
    }
}

private struct WordRow: View {
    let word: VocabularyWord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(word.headword).font(.title3.weight(.medium))
                Text(word.pinyin).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if word.isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                }
            }
            Text(word.shortMeaning)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}

/// Карточка сохранённого слова: статья целиком, заметка, избранное, ссылка на сайт.
struct WordDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var word: VocabularyWord
    @State private var confirmDelete = false
    @State private var addingToSet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(word.headword)
                        .font(.system(size: 44, weight: .medium))
                        .textSelection(.enabled)
                    if !word.pinyin.isEmpty {
                        Text(word.pinyin).font(.title3).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Divider()
                    if word.meaningHTML.isEmpty {
                        Text(word.meaningText).textSelection(.enabled)
                    } else {
                        HTMLText(html: word.meaningHTML, fallback: word.meaningText)
                            .textSelection(.enabled)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Моя заметка").font(.headline)
                    TextField("Мнемоника, контекст, пример…", text: $word.comment, axis: .vertical)
                        .lineLimit(2...8)
                }
                .card()

                Button {
                    addingToSet = true
                } label: {
                    Label("Добавить в набор карточек", systemImage: "rectangle.on.rectangle.angled")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)

                VStack(alignment: .leading, spacing: 0) {
                    if let url = word.bkrsURL {
                        Link(destination: url) {
                            Label("Открыть на bkrs.info", systemImage: "safari")
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                    LabeledContent("Добавлено", value: word.createdAt.formatted(date: .abbreviated, time: .omitted))
                        .padding(.vertical, 8)
                }
                .card()

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Удалить из словаря", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .padding()
        }
        .background(Color.screen.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    word.isFavorite.toggle()
                    Haptics.tap()
                } label: {
                    Image(systemName: word.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(.yellow)
                }
                .accessibilityLabel(word.isFavorite ? "Убрать из избранного" : "В избранное")
            }
        }
        .sheet(isPresented: $addingToSet) { AddWordToSetView(word: word) }
        .confirmationDialog("Удалить слово «\(word.headword)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                context.delete(word)
                dismiss()
            }
        }
    }
}
