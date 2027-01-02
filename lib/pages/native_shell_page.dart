import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/cache_manager_service.dart';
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
import '../core/system_bridge_service.dart';
import '../models/collab_models.dart';
import '../models/node_config.dart';
import '../models/pet_models.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/floating_spirit_pet.dart';
import '../widgets/mobile_bottom_dock.dart';
import '../widgets/ota_update_sheet.dart';
import '../widgets/top_toast.dart';
import 'a2a_inbox_page.dart';
import 'assistant_tab.dart';
import 'collab_room_page.dart';
import 'engine_settings_page.dart';
import 'knowledge_memory_page.dart';
import 'more_tab.dart';
import 'persona_brand_page.dart';
import 'pet_weather_sheet.dart';
import 'plugin_manager_page.dart';
import 'plugin_standalone_page.dart';
import 'radar_tab.dart';
import 'routines_page.dart';
import 'server_ops_page.dart';
import 'session_detail_page.dart';
import 'style_mirror_page.dart';
import 'usage_receipt_sheet.dart';
import 'voice_call_page.dart';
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
    this.initialSharedPayload,
  });

  final NodeConfig node;
  final RelayAuthService authService;
  final NodeStorage storage;
  final List<ParsedCookie> initialCookies;
  final String? initialWorkId;
  final SharedPayload? initialSharedPayload;

  @override
  State<NativeShellPage> createState() => _NativeShellPageState();
}

