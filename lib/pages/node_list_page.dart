import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../core/cookie_parser.dart';
import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/notification_service.dart';
import '../core/ota_update_service.dart';
import '../core/relay_auth_service.dart';
import '../core/system_bridge_service.dart';
import '../core/url_utils.dart';
import '../models/node_config.dart';
import '../widgets/ota_update_sheet.dart';
import '../widgets/top_toast.dart';
import 'native_shell_page.dart';

class _NodeProbeStatus {
  const _NodeProbeStatus({
    this.probing = false,
    this.online,
    this.latencyMs,
    this.message = '',
  });

  final bool probing;
  final bool? online;
  final int? latencyMs;
  final String message;
}

class NodeListPage extends StatefulWidget {
  const NodeListPage({
    super.key,
    required this.storage,
    required this.authService,
  });

  final NodeStorage storage;
  final RelayAuthService authService;

  @override
  State<NodeListPage> createState() => _NodeListPageState();
}

class _NodeListPageState extends State<NodeListPage> {
  List<NodeConfig> _nodes = <NodeConfig>[];
  String? _lastNodeId;
  bool _autoEnterLastNode = false;
  bool _bgNotificationsEnabled = true;
  bool _loading = true;
  bool _connecting = false;
  String? _connectingLabel;
  bool _cancelAutoEnter = false;
  StreamSubscription<String>? _notifTapSub;
  StreamSubscription<SharedPayload>? _shareSub;
  bool _inWorkbench = false;
  final Map<String, _NodeProbeStatus> _probeMap = <String, _NodeProbeStatus>{};
  bool _probingAll = false;
  AppVersionInfo _appVersion = OtaUpdateService.fallbackVersion;
  String _otaManifestUrl = '';
  bool _otaAutoCheck = true;
  bool _checkingOta = false;
  OtaCheckResult? _availableUpdate;

  @override
  void initState() {
    super.initState();
    _notifTapSub = NotificationService.tappedWorkIds.listen((workId) {
      if (_inWorkbench || !mounted) return;
      _enterLastNodeForNotification(workId);
    });
    _shareSub = SystemBridgeService.sharedPayloads.listen((payload) {
      if (_inWorkbench || !mounted || !payload.hasContent) return;
      _enterLastNodeForShare(payload);
    });
    _initData();
  }

  @override
  void dispose() {
    _notifTapSub?.cancel();
    _shareSub?.cancel();
    super.dispose();
  }

  void _enterLastNodeForNotification(String workId) {
    if (_nodes.isEmpty) return;
    final target = _nodes.cast<NodeConfig?>().firstWhere(
          (n) => n?.id == _lastNodeId,
          orElse: () => _nodes.first,
        );
    if (target != null) {
      _connectToNode(target, initialWorkId: workId);
    }
  }

  void _enterLastNodeForShare(SharedPayload payload) {
    if (_nodes.isEmpty) {
      _showSnack('请先添加一个 Swarmunity 节点后再接收分享内容', isError: true);
      return;
    }
    final target = _nodes.cast<NodeConfig?>().firstWhere(
          (n) => n?.id == _lastNodeId,
          orElse: () => _nodes.first,
        );
    if (target != null) {
      _connectToNode(target, initialSharedPayload: payload);
    }
  }

