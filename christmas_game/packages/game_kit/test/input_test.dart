import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('스와이프 방향 (legacy 규칙: 짧으면 탭, 큰 축 기준)', () {
    expect(swipeDirection(const Offset(10, 5)), isNull);
    expect(swipeDirection(const Offset(30, 5)), SwipeDir.right);
    expect(swipeDirection(const Offset(-30, 29)), SwipeDir.left);
    expect(swipeDirection(const Offset(3, -40)), SwipeDir.up);
    expect(swipeDirection(const Offset(3, 40)), SwipeDir.down);
    expect(swipeDirection(const Offset(10, 0), minDist: 8), SwipeDir.right);
  });

  test('한 손가락만 추적', () {
    final t = SinglePointerTracker();
    expect(t.down(1, Offset.zero), isTrue);
    expect(t.down(2, const Offset(5, 5)), isFalse);
    expect(t.move(2, const Offset(9, 9)), isNull);
    expect(t.move(1, const Offset(3, 4)), const Offset(3, 4));
    expect(t.up(2, Offset.zero), isNull);
    expect(t.up(1, const Offset(40, 0))!.delta, const Offset(40, 0));
    expect(t.down(2, Offset.zero), isTrue);
  });

  testWidgets('GameTouchArea: 스와이프·비활성', (tester) async {
    final dirs = <SwipeDir>[];
    var enabled = true;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: GameTouchArea(onSwipe: dirs.add, enabled: () => enabled, child: const SizedBox.expand()),
    ));
    await tester.dragFrom(const Offset(200, 300), const Offset(0, -100));
    expect(dirs, [SwipeDir.up]);
    enabled = false;
    await tester.dragFrom(const Offset(200, 300), const Offset(100, 0));
    expect(dirs, [SwipeDir.up]);
  });

  test('GameRandom: 같은 시드 → 같은 순서', () {
    final a = GameRandom(5), b = GameRandom(5);
    expect(List.generate(5, (_) => a.nextInt(100)), List.generate(5, (_) => b.nextInt(100)));
    expect(GameRandom.fromString('abc').seed, GameRandom.fromString('abc').seed);
    expect(GameRandom.fromString('abc').seed, isNot(GameRandom.fromString('abd').seed));
  });
}
