import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('GameClock: 일시정지 동안 시간이 흐르지 않는다', () {
    final t = FakeTime();
    final c = GameClock(t.call);
    expect(c.elapsed, 0);
    c.run(true);
    t.t += 3;
    expect(c.elapsed, closeTo(3, 1e-9));
    c.run(false); // 일시정지
    t.t += 100;
    expect(c.elapsed, closeTo(3, 1e-9));
    c.run(true); // 재개
    t.t += 2;
    expect(c.elapsed, closeTo(5, 1e-9));
    c.run(true); // 중복 호출 무시
    expect(c.elapsed, closeTo(5, 1e-9));
  });

  test('GameLoop: 타이머는 게임 시간 기준, dt 는 0.05 로 제한', () {
    final t = FakeTime();
    final c = GameClock(t.call)..run(true);
    final l = GameLoop(c);
    var fired = 0, every = 0;
    final dts = <double>[];
    l.after(2, () => fired++);
    l.every(1, () => every++);
    l.add(dts.add);
    t.t += 1.5;
    l.tick(1.5);
    expect(dts.last, 0.05);
    expect(fired, 0);
    expect(every, 1);
    c.run(false); // 일시정지: 실제 시간은 흘러도 타이머는 그대로
    t.t += 60;
    expect(fired, 0);
    c.run(true);
    t.t += 0.6;
    l.tick(0.016);
    expect(fired, 1);
    expect(every, 2);
    l.tick(0.016);
    expect(fired, 1, reason: 'after 는 한 번만');
  });

  test('GameLoop: 해제·clear', () {
    final c = GameClock(FakeTime().call)..run(true);
    final l = GameLoop(c);
    var n = 0;
    final off = l.add((_) => n++);
    l.tick(0.01);
    off();
    l.tick(0.01);
    expect(n, 1);
    final timer = l.after(0, () => n += 10);
    timer.cancel();
    l.tick(0.01);
    expect(n, 1);
    l.add((_) => n++);
    l.clear();
    l.tick(0.01);
    expect(n, 1);
    expect(l.isEmpty, isTrue);
  });

  test('GameLoop: 게임 코드 예외가 다른 루프를 막지 않는다', () {
    final l = GameLoop(GameClock(FakeTime().call)..run(true));
    var n = 0;
    final errors = [];
    l.add((_) => throw StateError('x'));
    l.add((_) => n++);
    l.tick(0.01, onError: (e, _) => errors.add(e));
    expect(n, 1);
    expect(errors, hasLength(1));
  });
}
