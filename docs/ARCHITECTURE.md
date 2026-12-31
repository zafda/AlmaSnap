# AlmaSnap 架构与模块契约（v0.1.3）

> 本文档只记录模块职责、坐标契约、状态机与工程不变量；具体类型签名以 `Sources/AlmaSnapCore/` 源码为准。

## 包结构（SwiftPM）

```text
Package.swift
Sources/AlmaSnapCore/            # 核心库（可被测试 @testable import）
  Geometry.swift                 # 坐标换算 / DisplayInfo / Selection / 取色 / 贴图缩放几何
  CaptureService.swift           # ScreenCaptureKit 全屏与多屏捕获（保留贴图与阴影）
  WindowDetector.swift           # 悬停窗口探测与单击整窗选中
  HotKey.swift                   # Carbon 全局热键 / HotKeyCombo / TriggerSettings
  DoubleTapTrigger.swift         # 双击修饰键防误触状态机与全局监听器
  ShortcutSettingsWindow.swift   # 控制面板与快捷键录制 / 双击触发设置窗
  PermissionGuideWindow.swift    # 置顶权限引导窗（屏幕录制 + 辅助功能 + 移入应用提示）
  ApplicationsRelocation.swift   # 检测非 /Applications 运行并支持一键移入与重启
  AboutWindow.swift              # 关于 AlmaSnap 窗口（版本信息与贡献署名）
  OverlayController.swift        # 多屏遮罩管理、选区状态机、快捷键与导出编排
  OverlayView.swift              # 单屏遮罩视图（窗口高亮、选区微调、放大镜、标注交互与编辑）
  ToolbarView.swift              # 浮动工具条
  Annotation.swift               # 标注模型（含序号 / 锥形箭头 / 命中测试）与纯函数渲染器
  ClipboardPinHistory.swift      # 剪贴板贴图历史（内存只保留最近 3 条可贴图复制，按从新到旧回退）
  ExportService.swift            # 剪贴板读写（PNG + 惰性 TIFF）/ 原生 NSSavePanel 保存 PNG
  OCRService.swift               # Vision OCR 与独立子进程 Worker 调度
  PinWindow.swift                # 贴图浮窗（拖动、边角/滚轮等比缩放、悬停关闭）
  OCRResultWindow.swift          # 左图右文双栏 OCR 对照窗
  LaunchAtLogin.swift            # 原生 SMAppService 登录时自动启动封装
  SingleInstance.swift           # 单实例锁、二次启动交接与 reopen 请求
  AppDelegate.swift              # 状态栏菜单、Edit 菜单、热键/双击绑定、URL Scheme 与权限引导
Sources/AlmaSnap/main.swift      # NSApplication 启动入口与 `--ocr-worker` 子进程入口
Tests/AlmaSnapCoreTests/         # XCTest 单元测试
Tests/e2e.sh                     # 桌面端到端 E2E 测试脚本
Resources/Info.plist             # 应用元信息与 almasnap:// URL Scheme
Resources/AppIcon.iconset/       # 应用图标源图集（打包时由 iconutil 生成 AppIcon.icns）
scripts/build_app.sh             # Release 构建、打包 .app 与本地证书/ad-hoc 签名
scripts/setup_dev_signing.sh     # 生成本地 AlmaSnap Dev 签名身份，避免重编后反复授权
```

## 坐标系统一约定（关键）

- **CG global points**：主屏左上角为 `(0, 0)`，x 向右、y 向下，单位为 point（由 `NSScreen.frame` 转换得到）。
  - `cgRect(fromAppKit:primaryHeight:)`：`y = primaryHeight - r.maxY`
  - `appKitRect(fromCG:primaryHeight:)`：反向换算回 AppKit 坐标系
