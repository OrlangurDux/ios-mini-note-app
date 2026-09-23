//
//  SessionExpiredGate.swift
//  MiniNote
//
//  §7.2: полноэкранный недисмиссящийся экран при истёкшем токене (refresh-эндпоинта нет —
//  без сети переавторизоваться и так нельзя) — отдельно от ненавязчивого офлайн-баннера
//  (OfflineBanner ниже) для случая валидного токена без сети.
//

import SwiftUI

struct SessionExpiredGate: View {
    @EnvironmentObject var userData: UserData

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true) // декоративная — смысл уже несёт текст ниже
            Text("Session expired")
                .font(.title2.bold())
            Text("Please sign in again to continue.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            PrimaryButton(title: "Sign In") {
                userData.logout()
            }
            .frame(maxWidth: 280)
            .padding(.top, 8)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

/// Ненавязчивый индикатор «офлайн, изменения будут отправлены» — валидный токен, просто нет сети.
struct OfflineBanner: View {
    var body: some View {
        Label("Offline — changes will sync automatically", systemImage: "wifi.slash")
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.yellow.opacity(0.2), in: Capsule())
    }
}
