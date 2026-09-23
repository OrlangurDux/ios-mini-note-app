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

    var body: some View {
        TabView(selection: $selection) {
            ForEach(ShellSection.allCases) { section in
                NavigationStack {
                    content(for: section)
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
            NoteList(selection: $selectedNote)
                .navigationDestination(item: $selectedNote) { note in
                    NoteDetailView(note: note)
                }
        case .categories:
            CategoryListView()
        case .profile:
            ProfileView()
        }
    }
}

private struct RegularShell: View {
    @Binding var selection: ShellSection?
    @Binding var selectedNote: Note?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(ShellSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.systemImage).tag(section)
            }
            .listStyle(.sidebar)
            .navigationTitle("MiniNote")
        } content: {
            NavigationStack {
                middleContent
            }
            // §6.12: фиксированная ширина колонки списка заметок, аналог 360pt на Android.
            .navigationSplitViewColumnWidth(360)
        } detail: {
            NavigationStack {
                detailContent
            }
        }
        .onChange(of: selection) { _, newValue in
            // Третья колонка нужна только для заметок — для категорий/профиля сворачиваем её,
            // чтобы не показывать постоянно пустую панель.
            columnVisibility = (newValue ?? .notes) == .notes ? .all : .doubleColumn
        }
    }

    @ViewBuilder
    private var middleContent: some View {
        switch selection ?? .notes {
        case .notes:
            NoteList(selection: $selectedNote)
        case .categories:
            CategoryListView()
        case .profile:
            ProfileView()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        if (selection ?? .notes) == .notes {
            if let selectedNote {
                NoteDetailView(note: selectedNote)
            } else {
                ContentUnavailableView(
                    "Select a note",
                    systemImage: "note.text",
                    description: Text("Choose a note from the list to see it here.")
                )
            }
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
