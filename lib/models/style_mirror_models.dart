/// 思维镜像（`/api/style`、`/api/style/reviews`、`/api/style/feedback`）完整数据模型。
class StyleMirrorState {
  const StyleMirrorState({
    required this.profile,
    required this.config,
    required this.metrics,
    required this.learning,
    required this.learnStatus,
    required this.predictingIds,
    required this.sessionDigests,
  });

  final StyleProfile profile;
  final StyleConfig config;
  final StyleMetrics metrics;
  final bool learning;
  final String learnStatus;
  final List<String> predictingIds;
  final List<StyleSessionDigest> sessionDigests;

  factory StyleMirrorState.fromJson(Map<String, dynamic> json) {
    final predicting = <String>[];
    if (json['predicting_ids'] is List) {
      for (final x in json['predicting_ids'] as List) {
        final s = x?.toString().trim() ?? '';
        if (s.isNotEmpty) predicting.add(s);
      }
    }
    final digests = <StyleSessionDigest>[];
    if (json['session_digests'] is List) {
      for (final d in json['session_digests'] as List) {
        if (d is Map) digests.add(StyleSessionDigest.fromJson(_asMap(d)));
      }
    }
    return StyleMirrorState(
      profile: StyleProfile.fromJson(_asMap(json['profile'])),
      config: StyleConfig.fromJson(_asMap(json['config'])),
      metrics: StyleMetrics.fromJson(_asMap(json['metrics'])),
      learning: json['learning'] == true,
      learnStatus: _asStr(json['learn_status']),
      predictingIds: predicting,
      sessionDigests: digests,
    );
  }
}

class StyleProfile {
  const StyleProfile({
    required this.version,
    required this.identitySummary,
    required this.identitySummaryLocked,
    required this.longTermChronicle,
    required this.rules,
    required this.archivedRules,
    required this.exemplars,
    required this.milestoneReviews,
    required this.projectPatterns,
    required this.totalSessionsAnalyzed,
    required this.lastLearnedLocal,
    required this.lastRollupLocal,
  });

  final int version;
  final String identitySummary;
  final bool identitySummaryLocked;
  final String longTermChronicle;
  final List<StyleRule> rules;
  final List<StyleRule> archivedRules;
  final List<StyleExemplar> exemplars;
  final List<StyleMilestoneReview> milestoneReviews;
  final List<StyleProjectPattern> projectPatterns;
  final int totalSessionsAnalyzed;
  final String lastLearnedLocal;
  final String lastRollupLocal;

  factory StyleProfile.fromJson(Map<String, dynamic> json) {
    final rules = <StyleRule>[];
    if (json['rules'] is List) {
      for (final r in json['rules'] as List) {
        if (r is Map) rules.add(StyleRule.fromJson(_asMap(r)));
      }
    }
    final archived = <StyleRule>[];
    if (json['archived_rules'] is List) {
      for (final r in json['archived_rules'] as List) {
        if (r is Map) archived.add(StyleRule.fromJson(_asMap(r)));
      }
    }
    final exemplars = <StyleExemplar>[];
    if (json['exemplars'] is List) {
      for (final e in json['exemplars'] as List) {
        if (e is Map) exemplars.add(StyleExemplar.fromJson(_asMap(e)));
      }
    }
    final milestones = <StyleMilestoneReview>[];
    if (json['milestone_reviews'] is List) {
      for (final m in json['milestone_reviews'] as List) {
        if (m is Map) milestones.add(StyleMilestoneReview.fromJson(_asMap(m)));
      }
    }
    final projectPatterns = <StyleProjectPattern>[];
    if (json['project_patterns'] is List) {
      for (final p in json['project_patterns'] as List) {
        if (p is Map) {
          projectPatterns.add(StyleProjectPattern.fromJson(_asMap(p)));
        }
      }
    }
    final stats = _asMap(json['stats']);
    return StyleProfile(
      version: _asInt(json['version']) ?? 0,
      identitySummary: _asStr(json['identity_summary']),
      identitySummaryLocked: json['identity_summary_locked'] == true,
      longTermChronicle: _asStr(json['long_term_chronicle']),
      rules: rules,
      archivedRules: archived,
      exemplars: exemplars,
      milestoneReviews: milestones,
      projectPatterns: projectPatterns,
      totalSessionsAnalyzed: _asInt(stats['total_sessions_analyzed']) ?? 0,
      lastLearnedLocal: _asStr(stats['last_learned_local']),
      lastRollupLocal: _asStr(stats['last_rollup_local']),
    );
  }
}

class StyleRule {
  const StyleRule({
    required this.id,
    required this.category,
    required this.trigger,
    required this.pattern,
    required this.confidence,
    required this.evidenceCount,
    required this.source,
    required this.locked,
    required this.archiveReason,
  });

  final String id;
  final String category;
  final String trigger;
  final String pattern;
  final double confidence;
  final int evidenceCount;
  final String source;
  final bool locked;
  final String archiveReason;

