import 'swarm_models.dart';

/// 社区插件相对于当前电脑节点的安装状态。
enum MarketPluginStatus {
  notInstalled,
  updateAvailable,
  installed,
}

/// Swarmunity 官方插件市场（`/api/plugins`）条目模型。
class MarketPlugin {
  const MarketPlugin({
    required this.pluginId,
    required this.name,
    this.kind = 'plugin',
    this.summary = '',
    this.readmeMd = '',
    this.category = '',
    this.categoryLabel = '',
    this.icon = '🧩',
    this.iconUrl = '',
    this.authorName = '',
    this.latestVersion = '',
    this.hasFrontend = false,
    this.hasBackend = false,
    this.hasAssistantSkill = false,
    this.downloadsCount = 0,
    this.updatedAt = 0,
    this.sha256 = '',
    this.fileSize = 0,
    this.changelog = '',
    this.files = const <String>[],
    this.downloadUrl = '',
    this.installPrompt = '',
    this.uiTarget = 'all',
  });

  final String pluginId;
  final String name;
  final String kind;
  final String summary;
  final String readmeMd;
  final String category;
  final String categoryLabel;
  final String icon;
  final String iconUrl;
  final String authorName;
  final String latestVersion;
  final bool hasFrontend;
  final bool hasBackend;
  final bool hasAssistantSkill;
  final int downloadsCount;
  final int updatedAt;
  final String sha256;
  final int fileSize;
  final String changelog;
  final List<String> files;
  final String downloadUrl;
  final String installPrompt;
  final String uiTarget;

  bool get hasNativeMobileSupport =>
      pluginId == 'dafeiyu-pet' || pluginId == 'token-receipt';

  /// 标记明显偏电脑大屏布局的插件（如 VS Code 分屏工作区）。
  bool get isDesktopOriented =>
      uiTarget == 'desktop_only' || pluginId == 'code-workspace';

  String get displayCategory =>
      categoryLabel.isNotEmpty ? categoryLabel : (category.isNotEmpty ? category : '扩展插件');

  String get formattedSize {
    if (fileSize <= 0) return '';
    if (fileSize < 1024) return '$fileSize B';
    if (fileSize < 1024 * 1024) {
      return '${(fileSize / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileSize / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  /// 对比当前节点已安装版本，返回未安装 / 可升级 / 已最新。
  MarketPluginStatus statusAgainst(PluginRecord? installed) {
    if (installed == null) return MarketPluginStatus.notInstalled;
    if (latestVersion.isNotEmpty &&
        compareVersions(latestVersion, installed.version) > 0) {
      return MarketPluginStatus.updateAvailable;
    }
    return MarketPluginStatus.installed;
  }

  /// 语义化版本对比：返回值 > 0 表示 `a` 新于 `b`。
  static int compareVersions(String a, String b) {
    final pa = _parseVersionParts(a);
    final pb = _parseVersionParts(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static List<int> _parseVersionParts(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('-').first;
    if (cleaned.isEmpty) return const <int>[0];
    return cleaned.split('.').map((part) {
      final digits = RegExp(r'\d+').firstMatch(part)?.group(0);
      return int.tryParse(digits ?? '') ?? 0;
    }).toList(growable: false);
  }

  static String _resolveMarketUrl(String rawUrl, String marketBaseUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final base = Uri.tryParse(marketBaseUrl.trim());
    if (base == null) return trimmed;
    return base.resolve(trimmed).toString();
  }

  factory MarketPlugin.fromJson(
    Map<String, dynamic> json, {
    String marketBaseUrl = 'https://www.smucloud.com',
  }) {
    final id = (json['plugin_id'] ?? json['id'] ?? '').toString().trim();
    final rawName = (json['name'] ?? '').toString().trim();
    final rawFiles = json['files'];
    final parsedFiles = <String>[];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        final s = f.toString().trim();
        if (s.isNotEmpty) parsedFiles.add(s);
      }
    }

    int parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    final rawDownload = (json['download_url'] ?? '').toString().trim();
    final effectiveDownload = rawDownload.isNotEmpty
        ? _resolveMarketUrl(rawDownload, marketBaseUrl)
        : (id.isNotEmpty
            ? _resolveMarketUrl(
                '/api/plugins/${Uri.encodeComponent(id)}/download',
                marketBaseUrl,
              )
            : '');

    return MarketPlugin(
      pluginId: id,
      name: rawName.isNotEmpty ? rawName : id,
      kind: (json['kind'] ?? 'plugin').toString().trim(),
      summary: (json['summary'] ?? json['description'] ?? '').toString().trim(),
      readmeMd: (json['readme_md'] ?? '').toString().trim(),
      category: (json['category'] ?? '').toString().trim(),
      categoryLabel: (json['category_label'] ?? '').toString().trim(),
      icon: ((json['icon'] ?? '').toString().trim().isNotEmpty)
          ? (json['icon']).toString().trim()
          : '🧩',
      iconUrl: _resolveMarketUrl(
        (json['icon_url'] ?? '').toString(),
        marketBaseUrl,
      ),
      authorName: (json['author_name'] ?? json['author'] ?? '').toString().trim(),
      latestVersion:
          (json['latest_version'] ?? json['version'] ?? '').toString().trim(),
      hasFrontend: json['has_frontend'] == true,
      hasBackend: json['has_backend'] == true,
      hasAssistantSkill: json['has_assistant_skill'] == true,
      downloadsCount: parseInt(json['downloads_count']),
      updatedAt: parseInt(json['updated_at']),
      sha256: (json['sha256'] ?? '').toString().trim().toLowerCase(),
      fileSize: parseInt(json['file_size']),
      changelog: (json['changelog'] ?? '').toString().trim(),
      files: parsedFiles,
      downloadUrl: effectiveDownload,
      installPrompt: (json['install_prompt'] ?? '').toString().trim(),
      uiTarget: (json['ui_target'] ?? 'all').toString().trim().toLowerCase(),
    );
  }
}
