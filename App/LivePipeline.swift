// LivePipeline.swift
// 主循环：取帧 → 正方向 → OCR/模板识别 → 选最高优先级目标 → HID 注入点击 → 刷新悬浮标注

import Foundation
import UIKit
import FudaiCore

final class LivePipeline {
    static let shared = LivePipeline()

    private let server = FrameServer()
    private let workQueue = DispatchQueue(label: "com.local.fudaieye.pipeline", qos: .userInitiated)
    private let tickQueue = DispatchQueue(label: "com.local.fudaieye.tick", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastTs: UInt64 = 0
    private var lastFrameAt: CFTimeInterval = 0
    private var lastTapAt: [String: CFTimeInterval] = [:]
    private var lastAnyTap: CFTimeInterval = 0
    private var templates: [Template] = []
    private var templatesLoadedAt: CFTimeInterval = 0
    private var started = false
    private var frameCounter = 0
    private var lastOcrLogAt: CFTimeInterval = 0
    private var lastDumpAt: CFTimeInterval = 0
    private var lastFrame: RawFrame?

    var templatesDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("FudaiEye/templates", isDirectory: true)
    }

    func start() {
        guard !started else { return }
        started = true
        _ = server.start()
        try? FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        // 内置模板：以 base64 存在 bundle 里（.png 会被 Xcode 的 copypng 重编码成全黑，实测过）
        if let urls = Bundle.main.urls(forResourcesWithExtension: "b64", subdirectory: nil) {
            for u in urls {
                guard let b64 = try? String(contentsOf: u, encoding: .utf8),
                      let data = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                let name = u.deletingPathExtension().lastPathComponent + ".png"
                let dst = templatesDir.appendingPathComponent(name)
                if (try? Data(contentsOf: dst)) != data {
                    try? data.write(to: dst, options: .atomic)
                    AppModel.shared.log("已写入内置模板 \(name) (\(data.count) 字节)")
                }
            }
        }
        let t = DispatchSource.makeTimerSource(queue: tickQueue)
        t.schedule(deadline: .now() + 0.3, repeating: .milliseconds(250))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        let kw = Settings.shared.keywords
        AppModel.shared.log("pipeline 启动，监听 127.0.0.1:\(FrameProtocol.defaultPort)，关键词 \(kw.count) 条，OCR=\(Settings.shared.ocrEnabled)，模板 \(templates.count) 个")
    }

    private func reloadTemplatesIfNeeded() {
        let now = CFAbsoluteTimeGetCurrent()
        if now - templatesLoadedAt < 5 { return }
        templatesLoadedAt = now
        let prio = Settings.shared.templatePriorities
        let loaded = TemplateBank.load(dir: templatesDir).map {
            Template(name: $0.name, priority: prio[$0.name] ?? $0.priority, w: $0.w, h: $0.h, gray: $0.gray)
        }
        if loaded.count != templates.count || loaded.map({ $0.name }) != templates.map({ $0.name }) {
            AppModel.shared.log("模板重载: \(loaded.count) 个 -> " + (loaded.isEmpty ? "(空)" : loaded.map { "\($0.name)(\($0.w)x\($0.h))" }.joined(separator: ",")))
        }
        templates = loaded
    }

    private func tick() {
        let now = CFAbsoluteTimeGetCurrent()
        guard let raw = server.latest else {
            DispatchQueue.main.async {
                AppModel.shared.broadcastLive = false
                AppModel.shared.statusText = "等待录屏广播…（点上面圆形按钮开录屏）"
            }
            OverlayManager.shared.update(OverlayState(detections: [],
                banner: "无画面：先点广播按钮开录屏", tappedLabel: nil))
            return
        }
        if raw.timestampMs == lastTs {
            if now - lastFrameAt > 3.0 {
                DispatchQueue.main.async {
                    AppModel.shared.broadcastLive = false
                    AppModel.shared.statusText = "画面已停，检查录屏广播是否还开着"
                }
                OverlayManager.shared.update(OverlayState(detections: [],
                    banner: "画面已停：检查录屏广播", tappedLabel: nil))
            }
            return
        }
        lastTs = raw.timestampMs
        lastFrameAt = now
        DispatchQueue.main.async {
            AppModel.shared.broadcastLive = true
            AppModel.shared.statusText = "录屏中，正在识别"
        }
        workQueue.async { [weak self] in self?.step(raw) }
    }

