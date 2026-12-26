import 'swarm_models.dart';

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  return <String, dynamic>{};
}

/// 本机会话的协作模式配置（来自 `/api/collab/sessions` 的 `sessions` 字典或 `/api/managed/{id}/collab`）。
class CollabSessionInfo {
  const CollabSessionInfo({
    required this.workId,
    required this.mode,
    this.roomToken = '',
    this.shareUrl = '',
    this.hostName = '',
    this.allowedNodes = const <String>[],
    this.relaySynced = false,
    this.relayError = '',
    this.transitionsCount = 0,
  });

  final String workId;
  final String mode; // 'solo' | 'collab'
  final String roomToken;
  final String shareUrl;
  final String hostName;
  final List<String> allowedNodes;
  final bool relaySynced;
  final String relayError;
  final int transitionsCount;

  bool get isCollab => mode == 'collab';

  factory CollabSessionInfo.fromJson(Map<String, dynamic> json) {
    final rawAllowed = json['allowed_nodes'];
    final allowed = <String>[];
    if (rawAllowed is List) {
      for (final x in rawAllowed) {
        final s = x?.toString().trim() ?? '';
        if (s.isNotEmpty) allowed.add(s);
      }
    }
    return CollabSessionInfo(
      workId: (json['work_id'] as String?)?.trim() ?? '',
      mode: (json['mode'] as String?)?.trim() ?? 'solo',
      roomToken: (json['room_token'] as String?)?.trim() ?? '',
      shareUrl: (json['share_url'] as String?)?.trim() ?? '',
      hostName: (json['host_name'] as String?)?.trim() ?? '',
      allowedNodes: allowed,
      relaySynced: json['relay_synced'] == true,
      relayError: (json['relay_error'] as String?)?.trim() ?? '',
      transitionsCount: (json['transitions_count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 加入的外部协作房间条目（来自 `/api/collab/sessions` 的 `joined` 数组）。
class JoinedCollabRoom {
  const JoinedCollabRoom({
    required this.token,
    this.hostNodeId = '',
    this.workId = '',
    this.title = '',
    this.active = true,
    this.hostOnline = true,
    this.joinedAt = 0,
    this.lastVisitedAt = 0,
    this.shareUrl = '',
    this.sourceType = 'agy',
  });

  final String token;
  final String hostNodeId;
  final String workId;
  final String title;
  final bool active;
  final bool hostOnline;
  final int joinedAt;
  final int lastVisitedAt;
  final String shareUrl;
  final String sourceType;

  String get displayTitle => title.trim().isNotEmpty ? title.trim() : token;

  factory JoinedCollabRoom.fromJson(Map<String, dynamic> json) {
    return JoinedCollabRoom(
      token: (json['token'] as String?)?.trim() ?? '',
      hostNodeId: (json['host_node_id'] as String?)?.trim() ?? '',
      workId: (json['work_id'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      active: json['active'] != false,
      hostOnline: json['host_online'] != false,
      joinedAt: (json['joined_at'] as num?)?.toInt() ?? 0,
      lastVisitedAt: (json['last_visited_at'] as num?)?.toInt() ?? 0,
      shareUrl: (json['share_url'] as String?)?.trim() ?? '',
      sourceType: (json['source_type'] as String?)?.trim() ?? 'agy',
    );
  }
}

class CollabOverview {
  const CollabOverview({
    this.sessions = const <String, CollabSessionInfo>{},
    this.joined = const <JoinedCollabRoom>[],
  });

  final Map<String, CollabSessionInfo> sessions;
  final List<JoinedCollabRoom> joined;

  factory CollabOverview.fromJson(Map<String, dynamic> json) {
    final sessions = <String, CollabSessionInfo>{};
    final rawSessions = json['sessions'];
    if (rawSessions is Map) {
      rawSessions.forEach((k, v) {
        final m = _asMap(v);
        if (m.isNotEmpty) {
          final info = CollabSessionInfo.fromJson(m);
          final key = info.workId.isNotEmpty ? info.workId : k.toString();
          if (info.isCollab && key.isNotEmpty) {
            sessions[key] = info;
          }
        }
      });
    }

    final joined = <JoinedCollabRoom>[];
    final rawJoined = json['joined'];
    if (rawJoined is List) {
      for (final item in rawJoined) {
        final m = _asMap(item);
        if (m.isNotEmpty) {
          final room = JoinedCollabRoom.fromJson(m);
          if (room.token.isNotEmpty) joined.add(room);
        }
      }
    }
    return CollabOverview(sessions: sessions, joined: joined);
  }
}

/// 多 Agent × 多人群聊室条目（来自 `POST /api/chatgroup` `{op: "list"}`）。
class ChatgroupRoom {
  const ChatgroupRoom({
    required this.token,
    this.title = '',
    this.hostNodeId = '',
    this.active = true,
  });

  final String token;
  final String title;
  final String hostNodeId;
  final bool active;

  String get displayTitle => title.trim().isNotEmpty ? title.trim() : token;

  factory ChatgroupRoom.fromJson(Map<String, dynamic> json) {
    return ChatgroupRoom(
      token: (json['token'] as String?)?.trim() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      hostNodeId: (json['host_node_id'] as String?)?.trim() ?? '',
      active: json['active'] != false,
    );
  }
}

/// 外部协作房间实时状态（来自 `GET /api/room/{token}/state`）。
class CollabRoomState {
  const CollabRoomState({
    this.title = '',
    this.hostName = '',
    this.hostNode = '',
    this.sourceType = 'agy',
    this.workerStatus = '',
    this.state = '',
    this.statusDetail = '',
    this.lastError = '',
    this.visitorNode = '',
    this.messages = const <ChatMessage>[],
  });

  final String title;
  final String hostName;
  final String hostNode;
  final String sourceType;
  final String workerStatus;
  final String state;
  final String statusDetail;
  final String lastError;
  final String visitorNode;
  final List<ChatMessage> messages;

  bool get isRunning => workerStatus == 'running' || state == 'running';

  String get hostLabel => hostName.isNotEmpty ? hostName : hostNode;

  String get engineLabel {
    switch (sourceType) {
      case 'codex':
        return 'Codex';
      case 'opencode':
        return 'OpenCode';
      case 'kiro':
        return 'Kiro';
      default:
        return 'agy';
    }
  }

  factory CollabRoomState.fromJson(Map<String, dynamic> json) {
    final msgs = <ChatMessage>[];
    final rawMsgs = json['messages'];
    if (rawMsgs is List) {
      for (final raw in rawMsgs) {
        final m = _asMap(raw);
        if (m.isNotEmpty) {
          msgs.add(ChatMessage.fromJson(m));
        }
      }
    }
    return CollabRoomState(
      title: (json['title'] as String?)?.trim() ?? '',
      hostName: (json['host_name'] as String?)?.trim() ?? '',
      hostNode: (json['host_node'] as String?)?.trim() ?? '',
      sourceType: (json['source_type'] as String?)?.trim() ?? 'agy',
      workerStatus: (json['worker_status'] as String?)?.trim() ?? '',
      state: (json['state'] as String?)?.trim() ?? '',
      statusDetail: (json['status_detail'] as String?)?.trim() ?? '',
      lastError: (json['last_error'] as String?)?.trim() ?? '',
      visitorNode: (json['visitor_node'] as String?)?.trim() ?? '',
      messages: msgs,
    );
  }
}
