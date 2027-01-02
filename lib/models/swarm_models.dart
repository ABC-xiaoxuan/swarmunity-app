class CatalogOption {
  const CatalogOption({
    required this.id,
    required this.label,
    this.efforts = const <String>[],
    this.defaultEffort = '',
  });

  final String id;
  final String label;
  final List<String> efforts;
  final String defaultEffort;

  factory CatalogOption.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ??
        (json['value'] as String?)?.trim() ??
        (json['model'] as String?)?.trim() ??
        (json['name'] as String?)?.trim() ??
        '';
    final label = (json['name'] as String?)?.trim() ??
        (json['label'] as String?)?.trim() ??
        id;
    final rawEfforts = json['efforts'];
    final efforts = <String>[];
    if (rawEfforts is List) {
      for (final e in rawEfforts) {
        final s = e?.toString().trim() ?? '';
        if (s.isNotEmpty) efforts.add(s);
      }
    }
    final defEffort = (json['default_effort'] as String?)?.trim() ?? '';
    return CatalogOption(
      id: id,
      label: label.isNotEmpty ? label : id,
      efforts: efforts,
      defaultEffort: defEffort,
    );
  }
}

class IdeaItem {
  const IdeaItem({
    required this.id,
    required this.text,
    this.status = 'draft',
    this.createdAt = '',
    this.updatedAt = '',
  });

  final String id;
  final String text;
  final String status;
  final String createdAt;
  final String updatedAt;

  String get statusLabel => switch (status) {
        'ready' => '排队待发',
        'sent' => '已发出',
        'done' => '已完成',
        _ => '草稿',
      };

