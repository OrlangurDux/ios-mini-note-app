//
//  ProfileView.swift
//  MiniNote
//
//  Created by Orlangur on 25.08.2024.
//

import SwiftUI
import SwiftData

struct ProfileView: View {
    @EnvironmentObject var userData: UserData
    @Environment(\.modelContext) private var modelContext
    @State private var profile = Profile()
    @State private var errorMessage: String?
    private let profileRepository = ProfileRepository()
    @StateObject private var deletion = AccountDeletionModel()
    @State private var isConfirmingDeletion = false

    var body: some View {
        VStack {
            AsyncImage(url: URL(string: profile.avatar)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    // §5.8: avatar может не загрузиться (не резолвящийся домен на dev-бэкенде) —
                    // деградируем к инициалам, а не к сломанной иконке.
                    Circle()
                        .fill(.secondary.opacity(0.2))
                        .overlay(
                            Text(initials(from: profile.name))
                                .font(.largeTitle.bold())
                                .foregroundStyle(.secondary)
                        )
                }
            }
            .frame(width: 120, height: 120)
            .clipShape(Circle())
            .padding(.top, 24)

            HStack {
                Text("Email:").bold()
                Spacer()
                Text(profile.email)
            }
            .padding()
            Divider()
            HStack {
                Text("Last authorized at:").bold()
                Spacer()
                Text(profile.authorized_at.toDateTime())
            }
            .padding()

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            Spacer()

            // §6.16: деструктивное действие под «Выйти», визуально отделено от остальных.
            VStack(spacing: 8) {
                if let deletionError = deletion.errorMessage {
                    Text(deletionError).font(.caption).foregroundStyle(.red)
                }
                Button(role: .destructive) {
                    isConfirmingDeletion = true
                } label: {
                    HStack {
                        if deletion.isDeleting { ProgressView() }
                        Text("Delete account")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(deletion.isDeleting)
                .accessibilityIdentifier("profile.deleteAccount")
            }
            .padding()
        }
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
        // Text(_:), не String: смешивать литерал с profile.name (String) в тернарнике даёт
        // общий тип String, который .navigationTitle не локализует (тот же нюанс, что и с
        // ShellSection.title выше) — оборачиваем обе ветки в Text явно.
        .navigationTitle(profile.name.isEmpty ? Text("Profile") : Text(profile.name))
        .toolbar {
            ToolbarItem {
                NavigationLink(destination: ProfileEditView(profile: $profile)) {
                    Label("Edit", systemImage: "pencil")
                }
            }
            ToolbarItem {
                NavigationLink(destination: SettingsView()) {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            ToolbarItem {
                Button(role: .destructive) {
                    AppDataReset.clearNotesAndCategories(context: modelContext)
                    userData.logout()
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .task {
            await load()
        }
        .refreshable {
            await load()
        }
    }

    private func load() async {
        do {
            profile = try await profileRepository.get()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func initials(from name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

struct ProfileView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            ProfileView()
        }
        .environmentObject(UserData())
    }
}
