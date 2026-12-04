//
//  ContentView.swift
//  MiniNote
//
//  Created by Orlangur on 26.03.2023.
//

import SwiftUI
import Combine
import PopupView

struct ContentView: View {
    @EnvironmentObject var userData: UserData
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var syncScheduler = SyncScheduler.shared
    @StateObject var resultInfo = ResultInfo()
    @State private var isSigningIn = false
    @State private var emailHint: String?
    @State private var mfaChallenge: MFAChallenge?
    @FocusState private var loginFieldFocused: Bool
    private let authRepository = AuthRepository()

    var body: some View {
        Group {
            if userData.sessionExpired {
                SessionExpiredGate()
            } else if userData.isLogin {
                AdaptiveShell()
                    .overlay(alignment: .bottom) {
                        if !syncScheduler.isOnline {
                            OfflineBanner().padding(.bottom, 8)
                        }
                    }
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("Login", text: $userData.login)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled(true)
                                    .disabledAutoCapitalization()
                                    .focused($loginFieldFocused)
                                if let emailHint {
                                    Text(emailHint)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            SecureField("Password", text: $userData.password)
                                .textFieldStyle(.roundedBorder)
                                .textContentType(.password)

                            PrimaryButton(title: "Sign In", isDisabled: userData.isLoginButtonDisabled || isSigningIn, action: signIn)
                                .padding(.top, 4)

                            VStack(spacing: 8) {
                                NavigationLink(destination: RegisterView().environmentObject(RegisterData())) {
                                    Text("Sign Up")
                                }
                                NavigationLink(destination: ForgotView().environmentObject(ForgotData())) {
                                    Text("Forgot password?")
                                }
                            }
                            .padding(.top, 8)
                        }
                        .frame(maxWidth: 360)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle("MiniNote")
                    .toolbar {
                        ToolbarItem {
                            NavigationLink(destination: ServerListView()) {
                                Label("Servers", systemImage: "gearshape")
                            }
                        }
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
                    .onChange(of: loginFieldFocused) { wasFocused, isFocused in
                        if wasFocused && !isFocused {
                            checkEmailHint()
                        }
                    }
                    .sheet(item: $mfaChallenge) { challenge in
                        MFACodeView(challenge: challenge)
                    }
                }
            }
        }
        .task {
            let repository = ServerRepository(context: modelContext)
            await repository.bootstrap()
            userData.apiServer = repository.activeServer().baseUrl
            syncScheduler.configure(context: modelContext, userData: userData)
            if userData.isLogin {
                syncScheduler.triggerAfterLogin() // §7.2: явный триггер после логина/relaunch с валидным токеном
            }
        }
    }

    private func checkEmailHint() {
        let email = userData.login
        guard !email.isEmpty else {
            emailHint = nil
            return
        }
        Task {
            let known = await authRepository.checkEmail(email)
            emailHint = known ? nil : NSLocalizedString("No account found with this email", comment: "")
        }
    }

    private func signIn() {
        isSigningIn = true
        Task {
            let outcome = await authRepository.login(email: userData.login, password: userData.password)
            isSigningIn = false
            switch outcome {
            case .success:
                // §7.5: до старта синка — чужой кэш прежнего владельца не должен ни
                // показываться, ни уйти на сервер под новым токеном.
                CacheOwnership.ensureOwnership(email: userData.login, baseUrl: userData.apiServer, context: modelContext)
                userData.accessToken = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
                userData.isLogin = true
                syncScheduler.triggerAfterLogin()
            case .mfaRequired(let mfaToken, let expiresInSeconds):
                mfaChallenge = MFAChallenge(token: mfaToken, expiresInSeconds: expiresInSeconds)
            case .failure(let message):
                resultInfo.showingPopover = true
                resultInfo.isError = true
                resultInfo.message = message
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView().environmentObject(UserData())
    }
}
