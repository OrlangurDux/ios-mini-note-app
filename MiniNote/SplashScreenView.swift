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
                GeometryReader { proxy in
                    Image(Self.splashImageName(for: proxy.size))
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .ignoresSafeArea()
                .accessibilityLabel("MiniNote")
            }
        }
        .onAppear {
            // §6.17 ТЗ: на iOS искусственная задержка не нужна и не рекомендуется HIG —
            // валидность токена проверяется синхронно по локальному exp, стартовый экран
            // выбирается мгновенно; статичный Launch Screen системы закрывает первый кадр.
            self.isActive = true
        }
    }

    /// Сплэш из MiniNoteAppPack/Splash — четыре варианта одной центрированной композиции
    /// в разных пропорциях. Берём тот, чьи пропорции ближе всего к окну/экрану, и заполняем
    /// им всю площадь (.fill) — обрезка по краям минимальна и задевает только облака фона.
    private static let splashVariants: [(name: String, aspect: CGFloat)] = [
        ("SplashPortraitTall", 852.0 / 1846.0),
        ("SplashPortrait", 941.0 / 1672.0),
        ("SplashLandscape", 1586.0 / 992.0),
        ("SplashLandscapeWide", 1846.0 / 852.0)
    ]

    private static func splashImageName(for size: CGSize) -> String {
        guard size.width > 0, size.height > 0 else { return "SplashPortrait" }
        let aspect = size.width / size.height
        // Сравниваем в логарифмической шкале: 2:1 и 1:2 одинаково далеки от квадрата.
        return splashVariants.min { abs(log($0.aspect / aspect)) < abs(log($1.aspect / aspect)) }!.name
    }
}

struct SplashScreenView_Previews: PreviewProvider {
    static var previews: some View {
        SplashScreenView()
    }
}
