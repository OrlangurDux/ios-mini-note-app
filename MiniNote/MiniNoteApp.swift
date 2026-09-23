//
//  MiniNoteApp.swift
//  MiniNote
//
//  Created by Orlangur on 26.03.2023.
//

import SwiftUI
import SwiftData

@main
struct MiniNoteApp: App {
    // §6.10: два независимых контрола — системная тема сама решает; ручной light/dark
    // применяется только пока системная выключена (UI переключателей — SettingsView).
    @AppStorage(ThemeSettings.useSystemThemeKey) private var useSystemTheme = true
    @AppStorage(ThemeSettings.isDarkThemeKey) private var isDarkTheme = false

    var body: some Scene {
        WindowGroup {
            SplashScreenView()
                .preferredColorScheme(useSystemTheme ? nil : (isDarkTheme ? .dark : .light))
                #if os(macOS)
                .frame(minWidth: 700, minHeight: 420) // M5: корректное поведение при изменении размера окна
                #endif
        }
        .modelContainer(for: [Note.self, Category.self, Server.self, OutboxEntry.self])
        .commands {
            MiniNoteCommands()
        }
    }
}
