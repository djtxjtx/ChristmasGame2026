/// /__test/rpc 로 부를 수 있는 v3.4~v3.6 함수들 (roster, help_i18n, crowd, play, shop, pickup, supervisor, netinfo …).
/// test_hooks.dart 의 rpcFunctions / rpcConstants 에 합쳐진다. 테스트 훅이 켜졌을 때(CG_TEST_HOOKS=1)만 쓰인다.
/// 업무 로직은 바꾸지 않고 그대로 호출만 한다.
///
/// 몇 가지는 Python 테스트가 Python 내부(스레드·monkeypatch)를 직접 다루던 것을 Dart 쪽 같은 기능으로 옮겨 준다:
/// - supervisor.ServerSupervisor: 이 서버 프로세스 안에서 실제 HTTP 서버를 하나 더 띄워 감시 → 강제 종료 → 자동 재시작을 확인.
/// - supervisor.AutoBackup(clock=…): Python 쪽 가짜 시계 값을 tick 마다 넘겨 받는다.
/// - roster.security.enc_pin 바꿔 끼우기: Python 테스트 프로세스의 콜백 주소로 HTTP 호출(roster.encPinImpl 연결점).
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';

import 'crowd.dart' as crowd;
import 'event_state.dart' as event_state;
import 'help_i18n.dart' as help_i18n;
import 'netinfo.dart' as netinfo;
import 'pickup.dart' as pickup;
import 'play.dart' as play;
import 'promo.dart' as promo;
import 'roster.dart' as roster;
import 'security.dart' as security;
import 'server.dart' as server;
import 'shop.dart' as shop;
import 'supervisor.dart' as supervisor;
import 'web.dart';

typedef _Fn = Object? Function(List<Object?> args, Map<String, Object?> kw);

Object? _arg(List<Object?> a, Map<String, Object?> kw, int i, String name, [Object? dflt]) =>
    kw.containsKey(name) ? kw[name] : (i < a.length ? a[i] : dflt);

final Map<int, supervisor.ServerSupervisor> _sups = {};
final Map<int, List<String>> _supEvents = {};
final Map<int, supervisor.AutoBackup> _backups = {};
final Map<int, List<double>> _backupClock = {};
var _nextHandle = 1;

/// App 의 라우트 목록 (Flask app.url_map.iter_rules() 대역).
App? currentApp;

PyTuple _t(List<Object?> items) => PyTuple(items);

Map<String, Object?> _snapPublic(Map<String, Map<String, Object?>> snap) => {
      for (final e in snap.entries) e.key: {...e.value, '_members': (e.value['_members'] as Set).toList()}
    };

/// Python 콜백(테스트 프로세스의 작은 HTTP 서버)을 부른다. 예외는 Python 쪽 메시지로 다시 던진다.
Future<Object?> _callPython(String url, String name, List<Object?> args) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse(url));
    final body = utf8.encode(jsonEncode({'name': name, 'args': args}));
    req.headers.contentType = ContentType.json;
    req.contentLength = body.length;
    req.add(body);
    final resp = await req.close();
    final out = jsonDecode(await utf8.decodeStream(resp)) as Map;
    if (out['ok'] != true) throw StateError('python override ${out['exc']}: ${out['error']}');
    return out['result'];
  } finally {
    client.close(force: true);
  }
}

