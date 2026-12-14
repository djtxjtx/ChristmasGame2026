// GENERATED CODE — DO NOT EDIT. 생성: dart run tool/gen_game_registry.dart
// 새 게임: packages/games/_template 복사 → 이름 바꾸기 → 생성기 실행 → 다시 빌드.
// 각 게임은 deferred import 로 따로 내려받는다(그 게임 화면을 열 때만).
// ignore_for_file: library_prefixes, directives_ordering, unnecessary_import

import 'package:cg_game_kit/cg_game_kit.dart';

import 'package:cg_game__template/_template.dart' deferred as game__template;

/// 이 앱에 들어 있는 게임 (모듈 → 지연 로더). 게임 1개.
final GameRegistry gameRegistry = GameRegistry([
  GameRegistryEntry(
    module: '_template',
    packageName: 'cg_game__template',
    load: () async {
      await game__template.loadLibrary();
      return game__template.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1000),
      'taps': ResultField(type: 'int', min: 0, max: 5000),
    },
  ),
]);
