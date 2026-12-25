# Swarmunity Android Client（Flutter 原生优先 + 完整网页兜底）

Swarmunity / 清禾 的独立 **Android 原生客户端**（基于 Flutter + Android Kotlin 原生桥接），零修改服务端代码，直连 Swarmunity 现有 HTTP / SSE 接口，同时保留内置完整网页版作为低频功能兜底。

---

## 核心特性（v1.2.0）

1. **多节点管理与自动登录**
   - 支持添加、编辑、删除与拖拽排序多个 Swarmunity 节点（Android KeyStore 加密存储凭据）；
   - 同时支持 **公网中继模式**（兼容 `/zl` 等子路径、自动登录与 401 续期）与 **局域网 HTTP 明文直连**；
   - 支持「启动自动进入上次节点」。

2. **Apple 纯净浅色主题（默认）与四档即时切换**
   - 默认启用 Apple iOS/macOS 风格浅色配色（纯净冷灰底 `#F2F2F7` + 纯白卡片 + 系统蓝），支持随时在设置页或节点页切换 **Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统**，状态栏与底部导航栏图标同步联动。

3. **1:1 复刻移动端工作台、提示板与常驻助理**
   - **5 栏底部 Dock**：`💬 会话` / `📡 提示板` / `➕ 新建` / `✨ 助理` / `⚙️ 设置`，自动同步节点 `/api/brand` 品牌名与自定义头像；
   - **会话收件箱与全屏详情**：默认展示活跃会话（一键唤醒休眠）、新建或扫描接管电脑历史会话；倒序贴底防白屏消息流、折叠工具胶囊、可折叠单行备忘、高对比度权限审批条、AI 下一步建议条、排队与草稿箱、行内模型/模式/自动批准浮层、相册选图/拍照/大图保存、原生录音转文字；
   - **雷达提示板 & 常驻助理 & A2A 站内信**：原生扫描/筛选/处理提示板、助理快捷指令芯片（巡检简报/查未托管/谁在等我/引擎切换/原声语音直传兜底）、原生站内信收件箱与直接回复。

4. **四引擎精细额度监控 & 原生 Token 小票**
   - 优先直连 `token-receipt` 插件接口（未安装插件的节点自动退回 `/api/usage`）；
   - **额度监控**：agy 分组 5h/周额度进度条与重置倒计时、Codex 余额或 404 本地 14 天统计降级、Kiro Credits 与奖励积分进度条、活跃会话上下文水位 Top 10；
   - **Token 小票**：26 齿锯齿热敏/暗夜双票面、今日/7 天/30 天周期与四引擎筛选、趣味换算与条形码、一键复制纯文字小票、原生 3× 高清保存 PNG 到手机系统 `Downloads` 目录。

5. **锁屏系统级通知 + 自有服务器 OTA 覆盖更新**
   - 前台实时流 + 后台前台服务（`SwarmunityMonitorService`）双通道去重推送，点击系统通知直达对应会话详情；
   - 内置 **自有服务器 OTA 升级**（配置任意静态服务器 `latest.json` 地址即可自动检查、流式下载进度条、SHA-256 完整性校验并调起系统安装器无损覆盖升级）。

---

## 手机端安装

直接前往本仓库 **Releases** 页面下载最新已正式签名的 `swarmunity-v1.2.0.apk` 安装即可：

- 支持 Android 7.0+；
- 首次安装请在系统提示中允许「安装未知来源应用」；
- 使用专属 4096 位 RSA 正式证书签名，后续版本可直接覆盖安装并保留所有已存节点与登录凭据。

---

## 自有服务器 OTA 在线更新接入（3 步）

本客户端不绑定任何第三方分发平台，只需你自己的任意公网静态服务器（Nginx / Caddy / 对象存储 OSS / R2 / GitHub Releases）：

1. 在 `pubspec.yaml` 中递增 `version: X.Y.Z+BUILD`（`+` 后面的构建号必须大于旧版）；
2. 运行打包脚本生成 OTA 发布包：
   ```bash
   ./scripts/pack_ota.sh \
     --base-url "https://your-domain.com/swarmunity-app" \
     --notes "1. 新功能说明\n2. 问题修复"
   ```
   脚本会在 `dist-ota/` 生成 `latest.json`（含自动计算的 SHA-256）和 `swarmunity-vX.Y.Z.apk`；
3. 将这 2 个文件上传到你的静态服务器目录，并在手机 App **「设置 → 应用更新（自有服务器 OTA）」** 中填入 `https://your-domain.com/swarmunity-app/latest.json` 即可。

`latest.json` 格式示例：

```json
{
  "version": "1.2.1",
  "build": 8,
  "apk_url": "https://your-domain.com/swarmunity-app/swarmunity-v1.2.1.apk",
  "sha256": "<64-char-sha256>",
  "release_notes": "1. 优化体验\n2. 修复问题",
  "force": false
}
```

---

## 本地编译与正式签名配置

### 1. 环境准备

- Flutter `3.50+`（Dart `3.14+`）
- OpenJDK `17`
- Android SDK（`compileSdk 37` / `build-tools 35+`）

### 2. 配置正式签名（可选）

不配置 `android/key.properties` 时会自动回退到 Debug 签名用于本地测试；打包正式发布包前，生成自己的发布密钥并创建 `android/key.properties`（已在 `.gitignore` 中忽略，切勿提交到仓库）：

```bash
keytool -genkeypair -v \
  -keystore /path/to/swarmunity-release.jks \
  -storetype PKCS12 -keyalg RSA -keysize 4096 -validity 18250 \
  -alias swarmunity-release
```

`android/key.properties` 示例：

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=swarmunity-release
storeFile=/path/to/swarmunity-release.jks
```

### 3. 检查、测试与打包

```bash
flutter analyze
flutter test
flutter build apk --release
```

产物路径：`build/app/outputs/flutter-apk/app-release.apk`
