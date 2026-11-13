import SwiftUI
import SwiftData

// MARK: Папка

struct FolderDetailView: View {
    @Bindable var folder: StudyFolder
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var importing = false
    @State private var newSet = false
    @State private var addExisting = false
    @State private var confirmDelete = false
    @State private var openSet: StudySet?

    var body: some View {
        let sets = folder.setList
        List {
            Section {
                HStack(spacing: 14) {
                    IconBadge(symbol: folder.symbol, color: Palette.color(folder.colorKey), size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder.displayName).font(.title2.weight(.bold))
                        Text("\(sets.count) наборов · \(folder.cardCount) карточек")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)

            Section {
                HStack(spacing: 10) {
                    actionButton("Слова текстом", "text.badge.plus") { importing = true }
                    actionButton("Новый набор", "plus.rectangle.on.rectangle") { newSet = true }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                if sets.isEmpty {
                    Text("В папке пока нет наборов. Вставьте слова текстом — строки вида «# Тема» создадут отдельные наборы.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(sets) { set in
                    Button { openSet = set } label: { StudySetRow(set: set) }
                        .buttonStyle(.plain)
                        .cardRow()
                        .swipeActions(edge: .trailing) {
                            Button("Убрать", systemImage: "folder.badge.minus") {
                                set.folders = set.folderList.filter { $0 != folder }
                            }
                            .tint(.orange)
                        }
                }
            } header: {
                Text("Наборы")
            }
        }
        .screenBackground()
        .navigationTitle(folder.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Изменить папку", systemImage: "pencil") { editing = true }
                Button("Добавить существующий набор", systemImage: "tray.and.arrow.down") { addExisting = true }
                Button("Удалить папку", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .sheet(isPresented: $editing) { FolderEditorView(folder: folder) }
        .sheet(isPresented: $importing) { BulkImportView(folder: folder) }
        .sheet(isPresented: $newSet) { SetEditorView(set: nil, folder: folder) { openSet = $0 } }
        .sheet(isPresented: $addExisting) { AddSetsToFolderView(folder: folder) }
        .navigationDestination(item: $openSet) { SetDetailView(set: $0) }
        .confirmationDialog("Удалить папку «\(folder.displayName)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить папку", role: .destructive) {
                context.delete(folder)
                dismiss()
            }
        } message: {
            Text("Наборы и карточки останутся в разделе «Все наборы».")
        }
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.borderless)
    }
}

struct FolderEditorView: View {
    let folder: StudyFolder?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var folders: [StudyFolder]
    @State private var name = ""
    @State private var colorKey = "blue"
    @State private var symbol = "folder"

    private static let symbols = ["folder", "globe", "character.book.closed", "graduationcap", "book", "briefcase",
                                  "airplane", "fork.knife", "house", "heart", "brain.head.profile", "star"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название, например «Китайский HSK 1»", text: $name)
                }
                Section("Цвет") { ColorPickerRow(selection: $colorKey) }
                Section("Значок") {
                    SymbolPickerRow(selection: $symbol, symbols: Self.symbols, color: Palette.color(colorKey))
                }
            }
            .navigationTitle(folder == nil ? "Новая папка" : "Папка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard let folder else { return }
                name = folder.name
                colorKey = folder.colorKey
                symbol = folder.symbol
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let target = folder ?? {
            let created = StudyFolder(name: "", order: DataService.nextOrder(folders, \.order))
            context.insert(created)
            return created
        }()
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.colorKey = colorKey
        target.symbol = symbol
        dismiss()
    }
}

struct AddSetsToFolderView: View {
    let folder: StudyFolder
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudySet.updatedAt, order: .reverse) private var sets: [StudySet]

    var body: some View {
        NavigationStack {
            List(sets) { set in
                let inside = set.folderList.contains(folder)
                Button {
                    if inside {
                        set.folders = set.folderList.filter { $0 != folder }
                    } else {
                        set.folders = set.folderList + [folder]
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(set.displayTitle).foregroundStyle(.primary)
                            Text("\(set.cardList.count) карт.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        CheckCircle(isOn: inside, size: 24)
                    }
                }
            }
            .navigationTitle("Наборы в папке")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
        }
    }
}

// MARK: Набор

struct SetEditorView: View {
    let set: StudySet?
    var folder: StudyFolder?
    var onCreate: ((StudySet) -> Void)?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudyFolder.order) private var folders: [StudyFolder]
    @State private var title = ""
    @State private var detail = ""
    @State private var colorKey = "indigo"
    @State private var termLanguage = "zh-CN"
    @State private var definitionLanguage = "ru-RU"
    @State private var selectedFolders: Set<UUID> = []

    init(set: StudySet?, folder: StudyFolder? = nil, onCreate: ((StudySet) -> Void)? = nil) {
        self.set = set
        self.folder = folder
        self.onCreate = onCreate
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Тема, например «Еда и напитки»", text: $title)
                    TextField("Описание", text: $detail, axis: .vertical)
                }
                Section {
                    languagePicker("Термин", $termLanguage)
                    languagePicker("Определение", $definitionLanguage)
                } header: {
                    Text("Языки")
                } footer: {
                    Text("Нужны для озвучки карточек встроенными голосами iPhone.")
                }
                if !folders.isEmpty {
                    Section("Папки") {
                        ForEach(folders) { item in
                            Button {
                                if selectedFolders.contains(item.uid) { selectedFolders.remove(item.uid) } else { selectedFolders.insert(item.uid) }
                            } label: {
                                HStack {
                                    Label(item.displayName, systemImage: item.symbol).foregroundStyle(.primary)
                                    Spacer()
                                    CheckCircle(isOn: selectedFolders.contains(item.uid), color: Palette.color(item.colorKey), size: 22)
                                }
                            }
                        }
                    }
                }
                Section("Цвет") { ColorPickerRow(selection: $colorKey) }
            }
            .navigationTitle(set == nil ? "Новый набор" : "Набор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово", action: save)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func languagePicker(_ title: String, _ selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(StudyLanguage.all, id: \.code) { Text($0.title).tag($0.code) }
        }
    }

    private func load() {
        if let set {
            title = set.title
            detail = set.detail
            colorKey = set.colorKey
            termLanguage = set.termLanguage
            definitionLanguage = set.definitionLanguage
            selectedFolders = Set(set.folderList.map(\.uid))
        } else if let folder {
            selectedFolders = [folder.uid]
        }
    }

    private func save() {
        let target: StudySet
        if let set {
            target = set
        } else {
            target = StudySet(title: "")
            context.insert(target)
        }
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.detail = detail
        target.colorKey = colorKey
        target.termLanguage = termLanguage
        target.definitionLanguage = definitionLanguage
        target.folders = folders.filter { selectedFolders.contains($0.uid) }
        target.updatedAt = Date()
        dismiss()
        if set == nil { onCreate?(target) }
    }
}