class _NativeShellPageState extends State<NativeShellPage>
    with WidgetsBindingObserver {
  late NodeConfig _activeNode;
  late final SwarmApiClient _api;
  late final SwarmSseClient _sse;
  late final PetSpriteCache _petSpriteCache;
  late final PetReminderScheduler _petScheduler;
  StreamSubscription<DashboardSnapshot>? _snapSub;
  StreamSubscription<SseConnectionState>? _stateSub;
  StreamSubscription<String>? _notifTapSub;
  StreamSubscription<SharedPayload>? _shareSub;
  final ValueNotifier<SharedPayload?> _assistantShareNotifier =
      ValueNotifier<SharedPayload?>(null);
  Map<String, String> _localDrafts = <String, String>{};
  bool? _batteryExempt;
  CacheStats? _cacheStats;

  int _tabIndex = 0; // 0 = 会话, 1 = 提示板, 2 = 助理, 3 = 设置
  final Set<int> _mountedTabs = <int>{0};
  final ScrollController _workbenchScrollCtrl = ScrollController();
  DashboardSnapshot? _snapshot;
  SseConnectionState _sseState = SseConnectionState.connecting;
  BrandInfo _brand = const BrandInfo();
  UsageOverview? _usage;
  RadarOverview? _radar;
  Map<String, SessionPrediction> _predictions =
      const <String, SessionPrediction>{};
  Map<String, CollabSessionInfo> _collabMap =
      const <String, CollabSessionInfo>{};
  List<JoinedCollabRoom> _joinedCollabRooms = const <JoinedCollabRoom>[];
  List<ChatgroupRoom> _chatgroupRooms = const <ChatgroupRoom>[];
  StyleMirrorState? _styleMirror;
  bool _loadingUsage = false;
  int _a2aUnreadCount = 0;
  Timer? _a2aPollTimer;
  bool _a2aFetching = false;
  bool _a2aInboxOpen = false;
  bool _seededA2AInbound = false;
  final Set<String> _seenA2AInboundIds = <String>{};
  bool _bgNotificationsEnabled = true;

  // 手机端本地插件功能开关
  MobilePluginPrefs _pluginPrefs = const MobilePluginPrefs();
  List<PluginRecord> _nodePlugins = const <PluginRecord>[];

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

  // v1.17.0：预约排空重启（3722）与定时提醒轻量摘要
  DaemonDrainState? _daemonDrain;
  Timer? _drainPollTimer;
  int? _activeRoutinesCount;
  bool _routinesPausedAll = false;

  bool _seededInitialAlerts = false;
  final Set<String> _seenAlertIds = <String>{};
  String? _activeDetailWorkId;
  int _activeSubRoutes = 0;
  bool _dirtySnapshotWhileCovered = false;
  Timer? _bgHandoffTimer;
  DateTime? _lastBackPressAt;
  DateTime? _lastSnapshotAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeNode = widget.node;
    _api = SwarmApiClient(
      node: widget.node,
      authService: widget.authService,
      initialCookies: widget.initialCookies,
      onResolvedUrlUpdated: _persistResolvedWorkbenchUrl,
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
    _shareSub = SystemBridgeService.sharedPayloads.listen(_handleIncomingShare);

    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _petTransientTimer?.cancel();
    _bgHandoffTimer?.cancel();
    _a2aPollTimer?.cancel();
    _drainPollTimer?.cancel();
    _workbenchScrollCtrl.dispose();
    _assistantShareNotifier.dispose();
    _petScheduler.dispose();
    _petSpriteCache.dispose();
    _snapSub?.cancel();
    _stateSub?.cancel();
    _notifTapSub?.cancel();
    _shareSub?.cancel();
    _sse.dispose();
    _api.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 前后台单连接无缝接力：切到后台时立即暂停前台 Dart SSE 并交由原生保活服务接管，
      // 彻底消除前后台同时拉取双份 SSE 流量与双倍耗电。
      _bgHandoffTimer?.cancel();
      _bgHandoffTimer = null;
      _a2aPollTimer?.cancel();
      _a2aPollTimer = null;
      _sse.pause();
      if (_bgNotificationsEnabled) {
        unawaited(_syncBackgroundNotificationMonitor(true));
      }
      return;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      _sse.resume();
      _startA2APolling();
      unawaited(_loadA2AUnread());
      // 回到前台延迟 1.5 秒等前台 SSE 稳连后再停掉原生后台连接，做到零通知空窗
      _bgHandoffTimer?.cancel();
      _bgHandoffTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) {
          unawaited(NotificationService.stopBackgroundMonitor());
        }
      });
      unawaited(_refreshBatteryStatus());
      final stale = _lastSnapshotAt == null ||
          DateTime.now().difference(_lastSnapshotAt!) >
              const Duration(seconds: 15);
      if (stale) {
        _api.resetConnections();
        _sse.reconnectNow();
        _refreshSnapshot();
        _loadBrand();
        _loadCollab();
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
        final nextDepth = _activeSubRoutes > 0 ? _activeSubRoutes - 1 : 0;
        final needsFlush = _dirtySnapshotWhileCovered && nextDepth == 0;
        setState(() {
          _activeSubRoutes = nextDepth;
          if (needsFlush) _dirtySnapshotWhileCovered = false;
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
      widget.storage.loadDrafts(widget.node.id),
    ]);

    final bgEnabled = localPrefs[0] as bool;
    final otaUrl = localPrefs[1] as String;
    final otaAuto = localPrefs[2] as bool;
    final appVer = localPrefs[3] as AppVersionInfo;
    final cachedBrand = localPrefs[4] as BrandInfo?;
    final petVisible = localPrefs[5] as bool;
    final petNotify = localPrefs[6] as bool;
    final pluginPrefs = localPrefs[7] as MobilePluginPrefs;
    final rawDrafts = localPrefs[8] as Map<String, String>;
    final workDrafts = <String, String>{};
    rawDrafts.forEach((k, v) {
      if (k.startsWith('work_') && v.trim().isNotEmpty) {
        workDrafts[k.substring(5)] = v;
      }
    });

    if (mounted) {
      setState(() {
        _bgNotificationsEnabled = bgEnabled;
        _otaManifestUrl = otaUrl;
        _otaAutoCheck = otaAuto;
        _appVersion = appVer;
        _petFloatingVisible = petVisible;
        _petNotificationsEnabled = petNotify;
        _pluginPrefs = pluginPrefs;
        _localDrafts = workDrafts;
        if (cachedBrand != null) {
          _brand = cachedBrand;
        }
      });
    }
    _petScheduler.update(notificationsEnabled: petNotify);

    // 2. 首屏优先：立即启动前台 SSE 实时流并拉取首屏会话快照与品牌；
    // 前台运行期间停用重复的原生后台保活连接（切后台时自动无缝接管），流量与耗电减半。
    _sse.start();
    if (bgEnabled) {
      unawaited(NotificationService.ensurePermission());
    }
    unawaited(NotificationService.stopBackgroundMonitor());
    await Future.wait<void>([
      _refreshSnapshot(),
      _loadBrand(retryOnceOnNull: true),
      _loadCollab(),
    ]);

    // 3. 处理系统「分享到 Swarmunity」或通知栏冷启动直达会话
    final pendingShare = widget.initialSharedPayload ??
        await SystemBridgeService.consumePendingShare();
    if (pendingShare != null && pendingShare.hasContent && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleIncomingShare(pendingShare);
      });
    } else {
      final pendingWorkId = widget.initialWorkId ??
          await NotificationService.consumePendingNotificationWorkId();
      if (pendingWorkId != null && pendingWorkId.isNotEmpty && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openSessionById(pendingWorkId);
        });
      }
    }

    // 4. 非首屏数据后台静默并行拉取（不卡首屏渲染）
    unawaited(_loadUsage(forceRefresh: false));
    unawaited(_loadA2AUnread(notifyNew: false));
    _startA2APolling();
    unawaited(_loadRadar());
    unawaited(_loadNodePlugins());
    unawaited(_loadDaemonDrain());
    unawaited(_loadRoutinesSummary());
    unawaited(_refreshBatteryStatus());
    unawaited(_refreshCacheStats());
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

  Future<void> _loadCollab() async {
    final results = await Future.wait<dynamic>([
      _api.fetchCollabOverview(),
      _api.fetchChatgroupRooms(),
    ]);
    if (!mounted) return;
    final overview = results[0] as CollabOverview;
    final groups = results[1] as List<ChatgroupRoom>;
    setState(() {
      _collabMap = overview.sessions;
      _joinedCollabRooms = overview.joined;
      _chatgroupRooms = groups;
    });
  }

  Future<void> _openJoinedCollabRoom(JoinedCollabRoom room) async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => CollabRoomPage(
          room: room,
          api: _api,
          storage: widget.storage,
          onRemoveRoom: _removeJoinedCollabRoom,
        ),
      ),
    );
    unawaited(_loadCollab());
  }

  Future<void> _removeJoinedCollabRoom(String token) async {
    try {
      await _api.removeJoinedCollabRoom(token);
      if (!mounted) return;
      setState(() {
        _joinedCollabRooms =
            _joinedCollabRooms.where((r) => r.token != token).toList();
      });
      _showSnack('已移出该协作房间卡片');
    } catch (e) {
      _showSnack('移出失败：$e', isError: true);
    }
  }

  Future<void> _openChatgroupRoom(ChatgroupRoom room) async {
    if (_activeNode.requiresAuth) {
      await _api.syncCookiesToWebView();
      if (_api.cookieHeader.isEmpty) {
        await _api.reloginRelay();
      }
    }
    if (!mounted) return;
    final url =
        '${_api.baseUrl}/?chatgroup=#room=${Uri.encodeComponent(room.token)}';
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => WorkbenchWebViewPage(
          node: _activeNode,
          authService: widget.authService,
          storage: widget.storage,
          initialUrl: url,
        ),
      ),
    );
    unawaited(_loadCollab());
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

  Future<void> _loadNodePlugins() async {
    try {
      final list = await _api.fetchPlugins();
      if (mounted) {
        setState(() => _nodePlugins = list);
      }
    } catch (_) {}
  }

  Future<bool?> _togglePinPlugin(PluginRecord plugin) async {
    final next = _pluginPrefs.togglePinned(
      plugin.id,
      maxCount: NodeStorage.maxPinnedPlugins,
    );
    if (next == null) {
      _showSnack(
        '最多置顶 ${NodeStorage.maxPinnedPlugins} 个插件到工作台，请先取消一个',
        isError: true,
      );
      return null;
    }
    await _applyPluginPrefs(next);
    final pinned = next.isPinned(plugin.id);
    _showSnack(
      pinned ? '已置顶「${plugin.name}」到工作台' : '已从工作台取消置顶「${plugin.name}」',
    );
    return pinned;
  }

  Future<void> _usePluginWithAssistant(
    PluginRecord plugin, {
    String? customPrompt,
  }) async {
    if (!mounted) return;
    setState(() {
      _mountedTabs.add(2);
      _tabIndex = 2;
    });
    final trimmed = customPrompt?.trim() ?? '';
    final hint = plugin.assistantSummary.isNotEmpty
        ? plugin.assistantSummary
        : plugin.description;
    final text = trimmed.isNotEmpty
        ? trimmed
        : '帮我使用插件「${plugin.name}」${hint.isNotEmpty ? '（$hint）' : ''}：';
    _assistantShareNotifier.value = SharedPayload(text: text);
    TopToast.show(
      context,
      '已切换到${_brand.assistantName}，可直接发指令调用「${plugin.name}」',
    );
  }

  Future<void> _openStandalonePlugin(PluginRecord plugin) async {
    if (_activeNode.requiresAuth) {
      await _api.syncCookiesToWebView();
      if (_api.cookieHeader.isEmpty) {
        await _api.reloginRelay();
      }
    }
    if (!mounted) return;
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => PluginStandalonePage(
          plugin: plugin,
          api: _api,
          assistantName: _brand.assistantName,
          isPinned: _pluginPrefs.isPinned(plugin.id),
          onTogglePin: () => _togglePinPlugin(plugin),
          onUseWithAssistant: (prompt) =>
              _usePluginWithAssistant(plugin, customPrompt: prompt),
          onOpenSessionById: (workId) => _openSessionById(workId),
          onOpenFullWeb: _openWebFallback,
        ),
      ),
    );
  }

  void _openPinnedPlugin(PluginRecord plugin) {
    if (plugin.hasFrontend) {
      unawaited(_openStandalonePlugin(plugin));
    } else {
      unawaited(_usePluginWithAssistant(plugin));
    }
  }

  Future<void> _openPluginManager() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (routeCtx) => PluginManagerPage(
          api: _api,
          initialPrefs: _pluginPrefs,
          assistantName: _brand.assistantName,
          onUpdatePrefs: _applyPluginPrefs,
          onNodePluginsChanged: () {
            unawaited(_loadNodePlugins());
            if (_pluginPrefs.petEnabled) unawaited(_loadPet());
            unawaited(_loadUsage(forceRefresh: false));
          },
          onSendInstallPromptToAssistant: (prompt, pluginName) async {
            if (Navigator.of(routeCtx).canPop()) {
              Navigator.of(routeCtx).pop();
            }
            if (!mounted) return;
            setState(() {
              _mountedTabs.add(2);
              _tabIndex = 2;
            });
            try {
              await _api.sendAssistantMessage(message: prompt);
              if (mounted) {
                TopToast.show(
                  context,
                  '已交给${_brand.assistantName}审计并安装「$pluginName」',
                );
              }
            } catch (_) {
              if (mounted) {
                _assistantShareNotifier.value = SharedPayload(text: prompt);
                TopToast.show(
                  context,
                  '已将「$pluginName」审计安装指令填入助理输入框',
                );
              }
            }
          },
          onOpenPluginInWeb: _openStandalonePlugin,
          onUsePluginWithAssistant: (plugin) async {
            if (Navigator.of(routeCtx).canPop()) {
              Navigator.of(routeCtx).pop();
            }
            await _usePluginWithAssistant(plugin);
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

  void _startA2APolling() {
    _a2aPollTimer?.cancel();
    _a2aPollTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_loadA2AUnread()),
    );
  }

  void _applyA2AUnreadCount(int count) {
    final safeCount = count < 0 ? 0 : count;
    if (safeCount == 0) {
      unawaited(NotificationService.clearNotificationsByTag('a2a_mail'));
    }
    if (mounted && _a2aUnreadCount != safeCount) {
      setState(() => _a2aUnreadCount = safeCount);
    }
  }

  Future<void> _loadA2AUnread({
    bool notifyNew = true,
    bool force = false,
  }) async {
    if (_a2aFetching || !mounted) return;
    _a2aFetching = true;
    try {
      final summary = await _api.fetchA2ASummaryConditional(force: force);
      if (!mounted || summary == null) return;

      final newlyArrived = <A2AInboundNotice>[];
      if (!_seededA2AInbound) {
        _seededA2AInbound = true;
        for (final item in summary.recentInbound) {
          _seenA2AInboundIds.add(item.id);
        }
      } else {
        for (final item in summary.recentInbound) {
          if (_seenA2AInboundIds.add(item.id)) {
            newlyArrived.add(item);
          }
        }
        if (_seenA2AInboundIds.length > 400) {
          final keep = summary.recentInbound.map((e) => e.id).toSet();
          _seenA2AInboundIds
            ..clear()
            ..addAll(keep);
        }
      }

      _applyA2AUnreadCount(summary.unreadCount);

      if (notifyNew && newlyArrived.isNotEmpty && !_a2aInboxOpen && mounted) {
        final latest = newlyArrived.last;
        final countTag = newlyArrived.length > 1
            ? '（共 ${newlyArrived.length} 封）'
            : '';
        final preview = latest.preview.isNotEmpty ? latest.preview : '收到新站内信';
        _showSnack('来自 ${latest.peerName} 的新站内信$countTag：$preview');
        unawaited(
          NotificationService.showSystemNotification(
            title: '${latest.peerName} 发来新站内信$countTag',
            body: preview,
            dedupKey: 'a2a_${latest.id}',
            tag: 'a2a_mail',
            badgeCount: summary.unreadCount,
          ),
        );
      }
    } catch (_) {
    } finally {
      _a2aFetching = false;
    }
  }

  Future<void> _openA2AInbox() async {
    _a2aInboxOpen = true;
    unawaited(NotificationService.clearNotificationsByTag('a2a_mail'));
    bool switchToAssistant = false;
    try {
      final res = await _pushSubRoute<String>(
        MaterialPageRoute<String>(
          builder: (_) => A2AInboxPage(
            api: _api,
            onUnreadCountChanged: _applyA2AUnreadCount,
            onSwitchToAssistant: () {
              switchToAssistant = true;
            },
          ),
        ),
      );
      if (res == 'assistant') {
        switchToAssistant = true;
      }
    } finally {
      _a2aInboxOpen = false;
    }
    if (switchToAssistant && mounted) {
      setState(() {
        _tabIndex = 2;
        _mountedTabs.add(2);
      });
    }
    unawaited(_loadA2AUnread(notifyNew: false, force: true));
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
    if (_activeSubRoutes > 0) {
      // 当前被会话详情/文件查看器等子页面完全覆盖，避免后台白白重绘底层 4 个标签页，返回时再一次性刷新
      _snapshot = snap;
      _dirtySnapshotWhileCovered = true;
    } else {
      setState(() => _snapshot = snap);
    }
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

  Future<void> _persistResolvedWorkbenchUrl(String resolvedUrl) async {
    if (!_activeNode.isPlus ||
        _activeNode.resolvedWorkbenchUrl == resolvedUrl) {
      return;
    }
    final nextNode = _activeNode.copyWith(resolvedWorkbenchUrl: resolvedUrl);
    if (mounted) {
      setState(() => _activeNode = nextNode);
    } else {
      _activeNode = nextNode;
    }
    try {
      final all = await widget.storage.loadNodes();
      final updated = all
          .map(
            (n) => n.id == nextNode.id
                ? n.copyWith(resolvedWorkbenchUrl: resolvedUrl)
                : n,
          )
          .toList();
      await widget.storage.saveNodes(updated);
    } catch (_) {}
  }

  Future<void> _syncBackgroundNotificationMonitor(bool enabled) async {
    final granted = await NotificationService.ensurePermission();
    if (!mounted) return;
    if (enabled && granted) {
      await NotificationService.startBackgroundMonitor(
        node: _activeNode,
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
    // 前台由当前单条 SSE 实时推送提醒，切到后台/锁屏时自动启动原生保活服务接管
    if (!enabled) {
      await NotificationService.stopBackgroundMonitor();
    }
    _showSnack(
      enabled
          ? '已开启后台保活通知（切后台或锁屏自动接管，前台单连接更省电）'
          : '已关闭后台保活通知（前台仍可弹系统通知）',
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

  Future<void> _refreshBatteryStatus() async {
    final exempt = await SystemBridgeService.isIgnoringBatteryOptimizations();
    if (mounted && exempt != null) {
      setState(() => _batteryExempt = exempt);
    }
  }

  Future<void> _refreshCacheStats() async {
    final stats = await CacheManagerService.measure();
    if (mounted) {
      setState(() => _cacheStats = stats);
    }
  }

  void _onSessionDraftChanged(String workId, String text) {
    final trimmed = text.trim();
    final existing = _localDrafts[workId];
    if (trimmed.isEmpty) {
      if (existing == null) return;
      if (mounted) {
        setState(() {
          _localDrafts = Map<String, String>.from(_localDrafts)..remove(workId);
        });
      }
      return;
    }
    if (existing == text) return;
    if (mounted) {
      setState(() {
        _localDrafts = Map<String, String>.from(_localDrafts)
          ..[workId] = text;
      });
    }
  }

  Future<void> _handleIncomingShare(SharedPayload payload) async {
    if (!mounted || !payload.hasContent) return;
    HapticFeedback.mediumImpact();
    final activeSessions = (_snapshot?.items ?? const <ManagedWorkItem>[])
        .where((i) => !i.isHibernated && !i.isManual)
        .take(6)
        .toList();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        MobileTheme.watch(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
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
                  '收到系统分享内容',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: MobileTheme.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '选择要带入的目标，内容会先填入输入框供你补充后再发送',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgCard,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: MobileTheme.border.withValues(alpha: 0.75),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      if (payload.hasImage &&
                          File(payload.imagePath).existsSync()) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(
                            File(payload.imagePath),
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          payload.hasText
                              ? payload.combinedText
                              : '图片：${payload.imageName.isNotEmpty ? payload.imageName : '已附加 1 张图片'}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: MobileTheme.textSoft,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Material(
                  color: MobileTheme.bgCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: MobileTheme.border.withValues(alpha: 0.75),
                      width: 0.8,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: MobileTheme.accentBg,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        color: MobileTheme.accent,
                        size: 19,
                      ),
                    ),
                    title: Text(
                      '发给${_brand.assistantName}（常驻助理）',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    subtitle: Text(
                      '切换到助理页并自动填入内容',
                      style: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: MobileTheme.textMuted,
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() {
                        _mountedTabs.add(2);
                        _tabIndex = 2;
                      });
                      _assistantShareNotifier.value = payload;
                    },
                  ),
                ),
                if (activeSessions.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
                    child: Text(
                      '或带入最近活跃会话',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ),
                  Material(
                    color: MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: MobileTheme.border.withValues(alpha: 0.75),
                        width: 0.8,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < activeSessions.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 0.6,
                              indent: 14,
                              color: MobileTheme.border,
                            ),
                          ListTile(
                            dense: true,
                            title: Text(
                              activeSessions[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: MobileTheme.text,
                              ),
                            ),
                            subtitle: Text(
                              '${activeSessions[i].engineLabel} · ${activeSessions[i].stateLabel}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: MobileTheme.textMuted,
                            ),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _openSessionById(
                                activeSessions[i].workId,
                                initialItem: activeSessions[i],
                                initialSharedPayload: payload,
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openBatteryKeepAliveSheet() async {
    await _refreshBatteryStatus();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        MobileTheme.watch(ctx);
        final exempt = _batteryExempt == true;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '后台防杀与电池白名单',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: MobileTheme.text,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: exempt
                            ? MobileTheme.jadeBg
                            : MobileTheme.amberBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        exempt ? '已忽略电池优化' : '未加入白名单',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: exempt
                              ? MobileTheme.jade
                              : MobileTheme.amber,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '国产安卓系统在息屏 15～30 分钟后容易休眠后台网络，按下面两步放行后，锁屏收任务完成/审批通知会稳很多：',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: MobileTheme.textSoft,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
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
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '1. 小米 / 澎湃OS：省电策略选「无限制」，并打开「自启动」\n'
                        '2. 华为 / 荣耀：应用启动管理关闭「自动管理」，勾选允许后台活动\n'
                        '3. OPPO / vivo：耗电管理开启「允许完全后台行为」与「允许自启动」',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: MobileTheme.textSoft,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    final ok = await SystemBridgeService
                        .openBatteryOptimizationSettings();
                    if (!ok && mounted) {
                      _showSnack('未能自动打开系统设置，请手动前往电池优化设置', isError: true);
                    }
                  },
                  icon: const Icon(
                    Icons.battery_charging_full_rounded,
                    size: 18,
                  ),
                  label: const Text('前往系统电池优化设置'),
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await SystemBridgeService.openAppNotificationSettings();
                  },
                  icon: const Icon(
                    Icons.notifications_outlined,
                    size: 18,
                  ),
                  label: const Text('检查系统通知与横幅权限'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: MobileTheme.text,
                    side: BorderSide(color: MobileTheme.border),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openCacheManagerSheet() async {
    await _refreshCacheStats();
    if (!mounted) return;
    var clearing = false;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          MobileTheme.watch(ctx);
          final stats = _cacheStats;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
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
                    '存储与缓存管理',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '清理缓存不会影响已保存的节点、密码或未发送的本地草稿。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: MobileTheme.border.withValues(alpha: 0.75),
                        width: 0.8,
                      ),
                    ),
                    child: Column(
                      children: [
                        _cacheBreakdownRow(
                          '大肥鱼灵宠精灵图缓存',
                          CacheStats.formatBytes(stats?.petSpritesBytes ?? 0),
                        ),
                        Divider(height: 18, color: MobileTheme.border),
                        _cacheBreakdownRow(
                          '应用临时与网页缓存',
                          CacheStats.formatBytes(stats?.nativeCacheBytes ?? 0),
                        ),
                        Divider(height: 18, color: MobileTheme.border),
                        _cacheBreakdownRow(
                          '图片内存缓存（${stats?.memoryImageCount ?? 0} 张）',
                          CacheStats.formatBytes(stats?.memoryImageBytes ?? 0),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: clearing
                        ? null
                        : () async {
                            setModalState(() => clearing = true);
                            final freed = await CacheManagerService.clearAll(
                              petSpriteCache: _petSpriteCache,
                            );
                            await _refreshCacheStats();
                            if (!ctx.mounted) return;
                            setModalState(() => clearing = false);
                            Navigator.of(ctx).pop();
                            _showSnack(
                              '已清理缓存，释放 ${CacheStats.formatBytes(freed)}',
                            );
                          },
                    icon: clearing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.delete_sweep_rounded, size: 18),
                    label: Text(
                      clearing
                          ? '正在清理…'
                          : '一键清理全部缓存（${CacheStats.formatBytes(stats?.totalBytes ?? 0)}）',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.coral,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _cacheBreakdownRow(String label, String value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: MobileTheme.text,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: MobileTheme.textSoft,
          ),
        ),
      ],
    );
  }

  Future<void> _openSessionById(
    String workId, {
    ManagedWorkItem? initialItem,
    SharedPayload? initialSharedPayload,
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
          storage: widget.storage,
          onDraftChanged: _onSessionDraftChanged,
          initialSharedPayload: initialSharedPayload,
          initialPrediction:
              _pluginPrefs.styleMirrorEnabled ? _predictions[workId] : null,
          enablePredictions: _pluginPrefs.styleMirrorEnabled,
          onPredictionsUpdated: (map) {
            if (mounted) setState(() => _predictions = map);
          },
          initialCollabInfo: _collabMap[workId],
          onOpenSessionById: (nextWorkId) {
            unawaited(
              Future<void>.delayed(
                Duration.zero,
                () => _openSessionById(nextWorkId),
              ),
            );
          },
          onCollabUpdated: (info) {
            if (!mounted) return;
            setState(() {
              final next = Map<String, CollabSessionInfo>.from(_collabMap);
              if (info != null && info.isCollab) {
                next[workId] = info;
              } else {
                next.remove(workId);
              }
              _collabMap = next;
            });
          },
        ),
      ),
    );
    if (_activeDetailWorkId == workId) {
      _activeDetailWorkId = null;
    }
  }

  Future<void> _loadDaemonDrain() async {
    try {
      final dr = await _api.fetchDaemonDrain();
      if (!mounted) return;
      _applyDaemonDrain(dr);
    } catch (_) {}
  }

  void _applyDaemonDrain(DaemonDrainState dr) {
    setState(() => _daemonDrain = dr);
    if (dr.isActive) {
      _drainPollTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
        unawaited(_loadDaemonDrain());
      });
    } else {
      _drainPollTimer?.cancel();
      _drainPollTimer = null;
    }
  }

  Future<void> _cancelDrainQuick() async {
    try {
      final next = await _api.cancelDaemonDrain();
      if (!mounted) return;
      _applyDaemonDrain(next);
      _showSnack('已取消预约重启 3722');
    } catch (e) {
      _showSnack('取消失败：$e', isError: true);
    }
  }

  Future<void> _loadRoutinesSummary() async {
    try {
      final st = await _api.fetchRoutines(includeDone: false);
      if (!mounted) return;
      setState(() {
        _activeRoutinesCount = st.activeCount;
        _routinesPausedAll = st.pausedAll;
      });
    } catch (_) {}
  }

  Future<void> _openEngineSettings() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => EngineSettingsPage(
          api: _api,
          snapshot: _snapshot,
          onJumpToAssistant: () {
            if (!mounted) return;
            setState(() {
              _mountedTabs.add(2);
              _tabIndex = 2;
            });
          },
          onEngineChanged: () => unawaited(_refreshSnapshot()),
        ),
      ),
    );
  }

  Future<void> _openServerOps() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => ServerOpsPage(
          api: _api,
          initialDrain: _daemonDrain,
          onDrainChanged: (dr) {
            if (mounted) _applyDaemonDrain(dr);
          },
          onOpenSession: (wid) {
            unawaited(
              Future<void>.delayed(
                Duration.zero,
                () => _openSessionById(wid),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openRoutines() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => RoutinesPage(
          api: _api,
          onStateChanged: (st) {
            if (!mounted) return;
            setState(() {
              _activeRoutinesCount = st.activeCount;
              _routinesPausedAll = st.pausedAll;
            });
          },
        ),
      ),
    );
  }

  Future<void> _openKnowledgeMemory() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => KnowledgeMemoryPage(api: _api),
      ),
    );
  }

  Future<void> _openPersonaBrand() async {
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => PersonaBrandPage(
          api: _api,
          initialBrand: _brand,
          onBrandChanged: (next) {
            unawaited(widget.storage.saveCachedBrand(widget.node.id, next));
            if (mounted) setState(() => _brand = next);
          },
        ),
      ),
    );
  }

  Widget _buildDrainStatusBanner(DaemonDrainState dr) {
    final text = dr.isRestarting
        ? '3722 正在自动重启，请稍候恢复连接…'
        : dr.isCountdown
            ? '全员空闲，${dr.remainingCountdownSec}s 后自动重启 3722…'
            : '已预约跑完重启 · 等 ${dr.busyCount} 个任务${dr.queuedCount > 0 ? ' + ${dr.queuedCount} 排队' : ''}';
    return Material(
      color: MobileTheme.amberBg,
      child: SafeArea(
        bottom: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: MobileTheme.amberBorder),
            ),
          ),
          child: Row(
            children: [
              Icon(
                dr.isRestarting
                    ? Icons.autorenew_rounded
                    : Icons.schedule_rounded,
                size: 15,
                color: MobileTheme.amber,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.amber,
                  ),
                ),
              ),
              if (!dr.isRestarting)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _cancelDrainQuick,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: Text(
                      '取消预约',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.coral,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<VoiceCallResult?> _openVoiceCall() {
    return _pushSubRoute<VoiceCallResult>(
      MaterialPageRoute<VoiceCallResult>(
        builder: (_) => VoiceCallPage(
          api: _api,
          brand: _brand,
          availableModels:
              _snapshot?.availableModels ?? const <CatalogOption>[],
        ),
      ),
    );
  }

  Future<void> _openWebFallback() async {
    if (_activeNode.requiresAuth) {
      await _api.syncCookiesToWebView();
      if (_api.cookieHeader.isEmpty) {
        await _api.reloginRelay();
      }
    }
    if (!mounted) return;
    await _pushSubRoute<void>(
      MaterialPageRoute<void>(
        builder: (_) => WorkbenchWebViewPage(
          node: _activeNode,
          authService: widget.authService,
          storage: widget.storage,
        ),
      ),
    );
    final latestBg = await widget.storage.getBackgroundNotificationsEnabled();
    if (mounted) setState(() => _bgNotificationsEnabled = latestBg);
  }

  void _handleBackPressed() {
    FocusManager.instance.primaryFocus?.unfocus();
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
    TopToast.show(context, msg, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final attentionCount = (_snapshot?.items ?? const <ManagedWorkItem>[])
        .where((i) => i.isAttentionRequired)
        .length;
    final enabledPluginById = <String, PluginRecord>{
      for (final p in _nodePlugins)
        if (p.enabled && !p.hasNativeMobileSupport && (p.hasFrontend || p.hasAssistant))
          p.id: p,
    };
    final pinnedPlugins = <PluginRecord>[
      for (final id in _pluginPrefs.pinnedPluginIds)
        if (enabledPluginById.containsKey(id)) enabledPluginById[id]!,
    ];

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
          body: Column(
            children: [
              if (_daemonDrain?.isActive == true)
                _buildDrainStatusBanner(_daemonDrain!),
              Expanded(
                child: Stack(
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
                    localDrafts: _localDrafts,
                    collabMap: _collabMap,
                    joinedCollabRooms: _joinedCollabRooms,
                    chatgroupRooms: _chatgroupRooms,
                    pinnedPlugins: pinnedPlugins,
                    onRefresh: () async {
                      await Future.wait<void>([
                        _refreshSnapshot(),
                        _loadBrand(),
                        _loadCollab(),
                        _loadUsage(forceRefresh: false),
                        _loadA2AUnread(),
                        if (_pluginPrefs.styleMirrorEnabled) _loadPredictions(),
                        if (_pluginPrefs.styleMirrorEnabled) _loadStyleMirror(),
                        if (_pluginPrefs.petEnabled) _loadPet(),
                      ]);
                    },
                    onOpenSession: _openSession,
                    onOpenJoinedCollab: _openJoinedCollabRoom,
                    onRemoveJoinedCollab: _removeJoinedCollabRoom,
                    onOpenChatgroupRoom: _openChatgroupRoom,
                    onOpenPinnedPlugin: _openPinnedPlugin,
                    onOpenA2A: _openA2AInbox,
                    onOpenUsage: () => _openUsageOrReceiptModal(initialTab: 0),
                    onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                        ? _openStyleMirror
                        : null,
                    onOpenWebFallback: _openWebFallback,
                    onOpenNewModal: _openNewOrAdoptModal,
                    scrollController: _workbenchScrollCtrl,
                  ),
                  _mountedTabs.contains(1)
                      ? RadarTab(
                          api: _api,
                          brand: _brand,
                          radar: _radar,
                          onRefresh: _loadRadar,
                        )
                      : const SizedBox.shrink(),
                  _mountedTabs.contains(2)
                      ? AssistantTab(
                          api: _api,
                          brand: _brand,
                          a2aUnreadCount: _a2aUnreadCount,
                          onOpenA2A: _openA2AInbox,
                          onOpenWebFallback: _openWebFallback,
                          onOpenVoiceCall: _openVoiceCall,
                          storage: widget.storage,
                          incomingShareNotifier: _assistantShareNotifier,
                          isActive: _tabIndex == 2 && _activeSubRoutes == 0,
                          snapshot: _snapshot,
                          onOpenRoutines: _openRoutines,
                          onOpenKnowledgeMemory: _openKnowledgeMemory,
                          activeRoutinesCount: _activeRoutinesCount,
                          routinesPausedAll: _routinesPausedAll,
                          onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                              ? _openStyleMirror
                              : null,
                          onRefreshBrand: () => _loadBrand(),
                        )
                      : const SizedBox.shrink(),
                  _mountedTabs.contains(3)
                      ? MoreTab(
                          node: _activeNode,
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
                          styleMirror: _pluginPrefs.styleMirrorEnabled
                              ? _styleMirror
                              : null,
                          onOpenStyleMirror: _pluginPrefs.styleMirrorEnabled
                              ? _openStyleMirror
                              : null,
                          petState: _pluginPrefs.petEnabled ? _petState : null,
                          petWeather:
                              _pluginPrefs.petEnabled ? _petWeather : null,
                          onOpenPetSheet:
                              (_pluginPrefs.petEnabled && _petState != null)
                                  ? _openPetSheet
                                  : null,
                          pluginPrefs: _pluginPrefs,
                          nodePlugins: _nodePlugins,
                          onOpenPluginManager: _openPluginManager,
                          onOpenStandalonePlugin: _openStandalonePlugin,
                          onOpenEngineSettings: _openEngineSettings,
                          onOpenKnowledgeMemory: _openKnowledgeMemory,
                          onOpenPersonaBrand: _openPersonaBrand,
                          onOpenServerOps: _openServerOps,
                          onOpenRoutines: _openRoutines,
                          daemonDrain: _daemonDrain,
                          activeRoutinesCount: _activeRoutinesCount,
                          routinesPausedAll: _routinesPausedAll,
                          batteryExempt: _batteryExempt,
                          onOpenBatteryGuide: _openBatteryKeepAliveSheet,
                          cacheSizeLabel: _cacheStats != null
                              ? CacheStats.formatBytes(_cacheStats!.totalBytes)
                              : null,
                          onOpenCacheManager: _openCacheManagerSheet,
                          onRefreshUsage: () => _loadUsage(forceRefresh: true),
                          onOpenDetailedUsage: () =>
                              _openUsageOrReceiptModal(initialTab: 0),
                          onOpenTokenReceipt: () =>
                              _openUsageOrReceiptModal(initialTab: 1),
                          onConfigureOtaUrl: _configureOtaUrl,
                          onToggleOtaAutoCheck: _toggleOtaAutoCheck,
                          onCheckOtaUpdate: () =>
                              _checkOtaUpdate(silent: false),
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
                            _loadCollab();
                            _loadA2AUnread();
                            _loadRadar();
                            _loadPet();
                            _showSnack('已触发重新连接');
                          },
                        )
                      : const SizedBox.shrink(),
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
              FocusManager.instance.primaryFocus?.unfocus();
              if (idx == _tabIndex && idx == 0 && _workbenchScrollCtrl.hasClients) {
                _workbenchScrollCtrl.animateTo(
                  0,
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                );
                return;
              }
              setState(() {
                _mountedTabs.add(idx);
                _tabIndex = idx;
              });
              if (idx == 1) _loadRadar();
              if (idx == 2) _loadBrand();
              if (idx == 3) unawaited(_refreshCacheStats());
            },
            onTapNew: _openNewOrAdoptModal,
          ),
        ),
      ),
    );
  }
}
