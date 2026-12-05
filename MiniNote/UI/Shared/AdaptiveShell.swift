//
//  AdaptiveShell.swift
//  MiniNote
//
//  Единственный навигационный корень приложения после логина (§6.12 ТЗ):
//  compact (iPhone) — TabView + push-навигация через NavigationStack.
//  regular (iPad/Mac) — трёхколоночный NavigationSplitView для заметок (сайдбар + список
//  фиксированной ширины + деталь, все видны одновременно, без пуш-навигации между ними —
//  §6.12, M5); категории/профиль остаются двухколоночными (сайдбар + контент).
//  Выбор текущей заметки — локальное состояние хоста (AdaptiveShell), не элемент
//  навигационного стека и не завязка на конкретный маршрут (§6.12).
//

import SwiftUI

enum ShellSection: String, CaseIterable, Identifiable {
    case notes
    case categories
    case profile

    var id: String { rawValue }

    /// LocalizedStringKey, не String: Label(_:systemImage:) локализует title только когда
    /// это литерал (ExpressibleByStringLiteral) — обычный String-параметр в рантайме
    /// попадает на нелокализуемый оверлоад и остаётся непереведённым (проверено на устройстве
    /// с русской локалью — таб-бар не переводился, пока это было String).
    var title: LocalizedStringKey {
        switch self {
        case .notes: "Notes"
        case .categories: "Categories"
        case .profile: "Profile"
        }
    }

    var systemImage: String {
        switch self {
        case .notes: "list.bullet"
        case .categories: "folder"
        case .profile: "person"
        }
    }
}

struct AdaptiveShell: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selection: ShellSection? = .notes
    @State private var selectedNote: Note?

    var body: some View {
        if horizontalSizeClass == .compact {
            CompactShell(selection: $selection, selectedNote: $selectedNote)
        } else {
            RegularShell(selection: $selection, selectedNote: $selectedNote)
        }
    }
}

private struct CompactShell: View {
    @Binding var selection: ShellSection?
    @Binding var selectedNote: Note?
    @State private var isCreatingNote = false
    @State private var editingNote: Note?
    @State private var selectedCategory: Category?
    @State private var isCreatingCategory = false
    /// §6.19: переходы по ссылкам и упоминаниям — path стека «Заметок».
    @State private var linkPath = NavigationPath()

    var body: some View {
        TabView(selection: $selection) {
            ForEach(ShellSection.allCases) { section in
                Group {
                    if section == .notes {
                        NavigationStack(path: $linkPath) {
                            content(for: section)
                                .navigationDestination(for: UUID.self) { id in
                                    // Окружение задаём и у пункта назначения: из внешнего
                                    // .environment оно в pushed-экран не попадает, и переход
                                    // по упоминанию из открытой по ссылке заметки молчал.
                                    LinkedNoteView(id: id)
                                        .environment(\.openNoteLink, { linkPath.append($0) })
                                }
                                .navigationDestination(for: EditNoteRoute.self) { route in
                                    EditNoteDestination(id: route.id)
                                        .environment(\.closeEditor, { if linkPath.count > 0 { linkPath.removeLast() } })
                                }
                        }
                        .environment(\.openNoteLink, { linkPath.append($0) })
                        // Вернулись к списку (path пуст) — выбор снимается, повторный тап по той
                        // же заметке снова откроет её.
                        .onChange(of: linkPath.count) { _, count in
                            if count == 0 { selectedNote = nil }
                        }
                    } else {
                        NavigationStack {
                            content(for: section)
                        }
                    }
                }
                .tabItem {
                    Label(section.title, systemImage: section.systemImage)
                }
                .tag(Optional(section))
            }
        }
    }

    @ViewBuilder
    private func content(for section: ShellSection) -> some View {
        switch section {
        case .notes:
            // Пуш-навигация на iPhone достигается тем же состоянием выбора, что и на iPad/Mac —
            // navigationDestination(item:) пушит, когда selectedNote становится не-nil,
            // и сам обнуляет его при возврате назад.
            NoteList(
                selection: $selectedNote,
                onAddNote: { isCreatingNote = true },
                onEditNote: { editingNote = $0 }
            )
                // Выбор заметки — тоже элемент path, а не navigationDestination(item:): item-пуш
                // SwiftUI держит поверх path-пушей, и просмотр заметки всплывал над только что
                // открытой правкой (кнопка «Изменить» открывала просмотр, правка — под ним).
                .onChange(of: selectedNote) { _, note in
                    if let note { linkPath.append(note.localId) }
                }
                .navigationDestination(isPresented: $isCreatingNote) {
                    NoteEdit(existingNote: nil)
                }
                .navigationDestination(item: $editingNote) { note in
                    NoteEdit(existingNote: note)
                }
        case .categories:
            CategoryListView(
                selection: $selectedCategory,
                onAdd: { isCreatingCategory = true },
                onOpen: { category in
                    NoteFilterStore.show(category: category)
                    selection = .notes
                }
            )
                .navigationDestination(item: $selectedCategory) { category in
                    CategoryEditView(existingCategory: category)
                }
                .navigationDestination(isPresented: $isCreatingCategory) {
                    CategoryEditView(existingCategory: nil)
                }
        case .profile:
            ProfileView()
        }
    }
}

