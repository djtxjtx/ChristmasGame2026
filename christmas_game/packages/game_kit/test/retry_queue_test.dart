import 'dart:convert';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Map<String, dynamic> item(String sid) => {'session_id': sid, 'submit_key': 'k', 'result': {'score': 1}, 'client_elapsed': 1.0};

void main() {
  test('legacy 와 같은 저장 키·형식, 같은 세션은 교체', () {
    final store = MemoryStore();
    final q = ResultQueue(store);
    q.enqueue(item('a'));
    q.enqueue(item('b'));
    q.enqueue({...item('a'), 'client_elapsed': 2.0});
    expect(ResultQueue.storageKey, 'xmas_pending_results');
    final raw = jsonDecode(store.read('xmas_pending_results')!) as List;
    expect(raw.map((e) => e['session_id']), ['b', 'a']);
    expect(raw.last['client_elapsed'], 2.0);
    q.dequeue('b');
    expect(q.load().map((e) => e['session_id']), ['a']);
  });

  test('flush: 서버가 응답(<500)하면 지우고, 5xx·연결 실패면 남긴다', () async {
    final q = ResultQueue(MemoryStore());
    final be = RecordingBackend()..submitScript.addAll([200, 503, 'throw']);
    q.enqueue(item('ok'));
    q.enqueue(item('err5xx'));
    q.enqueue(item('offline'));
    final res = await q.flush(be);
    expect(res, hasLength(3));
    expect(res[2], isNull);
    expect(q.load().map((e) => e['session_id']), unorderedEquals(['err5xx', 'offline']));
    // 다시 보내면 남은 것도 처리
    await q.flush(be);
    expect(q.length, 0);
  });

  test('깨진 저장값은 빈 큐로', () {
    final store = MemoryStore()..write('xmas_pending_results', '{not json');
    expect(ResultQueue(store).load(), isEmpty);
  });

  test('SubmitGuard: 같은 세션은 한 번만', () {
    final g = SubmitGuard();
    expect(g.claim('s1'), isTrue);
    expect(g.claim('s1'), isFalse);
    expect(g.claim('s2'), isTrue);
    expect(g.claim(''), isFalse);
  });
}
