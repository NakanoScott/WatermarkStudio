# WatermarkStudio（水印工坊）模块架构与设计规范指南

本文档系统阐述 **WatermarkStudio（水印工坊）** 的跨平台软件架构、核心图像处理算法方案、前后端通信协议、数据持久化模型、UI/UX 设计规范以及构建测试体系，作为项目研发与演进的权威参考。

---

## 1. 架构总览

WatermarkStudio 采用 **「单套零依赖前端 UI + 双端轻量原生壳 + 原生系统图像引擎」** 架构，在避免 Electron 体积与内存开销的前提下，实现 macOS 与 Windows 双端 100% 一致的交互体验与像素级渲染结果。

```mermaid
flowchart TB
    subgraph SharedUI["共享前端层 UI/ (HTML5 + CSS3 + Vanilla JS)"]
        UIState["状态机 & 交互控制 (UI/app.js)"]
        UICSS["暗色设计系统 & 状态光效 (UI/styles.css)"]
        UIHTML["三栏工作区 & 模态弹窗 (UI/index.html)"]
    end

    subgraph Bridge["双端原生桥接层 (JSON Message + 虚拟图片协议)"]
        MacBridge["macOS: WKScriptMessageHandler\n+ wmphoto:// 自定义协议"]
        WinBridge["Windows: WebView2 WebMessage\n+ https://wmphoto.local/ 资源拦截"]
    end

    subgraph MacNative["macOS 原生后端 (Objective-C, Universal arm64+x86_64)"]
        MacApp["AppDelegate.m\n窗口 / 菜单 / 拖放 / 导出调度"]
        MacScheme["PhotoSchemeHandler.m\n缩略图与预览缓存"]
        MacEngine["ImageEngine.m\nCoreGraphics + ImageIO"]
        MacLib["WatermarkLibrary.m\nSHA-256 水印库"]
    end

    subgraph WinNative["Windows 原生后端 (.NET 8 WPF, win-x64 自包含)"]
        WinApp["MainWindow.xaml.cs\nDWM 暗色栏 / WebView2 / STA 调度"]
        WinEngine["ImageEngine.cs\nWIC (Windows Imaging Component)"]
        WinLib["WatermarkLibrary.cs\nExportPresetStore.cs / PreferencesStore.cs"]
    end

    SharedUI <--> MacBridge
    SharedUI <--> WinBridge
    MacBridge <--> MacApp
    MacApp --> MacScheme
    MacApp --> MacEngine
    MacApp --> MacLib
    WinBridge <--> WinApp
    WinApp --> WinEngine
    WinApp --> WinLib
```

### 1.1 关键架构选型原则
- **前端零框架、零构建步骤**：`UI/` 下仅包含 `index.html`、`styles.css`、`app.js` 三个原生静态文件，直接由原生壳加载，无 npm/Webpack 依赖链，调试与双端复用成本最低。
- **macOS 选用 Objective-C 而非 Swift**：直接使用系统 `clang -fobjc-arc -O2` 编译 Universal Binary（`arm64` + `x86_64`，macOS 13.0+），成品 `.app` 压缩后仅约 1.2 MB，规避 Swift 运行时与模块映射兼容问题。
- **Windows 选用 .NET 8 WPF + WebView2 + WIC**：发布为自包含（`--self-contained true`）便携目录，用户无需预装 .NET；图像处理完全依赖 Windows 原生 WIC，避免引入 Skia/ImageSharp 等额外体积或色彩管理差异。
- **前端只负责交互预览，原生引擎负责全分辨率渲染**：预览图经虚拟协议按需缩放为 ≤2200px JPEG，导出阶段由原生后台线程读取原始文件并按同一套数学公式合成，保证高像素大图（如 45MP–100MP）不卡顿、不爆内存。

---

## 2. 仓库目录与模块职责

