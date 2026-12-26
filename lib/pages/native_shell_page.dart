import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/cookie_parser.dart';
import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/notification_service.dart';
import '../core/ota_update_service.dart';
import '../core/pet_reminder_scheduler.dart';
import '../core/pet_sprite_cache.dart';
import '../core/relay_auth_service.dart';
import '../core/sse_client.dart';
import '../core/swarm_api_client.dart';
import '../models/node_config.dart';
import '../models/pet_models.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';
import '../widgets/floating_spirit_pet.dart';
import '../widgets/mobile_bottom_dock.dart';
import '../widgets/ota_update_sheet.dart';
import 'a2a_inbox_page.dart';
import 'assistant_tab.dart';
import 'more_tab.dart';
import 'pet_weather_sheet.dart';
import 'plugin_manager_page.dart';
import 'radar_tab.dart';
import 'session_detail_page.dart';
import 'style_mirror_page.dart';
import 'usage_receipt_sheet.dart';
import 'workbench_tab.dart';
import 'workbench_webview_page.dart';

/// 1:1 复刻 `MobileApp.jsx` 的原生主壳（5 栏底部 Dock：会话 / 提示板 / 新建 / 助理 / 设置）。
class NativeShellPage extends StatefulWidget {
  const NativeShellPage({
    super.key,
    required this.node,
    required this.authService,
    required this.storage,
    this.initialCookies = const <ParsedCookie>[],
    this.initialWorkId,
  });

  final NodeConfig node;
  final RelayAuthService authService;
  final NodeStorage storage;
  final List<ParsedCookie> initialCookies;
  final String? initialWorkId;

  @override
  State<NativeShellPage> createState() => _NativeShellPageState();
}

