import 'dart:io' show Platform;

/// 当前是否运行在纯血鸿蒙（HarmonyOS NEXT / OpenHarmony）平台。
bool get isHarmonyOS {
  try {
    return Platform.operatingSystem == 'ohos';
  } catch (_) {
    return false;
  }
}