    /// 「保存当前帧」按钮：把最近一帧带时间戳存到 Documents/FudaiEye/captures/frame_YYYYMMDD_HHMMSS.png
    func saveCurrentFrame() {
        workQueue.async { [weak self] in
            guard let self = self, let f = self.lastFrame else {
                AppModel.shared.log("保存当前帧失败：还没收到画面")
                return
            }
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd_HHmmss"
            let name = "frame_\(df.string(from: Date())).png"
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dir = docs.appendingPathComponent("FudaiEye/captures", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let cg = FudaiDetector.makeCGImage(f) else {
                AppModel.shared.log("保存当前帧失败：CGImage 为空")
                return
            }
            FrameDump.savePNG(cg, to: dir.appendingPathComponent(name))
            let best = TemplateMatcher.lastBest.map { String(format: "%@:%.2f", $0.name, $0.score) } ?? "-"
            AppModel.shared.log("已保存当前帧 \(name) (\(f.width)x\(f.height)) 模板最高=\(best)")
        }
    }

    private func step(_ raw: RawFrame) {
        let s = Settings.shared
        let oriented = FrameGeometry.orient(raw, mode: s.rotation)
        let frame = oriented.frame
        lastFrame = frame
        reloadTemplatesIfNeeded()

        var cfg = DetectConfig()
        cfg.useOCR = s.ocrEnabled
        cfg.useTemplate = s.templateEnabled
        cfg.minScore = Float(s.minScore)
        cfg.templateMinScore = Float(s.templateMinScore)
        cfg.minBoxHeight = s.minBoxHeight

        // 每 2 秒把送进 OCR 的那张图落盘，Files App -> 我的 iPhone -> 福袋助手 -> FudaiEye/frame.png
        let dumpNow = CFAbsoluteTimeGetCurrent()
        if dumpNow - lastDumpAt > 2.0 {
            lastDumpAt = dumpNow
            if let cgDump = FudaiDetector.makeCGImage(frame) {
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                FrameDump.savePNG(cgDump, to: docs.appendingPathComponent("FudaiEye/frame.png"))
            } else {
                AppModel.shared.log("makeCGImage 失败 w=\(frame.width) h=\(frame.height) bytes=\(frame.bgra.count)")
            }
        }

        var bsum = 0, bn = 0, bi = 0
        let bl = frame.bgra.count
        while bi < bl { bsum += Int(frame.bgra[bi]); bn += 1; bi += 4001 }
        let brightness = bn > 0 ? bsum / bn : 0

        let t0 = CFAbsoluteTimeGetCurrent()
        let dets = FudaiDetector.detect(frame: frame, keywords: s.keywords, templates: templates, cfg: cfg)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        var tapped: String? = nil
        let now = CFAbsoluteTimeGetCurrent()
        if s.autoTapEnabled && !s.dryRun, let best = dets.first {
            let okCool = (lastTapAt[best.label] ?? 0) + s.cooldownMs / 1000.0 < now
            let okGap = lastAnyTap + s.tapIntervalMs / 1000.0 < now
            if okCool && okGap {
                let p = FrameGeometry.inverseMap(rotation: oriented.rotation, nx: best.nx, ny: best.ny)
                if hid_injector_tap(p.0, p.1) {
                    lastTapAt[best.label] = now
                    lastAnyTap = now
                    tapped = best.label
                    AppModel.shared.log(String(format: "点击 %@ score=%.2f src=%@ -> (%.3f, %.3f)",
                                               best.label, best.score, best.source, p.0, p.1))
                    DispatchQueue.main.async { AppModel.shared.taps += 1 }
                } else {
                    AppModel.shared.log("HID 注入不可用（需 TrollStore 安装）")
                }
            }
        }

        let banner = dets.first.map { String(format: "下一步: %@ (%.2f)", $0.label, $0.score) } ?? "未发现目标"
        if dets.isEmpty && now - lastOcrLogAt > 2.0 {
            lastOcrLogAt = now
            let err = FudaiDetector.lastOCRError ?? "无错误"
            let seen = FudaiDetector.lastOCRStrings.joined(separator: " | ")
            let tplBest = TemplateMatcher.lastBest.map { String(format: "%@:%.2f", $0.name, $0.score) } ?? "-"
            AppModel.shared.log(String(format: "未命中 %.0fms %dx%d 亮度=%d 源格式=%@ | 模板最高=%@ | OCR=%@ | 看到: %@",
                                       ms, frame.width, frame.height, brightness,
                                       FrameProtocol.fourCC(FrameServer.lastPixelFormat), tplBest, err,
                                       seen.isEmpty ? "(空)" : seen))
        }
        OverlayManager.shared.update(OverlayState(detections: dets, banner: banner, tappedLabel: tapped))

        frameCounter += 1
        let shot: UIImage? = (frameCounter % 4 == 0) ? FudaiDetector.makeCGImage(frame).map { UIImage(cgImage: $0) } : nil
        let stats = String(format: "目标 %d 个 · 识别 %dms · 帧 %dx%d", dets.count, Int(ms), frame.width, frame.height)
        DispatchQueue.main.async {
            AppModel.shared.decisionText = banner
            AppModel.shared.statsText = stats
            if let shot = shot { AppModel.shared.previewImage = shot }
        }
    }
}