| 路径 | 平台 | 核心职责 |
| --- | --- | --- |
| `UI/index.html` | 共享 | 三栏主工作区（左侧图库、中央预览画布、右侧检视器）及全部模态弹窗结构 |
| `UI/styles.css` | 共享 | Design Tokens、暗色视觉体系、弹窗层级（`z-index`）、Siri 风格状态内发光与缩略图边框 |
| `UI/app.js` | 共享 | 唯一前端状态机、双端 Bridge 适配器、实时水印位置计算、拖拽/缩放/吸附、快捷键、多选与同步逻辑 |
| `Sources/main.m` | macOS | `NSApplication` 入口与 `AppDelegate` 启动 |
| `Sources/AppDelegate.h/.m` | macOS | 窗口/原生菜单、`DragAwareWebView` 拖放、JS 消息分发、偏好防呆清洗（`WMSanitizePlistObject`）、导出预设管理与串行批量导出队列 |
| `Sources/PhotoSchemeHandler.h/.m` | macOS | `WKURLSchemeHandler` 实现 `wmphoto://`，提供缩略图（240px）、预览图（2200px）与水印原图流及内存缓存 |
| `Sources/ImageEngine.h/.m` | macOS | EXIF 方向校正、MP 缩限、水印矩形计算、目标 MB 二分搜索、智能匹配原图画质编码、全分辨率合成导出 |
| `Sources/WatermarkLibrary.h/.m` | macOS | 水印文件持久化（SHA-256 去重）、重命名/删除、每枚水印独立位置预设管理 |
| `Windows/WatermarkStudio.sln` | Windows | .NET 8 解决方案（主程序 + 自动化测试） |
| `Windows/WatermarkStudio/MainWindow.xaml(.cs)` | Windows | WPF 窗口（DWM 暗色标题栏）、WebView2 托管、`https://app.local/` 映射、`https://wmphoto.local/*` 异步拦截、STA 缩略图/导出线程调度 |
| `Windows/WatermarkStudio/ImageEngine.cs` | Windows | 与 `ImageEngine.m` 数学 100% 等价的 WIC 图像引擎 |
| `Windows/WatermarkStudio/WatermarkLibrary.cs` | Windows | `%APPDATA%\WatermarkStudio\Watermarks\` 与 `library.json` 管理 |
| `Windows/WatermarkStudio/ExportPresetStore.cs` | Windows | `export_presets.json` 管理与 3 套内置导出预设初始化 |
| `Windows/WatermarkStudio/PreferencesStore.cs` | Windows | `preferences.json` 持久化（`globalSettings` + `exportSettings`） |
| `Scripts/make_icon.m` | 工具 | 纯 CoreGraphics 二进制图标生成器，直接输出 macOS `.icns` 与 Windows 多分辨率 `.ico` |
| `Scripts/test_engine.m` | macOS 测试 | 8 项核心引擎与水印库自动化断言 |
| `Windows/WatermarkStudio.Tests/Program.cs` | Windows 测试 | 7 项 WIC 图像引擎、编码器、水印库与导出预设 STA 自动化断言 |
| `build.sh` | macOS 构建 | 一键生成图标、组装 `.app`、编译 Universal Binary、Ad-hoc 签名 |
| `.github/workflows/build-windows.yml` | CI/CD | Windows 自动编译、运行单测、发布自包含 `win-x64` ZIP，并在 `v*` 标签推送时自动上传至 GitHub Release |

---

## 3. 核心算法与渲染方案（三端一致规范）

> **铁律**：`UI/app.js`（预览渲染）、`Sources/ImageEngine.m`（macOS 导出）、`Windows/WatermarkStudio/ImageEngine.cs`（Windows 导出）**必须严格共用同一套数学公式**。修改任意一处时必须同步修改另外两处并补齐单元测试。

### 3.1 坐标系与 EXIF 方向规范
1. **统一逻辑坐标系**：以**正向（upright）图像左上角为原点 `(0, 0)`**，X 向右、Y 向下。
   - 归一化中心坐标：`centerXNorm ∈ [0, 1]`，`centerYNorm ∈ [0, 1]`。
   - macOS CoreGraphics 绘图坐标原点在左下角，因此在 `ImageEngine.m` 绘制水印时显式执行 Y 轴翻转：`cgY = targetSize.height - topLeftRect.origin.y - topLeftRect.size.height`。
2. **EXIF Orientation（1–8）处理**：
   - 导入检视尺寸时，若 `orientation ∈ [5, 8]`，逻辑宽高互换（不整图解码即可得准确尺寸）。
   - 解码成图时先应用 EXIF 旋转/镜像变换得到正向像素缓冲，导出写入元数据时将 EXIF Orientation 强制重置为 `1`，避免二次旋转。

### 3.2 水印尺寸、位置与独立覆盖优先级
每张照片支持独立的 `override` 对象，且**水印素材、位置、大小、不透明度四个维度彼此独立解耦**：

```text
effectiveWatermark = photo.override.watermarkId ?? library.activeWatermarkId
effectiveScale     = (override.scale > 0)      ? override.scale   : global.scale      // clamp [0.02, 1.5]
effectiveOpacity   = (override.opacity >= 0)   ? override.opacity : global.opacity    // clamp [0.0, 1.0]
```

水印绘制尺寸按图像短边比例计算，保持水印原始纵横比：
```text
shortEdge = min(imageWidth, imageHeight)
wmWidth   = max(1, shortEdge * effectiveScale)
wmHeight  = max(1, wmWidth * (watermarkHeight / watermarkWidth))
```

位置解析优先级（从高到低）：
1. **单张自定义位置**（`override.hasCustomPosition == true`）：直接使用 `(override.centerXNorm, override.centerYNorm)`。
2. **全局自定义自由中心**（`global.hasCustomCenter == true`）：直接使用 `(global.customCenterXNorm, global.customCenterYNorm)`。
3. **全局九宫格锚点 + 边距比例**：
   - `margin = shortEdge * clamp(global.marginRatio, 0.0, 0.35)`
   - 根据 `anchorCol ∈ {0,1,2}`（左/中/右）与 `anchorRow ∈ {0,1,2}`（上/中/下）计算 `originX / originY`，再转换为归一化中心。

> **解耦原则**：一旦某张照片单独调整了水印大小（`override.scale > 0`），右侧「全局水印大小」滑块对其不再产生影响；同理，单独更换水印（`override.watermarkId`）后，切换全局水印库也不会覆盖该照片。

### 3.3 分辨率缩限（MP 单位，绝不放大）
当 `maxMegapixels > 0`（如内置 `24MP` 档位）：
```text
maxPixels  = maxMegapixels * 1,000,000
origPixels = origW * origH
if origPixels <= maxPixels:
    return (origW, origH)                 // 绝不放大
