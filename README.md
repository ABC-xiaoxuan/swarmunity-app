# Swarmunity Android Client（清禾移动端原生 App）

> **项目定位**：本仓库是开源多 Agent 托管指挥台 **[Swarmunity / 清禾（swfly/Swarmunity）](https://github.com/swfly/Swarmunity)** 的**独立 Android 原生客户端（Flutter + Kotlin）**，专注于提供轻量流畅的移动端原生体验。
>
> 本项目**不修改、不替代 Swarmunity 服务端**——请先在电脑或主机上部署上游服务端 [https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)，再使用本 App 通过公网中继或局域网直连接入。

---

## 为什么做这个 App？

Swarmunity 原生自带优秀的 Web 移动端界面，但在手机浏览器里长期使用仍有几个系统级限制：切到后台或锁屏收不到提醒、软键盘与超长历史消息滚动体验受限、多节点频繁切换登录较繁琐、无法直接调起原生录音与系统级安装更新。

本客户端采用 **「核心高频 100% 原生实现 + 网页兜底零缺失」** 的架构：
- 日常几乎全部高频操作（多节点管理、会话聊天与参数切换、文件与目录浏览、风格镜像与猜想预测、提示板、常驻助理、A2A 站内信、四引擎额度与 Token 小票、大肥鱼动态灵宠与实时天气、双分区插件开关）全部原生渲染；
- 安装包针对主流 `arm64-v8a` 手机极致瘦身至 **~9.6 MiB**，并提供内置网页版入口兜底极少数电脑端重型功能。

---

## 核心特性（v1.4.0）

| 模块 | 能力说明 |
| --- | --- |
| **Apple 风格视觉与多主题** | 全新「磨砂星群」Apple 浅色自适应图标；默认 Apple 系统浅色（`#F2F2F7` 分组列表 + 纯白卡片 + 系统蓝主色），零重启切换 **Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统**，状态栏与导航栏图标同步联动，关键操作带轻震动反馈 |
| **多节点与自动登录** | 支持公网中继（兼容 `/zl` 等子路径、自动登录与 401 自动续期）和局域网直连；支持多节点拖拽排序、Android KeyStore 加密保存密码、启动自动进入上次节点 |
| **1:1 原生工作台与会话** | 5 栏底部 Dock（会话 / 提示板 / 新建 / 助理 / 设置），自动同步 `/api/brand` 品牌名（如「清禾」）与头像；新建/接管会话与会话内 `⚙` 浮层均支持**可搜索模型选择器**、权限模式胶囊、Codex 思考深度切换与自动放行；倒序贴底防白屏消息流、折叠工具胶囊、权限审批卡片、排队与草稿箱、拍照/选图/大图保存、原生录音转文字 |
| **应用内文件与工作目录浏览** | 点击消息内本地文件路径或会话 `⋯` 菜单中的 **「浏览当前工作目录」**，直接在 App 内高亮查看代码、Markdown 预览、图片预览、搜索与下载，不再错误跳出外部浏览器 |
| **猜想预测 & 4 标签风格镜像** | 会话底部原生展示 AI 下一步猜想建议条（一键发送 / 编辑 / 采纳 / 忽略）；内置完整 4 标签风格镜像页（风格画像 / 待确认规则 / 思维模式 / 决策轨迹），支持规则锁定、合并与手动提取 |
| **提示板、常驻助理 & A2A 站内信** | 原生雷达提示板（启动/停止扫描、状态筛选）；常驻助理快捷芯片（引擎切换 / 巡检简报 / 查未托管 / 谁在等我 / 思维镜像 / 清空对话，未配云端 STT 自动原声直传）；Apple 邮件风格 A2A 站内信收件箱、搜索、半屏群发与胶囊回复 |
| **四引擎额度 & Token 小票** | 优先直连 `token-receipt` 插件接口（未装插件自动退回 `/api/usage`）：展示 agy 5h/周额度与倒计时、Codex 余额/14 天统计、Kiro Credits、活跃会话上下文水位 Top 10；原生 26 齿锯齿热敏/暗夜 Token 小票，支持复制文字与 3× 高清保存 PNG |
| **大肥鱼动态灵宠 & 实时天气** | 复用节点 `dafeiyu-pet` 插件接口实现电脑/手机双端状态同步；精灵图按需从节点拉取并本地缓存（不膨胀 APK，限制显存 LRU）；支持可拖拽/贴边隐藏悬浮小大肥鱼、喂食/摸头/聊天互动、6 套节日换装、实时天气与穿衣建议，以及喝水/久坐/下雨/自定义定时系统通知 |
| **双分区插件管理** | 设置页内置插件中心：**手机端本地插件**独立控制大肥鱼灵宠（关闭自动释放显存并停提醒）、Token 小票增强、风格镜像入口；**电脑节点远端插件**直连 `/api/plugins` 一键启停并热重载 |
| **锁屏通知 & 自有服务器 OTA** | 前台 SSE + Android 前台保活服务双通道去重推送，点击通知直达对应会话；不内置任何私人更新源，在设置页填入任意静态服务器 `latest.json` 地址即可自动检测、进度条下载、SHA-256 校验并一键覆盖升级 |

---

## 快速上手

### 1. 先准备好 Swarmunity / 清禾服务端
如果你还没有部署服务端，请先前往官方仓库按指引完成安装与启动：
- 上游服务端仓库：**[https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)**

### 2. 下载并安装 Android 客户端
前往本仓库 **[Releases](https://github.com/ABC-xiaoxuan/swarmunity-app/releases)** 下载最新正式签名的 `swarmunity-v1.4.0.apk`（arm64 瘦身包，约 9.6 MiB）安装到 Android 7.0+ 手机：
1. 首次安装按系统提示允许「安装未知来源应用」；
2. 打开 App → 点击右上角 **「添加节点」**：
   - **公网中继模式**：填写中继地址（例如 `https://your-relay.example.com/zl`）、主机识别码（`node_id`）和访问密码；
   - **局域网直连模式**：同一 Wi-Fi 下填写 `http://<主机局域网IP>:3721`（无需密码）；
3. 点击节点即可进入原生工作台。

---

## 对接的服务端接口一览（给开发者参考）

本客户端完全复用了 [swfly/Swarmunity](https://github.com/swfly/Swarmunity) 既有 HTTP / SSE 接口，无需服务端做任何额外改造：

- **认证与实时流**：`POST /api/auth/login`、`GET /api/snapshot`、`GET /api/events` (SSE)、`GET /api/brand`
- **托管会话管理**：`GET /api/managed/{work_id}/messages`、`POST /send` `/wake` `/hibernate` `/cancel` `/permission`、`PATCH /memory`、`POST/PATCH/DELETE /ideas`、`POST /api/managed/new`、`GET /api/discover/sessions`、`POST /api/managed/adopt`、`DELETE /api/managed/{work_id}`、`POST /api/uploads/file`
- **文件浏览与风格镜像**：`GET /api/files/read`、`GET /api/files/list`、`/api/style/predictions`、`/api/style/mirror` (`/rules` `/extract`)
- **提示板与常驻助理**：`/api/radar` (`/scan` `/cancel` `/items/{id}`)、`/api/chat` (`/cancel` `/upload` `/config`)、`/api/briefing`、`/api/voice/stt`
- **A2A 站内信、插件与用量**：`/api/a2a/state` `/sync` `/send` `/threads/{id}/read`、`/api/plugins` (`/toggle` `/reload`)、`/api/usage` (`/refresh`)；启用对应插件时自动接入 `/api/plugin-api/token-receipt/*` 与 `/api/plugin-api/dafeiyu-pet/*`

---

## 项目结构

```text
lib/
├── main.dart                        # 应用入口与全局主题监听
├── core/
│   ├── mobile_theme.dart            # Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统主题中心
│   ├── swarm_api_client.dart        # HTTP/上传/插件/文件/401 自动续期客户端
│   ├── sse_client.dart              # 实时快照 SSE 长连接
│   ├── notification_service.dart    # 系统通知与后台保活服务桥接
│   ├── ota_update_service.dart      # 自有服务器 OTA 检查、下载与 SHA-256 校验
│   ├── pet_sprite_cache.dart        # 大肥鱼精灵图按需缓存与 LRU 显存控制
│   ├── pet_reminder_scheduler.dart  # 喝水/久坐/下雨/自定义本地提醒调度
│   ├── audio_recorder_service.dart  # 原生录音桥接
│   ├── download_service.dart        # MediaStore 系统下载目录写入
│   ├── node_storage.dart            # 加密节点配置、品牌缓存与插件偏好持久化
│   └── cookie_parser.dart / url_utils.dart / relay_auth_service.dart
├── models/
│   ├── node_config.dart             # 节点配置模型
│   ├── swarm_models.dart            # 会话 / 助理 / 提示板 / A2A / 额度 / 镜像模型
│   ├── token_receipt_models.dart    # 四引擎精细额度与 Token 小票模型
│   ├── pet_models.dart              # 大肥鱼灵宠、天气与节日换装模型
│   └── plugin_models.dart           # 手机端与节点远端插件模型
├── pages/
│   ├── node_list_page.dart          # Apple 风格多节点管理与登录入口
│   ├── native_shell_page.dart       # 5 栏底部 Dock 原生主壳 + 灵宠浮层宿主
│   ├── workbench_tab.dart           # 会话列表与新建/接管面板
│   ├── session_detail_page.dart     # 全屏会话详情（防白屏 / 审批 / 调参 / 浏览目录）
│   ├── file_viewer_page.dart        # 应用内代码/Markdown/图片查看器与目录浏览器
│   ├── style_mirror_page.dart       # 4 标签原生风格镜像页
│   ├── radar_tab.dart               # 聊天提示板
│   ├── assistant_tab.dart           # 常驻助理（同步 /api/brand）
│   ├── a2a_inbox_page.dart          # Apple 邮件风格 A2A 站内信收件箱与回复
│   ├── usage_receipt_sheet.dart     # 四引擎额度监控 & 原生 Token 小票面板
│   ├── pet_weather_sheet.dart       # 灵宠互动、实时天气、6 套节日换装与提醒面板
│   ├── plugin_manager_page.dart     # 双分区插件管理页（手机端 + 节点远端）
│   ├── more_tab.dart                # Apple 分组设置页（主题 / 插件 / OTA / 通知）
│   └── workbench_webview_page.dart  # 完整网页版兜底工作台
└── widgets/                         # 底部导航、Markdown 气泡、模型选择器、大肥鱼浮窗、猜想条、OTA 弹窗

android/app/src/main/kotlin/com/swarmunity/swarmunity_app/
├── MainActivity.kt                  # 下载 / 通知 / 录音 / OTA 安装原生桥接
├── SwarmunityMonitorService.kt      # 锁屏后台 SSE 监听前台服务
├── SwarmunityNotificationHelper.kt  # 系统通知频道与 work_id 直达路由
└── NativeAudioRecorder.kt           # Android 原生 AAC 录音器
```

---

## 自有服务器 OTA 更新接入

本 App 不内置任何私人更新源，你可以将发布文件托管在自己的静态服务器（Nginx / Caddy / OSS / R2 等）：

1. 递增 `pubspec.yaml` 的 `version: X.Y.Z+BUILD`；
2. 运行打包脚本自动产出 arm64 瘦身包 `dist-ota/swarmunity-vX.Y.Z.apk` 与 `dist-ota/latest.json`（含自动计算的 SHA-256）：
   ```bash
   ./scripts/pack_ota.sh \
     --base-url "https://your-domain.com/swarmunity-app" \
     --notes "1. 新功能说明\n2. 问题修复"
   ```
3. 将生成的 2 个文件上传到你的静态服务器，在 App **「设置 → 应用更新（自有服务器 OTA）」** 填入 `https://your-domain.com/swarmunity-app/latest.json` 即可。

---

## 本地编译与发布签名

### 环境要求
- Flutter `3.50+`（Dart `3.14+`）
- OpenJDK `17`
- Android SDK（`compileSdk 37` / `build-tools 35+`）

### 正式签名配置（可选）
不配置 `android/key.properties` 时会自动回退到 Debug 签名用于开发调试；打正式发布包时，使用 `keytool` 生成自己的 `.jks` 密钥并创建 `android/key.properties`（已在 `.gitignore` 中忽略，请勿提交）：

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=swarmunity-release
storeFile=/path/to/swarmunity-release.jks
```

### 检查、测试与构建

```bash
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64 --split-debug-info=build/app/outputs/symbols
```

产物路径：`build/app/outputs/flutter-apk/app-release.apk`（约 9.6 MiB）

---

## 致谢与上游项目

- 核心服务端与 Web 指挥台：**[Swarmunity / 清禾（https://github.com/swfly/Swarmunity）](https://github.com/swfly/Swarmunity)**
- 欢迎提 Issue / PR 交流移动端体验优化建议。
