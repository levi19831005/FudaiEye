// SampleHandler.swift
// ReplayKit Broadcast Upload Extension：接收系统录屏帧 -> CoreImage 渲染成紧凑 BGRA（720 宽）-> TCP 发给主 App
//
// 注意：不要用 vImageScale_ARGB8888 直接缩放 CVPixelBuffer —— ReplayKit 送来的像素格式不一定是 32BGRA，
// 一旦是 YUV（420f/420v/x420 之类）就会把亮度平面当 4 字节像素读，得到斜纹错位的花屏。
// 这里统一走 CIImage(cvPixelBuffer:) + CIContext.render，格式/stride 由 CoreImage 负责。

import ReplayKit
import CoreMedia
import CoreVideo
import CoreImage
import QuartzCore

final class SampleHandler: RPBroadcastSampleHandler {
    private let sender = FrameSender()
    private let stateLock = NSLock()
    private var lastSentAt: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 0.18   // ≈5.5 fps
    private let targetWidth = 720
    private let ciContext = CIContext(options: [CIContextOption.useSoftwareRenderer: false])
    private var loggedFormat = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        stateLock.lock()
        lastSentAt = 0
        stateLock.unlock()
        sender.reset()
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        sender.reset()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = CACurrentMediaTime()
        stateLock.lock()
        if now - lastSentAt < minInterval {
            stateLock.unlock()
            return
        }
        lastSentAt = now
        stateLock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW > 0, srcH > 0 else { return }

        let fmt = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if !loggedFormat {
            loggedFormat = true
            NSLog("[FudaiEyeBroadcast] pixelFormat=\(FrameProtocol.fourCC(fmt)) (\(fmt)) src=\(srcW)x\(srcH) bpr=\(CVPixelBufferGetBytesPerRow(pixelBuffer))")
        }

        let dstW = min(targetWidth, srcW)
        let dstH = max(1, Int((Double(srcH) * Double(dstW) / Double(srcW)).rounded()))

        var out = [UInt8](repeating: 0, count: dstW * dstH * 4)
        let rendered: Bool = out.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(data: base, width: dstW, height: dstH, bitsPerComponent: 8,
                                      bytesPerRow: dstW * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: info) else { return false }
            let ci = CIImage(cvPixelBuffer: pixelBuffer)
            let sx = CGFloat(dstW) / CGFloat(srcW)
            let sy = CGFloat(dstH) / CGFloat(srcH)
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            ciContext.render(scaled, to: ctx,
                             bounds: CGRect(x: 0, y: 0, width: dstW, height: dstH),
                             colorSpace: CGColorSpaceCreateDeviceRGB())
            return true
        }
        guard rendered else { return }

        let ts = UInt64(Date().timeIntervalSince1970 * 1000.0)
        sender.send(width: dstW, height: dstH, timestampMs: ts, pixelFormat: fmt, bgra: out)
    }
}
