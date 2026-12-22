<p align="center">
  <img src="assets/AppIcon.svg" width="112" height="112" alt="CrateLoom 图标">
</p>

<h1 align="center">CrateLoom</h1>

<p align="center">
  <strong>一款原生 macOS 桌面归档管理工具，支持在访达（Finder）或统一文件浏览器（Unified File Browser）中直接创建、加密、预览与编辑归档（Archive）。</strong>
</p>

<p align="center">
  <a href="https://github.com/ericclose/CrateLoom/releases"><img src="https://img.shields.io/github/v/release/ericclose/CrateLoom?display_name=tag&style=flat-square" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue?style=flat-square" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20(arm64)-black?style=flat-square" alt="Apple Silicon arm64">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square" alt="Swift 6.0">
</p>

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

---

## 核心特性

### 统一文件浏览器（Unified File Browser）
- **本地目录与归档无缝浏览**：像打开普通文件夹一样直接进入 **Archive** 及多层 **Nested Archive**，支持前进/后退历史记录、路径面包屑导航与 **Sidebar Bookmark**（侧栏书签）。
- **列表与图标双视图**：内置高性能 AppKit 表格视图与图标网格视图，支持本地目录实时过滤及归档内递归搜索。
- **检查器与操作坞（Inspector Pane & Action Dock）**：可折叠的右侧 **Inspector Pane** 展示格式徽章、缩略图、编辑能力与元数据；底部悬浮 **Action Dock** 提供上下文快捷操作（`Space` 预览、`Return` 打开或解压）。
- **传统文件名编码自动识别**：自动检测 GB18030、Shift-JIS 等非 UTF-8 ZIP 文件名编码，并支持手动切换编码重新载入。

### 原地编辑与隔离回写
- **结构化编辑**：在 **Editable Archive**（`.zip`、`.7z`）中直接添加、删除、重命名（ZIP 支持高性能进程内快速重命名）及新建文件夹。
- **编辑工作区（Edit Workspace）**：使用任意外部 macOS 应用打开归档内的 **Entry** 时，文件会被提取到隔离的 **Edit Workspace** 并自动监听保存事件，支持弹窗确认或自动写回原 **Editable Archive**。
- **预览缓存隔离（Preview Cache）**：只读预览与 **Nested Archive** 浏览严格运行在用完即弃的 **Preview Cache** 中，绝不会意外修改原归档。

### 压缩、加密与格式转换
- **压缩配置面板（Compression Request）**：支持选择目标格式、压缩等级、**Separate Archives Mode**（独立归档模式）、**Split Archive**（分卷归档）大小与 **Exclusion Rule**（排除规则，内置 `.git`、`node_modules`、构建产物、Python 缓存预设及自定义通配符）。
- **密码保护与文件头加密（Header Encryption）**：支持 `.zip` 与 `.7z` 加密，`.7z` 支持 **Header Encryption** 以隐藏文件名列表，解锁后的凭证仅保留在当前 **Archive Session** 内存中。
- **归档格式转换（Archive Conversion）**：将任意受支持格式的 **Archive** 批量转换为 `.zip`、`.7z` 或 TAR 系列格式（可自定义压缩等级与加密选项），转换暂存区完成后自动清理。

### 智能解压、安全防护与校验
- **智能解压与强制建夹（Smart Extraction & Forced-Folder Extraction）**：单顶层条目直接释放、多顶层条目自动包裹为同名文件夹，避免文件散落；支持交互式冲突处理（替换、仅覆盖较旧文件、保留两者、跳过）。
- **安全边界加固**：解压后自动校验并拦截 Zip-Slip 路径穿越、越界符号链接与外部硬链接；进程内二进制解析器内置整数溢出与内存上限保护。
- **完整性测试与校验和（Archive Integrity Test & Checksum）**：无需落盘即可检测归档完整性，支持在浏览器或访达中一键计算 `SHA-256`、`SHA-1`、`CRC-32` **Checksum**。

### 原生 macOS 与访达集成
- **访达右键菜单与快速操作**：通过 Finder Sync 扩展在访达右键顶层提供 **Quick Compression**、**Compression Request**、**Smart Extraction**、**Forced-Folder Extraction**、**Archive Integrity Test** 与 **Checksum**（可选支持外置存储设备），同时保留始终可用的 macOS 服务（Services）回退入口。
- **进程内快速查看（Quick Look）**：在访达中选中任意 **Archive** 按空格键即可即时预览内部 **Entry** 列表、体积与加密状态，无需拉起外部子进程。
- **非阻塞进度浮窗（Progress HUD）**：无边框悬浮窗口实时展示传输速率、预计剩余时间（ETA），支持暂停/恢复与取消，且不阻塞 **Unified File Browser** 操作。
- **首次启动向导与双语支持**：内置带 SVG 图示的扩展启用向导，支持浅色/深色/自动（Automatic）外观以及英文 / 简体中文界面。

---

## 支持格式

| 类别 | 格式 | 支持能力 |
|---|---|---|
| **Editable Archive（可编辑归档）** | `.zip`, `.7z` | 创建、浏览、预览、解压、加密（`.7z` 支持 **Header Encryption**）、增删改 **Entry**、外部 **Edit Workspace** 回写、**Split Archive**、**Archive Conversion** |
| **Read-Only Archive（TAR 及压缩 TAR）** | `.tar`, `.tar.gz` / `.tgz`, `.tar.bz2` / `.tbz2` / `.tbz`, `.tar.xz` / `.txz`, `.tar.zst` / `.tzst` | 创建、浏览、预览、解压、**Archive Integrity Test**、**Archive Conversion** |
| **Read-Only Archive（RAR 与单文件流）** | `.rar`, `.gz` / `.gzip`, `.zst` / `.zstd`, `.xz`, `.bz2` / `.bzip2`, `.lzma` | 浏览、预览、解压、**Archive Integrity Test**、**Archive Conversion**（源格式）；`.gz`/`.zst`/`.xz`/`.bz2` 同时支持创建 |
| **Read-Only Archive（磁盘镜像与软件包容器）** | `.iso`, `.dmg`, `.cab`, `.xar`, `.pkg`, `.deb`, `.rpm`, `.cpio`, `.wim` | 浏览、预览、解压、**Archive Integrity Test**、**Archive Conversion**（源格式） |
| **Split Archive（分卷归档）** | `.7z.001`, `.zip.001`, `.rar.001`, `.001` | 创建（`.7z`/`.zip`）、浏览、解压、**Archive Integrity Test** |

