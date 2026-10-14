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
            }
            .padding(.vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(note.title)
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
                NavigationLink(destination: NoteEdit(existingNote: note)) {
                    Label("Edit", systemImage: "pencil")
                }
            }
        }
    }
    private func toggleChecklist(atLine line: Int) {
        guard let updated = Checklist.toggling(markdown: note.note, atLine: line) else { return }
        NotesRepository(context: modelContext).update(
            note, title: note.title, note: updated, status: note.status, categoryLocalId: note.categoryLocalId
        )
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
