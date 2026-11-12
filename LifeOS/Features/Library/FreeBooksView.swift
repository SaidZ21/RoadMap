import SwiftUI
import SwiftData

/// Результат поиска на русской Викитеке.
struct WikisourceHit: Identifiable, Hashable {
    /// Точное название страницы, например «Государь (Макиавелли; Курочкин)».
    let page: String
    var id: String { page }

    /// Название без уточнения в скобках.
    var title: String {
        guard let open = page.lastIndex(of: "("), page.hasSuffix(")") else { return page }
        return page[..<open].trimmingCharacters(in: .whitespaces)
    }

    /// Уточнение из скобок: обычно автор и переводчик.
    var detail: String {
        guard let open = page.lastIndex(of: "("), page.hasSuffix(")") else { return "" }
        return page[page.index(after: open)...].dropLast().replacingOccurrences(of: ";", with: " · перевод:")
    }
}

enum WikisourceError: LocalizedError {
    case badResponse(Int), busy, notBook
    var errorDescription: String? {
        switch self {
        case .badResponse(let code): "Викитека не отдала книгу (код \(code)). Возможно, у этой страницы нет полного текста."
        case .busy: "Викитека временно ограничила запросы. Подождите минуту и повторите."
        case .notBook: "Не удалось собрать книгу из этой страницы."
        }
    }
}

/// Поиск и загрузка книг с русской Викитеки — библиотеки текстов в общественном достоянии.
@MainActor
enum Wikisource {
    private static let agent = "LifeOS-reader/1.0 (personal reading app)"

    static func search(_ query: String) async throws -> [WikisourceHit] {
        var components = URLComponents(string: "https://ru.wikisource.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: query), URLQueryItem(name: "srnamespace", value: "0"),
            URLQueryItem(name: "srlimit", value: "50"), URLQueryItem(name: "srprop", value: ""),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 429 { throw WikisourceError.busy }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (root["query"] as? [String: Any])?["search"] as? [[String: Any]] else {
            throw code == 200 ? WikisourceError.busy : WikisourceError.badResponse(code)
        }
        // Подстраницы — это отдельные главы и статьи энциклопедий; книга целиком выгружается с корневой страницы.
        return list.compactMap { $0["title"] as? String }
            .filter { !$0.contains("/") && !$0.hasPrefix("Список редакций") }
            .map(WikisourceHit.init(page:))
    }

    /// Скачивает страницу как EPUB, импортирует и ставит на полку.
    static func download(_ hit: WikisourceHit, into context: ModelContext) async throws {
        var components = URLComponents(string: "https://ws-export.wmcloud.org/")
        components?.queryItems = [URLQueryItem(name: "lang", value: "ru"), URLQueryItem(name: "format", value: "epub"),
                                  URLQueryItem(name: "page", value: hit.page)]
        guard let url = components?.url else { throw WikisourceError.notBook }
        var request = URLRequest(url: url, timeoutInterval: 240)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await URLSession.shared.download(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw code == 429 ? WikisourceError.busy : WikisourceError.badResponse(code) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        try FileManager.default.moveItem(at: temp, to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let imported = try await BookImporter.importBook(from: file)
        let directory = FileStore.bookDirectory(imported.uid)
        // Выгрузка Викитеки несёт около 4 МБ шрифтов; читалка использует системный шрифт, поэтому они удаляются.
        if let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) {
            for case let item as URL in files where ["ttf", "otf"].contains(item.pathExtension.lowercased()) {
                try? FileManager.default.removeItem(at: item)
            }
        }
        var author = imported.author
        if author.hasPrefix("автор ") { author.removeFirst(6) }
        if let open = author.firstIndex(of: "(") { author = author[..<open].trimmingCharacters(in: .whitespaces) }
        let book = Book(uid: imported.uid, title: hit.title, author: author, format: imported.format)
        book.fileName = imported.fileName
        book.coverName = imported.coverName
        book.pageCount = imported.pageCount
        context.insert(book)
        try? context.save()
    }
}

struct FreeBooksView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var query = UserDefaults.standard.string(forKey: "demoSearch") ?? ""
    @State private var hits: [WikisourceHit] = []
    @State private var searched = false
    @State private var isSearching = false
    @State private var loading: String?
    @State private var done: Set<String> = []
    @State private var errorText: String?

    var body: some View {
        List {
            if isSearching {
                HStack(spacing: 10) { ProgressView(); Text("Ищу на Викитеке…").foregroundStyle(.secondary) }
            } else if searched && hits.isEmpty {
                Text("Ничего не найдено. Попробуйте фамилию автора или точное название.").foregroundStyle(.secondary)
            } else if !searched {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Бесплатные книги на русском").font(.headline).fontDesign(.serif)
                    Text("Введите автора или название. Поиск идёт по русской Викитеке — там собраны тексты, перешедшие в общественное достояние: классика и старые переводы. Современных книг там нет.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            ForEach(hits) { hit in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hit.title).font(.headline).fontDesign(.serif)
                        if !hit.detail.isEmpty {
                            Text(hit.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if loading == hit.id {
                        ProgressView()
                    } else if done.contains(hit.id) || books.contains(where: { $0.title == hit.title }) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.sage).accessibilityLabel("В библиотеке")
                    } else {
                        Button("Скачать") { download(hit) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            .disabled(loading != nil)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .screenBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Автор или название")
        .onSubmit(of: .search) { search() }
        .navigationTitle("Найти книгу")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !query.isEmpty, !searched { search() } }
        .alert("Не получилось", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return }
        isSearching = true
        Task {
            do {
                hits = try await Wikisource.search(text)
            } catch {
                hits = []
                errorText = error.localizedDescription
            }
            searched = true
            isSearching = false
        }
    }

    private func download(_ hit: WikisourceHit) {
        loading = hit.id
        Task {
            do {
                try await Wikisource.download(hit, into: context)
                done.insert(hit.id)
                Haptics.success()
            } catch {
                errorText = error.localizedDescription
            }
            loading = nil
        }
    }
}
