//
//  DesignSystem.swift
//  MiniNote
//

import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Тонкая обёртка над штатным .borderedProminent — не рисует собственный фон/градиент,
/// поэтому автоматически выглядит нативно и на iOS, и на macOS (замена ActiveButtonView).
///
/// title: LocalizedStringKey, не String — Text(title) внутри body локализует title только
/// когда это литерал; String-свойство даже при литерале на месте вызова попадает на
/// нелокализуемый оверлоад (тот же нюанс, что и с ShellSection.title — проверено на
/// устройстве с русской локалью: без этой правки НИ ОДНА кнопка не переводилась).
struct PrimaryButton: View {
    let title: LocalizedStringKey
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isDisabled)
    }
}

/// Экранные метрики без UIScreen (iOS-only) / NSScreen (macOS-only) в местах вызова.
enum ScreenMetrics {
    static var width: CGFloat {
        #if os(iOS)
        UIScreen.main.bounds.width
        #elseif os(macOS)
        NSScreen.main?.frame.width ?? 800
        #else
        800
        #endif
    }

    static var height: CGFloat {
        #if os(iOS)
        UIScreen.main.bounds.height
        #elseif os(macOS)
        NSScreen.main?.frame.height ?? 900
        #else
        900
        #endif
    }
}

extension View {
    /// На iOS отключает автокапитализацию первой буквы; на macOS такого понятия нет — no-op.
    @ViewBuilder
    func disabledAutoCapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    /// Числовая клавиатура доступна только на iOS/iPadOS.
    @ViewBuilder
    func numberPadIfAvailable() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// .navigationLink стиль пикера доступен только на iOS/iPadOS; на macOS — выпадающее меню.
    @ViewBuilder
    func platformPickerStyle() -> some View {
        #if os(iOS)
        self.pickerStyle(.navigationLink)
        #else
        self.pickerStyle(.menu)
        #endif
    }

}

/// Компактный бейдж категории/статуса и т.п. (§6.4 — без префикса «#», категория не тег).
struct BadgeView: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.secondary.opacity(0.15), in: Capsule())
    }
}

#Preview {
    VStack(spacing: 16) {
        TextField("Email", text: .constant(""))
            .textFieldStyle(.roundedBorder)
        PrimaryButton(title: "Sign In", action: {})
        PrimaryButton(title: "Disabled", isDisabled: true, action: {})
        BadgeView(text: "Work", systemImage: "folder")
    }
    .padding()
    .frame(maxWidth: 360)
}
