// ContentView.swift
import SwiftUI
import FudaiCore

struct ContentView: View {
    @ObservedObject var model = AppModel.shared
    @ObservedObject var settings = Settings.shared

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("状态")) {
                    row("管线", model.statusText)
                    row("录屏广播", model.broadcastLive ? "已连接" : "未连接")
                    row("HID 注入", model.hidAvailable ? "可用" : "不可用（需 TrollStore 安装）")
                    row("决策", model.decisionText)
                    row("统计", model.statsText)
                    row("已点击", "\(model.taps) 次")
                }

                Section(header: Text("① 开启屏幕广播"), footer: Text("点圆形按钮 → 选「福袋助手录屏」→ 开始录制。之后切到抖音直播间，保持本 App 在后台。")) {
                    HStack {
                        Spacer()
                        BroadcastPickerView(preferredExtension: "com.local.fudaieye.broadcast")
                            .frame(width: 56, height: 56)
                        Spacer()
                    }
                }

                Section(header: Text("② 开关")) {
                    Toggle("自动点击", isOn: $settings.autoTapEnabled)
                    Toggle("只标注不点击（调试）", isOn: $settings.dryRun)
                    Toggle("悬浮标注", isOn: $settings.overlayEnabled)
                    Toggle("静音后台保活", isOn: $settings.keepAliveEnabled)
                    Toggle("启用 OCR", isOn: $settings.ocrEnabled)
                    Toggle("启用模板匹配", isOn: $settings.templateEnabled)
                    Button("保存当前帧（带时间戳）") {
                        LivePipeline.shared.saveCurrentFrame()
                    }
                    Button("OCR 自检（识别本 App 屏幕）") {
                        if let w = UIApplication.shared.windows.first(where: { $0.isKeyWindow }) {
                            let r = UIGraphicsImageRenderer(bounds: w.bounds)
                            let img = r.image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                            if let cg = img.cgImage {
                                let res = FudaiDetector.debugOCR(cg)
                                model.log("OCR自检 \(Int(img.size.width))x\(Int(img.size.height)) 看到 \(res.strings.count) 条: \(res.strings.prefix(8).joined(separator: " | ")) err=\(res.error ?? "-")")
                            } else {
                                model.log("OCR自检: 截图转 CGImage 失败")
                            }
                        } else {
                            model.log("OCR自检: 没有 keyWindow")
                        }
                    }
                    Button("悬浮层自检（画个红框）") {
                        let box = CGRect(x: 0.28, y: 0.44, width: 0.44, height: 0.09)
                        OverlayManager.shared.setEnabled(true)
                        OverlayManager.shared.update(OverlayState(
                            detections: [Detection(label: "自检", score: 1.0, nx: 0.5, ny: 0.485,
                                                   box: box, source: "test", priority: 0)],
                            banner: "自检：悬浮层正常", tappedLabel: nil))
                        model.log("自检：已下发悬浮层状态")
                    }
                }

                Section(header: Text("③ 关键词（每行 词,优先级，越小越先点）")) {
                    TextEditor(text: $settings.keywordsText)
                        .frame(minHeight: 150)
                        .font(.system(.footnote, design: .monospaced))
                }

                Section(header: Text("④ 阈值与节奏")) {
                    slider("OCR 置信度下限", value: $settings.minScore, range: 0.1...0.9, fmt: "%.2f")
                    slider("文字框最小高度", value: $settings.minBoxHeight, range: 0.005...0.06, fmt: "%.3f")
                    slider("模板匹配下限", value: $settings.templateMinScore, range: 0.3...0.98, fmt: "%.2f")
                    slider("两次点击最小间隔 ms", value: $settings.tapIntervalMs, range: 200...5000, fmt: "%.0f")
                    slider("同一目标冷却 ms", value: $settings.cooldownMs, range: 500...15000, fmt: "%.0f")
                    Picker("画面旋转", selection: $settings.rotationRaw) {
                        ForEach(FrameRotation.allCases, id: \.rawValue) { r in
                            Text(r.title).tag(r.rawValue)
                        }
                    }
                }

                if let img = model.previewImage {
                    Section(header: Text("实时画面（每 4 帧刷新）")) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 260)
                    }
                }

                Section(header: Text("日志")) {
                    ForEach(model.logLines, id: \.self) { line in
                        Text(line).font(.system(.caption2, design: .monospaced))
                    }
                }
            }
            .navigationTitle("福袋助手")
        }
        .onAppear {
            LivePipeline.shared.start()
            AppModel.shared.refreshHID()
            OverlayManager.shared.setEnabled(settings.overlayEnabled)
            KeepAliveAudio.shared.setActive(settings.keepAliveEnabled)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
            Spacer()
            Text(v).foregroundColor(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, fmt: String) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title).font(.footnote)
                Spacer()
                Text(String(format: fmt, value.wrappedValue)).font(.footnote.monospacedDigit())
            }
            Slider(value: value, in: range)
        }
    }
}






