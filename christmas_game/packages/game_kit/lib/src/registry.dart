/// 모듈 이름 → 게임 코드 지연 로딩 (Dart deferred import).
///
/// 이 파일을 쓰는 코드(`lib/src/generated/game_registry.g.dart`)는 tool/gen_game_registry.dart 가 만든다.
/// 손으로 고치지 않는다.
library;

import 'manifest.dart';
import 'mini_game.dart';

typedef GameFactory = MiniGame Function();

/// 게임 하나의 등록 정보.
class GameRegistryEntry {
  const GameRegistryEntry({
    required this.module,
    required this.packageName,
    required this.load,
    this.resultSchema = const {},
  });

  /// manifest.module (= 폴더 이름).
  final String module;

  /// pubspec name (`cg_game_<module>`).
  final String packageName;

  /// `await lib.loadLibrary(); return lib.createGame;` — 이 게임 화면을 열 때만 게임 코드를 내려받는다.
  final Future<GameFactory> Function() load;

  /// manifest result_schema (보내기 전 키 확인용).
  final Map<String, ResultField> resultSchema;
}

class GameRegistry {
  GameRegistry(Iterable<GameRegistryEntry> entries) : _entries = {for (final e in entries) e.module: e};

  final Map<String, GameRegistryEntry> _entries;

  GameRegistryEntry? operator [](String module) => _entries[module];

  Iterable<String> get modules => _entries.keys;

  /// 모듈 → 지연 로더.
  Map<String, Future<GameFactory> Function()> get loaders => {for (final e in _entries.values) e.module: e.load};
}
