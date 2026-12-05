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

/// Комбинируемый фильтр списка (§6.18 v2.1): три независимых измерения — статус, категория,
/// «Избранное» — накладываются одновременно по AND. Сериализуется в строку активных частей
/// через `+` в фиксированном порядке: `status:<apiValue>+category:<localId>+starred`
/// (отсутствующие измерения опускаются; пустая/`all` — всё сброшено).
struct NoteFilter: Equatable {
    var status: String?
    var category: UUID?
    var starred = false

    init() {}

    var isEmpty: Bool { status == nil && category == nil && !starred }

    var rawValue: String {
        if isEmpty { return "all" }
        var parts: [String] = []
        if let status { parts.append("status:\(status)") }
        if let category { parts.append("category:\(category.uuidString)") }
        if starred { parts.append("starred") }
        return parts.joined(separator: "+")
    }

    /// Неизвестные части игнорируются, известные сохраняются.
    init(rawValue: String) {
        self.init()
        guard rawValue != "all" else { return }
        for part in rawValue.split(separator: "+") {
            if part == "starred" {
                starred = true
            } else if part.hasPrefix("status:") {
                let value = String(part.dropFirst(7))
                if statuses.contains(value) { status = value }
            } else if part.hasPrefix("category:"), let id = UUID(uuidString: String(part.dropFirst(9))) {
                category = id
            }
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

    /// Тап по категории в «Категориях»: выставляет измерение категории, остальные измерения
    /// сбрасываются (явный жест «покажи именно эту категорию», §6.18).
    static func show(category: Category) {
        var value = NoteFilter()
        value.category = category.localId
        UserDefaults.standard.set(value.rawValue, forKey: key)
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

    private var statusFilter: String? { filter.status }

    private var categoryFilter: UUID? { filter.category }

    private var categoryFilterLabel: String {
        guard let categoryFilter else { return String(localized: "Category") }
        return categories.first(where: { $0.localId == categoryFilter })?.name ?? String(localized: "Category")
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // «Все» — не измерение, а сброс всей комбинации; подсвечен, когда ничего не активно.
                FilterChip(text: Text("All"), isSelected: filter.isEmpty) {
                    filter = NoteFilter()
                }
                ForEach(statuses, id: \.self) { status in
                    FilterChip(
                        text: Text(statusDisplayName(status)),
                        systemImage: statusSystemImage(status),
                        isSelected: statusFilter == status
                    ) {
                        filter.status = (statusFilter == status) ? nil : status
                    }
                }

                // Нативный pull-down Menu — тот же паттерн, что и в NoteEdit для
                // категории/статуса, вместо отдельного экрана-sheet для простого выбора одного
                // значения из списка.
                Menu {
                    Picker("Category", selection: Binding<UUID?>(
                        get: { categoryFilter },
                        set: { filter.category = $0 }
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

                FilterChip(text: Text("Favorites"), systemImage: "star.fill", isSelected: filter.starred) {
                    filter.starred.toggle()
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
