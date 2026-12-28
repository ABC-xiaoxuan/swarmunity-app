import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/swarm_models.dart';
import 'json_decode_helper.dart';
import 'swarm_api_client.dart';

enum SseConnectionState {
  connecting,
  connected,
  reconnecting,
  offline,
}

/// 纯 Dart 实现的 Swarmunity `/api/events` SSE 实时快照流客户端：
/// - 支持断线指数退避重连与中继 401 自动续期；
/// - 大载荷自动丢入后台 Isolate 解码 JSON，避免阻塞 120Hz 主线程；
/// - 内置 180ms 尾沿合并节流，防止后台高速推送时触发每秒多次全页重绘；
/// - 支持 `pause()` / `resume()`，切后台时自动暂停前台长连接省电。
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
  bool _paused = false;
  int _loopGeneration = 0;
  HttpClient? _activeClient;

  bool _isCurrentLoop(int gen) =>
      gen == _loopGeneration && _running && !_paused && !_disposed;

  // 180ms 尾沿合并节流，始终只解析最新一帧，丢弃被追赶的中间陈旧帧；
  // 同时记录最近成功解析的原始载荷，完全一致的重复推送零开销跳过。
  String? _pendingRawPayload;
  String? _lastDecodedPayload;
  Timer? _throttleTimer;
  bool _decodingFrame = false;

  void start() {
    if (_running || _disposed) return;
    _paused = false;
    _running = true;
    final gen = ++_loopGeneration;
    unawaited(_loop(gen));
  }

  /// 切到后台时暂停前台 SSE 长连接（锁屏通知交由原生后台服务负责，避免双连接耗电）。
  void pause() {
    if (_disposed || _paused) return;
    _paused = true;
    _running = false;
    _loopGeneration++;
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _pendingRawPayload = null;
    _activeClient?.close(force: true);
    _activeClient = null;
  }

  /// 回到前台时恢复实时快照长连接。
  void resume() {
    if (_disposed) return;
    if (!_paused && _running) return;
    _paused = false;
    _running = true;
    final gen = ++_loopGeneration;
    unawaited(_loop(gen));
  }

  void reconnectNow() {
    if (_disposed) return;
    if (_paused) {
      resume();
      return;
    }
    _activeClient?.close(force: true);
    _activeClient = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    _running = false;
    _paused = true;
    _loopGeneration++;
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _pendingRawPayload = null;
    _activeClient?.close(force: true);
    _activeClient = null;
    await _snapshotCtrl.close();
    await _stateCtrl.close();
  }

  void _emitState(SseConnectionState next) {
    if (_disposed) return;
    if (_currentState == next) return;
    _currentState = next;
    _stateCtrl.add(next);
  }

  Future<void> _loop(int gen) async {
    var backoffSec = 2;

    while (_isCurrentLoop(gen)) {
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
        if (!_isCurrentLoop(gen)) break;
        request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        if (api.cookieHeader.isNotEmpty) {
          request.headers.set(HttpHeaders.cookieHeader, api.cookieHeader);
        }

        final response = await request
            .close()
            .timeout(const Duration(seconds: 20));
        if (!_isCurrentLoop(gen)) break;

        if (response.statusCode == 401 || response.statusCode == 403) {
          client.close(force: true);
          if (identical(_activeClient, client)) _activeClient = null;
          if (api.node.requiresAuth) {
            final ok = await api.reloginRelay();
            if (!_isCurrentLoop(gen)) break;
            if (ok) {
              backoffSec = 2;
              continue;
            }
          }
          _emitState(SseConnectionState.offline);
          await _delaySeconds(8, gen);
          continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          client.close(force: true);
          if (identical(_activeClient, client)) _activeClient = null;
          _emitState(SseConnectionState.reconnecting);
          await _delaySeconds(backoffSec, gen);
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
          if (!_isCurrentLoop(gen)) break;
          if (line.isEmpty) {
            if (dataBuf.isNotEmpty) {
              _enqueueDataFrame(dataBuf.toString());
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
        if (!_isCurrentLoop(gen)) break;
        _emitState(SseConnectionState.reconnecting);
        await _delaySeconds(backoffSec, gen);
        backoffSec = (backoffSec * 2).clamp(2, 16);
      } finally {
        client.close(force: true);
        if (identical(_activeClient, client)) {
          _activeClient = null;
        }
      }
    }
  }

  void _enqueueDataFrame(String payload) {
    final trimmed = payload.trim();
    if (!trimmed.startsWith('{') || !trimmed.contains('"items"')) return;
    if (_pendingRawPayload == null &&
        _lastDecodedPayload != null &&
        trimmed.length == _lastDecodedPayload!.length &&
        trimmed == _lastDecodedPayload) {
      return;
    }
    _pendingRawPayload = trimmed;
    if (_throttleTimer != null) return;
    _throttleTimer = Timer(const Duration(milliseconds: 180), () {
      _throttleTimer = null;
      _drainPendingFrame();
    });
  }

  Future<void> _drainPendingFrame() async {
    if (_decodingFrame || _disposed || _paused) return;
    final payload = _pendingRawPayload;
    if (payload == null) return;
    _pendingRawPayload = null;
    if (_lastDecodedPayload != null &&
        payload.length == _lastDecodedPayload!.length &&
        payload == _lastDecodedPayload) {
      return;
    }
    _decodingFrame = true;
    try {
      final snap = await decodeDashboardSnapshotAsync(payload);
      if (_disposed || _paused) return;
      if (snap != null) {
        _lastDecodedPayload = payload;
        _snapshotCtrl.add(snap);
      }
    } catch (_) {
      // 忽略 keepalive 或非快照事件
    } finally {
      _decodingFrame = false;
      // 若解码期间又到达了更新帧，自动接力处理最新一帧
      if (!_disposed && !_paused && _pendingRawPayload != null) {
        _throttleTimer ??= Timer(const Duration(milliseconds: 120), () {
          _throttleTimer = null;
          _drainPendingFrame();
        });
      }
    }
  }

  Future<void> _delaySeconds(int sec, int gen) async {
    if (!_isCurrentLoop(gen)) return;
    await Future<void>.delayed(Duration(seconds: sec));
  }
}
