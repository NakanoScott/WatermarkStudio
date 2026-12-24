# WatermarkStudio（水印工坊）AI 工程交接文档（HANDOFF）

本文档面向后续接手本仓库的 AI Agent 或开发者，浓缩了当前项目状态、环境事实、历史踩坑经验、双端同步开发 SOP 及发布流程，确保零上下文丢失、无缝衔接。

> 架构详情、数学公式、桥接协议与 UI 设计规范请配合阅读 [MODULE_GUIDE.md](./MODULE_GUIDE.md)。

---

## 1. 当前项目快照

- **GitHub 仓库**：`https://github.com/NakanoScott/WatermarkStudio`（主分支 `main`）
- **当前发布版本**：`v1.1.0`（macOS Universal + Windows x64 双平台）
  - Release 页面：`https://github.com/NakanoScott/WatermarkStudio/releases/tag/v1.1.0`
  - 资产 1：`WatermarkStudio-v1.1.0-macOS-Universal.zip`（~1.2 MB，`arm64` + `x86_64`，macOS 13.0+）
  - 资产 2：`WatermarkStudio-v1.1.0-Windows-x64.zip`（~69.5 MB，.NET 8 自包含免安装便携版）
- **最近核心提交**：
  - `fb6d4ec`：macOS 原生版初始提交（完整水印库、单张解耦、同步、双版本导出、内发光 UI）
  - `2f99a26`：升级为 macOS Universal Binary 构建与 Release 下载说明
  - `0d16cc2`：新增原生 Windows（.NET 8 WPF + WebView2 + WIC）版本与 GitHub Actions 自动构建发布流
- **本地工作目录（原开发环境）**：`/Users/nakanoscott/.gemini/antigravity/scratch/WatermarkStudio`
- **本机启动台安装路径**：`/Applications/WatermarkStudio.app`（每次修改 macOS 版本后，建议同步更新该路径以保持用户本机启动台一致）

---

## 2. 环境事实与历史踩坑记录（接手必读）

以下是此前迭代中已经踩过并解决的关键问题，**切勿重复踩坑或无意回退修复**：

1. **本机 macOS 的 `swiftc` 不可用**
   - 现象：系统 CommandLineTools 中存在重复的 `SwiftBridging` modulemap，调用 `swiftc` 必然报错。
   - 决策：macOS 后端全量使用 **Objective-C (`clang -fobjc-arc -O2`)**，不要尝试迁回 Swift。
2. **macOS `iconutil` 在受限环境下报 `Invalid Iconset`**
   - 方案：[Scripts/make_icon.m](./Scripts/make_icon.m) 已实现不依赖 `iconutil` 的纯二进制 `.icns`（同时支持输出 Windows `.ico`）生成逻辑。修改图标样式只需改 `Scripts/make_icon.m`。
3. **`NSUserDefaults` 遇到 `NSNull` 会直接 `SIGABRT` 闪退**
   - 根因：JS 传入的 JSON 对象若含 `null`（例如 `customCenter: null`），在 Obj-C 反序列化为 `[NSNull null]`，直接写入 `NSUserDefaults` 触发 `_CFPrefsValidateValueForKey` 崩溃。
   - 护栏：保留 `AppDelegate.m` 中的 `WMSanitizePlistObject()` 递归清洗函数 + `@try/@catch` 保护，且 JS 侧在 `savePreferences` 中省略空键而非传 `null`。
4. **本地 macOS 未安装 `.NET SDK`，Windows 编译依赖 GitHub Actions**
   - 验证方式：推送到 GitHub 后，通过 `gh run list` / `gh run watch` 在 `windows-latest` 上实时验证编译、7 项 WIC 单测与 `win-x64` 发布。
5. **WPF `DrawingVisual` / `RenderTargetBitmap` 严格要求 STA 线程**
   - 护栏：`MainWindow.xaml.cs` 中缩略图生成（`WatermarkStudio.ThumbSTA`）与批量导出（`WatermarkStudio.ExportSTA`）都运行在专用 `ApartmentState.STA` 后台线程；**不要**把它们改成普通 `Task.Run(...)`（MTA 线程池会抛 `InvalidOperationException`）。
   - 同理，`Windows/WatermarkStudio.Tests/Program.cs` 的入口必须保留 `[STAThread]`。
