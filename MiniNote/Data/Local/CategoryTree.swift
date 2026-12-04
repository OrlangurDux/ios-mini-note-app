//
//  CategoryTree.swift
//  MiniNote
//
//  §6.6: иерархия через parent_id, индентация по глубине в списке и в пикере; пикер родителя
//  исключает саму категорию и всех её потомков (защита от циклов).
//

import Foundation

struct CategoryTreeNode: Identifiable {
    let category: Category
    let depth: Int
    var id: UUID { category.localId }
}

enum CategoryTree {
    /// Плоский список в порядке обхода в глубину — для отображения с отступами.
    static func flattened(_ categories: [Category]) -> [CategoryTreeNode] {
        var result: [CategoryTreeNode] = []
        let byParent = Dictionary(grouping: categories, by: { $0.parentLocalId })
        // §6.6: цикл в данных (битая синхронизация, правка в обход пикера) не должен вешать
        // обход — повторно посещённую категорию пропускаем.
        var visited: Set<UUID> = []

        func visit(parentId: UUID?, depth: Int) {
            let children = (byParent[parentId] ?? []).sorted { $0.sort < $1.sort }
            for child in children where !visited.contains(child.localId) {
                visited.insert(child.localId)
                result.append(CategoryTreeNode(category: child, depth: depth))
                visit(parentId: child.localId, depth: depth + 1)
            }
        }

        visit(parentId: nil, depth: 0)
        return result
    }

    /// Категории, допустимые как родитель для `excluding` — сама категория и все её потомки
    /// исключены (иначе цикл в дереве).
    static func validParentOptions(excluding categoryId: UUID?, in categories: [Category]) -> [CategoryTreeNode] {
        guard let categoryId else { return flattened(categories) }

        var excluded: Set<UUID> = [categoryId]
        var changed = true
        while changed {
            changed = false
            for category in categories where !excluded.contains(category.localId) {
                if let parentId = category.parentLocalId, excluded.contains(parentId) {
                    excluded.insert(category.localId)
                    changed = true
                }
            }
        }

        return flattened(categories.filter { !excluded.contains($0.localId) })
    }

    /// id категории и всех её потомков — для фильтра «включая вложенные» (§6.6).
    static func idsIncludingDescendants(of categoryId: UUID, in categories: [Category]) -> Set<UUID> {
        var result: Set<UUID> = [categoryId]
        var changed = true
        while changed {
            changed = false
            for category in categories {
                if let parentId = category.parentLocalId, result.contains(parentId), !result.contains(category.localId) {
                    result.insert(category.localId)
                    changed = true
                }
            }
        }
        return result
    }
}
