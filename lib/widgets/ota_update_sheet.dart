import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/ota_update_service.dart';
import 'top_toast.dart';

/// 展示自有服务器 OTA 更新弹窗（版本对比 + 流式下载进度 + SHA-256 校验 + 一键调起系统安装）。
Future<void> showOtaUpdateSheet(
  BuildContext context, {
  required OtaCheckResult checkResult,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: !checkResult.latest.force,
    enableDrag: !checkResult.latest.force,
    backgroundColor: MobileTheme.bgElev,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _OtaUpdateSheetBody(checkResult: checkResult),
  );
}

/// 打开「配置自有服务器 OTA 清单地址」弹窗（附 `latest.json` 示例一键复制）。
Future<String?> showOtaConfigDialog(
  BuildContext context, {
  required NodeStorage storage,
  required String currentUrl,
}) async {
  final saved = await showDialog<String>(
    context: context,
    builder: (ctx) => _OtaConfigDialog(initialUrl: currentUrl),
  );
  if (saved != null) {
    await storage.setOtaManifestUrl(saved);
  }
  return saved;
}

class _OtaConfigDialog extends StatefulWidget {
  const _OtaConfigDialog({required this.initialUrl});

  final String initialUrl;

  @override
  State<_OtaConfigDialog> createState() => _OtaConfigDialogState();
}

class _OtaConfigDialogState extends State<_OtaConfigDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return AlertDialog(
      backgroundColor: MobileTheme.bgElev,
      title: const Text('自有服务器 OTA 更新地址'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '在你的服务器任意静态目录放置 latest.json 和最新安装包，填入 latest.json 地址即可支持手机端一键检查与覆盖升级。',
              style: TextStyle(fontSize: 12.5, color: MobileTheme.textSoft),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ctrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'latest.json 地址',
                hintText: 'https://your-domain.com/swarmunity-app/latest.json',
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: MobileTheme.codeBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: MobileTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'latest.json 格式示例',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.textSoft,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(
                            const ClipboardData(
                              text: OtaUpdateService.sampleManifestJson,
                            ),
                          );
                          TopToast.show(context, '已复制 latest.json 模板');
                        },
                        child: Text(
                          '复制模板',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    OtaUpdateService.sampleManifestJson,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: MobileTheme.text,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: MobileTheme.accent,
            foregroundColor: MobileTheme.onAccent,
          ),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('保存地址'),
        ),
      ],
    );
  }
}

class _OtaUpdateSheetBody extends StatefulWidget {
  const _OtaUpdateSheetBody({required this.checkResult});

  final OtaCheckResult checkResult;

  @override
  State<_OtaUpdateSheetBody> createState() => _OtaUpdateSheetBodyState();
}

class _OtaUpdateSheetBodyState extends State<_OtaUpdateSheetBody> {
  bool _downloading = false;
  OtaDownloadProgress? _progress;
  String? _downloadedPath;
  bool _needUnknownSourcePermission = false;
  String? _error;

  Future<void> _startDownloadAndInstall() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _error = null;
      _needUnknownSourcePermission = false;
    });

    try {
      final path = await OtaUpdateService.downloadAndVerifyApk(
        widget.checkResult.latest,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadedPath = path;
      });
      await _triggerInstall(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    try {
      final res = await OtaUpdateService.triggerInstall(path);
      if (!mounted) return;
      if (res == 'need_permission') {
        setState(() => _needUnknownSourcePermission = true);
      } else {
        setState(() => _needUnknownSourcePermission = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '调起安装器失败：$e');
    }
  }

  String _fmtBytes(int b) {
    if (b >= 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (b >= 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '$b B';
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final latest = widget.checkResult.latest;
    final current = widget.checkResult.current;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: MobileTheme.borderStrong,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: MobileTheme.accentBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.system_update_rounded,
                    color: MobileTheme.accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '发现新版本 v${latest.version}',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.text,
                        ),
                      ),
                      Text(
                        '当前 ${current.displayLabel} → 目标 build ${latest.build}',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (latest.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: MobileTheme.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: MobileTheme.border),
                ),
                child: Text(
                  latest.releaseNotes,
                  style: TextStyle(
                    fontSize: 13,
                    color: MobileTheme.textSoft,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _progress?.fraction,
                minHeight: 7,
                borderRadius: BorderRadius.circular(99),
                color: MobileTheme.accent,
                backgroundColor: MobileTheme.bgSubtle,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    _progress == null
                        ? '正在连接服务器…'
                        : _progress!.totalBytes > 0
                            ? '${_fmtBytes(_progress!.receivedBytes)} / ${_fmtBytes(_progress!.totalBytes)}（${((_progress!.fraction ?? 0) * 100).toStringAsFixed(0)}%）'
                            : '已下载 ${_fmtBytes(_progress!.receivedBytes)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                  const Spacer(),
                  if (_progress != null && _progress!.bytesPerSecond > 0)
                    Text(
                      '${_fmtBytes(_progress!.bytesPerSecond.round())}/s',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontFamily: 'monospace',
                        color: MobileTheme.textMuted,
                      ),
                    ),
                ],
              ),
            ],
            if (_needUnknownSourcePermission) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: MobileTheme.amberBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MobileTheme.amberBorder),
                ),
                child: Text(
                  '请在系统设置页开启「允许来自此来源的应用」，授权后返回点击下方「继续安装」即可直接覆盖升级。',
                  style: TextStyle(fontSize: 12, color: MobileTheme.amber),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: MobileTheme.coralBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MobileTheme.coralBorder),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 12, color: MobileTheme.coral),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                if (!latest.force && !_downloading)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MobileTheme.textSoft,
                        side: BorderSide(color: MobileTheme.borderStrong),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('稍后再说'),
                    ),
                  ),
                if (!latest.force && !_downloading) const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _downloading
                        ? null
                        : () {
                            if (_downloadedPath != null) {
                              _triggerInstall(_downloadedPath!);
                            } else {
                              _startDownloadAndInstall();
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      _downloading
                          ? '正在下载安装包…'
                          : _downloadedPath != null
                              ? '继续安装'
                              : '立即下载并覆盖更新',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