ratio = sqrt(maxPixels / origPixels)
return (max(1, round(origW * ratio)), max(1, round(origH * ratio)))
```

### 3.4 三种导出画质与文件体积控制方案
1. **Lightroom 风格目标文件体积（`qualityMode: "targetSize"`）**：
   - 强制输出 `.jpg`；
   - 先尝试 `Q96`，若体积已 `<= targetBytes` 直接返回；
   - 否则在 JPEG 质量区间 `[12, 96]` 执行二分搜索，找到满足 `encodedBytes <= targetBytes` 的最高质量；若仍超限则以 `Q5` 兜底。
2. **智能匹配原图体积（`qualityMode: "autoMatch"`）**：
   - 仅当原图为 `.jpg/.jpeg` 且文件体积可读时启用，否则默认 `Q90`；
   - 预算计算：`pixelRatio = min(1.0, targetPixels / origPixels)`，`smartBudget = max(32768, round(origFileBytes * pixelRatio * 1.05))`；
   - 先试 `Q90`：若 `<= smartBudget` 且小于 `smartBudget * 0.78`，则尝试提升至 `Q92`（不超预算则采纳）；
   - 若 `Q90` 超出 `smartBudget`，则在 `[78, 90]` 区间二分搜索（最低不低于 `Q78`，保证画质无明显劣化）。
3. **固定画质档位（`qualityMode: "fixedTier"`）**：
   - `losslessPNG`：无损 `.png`（保留透明通道）
   - `ultraJPEG`：98% / `highJPEG`：90% / `standardJPEG`：82% / `compactJPEG`：68%

### 3.5 输出目录、命名后缀与双版本导出
- **三种输出路径模式**：
  - `sameAsSource`：原图所在目录；
  - `newSubfolder`：原图所在目录 + `newSubfolderName`（默认 `水印导出`）；
  - `customFolder`：用户选定的任意目录。
- **文件命名与防覆盖**：`<原文件名><filenameSuffix>.<ext>`；若未勾选 `overwriteExisting` 且文件已存在，自动递增 `_1`、`_2`… 直至无冲突。
- **双版本同时导出**：一次任务可携带 `versions: [versionA, versionB]`，原生层对每张照片串行渲染两个版本，共享进度条总步数 `photos.length * versions.length`。前端在开始导出前会检测两个版本是否落入同一路径且开启覆盖，给出冲突提醒。

---

## 4. 前后端通信协议（JS ↔ Native Bridge）

### 4.1 通道与虚拟图片协议映射

| 能力 | macOS (`WKWebView`) | Windows (`WebView2`) |
| --- | --- | --- |
| 平台检测 | `!isWindowsWebView` | `Boolean(window.chrome && window.chrome.webview)` |
| JS → Native 发送 | `window.webkit.messageHandlers.native.postMessage(payload)` | `window.chrome.webview.postMessage(payload)` |
| Native → JS 回调 | `evaluateJavaScript("window.onNativeEvent && window.onNativeEvent(<json>)")` | `ExecuteScriptAsync("window.onNativeEvent && window.onNativeEvent(<json>)")` |
| 缩略图 URL（240px Q78） | `wmphoto://thumb/<id>` | `https://wmphoto.local/thumb/<id>` |
| 预览图 URL（2200px Q88） | `wmphoto://preview/<id>` | `https://wmphoto.local/preview/<id>` |
| 指定水印 URL | `wmphoto://wm/<id>` | `https://wmphoto.local/wm/<id>` |
| 当前水印 URL | `wmphoto://watermark` | `https://wmphoto.local/watermark` |
| 文件拖放 | `DragAwareWebView` 拦截 `NSPasteboardTypeFileURL` | `window.chrome.webview.postMessageWithAdditionalObjects({ action: "droppedFiles", inWatermarkZone }, files)` |