- **`DisplayInfo`**：记录 `displayID`、`frameCG`（CG global points）、`pixelWidth`/`pixelHeight`、`scale` 与对应屏幕 `CGImage`。
- **`Selection`**：`displayID` + `rectCG`（CG global points，限定在单个显示器内）。
- **标注坐标**：统一使用 **选区图像像素坐标**（top-left 原点）。
  - 视图点到像素换算：`selectionRectCG` 减去 `display.frameCG.origin` 后乘以显示器缩放比例；由于 `OverlayView` 为 `isFlipped = true` 且覆盖整屏，局部视图坐标即 `(viewPoint.x * scale, viewPoint.y * scale)`。

## 状态机与主流程

1. **屏幕捕获链路（`OverlayController`）**
   - `idle` → 全局热键 / 双击修饰键 / `almasnap://capture` → `capturing`（异步 `CaptureService.captureAllDisplays()`）→ 为每个显示器建立 `OverlayPanel` → `selecting`。
   - `selecting`：移动鼠标自动高亮悬停窗口（单击直接锁定整窗），或按住拖动自由框选；十字光标旁跟随放大镜，显示当前像素坐标与 HEX 颜色；取色快捷键（默认 `S`，仅遮罩内生效，不注册 Carbon 全局热键）把当前像素 HEX 写入剪贴板且不退出遮罩，放大镜下方按当前快捷键显示一行小字提示；松开且宽高 ≥ `8×8` 点 → `locked`（弹出浮动工具栏）。
   - `locked`：支持拖动选区或 8 点手柄微调选区（已有标注随选区对齐），以及 7 种标注工具的新建与二次编辑（移动、矩形/椭圆/马赛克缩放、箭头端点拖拽、文字行内重编辑）。文字输入框透明且无占位提示与边框，插入光标竖线使用当前选中颜色的 80% 透明度。提交一段文字后可立即输入下一段，无需再单独点一次获取焦点。工具栏将矩形、椭圆、画笔收成一个形状入口，颜色与线宽收成一个二级面板。选区锁定后默认激活上次使用的形状工具。
   - 输出与退出：复制 / 保存 / 贴图 / OCR 后执行 `finish()` 关闭全部遮罩并恢复光标；保存面板点击取消时回到 `locked` 继续编辑；`Esc` / 右键 / 取消按钮执行 `cancel()`。
2. **快捷路径（跳过遮罩）**
   - **全屏截图并复制**（`⌥⇧⌘A` / `almasnap://fullscreen`）：直接捕获主屏并写入剪贴板。
   - **从剪贴板贴图**（`⌥⌘V` / `almasnap://pin`）：优先读取剪贴板中的图片或图片文件 URL；若没有图片但有文字，则把文字渲染成位图后弹出置顶 `PinWindowController`，无需进入遮罩或申请录屏权限。文字贴图复制时写回原文。主进程轮询系统剪贴板 `changeCount`，把可贴图的图片或文字记入内存历史（只保留最近 3 条）。连续触发时从最新一条向更早记录回退一遍；走完后后续触发只贴最近一次复制。出现新的复制后，下一次触发重新从最新一条开始回退。历史不落盘。`OverlayController` 记住最近一次截图的 CG 全局矩形与像素尺寸；剪贴板图片尺寸匹配时贴图回到该截图原点，否则贴在当前鼠标位置。

## 截图与常驻性能要点

- **ScreenCaptureKit 捕获**：使用 `SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)`，逐屏构造 `SCContentFilter`（仅排除遮罩窗口自身，保留已有贴图窗口及阴影）；`SCStreamConfiguration` 宽高必须乘以 `filter.pointPixelScale`，`showsCursor = false`，`captureResolution = .best`，调用 `SCScreenshotManager.captureImage`。
- **权限门禁**：调用 `CGPreflightScreenCaptureAccess()`；未授权时弹出置顶 `PermissionGuideWindow` 引导设置并支持一键重启。
- **遮罩层级**：遮罩出现前必须完成截图。窗口使用 `NSPanel`（`.borderless` + `.nonactivatingPanel`、`canBecomeKey = true`、层级 `.screenSaver + 1`、`collectionBehavior` 覆盖全空间与全屏辅助）。
- **原生光标管理**：选区与标注各阶段使用原生 `NSCursor`（十字、抓取、缩放、I-beam 等），退出遮罩（`OverlayController.finish()`）与弹出原生保存面板时统一恢复为箭头光标。
- **OCR 子进程隔离**：默认通过 `AlmaSnap --ocr-worker` 独立子进程执行 Vision 识别，进程退出后由操作系统即时回收模型内存，保持主菜单栏进程轻量常驻。
- **单实例**：主进程启动时领取 `instance.lock`；再次打开同一程序时后启进程把 reopen / `almasnap://` 请求交给已运行实例后退出。`--ocr-worker` 不参与单实例锁。自重启会等待当前 PID 退出后再 `open`，避免短暂双开。

