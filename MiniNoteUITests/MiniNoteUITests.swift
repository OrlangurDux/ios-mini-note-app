//
//  MiniNoteUITests.swift
//  MiniNoteUITests
//
//  Created by Orlangur on 26.03.2023.
//

import XCTest

final class MiniNoteUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
    }

    /// Сквозной прогон против живого бэкенда (см. итоговое сообщение сессии): настройка
    /// сервера → регистрация → создание заметки → создание категории. Проверяет реальную
    /// сеть, а не только теорию по ТЗ.
    func testEndToEndAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launch()

        // Тест не идемпотентен между запусками на одном симуляторе: сессия из прошлого
        // прогона переживает relaunch (Keychain, ожидаемое поведение приложения) — если уже
        // залогинены, сначала выходим, чтобы гарантированно начать с экрана логина.
        let profileTab = app.tabBars.buttons["Profile"]
        if profileTab.waitForExistence(timeout: 5) {
            profileTab.tap()
            app.buttons["Sign Out"].tap()
        }

        // --- Servers: добавить и активировать локальный dev-сервер ---
        let serversButton = app.buttons["Servers"]
        XCTAssertTrue(serversButton.waitForExistence(timeout: 10), "Login screen with Servers button should appear")
        serversButton.tap()

        let addServerButton = app.buttons["Add server"]
        XCTAssertTrue(addServerButton.waitForExistence(timeout: 5))
        addServerButton.tap()

        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Local")

        let addressField = app.textFields["Address (https://…)"]
        addressField.tap()
        addressField.typeText("http://localhost:9077")

        app.buttons["Save"].tap()

        // .firstMatch: реран на том же симуляторе может оставить несколько строк "Local"
        // от прошлых прогонов (Servers не чистятся логаутом, §6.10) — это ожидаемо для теста.
        let localServerRow = app.staticTexts["Local"].firstMatch
        XCTAssertTrue(localServerRow.waitForExistence(timeout: 5))
        localServerRow.tap()

        app.navigationBars.buttons.element(boundBy: 0).tap() // back to login

        // --- Sign Up ---
        let signUpLink = app.buttons["Sign Up"]
        XCTAssertTrue(signUpLink.waitForExistence(timeout: 5))
        signUpLink.tap()

        let email = "uitest_\(Int(Date().timeIntervalSince1970))@example.com"
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        emailField.tap()
        emailField.typeText(email)

        let passwordField = app.secureTextFields["Password"]
        passwordField.tap()
        passwordField.typeText("TestPass1234")

        let confirmField = app.secureTextFields["Confirm password"]
        confirmField.tap()
        confirmField.typeText("TestPass1234")

        app.buttons["Register"].tap()

        // --- Notes list should appear after successful register+auto-login ---
        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15), "Should land on Notes list after registration")

        // --- Create a note ---
        addNoteButton.tap()
        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("UI Test Note")

        app.buttons["Save"].tap()

        let noteRow = app.staticTexts["UI Test Note"].firstMatch
        XCTAssertTrue(noteRow.waitForExistence(timeout: 10), "Created note should appear in the list")

        // --- Create a category (same CreatedEntityResponse decode path, different entity) ---
        app.tabBars.buttons["Categories"].tap()
        let addCategoryButton = app.buttons["Add category"]
        XCTAssertTrue(addCategoryButton.waitForExistence(timeout: 5))
        addCategoryButton.tap()

        let categoryNameField = app.textFields["Name"]
        XCTAssertTrue(categoryNameField.waitForExistence(timeout: 5))
        categoryNameField.tap()
        categoryNameField.typeText("Work")

        app.buttons["Save"].tap()

        let categoryRow = app.staticTexts["Work"].firstMatch
        XCTAssertTrue(categoryRow.waitForExistence(timeout: 10), "Created category should appear in the list")

        // Дать оппортунистическому SyncEngine время дотолкать CREATE на сервер.
        Thread.sleep(forTimeInterval: 4)
    }

    /// M7, против живого бэкенда (§6.8 избранное-через-сверку, §7.3 конфликт-детект).
    /// Регистрирует свежего пользователя, создаёт заметку, ставит избранное через свайп и
    /// проверяет РЕАЛЬНЫМ curl-эквивалентом (URLSession из теста), что PUT /notes/favorite
    /// действительно долетел до сервера. Затем имитирует параллельную правку с другого
    /// устройства прямым PUT в обход приложения, редактирует ту же заметку в приложении и
    /// проверяет, что SyncEngine обнаруживает конфликт (баннер "Keep mine"/"Use server
    /// version" в детали) вместо того, чтобы молча затереть чужую правку.
    func testFavoriteAndConflictAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launch()

        let profileTab = app.tabBars.buttons["Profile"]
        if profileTab.waitForExistence(timeout: 5) {
            profileTab.tap()
            app.buttons["Sign Out"].tap()
        }

        let serversButton = app.buttons["Servers"]
        XCTAssertTrue(serversButton.waitForExistence(timeout: 10))
        serversButton.tap()

        let localServerRow = app.staticTexts["Local"].firstMatch
        if localServerRow.waitForExistence(timeout: 3) {
            localServerRow.tap()
        } else {
            app.buttons["Add server"].tap()
            let nameField = app.textFields["Name"]
            XCTAssertTrue(nameField.waitForExistence(timeout: 5))
            nameField.tap()
            nameField.typeText("Local")
            app.textFields["Address (https://…)"].tap()
            app.textFields["Address (https://…)"].typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_fav_\(Int(Date().timeIntervalSince1970))@example.com"
        let password = "TestPass1234"

        app.buttons["Sign Up"].tap()
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        emailField.tap()
        emailField.typeText(email)
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText(password)
        app.secureTextFields["Confirm password"].tap()
        app.secureTextFields["Confirm password"].typeText(password)
        app.buttons["Register"].tap()

        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))

        let originalTitle = "Conflict Test Note"
        addNoteButton.tap()
        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText(originalTitle)
        app.buttons["Save"].tap()

        let noteRow = app.staticTexts[originalTitle].firstMatch
        XCTAssertTrue(noteRow.waitForExistence(timeout: 10))

        // Дать оппортунистическому SyncEngine время создать заметку на сервере (нужен serverId
        // и до избранного, и до конфликт-чека).
        Thread.sleep(forTimeInterval: 4)

        // --- §6.8: избранное через свайп-действие (leading edge) ---
        noteRow.swipeRight()
        let starButton = app.buttons["Star"]
        XCTAssertTrue(starButton.waitForExistence(timeout: 5), "Star swipe action should appear")
        starButton.tap()

        // Дать FavoriteReconciler'у цикл на отправку toggle-вызова.
        Thread.sleep(forTimeInterval: 4)

        let token = try LiveBackend.login(email: email, password: password)
        guard let serverId = try LiveBackend.findNoteId(titled: originalTitle, token: token) else {
            XCTFail("Note should exist on the server after sync")
            return
        }

        let afterFavoriteToggle = try LiveBackend.getNote(id: serverId, token: token)
        XCTAssertEqual(afterFavoriteToggle.favorite, true, "Server should reflect the favorite toggle sent by FavoriteReconciler")

        // --- §7.3: имитируем параллельную правку с другого устройства напрямую через API,
        // в обход приложения — это единственный способ создать реальное расхождение updated_at
        // для конфликт-чека, а не полагаться на теорию из ТЗ.
        try LiveBackend.updateNote(id: serverId, title: "Externally Edited Title", body: "Externally edited body", status: "draft", token: token)

        // --- Правим ту же заметку в приложении — SyncEngine должен обнаружить расхождение
        // updated_at перед отправкой PUT и НЕ затереть внешнюю правку.
        noteRow.tap()
        app.buttons["Edit"].tap()
        let editTitleField = app.textFields["Title"]
        XCTAssertTrue(editTitleField.waitForExistence(timeout: 5))
        editTitleField.tap()
        if let existing = editTitleField.value as? String {
            let deleteString = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count)
            editTitleField.typeText(deleteString)
        }
        editTitleField.typeText("Locally Edited Title")
        app.buttons["Save"].tap()

        // Дать SyncEngine циклу выполнить GET-конфликт-чек перед PUT.
        Thread.sleep(forTimeInterval: 4)

        // Конфликт должен быть виден в детали заметки как баннер с двумя действиями.
        XCTAssertTrue(app.buttons["Keep mine"].waitForExistence(timeout: 5), "Conflict banner should appear instead of silently overwriting the server edit")
        XCTAssertTrue(app.buttons["Use server version"].exists)

        // «Принять сервер» — локальная версия должна замениться внешней правкой.
        app.buttons["Use server version"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Externally Edited Title"].waitForExistence(timeout: 5))
    }

    /// M8, §6.3: заметка редактируется в нативном layout без Form-строк (заголовок без
    /// рамки, компактные Menu-пикеры вместо строк Form, редактор на всю ширину) — проверяем,
    /// что ключевые элементы этого layout'а действительно на экране, а не просто компилируются.
    func testNoteEditorNativeLayoutAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launch()

        let profileTab = app.tabBars.buttons["Profile"]
        if profileTab.waitForExistence(timeout: 5) {
            profileTab.tap()
            app.buttons["Sign Out"].tap()
        }

        let serversButton = app.buttons["Servers"]
        XCTAssertTrue(serversButton.waitForExistence(timeout: 10))
        serversButton.tap()
        let localServerRow = app.staticTexts["Local"].firstMatch
        if localServerRow.waitForExistence(timeout: 3) {
            localServerRow.tap()
        } else {
            app.buttons["Add server"].tap()
            app.textFields["Name"].tap()
            app.textFields["Name"].typeText("Local")
            app.textFields["Address (https://…)"].tap()
            app.textFields["Address (https://…)"].typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_editor_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("TestPass1234")
        app.secureTextFields["Confirm password"].tap()
        app.secureTextFields["Confirm password"].typeText("TestPass1234")
        app.buttons["Register"].tap()

        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))
        addNoteButton.tap()

        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 5), "Plain title field, no Form section")
        XCTAssertTrue(app.buttons["Category"].waitForExistence(timeout: 3), "Compact category Menu instead of a Form row")
        XCTAssertTrue(app.buttons["Draft"].waitForExistence(timeout: 3), "Compact status Menu instead of a Form row")

        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "NoteEditor-native-layout"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }
}

