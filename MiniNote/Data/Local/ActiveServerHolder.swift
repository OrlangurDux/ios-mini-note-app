//
//  ActiveServerHolder.swift
//  MiniNote
//
//  Аналог RoutingInterceptor (§3 ТЗ): APIClient читает baseURL отсюда прямо перед каждым
//  запросом, а не один раз при создании клиента — смена сервера действует со следующего вызова.
//

import Foundation

actor ActiveServerHolder {
    static let shared = ActiveServerHolder()

    private(set) var baseURL: String = ""

    func update(baseURL: String) {
        self.baseURL = baseURL
    }
}
