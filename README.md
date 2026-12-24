# FudaiEye · 抖音福袋「录屏+识图」自动点击（巨魔 TrollStore 用）

架构照搬 `zhaowei4/sheep-helper-ios`：系统录屏广播抓帧 → 本机 TCP 传给 App → 识别 → 悬浮标注 → HID 注入真实触摸。
把「羊了个羊牌面识别」换成了「福袋目标识别」：**Vision OCR 找中文按钮 + 粗粒度模板匹配兜底**。

## 目录
```
FudaiEye/
├─ project.yml                     XcodeGen 工程（2 target：App + 录屏扩展）
├─ FudaiCore/                      Swift Package：帧模型 + 几何 + 识别
│  └─ Sources/FudaiCore/
│     ├─ Models.swift              RawFrame / Detection / Keyword / FrameRotation / FrameGeometry
│     ├─ Detector.swift            Vision OCR（zh-Hans，fast）+ 置信度/字高/字长过滤
│     └─ TemplateMatcher.swift     盒式下采样 + 积分图 + NCC 模板匹配
├─ App/
│  ├─ HIDInjector.{h,m}            IOKit 私有 HID 注入（原样复用，实测来自参考工程）
│  ├─ FrameServer.swift            监听 127.0.0.1:45671 收帧
│  ├─ LivePipeline.swift           250ms tick：取帧→定向→识别→冷却判定→HID 点击→刷浮层
│  ├─ Overlay.swift                跨应用悬浮层（windowLevel 10_000_000，hitTest 返回 nil 不抢触摸）
│  ├─ ContentView.swift            状态 / 开广播 / 关键词 / 阈值 / 预览 / 日志
│  ├─ Settings.swift               关键词表、阈值、冷却、旋转，UserDefaults 持久化
│  ├─ AppModel.swift / AppDelegate.swift / KeepAliveAudio.swift / BroadcastPickerView.swift
│  ├─ Info.plist                   UIBackgroundModes=audio、UIFileSharingEnabled
│  └─ FudaiEye.entitlements        platform-application / no-sandbox / hid.client.event-dispatch …
├─ BroadcastExtension/             RPBroadcastSampleHandler：vImage 缩到 720 宽 → TCP 发帧
├─ Shared/                         FrameProtocol（24 字节头 + BGRA）/ FrameSender
├─ templates/                      认图模板放这（fudai.png / close.png …）
├─ scripts/build_ipa.sh            macOS 本地出未签名 IPA
└─ .github/workflows/ios.yml       GitHub Actions 出 IPA artifact
```

## 构建
```bash
# macOS
brew install xcodegen
bash scripts/build_ipa.sh          # 产出 FudaiEye-unsigned.ipa

# 或者推到 GitHub，跑 build-fudaieye workflow，下 artifact FudaiEye-unsigned-ipa
```

## 手机侧
1. 巨魔安装 `FudaiEye-unsigned.ipa`（未签名，必须 TrollStore）。
2. 打开 App，看「HID 注入」是不是 **可用**；不是可用说明没走巨魔安装，注入会失败。
3. 点圆形广播按钮 → 选「福袋助手录屏」→ 开始录制 → 状态变「录屏中，正在识别」。
4. 切到抖音直播间（App 在后台靠静音音频保活，别手动杀）。
5. 打开「自动点击」，悬浮条会画出红框（最优目标）+ 蓝框（其他候选）和顶部决策文字。

## 认图模板（可选）
OCR 已经能覆盖「立即参与 / 参与福袋 / 参与 / 发送 / 关注主播 / 加入粉丝团 / 我知道了」这类带文字的按钮。
纯图标目标（福袋小图标、弹窗 ×）用模板：截一张只含图标的 png，命名 `fudai.png`，
丢到「文件 → 我的 iPhone → 福袋助手 → FudaiEye → templates」里，优先级在 App 的模板优先级里配。

## 调参
| 项 | 默认 | 说明 |
|---|---|---|
| OCR 置信度下限 | 0.30 | 弹幕误命中就往上调 |
| 文字框最小高度 | 0.018 | 归一化高度，过滤弹幕小字 |
| 模板匹配下限 | 0.80 | NCC 分，虚警就调到 0.88 |
| 两次点击最小间隔 | 800ms | 全局节流 |
| 同一目标冷却 | 3000ms | 防止对同一个「参与」连点 |
| 画面旋转 | 自动 | 框位置整体偏了就手动切 |

## 排错
- **HID 注入不可用**：没走 TrollStore 安装，或 entitlements 丢了 → 重新用巨魔装。
- **悬浮层看不见**：App 切后台被系统挂起，检查「静音后台保活」开着、Info.plist 的 UIBackgroundModes 有 audio。
- **点歪**：先看预览图里红框在不在按钮上；在预览里对但点歪 → 切「画面旋转」。
- **疯狂误点弹幕**：把「文字框最小高度」提到 0.03，或把关键词改严（只用「立即参与」「参与福袋」）。