private struct RegularShell: View {
    @Binding var selection: ShellSection?
    @Binding var selectedNote: Note?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Создание новой заметки на iPad/Mac должно показываться в detail-колонке (там же, где
    /// живёт просмотр/правка существующей заметки), а не перекрывать список в средней —
    /// раньше список сам пушил NoteEdit внутри СВОЕГО стека, из-за чего новая заметка
    /// заслоняла список, а старая открытая заметка так и оставалась в detail без изменений.
    @State private var isCreatingNote = false
    /// Правка существующей заметки из свайпа по списку — тоже в detail-колонке.
    @State private var editingNote: Note?
    /// Категории устроены так же, как заметки: список в средней колонке только репортит
    /// выбор, а редактор рисуется в detail-колонке по состоянию и только для раздела
    /// «Категории» — при переходе в «Заметки» detailContent физически перестаёт его строить.
    @State private var selectedCategory: Category?
    @State private var isCreatingCategory = false
    /// §6.19: история переходов по ссылкам в detail-колонке (правая панель не участвует в
    /// навигации). Открытие заметки из списка обнуляет её; «Назад» снимает верхний элемент.
    @State private var linkPath = NavigationPath()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(ShellSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.systemImage).tag(section)
            }
            .listStyle(.sidebar)
            .navigationTitle("MiniNote")
            // Сайдбар узкий и почти фиксированный: при растягивании окна/перетаскивании
            // разделителя ширину должен получать список, а не панель разделов.
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } content: {
            NavigationStack {
                middleContent
            }
            // Один и тот же NavigationStack переживает смену раздела сайдбара (middleContent —
            // switch по selection внутри ОДНОГО NavigationStack, не отдельные стеки на раздел,
            // как на compact width в CompactShell) — любой push внутри него (например,
            // CategoryEditView при выборе категории) не сбрасывается автоматически при смене
            // корневого содержимого на другой раздел. .id(selection) форсирует SwiftUI создать
            // НОВЫЙ NavigationStack при смене раздела — без этого открытая на редактировании
            // категория могла "протечь" и остаться на экране после перехода в Заметки.
            .id(selection)
            // §6.12: фиксированная ширина колонки списка заметок, аналог 360pt на Android.
            .navigationSplitViewColumnWidth(min: 280, ideal: 360, max: 600)
        } detail: {
            NavigationStack(path: $linkPath) {
                detailContent
                    .navigationDestination(for: UUID.self) { id in
                        LinkedNoteView(id: id)
                            .environment(\.openNoteLink, { linkPath.append($0) })
                    }
                    .navigationDestination(for: EditNoteRoute.self) { route in
                                    EditNoteDestination(id: route.id)
                                        .environment(\.closeEditor, { if linkPath.count > 0 { linkPath.removeLast() } })
                                }
            }
            .environment(\.openNoteLink, { linkPath.append($0) })
            // Та же защита для detail-колонки: NoteDetailView пушит NoteEdit через
            // NavigationLink внутри ЭТОГО стека — без сброса по смене заметки/раздела открытая
            // на редактировании ЗАМЕТКА (не только категория) могла бы точно так же "протечь"
            // при выборе другой заметки или переключении раздела.
            .id(detailResetKey)
        }
        // Раньше здесь было .onChange(of: selection), сворачивающее detail-колонку до
        // .doubleColumn для Categories/Profile («третья колонка не нужна, если не заметки») —
        // именно это вызывало реальный баг: после push/pop внутри средней колонки (например,
        // создание категории) NavigationSplitView иногда схлопывался до ПУСТОГО экрана
        // (ни сайдбара, ни контента — только кнопка разворачивания сайдбара), а не просто до
        // двух колонок. Судя по всему, это и есть причина жалобы «категории не работают» —
        // экран выглядел полностью сломанным, хотя данные были на месте. Держим columnVisibility
        // неизменной константой (.all) — пустая третья колонка для Categories/Profile хуже
        // выглядит, но не ломает интерфейс целиком.
        .onChange(of: selectedNote) { _, newValue in
            // Пользователь выбрал существующую заметку в списке, пока в detail-колонке был
            // открыт редактор новой — закрываем редактор, иначе detailContent показывал бы
            // его поверх только что выбранной заметки (isCreatingNote проверяется первым).
            if newValue != nil {
                isCreatingNote = false
            }
            // Выбрали другую заметку — открытая правка прежней закрывается.
            if newValue != editingNote {
                editingNote = nil
            }
        }
        .onChange(of: detailResetKey) { _, _ in
            linkPath = NavigationPath()
        }
        .onChange(of: selection) { _, newValue in
            // Уход из раздела «Категории» закрывает открытый редактор категории целиком —
            // при возврате раздел начинается с чистого состояния, а не с «висящей» правки.
            if newValue != .categories {
                selectedCategory = nil
                isCreatingCategory = false
            }
        }
        .onChange(of: selectedCategory) { _, newValue in
            if newValue != nil {
                isCreatingCategory = false
            }
        }
    }

    /// Ключ для .id() detail-колонки: меняется при смене раздела, при входе/выходе из
    /// создания заметки и при выборе другой заметки — то есть каждый раз, когда логическое
    /// содержимое detail-колонки концептуально другое и любой push внутри её NavigationStack
    /// (правка через NavigationLink в NoteDetailView) должен быть сброшен.
    private var detailResetKey: String {
        switch selection ?? .notes {
        case .notes:
            break
        case .categories:
            if isCreatingCategory { return "category-creating" }
            return "category-\(selectedCategory?.localId.uuidString ?? "empty")"
        case .profile:
            return "section-profile"
        }
        if isCreatingNote { return "creating" }
        if let editingNote { return "editing-\(editingNote.localId.uuidString)" }
        return selectedNote?.localId.uuidString ?? "empty"
    }

    @ViewBuilder
    private var middleContent: some View {
        switch selection ?? .notes {
        case .notes:
            NoteList(selection: $selectedNote, onAddNote: {
                // Сбрасываем текущий выбор синхронно с включением режима создания — иначе на
                // один кадр detailContent мог бы дать неоднозначную картину (одновременно и
                // старая заметка, и новый редактор актуальны по своим условиям).
                selectedNote = nil
                editingNote = nil
                isCreatingNote = true
            }, onEditNote: { note in
                isCreatingNote = false
                selectedNote = note
                editingNote = note
            })
        case .categories:
            CategoryListView(selection: $selectedCategory, onAdd: {
                selectedCategory = nil
                isCreatingCategory = true
            }, onOpen: { category in
                NoteFilterStore.show(category: category)
                selectedNote = nil
                selection = .notes
            })
        case .profile:
            ProfileView()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selection ?? .notes {
        case .notes:
            if isCreatingNote {
                NoteEdit(existingNote: nil) { savedNote in
                    isCreatingNote = false
                    selectedNote = savedNote // после сохранения сразу показываем созданную заметку
                }
            } else if let editingNote {
                NoteEdit(existingNote: editingNote) { saved in
                    self.editingNote = nil
                    if let saved { selectedNote = saved }
                }
            } else if let selectedNote {
                NoteDetailView(note: selectedNote)
            } else {
                ContentUnavailableView(
                    "Select a note",
                    systemImage: "note.text",
                    description: Text("Choose a note from the list to see it here.")
                )
            }
        case .categories:
            if isCreatingCategory {
                CategoryEditView(existingCategory: nil) {
                    isCreatingCategory = false
                }
            } else if let selectedCategory {
                CategoryEditView(existingCategory: selectedCategory) {
                    self.selectedCategory = nil
                }
            } else {
                ContentUnavailableView(
                    "Select a category",
                    systemImage: "folder",
                    description: Text("Choose a category from the list to edit it.")
                )
            }
        case .profile:
            ContentUnavailableView(
                "Select a note",
                systemImage: "note.text",
                description: Text("Choose a note from the list to see it here.")
            )
        }
    }
}

#Preview("Compact") {
    AdaptiveShell()
        .environmentObject(UserData())
        .environment(\.horizontalSizeClass, .compact)
}

#Preview("Regular") {
    AdaptiveShell()
        .environmentObject(UserData())
        .environment(\.horizontalSizeClass, .regular)
}
