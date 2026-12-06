# 影视仓 iOS（TVBox 原生客户端）

用 SwiftUI 重写的 TVBox / 影视仓配置客户端，运行在 iPhone 与 iPad 上。
它**不移植 Android 代码**，而是实现同一套配置协议：读取影视仓风格的 `json` 配置，
原生播放 CMS 直连源、drpy JS 蜘蛛源和直播列表。

> 本项目不内置、不提供任何影视内容，只负责解析用户自行填写的配置。请遵守当地法律法规。

## 能力范围

| 类型 | 说明 | 支持 |
| --- | --- | --- |
| `type: 0` | 苹果 CMS v10 风格接口（JSON / XML） | ✅ 原生 |
| `type: 1` + `ext: "xxx.js"` | drpy2 规则的 JS 蜘蛛 | ✅ JavaScriptCore |
| `type: 1` + `ext: "xxx.jar"` | Android dex 蜘蛛（Bee.jar 等） | ❌ iOS 无法执行 |
| `type: 3` | 影视仓 `csp_*Guard` 私有类 | ❌ iOS 无法执行 |
| `lives` | `txt`（`频道,地址` + `#genre#`）与 `m3u/m3u8` | ✅ |
| `parses` | 网页解析接口（`?url=` 拼接） | ✅ WKWebView 内嵌 |

配置里约有 90% 的源依赖 Android jar / csp 守卫类，这些源会被自动识别并隐藏，
设置页会显示被跳过的数量。请优先选择 CMS 直连和 JS 蜘蛛源。

## 已实现功能

- 配置管理：在线加载、多仓 `urls` 自动合并（最多 8 个子配置）、本地缓存
- 首页：站点切换、分类导航、最新更新、继续观看
- 分类页：分页加载、上拉加载更多、下拉刷新
- 聚合搜索：所有可用站点并行搜索，先返回先展示，单站 12 秒超时
- 详情页：线路切换、剧集列表、收藏、续播
- 播放器：AVPlayer、选台/选集、自动下一集、播放进度记忆、画中画
- 直播：分组浏览、台标、全屏播放
- 收藏与历史：本地持久化、左滑删除
- iPhone / iPad 自适应布局

## 目录结构

```
tvbox-ios/
├── Core/                     # Swift Package（iOS 17 / macOS 14）
│   ├── Sources/TVBoxCore/    # 配置解析、HTTP、CMS、drpy 引擎、存储
│   ├── Sources/TVBoxUI/      # SwiftUI 界面层
│   ├── Checks/               # 命令行验收器（无需 XCTest）
│   └── Tests/                # XCTest（CI 或完整 Xcode 环境）
├── App/                      # App 壳、Info.plist、图标
├── project.yml               # XcodeGen 工程描述
└── .github/workflows/        # 云端编译产出未签名 IPA
```

## 云端编译（推荐）

本机不需要安装 Xcode：

1. 把仓库推到 GitHub（或 fork）。
2. 打开 **Actions → Build unsigned IPA → Run workflow**。
3. 等待完成后，在该次运行的 **Artifacts** 里下载 `TVBox-unsigned-ipa`。
4. 解压得到 `TVBox-unsigned.ipa`。

产物是未签名 IPA，需要用你自己的 Apple ID 签名后安装。

## 安装到 iPhone / iPad

免费 Apple ID 的签名有效期是 **7 天**，到期后重新签名一次即可，App 数据不会丢。

### Sideloadly（Windows / macOS）

1. 安装 [Sideloadly](https://sideloadly.io/)，连接设备。
2. 把 `TVBox-unsigned.ipa` 拖进去，填写 Apple ID，点击 Start。
3. 首次运行前，在 **设置 → 通用 → VPN与设备管理** 里信任你的开发者证书。

### AltStore / SideStore

1. 安装 AltStore（或 SideStore），登录 Apple ID。
2. 用 AltStore 打开 IPA 安装；AltStore 会在 Wi-Fi 下自动续签，避免 7 天过期。

> 如果提示 Bundle ID 冲突，修改 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`
> （例如 `com.yourname.tvbox`）后重新跑一次 Actions。

## 使用

1. 打开 App → 设置 → 配置源，填入影视仓 / TVBox 配置的 **raw 地址**，
   例如 `https://raw.githubusercontent.com/<user>/<repo>/<branch>/xxx.json`。
2. 点“加载配置”。状态变为成功后会列出可用站点。
3. 回到首页即可浏览；工具栏可切换站点、进入搜索。

配置里的 `urls` 多仓会自动合并；加载失败时请检查网络能否直连该地址。

## 本地开发与验证

只需要 Command Line Tools，不需要完整 Xcode：

```bash
cd Core
swift build                  # 编译 Core + UI（macOS 目标）
swift run TVBoxCheck         # 运行命令行验收器（61 项断言）
```

`Checks/` 里的断言覆盖配置解析、CMS JSON/XML、播放地址拆分、直播解析、
drpy 引擎真实渲染与本地存储。完整 XCTest 在 `Tests/`，需要完整 Xcode 或 CI 运行。

如果需要本地 Xcode 工程：

```bash
brew install xcodegen
xcodegen generate
open TVBox.xcodeproj
```

## 已知限制

- **jar / csp 源无法运行**：iOS 不允许执行 JVM 字节码，这是平台限制，不是实现缺失。
- **RTMP / RTSP 无法直接播放**：AVPlayer 不支持，会提示协议不支持。
- **需要解析接口的源**：通过 WKWebView 打开解析页播放，画中画与进度记忆不可用。
- 部分源的接口需要特定 UA、Referer 或地区网络，可能加载失败。
- 系统要求：iOS 17.0 及以上。

## 免责声明

本项目仅用于学习 iOS 媒体播放与配置协议解析。所有内容均来自用户自行配置的第三方接口，
项目作者不存储、不分发任何影视资源。
