# AlmaSnap 待办事项（v0.1.3+）

记录 v0.1.1 封板代码审计中发现、为保证封板稳定性而延后到后续版本处理的边界 Bug 与体验改进项。

---

## 交互与边界 Bug

- [ ] **拖拽标注中途按 `⌘Z` / `⇧⌘Z` 或切换工具键时中止进行中的交互**
  - 位置：`Sources/AlmaSnapCore/OverlayView.swift`（`currentTool.didSet`、`annotations.didSet`、`validateSelectedAnnotationIndex()`）、`Sources/AlmaSnapCore/OverlayController.swift`（`undo()` / `redo()`）
  - 现状：按住鼠标左键正在绘制新标注或拖动已有标注时，若触发快捷键撤销/重做或切换工具，`liveAnnotation`、`livePenPoints` 与 `lockedDragMode` 未同步重置，可能导致幽灵预览残留或松手时误建/覆写标注。
  - 建议：提供统一的 `cancelActiveAnnotationInteraction()`，在切换工具和执行撤销/重做前中止正在进行的标注拖拽/绘制。

- [ ] **文字工具下双击已选中文字边缘容差区时避免刚打开又误关**
  - 位置：`Sources/AlmaSnapCore/OverlayView.swift`（`handleMouseDown` / `handleMouseUp`）
  - 现状：新建文字后默认处于 `.text` 工具且该文字自动选中。若用户双击文字边缘（落在 `hitTestText` 容差内但超出文本框 `frame`），第 1 次点击的 `mouseUp` 会先打开编辑框，第 2 次点击的 `mouseDown` 落到 `OverlayView` 上命中 `isTextEditing` 后立即提交关闭。
  - 建议：统一文字进入编辑的触发时机，或在刚打开输入框的同一次双击序列中忽略落在同一文字容差区内的第 2 次点击。

- [ ] **贴图保存失败弹窗期间联动全局触发抑制**
  - 位置：`Sources/AlmaSnapCore/PinWindow.swift`（`PinWindowController.saveImage`）、`Sources/AlmaSnapCore/AppDelegate.swift`（`shouldSuppressTriggers()`）
  - 现状：右键贴图保存失败直接调用 `NSAlert.runModal()`，未置位触发抑制状态，弹窗期间全局快捷键或双击修饰键仍可能拉起截图遮罩。

- [ ] **极细长截图贴图时保持原始纵横比**
  - 位置：`Sources/AlmaSnapCore/PinWindow.swift`（`PinWindowController.show()`）
  - 现状：选区允许最小 `8pt`，但 `PinWindowController.show()` 对宽高各自独立 `max(20, ...)`，如 `200×10pt` 贴图会被非等比拉成 `200×20pt`。
  - 建议：小于最小边长时按等比放大或允许直接按原始选区尺寸展示。

- [ ] **初始锁定选区像素对齐区分 `effectiveScaleX` 与 `effectiveScaleY`**
  - 位置：`Sources/AlmaSnapCore/OverlayView.swift`（`lockSelection`）、`Sources/AlmaSnapCore/Geometry.swift`（`pixelAlignedViewRect`）
  - 现状：移动和缩放选区均分别使用 `scaleX` / `scaleY`，唯独初始锁定选区仅传入了 `effectiveScaleX`。

- [ ] **快捷键设置窗口冲突去重与重开时清理录制态**
  - 位置：`Sources/AlmaSnapCore/ShortcutSettingsWindow.swift`（`show`、录制回调）
  - 现状：未阻止区域截图、全屏截图与剪贴板贴图三组热键录成完全相同的组合键；窗口已在录制中再次调用 `show()` 时未先取消录制态。

---

## 体验与工程健壮性优化

- [ ] **权限引导窗口副标题动态反映当前双击修饰键**
  - 位置：`Sources/AlmaSnapCore/PermissionGuideWindow.swift`（`PermissionGuideRootView`、`show(doubleTapEnabled:)`）
  - 现状：辅助功能说明写死了「双击 ⌘」（即使选了 `⌥`/`⌃`/`⇧`）。

---

## 平台兼容与分发支持

- [ ] **支持 Intel Mac（Universal 通用二进制，macOS 14+）**
  - 位置：`scripts/build_app.sh`、`README.md`、`README_CN.md`、`docs/SPEC.md`
  - 现状：`v0.1.3` 默认仅使用宿主架构构建（Apple Silicon `arm64`），暂不面向 Intel Mac 分发。源码层面已全量使用 Swift + 系统原生框架，无架构条件编译或 Apple Silicon 专属依赖。
  - 改动方案：
    - 保持最低部署版本 `macOS 14.0`（覆盖可升级 macOS 14 Sonoma 及以上的 Intel Mac，无需降级 `SCScreenshotManager` 等 API；若未来需支持 macOS 12/13 老款 Intel 机，再单独评估截图与 SwiftUI API 降级）。
    - 将 `scripts/build_app.sh` 的编译与产物路径改为双架构 Universal 构建：`swift build -c release --arch arm64 --arch x86_64` 与 `swift build -c release --arch arm64 --arch x86_64 --show-bin-path`（可提供环境变量开关以便开发期仅编单架构提速），并在打包后通过 `lipo -info dist/AlmaSnap.app/Contents/MacOS/AlmaSnap` 校验包含 `x86_64 arm64`，再统一执行 `codesign`。
    - 同步更新 `README.md` 与 `docs/SPEC.md` 的支持架构说明。
  - 验证与分发注意：
    - 可在本机通过 Rosetta 2 执行 `arch -x86_64 ./dist/AlmaSnap.app/Contents/MacOS/AlmaSnap` 预检 `x86_64` 切片启动与 `--ocr-worker` 子进程，最终需在真实 Intel Mac 上实测多屏 `ScreenCaptureKit` 截图、贴图与 OCR。
    - Intel Mac 无 ANE（神经引擎），`OCRService.swift` 的 Vision `.accurate`（`VNRecognizeTextRequestRevision3`）在独立子进程中会走 CPU/GPU，大图耗时显著长于 Apple Silicon，届时需实测响应时间并视情况优化加载提示或降采样策略。
    - 对外分发通用包时建议配套 `Developer ID Application` 证书、Hardened Runtime（`--options runtime`）与 Apple 公证（`notarytool`），避免 Gatekeeper 拦截。