class _NativeShellPageState extends State<NativeShellPage>
    with WidgetsBindingObserver {
  late final SwarmApiClient _api;
  late final SwarmSseClient _sse;
  late final PetSpriteCache _petSpriteCache;
  late final PetReminderScheduler _petScheduler;
  StreamSubscription<DashboardSnapshot>? _snapSub;
  StreamSubscription<SseConnectionState>? _stateSub;
  StreamSubscription<String>? _notifTapSub;

  int _tabIndex = 0; // 0 = 会话, 1 = 提示板, 2 = 助理, 3 = 设置
  final ScrollController _workbenchScrollCtrl = ScrollController();
  DashboardSnapshot? _snapshot;
  SseConnectionState _sseState = SseConnectionState.connecting;
  BrandInfo _brand = const BrandInfo();
  UsageOverview? _usage;
  RadarOverview? _radar;
  Map<String, SessionPrediction> _predictions =
      const <String, SessionPrediction>{};
  StyleMirrorState? _styleMirror;
  bool _loadingUsage = false;
  int _a2aUnreadCount = 0;
  bool _bgNotificationsEnabled = true;

  // 手机端本地插件功能开关
  MobilePluginPrefs _pluginPrefs = const MobilePluginPrefs();

  // 大肥鱼动态灵宠插件状态（节点未安装插件或关闭开关时保持静默）
  PetState? _petState;
  PetWeather? _petWeather;
  bool _petFloatingVisible = true;
  bool _petNotificationsEnabled = true;
  String? _petTransientAnim;
  String? _petBubbleText;
  Timer? _petTransientTimer;

  // OTA 更新状态
  AppVersionInfo _appVersion = OtaUpdateService.fallbackVersion;
  String _otaManifestUrl = '';
  bool _otaAutoCheck = true;
  bool _checkingOta = false;

  bool _seededInitialAlerts = false;
  final Set<String> _seenAlertIds = <String>{};
  String? _activeDetailWorkId;
  int _activeSubRoutes = 0;
  DateTime? _lastBackPressAt;
  DateTime? _lastSnapshotAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _api = SwarmApiClient(
      node: widget.node,
      authService: widget.authService,
      initialCookies: widget.initialCookies,
    );
    _sse = SwarmSseClient(api: _api);
    _petSpriteCache = PetSpriteCache(api: _api);
    _petScheduler = PetReminderScheduler(
      api: _api,
      onBubble: _showPetReaction,
    );

    _snapSub = _sse.snapshots.listen(_handleSnapshot);
    _stateSub = _sse.connectionStates.listen((st) {
      if (!mounted) return;
      setState(() => _sseState = st);
    });
    _notifTapSub = NotificationService.tappedWorkIds.listen(_openSessionById);

    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _petTransientTimer?.cancel();
    _workbenchScrollCtrl.dispose();
    _petScheduler.dispose();
    _petSpriteCache.dispose();
    _snapSub?.cancel();
    _stateSub?.cancel();
    _notifTapSub?.cancel();
    _sse.dispose();
    _api.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 切到后台时若原生后台保活监听已开启，暂停前台 Dart SSE，避免双长连接耗电
      if (_bgNotificationsEnabled) {
        _sse.pause();
      }
      return;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      _sse.resume();
      final stale = _lastSnapshotAt == null ||
          DateTime.now().difference(_lastSnapshotAt!) >
              const Duration(seconds: 15);
      if (stale) {
        _api.resetConnections();
        _sse.reconnectNow();
        _refreshSnapshot();
        _loadBrand();
        _loadA2AUnread();
        if (_pluginPrefs.petEnabled) _loadPet();
      }
    }
  }

  Future<T?> _pushSubRoute<T>(Route<T> route) async {
    if (mounted) setState(() => _activeSubRoutes++);
    try {
      return await Navigator.of(context).push<T>(route);
    } finally {
      if (mounted) {
        setState(() {
          _activeSubRoutes = _activeSubRoutes > 0 ? _activeSubRoutes - 1 : 0;
        });
      }
    }
  }

  Future<void> _bootstrap() async {
    // 1. 一次并发读取全部本地偏好（替代原来 8 次串行 await）
    final localPrefs = await Future.wait<dynamic>([
      widget.storage.getBackgroundNotificationsEnabled(),
      widget.storage.getOtaManifestUrl(),
      widget.storage.getOtaAutoCheck(),
      OtaUpdateService.getAppVersion(),
      widget.storage.getCachedBrand(widget.node.id),
      widget.storage.getPetFloatingVisible(),
      widget.storage.getPetNotificationsEnabled(),
      widget.storage.getMobilePluginPrefs(),
    ]);

    final bgEnabled = localPrefs[0] as bool;
    final otaUrl = localPrefs[1] as String;
    final otaAuto = localPrefs[2] as bool;
    final appVer = localPrefs[3] as AppVersionInfo;
    final cachedBrand = localPrefs[4] as BrandInfo?;
    final petVisible = localPrefs[5] as bool;
    final petNotify = localPrefs[6] as bool;
    final pluginPrefs = localPrefs[7] as MobilePluginPrefs;

    if (mounted) {
      setState(() {
        _bgNotificationsEnabled = bgEnabled;
        _otaManifestUrl = otaUrl;
        _otaAutoCheck = otaAuto;
        _appVersion = appVer;
        _petFloatingVisible = petVisible;
        _petNotificationsEnabled = petNotify;
        _pluginPrefs = pluginPrefs;
        if (cachedBrand != null) {
          _brand = cachedBrand;
        }
      });
    }
    _petScheduler.update(notificationsEnabled: petNotify);

    // 2. 首屏优先：立即启动 SSE 实时流并拉取首屏会话快照与品牌，不被慢接口（天气/用量/镜像）阻塞
    _sse.start();
    unawaited(_syncBackgroundNotificationMonitor(bgEnabled));
    await Future.wait<void>([
      _refreshSnapshot(),
      _loadBrand(retryOnceOnNull: true),
    ]);

    // 3. 处理通知栏冷启动直达会话
    final pendingWorkId = widget.initialWorkId ??
        await NotificationService.consumePendingNotificationWorkId();
    if (pendingWorkId != null && pendingWorkId.isNotEmpty && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSessionById(pendingWorkId);
      });
    }

    // 4. 非首屏数据后台静默并行拉取（不卡首屏渲染）
    unawaited(_loadUsage(forceRefresh: false));
    unawaited(_loadA2AUnread());
    unawaited(_loadRadar());
    if (pluginPrefs.styleMirrorEnabled) {
      unawaited(_loadPredictions());
      unawaited(_loadStyleMirror());
    }
    if (pluginPrefs.petEnabled) {
      unawaited(_loadPet());
    }

    // 5. 静默检查自有服务器 OTA 更新，同时清理残留旧版本缓存包
    unawaited(OtaUpdateService.cleanupCachedApks());
    if (otaUrl.isNotEmpty && otaAuto) {
      unawaited(_checkOtaUpdate(silent: true));
    }
  }

  Future<void> _loadBrand({bool retryOnceOnNull = false}) async {
    var brand = await _api.fetchBrand();
    if (brand == null && retryOnceOnNull && mounted) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      brand = await _api.fetchBrand();
    }
    if (brand != null) {
      await widget.storage.saveCachedBrand(widget.node.id, brand);
      if (mounted) setState(() => _brand = brand!);
    }
  }

  Future<void> _loadRadar() async {
    try {
      final r = await _api.fetchRadar();
      if (mounted) setState(() => _radar = r);
    } catch (_) {}
  }

  Future<void> _loadPredictions() async {
    final p = await _api.fetchPredictions();
    if (mounted) setState(() => _predictions = p);
  }

  Future<void> _loadStyleMirror() async {
    try {
      final sm = await _api.fetchStyleMirror();
      if (mounted) setState(() => _styleMirror = sm);
    } catch (_) {}
  }

  Future<void> _loadPet() async {
    if (!_pluginPrefs.petEnabled) return;
    final st = await _api.fetchPetState();
    if (!mounted) return;
    if (st == null) {
      _petScheduler.stop();
      _petSpriteCache.clearMemory();
      if (_petState != null) {
        setState(() {
          _petState = null;
          _petWeather = null;
        });
      }
      return;
    }
    final firstLoad = _petState == null;
    setState(() => _petState = st);
    _petScheduler.update(state: st);
    if (firstLoad) {
      _petScheduler.start();
      unawaited(_petSpriteCache.prewarmEssentials());
    }
    if (st.config.weatherEnabled) {
      final wx = await _api.fetchPetWeather();
      if (mounted && wx != null) {
        setState(() => _petWeather = wx);
        _petScheduler.update(weather: wx);
      }
    }
  }

  Future<void> _applyPluginPrefs(MobilePluginPrefs next) async {
    final prev = _pluginPrefs;
    await widget.storage.saveMobilePluginPrefs(next);
    if (!mounted) return;
    setState(() => _pluginPrefs = next);

    if (prev.petEnabled != next.petEnabled) {
      if (!next.petEnabled) {
        _petScheduler.stop();
        _petSpriteCache.clearMemory();
        setState(() {
          _petTransientAnim = null;
          _petBubbleText = null;
        });
      } else {
        unawaited(_loadPet());
      }
    }
    if (prev.styleMirrorEnabled != next.styleMirrorEnabled) {
      if (next.styleMirrorEnabled) {
        unawaited(_loadStyleMirror());
        unawaited(_loadPredictions());
      }
    }
    if (prev.tokenReceiptEnabled != next.tokenReceiptEnabled) {
      unawaited(_loadUsage(forceRefresh: false));
    }
  }

  Future<void> _openPluginManager() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => PluginManagerPage(
          api: _api,
          initialPrefs: _pluginPrefs,
          onUpdatePrefs: _applyPluginPrefs,
          onNodePluginsChanged: () {
            if (_pluginPrefs.petEnabled) unawaited(_loadPet());
            unawaited(_loadUsage(forceRefresh: false));
          },
        ),
      ),
    );
  }

  void _showPetReaction(String animState, String bubbleText) {
    if (!mounted) return;
    _petTransientTimer?.cancel();
    setState(() {
      _petTransientAnim = animState;
      _petBubbleText = bubbleText;
    });
    _petTransientTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() {
        _petTransientAnim = null;
        _petBubbleText = null;
      });
    });
  }

  Future<void> _patPetQuick() async {
    _showPetReaction('joy', '嘿嘿～摸头好舒服，鲸鱼耳都要抖起来啦 ✨');
    try {
      final next = await _api.performPetAction('pat');
      if (mounted && next != null) {
        setState(() => _petState = next);
        _petScheduler.update(state: next);
      }
    } catch (_) {}
  }

  String _computePetBaseAnim() {
    final pet = _petState;
    if (pet != null && pet.vitals.sleeping) return 'sleep';
    final items = _snapshot?.items ?? const <ManagedWorkItem>[];
    if (items.any((i) => i.isError)) return 'error';
    if (items.any((i) => i.isWaitingApproval)) return 'wait';
    if (items.any((i) => i.isRunning)) return 'working';
    return 'idle';
  }

  Future<void> _openPetSheet() async {
    final st = _petState ?? await _api.fetchPetState();
    if (!mounted) return;
    if (st == null) {
      _showSnack('暂未连上灵宠插件，请检查节点连接或确认插件已启用', isError: true);
      return;
    }
    if (_petState == null) {
      setState(() => _petState = st);
    }
    await showPetWeatherSheet(
      context: context,
      api: _api,
      spriteCache: _petSpriteCache,
      initialState: st,
      initialWeather: _petWeather,
      floatingVisible: _petFloatingVisible,
      notificationsEnabled: _petNotificationsEnabled,
      onStateUpdated: (next) {
        if (!mounted) return;
        setState(() => _petState = next);
        _petScheduler.update(state: next);
      },
      onWeatherUpdated: (wx) {
        if (!mounted) return;
        setState(() => _petWeather = wx);
        _petScheduler.update(weather: wx);
      },
      onToggleFloatingVisible: (v) async {
        await widget.storage.setPetFloatingVisible(v);
        if (mounted) setState(() => _petFloatingVisible = v);
      },
      onToggleNotificationsEnabled: (v) async {
        await widget.storage.setPetNotificationsEnabled(v);
        if (mounted) setState(() => _petNotificationsEnabled = v);
        _petScheduler.update(notificationsEnabled: v);
      },
      onActionFeedback: (anim, bubble) {
        if (anim == 'play') _petScheduler.resetWaterTimer();
        if (anim == 'welcome') _petScheduler.resetSedentaryTimer();
        _showPetReaction(anim, bubble);
      },
    );
  }

  Future<void> _openStyleMirror() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => StyleMirrorPage(
          api: _api,
          availableModels: _snapshot?.availableModels ?? const <CatalogOption>[],
        ),
      ),
    );
    _loadStyleMirror();
    _loadPredictions();
  }

  Future<void> _loadUsage({required bool forceRefresh}) async {
    if (_loadingUsage) return;
    if (mounted) setState(() => _loadingUsage = true);
    try {
      final detailed = await _api.fetchDetailedQuota(
        forceRefresh: forceRefresh,
        usePlugin: _pluginPrefs.tokenReceiptEnabled,
      );
      if (mounted) {
        setState(() {
          _usage = detailed.summary;
          _loadingUsage = false;
        });
      }
    } catch (_) {
      try {
        final usage = await _api.fetchUsage(forceRefresh: forceRefresh);
        if (mounted) {
          setState(() {
            _usage = usage;
            _loadingUsage = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _loadingUsage = false);
      }
    }
  }

  Future<void> _loadA2AUnread() async {
    try {
      final st = await _api.fetchA2AState();
      if (mounted) setState(() => _a2aUnreadCount = st.unreadCount);
    } catch (_) {}
  }

  Future<void> _openA2AInbox() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => A2AInboxPage(api: _api),
      ),
    );
    _loadA2AUnread();
  }

  void _openUsageOrReceiptModal({int initialTab = 0}) {
    showUsageReceiptSheet(
      context,
      api: _api,
      storage: widget.storage,
      snapshot: _snapshot,
      initialTab: initialTab,
      onQuotaRefreshed: () => _loadUsage(forceRefresh: false),
      onOpenWorkId: _openSessionById,
    );
  }

  Future<void> _configureOtaUrl() async {
    final saved = await showOtaConfigDialog(
      context,
      storage: widget.storage,
      currentUrl: _otaManifestUrl,
    );
    if (saved == null || !mounted) return;
    setState(() => _otaManifestUrl = saved);
    if (saved.isNotEmpty) {
      _showSnack('已保存自有服务器 OTA 更新地址');
    } else {
      _showSnack('已清空 OTA 更新地址');
    }
  }

  Future<void> _toggleOtaAutoCheck(bool enabled) async {
    await widget.storage.setOtaAutoCheck(enabled);
    if (mounted) setState(() => _otaAutoCheck = enabled);
  }

  Future<void> _checkOtaUpdate({required bool silent}) async {
    if (_checkingOta) return;
    if (_otaManifestUrl.trim().isEmpty) {
      if (!silent) {
        await _configureOtaUrl();
        if (_otaManifestUrl.trim().isEmpty) return;
      } else {
        return;
      }
    }

    if (mounted) setState(() => _checkingOta = true);
    try {
      final result = await OtaUpdateService.checkForUpdate(_otaManifestUrl);
      if (!mounted) return;
      setState(() => _checkingOta = false);
      if (result.hasUpdate) {
        await showOtaUpdateSheet(context, checkResult: result);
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

  Future<void> _openNewOrAdoptModal() async {
    final createdWorkId = await showNewOrAdoptSessionSheet(
      context: context,
      api: _api,
      snapshot: _snapshot,
    );
    if (createdWorkId != null && createdWorkId.isNotEmpty) {
      await _refreshSnapshot();
      final item = _snapshot?.findItem(createdWorkId);
      if (item != null && mounted) {
        _openSession(item);
      }
    }
  }

  Future<void> _refreshSnapshot() async {
    try {
      final snap = await _api.fetchSnapshot();
      _handleSnapshot(snap);
    } catch (e) {
      if (!mounted) return;
      _showSnack('刷新失败：$e', isError: true);
    }
  }

  void _handleSnapshot(DashboardSnapshot snap) {
    if (!mounted) return;
    _lastSnapshotAt = DateTime.now();
    final prevRunningIds = (_snapshot?.items ?? const <ManagedWorkItem>[])
        .where((i) => i.isRunning)
        .map((i) => i.workId)
        .toSet();
    final newlyFinished = snap.items.any(
      (i) => prevRunningIds.contains(i.workId) && !i.isRunning,
    );
    setState(() => _snapshot = snap);
    if (newlyFinished) {
      if (_pluginPrefs.petEnabled && _petState != null) {
        _showPetReaction('celebrate', '耶！有后台任务刚跑完啦，快去验收战果吧 🎉');
      }
      if (_pluginPrefs.styleMirrorEnabled) {
        Future<void>.delayed(const Duration(milliseconds: 1200), () {
          if (mounted) _loadPredictions();
        });
      }
    }

    if (!_seededInitialAlerts) {
      for (final al in snap.recentAlerts) {
        if (al.id.isNotEmpty) _seenAlertIds.add(al.id);
      }
      _seededInitialAlerts = true;
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final al in snap.recentAlerts) {
      if (al.id.isEmpty || _seenAlertIds.contains(al.id)) continue;
      _seenAlertIds.add(al.id);
      if (_seenAlertIds.length > 300) {
        final removeCount = _seenAlertIds.length - 200;
        final toDrop = _seenAlertIds.take(removeCount).toList();
        _seenAlertIds.removeAll(toDrop);
      }

      final parsedAt = DateTime.tryParse(al.at);
      if (parsedAt != null &&
          nowMs - parsedAt.millisecondsSinceEpoch > 45000) {
        continue;
      }

      NotificationService.showSystemNotification(
        title:
            '${_brand.name}提醒：${al.title.isNotEmpty ? al.title : widget.node.name}',
        body: al.reason.isNotEmpty ? al.reason : '收到一条新的节点状态提醒',
        dedupKey: al.id,
        workId: al.workId.isNotEmpty ? al.workId : null,
      );
    }
  }

  Future<void> _syncBackgroundNotificationMonitor(bool enabled) async {
    final granted = await NotificationService.ensurePermission();
    if (!mounted) return;
    if (enabled && granted) {
      await NotificationService.startBackgroundMonitor(
        node: widget.node,
        cookieHeader: _api.cookieHeader,
      );
    } else if (!enabled) {
      await NotificationService.stopBackgroundMonitor();
    }
  }

  Future<void> _toggleBgNotifications(bool enabled) async {
    if (enabled) {
      final granted = await NotificationService.ensurePermission();
      if (!granted) {
        _showSnack('未获得通知权限，请在系统设置中允许通知', isError: true);
        return;
      }
    }

    await widget.storage.setBackgroundNotificationsEnabled(enabled);
    if (!mounted) return;
    setState(() => _bgNotificationsEnabled = enabled);
    await _syncBackgroundNotificationMonitor(enabled);
    _showSnack(
      enabled ? '已开启后台保活通知（锁屏也可收提醒）' : '已关闭后台保活通知（前台仍可弹系统通知）',
    );
  }

  Future<void> _sendTestNotification() async {
    final firstWorkId = _snapshot?.items.firstOrNull?.workId;
    final ok = await NotificationService.showSystemNotification(
      title: '${_brand.name} 通知测试',
      body: firstWorkId != null
          ? '节点「${widget.node.name}」系统通知正常，点这条通知可直接跳进会话。'
          : '节点「${widget.node.name}」系统级通知已正常工作。',
      dedupKey: 'test-${DateTime.now().millisecondsSinceEpoch}',
      workId: firstWorkId,
    );
    if (!ok) {
      _showSnack('未弹出系统通知，请检查手机通知权限设置', isError: true);
    }
  }

  Future<void> _openSession(ManagedWorkItem item) async {
    await _openSessionById(item.workId, initialItem: item);
  }

  Future<void> _openSessionById(
    String workId, {
    ManagedWorkItem? initialItem,
  }) async {
    if (!mounted || workId.isEmpty) return;
    if (_activeDetailWorkId == workId) return;

    _activeDetailWorkId = workId;
    final item = initialItem ?? _snapshot?.findItem(workId);
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => SessionDetailPage(
          workId: workId,
          initialItem: item,
          api: _api,
          snapshotStream: _sse.snapshots,
          getLatestSnapshot: () => _snapshot,
          initialPrediction:
              _pluginPrefs.styleMirrorEnabled ? _predictions[workId] : null,
          enablePredictions: _pluginPrefs.styleMirrorEnabled,
          onPredictionsUpdated: (map) {
            if (mounted) setState(() => _predictions = map);
          },
        ),
      ),
    );
    if (_activeDetailWorkId == workId) {
      _activeDetailWorkId = null;
    }
  }

  Future<void> _openWebFallback() async {
    if (widget.node.isRelay) {
      await _api.reloginRelay();
    }
    if (!mounted) return;
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => WorkbenchWebViewPage(
          node: widget.node,
          authService: widget.authService,
          storage: widget.storage,
        ),
      ),
    );
    final latestBg = await widget.storage.getBackgroundNotificationsEnabled();
    if (mounted) setState(() => _bgNotificationsEnabled = latestBg);
  }

  void _handleBackPressed() {
    if (_tabIndex != 0) {
      setState(() => _tabIndex = 0);
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressAt != null &&
        now.difference(_lastBackPressAt!) < const Duration(seconds: 2)) {
      Navigator.of(context).pop();
      return;
    }
    _lastBackPressAt = now;
    _showSnack('再按一次返回节点列表');
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? MobileTheme.coral : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final attentionCount = (_snapshot?.items ?? const <ManagedWorkItem>[])
        .where((i) => i.isAttentionRequired)
        .length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackPressed();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: MobileTheme.bgElev,
          statusBarIconBrightness:
              MobileTheme.isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness:
              MobileTheme.isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: MobileTheme.bgElev,
          systemNavigationBarIconBrightness:
              MobileTheme.isDark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: MobileTheme.bg,
          body: Stack(
            children: [
              IndexedStack(
                index: _tabIndex,
                children: [
                  WorkbenchTab(
                    nodeName: widget.node.name,
                    brand: _brand,
                    api: _api,
                    snapshot: _snapshot,
                    sseState: _sseState,
                    usage: _usage,
                    a2aUnreadCount: _a2aUnreadCount,
                    predictions: _pluginPrefs.styleMirrorEnabled
                        ? _predictions
                        : const <String, SessionPrediction>{},
                    onRefresh: () async {
                      await Future.wait<void>([
                        _refreshSnapshot(),
                        _loadBrand(),
                        _loadUsage(forceRefresh: false),
                        _loadA2AUnread(),
                        if (_pluginPrefs.styleMirrorEnabled) _loadPredictions(),
                        if (_pluginPrefs.styleMirrorEnabled) _loadStyleMirror(),
                        if (_pluginPrefs.petEnabled) _loadPet(),
                      ]);
                    },
                    onOpenSession: _openSession,
                    onOpenA2A: _openA2AInbox,
                    onOpenUsage: () => _openUsageOrReceiptModal(initialTab: 0),
                    onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                        ? _openStyleMirror
                        : null,
                    onOpenWebFallback: _openWebFallback,
                    onOpenNewModal: _openNewOrAdoptModal,
                    scrollController: _workbenchScrollCtrl,
                  ),
                  RadarTab(
                    api: _api,
                    brand: _brand,
                    radar: _radar,
                    onRefresh: _loadRadar,
                  ),
                  AssistantTab(
                    api: _api,
                    brand: _brand,
                    a2aUnreadCount: _a2aUnreadCount,
                    onOpenA2A: _openA2AInbox,
                    onOpenWebFallback: _openWebFallback,
                    onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                        ? _openStyleMirror
                        : null,
                    onRefreshBrand: () => _loadBrand(),
                  ),
                  MoreTab(
                    node: widget.node,
                    storage: widget.storage,
                    snapshot: _snapshot,
                    sseState: _sseState,
                    usage: _usage,
                    loadingUsage: _loadingUsage,
                    a2aUnreadCount: _a2aUnreadCount,
                    bgNotificationsEnabled: _bgNotificationsEnabled,
                    appVersion: _appVersion,
                    otaManifestUrl: _otaManifestUrl,
                    otaAutoCheck: _otaAutoCheck,
                    checkingOta: _checkingOta,
                    styleMirror:
                        _pluginPrefs.styleMirrorEnabled ? _styleMirror : null,
                    onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                        ? _openStyleMirror
                        : null,
                    petState: _pluginPrefs.petEnabled ? _petState : null,
                    petWeather: _pluginPrefs.petEnabled ? _petWeather : null,
                    onOpenPetSheet:
                        (_pluginPrefs.petEnabled && _petState != null)
                            ? _openPetSheet
                            : null,
                    pluginPrefs: _pluginPrefs,
                    onOpenPluginManager: _openPluginManager,
                    onRefreshUsage: () => _loadUsage(forceRefresh: true),
                    onOpenDetailedUsage: () =>
                        _openUsageOrReceiptModal(initialTab: 0),
                    onOpenTokenReceipt: () =>
                        _openUsageOrReceiptModal(initialTab: 1),
                    onConfigureOtaUrl: _configureOtaUrl,
                    onToggleOtaAutoCheck: _toggleOtaAutoCheck,
                    onCheckOtaUpdate: () => _checkOtaUpdate(silent: false),
                    onOpenA2AInbox: _openA2AInbox,
                    onToggleBgNotifications: _toggleBgNotifications,
                    onTestNotification: _sendTestNotification,
                    onOpenWebFallback: _openWebFallback,
                    onSwitchNode: () => Navigator.of(context).pop(),
                    onReconnect: () {
                      _api.resetConnections();
                      _sse.reconnectNow();
                      _refreshSnapshot();
                      _loadBrand();
                      _loadA2AUnread();
                      _loadRadar();
                      _loadPet();
                      _showSnack('已触发重新连接');
                    },
                  ),
                ],
              ),
              if (_pluginPrefs.petEnabled &&
                  _petState != null &&
                  _petFloatingVisible &&
                  (_tabIndex == 0 || _tabIndex == 2))
                FloatingSpiritPetOverlay(
                  spriteCache: _petSpriteCache,
                  petState: _petState!,
                  baseAnimState: _computePetBaseAnim(),
                  transientAnimState: _petTransientAnim,
                  bubbleText: _petBubbleText,
                  isVisible: _activeSubRoutes == 0,
                  onTapOpenSheet: _openPetSheet,
                  onDoubleTapPat: _patPetQuick,
                ),
            ],
          ),
          bottomNavigationBar: MobileBottomDock(
            activeTab: _tabIndex,
            attentionCount: attentionCount,
            radarCount: _radar?.pendingCount ?? 0,
            radarScanning: _radar?.scanning ?? false,
            a2aUnreadCount: _a2aUnreadCount,
            assistantLabel: _brand.shortTab,
            onSelectTab: (idx) {
              if (idx == _tabIndex && idx == 0 && _workbenchScrollCtrl.hasClients) {
                _workbenchScrollCtrl.animateTo(
                  0,
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                );
                return;
              }
              setState(() => _tabIndex = idx);
              if (idx == 1) _loadRadar();
              if (idx == 2) _loadBrand();
            },
            onTapNew: _openNewOrAdoptModal,
          ),
        ),
      ),
    );
  }
}
