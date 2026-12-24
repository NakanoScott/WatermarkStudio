# 水印工坊 (WatermarkStudio)

一款专为摄影工作流打造的原生轻量级跨平台 **批量 PNG 透明水印工具**，同时提供 **macOS 原生版**（Objective-C + CoreGraphics + CoreImage + ImageIO + WKWebView）与 **Windows 原生版**（.NET 8 WPF + WIC + WebView2），两平台共享同一套工作室界面与像素级一致的排版算法，开箱即用。

## 直接下载安装（推荐）

无需配置开发环境，直接前往 **[Releases 页面](https://github.com/NakanoScott/WatermarkStudio/releases/latest)** 下载对应系统版本：

### macOS（Apple Silicon & Intel 通用）
1. 下载 `WatermarkStudio-v*-macOS-Universal.zip` 并解压得到 `WatermarkStudio.app`（显示名称为 **水印工坊**）；
2. 拖入 **`应用程序（/Applications）`** 文件夹，即可从启动台直接打开。

> **首次打开若 macOS 提示「无法验证开发者」或「已损坏」：**  
> 本项目为个人开源软件，未购买 Apple 商业公证签名。在终端运行以下一行命令即可正常打开：
> ```bash
> xattr -cr /Applications/WatermarkStudio.app
> ```

### Windows 10 / 11（64 位独立便携版）
1. 下载 `WatermarkStudio-v*-Windows-x64.zip` 并解压到任意目录；
2. 双击 **`WatermarkStudio.exe`** 即可直接运行（已自带 .NET 8 运行时，无需额外安装环境；Windows 11 已预装 WebView2）。

> 若首次运行弹出 Windows SmartScreen「Windows 已保护你的电脑」，点击 **更多信息 → 仍要运行** 即可。

## 核心特性

### 1. 持久化本地水印库 & 每水印多位置预设
- **永久保存 PNG 水印**：从本地导入或拖入透明 PNG 水印后自动拷贝保存至 `~/Library/Application Support/WatermarkStudio/Watermarks/`，支持 SHA-256 去重、重命名与删除，移动或删除源文件不影响使用。
- **单水印多位置预设**：每个水印可独立保存多个常用位置预设（九宫格 + 边距，或画布拖拽出的精确自定义坐标，含大小与不透明度），切换水印时自动恢复上次使用的预设，支持全局套用或「仅当前」单张套用。

### 2. 批量导入 + 灵活图片库管理
- 支持拖入照片/文件夹或 `⌘O` 导入（JPG / PNG / HEIC / WebP / TIFF / BMP），自动校正相机/手机 EXIF 旋转方向并保留色彩配置与 EXIF/GPS/IPTC 元数据。
- **图库视图调节**：缩略图大小无级调节、单列 / 两列网格一键切换、侧边栏宽度自由拖拽。
- **高效筛选与多选**：支持按住 `⌘` 多选、`⇧` 连续选择、`⌘A` 全选导出，以及一键无损剔除文件名末尾含 `-2` 的照片。
- **状态视觉反馈**：全窗口四边 Siri 风格轻微内发光 + 左侧图库每张照片的彩色发光边框（**未修改 = 蓝光**，**已修改 = 橙光**），翻图时一眼区分状态。

### 3. 全局设置 + 单张彻底解耦微调 + 一键同步
- **画布直觉微调**：预览画布支持直接拖拽定位（带居中/边距磁吸辅助线与实时坐标提示）及右下角手柄缩放。
- **单张独立控制**：每张照片可独立调整 **位置**、**水印大小**（画布底部常驻独立大小滑块）、**不透明度** 乃至 **单独更换水印库中的另一张水印**；独立调整后的项不再受右侧整体控制滑块或全局水印切换影响。
- **智能记忆与同步**：自动记住上一次手动修改的照片配置（独立水印/位置/大小/透明度），在图片库中单选或多选其他照片后点击「同步」即可一键批量复刻，直到再次手动修改下一张照片时刷新记忆。

### 4. Lightroom 风格独立导出二级面板（支持单/双版本同时导出与导出预设）
- **单版本 / 双版本同时导出**：开启「双版本同时导出」展开左右两列完整独立配置，一次批量输出两套不同分辨率、画质和命名的成片。
- **内置常用导出预设**（支持自由新建、重命名、删除、恢复默认）：
  - **双版本默认**：版本 A 后缀 `-WM L`（原分辨率 + 体积自适应） + 版本 B 后缀 `-WM S`（24 MP 不扩大 + ≤ 4.5 MB）
  - **单版本 L**：后缀 `-WM L` · 不限制分辨率 · 文件体积自适应
  - **单版本 S**：后缀 `-WM S` · 限制到 24 MP（不扩大） · 目标体积 ≤ 4.5 MB
- **三种输出目录模式**：导出到原文件所在文件夹 / 原目录内新建子文件夹 / 自定义文件夹，支持导出完成后自动在访达中打开目标目录。
- **以 MP（百万像素）为单位的缩限**：专门内置 `24 MP (不扩大)` 档位（如 45MP `8256×5504` 自动等比缩至 `6000×4000`，低于上限的小图严格不放大）。
- **三种画质/体积策略**：
  - **不限制大小（智能匹配原图）**：读取原图体积与像素比例，在无损视觉画质（JPG 约 78%–92%）前提下控制体积紧凑，避免二次编码膨胀；
  - **限制目标文件体积（MB，Lightroom 风格）**：内存二分搜索不超过目标 MB 的最高 JPG 画质；
  - **固定画质档位 / 无损 PNG**：支持 JPG 98% / 90% / 82% / 68% 及无损 PNG。

## 快捷键

| macOS | Windows | 功能 |
| --- | --- | --- |
| `⌘O` | `Ctrl+O` | 导入照片或文件夹 |
| `⇧⌘W` | `Ctrl+Shift+W` | 导入 PNG 水印到水印库 |
| `⌘E` | `Ctrl+E` | 打开导出设置二级面板 |
| `←` / `→` | `←` / `→` | 切换上一张 / 下一张照片 |
| `⌘ + 单击` / `⇧ + 单击` | `Ctrl + 单击` / `Shift + 单击` | 在图片库中多选 / 连续选择照片 |
| `⌘A` | `Ctrl+A` | 全选当前可见照片 |
| `Esc` | `Esc` | 关闭当前弹窗 |

## 本地构建与测试

### macOS（macOS 13.0+，需 Xcode Command Line Tools）

```bash
# 1. 编译通用二进制并打包 WatermarkStudio.app（约 2 秒）
./build.sh

# 2. 运行（或复制到应用程序目录以便在启动台打开）
open WatermarkStudio.app
cp -R WatermarkStudio.app /Applications/

# 3. 运行 macOS 核心引擎自动化测试
clang -fobjc-arc -O2 \
  Sources/ImageEngine.m \
  Sources/WatermarkLibrary.m \
  Scripts/test_engine.m \
  -o build/test_engine \
  -framework Foundation -framework CoreGraphics -framework CoreImage -framework ImageIO -framework UniformTypeIdentifiers \
  && ./build/test_engine
```

### Windows（Windows 10 / 11，需 .NET 8 SDK）

```powershell
# 1. 编译解决方案
dotnet build Windows/WatermarkStudio.sln -c Release

# 2. 运行 Windows WIC 图像引擎与水印库自动化测试
dotnet run --project Windows/WatermarkStudio.Tests/WatermarkStudio.Tests.csproj -c Release

# 3. 发布自包含绿色便携版（无需用户安装 .NET Runtime）
dotnet publish Windows/WatermarkStudio/WatermarkStudio.csproj -c Release -r win-x64 --self-contained true -o build-win/WatermarkStudio
```

## 项目结构

```text
WatermarkStudio/
├── UI/                        # 跨平台共享工作室前端（macOS WKWebView & Windows WebView2 共用）
│   ├── index.html             # 三栏工作室布局与独立导出二级弹窗
│   ├── styles.css             # 暗色工作室主题、图库发光边框与全窗口 Siri 风格内发光
│   └── app.js                 # 画布拖拽磁吸、独立参数解耦、同步记忆与双版本导出控制
├── Sources/                   # macOS 原生后端（Objective-C + CoreGraphics/CoreImage/ImageIO）
│   ├── main.m
│   ├── AppDelegate.h/.m       # 窗口、原生菜单、拖拽桥接、批量/双版本导出与导出预设管理
│   ├── ImageEngine.h/.m       # EXIF 方向校正、MP 缩限、目标体积/自适应编码
│   ├── WatermarkLibrary.h/.m  # 持久化本地 PNG 水印库与单水印多位置预设存储
│   └── PhotoSchemeHandler.h/.m# wmphoto:// 异步缩略图/预览/水印流服务
├── Windows/                   # Windows 原生后端（.NET 8 WPF + WIC + WebView2）
│   ├── WatermarkStudio.sln
│   ├── WatermarkStudio/
│   │   ├── MainWindow.xaml/.cs# 深色标题栏窗口、WebView2 虚拟主机、拖拽桥接与 STA 批量导出
│   │   ├── ImageEngine.cs     # WIC EXIF 方向校正、MP 缩限、目标体积/自适应编码
│   │   ├── WatermarkLibrary.cs# %APPDATA% 持久化水印库与多位置预设
│   │   ├── ExportPresetStore.cs# 持久化导出预设（含双版 + 单版 L/S 默认预设）
│   │   └── PreferencesStore.cs# 本地偏好设置存储
│   └── WatermarkStudio.Tests/ # Windows 自动化渲染与存储测试
├── .github/workflows/
│   └── build-windows.yml      # GitHub Actions 自动编译、测试并附加 Windows Release 安装包
├── Resources/Info.plist
├── Scripts/                   # 原生图标生成（.icns / .ico）与 macOS 测试脚本
├── build.sh                   # macOS 一键编译打包脚本
├── MODULE_GUIDE.md            # 软件架构、核心算法方案、桥接协议与 UI 设计规范
└── HANDOFF.md                 # AI 工程交接文档（环境踩坑、双端开发 SOP 与发布速查）
```

## 研发与交接文档

- **架构与设计规范**：[MODULE_GUIDE.md](MODULE_GUIDE.md)
- **AI / 开发者接手指南**：[HANDOFF.md](HANDOFF.md)

## License

[MIT](LICENSE)
