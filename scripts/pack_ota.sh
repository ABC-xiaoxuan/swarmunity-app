#!/usr/bin/env bash
set -euo pipefail

# 一键打包并生成自有服务器 OTA 发布产物（dist-ota/latest.json + APK）
# 用法：
#   ./scripts/pack_ota.sh --base-url "https://your-domain.com/swarmunity-app" --notes "1. Apple 浅色主题\n2. Token 小票与 OTA 更新"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BASE_URL=""
NOTES="常规功能优化与问题修复"
FORCE="false"
SKIP_BUILD="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url) BASE_URL="${2:-}"; shift 2 ;;
    --notes) NOTES="${2:-}"; shift 2 ;;
    --force) FORCE="true"; shift ;;
    --skip-build) SKIP_BUILD="true"; shift ;;
    *) echo "Unknown arg: $1"; exit 1 ;;
  esac
done

source "$SCRIPT_DIR/env.sh"
cd "$APP_DIR"

VER_LINE="$(grep -E '^version:' pubspec.yaml | head -n 1 | awk '{print $2}')"
VERSION="${VER_LINE%%+*}"
BUILD="${VER_LINE##*+}"

if [[ "$SKIP_BUILD" != "true" ]]; then
  echo "[pack_ota] Building slim arm64-v8a release APK v${VERSION}+${BUILD}..."
  flutter build apk --release --target-platform android-arm64 --split-debug-info=build/app/outputs/symbols
fi

SRC_APK="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
if [[ ! -f "$SRC_APK" ]]; then
  echo "[pack_ota] ERROR: APK not found at $SRC_APK" >&2
  exit 1
fi

OUT_DIR="$APP_DIR/dist-ota"
mkdir -p "$OUT_DIR"
APK_NAME="swarmunity-v${VERSION}.apk"
DST_APK="$OUT_DIR/$APK_NAME"
cp -f "$SRC_APK" "$DST_APK"

SHA256="$(shasum -a 256 "$DST_APK" | awk '{print $1}')"
NOW_ISO="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

if [[ -n "$BASE_URL" ]]; then
  CLEAN_BASE="${BASE_URL%/}"
  APK_URL="${CLEAN_BASE}/${APK_NAME}"
else
  APK_URL="${APK_NAME}"
fi

python3 - "$OUT_DIR/latest.json" "$VERSION" "$BUILD" "$APK_URL" "$SHA256" "$NOTES" "$FORCE" "$NOW_ISO" <<'PY'
import json, sys
out_path, version, build, apk_url, sha256, notes, force_str, now_iso = sys.argv[1:]
payload = {
    "version": version,
    "build": int(build),
    "apk_url": apk_url,
    "sha256": sha256,
    "release_notes": notes.replace("\\n", "\n"),
    "force": force_str.lower() == "true",
    "published_at": now_iso,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

echo ""
echo "[pack_ota] Done! Upload these 2 files to your static server:"
echo "  1. $OUT_DIR/latest.json"
echo "  2. $DST_APK"
echo "  SHA-256: $SHA256"
