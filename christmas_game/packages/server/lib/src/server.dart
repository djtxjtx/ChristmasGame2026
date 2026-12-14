/// 웹 서버 조립 (Python app/server.py): 학생용 모바일 사이트, 학생 API, NFC 태그 라우팅, 정적 파일.
/// 다른 모듈의 라우트는 [registerModules] 의 목록 한 곳에서 등록한다.
library;

import 'dart:convert';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'admin_api.dart' as admin_api;
import 'awards.dart' as awards;
import 'clock.dart';
import 'config.dart';
import 'crowd.dart' as crowd;
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'final_results.dart' as final_results;
import 'games_registry.dart' as games_registry;
import 'help_i18n.dart' as help_i18n;
import 'helpers.dart';
import 'levels.dart' as levels;
import 'notice_feed.dart' as notice_feed;
import 'phone_preview.dart' as phone_preview;
import 'pickup.dart' as pickup;
import 'print_data.dart' as print_data;
import 'play.dart' as play;
import 'promo.dart' as promo;
import 'rank_groups.dart' as rank_groups;
import 'roster.dart' as roster;
import 'security.dart' as security;
import 'shop.dart' as shop;
import 'student_web.dart' as student_web;
import 'supervisor.dart' as supervisor;
import 'tag_setup.dart' as tag_setup;
import 'test_hooks.dart' as test_hooks;
import 'treasure.dart' as treasure;
import 'web.dart';

/// 모듈별 라우트 등록 목록 (Python server.register 끝부분의 register_* 호출과 같은 자리).
/// 새 모듈을 이식하면 여기에 한 줄 추가한다.
final List<void Function(App)> registerModules = [
  admin_api.register,
  roster.registerRoster, // v3.5 명단 일괄 등록·로그인 카드·바로 로그인 QR(/l/<token>)
  help_i18n.register, // v3.4 도움말 번역 ru·zh + 내 정보(/me)
  rank_groups.register, // v3.4 학년대별 랭킹
  pickup.register, // v3.6 선물 교환 일괄 승인·수령 확인
  final_results.register, // v3.6 최종 순위·시상·Excel·인증서·결과 백업
  notice_feed.register, // v3.7 전체 공지·도와주세요 + 주기 조회 응답에 xnotice 덧붙이기
  treasure.register, // v3.7 숨은 보물
  tag_setup.register, // v3.8 휴대폰 한 대로 태그 등록
  print_data.register, // v4.0 데스크톱 앱 PDF 인쇄용 데이터 (/api/admin/print_data/<종류>)
  phone_preview.register, // v4.0 휴대폰 화면 미리보기(320·375·430px, 관리자 전용)
  test_hooks.register, // CG_TEST_HOOKS=1 일 때만 동작(아니면 404). 운영에서는 켜지 않는다.
];

/// create_app(): 세션 키 설정 후 모든 라우트를 등록한 App.
App createApp() {
  setSessionKey(pyStr(db.getSetting('secret_key')));
  final app = App();
  register(app);
  return app;
}

final _mediaRe = RegExp(r'^[0-9a-f]{20}_(s|p)\.webp$');
final _slotKeyRe = RegExp(r'^[a-z_]{2,30}$');

const _orderStatusKeys = ['total', 'completed', 'remaining', 'rate', 'all_complete'];

List<Map<String, Object?>> notifications(db.Row st) {
  final out = <Map<String, Object?>>[
    for (final r in db.q(
        'SELECT o.id, o.status, o.reject_reason, p.name FROM orders o JOIN products p ON p.id=o.product_id '
        "WHERE o.student_id=? AND o.student_seen=0 AND o.status IN ('approved','rejected')",
        [st['id']]))
      {'type': 'order', 'id': r['id'], 'status': r['status'], 'product': r['name'], 'reason': pyOr(r['reject_reason'], '')}
  ];
  for (final r in db.q(
      "SELECT id, kind, delta, stars, activity, memo FROM coin_ledger WHERE student_id=? AND kind IN ('teacher','duel') "
      'AND student_seen=0 ORDER BY id',
      [st['id']])) {
    out.add({
      'type': 'award', 'kind': r['kind'], 'id': r['id'], 'coins': r['delta'], 'stars': r['stars'],
      'activity': pyOr(r['activity'], ''), 'memo': pyOr(r['memo'], ''),
    });
  }
  return out;
}