> 缩略图缓存上限 250 张、预览图缓存上限 20 张（两端一致），避免大批量导入时内存膨胀。

### 4.2 `JS → Native` Action 清单

| Action | 参数说明 | 用途 |
| --- | --- | --- |
| `ready` | — | 前端初始化完成，请求下发 `init` 初始状态与启动待打开文件 |
| `droppedFiles` | `{ inWatermarkZone }` + `AdditionalObjects` | （仅 Windows）接收资源管理器拖入的文件/文件夹 |
| `pickPhotos` | — | 打开系统多选照片/文件夹对话框 |
| `pickWatermark` | — | 打开系统 PNG/图片选择框导入水印库 |
| `selectWatermark` | `{ id }` | 切换水印库全局激活水印 |
| `renameWatermark` | `{ id, name }` | 重命名水印 |
| `deleteWatermark` | `{ id }` | 删除水印及其磁盘副本 |
| `savePositionPreset` | `{ watermarkId, preset }` | 为指定水印新增/更新位置预设 |
| `renamePositionPreset` | `{ watermarkId, presetId, name }` | 重命名位置预设 |
| `deletePositionPreset` | `{ watermarkId, presetId }` | 删除位置预设 |
| `setWatermarkLastPreset` | `{ watermarkId, presetId }` | 记录某水印最近使用的位置预设 |
| `pickOutputFolder` | `{ versionKey }` (`"A"` \| `"B"`) | 打开目录选择器并回传对应版本输出目录 |
| `openOutputFolder` | `{ path }` | 在访达 / 资源管理器中打开目录 |
| `saveExportPreset` | `{ preset }` | 保存自定义导出预设（支持单/双版本） |
| `renameExportPreset` | `{ id, name }` | 重命名导出预设 |
| `deleteExportPreset` | `{ id }` | 删除导出预设 |
| `restoreDefaultExportPreset` | — | 恢复/补齐 3 套内置默认导出预设 |
| `savePreferences` | `{ globalSettings, exportSettings }` | 节流持久化界面与全局参数 |
| `removePhoto` | `{ id, path }` | 从原生路径映射与缓存中移除单张照片 |
| `clearPhotos` | — | 清空原生照片映射与缓存 |
| `startBatchExport` | `{ items, globalSettings, versions, autoOpenOutputFolder }` | 启动后台批量（单/双版本）导出任务 |
| `cancelBatchExport` | — | 设置取消原子标志中断导出 |

