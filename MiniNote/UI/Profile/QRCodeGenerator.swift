//
//  QRCodeGenerator.swift
//  MiniNote
//
//  §6.13: QR для настройки TOTP из otpauth:// URL — нативный CIFilter, без сторонней библиотеки.
//

import SwiftUI
import CoreImage.CIFilterBuiltins

enum QRCodeGenerator {
    static func image(from string: String) -> Image? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        #if os(iOS)
        return Image(uiImage: UIImage(cgImage: cgImage))
        #elseif os(macOS)
        let size = NSSize(width: scaled.extent.width, height: scaled.extent.height)
        return Image(nsImage: NSImage(cgImage: cgImage, size: size))
        #else
        return nil
        #endif
    }
}
