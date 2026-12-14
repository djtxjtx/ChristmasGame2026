import 'package:cg_game_harness/fake_backend.dart';
import 'package:cg_game_harness/src/generated/game_manifests.g.dart';
import 'package:cg_game_harness/src/generated/game_registry.g.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('생성된 레지스트리·manifest 에 템플릿이 있다', () {
    expect(gameRegistry['_template'], isNotNull);
    expect(GameManifest.parse(gameManifests['_template']!).module, '_template');
  });

  test('가짜 서버: legacy 와 같은 응답 모양 + 검증', () async {
    final be = FakeBackend(manifest: GameManifest.parse(gameManifests['_template']!), level: 'lv3', mode: 'challenge');
    final info = await be.info('_template', preview: true);
    expect(info['ok'], isTrue);
    expect((info['shift_options'] as Map)['0']['mode'], 'challenge');
    final s = await be.start({'game_id': '_template', 'preview': true, 'shift': 0});
    expect(s['settings']['time_limit'], 16); // 도전 모드 −20%
    // 너무 빨리 끝남 → 422
    final bad = await be.submit({'session_id': s['session_id'], 'submit_key': s['submit_key'], 'result': {'score': 1, 'taps': 1}});
    expect(bad['_status'], 422);
    expect(bad['ok'], isFalse);
    final wrongKey = await be.submit({'session_id': s['session_id'], 'submit_key': 'x', 'result': {'score': 1}});
    expect(wrongKey['_status'], 403);
  });
}