### 4.3 `Native → JS` Event 清单
`init`、`libraryUpdated`、`exportPresetsUpdated`、`photosImported`、`outputFolderSelected`、`dragState`、`triggerExport`、`exportStarted`、`exportProgress`、`exportComplete`、`alert`。

---

## 5. 数据持久化与存储路径规范

| 数据类型 | macOS 存储位置 | Windows 存储位置 |
| --- | --- | --- |
| 应用数据根目录 | `~/Library/Application Support/WatermarkStudio/` | `%APPDATA%\WatermarkStudio\` |
| 水印文件目录 | `<Root>/Watermarks/<uuid>.<ext>` | `<Root>\Watermarks\<uuid>.<ext>` |
| 水印库索引 | `<Root>/library.json` | `<Root>\library.json` |
| 导出预设 | `<Root>/export_presets.json` | `<Root>\export_presets.json` |
| 用户偏好设置 | `NSUserDefaults` (`WatermarkStudio.globalSettings.v1` / `exportSettings.v1`) | `<Root>\preferences.json` |
| WebView2 缓存 | 系统 WKWebView 默认 | `%LOCALAPPDATA%\WatermarkStudio\WebView2Data\` |

### 5.1 内置导出预设规范
系统首次启动（或升级迁移时）确保存在以下 3 套内置预设：
1. `default-dual-wm-l-s`：**双版本默认** — 版本 A 后缀 `-WM L`（原分辨率、智能匹配原图），版本 B 后缀 `-WM S`（24MP 不扩大、目标体积 ≤4.5 MB）。
2. `default-single-wm-l`：**单版本 L** — 后缀 `-WM L`，原分辨率，智能匹配原图。
3. `default-single-wm-s`：**单版本 S** — 后缀 `-WM S`，24MP 不扩大，目标体积 ≤4.5 MB。

### 5.2 序列化安全规范（关键）
- macOS `NSUserDefaults` 写入前**必须**经过 `WMSanitizePlistObject()` 递归剔除 `NSNull`、`NaN`、`Inf` 与非 Plist 类型，防止 `_CFPrefsValidateValueForKey` 触发 `SIGABRT` 闪退。
- 前端构造 `savePreferences` 负载时禁止写入 `null` 值（例如 `customCenter` 为空时直接省略该键）。
- 水印导入时计算文件 **SHA-256** 实现内容去重，避免重复复制同一 PNG 水印文件。

---

## 6. UI / UX 设计规范

### 6.1 暗色主题 Design Tokens（`UI/styles.css`）
- **背景层级**：`--bg-canvas: #121316`（最深画布）→ `--bg-app: #1a1b1e` → `--bg-panel: #222327`（侧栏）→ `--bg-card: #2a2c31`（卡片）→ `--bg-input: #1b1c20`（输入框）。
- **边框与文字**：`--border: rgba(255,255,255,0.09)`，`--border-strong: rgba(255,255,255,0.16)`，`--text-primary: #f2f3f5`，`--text-secondary: #9fa3ad`，`--text-muted: #6f7480`。
- **语义强调色**：
  - 蓝/青（默认未改 / 选中主色）：`--accent: #0a84ff`，`--cyan: #32d7ff`
  - 橙色（单张已独立修改状态）：`--orange: #ff9f0a`
  - 绿色（导出完成 / 成功提示）：`--green: #30d158`
- **字体与数字**：系统无衬线字体栈 + `.mono` 开启 `font-variant-numeric: tabular-nums` 防止滑块数值跳动。

