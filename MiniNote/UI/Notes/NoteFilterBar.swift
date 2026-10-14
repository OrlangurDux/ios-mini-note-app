//
//  NoteFilterBar.swift
//  MiniNote
//
//  §6.5: редизайн фильтров — одна прокручиваемая строка над списком заметок: «Все» + чипы
//  статусов + чип «Категория▾» (нативный Menu с иерархией, включая вложенные — §6.6) +
//  отдельный чип «Избранное» справа.
//

import SwiftUI

private let statuses = ["public", "archive", "draft"]

struct NoteFilterBar: View {
    @Binding var statusFilter: String?
    @Binding var categoryFilter: UUID?
    @Binding var favoritesOnly: Bool
    let categories: [Category]

    private var categoryFilterLabel: String {
        guard let categoryFilter else { return String(localized: "Category") }
        return categories.first(where: { $0.localId == categoryFilter })?.name ?? String(localized: "Category")
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(text: Text("All"), isSelected: statusFilter == nil) {
                    statusFilter = nil
                }
                ForEach(statuses, id: \.self) { status in
                    FilterChip(
                        text: Text(statusDisplayName(status)),
                        systemImage: statusSystemImage(status),
                        isSelected: statusFilter == status
                    ) {
                        statusFilter = (statusFilter == status) ? nil : status
                    }
                }

                // Нативный pull-down Menu — тот же паттерн, что и в NoteEdit для
                // категории/статуса, вместо отдельного экрана-sheet для простого выбора одного
                // значения из списка.
                Menu {
                    Picker("Category", selection: $categoryFilter) {
                        Text("All").tag(UUID?.none)
                        ForEach(CategoryTree.flattened(categories)) { node in
                            Text(String(repeating: "  ", count: node.depth) + node.category.name)
                                .tag(Optional(node.category.localId))
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(categoryFilterLabel)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(categoryFilter != nil ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                    .foregroundStyle(categoryFilter != nil ? .white : .primary)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                FilterChip(text: Text("Favorites"), systemImage: "star.fill", isSelected: favoritesOnly) {
                    favoritesOnly.toggle()
                }
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 8)
    }
}

private struct FilterChip: View {
    let text: Text
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label { text } icon: { Image(systemName: systemImage) }
                } else {
                    text
                }
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
