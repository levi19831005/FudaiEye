// TemplateMatcher.swift
// 粗粒度模板匹配（盒式下采样 + 积分图 + NCC），用于没有文字的图标类目标（福袋图标、关闭 × 等）
// 模板放 App 沙盒 Documents/FudaiEye/templates/*.png，文件名即标签（如 fudai.png -> "fudai"）

import Foundation
import UIKit

public struct Template {
    public let name: String
    public let priority: Int
    public let w: Int
    public let h: Int
    public let gray: [Float]     // 0..1，行优先

    public init(name: String, priority: Int, w: Int, h: Int, gray: [Float]) {
        self.name = name; self.priority = priority; self.w = w; self.h = h; self.gray = gray
    }
}

public enum TemplateBank {
    /// 从目录加载所有 png（文件名=标签，默认优先级 20；同目录下 名字.txt 可写优先级数字）
    public static func load(dir: URL) -> [Template] {
        var out: [Template] = []
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return out }
        let exts: Set<String> = ["png", "jpg", "jpeg"]
        for u in items where exts.contains(u.pathExtension.lowercased()) {
            guard let img = UIImage(contentsOfFile: u.path)?.cgImage else { continue }
            let name = u.deletingPathExtension().lastPathComponent
            let prioFile = u.deletingPathExtension().appendingPathExtension("txt")
            var prio = 20
            if let s = try? String(contentsOf: prioFile), let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { prio = v }
            if let t = makeTemplate(name: name, priority: prio, cg: img) { out.append(t) }
        }
        return out
    }

    static func makeTemplate(name: String, priority: Int, cg: CGImage) -> Template? {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, w <= 400, h <= 400 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var g = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let r = Float(buf[i * 4]), gg = Float(buf[i * 4 + 1]), b = Float(buf[i * 4 + 2])
            g[i] = (0.299 * r + 0.587 * gg + 0.114 * b) / 255.0
        }
        return Template(name: name, priority: priority, w: w, h: h, gray: g)
    }
}

public enum TemplateMatcher {

    /// 把 BGRA 帧盒式下采样成灰度
    static func grayFrame(_ f: RawFrame, scale: Int) -> (w: Int, h: Int, px: [Float])? {
        let sw = f.width / scale, sh = f.height / scale
        guard sw > 8, sh > 8 else { return nil }
        var out = [Float](repeating: 0, count: sw * sh)
        let bgra = f.bgra
        let rowBytes = f.width * 4
        for y in 0..<sh {
            for x in 0..<sw {
                var acc: Float = 0
                for dy in 0..<scale {
                    let base = (y * scale + dy) * rowBytes
                    for dx in 0..<scale {
                        let p = base + (x * scale + dx) * 4
                        let b = Float(bgra[p]), g = Float(bgra[p + 1]), r = Float(bgra[p + 2])
                        acc += 0.114 * b + 0.587 * g + 0.299 * r
                    }
                }
                out[y * sw + x] = acc / Float(scale * scale) / 255.0
            }
        }
        return (sw, sh, out)
    }

    static func grayTemplate(_ t: Template, scale: Int) -> (w: Int, h: Int, px: [Float])? {
        let tw = t.w / scale, th = t.h / scale
        guard tw >= 3, th >= 3 else { return nil }
        var out = [Float](repeating: 0, count: tw * th)
        for y in 0..<th {
            for x in 0..<tw {
                var acc: Float = 0
                for dy in 0..<scale {
                    for dx in 0..<scale {
                        acc += t.gray[(y * scale + dy) * t.w + (x * scale + dx)]
                    }
                }
                out[y * tw + x] = acc / Float(scale * scale)
            }
        }
        return (tw, th, out)
    }

    public static func match(frame: RawFrame, templates: [Template], minScore: Float, scale: Int) -> [Detection] {
        guard let fg = grayFrame(frame, scale: scale) else { return [] }
        var out: [Detection] = []
        for t in templates {
            guard let tg = grayTemplate(t, scale: scale) else { continue }
            let tw = tg.w, th = tg.h
            guard tw < fg.w, th < fg.h else { continue }
            // 模板统计量
            var tsum: Float = 0, tsq: Float = 0
            for v in tg.px { tsum += v; tsq += v * v }
            let n = Float(tw * th)
            let tmean = tsum / n
            let tvar = max(tsq / n - tmean * tmean, 1e-6)
            let tstd = tvar.squareRoot()

            // 帧的积分图（用于 O(1) 求窗口均值/方差）
            let iw = fg.w + 1, ih = fg.h + 1
            var ii = [Float](repeating: 0, count: iw * ih)
            var ii2 = [Float](repeating: 0, count: iw * ih)
            for y in 0..<fg.h {
                var rs: Float = 0, rs2: Float = 0
                for x in 0..<fg.w {
                    let v = fg.px[y * fg.w + x]
                    rs += v; rs2 += v * v
                    ii[(y + 1) * iw + (x + 1)] = ii[y * iw + (x + 1)] + rs
                    ii2[(y + 1) * iw + (x + 1)] = ii2[y * iw + (x + 1)] + rs2
                }
            }
            func boxSum(_ t: [Float], _ x: Int, _ y: Int) -> Float {
                let a = t[(y + th) * iw + (x + tw)]
                let b = t[y * iw + (x + tw)]
                let c = t[(y + th) * iw + x]
                let d = t[y * iw + x]
                return a - b - c + d
            }

            var best: Float = -1
            var bestX = 0, bestY = 0
            for y in 0...(fg.h - th) {
                for x in 0...(fg.w - tw) {
                    let s = boxSum(ii, x, y)
                    let s2 = boxSum(ii2, x, y)
                    let wmean = s / n
                    let wvar = max(s2 / n - wmean * wmean, 1e-6)
                    var dot: Float = 0
                    for ty in 0..<th {
                        let frow = (y + ty) * fg.w + x
                        let trow = ty * tw
                        for tx in 0..<tw {
                            dot += fg.px[frow + tx] * tg.px[trow + tx]
                        }
                    }
                    let cov = dot / n - wmean * tmean
                    let ncc = cov / (tstd * wvar.squareRoot())
                    if ncc > best { best = ncc; bestX = x; bestY = y }
                }
            }
            if best >= minScore {
                let nx = (Double(bestX) + Double(tw) / 2.0) / Double(fg.w)
                let ny = (Double(bestY) + Double(th) / 2.0) / Double(fg.h)
                let box = CGRect(x: Double(bestX) / Double(fg.w), y: Double(bestY) / Double(fg.h),
                                 width: Double(tw) / Double(fg.w), height: Double(th) / Double(fg.h))
                out.append(Detection(label: t.name, score: best, nx: nx, ny: ny, box: box,
                                     source: "tpl", priority: t.priority))
            }
        }
        return out
    }
}

