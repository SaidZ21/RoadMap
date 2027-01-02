import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

// MARK: Каталог

/// Раздел подборки «Топ книг мира».
enum TopBookCategory: String, Decodable, CaseIterable, Identifiable, Hashable {
    case ru19, ru20, world, world20, modern, sf, nonfic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ru19: "Русская классика"
        case .ru20: "Русская литература XX века"
        case .world: "Зарубежная классика"
        case .world20: "Зарубежная литература XX века"
        case .modern: "Современная проза"
        case .sf: "Фантастика и фэнтези"
        case .nonfic: "Нон-фикшн"
        }
    }

    var short: String {
        switch self {
        case .ru19: "Русская классика"
        case .ru20: "Русская XX век"
        case .world: "Зарубежная классика"
        case .world20: "Зарубежная XX век"
        case .modern: "Современная"
        case .sf: "Фантастика"
        case .nonfic: "Нон-фикшн"
        }
    }

    /// Цвет корешка-обложки: разделы различаются на глаз, в тонах «бумажного» стиля приложения.
    var color: Color {
        switch self {
        case .ru19: Color(red: 0.55, green: 0.24, blue: 0.18)
        case .ru20: Color(red: 0.71, green: 0.35, blue: 0.235)
        case .world: Color(red: 0.24, green: 0.33, blue: 0.45)
        case .world20: Color(red: 0.33, green: 0.40, blue: 0.52)
        case .modern: Color(red: 0.42, green: 0.52, blue: 0.40)
        case .sf: Color(red: 0.30, green: 0.27, blue: 0.42)
        case .nonfic: Color(red: 0.45, green: 0.38, blue: 0.27)
        }
    }
}

/// Книга подборки. Данные — `Resources/TopBooks.json`.
/// `wikisourcePage` — страница русской Викитеки, если книга (и её перевод) в общественном достоянии и текст там есть;
/// такие книги скачиваются бесплатно. Остальные защищены авторским правом: для них — ссылки на магазины.
struct TopBook: Decodable, Identifiable, Hashable {
    let category: TopBookCategory
    let title: String
    let author: String
    let year: Int
    let about: String
    let wikisourcePage: String?

    /// В файле имена полей короткие: в нём сотни одинаковых записей.
    private enum CodingKeys: String, CodingKey {
        case category = "c", title = "t", author = "a", year = "y", about = "d", wikisourcePage = "ws"
    }

    var id: String { title + "|" + author }
    var isFree: Bool { wikisourcePage != nil }

    var yearText: String { year < 0 ? "\(-year) до н. э." : "\(year)" }

    /// Автор для поиска в магазине: первый из соавторов, без «и» в паре братьев.
    private var searchAuthor: String {
        let first = author.split(separator: ",").first.map(String.init) ?? author
        return first.split(separator: " ").last.map(String.init) ?? first
    }

    var searchQuery: String { title + " " + searchAuthor }

    struct Store: Hashable {
        let title: String
        let url: URL
    }

    /// Поиск книги в магазинах электронных книг.
    var stores: [Store] {
        let query = searchQuery.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let links = [("ЛитРес", "https://www.litres.ru/search/?q="),
                     ("Яндекс Книги", "https://books.yandex.ru/search/all?text=")]
        return links.compactMap { title, base in URL(string: base + query).map { Store(title: title, url: $0) } }
    }

    static let all: [TopBook] = {
        guard let url = Bundle.main.url(forResource: "TopBooks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let books = try? JSONDecoder().decode([TopBook].self, from: data) else { return [] }
        return books
    }()
}

// MARK: Экран

struct TopBooksView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var category: TopBookCategory?
    @State private var onlyFree = false
    @State private var search = ""
    @State private var loading: String?
    @State private var done: Set<String> = []
    @State private var errorText: String?
    @State private var importing: TopBook?
    @State private var showImporter = false

    private var catalog: [TopBook] { TopBook.all }
    private var freeCount: Int { catalog.filter(\.isFree).count }

