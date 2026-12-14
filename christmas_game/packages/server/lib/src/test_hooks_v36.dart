/// /__test/rpc 로 부를 수 있는 v3.6~v3.8 함수들 (test_hooks.dart 의 rpcFunctions 에 합쳐진다).
/// 테스트 훅이 켜졌을 때(CG_TEST_HOOKS=1)만 쓰인다. 업무 로직은 바꾸지 않고 그대로 호출만 한다.
library;

import 'package:cg_core/cg_core.dart';

import 'bootstrap.dart' as bootstrap;
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'final_results.dart' as final_results;
import 'rank_groups.dart' as rank_groups;
import 'shop.dart' as shop;
import 'supervisor.dart' as supervisor;
import 'tag_setup.dart' as tag_setup;
import 'treasure.dart' as treasure;

typedef _Fn = Object? Function(List<Object?> args, Map<String, Object?> kw);

Object? _arg(List<Object?> a, Map<String, Object?> kw, int i, String name, [Object? dflt]) =>
    kw.containsKey(name) ? kw[name] : (i < a.length ? a[i] : dflt);

final Map<String, _Fn> v36to38RpcFunctions = {
  'bootstrap.init_all': (a, kw) {
    bootstrap.initAll(backup: truthy(_arg(a, kw, 0, 'backup', true)));
    return null;
  },
  'event_state.is_ended': (a, kw) => event_state.isEnded(),
  'event_state.shop_open': (a, kw) => event_state.shopOpen(),
  'event_state.status': (a, kw) => event_state.status(),
  'event_state.public_status': (a, kw) => event_state.publicStatus(),
  'event_state.grace_sec': (a, kw) => event_state.graceSec(),
  'event_state.grace_over': (a, kw) => event_state.graceOver(_arg(a, kw, 0, 'at') as num?),
  'event_state.can_start_game': (a, kw) => event_state.canStartGame(),
  'event_state.ended_at': (a, kw) => event_state.endedAt(),
  'event_state.now': (a, kw) => event_state.now(),
  'final_results.latest': (a, kw) => final_results.latest(),
  'final_results.compute': (a, kw) => final_results.compute(),
  'final_results.maybe_finalize': (a, kw) => final_results.maybeFinalize(),
  'final_results.recalc': (a, kw) => final_results.recalc(),
  'final_results.meta': (a, kw) => final_results.meta(),
  'final_results.awards_state': (a, kw) => final_results.awardsState(),
  'treasure.claim': (a, kw) {
    final (status, info) = treasure.claim(pyInt(_arg(a, kw, 0, 'student_id')), _arg(a, kw, 1, 'code') as String);
    return PyTuple([status, info]);
  },
  'treasure.in_ranking': (a, kw) => treasure.inRanking(),
  'treasure.score_sql': (a, kw) => treasure.scoreSql(),
  'treasure.student_summary': (a, kw) => treasure.studentSummary(_arg(a, kw, 0, 'student_id')),
  'tag_setup.csv_safe': (a, kw) => tag_setup.csvSafe(_arg(a, kw, 0, 'v')),
  'tag_setup.progress': (a, kw) => tag_setup.progress(_arg(a, kw, 0, 'cur') as String?),
  'tag_setup.rewrite_warning': (a, kw) => tag_setup.rewriteWarning(),
  'tag_setup.current_host': (a, kw) => tag_setup.currentHost(),
  // shop.available_coins(conn, student_id): Python 쪽 연결(conn)은 보낼 수 없으므로 Dart 연결로 읽는다.
  // 다른 모듈 함수 중 v3.7·v3.8 테스트가 부르는 것
  'rank_groups.position': (a, kw) => rank_groups.position(_arg(a, kw, 0, 'student_id')),
  'supervisor.status_snapshot': (a, kw) => supervisor.statusSnapshot((_arg(a, kw, 0, 'now') as num?)?.toDouble()),
  'shop.available_coins': (a, kw) => shop.availableCoins(db.connect(), _arg(a, kw, 1, 'student_id')),
};