6. **`git push` 偶发 HTTP/2 framing 错误**
   - 现象：标准 `git push` 在某些网络下可能报 `Error in the HTTP2 framing layer`。
   - 规避：使用 `git -c http.version=HTTP/1.1 push origin main` 可稳定成功。
7. **CSS 特异性与覆盖陷阱（曾经引发过两次 UI Bug）**
   - `.modal-card { width: 380px }` 写在 `.export-dialog-card` 之后，必须保持 `.modal-card.export-dialog-card` 复合选择器（单版 `740px` / 双版 `1060px`），否则单版本导出弹窗会缩成窄条。
   - 左侧缩略图发光边框（蓝/橙）不能被后置的 `.photo-list.cols-1/.cols-2 .photo-thumb-wrap` 通用灰边框覆盖。
8. **已知无害轻微警告（可顺手清理）**
   - `Windows/WatermarkStudio/MainWindow.xaml.cs` 第 37 行字段 `private bool _uiReady;` 目前有赋值未读取的 `CS0414` 编译警告（不影响功能，但后续可在处理命令行二次传入文件时接入或移除）。
   - GitHub Actions 日志提示 `actions/checkout@v4` / `setup-dotnet@v4` / `upload-artifact@v4` 的 Node 20 弃用提示，后续升级到支持 Node 24 的 Action 主版本即可消除。

---

## 3. 双端同步开发 SOP（修改功能时按此 Checklist 执行）

### 3.1 修改前端交互或样式（`UI/`）
- 检查 `applyPlatformLabels()` 与 `MOD_KEY`（macOS 为 `⌘` / `访达`，Windows 为 `Ctrl` / `资源管理器`）。
- 若涉及图片加载 URL，务必使用 `photoThumbURL(id)` / `photoPreviewURL(id)` / `watermarkAssetURL(id)`，严禁硬编码 `wmphoto://`。
- 若新增弹窗：
  - 按 `MODULE_GUIDE.md §6.2` 正确设置 `z-index` 层级；
  - 将新弹窗加入键盘事件拦截判断与 `Esc` 关闭栈；
  - 修改后至少执行 `node --check UI/app.js`。

### 3.2 新增或修改前后端 Bridge 接口
必须**同时**检查并更新以下 3 处，保持字段名、类型、默认值完全一致：
1. `UI/app.js`：`postNative(...)` 调用处与 `window.onNativeEvent` 分发 `switch`；
2. `Sources/AppDelegate.m`：`userContentController:didReceiveScriptMessage:` 与 `sendEventToJS:`；
3. `Windows/WatermarkStudio/MainWindow.xaml.cs`：`Core_WebMessageReceived` 与 `SendEventToJs`。

### 3.3 修改水印排版算法、缩限或编码压缩逻辑
必须**三处同步 + 双端单测同步**：
1. `UI/app.js`（预览渲染计算）
2. `Sources/ImageEngine.m`（macOS CoreGraphics 导出）
3. `Windows/WatermarkStudio/ImageEngine.cs`（Windows WIC 导出）
4. `Scripts/test_engine.m`（macOS 断言） & `Windows/WatermarkStudio.Tests/Program.cs`（Windows 断言）

---

## 4. 快速命令速查表

### macOS 本地构建、验证与更新启动台
```bash
# 1. 前端语法检查
node --check UI/app.js

# 2. 编译 Universal .app（arm64 + x86_64）并签名
./build.sh
codesign --verify --deep --strict WatermarkStudio.app

# 3. 运行 macOS 8 项核心引擎测试
clang -fobjc-arc -O2 \
  -framework Foundation -framework AppKit -framework CoreGraphics \
  -framework CoreImage -framework ImageIO -framework UniformTypeIdentifiers \
  Sources/ImageEngine.m Sources/WatermarkLibrary.m Scripts/test_engine.m \
  -o /tmp/wm_test_engine && /tmp/wm_test_engine

# 4. 打包 macOS Release ZIP
ditto -c -k --sequesterRsrc --keepParent WatermarkStudio.app build/WatermarkStudio-vX.Y.Z-macOS-Universal.zip

# 5. 同步更新本机启动台
rm -rf /Applications/WatermarkStudio.app && ditto WatermarkStudio.app /Applications/WatermarkStudio.app
```

