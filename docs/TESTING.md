# AlmaSnap 测试与验证指南（v0.1.3）

## 单元测试（SwiftPM）

```bash
swift test
```

当前共包含 **6 个测试套件、122 个单元测试**，涵盖核心几何、标注渲染、导出/剪贴板、Vision OCR、触发器与 UI 回归：

| 测试套件 | 用例数 | 覆盖重点 |
|---|---:|---|
| `AnnotationTests` | 19 | 裁剪、Display P3 保留、`testRenderDoesNotFlipBase` 防垂直翻转回归、锥形箭头、马赛克、序号自动编号与对比色、命中测试与撤销重做 |
| `ExportAndOCRTests` | 14 | PNG 导出、即时 PNG + 惰性 TIFF 剪贴板、剪贴板读图（含文件 URL）、剪贴板文字读取与贴图渲染、剪贴板贴图历史只保留最近 3 条、从新到旧回退一遍后只贴最近一次、默认保存目录、Vision OCR 识别、降采样、独立 `--ocr-worker` 子进程 |
| `GeometryTests` | 17 | CG↔AppKit 坐标往返、多屏像素换算、取色（`hexColor` 的 sRGB 归一化与边界防呆）、贴图等比缩放、滚轮缩放及剪贴板贴图尺寸适配几何 |
| `TriggerTests` | 23 | 双击修饰键状态机与防误触、快捷键配置持久化（含 v0.1.1→v0.1.2 升级迁移与默认取色键 `S`）、单实例锁与二次启动交接、权限引导窗口状态刷新、移入「应用程序」检测、原子安装与防降级逻辑 |
| `UIAndRegressionTests` | 38 | 工具栏宽度与位置、形状工具记忆、选区二调、十字光标放大镜取色与 `S` 复制色值、标注拖拽/缩放/文字编辑、马赛克选中与移动缩放、贴图缩放与悬停关闭、剪贴板文字贴图与按复制历史从新到旧回退一遍后只贴最近一次、Edit 菜单、快捷键录制暂停 Carbon 热键、登录自启、关于窗口、OCR 真实 `NSTextView`/IME 合并保留手工编辑、遮罩回车退出/全局 `Esc` 兜底与忽略菜单栏系统窗口的焦点归还 |
| `WindowSelectionTests` | 11 | 窗口过滤排除规则与贴图区域排除阴影计算（单元级）、多屏 Z-order 命中测试、悬停高亮与静止防误点、单击整窗锁定 |

## Release 打包验证

```bash
./scripts/build_app.sh
```

脚本会执行 `swift build -c release`、将 `Resources/AppIcon.iconset` 编译为 `.icns`、组装 `dist/AlmaSnap.app`，并优先使用本地 `"AlmaSnap Dev"` / `"Apple Development:*"` 证书签名（无证书时回退为 ad-hoc 签名 `-`）。首次可运行 `./scripts/setup_dev_signing.sh` 生成本地 `"AlmaSnap Dev"` 身份，使后续重编保持屏幕录制与辅助功能授权。

## 桌面端到端测试（E2E）

```bash
./Tests/e2e.sh
```

> 需在已解锁的 macOS 桌面会话中运行，且需已授予屏幕录制与辅助功能权限（用于模拟鼠标与快捷键 `CGEvent`）；校验 2x 分辨率输出需在 Retina（2x）主屏运行。

脚本会自动验证：
1. 构建并启动 `dist/AlmaSnap.app`；
2. 模拟全局快捷键 `⌥⇧A` 拉起遮罩窗口；
3. 拖选区域、绘制矩形标注、`⌘Z` 撤销并对比屏幕红色像素变化；
4. `Enter` 复制到剪贴板并校验 2x 分辨率 PNG 及标注像素；
5. `⌘S` 拉起原生保存面板并写入 PNG（校验后自动清理临时文件）；
6. `Esc` 关闭遮罩，零残留退出。