### 6.2 布局与交互规范
- **三栏结构**：
  - **左侧图库栏**（默认宽 `264px`，可拖拽边界调宽）：支持缩略图尺寸滑块、1 列 / 2 列切换、`⌘/Ctrl` 多选与 `Shift` 范围选择、一键剔除文件名末尾含 `-2` 的照片、记忆并同步上一张手动微调。
  - **中央预览舞台**：顶部导航栏与状态胶囊、中央 `photoViewport` 实时叠加可拖拽与右下角等比缩放的水印（含中心磁吸参考线 `snapLineX/Y` 与 HUD 坐标提示）、底部「当前单张独立大小」快捷条。
  - **右侧检视器**：水印预设库（支持「应用到全局」与「仅当前单张」双作用域 + 每枚水印独立位置预设）、位置与样式（全局默认 / 当前单张双 Tab）、底部一级导出触发区（导出全部 / 导出已选）。
- **Siri 风格状态发光规范**：
  - **全窗口四边内发光**（`#windowEdgeGlow`，`z-index: 80`，`pointer-events: none`）：绑定当前选中照片的修改状态——未独立修改呈蓝色内发光，已独立修改（位置/大小/不透明度/独立水印任一项）呈橙色内发光。
  - **左侧缩略图发光边框**：每张图库卡片独立呈现蓝/橙发光边框，便于全局一眼区分修改进度（注意不得被 `.photo-list.cols-1/.cols-2` 后的通用灰边框规则覆盖）。
- **弹窗宽度与 `z-index` 分层**：
  - 导出二级菜单须使用高特异性选择器 `.modal-card.export-dialog-card`（单版本宽 `740px`，双版本 `.dual-mode` 宽 `1060px`），避免被 `.modal-card { width: 380px }` 覆盖。
  - 严格分层：画布元素 `15–30` → 窗口内发光 `80` → 全局拖放蒙层 `90` → 一级弹窗 `100` → 二级嵌套弹窗（保存预设 / 重命名）`110` → 警告弹窗 `118` → Toast `120`。
- **快捷键与弹窗防穿透**：
  - 任意弹窗打开时，禁止画布方向键切图（`←`/`→`）与 `⌘/Ctrl+A` 全选穿透；`Esc` 按当前最顶层弹窗逐级关闭。
  - 平台快捷键：导入照片 `⌘/Ctrl+O`、导入水印 `⌘/Ctrl+Shift+W`、打开导出 `⌘/Ctrl+E`、切换上下张 `←`/`→`。

---

## 7. 线程模型、构建与测试规范

### 7.1 线程安全约束
- **macOS**：UI 与 `WKWebView` 在主线程；`PhotoSchemeHandler` 使用并行后台队列生成缩略图；批量导出在串行队列 `com.local.WatermarkStudio.export` 执行，取消标志采用 `<stdatomic.h>` `atomic_bool`。
- **Windows（关键约束）**：WPF `DrawingVisual` / `RenderTargetBitmap` **必须在 STA 线程上运行**。因此缩略图/预览图生成由专用后台 STA 线程（`WatermarkStudio.ThumbSTA`）消费队列完成，批量导出由独立后台 STA 线程（`WatermarkStudio.ExportSTA`）执行，完成后通过 `Dispatcher.BeginInvoke` 回到 UI 线程回传结果。

### 7.2 构建与测试命令
- **macOS 本地编译、签名与单元测试**：
  ```bash
  node --check UI/app.js
  ./build.sh
  codesign --verify --deep --strict WatermarkStudio.app
  clang -fobjc-arc -O2 \
    -framework Foundation -framework AppKit -framework CoreGraphics \
    -framework CoreImage -framework ImageIO -framework UniformTypeIdentifiers \
    Sources/ImageEngine.m Sources/WatermarkLibrary.m Scripts/test_engine.m \
    -o /tmp/wm_test_engine && /tmp/wm_test_engine
  ```
- **Windows 编译、测试与便携版发布**（Windows 本机或 GitHub Actions `windows-latest`）：
  ```powershell
  dotnet build Windows/WatermarkStudio.sln -c Release
  dotnet run --project Windows/WatermarkStudio.Tests/WatermarkStudio.Tests.csproj -c Release --no-build
  dotnet publish Windows/WatermarkStudio/WatermarkStudio.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=false -p:DebugType=None -p:DebugSymbols=false -o build-win/WatermarkStudio
  ```
