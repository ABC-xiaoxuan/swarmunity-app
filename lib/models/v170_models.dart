/// v1.17.0 新增上游对齐数据模型：
/// 1. 多引擎设置与 OpenCode 自定义厂商
/// 2. 会话交接任务（Handoff Job）
/// 3. 电脑端服务端更新（OTA）、预约排空重启（Drain）与膨胀会话瘦身
/// 4. 定时提醒与周期巡检（Routines）及任务完成监听（Watchers）
/// 5. 跨节点站内信个人名片、存储空间统计、保留策略与清理结果
library;

Map<String, dynamic> _asMap(dynamic raw) {
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  return <String, dynamic>{};
}

List<String> _asStringList(dynamic raw) {
  final out = <String>[];
  if (raw is List) {
    for (final e in raw) {
      final s = e?.toString().trim() ?? '';
      if (s.isNotEmpty) out.add(s);
    }
  }
  return out;
}

// ── 1. 多引擎设置与 OpenCode 自定义接口商 ────────────────────────────────

class EngineDiagnosticItem {
  const EngineDiagnosticItem({
    required this.id,
    this.protocol = 'acp',
    this.enabled = true,
    this.installed = false,
    this.alive = false,
    this.pid,
    this.binaryPath = '',
    this.version = '',
    this.error = '',
    this.totalSessions = 0,
    this.activeSessions = 0,
    this.runningSessions = 0,
    this.modelsCount = 0,
  });

  final String id;
  final String protocol;
  final bool enabled;
  final bool installed;
  final bool alive;
  final int? pid;
  final String binaryPath;
  final String version;
  final String error;
  final int totalSessions;
  final int activeSessions;
  final int runningSessions;
  final int modelsCount;