---

## 安装与启用扩展

1. 前往 [GitHub Releases](https://github.com/ericclose/CrateLoom/releases) 下载最新的 `CrateLoom-arm64-v*.dmg`。
2. 将 **CrateLoom.app** 拖入 `/Applications`。
3. 由于 CrateLoom 采用非公证（ad-hoc 签名）的直接分发方式，首次打开时 macOS 门禁（Gatekeeper）可能会提示“已损坏，无法打开”或“无法验证开发者”。请在终端中执行以下命令移除隔离属性后再启动：

   ```bash
   xattr -cr /Applications/CrateLoom.app
   ```

4. 启动 **CrateLoom**，按首次启动向导提示（或前往 **设置 → 访达集成**）启用系统扩展：
   - **macOS 15+**：*系统设置 → 通用 → 登录项与扩展 → 扩展 → 按 App → CrateLoom*，开启 **文件提供程序（Finder Sync）** 与 **快速查看（Quick Look）**。
   - **macOS 14**：*系统设置 → 隐私与安全性 → 扩展*，开启 CrateLoom 的访达与快速查看扩展。
   - 即使未开启 Finder Sync 扩展，访达右键的 *服务 / 快速操作* 菜单中也立即可用 **“Compress with CrateLoom…”**。

**系统要求**：macOS 14.0（Sonoma）及以上，Apple Silicon（`arm64`）。

---

## 从源码构建

### 环境依赖
- macOS 14.0+（Apple Silicon `arm64`）
- Xcode 16.0+（Swift 6.0）
- 通过 [Homebrew](https://brew.sh) 安装 `xcodegen`、`zstd` 与 `7zz`（构建阶段会自动打包进 `CrateLoom.app/Contents/Helpers/`；注意 `scripts/bundle-7zz.sh` 会严格校验 [scripts/7zz-pin.env](scripts/7zz-pin.env) 中的固定版本与 SHA-256，若本机 Homebrew 版本不同可通过 `SEVENZIP_SOURCE=/path/to/7zz` 指定）：

```bash
brew install xcodegen zstd sevenzip
```

### 生成工程、构建与测试

```bash
# 1. 根据 project.yml 生成 CrateLoom.xcodeproj
xcodegen generate

# 2. 运行 CrateLoomCore 单元测试、属性/模糊测试与性能基准测试
swift test --package-path Packages/CrateLoomCore --no-parallel

# 3. 构建 CrateLoom.app 及内置扩展（Finder Sync & Quick Look）
xcodebuild -project CrateLoom.xcodeproj -scheme CrateLoom -configuration Debug -destination 'platform=macOS' build

# 4. 运行端到端 UI 测试（可选）
./scripts/run-ui-tests.sh
```

### 打包发布 DMG

```bash
# 构建 dist/CrateLoom.dmg（可通过 --version <ver> 指定版本）并自动执行 scripts/verify-release.sh 校验
./scripts/package-dmg.sh
```

---

## 项目架构

```text
CrateLoom/
├── App/                        # SwiftUI & AppKit 主应用（Unified File Browser、Progress HUD、设置、向导）
├── Packages/CrateLoomCore/     # 纯 SwiftPM 核心库（ArchiveEngine、进程内解析器、状态机）与 CrateLoomUI
├── FinderExtension/            # Finder Sync 访达右键菜单扩展
├── QuickLookExtension/         # 沙盒化进程内 Quick Look 快速查看扩展
├── UITests/                    # 端到端 XCUITest 测试套件
├── scripts/                    # 依赖打包（7zz、zstd、Quick Look 框架）、DMG 构建与发布校验脚本
├── docs/adr/                   # 架构决策记录（ADR 0001–0008）
└── GLOSSARY.md                 # 项目规范领域术语表
```

核心架构决策记录于 [docs/adr/](docs/adr/)，规范领域术语见 [GLOSSARY.md](GLOSSARY.md)：

- [ADR-0001](docs/adr/0001-non-sandboxed-direct-distribution.md)：非沙盒直接分发架构
- [ADR-0002](docs/adr/0002-bundled-7zz-archive-engine.md)：内置 `7zz` 归档引擎
- [ADR-0003](docs/adr/0003-instant-structural-edits-and-prompted-writeback.md)：即时结构编辑与提示回写
- [ADR-0004](docs/adr/0004-dual-finder-integration.md)：双轨访达集成（Finder Sync + Services）
- [ADR-0005](docs/adr/0005-swiftpm-core-with-xcodegen-packaging.md)：SwiftPM 核心库 + XcodeGen 打包
- [ADR-0006](docs/adr/0006-bundle-zstd-helper.md)：内置 `zstd` 辅助工具
- [ADR-0007](docs/adr/0007-in-process-quicklook-inspection.md)：进程内 Quick Look 检查
- [ADR-0008](docs/adr/0008-unified-browser-action-dock-and-progress-hud.md)：统一文件浏览器操作坞与进度浮窗
