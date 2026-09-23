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
                        TextField("Token",  text: $forgotData.restoreToken)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled(true)
                            .disabledAutoCapitalization()

                        SecureField("Password", text: $forgotData.password)
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.password)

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
