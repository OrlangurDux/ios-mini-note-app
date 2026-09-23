//
//  TwoFactorSetupView.swift
//  MiniNote
//
//  Одноразовый диалог настройки после включения 2FA (§6.13): QR-код + секрет по 4 символа
//  для ручного ввода — стандартная подача большинства приложений-аутентификаторов.
//

import SwiftUI

struct TwoFactorSetupView: View {
    @Environment(\.dismiss) private var dismiss
    let setupInfo: TOTPSetupInfo

    private var groupedSecret: String {
        setupInfo.secret.enumerated().map { index, char in
            (index > 0 && index % 4 == 0) ? " \(char)" : "\(char)"
        }.joined()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Scan this QR code with your authenticator app, or enter the code manually.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    if let qrImage = QRCodeGenerator.image(from: setupInfo.otpauthURL) {
                        qrImage
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 220, height: 220)
                    }

                    Text(groupedSecret)
                        .font(.system(.title3, design: .monospaced))
                        .textSelection(.enabled)
                        .padding()
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    PrimaryButton(title: "Done") {
                        dismiss()
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: 360)
                .padding()
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
            }
            .navigationTitle("Set up two-factor")
        }
    }
}