int? rankOf(Object? studentId) {
  final sc = treasure.scoreSql();
  final st = db.q1('SELECT $sc AS coins_earned, stars, created_at FROM students WHERE id=?', [studentId]);
  if (st == null) return null;
  // v3.4: 같은 코인 = 같은 순위
  return db.q1('SELECT COUNT(*)+1 AS r FROM students WHERE disabled=0 AND $sc>?', [st['coins_earned']])!.i('r');
}

List<Map<String, Object?>> rankingRows(int limit) {
  final sc = treasure.scoreSql();
  final rows = db.q(
      'SELECT id,name,grade,$sc AS coins_earned,stars FROM students WHERE disabled=0 '
      'ORDER BY $sc DESC, stars DESC, created_at ASC LIMIT ?',
      [limit]);
  final out = <Map<String, Object?>>[];
  Object? prev;
  var rank = 0;
  var first = true;
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    final key = r['coins_earned'];
    if (first || key != prev) {
      rank = i + 1;
      prev = key;
      first = false;
    }
    out.add({'rank': rank, 'name': r['name'], 'grade': r['grade'], 'coins': r['coins_earned'], 'stars': r['stars']});
  }
  return out;
}

play.OwnerOk _ownerCheck(db.Row? st, bool adminPreview) => (s) {
      if (s.t('preview')) return adminPreview;
      return st != null && s['student_id'] == st['id'];
    };

