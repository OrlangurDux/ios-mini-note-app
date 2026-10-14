// swift-tools-version: 5.9
// Локальная копия LabeeHive/SwiftMilkdown 1.4.0 (MIT, см. LICENSE) — вендорена, чтобы
// добавить MilkdownCommander: исходный пакет не выставляет наружу ни WKWebView, ни команд
// форматирования, а без них невозможно сделать нативную панель инструментов.
import PackageDescription

let package = Package(
  name: "SwiftMilkdown",
  platforms: [
    .macOS(.v12),
    .iOS(.v15),
  ],
  products: [
    .library(
      name: "SwiftMilkdown",
      targets: ["SwiftMilkdown"]
    )
  ],
  targets: [
    .target(
      name: "SwiftMilkdown",
      resources: [
        .copy("Resources/Editor")
      ]
    )
  ]
)
