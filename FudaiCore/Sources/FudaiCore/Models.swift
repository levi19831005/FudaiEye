// Models.swift
// 数据模型 + 帧几何（沿用 sheep-helper-ios 的 RawFrame / FrameRotation / FrameGeometry）

import Foundation

/// 一帧原始画面（BGRA8888，行优先，无行填充，左上角为原点）
public struct RawFrame {
    public var width: Int
    public var height: Int
    public var bgra: [UInt8]
    public var timestampMs: UInt64

    public init(width: Int, height: Int, bgra: [UInt8], timestampMs: UInt64 = 0) {
        self.width = width
        self.height = height
        self.bgra = bgra
        self.timestampMs = timestampMs
    }
}

/// 识别到的一个可点目标
public struct Detection {
    public let label: String        // 命中的关键词 / 模板名
    public let score: Float         // OCR 置信度 或 模板 NCC 分
    public let nx: Double           // 归一化中心 x（0..1，左上角原点，正向帧）
    public let ny: Double           // 归一化中心 y
    public let box: CGRect          // 归一化外框（左上角原点）
    public let source: String       // "ocr" | "tpl"
    public let priority: Int        // 越小越优先

    public init(label: String, score: Float, nx: Double, ny: Double,
                box: CGRect, source: String, priority: Int) {
        self.label = label
        self.score = score
        self.nx = nx
        self.ny = ny
        self.box = box
        self.source = source
        self.priority = priority
    }
}

public struct Keyword {
    public let text: String
    public let priority: Int
    public init(_ text: String, _ priority: Int) {
        self.text = text
        self.priority = priority
    }
}

public enum FrameRotation: Int, CaseIterable {
    case auto = 0
    case none = 1
    case cw90 = 2
    case rot180 = 3
    case ccw90 = 4

    public var title: String {
        switch self {
        case .auto: return "自动"
        case .none: return "不旋转"
        case .cw90: return "顺时针 90°"
        case .rot180: return "180°"
        case .ccw90: return "逆时针 90°"
        }
    }

    public func resolved(rawWidth: Int, rawHeight: Int) -> Int {
        switch self {
        case .auto: return rawWidth > rawHeight ? 2 : 1
        case .none: return 1
        case .cw90: return 2
        case .rot180: return 3
        case .ccw90: return 4
        }
    }
}

public struct OrientedFrame {
    public let frame: RawFrame
    public let rotation: Int   // 1 无 / 2 顺时针90 / 3 180 / 4 逆时针90
}

public enum FrameGeometry {
    public static func orient(_ raw: RawFrame, mode: FrameRotation) -> OrientedFrame {
        let rot = mode.resolved(rawWidth: raw.width, rawHeight: raw.height)
        if rot == 1 { return OrientedFrame(frame: raw, rotation: 1) }
        let W = raw.width, H = raw.height
        guard W > 0, H > 0, raw.bgra.count >= W * H * 4 else { return OrientedFrame(frame: raw, rotation: 1) }
        let dw = (rot == 3) ? W : H
        let dh = (rot == 3) ? H : W
        var out = [UInt8](repeating: 0, count: W * H * 4)
        let srcArr = raw.bgra
        srcArr.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for yp in 0..<dh {
                    let dstRow = yp * dw
                    for xp in 0..<dw {
                        var sx = 0, sy = 0
                        switch rot {
                        case 2: sx = yp; sy = H - 1 - xp
                        case 3: sx = W - 1 - xp; sy = H - 1 - yp
                        default: sx = W - 1 - yp; sy = xp
                        }
                        let sp = (sy * W + sx) * 4
                        let dp = (dstRow + xp) * 4
                        dst[dp] = src[sp]; dst[dp + 1] = src[sp + 1]
                        dst[dp + 2] = src[sp + 2]; dst[dp + 3] = src[sp + 3]
                    }
                }
            }
        }
        return OrientedFrame(frame: RawFrame(width: dw, height: dh, bgra: out, timestampMs: raw.timestampMs), rotation: rot)
    }

    /// 正向帧归一化坐标 → 原始帧(设备触摸)归一化坐标
    public static func inverseMap(rotation: Int, nx: Double, ny: Double) -> (Double, Double) {
        switch rotation {
        case 2: return (ny, 1.0 - nx)
        case 3: return (1.0 - nx, 1.0 - ny)
        case 4: return (1.0 - ny, nx)
        default: return (nx, ny)
        }
    }
}
