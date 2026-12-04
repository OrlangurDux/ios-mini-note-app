//
//  NoteList.swift
//  MiniNote
//
//  Created by Orlangur on 06.08.2023.
//
//  С M3 — @Query напрямую по SwiftData: список живой сразу после локальной записи, не
//  дожидаясь ответа сети. Поиск — локальный (см. NotesRepository.search) всегда, что
//  online, что offline — общий локальный store снимает разницу между путями (§6.4).
//  Современная карточка вместо группировки по Section (§6.4).
//
//  С M5 — не пушит сама: репортит выбор через `selection` наружу (AdaptiveShell), который
//  либо оборачивает список в push (iPhone), либо показывает деталь в соседней колонке
//  (iPad/Mac) — тот же компонент для обоих режимов, разница только в контейнере.
//

import SwiftUI
import SwiftData

struct NoteList: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var syncEngine = SyncEngine.shared
    @Query(filter: #Predicate<Note> { !$0.pendingDelete }, sort: \Note.updatedAt, order: .reverse)
    private var notes: [Note]
    @Query(sort: \Category.sort) private var categories: [Category]
    @State private var searchText = ""
    /// §6.18: один активный фильтр, хранится строкой в UserDefaults (переживает запуск).
    @AppStorage(NoteFilterStore.key) private var storedFilter = NoteFilter.all.rawValue
    @State private var isSearchPresented = false
    /// §6.4: результаты онлайн-поиска; nil — поиск офлайн/ошибка сети/не выполнялся,
    /// тогда работает тихий локальный fallback.
    @State private var onlineSearchResults: [Note]?
    @Binding var selection: Note?
    /// Как показать редактор новой заметки решает вызывающая сторона (AdaptiveShell) — на
    /// iPhone это push поверх списка, на iPad/Mac список остаётся на месте, а редактор
    /// уходит в detail-колонку (см. AdaptiveShell.swift). Раньше список сам пушил NoteEdit
    /// через свой собственный navigationDestination(isPresented:) — на regular width этот
    /// пуш происходил внутри стека СПИСКА (средняя колонка), поэтому создание новой заметки
    /// перекрывало список вместо появления в detail-колонке, а старая открытая заметка
    /// оставалась в detail без изменений — путаный интерфейс.
    let onAddNote: () -> Void
    /// Правка из свайпа по строке: контейнер (AdaptiveShell) решает, push это или detail-колонка.
    let onEditNote: (Note) -> Void

    /// Сохранённая категория могла быть удалена — тогда фильтр считается «Все», а не пустым списком.
    private var filter: NoteFilter {
        let value = NoteFilter(rawValue: storedFilter)
        if case .category(let id) = value, !categories.contains(where: { $0.localId == id }) {
            return .all
        }
        return value
    }

    private var filterBinding: Binding<NoteFilter> {
        Binding(get: { filter }, set: { storedFilter = $0.rawValue })
    }

    private var favoritesOnly: Bool { filter == .starred }

    private var filterBar: some View {
        NoteFilterBar(filter: filterBinding, categories: categories)
    }

    private var filteredNotes: [Note] {
        var result: [Note]
        if searchText.isEmpty {
            result = notes
        } else if let onlineSearchResults {
            result = onlineSearchResults
        } else {
            result = NotesRepository(context: modelContext).search(searchText)
        }

        switch filter {
        case .all:
            break
        case .starred:
            result = result.filter(\.isStarred)
        case .status(let status):
            result = result.filter { $0.status == status }
        case .category(let categoryFilter):
            // §6.5: фильтр по категории включает вложенные — переиспользуем дерево из M6.
            let ids = CategoryTree.idsIncludingDescendants(of: categoryFilter, in: categories)
            result = result.filter { note in
                guard let noteCategoryId = note.categoryLocalId else { return false }
                return ids.contains(noteCategoryId)
            }
        }
        return result
    }

    var body: some View {
        Group {
            if notes.isEmpty {
                ContentUnavailableView(
                    "No notes yet",
                    systemImage: "note.text",
                    description: Text("Tap the add button to create your first note.")
                )
            } else {
                VStack(spacing: 0) {
                    filterBar
                    if filteredNotes.isEmpty {
                        // Своё пустое состояние (не .search — оно про текстовый поиск); maxHeight
                        // держит полосу фильтров прижатой сверху.
                        ContentUnavailableView(
                            "No notes match these filters",
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("Try a different status, category or favorites filter.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(filteredNotes) { note in
                                Button {
                                    selection = note
                                } label: {
                                    NoteRow(note: note, categoryName: categoryName(for: note))
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(selection == note ? Color.accentColor.opacity(0.12) : nil)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        if selection == note { selection = nil }
                                        NotesRepository(context: modelContext).delete(note)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        onEditNote(note)
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    .tint(.accentColor)
                                }
                                .swipeActions(edge: .leading) {
                                    Button {
                                        NotesRepository(context: modelContext).toggleFavorite(note)
                                    } label: {
                                        Label(
                                            note.isStarred ? "Unstar" : "Star",
                                            systemImage: note.isStarred ? "star.slash" : "star"
                                        )
                                    }
                                    .tint(.yellow)
                                }
                            }
                        }
                        .refreshable {
                            await SyncScheduler.shared.syncNow()
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, isPresented: $isSearchPresented)
        // §6.18: тап по категории в «Категориях» закрывает открытый поиск — иначе его результаты
        // перекрыли бы выбранную категорию.
        .onReceive(NotificationCenter.default.publisher(for: .miniNoteCategoryFilterOpened)) { _ in
            searchText = ""
            isSearchPresented = false
        }
        .navigationTitle("Notes")
        #if os(iOS)
        // Инлайн-заголовок на одной линии с кнопкой «добавить» — без пустой зоны большого заголовка.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // Только на узком экране (iPhone): там чип «Избранное» уезжает в прокрутку панели
            // фильтров, а в тулбаре место есть. На iPad/Mac чип и так на виду.
            if horizontalSizeClass == .compact {
                ToolbarItem {
                    Button {
                        filterBinding.wrappedValue = favoritesOnly ? .all : .starred
                    } label: {
                        Label("Favorites", systemImage: favoritesOnly ? "star.circle.fill" : "star.circle")
                            .foregroundStyle(favoritesOnly ? Color.yellow : Color.secondary)
                    }
                    .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                }
            }
            // §6.4: ручная синхронизация; пока цикл идёт — компактный индикатор вместо кнопки.
            ToolbarItem {
                if syncEngine.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Syncing")
                } else {
                    Button {
                        Task { await SyncScheduler.shared.syncNow() }
                    } label: {
                        Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("notes.sync")
                }
            }
            // Только на узком экране (iPhone): там чип «Избранное» уезжает в прокрутку панели
            // фильтров, а в тулбаре место есть. На iPad/Mac чип и так на виду.
            if horizontalSizeClass == .compact {
                ToolbarItem {
                    Button {
                        filterBinding.wrappedValue = favoritesOnly ? .all : .starred
                    } label: {
                        Label("Favorites", systemImage: favoritesOnly ? "star.circle.fill" : "star.circle")
                            .foregroundStyle(favoritesOnly ? Color.yellow : Color.secondary)
                    }
                    .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                }
            }
            ToolbarItem {
                Button(action: onAddNote) {
                    Label("Add note", systemImage: "note.text.badge.plus")
                }
                // §6.20: ⌘K быстрое создание (macOS/iPad-клавиатура). ⌘N из меню-команд
                // остаётся платформенным дубликатом; внутри Milkdown-редактора хоткей
                // перехватывает WKWebView — то же принятое ограничение, что у веба.
                .keyboardShortcut("k", modifiers: .command)
            }
        }
        // Раньше синк экрана полагался только на опциональные триггеры (логин/сеть/фон) и
        // ручной pull-to-refresh — если фоновый триггер тихо не сработал (см. try? в pull()),
        // список оставался пустым бессрочно, а pull-to-refresh мышью на Mac почти не открыть.
        // Явный тап синка при каждом появлении экрана убирает эту неопределённость.
        .task {
            SyncScheduler.shared.triggerOpportunistic()
        }
        // §6.4: онлайн-поиск /notes/search с локальным fallback. task(id:) сам отменяет
        // предыдущий запуск при новом вводе — это и есть дебаунс; ошибка сети/офлайн
        // тихо оставляет локальный поиск (onlineSearchResults = nil).
        .task(id: searchText) {
            guard !searchText.isEmpty else {
                onlineSearchResults = nil
                return
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            onlineSearchResults = await NotesRepository(context: modelContext).searchOnline(searchText)
        }
        // Mac: меню-команда ⌘N (§6.12, M5) — мост от Commands сцены к текущему экрану.
        // ⌘F не сделан: программный фокус на поле .searchable (searchFocused) появился только
        // в iOS 18/macOS 15, наш baseline — iOS 17/macOS 14 (см. итоговое сообщение).
        .onReceive(NotificationCenter.default.publisher(for: .miniNoteRequestSync)) { _ in
            Task { await SyncScheduler.shared.syncNow() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .miniNoteRequestNewNote)) { _ in
            onAddNote()
        }
    }

    private func categoryName(for note: Note) -> String? {
        guard let id = note.categoryLocalId else { return nil }
        return categories.first(where: { $0.localId == id })?.name
    }
}

private struct NoteRow: View {
    let note: Note
    let categoryName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(note.title.isEmpty ? "Untitled" : note.title)
                    .font(.headline)
                    .lineLimit(1)
                if note.isStarred {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Starred")
                }
                if note.conflictServerUpdatedAt != nil {
                    // §7.3: правка не отправлена из-за конфликта — до решения пользователя.
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Sync conflict")
                }
                if note.serverId == nil {
                    Image(systemName: "icloud.and.arrow.up")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Waiting to sync")
                }
            }
            Text(markdownPreviewText(from: note.note))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 6) {
                if let categoryName {
                    BadgeView(text: categoryName, systemImage: "folder")
                }
                BadgeView(text: statusDisplayName(note.status), systemImage: statusSystemImage(note.status))
            }
            .padding(.top, 2)
            // §6.4: счётчик слов (плюрализованный, §10.1) и относительное время обновления.
            HStack(spacing: 8) {
                Text(WordCount.localized(WordCount.count(in: note.note)))
                Text("·")
                Text(WordCount.relativeTime(note.updatedAt))
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        // Без этих двух модификаторов VStack сжимается по контенту и кликабельны только сами
        // глифы текста/иконок — пустое пространство строки (в т.ч. справа, где список шире
        // текста) клики игнорирует. frame растягивает hit-area на всю ширину строки,
        // contentShape делает кликабельным весь прямоугольник, а не только непрозрачные пиксели.
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // Доступность (§8, M8): одна карточка — один элемент VoiceOver, а не блуждание по
        // заголовку/иконкам/бейджам по отдельности.
        .accessibilityElement(children: .combine)
    }
}

struct NoteList_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            NoteList(selection: .constant(nil), onAddNote: {}, onEditNote: { _ in })
        }
        .environmentObject(UserData())
    }
}
