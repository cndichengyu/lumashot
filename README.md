<div align="center">

<img src="docs/images/icon.png" width="108" height="108" alt="澄影图标" />

# 澄影

一款为 macOS 原生打造的轻量级截屏、标注、滚动长截图、离线 OCR 与录屏剪辑工具  
**截图标注 · 滚动长截图 · 离线 OCR · 屏幕贴图 · 硬件录屏 · 视频精修 · 液态玻璃**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B-007AFF?logo=apple&logoColor=white)](https://github.com/cndichengyu/chengying)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![UI](https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-0A84FF)](https://developer.apple.com/)
[![Memory](https://img.shields.io/badge/%E5%B8%B8%E9%A9%BB%E5%86%85%E5%AD%98-~13%20MB-34C759)](#低内存工程设计)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![GitHub stars](https://img.shields.io/github/stars/cndichengyu/chengying?style=flat&color=f5b800)](https://github.com/cndichengyu/chengying/stargazers)

</div>

---

## 简介

**澄影** 是一款追求原生性能、苹果液态玻璃质感与极致低内存占用的 macOS 屏幕捕获与创作工具。全栈采用 **Swift + AppKit / SwiftUI + ScreenCaptureKit + Apple Vision + AVFoundation** 独立原生开发，无 Electron、无跨平台运行时包袱、默认 100% 本地离线运行、无账号、无统计、无广告。

- **极致轻量**：应用打包体积仅约 **9 MB**，常驻菜单栏空闲物理内存仅 **~13 MB**。
- **原生液态玻璃**：全面适配最新 macOS 液态玻璃设计语言，融合统一透明工具栏、原生可折叠侧边检查器、悬浮玻璃控制条与系统设置风格偏好面板。
- **隐私优先**：文字识别、二维码解码、视频剪辑与局域网分享均在本机离线完成，默认零外网请求。

---

## 核心亮点

| 维度 | 设计与工程表现 |
| :---: | :--- |
| **原生交互质感** | `NSHostingController` 统一玻璃工具栏、`NSGlassEffectView` 悬浮微件、系统设置同源分组卡片与毫秒级零延迟侧边栏切页 |
| **极低常驻内存** | 离线 OCR 在短生命周期独立子进程中执行，识别结束即由系统 100% 回收权重内存；缩略图缓存硬上限 24 MB |
| **一站式创作流** | 截图 → 浮层预览 → 矢量标注 / 背景美化 → 贴图置顶 / 离线 OCR / 局域网加密分享，一气呵成 |
| **硬件加速录屏** | 基于 `ScreenCaptureKit` 与硬件 H.264 编码，同步内录系统声音与麦克风，内置时间轴视频精修与流式 GIF 导出 |

---

## 功能特性

### 1. 极速截图、原地标注与桌面贴图
- **智能窗口吸附与自由微调**：唤起截图即刻冻结屏幕并自动吸附鼠标下的窗口边界，单击即可选中窗口、拖拽自由框选；松手后选区保持可交互状态，支持 8 控点缩放、框内拖动、`WASD` / 方向键 1px 精调（`Option` 调宽高、`Shift` 步进 10px）、双击复制与右键快速重选/退出。
- **选区就地快捷标注**：无需跳转独立窗口，选区下方直接停靠液态玻璃工具条，提供矩形、椭圆、箭头、画笔、荧光笔、防还原马赛克、实时文字、序号与撤销，绘制完毕一键复制、保存、识别文字或原地贴图。
- **像素级取色放大镜**：悬停实时展示 15×15 像素网格与光标坐标，按 `C` 一键复制 `#HEX` / `RGB` 色值，按 `Shift` 切换格式。
- **原地置顶贴图与剪贴板贴图**：选区按 `T` / `F3` 直接在原屏幕坐标原地置顶贴图（零画面跳动）；支持全局热键一键贴出剪贴板中的图片、`#HEX`/`RGB` 色卡或纯文本卡片；贴图窗口清爽无遮挡，支持**滚轮缩放（15%–500%）、`⌘/⌥ + 滚轮` 调节透明度、双击/中键/Esc 关闭、`1/2` 旋转 90°、`3/4` 镜像翻转、`0` 恢复 1:1** 及完整原生右键菜单。
- **纵向 & 横向滚动长截图**：支持自动/手动滚动拼接，内置中心条带对齐算法，自动跳过固定顶栏、底栏与重复帧，仅保留增量条带。

### 2. 专业标注与背景美化画布
- **12 类原生矢量标注工具**：选择、矩形、椭圆、实心块、直线、4 种风格箭头（含贝塞尔曲线箭头）、7 种预设文字样式、马赛克（支持防还原随机块扰动）、高斯模糊、多区域聚光灯高亮、递增序号标记、智能荧光笔与 Chaikin 平滑画笔。
- **几何变换与多图拼接**：支持自由/比例裁剪、90° 旋转、水平/垂直翻转、分辨率调整与多图拼接。
- **背景美化工作区**：内置 **20 套精选渐变、6 套程序化壁纸、3 套柔焦变体、18 套纯色**，支持圆角、内外边距、立体阴影、自定义画布比例、智能边距平衡与自定义背景预设。
- **无损工程与多格式导出**：支持导出 PNG / JPEG / TIFF / HEIC / PDF，并可保存为 `.chengying` 可再编辑工程文件，随时重新打开微调标注与背景。

### 3. 离线 Vision 文字与二维码识别
- 基于系统原生 **Apple Vision** 框架，离线高精度识别简体中文、繁体中文、英文等多语言排版文字，支持按原换行格式或合并段落一键复制。
- 自动识别截图中的二维码内容，支持快速复制或打开链接。

<details>
<summary>展开查看：硬件录屏、视频精修与本地局域网分享详情</summary>
<br />

### 4. 硬件加速录屏与视频精修编辑器
- **高帧率原生录屏**：基于 `ScreenCaptureKit` + `AVAssetWriter` 硬件 H.264 编码，支持 15 / 24 / 30 / 60 FPS，同步采集电脑系统音频与麦克风人声。
- **录屏增强组件**：支持暂停/继续（自动时间戳对齐）、悬浮摄像头画中画（圆形/圆角矩形/全屏）、鼠标点击波纹高亮、实时按键回显条与 60Hz 光标轨迹记录。
- **内置视频精修编辑器**：支持时间轴首尾裁剪与多段删减、基于点击轨迹的自动智能缩放、光标平滑与点击波纹特效、背景画布与摄像头合成，支持硬件 MP4 导出及调色板优化流式 GIF 导出。

### 5. 捕获历史与零依赖局域网分享
- **照片级历史图库**：支持按类型（截图 / 录屏 / GIF）分段筛选与原生搜索栏检索文件名及 OCR 全文，支持按保留时长自动清理过期记录。
- **内置局域网 HTTP 分享服务**：基于 `Network.framework` 实现零外部依赖本地分享，提供自适应深色网页预览、SHA-256 密码访问控制与阅后即焚（单次查看或定时过期自动返回 `410 Gone`），同时支持自定义 HTTP 上传接口与本地同步目录。

</details>

---

## 低内存工程设计

桌面常驻工具最容易出现长时间挂机后内存持续膨胀至数百 MB 甚至 1 GB+ 的问题。澄影在架构层面对每一个高内存源进行了隔离与硬上限治理：

```mermaid
flowchart LR
    A["主进程（菜单栏常驻 ~13 MB）"] -->|"按需派生短生命周期子进程"| B["--ocr-worker Vision 进程"]
    B -->|"返回 JSON 后立即退出，OS 100% 回收模型内存"| A
    A --> C["RenderMemoryPool（禁用中间纹理缓存）"]
    A --> D["BoundedThumbnailCache（硬上限 40 项 / 24 MB）"]
    A --> E["窗口关闭即彻底销毁 Hosting & 位图"]
    F["内核内存压力监听"] -->|"warning / critical 自动清空"| C
    F --> D
```

| 内存治理模块 | 核心策略 |
| :--- | :--- |
| **离进程 OCR 隔离** | 通过 `ChengYing --ocr-worker <png>` 在独立短生命周期子进程中加载 Apple Vision 模型；识别完成子进程即刻退出，操作系统瞬时回收全部 200–350 MB 神经网络权重。 |
| **按需懒加载** | 打开标注器不预跑 OCR；仅在主动使用智能荧光笔时按需异步识别。 |
| **有界缩略图缓存** | `BoundedThumbnailCache` 硬上限 **40 项 / 24 MB**，采用 ImageIO 边解码边降采样（`kCGImageSourceShouldCache: false`），杜绝原图 5K 位图常驻内存。 |
| **无缓存 GPU 管线** | 全局复用单个禁用中间缓存的 `CIContext(options: [.cacheIntermediates: false])`，关闭窗口或收到内核内存压力信号立即 `clearCaches()`。 |
| **增量与流式管线** | 滚动长截图仅保存增量裁剪条带；GIF 与视频导出均采用逐帧流式写入 + 每帧独立 `autoreleasepool`，维持 $O(1)$ 内存峰值。 |
| **彻底视图释放** | `LiquidGlassHosting.teardownContentView(of:)` 在关闭任意窗口时清空 `contentViewController`、`toolbar` 与 `NSGlassEffectView.contentView`，零残留引用。 |

实测冷启动基线（Apple Silicon）：

```text
ChengYing self-check OK | rssMB=12.9 | gradients=20 | shortcuts=14 | history=0 | screenPerm=true
```

---

## 从源码构建与运行

### 环境要求

- **系统版本**：macOS 14.0 及以上（推荐 macOS 26+ 以获得完整原生 Apple 液态玻璃效果）
- **编译工具**：Swift 6.0+ / Xcode 或 macOS Command Line Tools（无需安装完整 Xcode 即可编译运行与测试）

### 构建与测试步骤

```bash
git clone https://github.com/cndichengyu/chengying.git
cd chengying

# 1. 运行完整单元测试（8 个 Swift Testing 套件，共 22 项测试）
swift test

# 2. 编译 Release 产物、生成液态玻璃图标并打包签名 澄影.app
./scripts/build_app.sh

# 3. 启动应用
open build/澄影.app
```

### 命令行自检与调试

```bash
# 冷启动自检并输出实时物理内存（Mach phys_footprint）
build/澄影.app/Contents/MacOS/ChengYing --self-check

# 独立调用离进程 Vision OCR（输出结构化 JSON）
build/澄影.app/Contents/MacOS/ChengYing --ocr-worker /path/to/image.png
```

> **权限说明**：首次使用时，请按内置引导窗口在「系统设置 → 隐私与安全性」中授予 **录屏与系统录音**（必需）与 **辅助功能**（用于自动滚动与按键/点击提示）；摄像头与麦克风权限仅在开启画中画或解说录屏时按需申请。

---

## 默认快捷键

所有全局热键均基于 macOS 原生注册，可在「澄影偏好设置 → 快捷键」中自由录制（支持单键 `F1`–`F12` 及任意组合键）：

| 功能 | 默认快捷键 |
| :--- | :---: |
| 多合一捕获模式 | `⌘ ⇧ 5` |
| 区域截图 | `⌘ ⇧ 4` |
| 贴图剪贴板（图片 / 色卡 / 文本） | `⌥ ⌘ P` |
| 全屏截图 | `⌘ ⇧ 3` |
| 窗口截图 | `⌘ ⇧ W` |
| 复拍上次区域 | `⌘ ⇧ P` |
| 滚动长截图 | `⌘ ⇧ S` |
| 识别屏幕文字 (OCR) | `⌘ ⇧ 2` |
| 录制屏幕（视频 / GIF） | `⌘ ⇧ 6` |
| 定时倒计时截图 | `⌘ ⇧ T` |

---

## 链接自动化接口（`chengying://`）

澄影注册了 `chengying://` 协议，可无缝集成 **Raycast**、**Alfred**、**Apple 快捷指令** 或 Shell 脚本：

```bash
open "chengying://capture-menu"                              # 呼出多合一捕获浮条
open "chengying://capture-area"                              # 区域截图
open "chengying://capture-window"                            # 窗口截图
open "chengying://capture-fullscreen"                        # 全屏截图
open "chengying://capture-scroll"                            # 滚动长截图
open "chengying://capture-text"                              # 离线 OCR 文字识别
open "chengying://self-timer?seconds=5"                      # 5 秒定时截图
open "chengying://record-screen"                             # 录制屏幕
open "chengying://open-history"                              # 打开捕获历史
open "chengying://toggle-desktop-icons"                      # 隐藏 / 显示桌面图标
open "chengying://open-editor?filepath=/path/to/image.png"   # 打开图片标注编辑
```

---

## 项目结构

```text
.
├── Package.swift                  # Swift Package 清单（ChengYingCore + ChengYing + ChengYingTests）
├── Sources/
│   ├── ChengYingCore/             # 纯原生无 UI 核心引擎（可独立单元测试）
│   │   ├── Capture/               # ScreenCaptureKit 截屏、滚动拼接、离进程 OCR、桌面图标控制
│   │   ├── Rendering/             # 12 类矢量标注、背景画布美化、智能边距平衡、多格式导出
│   │   ├── Recording/             # 硬件 H.264 录屏、流式 GIF 导出、视频精修合成引擎
│   │   ├── Storage/               # 历史图库存储、后台防抖设置持久化
│   │   ├── Cloud/                 # 零依赖局域网 HTTP 分享服务（SHA-256 密码 + 阅后即焚）
│   │   ├── Models/                # 完整数据模型与中文配置定义
│   │   └── Utilities/             # 内存卫生池、Mach 内存诊断、多屏坐标变换、链接路由
│   └── ChengYingApp/              # 原生 AppKit + SwiftUI 液态玻璃界面层
│       ├── Annotate/              # 标注编辑器画布与可折叠背景检查器
│       ├── Studio/                # 深色视频精修编辑器与悬浮时间轴
│       ├── Settings/              # macOS 27 系统设置风格偏好面板（零延迟侧边栏 + 实时搜索）
│       ├── History/               # 照片风格捕获历史图库
│       ├── CaptureUI/             # 多合一捕获浮条、像素放大镜、滚动进度与定时倒计时
│       ├── Overlay/               # 液态玻璃快捷预览浮层
│       ├── RecordingUI/           # 录屏控制条、摄像头画中画、点击高亮与按键回显
│       ├── Pin/                   # 屏幕置顶贴图管理
│       ├── MenuBar/               # 原生分区菜单栏与系统快捷键绑定
│       └── System/                # Liquid Glass 样式系统、权限引导、全局热键与音效
├── Tests/ChengYingTests/          # 8 个 Swift Testing 套件（22 项自动化测试）
├── docs/images/icon.png           # 应用图标资源
└── scripts/
    ├── generate_icon.swift        # 程序化液态玻璃光学棱镜图标生成器
    └── build_app.sh               # Release 编译、Info.plist 校验与签名打包脚本
```

---

## 开源许可

本项目源代码基于 [**MIT License**](LICENSE) 开源。欢迎提交 Issue、建议与 Pull Request！

---

## Star History

<a href="https://www.star-history.com/?repos=cndichengyu%2Fchengying&type=date&legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=cndichengyu/chengying&type=date&theme=dark&legend=top-left" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=cndichengyu/chengying&type=date&legend=top-left" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=cndichengyu/chengying&type=date&legend=top-left" />
  </picture>
</a>

---

同系列作品：[备忘录 · Memo Notes](https://github.com/cndichengyu/memo-notes) · [地图 · Atlas Maps](https://cndichengyu.github.io/atlas-maps/) · [图书 · Folio Books](https://cndichengyu.github.io/folio-books/) · [天气 · Atmos Weather](https://cndichengyu.github.io/atmos-weather/)
