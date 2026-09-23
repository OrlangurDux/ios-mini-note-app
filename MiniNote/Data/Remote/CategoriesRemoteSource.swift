//
//  CategoriesRemoteSource.swift
//  MiniNote
//
//  Обёртка над /categories на чистых DTO — вызывается только SyncEngine (push) и
//  CategoriesRepository.pull() (M3+). Экраны с M3 сюда напрямую не обращаются.
//

import Foundation

struct CategoriesRemoteSource {
    private let client = APIClient.shared

    func list() async throws -> [CategoryDTO] {
        let response = try await client.send(path: "/api/v1/categories", method: "GET", requiresAuth: true, as: CategoriesList.self)
        guard response.success else {
            throw APIError.server(message: response.error?.message ?? "Could not load categories")
        }
        return response.data.items
    }

    /// Подтверждено curl'ом на живом бэкенде (localhost:9077): POST /categories отдаёт не полную
    /// категорию, а {id, message} — возвращаем только серверный id.
    func create(_ category: CategoryDTO) async throws -> String {
        // §5.3: sort фактически обязателен — CategoryDTO.sort всегда имеет значение (по умолчанию 0).
        let response = try await client.send(
            path: "/api/v1/categories",
            method: "POST",
            formBody: ["name": category.name, "parent_id": category.parent_id, "sort": "\(category.sort)"],
            requiresAuth: true,
            as: CreatedEntityResponse.self
        )
        guard response.success, let id = response.data?.id, !id.isEmpty else {
            throw APIError.server(message: response.error?.message ?? "Category was not created")
        }
        return id
    }

    func update(_ category: CategoryDTO) async throws -> Response {
        // Исправление бага M1-анализа: было /category/{id} (единственное число) — 404 на реальном бэкенде.
        try await client.send(
            path: "/api/v1/categories/\(category.id)",
            method: "PUT",
            formBody: ["name": category.name, "parent_id": category.parent_id, "sort": "\(category.sort)"],
            requiresAuth: true,
            as: Response.self
        )
    }

    func delete(id: String) async throws -> Response {
        try await client.send(path: "/api/v1/categories/\(id)", method: "DELETE", requiresAuth: true, as: Response.self)
    }
}
