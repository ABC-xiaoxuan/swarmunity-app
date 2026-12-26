#!/usr/bin/env bash
# Swarmunity HarmonyOS NEXT (OHOS) 工具链与缓存环境变量（全部指向外接盘 + DevEco Studio 6）
# 用法：source scripts/env_ohos.sh

export TOOLCHAIN_ROOT="/Volumes/hiksemi512/dev-toolchain"
export FLUTTER_OHOS_HOME="$TOOLCHAIN_ROOT/flutter-ohos"
export JAVA_HOME="$TOOLCHAIN_ROOT/jdk-17/Contents/Home"

export TOOL_HOME="/Applications/DevEco-Studio.app/Contents"
export DEVECO_SDK_HOME="$TOOL_HOME/sdk"
export OHOS_SDK_HOME="$DEVECO_SDK_HOME/default/openharmony"

# 全部缓存定向到外接盘，不占用 Mac 内置 SSD
export PUB_CACHE="$TOOLCHAIN_ROOT/ohos-pub-cache"
export OHPM_HOME="$TOOLCHAIN_ROOT/ohpm-cache"
export HVIGOR_USER_HOME="$TOOLCHAIN_ROOT/hvigor-home"

# 国内加速源与 OpenHarmony Flutter 镜像
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export FLUTTER_GIT_URL="https://gitcode.com/openharmony-tpc/flutter_flutter.git"

export PATH="$FLUTTER_OHOS_HOME/bin:$TOOL_HOME/tools/ohpm/bin:$TOOL_HOME/tools/hvigor/bin:$TOOL_HOME/tools/node/bin:$OHOS_SDK_HOME/toolchains:$JAVA_HOME/bin:$PATH"

echo "[swarmunity-app][OHOS] Toolchain loaded:"
echo "  FLUTTER_OHOS_HOME = $FLUTTER_OHOS_HOME"
echo "  DEVECO_SDK_HOME   = $DEVECO_SDK_HOME"
echo "  PUB_CACHE         = $PUB_CACHE"
echo "  OHPM_HOME         = $OHPM_HOME"
echo "  HVIGOR_USER_HOME  = $HVIGOR_USER_HOME"
