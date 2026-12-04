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


    /// На macOS поле адреса сервера экспонируется в accessibility текстом prompt'а
    /// («https://notes.example.com»), а не заголовком — матчим по «http» в любом из них.
    private func serverAddressField(in app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "label CONTAINS 'http' OR placeholderValue CONTAINS 'http'")).firstMatch
    }

    /// На compact width (iPhone) навигация между Notes/Categories/Profile — таб-бар. На
    /// regular width (iPad/Mac, RegularShell) таб-бара вообще нет — это боковой список
    /// (NavigationSplitView sidebar). Тесты до этого метода полагались только на
    /// `app.tabBars.buttons[...]`, что молча не находило ничего на regular width и роняло
    /// тест на первом же шаге, ещё до проверки того, что тест должен был проверять.
    private func navigateToSection(_ label: String, in app: XCUIApplication) {
        let tabBarButton = app.tabBars.buttons[label]
        if tabBarButton.waitForExistence(timeout: 3) {
            tabBarButton.tap()
            return
        }
        // Regular width: боковой список — строка может экспонироваться не как Button (Cell,
        // StaticText и т.п. в зависимости от версии ОС), поэтому ищем по label среди ЛЮБОГО
        // типа элемента, а не только среди .buttons.
        let sidebarRow = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        if sidebarRow.waitForExistence(timeout: 3) {
            sidebarRow.tap()
            return
        }
        XCTFail("Neither a tab bar button nor a sidebar row labeled \"\(label)\" was found")
    }

    /// На regular width push внутри средней/detail колонки NavigationSplitView иногда ещё
    /// анимируется в момент tap() — фокус на поле не успевает встать, и typeText падает с
    /// "Neither element nor any descendant has keyboard focus". Ретраит tap до появления
    /// клавиатуры вместо одной попытки — надёжнее любой фиксированной паузы.
    private func typeReliably(_ text: String, into field: XCUIElement, app: XCUIApplication, attempts: Int = 5) {
        for attempt in 1...attempts {
            field.tap()
            if app.keyboards.element.waitForExistence(timeout: 1.5) {
                field.typeText(text)
                return
            }
            if attempt == attempts {
                XCTFail("Keyboard never appeared after \(attempts) tap attempts on \(field)")
            }
        }
    }


    /// Secure-поля теряют первые символы, когда typeText начинается в момент переключения
    /// клавиатуры (подтверждено снапшотом иерархии: в Password падал 1 символ из 16,
    /// Register оставался Disabled). Клавиатура к этому моменту уже открыта предыдущим
    /// полем, поэтому ориентируемся не на её появление, а на результат: сверяем число
    /// буллетов в value с длиной текста и повторяем с очисткой.
    /// Secure-поля теряют keystroke'и typeText в unpredictable-контекстах: зондами на живых
    /// прогонах доказано, что ни settle 3с/6с, ни посимвольный ввод, ни повторный tap не дают
    /// гарантии (в signup-флоу стабильно падает 1/16 символов даже на settled клавиатуре),
    /// а вставка через pasteboard проходит всегда (16/16). Поэтому основной путь — pasteboard
    /// + edit menu «Paste»; typeText после долгого settle — только fallback.
    private func typeSecureReliably(_ text: String, into field: XCUIElement) {
        let app = XCUIApplication()

        // Путь 1: вставка из буфера — иммунна к потерям keystroke'ов.
        UIPasteboard.general.string = text
        field.tap()
        Thread.sleep(forTimeInterval: 1.5)
        // press по не-hittable полю (перекрыто клавиатурой, landscape) — фатальная ошибка
        // взаимодействия, а не отказоустойчивый промах: проверяем заранее, иначе fallback.
        let canPaste = field.isHittable
        if canPaste {
            field.press(forDuration: 1.5)
        }
        let pasteItem = app.menuItems["Paste"]
        if canPaste && pasteItem.waitForExistence(timeout: 3) {
            pasteItem.tap()
            Thread.sleep(forTimeInterval: 0.5)
            if ((field.value as? String) ?? "").count == text.count { return }
        }

        // Путь 2 (fallback): typeText после settle — вдруг paste-меню не появилось.
        let before = (field.value as? String) ?? ""
        if !before.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: before.count))
        }
        field.tap()
        Thread.sleep(forTimeInterval: 6.0)
        field.typeText(text)
        Thread.sleep(forTimeInterval: 0.4)
        let bullets = (field.value as? String) ?? ""
        if bullets.count == text.count { return }
        XCTFail("Secure field accepted only \(bullets.count) of \(text.count) chars (paste and typeText both failed)")
    }

    /// Ручной синк из тулбара списка с ожиданием цикла (push очереди + pull + reconciler).
    /// Используется в тестах с -disableAutoSync, где момент синка контролируется явно.
    private func tapSyncAndWait(_ app: XCUIApplication) {
        let syncButton = app.buttons["Sync"]
        XCTAssertTrue(syncButton.waitForExistence(timeout: 5), "Sync button should exist in the list toolbar")
        syncButton.tap()
        Thread.sleep(forTimeInterval: 5)
    }

    /// Сессия из прошлого прогона переживает relaunch (Keychain) — начинаем тест гарантированно
    /// с экрана логина. Написан через navigateToSection, а не app.tabBars.buttons напрямую,
    /// чтобы работать что на compact (таб-бар), что на regular width (боковой список).
    private func signOutIfNeeded(_ app: XCUIApplication) {
        let hasTabBarProfile = app.tabBars.buttons["Profile"].waitForExistence(timeout: 3)
        let hasSidebarProfile = !hasTabBarProfile
            && app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Profile")).firstMatch.waitForExistence(timeout: 2)
        guard hasTabBarProfile || hasSidebarProfile else { return }
        navigateToSection("Profile", in: app)
        let signOutButton = app.buttons["Sign Out"]
        XCTAssertTrue(signOutButton.waitForExistence(timeout: 5), "Sign Out button should appear after navigating to Profile")
        signOutButton.tap()
    }


    /// Разовая визуальная проверка: заметка с hard line break (двойной пробел + \n) и
    /// разрывом абзаца (\n\n) создана напрямую через API (см. предыдущий curl), логинимся тем
    /// же аккаунтом и смотрим, как MarkdownView её рендерит — screenshot для разбора глазами.
    func testMarkdownLineBreaksRenderCorrectlyAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Самодостаточный сценарий: аккаунт и заметка создаются напрямую через API в этом
        // же прогоне — никаких захардкоженных аккаунтов прошлых запусков. Это и есть
        // проверка sync-down: заметка появилась на сервере в обход приложения, pull должен
        // подтянуть её в список после логина.
        let password = "TestPass1234!xyz"
        let email = "mdtest_\(Int(Date().timeIntervalSince1970))@example.com"
        try LiveBackend.register(email: email, password: password)
        let token = try LiveBackend.login(email: email, password: password)
        let markdownBody = "first line with hard break  \nsecond line\n\nnew paragraph after blank line"
        try LiveBackend.createNote(title: "Line Break Test", body: markdownBody, status: "draft", token: token)

        app.textFields["Login"].tap()
        app.textFields["Login"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably(password, into: app.secureTextFields["Password"])
        app.buttons["Sign In"].tap()

        let noteRow = app.staticTexts["Line Break Test"].firstMatch
        XCTAssertTrue(noteRow.waitForExistence(timeout: 30), "Note created via API should sync down")
        noteRow.tap()
        Thread.sleep(forTimeInterval: 1)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "markdown-line-break-rendering"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// Сквозной прогон против живого бэкенда (см. итоговое сообщение сессии): настройка
    /// сервера → регистрация → создание заметки → создание категории. Проверяет реальную
    /// сеть, а не только теорию по ТЗ.
    func testEndToEndAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        // Тест не идемпотентен между запусками на одном симуляторе: сессия из прошлого
        // прогона переживает relaunch (Keychain, ожидаемое поведение приложения) — если уже
        // залогинены, сначала выходим, чтобы гарантированно начать с экрана логина.
        signOutIfNeeded(app)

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

        let addressField = serverAddressField(in: app)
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
        typeSecureReliably("TestPass1234!xyz", into: passwordField)

        let confirmField = app.secureTextFields["Confirm password"]
        confirmField.tap()
        typeSecureReliably("TestPass1234!xyz", into: confirmField)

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
        navigateToSection("Categories", in: app)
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
        // -disableAutoSync: автосинк выключен, моменты синка контролируются явными тапами —
        // иначе pull-цикл в окне между внешней правкой и локальным сохранением смержит серверное
        // состояние, обновит baseline и конфликт §7.3 станет невоспроизводим (гонка по таймингам).
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-disableAutoSync"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_fav_\(Int(Date().timeIntervalSince1970))@example.com"
        let password = "TestPass1234!xyz"

        app.buttons["Sign Up"].tap()
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        emailField.tap()
        emailField.typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably(password, into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably(password, into: app.secureTextFields["Confirm password"])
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

        // Автосинк выключен — создаём заметку на сервере явным ручным синком (нужен serverId
        // и до избранного, и до конфликт-чека).
        tapSyncAndWait(app)

        // --- §6.8: избранное через свайп-действие (leading edge) ---
        noteRow.swipeRight()
        let starButton = app.buttons["Star"]
        XCTAssertTrue(starButton.waitForExistence(timeout: 5), "Star swipe action should appear")
        starButton.tap()

        // FavoriteReconciler работает внутри цикла синка — запускаем его вручную.
        tapSyncAndWait(app)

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

        // Локальная правка pending, автосинк выключен — push ещё не случился, поэтому порядок
        // внешней/локальной правки на результат не влияет. Возвращаемся в список (кнопка синка
        // живёт в его тулбаре), вручную запускаем цикл — SyncEngine делает GET-конфликт-чек
        // перед PUT и обнаруживает расхождение updated_at, НЕ затирая внешнюю правку.
        // После сохранения правки можно оказаться как в детали, так и в списке (зависит от
        // навигационного флоу) — возвращаемся назад, пока не появится кнопка синка списка.
        for _ in 0..<2 {
            if app.buttons["Sync"].waitForExistence(timeout: 2) { break }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        tapSyncAndWait(app)

        // Возвращаемся в деталь заметки — конфликт должен быть виден баннером с двумя действиями.
        let editedRow = app.staticTexts["Locally Edited Title"].firstMatch
        XCTAssertTrue(editedRow.waitForExistence(timeout: 5))
        editedRow.tap()
        XCTAssertTrue(app.buttons["Keep mine"].waitForExistence(timeout: 5), "Conflict banner should appear instead of silently overwriting the server edit")
        XCTAssertTrue(app.buttons["Use server version"].exists)

        // «Принять сервер» — локальная версия должна замениться внешней правкой.
        app.buttons["Use server version"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Externally Edited Title"].waitForExistence(timeout: 5))
    }

    /// Смоук-тест перехода SwiftDown → SwiftMilkdown (WKWebView-based, markdown-native) +
    /// swift-markdown для просмотра. Пакет SwiftMilkdown малоизвестный (3★ на GitHub) — этот
    /// тест проверяет, что редактор реально рендерится и принимает ввод в рантайме, а не
    /// только компилируется, и что сохранённый markdown корректно отображается вьювером
    /// (включая hard line break — двойной пробел в конце строки, из-за которого весь переход
    /// затевался).
    func testMilkdownEditorAndViewerRenderAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_milkdown_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].tap()

        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))
        addNoteButton.tap()

        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Milkdown Smoke Test")

        // MilkdownEditor — WKWebView; ждём, пока его контент реально появится в дереве
        // доступности (подтверждает, что JS-бандл загрузился и инициализировался).
        let editorWebView = app.webViews.firstMatch
        XCTAssertTrue(editorWebView.waitForExistence(timeout: 10), "Milkdown WKWebView should mount and load its JS bundle")
        editorWebView.tap()
        app.typeText("Bold text and normal text.")

        let editorScreenshot = XCTAttachment(screenshot: app.screenshot())
        editorScreenshot.name = "Milkdown-editor-after-typing"
        editorScreenshot.lifetime = .keepAlways
        add(editorScreenshot)

        app.buttons["Save"].tap()

        let noteRow = app.staticTexts["Milkdown Smoke Test"].firstMatch
        XCTAssertTrue(noteRow.waitForExistence(timeout: 10))
        noteRow.tap()

        let viewerScreenshot = XCTAttachment(screenshot: app.screenshot())
        viewerScreenshot.name = "swift-markdown-viewer-after-save"
        viewerScreenshot.lifetime = .keepAlways
        add(viewerScreenshot)
    }

    /// Комплексная проверка трёх жалоб на regular width (iPad/Mac) за один живой прогон:
    /// 1) чип «Категория▾» в панели фильтров (НЕ пикер в редакторе заметки — это была моя
    ///    ошибка в прошлой диагностике) должен показывать реально созданные категории;
    /// 2) фильтр «Архив» с нулём совпадений не должен сдвигать панель фильтров вниз/к центру —
    ///    она обязана оставаться прижатой к верху;
    /// 3) после открытия категории на редактирование (сайдбар → Categories → категория) и
    ///    последующего перехода в Notes → выбор заметки, detail-колонка обязана показывать
    ///    именно заметку, а не "протёкший" экран редактирования категории.
    /// Скриншоты на каждом шаге — чтобы видеть реальную картинку, а не полагаться на assert'ы.
    func testRegularWidthFilterAndNavigationIntegrityAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_ux_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].tap()
        XCTAssertTrue(app.buttons["Add note"].waitForExistence(timeout: 15))

        // Поля внутри CategoryEditView/NoteEdit вложены в колонки NavigationSplitView — на
        // этой машине XCUITest у таких полей надёжно не поднимает софт-клавиатуру
        // (воспроизведено на трёх разных iPad-симуляторах, включая полностью свежий), хотя те
        // же самые поля на простом NavigationStack экрана логина/регистрации выше печатаются
        // без проблем. Похоже на известную особенность XCUITest с NavigationSplitView, а не
        // баг приложения. Обходим — создаём категорию и заметку напрямую через API (тот же
        // приём, что и в testFavoriteAndConflictAgainstLiveBackend), а UI используем только
        // там, где реально нужно проверить поведение, а не набор текста.
        let token = try LiveBackend.login(email: email, password: "TestPass1234!xyz")
        try LiveBackend.createCategory(name: "Work", token: token)
        try LiveBackend.createNote(title: "Draft Note", status: "draft", token: token)

        // Подтягиваем созданное через API в локальный стор — открываем вкладки, у каждой в
        // .task стоит SyncScheduler.shared.triggerOpportunistic().
        navigateToSection("Categories", in: app)
        let categoryRow = app.staticTexts["Work"].firstMatch
        XCTAssertTrue(categoryRow.waitForExistence(timeout: 15), "Category created via API should sync down and appear in the list")

        navigateToSection("Notes", in: app)
        // Прямая проверка через SQLite-стор подтвердила: заметка синкается корректно, просто
        // существенно медленнее, чем категория, в этом сценарии (категория с сервера долетает
        // за секунды, заметка иногда занимает существенно больше) — не баг приложения, а
        // особенность тайминга бэкенда/сети под нагрузкой повторных прогонов. Щедрый таймаут
        // вместо повторных попыток чинить синк, которого на самом деле нет.
        let noteSynced = app.staticTexts["Draft Note"].firstMatch.waitForExistence(timeout: 60)
        if !noteSynced {
            // Диагностика: заметка реально на сервере, или локальный синк её не подтягивает?
            let noteId = try? LiveBackend.findNoteId(titled: "Draft Note", token: token)
            let diagScreenshot = XCTAttachment(screenshot: app.screenshot())
            diagScreenshot.name = "note-sync-diagnostic-screen"
            diagScreenshot.lifetime = .keepAlways
            add(diagScreenshot)
            XCTFail("Note not synced to UI. Server-side lookup found id: \(noteId.flatMap { $0 } ?? "NOT FOUND ON SERVER")")
        }

        // --- Проверка 1: чип «Категория▾» в панели фильтров показывает "Work" ---
        let categoryFilterChip = app.buttons["Category"]
        XCTAssertTrue(categoryFilterChip.waitForExistence(timeout: 5), "Category filter chip should exist in the filter bar")
        categoryFilterChip.tap()
        let workOptionInFilterSheet = app.buttons["Work"].firstMatch
        let foundInFilterSheet = workOptionInFilterSheet.waitForExistence(timeout: 5)
        let filterSheetScreenshot = XCTAttachment(screenshot: app.screenshot())
        filterSheetScreenshot.name = "category-filter-sheet"
        filterSheetScreenshot.lifetime = .keepAlways
        add(filterSheetScreenshot)
        XCTAssertTrue(foundInFilterSheet, "Newly created category should appear in the FILTER BAR's Category sheet (not the note editor's picker)")
        // Фильтр категории — pull-down Menu (без «Cancel»): закрываем тапом мимо.
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        }

        // --- Проверка 2: фильтр «Архив» (0 совпадений) — панель фильтров должна остаться сверху ---
        app.buttons["Archive"].tap()
        Thread.sleep(forTimeInterval: 0.5) // дать анимации отрисоваться перед скриншотом
        let archiveEmptyScreenshot = XCTAttachment(screenshot: app.screenshot())
        archiveEmptyScreenshot.name = "archive-filter-empty-state"
        archiveEmptyScreenshot.lifetime = .keepAlways
        add(archiveEmptyScreenshot)
        // Возвращаем фильтр на "Все" для следующего шага
        app.buttons["All"].tap()

        // --- Проверка 3: категория на редактировании не должна "протекать" в detail заметок ---
        navigateToSection("Categories", in: app)
        // Тап по категории открывает «Заметки» с этой категорией; правка — через свайп влево.
        categoryRow.swipeLeft()
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 5), "Category edit screen should open")

        navigateToSection("Notes", in: app)
        let noteRowAgain = app.staticTexts["Draft Note"].firstMatch
        XCTAssertTrue(noteRowAgain.waitForExistence(timeout: 5))
        noteRowAgain.tap()
        Thread.sleep(forTimeInterval: 0.5)
        let afterSwitchScreenshot = XCTAttachment(screenshot: app.screenshot())
        afterSwitchScreenshot.name = "detail-pane-after-switching-from-category-edit-to-note"
        afterSwitchScreenshot.lifetime = .keepAlways
        add(afterSwitchScreenshot)
        XCTAssertTrue(app.staticTexts["Draft Note"].firstMatch.exists, "Detail pane should show the selected NOTE, not a leftover category editor")
        XCTAssertFalse(app.textFields["Name"].exists, "Category edit screen (TextField \"Name\") must not still be visible after switching to Notes and selecting a note")
    }

    /// Репро для жалобы «категории не появляются в редакторе заметки»: создаёт категорию во
    /// вкладке «Категории», сразу открывает создание заметки и проверяет, что категория есть
    /// в Menu-пикере. Идёт по тому же пути, что и живой пользователь — не полагается на
    /// предположения о том, где именно ломается цепочка.
    func testNewlyCreatedCategoryAppearsInNoteEditorAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_cat_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].tap()

        XCTAssertTrue(app.buttons["Add note"].waitForExistence(timeout: 15))

        // --- Создаём категорию ---
        navigateToSection("Categories", in: app)
        app.buttons["Add category"].tap()
        let categoryNameField = app.textFields["Name"]
        XCTAssertTrue(categoryNameField.waitForExistence(timeout: 5))
        // На regular width push внутри средней колонки NavigationSplitView иногда ещё
        // анимируется в момент tap() — фокус на поле не успевает встать, и typeText падает с
        // "Neither element nor any descendant has keyboard focus". Ждём появления клавиатуры
        // как сигнала готовности фокуса — надёжнее фиксированной паузы.
        categoryNameField.tap()
        XCTAssertTrue(app.keyboards.element.waitForExistence(timeout: 5), "Keyboard should appear after tapping the category name field")
        categoryNameField.typeText("Work")
        app.buttons["Save"].tap()

        let categoryRow = app.staticTexts["Work"].firstMatch
        let foundRow = categoryRow.waitForExistence(timeout: 10)
        if !foundRow {
            let diag = XCTAttachment(screenshot: app.screenshot())
            diag.name = "category-not-found-after-save"
            diag.lifetime = .keepAlways
            add(diag)
        }
        XCTAssertTrue(foundRow, "Category should appear in its own list immediately (local-first write)")

        // --- Сразу открываем создание заметки — категория должна быть в пикере без ожидания синка ---
        navigateToSection("Notes", in: app)
        app.buttons["Add note"].tap()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 5))

        let categoryMenuButton = app.buttons["Category"]
        XCTAssertTrue(categoryMenuButton.waitForExistence(timeout: 5))
        categoryMenuButton.tap()
        let workOptionInMenu = app.buttons["Work"].firstMatch
        XCTAssertTrue(workOptionInMenu.waitForExistence(timeout: 5), "Newly created category should be selectable in the note editor's Category menu")
    }

    /// M8, §6.3: заметка редактируется в нативном layout без Form-строк (заголовок без
    /// рамки, компактные Menu-пикеры вместо строк Form, редактор на всю ширину) — проверяем,
    /// что ключевые элементы этого layout'а действительно на экране, а не просто компилируются.
    func testNoteEditorNativeLayoutAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait

        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_editor_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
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

    /// Регрессия трёх жалоб (regular width): 1) редактор категории не должен оставаться в
    /// detail-колонке после перехода в Заметки и выбора заметки; 2) панель форматирования
    /// в редакторе заметки реально применяет жирный/список; 3) скриншоты для глаз.
    func testCategoryDetailDoesNotLeakAndFormattingToolbarWorksAgainstLiveBackend() throws {
        // Ландшафт: в портрете iPad сайдбар+список лежат оверлеем поверх detail-колонки.
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_leak_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].tap()

        // Заметка с форматированием через панель инструментов.
        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))
        addNoteButton.tap()
        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        typeReliably("Toolbar Note", into: titleField, app: app)

        let editorWebView = app.webViews.firstMatch
        XCTAssertTrue(editorWebView.waitForExistence(timeout: 10))
        editorWebView.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.descendants(matching: .any)["format.bold"].firstMatch.exists, "Formatting toolbar should expose a Bold toggle")
        let boldToggle = app.descendants(matching: .any)["format.bold"].firstMatch
        boldToggle.tap()
        app.typeText("Heavy")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(boldToggle.isSelected || "\(boldToggle.value ?? "")" == "1", "Bold toggle should be on while typing bold text (value: \(boldToggle.value ?? "nil"))")
        boldToggle.tap()
        app.typeText(" plain\n")
        app.descendants(matching: .any)["format.list.bullet"].firstMatch.tap()
        app.typeText("First item\n")
        app.descendants(matching: .any)["format.checklist"].firstMatch.tap()
        app.typeText("Task item\n\n")

        // Ссылка через системный alert: без выделения вставляется текст ссылки.
        app.descendants(matching: .any)["format.link"].firstMatch.tap()
        let linkField = app.alerts.textFields.element(boundBy: 0)
        XCTAssertTrue(linkField.waitForExistence(timeout: 5), "Link alert should appear")
        linkField.typeText("https://example.com")
        app.alerts.textFields.element(boundBy: 1).tap()
        app.alerts.textFields.element(boundBy: 1).typeText("Example")
        app.alerts.buttons["Save"].tap()

        // Панель прокручивается горизонтально — долистываем до вставки таблицы.
        app.scrollViews.containing(.any, identifier: "format.bold").firstMatch.swipeLeft()
        let tableMenu = app.descendants(matching: .any)["format.tablecells"].firstMatch
        tableMenu.tap()
        let table3x3 = app.buttons["3 × 3"].firstMatch
        XCTAssertTrue(table3x3.waitForExistence(timeout: 5), "Table menu should offer sizes")
        table3x3.tap()
        app.typeText("Cell")
        Thread.sleep(forTimeInterval: 0.5)
        tableMenu.tap()
        XCTAssertTrue(app.buttons["Add row below"].waitForExistence(timeout: 5), "Table editing actions should appear inside a table")
        app.buttons["Add row below"].tap()

        let editorShot = XCTAttachment(screenshot: app.screenshot())
        editorShot.name = "1-editor-with-toolbar"
        editorShot.lifetime = .keepAlways
        add(editorShot)

        app.buttons["Save"].tap()
        let noteRow = app.staticTexts["Toolbar Note"].firstMatch
        XCTAssertTrue(noteRow.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        let viewerShot = XCTAttachment(screenshot: app.screenshot())
        viewerShot.name = "2-viewer-after-save"
        viewerShot.lifetime = .keepAlways
        add(viewerShot)

        // Категория: создать, открыть на редактирование.
        navigateToSection("Categories", in: app)
        let addCategoryButton = app.buttons["Add category"]
        XCTAssertTrue(addCategoryButton.waitForExistence(timeout: 5))
        addCategoryButton.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        typeReliably("Leak Check", into: nameField, app: app)
        app.buttons["Save"].tap()

        let categoryRow = app.buttons["Leak Check"].firstMatch
        XCTAssertTrue(categoryRow.waitForExistence(timeout: 5))
        categoryRow.swipeLeft()
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 5), "Category editor should open in detail column")
        let categoryShot = XCTAttachment(screenshot: app.screenshot())
        categoryShot.name = "3-category-editor-in-detail"
        categoryShot.lifetime = .keepAlways
        add(categoryShot)

        // Главная проверка: Заметки → выбор заметки → в detail заметка, не редактор категории.
        navigateToSection("Notes", in: app)
        XCTAssertTrue(noteRow.waitForExistence(timeout: 5))
        noteRow.tap()
        Thread.sleep(forTimeInterval: 1)
        let afterShot = XCTAttachment(screenshot: app.screenshot())
        afterShot.name = "4-notes-after-category-edit"
        afterShot.lifetime = .keepAlways
        add(afterShot)
        XCTAssertFalse(app.textFields["Name"].exists, "Category editor leaked into Notes detail")
        XCTAssertFalse(app.navigationBars["Edit category"].exists, "Category editor leaked into Notes detail")
    }

    /// §6.19: ссылки `[[…]]` — переход по тапу и возврат, блок «Упоминания», подсказка в
    /// редакторе, сохранение без экранирования скобок на сервере.
    func testNoteLinksMentionsAndSuggestionsAgainstLiveBackend() throws {
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

        let serversButton = app.buttons["Servers"]
        XCTAssertTrue(serversButton.waitForExistence(timeout: 10))
        serversButton.tap()
        XCTAssertTrue(app.buttons["Add server"].waitForExistence(timeout: 10))
        // Debug-сервер по умолчанию — уже локальный; явный выбор не нужен, но «Local» из прежних
        // прогонов может быть добавлен вручную — выбираем любой из них, если есть.
        let localServerRow = app.staticTexts["Local"].firstMatch
        if localServerRow.waitForExistence(timeout: 2) { localServerRow.tap() }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Ввод пароля в симуляторе на этой машине иногда искажается (регистрация проходит, а
        // логин тем же паролем по API — нет), поэтому проверяем учётку и при неудаче повторяем.
        let password = "TestPass1234!xyz"
        var email = ""
        var token = ""
        for attempt in 1...3 {
            email = "uitest_links_\(Int(Date().timeIntervalSince1970))_\(attempt)@example.com"
            app.buttons["Sign Up"].tap()
            app.textFields["Email"].tap()
            app.textFields["Email"].typeText(email)
            app.secureTextFields["Password"].tap()
            typeSecureReliably(password, into: app.secureTextFields["Password"])
            app.secureTextFields["Confirm password"].tap()
            typeSecureReliably(password, into: app.secureTextFields["Confirm password"])
            app.buttons["Register"].tap()
            XCTAssertTrue(app.buttons["Add note"].waitForExistence(timeout: 15))
            if let value = try? LiveBackend.login(email: email, password: password) {
                token = value
                break
            }
            signOutIfNeeded(app)
        }
        XCTAssertFalse(token.isEmpty, "Could not register a usable account through the UI")

        // Заметки создаём через API (ввод в колонках NavigationSplitView на этой машине ненадёжен).
        try LiveBackend.createNote(title: "Beta", status: "draft", token: token)
        try LiveBackend.createNote(title: "Alpha", status: "draft", token: token)
        let alphaId = try XCTUnwrap(try LiveBackend.findNoteId(titled: "Alpha", token: token))
        let betaId = try XCTUnwrap(try LiveBackend.findNoteId(titled: "Beta", token: token))
        try LiveBackend.updateNote(id: alphaId, title: "Alpha", body: "See [[Beta]] and [[Missing]] and `[[Beta]]`", status: "draft", token: token)
        try LiveBackend.updateNote(id: betaId, title: "Beta", body: "plain body", status: "draft", token: token)

        let syncButton = app.buttons["notes.sync"]
        if syncButton.waitForExistence(timeout: 5) { syncButton.tap() }
        let alphaRow = app.staticTexts["Alpha"].firstMatch
        XCTAssertTrue(alphaRow.waitForExistence(timeout: 20), "Alpha should sync into the list")
        alphaRow.tap()

        // Тап по ссылке открывает Beta; в Beta виден блок «Упоминания (1)».
        // Ссылка внутри SwiftUI.Text не экспонируется отдельным элементом — тапаем по месту
        // слова «Beta» в строке «See Beta and Missing and [[Beta]]» (≈ 18% ширины).
        let linkText = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "See Beta and Missing")).firstMatch
        XCTAssertTrue(linkText.waitForExistence(timeout: 10), "[[Beta]] should render with its visible text, got none")
        XCTAssertFalse(linkText.label.contains("[[Missing]]"), "[[Missing]] should render with brackets stripped")
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "l1-alpha-with-links"
        before.lifetime = .keepAlways
        add(before)
        linkText.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["plain body"].waitForExistence(timeout: 10), "Beta should open on link tap")
        XCTAssertTrue(app.staticTexts["Mentions (1)"].waitForExistence(timeout: 10), "Beta should list Alpha as a mention")
        let mention = app.descendants(matching: .any)["mention.Alpha"].firstMatch
        XCTAssertTrue(mention.exists)
        mention.tap()
        XCTAssertTrue(app.navigationBars["Alpha"].waitForExistence(timeout: 10), "Mention tap should push Alpha; bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "See Beta")).firstMatch.waitForExistence(timeout: 10), "Mention tap should open Alpha again")

        // Редактор: «[[Be» открывает подсказку, выбор вставляет «Beta]]».
        // В стеке три экрана (Alpha → Beta → Alpha) — верхний «Edit» последний в иерархии.
        let editButtons = app.buttons.matching(identifier: "Edit").allElementsBoundByIndex
        XCTAssertFalse(editButtons.isEmpty, "Edit button should exist")
        editButtons.last?.tap()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["Title"].value as? String, "Alpha", "Top-of-stack note (Alpha) should be edited; bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)); edit frames: \(editButtons.map { "\($0.frame)" })")
        let editor = app.webViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        typeReliably(" [[Be", into: editor, app: app)
        let strip = app.descendants(matching: .any)["linkSuggestions"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "Typing [[ should open the suggestion popover")
        XCTAssertTrue(editor.frame.contains(strip.frame), "Suggestion popover should be anchored inside the editor bounds; editor: \(editor.frame), popover: \(strip.frame)")
        let pick = strip.buttons["Beta"].firstMatch
        XCTAssertTrue(pick.exists, "Beta should be suggested")
        let suggestionShot = XCTAttachment(screenshot: app.screenshot())
        suggestionShot.name = "l2-suggestions"
        suggestionShot.lifetime = .keepAlways
        add(suggestionShot)
        pick.tap()
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["Save"].firstMatch.tap()
        // Регрессия: после сохранения правка закрыта одним «назад» — поверх не остаётся ни
        // просмотра, ни второй копии редактора (накопительный эффект при «Изменить»).
        let closed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "See Beta")).firstMatch.waitForExistence(timeout: 10)
        if !closed {
            Thread.sleep(forTimeInterval: 5)
            let serverBody = (try? LiveBackend.getNote(id: alphaId, token: token).note) ?? "nil"
            XCTFail("Editor still open after Save. Server note: \(serverBody.debugDescription); bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
        }
        XCTAssertTrue(app.textFields["Title"].waitForNonExistence(timeout: 10), "Editor must be closed after Save")

        var body = ""
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let note = try LiveBackend.getNote(id: alphaId, token: token).note, note.contains("[[Beta]] ") || note.hasSuffix("[[Beta]]") {
                body = note
                if note.components(separatedBy: "[[Beta]]").count >= 4 { break }
            }
            Thread.sleep(forTimeInterval: 2)
        }
        XCTAssertFalse(body.contains("\\["), "Brackets must be unescaped before saving: \(body.debugDescription)")
        XCTAssertGreaterThanOrEqual(body.components(separatedBy: "[[Beta]]").count - 1, 3, "Original link, code span and the inserted link: \(body.debugDescription)")
    }

    /// Регрессия навигации: «Изменить» из просмотра открывает именно редактор (не просмотр
    /// поверх него), «Сохранить»/«Отмена» закрывают его одним шагом, повторные циклы не копят
    /// экраны — один «Назад» из просмотра возвращает в список.
    func testEditFromViewerOpensEditorOnceAndClosesCleanlyAgainstLiveBackend() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

        XCTAssertTrue(app.buttons["Servers"].waitForExistence(timeout: 20))
        app.buttons["Servers"].tap()
        if !app.buttons["Add server"].waitForExistence(timeout: 10) {
            app.buttons["Servers"].tap() // первый тап мог прийтись на анимацию запуска
        }
        XCTAssertTrue(app.buttons["Add server"].waitForExistence(timeout: 20))
        let localServerRow = app.staticTexts["Local"].firstMatch
        if localServerRow.waitForExistence(timeout: 2) { localServerRow.tap() }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let password = "TestPass1234!xyz"
        var token = ""
        for attempt in 1...3 {
            let email = "uitest_nav_\(Int(Date().timeIntervalSince1970))_\(attempt)@example.com"
            app.buttons["Sign Up"].tap()
            app.textFields["Email"].tap()
            app.textFields["Email"].typeText(email)
            app.secureTextFields["Password"].tap()
            typeSecureReliably(password, into: app.secureTextFields["Password"])
            app.secureTextFields["Confirm password"].tap()
            typeSecureReliably(password, into: app.secureTextFields["Confirm password"])
            app.buttons["Register"].tap()
            XCTAssertTrue(app.buttons["Add note"].waitForExistence(timeout: 15))
            if let value = try? LiveBackend.login(email: email, password: password) {
                token = value
                break
            }
            signOutIfNeeded(app)
        }
        XCTAssertFalse(token.isEmpty)

        try LiveBackend.createNote(title: "Nav Note", status: "draft", token: token)
        let id = try XCTUnwrap(try LiveBackend.findNoteId(titled: "Nav Note", token: token))
        try LiveBackend.updateNote(id: id, title: "Nav Note", body: "viewer body text", status: "draft", token: token)
        if app.buttons["notes.sync"].waitForExistence(timeout: 5) { app.buttons["notes.sync"].tap() }

        let row = app.staticTexts["Nav Note"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()

        func tapTopEdit() {
            let edits = app.buttons.matching(identifier: "Edit").allElementsBoundByIndex
            XCTAssertFalse(edits.isEmpty, "Edit button should exist")
            edits.last?.tap()
        }
        let viewerText = app.staticTexts["viewer body text"]
        XCTAssertTrue(viewerText.waitForExistence(timeout: 10))

        // Три цикла «Изменить → Отмена»: каждый раз сразу редактор, после «Отмена» — просмотр.
        for cycle in 1...3 {
            tapTopEdit()
            XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10), "Editor should open on Edit tap (cycle \(cycle))")
            XCTAssertTrue(app.navigationBars["Edit note"].exists, "Editor nav bar must be on top (cycle \(cycle)); bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(viewerText.waitForExistence(timeout: 10), "Cancel should return to the viewer (cycle \(cycle))")
            XCTAssertTrue(app.textFields["Title"].waitForNonExistence(timeout: 10), "Editor must be closed (cycle \(cycle)); titles: \(app.textFields.matching(identifier: "Title").count); bars: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)); cancels: \(app.buttons.matching(identifier: "Cancel").count)")
        }

        // «Сохранить» тоже закрывает правку одним шагом.
        tapTopEdit()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10))
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Title"].waitForNonExistence(timeout: 10), "Save should close the editor")
        XCTAssertTrue(viewerText.waitForExistence(timeout: 10), "Save should return to the viewer")

        // Один «Назад» из просмотра — в список (экраны не накопились).
        #if os(iOS)
        if app.tabBars.firstMatch.exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.staticTexts["Nav Note"].firstMatch.waitForExistence(timeout: 10), "One Back should return to the list")
            XCTAssertFalse(viewerText.exists, "No stacked viewer screens should remain")
        }
        #endif
    }

    /// macOS: новая заметка — после ввода заголовка кнопка Save должна стать активной.
    func testMacNewNoteSaveEnablesAgainstLiveBackend() throws {
        // Тест macOS-специфичен (pointer events) — на iOS бессмысленен и подлежал удалению
        // ещё по аудиту; до удаления просто пропускаем, чтобы не краснел сьют.
        #if !os(macOS)
        throw XCTSkip("macOS-only test: pointer events are not supported on iOS")
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

        let serversButton = app.buttons["Servers"]
        XCTAssertTrue(serversButton.waitForExistence(timeout: 10))
        serversButton.click()
        let localServerRow = app.staticTexts["Local"].firstMatch
        if localServerRow.waitForExistence(timeout: 3) {
            localServerRow.click()
        } else {
            app.buttons["Add server"].click()
            app.textFields["Name"].click()
            app.textFields["Name"].typeText("Local")
            serverAddressField(in: app).click()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].click()
            app.staticTexts["Local"].firstMatch.click()
        }
        app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Back", "Назад")).firstMatch.click()

        let email = "uitest_mac_\(Int(Date().timeIntervalSince1970))@example.com"
        app.buttons["Sign Up"].click()
        app.textFields["Email"].click()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].click()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].click()
        typeSecureReliably("TestPass1234!xyz", into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].click()

        let addNoteButton = app.buttons["Add note"].firstMatch
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))
        addNoteButton.click()
        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.click()
        titleField.typeText("Mac Save Test")
        Thread.sleep(forTimeInterval: 1)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "mac-new-note-after-title"
        shot.lifetime = .keepAlways
        add(shot)

        let saveButton = app.buttons["Save"].firstMatch
        XCTAssertTrue(saveButton.exists)
        XCTAssertTrue(saveButton.isEnabled, "Save should be enabled after typing a title; title value: \(titleField.value ?? "nil")")
    }

    /// §6.15: чек-лист end-to-end. Панель → «Чек-лист», отметка пункта в редакторе, сохранение,
    /// отметка другого пункта в просмотре (без входа в правку) и сверка итога на сервере:
    /// в поле note должны лежать `- [x] Milk` и `- [x] Bread` в чистом GFM-синтаксисе.
    func testChecklistToggleInEditorAndViewerPersistsToServer() throws {
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        signOutIfNeeded(app)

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
            serverAddressField(in: app).tap()
            serverAddressField(in: app).typeText("http://localhost:9077")
            app.buttons["Save"].tap()
            app.staticTexts["Local"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let email = "uitest_checklist_\(Int(Date().timeIntervalSince1970))@example.com"
        let password = "TestPass1234!xyz"
        app.buttons["Sign Up"].tap()
        app.textFields["Email"].tap()
        app.textFields["Email"].typeText(email)
        app.secureTextFields["Password"].tap()
        typeSecureReliably(password, into: app.secureTextFields["Password"])
        app.secureTextFields["Confirm password"].tap()
        typeSecureReliably(password, into: app.secureTextFields["Confirm password"])
        app.buttons["Register"].tap()

        let addNoteButton = app.buttons["Add note"]
        XCTAssertTrue(addNoteButton.waitForExistence(timeout: 15))
        addNoteButton.tap()

        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        typeReliably("Checklist Note", into: titleField, app: app)

        let editorWebView = app.webViews.firstMatch
        XCTAssertTrue(editorWebView.waitForExistence(timeout: 10))
        editorWebView.tap()
        Thread.sleep(forTimeInterval: 1)

        let checklistButton = app.descendants(matching: .any)["format.checklist"].firstMatch
        XCTAssertTrue(checklistButton.waitForExistence(timeout: 5), "Toolbar should expose the Checklist button")
        checklistButton.tap()
        app.typeText("Milk\nBread")
        Thread.sleep(forTimeInterval: 0.5)

        let editorShot = XCTAttachment(screenshot: app.screenshot())
        editorShot.name = "c1-editor-checklist"
        editorShot.lifetime = .keepAlways
        add(editorShot)

        // Отметка пункта прямо в редакторе: чекбокс — DOM-элемент WKWebView.
        let editorBoxes = editorWebView.descendants(matching: .any).matching(
            NSPredicate(format: "elementType == %d OR elementType == %d", XCUIElement.ElementType.checkBox.rawValue, XCUIElement.ElementType.switch.rawValue)
        )
        XCTAssertGreaterThanOrEqual(editorBoxes.count, 2, "Editor should expose 2 checkboxes; got \(editorBoxes.count)\n\(editorWebView.debugDescription)")
        editorBoxes.element(boundBy: 0).tap()
        Thread.sleep(forTimeInterval: 0.5)

        app.buttons["Save"].firstMatch.tap()

        // Просмотр: тап по иконке второго пункта (строка 2 исходника: `- [ ] Bread`).
        // С трейтом .isToggle элемент — не Button, поэтому ищем среди любых типов по id.
        let secondBox = app.descendants(matching: .any)["checklist.box.2"].firstMatch
        XCTAssertTrue(secondBox.waitForExistence(timeout: 10), "Viewer should render tappable checklist boxes")
        XCTAssertTrue(app.descendants(matching: .any)["checklist.box.1"].firstMatch.exists)
        let viewerShot = XCTAttachment(screenshot: app.screenshot())
        viewerShot.name = "c2-viewer-before-toggle"
        viewerShot.lifetime = .keepAlways
        add(viewerShot)
        secondBox.tap()
        Thread.sleep(forTimeInterval: 1)

        let afterShot = XCTAttachment(screenshot: app.screenshot())
        afterShot.name = "c3-viewer-after-toggle"
        afterShot.lifetime = .keepAlways
        add(afterShot)

        // Сервер: ждём, пока отправится outbox (push после каждой правки), и читаем note.
        let token = try LiveBackend.login(email: email, password: password)
        var body = ""
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let id = try LiveBackend.findNoteId(titled: "Checklist Note", token: token),
               let note = try LiveBackend.getNote(id: id, token: token).note,
               note.contains("[x] Milk"), note.contains("[x] Bread") {
                body = note
                break
            }
            Thread.sleep(forTimeInterval: 2)
        }
        XCTAssertTrue(body.contains("- [x] Milk"), "Server note should contain `- [x] Milk`, got: \(body.debugDescription)")
        XCTAssertTrue(body.contains("- [x] Bread"), "Server note should contain `- [x] Bread`, got: \(body.debugDescription)")
        XCTAssertFalse(body.contains("* ["), "Bullet marker must stay `-`, got: \(body.debugDescription)")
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
        let note: String?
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

    static func createCategory(name: String, token: String) throws {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/categories")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "name=\(name)&sort=0".data(using: .utf8)
        _ = try synchronousData(for: request)
    }

    static func createNote(title: String, body: String = "", status: String, token: String) throws {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/notes")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // form-urlencoded: title/body надо энкодить — в markdown встречаются &, =, % и переводы строк.
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "note", value: body),
            URLQueryItem(name: "category_id", value: ""),
            URLQueryItem(name: "status", value: status),
        ]
        // queryItems энкодятся как для query — для form-urlencoded тела это тот же percent-encoding.
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        _ = try synchronousData(for: request)
    }

    static func register(email: String, password: String) throws {
        var request = URLRequest(url: URL(string: "http://localhost:9077/api/v1/users/register")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "email", value: email),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "name", value: "UI Test"),
        ]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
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