// MARK: Карточка

struct CardEditorView: View {
    let set: StudySet
    let card: Flashcard?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var transcription = ""
    @State private var definition = ""
    @State private var example = ""
    @State private var added = 0
    @FocusState private var focus: Field?

    enum Field { case term, transcription, definition, example }

    private var canSave: Bool {
        !term.trimmingCharacters(in: .whitespaces).isEmpty && !definition.trimmingCharacters(in: .whitespaces).isEmpty
    }
    private var isDuplicate: Bool { card == nil && set.contains(term: term) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Термин", text: $term, axis: .vertical)
                        .font(.title3.weight(.medium))
                        .focused($focus, equals: .term)
                        .submitLabel(.next)
                    TextField("Пиньинь / транскрипция (необязательно)", text: $transcription)
                        .focused($focus, equals: .transcription)
                        .textInputAutocapitalization(.never)
                    TextField("Определение / перевод", text: $definition, axis: .vertical)
                        .focused($focus, equals: .definition)
                } footer: {
                    if isDuplicate { Text("Такое слово уже есть в наборе").foregroundStyle(.orange) }
                }
                Section("Пример") {
                    TextField("Предложение с этим словом", text: $example, axis: .vertical)
                        .focused($focus, equals: .example)
                }
                if card == nil {
                    Section {
                        Button {
                            save(next: true)
                        } label: {
                            Label("Сохранить и добавить ещё", systemImage: "plus.circle.fill")
                        }
                        .disabled(!canSave)
                    } footer: {
                        if added > 0 { Text("Добавлено в этот раз: \(added)") }
                    }
                }
            }
            .navigationTitle(card == nil ? "Новая карточка" : "Карточка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(added > 0 ? "Закрыть" : "Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { save(next: false) }.disabled(!canSave)
                }
            }
            .onAppear {
                if let card {
                    term = card.term
                    transcription = card.transcription
                    definition = card.definition
                    example = card.example
                } else if !DemoMode.isActive {
                    focus = .term
                }
            }
        }
    }

    private func save(next: Bool) {
        let clean = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let target: Flashcard
        if let card {
            target = card
        } else {
            target = Flashcard(term: "", definition: "", order: set.nextOrder, studySet: set)
            context.insert(target)
        }
        target.term = clean(term)
        target.transcription = clean(transcription)
        target.definition = clean(definition)
        target.example = clean(example)
        set.updatedAt = Date()
        if next {
            added += 1
            term = ""; transcription = ""; definition = ""; example = ""
            focus = .term
            Haptics.tap()
        } else {
            dismiss()
        }
    }
}

