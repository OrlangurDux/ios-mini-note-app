//
//  DateParsing.swift
//  MiniNote
//

import Foundation

enum DateParsing {
    /// Формат дат бэкенда ("2024-08-05T12:34:56.000+0000"). §5.4: created_at после PUT
    /// приходит как "0001-01-01T00:00:00Z" — парсится в очень старую дату, вызывающий код
    /// обязан игнорировать created_at с сервера и не перезаписывать им локальное значение.
    static func parseServerDate(_ string: String) -> Date? {
        // Go маршалит time.Time как RFC3339Nano с обрезкой trailing zeros: дробная часть
        // может иметь 1–9 цифр, а при ровно .000 — отсутствовать вовсе ("...T11:55:27Z").
        // Один паттерн DateFormatter этого не покрывает: SSS требует дробь. Пробуем оба.
        if let withFraction = fractionalFormatter.date(from: string) { return withFraction }
        return plainFormatter.date(from: string)
    }

    private static let fractionalFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return formatter
    }()

    private static let plainFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return formatter
    }()
}