void register(App app) {
  // v4: 학생 화면 = Flutter 웹 (web/index.html 이 있을 때만). 같은 경로의 예전 HTML 규칙보다 먼저 등록한다.
  student_web.register(app);

  app.afterRequest((req, resp) {
    final h = <String, Object>{};
    if (!resp.headers.containsKey('x-content-type-options')) h['x-content-type-options'] = 'nosniff';
    if (!resp.headers.containsKey('referrer-policy')) h['referrer-policy'] = 'same-origin';
    if (!resp.headers.containsKey('x-frame-options')) h['x-frame-options'] = 'SAMEORIGIN';
    if (req.path.startsWith('/api/')) h['cache-control'] = 'no-store';
    return h.isEmpty ? resp : resp.change(headers: h);
  });

  // ------------------------------------------------ 정적 파일
  app.get('/static/<path:p>', (req) => sendFromDirectory(req, Config.instance.staticDir, req.params['p']!, maxAge: 300));

  app.get('/games/<module>/<path:p>', (req) {
    final full = games_registry.moduleFile(req.params['module']!, req.params['p']!);
    if (full == null) throw HttpAbort(404);
    // 모듈 버전(?v=)이 주소에 붙으므로 길게 캐시해도 교체 시 새로 받는다
    return sendFile(req, full, maxAge: truthy(req.arg('v')) ? 86400 : 60);
  });

  shelf.Response media(Req req, String dir) {
    final name = req.params['name']!;
    if (!_mediaRe.hasMatch(name)) throw HttpAbort(404); // 원본(_orig)은 학생 스마트폰에 보내지 않는다
    return sendFromDirectory(req, dir, name, maxAge: 31536000);
  }

  app.get('/media/promo/<name>', (req) => media(req, promo.promoDir()));
  app.get('/media/products/<name>', (req) => media(req, p.join(dataDir(), 'uploads', 'products')));
  app.get('/media/games/<name>', (req) => media(req, p.join(dataDir(), 'uploads', 'games')));
  app.get('/favicon.ico', (req) => shelf.Response(204));

  // ------------------------------------------------ 학생 페이지
  app.get('/', (req) => redirect(currentStudent(req) != null ? '/map' : '/login'));

  app.get('/t/<code>', (req) {
    final code = req.params['code']!;
    if (!tagCodeRe.hasMatch(code)) return messagePage('등록되지 않은 태그예요', '선생님께 알려 주세요.', status: 404);
    final tag = db.q1('SELECT * FROM tags WHERE code=?', [code.toUpperCase()]);
    if (tag == null) return messagePage('등록되지 않은 태그예요', '선생님께 알려 주세요.', status: 404);
    supervisor.noteTagHost(req.host); // v3.5: 태그에 기록된 주소(Host) 기억
    final helperResp = tag_setup.helperScan(req, tag, req.host, req.arg('k'), messagePage); // v3.8 등록 도우미
    if (helperResp != null) return helperResp;
    if (!tag.t('active')) return messagePage('현재 운영하지 않는 미션입니다', '다른 미션 태그를 찾아보세요!');
    if (tag.t('require_token') && req.arg('k') != tag['token']) {
      return messagePage('태그 주소가 올바르지 않아요', '설치된 NFC 태그나 QR코드로 다시 접속해 주세요.');
    }
    db.tx((c) => c.exec('UPDATE tags SET access_count=access_count+1, last_access_at=? WHERE code=?', [now(), tag['code']]));
    final st = currentStudent(req);
    final k = req.arg('k');
    final nxt = '/t/${tag['code']}${truthy(k) ? '?k=$k' : ''}';
    final admin = isAdmin(req);
    if (admin) tag_setup.markVerified(tag['code'] as String, req.host, 'admin'); // 관리자 휴대폰 = '카드 확인'
    final kind = tag['kind'];
    if (kind == 'NEW') {
      if (admin) {
        return messagePage('✅ 카드 등록 확인: ${tag['code']}',
            '이 카드가 정상적으로 읽혔어요. 관리자 컴퓨터 > NFC 태그 관리에서 이 카드(${tag['code']})에 게임을 지정하세요.',
            link: '/teacher?tab=cards', linkText: '카드 등록 화면으로');
      }
      return messagePage('아직 준비 중인 카드예요', '선생님이 곧 미션을 연결할 거예요. 다른 미션 카드를 찾아보세요!');
    }
    if (admin && st == null && (kind == 'GAME' || kind == 'JOIN' || kind == 'SHOP')) {
      final g = truthy(tag['game_id']) ? play.gameRow(tag['game_id'] as String) : null;
      final what = {'JOIN': '학생 회원가입', 'SHOP': '선물 상점'}[kind] ?? (g != null ? '미니게임: ${g['name']}' : '미니게임(연결 안 됨)');
      final state = (kind != 'GAME' || (g != null && g.t('active') && !g.t('archived'))) ? '' : ' — ⚠️ 연결된 게임이 꺼져 있어요';
      return messagePage('✅ 카드 확인: ${tag['code']}',
          '연결: $what$state. 학생 휴대폰으로 찍으면 이 기능이 열려요. 연결 변경은 관리자 컴퓨터 > NFC 태그 관리에서 해요.',
          link: '/teacher?tab=cards', linkText: '카드 등록 화면으로');
    }
    if (kind == 'REAL') {
      final act = truthy(tag['game_id']) ? awards.activityById(tag['game_id']) : null;
      if (act == null) return messagePage('현재 운영하지 않는 현실 게임입니다', '선생님께 알려 주세요.');
      if (isAdmin(req)) return redirect('/teacher?real=${act['id']}&auto=1'); // 선생님 휴대폰 → 바로 타이머
      return messagePage('🧑‍🏫 현실 게임: ${act['name']}',
          '선생님과 함께하는 현실 게임이에요! 선생님이 휴대폰으로 이 태그를 찍으면 시작돼요. 이기면 선생님이 코인·별을 줘요.',
          link: st != null ? '/map' : '/login', linkText: st != null ? '미션 지도로 가기' : '로그인하기');
    }
    if (kind == 'TREASURE') return treasure.handleScan(tag, st, admin, nxt, messagePage); // v3.7 숨은 보물
    if (kind == 'JOIN') {
      if (st == null && !truthy(db.getSetting('allow_signup', true))) {
        return messagePage('선생님께 로그인 카드를 받으세요', '카드의 로그인 QR 을 찍거나 이름·비밀번호로 로그인해요.',
            link: '/login', linkText: '로그인하기');
      }
      return redirect(st != null ? '/map?joined=1' : '/join');
    }
    if (st == null) return redirect('/login?next=$nxt');
    if (kind == 'SHOP') return redirect('/shop');
    final game = truthy(tag['game_id']) ? play.gameRow(tag['game_id'] as String) : null;
    if (game == null || !game.t('active') || game.t('archived')) {
      return messagePage('현재 운영하지 않는 미션입니다', '다른 미션 태그를 찾아보세요!');
    }
    play.recordTagVisit(st['id'], tag);
    return redirect('/play/${game['id']}');
  });

  app.get('/join', (req) {
    if (!truthy(db.getSetting('allow_signup', true))) {
      return messagePage('선생님께 로그인 카드를 받으세요', '카드의 로그인 QR 을 찍거나 이름·비밀번호로 로그인해요.',
          link: '/login', linkText: '로그인하기');
    }
    return page('join.html');
  });
  app.get('/login', (req) => page('login.html'));
  app.get('/map', (req) => currentStudent(req) == null ? redirect('/login?next=/map') : page('map.html'));
  app.get('/play/<game_id>', (req) {
    final gameId = req.params['game_id']!;
    if (!gameIdRe.hasMatch(gameId)) throw HttpAbort(404);
    final preview = req.arg('preview') == '1';
    if (preview && !isAdmin(req)) return redirect('/admin');
    if (!preview && currentStudent(req) == null) return redirect('/login?next=/play/$gameId');
    return page('play.html', vars: {'game_id': gameId});
  });
  app.get('/shop', (req) => currentStudent(req) == null ? redirect('/login?next=/shop') : page('shop.html'));
  app.get('/ranking', (req) => page('ranking.html', vars: {'board': '0'}));
  app.get('/board', (req) {
    if (req.arg('mode') == 'awards') return page('awards.html'); // v3.6 시상 화면
    return page('ranking.html', vars: {'board': '1'});
  });
  app.get('/teacher', (req) => page('teacher.html', folder: p.join(Config.instance.staticDir, 'teacher')));
  app.get('/net-test', (req) => page('nettest.html'));

  // ------------------------------------------------ 학생 API
  app.get('/api/ping', (req) => jsonResponse({'ok': true, 'time': now(), 'server': appName, 'version': version}));

  app.get('/api/config', (req) => jsonResponse({
        'ok': true,
        'grades': levels.allGrades,
        'grade_groups': [for (final (n, gs) in levels.gradeGroups) {'name': n, 'grades': gs}],
        'allow_signup': truthy(db.getSetting('allow_signup', true)),
        'event_name': db.getSetting('event_name', ''),
      }));

  app.post('/api/signup', (req) async {
    if (!truthy(db.getSetting('allow_signup', true))) {
      return err('지금은 회원가입을 받지 않아요. 선생님께 로그인 카드를 받으세요.');
    }
    final b = req.body();
    final name = pyStr(pyOr(b['name'], '')).trim();
    final grade = pyStr(pyOr(b['grade'], '')).trim();
    final pin = pyStr(pyOr(b['pin'], '')).trim();
    if (!security.validName(name)) return err('이름은 한글 2~10자로 입력해 주세요.');
    if (!levels.allGrades.contains(grade)) return err('학년을 선택해 주세요.');
    if (!security.validPin(pin)) return err('비밀번호는 숫자 4~8자리로 입력해 주세요.');
    final int sid;
    final pinHash = await security.hashSecretAsync(pin);
    try {
      sid = db.tx((c) => c
          .exec('INSERT INTO students(name,grade,pin_hash,pin_enc,created_at,last_seen) VALUES(?,?,?,?,?,?)',
              [name, grade, pinHash, security.encPin(pin), now(), now()])
          .lastRowId);
    } catch (e) {
      if (e.toString().contains('UNIQUE')) {
        return err('이미 같은 이름이 있어요. 로그인하거나, 선생님께 다른 이름(예: 이름 뒤에 반 표시)을 여쭤 보세요.', 409);
      }
      rethrow;
    }
    req.session.permanent = true;
    req.session['sid'] = sid;
    req.session['sv'] = 1;
    return jsonResponse({'ok': true});
  });

  app.post('/api/login', (req) async {
    final b = req.body();
    final name = pyStr(pyOr(b['name'], '')).trim();
    final pin = pyStr(pyOr(b['pin'], '')).trim();
    final st = db.q1('SELECT * FROM students WHERE name=?', [name]);
    final t = now();
    if (st == null || st.t('disabled')) return err('이름 또는 비밀번호가 맞지 않아요.', 401);
    final locked = st.d('locked_until') ?? 0;
    if (locked > t) {
      return err('비밀번호를 여러 번 틀렸어요. ${(locked - t).toInt() ~/ 60 + 1}분 뒤에 다시 시도하거나 선생님께 말씀해 주세요.', 429);
    }
    if (!await security.checkSecretAsync(pin, st.s('pin_hash'))) {
      db.tx((c) {
        // 계산하는 동안 다른 요청이 실패 횟수를 바꿨을 수 있으니 다시 읽는다
        final cur = c.select1('SELECT fail_count FROM students WHERE id=?', [st['id']]);
        final fc = (cur == null ? 0 : cur.i('fail_count')) + 1;
        final lock = fc >= 8 ? t + 300 : 0;
        c.exec('UPDATE students SET fail_count=?, locked_until=? WHERE id=?', [lock != 0 ? 0 : fc, lock, st['id']]);
      });
      return err('이름 또는 비밀번호가 맞지 않아요.', 401);
    }
    db.tx((c) => c.exec('UPDATE students SET fail_count=0, last_seen=? WHERE id=?', [t, st['id']]));
    req.session.permanent = true;
    req.session['sid'] = st['id'];
    req.session['sv'] = st['session_ver'];
    return jsonResponse({'ok': true});
  });

  app.post('/api/logout', (req) {
    req.session.pop('sid');
    req.session.pop('sv');
    return jsonResponse({'ok': true});
  });

  app.get('/api/me/status', studentRequired((req, st) {
    final prog = play.progress(st['id']);
    return jsonResponse({
      'ok': true, 'me': play.studentSummary(st), 'progress': play.pick(prog, _orderStatusKeys),
      'notifications': notifications(st), 'event_remaining': eventRemaining(),
      'event': event_state.publicStatus(), 'help_lang': help_i18n.studentLang(st),
    });
  }));

  List<int> digitIds(Object? v) => [
        if (v is List)
          for (final i in v)
            if (pyIsDigit(pyStr(i))) int.parse(pyStr(i))
      ];

  app.post('/api/notifications/seen', studentRequired((req, st) {
    final ids = digitIds(req.body()['ids']);
    if (ids.isNotEmpty) {
      db.tx((c) => c.exec(
          'UPDATE orders SET student_seen=1 WHERE student_id=? AND id IN (${List.filled(ids.length, '?').join(',')})',
          [st['id'], ...ids]));
    }
    final aids = digitIds(req.body()['award_ids']);
    if (aids.isNotEmpty) {
      db.tx((c) => c.exec(
          "UPDATE coin_ledger SET student_seen=1 WHERE student_id=? AND kind IN ('teacher','duel') "
          'AND id IN (${List.filled(aids.length, '?').join(',')})',
          [st['id'], ...aids]));
    }
    return jsonResponse({'ok': true});
  }));

  app.get('/api/map', studentRequired((req, st) {
    final mode = pyStr(db.getSetting('mode', 'tour'));
    final prog = play.progress(st['id']);
    final visited = play.visitedGames(st['id']);
    final tbg = play.tagsByGame();
    final comps = {for (final r in db.q('SELECT * FROM completions WHERE student_id=?', [st['id']])) r['game_id']: r};
    final doneIds = prog['done_ids'] as Set<String>;
    final games = <Map<String, Object?>>[];
    for (final g in play.activeGames()) {
      final (ok, reason) = play.canPlay(st['id'], g, mode: mode, prog: prog);
      final c = comps[g['id']];
      final loc = [for (final t in tbg[g['id']] ?? const <db.Row>[]) if (truthy(t['location'])) t['location']].join(', ');
      games.add({
        'id': g['id'], 'name': g['name'], 'icon_emoji': g['icon_emoji'], 'icon_url': gameIconUrl(g),
        'done': doneIds.contains(g['id']), 'stars': c != null ? c['best_stars'] : 0,
        'playable': ok, 'reason': reason, 'visited': visited.contains(g['id']),
        'hint': pyOr(g['hint'], ''), 'location': loc, 'paused': g.t('paused'),
        'map_x': g['map_x'], 'map_y': g['map_y'],
      });
    }
    // 붐비지 않는 미션 안내: 색·단계 글자만(인원·이름 없음), 30초 캐시
    final (crowdBadges, crowdRec) = crowd.mapInfo(st.i('id'), mode, prog, play.activeGames());
    for (final gm in games) {
      gm['crowd'] = crowdBadges[gm['id']];
    }
    final showRank = truthy(db.getSetting('show_ranking_to_students', true));
    return jsonResponse({
      'recommend': crowdRec, 'crowd_refresh_sec': crowd.cacheSec,
      'ok': true, 'me': play.studentSummary(st), 'mode': mode, 'mode_label': modeLabel(mode),
      'progress': play.pick(prog, _orderStatusKeys),
      'games': games, 'rank': showRank ? rankOf(st['id']) : null,
      'rank_band': showRank ? rank_groups.position(st['id']) : null,
      'event_name': db.getSetting('event_name', ''), 'notifications': notifications(st),
      'event_remaining': eventRemaining(), 'event': event_state.publicStatus(),
    });
  }));

  app.get('/api/play/<game_id>/info', (req) {
    final preview = req.arg('preview') == '1' && isAdmin(req);
    final st = preview ? null : currentStudent(req);
    if (!preview && st == null) return err('로그인이 필요해요.', 401, {'login_required': true});
    final g = play.gameRow(req.params['game_id']);
    if (g == null || (!preview && (g.t('archived') || !g.t('active')))) {
      return jsonResponse({'ok': false, 'title': '현재 운영하지 않는 미션입니다', 'error': '다른 미션을 찾아보세요!'}, status: 404);
    }
    final mod = games_registry.getModule(g['module'] as String?);
    if (mod == null || mod['valid'] != true) {
      return jsonResponse({'ok': false, 'title': '미션을 준비 중이에요', 'error': '선생님께 알려 주세요.'}, status: 503);
    }
    final manifest = games_registry.manifestOf(mod);
    final names = levels.levelNames();
    String diff;
    bool ok;
    String reason;
    if (preview) {
      final d = req.arg('difficulty');
      diff = levels.levelKeys.contains(d) ? d! : 'lv1';
      (ok, reason) = (true, '');
    } else {
      diff = play.difficultyFor(st!);
      (ok, reason) = play.canPlay(st['id'], g);
      if (!event_state.canStartGame()) (ok, reason) = (false, event_state.endedMsg);
    }
    // 한 단계 쉽게 / 지금 단계 / 한 단계 어렵게 (lv1 → 보조 모드, lv6 → 도전 모드)
    final shiftOptions = <String, Map<String, Object?>>{};
    for (final step in const [-1, 0, 1]) {
      final (lv, md, pct) = levels.shifted(diff, step);
      final label = (names[lv] ?? lv) + ({'assist': ' · 보조 모드', 'challenge': ' · 도전 모드'}[md] ?? '');
      shiftOptions['$step'] = {'level': lv, 'mode': md, 'coin_pct': pct, 'label': label, 'demo_sec': levels.demoSeconds(lv, md)};
    }
    final qm = req.arg('mode');
    if (preview && (qm == 'assist' || qm == 'challenge')) {
      shiftOptions['0']!['mode'] = qm;
      shiftOptions['0']!['demo_sec'] = levels.demoSeconds(diff, qm!);
    }
    final table = (jsonDecode(pyStr(pyOr(g['coins_by_stars_json'], '[0]'))) as List).cast<num>();
    final best = table.isEmpty ? 0 : table.reduce((a, b) => a >= b ? a : b);
    final need = pyInt(pyOr(g['min_stars_complete'], 0));
    final rtext = need > 0 ? '⭐$need개 이상이면 미션 완료!' : '끝까지 하면 미션 완료!';
    var coinsBadge = best != 0 ? '최대 🪙$best' : '';
    if (st != null) {
      final comp = db.q1('SELECT * FROM completions WHERE student_id=? AND game_id=?', [st['id'], g['id']]);
      if (comp != null && g.i('reward_limit') > 0 && comp.i('rewarded_plays') >= g.i('reward_limit')) coinsBadge = '🪙 받음';
    }
    final video = games_registry.howtoVideo(mod);
    final m = g['module'];
    final v = mod['version'];
    return jsonResponse({
      'ok': true, 'playable': ok, 'block_reason': reason, 'difficulty': diff,
      'difficulty_label': names[diff] ?? diff, 'reward_text': rtext, 'reward_coins': coinsBadge,
      'shift_options': shiftOptions, 'allow_shift': truthy(db.getSetting('allow_level_shift', true)) && !preview,
      'game': {
        'id': g['id'], 'name': g['name'], 'description': g['description'], 'howto': g['howto'],
        'module': m, // Dart 판 추가 키(Flutter 게임 로더용). 예전 키는 그대로 둔다.
        'icon_emoji': g['icon_emoji'], 'icon_url': gameIconUrl(g),
        'orientation': manifest.containsKey('orientation') ? manifest['orientation'] : g['orientation'],
        'version': v,
        'entry_url': '/games/$m/${manifest['entry']}?v=$v',
        'style_url': truthy(manifest['style']) ? '/games/$m/${manifest['style']}?v=$v' : null,
        'asset_base': '/games/$m/',
        'howto_cards': games_registry.effectiveCards(manifest, g['howto_cards_json'] as String?),
        'howto_video': video != null ? '/games/$m/$video?v=$v' : null,
      },
    });
  });

  app.post('/api/session/start', (req) {
    final b = req.body();
    final st = currentStudent(req);
    final adm = isAdmin(req);
    final preview = truthy(b['preview']) && adm;
    if (!preview && st == null) return err('로그인이 필요해요.', 401, {'login_required': true});
    final g = play.gameRow(pyStr(pyOr(b['game_id'], '')));
    if (g == null) return err('현재 운영하지 않는 미션입니다.', 404);
    String diff, mode, base;
    int pct;
    if (preview) {
      diff = levels.levelKeys.contains(b['difficulty']) ? b['difficulty'] as String : 'lv1';
      mode = (b['mode'] == 'assist' || b['mode'] == 'challenge') ? b['mode'] as String : 'normal';
      (base, pct) = (diff, 100);
    } else {
      if (!event_state.canStartGame()) return err(event_state.endedMsg, 403, {'event_ended': true}); // v3.6
      final (ok, reason) = play.canPlay(st!['id'], g);
      if (!ok) return err(reason, 403);
      base = play.difficultyFor(st);
      int step;
      try {
        step = pyInt(pyOr(b['shift'], 0));
      } catch (_) {
        step = 0;
      }
      if (!truthy(db.getSetting('allow_level_shift', true))) step = 0;
      (diff, mode, pct) = levels.shifted(base, step);
    }
    final (data, e) = play.startSession(preview ? null : st!['id'], g, diff,
        preview: preview, mode: mode, coinPct: pct, baseLevel: base);
    if (e != null) return err(e, 503);
    data!['ok'] = true;
    return jsonResponse(data);
  });

  String sidOf(Req req) => pyStr(pyOr(req.body()['session_id'], ''));

  app.post('/api/session/pause', (req) {
    play.pauseSession(sidOf(req), _ownerCheck(currentStudent(req), isAdmin(req)));
    return jsonResponse({'ok': true});
  });
  app.post('/api/session/resume', (req) =>
      jsonResponse(play.resumeSession(sidOf(req), _ownerCheck(currentStudent(req), isAdmin(req)))));
  app.post('/api/session/abandon', (req) {
    play.abandonSession(sidOf(req), _ownerCheck(currentStudent(req), isAdmin(req)));
    return jsonResponse({'ok': true});
  });
  app.post('/api/session/submit', (req) {
    final st = currentStudent(req);
    final adm = isAdmin(req);
    final b = req.body();
    final (resp, code) = play.submitResult(pyStr(pyOr(b['session_id'], '')), pyStr(pyOr(b['submit_key'], '')),
        b['result'], _ownerCheck(st, adm));
    return jsonResponse(resp, status: code);
  });

  app.get('/api/shop', studentRequired((req, st) {
    final prods = <Map<String, Object?>>[];
    final sponsors = {for (final r in db.q('SELECT * FROM sponsors')) r['id']: r};
    final badgeSlot = db.q1("SELECT enabled FROM promo_slots WHERE key='product_badge'");
    final badgesOn = (badgeSlot != null && badgeSlot.t('enabled')) && !truthy(db.getSetting('promo_global_off', false));
    final t = now();
    final conn = db.connect();
    for (final pr in db.q('SELECT * FROM products WHERE active=1 ORDER BY sort_order, id')) {
      final free = pr.i('stock') - shop.reservedStock(conn, pr['id']);
      final sp = truthy(pr['sponsor_id']) ? sponsors[pr['sponsor_id']] : null;
      String? badge;
      if (badgesOn && pr.t('show_sponsor') && sp != null && promo.visibleNow(sp, t)) badge = '${sp['name']} 협찬';
      prods.add({
        'id': pr['id'], 'name': pr['name'], 'description': pr['description'], 'price': pr['price'],
        'available': free < 0 ? 0 : free, 'limit': pr['per_student_limit'],
        'mine': shop.studentQty(conn, st['id'], pr['id']),
        'image': truthy(pr['image_file']) ? '/media/products/${pr['image_file']}_s.webp' : null,
        'badge': badge,
      });
    }
    final orders = [
      for (final r in db.q(
          'SELECT o.id,o.qty,o.price_each,o.status,o.created_at,o.reject_reason,p.name FROM orders o '
          'JOIN products p ON p.id=o.product_id WHERE o.student_id=? ORDER BY o.id DESC LIMIT 30',
          [st['id']]))
        r.toMap()
    ];
    return jsonResponse({
      'ok': true, 'me': play.studentSummary(st), 'products': prods, 'orders': orders,
      'notifications': notifications(st), 'shop_open': !truthy(db.getSetting('shop_closed', false)),
    });
  }));

  app.post('/api/shop/order', studentRequired((req, st) {
    final b = req.body();
    final int pid, qty;
    try {
      pid = pyInt(b['product_id']);
      qty = pyInt(pyOr(b['qty'], 1));
    } catch (_) {
      return err('잘못된 요청이에요.');
    }
    final (ok, msg) = shop.requestOrder(st.i('id'), pid, qty);
    return ok ? jsonResponse({'ok': true, 'message': msg}) : err(msg);
  }));

  app.post('/api/shop/cancel', studentRequired((req, st) {
    bool ok;
    try {
      ok = shop.cancelOrder(st.i('id'), pyInt(req.body()['order_id']));
    } catch (_) {
      ok = false;
    }
    return ok ? jsonResponse({'ok': ok}) : err('취소할 수 없는 신청이에요.');
  }));

  app.get('/api/ranking', (req) {
    final board = req.arg('board') == '1';
    final st = currentStudent(req);
    if (!board && !truthy(db.getSetting('show_ranking_to_students', true))) return err('랭킹이 공개되지 않았어요.', 403);
    final n = pyInt(pyOr(db.getSetting('ranking_size', 20), 20));
    final total = db.q1('SELECT COUNT(*) AS c FROM students WHERE disabled=0')!['c'];
    return jsonResponse({
      'ok': true, 'rows': rankingRows(!board ? n : (n > 30 ? n : 30)), 'total': total,
      'me': st != null ? {'rank': rankOf(st['id']), 'name': st['name'], 'coins': treasure.scoreOf(st)} : null,
      'event_name': db.getSetting('event_name', ''), 'event_remaining': eventRemaining(), 'updated': now(),
    });
  });

  app.get('/api/promo', (req) {
    final keys = [for (final k in pyStr(pyOr(req.arg('slots'), '')).split(',')) if (_slotKeyRe.hasMatch(k)) k].take(12).toList();
    final nocount = req.arg('nocount') == '1' && isAdmin(req);
    return jsonResponse({'ok': true, 'slots': promo.resolveSlots(keys, countStats: !nocount)});
  });

  app.get('/api/event', (req) => jsonResponse({'ok': true, ...promo.eventInfo()}));

  // ------------------------------------------------ 모듈별 라우트
  for (final reg in registerModules) {
    reg(app);
  }
}
