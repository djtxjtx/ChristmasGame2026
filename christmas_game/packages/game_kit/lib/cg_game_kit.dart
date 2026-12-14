/// 크리스마스 미션 미니게임 공통 프레임워크 (v4.0, Flutter).
///
/// 게임은 [MiniGame] 만 구현하고 [GameContext] 기능만 쓴다.
/// 학생 웹은 [GameHost] 하나를 붙이고 [GameBackend] 를 HTTP 로 구현한다.
library;

export 'src/backend.dart';
export 'src/clock.dart' show GameClock, GameLoop, GameTimer, TimeSource, monotonicSeconds;
export 'src/context.dart' show GameContext, FrameNotifier;
export 'src/controller.dart' show GameSessionController, GameMessage, MessageAction;
export 'src/host/game_host.dart';
export 'src/host/ui.dart' show EmojiBuilder, TextBuilder, CgColors;
export 'src/host/views.dart' show SlotBuilder, HudTextChip;
export 'src/hud.dart';
export 'src/input.dart';
export 'src/manifest.dart';
export 'src/mini_game.dart';
export 'src/phase.dart';
export 'src/registry.dart';
export 'src/retry_queue.dart';
export 'src/rng.dart';
export 'src/rules.dart';
export 'src/sound.dart';
export 'src/submit_guard.dart';
