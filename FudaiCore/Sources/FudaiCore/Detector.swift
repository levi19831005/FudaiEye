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
    public var minBoxHeight: Double = 0.018  // 文字框归一化高度下限，过滤弹幕里的小字
    public var maxTextLength: Int = 8        // 命中字符串最大长度，过滤长句弹幕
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

    public static func ocr(_ img: CGImage, keywords: [Keyword], cfg: DetectConfig) -> [Detection] {
        guard !keywords.isEmpty else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        req.usesLanguageCorrection = false
        req.minimumTextHeight = Float(cfg.minBoxHeight)
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do { try handler.perform([req]) } catch { return [] }

        var out: [Detection] = []
        for obs in (req.results ?? []) {
            guard let cand = obs.topCandidates(1).first else { continue }
            if cand.confidence < cfg.minScore { continue }
            let text = cand.string.replacingOccurrences(of: " ", with: "")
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
        return out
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