    private var filtered: [TopBook] {
        catalog.filter { book in
            if let category, book.category != category { return false }
            if onlyFree, !book.isFree { return false }
            if search.isEmpty { return true }
            return book.title.localizedCaseInsensitiveContains(search) || book.author.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section { filters }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if category == nil, !onlyFree, search.isEmpty { intro }
            ForEach(TopBookCategory.allCases) { section in
                let items = filtered.filter { $0.category == section }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { book in row(book) }
                    } header: {
                        Text(section.title + " · \(items.count)")
                    }
                }
            }
            if filtered.isEmpty {
                Text("Ничего не найдено").foregroundStyle(.secondary)
            }
        }
        .screenBackground()
        .searchable(text: $search, prompt: "Название или автор")
        .navigationTitle("Топ книг мира")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: UTType.bookTypes) { result in
            guard let book = importing else { return }
            importing = nil
            if case .success(let url) = result { importFile(url, as: book) }
            else if case .failure(let error) = result { errorText = error.localizedDescription }
        }
        .alert("Не получилось", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { onlyFree.toggle() } label: {
                    Chip(title: "Бесплатно · \(freeCount)", symbol: "arrow.down.circle", isSelected: onlyFree, color: Brand.sage)
                }
                Button { category = nil } label: { Chip(title: "Все", isSelected: category == nil) }
                ForEach(TopBookCategory.allCases) { value in
                    Button { category = category == value ? nil : value } label: {
                        Chip(title: value.short, isSelected: category == value)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private var intro: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(catalog.count) книг, которые стоит прочитать").font(.headline).fontDesign(.serif)
                Text("Русская и зарубежная литература, фантастика и нон-фикшн. **\(freeCount)** книг в общественном достоянии — они скачиваются бесплатно с Викитеки. Остальные защищены авторским правом: их можно купить в магазине, а файл EPUB, FB2 или PDF добавить сюда кнопкой «У меня есть файл».")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func isInLibrary(_ book: TopBook) -> Bool {
        done.contains(book.id) || books.contains { $0.title.localizedCaseInsensitiveCompare(book.title) == .orderedSame }
    }

    private func row(_ book: TopBook) -> some View {
        HStack(alignment: .top, spacing: 12) {
            spine(book)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.headline).fontDesign(.serif)
                Text("\(book.author) · \(book.yearText)").font(.caption).foregroundStyle(.secondary)
                Text(book.about).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    .padding(.top, 1)
                action(book).padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    /// Маленькая типографская обложка: цвет раздела и первая буква названия.
    private func spine(_ book: TopBook) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(book.category.color)
            .frame(width: 46, height: 66)
            .overlay {
                Text(String(book.title.first(where: { $0.isLetter || $0.isNumber }) ?? "•"))
                    .font(.title2.weight(.semibold)).fontDesign(.serif)
                    .foregroundStyle(Brand.cream)
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: 4)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6))
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func action(_ book: TopBook) -> some View {
        if loading == book.id {
            HStack(spacing: 8) { ProgressView(); Text("Скачиваю…").font(.caption).foregroundStyle(.secondary) }
        } else if isInLibrary(book) {
            Label("В библиотеке", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Brand.sage)
        } else if book.isFree {
            Button { download(book) } label: {
                Label("Скачать бесплатно", systemImage: "arrow.down.circle.fill").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            .tint(Brand.sage)
            .disabled(loading != nil)
        } else {
            Menu {
                Section("Купить электронную книгу") {
                    ForEach(book.stores, id: \.self) { store in
                        Link(destination: store.url) { Label(store.title, systemImage: "cart") }
                    }
                }
                Button { importing = book; showImporter = true } label: {
                    Label("У меня есть файл", systemImage: "square.and.arrow.down")
                }
                Button { UIPasteboard.general.string = book.searchQuery } label: {
                    Label("Скопировать название", systemImage: "doc.on.doc")
                }
            } label: {
                Label("Где взять", systemImage: "cart").font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            .tint(Brand.accent)
        }
    }

    private func download(_ book: TopBook) {
        guard let page = book.wikisourcePage else { return }
        loading = book.id
        Task {
            do {
                var hit = FreeBookHit(source: .wikisourceRu, key: page, title: book.title, detail: "")
                hit.author = book.author
                try await FreeLibrary.download(hit, into: context)
                done.insert(book.id)
                Haptics.success()
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = nil
        }
    }

    /// Импорт купленного файла: книга встаёт на полку под названием и автором из подборки.
    private func importFile(_ url: URL, as book: TopBook) {
        loading = book.id
        Task {
            do {
                try await Bookshelf.add(file: url, title: book.title, author: book.author, to: context)
                done.insert(book.id)
                Haptics.success()
            } catch {
                errorText = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
            loading = nil
        }
    }
}

/// Карточка-вход в подборку на главном экране библиотеки.
struct TopBooksBanner: View {
    var body: some View {
        NavigationLink {
            TopBooksView()
        } label: {
            HStack(spacing: 14) {
                IconBadge(symbol: "star.square.on.square", color: Brand.accent, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Топ книг мира").font(.headline).fontDesign(.serif)
                    Text("\(TopBook.all.count) книг · \(TopBook.all.filter(\.isFree).count) скачать бесплатно")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .card(padding: 14, radius: 20)
        }
        .buttonStyle(.plain)
    }
}
