import 'swarm_models.dart';

/// 精细多引擎额度监控模型（兼容 `token-receipt` 插件 `/quota` 与核心 `/api/usage` 降级）。
class DetailedQuotaOverview {
  const DetailedQuotaOverview({
    required this.fetchedLocal,
    required this.fromPlugin,
    required this.agy,
    required this.codex,
    required this.kiro,
    required this.summary,
  });

  final String fetchedLocal;
  final bool fromPlugin;
  final AgyQuotaSection agy;
  final CodexQuotaSection codex;
  final KiroQuotaSection kiro;
  final UsageOverview summary;

  factory DetailedQuotaOverview.fromJson(
    Map<String, dynamic> json, {
    required bool fromPlugin,
  }) {
    final agyMap = _asMap(json['agy']);
    final codexMap = _asMap(json['codex']);
    final kiroMap = _asMap(json['kiro']);
    return DetailedQuotaOverview(
      fetchedLocal: _asString(json['fetched_local']),
      fromPlugin: fromPlugin,
      agy: AgyQuotaSection.fromJson(agyMap),
      codex: CodexQuotaSection.fromJson(codexMap),
      kiro: KiroQuotaSection.fromJson(kiroMap),
      summary: UsageOverview.fromJson(json),
    );
  }
}

class AgyQuotaSection {
  const AgyQuotaSection({
    required this.ok,
    required this.error,
    required this.groups,
  });

  final bool ok;
  final String error;
  final List<AgyQuotaGroup> groups;

  factory AgyQuotaSection.fromJson(Map<String, dynamic> json) {
    final rawGroups = json['groups'];
    final groups = <AgyQuotaGroup>[];
    if (rawGroups is List) {
      for (final g in rawGroups) {
        if (g is Map) {
          groups.add(AgyQuotaGroup.fromJson(_asMap(g)));
        }
      }
    }
    return AgyQuotaSection(
      ok: json['ok'] == true,
      error: _asString(json['error']),
      groups: groups,
    );
  }
}

class AgyQuotaGroup {
  const AgyQuotaGroup({
    required this.name,
    required this.shortName,
    required this.description,
    required this.buckets,
  });

  final String name;
  final String shortName;
  final String description;
  final List<AgyQuotaBucket> buckets;

  String get displayName => shortName.isNotEmpty ? shortName : name;

  factory AgyQuotaGroup.fromJson(Map<String, dynamic> json) {
    final rawBuckets = json['buckets'];
    final buckets = <AgyQuotaBucket>[];
    if (rawBuckets is List) {
      for (final b in rawBuckets) {
        if (b is Map) {
          buckets.add(AgyQuotaBucket.fromJson(_asMap(b)));
        }
      }
    }
    return AgyQuotaGroup(
      name: _asString(json['name']),
      shortName: _asString(json['short_name']),
      description: _asString(json['description']),
      buckets: buckets,
    );
  }
}

class AgyQuotaBucket {
  const AgyQuotaBucket({
    required this.id,
    required this.label,
    required this.window,
    required this.remainingPct,
    required this.resetIn,
  });

  final String id;
  final String label;
  final String window;
  final double remainingPct;
  final String resetIn;

  factory AgyQuotaBucket.fromJson(Map<String, dynamic> json) {
    return AgyQuotaBucket(
      id: _asString(json['id']),
      label: _asString(json['label']),
      window: _asString(json['window']),
      remainingPct: _asDouble(json['remaining_pct']) ?? 0.0,
      resetIn: _asString(json['reset_in']),
    );
  }
}

class CodexQuotaSection {
  const CodexQuotaSection({
    required this.ok,
    required this.mode,
    required this.error,
    required this.provider,
    required this.groupName,
    required this.planName,
    required this.unit,
    required this.note,
    required this.pricingNote,
    required this.windowDays,
    required this.sessionsCount,
    required this.balance,
    required this.rateMultiplier,
    required this.today,
    required this.last7d,
    required this.total,
    required this.daily,
    required this.models,
  });

