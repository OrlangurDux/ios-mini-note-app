//
//  PasswordPolicy.swift
//  MiniNote
//
//  §6.23/§6.2 ТЗ: клиент зеркалит серверную энтропийную политику на всех трёх экранах
//  (register / forgot-new / смена пароля) — бэкенд валидирует только register (code 9),
//  PUT /users/password и /users/forgot принимают даже "1" (gap бэкенда, Приложение A).
//
//  Алгоритм портирован 1:1 с веб-референса (components/StrengthMeter.jsx), который
//  проверен 25/25 кейсами против живого API: length * log2(charset) минус штрафы за
//  последовательности ("abcdefg") и повторы ("xxx"), порог 60 бит.
//

import Foundation

enum PasswordPolicy {
    static let minEntropy = 60.0

    /// Длиннейшая серия символов с шагом ровно ±1 кодpoint ("abcd", "987", "Zyx").
    static func longestSeqRun(_ pw: String) -> Int {
        let chars = Array(pw.unicodeScalars)
        guard chars.count > 1 else { return chars.count }
        var best = 1, run = 1
        for i in 1..<chars.count {
            let d = Int(chars[i].value) - Int(chars[i - 1].value)
            run = (d == 1 || d == -1) ? run + 1 : 1
            best = max(best, run)
        }
        return best
    }

    /// Длиннейшая серия одинаковых символов подряд ("xxx").
    static func longestRepeatRun(_ pw: String) -> Int {
        let chars = Array(pw)
        guard chars.count > 1 else { return chars.count }
        var best = 1, run = 1
        for i in 1..<chars.count {
            run = chars[i] == chars[i - 1] ? run + 1 : 1
            best = max(best, run)
        }
        return best
    }

    static func entropy(_ pw: String) -> Double {
        guard !pw.isEmpty else { return 0 }
        var charset = 0
        if pw.range(of: "[a-z]", options: .regularExpression) != nil { charset += 26 }
        if pw.range(of: "[A-Z]", options: .regularExpression) != nil { charset += 26 }
        if pw.range(of: "\\d", options: .regularExpression) != nil { charset += 10 }
        if pw.range(of: "[^A-Za-z0-9]", options: .regularExpression) != nil { charset += 33 }
        var bits = Double(pw.count) * log2(Double(max(charset, 1)))
        let seq = longestSeqRun(pw)
        if seq >= 3 { bits -= Double(seq) * 4 }
        let rep = longestRepeatRun(pw)
        if rep >= 3 { bits -= Double(rep - 2) * 10 }
        return bits
    }

    static func isPolicyOk(_ pw: String) -> Bool {
        entropy(pw) >= minEntropy
    }

    /// Оценка для измерителя 0...4, -1 для пустого. Пароль, который бэкенд отклонит,
    /// не может быть выше «слабого» — измеритель честен относительно серверной политики.
    static func score(_ pw: String) -> Int {
        guard !pw.isEmpty else { return -1 }
        guard isPolicyOk(pw) else { return pw.count >= 10 ? 1 : 0 }
        var score = 0
        if pw.count >= 10 { score += 1 }
        if pw.count >= 14 { score += 1 }
        if pw.range(of: "[A-Z]", options: .regularExpression) != nil,
           pw.range(of: "[a-z]", options: .regularExpression) != nil { score += 1 }
        if pw.range(of: "\\d", options: .regularExpression) != nil { score += 1 }
        if pw.range(of: "[^A-Za-z0-9]", options: .regularExpression) != nil { score += 1 }
        return min(4, max(2, score))
    }

    /// Локализованная подпись под измерителем. Индекс = score 0...4.
    static func label(forScore score: Int) -> String {
        switch score {
        case 0: return NSLocalizedString("Very weak password", comment: "")
        case 1: return NSLocalizedString("Weak password", comment: "")
        case 2: return NSLocalizedString("Fair password", comment: "")
        case 3: return NSLocalizedString("Good password", comment: "")
        default: return NSLocalizedString("Strong password", comment: "")
        }
    }

    /// Текст отказа — единый для клиентской валидации и маппинга серверного code 9 (§6.23).
    static var rejectionMessage: String {
        NSLocalizedString("Insecure password, try including more special characters or using a longer password", comment: "")
    }
}
