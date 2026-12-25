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
}