  final bool ok;
  final String mode; // 'local_sessions' or gateway
  final String error;
  final String provider;
  final String groupName;
  final String planName;
  final String unit;
  final String note;
  final String pricingNote;
  final int windowDays;
  final int sessionsCount;
  final double? balance;
  final double? rateMultiplier;
  final CodexPeriodStats today;
  final CodexPeriodStats last7d;
  final CodexPeriodStats total;
  final List<CodexDailyItem> daily;
  final List<CodexModelItem> models;

  bool get isLocalFallback => ok && mode == 'local_sessions';

  factory CodexQuotaSection.fromJson(Map<String, dynamic> json) {
    final daily = <CodexDailyItem>[];
    if (json['daily'] is List) {
      for (final d in json['daily'] as List) {
        if (d is Map) daily.add(CodexDailyItem.fromJson(_asMap(d)));
      }
    }
    final models = <CodexModelItem>[];
    if (json['models'] is List) {
      for (final m in json['models'] as List) {
        if (m is Map) models.add(CodexModelItem.fromJson(_asMap(m)));
      }
    }
    return CodexQuotaSection(
      ok: json['ok'] == true,
      mode: _asString(json['mode']),
      error: _asString(json['error']),
      provider: _asString(json['provider']),
      groupName: _asString(json['group_name']),
      planName: _asString(json['plan_name']),
      unit: _asString(json['unit'], fallback: 'USD'),
      note: _asString(json['note']),
      pricingNote: _asString(json['pricing_note']),
      windowDays: _asInt(json['window_days']) ?? 14,
      sessionsCount: _asInt(json['sessions_count']) ?? 0,
      balance: _asDouble(json['balance']),
      rateMultiplier: _asDouble(json['rate_multiplier']),
      today: CodexPeriodStats.fromJson(_asMap(json['today'])),
      last7d: CodexPeriodStats.fromJson(_asMap(json['last_7d'])),
      total: CodexPeriodStats.fromJson(_asMap(json['total'])),
      daily: daily,
      models: models,
    );
  }
}

class CodexPeriodStats {
  const CodexPeriodStats({
    this.requests = 0,
    this.sessions = 0,
    this.totalTokens = 0,
    this.cacheHitPct = 0.0,
    this.estimatedCost = 0.0,
    this.actualCost = 0.0,
  });

  final int requests;
  final int sessions;
  final int totalTokens;
  final double cacheHitPct;
  final double estimatedCost;
  final double actualCost;

  factory CodexPeriodStats.fromJson(Map<String, dynamic> json) {
    return CodexPeriodStats(
      requests: _asInt(json['requests']) ?? 0,
      sessions: _asInt(json['sessions']) ?? 0,
      totalTokens: _asInt(json['total_tokens']) ?? 0,
      cacheHitPct: _asDouble(json['cache_hit_pct']) ?? 0.0,
      estimatedCost: _asDouble(json['estimated_cost']) ?? 0.0,
      actualCost: _asDouble(json['actual_cost']) ?? 0.0,
    );
  }
}

class CodexDailyItem {
  const CodexDailyItem({
    required this.date,
    required this.requests,
    required this.totalTokens,
    required this.estimatedCost,
    required this.actualCost,
  });

  final String date;
  final int requests;
  final int totalTokens;
  final double estimatedCost;
  final double actualCost;

  factory CodexDailyItem.fromJson(Map<String, dynamic> json) {
    return CodexDailyItem(
      date: _asString(json['date']),
      requests: _asInt(json['requests']) ?? 0,
      totalTokens: _asInt(json['total_tokens']) ?? 0,
      estimatedCost: _asDouble(json['estimated_cost']) ?? 0.0,
      actualCost: _asDouble(json['actual_cost']) ?? 0.0,
    );
  }
}

class CodexModelItem {
  const CodexModelItem({
    required this.model,
    required this.requests,
    required this.totalTokens,
    required this.cacheHitPct,
    required this.estimatedCost,
    required this.actualCost,
  });

