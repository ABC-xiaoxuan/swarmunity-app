# Swarmunity Android Client（清禾移动端原生 App）

> **项目定位**：本仓库是开源多 Agent 托管指挥台 **[Swarmunity / 清禾（swfly/Swarmunity）](https://github.com/swfly/Swarmunity)** 的**独立 Android 原生客户端（Flutter + Kotlin）**，专注于提供移动端原生 App 体验。
>
> 本项目**不修改、不替代 Swarmunity 服务端**——请先在电脑或主机上部署上游服务端 [https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)，再使用本 App 通过公网中继或局域网直连接入。

---

## 为什么做这个 App？

Swarmunity 原生自带优秀的 Web 移动端界面，但在手机浏览器里长期使用仍有几个系统级限制：切到后台或锁屏收不到提醒、软键盘与超长历史消息滚动体验受限、多节点频繁切换登录较繁琐、无法直接调起原生录音与系统级安装更新。

本客户端采用 **「高频 1:1 原生实现 + 低频完整网页兜底」** 的架构：
- 日常 95% 的高频操作（多节点切换、工作台会话管理、聊天与代码复制、权限审批、提示板、常驻助理、站内信、额度与 Token 小票）全部原生渲染；
- 极少数低频重型弹窗（实时语音通话、插件中心、风格镜像、成果画廊、协作房间）保留一键进入内置完整网页版工作台兜底，零功能缺失。

---

## 核心特性（v1.2.0）

| 模块 | 能力说明 |
| --- | --- |
| **多节点与自动登录** | 支持公网中继（兼容 `/zl` 等子路径、自动登录与 401 自动续期）和局域网明文直连；支持多节点拖拽排序、Android KeyStore 加密保存密码、启动自动进入上次节点 |
| **Apple 浅色与主题切换** | 默认 Apple 风格纯净浅色主题（`#F2F2F7` + 纯白卡片 + 系统蓝），支持随时零重启切换 **Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统**，状态栏与底部导航栏深浅图标同步联动 |
| **1:1 原生工作台与会话** | 5 栏底部 Dock（会话 / 提示板 / 新建 / 助理 / 设置），同步 `/api/brand` 品牌名与头像；活跃会话筛选与一键唤醒、新建或扫描接管电脑历史会话；倒序贴底防白屏消息流、折叠工具调用胶囊、可折叠单行备忘条、高对比度权限审批卡片、AI 下一步建议条、排队与草稿箱、行内模型/模式/自动放行浮层、拍照/选图/大图保存、原生录音转文字 |
| **提示板、常驻助理与站内信** | 原生雷达提示板（启动/停止扫描、状态筛选与处理）；常驻助理快捷芯片（引擎切换 / 巡检简报 / 查未托管 / 谁在等我 / 清空对话，未配云端 STT 自动原声直传）；原生 A2A 站内信收件箱、未读红点与直接回复 |
| **四引擎额度 & Token 小票** | 优先直连 `token-receipt` 插件接口（未装插件自动退回 `/api/usage`）：展示 agy 5h/周进度条与重置倒计时、Codex 余额或 404 本地 14 天统计、Kiro Credits 与奖励积分、活跃会话上下文水位 Top 10；原生 26 齿锯齿热敏/暗夜 Token 小票，支持周期/引擎筛选、一键复制文字小票及 3× 高清保存 PNG 到系统下载目录 |
| **锁屏系统级通知** | 前台 SSE 流 + Android 前台保活服务双通道去重推送，锁屏或切到其他应用时实时弹通知栏横幅，点击通知直达对应会话详情页 |
| **自有服务器 OTA 更新** | 不绑定任何第三方平台，在设置页填入任意静态服务器 `latest.json` 地址即可自动检查新版本、流式下载进度条、SHA-256 校验并一键调起安卓系统安装器覆盖升级 |

---

## 快速上手

### 1. 先准备好 Swarmunity / 清禾服务端
如果你还没有部署服务端，请先前往官方仓库按指引完成安装与启动：
- 上游服务端仓库：**[https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)**

### 2. 下载并安装 Android 客户端
前往本仓库 **[Releases](https://github.com/ABC-xiaoxuan/swarmunity-app/releases)** 下载最新正式签名的 `swarmunity-v1.2.0.apk` 安装到 Android 7.0+ 手机：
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
- **提示板、预测与常驻助理**：`/api/radar` (`/scan` `/cancel` `/items/{id}`)、`/api/style/predictions`、`/api/chat` (`/cancel` `/upload` `/config`)、`/api/briefing`、`/api/voice/stt`
- **A2A 站内信与用量/小票**：`/api/a2a/state` `/sync` `/send` `/threads/{id}/read`、`/api/usage` (`/refresh`)；若节点启用了 `token-receipt` 插件，自动升级调用 `/api/plugin-api/token-receipt/quota` 与 `/receipt`

---

## 项目结构

```text
lib/
├── main.dart                        # 应用入口与全局主题监听
├── core/
│   ├── mobile_theme.dart            # Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统主题中心
│   ├── swarm_api_client.dart        # HTTP/上传/401 自动续期客户端
│   ├── sse_client.dart              # 实时快照 SSE 长连接
│   ├── notification_service.dart    # 系统通知与后台保活服务桥接
│   ├── ota_update_service.dart      # 自有服务器 OTA 检查、下载与 SHA-256 校验
│   ├── audio_recorder_service.dart  # 原生录音桥接
│   ├── download_service.dart        # MediaStore 系统下载目录写入
│   ├── node_storage.dart            # 加密节点配置与本地偏好持久化
│   └── cookie_parser.dart / url_utils.dart / relay_auth_service.dart
├── models/
│   ├── node_config.dart             # 节点配置模型
│   ├── swarm_models.dart            # 会话 / 助理 / 提示板 / A2A / 额度模型
│   └── token_receipt_models.dart    # 四引擎精细额度与 Token 小票模型
├── pages/
│   ├── node_list_page.dart          # 多节点管理与登录入口
│   ├── native_shell_page.dart       # 5 栏底部 Dock 原生主壳
│   ├── workbench_tab.dart           # 会话列表与新建/接管面板
│   ├── session_detail_page.dart     # 全屏会话详情（贴底防白屏 / 审批 / 草稿 / 调参）
│   ├── radar_tab.dart               # 聊天提示板
│   ├── assistant_tab.dart           # 常驻助理
│   ├── a2a_inbox_page.dart          # A2A 站内信收件箱与回复
│   ├── usage_receipt_sheet.dart     # 四引擎额度监控 & 原生 Token 小票面板
│   ├── more_tab.dart                # 主题切换 / OTA 更新 / 通知 / 节点设置
│   └── workbench_webview_page.dart  # 完整网页版兜底工作台
└── widgets/                         # 底部导航、Markdown 气泡、品牌头像、OTA 弹窗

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
2. 运行打包脚本生成 `dist-ota/latest.json`（含自动计算的 SHA-256）和 `dist-ota/swarmunity-vX.Y.Z.apk`：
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
flutter build apk --release
```

产物路径：`build/app/outputs/flutter-apk/app-release.apk`

---

## 致谢与上游项目

- 核心服务端与 Web 指挥台：**[Swarmunity / 清禾（https://github.com/swfly/Swarmunity）](https://github.com/swfly/Swarmunity)**
- 欢迎提 Issue / PR 交流移动端体验优化建议。
