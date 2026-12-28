// TemplateMatcher.swift
// 模板匹配（灰度 + 积分图 + NCC）。自适应下采样：保证下采样后模板短边 >= 12px，
// 这样 30x24 这种小图标也不会被 8 倍下采样压成 3x3 废掉。
// 模板放 Documents/FudaiEye/templates/，文件名即标签（fudai.jpg -> "fudai"）

import Foundation
import UIKit

public struct Template {
    public let name: String
    public let priority: Int
    public let w: Int
    public let h: Int
    public let gray: [Float]

    public init(name: String, priority: Int, w: Int, h: Int, gray: [Float]) {
        self.name = name; self.priority = priority; self.w = w; self.h = h; self.gray = gray
    }
}

public enum TemplateBank {
    public static func load(dir: URL) -> [Template] {
        var out: [Template] = []
        var byName: [String: Template] = [:]
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return out }
        let exts: Set<String> = ["png", "jpg", "jpeg"]
        for u in items where exts.contains(u.pathExtension.lowercased()) {
            guard let img = UIImage(contentsOfFile: u.path)?.cgImage else { continue }
            let name = u.deletingPathExtension().lastPathComponent
            if let img0 = UIImage(contentsOfFile: u.path)?.cgImage, min(img0.width, img0.height) < 28 {
                NSLog("[FudaiEye] 跳过过小模板 %@ (%dx%d)", name, img0.width, img0.height)
                continue
            }
            let prioFile = u.deletingPathExtension().appendingPathExtension("txt")
            var prio = 20
            if let s = try? String(contentsOf: prioFile), let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { prio = v }
            if let t = makeTemplate(name: name, priority: prio, cg: img) {
                // 同名模板（如 fudai.jpg + fudai.png）只留大的那张
                if let old = byName[name] {
                    if min(t.w, t.h) > min(old.w, old.h) { byName[name] = t }
                } else {
                    byName[name] = t
                }
            }
        }
        out = byName.values.sorted { $0.name < $1.name }
        return out
    }

    static func makeTemplate(name: String, priority: Int, cg: CGImage) -> Template? {
        let w = cg.width, h = cg.height
        guard w >= 8, h >= 8, w <= 400, h <= 400 else { return nil }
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

    public struct Best {
        public let name: String
        public let score: Float
        public let nx: Double
        public let ny: Double
    }

    /// 最近一次匹配里得分最高的模板（不管有没有过阈值），用于日志调参
    public static var lastBest: Best? = nil

    static func grayFrame(_ f: RawFrame, scale: Int) -> (w: Int, h: Int, px: [Float])? {
        let sw = f.width / scale, sh = f.height / scale
        guard sw > 8, sh > 8 else { return nil }
        var out = [Float](repeating: 0, count: sw * sh)
        let bgra = f.bgra
        let rowBytes = f.width * 4
        let s2 = scale * scale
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
                out[y * sw + x] = acc / Float(s2) / 255.0
            }
        }
        return (sw, sh, out)
    }

    static func grayTemplate(_ t: Template, scale: Int) -> (w: Int, h: Int, px: [Float])? {
        let tw = t.w / scale, th = t.h / scale
        guard tw >= 6, th >= 6 else { return nil }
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

    /// 取 RawFrame 某块区域的平均 RGB（0..1）
    static func meanColor(_ f: RawFrame, x: Int, y: Int, w: Int, h: Int) -> (r: Float, g: Float, b: Float) {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(f.width, x + w), y1 = min(f.height, y + h)
        guard x1 > x0, y1 > y0 else { return (0, 0, 0) }
        let sx = max(1, (x1 - x0) / 10), sy = max(1, (y1 - y0) / 10)
        var sr: Float = 0, sg: Float = 0, sb: Float = 0, n: Float = 0
        var yy = y0
        while yy < y1 {
            var xx = x0
            while xx < x1 {
                let p = (yy * f.width + xx) * 4
                sb += Float(f.bgra[p]); sg += Float(f.bgra[p + 1]); sr += Float(f.bgra[p + 2])
                n += 1
                xx += sx
            }
            yy += sy
        }
        guard n > 0 else { return (0, 0, 0) }
        return (sr / n / 255, sg / n / 255, sb / n / 255)
    }

    public static func match(frame: RawFrame, templates: [Template], minScore: Float) -> [Detection] {
        var out: [Detection] = []
        var bestOverall: Best? = nil
        var frameCache: [Int: (w: Int, h: Int, px: [Float])] = [:]

        for t in templates {
            let short = min(t.w, t.h)
            let scale = max(1, min(4, short / 12))          // 短边 12~23 ->1, 24~47 ->2, 48~95 ->3, >=96 ->4
            let fg: (w: Int, h: Int, px: [Float])
            if let c = frameCache[scale] { fg = c }
            else if let c = grayFrame(frame, scale: scale) { frameCache[scale] = c; fg = c }
            else { continue }

            guard let tg = grayTemplate(t, scale: scale) else { continue }
            let tw = tg.w, th = tg.h
            guard tw < fg.w, th < fg.h else { continue }
            let step = (scale == 1) ? 3 : 2

            var tsum: Float = 0, tsq: Float = 0
            for v in tg.px { tsum += v; tsq += v * v }
            let n = Float(tw * th)
            let tmean = tsum / n
            let tvar = tsq / n - tmean * tmean
            if tvar <= 1e-4 { continue }        // 模板太平（无纹理），NCC 不可靠，跳过
            let tstd = tvar.squareRoot()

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
            @inline(__always) func boxSum(_ t: [Float], _ x: Int, _ y: Int) -> Float {
                t[(y + th) * iw + (x + tw)] - t[y * iw + (x + tw)] - t[(y + th) * iw + x] + t[y * iw + x]
            }

            var best: Float = -1
            var bestX = 0, bestY = 0
            // 福袋挂件固定在画面上部（实测 y≈0.17），只搜 5%~35% 高度：既提速又去误检
            let roiTop = Int(Double(fg.h) * 0.05)
            let roiBottom = min(fg.h - th, Int(Double(fg.h) * 0.35))
            var y = roiTop
            while y <= roiBottom {
                var x = 0
                while x <= fg.w - tw {
                    let s = boxSum(ii, x, y)
                    let s2 = boxSum(ii2, x, y)
                    let wmean = s / n
                    let wvar = s2 / n - wmean * wmean
                    // 关键：窗口方差太小（纯色区域）直接跳过。
                    // 之前用 max(wvar, 1e-6) 兜底，会把噪声除以 0.001 -> NCC 出现 6.85 / 8.49 这种非物理分数
                    if wvar <= 1e-4 { x += step; continue }
                    var dot: Float = 0
                    for ty in 0..<th {
                        let frow = (y + ty) * fg.w + x
                        let trow = ty * tw
                        for tx in 0..<tw { dot += fg.px[frow + tx] * tg.px[trow + tx] }
                    }
                    var ncc = (dot / n - wmean * tmean) / (tstd * wvar.squareRoot())
                    if ncc > 1 { ncc = 1 } else if ncc < -1 { ncc = -1 }
                    if ncc > best { best = ncc; bestX = x; bestY = y }
                    x += step
                }
                y += step
            }

            // 粗搜索步长 2 会错过最佳对齐（实测同一点 0.66 vs 0.92），在最佳点附近按步长 1 精修
            if best > -1 {
                let cy = bestY, cx = bestX
                for dy in -2...2 {
                    for dx in -2...2 {
                        let yy = cy + dy, xx = cx + dx
                        if yy < 0 || xx < 0 || yy + th > fg.h || xx + tw > fg.w { continue }
                        let s = boxSum(ii, xx, yy)
                        let s2 = boxSum(ii2, xx, yy)
                        let wmean = s / n
                        let wvar = s2 / n - wmean * wmean
                        if wvar <= 1e-4 { continue }
                        var dot: Float = 0
                        for ty in 0..<th {
                            let frow = (yy + ty) * fg.w + xx
                            let trow = ty * tw
                            for tx in 0..<tw { dot += fg.px[frow + tx] * tg.px[trow + tx] }
                        }
                        var ncc = (dot / n - wmean * tmean) / (tstd * wvar.squareRoot())
                        if ncc > 1 { ncc = 1 } else if ncc < -1 { ncc = -1 }
                        if ncc > best { best = ncc; bestX = xx; bestY = yy }
                    }
                }
            }

            let nx = (Double(bestX) + Double(tw) / 2.0) / Double(fg.w)
            let ny = (Double(bestY) + Double(th) / 2.0) / Double(fg.h)
            if bestOverall == nil || best > bestOverall!.score {
                bestOverall = Best(name: t.name, score: best, nx: nx, ny: ny)
            }
            // 颜色闸门：福袋袋子是紫/粉色（B、R 明显高于 G）；红底/白底的误检 B-G 是负的
            let col = meanColor(frame, x: bestX * scale, y: bestY * scale, w: tw * scale, h: th * scale)
            let purple = (col.b - col.g) > 0.05
            if best >= minScore && purple {
                let box = CGRect(x: Double(bestX) / Double(fg.w), y: Double(bestY) / Double(fg.h),
                                 width: Double(tw) / Double(fg.w), height: Double(th) / Double(fg.h))
                out.append(Detection(label: t.name, score: best, nx: nx, ny: ny, box: box,
                                     source: "tpl", priority: t.priority))
            }
        }
        lastBest = bestOverall
        return out
    }
}





