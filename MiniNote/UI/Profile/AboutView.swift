//
//  AboutView.swift
//  MiniNote
//
//  §6.11: название/версия/автор из GET /version + форма обратной связи (имя, телефон и текст
//  сообщения — поле `message` JSON-запроса) — с явной обработкой известного 404 (§5.6).
//

import SwiftUI

struct AboutView: View {
    @State private var versionInfo: VersionInfo?
    @State private var name: String = ""
    @State private var phone: String = ""
    @State private var message: String = ""
    @State private var isSending = false
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    private let versionRepository = VersionRepository()
    private let feedbackRepository = FeedbackRepository()

    private var isSendDisabled: Bool {
        name.isEmpty || phone.isEmpty || message.isEmpty || isSending
    }

    var body: some View {
        Form {
            Section {
                if let versionInfo {
                    LabeledContent("Version", value: versionInfo.version)
                    LabeledContent("Author", value: versionInfo.author)
                    LabeledContent("Contact", value: versionInfo.contact)
                } else {
                    ProgressView()
                }
            }

            Section("Feedback") {
                TextField("Name", text: $name)
                TextField("Phone", text: $phone)
                    #if os(iOS)
                    .keyboardType(.phonePad)
                    #endif
                TextField("Message", text: $message, axis: .vertical)
                    .lineLimit(3...8)
                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(feedbackIsError ? .red : .secondary)
                }
                Button("Send", action: sendFeedback)
                    .disabled(isSendDisabled)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("About")
        .task {
            versionInfo = try? await versionRepository.get()
        }
    }

    private func sendFeedback() {
        isSending = true
        feedbackMessage = nil
        Task {
            let result = await feedbackRepository.send(name: name, phone: phone, message: message)
            isSending = false
            switch result {
            case .success:
                feedbackIsError = false
                feedbackMessage = NSLocalizedString("Thank you, we'll get back to you.", comment: "")
                name = ""
                phone = ""
                message = ""
            case .failure(let message):
                feedbackIsError = true
                feedbackMessage = message
            }
        }
    }
}

struct AboutView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            AboutView()
        }
    }
}
