// Overlay.swift
// 跨应用悬浮标注层：把识别到的目标画在屏幕上（不抢触摸，window 层级 10_000_000）

import UIKit
import FudaiCore

struct OverlayState {
    var detections: [Detection]
    var banner: String
    var tappedLabel: String?
}

final class OverlayWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

final class OverlayCanvasView: UIView {
    var state: OverlayState? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let st = state else { return }
        let W = bounds.width, H = bounds.height

        // 顶部横幅
        let banner = st.banner as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: UIColor.white,
        ]
        let bsz = banner.size(withAttributes: attrs)
        let brect = CGRect(x: (W - bsz.width) / 2 - 10, y: 54, width: bsz.width + 20, height: bsz.height + 10)
        ctx.setFillColor(UIColor(red: 0, green: 0, blue: 0, alpha: 0.62).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: brect, cornerRadius: 10).cgPath)
        ctx.fillPath()
        banner.draw(at: CGPoint(x: brect.minX + 10, y: brect.minY + 5), withAttributes: attrs)

        for (i, d) in st.detections.enumerated() {
            let r = CGRect(x: d.box.minX * W, y: d.box.minY * H,
                           width: max(d.box.width * W, 24), height: max(d.box.height * H, 24))
            let isBest = (i == 0)
            ctx.setStrokeColor((isBest ? UIColor.systemRed : UIColor.systemBlue).cgColor)
            ctx.setLineWidth(isBest ? 3 : 1.5)
            ctx.stroke(r.insetBy(dx: -3, dy: -3))

            let tag = "\(i + 1) \(d.label) \(String(format: "%.2f", d.score))"
            let tattrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: isBest ? UIColor.systemRed : UIColor.systemBlue,
            ]
            (tag as NSString).draw(at: CGPoint(x: r.minX, y: max(r.minY - 15, 0)), withAttributes: tattrs)
        }

        if let t = st.tappedLabel {
            let s = "已点击: \(t)" as NSString
            let a2: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: UIColor.systemGreen,
            ]
            s.draw(at: CGPoint(x: 12, y: brect.maxY + 6), withAttributes: a2)
        }
    }
}

final class OverlayViewController: UIViewController {
    private let canvas = OverlayCanvasView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas)
    }

    func apply(_ s: OverlayState?) {
        canvas.state = s
    }
}

final class OverlayManager {
    static let shared = OverlayManager()
    private var window: OverlayWindow?
    private var vc: OverlayViewController?
    private var enabled = false
    private let lock = NSLock()

    func setEnabled(_ on: Bool) {
        lock.lock(); enabled = on; lock.unlock()
        DispatchQueue.main.async { self.applyEnabledOnMain() }
    }

    private func applyEnabledOnMain() {
        lock.lock(); let on = enabled; lock.unlock()
        if on { ensureWindowOnMain() }
        window?.isHidden = !on
    }

    private func ensureWindowOnMain() {
        if window != nil { return }
        let w = OverlayWindow(frame: UIScreen.main.bounds)
        w.windowLevel = UIWindow.Level(rawValue: 10_000_000)
        w.backgroundColor = .clear
        w.isOpaque = false
        let c = OverlayViewController()
        w.rootViewController = c
        window = w
        vc = c
        w.isHidden = false
        AppModel.shared.log("悬浮层窗口已创建 level=\(w.windowLevel.rawValue) frame=\(w.frame)")
    }

    func update(_ state: OverlayState?) {
        lock.lock(); let on = enabled; lock.unlock()
        DispatchQueue.main.async {
            if !on { self.window?.isHidden = true; return }
            if self.window == nil { self.ensureWindowOnMain() }
            self.window?.isHidden = false
            self.vc?.apply(state)
        }
    }
}

