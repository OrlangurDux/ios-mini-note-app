//
//  SplashScreenView.swift
//  MiniNote
//
//  Created by Orlangur on 23.04.2024.
//
import SwiftUI

struct SplashScreenView: View {
    @State private var isActive: Bool = false

    // Раньше переход на ContentView шёл через platformFullScreenCover, который на macOS
    // резолвится в .sheet — из-за этого весь app-контент жил внутри модального листа, а любой
    // .sheet, открытый из экранов внутри него (добавление сервера, ввод mfa-кода, настройка
    // 2FA), становился вложенным sheet-в-sheet — на macOS это ненадёжно вплоть до того, что
    // второй уровень не открывается/не реагирует на клик. Простая подмена содержимого по
    // состоянию не имеет этой проблемы и корректна на обеих платформах.
    var body: some View {
        Group {
            if isActive {
                ContentView()
                    .environmentObject(UserData())
            } else {
                Image("SplashScreen")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 300, height: 200)
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2){
                self.isActive = true
            }
        }
    }
}

struct SplashScreenView_Previews: PreviewProvider {
    static var previews: some View {
        SplashScreenView()
    }
}
