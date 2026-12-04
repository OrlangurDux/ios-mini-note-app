//
//  ForgotView.swift
//  MiniNote
//
//  Created by Orlangur on 26.04.2024.
//

import SwiftUI
import PopupView

struct ForgotView: View {
    @EnvironmentObject var forgotData: ForgotData
    @EnvironmentObject var userData: UserData
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
    @State var nextStep: Bool = false
    @State private var isSubmitting = false
    @StateObject var resultInfo = ResultInfo()
    private let authRepository = AuthRepository()

    var body: some View {
        NavigationStack{
            ScrollView {
                VStack(spacing: 16) {
                    if(!nextStep){
                        TextField("Email", text: $forgotData.email)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled(true)
                            .disabledAutoCapitalization()

                        PrimaryButton(title: "Restore",
                                      isDisabled: forgotData.isForgotButtonDisabled || isSubmitting,
                                      action: forgot)
                    } else {
                        // §6.2: код восстановления — токен из письма (32 hex-символа), не 6 цифр:
                        // буквы и цифры до 64 символов, регистр сохраняется, пробелы и переводы
                        // строк при вставке отбрасываются, моноширинный шрифт без автокоррекции.
                        TextField("Token",  text: $forgotData.restoreToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled(true)
                            .disabledAutoCapitalization()
                            .onChange(of: forgotData.restoreToken) { _, value in
                                let cleaned = RestoreToken.sanitize(value)
                                if cleaned != value { forgotData.restoreToken = cleaned }
                            }

                        SecureField("Password", text: $forgotData.password)
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.password)

                        // §6.23 — см. RegisterView.
                        StrengthMeterView(password: forgotData.password)

                        SecureField("Confirm password", text: $forgotData.confirmPassword)
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.password)

                        PrimaryButton(title: "Activate",
                                      isDisabled: forgotData.isActivateButtonDisabled || isSubmitting,
                                      action: forgot)
                    }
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
                .dismissCallback {
                    if(resultInfo.isBack) {
                        self.presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Forgot password")
        }
    }

    private func forgot() {
        // §6.23: бэкенд не валидирует энтропию на /users/forgot (gap, Приложение A) —
        // клиент обязан сам; только на финальном шаге, где вводится новый пароль.
        if nextStep && !PasswordPolicy.isPolicyOk(forgotData.password) {
            resultInfo.showingPopover = true
            resultInfo.isError = true
            resultInfo.message = PasswordPolicy.rejectionMessage
            return
        }
        isSubmitting = true
        let wasOnFinalStep = nextStep
        Task {
            let result = await authRepository.forgot(
                email: forgotData.email,
                restoreToken: forgotData.restoreToken,
                password: forgotData.password
            )
            isSubmitting = false
            switch result {
            case .success(let message):
                resultInfo.showingPopover = true
                resultInfo.isError = false
                resultInfo.isBack = wasOnFinalStep
                resultInfo.message = message
                nextStep = true
            case .failure(let message):
                resultInfo.showingPopover = true
                resultInfo.isError = true
                resultInfo.isBack = false
                resultInfo.message = message
            }
        }
    }
}

struct ForgotView_Previews: PreviewProvider {
    static var previews: some View {
        ForgotView().environmentObject(ForgotData()).environmentObject(UserData())
    }
}

/// Ввод кода восстановления пароля (§6.2).
enum RestoreToken {
    static let maxLength = 64

    /// Убирает пробелы и переводы строк (в т.ч. при вставке из письма), оставляет только
    /// буквы и цифры, не меняет регистр, ограничивает длину.
    static func sanitize(_ input: String) -> String {
        String(input.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(maxLength))
    }

    /// Минимальная проверка на клиенте: непустой токен из букв/цифр (реальную делает сервер).
    static func isPlausible(_ input: String) -> Bool {
        !sanitize(input).isEmpty
    }
}
