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

/// Единый активный фильтр списка (§6.18). Сериализуется в строку
/// `all | starred | status:<apiValue> | category:<localId>`.
enum NoteFilter: Equatable {
    case all
    case starred
    case status(String)
    case category(UUID)

    var rawValue: String {
        switch self {
        case .all: "all"
        case .starred: "starred"
        case .status(let value): "status:\(value)"
        case .category(let id): "category:\(id.uuidString)"
        }
    }

    /// Неизвестное или повреждённое значение трактуется как «Все».
    init(rawValue: String) {
        if rawValue == "starred" {
            self = .starred
        } else if rawValue.hasPrefix("status:"), case let value = String(rawValue.dropFirst(7)), statuses.contains(value) {
            self = .status(value)
        } else if rawValue.hasPrefix("category:"), let id = UUID(uuidString: String(rawValue.dropFirst(9))) {
            self = .category(id)
        } else {
            self = .all
        }
    }
}

extension Notification.Name {
    static let miniNoteCategoryFilterOpened = Notification.Name("miniNoteCategoryFilterOpened")
}

/// Фильтр — настройка устройства (@AppStorage), а не @State экрана: «Категории» пишут в ту же
/// настройку, на которую подписан список, и этим же путём фильтр восстанавливается при запуске.
enum NoteFilterStore {
    static let key = "noteFilter"

    /// Тап по категории: фильтр заменяется на неё (прежний статус/«Избранное» сбрасываются).
    static func show(category: Category) {
        UserDefaults.standard.set(NoteFilter.category(category.localId).rawValue, forKey: key)
        NotificationCenter.default.post(name: .miniNoteCategoryFilterOpened, object: nil)
    }

    /// Выход и удаление аккаунта: идентификаторы категорий привязаны к стёртому кэшу.
    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct NoteFilterBar: View {
    @Binding var filter: NoteFilter
    let categories: [Category]

    private var statusFilter: String? {
        if case .status(let value) = filter { value } else { nil }
    }

    private var categoryFilter: UUID? {
        if case .category(let id) = filter { id } else { nil }
    }

    private var categoryFilterLabel: String {
        guard let categoryFilter else { return String(localized: "Category") }
        return categories.first(where: { $0.localId == categoryFilter })?.name ?? String(localized: "Category")
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(text: Text("All"), isSelected: filter == .all) {
                    filter = .all
                }
                ForEach(statuses, id: \.self) { status in
                    FilterChip(
                        text: Text(statusDisplayName(status)),
                        systemImage: statusSystemImage(status),
                        isSelected: statusFilter == status
                    ) {
                        filter = (statusFilter == status) ? .all : .status(status)
                    }
                }

                // Нативный pull-down Menu — тот же паттерн, что и в NoteEdit для
                // категории/статуса, вместо отдельного экрана-sheet для простого выбора одного
                // значения из списка.
                Menu {
                    Picker("Category", selection: Binding<UUID?>(
                        get: { categoryFilter },
                        set: { filter = $0.map(NoteFilter.category) ?? .all }
                    )) {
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
                .id("categoryChip")

                Spacer(minLength: 8)

                FilterChip(text: Text("Favorites"), systemImage: "star.fill", isSelected: filter == .starred) {
                    filter = (filter == .starred) ? .all : .starred
                }
            }
            .padding(.horizontal)
        }
        // §6.18: чип категории стоит ближе к концу ряда и на узком экране уходит за край —
        // при выбранной категории (в т.ч. восстановленной при запуске) ряд сам прокручивается к нему.
        .onAppear { scrollToCategory(proxy) }
        .onChange(of: filter) { _, _ in scrollToCategory(proxy) }
        }
        .padding(.vertical, 8)
    }
}

extension NoteFilterBar {
    fileprivate func scrollToCategory(_ proxy: ScrollViewProxy) {
        guard categoryFilter != nil else { return }
        DispatchQueue.main.async {
            withAnimation { proxy.scrollTo("categoryChip", anchor: .center) }
        }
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
