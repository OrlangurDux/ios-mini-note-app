//
//  SettingsView.swift
//  MiniNote
//

import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @AppStorage(ThemeSettings.useSystemThemeKey) private var useSystemTheme = true
    @AppStorage(ThemeSettings.isDarkThemeKey) private var isDarkTheme = false
    @Environment(\.colorScheme) private var currentColorScheme
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var userData: UserData
    @StateObject private var deletion = AccountDeletionModel()
    @State private var isConfirmingDeletion = false

    @State private var profile: Profile?
    @State private var isTwoFactorBusy = false
    @State private var twoFactorSetup: TOTPSetupInfo?
    @State private var errorMessage: String?
    private let profileRepository = ProfileRepository()

    var body: some View {
        Form {
            Section("Security") {
                if let profile {
                    Toggle("Two-factor authentication", isOn: Binding(
                        get: { profile.is_2fa },
                        set: { toggleTwoFactor(enabled: $0) }
                    ))
                    .disabled(isTwoFactorBusy)
                } else {
                    ProgressView()
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Appearance") {
                Toggle("Use system theme", isOn: $useSystemTheme)
                    .onChange(of: useSystemTheme) { _, newValue in
                        if !newValue {
                            // §6.10: фиксируем текущий видимый вид как явный выбор, не сбрасываем на светлую.
                            isDarkTheme = currentColorScheme == .dark
                        }
                    }
                Toggle("Dark theme", isOn: $isDarkTheme)
                    .disabled(useSystemTheme)
            }

            Section("Language") {
                LanguageRow()
            }

            Section {
                NavigationLink("About", destination: AboutView())
            }

            // §6.16: деструктивное действие — отдельной секцией внизу настроек, под «Выйти».
            Section {
                Button(role: .destructive) {
                    isConfirmingDeletion = true
                } label: {
                    HStack {
                        Text("Delete account")
                        Spacer()
                        if deletion.isDeleting { ProgressView() }
                    }
                }
                .disabled(deletion.isDeleting)
                .accessibilityIdentifier("profile.deleteAccount")
                if let deletionError = deletion.errorMessage {
                    Text(deletionError).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Delete account", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await deletion.delete() {
                        // Как «Выйти»: кэш, outbox, фильтр и токен; список серверов не трогается.
                        AppDataReset.clearNotesAndCategories(context: modelContext)
                        userData.logout()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your account and all your notes and categories will be permanently deleted from the server and from this device. This action cannot be undone.")
        }
        .sheet(item: $twoFactorSetup) { setup in
            TwoFactorSetupView(setupInfo: setup)
        }
        .task {
            profile = try? await profileRepository.get()
        }
    }

    private func toggleTwoFactor(enabled: Bool) {
        isTwoFactorBusy = true
        errorMessage = nil
        Task {
            do {
                if enabled {
                    let setup = try await profileRepository.enableTwoFactor()
                    profile?.is_2fa = true
                    twoFactorSetup = setup
                } else {
                    try await profileRepository.disableTwoFactor()
                    profile?.is_2fa = false
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isTwoFactorBusy = false
        }
    }
}

/// §6.10: на iOS язык приложения переключается штатно через Настройки → Язык приложения
/// (доступно с iOS 13+) — не самодельным in-app переключателем с мгновенным эффектом.
private struct LanguageRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                openSystemLanguageSettings()
            } label: {
                Label("Change app language in Settings", systemImage: "globe")
            }
            Text("Changing the language requires relaunching the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func openSystemLanguageSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.localization") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }
}

extension TOTPSetupInfo: Identifiable {
    var id: String { otpauthURL }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            SettingsView()
        }
    }
}
