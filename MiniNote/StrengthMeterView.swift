//
//  StrengthMeterView.swift
//  MiniNote
//
//  §6.23 ТЗ: измеритель стойкости пароля — 5 сегментов + подпись, обновляется при вводе.
//  Шкала/пороги — PasswordPolicy (порт веб-референса StrengthMeter.jsx).
//

import SwiftUI

struct StrengthMeterView: View {
    let password: String

    private var score: Int { PasswordPolicy.score(password) }

    private var color: Color {
        switch score {
        case 0: return Color(red: 0.94, green: 0.27, blue: 0.27)   // #ef4444
        case 1: return Color(red: 0.96, green: 0.62, blue: 0.04)   // #f59e0b
        case 2: return Color(red: 0.92, green: 0.70, blue: 0.03)   // #eab308
        case 3: return Color(red: 0.52, green: 0.80, blue: 0.09)   // #84cc16
        default: return Color(red: 0.13, green: 0.77, blue: 0.37)  // #22c55e
        }
    }

    var body: some View {
        if score >= 0 {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { index in
                        Capsule()
                            .fill(index <= score ? color : Color.secondary.opacity(0.25))
                            .frame(height: 4)
                            .animation(.easeInOut(duration: 0.25), value: score)
                    }
                }
                Text(PasswordPolicy.label(forScore: score))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Password strength"))
            .accessibilityValue(Text(PasswordPolicy.label(forScore: score)))
        }
    }
}
