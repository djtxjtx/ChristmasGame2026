/// 테스트 전용 훅 (/__test/...). 환경변수 CG_TEST_HOOKS=1 일 때만 동작하고, 아니면 모든 경로가 404 이다.
/// **운영(행사) 서버에서는 절대 켜지 않는다.** Python 테스트(legacy_python/tests, CG_TARGET=dart)가
/// 실제 HTTP 로 Dart 서버를 검사할 때만 쓴다.
///
/// - POST /__test/clock           {"advance": 초}            → 서버 시계(clock.now)를 앞당김
/// - POST /__test/reload_modules  {"force": true}            → 게임 모듈 목록 다시 읽기
/// - POST /__test/rpc             {"fn": "모듈.함수", "args": [...], "kwargs": {...}}  또는  {"get": "모듈.상수"}
///   순수 함수·관리 함수를 그대로 호출해 결과를 돌려준다(업무 로직을 바꾸지 않는다).
///   튜플은 {"__tuple__": [...]} 로 주고받는다(Python 쪽에서 tuple 로 되돌림). DB 행은 dict 로 보낸다.
/// - 요청 헤더 X-CG-Test-Remote-Addr 로 접속 주소를 흉내 낼 수 있다(web.dart, 이 훅이 켜졌을 때만).
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart';
import 'config.dart';
import 'data_migrations.dart' as data_migrations;
import 'db.dart' as db;
import 'games_registry.dart' as games_registry;
import 'levels.dart' as levels;
import 'promo.dart' as promo;
import 'security.dart' as security;
import 'test_hooks_v35.dart';
import 'test_hooks_v36.dart';
import 'web.dart';

typedef RpcFn = Object? Function(List<Object?> args, Map<String, Object?> kw);

Object? _arg(List<Object?> a, Map<String, Object?> kw, int i, String name, [Object? dflt]) =>
    kw.containsKey(name) ? kw[name] : (i < a.length ? a[i] : dflt);

/// 호출할 수 있는 함수 목록 (Python 이름 → Dart 구현).
final Map<String, RpcFn> rpcFunctions = {
  'games_registry.load_modules': (a, kw) =>
      games_registry.loadModules(force: truthy(_arg(a, kw, 0, 'force', false))),
  'games_registry.get_module': (a, kw) => games_registry.getModule(_arg(a, kw, 0, 'name') as String?),
  'games_registry.effective_settings': (a, kw) => games_registry.effectiveSettings(
      _arg(a, kw, 0, 'manifest') as Map, _arg(a, kw, 1, 'saved'), _arg(a, kw, 2, 'difficulty') as String),
  'games_registry.validate_result': (a, kw) {
    final (ok, why, clean) = games_registry.validateResult(_arg(a, kw, 0, 'manifest') as Map,
        _arg(a, kw, 1, 'settings') as Map, _arg(a, kw, 2, 'result'), _arg(a, kw, 3, 'active_sec') as num);
    return PyTuple([ok, why, clean]);
  },
  'games_registry.stars_for': (a, kw) =>
      games_registry.starsFor(_arg(a, kw, 0, 'score') as num, _arg(a, kw, 1, 'settings') as Map),
  'levels.level_for_grade': (a, kw) =>
      levels.levelForGrade(_arg(a, kw, 0, 'grade') as String?, _arg(a, kw, 1, 'grade_check', 0)),
  'levels.level_for_student': (a, kw) => levels.levelForStudent(_arg(a, kw, 0, 'st') as Object),
  'levels.shifted': (a, kw) {
    final (lv, md, pct) = levels.shifted(_arg(a, kw, 0, 'base') as String?, _arg(a, kw, 1, 'step') as num);
    return PyTuple([lv, md, pct]);
  },
  'levels.apply_mode': (a, kw) => levels.applyMode(_arg(a, kw, 0, 'manifest') as Map,
      Map<String, Object?>.from(_arg(a, kw, 1, 'settings') as Map), _arg(a, kw, 2, 'mode') as String),
  'levels.migrate_v6': (a, kw) => levels.migrateV6(),
  'levels.level_names': (a, kw) => levels.levelNames(),
  'data_migrations.run_all': (a, kw) => data_migrations.runAll(),
  'promo.promo_dir': (a, kw) => promo.promoDir(),
  'config.data_dir': (a, kw) => dataDir(),
  'security.reset_key_cache': (a, kw) {
    security.resetKeyCache();
    return null;
  },
  // v3.6~v3.8 (event_state, final_results, treasure, tag_setup, shop, bootstrap)
  ...v36to38RpcFunctions,
  // v3.4~v3.6 (roster, help_i18n, crowd, play, shop, pickup, supervisor, netinfo, app.url_map)
  ...v34to36RpcFunctions,
};

