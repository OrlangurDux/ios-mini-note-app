//
//  NoteEdit.swift
//  MiniNote
//
//  Created by Orlangur on 05.08.2023.
//
//  С M3 — пишет в SwiftData синхронно через NotesRepository (локально-первая запись +
//  постановка в очередь), сеть напрямую не дёргает.
//

import SwiftUI
import SwiftDown
import SwiftData

struct NoteEdit: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let existingNote: Note?
    @State private var title: String = ""
    @State private var noteBody: String = ""
    @State private var status: String = "draft"
    @State private var categoryLocalId: UUID?
    // Живой @Query, а не разовый снимок в onAppear: если категории ещё не успели
    // синхронизироваться на момент открытия экрана (гонка на свежем логине), разовый снимок
    // остаётся пустым навсегда — с @Query список сам подтянется, как только категории придут.
    @Query(sort: \Category.sort) private var categories: [Category]

    private let statusOptions: [Status] = [
        Status(name: "public"),
        Status(name: "archive"),
        Status(name: "draft")
    ]

    private var isEditingExisting: Bool { existingNote != nil }

    private var categoryLabel: String {
        categories.first(where: { $0.localId == categoryLocalId })?.name ?? String(localized: "Category")
    }

    // §6.3: «нативно, не форма» — без Form/Section-строк вокруг заголовка и тела, как в
    // Apple Notes: простое поле заголовка без рамки/заливки, компактные Menu-пикеры вместо
    // строк Form, редактор текста на всю ширину без вставок Form.
    var body: some View {
        VStack(spacing: 0) {
            TextField("Title", text: $title)
                .font(.title2.bold())
                .padding(.horizontal)
                .padding(.top, 12)
                .padding(.bottom, 8)

            HStack(spacing: 16) {
                Menu {
                    Picker("Category", selection: $categoryLocalId) {
                        Text("None").tag(UUID?.none)
                        ForEach(categories) { option in
                            Text(option.name).tag(Optional(option.localId))
                        }
                    }
                } label: {
                    Label(categoryLabel, systemImage: "folder")
                }

                Menu {
                    Picker("Status", selection: $status) {
                        ForEach(statusOptions) { option in
                            Text(statusDisplayName(option.name)).tag(option.name)
                        }
                    }
                } label: {
                    Label(statusDisplayName(status), systemImage: statusSystemImage(status))
                }

                Spacer()
            }
            .font(.subheadline)
            .padding(.horizontal)
            .padding(.bottom, 8)

            Divider()

            SwiftDownEditor(text: $noteBody)
                .insetsSize(16)
                .theme(Theme.BuiltIn.defaultLight.theme())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if let existingNote {
                title = existingNote.title
                noteBody = existingNote.note
                status = existingNote.status
                categoryLocalId = existingNote.categoryLocalId
            }
        }
        // На случай, если сюда попали, ни разу не открыв вкладку категорий — категории живые
        // через @Query, но подтянуть их с сервера должен кто-то явно, а не только логин/сеть.
        .task {
            SyncScheduler.shared.triggerOpportunistic()
        }
        .navigationTitle(isEditingExisting ? "Edit note" : "New note")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem {
                Button(action: save) {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .disabled(title.isEmpty)
            }
        }
    }

    private func save() {
        let repository = NotesRepository(context: modelContext)
        if let existingNote {
            repository.update(existingNote, title: title, note: noteBody, status: status, categoryLocalId: categoryLocalId)
        } else {
            repository.create(title: title, note: noteBody, status: status, categoryLocalId: categoryLocalId)
        }
        dismiss()
    }
}

struct NoteEdit_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            NoteEdit(existingNote: nil)
        }
    }
}
