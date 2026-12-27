// Detector.swift
// 福袋识别：Vision OCR 找中文按钮（参与/立即参与/发送/关注…）+ 模板匹配兜底（图标类目标）
// 坐标统一输出为「正向帧归一化坐标，左上角原点」

import Foundation
import Vision
import CoreGraphics
import ImageIO

public struct DetectConfig {
    public var useOCR: Bool = true
    public var useTemplate: Bool = true
    public var minScore: Float = 0.30        // OCR 置信度下限
    public var minBoxHeight: Double = 0.012  // 文字框归一化高度下限，过滤弹幕里的小字
    public var maxTextLength: Int = 12        // 命中字符串最大长度，过滤长句弹幕
    public var templateMinScore: Float = 0.80
    public var templateScale: Int = 8        // 模板匹配下采样倍数

    public init() {}
}

public enum FudaiDetector {

    /// BGRA8888 -> CGImage（Vision 输入）
    public static func makeCGImage(_ f: RawFrame) -> CGImage? {
        let w = f.width, h = f.height
        guard w > 0, h > 0, f.bgra.count >= w * h * 4 else { return nil }
        let data = Data(f.bgra)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 最近一次 OCR 看到的原始文本（带置信度），供日志排查"是没帧还是没认出来"
    public static var lastOCRStrings: [String] = []
    public static var lastOCRError: String? = nil
    public static var supportedLanguages: [String] = []
    private static var loggedLanguages = false

    public static func ocr(_ img: CGImage, keywords: [Keyword], cfg: DetectConfig) -> [Detection] {
        guard !keywords.isEmpty else { return [] }
        let req = VNRecognizeTextRequest()
        // 关键：中文必须用 .accurate。.fast 不支持 zh-Hans，perform 会抛错 -> 0 结果
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.008
        if !loggedLanguages {
            loggedLanguages = true
            supportedLanguages = (try? req.supportedRecognitionLanguages()) ?? []
        }
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do {
            try handler.perform([req])
            lastOCRError = nil
        } catch {
            lastOCRError = "perform 失败: \(error.localizedDescription)"
            lastOCRStrings = []
            return []
        }

        var out: [Detection] = []
        var seen: [String] = []
        for obs in (req.results ?? []) {
            guard let cand = obs.topCandidates(1).first else { continue }
            let raw = cand.string
            if seen.count < 16 { seen.append(String(format: "%@@%.2f", raw, cand.confidence)) }
            if cand.confidence < cfg.minScore { continue }
            let text = FudaiDetector.normalize(raw)
            if text.count > cfg.maxTextLength { continue }
            let bb = obs.boundingBox   // 归一化，左下角原点
            if Double(bb.height) < cfg.minBoxHeight { continue }
            for k in keywords {
                if text.contains(k.text) {
                    let box = CGRect(x: Double(bb.minX), y: 1.0 - Double(bb.maxY),
                                     width: Double(bb.width), height: Double(bb.height))
                    out.append(Detection(label: k.text, score: cand.confidence,
                                         nx: Double(bb.midX), ny: 1.0 - Double(bb.midY),
                                         box: box, source: "ocr", priority: k.priority))
                    break
                }
            }
        }
        lastOCRStrings = seen
        return out
    }

    /// 调试用：对任意 CGImage 跑一次"不做任何过滤"的 OCR，返回全部文本
    public static func debugOCR(_ img: CGImage) -> (strings: [String], error: String?) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        req.usesLanguageCorrection = true
        req.minimumTextHeight = 0.0
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do {
            try handler.perform([req])
        } catch {
            return ([], "perform 失败: \(error.localizedDescription)")
        }
        let res = (req.results ?? []).compactMap { $0.topCandidates(1).first }
        let strs = res.map { String(format: "%@@%.2f", $0.string, $0.confidence) }
        return (strs, nil)
    }

    /// 去掉空白与常见标点，方便关键词命中
    public static func normalize(_ s: String) -> String {
        let drop = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        return String(s.unicodeScalars.filter { !drop.contains($0) })
    }

    /// 一次完整识别：OCR + 模板匹配
    public static func detect(frame: RawFrame, keywords: [Keyword], templates: [Template],
                              cfg: DetectConfig) -> [Detection] {
        var all: [Detection] = []
        if cfg.useOCR, let img = makeCGImage(frame) {
            all.append(contentsOf: ocr(img, keywords: keywords, cfg: cfg))
        }
        if cfg.useTemplate, !templates.isEmpty {
            all.append(contentsOf: TemplateMatcher.match(frame: frame, templates: templates,
                                                         minScore: cfg.templateMinScore,
                                                         scale: cfg.templateScale))
        }
        all.sort { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            return a.score > b.score
        }
        return all
    }
}