  Future<void> _initData() async {
    final nodes = await widget.storage.loadNodes();
    final lastId = await widget.storage.getLastNodeId();
    final autoEnter = await widget.storage.getAutoEnterLastNode();
    final bgNotify = await widget.storage.getBackgroundNotificationsEnabled();
    final otaUrl = await widget.storage.getOtaManifestUrl();
    final otaAuto = await widget.storage.getOtaAutoCheck();

    if (!mounted) return;
    setState(() {
      _nodes = nodes;
      _lastNodeId = lastId;
      _autoEnterLastNode = autoEnter;
      _bgNotificationsEnabled = bgNotify;
      _otaManifestUrl = otaUrl;
      _otaAutoCheck = otaAuto;
      _loading = false;
    });

    unawaited(
      OtaUpdateService.getAppVersion().then((appVer) {
        if (mounted) setState(() => _appVersion = appVer);
      }),
    );

    if (otaUrl.isNotEmpty && otaAuto && (!autoEnter || lastId == null)) {
      unawaited(_checkOtaUpdate(silent: true));
    }

    final pendingShare = await SystemBridgeService.consumePendingShare();
    if (!mounted) return;

    if (pendingShare != null && pendingShare.hasContent && _nodes.isNotEmpty) {
      final target = _nodes.cast<NodeConfig?>().firstWhere(
            (n) => n?.id == _lastNodeId,
            orElse: () => _nodes.first,
          );
      if (target != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_cancelAutoEnter) {
            _connectToNode(
              target,
              isAutoEnter: true,
              initialSharedPayload: pendingShare,
            );
          }
        });
        return;
      }
    }

    final pendingNotifWorkId =
        await NotificationService.consumePendingNotificationWorkId();
    if (!mounted) return;

    if (pendingNotifWorkId != null && _nodes.isNotEmpty) {
      final target = _nodes.cast<NodeConfig?>().firstWhere(
            (n) => n?.id == _lastNodeId,
            orElse: () => _nodes.first,
          );
      if (target != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_cancelAutoEnter) {
            _connectToNode(
              target,
              isAutoEnter: true,
              initialWorkId: pendingNotifWorkId,
            );
          }
        });
        return;
      }
    }

    if (autoEnter && lastId != null && !_cancelAutoEnter) {
      final target = _nodes.cast<NodeConfig?>().firstWhere(
            (n) => n?.id == lastId,
            orElse: () => null,
          );
      if (target != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_cancelAutoEnter) {
            _connectToNode(target, isAutoEnter: true);
          }
        });
      }
    }
  }

  Future<void> _toggleAutoEnter(bool value) async {
    setState(() {
      _autoEnterLastNode = value;
    });
    await widget.storage.setAutoEnterLastNode(value);
  }

  Future<void> _toggleBgNotifications(bool value) async {
    if (value) {
      final granted = await NotificationService.ensurePermission();
      if (!granted) {
        _showSnack('未获得系统通知权限，请在系统设置中开启通知权限', isError: true);
        if (!mounted) return;
        setState(() {
          _bgNotificationsEnabled = false;
        });
        await widget.storage.setBackgroundNotificationsEnabled(false);
        return;
      }
    } else {
      await NotificationService.stopBackgroundMonitor();
    }

    if (!mounted) return;
    setState(() {
      _bgNotificationsEnabled = value;
    });
    await widget.storage.setBackgroundNotificationsEnabled(value);
    _showSnack(
      value ? '已开启后台系统通知，进入节点后锁屏也可收提醒' : '已关闭后台保活通知（前台仍可弹出系统通知）',
    );
  }

  Future<void> _configureOtaUrl() async {
    final saved = await showOtaConfigDialog(
      context,
      storage: widget.storage,
      currentUrl: _otaManifestUrl,
    );
    if (saved == null || !mounted) return;
    setState(() {
      _otaManifestUrl = saved;
      if (saved.isEmpty) _availableUpdate = null;
    });
    if (saved.isNotEmpty) {
      _showSnack('已保存 OTA 更新地址，正在检查新版本…');
      unawaited(_checkOtaUpdate(silent: false));
    } else {
      _showSnack('已清空 OTA 更新地址');
    }
  }

  Future<void> _checkOtaUpdate({required bool silent}) async {
    if (_checkingOta) return;
    if (_otaManifestUrl.trim().isEmpty) {
      if (!silent) {
        await _configureOtaUrl();
      }
      return;
    }

    if (mounted) setState(() => _checkingOta = true);
    try {
      final result = await OtaUpdateService.checkForUpdate(_otaManifestUrl);
      if (!mounted) return;
      setState(() {
        _checkingOta = false;
        _availableUpdate = result.hasUpdate ? result : null;
      });
      if (result.hasUpdate) {
        if (!_inWorkbench && mounted) {
          await showOtaUpdateSheet(context, checkResult: result);
        }
      } else if (!silent) {
        _showSnack('当前已是最新版本（${result.current.displayLabel}）');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingOta = false);
      if (!silent) {
        _showSnack('检查更新失败：$e', isError: true);
      }
    }
  }

  Future<void> _openBackupImportSheet() async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _BackupImportSheet(
        nodes: _nodes,
        onExported: (msg) => _showSnack(msg),
        onImported: (merged, added, updated) async {
          await widget.storage.saveNodes(merged);
          if (!mounted) return;
          setState(() => _nodes = merged);
          _showSnack('导入成功：新增 $added 个，更新 $updated 个节点');
        },
      ),
    );
  }

  Future<void> _openThemePicker() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileTheme.bgElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        MobileTheme.watch(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '选择外观主题',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.text,
                  ),
                ),
                const SizedBox(height: 10),
                for (final m in AppThemeMode.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      MobileTheme.mode == m
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: MobileTheme.mode == m
                          ? MobileTheme.accent
                          : MobileTheme.textMuted,
                    ),
                    title: Text(
                      m.label,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    subtitle: Text(
                      m.description,
                      style: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    onTap: () {
                      MobileTheme.setMode(m, storage: widget.storage);
                      Navigator.of(ctx).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _connectToNode(
    NodeConfig node, {
    bool isAutoEnter = false,
    String? initialWorkId,
    SharedPayload? initialSharedPayload,
  }) async {
    if (_connecting) return;

    try {
      UrlUtils.normalizeBaseUrl(
        node.isPlus ? node.portalBaseUrl : node.url,
      );
    } on FormatException catch (e) {
      _showSnack(e.message, isError: true);
      return;
    }

    setState(() {
      _connecting = true;
      _connectingLabel = node.isPlus
          ? '正在通过 Swarmunity Plus 免登「${node.name}」…'
          : (node.isRelay
              ? '正在登录中继节点「${node.name}」…'
              : '正在打开直连节点「${node.name}」…');
      _cancelAutoEnter = false;
    });

    var authCookies = const <ParsedCookie>[];
    String resolvedWorkbenchUrl = node.resolvedWorkbenchUrl;
    if (node.requiresAuth) {
      final authResult = await widget.authService.login(node);
      if (!mounted || _cancelAutoEnter) {
        if (mounted) {
          setState(() {
            _connecting = false;
            _connectingLabel = null;
          });
        }
        return;
      }

      if (!authResult.ok) {
        setState(() {
          _connecting = false;
          _connectingLabel = null;
        });
        _showErrorDialog(
          title: '连接「${node.name}」失败',
          message: authResult.errorMessage ?? '登录失败，请检查配置后重试',
        );
        return;
      }

      authCookies = authResult.cookies;
      if (authResult.resolvedUrl != null &&
          authResult.resolvedUrl!.trim().isNotEmpty) {
        resolvedWorkbenchUrl = authResult.resolvedUrl!.trim();
      }
      final targetEntryUrl = resolvedWorkbenchUrl.isNotEmpty
          ? UrlUtils.buildEntryUrl(resolvedWorkbenchUrl)
          : node.entryUrl;
      await widget.authService.injectCookies(
        node,
        authResult.cookies,
        targetUrl: targetEntryUrl,
      );

      if (!authResult.nodeOnline && mounted) {
        _showSnack('登录成功，但该主机当前离线，工作台会自动重连');
      }
    }

    if (!mounted || _cancelAutoEnter) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _connectingLabel = null;
        });
      }
      return;
    }

    final now = DateTime.now();
    final effectiveNode = node.copyWith(
      resolvedWorkbenchUrl: resolvedWorkbenchUrl,
      lastUsedAt: now,
    );
    final updatedNodes = _nodes
        .map((n) => n.id == node.id ? effectiveNode : n)
        .toList();
    await widget.storage.saveNodes(updatedNodes);
    await widget.storage.setLastNodeId(node.id);

    if (!mounted) return;
    setState(() {
      _nodes = updatedNodes;
      _lastNodeId = node.id;
      _connecting = false;
      _connectingLabel = null;
      _inWorkbench = true;
    });

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NativeShellPage(
          node: effectiveNode,
          authService: widget.authService,
          storage: widget.storage,
          initialCookies: authCookies,
          initialWorkId: initialWorkId,
          initialSharedPayload: initialSharedPayload,
        ),
      ),
    );
    _inWorkbench = false;
    final latestNodes = await widget.storage.loadNodes();
    final latestBg = await widget.storage.getBackgroundNotificationsEnabled();
    final latestOtaUrl = await widget.storage.getOtaManifestUrl();
    final latestOtaAuto = await widget.storage.getOtaAutoCheck();
    if (mounted) {
      setState(() {
        if (latestNodes.isNotEmpty) _nodes = latestNodes;
        _bgNotificationsEnabled = latestBg;
        _otaManifestUrl = latestOtaUrl;
        _otaAutoCheck = latestOtaAuto;
      });
    }
  }

  Future<void> _openNodeEditor({NodeConfig? editing}) async {
    final result = await showModalBottomSheet<NodeConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bgElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _NodeEditorSheet(
        initial: editing,
        nextOrder: _nodes.length,
        authService: widget.authService,
      ),
    );

    if (result == null) return;

    final updated = List<NodeConfig>.from(_nodes);
    if (editing == null) {
      updated.add(result);
    } else {
      final idx = updated.indexWhere((n) => n.id == editing.id);
      if (idx >= 0) {
        updated[idx] = result;
      }
    }

    await widget.storage.saveNodes(updated);
    if (!mounted) return;
    setState(() {
      _nodes = updated;
    });
    _showSnack(editing == null ? '已添加节点「${result.name}」' : '已更新节点「${result.name}」');
  }

  Future<void> _deleteNode(NodeConfig node) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        MobileTheme.watch(ctx);
        return AlertDialog(
          backgroundColor: MobileTheme.bgElev,
          title: const Text('删除节点'),
          content: Text('确定删除节点「${node.name}」吗？保存的地址与登录密码也会一并清除。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: MobileTheme.coral,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    final updated = _nodes.where((n) => n.id != node.id).toList();
    await widget.storage.saveNodes(updated);
    if (_lastNodeId == node.id) {
      await widget.storage.setLastNodeId(null);
      _lastNodeId = null;
    }
    if (!mounted) return;
    setState(() {
      _nodes = updated;
    });
    _showSnack('已删除节点「${node.name}」');
  }

  Future<void> _onReorderItem(int oldIndex, int newIndex) async {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final item = _nodes.removeAt(oldIndex);
      _nodes.insert(newIndex, item);
    });
    await widget.storage.saveNodes(_nodes);
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, message, isError: isError);
  }

  Future<_NodeProbeStatus> _probeSingleNode(NodeConfig node) async {
    final sw = Stopwatch()..start();
    if (node.requiresAuth) {
      final res = await widget.authService.login(node);
      sw.stop();
      if (res.ok) {
        return _NodeProbeStatus(
          online: true,
          latencyMs: sw.elapsedMilliseconds,
          message: node.isPlus
              ? 'Plus 免登通过${res.resolvedUrl != null ? '（${res.resolvedUrl}）' : ''}'
              : '连接成功，密码验证通过',
        );
      }
      return _NodeProbeStatus(
        online: false,
        latencyMs: sw.elapsedMilliseconds,
        message: res.errorMessage ?? '连接或登录失败',
      );
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('${node.url}/api/brand');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final resp = await req.close().timeout(const Duration(seconds: 6));
      await resp.drain<void>();
      sw.stop();
      if (resp.statusCode >= 200 && resp.statusCode < 400) {
        return _NodeProbeStatus(
          online: true,
          latencyMs: sw.elapsedMilliseconds,
          message: '局域网节点在线',
        );
      }
      return _NodeProbeStatus(
        online: false,
        latencyMs: sw.elapsedMilliseconds,
        message: '返回 HTTP ${resp.statusCode}',
      );
    } catch (e) {
      sw.stop();
      return _NodeProbeStatus(
        online: false,
        message: '无法连通节点（$e）',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _probeAllNodes() async {
    if (_probingAll || _nodes.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _probingAll = true;
      for (final n in _nodes) {
        _probeMap[n.id] = const _NodeProbeStatus(probing: true);
      }
    });
    final targets = List<NodeConfig>.of(_nodes);
    var onlineCount = 0;
    await Future.wait<void>(
      targets.map((n) async {
        final st = await _probeSingleNode(n);
        if (st.online == true) onlineCount++;
        if (!mounted) return;
        setState(() => _probeMap[n.id] = st);
      }),
    );
    if (!mounted) return;
    setState(() => _probingAll = false);
    _showSnack('测速完成：$onlineCount/${targets.length} 个节点在线');
  }

  void _showErrorDialog({required String title, required String message}) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) {
        MobileTheme.watch(ctx);
        return AlertDialog(
          backgroundColor: MobileTheme.bgElev,
          title: Row(
            children: [
              Icon(Icons.error_outline, color: MobileTheme.coral, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            message,
            style: TextStyle(color: MobileTheme.textSoft, height: 1.45),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8.5),
                border: Border.all(
                  color: MobileTheme.border.withValues(alpha: 0.8),
                  width: 0.8,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/icon/app_icon_ui.png',
                width: 32,
                height: 32,
                cacheWidth: 96,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: MobileTheme.accentBg,
                  child: Icon(
                    Icons.hub_rounded,
                    color: MobileTheme.accent,
                    size: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Swarmunity',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: MobileTheme.text,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_nodes.isNotEmpty)
            IconButton(
              tooltip: '检测所有节点在线与延迟',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              padding: EdgeInsets.zero,
              onPressed: _probingAll ? null : _probeAllNodes,
              icon: _probingAll
                  ? SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MobileTheme.accent,
                      ),
                    )
                  : Icon(
                      Icons.speed_rounded,
                      size: 19,
                      color: MobileTheme.textSoft,
                    ),
            ),
          IconButton(
            tooltip: '备份与导入节点配置',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: _connecting ? null : _openBackupImportSheet,
            icon: Icon(
              Icons.import_export_rounded,
              size: 19,
              color: MobileTheme.textSoft,
            ),
          ),
          IconButton(
            tooltip: '切换主题',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            onPressed: _openThemePicker,
            icon: Icon(
              MobileTheme.isDark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 19,
              color: MobileTheme.textSoft,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 12),
            child: FilledButton.icon(
              onPressed: _connecting ? null : () => _openNodeEditor(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text(
                '添加节点',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: MobileTheme.accent,
                foregroundColor: MobileTheme.onAccent,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              _buildAutoEnterBanner(),
              Expanded(
                child: _loading
                    ? Center(
                        child: CircularProgressIndicator(
                          color: MobileTheme.accent,
                        ),
                      )
                    : _nodes.isEmpty
                        ? _buildEmptyState()
                        : _buildNodeList(),
              ),
            ],
          ),
          if (_connecting) _buildConnectingOverlay(),
        ],
      ),
    );
  }

  Widget _buildAutoEnterBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF007AFF),
                  borderRadius: BorderRadius.circular(7.5),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  size: 16.5,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '启动自动进入上次节点',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    Text(
                      '进入后可在设置页或双击返回切换节点',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _autoEnterLastNode,
                activeColor: Colors.white,
                activeTrackColor: MobileTheme.jade,
                onChanged: _connecting ? null : _toggleAutoEnter,
              ),
            ],
          ),
          Divider(height: 10, indent: 38, color: MobileTheme.border),
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF3B30),
                  borderRadius: BorderRadius.circular(7.5),
                ),
                child: const Icon(
                  Icons.notifications_active_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '后台保活系统通知',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    Text(
                      '切到其他应用或锁屏时也能实时弹系统横幅提醒',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _bgNotificationsEnabled,
                activeColor: Colors.white,
                activeTrackColor: MobileTheme.jade,
                onChanged: _connecting ? null : _toggleBgNotifications,
              ),
            ],
          ),
          Divider(height: 10, indent: 38, color: MobileTheme.border),
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF5856D6),
                  borderRadius: BorderRadius.circular(7.5),
                ),
                child: const Icon(
                  Icons.system_update_alt_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _connecting
                      ? null
                      : (_availableUpdate != null
                          ? () => showOtaUpdateSheet(
                                context,
                                checkResult: _availableUpdate!,
                              )
                          : () => _checkOtaUpdate(silent: false)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _availableUpdate != null
                            ? '发现新版本 v${_availableUpdate!.latest.version}'
                            : '应用更新（v${_appVersion.versionName}）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _availableUpdate != null
                              ? MobileTheme.accent
                              : MobileTheme.text,
                        ),
                      ),
                      Text(
                        _availableUpdate != null
                            ? '点击立即下载并覆盖安装'
                            : (_otaManifestUrl.isNotEmpty
                                ? (_otaAutoCheck
                                    ? '启动自动检测，未进节点也可一键升级'
                                    : '已配置更新源，点右侧手动检查更新')
                                : '点击配置自有服务器 OTA 地址'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '配置 OTA 更新源地址',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                padding: EdgeInsets.zero,
                onPressed: _connecting ? null : _configureOtaUrl,
                icon: Icon(
                  Icons.tune_rounded,
                  size: 17,
                  color: MobileTheme.textMuted,
                ),
              ),
              const SizedBox(width: 4),
              FilledButton.tonal(
                onPressed: (_connecting || _checkingOta)
                    ? null
                    : (_availableUpdate != null
                        ? () => showOtaUpdateSheet(
                              context,
                              checkResult: _availableUpdate!,
                            )
                        : () => _checkOtaUpdate(silent: false)),
                style: FilledButton.styleFrom(
                  backgroundColor: _availableUpdate != null
                      ? MobileTheme.accent
                      : MobileTheme.accentBg,
                  foregroundColor: _availableUpdate != null
                      ? MobileTheme.onAccent
                      : MobileTheme.accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 30),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: _checkingOta
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: MobileTheme.accent,
                        ),
                      )
                    : Text(
                        _availableUpdate != null ? '立即升级' : '检查更新',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: MobileTheme.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/icon/app_icon_ui.png',
                width: 72,
                height: 72,
                cacheWidth: 192,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: MobileTheme.bgCard,
                  child: Icon(
                    Icons.dns_rounded,
                    size: 34,
                    color: MobileTheme.accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '还没有配置 Swarmunity 节点',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: MobileTheme.text,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '支持添加公网中继（自动登录）或局域网直连节点，点击即可进入原生工作台。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: MobileTheme.textMuted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: () => _openNodeEditor(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加第一个节点'),
              style: FilledButton.styleFrom(
                backgroundColor: MobileTheme.accent,
                foregroundColor: MobileTheme.onAccent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNodeList() {
    return RefreshIndicator(
      color: MobileTheme.accent,
      onRefresh: _probeAllNodes,
      child: ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        itemCount: _nodes.length,
        onReorder: _onReorderItem,
        proxyDecorator: (child, index, animation) {
          return Material(
            color: Colors.transparent,
            elevation: 6,
            child: child,
          );
        },
        itemBuilder: (context, index) {
          final node = _nodes[index];
          final isLast = node.id == _lastNodeId;
          return _NodeCard(
            key: ValueKey(node.id),
            node: node,
            index: index,
            isLastUsed: isLast,
            probeStatus: _probeMap[node.id],
            onTap: () => _connectToNode(node),
            onEdit: () => _openNodeEditor(editing: node),
            onDelete: () => _deleteNode(node),
          );
        },
      ),
    );
  }

  Widget _buildConnectingOverlay() {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.48),
        child: Center(
          child: Container(
            width: 280,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: MobileTheme.borderStrong),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: MobileTheme.accent),
                const SizedBox(height: 16),
                Text(
                  _connectingLabel ?? '正在连接…',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: MobileTheme.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 14),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _cancelAutoEnter = true;
                      _connecting = false;
                      _connectingLabel = null;
                    });
                  },
                  child: const Text('取消并返回列表'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    super.key,
    required this.node,
    required this.index,
    required this.isLastUsed,
    this.probeStatus,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final NodeConfig node;
  final int index;
  final bool isLastUsed;
  final _NodeProbeStatus? probeStatus;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (node.mode) {
      NodeMode.plus => const Color(0xFF5856D6),
      NodeMode.relay => MobileTheme.accent,
      NodeMode.direct => MobileTheme.jade,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isLastUsed ? MobileTheme.accentBorder : MobileTheme.border,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    color: MobileTheme.textMuted,
                    size: 20,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: badgeColor.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            node.mode.label,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: badgeColor,
                            ),
                          ),
                        ),
                        if (isLastUsed) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: MobileTheme.bgSubtle,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '上次',
                              style: TextStyle(
                                fontSize: 10,
                                color: MobileTheme.textSoft,
                              ),
                            ),
                          ),
                        ],
                        if (probeStatus != null) ...[
                          const SizedBox(width: 6),
                          if (probeStatus!.probing)
                            SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: MobileTheme.accent,
                              ),
                            )
                          else if (probeStatus!.online == true)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: MobileTheme.jade.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                probeStatus!.latencyMs != null
                                    ? '${probeStatus!.latencyMs}ms'
                                    : '在线',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.jade,
                                ),
                              ),
                            )
                          else if (probeStatus!.online == false)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: MobileTheme.coralBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '离线',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.coral,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      node.isPlus && node.resolvedWorkbenchUrl.isNotEmpty
                          ? node.resolvedWorkbenchUrl
                          : node.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    if (node.requiresAuth && node.nodeId.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        node.isPlus
                            ? 'Plus 账号：${node.nodeId}'
                            : '主机码：${node.nodeId}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: '编辑',
                icon: Icon(
                  Icons.edit_outlined,
                  size: 19,
                  color: MobileTheme.textSoft,
                ),
                onPressed: onEdit,
              ),
              IconButton(
                tooltip: '删除',
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 19,
                  color: MobileTheme.coral,
                ),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NodeEditorSheet extends StatefulWidget {
  const _NodeEditorSheet({
    this.initial,
    required this.nextOrder,
    required this.authService,
  });

  final NodeConfig? initial;
  final int nextOrder;
  final RelayAuthService authService;

  @override
  State<_NodeEditorSheet> createState() => _NodeEditorSheetState();
}