## 关键工程约束与已修复陷阱

1. **导出图防垂直翻转**：`AnnotationRenderer.render(base:annotations:)` 必须无变换绘制 `base`，仅在绘制标注时做局部坐标系翻转（由 `testRenderDoesNotFlipBase` 守卫）。
2. **马赛克采样源与层级**：在翻转的 `CGContext` 上调用 `makeImage()` 取快照不可靠，马赛克必须直接从渲染前的原始 `base` 快照采样。渲染时先画全部马赛克，再画矩形、椭圆、箭头、画笔、文字和序号，保证线框类标注始终位于马赛克之上。命中测试同样先检查上层标注，再检查马赛克填充区域。框选与选中马赛克时仅在交互层绘制当前颜色、透明度为 30% 的边框，导出图不包含该边框。马赛克工具激活时仍可命中并选中已有马赛克。
3. **尺寸标签防遮挡**：选区锁定后隐藏尺寸标签（仅拖拽选区期间显示），且浮动工具栏下方空间不足时自动翻转至选区上方。
4. **快捷键冲突规避**：贴图使用 `D` / `⌘D`、OCR 使用 `I`，避免与文字工具单键 `T` 冲突。取色快捷键默认 `S`，与保存用的 `⌘S` 区分；它只在截图遮罩内匹配，不注册为全局热键。
5. **Swift 6 类型检查性能**：工具栏宽度等长算术表达式（如 `ToolbarView.estimatedWidth()`）应拆分为显式逐项累加，避免触发编译器类型检查超时。
6. **OCR 等待反馈**：Vision 首次加载模型较慢，需先弹出「识别中…」窗口并在结果返回后原地刷新。
7. **像素取色性能**：放大镜实时取色 `hexColor` 必须对目标像素执行 `1×1` `cropping(to:)` 读取，禁止整图扫描。
8. **遮罩彻底销毁、全局 `Esc` 兜底与焦点归还（核心防回归）**：`OverlayPanel` 必须保持 `isOpaque = false` 与 `isReleasedWhenClosed = false`；弹出遮罩时先令面板上屏再 `NSApp.activate` 并 `makeKeyAndOrderFront`；遮罩期间同时维护本地按键监听与全局 `Esc` 兜底监听；`OverlayController.finish()` 必须按 `ignoresMouseEvents = true` → `alphaValue = 0` → `orderOut` → `contentView = nil` → `close()` 完整清理，退出后恢复箭头光标、重置双击检测器，并在复制/保存/取消路径忽略 `NSStatusBarWindow` 等非 key 系统窗与 `PinPanel` 后将前台焦点归还给截图前的 App（由 `testOverlayEnterCopyClosesPanelsAndGlobalEscapeExits` 与 `testOverlayFocusRestoreIgnoresNonKeyStatusBarAndPinWindows` 守卫）。
9. **OCR 编辑器与中文 IME 同步**：无边框 SwiftUI 按钮点击不会令底层 `NSTextView` 失焦；在「合并换行 / 恢复换行 / 复制全部」前必须先提交输入法 `markedText` 并同步 `NSTextView.string` 到 `state.text`，变更后再写回 `NSTextView`（由 `testOCRCompactParagraphsFlushesRealNSTextViewAndIMEMarkedText` 守卫）。

> 测试矩阵、Release 打包流程与 E2E 验证说明详见 [`docs/TESTING.md`](TESTING.md)。
