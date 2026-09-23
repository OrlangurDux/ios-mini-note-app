//
//  ThemeSettings.swift
//  MiniNote
//
//  Общие ключи UserDefaults для темы — используются и в MiniNoteApp (применение), и в
//  SettingsView (переключатели), чтобы не дублировать строки.
//

enum ThemeSettings {
    static let useSystemThemeKey = "useSystemTheme"
    static let isDarkThemeKey = "isDarkTheme"
}