class _NodeEditorSheetState extends State<_NodeEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late NodeMode _mode;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _nodeIdCtrl;
  late final TextEditingController _passwordCtrl;
  bool _obscurePassword = true;
  bool _showPlusPortalField = false;
  bool _testing = false;
  bool? _testOk;
  String? _testMessage;

  bool get _relayLooksLikeSmucloud =>
      _mode == NodeMode.relay &&
      _urlCtrl.text.trim().toLowerCase().contains('smucloud.com');

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _mode = initial?.mode ?? NodeMode.plus;
    _nameCtrl = TextEditingController(text: initial?.name ?? '');
    _urlCtrl = TextEditingController(
      text: initial?.url ??
          (_mode == NodeMode.plus ? NodeConfig.defaultPlusPortalUrl : ''),
    );
    _nodeIdCtrl = TextEditingController(text: initial?.nodeId ?? '');
    _passwordCtrl = TextEditingController(text: initial?.password ?? '');
    if (initial != null &&
        initial.isPlus &&
        initial.url.trim().isNotEmpty &&
        initial.url.trim() != NodeConfig.defaultPlusPortalUrl) {
      _showPlusPortalField = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _nodeIdCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _switchMode(NodeMode nextMode) {
    if (_mode == nextMode) return;
    setState(() {
      final prevMode = _mode;
      _mode = nextMode;
      _testOk = null;
      _testMessage = null;
      if (nextMode == NodeMode.plus) {
        final curUrl = _urlCtrl.text.trim();
        if (curUrl.isEmpty ||
            prevMode != NodeMode.plus ||
            curUrl.toLowerCase().contains('smucloud.com')) {
          _urlCtrl.text = NodeConfig.defaultPlusPortalUrl;
          _showPlusPortalField = false;
        }
        if (_nameCtrl.text.trim().isEmpty) {
          _nameCtrl.text = 'Swarmunity Plus';
        }
      } else if (prevMode == NodeMode.plus &&
          _urlCtrl.text.trim() == NodeConfig.defaultPlusPortalUrl) {
        _urlCtrl.clear();
      }
    });
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    if (!_formKey.currentState!.validate()) return;
    HapticFeedback.selectionClick();
    setState(() {
      _testing = true;
      _testOk = null;
      _testMessage = _mode == NodeMode.plus
          ? '正在通过 Swarmunity Plus 校验账号并解析工作台…'
          : '正在检测连通性与凭据…';
    });

    final rawUrl = _mode == NodeMode.plus && _urlCtrl.text.trim().isEmpty
        ? NodeConfig.defaultPlusPortalUrl
        : _urlCtrl.text;
    final normalizedUrl = UrlUtils.normalizeBaseUrl(rawUrl);
    final candidate = NodeConfig(
      id: 'probe',
      name: _nameCtrl.text.trim(),
      mode: _mode,
      url: normalizedUrl,
      nodeId: _mode != NodeMode.direct ? _nodeIdCtrl.text.trim() : '',
      password: _mode != NodeMode.direct ? _passwordCtrl.text : '',
      createdAt: DateTime.now(),
    );

    final sw = Stopwatch()..start();
    if (candidate.requiresAuth) {
      final res = await widget.authService.login(candidate);
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = res.ok;
        if (res.ok) {
          _testMessage = candidate.isPlus
              ? 'Plus 免登成功（${sw.elapsedMilliseconds}ms）· 工作台：${res.resolvedUrl ?? normalizedUrl}'
              : '连接成功（${sw.elapsedMilliseconds}ms），中继登录验证通过';
        } else {
          _testMessage = res.errorMessage ?? '连接或登录失败';
        }
      });
      return;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .getUrl(Uri.parse('${candidate.url}/api/brand'))
          .timeout(const Duration(seconds: 6));
      final resp = await req.close().timeout(const Duration(seconds: 6));
      await resp.drain<void>();
      sw.stop();
      if (!mounted) return;
      final ok = resp.statusCode >= 200 && resp.statusCode < 400;
      setState(() {
        _testing = false;
        _testOk = ok;
        _testMessage = ok
            ? '直连成功（${sw.elapsedMilliseconds}ms），局域网节点在线'
            : '节点响应异常（HTTP ${resp.statusCode}）';
      });
    } catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testMessage = '无法连接到节点：$e';
      });
    } finally {
      client.close(force: true);
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    final rawUrl = _mode == NodeMode.plus && _urlCtrl.text.trim().isEmpty
        ? NodeConfig.defaultPlusPortalUrl
        : _urlCtrl.text;
    final normalizedUrl = UrlUtils.normalizeBaseUrl(rawUrl);
    final now = DateTime.now();
    final initial = widget.initial;
    final keepResolved = initial != null &&
        _mode == NodeMode.plus &&
        initial.isPlus &&
        initial.url.trim() == normalizedUrl &&
        initial.nodeId.trim() == _nodeIdCtrl.text.trim();

    final config = NodeConfig(
      id: initial?.id ?? now.microsecondsSinceEpoch.toString(),
      name: _nameCtrl.text.trim(),
      mode: _mode,
      url: normalizedUrl,
      nodeId: _mode != NodeMode.direct ? _nodeIdCtrl.text.trim() : '',
      password: _mode != NodeMode.direct ? _passwordCtrl.text : '',
      resolvedWorkbenchUrl: keepResolved ? initial.resolvedWorkbenchUrl : '',
      order: initial?.order ?? widget.nextOrder,
      createdAt: initial?.createdAt ?? now,
      lastUsedAt: initial?.lastUsedAt,
    );
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    widget.initial == null ? '添加 Swarmunity 节点' : '编辑节点',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SegmentedButton<NodeMode>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  ),
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                segments: const [
                  ButtonSegment<NodeMode>(
                    value: NodeMode.plus,
                    label: Text('☁️ Plus'),
                  ),
                  ButtonSegment<NodeMode>(
                    value: NodeMode.relay,
                    label: Text('公网中继'),
                  ),
                  ButtonSegment<NodeMode>(
                    value: NodeMode.direct,
                    label: Text('局域网直连'),
                  ),
                ],
                selected: <NodeMode>{_mode},
                onSelectionChanged: (selected) => _switchMode(selected.first),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: '节点别名',
                  hintText: _mode == NodeMode.plus
                      ? '例如：Swarmunity Plus'
                      : '例如：家里 Mac mini / 公司开发机',
                  border: const OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.next,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return '请输入节点别名';
                  }
                  return null;
                },
              ),
              if (_mode == NodeMode.plus) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _nodeIdCtrl,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '官网用户名 / 邮箱',
                    hintText: '填写 smucloud.com 注册账号',
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  validator: (v) {
                    if (_mode == NodeMode.plus &&
                        (v == null || v.trim().isEmpty)) {
                      return '请输入 Swarmunity Plus 官网用户名或邮箱';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: '官网登录密码',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () {
                        setState(() {
                          _obscurePassword = !_obscurePassword;
                        });
                      },
                    ),
                  ),
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _save(),
                  validator: (v) {
                    if (_mode == NodeMode.plus && (v == null || v.isEmpty)) {
                      return '请输入官网登录密码';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                if (!_showPlusPortalField)
                  Row(
                    children: [
                      Icon(
                        Icons.language_rounded,
                        size: 15,
                        color: MobileTheme.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '官网入口：${_urlCtrl.text.trim().isEmpty ? NodeConfig.defaultPlusPortalUrl : _urlCtrl.text.trim()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () =>
                            setState(() => _showPlusPortalField = true),
                        child: const Text(
                          '自定义入口',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  )
                else
                  TextFormField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Plus 官网地址',
                      hintText: NodeConfig.defaultPlusPortalUrl,
                      helperText: '默认 https://www.smucloud.com，登录时自动免登跳转工作台',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) {
                      if (_mode != NodeMode.plus) return null;
                      final raw = (v == null || v.trim().isEmpty)
                          ? NodeConfig.defaultPlusPortalUrl
                          : v;
                      try {
                        UrlUtils.normalizeBaseUrl(raw);
                        return null;
                      } on FormatException catch (e) {
                        return e.message;
                      }
                    },
                  ),
              ] else ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText:
                        _mode == NodeMode.relay ? '中继地址 URL' : '直连地址 URL',
                    hintText: _mode == NodeMode.relay
                        ? 'https://example.com/zl'
                        : 'http://192.168.1.10:3721',
                    helperText: _mode == NodeMode.relay
                        ? '支持根路径或子路径（如 /zl），自动去除末尾斜杠'
                        : '支持 HTTP 明文局域网地址，无需登录密码',
                    border: const OutlineInputBorder(),
                  ),
                  textInputAction: _mode == NodeMode.relay
                      ? TextInputAction.next
                      : TextInputAction.done,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return '请输入节点地址';
                    }
                    try {
                      UrlUtils.normalizeBaseUrl(v);
                      return null;
                    } on FormatException catch (e) {
                      return e.message;
                    }
                  },
                ),
                if (_relayLooksLikeSmucloud) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF5856D6).withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF5856D6).withValues(alpha: 0.32),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.cloud_done_outlined,
                          size: 16,
                          color: Color(0xFF5856D6),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '检测到 smucloud.com 地址，建议切换为「☁️ Plus」账号免登模式',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: const Color(0xFF5856D6),
                          ),
                          onPressed: () => _switchMode(NodeMode.plus),
                          child: const Text(
                            '一键切换',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_mode == NodeMode.relay) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _nodeIdCtrl,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: '主机识别码（node_id）',
                      hintText: '例如：mac-mini-home',
                      border: OutlineInputBorder(),
                    ),
                    textInputAction: TextInputAction.next,
                    validator: (v) {
                      if (_mode == NodeMode.relay &&
                          (v == null || v.trim().isEmpty)) {
                        return '请输入主机识别码';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: '访问密码（password）',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassword = !_obscurePassword;
                          });
                        },
                      ),
                    ),
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _save(),
                    validator: (v) {
                      if (_mode == NodeMode.relay && (v == null || v.isEmpty)) {
                        return '请输入访问密码';
                      }
                      return null;
                    },
                  ),
                ],
              ],
              if (_testMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: _testOk == true
                        ? MobileTheme.jade.withValues(alpha: 0.12)
                        : (_testOk == false
                            ? MobileTheme.coralBg
                            : MobileTheme.accentBg),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _testOk == true
                          ? MobileTheme.jade.withValues(alpha: 0.4)
                          : (_testOk == false
                              ? MobileTheme.coralBorder
                              : MobileTheme.accentBorder),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (_testing)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileTheme.accent,
                          ),
                        )
                      else
                        Icon(
                          _testOk == true
                              ? Icons.check_circle_rounded
                              : Icons.error_outline_rounded,
                          size: 16,
                          color: _testOk == true
                              ? MobileTheme.jade
                              : MobileTheme.coral,
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _testMessage!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _testOk == true
                                ? MobileTheme.jade
                                : (_testOk == false
                                    ? MobileTheme.coral
                                    : MobileTheme.accent),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _testConnection,
                      icon: const Icon(Icons.network_check_rounded, size: 17),
                      label: Text(_testing ? '测试中…' : '测试连接'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MobileTheme.accent,
                        side: BorderSide(color: MobileTheme.accentBorder),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        '保存节点',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BackupImportSheet extends StatefulWidget {
  const _BackupImportSheet({
    required this.nodes,
    required this.onExported,
    required this.onImported,
  });

  final List<NodeConfig> nodes;
  final ValueChanged<String> onExported;
  final Future<void> Function(
    List<NodeConfig> merged,
    int added,
    int updated,
  ) onImported;

  @override
  State<_BackupImportSheet> createState() => _BackupImportSheetState();
}

class _BackupImportSheetState extends State<_BackupImportSheet> {
  final TextEditingController _importCtrl = TextEditingController();
  bool _includePasswords = false;
  String? _inlineError;

  @override
  void dispose() {
    _importCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 20 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: MobileTheme.textMuted.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '节点配置备份与导入',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: MobileTheme.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '换手机或重装时，可通过剪贴板 JSON 一键迁移节点列表。',
              style: TextStyle(
                fontSize: 12.5,
                color: MobileTheme.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: MobileTheme.bgCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: MobileTheme.border.withValues(alpha: 0.75),
                  width: 0.8,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '导出当前 ${widget.nodes.length} 个节点',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _includePasswords
                                  ? '⚠️ 导出内容包含明文密码，请勿发到公开群聊'
                                  : '默认不含中继密码，导入后补填密码即可',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _includePasswords
                                    ? MobileTheme.coral
                                    : MobileTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _includePasswords,
                        activeColor: Colors.white,
                        activeTrackColor: MobileTheme.amber,
                        onChanged: (v) =>
                            setState(() => _includePasswords = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: widget.nodes.isEmpty
                        ? null
                        : () async {
                            final jsonStr = NodeConfig.exportBackupJson(
                              widget.nodes,
                              includePasswords: _includePasswords,
                            );
                            await Clipboard.setData(
                              ClipboardData(text: jsonStr),
                            );
                            if (!context.mounted) return;
                            Navigator.of(context).pop();
                            widget.onExported(
                              _includePasswords
                                  ? '已复制 ${widget.nodes.length} 个节点配置（含密码）'
                                  : '已复制 ${widget.nodes.length} 个节点配置（已隐藏密码）',
                            );
                          },
                    icon: const Icon(Icons.copy_all_rounded, size: 17),
                    label: const Text('复制配置 JSON 到剪贴板'),
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: MobileTheme.bgCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: MobileTheme.border.withValues(alpha: 0.75),
                  width: 0.8,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '导入节点配置',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final data = await Clipboard.getData('text/plain');
                          final txt = data?.text?.trim() ?? '';
                          if (!mounted) return;
                          if (txt.isEmpty) {
                            setState(() => _inlineError = '剪贴板里没有文本内容');
                            return;
                          }
                          _importCtrl.text = txt;
                          setState(() => _inlineError = null);
                        },
                        icon: const Icon(
                          Icons.content_paste_rounded,
                          size: 15,
                        ),
                        label: const Text(
                          '粘贴剪贴板',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                  TextField(
                    controller: _importCtrl,
                    minLines: 3,
                    maxLines: 5,
                    style: TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                      color: MobileTheme.text,
                    ),
                    decoration: InputDecoration(
                      hintText: '在此粘贴导出的 JSON 备份内容…',
                      hintStyle: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.textMuted,
                      ),
                      filled: true,
                      fillColor: MobileTheme.bgSubtle,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (_) {
                      if (_inlineError != null) {
                        setState(() => _inlineError = null);
                      }
                    },
                  ),
                  if (_inlineError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _inlineError!,
                      style: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.coral,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final parsed =
                            NodeConfig.parseBackupJson(_importCtrl.text);
                        final res = NodeConfig.mergeImportedNodes(
                          widget.nodes,
                          parsed,
                        );
                        await widget.onImported(
                          res.merged,
                          res.added,
                          res.updated,
                        );
                        if (context.mounted) Navigator.of(context).pop();
                      } on FormatException catch (e) {
                        if (mounted) setState(() => _inlineError = e.message);
                      } catch (e) {
                        if (mounted) setState(() => _inlineError = '导入失败：$e');
                      }
                    },
                    icon: const Icon(
                      Icons.download_done_rounded,
                      size: 17,
                    ),
                    label: const Text('识别并合并导入'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: MobileTheme.accent,
                      side: BorderSide(color: MobileTheme.accentBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
