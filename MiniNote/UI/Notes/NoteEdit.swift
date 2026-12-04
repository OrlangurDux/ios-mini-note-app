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
    @Environment(\.closeEditor) private var closeEditor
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
    @State private var selectedLinkSuggestionIndex = 0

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

            MilkdownEditor(
                text: $noteBody,
                commander: commander,
                onError: { error in
                    #if DEBUG
                    print("MilkdownEditor error: \(error)")
                    #endif
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                wikiLinkSuggestionsOverlay()
            }
        }
        // Подсказка снова доступна, как только курсор вышел из ссылки.
        .onChange(of: openLinkQuery == nil) { _, closed in
            if closed { isSuggestionDismissed = false }
        }
        .onChange(of: openLinkQuery?.query) { _, _ in
            selectedLinkSuggestionIndex = 0
        }
        .onChange(of: isLinkSuggestionPopoverVisible) { _, visible in
            commander.setWikiLinkPopoverVisible(visible)
        }
        .onReceive(commander.wikiLinkKeyEvents) { key in
            handleWikiLinkKey(key)
        }
        .onDisappear {
            commander.setWikiLinkPopoverVisible(false)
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

    private struct SuggestionInput: Equatable, Sendable {
        let query: String
        let excluding: UUID?
        let notes: [NoteLinks.Snapshot]
    }

    private var suggestionInput: SuggestionInput? {
        guard let query = openLinkQuery else { return nil }
        // Выборка только пока набрана «[[» (а не @Query на весь экран правки): живой запрос
        // на все заметки в теле NoteEdit перерисовывает весь экран на каждое изменение контекста.
        let descriptor = FetchDescriptor<Note>(
            predicate: #Predicate { !$0.pendingDelete },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        let snapshots = fetched.map { NoteLinks.Snapshot(id: $0.localId, title: $0.title, text: "") }
        return SuggestionInput(query: query.query, excluding: existingNote?.localId, notes: snapshots)
    }

    private var linkSuggestions: [String] {
        guard let input = suggestionInput else { return [] }
        return NoteLinks.suggestions(query: input.query, notes: input.notes, excluding: input.excluding)
    }

    private var isLinkSuggestionPopoverVisible: Bool {
        openLinkQuery != nil && commander.state.caretRect != nil && !linkSuggestions.isEmpty && !isSuggestionDismissed
    }

    private var boundedLinkSuggestionIndex: Int {
        min(selectedLinkSuggestionIndex, max(linkSuggestions.count - 1, 0))
    }

    @ViewBuilder
    private func wikiLinkSuggestionsOverlay() -> some View {
        if let caretRect = commander.state.caretRect, isLinkSuggestionPopoverVisible {
            let measuredSize = commander.state.viewportWidth > 0 && commander.state.viewportHeight > 0
                ? CGSize(width: commander.state.viewportWidth, height: commander.state.viewportHeight)
                : CGSize(width: 320, height: 300)
            let placement = WikiLinkPopoverLayout.placement(
                caret: caretRect,
                editorSize: measuredSize,
                rowCount: linkSuggestions.count
            )
            WikiLinkSuggestionPopover(
                titles: linkSuggestions,
                selectedIndex: boundedLinkSuggestionIndex,
                onPick: pickLinkSuggestion,
                onDismiss: { isSuggestionDismissed = true },
                onHover: { selectedLinkSuggestionIndex = $0 }
            )
            .frame(width: placement.width, height: placement.height)
            .position(x: placement.centerX, y: placement.centerY)
        }
    }

    private func handleWikiLinkKey(_ key: MilkdownWikiLinkKey) {
        guard isLinkSuggestionPopoverVisible, !linkSuggestions.isEmpty else { return }
        switch key {
        case .down:
            selectedLinkSuggestionIndex = (boundedLinkSuggestionIndex + 1) % linkSuggestions.count
        case .up:
            selectedLinkSuggestionIndex = (boundedLinkSuggestionIndex - 1 + linkSuggestions.count) % linkSuggestions.count
        case .confirm:
            pickLinkSuggestion(linkSuggestions[boundedLinkSuggestionIndex])
        case .dismiss:
            isSuggestionDismissed = true
        }
    }

    private func pickLinkSuggestion(_ title: String) {
        guard let query = openLinkQuery else { return }
        commander.perform(.wikiLink(title: title, removeBefore: query.removeBefore, removeAfter: query.removeAfter))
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
        } else if let closeEditor {
            closeEditor()
        } else {
            dismiss()
        }
    }
}

struct WikiLinkPopoverPlacement: Equatable {
    let centerX: CGFloat
    let centerY: CGFloat
    let width: CGFloat
    let height: CGFloat
}

enum WikiLinkPopoverLayout {
    static let rowHeight: CGFloat = 34
    static let headerHeight: CGFloat = 32
    private static let margin: CGFloat = 8
    private static let gap: CGFloat = 6
    private static let preferredWidth: CGFloat = 300

    static func height(rowCount: Int) -> CGFloat {
        4 + headerHeight + 1 + CGFloat(max(rowCount, 1)) * rowHeight + 4
    }

    static func placement(caret: MilkdownCaretRect, editorSize: CGSize, rowCount: Int) -> WikiLinkPopoverPlacement {
        let width = min(preferredWidth, max(120, editorSize.width - margin * 2))
        let height = height(rowCount: rowCount)
        let caretX = CGFloat(caret.x)
        let caretY = CGFloat(caret.y)
        let caretHeight = CGFloat(caret.height)
        let maxX = max(margin, editorSize.width - width - margin)
        let x = min(max(caretX, margin), maxX)

        let belowY = caretY + caretHeight + gap
        let aboveY = caretY - height - gap
        let spaceBelow = editorSize.height - belowY - margin
        let spaceAbove = caretY - gap - margin
        let preferredY = spaceBelow >= height || spaceBelow >= spaceAbove ? belowY : aboveY
        let maxY = max(margin, editorSize.height - height - margin)
        let y = min(max(preferredY, margin), maxY)

        return WikiLinkPopoverPlacement(centerX: x + width / 2, centerY: y + height / 2, width: width, height: height)
    }
}

/// §6.19: popover названий заметок у курсора, пока в тексте набрана незакрытая «[[».
private struct WikiLinkSuggestionPopover: View {
    let titles: [String]
    let selectedIndex: Int
    let onPick: (String) -> Void
    let onDismiss: () -> Void
    let onHover: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: WikiLinkPopoverLayout.headerHeight, height: WikiLinkPopoverLayout.headerHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 8)
            .frame(height: WikiLinkPopoverLayout.headerHeight)

            Divider()

            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Button {
                    onPick(title)
                } label: {
                    HStack {
                        Text(title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: WikiLinkPopoverLayout.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(index == selectedIndex ? Color.accentColor : Color.primary)
                .background(index == selectedIndex ? Color.accentColor.opacity(0.16) : Color.clear)
                .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                .onHover { hovering in
                    if hovering { onHover(index) }
                }
            }
        }
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        // Без явного container identifier проваливается в первый доступный child
        // (кнопку Close), и XCUITest/assistive tech не видят строки подсказок внутри.
        .accessibilityElement(children: .contain)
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
