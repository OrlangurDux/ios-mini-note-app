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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return formatter.date(from: string)
    }
}