  final String model;
  final int requests;
  final int totalTokens;
  final double cacheHitPct;
  final double estimatedCost;
  final double actualCost;

  factory CodexModelItem.fromJson(Map<String, dynamic> json) {
    return CodexModelItem(
      model: _asString(json['model']),
      requests: _asInt(json['requests']) ?? 0,
      totalTokens: _asInt(json['total_tokens']) ?? 0,
      cacheHitPct: _asDouble(json['cache_hit_pct']) ?? 0.0,
      estimatedCost: _asDouble(json['estimated_cost']) ?? 0.0,
      actualCost: _asDouble(json['actual_cost']) ?? 0.0,
    );
  }
}

class KiroQuotaSection {
  const KiroQuotaSection({
    required this.available,
    required this.quotaOk,
    required this.error,
    required this.planName,
    required this.accountDisplay,
    required this.billingCycleReset,
    required this.resetIn,
    required this.creditsRemaining,
    required this.creditsLimit,
    required this.creditsRemainingPct,
    required this.breakdowns,
    required this.bonusCredits,
    required this.localAvailable,
    required this.localWindowDays,
    required this.localSessionsCount,
    required this.localTodaySessions,
    required this.localTodayCredits,
    required this.localTotalTurns,
    required this.localTotalToolCalls,
    required this.localTotalCredits,
    required this.localTotalTokens,
  });

  final bool available;
  final bool quotaOk;
  final String error;
  final String planName;
  final String accountDisplay;
  final String billingCycleReset;
  final String resetIn;
  final double? creditsRemaining;
  final double? creditsLimit;
  final double? creditsRemainingPct;
  final List<KiroCreditBreakdown> breakdowns;
  final List<KiroBonusCredit> bonusCredits;
  final bool localAvailable;
  final int localWindowDays;
  final int localSessionsCount;
  final int localTodaySessions;
  final double localTodayCredits;
  final int localTotalTurns;
  final int localTotalToolCalls;
  final double localTotalCredits;
  final int localTotalTokens;

  factory KiroQuotaSection.fromJson(Map<String, dynamic> json) {
    final account = _asMap(json['account']);
    final local = _asMap(json['local_sessions']);
    final localToday = _asMap(local['today']);
    final localTotal = _asMap(local['total']);
    final breakdowns = <KiroCreditBreakdown>[];
    if (json['breakdowns'] is List) {
      for (final b in json['breakdowns'] as List) {
        if (b is Map) breakdowns.add(KiroCreditBreakdown.fromJson(_asMap(b)));
      }
    }
    final bonuses = <KiroBonusCredit>[];
    if (json['bonus_credits'] is List) {
      for (final b in json['bonus_credits'] as List) {
        if (b is Map) bonuses.add(KiroBonusCredit.fromJson(_asMap(b)));
      }
    }
    return KiroQuotaSection(
      available: json['available'] == true,
      quotaOk: json['quota_ok'] == true,
      error: _asString(json['error']),
      planName: _asString(json['plan_name']),
      accountDisplay: _asString(account['display']),
      billingCycleReset: _asString(json['billing_cycle_reset']),
      resetIn: _asString(json['reset_in']),
      creditsRemaining: _asDouble(json['credits_remaining']),
      creditsLimit: _asDouble(json['credits_limit']),
      creditsRemainingPct: _asDouble(json['credits_remaining_pct']),
      breakdowns: breakdowns,
      bonusCredits: bonuses,
      localAvailable: local['available'] == true,
      localWindowDays: _asInt(local['window_days']) ?? 14,
      localSessionsCount: _asInt(local['sessions_count']) ?? 0,
      localTodaySessions: _asInt(localToday['sessions']) ?? 0,
      localTodayCredits: _asDouble(localToday['credits']) ?? 0.0,
      localTotalTurns: _asInt(localTotal['turns']) ?? 0,
      localTotalToolCalls: _asInt(localTotal['tool_calls']) ?? 0,
      localTotalCredits: _asDouble(localTotal['credits']) ?? 0.0,
      localTotalTokens: _asInt(localTotal['total_tokens']) ?? 0,
    );
  }
}