### 发布新版本（macOS + Windows 双平台 Release）
1. 同步更新版本号：`Resources/Info.plist`（`CFBundleShortVersionString` & `CFBundleVersion`）与 `Windows/WatermarkStudio/WatermarkStudio.csproj`（`<Version>`）。
2. 提交并推送到 `main`：
   ```bash
   git -c http.version=HTTP/1.1 push origin main
   ```
3. 确认 `main` 分支上的 Windows CI 运行全绿：
   ```bash
   gh run list --repo NakanoScott/WatermarkStudio --limit 5
   gh run watch <run-id> --repo NakanoScott/WatermarkStudio --exit-status
   ```
4. 本地打包 `WatermarkStudio-vX.Y.Z-macOS-Universal.zip` 后创建 GitHub Release：
   ```bash
   gh release create vX.Y.Z build/WatermarkStudio-vX.Y.Z-macOS-Universal.zip \
     --repo NakanoScott/WatermarkStudio --target main --latest \
     --title "水印工坊 WatermarkStudio vX.Y.Z" --notes "..."
   ```
   > 创建 `vX.Y.Z` Release 时会自动打 tag，并触发 `.github/workflows/build-windows.yml` 在 `windows-latest` 上编译测试，随后自动将 `WatermarkStudio-vX.Y.Z-Windows-x64.zip` 附加到同一 Release 下。
5. 用 `gh release view vX.Y.Z --repo NakanoScott/WatermarkStudio --json assets` 确认双平台 ZIP 均已上传。

---

## 5. 自动化测试覆盖矩阵

| 测试场景 | macOS (`Scripts/test_engine.m`) | Windows (`WatermarkStudio.Tests`) |
| --- | :---: | :---: |
| MP 缩限计算（如 8256×5504 → 6000×4000 @24MP；12MP 绝不放大） | ✅ | ✅ |
| EXIF 方向感知尺寸读取（竖拍 1200×1800） | ✅ | ✅ |
| 实图缩限 + PNG Alpha 透明度 + 右下角合成像素校验 | ✅ | ✅ |
| 单张独立大小覆盖与全局滑块完全解耦 | ✅ | ✅ |
| Lightroom 风格目标体积二分压缩（目标 ≤600 KB） | ✅ | ✅ |
| 智能自适应原图画质 JPG（避免无意义膨胀） | ✅ | ✅ |
| 目标 MB 强制 JPG 与无损 PNG 扩展名 + 重名 `_1` 冲突解决 | ✅ | ✅ |
| 水印库持久化、SHA-256 去重、预设读写与默认导出预设验证 | ✅ | ✅ |

---

## 6. 建议的后续演进方向（Backlog）

以下为当前未实现但架构已天然支持的合理扩展点（若用户提出需求可直接沿此路线落地）：
- **Windows 实机验证细节打磨**：
  - 消除 `MainWindow.xaml.cs` 中 `_uiReady` 的未使用警告；
  - 将 `build-windows.yml` 中的 GitHub Actions 依赖升级至 Node 24 兼容版本；
  - 如需支持 Windows 右键菜单「用水印工坊打开」或直接拖拽到 `.exe`，当前 `MainWindow` 已捕获 `_pendingStartupPaths`，可补充多实例单窗口传递（NamedPipe）避免连开多窗口。
- **格式与色彩管理增强**：
  - 支持 RAW（CR3/ARW/NEF/DNG）快速预览或导出；
  - macOS `CGColorSpace` / Windows ICC Profile（Display P3 / AdobeRGB）完整透传。
- **工作流效率扩展**：
  - 批量导出并发度选项（当前为单线程串行以保护内存与磁盘 I/O，可在高配机器提供 2–4 并发选项）；
  - 导入/导出水印库与预设配置的 JSON 备份包，方便 macOS 与 Windows 设备之间直接迁移配置；
  - 撤销/重做（Undo/Redo）历史栈（针对单张微调与同步操作）。
