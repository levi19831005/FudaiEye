// AppModel.swift
import Foundation
import Combine
import UIKit

final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var statusText: String = "正在初始化…"
    @Published var broadcastLive: Bool = false
    @Published var decisionText: String = "等待画面…"
    @Published var statsText: String = ""
    @Published var previewImage: UIImage? = nil
    @Published var taps: Int = 0
    @Published var hidAvailable: Bool = false
    @Published var logLines: [String] = []

    private init() { hidAvailable = hid_injector_available() }

    func refreshHID() { hidAvailable = hid_injector_available() }

    func log(_ s: String) {
        let line = "[\(Self.tf.string(from: Date()))] \(s)"
        DispatchQueue.main.async {
            self.logLines.insert(line, at: 0)
            if self.logLines.count > 80 { self.logLines.removeLast(self.logLines.count - 80) }
        }
    }

    private static let tf: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
}
