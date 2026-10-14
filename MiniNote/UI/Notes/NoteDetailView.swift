//
//  NoteDetailView.swift
//  MiniNote
//
//  Read-only просмотр заметки. С M3 note — живой SwiftData-объект: правки через NoteEdit
//  видны тут сразу же (тот же контейнер), отдельного обновления не нужно.
//  С M6 — полноценный CommonMark-рендер через MarkdownView, единый код для iOS и macOS
//  (заменяет HTML→NSAttributedString→UITextView мост на Down, который работал только на iOS).
//

import SwiftUI
import SwiftData

struct NoteDetailView: View {
    let note: Note
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sort) private var categories: [Category]
    // §6.19: индекс «заголовок → заметка» и упоминания считаются из локального кэша заметок
    // отдельной выборкой (не @Query в body — на каждое обновление дерева он перечитывал бы все
    // заметки у каждого экрана стека) и пересчитываются по сохранению контекста.
    @State private var linkIndex: NoteLinks.Index?
    @State private var mentions: [NoteLinks.Mention] = []
    /// Переход по ссылке/упоминанию кладётся в навигационный стек владельца (AdaptiveShell):
    /// «Назад» возвращает сюда. На iPad/Mac стек — detail-колонка, открытие из списка его сбрасывает.
    @Environment(\.openNoteLink) private var openNoteLink

    private var categoryName: String? {
        guard let id = note.categoryLocalId else { return nil }
        return categories.first(where: { $0.localId == id })?.name
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // §6.3: служебные элементы держат обычный отступ от края, а текст заметки —
                // заметно более узкий (почти во всю ширину), поэтому отступы заданы раздельно.
                Group {
                    if note.conflictServerUpdatedAt != nil {
                        ConflictBanner(note: note, modelContext: modelContext)
                    }
                    HStack {
                        BadgeView(text: statusDisplayName(note.status), systemImage: statusSystemImage(note.status))
                        if let categoryName {
                            BadgeView(text: categoryName, systemImage: "folder")
                        }
                    }
                }
                .padding(.horizontal)

                MarkdownView(markdown: note.note)
                    .padding(.horizontal, 6)
                    // §6.15: отметка пункта чек-листа не требует входа в правку — меняем строку
                    // исходника и сохраняем тем же путём, что и обычную правку (локальная запись
                    // → UPDATE в outbox → сервер; офлайн отправится позже).
                    .environment(\.checklistToggle, { line in toggleChecklist(atLine: line) })
                    .environment(\.noteLinkResolver, linkIndex.map { NoteLinkResolver(currentId: note.localId, index: $0) })

                if !mentions.isEmpty {
                    MentionsBlock(mentions: mentions) { id in open(noteId: id) }
                        .padding(.horizontal)
                }
            }
            .padding(.vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(note.title)
        .environment(\.openURL, OpenURLAction { url in
            guard let id = NoteLinks.noteId(from: url) else { return .systemAction }
            if id != note.localId { open(noteId: id) }
            return .handled
        })
        .task { await refreshLinks() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            Task { await refreshLinks() }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    NotesRepository(context: modelContext).toggleFavorite(note)
                } label: {
                    Label(note.isStarred ? "Unstar" : "Star", systemImage: note.isStarred ? "star.fill" : "star")
                }
                .tint(.yellow)
            }
            ToolbarItem {
                NavigationLink(value: EditNoteRoute(id: note.localId)) {
                    Label("Edit", systemImage: "pencil")
                }
            }
        }
    }

    // MARK: §6.19 ссылки и упоминания

    private func refreshLinks() async {
        // Значения, а не модели: вычисление идёт вне главного актора (NoteLinkIndexer).
        let descriptor = FetchDescriptor<Note>(
            predicate: #Predicate { !$0.pendingDelete },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(descriptor)) ?? []
        let snapshots = notes.map { NoteLinks.Snapshot(id: $0.localId, title: $0.title, text: $0.note) }
        let result = await NoteLinkIndexer.shared.compute(target: note.localId, notes: snapshots)
        guard !Task.isCancelled else { return }
        if linkIndex != result.index { linkIndex = result.index }
        if mentions != result.mentions { mentions = result.mentions }
    }

    private func open(noteId: UUID) {
        guard noteId != note.localId else { return }
        openNoteLink?(noteId)
    }

    private func toggleChecklist(atLine line: Int) {
        guard let updated = Checklist.toggling(markdown: note.note, atLine: line) else { return }
        NotesRepository(context: modelContext).update(
            note, title: note.title, note: updated, status: note.status, categoryLocalId: note.categoryLocalId
        )
    }
}

/// §6.19: «Упоминания (N)» — заметки, ссылающиеся на текущую (название и короткий фрагмент).
private struct MentionsBlock: View {
    let mentions: [NoteLinks.Mention]
    let onOpen: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Mentions (\(mentions.count))")
                .font(.headline)
            ForEach(mentions, id: \.id) { mention in
                Button {
                    onOpen(mention.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mention.title.isEmpty ? String(localized: "Untitled") : mention.title)
                            .font(.subheadline.weight(.semibold))
                        if !mention.snippet.isEmpty {
                            Text(mention.snippet)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mention.\(mention.title)")
            }
        }
    }
}

/// §7.3: заметку поменяли и локально, и на сервере — правка не отправлена, ждём решения.
private struct ConflictBanner: View {
    let note: Note
    let modelContext: ModelContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("This note was changed on the server too", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.orange)
            if let serverTitle = note.conflictServerTitle, let serverNote = note.conflictServerNote {
                VStack(alignment: .leading, spacing: 2) {
                    Text(serverTitle).font(.caption.bold())
                    Text(serverNote).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Button("Keep mine") {
                    NotesRepository(context: modelContext).resolveConflictKeepMine(note)
                }
                .buttonStyle(.bordered)
                Button("Use server version") {
                    NotesRepository(context: modelContext).resolveConflictUseServer(note)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}
