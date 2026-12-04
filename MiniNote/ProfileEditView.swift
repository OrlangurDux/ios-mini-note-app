//
//  ProfileEditView.swift
//  MiniNote
//
//  Created by Orlangur on 25.08.2024.
//

import SwiftUI

struct ProfileEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var profile: Profile
    @State var password: String = ""
    @State var confirmPassword: String = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    private let profileRepository = ProfileRepository()

    var isChangePassword: Bool {
        !password.isEmpty && password == confirmPassword && !confirmPassword.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                TextField("Name", text: $profile.name)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled(true)
                    .disabledAutoCapitalization()

                Divider()

                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)

                // §6.23 — см. RegisterView. Метр виден только при непустом пароле
                // (пустой = меняется только имя, см. isChangePassword).
                StrengthMeterView(password: password)

                SecureField("Confirm password", text: $confirmPassword)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)

                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }

                PrimaryButton(title: "Update", isDisabled: profile.name.isEmpty || isSaving, action: updateProfile)
                    .padding(.top, 4)
            }
            .frame(maxWidth: 360)
            .padding()
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Edit profile")
        .toolbar {
            ToolbarItem {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func updateProfile() {
        // §6.23: PUT /users/password не валидирует энтропию на бэкенде (gap, Приложение A) —
        // клиент обязан сам, текст совпадает с серверным code 9.
        if isChangePassword && !PasswordPolicy.isPolicyOk(password) {
            errorMessage = PasswordPolicy.rejectionMessage
            return
        }
        isSaving = true
        errorMessage = nil
        Task {
            do {
                if isChangePassword {
                    try await profileRepository.updatePassword(password)
                } else {
                    try await profileRepository.updateName(profile.name)
                }
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ProfileEditView_Previews: PreviewProvider {
    static var previews: some View {
        @State var profile = Profile()
        NavigationStack {
            ProfileEditView(profile: $profile)
        }
    }
}