  factory IdeaItem.fromJson(Map<String, dynamic> json) {
    return IdeaItem(
      id: (json['id'] as String?) ?? '',
      text: (json['text'] as String?)?.trim() ?? '',
      status: (json['status'] as String?) ?? 'draft',
      createdAt: (json['created_at'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
    );
  }
}

class EngineCapabilities {
  const EngineCapabilities({
    this.supportsFork = false,
    this.supportsRollback = false,
    this.supportsSteer = false,
    this.supportsGoal = false,
    this.supportsEffort = false,
    this.supportsAutoApprove = true,
  });

  final bool supportsFork;
  final bool supportsRollback;
  final bool supportsSteer;
  final bool supportsGoal;
  final bool supportsEffort;
  final bool supportsAutoApprove;

  factory EngineCapabilities.fromJson(
    Map<String, dynamic> json, {
    String engineId = '',
  }) {
    final e = engineId.toLowerCase();
    return EngineCapabilities(
      supportsFork: json['supports_fork'] == true ||
          json['fork'] == true ||
          (json.isEmpty && (e == 'codex' || e == 'agy')),
      supportsRollback: json['supports_rollback'] == true ||
          json['rollback'] == true ||
          (json.isEmpty && (e == 'codex' || e == 'agy')),
      supportsSteer: json['supports_steer'] == true ||
          json['steer'] == true ||
          json['supports_queue_steer'] == true ||
          (json.isEmpty && e != 'manual'),
      supportsGoal: json['supports_goal'] == true ||
          json['goal'] == true ||
          (json.isEmpty && e == 'codex'),
      supportsEffort: json['supports_effort'] == true ||
          json['reasoning_effort'] == true ||
          (json.isEmpty && (e == 'codex' || e == 'agy' || e == 'claude')),
      supportsAutoApprove: json['supports_auto_approve'] != false,
    );
  }
}

class EngineRegistryEntry {
  const EngineRegistryEntry({
    required this.id,
    required this.name,
    this.protocol = 'acp',
    this.enabled = true,
    this.installed = false,
    this.available = false,
    this.alive = false,
    this.pid,
    this.error = '',
    this.defaultMode = 'auto',
    this.icon = 'plug',
    this.descZh = '',
    this.supportsWorkSession = true,
    this.supportsAssistant = false,
    this.supportsUsageMonitor = false,
    this.requiresInstalledForPicker = false,
    this.models = const <CatalogOption>[],
    this.modes = const <CatalogOption>[],
    this.efforts = const <CatalogOption>[],
    this.capabilities = const EngineCapabilities(),
    this.totalSessions = 0,
    this.activeSessions = 0,
    this.runningSessions = 0,
  });

  final String id;
  final String name;
  final String protocol;
  final bool enabled;
  final bool installed;
  final bool available;
  final bool alive;
  final int? pid;
  final String error;
  final String defaultMode;
  final String icon;
  final String descZh;
  final bool supportsWorkSession;
  final bool supportsAssistant;
  final bool supportsUsageMonitor;
  final bool requiresInstalledForPicker;
  final List<CatalogOption> models;
  final List<CatalogOption> modes;
  final List<CatalogOption> efforts;
  final EngineCapabilities capabilities;
  final int totalSessions;
  final int activeSessions;
  final int runningSessions;

  bool get visibleInWorkPicker =>
      supportsWorkSession &&
      enabled &&
      (!requiresInstalledForPicker || installed || alive || totalSessions > 0);

  static String fallbackName(String engine) => switch (engine.toLowerCase()) {
        'agy' => 'agy',
        'codex' => 'Codex',
        'opencode' => 'OpenCode',
        'kiro' => 'Kiro',
        'claude' => 'Claude Code',
        'gemini' => 'Gemini CLI',
        'qwen' => 'Qwen Code',
        'manual' => '手动卡',
        _ => engine,
      };

  static String fallbackDefaultMode(String engine) =>
      switch (engine.toLowerCase()) {
        'opencode' => 'build',
        'kiro' => 'vibe',
        'gemini' => 'default',
        'qwen' => 'default',
        _ => 'auto',
      };

  factory EngineRegistryEntry.fromJson(String key, Map<String, dynamic> json) {
    final id = ((json['id'] as String?)?.trim().isNotEmpty == true)
        ? (json['id'] as String).trim().toLowerCase()
        : key.trim().toLowerCase();
    final sessions = json['sessions'] is Map
        ? _asStringMap(json['sessions'] as Map)
        : const <String, dynamic>{};
    final capMap = json['capabilities'] is Map
        ? _asStringMap(json['capabilities'] as Map)
        : const <String, dynamic>{};
    return EngineRegistryEntry(
      id: id,
      name: ((json['name'] as String?)?.trim().isNotEmpty == true)
          ? (json['name'] as String).trim()
          : fallbackName(id),
      protocol: (json['protocol'] as String?)?.trim() ?? 'acp',
      enabled: json['enabled'] != false,
      installed: json['installed'] == true,
      available: json['available'] == true,
      alive: json['alive'] == true,
      pid: (json['pid'] as num?)?.toInt(),
      error: (json['error'] as String?)?.trim() ?? '',
      defaultMode: ((json['default_mode'] as String?)?.trim().isNotEmpty == true)
          ? (json['default_mode'] as String).trim()
          : fallbackDefaultMode(id),
      icon: (json['icon'] as String?)?.trim() ?? 'plug',
      descZh: (json['desc_zh'] as String?)?.trim() ?? '',
      supportsWorkSession: json['supports_work_session'] != false,
      supportsAssistant: json['supports_assistant'] == true,
      supportsUsageMonitor: json['supports_usage_monitor'] == true,
      requiresInstalledForPicker: json['requires_installed_for_picker'] == true,
      models: _parseCatalog(json['models']),
      modes: _parseCatalog(json['modes']),
      efforts: _parseCatalog(json['efforts']),
      capabilities: EngineCapabilities.fromJson(capMap, engineId: id),
      totalSessions: (sessions['total'] as num?)?.toInt() ?? 0,
      activeSessions: (sessions['active'] as num?)?.toInt() ?? 0,
      runningSessions: (sessions['running'] as num?)?.toInt() ?? 0,
    );
  }
}

class CodexGoalState {
  const CodexGoalState({
    required this.objective,
    this.status = 'active',
    this.tokenBudget,
    this.tokensUsed = 0,
    this.timeUsedSeconds = 0,
  });

  final String objective;
  final String status; // active | paused | completed | cancelled
  final int? tokenBudget;
  final int tokensUsed;
  final int timeUsedSeconds;

  double? get progressRatio {
    final b = tokenBudget;
    if (b == null || b <= 0) return null;
    return (tokensUsed / b).clamp(0.0, 1.0);
  }

  String get statusLabel => switch (status) {
        'active' => '进行中',
        'paused' => '已暂停',
        'completed' => '已完成',
        'cancelled' => '已取消',
        _ => status,
      };

  factory CodexGoalState.fromJson(Map<String, dynamic> json) {
    final rawBudget = json['token_budget'] ?? json['tokenBudget'];
    final parsedBudget =
        rawBudget is num && rawBudget > 0 ? rawBudget.toInt() : null;
    return CodexGoalState(
      objective: (json['objective'] as String?)?.trim() ?? '',
      status: (json['status'] as String?)?.trim().isNotEmpty == true
          ? (json['status'] as String).trim()
          : 'active',
      tokenBudget: parsedBudget,
      tokensUsed:
          ((json['tokens_used'] ?? json['tokensUsed']) as num?)?.toInt() ?? 0,
      timeUsedSeconds: ((json['time_used_seconds'] ??
                  json['timeUsedSeconds']) as num?)
              ?.toInt() ??
          0,
    );
  }
}

class DashboardSnapshot {
  const DashboardSnapshot({
    required this.generatedAt,
    required this.acpAlive,
    this.acpPid,
    this.codexAlive = false,
    this.codexPid,
    this.opencodeAlive = false,
    this.opencodePid,
    this.kiroAlive = false,
    this.kiroPid,
    this.kiroAvailable = false,
    this.availableModels = const <CatalogOption>[],
    this.availableModes = const <CatalogOption>[],
    this.availableEfforts = const <CatalogOption>[],
    this.codexModels = const <CatalogOption>[],
    this.codexModes = const <CatalogOption>[],
    this.opencodeModels = const <CatalogOption>[],
    this.opencodeModes = const <CatalogOption>[],
    this.opencodeEfforts = const <CatalogOption>[],
    this.kiroModels = const <CatalogOption>[],
    this.kiroModes = const <CatalogOption>[],
    this.kiroEfforts = const <CatalogOption>[],
    this.engines = const <String, EngineRegistryEntry>{},
    this.engineCapabilities = const <String, EngineCapabilities>{},
    this.counts = const <String, int>{},
    this.items = const <ManagedWorkItem>[],
    this.projects = const <String>[],
    this.recentAlerts = const <AlertEvent>[],
  });

  final String generatedAt;
  final bool acpAlive;
  final int? acpPid;
  final bool codexAlive;
  final int? codexPid;
  final bool opencodeAlive;
  final int? opencodePid;
  final bool kiroAlive;
  final int? kiroPid;
  final bool kiroAvailable;
  final List<CatalogOption> availableModels;
  final List<CatalogOption> availableModes;
  final List<CatalogOption> availableEfforts;
  final List<CatalogOption> codexModels;
  final List<CatalogOption> codexModes;
  final List<CatalogOption> opencodeModels;
  final List<CatalogOption> opencodeModes;
  final List<CatalogOption> opencodeEfforts;
  final List<CatalogOption> kiroModels;
  final List<CatalogOption> kiroModes;
  final List<CatalogOption> kiroEfforts;
  final Map<String, EngineRegistryEntry> engines;
  final Map<String, EngineCapabilities> engineCapabilities;
  final Map<String, int> counts;
  final List<ManagedWorkItem> items;
  final List<String> projects;
  final List<AlertEvent> recentAlerts;

  static const List<String> _preferredOrder = <String>[
    'agy',
    'codex',
    'claude',
    'opencode',
    'gemini',
    'qwen',
    'kiro',
  ];

  /// 兼容新旧服务端：优先读取 `snapshot.engines`，旧服务端回退到 4 引擎平铺字段。
  List<EngineRegistryEntry> get allEngines {
    if (engines.isNotEmpty) {
      final out = <EngineRegistryEntry>[];
      for (final id in _preferredOrder) {
        final e = engines[id];
        if (e != null) out.add(e);
      }
      final extra = engines.keys.where((k) => !_preferredOrder.contains(k)).toList()
        ..sort();
      for (final id in extra) {
        out.add(engines[id]!);
      }
      return out;
    }
    return <EngineRegistryEntry>[
      EngineRegistryEntry(
        id: 'agy',
        name: 'agy',
        enabled: true,
        installed: true,
        available: true,
        alive: acpAlive,
        pid: acpPid,
        defaultMode: 'auto',
        supportsAssistant: true,
        supportsUsageMonitor: true,
        models: availableModels,
        modes: availableModes,
        efforts: availableEfforts,
        capabilities: EngineCapabilities.fromJson(const {}, engineId: 'agy'),
      ),
      EngineRegistryEntry(
        id: 'codex',
        name: 'Codex',
        protocol: 'codex_app_server',
        enabled: true,
        installed: true,
        available: true,
        alive: codexAlive,
        pid: codexPid,
        defaultMode: 'auto',
        supportsAssistant: true,
        supportsUsageMonitor: true,
        models: codexModels,
        modes: codexModes,
        capabilities: EngineCapabilities.fromJson(const {}, engineId: 'codex'),
      ),
      EngineRegistryEntry(
        id: 'opencode',
        name: 'OpenCode',
        enabled: true,
        installed: true,
        available: true,
        alive: opencodeAlive,
        pid: opencodePid,
        defaultMode: 'build',
        supportsAssistant: true,
        models: opencodeModels,
        modes: opencodeModes,
        efforts: opencodeEfforts,
        capabilities:
            EngineCapabilities.fromJson(const {}, engineId: 'opencode'),
      ),
      EngineRegistryEntry(
        id: 'kiro',
        name: 'Kiro',
        enabled: kiroAvailable || kiroAlive,
        installed: kiroAvailable || kiroAlive,
        available: kiroAvailable || kiroAlive,
        alive: kiroAlive,
        pid: kiroPid,
        defaultMode: 'vibe',
        requiresInstalledForPicker: true,
        models: kiroModels,
        modes: kiroModes,
        efforts: kiroEfforts,
        capabilities: EngineCapabilities.fromJson(const {}, engineId: 'kiro'),
      ),
    ];
  }

  List<EngineRegistryEntry> workSessionEngines() {
    final list = allEngines.where((e) => e.visibleInWorkPicker).toList();
    if (list.isNotEmpty) return list;
    return allEngines.where((e) => e.supportsWorkSession).toList();
  }

  List<EngineRegistryEntry> assistantEngines() {
    final list = allEngines
        .where((e) => e.supportsAssistant && e.enabled)
        .toList();
    if (list.isNotEmpty) return list;
    return allEngines
        .where((e) => e.id == 'agy' || e.id == 'codex' || e.id == 'opencode')
        .toList();
  }

  String engineDisplayName(String engine) {
    final key = engine.trim().toLowerCase();
    if (key.isEmpty) return 'agy';
    final entry = engines[key];
    if (entry != null && entry.name.isNotEmpty) return entry.name;
    return EngineRegistryEntry.fallbackName(key);
  }

  String defaultModeForEngine(String engine) {
    final key = engine.trim().toLowerCase();
    final entry = engines[key];
    if (entry != null && entry.defaultMode.isNotEmpty) return entry.defaultMode;
    return EngineRegistryEntry.fallbackDefaultMode(key);
  }

  EngineCapabilities capabilitiesForEngine(String engine) {
    final key = engine.trim().toLowerCase();
    final entry = engines[key];
    if (entry != null) return entry.capabilities;
    final cap = engineCapabilities[key];
    if (cap != null) return cap;
    return EngineCapabilities.fromJson(const {}, engineId: key);
  }

  String pickAlternativeEngine(String currentEngine) {
    final cur = currentEngine.trim().toLowerCase();
    final candidates = workSessionEngines().where((e) => e.id != cur).toList();
    for (final c in candidates) {
      if (c.alive || c.available) return c.id;
    }
    if (candidates.isNotEmpty) return candidates.first.id;
    return cur == 'codex' ? 'agy' : 'codex';
  }

  List<CatalogOption> modelsForEngine(String engine) {
    final key = engine.trim().toLowerCase();
    final reg = engines[key];
    if (reg != null && reg.models.isNotEmpty) return reg.models;
    return switch (key) {
      'codex' => codexModels,
      'opencode' => opencodeModels,
      'kiro' => kiroModels,
      'agy' => availableModels,
      _ => const <CatalogOption>[],
    };
  }

  List<CatalogOption> modesForEngine(String engine) {
    final key = engine.trim().toLowerCase();
    final reg = engines[key];
    if (reg != null && reg.modes.isNotEmpty) return reg.modes;
    return switch (key) {
      'codex' => codexModes,
      'opencode' => opencodeModes,
      'kiro' => kiroModes,
      'agy' => availableModes,
      _ => const <CatalogOption>[],
    };
  }

  List<CatalogOption> effortsForEngine(
    String engine, {
    String? modelId,
    SwarmWorkerState? worker,
  }) {
    if (worker != null && worker.availableEfforts.isNotEmpty) {
      return worker.availableEfforts;
    }
    final key = engine.trim().toLowerCase();
    // Codex 等引擎常把 efforts 挂在每个模型条目上
    final models = modelsForEngine(key);
    if (modelId != null && modelId.trim().isNotEmpty) {
      for (final m in models) {
        if (m.id == modelId && m.efforts.isNotEmpty) {
          return m.efforts
              .map((e) => CatalogOption(id: e, label: e))
              .toList(growable: false);
        }
      }
    }
    final reg = engines[key];
    if (reg != null && reg.efforts.isNotEmpty) return reg.efforts;
    return switch (key) {
      'agy' => availableEfforts,
      'opencode' => opencodeEfforts,
      'kiro' => kiroEfforts,
      _ => const <CatalogOption>[],
    };
  }

  factory DashboardSnapshot.fromJson(Map<String, dynamic> json) {
    final rawCounts = json['counts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      rawCounts.forEach((k, v) {
        if (v is num) counts[k.toString()] = v.toInt();
      });
    }

    final rawItems = json['items'];
    final items = <ManagedWorkItem>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is Map) {
          items.add(ManagedWorkItem.fromJson(_asStringMap(e)));
        }
      }
    }

    final rawProjects = json['projects'];
    final projects = <String>[];
    if (rawProjects is List) {
      for (final p in rawProjects) {
        final s = p?.toString().trim() ?? '';
        if (s.isNotEmpty) projects.add(s);
      }
    }

    final rawAlerts = json['recent_alerts'];
    final alerts = <AlertEvent>[];
    if (rawAlerts is List) {
      for (final a in rawAlerts) {
        if (a is Map) {
          alerts.add(AlertEvent.fromJson(_asStringMap(a)));
        }
      }
    }

    final enginesMap = <String, EngineRegistryEntry>{};
    final rawEngines = json['engines'];
    if (rawEngines is Map) {
      rawEngines.forEach((k, v) {
        if (v is Map) {
          final entry =
              EngineRegistryEntry.fromJson(k.toString(), _asStringMap(v));
          if (entry.id.isNotEmpty) enginesMap[entry.id] = entry;
        }
      });
    }

    final capsMap = <String, EngineCapabilities>{};
    final rawCaps = json['engine_capabilities'];
    if (rawCaps is Map) {
      rawCaps.forEach((k, v) {
        if (v is Map) {
          final key = k.toString().trim().toLowerCase();
          capsMap[key] =
              EngineCapabilities.fromJson(_asStringMap(v), engineId: key);
        }
      });
    }

    return DashboardSnapshot(
      generatedAt: (json['generated_at'] as String?) ?? '',
      acpAlive: json['acp_alive'] == true,
      acpPid: (json['acp_pid'] as num?)?.toInt(),
      codexAlive: json['codex_alive'] == true,
      codexPid: (json['codex_pid'] as num?)?.toInt(),
      opencodeAlive: json['opencode_alive'] == true,
      opencodePid: (json['opencode_pid'] as num?)?.toInt(),
      kiroAlive: json['kiro_alive'] == true,
      kiroPid: (json['kiro_pid'] as num?)?.toInt(),
      kiroAvailable: json['kiro_available'] == true,
      availableModels: _parseCatalog(json['available_models']),
      availableModes: _parseCatalog(json['available_modes']),
      availableEfforts: _parseCatalog(json['available_efforts']),
      codexModels: _parseCatalog(json['codex_models']),
      codexModes: _parseCatalog(json['codex_modes']),
      opencodeModels: _parseCatalog(json['opencode_models']),
      opencodeModes: _parseCatalog(json['opencode_modes']),
      opencodeEfforts: _parseCatalog(json['opencode_efforts']),
      kiroModels: _parseCatalog(json['kiro_models']),
      kiroModes: _parseCatalog(json['kiro_modes']),
      kiroEfforts: _parseCatalog(json['kiro_efforts']),
      engines: enginesMap,
      engineCapabilities: capsMap,
      counts: counts,
      items: items,
      projects: projects,
      recentAlerts: alerts,
    );
  }

  ManagedWorkItem? findItem(String workId) {
    for (final item in items) {
      if (item.workId == workId) return item;
    }
    return null;
  }
}