// MARK: Набор из словаря БКРС

struct SetFromDictionaryView: View {
    var onCreate: (StudySet) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \VocabularyWord.createdAt, order: .reverse) private var words: [VocabularyWord]
    @State private var title = "Мой словарь"
    @State private var onlyFavorites = false

    private var chosen: [VocabularyWord] { onlyFavorites ? words.filter(\.isFavorite) : words }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название набора", text: $title)
                    Toggle("Только избранные слова", isOn: $onlyFavorites)
                } footer: {
                    Text("Будет создано карточек: \(chosen.count). Термин — иероглифы, под ним пиньинь, на обороте — перевод.")
                }
                Section("Слова") {
                    ForEach(chosen.prefix(50)) { word in
                        HStack {
                            Text(word.headword).font(.headline)
                            Text(word.pinyin).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(word.shortMeaning).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .navigationTitle("Набор из словаря")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать", action: create).disabled(chosen.isEmpty || title.isEmpty)
                }
            }
        }
    }

    private func create() {
        let set = StudySet(title: title)
        context.insert(set)
        set.append(chosen.reversed().map(Self.card(from:)), context: context)
        dismiss()
        onCreate(set)
    }

    static func card(from word: VocabularyWord) -> CardImportParser.Card {
        CardImportParser.Card(term: word.headword, definition: word.shortMeaning, transcription: word.pinyin)
    }
}

/// Добавление одного слова из словаря в выбранный набор.
struct AddWordToSetView: View {
    let word: VocabularyWord
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudySet.updatedAt, order: .reverse) private var sets: [StudySet]
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Новый набор", text: $newTitle)
                        Button("Создать") {
                            let set = StudySet(title: newTitle)
                            context.insert(set)
                            add(to: set)
                        }
                        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Наборы") {
                    ForEach(sets) { set in
                        Button {
                            add(to: set)
                        } label: {
                            HStack {
                                Text(set.displayTitle).foregroundStyle(.primary)
                                Spacer()
                                if set.contains(term: word.headword) {
                                    Text("уже есть").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(set.contains(term: word.headword))
                    }
                }
            }
            .navigationTitle("В набор: \(word.headword)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(to set: StudySet) {
        set.append([SetFromDictionaryView.card(from: word)], context: context)
        Haptics.success()
        dismiss()
    }
}
