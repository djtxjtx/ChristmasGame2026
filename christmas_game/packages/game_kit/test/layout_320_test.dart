// 320×568 (가장 작은 휴대폰) 화면 배치: 시작 버튼이 스크롤 없이 보이는지, HUD 글자가 잘리지 않는지.
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Widget _host(RecordingBackend be, ProbeGame game, {ValueChanged<GameSessionController>? onController}) => WidgetsApp(
      color: const Color(0xFF000000),
      builder: (_, _) => GameHost(
        gameId: 'g1',
        preview: false,
        backend: be,
        registry: probeRegistry(game),
        resultQueue: ResultQueue(MemoryStore()),
        lowFx: true,
        onController: onController,
        helpButtonBuilder: (_, _) => const SizedBox(height: 64, child: Text('🙋 선생님 도와주세요')),
        slotBuilder: (_, slot) => SizedBox(height: 100, child: Text('promo $slot')),
        onExit: () {},
      ),
    );

void main() {
  testWidgets('320×568: 그림 카드 글이 여러 줄로 접혀도 [▶ 시작하기] 가 스크롤 없이 화면 안', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final be = RecordingBackend()
      ..description = '아주 긴 설명 ' * 20
      ..cards = [
        for (var i = 0; i < 4; i++)
          {'icon': '⭐', 'gesture': 'tap', 'text': '화면 아래쪽 썰매를 좌우로 끌어서 떨어지는 선물을 받아요 $i', 'text_ru': 'Перетащи сани влево и вправо $i'},
      ];
    await tester.pumpWidget(_host(be, ProbeGame()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final start = find.text('▶ 시작하기');
    expect(start, findsOneWidget);
    final r = tester.getRect(start);
    expect(r.bottom, lessThanOrEqualTo(568), reason: '시작 버튼 글자가 첫 화면 안 ($r)');
    expect(r.top, greaterThanOrEqualTo(0));
    // 카드 내용은 스크롤 영역 안에서 화면 밖까지 이어진다(= 정말 길었다)
    expect(tester.getRect(find.text('promo game_intro')).top, greaterThan(568));
    // 시작 버튼은 누를 수 있다
    await tester.tap(start);
    await tester.pump();
    expect(be.calls.any((c) => c.startsWith('start')), isTrue);
    expect(tester.takeException(), isNull);
  });

  test('HUD 글자 칩: 넓으면 15px 한 줄, 좁으면 작은 글씨·두 줄 (잘라 버리지 않음)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(HudTextChip.fit('🧝 3', 200), (15.0, 1));
    final (fs, lines) = HudTextChip.fit('🎁 1/2  🔑 0/1', 70);
    expect(fs, lessThan(15));
    expect(lines, 2);
  });

  testWidgets('320px HUD: 점수·시간·게임 글자 모두 보이고 넘침 없음', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final be = RecordingBackend();
    final game = ProbeGame();
    GameSessionController? c;
    await tester.pumpWidget(_host(be, game, onController: (x) => c = x));
    await tester.pump();
    await tester.tap(find.text('▶ 시작하기'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    c!.hud.value = const HudState(score: 0, time: 9, text: '🎁 1/2  🔑 0/1');
    await tester.pump();
    expect(find.text('점수 0'), findsOneWidget);
    expect(find.text('⏱ 9'), findsOneWidget);
    final t = find.text('🎁 1/2  🔑 0/1');
    expect(t, findsOneWidget);
    expect(tester.getRect(t).right, lessThanOrEqualTo(320));
    final para = tester.renderObject<RenderParagraph>(t);
    expect(para.didExceedMaxLines, isFalse, reason: '글자가 잘리지 않음');
    expect(para.maxLines, 2, reason: '테스트 글꼴(Ahem, 1em 폭)에서는 두 줄로 접힘');
    expect(tester.takeException(), isNull);
  });
}
