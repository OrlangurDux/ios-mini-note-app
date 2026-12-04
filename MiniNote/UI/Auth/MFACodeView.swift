//
//  MFACodeView.swift
//  MiniNote
//
//  §6.13/§5.10: если /users/login вернул token_type="mfa" вместо "Bearer", экран логина не
//  завершает вход — вместо этого показывается ввод 6-значного TOTP-кода с обратным отсчётом
//  по expires_in (реальная длительность для mfa, не абсолютный таймстамп как у Bearer, §5.1).
//  mfa-токен живёт только в памяти этого экрана — не персистится нигде.
//

import SwiftUI

struct MFAChallenge: Identifiable {
    let id = UUID()
    let token: String
    let expiresInSeconds: Int
}

struct MFACodeView: View {
    @EnvironmentObject var userData: UserData
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let challenge: MFAChallenge

    @State private var code: String = ""
    @State private var remainingSeconds: Int
    @State private var errorMessage: String?
    @State private var isVerifying = false
    @State private var countdownTask: Task<Void, Never>?
    private let authRepository = AuthRepository()

    init(challenge: MFAChallenge) {
        self.challenge = challenge
        _remainingSeconds = State(initialValue: challenge.expiresInSeconds)
    }

    private var isExpired: Bool { remainingSeconds <= 0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true) // декоративная — смысл уже несёт текст ниже

                Text("Enter the 6-digit code from your authenticator app.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                TextField("123456", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .font(.title2.monospacedDigit())
                    .disabledAutoCapitalization()
                    .numberPadIfAvailable()
                    .disabled(isExpired)
                    .onChange(of: code) { _, newValue in
                        if newValue.count > 6 {
                            code = String(newValue.prefix(6))
                        }
                    }

                if isExpired {
                    Text("Code expired — please sign in again.")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Expires in \(remainingSeconds) seconds")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                PrimaryButton(title: "Verify", isDisabled: code.count != 6 || isExpired || isVerifying, action: verify)
                    .padding(.top, 4)
            }
            .frame(maxWidth: 360)
            .padding()
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            .navigationTitle("Two-factor sign-in")
            .toolbar {
                ToolbarItem {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { startCountdown() }
        .onDisappear { countdownTask?.cancel() }
    }

    private func startCountdown() {
        countdownTask = Task {
            while remainingSeconds > 0 && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled {
                    remainingSeconds -= 1
                }
            }
        }
    }

    private func verify() {
        isVerifying = true
        errorMessage = nil
        Task {
            let outcome = await authRepository.verifyOTP(mfaToken: challenge.token, code: code)
            isVerifying = false
            switch outcome {
            case .success:
                // §7.5: до старта синка — см. ContentView.
                CacheOwnership.ensureOwnership(email: userData.login, baseUrl: userData.apiServer, context: modelContext)
                userData.accessToken = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
                userData.isLogin = true
                SyncScheduler.shared.triggerAfterLogin()
                dismiss()
            case .mfaRequired:
                errorMessage = NSLocalizedString("Unexpected response", comment: "")
            case .failure(let message):
                errorMessage = message
            }
        }
    }
}
