/// 게임에 주어지는 모든 기능 (legacy framework.js 의 ctx).
library;

import 'package:flutter/widgets.dart';

import 'clock.dart';
import 'hud.dart';
import 'platform/platform.dart' as platform;
import 'rng.dart';
import 'sound.dart';

/// 프레임워크 쪽 연결 (GameSessionController 가 구현). 게임은 쓰지 않는다.
abstract class GameContextHost {
  bool get isPlaying;
  bool get isPaused;
  void finishGame(Map<String, Object?> result);
  void setHud(HudState hud);
}

/// 매 프레임 알림.
class FrameNotifier extends ChangeNotifier {
  void tick() => notifyListeners();
}

class GameContext {
  GameContext({
    required this.host,
    required this.gameId,
    required this.module,
    required this.settings,
    required this.level,
    required this.mode,
    required this.preview,
    required this.lowFx,
    required this.loopRunner,
    required this.random,
    required this.sound,
  });

  final GameContextHost host;

  /// DB 게임 ID (games.id). 기록 기준.
  final String gameId;

  /// 모듈 이름 (manifest.module).
  final String module;

  /// 이번 판의 실제 설정값 — 서버가 단계(lv1~lv6)·관리자 수정값·보조/도전 모드까지 적용해 보낸 값.
  /// 게임은 이 값만 믿는다 (manifest default_settings 를 직접 읽지 않는다).
  final Map<String, dynamic> settings;

  /// `lv1` ~ `lv6`
  final String level;

  /// `normal` | `assist`(lv1 한 단계 쉽게) | `challenge`(lv6 한 단계 어렵게)
  final String mode;

  /// 관리자 테스트 플레이 (기록·보상 없음)
  final bool preview;

  /// 저사양 모드: 반짝이·파티클·그림자 등을 줄인다.
  final bool lowFx;

  final GameLoop loopRunner;

  /// 시드가 있는 난수 (세션마다 다름, 하네스 `?seed=` 로 고정 가능).
  final GameRandom random;

  /// 효과음 (사용자 터치 후에만, 일시정지 중 무음).
  final GameSound sound;

  // ---------------- 단계 ----------------

  int get levelNum => int.tryParse(level.replaceFirst('lv', '')) ?? 1;

  /// lv1·보조 모드: 모든 터치 대상 64px 이상 (CLAUDE.md 규칙 12).
  bool get bigTouch => levelNum == 1 || mode == 'assist';

  /// 터치 대상 최소 크기(논리 px): bigTouch 면 64, 아니면 48.
  double get minTouch => bigTouch ? 64 : 48;

  /// 숫자 설정값 (없으면 [fallback]).
  double setting(String key, [double fallback = 0]) => (settings[key] as num?)?.toDouble() ?? fallback;
  int settingInt(String key, [int fallback = 0]) => (settings[key] as num?)?.round() ?? fallback;
  bool settingBool(String key, [bool fallback = false]) => settings[key] is bool ? settings[key] as bool : fallback;

  // ---------------- 시간 ----------------

  /// 일시정지를 뺀 경과 시간(초).
  double get elapsed => loopRunner.clock.elapsed;

  /// 매 프레임 `fn(dt)` — 플레이 중에만 불린다 (일시정지·백그라운드에서 자동 정지). 반환값 호출 시 해제.
  void Function() loop(void Function(double dt) fn) => loopRunner.add(fn);

  /// 게임 시간 [seconds] 뒤 한 번 (일시정지 동안은 흐르지 않음).
  GameTimer after(double seconds, void Function() fn) => loopRunner.after(seconds, fn);

  /// 게임 시간 [seconds] 마다.
  GameTimer every(double seconds, void Function() fn) => loopRunner.every(seconds, fn);

  bool get isPaused => host.isPaused;
  bool get isPlaying => host.isPlaying;

  /// 매 프레임 알림 — `CustomPainter(repaint: ctx.frame)` 로 쓰면 플레이 중 매 프레임 다시 그린다.
  final FrameNotifier frame = FrameNotifier();

  // ---------------- 화면 크기 ----------------

  /// 게임 영역 크기 (HUD 아래 전체). 회전·주소창 변화 때 바뀐다.
  final ValueNotifier<Size> sizeNotifier = ValueNotifier(Size.zero);
  Size get size => sizeNotifier.value;
  double get width => size.width;
  double get height => size.height;

  /// 크기 변화 알림. 반환값 호출 시 해제.
  void Function() onResize(void Function(Size size) fn) {
    void l() => fn(sizeNotifier.value);
    sizeNotifier.addListener(l);
    return () => sizeNotifier.removeListener(l);
  }

  // ---------------- 표시·피드백 ----------------

  HudState _hud = const HudState();

  /// 상단 점수·남은 시간·글자. 준 값만 바뀐다. 예: `ctx.hud(score: 3, time: 12.4)`.
  void hud({num? score, double? time, String? text}) {
    _hud = _hud.merge(score: score, time: time, text: text);
    host.setHud(_hud);
  }

  /// 진동 (지원 기기만, 실패해도 조용히 넘어감). lowFx 여도 진동은 유지.
  void vibrate([int ms = 30]) {
    if (host.isPlaying) platform.vibrate(ms);
  }

  /// 게임 자산 경로: 게임 패키지의 `assets/<path>` (pubspec flutter.assets 에 등록해야 함).
  /// `Image.asset(ctx.asset('x.png'))` 처럼 쓴다.
  String asset(String path) => 'packages/cg_game_$module/assets/${path.replaceFirst(RegExp(r'^/+'), '')}';

  // ---------------- 끝내기 ----------------

  /// 게임이 끝났을 때 부른다 → 프레임워크가 end() → 결과 제출 → 결과 화면.
  ///
  /// 결과 키는 manifest `result_schema` 와 정확히 같아야 한다 (서버가 같은 규칙으로 검증).
  /// 예: `ctx.finish(score, {'taps': taps})` → `{"score": score, "taps": taps}`.
  /// 여러 번 불러도 한 번만 처리된다.
  void finish(int score, [Map<String, num> detail = const {}]) => host.finishGame({'score': score, ...detail});

  // ---------------- 자동 테스트 도움 ----------------

  List<Offset> Function()? _debugTargets;

  /// (선택) 자동 테스트(하네스·Playwright)가 누를 지점 목록 — 게임 영역 좌표.
  /// 실제 플레이에는 영향이 없다.
  void setDebugTargets(List<Offset> Function() targets) => _debugTargets = targets;
  List<Offset> debugTargets() => _debugTargets?.call() ?? const [];

  bool _disposed = false;
  bool get disposed => _disposed;

  /// 프레임워크가 게임 정리 후 부른다. (화면이 아직 구독 중일 수 있어 알림 객체는 GC 에 맡긴다.)
  void dispose() {
    _disposed = true;
    _debugTargets = null;
  }
}
