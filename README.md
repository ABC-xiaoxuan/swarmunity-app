# Swarmunity Android Client（清禾移动端原生 App）

> **项目定位**：本仓库是开源多 Agent 托管指挥台 **[Swarmunity / 清禾（swfly/Swarmunity）](https://github.com/swfly/Swarmunity)** 的**独立 Android 原生客户端（Flutter + Kotlin）**，专注于提供轻量流畅的移动端原生体验。
>
> 本项目**不修改、不替代 Swarmunity 服务端**——请先在电脑或主机上部署上游服务端 [https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)，再使用本 App 通过公网中继或局域网直连接入。

---

## 为什么做这个 App？

Swarmunity 原生自带优秀的 Web 移动端界面，但在手机浏览器里长期使用仍有几个系统级限制：切到后台或锁屏收不到提醒、软键盘与超长历史消息滚动体验受限、多节点频繁切换登录较繁琐、无法直接调起原生录音与系统级安装更新。

本客户端采用 **「核心高频 100% 原生实现 + 网页兜底零缺失」** 的架构：
- 日常几乎全部高频操作（多节点管理、会话聊天与参数切换、文件与目录浏览、风格镜像与猜想预测、提示板、常驻助理、A2A 站内信、四引擎额度与 Token 小票、大肥鱼动态灵宠与实时天气、双分区插件开关）全部原生渲染；
- 安装包针对主流 `arm64-v8a` 手机开启 R8 精准裁剪并极致瘦身至 **~9.7 MB**，并提供内置网页版入口兜底极少数电脑端重型功能。

---

## 核心特性（v1.16.1）

| 模块 | 能力说明 |
| --- | --- |
| **通用第三方插件宿主与工作台置顶** | 零侵入通吃任意社区开发者插件：单插件独立容器（`PluginStandalonePage`）自动注入手机自适应样式并支持顶栏一键 **「适配 / 缩放」** 互切；内置无感原生桥（`PluginHostBridge`）自动接管 `blob:` / `data:` 导出直存手机下载目录、拦截本地路径改用原生文件查看器、转发网页通知到 Android 系统通知、补齐剪贴板并暴露标准 `window.SwarmunityApp`；支持把常用插件手动 **「⭐ 置顶到工作台」**（最多 6 个）、双用插件顶栏一键 **「找清禾」** 与非弹窗型插件完整网页兜底 |
| --- | --- |
| **原生助理语音通话（锁屏 + 蓝牙）** | 零第三方重型依赖打造的 100% 原生全屏语音通话页（`VoiceCallPage` + Kotlin `NativeVoiceCallEngine` + `SwarmunityVoiceCallService`），直连电脑端 `/api/voice/*` 专线：原生 16kHz 硬件回声消除/降噪收音、支持「**车载点按**」大盲操区与「**智能免提**」自适应底噪 VAD（带 384ms 预录防吞首字）、流式按句并行语音合成与原生队列播报、**Android 14+ 麦克风前台服务锁屏保活**、**蓝牙耳机/线控按键一键起说/发送/打断**、随时 0ms 打断、双端同步音色试听与语速设置，挂断自动生成一段话小结 |
| **交互问答卡、消息排队插话与一键压缩** | 1:1 对齐电脑端交互能力：助理与托管会话原生渲染 **单选/多选交互问答卡片（`AskQuestionCard`）**（带推荐项高亮与补充说明，一键提交结构化答案）；助理运行期间支持**继续输入排队**、查看待发队列条并一键 **「⚡ 插话」或「移出」**；快捷工具栏支持 **「🗜 压缩」**一键瘦身长对话上下文；结合 `ETag / 304` 零字节轮询与 `stream_only=1` 流式增量拉取显著省电省流量 |
| **完整 A2A 站内信与后台锁屏推送** | 升级为「**收件箱 / 联系人**」双标签：轻量列表按需加载线程详情、支持 **图片与文件附件预览/下载/上传发送**、**「✨ 让助理帮写」** 与 **「转交助理处理」**（自动跳转助理页）、联系人增删改与名片接受/忽略、单条消息与整条会话删除；后台保活服务同步以 `ETag / 304` 低功耗监测新站内信，锁屏也能实时推送带桌面角标的系统通知 |
| **原生插件市场与单插件独立容器** | 插件管理支持「已安装 / 插件市场」双标签页，直连官方社区插件市场分类筛选、搜索与本机版本比对；支持 **SHA-256 校验一键热装/升级/卸载** 与 **转交常驻助理审计源码安装**；深度对接 Swarmunity 上游 **`?plugin_only=<id>&theme=`** 推出无悬浮球、主题同步的**单插件独立容器页**（`PluginStandalonePage`），原生识别 `ui_target: desktop_only` 与纯助理技能插件，并在设置页提供**已装扩展一键快捷打开胶囊** |
| --- | --- |
| **原生多人协作会话（Collab）** | 1:1 复刻 Web 端多人协作体验：会话列表顶部新增 **`👥 多人`** 筛选分组，集中展示你加入的**外部房主协作房间**、**本机多人协作 Session** 与**多 Agent 群聊室**；点进外部协作房间走全原生聊天页（按运行/空闲自动轮询、多协作者署名气泡、单人↔协作模式切换横幅、本地草稿记忆、引用回复、房主关闭自动提示与署名/移除管理），本机任意会话均可在右上角 `⋯` 菜单一键开启/关闭协作并复制分享链接 |
| --- | --- |
| **Swarmunity Plus 官方云端免登** | 原生支持 **Swarmunity Plus（`smucloud.com`）官网统一账号 SSO 免登**：输入官网用户名/邮箱与密码自动完成多跳跨域认证、解析云端工作台域名并校验会话，遇到 401 自动静默续期并同步回内置网页；与「公网中继」「局域网直连」三模式并列，旧中继填 `smucloud.com` 时提供一键切换提示 |
| **Apple 风格视觉与多主题** | 采用 **Swarmunity 官网同款 Orbit 徽标**（荧光青绿底 + 深曜三叶轨道自适应图标、状态栏单色图标与应用内图标统一）；默认 Apple 系统浅色（`#F2F2F7` 分组列表 + 纯白卡片 + 系统蓝主色），零重启切换 **Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统**；全站统一顶部灵动胶囊提示（不挡底部输入框），状态栏与导航栏图标同步联动，关键操作带轻震动反馈 |
| **多节点、测速、迁移与首屏更新** | 支持 Plus 云端、公网中继（兼容 `/zl` 子路径）与局域网直连；支持编辑页一键「测试连接」、列表页一键/下拉测速显示在线延迟、拖拽排序、Android KeyStore 加密保存密码、剪贴板 JSON 备份与去重合并导入（默认隐藏密码），以及**节点列表页启动自动检查 OTA 更新与一键升级** |
| **1:1 原生工作台与会话** | 5 栏底部 Dock（会话 / 提示板 / 新建 / 助理 / 设置），自动同步 `/api/brand` 品牌名（如「清禾」）与头像；支持左滑休眠/唤醒、**未发送输入草稿自动记忆与 `[草稿]` 标记**、**会话内关键词搜索**、引用回复、**宽表格横向滚动 + 零依赖多语言代码块语法着色**、可搜索模型选择器与 Codex 思考深度切换、折叠工具日志、权限审批、拍照/选图/大图保存、原生录音转文字 |
| **应用内文件与工作目录浏览** | 点击消息内本地文件路径或会话 `⋯` 菜单中的 **「浏览当前工作目录」**，直接在 App 内查看代码、Markdown 预览、图片预览、**代码页内搜索与跳行高亮**、目录关键词过滤与下载，不再错误跳出外部浏览器 |
| **系统级分享与后台防杀引导** | 接入 Android `ACTION_SEND` 系统分享，支持从微信、浏览器、相册直接把文字、链接或截图「分享到 Swarmunity」并带入常驻助理或活跃会话；设置页内置**电池优化白名单实时检测与小米/华为/OPPO/vivo 防杀指引**，以及**存储与缓存管理**（灵宠素材 / 网页临时 / 内存图片一键清理） |
| **猜想预测 & 4 标签风格镜像** | 会话底部原生展示 AI 下一步猜想建议条（一键发送 / 编辑 / 采纳 / 忽略）；内置 Apple 风格 4 标签风格镜像页（风格画像 / 待确认规则 / 思维模式 / 决策轨迹），支持规则锁定、合并与手动提取 |
| **提示板、常驻助理 & A2A 站内信** | 原生雷达提示板（启动/停止扫描、状态筛选）；常驻助理快捷芯片（引擎切换 / 巡检简报 / 查未托管 / 谁在等我 / 思维镜像 / 清空对话，未配云端 STT 自动原声直传）；Apple 邮件风格 A2A 站内信收件箱、搜索、半屏群发与胶囊回复 |
| **四引擎额度 & Token 小票** | 首屏「核心配额总览」一眼看清 agy 5h/周额度、Codex 余额/今日消耗、Kiro Credits，活跃会话上下文水位支持点击直达对应会话；原生 26 齿热敏/暗夜 Token 小票带缓存/输入/输出三色比例条、单模型缓存命中角标、固定底栏与 3× 高清保存 PNG |
| **大肥鱼动态灵宠 & 实时天气** | 复用节点 `dafeiyu-pet` 插件接口实现电脑/手机双端状态同步；精灵图按需从节点拉取并降采样缓存（限制显存 LRU ~3.5 MB）；支持可拖拽/贴边隐藏悬浮小大肥鱼、喂食/摸头/聊天互动、6 套节日换装、实时天气与穿衣建议，以及喝水/久坐/下雨/自定义定时系统通知 |
| **双分区插件管理** | 设置页内置插件中心：**手机端本地插件**独立控制大肥鱼灵宠（关闭自动释放显存并停提醒）、Token 小票增强、风格镜像入口；**电脑节点远端插件**直连 `/api/plugins` 一键启停并热重载 |
| **极致流畅度与低功耗架构** | 常驻复用后台 Worker Isolate 整包解析大快照（空闲 45s 自动休眠）+ 180ms 合并节流与重复帧快筛；AI 流式吐字按段落/代码块切片缓存 + 单气泡局部刷新零掉帧；前后台单 SSE 无缝接力（前台流量与功耗减半）；主壳 4 标签懒加载且进子页零后台空刷；悬浮灵宠低功耗步进浮动（省掉约 90% 待机 GPU 提交） |
| **锁屏通知 & 自有服务器 OTA** | 切后台/锁屏自动交接 Android 前台保活服务（零分配指纹快筛去重推送），点击通知直达对应会话；不内置任何私人更新源，在设置页填入任意静态服务器 `latest.json` 地址即可自动检测、进度条下载、SHA-256 校验并一键覆盖升级 |

---

## 快速上手

### 1. 先准备好 Swarmunity / 清禾服务端
如果你还没有部署服务端，请先前往官方仓库按指引完成安装与启动：
- 上游服务端仓库：**[https://github.com/swfly/Swarmunity](https://github.com/swfly/Swarmunity)**

### 2. 下载并安装 Android 客户端
前往本仓库 **[Releases](https://github.com/ABC-xiaoxuan/swarmunity-app/releases)** 下载最新正式签名的 `swarmunity-v1.16.1-arm64.apk`（arm64 瘦身包，约 10.4 MB）安装到 Android 7.0+ 手机：
1. 首次安装按系统提示允许「安装未知来源应用」；
2. 打开 App → 点击右上角 **「添加节点」**：
   - **☁️ Swarmunity Plus 模式**：填写 `smucloud.com` 官网用户名/邮箱与密码即可自动免登进入云端工作台；
   - **公网中继模式**：填写自建中继地址（例如 `https://your-relay.example.com/zl`）、主机识别码（`node_id`）和访问密码；
   - **局域网直连模式**：同一 Wi-Fi 下填写 `http://<主机局域网IP>:3721`（无需密码）；
3. 点击节点即可进入原生工作台。

---

## 对接的服务端接口一览（给开发者参考）

本客户端完全复用了 [swfly/Swarmunity](https://github.com/swfly/Swarmunity) 既有 HTTP / SSE 接口，无需服务端做任何额外改造：

- **认证与实时流**：`POST /api/auth/login`、`GET /api/snapshot`、`GET /api/events` (SSE)、`GET /api/brand`
- **托管会话与多人协作**：`GET /api/managed/{work_id}/messages`、`POST /send` `/wake` `/hibernate` `/cancel` `/permission`、`PATCH /memory`、`POST/PATCH/DELETE /ideas`、`POST /api/managed/new`、`GET /api/discover/sessions`、`POST /api/managed/adopt`、`DELETE /api/managed/{work_id}`、`POST /api/uploads/file`；协作接口 `GET /api/collab/sessions`、`POST /api/managed/{work_id}/mode`、`DELETE /api/collab/joined/{token}`、`GET /api/room/{token}/state`、`POST /api/room/{token}/send`、`POST /api/chatgroup`
- **文件浏览与风格镜像**：`GET /api/files/read`、`GET /api/files/list`、`/api/style/predictions`、`/api/style/mirror` (`/rules` `/extract`)
- **提示板与常驻助理**：`/api/radar` (`/scan` `/cancel` `/items/{id}`)、`/api/chat` (`/cancel` `/upload` `/config`)、`/api/briefing`、`/api/voice/stt`
- **A2A 站内信、插件市场与用量**：`/api/a2a/state` `/sync` `/send` `/threads/{id}/read`、`/api/plugins` (`/import` `/toggle` `/reload` `DELETE /{id}`)、官方插件市场 `GET /api/plugins`（含 SHA-256 校验与 `install_prompt` 审计安装）、`/api/usage` (`/refresh`)；启用对应插件时自动接入 `/api/plugin-api/token-receipt/*` 与 `/api/plugin-api/dafeiyu-pet/*`

---

## 项目结构

```text
lib/
├── main.dart                        # 应用入口与全局主题监听
├── core/
│   ├── mobile_theme.dart            # Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统主题中心
│   ├── swarm_api_client.dart        # HTTP/上传/插件/文件/401 自动续期客户端
│   ├── sse_client.dart              # 实时快照 SSE 长连接（180ms 合并节流 / 重复帧快筛）
│   ├── json_decode_helper.dart      # 常驻复用后台 Worker Isolate（大快照异步解码与建模）
│   ├── system_bridge_service.dart   # Android 系统分享、电池白名单检测与原生缓存桥接
│   ├── cache_manager_service.dart   # 灵宠/应用网页/内存图片缓存统计与一键清理
│   ├── notification_service.dart    # 系统通知与前后台单连接保活接力桥接
│   ├── plugin_market_service.dart   # 官方插件市场目录拉取、下载与 SHA-256 校验服务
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
│   ├── collab_models.dart           # 本机协作 / 外部加入房间 / 群聊室与实时房间状态模型
│   ├── token_receipt_models.dart    # 四引擎精细额度与 Token 小票模型
│   ├── pet_models.dart              # 大肥鱼灵宠、天气与节日换装模型
│   ├── plugin_market_models.dart    # 官方插件市场条目与版本比对模型
│   └── plugin_models.dart           # 手机端与节点远端插件模型
├── pages/
│   ├── node_list_page.dart          # Apple 风格多节点管理与登录入口
│   ├── native_shell_page.dart       # 5 栏底部 Dock 原生主壳 + 灵宠浮层宿主
│   ├── workbench_tab.dart           # 会话列表与新建/接管面板
│   ├── session_detail_page.dart     # 全屏会话详情（防白屏 / 审批 / 调参 / 浏览目录 / 协作开关）
│   ├── collab_room_page.dart        # 原生外部协作房间聊天页与单人↔协作设置面板
│   ├── file_viewer_page.dart        # 应用内代码/Markdown/图片查看器与目录浏览器
│   ├── style_mirror_page.dart       # 4 标签原生风格镜像页
│   ├── radar_tab.dart               # 聊天提示板
│   ├── assistant_tab.dart           # 常驻助理（同步 /api/brand）
│   ├── a2a_inbox_page.dart          # Apple 邮件风格 A2A 站内信收件箱与回复
│   ├── usage_receipt_sheet.dart     # 四引擎额度监控 & 原生 Token 小票面板
│   ├── pet_weather_sheet.dart       # 灵宠互动、实时天气、6 套节日换装与提醒面板
│   ├── plugin_manager_page.dart     # 双标签插件中心（已安装管理 + 官方插件市场）
│   ├── plugin_standalone_page.dart  # 单插件独立容器页（对接 ?plugin_only= 与主题同步）
│   ├── more_tab.dart                # Apple 分组设置页（主题 / 插件 / OTA / 通知）
│   └── workbench_webview_page.dart  # 完整网页版兜底工作台
└── widgets/                         # 底部导航、流式分块 Markdown 气泡、代码着色器、顶部胶囊提示、模型选择器、大肥鱼浮窗、猜想条、OTA 弹窗

android/app/src/main/kotlin/com/swarmunity/swarmunity_app/
├── MainActivity.kt                  # 下载 / 通知 / 录音 / 系统分享 / 电池白名单 / 缓存 / OTA 原生桥接
├── SwarmunityMonitorService.kt      # 锁屏后台 SSE 监听前台服务（零分配指纹快筛）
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

产物路径：`build/app/outputs/flutter-apk/app-release.apk`（约 9.7 MB，R8 精准裁剪）

---

## 致谢与上游项目

- 核心服务端与 Web 指挥台：**[Swarmunity / 清禾（https://github.com/swfly/Swarmunity）](https://github.com/swfly/Swarmunity)**
- 欢迎提 Issue / PR 交流移动端体验优化建议。