/// Прямые вызовы живого бэкенда (localhost:9077) из тестового процесса — он выполняется на
/// хост-Mac (не внутри симулятора), сеть общая с симулятором, так что это тот же сервер,
/// с которым разговаривает приложение. Используется, чтобы независимо от приложения
/// подтвердить, что синк реально долетел до сервера (избранное), и чтобы сымитировать
/// параллельную правку с другого устройства (конфликт-детект) — то, что нельзя сделать
/// только через UI одного приложения.
private enum LiveBackend {
    struct NoteJSON: Decodable {
        let id: String
        let title: String
        let favorite: Bool
    }
    private struct ListData: Decodable { let items: [NoteJSON]? }
    private struct ListResponse: Decodable { let success: Bool; let data: ListData }
    private struct SingleResponse: Decodable { let success: Bool; let data: NoteJSON }
    private struct LoginResponse: Decodable { let success: Bool; let access_token: String? }

    static func login(email: String, password: String) throws -> String {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/users/login")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "email=\(email)&password=\(password)".data(using: .utf8)
        let data = try synchronousData(for: request)
        let response = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard response.success, let token = response.access_token else {
            let raw = String(data: data, encoding: .utf8) ?? "<undecodable>"
            throw NSError(domain: "LiveBackend", code: 1, userInfo: [NSLocalizedDescriptionKey: "Login failed: \(raw)"])
        }
        return token
    }

    static func findNoteId(titled title: String, token: String) throws -> String? {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/notes")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try synchronousData(for: request)
        let response = try JSONDecoder().decode(ListResponse.self, from: data)
        return (response.data.items ?? []).first(where: { $0.title == title })?.id
    }

    static func getNote(id: String, token: String) throws -> NoteJSON {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/notes/\(id)")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try synchronousData(for: request)
        return try JSONDecoder().decode(SingleResponse.self, from: data).data
    }

    static func updateNote(id: String, title: String, body: String, status: String, token: String) throws {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/notes/\(id)")!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = "title=\(title)&note=\(body)&category_id=&status=\(status)"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        request.httpBody = encoded.data(using: .utf8)
        _ = try synchronousData(for: request)
    }

    private static func synchronousData(for request: URLRequest) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error>?
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error {
                result = .failure(error)
            } else {
                result = .success(data ?? Data())
            }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        switch result! {
        case .success(let data): return data
        case .failure(let error): throw error
        }
    }
}
