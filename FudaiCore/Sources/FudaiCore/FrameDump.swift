// FrameDump.swift —— 把识别用的帧落盘成 PNG，方便在「文件」App 里看 OCR 到底看到了什么
import Foundation
import UIKit
import CoreGraphics

public enum FrameDump {
    public static func savePNG(_ img: CGImage, to url: URL) {
        guard let data = UIImage(cgImage: img).pngData() else { return }
        try? data.write(to: url, options: .atomic)
    }
}