  factory StyleRule.fromJson(Map<String, dynamic> json) {
    return StyleRule(
      id: _asStr(json['id']),
      category: _asStr(json['category'], fallback: '个人偏好'),
      trigger: _asStr(json['trigger']),
      pattern: _asStr(json['pattern']),
      confidence: _asDouble(json['confidence']) ?? 0.7,
      evidenceCount: _asInt(json['evidence_count']) ?? 0,
      source: _asStr(json['source']),
      locked: json['locked'] == true,
      archiveReason: _asStr(json['archive_reason']),
    );
  }
}

class StyleExemplar {
  const StyleExemplar({
    required this.id,
    required this.context,
    required this.userQuote,
    required this.takeaway,
  });

  final String id;
  final String context;
  final String userQuote;
  final String takeaway;

  factory StyleExemplar.fromJson(Map<String, dynamic> json) {
    return StyleExemplar(
      id: _asStr(json['id']),
      context: _asStr(json['context']),
      userQuote: _asStr(json['user_quote']),
      takeaway: _asStr(json['takeaway']),
    );
  }
}

class StyleMilestoneReview {
  const StyleMilestoneReview({
    required this.id,
    required this.local,
    required this.title,
    required this.sessionsCovered,
    required this.feedbackCovered,
    required this.adoptionRate,
    required this.coreInsights,
    required this.antiPatterns,
  });

  final String id;
  final String local;
  final String title;
  final int sessionsCovered;
  final int feedbackCovered;
  final double adoptionRate;
  final List<String> coreInsights;
  final List<String> antiPatterns;

  factory StyleMilestoneReview.fromJson(Map<String, dynamic> json) {
    return StyleMilestoneReview(
      id: _asStr(json['id']),
      local: _asStr(json['local']),
      title: _asStr(json['title']),
      sessionsCovered: _asInt(json['sessions_covered']) ?? 0,
      feedbackCovered: _asInt(json['feedback_covered']) ?? 0,
      adoptionRate: _asDouble(json['adoption_rate']) ?? 0.0,
      coreInsights: _asStrList(json['core_insights']),
      antiPatterns: _asStrList(json['anti_patterns']),
    );
  }
}

class StyleProjectPattern {
  const StyleProjectPattern({
    required this.project,
    required this.pattern,
  });

  final String project;
  final String pattern;

  factory StyleProjectPattern.fromJson(Map<String, dynamic> json) {
    return StyleProjectPattern(
      project: _asStr(json['project']),
      pattern: _asStr(json['pattern']),
    );
  }
}

class StyleSessionDigest {
  const StyleSessionDigest({
    required this.workId,
    required this.title,
    required this.project,
    required this.engine,
    required this.turnsCovered,
    required this.lastUpdatedLocal,
    required this.keyDecisions,
    required this.lessons,
  });

  final String workId;
  final String title;
  final String project;
  final String engine;
  final int turnsCovered;
  final String lastUpdatedLocal;
  final List<String> keyDecisions;
  final List<String> lessons;

  factory StyleSessionDigest.fromJson(Map<String, dynamic> json) {
    return StyleSessionDigest(
      workId: _asStr(json['work_id']),
      title: _asStr(json['title']),
      project: _asStr(json['project']),
      engine: _asStr(json['engine']),
      turnsCovered: _asInt(json['turns_covered']) ?? 0,
      lastUpdatedLocal: _asStr(json['last_updated_local']),
      keyDecisions: _asStrList(json['key_decisions']),
      lessons: _asStrList(json['lessons']),
    );
  }
}

class StyleMetrics {
  const StyleMetrics({
    required this.totalFeedback,
    required this.unlearnedFeedback,
    required this.acceptedDirect,
    required this.acceptedEdited,
    required this.dismissed,
    required this.ignoredOverridden,
    required this.adoptionRate,
    required this.recentAdoptionRate,
    required this.totalReviews,
    required this.sessionDigestsCount,
  });

  final int totalFeedback;
  final int unlearnedFeedback;
  final int acceptedDirect;
  final int acceptedEdited;
  final int dismissed;
  final int ignoredOverridden;
  final double adoptionRate;
  final double recentAdoptionRate;
  final int totalReviews;
  final int sessionDigestsCount;

  factory StyleMetrics.fromJson(Map<String, dynamic> json) {
    return StyleMetrics(
      totalFeedback: _asInt(json['total_feedback']) ?? 0,
      unlearnedFeedback: _asInt(json['unlearned_feedback']) ?? 0,
      acceptedDirect: _asInt(json['accepted_direct']) ?? 0,
      acceptedEdited: _asInt(json['accepted_edited']) ?? 0,
      dismissed: _asInt(json['dismissed']) ?? 0,
      ignoredOverridden: _asInt(json['ignored_overridden']) ?? 0,
      adoptionRate: _asDouble(json['adoption_rate']) ?? 0.0,
      recentAdoptionRate: _asDouble(json['recent_adoption_rate']) ?? 0.0,
      totalReviews: _asInt(json['total_reviews']) ?? 0,
      sessionDigestsCount: _asInt(json['session_digests_count']) ?? 0,
    );
  }
}

