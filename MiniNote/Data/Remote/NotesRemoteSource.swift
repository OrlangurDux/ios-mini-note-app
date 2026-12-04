//
//  NotesRemoteSource.swift
//  MiniNote
//
//  Обёртка над /notes на чистых DTO — вызывается только SyncEngine (push) и
//  NotesRepository.pull() (M3+). Экраны с M3 сюда напрямую не обращаются.
//

import Foundation

struct SingleNoteResponse: Codable {
    var success: Bool = false
    var data: NoteDTO?
    var error: RespError?
}

struct NotesRemoteSource {
    private let client = APIClient.shared

    func get(id: String) async throws -> NoteDTO {
        let response = try await client.send(path: "/api/v1/notes/\(id)", method: "GET", requiresAuth: true, as: SingleNoteResponse.self)
        guard response.success, let note = response.data else {
            throw APIError.server(message: response.error?.message ?? "Note not found")
        }
        return note
    }

    func list() async throws -> [NoteDTO] {
        let response = try await client.send(path: "/api/v1/notes", method: "GET", requiresAuth: true, as: Notes.self)
        return response.data.items
    }

    /// §6.4: онлайн-поиск. Тот же конверт ответа, что у list() — items:null при пустом (§5.3)
    /// обрабатывается общей моделью Items.
    func search(query: String) async throws -> [NoteDTO] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let response = try await client.send(path: "/api/v1/notes/search?q=\(encoded)", method: "GET", requiresAuth: true, as: Notes.self)
        return response.data.items
    }

    /// Подтверждено curl'ом на живом бэкенде (localhost:9077): POST /notes отдаёт не полную
    /// заметку, а {id, message} — возвращаем только серверный id, он и нужен вызывающей стороне.
    func create(_ note: NoteDTO) async throws -> String {
        let response = try await client.send(
            path: "/api/v1/notes",
            method: "POST",
            formBody: ["title": note.title, "note": note.note, "category_id": note.category_id, "status": note.status],
            requiresAuth: true,
            as: CreatedEntityResponse.self
        )
        guard response.success, let id = response.data?.id, !id.isEmpty else {
            throw APIError.server(message: response.error?.message ?? "Note was not created")
        }
        return id
    }

    func update(_ note: NoteDTO) async throws -> Response {
        try await client.send(
            path: "/api/v1/notes/\(note.id)",
            method: "PUT",
            formBody: ["title": note.title, "note": note.note, "category_id": note.category_id, "status": note.status],
            requiresAuth: true,
            as: Response.self
        )
    }

    func delete(id: String) async throws -> Response {
        try await client.send(path: "/api/v1/notes/\(id)", method: "DELETE", requiresAuth: true, as: Response.self)
    }

    /// §5.7/§6.8: эндпоинт именно ПЕРЕКЛЮЧАЕТ favorite (не идемпотентен) — подтверждено curl'ом
    /// на живом бэкенде (true→false за один вызов). Не трогает updated_at (проверено тем же
    /// curl'ом), поэтому избранное не путается с детектом конфликтов по содержимому (§7.3).
    func toggleFavorite(id: String) async throws -> Response {
        try await client.send(path: "/api/v1/notes/favorite/\(id)", method: "PUT", requiresAuth: true, as: Response.self)
    }
}