  factory EngineDiagnosticItem.fromJson(String id, Map<String, dynamic> json) {
    return EngineDiagnosticItem(
      id: id,
      protocol: (json['protocol'] as String?)?.trim() ?? 'acp',
      enabled: json['enabled'] != false,
      installed: json['installed'] == true,
      alive: json['alive'] == true,
      pid: (json['pid'] as num?)?.toInt(),
      binaryPath: (json['binary_path'] as String?)?.trim() ?? '',
      version: (json['version'] as String?)?.trim() ?? '',
      error: (json['error'] as String?)?.trim() ?? '',
      totalSessions: (json['total_sessions'] as num?)?.toInt() ?? 0,
      activeSessions: (json['active_sessions'] as num?)?.toInt() ?? 0,
      runningSessions: (json['running_sessions'] as num?)?.toInt() ?? 0,
      modelsCount: (json['models_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class EngineSettingsOverview {
  const EngineSettingsOverview({
    this.engines = const <String, Map<String, dynamic>>{},
    this.diagnostics = const <String, EngineDiagnosticItem>{},
  });

  final Map<String, Map<String, dynamic>> engines;
  final Map<String, EngineDiagnosticItem> diagnostics;

  List<String> get orderedEngineIds {
    const preferred = <String>[
      'agy',
      'codex',
      'claude',
      'opencode',
      'gemini',
      'qwen',
      'kiro',
    ];
    final keys = <String>{...engines.keys, ...diagnostics.keys};
    final out = <String>[];
    for (final k in preferred) {
      if (keys.contains(k)) out.add(k);
    }
    final rest = keys.where((k) => !out.contains(k)).toList()..sort();
    out.addAll(rest);
    return out;
  }

  bool isEnabled(String id) {
    final cfg = engines[id];
    if (cfg != null && cfg['enabled'] is bool) return cfg['enabled'] as bool;
    return diagnostics[id]?.enabled ?? true;
  }

  factory EngineSettingsOverview.fromJson(Map<String, dynamic> json) {
    final rawEngines = _asMap(json['engines']);
    final enginesMap = <String, Map<String, dynamic>>{};
    rawEngines.forEach((k, v) {
      if (v is Map) enginesMap[k] = _asMap(v);
    });

    final rawDiag = _asMap(json['diagnostics']);
    final diagMap = <String, EngineDiagnosticItem>{};
    rawDiag.forEach((k, v) {
      if (v is Map) {
        diagMap[k] = EngineDiagnosticItem.fromJson(k, _asMap(v));
      }
    });

    return EngineSettingsOverview(
      engines: enginesMap,
      diagnostics: diagMap,
    );
  }
}

class OpenCodeProviderPreset {
  const OpenCodeProviderPreset({
    required this.id,
    required this.name,
    this.baseUrl = '',
    this.defaultModels = const <String>[],
    this.requiresApiKey = true,
    this.descZh = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final List<String> defaultModels;
  final bool requiresApiKey;
  final String descZh;

  factory OpenCodeProviderPreset.fromJson(Map<String, dynamic> json) {
    return OpenCodeProviderPreset(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      baseUrl: (json['base_url'] as String?)?.trim() ?? '',
      defaultModels: _asStringList(json['default_models'] ?? json['models']),
      requiresApiKey: json['requires_api_key'] != false,
      descZh: (json['desc_zh'] as String?)?.trim() ??
          (json['description'] as String?)?.trim() ??
          '',
    );
  }
}

class OpenCodeProviderItem {
  const OpenCodeProviderItem({
    required this.id,
    required this.name,
    this.presetId = 'custom',
    this.baseUrl = '',
    this.models = const <String>[],
    this.enabled = true,
    this.requiresApiKey = false,
    this.hasKey = false,
    this.maskedKey = '',
    this.updatedAt = '',
  });

  final String id;
  final String name;
  final String presetId;
  final String baseUrl;
  final List<String> models;
  final bool enabled;
  final bool requiresApiKey;
  final bool hasKey;
  final String maskedKey;
  final String updatedAt;

  factory OpenCodeProviderItem.fromJson(Map<String, dynamic> json) {
    return OpenCodeProviderItem(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      presetId: (json['preset_id'] as String?)?.trim() ?? 'custom',
      baseUrl: (json['base_url'] as String?)?.trim() ?? '',
      models: _asStringList(json['models']),
      enabled: json['enabled'] != false,
      requiresApiKey: json['requires_api_key'] == true,
      hasKey: json['has_key'] == true,
      maskedKey: (json['masked_key'] as String?)?.trim() ?? '',
      updatedAt: (json['updated_at'] as String?)?.trim() ?? '',
    );
  }
}

class OpenCodeProvidersOverview {
  const OpenCodeProvidersOverview({
    this.presets = const <OpenCodeProviderPreset>[],
    this.providers = const <OpenCodeProviderItem>[],
    this.opencodeInstalled = false,
    this.opencodeEnabled = true,
  });

  final List<OpenCodeProviderPreset> presets;
  final List<OpenCodeProviderItem> providers;
  final bool opencodeInstalled;
  final bool opencodeEnabled;

  factory OpenCodeProvidersOverview.fromJson(Map<String, dynamic> json) {
    final presets = <OpenCodeProviderPreset>[];
    if (json['presets'] is List) {
      for (final e in json['presets'] as List) {
        if (e is Map) {
          final parsed = OpenCodeProviderPreset.fromJson(_asMap(e));
          if (parsed.id.isNotEmpty) presets.add(parsed);
        }
      }
    }
    final providers = <OpenCodeProviderItem>[];
    if (json['providers'] is List) {
      for (final e in json['providers'] as List) {
        if (e is Map) {
          final parsed = OpenCodeProviderItem.fromJson(_asMap(e));
          if (parsed.id.isNotEmpty) providers.add(parsed);
        }
      }
    }
    return OpenCodeProvidersOverview(
      presets: presets,
      providers: providers,
      opencodeInstalled: json['opencode_installed'] == true,
      opencodeEnabled: json['opencode_enabled'] != false,
    );
  }
}

class OpenCodeProviderTestResult {
  const OpenCodeProviderTestResult({
    required this.ok,
    this.message = '',
    this.models = const <String>[],
    this.latencyMs = 0,
  });

  final bool ok;
  final String message;
  final List<String> models;
  final int latencyMs;

  factory OpenCodeProviderTestResult.fromJson(Map<String, dynamic> json) {
    return OpenCodeProviderTestResult(
      ok: json['ok'] == true,
      message: (json['message'] as String?)?.trim() ??
          (json['error'] as String?)?.trim() ??
          '',
      models: _asStringList(json['models']),
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

// ── 2. 会话交接任务（Handoff Job） ────────────────────────────────────────

class HandoffJobState {
  const HandoffJobState({
    required this.jobId,
    this.status = 'running',
    this.stage = '',
    this.message = '',
    this.error = '',
    this.sourceWorkId = '',
    this.newWorkId = '',
    this.newTitle = '',
    this.targetEngine = '',
  });

  final String jobId;
  final String status; // running | done | failed
  final String stage;
  final String message;
  final String error;
  final String sourceWorkId;
  final String newWorkId;
  final String newTitle;
  final String targetEngine;

  bool get isRunning => status == 'running' || status == 'pending';
  bool get isDone => status == 'done' || status == 'completed';
  bool get isFailed => status == 'failed' || status == 'error';

  factory HandoffJobState.fromJson(Map<String, dynamic> json) {
    final map = json['job'] is Map ? _asMap(json['job']) : json;
    return HandoffJobState(
      jobId: (map['job_id'] as String?)?.trim() ??
          (map['id'] as String?)?.trim() ??
          '',
      status: (map['status'] as String?)?.trim() ?? 'running',
      stage: (map['stage'] as String?)?.trim() ?? '',
      message: (map['message'] as String?)?.trim() ??
          (map['detail'] as String?)?.trim() ??
          '',
      error: (map['error'] as String?)?.trim() ?? '',
      sourceWorkId: (map['source_work_id'] as String?)?.trim() ?? '',
      newWorkId: (map['new_work_id'] as String?)?.trim() ??
          (map['successor_work_id'] as String?)?.trim() ??
          '',
      newTitle: (map['new_title'] as String?)?.trim() ?? '',
      targetEngine: (map['target_engine'] as String?)?.trim() ?? '',
    );
  }
}

// ── 3. 电脑端服务维护（OTA 更新 / 预约排空重启 / 膨胀会话瘦身） ───────────

class ServerUpdateStatus {
  const ServerUpdateStatus({
    this.configured = false,
    this.currentVersion = '',
    this.currentCommit = '',
    this.remoteVersion = '',
    this.remoteNotes = '',
    this.updateAvailable = false,
    this.updating = false,
    this.daemonRestartRequired = false,
    this.lastCheckedAt = '',
    this.lastError = '',
    this.lastResult = '',
  });

  final bool configured;
  final String currentVersion;
  final String currentCommit;
  final String remoteVersion;
  final String remoteNotes;
  final bool updateAvailable;
  final bool updating;
  final bool daemonRestartRequired;
  final String lastCheckedAt;
  final String lastError;
  final String lastResult;

  factory ServerUpdateStatus.fromJson(Map<String, dynamic> json) {
    final cur = _asMap(json['current']);
    final rem = _asMap(json['remote']);
    return ServerUpdateStatus(
      configured: json['configured'] == true,
      currentVersion: (cur['version'] as String?)?.trim() ?? '',
      currentCommit: (cur['commit'] as String?)?.trim() ??
          (cur['git_sha'] as String?)?.trim() ??
          '',
      remoteVersion: (rem['version'] as String?)?.trim() ?? '',
      remoteNotes: (rem['notes'] as String?)?.trim() ??
          (rem['summary'] as String?)?.trim() ??
          '',
      updateAvailable: json['update_available'] == true,
      updating: json['updating'] == true,
      daemonRestartRequired: json['daemon_restart_required'] == true,
      lastCheckedAt: (json['last_checked_at'] as String?)?.trim() ?? '',
      lastError: (json['last_error'] as String?)?.trim() ?? '',
      lastResult: (json['last_result'] as String?)?.trim() ?? '',
    );
  }
}

class DaemonDrainState {
  const DaemonDrainState({
    this.armed = false,
    this.phase = 'idle',
    this.quietWindowSec = 12,
    this.idleElapsedSec = 0,
    this.busyCount = 0,
    this.busyTitles = const <String>[],
    this.queuedCount = 0,
    this.lastCompletedAt = '',
    this.lastResult = '',
    this.lastError = '',
  });

  final bool armed;
  final String phase; // idle | waiting | countdown | restarting
  final double quietWindowSec;
  final double idleElapsedSec;
  final int busyCount;
  final List<String> busyTitles;
  final int queuedCount;
  final String lastCompletedAt;
  final String lastResult;
  final String lastError;

  bool get isRestarting => phase == 'restarting';
  bool get isCountdown => phase == 'countdown';
  bool get isActive => armed || isRestarting;

  int get remainingCountdownSec {
    final rem = (quietWindowSec - idleElapsedSec).ceil();
    return rem < 1 ? 1 : rem;
  }

  factory DaemonDrainState.fromJson(Map<String, dynamic> json) {
    final map = json['drain'] is Map ? _asMap(json['drain']) : json;
    return DaemonDrainState(
      armed: map['armed'] == true,
      phase: (map['phase'] as String?)?.trim() ?? 'idle',
      quietWindowSec: (map['quiet_window_sec'] as num?)?.toDouble() ?? 12.0,
      idleElapsedSec: (map['idle_elapsed_sec'] as num?)?.toDouble() ?? 0.0,
      busyCount: (map['busy_count'] as num?)?.toInt() ?? 0,
      busyTitles: _asStringList(map['busy_titles']),
      queuedCount: (map['queued_count'] as num?)?.toInt() ?? 0,
      lastCompletedAt: (map['last_completed_at'] as String?)?.trim() ?? '',
      lastResult: (map['last_result'] as String?)?.trim() ?? '',
      lastError: (map['last_error'] as String?)?.trim() ?? '',
    );
  }
}

class BloatedSessionItem {
  const BloatedSessionItem({
    required this.workId,
    required this.title,
    this.project = '',
    this.sourceType = 'agy',
    this.running = false,
    this.sessionSizeMb = 0,
    this.mediaSizeMb = 0,
    this.messageCount = 0,
    this.usedTokens = 0,
    this.action = 'compact',
    this.reason = '',
  });

  final String workId;
  final String title;
  final String project;
  final String sourceType;
  final bool running;
  final double sessionSizeMb;
  final double mediaSizeMb;
  final int messageCount;
  final int usedTokens;
  final String action; // handoff | compact
  final String reason;

  factory BloatedSessionItem.fromJson(Map<String, dynamic> json) {
    return BloatedSessionItem(
      workId: (json['work_id'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '未命名会话',
      project: (json['project'] as String?)?.trim() ?? '',
      sourceType: (json['source_type'] as String?)?.trim() ?? 'agy',
      running: json['running'] == true,
      sessionSizeMb: (json['session_size_mb'] as num?)?.toDouble() ?? 0,
      mediaSizeMb: (json['media_size_mb'] as num?)?.toDouble() ?? 0,
      messageCount: (json['message_count'] as num?)?.toInt() ?? 0,
      usedTokens: (json['used_tokens'] as num?)?.toInt() ?? 0,
      action: (json['action'] as String?)?.trim() ?? 'compact',
      reason: (json['reason'] as String?)?.trim() ?? '',
    );
  }
}

class BloatedScanReport {
  const BloatedScanReport({
    this.scanned = 0,
    this.handoffCandidates = const <BloatedSessionItem>[],
    this.compactCandidates = const <BloatedSessionItem>[],
  });

  final int scanned;
  final List<BloatedSessionItem> handoffCandidates;
  final List<BloatedSessionItem> compactCandidates;

  int get totalCandidates =>
      handoffCandidates.length + compactCandidates.length;

  factory BloatedScanReport.fromJson(Map<String, dynamic> json) {
    final handoffs = <BloatedSessionItem>[];
    if (json['handoff_candidates'] is List) {
      for (final e in json['handoff_candidates'] as List) {
        if (e is Map) {
          final parsed = BloatedSessionItem.fromJson(_asMap(e));
          if (parsed.workId.isNotEmpty) handoffs.add(parsed);
        }
      }
    }
    final compacts = <BloatedSessionItem>[];
    if (json['compact_candidates'] is List) {
      for (final e in json['compact_candidates'] as List) {
        if (e is Map) {
          final parsed = BloatedSessionItem.fromJson(_asMap(e));
          if (parsed.workId.isNotEmpty) compacts.add(parsed);
        }
      }
    }
    return BloatedScanReport(
      scanned: (json['scanned'] as num?)?.toInt() ?? 0,
      handoffCandidates: handoffs,
      compactCandidates: compacts,
    );
  }
}

class BatchCompactJobState {
  const BatchCompactJobState({
    required this.batchId,
    this.status = 'running',
    this.total = 0,
    this.completed = 0,
    this.succeeded = 0,
    this.failed = 0,
    this.currentTitle = '',
    this.error = '',
  });

  final String batchId;
  final String status;
  final int total;
  final int completed;
  final int succeeded;
  final int failed;
  final String currentTitle;
  final String error;

  bool get isRunning => status == 'running' || status == 'pending';

  factory BatchCompactJobState.fromJson(Map<String, dynamic> json) {
    final map = json['batch'] is Map ? _asMap(json['batch']) : json;
    return BatchCompactJobState(
      batchId: (map['batch_id'] as String?)?.trim() ??
          (map['id'] as String?)?.trim() ??
          '',
      status: (map['status'] as String?)?.trim() ?? 'running',
      total: (map['total'] as num?)?.toInt() ?? 0,
      completed: (map['completed'] as num?)?.toInt() ?? 0,
      succeeded: (map['succeeded'] as num?)?.toInt() ?? 0,
      failed: (map['failed'] as num?)?.toInt() ?? 0,
      currentTitle: (map['current_title'] as String?)?.trim() ?? '',
      error: (map['error'] as String?)?.trim() ?? '',
    );
  }
}

// ── 4. 定时提醒（Routines）与任务完成监听（Watchers） ─────────────────────

class RoutineItem {
  const RoutineItem({
    required this.id,
    this.kind = 'once',
    this.title = '',
    this.text = '',
    this.actionMode = 'notify',
    this.scheduleType = '',
    this.timeOfDay = '',
    this.intervalMinutes = 0,
    this.enabled = true,
    this.status = 'scheduled',
    this.nextRunLocal = '',
    this.lastRunLocal = '',
    this.runCount = 0,
  });

  final String id;
  final String kind; // once | recurring
  final String title;
  final String text;
  final String actionMode; // notify | assistant_prompt
  final String scheduleType; // daily | weekdays | interval
  final String timeOfDay;
  final int intervalMinutes;
  final bool enabled;
  final String status; // scheduled | paused | completed | expired
  final String nextRunLocal;
  final String lastRunLocal;
  final int runCount;

  String get displayTitle =>
      title.isNotEmpty ? title : (text.length > 26 ? '${text.substring(0, 26)}…' : text);

  String get scheduleSummary {
    if (kind == 'once') {
      return nextRunLocal.isNotEmpty ? '单次 · $nextRunLocal' : '单次提醒';
    }
    return switch (scheduleType) {
      'daily' => '每天 $timeOfDay',
      'weekdays' => '工作日 $timeOfDay',
      'interval' => '每 $intervalMinutes 分钟',
      _ => scheduleType.isNotEmpty ? scheduleType : '周期提醒',
    };
  }

  factory RoutineItem.fromJson(Map<String, dynamic> json) {
    return RoutineItem(
      id: (json['id'] as String?)?.trim() ?? '',
      kind: (json['kind'] as String?)?.trim() ?? 'once',
      title: (json['title'] as String?)?.trim() ?? '',
      text: (json['text'] as String?)?.trim() ?? '',
      actionMode: (json['action_mode'] as String?)?.trim() ?? 'notify',
      scheduleType: (json['schedule_type'] as String?)?.trim() ?? '',
      timeOfDay: (json['time_of_day'] as String?)?.trim() ?? '',
      intervalMinutes: (json['interval_minutes'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] != false,
      status: (json['status'] as String?)?.trim() ?? 'scheduled',
      nextRunLocal: (json['next_run_local'] as String?)?.trim() ??
          (json['next_run_at'] as String?)?.trim() ??
          '',
      lastRunLocal: (json['last_run_local'] as String?)?.trim() ??
          (json['last_run_at'] as String?)?.trim() ??
          '',
      runCount: (json['run_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class RoutineHistoryItem {
  const RoutineHistoryItem({
    this.title = '',
    this.text = '',
    this.triggeredLocal = '',
    this.ok = true,
    this.error = '',
  });

  final String title;
  final String text;
  final String triggeredLocal;
  final bool ok;
  final String error;

  factory RoutineHistoryItem.fromJson(Map<String, dynamic> json) {
    return RoutineHistoryItem(
      title: (json['title'] as String?)?.trim() ?? '',
      text: (json['text'] as String?)?.trim() ?? '',
      triggeredLocal: (json['triggered_local'] as String?)?.trim() ??
          (json['triggered_at'] as String?)?.trim() ??
          '',
      ok: json['ok'] != false,
      error: (json['error'] as String?)?.trim() ?? '',
    );
  }
}

class RoutinesState {
  const RoutinesState({
    this.pausedAll = false,
    this.activeCount = 0,
    this.routines = const <RoutineItem>[],
    this.history = const <RoutineHistoryItem>[],
  });

  final bool pausedAll;
  final int activeCount;
  final List<RoutineItem> routines;
  final List<RoutineHistoryItem> history;

  factory RoutinesState.fromJson(Map<String, dynamic> json) {
    final items = <RoutineItem>[];
    if (json['routines'] is List) {
      for (final e in json['routines'] as List) {
        if (e is Map) {
          final parsed = RoutineItem.fromJson(_asMap(e));
          if (parsed.id.isNotEmpty) items.add(parsed);
        }
      }
    }
    final hist = <RoutineHistoryItem>[];
    if (json['history'] is List) {
      for (final e in json['history'] as List) {
        if (e is Map) hist.add(RoutineHistoryItem.fromJson(_asMap(e)));
      }
    }
    return RoutinesState(
      pausedAll: json['paused_all'] == true,
      activeCount: (json['active_count'] as num?)?.toInt() ??
          items.where((r) => r.enabled && r.status == 'scheduled').length,
      routines: items,
      history: hist,
    );
  }
}

class WatcherItem {
  const WatcherItem({
    required this.id,
    this.sourceWorkId = '',
    this.sourceTitle = '',
    this.targetWorkId = '',
    this.targetTitle = '',
    this.notifyAssistant = false,
    this.prompt = '',
    this.note = '',
    this.status = 'watching',
    this.createdAt = '',
  });

  final String id;
  final String sourceWorkId;
  final String sourceTitle;
  final String targetWorkId;
  final String targetTitle;
  final bool notifyAssistant;
  final String prompt;
  final String note;
  final String status;
  final String createdAt;

  String get displaySource =>
      sourceTitle.isNotEmpty ? sourceTitle : (sourceWorkId.length > 8 ? sourceWorkId.substring(0, 8) : sourceWorkId);

  String get actionSummary {
    if (notifyAssistant) return '完成后唤醒助理';
    if (targetWorkId.isNotEmpty) {
      final tgt = targetTitle.isNotEmpty
          ? targetTitle
          : (targetWorkId.length > 8 ? targetWorkId.substring(0, 8) : targetWorkId);
      return '完成后转交「$tgt」';
    }
    return note.isNotEmpty ? note : '完成后通知';
  }

  factory WatcherItem.fromJson(Map<String, dynamic> json) {
    return WatcherItem(
      id: (json['id'] as String?)?.trim() ??
          (json['watcher_id'] as String?)?.trim() ??
          '',
      sourceWorkId: (json['source_work_id'] as String?)?.trim() ?? '',
      sourceTitle: (json['source_title'] as String?)?.trim() ?? '',
      targetWorkId: (json['target_work_id'] as String?)?.trim() ?? '',
      targetTitle: (json['target_title'] as String?)?.trim() ?? '',
      notifyAssistant: json['notify_assistant'] == true,
      prompt: (json['prompt'] as String?)?.trim() ?? '',
      note: (json['note'] as String?)?.trim() ?? '',
      status: (json['status'] as String?)?.trim() ?? 'watching',
      createdAt: (json['created_at'] as String?)?.trim() ?? '',
    );
  }
}

// ── 5. 站内信个人名片、存储统计与清理结果 ────────────────────────────────

class A2AProfileInfo {
  const A2AProfileInfo({
    this.displayName = '',
    this.bio = '',
    this.hasAvatar = false,
    this.avatarUrl = '',
    this.avatarSize = 0,
    this.updatedAt = '',
    this.ready = false,
  });

  final String displayName;
  final String bio;
  final bool hasAvatar;
  final String avatarUrl;
  final int avatarSize;
  final String updatedAt;
  final bool ready;

  factory A2AProfileInfo.fromJson(Map<String, dynamic> json) {
    final map = json['profile'] is Map ? _asMap(json['profile']) : json;
    return A2AProfileInfo(
      displayName: (map['display_name'] as String?)?.trim() ?? '',
      bio: (map['bio'] as String?)?.trim() ?? '',
      hasAvatar: map['has_avatar'] == true,
      avatarUrl: (map['avatar_url'] as String?)?.trim() ?? '',
      avatarSize: (map['avatar_size'] as num?)?.toInt() ?? 0,
      updatedAt: (map['updated_at'] as String?)?.trim() ?? '',
      ready: map['ready'] == true,
    );
  }
}

class A2AStorageStats {
  const A2AStorageStats({
    this.messageCount = 0,
    this.maxMessages = 0,
    this.threadCount = 0,
    this.unreadCount = 0,
    this.protectedCount = 0,
    this.activityCount = 0,
    this.storeBytes = 0,
    this.attachmentFiles = 0,
    this.attachmentBytes = 0,
    this.orphanAttachmentFiles = 0,
    this.orphanAttachmentBytes = 0,
    this.totalBytes = 0,
    this.autoCleanupDays = 30,
    this.attachmentRetentionDays = 0,
  });

  final int messageCount;
  final int maxMessages;
  final int threadCount;
  final int unreadCount;
  final int protectedCount;
  final int activityCount;
  final int storeBytes;
  final int attachmentFiles;
  final int attachmentBytes;
  final int orphanAttachmentFiles;
  final int orphanAttachmentBytes;
  final int totalBytes;
  final int autoCleanupDays;
  final int attachmentRetentionDays;

  factory A2AStorageStats.fromJson(Map<String, dynamic> json) {
    final ret = _asMap(json['retention']);
    return A2AStorageStats(
      messageCount: (json['message_count'] as num?)?.toInt() ?? 0,
      maxMessages: (json['max_messages'] as num?)?.toInt() ?? 0,
      threadCount: (json['thread_count'] as num?)?.toInt() ?? 0,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      protectedCount: (json['protected_count'] as num?)?.toInt() ?? 0,
      activityCount: (json['activity_count'] as num?)?.toInt() ?? 0,
      storeBytes: (json['store_bytes'] as num?)?.toInt() ?? 0,
      attachmentFiles: (json['attachment_files'] as num?)?.toInt() ?? 0,
      attachmentBytes: (json['attachment_bytes'] as num?)?.toInt() ?? 0,
      orphanAttachmentFiles:
          (json['orphan_attachment_files'] as num?)?.toInt() ?? 0,
      orphanAttachmentBytes:
          (json['orphan_attachment_bytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
      autoCleanupDays: (ret['auto_cleanup_days'] as num?)?.toInt() ?? 30,
      attachmentRetentionDays:
          (ret['attachment_retention_days'] as num?)?.toInt() ?? 0,
    );
  }
}

class A2ACleanupResult {
  const A2ACleanupResult({
    this.mode = 'old_read',
    this.dryRun = false,
    this.deletedMessages = 0,
    this.deletedThreads = 0,
    this.deletedActivity = 0,
    this.freedFiles = 0,
    this.freedBytes = 0,
    this.skippedProtected = 0,
  });

  final String mode;
  final bool dryRun;
  final int deletedMessages;
  final int deletedThreads;
  final int deletedActivity;
  final int freedFiles;
  final int freedBytes;
  final int skippedProtected;

  factory A2ACleanupResult.fromJson(Map<String, dynamic> json) {
    return A2ACleanupResult(
      mode: (json['mode'] as String?)?.trim() ?? 'old_read',
      dryRun: json['dry_run'] == true,
      deletedMessages: (json['deleted_messages'] as num?)?.toInt() ?? 0,
      deletedThreads: (json['deleted_threads'] as num?)?.toInt() ?? 0,
      deletedActivity: (json['deleted_activity'] as num?)?.toInt() ?? 0,
      freedFiles: (json['freed_files'] as num?)?.toInt() ?? 0,
      freedBytes: (json['freed_bytes'] as num?)?.toInt() ?? 0,
      skippedProtected: (json['skipped_protected'] as num?)?.toInt() ?? 0,
    );
  }
}
