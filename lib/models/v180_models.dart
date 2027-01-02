/// v1.18.0 新增上游对齐数据模型：
/// 1. 长期知识记忆库（Knowledge Memory，含 stories.md 与快照回滚）
/// 2. 助理人设、品牌形象与角色包（Persona / Brand / Character Pack）
/// 3. 未托管会话只读预览（SessionPreviewData）
library;

import 'swarm_models.dart';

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

// ── 1. 长期知识记忆库（Knowledge Memory） ────────────────────────────────

class KnowledgeMemoryPageMeta {
  const KnowledgeMemoryPageMeta({
    required this.path,
    this.title = '',
    this.summary = '',
    this.scope = 'global',
    this.enabled = true,
    this.locked = false,
    this.tags = const <String>[],
    this.updatedAt = '',
    this.sizeChars = 0,
  });

  final String path;
  final String title;
  final String summary;
  final String scope;
  final bool enabled;
  final bool locked;
  final List<String> tags;
  final String updatedAt;
  final int sizeChars;

  static const Set<String> corePagePaths = <String>{
    'people.md',
    'projects.md',
    'commitments.md',
    'stories.md',
    'assistant.md',
    'profile.md',
  };

  bool get isCorePage => corePagePaths.contains(path);

  String get displayTitle => title.isNotEmpty ? title : path;

