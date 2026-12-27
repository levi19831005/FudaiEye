// Settings.swift
import Foundation
import Combine
import FudaiCore

final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var autoTapEnabled: Bool { didSet { d.set(autoTapEnabled, forKey: "autoTapEnabled") } }
    @Published var dryRun: Bool { didSet { d.set(dryRun, forKey: "dryRun") } }
    @Published var overlayEnabled: Bool {
        didSet {
            d.set(overlayEnabled, forKey: "overlayEnabled")
            OverlayManager.shared.setEnabled(overlayEnabled)
        }
    }
    @Published var keepAliveEnabled: Bool {
        didSet {
            d.set(keepAliveEnabled, forKey: "keepAliveEnabled")
            KeepAliveAudio.shared.setActive(keepAliveEnabled)
        }
    }
    @Published var ocrEnabled: Bool { didSet { d.set(ocrEnabled, forKey: "ocrEnabled") } }
    @Published var templateEnabled: Bool { didSet { d.set(templateEnabled, forKey: "templateEnabled") } }
    @Published var minScore: Double { didSet { d.set(minScore, forKey: "minScore") } }
    @Published var templateMinScore: Double { didSet { d.set(templateMinScore, forKey: "templateMinScore") } }
    @Published var minBoxHeight: Double { didSet { d.set(minBoxHeight, forKey: "minBoxHeight") } }
    @Published var tapIntervalMs: Double { didSet { d.set(tapIntervalMs, forKey: "tapIntervalMs") } }
    @Published var cooldownMs: Double { didSet { d.set(cooldownMs, forKey: "cooldownMs") } }
    @Published var rotationRaw: Int { didSet { d.set(rotationRaw, forKey: "rotationRaw") } }
    @Published var keywordsText: String { didSet { d.set(keywordsText, forKey: "keywordsText") } }
    @Published var templatePriorityText: String { didSet { d.set(templatePriorityText, forKey: "templatePriorityText") } }

    var rotation: FrameRotation { FrameRotation(rawValue: rotationRaw) ?? .auto }

    /// 每行 "关键词,优先级"，优先级越小越先点
    var keywords: [Keyword] {
        keywordsText.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).compactMap { line in
            let parts = line.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let w = parts.first, !w.isEmpty else { return nil }
            let p = parts.count > 1 ? (Int(parts[1]) ?? 10) : 10
            return Keyword(w, p)
        }
    }

    var templatePriorities: [String: Int] {
        var m: [String: Int] = [:]
        for line in templatePriorityText.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let parts = line.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if let n = parts.first, !n.isEmpty, parts.count > 1, let p = Int(parts[1]) { m[n] = p }
        }
        return m
    }

    private init() {
        let ud = UserDefaults.standard
        ud.register(defaults: [
            "autoTapEnabled": false,
            "dryRun": false,
            "overlayEnabled": true,
            "keepAliveEnabled": true,
            "ocrEnabled": true,
            "templateEnabled": true,
            "minScore": 0.45,
            "templateMinScore": 0.70,
            "minBoxHeight": 0.012,
            "tapIntervalMs": 800.0,
            "cooldownMs": 3000.0,
            "rotationRaw": 0,
            "keywordsText": "立即参与,0\n参与福袋,1\n参与抽奖,2\n去参与,3\n参与,4\n福袋,5\n发送,6\n关注主播,7\n加入粉丝团,8\n我知道了,9\n知道了,10",
            "templatePriorityText": "fudai,10\nclose,12",
        ])
        autoTapEnabled = ud.bool(forKey: "autoTapEnabled")
        dryRun = ud.bool(forKey: "dryRun")
        overlayEnabled = ud.bool(forKey: "overlayEnabled")
        keepAliveEnabled = ud.bool(forKey: "keepAliveEnabled")
        ocrEnabled = ud.bool(forKey: "ocrEnabled")
        templateEnabled = ud.bool(forKey: "templateEnabled")
        minScore = ud.double(forKey: "minScore")
        templateMinScore = ud.double(forKey: "templateMinScore")
        minBoxHeight = ud.double(forKey: "minBoxHeight")
        tapIntervalMs = ud.double(forKey: "tapIntervalMs")
        cooldownMs = ud.double(forKey: "cooldownMs")
        rotationRaw = ud.integer(forKey: "rotationRaw")
        keywordsText = ud.string(forKey: "keywordsText") ?? ""
        // 迁移：老版本存的词表里没有「福袋」，补一条（福袋挂件下面一般有「福袋」两个字）
        if !keywordsText.contains("福袋") {
            keywordsText += "\n福袋,5"
        }
        templatePriorityText = ud.string(forKey: "templatePriorityText") ?? ""
    }
}




