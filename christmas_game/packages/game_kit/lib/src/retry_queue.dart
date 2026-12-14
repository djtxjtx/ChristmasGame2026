/// 미전송 게임 결과 보관·재전송 (legacy common.js XC.queueResult / dequeueResult / flushResults 와 같은 동작).
///
///  * 저장 위치: 브라우저 localStorage `xmas_pending_results` (JSON 배열) — legacy 와 같은 키라서
///    v3 에서 못 보낸 결과도 v4 가 이어서 보낸다.
///  * 같은 session_id 는 하나만 보관(새 것으로 교체).
///  * 서버가 응답했으면(성공·이미 처리·거부, 즉 상태 < 500) 큐에서 지운다. 중복 지급은 서버가 submit_key 로 막는다.
///  * 연결 실패·5xx 면 남겨 두었다가 다음 기회(앱 시작·온라인 복귀·다음 게임)에 다시 보낸다.
library;

import 'dart:convert';

import 'backend.dart';
import 'platform/platform.dart' as platform;

/// 아주 작은 키-값 저장소 (웹: localStorage, 테스트: 메모리).
abstract class KeyValueStore {
  String? read(String key);
  void write(String key, String value);

  /// 기기 저장소 (웹이면 localStorage, 저장 불가 환경이면 메모리).
  static KeyValueStore device() => platform.deviceStore();
}

class MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};
  @override
  String? read(String key) => data[key];
  @override
  void write(String key, String value) => data[key] = value;
}

class ResultQueue {
  ResultQueue(this.store);

  /// 기기 저장소를 쓰는 기본 큐.
  factory ResultQueue.device() => ResultQueue(KeyValueStore.device());

  static const storageKey = 'xmas_pending_results';
  final KeyValueStore store;

  List<Map<String, dynamic>> load() {
    try {
      final raw = store.read(storageKey);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return [for (final x in list) if (x is Map) x.cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  void _save(List<Map<String, dynamic>> q) {
    try {
      store.write(storageKey, jsonEncode(q));
    } catch (_) {/* 저장 불가 환경 */}
  }

  /// 전송 전에 보관 (같은 세션은 교체).
  void enqueue(Map<String, dynamic> item) {
    final q = load().where((x) => x['session_id'] != item['session_id']).toList()..add(item);
    _save(q);
  }

  void dequeue(String sessionId) => _save(load().where((x) => x['session_id'] != sessionId).toList());

  int get length => load().length;

  bool _flushing = false;

  /// 보관된 결과를 모두 다시 보낸다. 서버가 응답한(상태 < 500) 항목만 지운다.
  /// 반환: 각 항목의 응답(연결 실패는 null).
  Future<List<Map<String, dynamic>?>> flush(GameBackend backend) async {
    if (_flushing) return const [];
    _flushing = true;
    try {
      final q = load();
      return await Future.wait(q.map((item) async {
        try {
          final res = await backend.submit(item);
          if (statusOf(res) < 500) dequeue(item['session_id'] as String);
          return res;
        } catch (_) {
          return null;
        }
      }));
    } finally {
      _flushing = false;
    }
  }

  /// 브라우저가 다시 온라인이 되면 flush (legacy: window 'online' 이벤트). 반환값을 호출하면 해제.
  void Function() flushWhenOnline(GameBackend backend) => platform.onOnline(() => flush(backend));
}
