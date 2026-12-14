// Playwright·브라우저 콘솔에서 하네스 상태를 읽는 창구: window.cgHarness
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:cg_game_kit/cg_game_kit.dart';

import 'fake_backend.dart';

void installBridge(GameSessionController Function() c, FakeBackend backend) {
  final o = JSObject();
  void fn(String name, String Function() f) => o.setProperty(name.toJS, (() => f().toJS).toJS);
  fn('phase', () => c().phase.name);
  fn('elapsed', () => c().clock.elapsed.toStringAsFixed(3));
  fn('targets', () => jsonEncode([for (final t in c().debugTargetsGlobal()) [t.dx, t.dy]]));
  fn('result', () => jsonEncode(backend.lastResult));
  fn('submitItem', () => jsonEncode(c().lastSubmitItem));
  fn('submitCalls', () => '${backend.submitCalls}');
  fn('hud', () => jsonEncode({'score': c().hud.value.score, 'time': c().hud.value.time, 'text': c().hud.value.text}));
  fn('settings', () => jsonEncode(c().ctx?.settings ?? c().session?['settings']));
  fn('problems', () => jsonEncode(c().resultProblems));
  fn('pending', () => '${c().queue.length}');
  globalContext.setProperty('cgHarness'.toJS, o);
}
