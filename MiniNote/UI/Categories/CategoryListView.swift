//
//  CategoryListView.swift
//  MiniNote
//
//  С M3 — @Query напрямую по SwiftData: список живой, обновляется сам, когда SyncEngine
//  что-то меняет в том же контейнере (пул с сервера, успешная отправка из очереди).
//  С M6 — иерархия через parent_id: индентация по глубине (§6.6).
//  Как и NoteList, сам не пушит: выбор/создание репортит наружу (AdaptiveShell). Раньше строки
//  были NavigationLink — в NavigationSplitView такой линк из колонки контента презентует
//  редактор в detail-колонку, и тот оставался там после перехода в «Заметки».
//

import SwiftUI
import SwiftData

struct CategoryListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<Category> { !$0.pendingDelete }, sort: \Category.sort)
    private var categories: [Category]
    @Binding var selection: Category?
    let onAdd: () -> Void
    /// Тап по строке: показать заметки этой категории (переход в «Заметки» делает AdaptiveShell).
    /// Правка категории — через свайп, она пишет `selection`.
    let onOpen: (Category) -> Void

    private var tree: [CategoryTreeNode] {
        CategoryTree.flattened(categories)
    }

    var body: some View {
        Group {
            if categories.isEmpty {
                ContentUnavailableView(
                    "No categories yet",
                    systemImage: "folder",
                    description: Text("Tap the add button to create your first category.")
                )
            } else {
                List {
                    ForEach(tree) { node in
                        Button {
                            onOpen(node.category)
                        } label: {
                            HStack {
                                Label(node.category.name, systemImage: "folder")
                                    .padding(.leading, CGFloat(node.depth) * 16)
                                Spacer()
                                // Тап открывает заметки категории — стрелка подсказывает переход.
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(selection == node.category ? Color.accentColor.opacity(0.12) : nil)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                delete(node.category)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                selection = node.category
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button {
                                selection = node.category
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                delete(node.category)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .refreshable {
                    await SyncScheduler.shared.syncNow()
                }
            }
        }
        .navigationTitle("Categories")
        #if os(iOS)
        // Инлайн-заголовок на одной линии с кнопкой «добавить» — без пустой зоны большого заголовка.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem {
                Button(action: onAdd) {
                    Label("Add category", systemImage: "folder.badge.plus")
                }
            }
        }
        // См. комментарий в NoteList.swift — синк раньше не запускался при простом открытии
        // экрана, только по логину/сети/ручному pull-to-refresh (плохо обнаружимому на Mac).
        .task {
            SyncScheduler.shared.triggerOpportunistic()
        }
    }

    private func delete(_ category: Category) {
        if selection == category { selection = nil }
        CategoriesRepository(context: modelContext).delete(category)
    }
}

struct CategoryListView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            CategoryListView(selection: .constant(nil), onAdd: {}, onOpen: { _ in })
        }
    }
}
