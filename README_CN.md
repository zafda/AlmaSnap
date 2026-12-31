# AlmaSnap — macOS 截图小工具（v0.1.3）

[English](README.md) | **简体中文**

轻量原生 macOS 菜单栏截图、标注、贴图与离线 OCR 工具。基于 Swift + ScreenCaptureKit + Vision 构建，纯本地离线运行，无任何网络请求或遥测。

## 界面预览

<p align="center">
  <a href="docs/assets/region-annotate.png"><img src="docs/assets/region-annotate.png" alt="AlmaSnap 区域选区与标注工具栏" width="100%"></a>
</p>
<p align="center">
  <a href="docs/assets/ocr-split.png"><img src="docs/assets/ocr-split.png" alt="AlmaSnap 离线 OCR 左图右文对照窗" width="92%"></a>
</p>
<p align="center">
  <a href="docs/assets/quick-settings.png"><img src="docs/assets/quick-settings.png" alt="AlmaSnap 快捷控制与快捷键设置" width="76%"></a>
</p>

## 核心特性

- **灵活触发**：双击修饰键（默认 **双击 `⌘`**，可配置为任意/左/右 `⌘`、任意/右 `⌥`、`⌃`、`⇧` 或关闭）、可自定义全局热键（`⌥⇧A` 区域截图、`⌥⇧⌘A` 全屏截图、`⌥⌘V` 从剪贴板贴图），或 URL Scheme（`almasnap://capture` / `almasnap://fullscreen` / `almasnap://pin`）。
- **智能选区**：悬停窗口自动高亮并单击截取整窗，或按住拖动自由框选。截图十字旁会显示 8 倍像素放大镜、HEX 取色与 `x, y` 坐标，拖动时显示实时像素尺寸；锁定后可通过 8 个手柄拖动或缩放选区。
- **丰富标注与编辑**：矩形（`R`）、椭圆（`O`）、锥形箭头（`A`，可拖动端点）、画笔（`P`）、马赛克（`M`）、内联文字（`T`）、自动递增序号（`N`）；支持移动、缩放、行内重编辑与完整撤销/重做（`⌘Z` / `⇧⌘Z`）。矩形、椭圆、画笔共用一个工具栏入口，颜色与线宽共用一个二级弹框。
- **贴图与缩放（`D` / `⌘D` / `⌥⌘V`）**：将截图、剪贴板图片或剪贴板文字置顶浮出，支持边角等比缩放、滚轮/双指缩放、悬停关闭按钮与快速复制/保存右键菜单。剪贴板图片若与最近一次 AlmaSnap 截图尺寸一致，会回到该次截图的原始位置。剪贴板贴图只保留最近 3 次复制。连续按 `⌥⌘V` 会按复制时间从新到旧回退一遍这 3 条记录；全部贴完后，后续触发都只贴最近一次复制。
- **本地 Vision OCR（`I`）**：左图右文双栏对照窗，左图叠加可交互文本框，右栏可编辑；识别在独立的 `--ocr-worker` 子进程中执行，识别完成后即时回收模型内存。
- **100% 本地与隐私**：无网络请求、无遥测、无云上传，所有数据仅留在本机。

## 系统要求

- **macOS 14.0 (Sonoma)** 或更高版本
- **Apple Silicon (`arm64`)**：当前构建默认面向 Apple Silicon；Universal（`arm64` + `x86_64`）Intel Mac 支持规划详见 [`docs/TODO.md`](docs/TODO.md)。
- **Xcode / Swift 6.2+**（源码构建所需）

## 快速开始

```bash
git clone https://github.com/zafda/AlmaSnap.git
cd AlmaSnap
./scripts/build_app.sh          # 生成 dist/AlmaSnap.app（优先使用本地签名证书，否则 ad-hoc 签名）
open dist/AlmaSnap.app          # 或双击 Finder 里的 dist/AlmaSnap.app
```

- **移入「应用程序」引导**：若从下载目录、桌面或其他临时路径直接启动 `.app`，会自动提示一键移入 `/Applications`（或 `~/Applications`）并清除隔离属性后重启，确保屏幕录制权限与登录自启稳定生效；菜单栏与设置/权限引导窗内也可随时点击移入。
- **首次运行未公证提示**：若获取到未公证（ad-hoc 签名）的 `.app` 包并在其他 Mac 上首次打开，可能会被 macOS Gatekeeper 拦截，移入 `/Applications` 后可执行以下命令解除隔离属性后再打开：
  ```bash
  xattr -cr /Applications/AlmaSnap.app
  ```