class KiroCreditBreakdown {
  const KiroCreditBreakdown({
    required this.displayName,
    required this.used,
    required this.limit,
    required this.remaining,
    required this.remainingPct,
  });

  final String displayName;
  final double used;
  final double limit;
  final double remaining;
  final double remainingPct;

  factory KiroCreditBreakdown.fromJson(Map<String, dynamic> json) {
    return KiroCreditBreakdown(
      displayName: _asString(json['display_name'], fallback: 'Credits'),
      used: _asDouble(json['used']) ?? 0.0,
      limit: _asDouble(json['limit']) ?? 0.0,
      remaining: _asDouble(json['remaining']) ?? 0.0,
      remainingPct: _asDouble(json['remaining_pct']) ?? 100.0,
    );
  }
}

class KiroBonusCredit {
  const KiroBonusCredit({
    required this.name,
    required this.used,
    required this.total,
    required this.remaining,
    required this.remainingPct,
    required this.daysUntilExpiry,
  });

  final String name;
  final double used;
  final double total;
  final double remaining;
  final double remainingPct;
  final int? daysUntilExpiry;

  factory KiroBonusCredit.fromJson(Map<String, dynamic> json) {
    return KiroBonusCredit(
      name: _asString(json['name'], fallback: '奖励 Credits'),
      used: _asDouble(json['used']) ?? 0.0,
      total: _asDouble(json['total']) ?? 0.0,
      remaining: _asDouble(json['remaining']) ?? 0.0,
      remainingPct: _asDouble(json['remaining_pct']) ?? 100.0,
      daysUntilExpiry: _asInt(json['days_until_expiry']),
    );
  }
}

/// Token 小票数据模型（直连 `token-receipt` 插件 `/receipt`）。
class TokenReceiptData {
  const TokenReceiptData({
    required this.generatedLocal,
    required this.dateLabel,
    required this.node,
    required this.range,
    required this.rangeLabel,
    required this.engine,
    required this.receiptNo,
    required this.barcodeText,
    required this.pricingNote,
    required this.inputTokens,
    required this.cacheReadTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.cacheHitRate,
    required this.estimatedApiValueUsd,
    required this.cacheSavedUsd,
    required this.kiroCredits,
    required this.sessionsCount,
    required this.turnsCount,
    required this.toolCallsCount,
    required this.filesReadCount,
    required this.peakContextTokens,
    this.durationMinutes = 0,
    this.avgTokensPerTurn = 0,
    required this.funComparison,
    required this.asciiReceipt,
    required this.models,
  });

  final String generatedLocal;
  final String dateLabel;
  final String node;
  final String range;
  final String rangeLabel;
  final String engine;
  final String receiptNo;
  final String barcodeText;
  final String pricingNote;
  final int inputTokens;
  final int cacheReadTokens;
  final int outputTokens;
  final int totalTokens;
  final double cacheHitRate;
  final double estimatedApiValueUsd;
  final double cacheSavedUsd;
  final double kiroCredits;
  final int sessionsCount;
  final int turnsCount;
  final int toolCallsCount;
  final int filesReadCount;
  final int peakContextTokens;
  final int durationMinutes;
  final int avgTokensPerTurn;
  final String funComparison;
  final String asciiReceipt;
  final List<TokenReceiptModelRow> models;

