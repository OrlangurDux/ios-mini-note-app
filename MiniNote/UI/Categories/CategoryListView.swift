//
//  CategoryListView.swift
//  MiniNote
//
//  С M3 — @Query напрямую по SwiftData: список живой, обновляется сам, когда SyncEngine
//  что-то меняет в том же контейнере (пул с сервера, успешная отправка из очереди).
//  С M6 — иерархия через parent_id: индентация по глубине (§6.6).
//

import SwiftUI
import SwiftData

struct CategoryListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<Category> { !$0.pendingDelete }, sort: \Category.sort)
    private var categories: [Category]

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
                        NavigationLink(destination: CategoryEditView(existingCategory: node.category)) {
                            Text(node.category.name)
                                .padding(.leading, CGFloat(node.depth) * 16)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                CategoriesRepository(context: modelContext).delete(node.category)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem {
                NavigationLink(destination: CategoryEditView(existingCategory: nil)) {
                    Label("Add category", systemImage: "folder.badge.plus")
                }
            }
        }
        .refreshable {
            await CategoriesRepository(context: modelContext).pull()
        }
        // См. комментарий в NoteList.swift — синк раньше не запускался при простом открытии
        // экрана, только по логину/сети/ручному pull-to-refresh (плохо обнаружимому на Mac).
        .task {
            SyncScheduler.shared.triggerOpportunistic()
        }
    }
}

struct CategoryListView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            CategoryListView()
        }
    }
}
