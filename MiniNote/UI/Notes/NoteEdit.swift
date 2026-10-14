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
import SwiftMilkdown
import SwiftData

struct NoteEdit: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let existingNote: Note?
    /// Вызывается один раз по завершении: nil — отменили (кнопка «Cancel»), не-nil —
    /// сохранили (созданная/изменённая заметка). nil (по умолчанию) — просто dismiss(),
    /// корректно для любого push/sheet-контекста (NavigationLink из NoteDetailView,
    /// navigationDestination(isPresented:) из CompactShell). Явный колбэк нужен только там,
    /// где экран встроен без презентации — RegularShell показывает его прямо в detail-колонке
    /// (замена содержимого по состоянию, не push), там dismiss() не приведёт ни к чему.
    var onFinish: ((Note?) -> Void)?
    @State private var title: String = ""
    @State private var noteBody: String = ""
    @State private var status: String = "draft"
    @State private var categoryLocalId: UUID?
    @StateObject private var commander = MilkdownCommander()
    // Живой @Query, а не разовый снимок в onAppear: если категории ещё не успели
    // синхронизироваться на момент открытия экрана (гонка на свежем логине), разовый снимок
    // остаётся пустым навсегда — с @Query список сам подтянется, как только категории придут.
    @Query(sort: \Category.sort) private var categories: [Category]
    @State private var isSuggestionDismissed = false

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

            FormattingToolbar(commander: commander)

            Divider()

            MilkdownEditor(text: $noteBody, commander: commander, onError: { error in
                #if DEBUG
                print("MilkdownEditor error: \(error)")
                #endif
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let query = openLinkQuery, !linkSuggestions.isEmpty, !isSuggestionDismissed {
                LinkSuggestionBar(titles: linkSuggestions) { title in
                    commander.perform(.wikiLink(title: title, removeBefore: query.removeBefore, removeAfter: query.removeAfter))
                } onDismiss: {
                    isSuggestionDismissed = true
                }
            }
        }
        // Подсказка снова доступна, как только курсор вышел из ссылки.
        .onChange(of: openLinkQuery == nil) { _, closed in
            if closed { isSuggestionDismissed = false }
        }
        .onAppear {
            if let existingNote {
                title = existingNote.title
                // §6.15: «[]» без пробела (след Android-редактора) → «[ ]», иначе это не чекбокс.
                noteBody = Checklist.normalizingBrokenMarkers(existingNote.note)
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
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { finish(nil) }
            }
            ToolbarItem {
                Button(action: save) {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .disabled(title.isEmpty)
            }
        }
    }

    /// §6.19: незавершённая ссылка у курсора (по тексту слева/справа от него).
    private var openLinkQuery: NoteLinks.OpenQuery? {
        NoteLinks.openQuery(before: commander.state.caretBefore, after: commander.state.caretAfter)
    }

    private var linkSuggestions: [String] {
        guard let query = openLinkQuery else { return [] }
        // Выборка только пока набрана «[[» (а не @Query на весь экран правки).
        let descriptor = FetchDescriptor<Note>(
            predicate: #Predicate { !$0.pendingDelete },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(descriptor)) ?? []
        let snapshots = notes.map { NoteLinks.Snapshot(id: $0.localId, title: $0.title, text: "") }
        return NoteLinks.suggestions(query: query.query, notes: snapshots, excluding: existingNote?.localId)
    }

    private func save() {
        // §6.19: редактор экранирует «[[» → «\[\[»; без снятия экранирования ссылки не сработают.
        noteBody = NoteLinks.unescapeBrackets(noteBody)
        let repository = NotesRepository(context: modelContext)
        let savedNote: Note
        if let existingNote {
            repository.update(existingNote, title: title, note: noteBody, status: status, categoryLocalId: categoryLocalId)
            savedNote = existingNote
        } else {
            savedNote = repository.create(title: title, note: noteBody, status: status, categoryLocalId: categoryLocalId)
        }
        finish(savedNote)
    }

    private func finish(_ note: Note?) {
        if let onFinish {
            onFinish(note)
        } else {
            dismiss()
        }
    }
}

/// §6.19: подсказка названий заметок над клавиатурой, пока в тексте набрана незакрытая «[[».
private struct LinkSuggestionBar: View {
    let titles: [String]
    let onPick: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(titles, id: \.self) { title in
                            Button(title) { onPick(title) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                }
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .background(.bar)
        }
        .accessibilityIdentifier("linkSuggestions")
    }
}

/// Панель форматирования над WYSIWYG-редактором. Команды уходят в Milkdown через
/// MilkdownCommander, а редактор присылает обратно форматирование под курсором — поэтому
/// кнопки стилей — нативные Toggle(.button): активный стиль подсвечивается штатно на iOS и Mac.
private struct FormattingToolbar: View {
    @ObservedObject var commander: MilkdownCommander

    @State private var isEditingLink = false
    @State private var linkURL = ""
    @State private var linkText = ""
    @State private var isInsertingImage = false
    @State private var imageURL = ""
    @State private var imageAlt = ""

    private var state: MilkdownFormatState { commander.state }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                textStyleMenu

                separator

