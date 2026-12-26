import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import '../models/swarm_models.dart';

/// 超过该字符长度（约 24 KB）的 JSON 载荷交给常驻后台 Worker Isolate 解析，避免阻塞 120Hz UI 线程。
const int kBackgroundJsonDecodeThreshold = 24 * 1024;

Map<String, dynamic> _decodeJsonMapSync(String rawText) {
  final trimmed = rawText.trim();
  if (trimmed.isEmpty) return <String, dynamic>{};
  try {
    final dynamic decoded = jsonDecode(trimmed);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (_) {}
  return <String, dynamic>{};
}

DashboardSnapshot? _decodeSnapshotSync(String rawText) {
  final map = _decodeJsonMapSync(rawText);
  if (!map.containsKey('items')) return null;
  return DashboardSnapshot.fromJson(map);
}

void _jsonWorkerEntry(SendPort mainPort) {
  final workerPort = ReceivePort();
  mainPort.send(workerPort.sendPort);

  workerPort.listen((dynamic message) {
    if (message is! List || message.length < 3) return;
    final id = message[0] as int;
    final kind = message[1] as String;
    final rawText = message[2] as String;
    try {
      if (kind == 'snapshot') {
        mainPort.send(<Object?>[id, _decodeSnapshotSync(rawText)]);
      } else {
        mainPort.send(<Object?>[id, _decodeJsonMapSync(rawText)]);
      }
    } catch (_) {
      mainPort.send(<Object?>[id, kind == 'snapshot' ? null : <String, dynamic>{}]);
    }
  });
}

/// 复用型后台 JSON 解析 Worker：避免每 180ms 反复 spawn/销毁 Isolate 带来的冷启动与 GC 抖动，
/// 空闲 45 秒自动休眠销毁，兼顾极限流畅度与零常驻内存浪费。
class _PersistentJsonWorker {
  static const Duration _idleTimeout = Duration(seconds: 45);

  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _sendPort;
  Completer<SendPort?>? _starting;
  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};
  int _nextId = 1;
  Timer? _idleTimer;

  void _touchIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleTimeout, () {
      if (_pending.isEmpty) {
        shutdown();
      } else {
        _touchIdleTimer();
      }
    });
  }

  Future<SendPort?> _ensureReady() async {
    if (_sendPort != null) {
      _touchIdleTimer();
      return _sendPort;
    }
    if (_starting != null) return _starting!.future;

    final startCompleter = Completer<SendPort?>();
    _starting = startCompleter;

    try {
      final recv = ReceivePort();
      _receivePort = recv;
      final iso = await Isolate.spawn(
        _jsonWorkerEntry,
        recv.sendPort,
        debugName: 'swarmunity-json-worker',
      );
      _isolate = iso;

      recv.listen(
        (dynamic msg) {
          if (msg is SendPort) {
            _sendPort = msg;
            _touchIdleTimer();
            if (!startCompleter.isCompleted) {
              startCompleter.complete(msg);
            }
            return;
          }
          if (msg is List && msg.length >= 2) {
            final id = msg[0] as int;
            final result = msg[1];
            final c = _pending.remove(id);
            if (c != null && !c.isCompleted) {
              c.complete(result);
            }
            if (_pending.isEmpty) {
              _touchIdleTimer();
            }
          }
        },
        onError: (_) => shutdown(),
        onDone: () => shutdown(),
      );

      return await startCompleter.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          shutdown();
          return null;
        },
      );
    } catch (_) {
      shutdown();
      if (!startCompleter.isCompleted) {
        startCompleter.complete(null);
      }
      return null;
    } finally {
      _starting = null;
    }
  }

  Future<Object?> run(String kind, String rawText) async {
    final port = await _ensureReady();
    if (port == null) return null;
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _idleTimer?.cancel();
    try {
      port.send(<Object>[id, kind, rawText]);
      return await completer.future.timeout(const Duration(seconds: 8));
    } catch (_) {
      _pending.remove(id);
      return null;
    }
  }

  void shutdown() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pending.clear();
  }
}

final _PersistentJsonWorker _worker = _PersistentJsonWorker();

/// 智能 JSON 解析：小载荷直接同步解码（零通信开销），大载荷复用常驻后台 Worker Isolate 解码。
Future<Map<String, dynamic>> decodeJsonMapAsync(String rawText) async {
  if (rawText.isEmpty) return <String, dynamic>{};
  if (rawText.length < kBackgroundJsonDecodeThreshold) {
    return _decodeJsonMapSync(rawText);
  }
  final res = await _worker.run('map', rawText);
  if (res is Map<String, dynamic>) {
    return res;
  }
  return _decodeJsonMapSync(rawText);
}

/// 将整帧 SSE 快照的 JSON 解码 + `DashboardSnapshot` 实体构建一并放到后台常驻 Worker 线程完成，
/// 避免几百 KB 快照在主线程遍历构建上百个对象造成掉帧。
Future<DashboardSnapshot?> decodeDashboardSnapshotAsync(String rawText) async {
  if (rawText.isEmpty) return null;
  if (rawText.length < kBackgroundJsonDecodeThreshold) {
    return _decodeSnapshotSync(rawText);
  }
  final res = await _worker.run('snapshot', rawText);
  if (res is DashboardSnapshot) {
    return res;
  }
  return _decodeSnapshotSync(rawText);
}

/// 主动关闭后台常驻 JSON 解析 Worker（供单元测试退出或释放资源使用）。
void disposeJsonDecodeWorker() {
  _worker.shutdown();
}