class AlertEvent {
  const AlertEvent({
    required this.id,
    required this.workId,
    required this.title,
    required this.state,
    required this.reason,
    required this.at,
  });

  final String id;
  final String workId;
  final String title;
  final String state;
  final String reason;
  final String at;

  factory AlertEvent.fromJson(Map<String, dynamic> json) {
    return AlertEvent(
      id: (json['id'] as String?)?.trim() ?? '',
      workId: (json['work_id'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      state: (json['state'] as String?)?.trim() ?? '',
      reason: (json['reason'] as String?)?.trim() ?? '',
      at: (json['at'] as String?)?.trim() ?? '',
    );
  }
}

class ManagedWorkItem {
  const ManagedWorkItem({
    required this.workId,
    required this.sourceType,
    required this.title,
    required this.project,
    this.cwd = '',
    this.state = 'hibernated',
    this.needsAttention = false,
    this.attentionReason = '',
    this.waitingSeconds = 0,
    this.model,
    this.mode = 'auto',
    this.reasoningEffort = '',
    this.connected = false,
    this.createdAt = '',
    this.updatedAt = '',
    this.lastUserPreview = '',
    this.lastAgentPreview = '',
    this.messageCount = 0,
    this.userStage = 'active',
    this.priority = 'normal',
    this.autoApprove = true,
    this.recapOneLine = '',
    this.recapParagraph = '',
    this.currentStatusNote = '',
    this.suggestedNext = '',
    this.ideas = const <IdeaItem>[],
    this.worker,
  });

  final String workId;
  final String sourceType;
  final String title;
  final String project;
  final String cwd;
  final String state;
  final bool needsAttention;
  final String attentionReason;
  final int waitingSeconds;
  final String? model;
  final String mode;
  final String reasoningEffort;
  final bool connected;
  final String createdAt;
  final String updatedAt;
  final String lastUserPreview;
  final String lastAgentPreview;
  final int messageCount;
  final String userStage;
  final String priority;
  final bool autoApprove;
  final String recapOneLine;
  final String recapParagraph;
  final String currentStatusNote;
  final String suggestedNext;
  final List<IdeaItem> ideas;
  final SwarmWorkerState? worker;

  bool get isManual => sourceType == 'manual';
  bool get isRunning => state == 'running' || worker?.status == 'running';
  bool get isWaitingApproval =>
      state == 'waiting_approval' || worker?.pendingPermission != null;
  bool get isError => state == 'error' || worker?.status == 'error';

  /// 1:1 匹配前端 `isHibernatedItem(it)` 逻辑：休眠或 user_stage 非 active。
  bool get isHibernated =>
      state == 'hibernated' ||
      userStage == 'paused' ||
      userStage == 'archived' ||
      userStage == 'done';

  bool get isAttentionRequired =>
      !isManual && !isHibernated && (isWaitingApproval || isError || needsAttention);

  bool get hasPendingIdeas =>
      ideas.any((x) => x.status == 'draft' || x.status == 'ready');

  String get displayState => isHibernated ? 'hibernated' : state;

  String get engineLabel => EngineRegistryEntry.fallbackName(sourceType);

  String engineDisplayLabel(DashboardSnapshot? snap) {
    if (isManual) return '手动卡';
    if (snap != null) return snap.engineDisplayName(sourceType);
    return engineLabel;
  }

  String get stateLabel => switch (state) {
        'waiting_approval' => '等你批准',
        'waiting_input' => '等你输入',
        'running' => '运行中',
        'error' => '执行报错',
        'hibernated' => '已休眠',
        'manual' => '手动计划',
        _ => state,
      };

  String get displaySummary {
    if (worker?.pendingPermission != null) {
      return '待批准：${worker!.pendingPermission!.toolTitle}';
    }
    if (worker?.statusDetail.isNotEmpty == true) {
      return worker!.statusDetail;
    }
    if (attentionReason.isNotEmpty) return attentionReason;
    if (recapOneLine.isNotEmpty) return recapOneLine;
    if (lastAgentPreview.isNotEmpty) return lastAgentPreview;
    if (currentStatusNote.isNotEmpty) return currentStatusNote;
    if (lastUserPreview.isNotEmpty) return lastUserPreview;
    return '暂无摘要';
  }

  factory ManagedWorkItem.fromJson(Map<String, dynamic> json) {
    final mem = json['memory'] is Map
        ? _asStringMap(json['memory'] as Map)
        : const <String, dynamic>{};
    final workerMap = json['worker'] is Map
        ? _asStringMap(json['worker'] as Map)
        : null;

    final rawIdeas = mem['ideas'];
    final ideas = <IdeaItem>[];
    if (rawIdeas is List) {
      for (final i in rawIdeas) {
        if (i is Map) {
          ideas.add(IdeaItem.fromJson(_asStringMap(i)));
        }
      }
    }

    return ManagedWorkItem(
      workId: (json['work_id'] as String?) ?? '',
      sourceType: (json['source_type'] as String?) ?? 'agy',
      title: ((json['title'] as String?)?.trim().isNotEmpty == true)
          ? (json['title'] as String).trim()
          : ((mem['title'] as String?)?.trim().isNotEmpty == true
              ? (mem['title'] as String).trim()
              : '未命名会话'),
      project: (json['project'] as String?)?.trim() ??
          (mem['project'] as String?)?.trim() ??
          '',
      cwd: (json['cwd'] as String?)?.trim() ??
          (mem['cwd'] as String?)?.trim() ??
          '',
      state: (json['state'] as String?) ?? 'hibernated',
      needsAttention: json['needs_attention'] == true,
      attentionReason: (json['attention_reason'] as String?)?.trim() ?? '',
      waitingSeconds: (json['waiting_seconds'] as num?)?.toInt() ?? 0,
      model: (json['model'] as String?) ?? (mem['model'] as String?),
      mode: (json['mode'] as String?) ?? (mem['mode'] as String?) ?? 'auto',
      reasoningEffort: (json['reasoning_effort'] as String?)?.trim() ??
          (mem['reasoning_effort'] as String?)?.trim() ??
          '',
      connected: json['connected'] == true,
      createdAt: (json['created_at'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
      lastUserPreview: (json['last_user_preview'] as String?)?.trim() ?? '',
      lastAgentPreview: (json['last_agent_preview'] as String?)?.trim() ?? '',
      messageCount: (json['message_count'] as num?)?.toInt() ?? 0,
      userStage: (mem['user_stage'] as String?) ?? 'active',
      priority: (mem['priority'] as String?) ?? 'normal',
      autoApprove: (workerMap?['auto_approve'] as bool?) ??
          (mem['auto_approve'] as bool?) ??
          true,
      recapOneLine: (mem['recap_one_line'] as String?)?.trim() ?? '',
      recapParagraph: (mem['recap_paragraph'] as String?)?.trim() ?? '',
      currentStatusNote:
          (mem['current_status_note'] as String?)?.trim() ?? '',
      suggestedNext: (mem['suggested_next'] as String?)?.trim() ?? '',
      ideas: ideas,
      worker: workerMap != null ? SwarmWorkerState.fromJson(workerMap) : null,
    );
  }
}

class SwarmWorkerState {
  const SwarmWorkerState({
    required this.sessionId,
    this.engine = 'agy',
    this.cwd = '',
    this.connected = false,
    this.status = 'hibernated',
    this.statusDetail = '',
    this.autoApprove = true,
    this.model,
    this.mode = 'auto',
    this.reasoningEffort = '',
    this.availableModels = const <CatalogOption>[],
    this.availableModes = const <CatalogOption>[],
    this.availableEfforts = const <CatalogOption>[],
    this.usedTokens = 0,
    this.contextSize = 0,
    this.lastError,
    this.pendingPermission,
    this.goal,
    this.streamingMessage,
  });

  final String sessionId;
  final String engine;
  final String cwd;
  final bool connected;
  final String status;
  final String statusDetail;
  final bool autoApprove;
  final String? model;
  final String mode;
  final String reasoningEffort;
  final List<CatalogOption> availableModels;
  final List<CatalogOption> availableModes;
  final List<CatalogOption> availableEfforts;
  final int usedTokens;
  final int contextSize;
  final String? lastError;
  final PendingPermission? pendingPermission;
  final CodexGoalState? goal;
  final ChatMessage? streamingMessage;

  factory SwarmWorkerState.fromJson(Map<String, dynamic> json) {
    final permRaw = json['pending_permission'];
    final streamRaw = json['streaming_message'];
    final goalRaw = json['goal'];
    CodexGoalState? parsedGoal;
    if (goalRaw is Map) {
      final g = CodexGoalState.fromJson(_asStringMap(goalRaw));
      if (g.objective.isNotEmpty) parsedGoal = g;
    }
    return SwarmWorkerState(
      sessionId: (json['session_id'] as String?) ?? '',
      engine: (json['engine'] as String?) ?? 'agy',
      cwd: (json['cwd'] as String?) ?? '',
      connected: json['connected'] == true,
      status: (json['status'] as String?) ?? 'hibernated',
      statusDetail: (json['status_detail'] as String?)?.trim() ?? '',
      autoApprove: json['auto_approve'] != false,
      model: json['model'] as String?,
      mode: (json['mode'] as String?) ?? 'auto',
      reasoningEffort: (json['reasoning_effort'] as String?)?.trim() ?? '',
      availableModels: _parseCatalog(json['available_models']),
      availableModes: _parseCatalog(json['available_modes']),
      availableEfforts: _parseCatalog(json['available_efforts']),
      usedTokens: (json['used_tokens'] as num?)?.toInt() ?? 0,
      contextSize: (json['context_size'] as num?)?.toInt() ?? 0,
      lastError: (json['last_error'] as String?)?.trim(),
      pendingPermission: permRaw is Map
          ? PendingPermission.fromJson(_asStringMap(permRaw))
          : null,
      goal: parsedGoal,
      streamingMessage: streamRaw is Map
          ? ChatMessage.fromJson(_asStringMap(streamRaw))
          : null,
    );
  }
}

class PendingPermission {
  const PendingPermission({
    required this.permId,
    required this.toolTitle,
    this.options = const <PermissionOption>[],
  });

  final String permId;
  final String toolTitle;
  final List<PermissionOption> options;

  factory PendingPermission.fromJson(Map<String, dynamic> json) {
    final rawOpts = json['options'];
    final opts = <PermissionOption>[];
    if (rawOpts is List) {
      for (final o in rawOpts) {
        if (o is Map) {
          opts.add(PermissionOption.fromJson(_asStringMap(o)));
        }
      }
    }
    return PendingPermission(
      permId: (json['perm_id'] as String?) ?? '',
      toolTitle: (json['tool_title'] as String?)?.trim() ?? '工具执行权限',
      options: opts,
    );
  }
}

class PermissionOption {
  const PermissionOption({
    required this.optionId,
    required this.name,
    this.kind = '',
  });

  final String optionId;
  final String name;
  final String kind;

  String get displayLabel => name.isNotEmpty ? name : kind;

  bool get isReject =>
      kind.toLowerCase().contains('reject') ||
      kind.toLowerCase().contains('deny') ||
      name.contains('拒绝');

  factory PermissionOption.fromJson(Map<String, dynamic> json) {
    return PermissionOption(
      optionId: (json['option_id'] as String?) ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      kind: (json['kind'] as String?)?.trim() ?? '',
    );
  }
}

class MessageImage {
  const MessageImage({
    this.url = '',
    this.mimeType = 'image/png',
    this.name = '',
  });

  final String url;
  final String mimeType;
  final String name;

  factory MessageImage.fromJson(Map<String, dynamic> json) {
    return MessageImage(
      url: (json['url'] as String?)?.trim() ?? '',
      mimeType: (json['mime_type'] as String?)?.trim() ?? 'image/png',
      name: (json['name'] as String?)?.trim() ?? '',
    );
  }
}

class MessageFile {
  const MessageFile({
    this.id = '',
    this.kind = 'file',
    this.url = '',
    this.name = '',
    this.mimeType = '',
    this.size = 0,
  });

  final String id;
  final String kind;
  final String url;
  final String name;
  final String mimeType;
  final int size;

  bool get isImage =>
      kind == 'image' || mimeType.toLowerCase().startsWith('image/');

  factory MessageFile.fromJson(Map<String, dynamic> json) {
    return MessageFile(
      id: (json['id'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'file',
      url: (json['url'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      mimeType: (json['mime_type'] as String?)?.trim() ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class ToolCallInfo {
  const ToolCallInfo({
    this.id = '',
    required this.title,
    this.status = '',
    this.hasDetail = false,
    this.detail = '',
  });

  final String id;
  final String title;
  final String status;
  final bool hasDetail;
  final String detail;

  bool get canInspect =>
      detail.isNotEmpty || (hasDetail && id.isNotEmpty) || id.isNotEmpty;

  factory ToolCallInfo.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ??
        (json['tool_id'] as String?)?.trim() ??
        (json['call_id'] as String?)?.trim() ??
        '';
    final title = (json['title'] as String?)?.trim() ??
        (json['name'] as String?)?.trim() ??
        (json['tool'] as String?)?.trim() ??
        '工具调用';
    final status = (json['status'] as String?)?.trim() ?? '';
    final inlineDetail = (json['detail'] as String?)?.trim() ??
        (json['text'] as String?)?.trim() ??
        (json['output'] as String?)?.trim() ??
        (json['input'] as String?)?.trim() ??
        '';
    return ToolCallInfo(
      id: id,
      title: title,
      status: status,
      hasDetail: json['has_detail'] == true || inlineDetail.isNotEmpty,
      detail: inlineDetail,
    );
  }
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    this.text = '',
    this.progressLogs = const <String>[],
    this.images = const <MessageImage>[],
    this.files = const <MessageFile>[],
    this.thinking = '',
    this.tools = const <ToolCallInfo>[],
    this.createdAt = '',
    this.streaming = false,
    this.speaker = '',
    this.toMode = '',
    this.title = '',
    this.detail = '',
    this.turnId = '',
    this.askQuestions = const <AskQuestionItem>[],
  });

  final String id;
  final String role;
  final String text;
  final List<String> progressLogs;
  final List<MessageImage> images;
  final List<MessageFile> files;
  final String thinking;
  final List<ToolCallInfo> tools;
  final String createdAt;
  final bool streaming;
  final String speaker;
  final String toMode;
  final String title;
  final String detail;
  final String turnId;
  final List<AskQuestionItem> askQuestions;

  bool get isUser => role == 'user';
  bool get isError => role == 'error';
  bool get isModeSwitch => role == 'mode_switch';

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final rawLogs = json['progress_logs'];
    final logs = <String>[];
    if (rawLogs is List) {
      for (final l in rawLogs) {
        final s = l?.toString().trim() ?? '';
        if (s.isNotEmpty) logs.add(s);
      }
    }

    final rawImages = json['images'];
    final images = <MessageImage>[];
    if (rawImages is List) {
      for (final img in rawImages) {
        if (img is Map) {
          images.add(MessageImage.fromJson(_asStringMap(img)));
        }
      }
    }

    final rawFiles = json['files'];
    final files = <MessageFile>[];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        if (f is Map) {
          files.add(MessageFile.fromJson(_asStringMap(f)));
        }
      }
    }

    final rawTools = json['tools'];
    final tools = <ToolCallInfo>[];
    if (rawTools is List) {
      for (final t in rawTools) {
        if (t is Map) {
          tools.add(ToolCallInfo.fromJson(_asStringMap(t)));
        }
      }
    }

    final rawAsk = json['ask_questions'];
    final askQuestions = <AskQuestionItem>[];
    if (rawAsk is List) {
      for (final q in rawAsk) {
        if (q is Map) {
          final parsed = AskQuestionItem.fromJson(_asStringMap(q));
          if (parsed.question.isNotEmpty) askQuestions.add(parsed);
        }
      }
    }

    final textValue = (json['text'] as String?) ??
        (json['content'] as String?) ??
        '';

    return ChatMessage(
      id: (json['id'] as String?) ?? '',
      role: (json['role'] as String?) ?? 'assistant',
      text: textValue,
      progressLogs: logs,
      images: images,
      files: files,
      thinking: (json['thinking'] as String?)?.trim() ?? '',
      tools: tools,
      createdAt: (json['created_at'] as String?) ?? '',
      streaming: json['streaming'] == true,
      speaker: (json['speaker'] as String?)?.trim() ?? '',
      toMode: (json['to_mode'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      detail: (json['detail'] as String?)?.trim() ?? '',
      turnId: (json['turn_id'] as String?)?.trim() ?? '',
      askQuestions: askQuestions,
    );
  }
}

class AskQuestionOption {
  const AskQuestionOption({
    required this.label,
    this.description = '',
  });

  final String label;
  final String description;

  factory AskQuestionOption.fromJson(Map<String, dynamic> json) {
    return AskQuestionOption(
      label: (json['label'] as String?)?.trim() ?? '',
      description: (json['description'] as String?)?.trim() ?? '',
    );
  }
}

class AskQuestionItem {
  const AskQuestionItem({
    required this.id,
    this.header = '',
    required this.question,
    this.isMultiSelect = false,
    this.isOther = true,
    this.isSecret = false,
    this.options = const <AskQuestionOption>[],
  });

  final String id;
  final String header;
  final String question;
  final bool isMultiSelect;
  final bool isOther;
  final bool isSecret;
  final List<AskQuestionOption> options;

  factory AskQuestionItem.fromJson(Map<String, dynamic> json) {
    final rawOpts = json['options'];
    final opts = <AskQuestionOption>[];
    if (rawOpts is List) {
      for (final o in rawOpts) {
        if (o is Map) {
          final parsed = AskQuestionOption.fromJson(_asStringMap(o));
          if (parsed.label.isNotEmpty) opts.add(parsed);
        } else if (o != null && o.toString().trim().isNotEmpty) {
          opts.add(AskQuestionOption(label: o.toString().trim()));
        }
      }
    }
    return AskQuestionItem(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'q1',
      header: (json['header'] as String?)?.trim() ?? '',
      question: (json['question'] as String?)?.trim() ?? '',
      isMultiSelect: json['is_multi_select'] == true,
      isOther: json['is_other'] != false,
      isSecret: json['is_secret'] == true,
      options: opts,
    );
  }
}

class PendingAskQuestion {
  const PendingAskQuestion({
    required this.messageId,
    required this.questions,
  });

  final String messageId;
  final List<AskQuestionItem> questions;

  factory PendingAskQuestion.fromJson(Map<String, dynamic> json) {
    final rawQs = json['questions'];
    final qs = <AskQuestionItem>[];
    if (rawQs is List) {
      for (final q in rawQs) {
        if (q is Map) {
          final parsed = AskQuestionItem.fromJson(_asStringMap(q));
          if (parsed.question.isNotEmpty) qs.add(parsed);
        }
      }
    }
    return PendingAskQuestion(
      messageId: (json['message_id'] as String?)?.trim() ?? 'ask',
      questions: qs,
    );
  }
}

class AssistantQueuedMessage {
  const AssistantQueuedMessage({
    required this.id,
    required this.content,
    this.attachmentCount = 0,
    this.createdAt = '',
  });

  final String id;
  final String content;
  final int attachmentCount;
  final String createdAt;

  factory AssistantQueuedMessage.fromJson(Map<String, dynamic> json) {
    final rawAtts = json['attachments'];
    return AssistantQueuedMessage(
      id: (json['id'] as String?)?.trim() ?? '',
      content: (json['content'] as String?)?.trim() ?? '',
      attachmentCount: rawAtts is List ? rawAtts.length : 0,
      createdAt: (json['created_at'] as String?) ?? '',
    );
  }
}

class SessionMessagesPageData {
  const SessionMessagesPageData({
    required this.messages,
    required this.totalMessages,
    required this.hasMore,
  });

  final List<ChatMessage> messages;
  final int totalMessages;
  final bool hasMore;

  factory SessionMessagesPageData.fromJson(Map<String, dynamic> json) {
    final raw = json['messages'];
    final list = <ChatMessage>[];
    if (raw is List) {
      for (final m in raw) {
        if (m is Map) {
          list.add(ChatMessage.fromJson(_asStringMap(m)));
        }
      }
    }
    return SessionMessagesPageData(
      messages: list,
      totalMessages: (json['total_messages'] as num?)?.toInt() ?? list.length,
      hasMore: json['has_more'] == true,
    );
  }
}

class AssistantState {
  const AssistantState({
    this.messages = const <ChatMessage>[],
    this.messageCount = 0,
    this.lastMessageId = '',
    this.running = false,
    this.statusDetail = '',
    this.lastError,
    this.streamingMessage,
    this.pendingQuestion,
    this.queuedMessages = const <AssistantQueuedMessage>[],
    this.slimPending = false,
    this.connected = false,
    this.engine = 'auto',
    this.effectiveEngine = 'agy',
    this.usedTokens = 0,
    this.contextSize = 0,
  });

  final List<ChatMessage> messages;
  final int messageCount;
  final String lastMessageId;
  final bool running;
  final String statusDetail;
  final String? lastError;
  final ChatMessage? streamingMessage;
  final PendingAskQuestion? pendingQuestion;
  final List<AssistantQueuedMessage> queuedMessages;
  final bool slimPending;
  final bool connected;
  final String engine;
  final String effectiveEngine;
  final int usedTokens;
  final int contextSize;

  /// 将 `GET /api/chat?stream_only=1` 返回的增量状态无损合并到当前完整历史消息之上。
  AssistantState mergeStreamOnly(AssistantState delta) {
    return AssistantState(
      messages: messages,
      messageCount: delta.messageCount > 0 ? delta.messageCount : messageCount,
      lastMessageId: delta.lastMessageId.isNotEmpty
          ? delta.lastMessageId
          : lastMessageId,
      running: delta.running,
      statusDetail: delta.statusDetail,
      lastError: delta.lastError,
      streamingMessage: delta.streamingMessage,
      pendingQuestion: delta.pendingQuestion,
      queuedMessages: delta.queuedMessages,
      slimPending: delta.slimPending,
      connected: delta.connected,
      engine: delta.engine,
      effectiveEngine: delta.effectiveEngine,
      usedTokens: delta.usedTokens,
      contextSize: delta.contextSize,
    );
  }

  factory AssistantState.fromJson(Map<String, dynamic> json) {
    final rawMsgs = json['messages'];
    final msgs = <ChatMessage>[];
    if (rawMsgs is List) {
      for (final m in rawMsgs) {
        if (m is Map) {
          final map = _asStringMap(m);
          final parsed = ChatMessage.fromJson(map);
          final rawAtts = map['attachments'];
          if (rawAtts is List && parsed.files.isEmpty) {
            final attFiles = <MessageFile>[];
            for (final a in rawAtts) {
              if (a is Map) {
                attFiles.add(MessageFile.fromJson(_asStringMap(a)));
              }
            }
            msgs.add(
              ChatMessage(
                id: parsed.id,
                role: parsed.role,
                text: parsed.text,
                progressLogs: parsed.progressLogs,
                images: parsed.images,
                files: attFiles,
                thinking: parsed.thinking,
                tools: parsed.tools,
                createdAt: parsed.createdAt,
                streaming: parsed.streaming,
                askQuestions: parsed.askQuestions,
              ),
            );
          } else {
            msgs.add(parsed);
          }
        }
      }
    }

    final rawQueued = json['queued_messages'];
    final queued = <AssistantQueuedMessage>[];
    if (rawQueued is List) {
      for (final q in rawQueued) {
        if (q is Map) {
          final parsed = AssistantQueuedMessage.fromJson(_asStringMap(q));
          if (parsed.id.isNotEmpty) queued.add(parsed);
        }
      }
    }

    final rawPendingQ = json['pending_question'];
    PendingAskQuestion? pendingQuestion;
    if (rawPendingQ is Map) {
      final parsed = PendingAskQuestion.fromJson(_asStringMap(rawPendingQ));
      if (parsed.questions.isNotEmpty) pendingQuestion = parsed;
    }

    final streamRaw = json['streaming_message'];
    final rawCount = (json['message_count'] as num?)?.toInt();
    final rawLastId = (json['last_message_id'] as String?)?.trim() ?? '';
    return AssistantState(
      messages: msgs,
      messageCount: rawCount ?? msgs.length,
      lastMessageId:
          rawLastId.isNotEmpty ? rawLastId : (msgs.isNotEmpty ? msgs.last.id : ''),
      running: json['running'] == true,
      statusDetail: (json['status_detail'] as String?)?.trim() ?? '',
      lastError: (json['last_error'] as String?)?.trim(),
      streamingMessage: streamRaw is Map
          ? ChatMessage.fromJson(_asStringMap(streamRaw))
          : null,
      pendingQuestion: pendingQuestion,
      queuedMessages: queued,
      slimPending: json['slim_pending'] == true,
      connected: json['connected'] == true,
      engine: (json['engine'] as String?)?.trim().isNotEmpty == true
          ? (json['engine'] as String).trim()
          : 'auto',
      effectiveEngine: (json['effective_engine'] as String?) ?? 'agy',
      usedTokens: (json['used_tokens'] as num?)?.toInt() ?? 0,
      contextSize: (json['context_size'] as num?)?.toInt() ?? 0,
    );
  }
}

class BrandInfo {
  const BrandInfo({
    this.name = 'Swarmunity',
    this.assistantName = 'Swarmunity 助理',
    this.shortTab = '助理',
    this.railTag = '',
    this.avatarUrl = '',
    this.portraitUrl = '',
    this.version = 0,
  });

  final String name;
  final String assistantName;
  final String shortTab;
  final String railTag;
  final String avatarUrl;
  final String portraitUrl;
  final int version;

  /// 带版本号参数的头像路径，防止网页端更换头像后客户端仍命中旧图片缓存。
  String get avatarUrlWithVersion {
    final raw = avatarUrl.trim();
    if (raw.isEmpty || version <= 0 || raw.startsWith('data:')) return raw;
    final sep = raw.contains('?') ? '&' : '?';
    return '$raw${sep}v=$version';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'assistant_name': assistantName,
        'short_tab': shortTab,
        'rail_tag': railTag,
        'avatar_url': avatarUrl,
        'portrait_url': portraitUrl,
        'version': version,
      };

  factory BrandInfo.fromJson(Map<String, dynamic> json) {
    final map = (json['brand'] is Map)
        ? _asStringMap(json['brand'] as Map)
        : json;
    final n = (map['name'] as String?)?.trim() ?? '';
    final a = (map['assistant_name'] as String?)?.trim() ?? '';
    final tab = (map['short_tab'] as String?)?.trim() ?? '';
    final rail = (map['rail_tag'] as String?)?.trim() ?? '';
    final av = (map['avatar_url'] as String?)?.trim() ?? '';
    final pt = (map['portrait_url'] as String?)?.trim() ?? '';
    final ver = (map['version'] as num?)?.toInt() ?? 0;

    final resolvedName = n.isNotEmpty ? n : 'Swarmunity';
    final resolvedAssistant = a.isNotEmpty
        ? a
        : (n.isNotEmpty ? n : 'Swarmunity 助理');
    final resolvedTab = tab.isNotEmpty
        ? tab
        : (resolvedAssistant.length <= 4 ? resolvedAssistant : '助理');

    return BrandInfo(
      name: resolvedName,
      assistantName: resolvedAssistant,
      shortTab: resolvedTab,
      railTag: rail,
      avatarUrl: av,
      portraitUrl: pt,
      version: ver,
    );
  }
}

class RadarItem {
  const RadarItem({
    required this.id,
    required this.title,
    this.source = '',
    this.sender = '',
    this.summary = '',
    this.status = 'pending',
    this.priority = 'normal',
    this.createdAt = '',
  });

  final String id;
  final String title;
  final String source;
  final String sender;
  final String summary;
  final String status; // pending | scheduled | dismissed
  final String priority;
  final String createdAt;

  factory RadarItem.fromJson(Map<String, dynamic> json) {
    return RadarItem(
      id: (json['id'] as String?) ?? '',
      title: ((json['title'] as String?)?.trim().isNotEmpty == true)
          ? (json['title'] as String).trim()
          : ((json['summary'] as String?)?.trim() ?? '未命名提醒'),
      source: (json['source'] as String?)?.trim() ??
          (json['app'] as String?)?.trim() ??
          '',
      sender: (json['sender'] as String?)?.trim() ??
          (json['chat'] as String?)?.trim() ??
          '',
      summary: (json['summary'] as String?)?.trim() ??
          (json['detail'] as String?)?.trim() ??
          '',
      status: (json['status'] as String?) ?? 'pending',
      priority: (json['priority'] as String?) ?? 'normal',
      createdAt: (json['created_at'] as String?) ?? '',
    );
  }
}

class RadarOverview {
  const RadarOverview({
    this.scanning = false,
    this.statusText = '',
    this.lastScanLocal = '',
    this.lastSummary = '',
    this.lastError = '',
    this.targets = const <String>['微信', 'QQ'],
    this.pendingCount = 0,
    this.scheduledCount = 0,
    this.dismissedCount = 0,
    this.items = const <RadarItem>[],
  });

  final bool scanning;
  final String statusText;
  final String lastScanLocal;
  final String lastSummary;
  final String lastError;
  final List<String> targets;
  final int pendingCount;
  final int scheduledCount;
  final int dismissedCount;
  final List<RadarItem> items;

  factory RadarOverview.fromJson(Map<String, dynamic> json) {
    final cfg = json['config'] is Map
        ? _asStringMap(json['config'] as Map)
        : const <String, dynamic>{};
    final counts = json['counts'] is Map
        ? _asStringMap(json['counts'] as Map)
        : const <String, dynamic>{};
    final rawTargets = cfg['targets'];
    final targets = <String>[];
    if (rawTargets is List) {
      for (final t in rawTargets) {
        final s = t?.toString().trim() ?? '';
        if (s.isNotEmpty) targets.add(s);
      }
    }
    final rawItems = json['items'];
    final items = <RadarItem>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is Map) items.add(RadarItem.fromJson(_asStringMap(e)));
      }
    }
    return RadarOverview(
      scanning: json['scanning'] == true,
      statusText: (json['status_text'] as String?)?.trim() ?? '',
      lastScanLocal: (json['last_scan_local'] as String?)?.trim() ?? '',
      lastSummary: (json['last_summary'] as String?)?.trim() ?? '',
      lastError: (json['last_error'] as String?)?.trim() ?? '',
      targets: targets.isNotEmpty ? targets : const <String>['微信', 'QQ'],
      pendingCount: (counts['pending'] as num?)?.toInt() ?? 0,
      scheduledCount: (counts['scheduled'] as num?)?.toInt() ?? 0,
      dismissedCount: (counts['dismissed'] as num?)?.toInt() ?? 0,
      items: items,
    );
  }
}

class PredictionOption {
  const PredictionOption({
    required this.text,
    this.reason = '',
    this.confidence = 0.7,
  });

  final String text;
  final String reason;
  final double confidence;

  int get confidencePct => (confidence * 100).round().clamp(0, 100);
}

class SessionPrediction {
  const SessionPrediction({
    this.status = '',
    this.decision = 'skip',
    this.options = const <PredictionOption>[],
    this.parkReason = '',
    this.basedOnNotes = false,
    this.turnKey = '',
    this.generatedAt = '',
  });

  final String status;
  final String decision; // reply | park | skip
  final List<PredictionOption> options;
  final String parkReason;
  final bool basedOnNotes;
  final String turnKey;
  final String generatedAt;

  List<String> get suggestions => options.map((e) => e.text).toList();

  bool get isReplyReady =>
      status == 'ready' && decision == 'reply' && options.isNotEmpty;
  bool get isParkReady => status == 'ready' && decision == 'park';
  bool get isActionable => isReplyReady || isParkReady;

  SessionPrediction copyWith({String? status}) {
    return SessionPrediction(
      status: status ?? this.status,
      decision: decision,
      options: options,
      parkReason: parkReason,
      basedOnNotes: basedOnNotes,
      turnKey: turnKey,
      generatedAt: generatedAt,
    );
  }

  factory SessionPrediction.fromJson(Map<String, dynamic> json) {
    final rawSug = json['suggestions'];
    final list = <PredictionOption>[];
    if (rawSug is List) {
      for (final s in rawSug) {
        if (s is String && s.trim().isNotEmpty) {
          list.add(PredictionOption(text: s.trim()));
        } else if (s is Map) {
          final txt = (s['text'] as String?)?.trim() ??
              (s['reply'] as String?)?.trim() ??
              '';
          if (txt.isNotEmpty) {
            list.add(
              PredictionOption(
                text: txt,
                reason: (s['reason'] as String?)?.trim() ?? '',
                confidence: (s['confidence'] as num?)?.toDouble() ?? 0.7,
              ),
            );
          }
        }
      }
    }
    final decision = (json['decision'] as String?)?.trim() ??
        (list.isNotEmpty ? 'reply' : 'skip');
    return SessionPrediction(
      status: (json['status'] as String?)?.trim() ?? '',
      decision: decision,
      options: list,
      parkReason: (json['park_reason'] as String?)?.trim() ?? '',
      basedOnNotes: json['based_on_notes'] == true,
      turnKey: (json['turn_key'] as String?)?.trim() ?? '',
      generatedAt: (json['generated_at'] as String?)?.trim() ?? '',
    );
  }
}

class DiscoveredSessionItem {
  const DiscoveredSessionItem({
    required this.sessionId,
    required this.engine,
    required this.title,
    this.project = '',
    this.cwd = '',
    this.updatedAt = '',
    this.messageCount = 0,
    this.preview = '',
    this.alreadyManaged = false,
    this.externalActive = false,
  });

  final String sessionId;
  final String engine;
  final String title;
  final String project;
  final String cwd;
  final String updatedAt;
  final int messageCount;
  final String preview;
  final bool alreadyManaged;
  final bool externalActive;

  String get engineLabel => switch (engine.toLowerCase()) {
        'codex' => 'Codex',
        'opencode' => 'OpenCode',
        'kiro' => 'Kiro',
        _ => 'agy',
      };

  factory DiscoveredSessionItem.fromJson(Map<String, dynamic> json) {
    return DiscoveredSessionItem(
      sessionId: (json['session_id'] as String?) ?? '',
      engine: (json['engine'] as String?) ?? 'agy',
      title: ((json['title'] as String?)?.trim().isNotEmpty == true)
          ? (json['title'] as String).trim()
          : '未命名历史会话',
      project: (json['project'] as String?)?.trim() ?? '',
      cwd: (json['cwd'] as String?)?.trim() ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
      messageCount: (json['message_count'] as num?)?.toInt() ?? 0,
      preview: (json['preview'] as String?)?.trim() ?? '',
      alreadyManaged: json['already_managed'] == true,
      externalActive: json['external_active'] == true,
    );
  }
}

class UsageOverview {
  const UsageOverview({
    this.fetchedLocal = '',
    this.gemini5hPct,
    this.geminiWeeklyPct,
    this.claude5hPct,
    this.claudeWeeklyPct,
    this.codexBalance,
    this.codexTodayCost,
    this.lowAlert = false,
    this.lowReason = '',
    this.agyError,
    this.codexError,
  });

  final String fetchedLocal;
  final int? gemini5hPct;
  final int? geminiWeeklyPct;
  final int? claude5hPct;
  final int? claudeWeeklyPct;
  final double? codexBalance;
  final double? codexTodayCost;
  final bool lowAlert;
  final String lowReason;
  final String? agyError;
  final String? codexError;

  bool get hasAnyMetric =>
      gemini5hPct != null ||
      geminiWeeklyPct != null ||
      claude5hPct != null ||
      claudeWeeklyPct != null ||
      codexBalance != null ||
      codexTodayCost != null;

  factory UsageOverview.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] is Map
        ? _asStringMap(json['summary'] as Map)
        : const <String, dynamic>{};
    final agy = json['agy'] is Map
        ? _asStringMap(json['agy'] as Map)
        : const <String, dynamic>{};
    final codex = json['codex'] is Map
        ? _asStringMap(json['codex'] as Map)
        : const <String, dynamic>{};

    return UsageOverview(
      fetchedLocal: (json['fetched_local'] as String?) ?? '',
      gemini5hPct: (summary['gemini_5h_pct'] as num?)?.toInt(),
      geminiWeeklyPct: (summary['gemini_weekly_pct'] as num?)?.toInt(),
      claude5hPct: (summary['claude_5h_pct'] as num?)?.toInt(),
      claudeWeeklyPct: (summary['claude_weekly_pct'] as num?)?.toInt(),
      codexBalance: (summary['codex_balance'] as num?)?.toDouble(),
      codexTodayCost: (summary['codex_today_cost'] as num?)?.toDouble(),
      lowAlert: summary['low_alert'] == true,
      lowReason: (summary['low_reason'] as String?)?.trim() ?? '',
      agyError: agy['ok'] == false ? (agy['error'] as String?)?.trim() : null,
      codexError:
          codex['ok'] == false ? (codex['error'] as String?)?.trim() : null,
    );
  }
}

class A2AAttachmentItem {
  const A2AAttachmentItem({
    required this.id,
    required this.name,
    this.mime = 'application/octet-stream',
    this.size = 0,
    this.url = '',
    this.path = '',
  });

  final String id;
  final String name;
  final String mime;
  final int size;
  final String url;
  final String path;

  static final RegExp _previewableExtRe = RegExp(
    r'\.(exr|hdr|pfm|png|jpe?g|webp|bmp|gif|tiff?|svg|pdf|html?|mp4|webm|mov|m4v|txt|log|md|markdown|json|jsonl|csv|tsv|ya?ml|toml|ini|cfg|py|jsx?|tsx?|dart|go|rs|java|kt|swift|css|scss|c|cc|cpp|cxx|h|hpp|cu|cuh|glsl|hlsl|wgsl|slang|sh|ps1|bat|xml|sql)$',
    caseSensitive: false,
  );

  bool get isImage => mime.toLowerCase().startsWith('image/');

  bool get isPreviewable {
    if (_previewableExtRe.hasMatch(name.trim())) return true;
    final m = mime.trim().toLowerCase();
    return m.startsWith('image/') ||
        m.startsWith('video/') ||
        m.startsWith('text/') ||
        m == 'application/pdf' ||
        m == 'application/json';
  }

  String get badgeTag {
    final lower = name.trim().toLowerCase();
    if (RegExp(r'\.(exr|hdr|pfm)$').hasMatch(lower)) return 'EXR';
    if (lower.endsWith('.pdf')) return 'PDF';
    if (RegExp(r'\.html?$').hasMatch(lower)) return 'HTML';
    if (RegExp(r'\.(md|markdown)$').hasMatch(lower)) return 'MD';
    if (RegExp(r'\.(mp4|webm|mov|m4v)$').hasMatch(lower)) return 'VIDEO';
    if (lower.endsWith('.svg')) return 'SVG';
    if (RegExp(r'\.(json|jsonl|ya?ml|toml|xml|csv)$').hasMatch(lower)) {
      return 'DATA';
    }
    if (RegExp(r'\.(py|jsx?|tsx?|dart|go|rs|java|kt|swift|c|cc|cpp|h|hpp|sh|sql|css)$')
        .hasMatch(lower)) {
      return 'CODE';
    }
    if (RegExp(r'\.(txt|log|ini|cfg)$').hasMatch(lower)) return 'TXT';
    return '';
  }

  String mediaUri(String msgId) {
    final mid = msgId.trim();
    final aid = id.trim();
    if (mid.isNotEmpty && aid.isNotEmpty) {
      return 'a2a://${Uri.encodeComponent(mid)}/${Uri.encodeComponent(aid)}';
    }
    return path.trim();
  }

  factory A2AAttachmentItem.fromJson(Map<String, dynamic> json) {
    return A2AAttachmentItem(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : '附件',
      mime: (json['mime'] as String?)?.trim() ?? 'application/octet-stream',
      size: (json['size'] as num?)?.toInt() ?? 0,
      url: (json['url'] as String?)?.trim() ?? '',
      path: (json['path'] as String?)?.trim() ??
          (json['local_path'] as String?)?.trim() ??
          '',
    );
  }
}

class A2AContactItem {
  const A2AContactItem({
    required this.key,
    required this.address,
    this.alias = '',
    this.assistantName = '',
    this.note = '',
    this.replyMode = 'notify',
    this.allowRule = 'all',
    this.pendingCard = false,
    this.pendingCardName = '',
    this.pendingCardBio = '',
    this.hasAvatar = false,
    this.avatarUrl = '',
  });

  final String key;
  final String address;
  final String alias;
  final String assistantName;
  final String note;
  final String replyMode;
  final String allowRule;
  final bool pendingCard;
  final String pendingCardName;
  final String pendingCardBio;
  final bool hasAvatar;
  final String avatarUrl;

  String get displayName {
    if (alias.isNotEmpty) return alias;
    if (assistantName.isNotEmpty) return assistantName;
    return address.isNotEmpty ? address : key;
  }

  factory A2AContactItem.fromJson(Map<String, dynamic> json) {
    final pendingRaw = json['pending_card'];
    final pendingMap = pendingRaw is Map ? _asStringMap(pendingRaw) : null;
    final key = (json['key'] as String?)?.trim() ??
        (json['contact_key'] as String?)?.trim() ??
        (json['address'] as String?)?.trim() ??
        '';
    final address = (json['address'] as String?)?.trim() ?? key;
    return A2AContactItem(
      key: key,
      address: address,
      alias: (json['alias'] as String?)?.trim() ?? '',
      assistantName: (json['assistant_name'] as String?)?.trim() ??
          (json['display_name'] as String?)?.trim() ??
          '',
      note: (json['note'] as String?)?.trim() ?? '',
      replyMode: (json['reply_mode'] as String?)?.trim() ?? 'notify',
      allowRule: (json['allow_rule'] as String?)?.trim() ?? 'all',
      pendingCard: pendingMap != null && pendingMap.isNotEmpty,
      pendingCardName:
          (pendingMap?['display_name'] as String?)?.trim() ?? '',
      pendingCardBio: (pendingMap?['bio'] as String?)?.trim() ?? '',
      hasAvatar: json['has_avatar'] == true,
      avatarUrl: (json['avatar_url'] as String?)?.trim() ?? '',
    );
  }
}

class A2AMessageItem {
  const A2AMessageItem({
    required this.id,
    required this.direction,
    required this.summary,
    required this.body,
    this.kind = 'request',
    this.time = '',
    this.read = true,
    this.attachments = const <A2AAttachmentItem>[],
  });

  final String id;
  final String direction; // in | out
  final String summary;
  final String body;
  final String kind;
  final String time;
  final bool read;
  final List<A2AAttachmentItem> attachments;

  bool get isOutbound => direction == 'out';

  factory A2AMessageItem.fromJson(Map<String, dynamic> json) {
    final env = json['envelope'] is Map
        ? _asStringMap(json['envelope'] as Map)
        : const <String, dynamic>{};
    final displaySummary = (json['display_summary'] as String?)?.trim() ?? '';
    final summary = displaySummary.isNotEmpty
        ? displaySummary
        : ((json['summary'] as String?)?.trim() ??
            (env['summary'] as String?)?.trim() ??
            '');
    final body = (json['body'] as String?)?.trim() ??
        (json['for_user'] as String?)?.trim() ??
        (env['body'] as String?)?.trim() ??
        '';
    final rawAtts = json['attachments'] ?? env['attachments'];
    final atts = <A2AAttachmentItem>[];
    if (rawAtts is List) {
      for (final a in rawAtts) {
        if (a is Map) {
          atts.add(A2AAttachmentItem.fromJson(_asStringMap(a)));
        }
      }
    }
    return A2AMessageItem(
      id: (json['id'] as String?) ?? (env['msg_id'] as String?) ?? '',
      direction: (json['direction'] as String?) ?? 'in',
      summary: summary,
      body: body,
      kind: (env['kind'] as String?) ?? (json['kind'] as String?) ?? 'request',
      time: (json['received_at'] as String?) ?? (env['ts'] as String?) ?? '',
      read: json['read'] != false,
      attachments: atts,
    );
  }
}

class A2AThreadItem {
  const A2AThreadItem({
    required this.threadId,
    required this.peerAddress,
    this.peerAlias = '',
    this.peerAssistantName = '',
    this.unreadCount = 0,
    this.messageCount = 0,
    this.lastAt = '',
    this.lastPreview = '',
    this.messages = const <A2AMessageItem>[],
  });

  final String threadId;
  final String peerAddress;
  final String peerAlias;
  final String peerAssistantName;
  final int unreadCount;
  final int messageCount;
  final String lastAt;
  final String lastPreview;
  final List<A2AMessageItem> messages;

  String get displayPeerName {
    if (peerAlias.isNotEmpty) return peerAlias;
    if (peerAssistantName.isNotEmpty) return peerAssistantName;
    return peerAddress.isNotEmpty ? peerAddress : '未知节点';
  }

  A2AThreadItem copyWith({
    int? unreadCount,
    int? messageCount,
    String? lastAt,
    String? lastPreview,
    List<A2AMessageItem>? messages,
  }) {
    return A2AThreadItem(
      threadId: threadId,
      peerAddress: peerAddress,
      peerAlias: peerAlias,
      peerAssistantName: peerAssistantName,
      unreadCount: unreadCount ?? this.unreadCount,
      messageCount: messageCount ?? this.messageCount,
      lastAt: lastAt ?? this.lastAt,
      lastPreview: lastPreview ?? this.lastPreview,
      messages: messages ?? this.messages,
    );
  }

  factory A2AThreadItem.fromJson(Map<String, dynamic> json) {
    final rawMsgs = json['messages'];
    final msgs = <A2AMessageItem>[];
    if (rawMsgs is List) {
      for (final m in rawMsgs) {
        if (m is Map) {
          msgs.add(A2AMessageItem.fromJson(_asStringMap(m)));
        }
      }
    }
    return A2AThreadItem(
      threadId: (json['thread_id'] as String?) ?? '',
      peerAddress: (json['peer_address'] as String?) ?? '',
      peerAlias: (json['peer_alias'] as String?)?.trim() ?? '',
      peerAssistantName: (json['peer_assistant_name'] as String?)?.trim() ?? '',
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      messageCount: (json['message_count'] as num?)?.toInt() ?? msgs.length,
      lastAt: (json['last_at'] as String?) ?? '',
      lastPreview: (json['last_preview'] as String?)?.trim() ?? '',
      messages: msgs,
    );
  }
}

class A2AStateOverview {
  const A2AStateOverview({
    this.configured = false,
    this.selfNode = '',
    this.unreadCount = 0,
    this.lastSyncAt = '',
    this.lastSyncError = '',
    this.slim = false,
    this.threads = const <A2AThreadItem>[],
    this.contacts = const <A2AContactItem>[],
  });

  final bool configured;
  final String selfNode;
  final int unreadCount;
  final String lastSyncAt;
  final String lastSyncError;
  final bool slim;
  final List<A2AThreadItem> threads;
  final List<A2AContactItem> contacts;

  A2AStateOverview copyWith({
    bool? configured,
    String? selfNode,
    int? unreadCount,
    String? lastSyncAt,
    String? lastSyncError,
    bool? slim,
    List<A2AThreadItem>? threads,
    List<A2AContactItem>? contacts,
  }) {
    return A2AStateOverview(
      configured: configured ?? this.configured,
      selfNode: selfNode ?? this.selfNode,
      unreadCount: unreadCount ?? this.unreadCount,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastSyncError: lastSyncError ?? this.lastSyncError,
      slim: slim ?? this.slim,
      threads: threads ?? this.threads,
      contacts: contacts ?? this.contacts,
    );
  }

  factory A2AStateOverview.fromJson(Map<String, dynamic> json) {
    final rawThreads = json['threads'];
    final threads = <A2AThreadItem>[];
    if (rawThreads is List) {
      for (final t in rawThreads) {
        if (t is Map) {
          threads.add(A2AThreadItem.fromJson(_asStringMap(t)));
        }
      }
    }
    final rawContacts = json['contacts'];
    final contacts = <A2AContactItem>[];
    if (rawContacts is List) {
      for (final c in rawContacts) {
        if (c is Map) {
          final parsed = A2AContactItem.fromJson(_asStringMap(c));
          if (parsed.key.isNotEmpty) contacts.add(parsed);
        }
      }
    } else if (rawContacts is Map) {
      rawContacts.forEach((k, v) {
        if (v is Map) {
          final m = _asStringMap(v);
          m.putIfAbsent('key', () => k.toString());
          final parsed = A2AContactItem.fromJson(m);
          if (parsed.key.isNotEmpty) contacts.add(parsed);
        }
      });
    }
    return A2AStateOverview(
      configured: json['configured'] == true,
      selfNode: (json['self_node'] as String?)?.trim() ?? '',
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      lastSyncAt: (json['last_sync_at'] as String?) ?? '',
      lastSyncError: (json['last_sync_error'] as String?)?.trim() ?? '',
      slim: json['slim'] == true,
      threads: threads,
      contacts: contacts,
    );
  }
}

class A2AInboundNotice {
  const A2AInboundNotice({
    required this.id,
    this.threadId = '',
    this.peerName = '外部节点',
    this.preview = '',
  });

  final String id;
  final String threadId;
  final String peerName;
  final String preview;

  factory A2AInboundNotice.fromJson(Map<String, dynamic> json) {
    return A2AInboundNotice(
      id: (json['id'] as String?)?.trim() ?? '',
      threadId: (json['thread_id'] as String?)?.trim() ?? '',
      peerName: ((json['peer_name'] as String?)?.trim().isNotEmpty == true)
          ? (json['peer_name'] as String).trim()
          : '外部节点',
      preview: (json['preview'] as String?)?.trim() ?? '',
    );
  }
}

/// `/api/a2a/state?summary_only=1` 轻量摘要响应（仅未读计数与最近入站提醒，省流量低耗电）。
class A2ASummaryOverview {
  const A2ASummaryOverview({
    this.configured = false,
    this.unreadCount = 0,
    this.lastSyncAt = '',
    this.recentInbound = const <A2AInboundNotice>[],
  });

  final bool configured;
  final int unreadCount;
  final String lastSyncAt;
  final List<A2AInboundNotice> recentInbound;

  factory A2ASummaryOverview.fromJson(Map<String, dynamic> json) {
    final rawInbound = json['recent_inbound'];
    final notices = <A2AInboundNotice>[];
    if (rawInbound is List) {
      for (final item in rawInbound) {
        if (item is Map) {
          final parsed = A2AInboundNotice.fromJson(_asStringMap(item));
          if (parsed.id.isNotEmpty) notices.add(parsed);
        }
      }
    }
    return A2ASummaryOverview(
      configured: json['configured'] == true,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      lastSyncAt: (json['last_sync_at'] as String?) ?? '',
      recentInbound: notices,
    );
  }
}

/// 电脑节点 `/api/plugins` 返回的已安装插件记录。
class PluginRecord {
  const PluginRecord({
    required this.id,
    required this.name,
    this.version = '',
    this.author = '',
    this.description = '',
    this.homepage = '',
    this.uiTarget = 'all',
    this.enabled = false,
    this.hasFrontend = false,
    this.hasBackend = false,
    this.backendLoaded = false,
    this.hasAssistant = false,
    this.assistantSummary = '',
    this.backendError = '',
    this.manifestError = '',
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final String homepage;
  final String uiTarget;
  final bool enabled;
  final bool hasFrontend;
  final bool hasBackend;
  final bool backendLoaded;
  final bool hasAssistant;
  final String assistantSummary;
  final String backendError;
  final String manifestError;

  bool get hasNativeMobileSupport =>
      id == 'dafeiyu-pet' || id == 'token-receipt';

  /// 是否属于电脑宽屏专属 UI 插件（对齐上游 `ui_target == "desktop_only"`）。
  bool get isDesktopOnly =>
      uiTarget == 'desktop_only' || id == 'code-workspace';

  /// 是否适合通过单插件独立视图（`?plugin_only=<id>`）在手机端全屏打开。
  bool get supportsStandaloneView => enabled && hasFrontend && !isDesktopOnly;

  /// 是否为纯后端/助理技能类插件（无前端界面，可直接找常驻助理调用）。
  bool get isAssistantOnly => enabled && !hasFrontend && hasAssistant;

  factory PluginRecord.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final name = (json['name'] as String?)?.trim() ?? '';
    final rawTarget = (json['ui_target'] as String?)?.trim().toLowerCase() ?? '';
    return PluginRecord(
      id: id,
      name: name.isNotEmpty ? name : id,
      version: (json['version'] as String?)?.trim() ?? '',
      author: (json['author'] as String?)?.trim() ?? '',
      description: (json['description'] as String?)?.trim() ?? '',
      homepage: (json['homepage'] as String?)?.trim() ?? '',
      uiTarget: rawTarget == 'desktop_only' ? 'desktop_only' : 'all',
      enabled: json['enabled'] == true,
      hasFrontend: json['has_frontend'] == true,
      hasBackend: json['has_backend'] == true,
      backendLoaded: json['backend_loaded'] == true,
      hasAssistant: json['has_assistant'] == true,
      assistantSummary: (json['assistant_summary'] as String?)?.trim() ?? '',
      backendError: (json['backend_error'] as String?)?.trim() ?? '',
      manifestError: (json['manifest_error'] as String?)?.trim() ?? '',
    );
  }
}

List<CatalogOption> _parseCatalog(dynamic raw) {
  final list = <CatalogOption>[];
  if (raw is List) {
    for (final e in raw) {
      if (e is Map) {
        final opt = CatalogOption.fromJson(_asStringMap(e));
        if (opt.id.isNotEmpty) list.add(opt);
      } else if (e is String && e.trim().isNotEmpty) {
        list.add(CatalogOption(id: e.trim(), label: e.trim()));
      }
    }
  }
  return list;
}

Map<String, dynamic> _asStringMap(Map raw) {
  return raw.map((k, v) => MapEntry(k.toString(), v));
}