/// 읽을 수 있는 상수 목록.
final Map<String, Object? Function()> rpcConstants = {
  'levels.LEVEL_KEYS': () => levels.levelKeys,
  'levels.ALL_GRADES': () => levels.allGrades,
  'config.GAMES_DIR': () => Config.instance.gamesDir,
  'config.EXTRA_GAMES_DIRNAME': () => extraGamesDirname,
  'config.STATIC_DIR': () => Config.instance.staticDir,
  ...v34to36RpcConstants,
};

/// JSON 으로 보낼 수 있게 바꾼다 (튜플 표시, DB 행 → dict, Set → list).
Object? encodeRpc(Object? v) {
  if (v is PyTuple) return {'__tuple__': [for (final x in v.items) encodeRpc(x)]};
  if (v is db.Row) return encodeRpc(v.toMap());
  if (v is Map) return {for (final e in v.entries) '${e.key}': encodeRpc(e.value)};
  if (v is Set) return [for (final x in v) encodeRpc(x)];
  if (v is Iterable) return [for (final x in v) encodeRpc(x)];
  if (v is Record) throw ArgumentError('record 는 PyTuple 로 바꿔서 돌려주세요');
  return v;
}

/// Python 쪽에서 온 값: {"__tuple__": [...]} → PyTuple.
Object? decodeRpc(Object? v) {
  if (v is Map) {
    if (v.length == 1 && v.containsKey('__tuple__')) return PyTuple([for (final x in v['__tuple__'] as List) decodeRpc(x)]);
    return <String, Object?>{for (final e in v.entries) '${e.key}': decodeRpc(e.value)};
  }
  if (v is List) return [for (final x in v) decodeRpc(x)];
  return v;
}

void register(App app) {
  currentApp = app; // app.url_map 대역(test_hooks_v35.dart)
  Handler guard(Handler h) => (req) {
        // 훅이 꺼져 있으면 존재하지 않는 경로처럼 404.
        if (!Config.instance.testHooks) return httpError(404);
        return h(req);
      };

  app.route('/__test/clock', guard((req) {
    final adv = req.body()['advance'];
    if (adv is num) advanceClock(adv.toDouble());
    return jsonResponse({'ok': true, 'now': now()});
  }), methods: const ['GET', 'POST']);

  app.post('/__test/reload_modules', guard((req) {
    games_registry.resetCache();
    final mods = games_registry.loadModules(force: true);
    return jsonResponse({'ok': true, 'modules': mods.keys.toList()});
  }));

  app.post('/__test/rpc', guard((req) async {
    final b = req.body();
    try {
      if (b['get'] is String) {
        final c = rpcConstants[b['get']];
        if (c == null) return jsonResponse({'ok': false, 'error': 'unknown constant ${b['get']}'}, status: 404);
        return jsonResponse({'ok': true, 'result': encodeRpc(c())});
      }
      final fn = rpcFunctions[b['fn']];
      if (fn == null) return jsonResponse({'ok': false, 'error': 'unknown function ${b['fn']}'}, status: 404);
      final args = (decodeRpc(b['args'] ?? const []) as List).cast<Object?>();
      final kw = (decodeRpc(b['kwargs'] ?? const {}) as Map).cast<String, Object?>();
      var result = fn(args, kw);
      if (result is Future) result = await result; // 비동기 함수(서버 감시 등)
      return jsonResponse({'ok': true, 'result': encodeRpc(result)});
    } on PyValueError catch (e) {
      return jsonResponse({'ok': false, 'exc': 'ValueError', 'error': e.message}, status: 500);
    } catch (e, st) {
      return jsonResponse({'ok': false, 'exc': e.runtimeType.toString(), 'error': '$e', 'trace': '$st'}, status: 500);
    }
  }));
}

