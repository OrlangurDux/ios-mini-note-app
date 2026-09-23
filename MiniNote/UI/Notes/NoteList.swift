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
    @Query(filter: #Predicate<Note> { !$0.pendingDelete }, sort: \Note.updatedAt, order: .reverse)
    private var notes: [Note]
    @Query(sort: \Category.sort) private var categories: [Category]
    @State private var searchText = ""
    @State private var isAddingNote = false
    @State private var statusFilter: String?
    @State private var categoryFilter: UUID?
    @State private var favoritesOnly = false
    @State private var showingCategoryFilterSheet = false
    @Binding var selection: Note?

    private var filteredNotes: [Note] {
        var result = searchText.isEmpty ? notes : NotesRepository(context: modelContext).search(searchText)

        if let statusFilter {
            result = result.filter { $0.status == statusFilter }
        }
        if let categoryFilter {
            // §6.5: фильтр по категории включает вложенные — переиспользуем дерево из M6.
            let ids = CategoryTree.idsIncludingDescendants(of: categoryFilter, in: categories)
            result = result.filter { note in
                guard let noteCategoryId = note.categoryLocalId else { return false }
                return ids.contains(noteCategoryId)
            }
        }
        if favoritesOnly {
            result = result.filter(\.isStarred)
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
                    NoteFilterBar(
                        statusFilter: $statusFilter,
                        categoryFilter: $categoryFilter,
                        favoritesOnly: $favoritesOnly,
                        categories: categories,
                        showingCategorySheet: $showingCategoryFilterSheet
                    )
                    if filteredNotes.isEmpty {
                        ContentUnavailableView.search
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
                    }
                }
            }
        }
        .searchable(text: $searchText)
        .navigationTitle("Notes")
        .toolbar {
            ToolbarItem {
                Button {
                    isAddingNote = true
                } label: {
                    Label("Add note", systemImage: "note.text.badge.plus")
                }
            }
        }
        .navigationDestination(isPresented: $isAddingNote) {
            NoteEdit(existingNote: nil)
        }
        .refreshable {
            await NotesRepository(context: modelContext).pull()
        }
        // Раньше синк экрана полагался только на опциональные триггеры (логин/сеть/фон) и
        // ручной pull-to-refresh — если фоновый триггер тихо не сработал (см. try? в pull()),
        // список оставался пустым бессрочно, а pull-to-refresh мышью на Mac почти не открыть.
        // Явный тап синка при каждом появлении экрана убирает эту неопределённость.
        .task {
            SyncScheduler.shared.triggerOpportunistic()
        }
        // Mac: меню-команда ⌘N (§6.12, M5) — мост от Commands сцены к текущему экрану.
        // ⌘F не сделан: программный фокус на поле .searchable (searchFocused) появился только
        // в iOS 18/macOS 15, наш baseline — iOS 17/macOS 14 (см. итоговое сообщение).
        .onReceive(NotificationCenter.default.publisher(for: .miniNoteRequestNewNote)) { _ in
            isAddingNote = true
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
        }
        .padding(.vertical, 4)
        // Доступность (§8, M8): одна карточка — один элемент VoiceOver, а не блуждание по
        // заголовку/иконкам/бейджам по отдельности.
        .accessibilityElement(children: .combine)
    }
}

struct NoteList_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            NoteList(selection: .constant(nil))
        }
        .environmentObject(UserData())
    }
}