- **权限引导**：首次启动若未授予**屏幕录制权限**，会自动弹出置顶的**权限引导窗**，实时展示屏幕录制与辅助功能授权状态；点击「去设置」前往系统设置开启权限后，点击「已授权，重启生效」即可完成引导并打开控制面板。
- **权限说明**：**屏幕录制**权限是区域/全屏截图（`⌥⇧A` / `⌥⇧⌘A`）所必需的；**辅助功能**权限可选，仅用于全局双击修饰键触发。
- **双击修饰键触发**：如需在所有 App 中使用**双击 `⌘` 触发截图**，在系统设置中开启 **辅助功能** 权限即可（勾选后自动生效，无需重启）；未授权时仍可直接使用组合键 `⌥⇧A` 触发（截图本身仍需屏幕录制权限）。从剪贴板贴图（`⌥⌘V`）无需屏幕录制或辅助功能权限。

> 开发期也可以直接从终端运行二进制 `./dist/AlmaSnap.app/Contents/MacOS/AlmaSnap`，它会继承终端的权限授权。

启动后菜单栏出现取景框图标（不占 Dock）。同一时间只保留一个 AlmaSnap 进程；再次打开 `AlmaSnap.app` 会唤起已运行实例，并弹出快捷控制与快捷键设置窗口。

## 快捷键与常用操作

> 详细交互规则见 [`docs/SPEC.md`](docs/SPEC.md)。

| 操作 | 默认快捷键 / 方式 |
|---|---|
| 区域截图 | 默认 **双击 `⌘`**（可配置为任意/左/右 `⌘`、任意/右 `⌥`、`⌃`、`⇧` 或关闭）或 **`⌥⇧A`**（可自定义） |
| 全屏截图并复制 | **`⌥⇧⌘A`**（可自定义） |
| 从剪贴板贴图 / 贴文字 | **`⌥⌘V`**（可自定义） |
| 复制像素色值 | 截图过程中 **`S`**（可自定义） |
| URL Scheme | `open almasnap://capture` / `almasnap://fullscreen` / `almasnap://pin` |
| 工具 | `R`（矩形）· `O`（椭圆）· `A`（箭头）· `P`（画笔）· `M`（马赛克）· `T`（文字）· `N`（序号） |
| 撤销 / 重做 | **`⌘Z`** / **`⇧⌘Z`** |
| 复制到剪贴板 | **`Enter`** / **`⌘C`** / 双击选区 |
| 保存图片 | **`⌘S`**（原生 Save 面板：记忆上次目录，默认 `PNG (*.png)`，默认文件名 `AlmaSnap_YYYY-MM-DD_HHmmss_SSS@2x.png`） |
| 贴图（钉在屏幕上） | **`D`** / **`⌘D`** |
| 提取文字 OCR | **`I`**（左图右文；可编辑、合并换行、复制全部） |
| 取消 | **`Esc`** / 右键 |

菜单栏还提供：登录时自动启动、打开上次保存目录、移到「应用程序」文件夹、权限引导、关于 AlmaSnap。

文字工具：点一下选区放置输入框 → 输入（支持标准 `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z` 编辑快捷键）→ `Enter` 提交并继续输入下一段，`Esc` 取消。

## 常见问题

- **重编或更新后屏幕录制权限失效**：macOS TCC 将权限绑定到应用签名身份。请将 `AlmaSnap.app` 移入 `/Applications`，或先运行一次 `./scripts/setup_dev_signing.sh`（详见 [`CONTRIBUTING.md`](CONTRIBUTING.md)），再重新授权。
- **菜单栏图标被刘海遮挡**：再次打开 `AlmaSnap.app` 可直接唤起快捷控制面板。
- **Gatekeeper 拦截未公证包**：执行 `xattr -cr /Applications/AlmaSnap.app` 清除隔离属性。
- **快捷键无响应或与其他工具冲突**：在快捷控制面板中自定义快捷键，或检查系统设置 → 辅助功能。

## 测试

```bash
swift test            # 单元测试（几何、多屏坐标、标注渲染与编辑、窗口探测、导出、OCR、触发配置与引导、UI 回归）
./Tests/e2e.sh        # 实机桌面 E2E（需解锁桌面与权限）：热键→拖选→画矩形→撤销→复制→保存→Esc
```

## 文档

- [`docs/SPEC.md`](docs/SPEC.md) — 功能与交互规格
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — 模块结构、坐标契约与工程约束
- [`docs/TESTING.md`](docs/TESTING.md) — 测试套件覆盖与 E2E 验证指南
- [`docs/TODO.md`](docs/TODO.md) — v0.1.3+ 待办事项与边界优化清单
- [`CHANGELOG.md`](CHANGELOG.md) — 版本发布记录
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — 贡献指南与本地开发签名说明

## 开源协议

[MIT](LICENSE) © 2026 zafda
