import 'dart:convert';

import '../core/url_utils.dart';

enum NodeMode {
  relay,
  direct;

  String get label => switch (this) {
        NodeMode.relay => '公网中继',
        NodeMode.direct => '局域网直连',
      };

  static NodeMode fromString(String? raw) {
    return raw == 'direct' ? NodeMode.direct : NodeMode.relay;
  }
}

class NodeConfig {
  const NodeConfig({
    required this.id,
    required this.name,
    required this.mode,
    required this.url,
    this.nodeId = '',
    this.password = '',
    this.order = 0,
    required this.createdAt,
    this.lastUsedAt,
  });

  final String id;
  final String name;
  final NodeMode mode;
  final String url;
  final String nodeId;
  final String password;
  final int order;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  bool get isRelay => mode == NodeMode.relay;
  bool get isDirect => mode == NodeMode.direct;

  String get normalizedBaseUrl => UrlUtils.normalizeBaseUrl(url);
  String get entryUrl => UrlUtils.buildEntryUrl(url);
  String get loginUrl => UrlUtils.buildLoginUrl(url);
  String get cookiePathPrefix => UrlUtils.extractCookiePathPrefix(url);

  NodeConfig copyWith({
    String? id,
    String? name,
    NodeMode? mode,
    String? url,
    String? nodeId,
    String? password,
    int? order,
    DateTime? createdAt,
    DateTime? lastUsedAt,
    bool clearLastUsedAt = false,
  }) {
    return NodeConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      mode: mode ?? this.mode,
      url: url ?? this.url,
      nodeId: nodeId ?? this.nodeId,
      password: password ?? this.password,
      order: order ?? this.order,
      createdAt: createdAt ?? this.createdAt,
      lastUsedAt: clearLastUsedAt ? null : (lastUsedAt ?? this.lastUsedAt),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'mode': mode.name,
      'url': url,
      'nodeId': nodeId,
      'password': password,
      'order': order,
      'createdAt': createdAt.toIso8601String(),
      'lastUsedAt': lastUsedAt?.toIso8601String(),
    };
  }

  factory NodeConfig.fromJson(Map<String, dynamic> json) {
    final createdRaw = json['createdAt'] as String?;
    final lastUsedRaw = json['lastUsedAt'] as String?;
    return NodeConfig(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? json['id'] as String
          : DateTime.now().microsecondsSinceEpoch.toString(),
      name: (json['name'] as String?)?.trim() ?? '未命名节点',
      mode: NodeMode.fromString(json['mode'] as String?),
      url: (json['url'] as String?)?.trim() ?? '',
      nodeId: (json['nodeId'] as String?)?.trim() ?? '',
      password: (json['password'] as String?) ?? '',
      order: (json['order'] as num?)?.toInt() ?? 0,
      createdAt: (createdRaw != null ? DateTime.tryParse(createdRaw) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastUsedAt: lastUsedRaw != null ? DateTime.tryParse(lastUsedRaw) : null,
    );
  }

  static String encodeList(List<NodeConfig> nodes) {
    return jsonEncode(nodes.map((e) => e.toJson()).toList());
  }

  static List<NodeConfig> decodeList(String raw) {
    if (raw.trim().isEmpty) return <NodeConfig>[];
    final dynamic decoded = jsonDecode(raw);
    if (decoded is! List) return <NodeConfig>[];
    final items = <NodeConfig>[];
    for (final item in decoded) {
      if (item is Map<String, dynamic>) {
        items.add(NodeConfig.fromJson(item));
      } else if (item is Map) {
        items.add(
          NodeConfig.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        );
      }
    }
    items.sort((a, b) => a.order.compareTo(b.order));
    return items;
  }

  /// 将节点列表导出为可移植的 JSON 备份文本（默认剔除中继密码，避免误分享泄密）。
  static String exportBackupJson(
    List<NodeConfig> nodes, {
    bool includePasswords = false,
  }) {
    final payload = <String, dynamic>{
      'format': 'swarmunity_nodes_v1',
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'includePasswords': includePasswords,
      'nodes': nodes.map((n) {
        final map = n.toJson();
        if (!includePasswords) {
          map['password'] = '';
        }
        return map;
      }).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 解析备份 JSON（兼容带元数据的备份对象与纯节点数组），并校验必填地址。
  static List<NodeConfig> parseBackupJson(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('粘贴内容为空');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const FormatException('不是有效的 JSON 格式，请检查是否完整复制');
    }

    List<dynamic>? rawList;
    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map) {
      final nodesField = decoded['nodes'];
      if (nodesField is List) {
        rawList = nodesField;
      }
    }
    if (rawList == null) {
      throw const FormatException('未在 JSON 中找到节点列表（nodes）');
    }

    final parsed = <NodeConfig>[];
    final now = DateTime.now();
    for (var i = 0; i < rawList.length; i++) {
      final entry = rawList[i];
      if (entry is! Map) continue;
      final map = entry.map((k, v) => MapEntry(k.toString(), v));
      final url = (map['url'] as String?)?.trim() ?? '';
      if (url.isEmpty) continue;
      UrlUtils.normalizeBaseUrl(url);
      final cfg = NodeConfig.fromJson(map);
      parsed.add(
        cfg.copyWith(
          id: cfg.id.isNotEmpty
              ? cfg.id
              : 'imp_${now.microsecondsSinceEpoch}_$i',
          order: i,
        ),
      );
    }
    if (parsed.isEmpty) {
      throw const FormatException('未解析出任何有效的节点配置');
    }
    return parsed;
  }

  /// 按「模式 + 规范化地址 + 主机识别码」去重合并导入节点；若导入项未含密码，保留本地已有密码。
  static ({List<NodeConfig> merged, int added, int updated}) mergeImportedNodes(
    List<NodeConfig> existing,
    List<NodeConfig> imported,
  ) {
    String fingerprint(NodeConfig n) {
      String normUrl;
      try {
        normUrl = n.normalizedBaseUrl.toLowerCase();
      } catch (_) {
        normUrl = n.url.trim().toLowerCase();
      }
      return '${n.mode.name}|$normUrl|${n.nodeId.trim().toLowerCase()}';
    }

    final result = List<NodeConfig>.from(existing);
    final indexByKey = <String, int>{};
    for (var i = 0; i < result.length; i++) {
      indexByKey[fingerprint(result[i])] = i;
    }

    var added = 0;
    var updated = 0;
    for (final inc in imported) {
      final fp = fingerprint(inc);
      final idx = indexByKey[fp];
      if (idx != null) {
        final prev = result[idx];
        result[idx] = prev.copyWith(
          name: inc.name.trim().isNotEmpty ? inc.name.trim() : prev.name,
          url: inc.url.trim(),
          nodeId: inc.nodeId.trim(),
          password: inc.password.isNotEmpty ? inc.password : prev.password,
        );
        updated++;
      } else {
        final uniqueId = result.any((e) => e.id == inc.id)
            ? 'imp_${DateTime.now().microsecondsSinceEpoch}_${result.length}'
            : inc.id;
        indexByKey[fp] = result.length;
        result.add(inc.copyWith(id: uniqueId, order: result.length));
        added++;
      }
    }
    return (merged: result, added: added, updated: updated);
  }
}