class StyleConfig {
  const StyleConfig({
    this.autoPredict = true,
    this.autoLearn = true,
    this.learnIntervalHours = 6,
    this.predictModel = '',
  });

  final bool autoPredict;
  final bool autoLearn;
  final int learnIntervalHours;
  final String predictModel;

  factory StyleConfig.fromJson(Map<String, dynamic> json) {
    return StyleConfig(
      autoPredict: json['auto_predict'] != false,
      autoLearn: json['auto_learn'] != false,
      learnIntervalHours: _asInt(json['learn_interval_hours']) ?? 6,
      predictModel: _asStr(json['predict_model']),
    );
  }
}

class StyleReviewItem {
  const StyleReviewItem({
    required this.id,
    required this.local,
    required this.kind,
    required this.version,
    required this.turnsAdded,
    required this.feedbackCount,
    required this.adoptionRate,
    required this.summary,
    required this.hitsAnalysis,
    required this.missesAnalysis,
    required this.sessionsCovered,
  });

  final String id;
  final String local;
  final String kind;
  final int version;
  final int turnsAdded;
  final int feedbackCount;
  final double adoptionRate;
  final String summary;
  final String hitsAnalysis;
  final String missesAnalysis;
  final List<String> sessionsCovered;

  factory StyleReviewItem.fromJson(Map<String, dynamic> json) {
    return StyleReviewItem(
      id: _asStr(json['id']),
      local: _asStr(json['local']),
      kind: _asStr(json['kind'], fallback: 'incremental'),
      version: _asInt(json['version']) ?? 0,
      turnsAdded: _asInt(json['turns_added']) ?? 0,
      feedbackCount: _asInt(json['feedback_count']) ?? 0,
      adoptionRate: _asDouble(json['adoption_rate']) ?? 0.0,
      summary: _asStr(json['summary']),
      hitsAnalysis: _asStr(json['hits_analysis']),
      missesAnalysis: _asStr(json['misses_analysis']),
      sessionsCovered: _asStrList(json['sessions_covered']),
    );
  }
}

class PaginatedStyleReviews {
  const PaginatedStyleReviews({
    required this.total,
    required this.items,
  });

  final int total;
  final List<StyleReviewItem> items;

  factory PaginatedStyleReviews.fromJson(Map<String, dynamic> json) {
    final items = <StyleReviewItem>[];
    if (json['items'] is List) {
      for (final r in json['items'] as List) {
        if (r is Map) items.add(StyleReviewItem.fromJson(_asMap(r)));
      }
    }
    return PaginatedStyleReviews(
      total: _asInt(json['total']) ?? items.length,
      items: items,
    );
  }
}

class StyleFeedbackItem {
  const StyleFeedbackItem({
    required this.id,
    required this.local,
    required this.workId,
    required this.title,
    required this.project,
    required this.outcome,
    required this.predictedOptions,
    required this.chosenText,
    required this.actualUserText,
    required this.similarity,
  });

  final String id;
  final String local;
  final String workId;
  final String title;
  final String project;
  final String outcome;
  final List<String> predictedOptions;
  final String chosenText;
  final String actualUserText;
  final double similarity;

  factory StyleFeedbackItem.fromJson(Map<String, dynamic> json) {
    return StyleFeedbackItem(
      id: _asStr(json['id']),
      local: _asStr(json['local']),
      workId: _asStr(json['work_id']),
      title: _asStr(json['title']),
      project: _asStr(json['project']),
      outcome: _asStr(json['outcome']),
      predictedOptions: _asStrList(json['predicted_options']),
      chosenText: _asStr(json['chosen_text']),
      actualUserText: _asStr(json['actual_user_text']),
      similarity: _asDouble(json['similarity']) ?? 0.0,
    );
  }
}

class PaginatedStyleFeedback {
  const PaginatedStyleFeedback({
    required this.total,
    required this.items,
  });

  final int total;
  final List<StyleFeedbackItem> items;

  factory PaginatedStyleFeedback.fromJson(Map<String, dynamic> json) {
    final items = <StyleFeedbackItem>[];
    if (json['items'] is List) {
      for (final f in json['items'] as List) {
        if (f is Map) items.add(StyleFeedbackItem.fromJson(_asMap(f)));
      }
    }
    return PaginatedStyleFeedback(
      total: _asInt(json['total']) ?? items.length,
      items: items,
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

String _asStr(dynamic raw, {String fallback = ''}) {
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

List<String> _asStrList(dynamic raw) {
  final out = <String>[];
  if (raw is List) {
    for (final e in raw) {
      final s = e?.toString().trim() ?? '';
      if (s.isNotEmpty) out.add(s);
    }
  }
  return out;
}
