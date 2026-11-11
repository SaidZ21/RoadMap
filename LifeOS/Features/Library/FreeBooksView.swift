import SwiftUI
import SwiftData

/// Книги в общественном достоянии с русской Викитеки. Приложение скачивает EPUB через
/// официальный сервис выгрузки Викитеки и добавляет его в библиотеку обычным импортом.
struct FreeBook: Identifiable, Hashable {
    let id: String
    let title: String
    let author: String
    let translator: String
    /// Точное название страницы на ru.wikisource.org.
    let page: String

    var url: URL? {
        var components = URLComponents(string: "https://ws-export.wmcloud.org/")
        components?.queryItems = [URLQueryItem(name: "lang", value: "ru"), URLQueryItem(name: "format", value: "epub"),
                                  URLQueryItem(name: "page", value: page)]
        return components?.url
    }

    static let catalog: [FreeBook] = [
        FreeBook(id: "prince", title: "Государь", author: "Никколо Макиавелли",
                 translator: "перевод Н. С. Курочкина, 1869", page: "Государь (Макиавелли; Курочкин)/1869 (ВТ:Ё)"),
        FreeBook(id: "mandragora", title: "Мандрагора", author: "Никколо Макиавелли",
                 translator: "перевод А. Н. Островского, 1884", page: "Мандрагора (Макиавелли; Островский)"),
        FreeBook(id: "medea", title: "Медея", author: "Луций Анней Сенека",
                 translator: "перевод С. М. Соловьёва", page: "Медея (Сенека; Соловьев)")
    ]
}

enum FreeBookError: LocalizedError {
    case badResponse(Int)
    var errorDescription: String? {
        switch self {
        case .badResponse(let code): "Викитека не отдала книгу (код \(code)). Попробуйте позже."
        }
    }
}

@MainActor
enum FreeBookLoader {
    /// Скачивает книгу, импортирует её и добавляет в библиотеку.
    static func download(_ item: FreeBook, into context: ModelContext) async throws {
        guard let url = item.url else { throw FreeBookError.badResponse(0) }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.setValue("LifeOS-reader/1.0 (personal reading app)", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await URLSession.shared.download(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw FreeBookError.badResponse(code) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(item.id + ".epub")
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temp, to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let imported = try await BookImporter.importBook(from: file)
        let book = Book(uid: imported.uid, title: imported.title.isEmpty ? item.title : imported.title,
                        author: imported.author.isEmpty ? item.author : imported.author, format: imported.format)
        book.fileName = imported.fileName
        book.coverName = imported.coverName
        book.pageCount = imported.pageCount
        context.insert(book)
        try? context.save()
        var done = UserDefaults.standard.stringArray(forKey: "freeBooksDownloaded") ?? []
        done.append(item.id)
        UserDefaults.standard.set(done, forKey: "freeBooksDownloaded")
    }
}

struct FreeBooksView: View {
    @Environment(\.modelContext) private var context
    @State private var loading: String?
    @State private var done = Set(UserDefaults.standard.stringArray(forKey: "freeBooksDownloaded") ?? [])
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                ForEach(FreeBook.catalog) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.headline).fontDesign(.serif)
                            Text(item.author).font(.subheadline)
                            Text(item.translator).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if loading == item.id {
                            ProgressView()
                        } else if done.contains(item.id) {
                            Label("В библиотеке", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly).foregroundStyle(Brand.sage)
                        } else {
                            Button("Скачать") { download(item) }
                                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                                .disabled(loading != nil)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Тексты в общественном достоянии с русской Викитеки. Для загрузки нужен интернет; книга занимает около 4 МБ. Переводы старые, язык местами архаичный.")
            }
        }
        .screenBackground()
        .navigationTitle("Бесплатные книги")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Не удалось скачать", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func download(_ item: FreeBook) {
        loading = item.id
        Task {
            do {
                try await FreeBookLoader.download(item, into: context)
                done.insert(item.id)
                Haptics.success()
            } catch {
                errorText = error.localizedDescription
            }
            loading = nil
        }
    }
}
