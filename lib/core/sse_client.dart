import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/swarm_models.dart';
import 'swarm_api_client.dart';

enum SseConnectionState {
  connecting,
  connected,
  reconnecting,
  offline,
}

/// 纯 Dart 实现的 Swarmunity `/api/events` SSE 实时快照流客户端，
/// 支持断线指数退避重连与中继 401 自动续期。
class SwarmSseClient {
  SwarmSseClient({required this.api});

  final SwarmApiClient api;

  final StreamController<DashboardSnapshot> _snapshotCtrl =
      StreamController<DashboardSnapshot>.broadcast();
  final StreamController<SseConnectionState> _stateCtrl =
      StreamController<SseConnectionState>.broadcast();

  Stream<DashboardSnapshot> get snapshots => _snapshotCtrl.stream;
  Stream<SseConnectionState> get connectionStates => _stateCtrl.stream;

  SseConnectionState _currentState = SseConnectionState.connecting;
  SseConnectionState get currentState => _currentState;

  bool _disposed = false;
  bool _running = false;
  HttpClient? _activeClient;

  void start() {
    if (_running || _disposed) return;
    _running = true;
    _loop();
  }

  void reconnectNow() {
    _activeClient?.close(force: true);
    _activeClient = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    _running = false;
    _activeClient?.close(force: true);
    _activeClient = null;
    await _snapshotCtrl.close();
    await _stateCtrl.close();
  }

  void _emitState(SseConnectionState next) {
    if (_disposed) return;
    _currentState = next;
    _stateCtrl.add(next);
  }

  Future<void> _loop() async {
    var backoffSec = 2;

    while (_running && !_disposed) {
      _emitState(
        backoffSec == 2
            ? SseConnectionState.connecting
            : SseConnectionState.reconnecting,
      );

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _activeClient = client;

      try {
        final uri = Uri.parse(api.resolveUrl('/api/events'));
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        if (api.cookieHeader.isNotEmpty) {
          request.headers.set(HttpHeaders.cookieHeader, api.cookieHeader);
        }

        final response = await request
            .close()
            .timeout(const Duration(seconds: 20));

        if (response.statusCode == 401 || response.statusCode == 403) {
          client.close(force: true);
          _activeClient = null;
          if (api.node.isRelay) {
            final ok = await api.reloginRelay();
            if (ok) {
              backoffSec = 2;
              continue;
            }
          }
          _emitState(SseConnectionState.offline);
          await _delaySeconds(8);
          continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          client.close(force: true);
          _activeClient = null;
          _emitState(SseConnectionState.reconnecting);
          await _delaySeconds(backoffSec);
          backoffSec = (backoffSec * 2).clamp(2, 16);
          continue;
        }

        backoffSec = 2;
        _emitState(SseConnectionState.connected);

        final dataBuf = StringBuffer();
        const maxFrameChars = 4 * 1024 * 1024;
        await for (final line in response
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
          if (!_running || _disposed) break;
          if (line.isEmpty) {
            if (dataBuf.isNotEmpty) {
              _handleDataFrame(dataBuf.toString());
              dataBuf.clear();
            }
          } else if (line.startsWith('data:')) {
            final content = line.substring(5).trimLeft();
            if (dataBuf.length + content.length > maxFrameChars) {
              // 防止异常超长无换行流撑爆内存
              dataBuf.clear();
              continue;
            }
            if (dataBuf.isNotEmpty) {
              dataBuf.write('\n');
            }
            dataBuf.write(content);
          }
        }
      } catch (_) {
        if (!_running || _disposed) break;
        _emitState(SseConnectionState.reconnecting);
        await _delaySeconds(backoffSec);
        backoffSec = (backoffSec * 2).clamp(2, 16);
      } finally {
        client.close(force: true);
        if (identical(_activeClient, client)) {
          _activeClient = null;
        }
      }
    }
  }

  void _handleDataFrame(String payload) {
    final trimmed = payload.trim();
    if (!trimmed.startsWith('{')) return;
    try {
      final dynamic decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final map = decoded.map((k, v) => MapEntry(k.toString(), v));
        // 仅转发包含 items/counts 的完整 DashboardSnapshot
        if (map.containsKey('items')) {
          final snap = DashboardSnapshot.fromJson(map);
          if (!_disposed) {
            _snapshotCtrl.add(snap);
          }
        }
      }
    } catch (_) {
      // 忽略 keepalive 或非快照事件
    }
  }

  Future<void> _delaySeconds(int sec) async {
    if (_disposed || !_running) return;
    await Future<void>.delayed(Duration(seconds: sec));
  }
}