final Map<String, _Fn> v34to36RpcFunctions = {
  // ---- roster
  'roster.is_easy_pin': (a, kw) => roster.isEasyPin(_arg(a, kw, 0, 'pin')),
  'roster.generate_pin': (a, kw) => roster.generatePin(),
  'roster.fails_clear': (a, kw) {
    roster.fails.clear();
    return null;
  },
  'roster.normalize_grade': (a, kw) => roster.normalizeGrade(_arg(a, kw, 0, 'v')),
  // monkeypatch(roster.security, "enc_pin", fn) → url 이 있으면 그 Python 함수로, null 이면 원래대로
  'roster.set_enc_pin_override': (a, kw) {
    final url = _arg(a, kw, 0, 'url') as String?;
    roster.encPinImpl = url == null
        ? security.encPin
        : (pin) async => pyStr(await _callPython(url, 'roster.security.enc_pin', [pin]));
    return null;
  },
  // ---- help_i18n
  'help_i18n.seed_items': (a, kw) => help_i18n.seedItems(),
  'help_i18n.norm_lang': (a, kw) => help_i18n.normLang(_arg(a, kw, 0, 'v')),
  'help_i18n.merged_items': (a, kw) => help_i18n.mergedItems(),
  // ---- games_registry (카드 번역)
  'games_registry.clean_cards': (a, kw) {
    final (cards, errs) = cleanCards(_arg(a, kw, 0, 'cards'));
    return _t([cards, errs]);
  },
  // ---- crowd
  'crowd.invalidate': (a, kw) {
    crowd.invalidate();
    return null;
  },
  'crowd.snapshot': (a, kw) => _snapPublic(crowd.snapshot(cached: truthy(_arg(a, kw, 1, 'cached', false)))),
  'crowd.recommend': (a, kw) => crowd.recommend(pyInt(_arg(a, kw, 0, 'student_id'))),
  'crowd.thresholds': (a, kw) => crowd.thresholds(),
  'crowd.level_for': (a, kw) {
    final (lv, v) = crowd.levelFor(pyInt(_arg(a, kw, 0, 'count')), pyInt(_arg(a, kw, 1, 'limit')));
    return _t([lv, v]);
  },
  // ---- play
  'play.touch_session': (a, kw) {
    play.touchSession(_arg(a, kw, 0, 'sid') as String);
    return null;
  },
  'play.next_hint': (a, kw) => play.nextHint(pyInt(_arg(a, kw, 0, 'student_id'))),
  // owner_ok 는 Python 함수라 보낼 수 없다 → Python 대역이 세션 행으로 미리 계산한 참/거짓을 넘긴다.
  'play.abandon_session': (a, kw) {
    final allowed = truthy(_arg(a, kw, 1, 'owner_ok'));
    return play.abandonSession(_arg(a, kw, 0, 'sid') as String, (_) => allowed);
  },
  // ---- shop / event_state
  'shop.approve': (a, kw) {
    final (ok, msg) = shop.approve(pyInt(_arg(a, kw, 0, 'order_id')));
    return _t([ok, msg]);
  },
  'shop.reject': (a, kw) {
    final (ok, msg) = shop.reject(pyInt(_arg(a, kw, 0, 'order_id')), pyStr(_arg(a, kw, 1, 'reason', '')));
    return _t([ok, msg]);
  },
  'shop.deliver': (a, kw) {
    final (ok, msg) = shop.deliver(pyInt(_arg(a, kw, 0, 'order_id')));
    return _t([ok, msg]);
  },
  'event_state.end_event': (a, kw) => event_state.endEvent(),
  'event_state.resume_event': (a, kw) => event_state.resumeEvent(),
  'event_state.set_shop_closed': (a, kw) {
    event_state.setShopClosed(truthy(_arg(a, kw, 0, 'closed')));
    return null;
  },
  // ---- pickup
  'pickup.ensure_schema': (a, kw) {
    pickup.ensureSchema();
    return null;
  },
  'pickup.lookup': (a, kw) {
    final (ok, msg, info) = pickup.lookup(_arg(a, kw, 0, 'code'));
    return _t([ok, msg, info]);
  },
  'pickup.unpicked': (a, kw) => pickup.unpicked(),
  // ---- netinfo
  'netinfo.base_url': (a, kw) => netinfo.baseUrl(),
  'netinfo.server_ip': (a, kw) => netinfo.serverIp(),
  // ---- supervisor
  'supervisor.ip_warning': (a, kw) => supervisor.ipWarning(),
  'supervisor.status_snapshot': (a, kw) => supervisor.statusSnapshot((_arg(a, kw, 0, 'now') as num?)?.toDouble()),
  'supervisor.reset_tag_host_cache': (a, kw) {
    supervisor.resetTagHostCache(_arg(a, kw, 0, 'v') as String?);
    return null;
  },
  'supervisor.auto_backup_dir': (a, kw) => supervisor.autoBackupDir(),
  'supervisor.prevent_sleep': (a, kw) => supervisor.preventSleep(),
  'supervisor.allow_sleep': (a, kw) => supervisor.allowSleep(),
  'supervisor.on_battery': (a, kw) => supervisor.onBattery(),
  'supervisor.set_autostart': (a, kw) =>
      supervisor.setAutostart(truthy(_arg(a, kw, 0, 'enabled')), _arg(a, kw, 1, 'folder') as String?),
  'supervisor.autostart_enabled': (a, kw) => supervisor.autostartEnabled(_arg(a, kw, 0, 'folder') as String?),
  'supervisor.startup_folder': (a, kw) => supervisor.startupFolder(),
  // AutoBackup: Python 쪽 시계 값(now)을 함께 받는다
  'supervisor.auto_backup_new': (a, kw) {
    final h = _nextHandle++;
    final box = [(pyFloat(_arg(a, kw, 0, 'now')))];
    _backupClock[h] = box;
    _backups[h] = supervisor.AutoBackup(
        interval: pyInt(_arg(a, kw, 1, 'interval', supervisor.backupIntervalSec)),
        keep: pyInt(_arg(a, kw, 2, 'keep', supervisor.backupKeep)),
        clock: () => box[0]);
    return h;
  },
  'supervisor.auto_backup_tick': (a, kw) {
    final h = pyInt(_arg(a, kw, 0, 'handle'));
    _backupClock[h]![0] = pyFloat(_arg(a, kw, 1, 'now'));
    return _backups[h]!.tick();
  },
  'supervisor.auto_backup_now': (a, kw) {
    final h = pyInt(_arg(a, kw, 0, 'handle'));
    _backupClock[h]![0] = pyFloat(_arg(a, kw, 1, 'now'));
    return _backups[h]!.backupNow();
  },
  // ServerSupervisor: 이 프로세스 안에 감시되는 HTTP 서버를 하나 더 띄운다(같은 앱 라우트).
  'supervisor.supervisor_start': (a, kw) async {
    final h = _nextHandle++;
    final events = _supEvents[h] = <String>[];
    final app = server.createApp();
    final sup = supervisor.ServerSupervisor(app.call, pyInt(_arg(a, kw, 0, 'port')), host: '127.0.0.1', onEvent: events.add);
    await sup.start();
    _sups[h] = sup;
    return h;
  },
  'supervisor.supervisor_state': (a, kw) {
    final h = pyInt(_arg(a, kw, 0, 'handle'));
    final sup = _sups[h]!;
    return {
      'srv_id': sup.srv == null ? null : identityHashCode(sup.srv),
      'restarts': sup.restarts,
      'last_restart_msg': sup.lastRestartMsg,
      'running': sup.running,
      'events': _supEvents[h],
    };
  },
  // 감시 중인 서버를 강제로 닫는다(Python 테스트의 srv.close() = 서버 스레드 강제 종료). 감시는 계속된다.
  'supervisor.supervisor_kill_server': (a, kw) async {
    final sup = _sups[pyInt(_arg(a, kw, 0, 'handle'))]!;
    final s = sup.srv;
    if (s != null && identityHashCode(s) == pyInt(_arg(a, kw, 1, 'srv_id'))) await s.close();
    return null;
  },
  'supervisor.supervisor_stop': (a, kw) async {
    await _sups[pyInt(_arg(a, kw, 0, 'handle'))]!.stop();
    return null;
  },
  // ---- promo (로그인 카드 인쇄 슬롯 확인용)
  'promo.resolve_slots': (a, kw) => promo.resolveSlots([for (final k in _arg(a, kw, 0, 'keys') as List) '$k'],
      variant: '${_arg(a, kw, 1, 'variant', 's')}', countStats: truthy(_arg(a, kw, 2, 'count_stats', true))),
  // ---- app.url_map (Flask 규칙 목록 대역)
  'app.url_rules': (a, kw) => currentApp?.ruleList() ?? const [],
};

final Map<String, Object? Function()> v34to36RpcConstants = {
  'roster.FAIL_LIMIT': () => roster.failLimit,
  'roster.FAIL_WINDOW': () => roster.failWindow,
  'roster.CARDS_PER_PAGE': () => roster.cardsPerPage,
  'roster.MAX_ROWS': () => roster.maxRows,
  'help_i18n.TEXT_MAX': () => help_i18n.textMax,
  'help_i18n.LANGS': () => help_i18n.langs,
  'games_registry.CARD_TEXT_MAX': () => cardTextMax,
  'games_registry.CARD_TRANS_MAX': () => cardTransMax,
  'crowd.WINDOW_SEC': () => crowd.windowSec,
  'crowd.CACHE_SEC': () => crowd.cacheSec,
  'supervisor.IP_CHANGED_MSG': () => supervisor.ipChangedMsg,
  'supervisor.BATTERY_MSG': () => supervisor.batteryMsg,
  'supervisor.BACKUP_INTERVAL_SEC': () => supervisor.backupIntervalSec,
  'supervisor.BACKUP_KEEP': () => supervisor.backupKeep,
  'pickup.CODE_MIN': () => pickup.codeMin,
  'pickup.CODE_MAX': () => pickup.codeMax,
};
