//
//  AppUtils.swift
//  MiniNote
//
//  Created by Orlangur on 10.08.2023.
//

import Foundation
import Combine
import SwiftUI

//Function
func decode(jwtToken jwt: String) -> [String: Any] {
  let segments = jwt.components(separatedBy: ".")
  guard segments.count > 1 else { return [:] }
  return decodeJWTPart(segments[1]) ?? [:]
}

func base64UrlDecode(_ value: String) -> Data? {
  var base64 = value
    .replacingOccurrences(of: "-", with: "+")
    .replacingOccurrences(of: "_", with: "/")

  let length = Double(base64.lengthOfBytes(using: String.Encoding.utf8))
  let requiredLength = 4 * ceil(length / 4.0)
  let paddingLength = requiredLength - length
  if paddingLength > 0 {
    let padding = "".padding(toLength: Int(paddingLength), withPad: "=", startingAt: 0)
    base64 = base64 + padding
  }
  return Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
}

func decodeJWTPart(_ value: String) -> [String: Any]? {
  guard let bodyData = base64UrlDecode(value),
    let json = try? JSONSerialization.jsonObject(with: bodyData, options: []), let payload = json as? [String: Any] else {
      return nil
  }

  return payload
}

//Struct

// DTO зеркалит конверт бэкенда /notes — не путать с локальной SwiftData-сущностью Note (Data/Local/Note.swift)
struct NoteDTO: Identifiable, Codable, Hashable {
    var id: String = ""
    var category_id: String = ""
    var categories: ShortCategory?
    var created_at: String = ""
    var updated_at: String = ""
    var title: String = ""
    var note: String = ""
    var status: String =  ""
    var user_id: String = ""
    // §5.7: и одиночный GET, и /notes list отдают favorite — подтверждено curl'ом на живом бэкенде.
    var favorite: Bool = false

}

struct ShortCategory: Identifiable, Codable, Hashable {
    var id: String = ""
    var name: String = ""
}

// DTO зеркалит конверт бэкенда /categories — не путать с локальной SwiftData-сущностью Category (Data/Local/Category.swift)
struct CategoryDTO: Identifiable, Codable, Hashable {
    var id: String = ""
    var parent_id: String = ""
    var name: String = ""
    var sort: Int = 0
    var user_id: String = ""
}

struct CategoryOfNotes {
    let key: String
    let name: String
    var notes: [NoteDTO]
}

struct Profile: Identifiable, Codable, Hashable {
    var id: String = ""
    var name: String = ""
    var email: String = ""
    var avatar: String = ""
    var active: Bool = false
    var created_at: String = ""
    var updated_at: String = ""
    var authorized_at: String = ""
    /// §6.13: единственный источник истины для переключателя 2FA — не хранится локально отдельно.
    var is_2fa: Bool = false
}

struct Items: Codable {
    var items: [NoteDTO]

    enum CodingKeys: String, CodingKey { case items }

    init(items: [NoteDTO] = []) {
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // §5.3: сервер отдаёт "items": null вместо [] для пустого результата.
        items = try values.decodeIfPresent([NoteDTO].self, forKey: .items) ?? []
    }
}

struct Notes: Codable {
    var data: Items
}

struct RespError: Codable {
    var code: Int = 0
    var message: String = ""
}

struct RespForgotData: Codable {
    var message: String = ""
}

struct Categories: Codable {
    var items: [CategoryDTO]
    var total: Int = 0

    enum CodingKeys: String, CodingKey { case items, total }

    init(items: [CategoryDTO] = [], total: Int = 0) {
        self.items = items
        self.total = total
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // §5.3: сервер отдаёт "items": null вместо [] для пустого результата.
        items = try values.decodeIfPresent([CategoryDTO].self, forKey: .items) ?? []
        total = try values.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

struct CategoriesList: Codable {
    var success: Bool = false
    var status: Int = 0
    var data: Categories
    var error: RespError?
}

struct RespProfile: Codable {
    var success: Bool = false
    var status: Int = 0
    var data: Profile?
    var error: RespError?
}

struct RespForgot: Codable {
    var success: Bool = false
    var status: Int = 0
    var data: RespForgotData?
    var error: RespError?
    
    enum CodingKeys: String, CodingKey {
            case success, status, error, data
    }
    
    init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    success = try values.decodeIfPresent(Bool.self, forKey: .success) ?? false
                    status = try values.decodeIfPresent(Int.self, forKey: .status) ?? 0
                    error = try values.decodeIfPresent(RespError.self, forKey: .error)
                    data = try values.decodeIfPresent(RespForgotData.self, forKey: .data)
    }
}

struct Response: Codable {
    var success: Bool = false
    var status: Int = 0
    var error: RespError?
    
    enum CodingKeys: String, CodingKey {
            case success, status, error
    }
    
    init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    success = try values.decodeIfPresent(Bool.self, forKey: .success) ?? false
                    status = try values.decodeIfPresent(Int.self, forKey: .status) ?? 0
                    error = try values.decodeIfPresent(RespError.self, forKey: .error)
            }
}

struct Status: Identifiable, Hashable {
    var name: String = ""
    var id: String { name }
}


//Class
@MainActor class UserData: ObservableObject {
    @Published var login: String = ""
    @Published var password: String = ""
    @Published var isLogin: Bool = false
    /// §7.2: отдельный от офлайн-баннера сигнал — токен истёк, нужен полный повторный вход.
    @Published var sessionExpired: Bool = false
    @Published var accessToken: String = ""
    /// Заполняется ServerRepository.bootstrap() при старте и при переключении сервера (§6.1) —
    /// не читается напрямую из UserDefaults, список серверов теперь хранится в SwiftData.
    @Published var apiServer: String = ""

    var isLoginButtonDisabled: Bool {
        login.isEmpty || password.isEmpty
    }

    init() {
        // JWT — только Keychain, никогда UserDefaults (§9 ТЗ).
        if let accessToken = KeychainStore.read(for: KeychainKey.accessToken) {
            self.accessToken = accessToken
            let payload = decode(jwtToken: accessToken)
            for seg in payload {
                if seg.key == "exp" {
                    let timestamp = Double("\(seg.value)") ?? 0.0
                    let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
                    if(Date.now < date){
                        self.isLogin = true
                    }
                }
            }
        }
    }

    func logout() {
        KeychainStore.delete(for: KeychainKey.accessToken)
        accessToken = ""
        isLogin = false
        sessionExpired = false
        login = ""
        password = ""
    }
}


class RegisterData: ObservableObject {
    @Published var name: String = ""
    @Published var email: String = ""
    @Published var password: String = ""
    @Published var confirmPassword: String = ""
    var isRegisterButtonDisabled: Bool {
        email.isEmpty || password.isEmpty || confirmPassword.isEmpty || password != confirmPassword
    }
}

class ForgotData: ObservableObject {
    @Published var email: String = ""
    @Published var restoreToken: String = ""
    @Published var password: String = ""
    @Published var confirmPassword: String = ""
    var isForgotButtonDisabled: Bool {
        email.isEmpty
    }
    var isActivateButtonDisabled: Bool {
        restoreToken.isEmpty || password.isEmpty || confirmPassword.isEmpty || password != confirmPassword
    }
}

class ResultInfo: ObservableObject {
    @Published var showingPopover: Bool = false
    @Published var message: String = ""
    @Published var isError: Bool = false
    @Published var isBack: Bool = true
}


extension String {
    func toDateTime() -> String {
        let formatter = DateFormatter()
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX") // set locale to reliable US_POSIX
        dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        guard let date = dateFormatter.date(from: self) else { return "" }
        return formatter.string(from: date)
    }
}