  factory KnowledgeMemoryPageMeta.fromJson(Map<String, dynamic> json) {
    return KnowledgeMemoryPageMeta(
      path: (json['path'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      summary: (json['summary'] as String?)?.trim() ?? '',
      scope: (json['scope'] as String?)?.trim() ?? 'global',
      enabled: json['enabled'] != false,
      locked: json['locked'] == true,
      tags: _asStringList(json['tags']),
      updatedAt: (json['updated_at'] as String?)?.trim() ?? '',
      sizeChars: (json['size_chars'] as num?)?.toInt() ??
          (json['chars'] as num?)?.toInt() ??
          0,
    );
  }
}

class KnowledgeMemoryPageDetail {
  const KnowledgeMemoryPageDetail({
    required this.path,
    this.title = '',
    this.summary = '',
    this.body = '',
    this.scope = 'global',
    this.enabled = true,
    this.locked = false,
    this.tags = const <String>[],
    this.updatedAt = '',
  });

  final String path;
  final String title;
  final String summary;
  final String body;
  final String scope;
  final bool enabled;
  final bool locked;
  final List<String> tags;
  final String updatedAt;

  bool get isCorePage => KnowledgeMemoryPageMeta.corePagePaths.contains(path);

  factory KnowledgeMemoryPageDetail.fromJson(Map<String, dynamic> json) {
    final map = json['page'] is Map ? _asMap(json['page']) : json;
    return KnowledgeMemoryPageDetail(
      path: (map['path'] as String?)?.trim() ?? '',
      title: (map['title'] as String?)?.trim() ?? '',
      summary: (map['summary'] as String?)?.trim() ?? '',
      body: (map['body'] as String?) ?? '',
      scope: (map['scope'] as String?)?.trim() ?? 'global',
      enabled: map['enabled'] != false,
      locked: map['locked'] == true,
      tags: _asStringList(map['tags']),
      updatedAt: (map['updated_at'] as String?)?.trim() ?? '',
    );
  }
}

class KnowledgeMemorySearchHit {
  const KnowledgeMemorySearchHit({
    required this.path,
    this.title = '',
    this.snippet = '',
    this.archived = false,
    this.score = 0,
  });

  final String path;
  final String title;
  final String snippet;
  final bool archived;
  final double score;

  factory KnowledgeMemorySearchHit.fromJson(Map<String, dynamic> json) {
    return KnowledgeMemorySearchHit(
      path: (json['path'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ??
          (json['path'] as String?)?.trim() ??
          '',
      snippet: (json['snippet'] as String?)?.trim() ??
          (json['summary'] as String?)?.trim() ??
          '',
      archived: json['archived'] == true,
      score: (json['score'] as num?)?.toDouble() ?? 0,
    );
  }
}

class KnowledgeMemorySnapshotEntry {
  const KnowledgeMemorySnapshotEntry({
    required this.id,
    this.reason = '',
    this.createdAt = '',
    this.pageCount = 0,
  });

  final String id;
  final String reason;
  final String createdAt;
  final int pageCount;

  factory KnowledgeMemorySnapshotEntry.fromJson(Map<String, dynamic> json) {
    return KnowledgeMemorySnapshotEntry(
      id: (json['id'] as String?)?.trim() ??
          (json['snap_id'] as String?)?.trim() ??
          '',
      reason: (json['reason'] as String?)?.trim() ?? '',
      createdAt: (json['created_at'] as String?)?.trim() ?? '',
      pageCount: (json['page_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class KnowledgeMemoryOverview {
  const KnowledgeMemoryOverview({
    this.version = 0,
    this.pages = const <KnowledgeMemoryPageMeta>[],
    this.archivedCount = 0,
    this.hydrating = false,
    this.lastHydratedAt = '',
    this.lastRunSummary = '',
    this.lastError = '',
    this.autoHydrate = true,
    this.hydrateIntervalHours = 12,
    this.snapshots = const <KnowledgeMemorySnapshotEntry>[],
  });

  final int version;
  final List<KnowledgeMemoryPageMeta> pages;
  final int archivedCount;
  final bool hydrating;
  final String lastHydratedAt;
  final String lastRunSummary;
  final String lastError;
  final bool autoHydrate;
  final int hydrateIntervalHours;
  final List<KnowledgeMemorySnapshotEntry> snapshots;

  factory KnowledgeMemoryOverview.fromJson(Map<String, dynamic> json) {
    final map = json['memory'] is Map ? _asMap(json['memory']) : json;
    final cfg = _asMap(map['config']);
    final pages = <KnowledgeMemoryPageMeta>[];
    if (map['pages'] is List) {
      for (final e in map['pages'] as List) {
        if (e is Map) {
          final parsed = KnowledgeMemoryPageMeta.fromJson(_asMap(e));
          if (parsed.path.isNotEmpty) pages.add(parsed);
        }
      }
    }
    final snaps = <KnowledgeMemorySnapshotEntry>[];
    if (map['snapshots'] is List) {
      for (final e in map['snapshots'] as List) {
        if (e is Map) {
          final parsed = KnowledgeMemorySnapshotEntry.fromJson(_asMap(e));
          if (parsed.id.isNotEmpty) snaps.add(parsed);
        }
      }
    }
    return KnowledgeMemoryOverview(
      version: (map['version'] as num?)?.toInt() ?? 0,
      pages: pages,
      archivedCount: (map['archived_count'] as num?)?.toInt() ?? 0,
      hydrating: map['hydrating'] == true,
      lastHydratedAt: (map['last_hydrated_at'] as String?)?.trim() ?? '',
      lastRunSummary: (map['last_run_summary'] as String?)?.trim() ?? '',
      lastError: (map['last_error'] as String?)?.trim() ?? '',
      autoHydrate: cfg['auto_hydrate'] != false,
      hydrateIntervalHours:
          (cfg['hydrate_interval_hours'] as num?)?.toInt() ?? 12,
      snapshots: snaps,
    );
  }
}

// ── 2. 助理人设与品牌形象（Persona & Brand） ─────────────────────────────

class PersonaProfile {
  const PersonaProfile({
    this.enabled = false,
    this.summary = '',
    this.addressUser = '',
    this.toneRules = const <String>[],
    this.catchphrases = const <String>[],
    this.avoidRules = const <String>[],
    this.sourceLabel = '',
    this.version = 0,
  });

  final bool enabled;
  final String summary;
  final String addressUser;
  final List<String> toneRules;
  final List<String> catchphrases;
  final List<String> avoidRules;
  final String sourceLabel;
  final int version;

  factory PersonaProfile.fromJson(Map<String, dynamic> json) {
    final map = json['persona'] is Map ? _asMap(json['persona']) : json;
    return PersonaProfile(
      enabled: map['enabled'] == true,
      summary: (map['summary'] as String?)?.trim() ?? '',
      addressUser: (map['address_user'] as String?)?.trim() ?? '',
      toneRules: _asStringList(map['tone_rules']),
      catchphrases: _asStringList(map['catchphrases']),
      avoidRules: _asStringList(map['avoid_rules']),
      sourceLabel: (map['source_label'] as String?)?.trim() ?? '',
      version: (map['version'] as num?)?.toInt() ?? 0,
    );
  }
}

// ── 3. 未托管会话只读预览 ────────────────────────────────────────────────

class SessionPreviewData {
  const SessionPreviewData({
    required this.sessionId,
    this.engine = 'agy',
    this.title = '',
    this.totalMessages = 0,
    this.messages = const <ChatMessage>[],
  });

  final String sessionId;
  final String engine;
  final String title;
  final int totalMessages;
  final List<ChatMessage> messages;

  factory SessionPreviewData.fromJson(
    String sessionId,
    Map<String, dynamic> json,
  ) {
    final rawMsgs = json['messages'];
    final msgs = <ChatMessage>[];
    if (rawMsgs is List) {
      for (final e in rawMsgs) {
        if (e is Map) {
          msgs.add(ChatMessage.fromJson(_asMap(e)));
        }
      }
    }
    return SessionPreviewData(
      sessionId: (json['session_id'] as String?)?.trim().isNotEmpty == true
          ? (json['session_id'] as String).trim()
          : sessionId,
      engine: (json['engine'] as String?)?.trim() ?? 'agy',
      title: (json['title'] as String?)?.trim() ?? '',
      totalMessages:
          (json['total_messages'] as num?)?.toInt() ?? msgs.length,
      messages: msgs,
    );
  }
}