  factory TokenReceiptData.fromJson(Map<String, dynamic> json) {
    final models = <TokenReceiptModelRow>[];
    if (json['models'] is List) {
      for (final m in json['models'] as List) {
        if (m is Map) models.add(TokenReceiptModelRow.fromJson(_asMap(m)));
      }
    }
    return TokenReceiptData(
      generatedLocal: _asString(json['generated_local']),
      dateLabel: _asString(json['date_label']),
      node: _asString(json['node']),
      range: _asString(json['range'], fallback: 'today'),
      rangeLabel: _asString(json['range_label'], fallback: '今日'),
      engine: _asString(json['engine'], fallback: 'all'),
      receiptNo: _asString(json['receipt_no']),
      barcodeText: _asString(json['barcode_text'], fallback: 'SWARMUNITY'),
      pricingNote: _asString(
        json['pricing_note'],
        fallback: '官方公开 API 列表价等价估算，非实际账单扣费',
      ),
      inputTokens: _asInt(json['input_tokens']) ?? 0,
      cacheReadTokens: _asInt(json['cache_read_tokens']) ?? 0,
      outputTokens: _asInt(json['output_tokens']) ?? 0,
      totalTokens: _asInt(json['total_tokens']) ?? 0,
      cacheHitRate: _asDouble(json['cache_hit_rate']) ?? 0.0,
      estimatedApiValueUsd: _asDouble(json['estimated_api_value_usd']) ?? 0.0,
      cacheSavedUsd: _asDouble(json['cache_saved_usd']) ?? 0.0,
      kiroCredits: _asDouble(json['kiro_credits']) ?? 0.0,
      sessionsCount: _asInt(json['sessions_count']) ?? 0,
      turnsCount: _asInt(json['turns_count']) ?? 0,
      toolCallsCount: _asInt(json['tool_calls_count']) ?? 0,
      filesReadCount: _asInt(json['files_read_count']) ?? 0,
      peakContextTokens: _asInt(json['peak_context_tokens']) ?? 0,
      durationMinutes: _asInt(json['duration_minutes']) ?? 0,
      avgTokensPerTurn: _asInt(json['avg_tokens_per_turn']) ?? 0,
      funComparison: _asString(json['fun_comparison']),
      asciiReceipt: _asString(json['ascii_receipt']),
      models: models,
    );
  }
}

class TokenReceiptModelRow {
  const TokenReceiptModelRow({
    required this.engine,
    required this.model,
    required this.label,
    required this.inputTokens,
    required this.cacheReadTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.turnsCount,
    required this.credits,
    required this.estimatedApiValueUsd,
    this.cacheHitRate = 0.0,
    this.cacheSavedUsd = 0.0,
  });

  final String engine;
  final String model;
  final String label;
  final int inputTokens;
  final int cacheReadTokens;
  final int outputTokens;
  final int totalTokens;
  final int turnsCount;
  final double credits;
  final double estimatedApiValueUsd;
  final double cacheHitRate;
  final double cacheSavedUsd;

  String get displayName => label.isNotEmpty ? label : model;

  factory TokenReceiptModelRow.fromJson(Map<String, dynamic> json) {
    return TokenReceiptModelRow(
      engine: _asString(json['engine'], fallback: 'agy'),
      model: _asString(json['model']),
      label: _asString(json['label']),
      inputTokens: _asInt(json['input_tokens']) ?? 0,
      cacheReadTokens: _asInt(json['cache_read_tokens']) ?? 0,
      outputTokens: _asInt(json['output_tokens']) ?? 0,
      totalTokens: _asInt(json['total_tokens']) ?? 0,
      turnsCount: _asInt(json['turns_count']) ?? 0,
      credits: _asDouble(json['credits']) ?? 0.0,
      estimatedApiValueUsd: _asDouble(json['estimated_api_value_usd']) ?? 0.0,
      cacheHitRate: _asDouble(json['cache_hit_rate']) ?? 0.0,
      cacheSavedUsd: _asDouble(json['cache_saved_usd']) ?? 0.0,
    );
  }
}

Map<String, dynamic> _asMap(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  return const <String, dynamic>{};
}

String _asString(dynamic raw, {String fallback = ''}) {
  if (raw == null) return fallback;
  final s = raw.toString().trim();
  return s.isEmpty ? fallback : s;
}

int? _asInt(dynamic raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.round();
  return int.tryParse(raw.toString());
}

double? _asDouble(dynamic raw) {
  if (raw == null) return null;
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  return double.tryParse(raw.toString());
}
