#!/usr/bin/env bash
# Swarmunity Android/Flutter 外接盘工具链一键环境变量脚本
# 用法: source scripts/env.sh

export TOOLCHAIN_ROOT="${TOOLCHAIN_ROOT:-/Volumes/hiksemi512/dev-toolchain}"
export FLUTTER_HOME="${TOOLCHAIN_ROOT}/flutter"
export JAVA_HOME="${TOOLCHAIN_ROOT}/jdk-17/Contents/Home"
export ANDROID_HOME="${TOOLCHAIN_ROOT}/android-sdk"
export ANDROID_SDK_ROOT="${ANDROID_HOME}"
export ANDROID_USER_HOME="${TOOLCHAIN_ROOT}/android-home"
export PUB_CACHE="${TOOLCHAIN_ROOT}/pub-cache"
export GRADLE_USER_HOME="${TOOLCHAIN_ROOT}/gradle"

# 默认使用国内官方镜像加速 Flutter / Pub 拉取，可按需覆盖
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

# 去重拼接 PATH
_swarmunity_prepend_path() {
  case ":$PATH:" in
    *":$1:"*) ;;
    *) export PATH="$1:$PATH" ;;
  esac
}

_swarmunity_prepend_path "${ANDROID_HOME}/platform-tools"
_swarmunity_prepend_path "${ANDROID_HOME}/cmdline-tools/latest/bin"
_swarmunity_prepend_path "${JAVA_HOME}/bin"
_swarmunity_prepend_path "${FLUTTER_HOME}/bin"
unset -f _swarmunity_prepend_path

echo "[swarmunity-app] Toolchain loaded from ${TOOLCHAIN_ROOT}"
echo "  FLUTTER_HOME     = ${FLUTTER_HOME}"
echo "  JAVA_HOME        = ${JAVA_HOME}"
echo "  ANDROID_HOME     = ${ANDROID_HOME}"
echo "  PUB_CACHE        = ${PUB_CACHE}"
echo "  GRADLE_USER_HOME = ${GRADLE_USER_HOME}"
