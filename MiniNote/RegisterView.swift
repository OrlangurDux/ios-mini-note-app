//
//  RegisterView.swift
//  MiniNote
//
//  Created by Orlangur on 13.04.2024.
//

import SwiftUI
import Combine
import PopupView

struct RegisterView: View {
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var registerData: RegisterData
    @EnvironmentObject var userData: UserData
    @StateObject var resultInfo = ResultInfo()
    @State private var isRegistering = false
    @State private var emailHint: String?
    @FocusState private var emailFieldFocused: Bool
    private let authRepository = AuthRepository()

    var body: some View {
        NavigationStack{
            ScrollView {
                VStack(spacing: 16) {
                    TextField("Name (optional)", text: $registerData.name)
                        .textFieldStyle(.roundedBorder)
                        .disabledAutoCapitalization()

                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Email", text: $registerData.email)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled(true)
                            .disabledAutoCapitalization()
                            .focused($emailFieldFocused)
                        if let emailHint {
                            Text(emailHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    SecureField("Password", text: $registerData.password)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.password)

                    // §6.23: измеритель стойкости при вводе; слабые пароли отклоняются
                    // клиентом тем же текстом, что шлёт бэкенд (code 9).
                    StrengthMeterView(password: registerData.password)

                    SecureField("Confirm password", text: $registerData.confirmPassword)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.password)

                    PrimaryButton(title: "Register", isDisabled: registerData.isRegisterButtonDisabled || isRegistering) {
                        register()
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: 360)
                .padding()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            }
            .popup(isPresented: $resultInfo.showingPopover) {
                Text(resultInfo.message)
                                .padding()
                                .frame(maxWidth: 400)
                                .background(resultInfo.isError
                                    ? .red.opacity(0.9)
                                    : .green.opacity(0.9))
                                .foregroundColor(.white)
                                .cornerRadius(10.0)
            } customize: {
                $0
                .type(.floater())
                .position(.top)
                .animation(.spring())
                .closeOnTapOutside(true)
                .isOpaque(true)
                .dragToDismiss(true)
                .autohideIn(5)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Sign Up")
            .onChange(of: emailFieldFocused) { wasFocused, isFocused in
                if wasFocused && !isFocused {
                    checkEmailHint()
                }
            }
        }
    }

    private func checkEmailHint() {
        let email = registerData.email
        guard !email.isEmpty else {
            emailHint = nil
            return
        }
        Task {
            // checkEmail == true означает «email существует» (подтверждено curl'ом на живом
            // бэкенде: success:true + "User X exists"), а не «доступен для регистрации».
            let emailExists = await authRepository.checkEmail(email)
            emailHint = emailExists ? NSLocalizedString("This email is already registered", comment: "") : nil
        }
    }

    private func register(){
        // §6.23: бэкенд валидирует энтропию только на register (code 9) — но отклонять
        // слабый пароль обязаны сами до запроса, текст совпадает с серверным.
        guard PasswordPolicy.isPolicyOk(registerData.password) else {
            resultInfo.showingPopover = true
            resultInfo.isError = true
            resultInfo.message = PasswordPolicy.rejectionMessage
            return
        }
        isRegistering = true
        Task {
            let outcome = await authRepository.register(
                email: registerData.email,
                password: registerData.password,
                name: registerData.name
            )
            isRegistering = false
            switch outcome {
            case .success:
                // §7.5: до старта синка — см. ContentView.
                CacheOwnership.ensureOwnership(email: registerData.email, baseUrl: userData.apiServer, context: modelContext)
                userData.accessToken = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
                userData.isLogin = true
                SyncScheduler.shared.triggerAfterLogin()
            case .failure(let message):
                resultInfo.showingPopover = true
                resultInfo.isError = true
                resultInfo.message = message
            }
        }
    }
}

struct RegisterView_Previews: PreviewProvider {
    static var previews: some View {
        RegisterView().environmentObject(RegisterData()).environmentObject(UserData())
    }
}