                toggle("Bold", "bold", isOn: state.bold, .bold)
                toggle("Italic", "italic", isOn: state.italic, .italic)
                toggle("Strikethrough", "strikethrough", isOn: state.strikethrough, .strikethrough)
                toggle("Inline code", "chevron.left.forwardslash.chevron.right", isOn: state.inlineCode, .inlineCode)
                linkControl
                button("Clear formatting", "eraser", .clearFormatting)

                separator

                toggle("Bulleted list", "list.bullet", isOn: state.bulletList, .bulletList)
                toggle("Numbered list", "list.number", isOn: state.orderedList, .orderedList)
                toggle("Checklist", "checklist", isOn: state.taskList, .taskList)
                button("Decrease indent", "decrease.indent", .outdent)
                    .disabled(!state.canOutdent)
                button("Increase indent", "increase.indent", .indent)
                    .disabled(!state.canIndent)

                separator

                toggle("Quote", "text.quote", isOn: state.blockquote, .blockquote)
                toggle("Code block", "curlybraces", isOn: state.codeBlock, .codeBlock)
                button("Divider", "minus", .horizontalRule)
                button("Line break", "arrow.turn.down.left", .hardBreak)

                separator

                imageControl
                tableMenu

                separator

                button("Undo", "arrow.uturn.backward", .undo)
                    .disabled(!state.canUndo)
                button("Redo", "arrow.uturn.forward", .redo)
                    .disabled(!state.canRedo)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .toggleStyle(.button)
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .alert("Link", isPresented: $isEditingLink) {
            TextField("Address (https://…)", text: $linkURL)
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            if !state.link {
                TextField("Link text", text: $linkText)
            }
            Button("Cancel", role: .cancel) {}
            if state.link {
                Button("Remove link", role: .destructive) { commander.perform(.unlink) }
            }
            Button("Save") {
                let href = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !href.isEmpty else { return }
                commander.perform(.link(href: href, text: linkText.isEmpty ? nil : linkText))
            }
        }
        .alert("Image", isPresented: $isInsertingImage) {
            TextField("Image address (https://…)", text: $imageURL)
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            TextField("Description", text: $imageAlt)
            Button("Cancel", role: .cancel) {}
            Button("Insert") {
                let src = imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !src.isEmpty else { return }
                commander.perform(.image(src: src, alt: imageAlt))
            }
        }
    }

    private var textStyleMenu: some View {
        Menu {
            Picker("Text style", selection: Binding(
                get: { state.heading },
                set: { level in commander.perform(level == 0 ? .paragraph : .heading(level)) }
            )) {
                Text("Body text").tag(0)
                ForEach(1...6, id: \.self) { level in
                    Text("Heading \(level)").tag(level)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Text style", systemImage: "textformat.size")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Text style")
        .accessibilityIdentifier("format.textStyle")
    }

    private var linkControl: some View {
        Toggle(isOn: Binding(get: { state.link }, set: { _ in
            linkURL = state.linkHref
            linkText = ""
            isEditingLink = true
        })) {
            Label("Link", systemImage: "link")
                .frame(minWidth: 28, minHeight: 28)
        }
        .help("Link")
        .accessibilityIdentifier("format.link")
    }

    private var imageControl: some View {
        Button {
            imageURL = ""
            imageAlt = ""
            isInsertingImage = true
        } label: {
            Label("Image", systemImage: "photo")
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .help("Image")
        .accessibilityIdentifier("format.photo")
    }

    private var tableMenu: some View {
        Menu {
            Section("Insert table") {
                ForEach([(2, 2), (3, 3), (4, 4), (5, 3)], id: \.0) { rows, columns in
                    Button("\(rows) × \(columns)") { commander.perform(.table(rows: rows, columns: columns)) }
                }
            }
            if state.inTable {
                Section {
                    Button("Add row above") { commander.perform(.addRowBefore) }
                    Button("Add row below") { commander.perform(.addRowAfter) }
                    Button("Add column left") { commander.perform(.addColumnBefore) }
                    Button("Add column right") { commander.perform(.addColumnAfter) }
                }
                Section {
                    Button("Delete row", role: .destructive) { commander.perform(.deleteRow) }
                    Button("Delete column", role: .destructive) { commander.perform(.deleteColumn) }
                    Button("Delete table", role: .destructive) { commander.perform(.deleteTable) }
                }
            }
        } label: {
            Label("Table", systemImage: "tablecells")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Table")
        .accessibilityIdentifier("format.tablecells")
    }

    private var separator: some View {
        Divider().frame(height: 18).padding(.horizontal, 4)
    }

    private func toggle(_ title: LocalizedStringKey, _ systemImage: String, isOn: Bool, _ command: MilkdownCommand) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in commander.perform(command) })) {
            Label(title, systemImage: systemImage)
                .frame(minWidth: 28, minHeight: 28)
        }
        .help(title)
        .accessibilityIdentifier("format.\(systemImage)")
    }

    private func button(_ title: LocalizedStringKey, _ systemImage: String, _ command: MilkdownCommand) -> some View {
        Button {
            commander.perform(command)
        } label: {
            Label(title, systemImage: systemImage)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .help(title)
        .accessibilityIdentifier("format.\(systemImage)")
    }
}

struct NoteEdit_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            NoteEdit(existingNote: nil)
        }
    }
}
