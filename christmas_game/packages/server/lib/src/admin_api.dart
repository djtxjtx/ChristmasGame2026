/// 교사용 관리자 API (Python app/admin_api.py 전체): 대시보드, 학생, 미니게임, NFC 태그, 상품, 교환 승인,
/// 협찬·홍보, 네트워크, 설정, 인쇄 화면, QR.
library;


import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'awards.dart' as awards;
import 'clock.dart';
import 'config.dart';
import 'crowd.dart' as crowd;
import 'db.dart' as db;
import 'duels.dart' as duels;
import 'event_state.dart' as event_state;
import 'final_results.dart' as final_results;
import 'games_registry.dart' as games_registry;
import 'helpers.dart';
import 'levels.dart' as levels;
import 'netinfo.dart' as netinfo;
import 'play.dart' as play;
import 'promo.dart' as promo;
import 'qr_image.dart' as qr_image;
import 'roster.dart' as roster;
import 'security.dart' as security;
import 'shop.dart' as shop;
import 'tag_setup.dart' as tag_setup;
import 'treasure.dart' as treasure;
import 'web.dart';

const Map<String, int> gameFieldsText = {'name': 30, 'description': 300, 'howto': 300, 'hint': 60, 'icon_emoji': 8};
const impactMsg = '이미 진행한 학생 기록과 랭킹에 영향이 있을 수 있습니다. 계속할까요?';
int _loginFailCount = 0;
double _loginFailUntil = 0;

/// upload_file(field) → (데이터, 파일 이름). 최대 MAX_UPLOAD_BYTES+1 바이트만 읽는다(Python 과 같음).
(List<int>?, String?) uploadFile(Req req, [String field = 'file']) {
  final f = req.files[field];
  if (f == null) return (null, null);
  final data = f.bytes.length > maxUploadBytes + 1 ? f.bytes.sublist(0, maxUploadBytes + 1) : f.bytes;
  return (data, f.filename);
}

List<Map<String, Object?>> _gradeGroups() => [for (final (n, gs) in levels.gradeGroups) {'name': n, 'grades': gs}];

String _marks(int n) => List.filled(n, '?').join(',');

void register(App app) {
  // ------------------------------------------------ 로그인
  app.get('/admin', (req) {
    if (!truthy(db.getSetting('admin_pw_hash'))) {
      return page('admin_login.html', folder: adminDir(), vars: {'mode': remoteIsLocal(req) ? 'setup' : 'remote_setup'});
    }
    if (!isAdmin(req)) return page('admin_login.html', folder: adminDir(), vars: {'mode': 'login'});
    return page('admin.html', folder: adminDir());
  });

  app.post('/api/admin/setup', (req) {
    if (truthy(db.getSetting('admin_pw_hash'))) return err('이미 설정되었습니다.');
    if (!remoteIsLocal(req)) return err('최초 관리자 비밀번호는 서버 컴퓨터에서만 설정할 수 있습니다.', 403);
    final pw = pyStr(pyOr(req.body()['password'], ''));
    if (pw.runes.length < 6) return err('관리자 비밀번호는 6자 이상으로 정해 주세요.');
    db.setSetting('admin_pw_hash', security.hashSecret(pw));
    db.setSetting('admin_pw_ver', 1);
    req.session['admin'] = true;
    req.session['apv'] = 1;
    return ok();
  });

  app.post('/api/admin/login', (req) {
    final t = now();
    if (_loginFailUntil > t) return err('로그인 시도가 너무 많습니다. 1분 후 다시 시도하세요.', 429);
    final pw = pyStr(pyOr(req.body()['password'], ''));
    if (!security.checkSecret(pw, pyStr(pyOr(db.getSetting('admin_pw_hash'), '')))) {
      _loginFailCount++;
      if (_loginFailCount >= 5) {
        _loginFailCount = 0;
        _loginFailUntil = t + 60;
      }
      return err('비밀번호가 맞지 않습니다.', 401);
    }
    _loginFailCount = 0;
    req.session.permanent = true;
    req.session['admin'] = true;
    req.session['apv'] = db.getSetting('admin_pw_ver', 0);
    return ok();
  });

  app.post('/api/admin/logout', (req) {
    req.session.pop('admin');
    return ok();
  });

  app.post('/api/admin/password', adminRequired((req) {
    final b = req.body();
    if (!security.checkSecret(pyStr(pyOr(b['old'], '')), pyStr(pyOr(db.getSetting('admin_pw_hash'), '')))) {
      return err('현재 비밀번호가 맞지 않습니다.');
    }
    final neu = pyStr(pyOr(b['new'], ''));
    if (neu.runes.length < 6) return err('새 비밀번호는 6자 이상이어야 합니다.');
    final ver = pyInt(pyOr(db.getSetting('admin_pw_ver', 0), 0)) + 1;
    db.setSetting('admin_pw_hash', security.hashSecret(neu));
    db.setSetting('admin_pw_ver', ver);
    req.session['apv'] = ver;
    return ok({'message': '비밀번호를 바꿨습니다. 다른 기기의 관리자 로그인은 해제됩니다.'});
  }));

  // ------------------------------------------------ 대시보드
  app.get('/api/admin/dashboard', adminRequired((req) {
    final t = now();
    play.expireIdleSessions();
    final games = play.activeGames();
    final allGames = db.q('SELECT * FROM games WHERE archived=0 ORDER BY sort_order');
    final totalStudents = db.q1('SELECT COUNT(*) AS c FROM students')!.i('c');
    final online = db.q1('SELECT COUNT(*) AS c FROM students WHERE last_seen>?', [t - 120])!.i('c');
    final tagAccess = <Object?, Object?>{};
    for (final r in db.q("SELECT game_id, SUM(access_count) AS a FROM tags WHERE kind='GAME' GROUP BY game_id")) {
      tagAccess[r['game_id']] = pyOr(r['a'], 0);
    }
    final rows = <Map<String, Object?>>[];
    for (final g in allGames) {
      final progN = db.q1(
          "SELECT COUNT(DISTINCT student_id) AS c FROM play_sessions WHERE game_id=? AND preview=0 "
          "AND status IN ('active','paused') AND last_seen>?",
          [g['id'], t - 180])!['c'];
      final doneN = db.q1('SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1', [g['id']])!['c'];
      final visitors = db.q1('SELECT COUNT(DISTINCT student_id) AS c FROM tag_visits WHERE game_id=?', [g['id']])!['c'];
      final avg = db.q1("SELECT AVG(active_sec) AS a FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'", [g['id']])!['a'] as num?;
      rows.add({
        'id': g['id'], 'name': g['name'], 'active': g.t('active'), 'paused': g.t('paused'),
        'max_concurrent': g['max_concurrent'], 'tag_access': tagAccess[g['id']] ?? 0,
        'visitors': visitors, 'playing': progN, 'completed': doneN,
        'avg_sec': truthy(avg) ? pyRound(avg!) : null,
      });
    }
    final activeIds = [for (final g in games) g['id']];
    var doneTotal = 0;
    if (activeIds.isNotEmpty) {
      doneTotal = db.q1('SELECT COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN (${_marks(activeIds.length)})', activeIds)!.i('c');
    }
    final denom = totalStudents * activeIds.length;
    final sponsors = promo.visibleSponsors(t);
    final slotSummary = <Map<String, Object?>>[];
    for (final s in db.q('SELECT * FROM promo_slots ORDER BY sort_order')) {
      final n = sponsors.where((sp) => (pyLoads((pyOr(sp['slots_json'], '[]')) as String) as List).contains(s['key'])).length;
      slotSummary.add({'key': s['key'], 'label': s['label'], 'enabled': s.t('enabled'), 'sponsors': n});
    }
    final tags = [
      for (final r in db.q('SELECT * FROM tags ORDER BY code'))
        {'code': r['code'], 'name': r['name'], 'access': r['access_count'], 'last': r['last_access_at'], 'active': r.t('active')}
    ];
    final (crowdWarnings, crowdTh) = crowd.dashboardInfo(rows);
    final mode = pyStr(db.getSetting('mode', 'tour'));
    return ok({
      'treasures': treasure.dashboardRows(), 'treasure_in_ranking': treasure.inRanking(),
      'tag_setup': tag_setup.progress(),
      'crowd_warnings': crowdWarnings, 'crowd_thresholds': crowdTh,
      'online': online, 'total_students': totalStudents, 'games': rows, 'tags': tags,
      'mission_total': activeIds.length, 'completion_rate': denom > 0 ? pyRound(100 * doneTotal / denom) : 0,
      'all_complete_students': _allCompleteCount(activeIds),
      'notices': pyOr(db.getSetting('admin_notices', []), []),
      'pending_orders': db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='pending'")!['c'],
      'unpicked_orders': db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='approved'")!['c'],
      'unpicked_alert': _unpickedAlert(),
      'event': event_state.status(), 'final': _finalMeta(),
      'mode': mode, 'mode_label': modeLabel(mode),
      'promo': {
        'active_sponsors': sponsors.length, 'global_off': truthy(db.getSetting('promo_global_off', false)),
        'default_mode': promo.defaultModes[db.getSetting('promo_default_mode', 'hidden')],
        'slots': slotSummary,
      },
    });
  }));

  app.post('/api/admin/notices/dismiss', adminRequired((req) {
    final nid = pyStr(pyOr(req.body()['id'], ''));
    final notes = (pyOr(db.getSetting('admin_notices', []), []) as List);
    db.setSetting('admin_notices', [for (final n in notes) if (!(n is Map && n['id'] == nid)) n]);
    return ok();
  }));

  app.post('/api/admin/event', adminRequired((req) {
    final b = req.body();
    final act = b['action'];
    if (act == 'end') {
      event_state.endEvent();
    } else if (act == 'resume') {
      event_state.resumeEvent();
    } else if (act == 'close_shop') {
      event_state.setShopClosed(true);
    } else if (act == 'open_shop') {
      event_state.setShopClosed(false);
    } else if (act == 'grace') {
      final sec = tryInt(b['grace_sec']);
      if (sec == null) return err('유예 시간을 숫자로 입력하세요.');
      if (!(0 <= sec && sec <= 3600)) return err('유예 시간은 0~3600초입니다.');
      db.setSetting('event_grace_sec', sec);
    } else {
      return err('알 수 없는 동작입니다.');
    }
    return ok({'event': event_state.status()});
  }));

  // ------------------------------------------------ 학생
  app.get('/api/admin/students', adminRequired((req) {
    final ids = [for (final g in play.activeGames()) g['id']];
    final done = <Object?, Object?>{};
    if (ids.isNotEmpty) {
      for (final r in db.q(
          'SELECT student_id, COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN (${_marks(ids.length)}) GROUP BY student_id', ids)) {
        done[r['student_id']] = r['c'];
      }
    }
    final names = levels.levelNames();
    final out = <Map<String, Object?>>[];
    for (final s in db.q('SELECT * FROM students ORDER BY created_at')) {
      final res = db.q1("SELECT COALESCE(SUM(qty*price_each),0) AS r FROM orders WHERE student_id=? AND status='pending'", [s['id']])!['r'];
      final gamesDone = [for (final r in db.q('SELECT game_id FROM completions WHERE student_id=? AND completed=1', [s['id']])) r['game_id']];
      final lv = levels.levelForStudent(s);
      out.add({
        'id': s['id'], 'name': s['name'], 'grade': s['grade'], 'grade_check': s.t('grade_check'), 'level': lv,
        'level_name': names[lv] ?? '', 'coins_earned': s['coins_earned'],
        'coins_spent': s['coins_spent'], 'coins_reserved': res,
        'coins_balance': s.i('coins_earned') - s.i('coins_spent'), 'stars': s['stars'],
        'done': done[s['id']] ?? 0, 'total': ids.length, 'done_games': gamesDone,
        'disabled': s.t('disabled'), 'locked': (s['locked_until'] as num) > now(),
        'last_seen': s['last_seen'], 'created_at': s['created_at'],
      });
    }
    return ok({'students': out, 'can_view_pin': remoteIsLocal(req), 'grades': levels.allGrades, 'grade_groups': _gradeGroups()});
  }));

  app.get('/api/admin/levels', adminRequired((req) {
    return ok({'levels': levels.getLevels(), 'grade_groups': _gradeGroups(), 'migration': db.getSetting('levels_migrated_v6')});
  }));

  app.post('/api/admin/levels', adminRequired((req) {
    List<Map<String, Object?>> items;
    try {
      items = levels.saveLevels(req.body()['levels']);
    } on PyValueError catch (e) {
      return err(e.message);
    }
    db.logAdmin('levels', pyDumps(items));
    return ok({'levels': items, 'message': '단계 구성을 저장했습니다. 학생 단계는 다음 게임부터 바뀝니다(이미 받은 별·코인은 그대로).'});
  }));

  _registerPart2(app);
}

bool _unpickedAlert() => event_state.isEnded() && db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='approved'")!.i('c') > 0;

Map<String, Object?>? _finalMeta() {
  final_results.maybeFinalize();
  return final_results.meta();
}

int _allCompleteCount(List<Object?> ids) {
  if (ids.isEmpty) return 0;
  return db.q1(
      'SELECT COUNT(*) AS c FROM (SELECT student_id FROM completions WHERE completed=1 AND game_id IN (${_marks(ids.length)}) '
      'GROUP BY student_id HAVING COUNT(*)=?)',
      [...ids, ids.length])!.i('c');
}

//PART2
/// Python dict 비교(_nz 용): 숫자는 값으로, Map/List 는 깊게 비교.
bool pyEq(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !pyEq(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!pyEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

shelf.Response _needConfirm(String message) => jsonResponse({'ok': false, 'need_confirm': true, 'message': message});

/// QR PNG 응답 (qrcode.make(..., ERROR_CORRECT_M, box_size, border) 와 같은 크기).
shelf.Response qrPng(String text, {int boxSize = 10, int border = 4, bool download = false, String? downloadName}) =>
    sendBytes(qr_image.qrPng(text, boxSize: boxSize, border: border), 'image/png',
        maxAge: 0, asAttachment: download, downloadName: downloadName);

int _clampI(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

void _registerPart2(App app) {
  app.get('/api/admin/students/<int:sid>/pin', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    if (!remoteIsLocal(req)) {
      return err('학생 비밀번호 확인은 보안을 위해 서버 컴퓨터(localhost)에서만 가능합니다. 재설정은 어디서나 가능합니다.', 403);
    }
    final s = db.q1('SELECT pin_enc FROM students WHERE id=?', [sid]);
    if (s == null) return err('학생을 찾을 수 없습니다.', 404);
    final pin = security.decPin(s['pin_enc'] as String?);
    db.logAdmin('view_pin', '$sid');
    return (pin != null && pin.isNotEmpty) ? ok({'pin': pin}) : err('이 학생의 비밀번호는 확인할 수 없습니다. 재설정해 주세요.');
  }));

  // ------------------------------------------------ 선생님 직접 지급
  app.get('/api/admin/activities', adminRequired((req) => ok({'activities': awards.getActivities()})));

  app.post('/api/admin/activities', adminRequired((req) {
    try {
      final items = awards.saveActivities(req.body()['activities']);
      return ok({'activities': items, 'message': '현실 활동 목록을 저장했습니다.'});
    } on PyValueError catch (e) {
      return err(e.message);
    }
  }));

  app.post('/api/admin/awards', adminRequired((req) {
    final b = req.body();
    List<int> done;
    List<String> errors;
    try {
      (done, errors) = awards.award(b['student_ids'], pyInt(pyOr(b['coins'], 0)), pyInt(pyOr(b['stars'], 0)), b['activity'], b['memo'],
          pyStr(pyOr(b['request_key'], '')));
    } on PyValueError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    } on PyTypeError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    }
    if (done.isEmpty) return err(errors.isNotEmpty ? errors.join(' / ') : '지급하지 못했습니다.');
    var msg = '${done.length}명에게 지급했습니다.';
    if (errors.isNotEmpty) msg += ' 제외: ${errors.join(' / ')}';
    return ok({'message': msg, 'done': done, 'errors': errors});
  }));

  app.get('/api/admin/awards', adminRequired((req) {
    final sid = req.arg('student_id');
    return ok({'history': awards.history(studentId: (sid != null && pyIsDigit(sid)) ? int.parse(sid) : null)});
  }));

  app.post('/api/admin/awards/<int:lid>/cancel', adminRequired((req) {
    final (res, msg) = awards.cancel(int.parse(req.params['lid']!));
    return res ? ok({'message': msg}) : err(msg);
  }));

  // ------------------------------------------------ 코인 대결
  app.get('/api/admin/duels', adminRequired((req) => ok({'duels': duels.recent(), 'settings': duels.settings()})));

  app.post('/api/admin/duels', adminRequired((req) {
    final b = req.body();
    int did;
    try {
      did = duels.openDuel(b['a_id'], b['b_id'], b['bet'], b['mode'], pyStr(pyOr(b['request_key'], '')));
    } on PyValueError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    } on PyTypeError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    }
    return ok({'duel': duels.get(did)});
  }));

  app.post('/api/admin/duels/<int:did>/settle', adminRequired((req) {
    final did = int.parse(req.params['did']!);
    final b = req.body();
    try {
      final aSc = b['a_score'] != null ? pyInt(b['a_score']) : null;
      final bSc = b['b_score'] != null ? pyInt(b['b_score']) : null;
      duels.settle(did, b['winner'], aSc, bSc);
    } on PyValueError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    } on PyTypeError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    }
    return ok({'duel': duels.get(did)});
  }));

  app.post('/api/admin/duels/<int:did>/cancel', adminRequired((req) {
    return duels.cancel(int.parse(req.params['did']!)) ? ok({'message': '대결을 취소했습니다. 건 코인은 돌려줍니다.'}) : err('취소할 수 없는 대결입니다.');
  }));

  app.get('/api/admin/students/<int:sid>/ledger', adminRequired((req) => ok({'ledger': awards.studentLedger(int.parse(req.params['sid']!))})));

  app.post('/api/admin/students/<int:sid>/delete', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final s = db.q1('SELECT * FROM students WHERE id=?', [sid]);
    if (s == null) return err('학생을 찾을 수 없습니다.', 404);
    if (pyStr(pyOr(req.body()['confirm_name'], '')).trim() != s['name']) return err('확인용 이름이 일치하지 않아 삭제하지 않았습니다.');
    final backup = db.backupDb('before_delete_student');
    db.tx((c) {
      for (final table in ['completions', 'tag_visits', 'play_sessions', 'coin_ledger', 'orders']) {
        c.exec('DELETE FROM $table WHERE student_id=?', [sid]);
      }
      c.exec('DELETE FROM students WHERE id=?', [sid]);
      db.logAdmin('delete_student', '$sid:${s['name']} backup=${backup ?? 'None'}', c);
    });
    return ok({'message': "'${s['name']}' 학생 계정을 삭제했습니다. (삭제 전 백업: ${backup != null ? p.basename(backup) : '실패'})"});
  }));

  app.post('/api/admin/students/<int:sid>', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final b = req.body();
    final s = db.q1('SELECT * FROM students WHERE id=?', [sid]);
    if (s == null) return err('학생을 찾을 수 없습니다.', 404);
    return db.tx((c) {
      if (b.containsKey('pin')) {
        final pin = pyStr(b['pin']).trim();
        if (!security.validPin(pin)) return err('비밀번호는 숫자 4~8자리여야 합니다.');
        c.exec('UPDATE students SET pin_hash=?, pin_enc=?, fail_count=0, locked_until=0, session_ver=session_ver+1 WHERE id=?',
            [security.hashSecret(pin), security.encPin(pin), sid]);
        db.logAdmin('reset_pin', '$sid', c);
      }
      if (b.containsKey('grade')) {
        if (!levels.allGrades.contains(b['grade'])) return err('학년은 초1~초6, 중1~중3, 고1~고3 중에서 골라 주세요.');
        c.exec('UPDATE students SET grade=?, grade_check=0 WHERE id=?', [b['grade'], sid]);
      }
      if (b.containsKey('disabled')) c.exec('UPDATE students SET disabled=? WHERE id=?', [truthy(b['disabled']) ? 1 : 0, sid]);
      if (truthy(b['unlock'])) c.exec('UPDATE students SET fail_count=0, locked_until=0 WHERE id=?', [sid]);
      return ok();
    });
  }));

  // ------------------------------------------------ 미니게임
  app.get('/api/admin/modules', adminRequired((req) {
    final mods = games_registry.loadModules(force: true);
    return ok({'modules': [for (final m in mods.values) _moduleInfo(m)]});
  }));

  app.get('/api/admin/games', adminRequired((req) {
    final tbg = play.tagsByGame();
    return ok({
      'games': [for (final g in db.q('SELECT * FROM games ORDER BY archived, sort_order, created_at')) _gameJson(g, tbg)],
      'difficulties': [for (final x in levels.getLevels()) {'key': x['key'], 'label': '${(x['key'] as String).toUpperCase()} ${x['name']}'}],
      'has_records': play.hasStudentRecords(),
    });
  }));

  app.post('/api/admin/games', adminRequired((req) {
    final b = req.body();
    final mod = games_registry.getModule(pyStr(pyOr(b['module'], '')));
    if (mod == null) return err('게임 모듈을 선택해 주세요.');
    var gid = pyStr(pyOr(b['id'], '')).trim().toLowerCase();
    if (gid.isEmpty) gid = 'g_${security.tokenHex(3)}';
    if (!RegExp(r'^[a-z0-9_\-]{2,40}$').hasMatch(gid)) return err('게임 ID 는 영문 소문자·숫자·_·- 2~40자입니다.');
    if (db.q1('SELECT 1 FROM games WHERE id=?', [gid]) != null) return err('이미 있는 게임 ID 입니다. (게임 ID 는 한 번 정하면 바꾸지 않습니다)');
    final man = games_registry.manifestOf(mod);
    final n0 = promo.cleanText(pyOr(b['name'], man['title'] ?? ''), 'name');
    final name = n0.isNotEmpty ? n0 : gid;
    final rw = (man['default_rewards'] ?? const {}) as Map;
    final t = now();
    final mx = db.q1('SELECT COALESCE(MAX(sort_order),0) AS m FROM games')!['m'] as num;
    db.tx((c) {
      c.exec(
          'INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,'
          'min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,0,?,?,?)',
          [
            gid, mod['name'], name, man['description'] ?? '', man['howto'] ?? '', man['icon_emoji'] ?? '🎄',
            man['orientation'] ?? 'portrait', pyDumps(rw['coins_by_stars'] ?? [0, 10, 20, 30]),
            pyInt(rw['reward_limit'] ?? 1), pyInt(rw['min_stars_complete'] ?? 1), mx + 10, t, t,
          ]);
      db.logAdmin('game_create', gid, c);
    });
    return ok({'id': gid, 'message': '게임을 추가했습니다. 설정을 확인한 뒤 활성화하세요(기본 비활성).'});
  }));

  app.post('/api/admin/games/<gid>', adminRequired(_gameUpdate));
  app.post('/api/admin/games/<gid>/state', adminRequired(_gameState));
  app.post('/api/admin/games/<gid>/image/<kind>', adminRequired(_gameImage));

  app.post('/api/admin/games/<gid>/reset_settings', adminRequired((req) {
    final gid = req.params['gid']!;
    if (db.q1('SELECT 1 FROM games WHERE id=?', [gid]) == null) return err('게임을 찾을 수 없습니다.', 404);
    return _resetSettings([gid], req.body());
  }));

  app.post('/api/admin/games/reset_all_settings', adminRequired((req) {
    final ids = [for (final r in db.q('SELECT id FROM games WHERE archived=0')) r['id'] as String];
    return _resetSettings(ids, req.body());
  }));

  app.post('/api/admin/games/order', adminRequired((req) {
    final ids = (pyOr(req.body()['ids'], const []) as List);
    db.tx((c) {
      for (var i = 0; i < ids.length; i++) {
        c.exec('UPDATE games SET sort_order=? WHERE id=?', [(i + 1) * 10, pyStr(ids[i])]);
      }
    });
    return ok();
  }));

  _registerTags(app);
  _registerProducts(app);
  _registerPromo(app);
  _registerSettings(app);
}

Map<String, Object?> _moduleInfo(Map<String, Object?> m) {
  final man = games_registry.manifestOf(m);
  return {
    'module': m['name'], 'title': man['title'] ?? m['name'], 'valid': m['valid'], 'errors': m['errors'],
    'orientation': man['orientation'] ?? 'portrait', 'settings_schema': man['settings_schema'] ?? {},
    'default_settings': man['default_settings'] ?? {}, 'description': man['description'] ?? '',
    'howto': man['howto'] ?? '', 'icon_emoji': man['icon_emoji'] ?? '',
    'default_rewards': man['default_rewards'] ?? {}, 'validation': man['validation'],
    'version': m['version'],
  };
}

Map<String, Object?> _gameJson(db.Row g, Map<String, List<db.Row>> tbg) {
  final mod = games_registry.getModule(g['module'] as String?);
  final man = mod == null ? null : games_registry.manifestOf(mod);
  final played = db.q1("SELECT COUNT(*) AS c FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'", [g['id']])!['c'];
  final settingsJson = (pyOr(g['settings_json'], '{}')) as String;
  final hj = g['howto_cards_json'] as String?;
  return {
    'id': g['id'], 'module': g['module'], 'name': g['name'], 'description': g['description'], 'howto': g['howto'],
    'hint': g['hint'], 'icon_emoji': g['icon_emoji'], 'icon_url': truthy(g['icon_file']) ? '/media/games/${g['icon_file']}' : null,
    'map_image_url': truthy(g['map_image_file']) ? '/media/games/${g['map_image_file']}' : null,
    'orientation': man != null ? man['orientation'] : g['orientation'],
    'settings': pyLoads(settingsJson),
    'effective_settings': man != null ? {for (final d in levels.levelKeys) d: games_registry.effectiveSettings(man, pyLoads(settingsJson), d)} : {},
    'coins_by_stars': pyLoads((pyOr(g['coins_by_stars_json'], '[0,0,0,0]')) as String), 'reward_limit': g['reward_limit'],
    'min_stars_complete': g['min_stars_complete'], 'active': g.t('active'), 'archived': g.t('archived'),
    'paused': g.t('paused'), 'max_concurrent': g['max_concurrent'], 'sort_order': g['sort_order'],
    'map_x': g['map_x'], 'map_y': g['map_y'], 'module_valid': mod != null && mod['valid'] == true,
    'module_errors': mod != null ? mod['errors'] : ['게임 모듈 폴더를 찾을 수 없습니다'],
    'tags': [for (final t in tbg[g['id']] ?? const <db.Row>[]) t['code']], 'records': played,
    'howto_cards': man != null ? games_registry.effectiveCards(man, hj) : [],
    'howto_cards_custom': truthy(hj),
    'howto_cards_default': man != null ? games_registry.defaultCards(man) : [],
    'has_custom_settings': !(settingsJson.trim().isEmpty || settingsJson.trim() == '{}'),
  };
}

shelf.Response _gameUpdate(Req req) {
  final gid = req.params['gid']!;
  final g = db.q1('SELECT * FROM games WHERE id=?', [gid]);
  if (g == null) return err('게임을 찾을 수 없습니다.', 404);
  final b = req.body();
  final sets = <String, Object?>{};
  var impact = false;
  for (final e in gameFieldsText.entries) {
    final f = e.key;
    if (b.containsKey(f)) {
      final v = pyLeft(promo.cleanText(b[f], (f == 'description' || f == 'howto') ? 'long_text' : 'name'), e.value);
      if (f == 'name' && v.isEmpty) return err('표시 이름을 입력해 주세요.');
      sets[f] = v;
    }
  }
  var module = g['module'] as String;
  if (b.containsKey('module') && b['module'] != g['module']) {
    final mod = games_registry.getModule(pyStr(b['module']));
    if (mod == null) return err('게임 모듈을 찾을 수 없습니다.');
    if (g.t('active') && mod['valid'] != true) {
      return err('결과 검증 규칙이 없거나 설정이 올바르지 않은 모듈로는 교체할 수 없습니다: ${(mod['errors'] as List).join('; ')}');
    }
    sets['module'] = mod['name'];
    sets['orientation'] = games_registry.manifestOf(mod)['orientation'] ?? 'portrait';
    sets['settings_json'] = '{}';
    module = mod['name'] as String;
    impact = true;
  }
  if (b.containsKey('settings') && !sets.containsKey('module')) {
    final mod = games_registry.getModule(module);
    if (mod == null) return err('게임 모듈을 찾을 수 없습니다.');
    final (clean, errs) = games_registry.cleanSettingsInput(games_registry.manifestOf(mod), b['settings']);
    if (errs.isNotEmpty) return err(errs.join(' / '));
    sets['settings_json'] = pyDumps(clean);
    Map nz(Object? d) => {for (final e in ((pyOr(d, const {}) as Map).entries)) if (truthy(e.value)) e.key: e.value};
    if (!pyEq(nz(clean), nz(pyLoads((pyOr(g['settings_json'], '{}')) as String)))) impact = true;
  }
  if (b.containsKey('coins_by_stars')) {
    List<int> cb;
    try {
      cb = [for (final x in b['coins_by_stars'] as List) _clampI(pyInt(x), 0, 100000)].take(4).toList();
    } catch (_) {
      return err('코인 보상 값이 올바르지 않습니다.');
    }
    while (cb.length < 4) {
      cb.add(cb.isNotEmpty ? cb.last : 0);
    }
    cb[0] = 0;
    sets['coins_by_stars_json'] = pyDumps(cb);
    if (!pyEq(cb, pyLoads((pyOr(g['coins_by_stars_json'], '[]')) as String))) impact = true;
  }
  for (final (f, lo, hi) in [('reward_limit', 0, 1000), ('min_stars_complete', 0, 3), ('max_concurrent', 0, 500), ('sort_order', -100000, 100000)]) {
    if (b.containsKey(f)) {
      final v = tryInt(b[f]);
      if (v == null) return err('숫자 값이 올바르지 않습니다.');
      sets[f] = _clampI(v, lo, hi);
      if ((f == 'reward_limit' || f == 'min_stars_complete') && sets[f] != g[f]) impact = true;
    }
  }
  for (final f in ['map_x', 'map_y']) {
    if (b.containsKey(f)) {
      final v = b[f];
      if (v == null || v == '') {
        sets[f] = null;
      } else {
        final d = pyFloat(v);
        sets[f] = d < 0.0 ? 0.0 : (d > 100.0 ? 100.0 : d);
      }
    }
  }
  if (b.containsKey('howto_cards')) {
    if (b['howto_cards'] == null) {
      sets['howto_cards_json'] = null;
    } else {
      final (cards, cerrs) = games_registry.cleanCards(b['howto_cards']);
      if (cerrs.isNotEmpty) return err(cerrs.join(' / '));
      sets['howto_cards_json'] = pyDumps(cards);
    }
  }
  if (b.containsKey('paused')) sets['paused'] = truthy(b['paused']) ? 1 : 0;
  if (impact && play.hasStudentRecords() && !truthy(b['confirm'])) return _needConfirm(impactMsg);
  if (sets.isEmpty) return ok();
  sets['updated_at'] = now();
  db.tx((c) {
    c.exec('UPDATE games SET ${sets.keys.map((k) => '$k=?').join(',')} WHERE id=?', [...sets.values, gid]);
    db.logAdmin('game_update', '$gid: ${sets.keys.join(',')}', c);
  });
  return ok();
}

shelf.Response _gameState(Req req) {
  final gid = req.params['gid']!;
  final g = db.q1('SELECT * FROM games WHERE id=?', [gid]);
  if (g == null) return err('게임을 찾을 수 없습니다.', 404);
  final b = req.body();
  final sets = <String, Object?>{};
  if (b.containsKey('active')) {
    if (truthy(b['active'])) {
      final mod = games_registry.getModule(g['module'] as String?);
      if (mod == null || mod['valid'] != true) {
        return err('결과 검증 규칙이 없거나 모듈 설정이 올바르지 않아 활성화할 수 없습니다: ${(mod != null ? mod['errors'] as List : ['모듈 없음']).join('; ')}');
      }
      if (g.t('archived')) return err('보관된 게임은 먼저 보관 해제하세요.');
    }
    sets['active'] = truthy(b['active']) ? 1 : 0;
  }
  if (b.containsKey('archived')) {
    sets['archived'] = truthy(b['archived']) ? 1 : 0;
    if (truthy(b['archived'])) sets['active'] = 0;
  }
  if ((sets.containsKey('active') && sets['active'] != g['active']) || (sets.containsKey('archived') && sets['archived'] != g['archived'])) {
    if (play.hasStudentRecords() && !truthy(b['confirm'])) {
      return _needConfirm('$impactMsg (이미 받은 별·코인·완료 기록은 그대로 유지되며, 미션 수와 진행률은 활성 게임 기준으로 다시 계산됩니다.)');
    }
  }
  if (sets.isNotEmpty) {
    sets['updated_at'] = now();
    db.tx((c) {
      c.exec('UPDATE games SET ${sets.keys.map((k) => '$k=?').join(',')} WHERE id=?', [...sets.values, gid]);
      db.logAdmin('game_state', '$gid: ${pyRepr(sets)}', c);
    });
  }
  return ok();
}

shelf.Response _gameImage(Req req) {
  final gid = req.params['gid']!, kind = req.params['kind']!;
  if (kind != 'icon' && kind != 'map') return err('잘못된 요청입니다.');
  if (db.q1('SELECT 1 FROM games WHERE id=?', [gid]) == null) return err('게임을 찾을 수 없습니다.', 404);
  String? key;
  if (req.form['remove'] == '1') {
    key = null;
  } else {
    final (data, name) = uploadFile(req);
    if (data == null) return err('파일을 선택해 주세요.');
    try {
      (key, _, _) = promo.processImage(data,
          filename: name ?? '', folder: p.join(dataDir(), 'uploads', 'games'), variants: const {'s': (256, 256), 'p': (800, 800)});
    } on promo.UploadError catch (e) {
      return err(e.message);
    }
  }
  final col = kind == 'icon' ? 'icon_file' : 'map_image_file';
  db.tx((c) => c.exec('UPDATE games SET $col=?, updated_at=? WHERE id=?', [key != null ? '${key}_s.webp' : null, now(), gid]));
  return ok();
}

shelf.Response _resetSettings(List<String> ids, Map<String, Object?> b) {
  if (play.hasStudentRecords() && !truthy(b['confirm'])) {
    return _needConfirm('$impactMsg (이미 받은 별·코인·랭킹 점수는 바뀌지 않고, 앞으로 하는 게임부터 새 난이도가 적용됩니다.)');
  }
  db.tx((c) {
    for (final gid in ids) {
      c.exec("UPDATE games SET settings_json='{}', updated_at=? WHERE id=?", [now(), gid]);
    }
    db.logAdmin('reset_settings', ids.join(','), c);
  });
  return ok({'message': '${ids.length}개 게임에 새 기본 난이도를 적용했습니다.'});
}

//PART3
// ------------------------------------------------ NFC 태그
Map<String, Object?> _tagJson(db.Row t, String base, Map<Object?, db.Row> games) {
  Object? gname;
  bool gactive;
  if (t['kind'] == 'REAL') {
    final a = truthy(t['game_id']) ? awards.activityById(t['game_id']) : null;
    gname = a?['name'];
    gactive = a != null && truthy(a['play_sec']);
  } else {
    final g = games[t['game_id']];
    gname = g?['name'];
    gactive = g != null && g.t('active') && !g.t('archived');
  }
  return {
    'code': t['code'], 'name': t['name'], 'kind': t['kind'], 'game_id': t['game_id'],
    'game_name': gname, 'game_active': gactive,
    'location': t['location'], 'hint': t['hint'], 'active': t.t('active'), 'token': t['token'],
    'require_token': t.t('require_token'), 'url': netinfo.tagUrl(t, base),
    'access_count': t['access_count'], 'last_access_at': t['last_access_at'], 'verified_at': t['verified_at'],
    'verified_host': t['verified_host'], 'setup_status': tag_setup.statusOf(t),
    'completed': truthy(t['game_id']) ? db.q1('SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1', [t['game_id']])!['c'] : null,
    'visitors': db.q1('SELECT COUNT(DISTINCT student_id) AS c FROM tag_visits WHERE tag_code=?', [t['code']])!['c'],
  };
}

/// Wi-Fi 자동 연결 QR 문자열 (WIFI:T:WPA;S:이름;P:비밀번호;;) — roster.wifi_qr_text 와 같은 규칙.
String? wifiQrText() => roster.wifiQrText();

void _registerTags(App app) {
  app.get('/api/admin/tags', adminRequired((req) {
    final base = netinfo.baseUrl();
    final games = {for (final g in db.q('SELECT * FROM games')) g['id']: g};
    return ok({
      'tags': [for (final t in db.q("SELECT * FROM tags ORDER BY kind<>'JOIN', kind='SHOP', code")) _tagJson(t, base, games)],
      'base_url': base, 'qr_enabled': truthy(db.getSetting('qr_enabled', true)),
      'token_in_url': truthy(db.getSetting('tag_token_in_url', false)),
      'activities': [for (final a in awards.getActivities()) {'id': a['id'], 'name': a['name'], 'timer': truthy(a['play_sec'])}],
    });
  }));

  app.post('/api/admin/tags', adminRequired((req) {
    final b = req.body();
    final code = pyStr(pyOr(b['code'], '')).trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9_\-]{1,24}$').hasMatch(code)) return err('태그 관리 코드는 영문 대문자·숫자·_·- 1~24자입니다 (예: GAME11).');
    if (db.q1('SELECT 1 FROM tags WHERE code=?', [code]) != null) return err('이미 있는 태그 코드입니다.');
    final kind = const ['JOIN', 'GAME', 'SHOP', 'REAL'].contains(b['kind']) ? b['kind'] as String : 'GAME';
    final gid = pyOr(b['game_id'], null);
    if (kind == 'REAL') {
      if (!truthy(gid) || awards.activityById(gid) == null) return err('연결할 현실 게임을 골라 주세요.');
    } else if (truthy(gid) && db.q1('SELECT 1 FROM games WHERE id=?', [gid]) == null) {
      return err('연결할 게임을 찾을 수 없습니다.');
    }
    db.tx((c) => c.exec('INSERT INTO tags(code,name,kind,game_id,location,hint,active,token,created_at) VALUES(?,?,?,?,?,?,1,?,?)', [
          code, promo.cleanText(pyOr(b['name'], code), 'name'), kind, (kind == 'GAME' || kind == 'REAL') ? gid : null,
          promo.cleanText(b['location'], 'academy_text'), promo.cleanText(b['hint'], 'academy_text'),
          security.tokenUrlsafe(6), now(),
        ]));
    return ok();
  }));

  app.post('/api/admin/tags/new', adminRequired((req) {
    final n = _clampI(tryInt(pyOr(req.body()['count'], 1)) ?? 1, 1, 30);
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final base = netinfo.baseUrl();
    final made = <String>[];
    db.tx((c) {
      for (var k = 0; k < n; k++) {
        var code = '';
        for (var tr = 0; tr < 50; tr++) {
          code = 'C${List.generate(4, (_) => security.choice(alphabet)).join()}';
          if (c.select1('SELECT 1 FROM tags WHERE code=?', [code]) == null) break;
        }
        c.exec("INSERT INTO tags(code,name,kind,active,token,created_at) VALUES(?,?, 'NEW', 1, ?, ?)",
            [code, '새 카드 $code', security.tokenUrlsafe(6), now()]);
        made.add(code);
      }
      db.logAdmin('tag_new_cards', made.join(','), c);
    });
    final rows = db.q('SELECT * FROM tags WHERE code IN (${_marks(made.length)})', made);
    return ok({'cards': [for (final t in rows) {'code': t['code'], 'url': netinfo.tagUrl(t, base)}]});
  }));

  app.post('/api/admin/tags/<code>', adminRequired((req) {
    final code = req.params['code']!;
    final t = db.q1('SELECT * FROM tags WHERE code=?', [code]);
    if (t == null) return err('태그를 찾을 수 없습니다.', 404);
    var b = req.body();
    final sets = <String, Object?>{};
    if (b.containsKey('name')) {
      final n = promo.cleanText(b['name'], 'name');
      sets['name'] = n.isNotEmpty ? n : code;
    }
    for (final f in ['location', 'hint']) {
      if (b.containsKey(f)) sets[f] = promo.cleanText(b[f], 'academy_text');
    }
    if (b.containsKey('active')) sets['active'] = truthy(b['active']) ? 1 : 0;
    if (b.containsKey('require_token')) sets['require_token'] = truthy(b['require_token']) ? 1 : 0;
    if (b.containsKey('game_id') && t['kind'] == 'GAME') {
      final gid = pyOr(b['game_id'], null);
      if (truthy(gid) && db.q1('SELECT 1 FROM games WHERE id=?', [gid]) == null) return err('연결할 게임을 찾을 수 없습니다.');
      if (gid != t['game_id'] && play.hasStudentRecords() && !truthy(b['confirm'])) return _needConfirm(impactMsg);
      sets['game_id'] = gid;
    }
    if (b.containsKey('kind') && b['kind'] != t['kind']) {
      final nk = b['kind'];
      if (!const ['GAME', 'REAL', 'JOIN', 'SHOP'].contains(nk)) return err('태그 종류가 올바르지 않습니다.');
      final gid = pyOr(b['game_id'], null);
      if (nk == 'GAME' && (!truthy(gid) || db.q1('SELECT 1 FROM games WHERE id=?', [gid]) == null)) return err('연결할 미니게임을 골라 주세요.');
      if (nk == 'REAL' && (!truthy(gid) || awards.activityById(gid) == null)) return err('연결할 현실 게임을 골라 주세요.');
      if (t['kind'] != 'NEW' && play.hasStudentRecords() && !truthy(b['confirm'])) {
        return _needConfirm('이미 사용 중인 태그의 종류를 바꿉니다. $impactMsg');
      }
      sets['kind'] = nk;
      sets['game_id'] = (nk == 'GAME' || nk == 'REAL') ? gid : null;
      if ((b['name'] == null || b['name'] == '') && ((t['name'] as String?) ?? '').startsWith('새 카드')) {
        if (nk == 'GAME') {
          sets['name'] = db.q1('SELECT name FROM games WHERE id=?', [gid])!['name'];
        } else if (nk == 'REAL') {
          sets['name'] = awards.activityById(gid)!['name'];
        } else {
          sets['name'] = const {'JOIN': '학생 회원가입', 'SHOP': '산타의 선물 상점'}[nk];
        }
      }
      b = {for (final e in b.entries) if (e.key != 'game_id') e.key: e.value};
    }
    if (b.containsKey('game_id') && t['kind'] == 'REAL') {
      if (!truthy(b['game_id']) || awards.activityById(b['game_id']) == null) return err('연결할 현실 게임을 골라 주세요.');
      sets['game_id'] = b['game_id'];
    }
    if (truthy(b['regen_token'])) sets['token'] = security.tokenUrlsafe(6);
    if (sets.isNotEmpty) {
      db.tx((c) {
        c.exec('UPDATE tags SET ${sets.keys.map((k) => '$k=?').join(',')} WHERE code=?', [...sets.values, code]);
        db.logAdmin('tag_update', '$code: ${pyRepr(sets)}', c);
      });
    }
    return ok();
  }));

  app.get('/api/admin/tags/<code>/qr.png', adminRequired((req) {
    final code = req.params['code']!;
    final t = db.q1('SELECT * FROM tags WHERE code=?', [code]);
    if (t == null) return err('태그를 찾을 수 없습니다.', 404);
    return qrPng(netinfo.tagUrl(t), download: req.arg('download') == '1', downloadName: 'QR_$code.png');
  }));

  app.get('/api/admin/wifi_qr.png', adminRequired((req) {
    final txt = wifiQrText();
    if (txt == null) return err('관리자 > 네트워크·설정에서 학원 Wi-Fi 이름을 먼저 입력해 주세요.', 404);
    return qrPng(txt);
  }));

  app.get('/api/admin/wifi_info', adminRequired((req) => ok({
        'ssid': db.getSetting('wifi_ssid', ''), 'password': db.getSetting('wifi_password', ''),
        'security': db.getSetting('wifi_security', 'WPA'), 'has_qr': wifiQrText() != null,
      })));

  app.get('/api/admin/join_qr.png', adminRequired((req) => qrPng('${netinfo.baseUrl()}/t/JOIN')));

  app.get('/admin/print/wifi', (req) {
    if (!isAdmin(req)) return redirect('/admin');
    if (pyStr(pyOr(db.getSetting('wifi_ssid', ''), '')).isEmpty) {
      return htmlResponse(
          "<meta charset=utf-8><p style='font:16px sans-serif;padding:20px'>관리자 > 네트워크·설정에서 학원 Wi-Fi 이름·비밀번호를 먼저 입력한 뒤 다시 열어 주세요.</p>");
    }
    return htmlResponse(roster.entrancePosterHtml(), headers: {'cache-control': 'no-store'});
  });

  app.get('/api/admin/teacher_qr.png', adminRequired((req) => qrPng('${netinfo.baseUrl()}/teacher', boxSize: 8, border: 3)));

  app.get('/api/admin/tags/urls.csv', adminRequired((req) {
    final base = netinfo.baseUrl();
    final games = {for (final g in db.q('SELECT * FROM games')) g['id']: g};
    final sb = StringBuffer('﻿');
    sb.write(promo.csvRow(['태그 코드', '태그 이름', '종류', '연결된 게임', '설치 장소', '활성', 'NFC 기록용 URL', '보물']));
    for (final t in db.q('SELECT * FROM tags ORDER BY code')) {
      final g = games[t['game_id']];
      sb.write(promo.csvRow([
        t['code'], t['name'], t['kind'], g != null ? g['name'] : '', t['location'], t.t('active') ? '예' : '아니오',
        netinfo.tagUrl(t, base), t['kind'] == 'TREASURE' ? '보물' : '',
      ]));
    }
    return textResponse(sb.toString(), 'text/csv; charset=utf-8', headers: {'content-disposition': 'attachment; filename=nfc_tag_urls.csv'});
  }));

  app.get('/admin/print/tags', _printTags);
}

shelf.Response _printTags(Req req) {
  if (!isAdmin(req)) return redirect('/admin');
  final codes = [for (final c in (req.arg('codes') ?? '').split(',')) if (c.isNotEmpty) c];
  var rows = codes.isEmpty
      ? db.q('SELECT * FROM tags WHERE active=1 ORDER BY code')
      : db.q('SELECT * FROM tags WHERE code IN (${_marks(codes.length)}) ORDER BY code', codes);
  final games = {for (final g in db.q('SELECT * FROM games')) g['id']: g};
  final qrOn = truthy(db.getSetting('qr_enabled', true));
  final style = req.arg('style') ?? 'card';
  final slot = promo.resolveSlots(['print_card'], variant: 'p')['print_card'] as Map;
  final ev = promo.eventInfo('p');
  String e(Object? v) => htmlEscape(pyStr(v));
  var promoHtml = '';
  if (slot['mode'] != 'hidden') {
    final parts = <String>[];
    for (final it in (slot['items'] as List? ?? const []).cast<Map>()) {
      var inner = '';
      if (truthy(it['logo'])) inner += '<img src="${e(it['logo'])}" alt="${e(pyOr(it['alt'], ''))}">';
      if (truthy(it['show_name']) && truthy(it['name'])) inner += '<span class="pn">${e(it['name'])}</span>';
      if (truthy(it['text'])) inner += '<span class="pt">${e(it['text'])}</span>';
      parts.add('<div class="pi">$inner</div>');
    }
    final label = slot['mode'] == 'sponsors' ? '<span class="pl">협찬</span>' : '';
    promoHtml = '<div class="promo">$label${parts.join()}</div>';
  }
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  final wifiLine = ssid.isNotEmpty ? '<p class="wifi">📶 먼저 학원 Wi-Fi「${e(ssid)}」에 연결하세요 (모바일 데이터 X)</p>' : '';
  final joinWifi = ssid.isNotEmpty
      ? '<div class="jw"><img class="qr" src="/api/admin/wifi_qr.png" alt="Wi-Fi QR"><p class="wifi">① Wi-Fi QR 먼저 찍기 → ② NFC 또는 아래 QR</p></div>'
      : '';
  var hosts = '';
  for (final (logoK, textK) in [('host_logo', 'host_text'), ('organizer_logo', 'organizer_text')]) {
    if (truthy(ev[logoK]) || truthy(ev[textK])) {
      final img = truthy(ev[logoK]) ? '<img src="${e(ev[logoK])}" alt="">' : '';
      hosts += '<span class="host">$img${e(pyOr(ev[textK], ''))}</span>';
    }
  }
  final cards = <String>[];
  final base = netinfo.baseUrl();
  final kindArg = req.arg('kind');
  if (kindArg == 'treasure' || kindArg == 'normal') {
    rows = [for (final t in rows) if ((t['kind'] == 'TREASURE') == (kindArg == 'treasure')) t];
  }
  final sorted = [...rows.where((t) => t['kind'] != 'TREASURE'), ...rows.where((t) => t['kind'] == 'TREASURE')];
  for (final t in sorted) {
    final g = games[t['game_id']];
    var title = (t['kind'] == 'GAME' && g != null) ? g['name'] as String : pyStr(t['name']);
    if (t['kind'] == 'REAL') {
      final a = truthy(t['game_id']) ? awards.activityById(t['game_id']) : null;
      title = '현실 게임: ${a != null ? a['name'] : t['name']}';
    }
    var sub = const {
          'JOIN': '여기에 스마트폰을 대고 회원가입하세요', 'SHOP': '여기에 스마트폰을 대면 선물 상점이 열려요',
          'REAL': '선생님 휴대폰으로 찍으면 게임이 시작돼요', 'NEW': '(미지정 카드 — 관리자 화면에서 게임을 지정하세요)',
        }[t['kind']] ??
        '여기에 스마트폰을 대면 미션이 시작돼요';
    var qr = qrOn ? '<img class="qr" src="/api/admin/tags/${e(t['code'])}/qr.png" alt="QR">' : '';
    var qrNote = qrOn ? 'NFC가 안 되면 QR코드를 카메라로 찍어 주세요' : '';
    var trBadge = '';
    var urlOn = true;
    if (t['kind'] == 'TREASURE') {
      final (tt, ts, tqr, tb) = treasure.printParts(t, qrOn);
      title = tt;
      sub = ts;
      trBadge = tb;
      if (!tqr) {
        qr = '';
        qrNote = '';
        urlOn = false;
      }
    }
    final loc = truthy(t['location']) ? ' · ${e(t['location'])}' : '';
    cards.add('''<section class="card${trBadge.isNotEmpty ? ' treasure' : ''}">${trBadge.isNotEmpty ? '<div class="tb">${e(trBadge)}</div>' : ''}
  <div class="ev">${e(pyOr(ev['event_name'], ''))}</div>
  <h2>${e(title)}</h2><p class="sub">${e(sub)}</p>
  ${t['kind'] == 'JOIN' ? joinWifi : ''}<div class="nfc">📱 NFC</div>$qr<p class="qn">${e(qrNote)}</p>
  $wifiLine<p class="meta">태그 ${e(t['code'])}$loc</p>
  ${urlOn ? '<p class="url">${e(netinfo.tagUrl(t, base))}</p>' : ''}
  <div class="hosts">$hosts</div>$promoHtml
</section>''');
  }
  final cols = style == 'large' ? 1 : 2;
  final doc = '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>NFC 태그 안내 카드 인쇄</title>
<style>
@page { size: A4; margin: 10mm; }
body { font-family: 'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }
.bar { padding:10px; background:#eee; } @media print { .bar { display:none; } }
.grid { display:grid; grid-template-columns: repeat($cols, 1fr); gap:8mm; padding:4mm; }
.card { border:2px dashed #b22; border-radius:10px; padding:6mm; text-align:center; break-inside:avoid; page-break-inside:avoid; }
.ev { font-size:12pt; color:#b22; font-weight:bold; min-height:1em; }
h2 { margin:2mm 0; font-size:18pt; } .sub { margin:0 0 2mm; }
.nfc { font-size:14pt; font-weight:bold; color:#0a5; }
.qr { width:42mm; height:42mm; image-rendering:pixelated; margin:2mm auto; display:block; background:#fff; }
.qn,.meta { font-size:9pt; color:#555; margin:1mm 0; } .wifi { font-size:9.5pt; font-weight:bold; color:#0a5; margin:1mm 0; } .url { font-size:7.5pt; color:#777; word-break:break-all; margin:1mm 0; }
.hosts { display:flex; gap:4mm; justify-content:center; flex-wrap:wrap; font-size:9pt; }
.host img { max-height:10mm; max-width:30mm; object-fit:contain; vertical-align:middle; margin-right:2mm; }
.promo { margin-top:3mm; padding-top:2mm; border-top:1px solid #ddd; display:flex; gap:4mm; justify-content:center; align-items:center; flex-wrap:wrap; height:16mm; overflow:hidden; }
.pl { font-size:7pt; color:#999; border:1px solid #ccc; border-radius:3px; padding:0 1mm; }
.pi { display:flex; align-items:center; gap:2mm; max-width:45mm; overflow:hidden; }
.pi img { max-height:12mm; max-width:40mm; object-fit:contain; } .pn { font-weight:bold; font-size:9pt; } .pt { font-size:8pt; color:#555; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
.card.treasure { border-color:#c90; } .tb { display:inline-block; font-size:9pt; font-weight:bold; color:#7a5300; background:#fff3c4; border-radius:3mm; padding:0 2mm; }
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 협찬·홍보 내용은 지금 저장된 설정으로 채워졌습니다. 설정이 바뀌면 이 페이지를 다시 열어 인쇄하세요.
 · <a href="?style=card">2열 카드</a> · <a href="?style=large">크게</a> · <a href="?kind=treasure">보물 태그만</a> · <a href="?kind=normal">보물 제외</a></div>
<div class="grid">${cards.isNotEmpty ? cards.join() : '<p>인쇄할 활성 태그가 없습니다.</p>'}</div></body></html>''';
  return htmlResponse(doc);
}

// ------------------------------------------------ 상품·교환 신청
Map<String, Object?> _productJson(db.Row p, db.Conn conn) {
  final sp = truthy(p['sponsor_id']) ? db.q1('SELECT name, active, archived FROM sponsors WHERE id=?', [p['sponsor_id']]) : null;
  return {
    'id': p['id'], 'name': p['name'], 'description': p['description'], 'price': p['price'], 'stock': p['stock'],
    'reserved': shop.reservedStock(conn, p['id']), 'per_student_limit': p['per_student_limit'],
    'active': p.t('active'), 'sponsor_id': p['sponsor_id'], 'sponsor_name': sp?['name'],
    'sponsor_visible': sp != null && sp.t('active') && !sp.t('archived'), 'show_sponsor': p.t('show_sponsor'),
    'sort_order': p['sort_order'],
    'image': truthy(p['image_file']) ? '/media/products/${p['image_file']}_s.webp' : null,
    'approved': db.q1("SELECT COALESCE(SUM(qty),0) AS c FROM orders WHERE product_id=? AND status IN ('approved','delivered')", [p['id']])!['c'],
  };
}

/// product_fields(b) — 오류는 PyValueError/PyTypeError.
Map<String, Object?> _productFields(Map<String, Object?> b) {
  final out = <String, Object?>{};
  if (b.containsKey('name')) {
    out['name'] = promo.cleanText(b['name'], 'name');
    if ((out['name'] as String).isEmpty) throw PyValueError('상품명을 입력해 주세요.');
  }
  if (b.containsKey('description')) out['description'] = promo.cleanText(b['description'], 'long_text');
  for (final (f, lo, hi) in [('price', 0, 1000000), ('stock', 0, 100000), ('per_student_limit', 0, 1000), ('sort_order', -100000, 100000)]) {
    if (b.containsKey(f) && b[f] != '' && b[f] != null) out[f] = _clampI(pyInt(b[f]), lo, hi);
  }
  for (final f in ['active', 'show_sponsor']) {
    if (b.containsKey(f)) {
      final v = b[f];
      out[f] = (v == true || v == 1 || v == '1' || v == 'true' || v == 'on') ? 1 : 0;
    }
  }
  if (b.containsKey('sponsor_id')) {
    final sid = b['sponsor_id'];
    out['sponsor_id'] = (sid == null || sid == '' || sid == '0' || sid == 0) ? null : pyInt(sid);
  }
  return out;
}

/// request.form.to_dict() if request.files or request.form else body()
Map<String, Object?> _formOrBody(Req req) => (req.files.isNotEmpty || req.form.isNotEmpty) ? Map<String, Object?>.of(req.form) : req.body();

void _registerProducts(App app) {
  app.get('/api/admin/products', adminRequired((req) {
    final conn = db.connect();
    return ok({
      'products': [for (final p in db.q('SELECT * FROM products ORDER BY sort_order, id')) _productJson(p, conn)],
      'sponsors': [
        for (final s in db.q('SELECT * FROM sponsors ORDER BY archived, sort_order, id'))
          {'id': s['id'], 'name': s['name'], 'active': s.t('active'), 'archived': s.t('archived')}
      ],
    });
  }));

  app.post('/api/admin/products', adminRequired((req) {
    final b = _formOrBody(req);
    Map<String, Object?> f;
    try {
      f = _productFields(b);
    } on PyValueError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    } on PyTypeError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    }
    if (!f.containsKey('name') || !f.containsKey('price')) return err('상품명과 교환 가격을 입력해 주세요.');
    String? key;
    final (data, name) = uploadFile(req);
    if (data != null && data.isNotEmpty) {
      try {
        (key, _, _) = promo.processImage(data, filename: name ?? '', folder: p.join(dataDir(), 'uploads', 'products'));
      } on promo.UploadError catch (e) {
        return err(e.message);
      }
    }
    f.putIfAbsent('stock', () => 0);
    f.putIfAbsent('per_student_limit', () => 1);
    f['image_file'] = key;
    f['created_at'] = now();
    db.tx((c) => c.exec('INSERT INTO products(${f.keys.join(',')}) VALUES(${_marks(f.length)})', f.values.toList()));
    return ok();
  }));

  app.post('/api/admin/products/<int:pid>', adminRequired((req) {
    final pid = int.parse(req.params['pid']!);
    if (db.q1('SELECT 1 FROM products WHERE id=?', [pid]) == null) return err('상품을 찾을 수 없습니다.', 404);
    final b = _formOrBody(req);
    Map<String, Object?> f;
    try {
      f = _productFields(b);
    } on PyValueError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    } on PyTypeError catch (e) {
      return err(e.message.isNotEmpty ? e.message : '값이 올바르지 않습니다.');
    }
    final (data, name) = uploadFile(req);
    if (data != null && data.isNotEmpty) {
      try {
        final (key, _, _) = promo.processImage(data, filename: name ?? '', folder: p.join(dataDir(), 'uploads', 'products'));
        f['image_file'] = key;
      } on promo.UploadError catch (e) {
        return err(e.message);
      }
    }
    if (b['remove_image'] == '1' || b['remove_image'] == true) f['image_file'] = null;
    if (f.isNotEmpty) {
      db.tx((c) => c.exec('UPDATE products SET ${f.keys.map((k) => '$k=?').join(',')} WHERE id=?', [...f.values, pid]));
    }
    return ok();
  }));

  app.get('/api/admin/orders', adminRequired((req) {
    final status = req.arg('status') ?? '';
    var sql = 'SELECT o.*, s.name AS student, s.grade, s.coins_earned, s.coins_spent, p.name AS product, p.stock '
        'FROM orders o JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id';
    final args = <Object?>[];
    if (status.isNotEmpty) {
      sql += ' WHERE o.status=?';
      args.add(status);
    }
    sql += " ORDER BY o.status<>'pending', o.id DESC LIMIT 500";
    return ok({'orders': [for (final r in db.q(sql, args)) r.toMap()]});
  }));

  app.post('/api/admin/orders/<int:oid>/<action>', adminRequired((req) {
    final oid = int.parse(req.params['oid']!);
    final action = req.params['action'];
    (bool, String) r;
    if (action == 'approve') {
      r = shop.approve(oid);
    } else if (action == 'reject') {
      r = shop.reject(oid, pyStr(pyOr(req.body()['reason'], '')));
    } else if (action == 'deliver') {
      r = shop.deliver(oid);
    } else {
      return err('잘못된 요청입니다.');
    }
    return r.$1 ? ok({'message': r.$2}) : err(r.$2);
  }));
}

//PART4
// ------------------------------------------------ 협찬·홍보
Map<String, Object?> _sponsorJson(db.Row s) => {
      'id': s['id'], 'name': s['name'], 'memo': s['memo'], 'logo_s': promo.logoUrl(s['logo_key'], 's'),
      'logo_p': promo.logoUrl(s['logo_key'], 'p'), 'logo_w': s['logo_w'], 'logo_h': s['logo_h'],
      'alt_text': s['alt_text'], 'short_text': s['short_text'], 'long_text': s['long_text'],
      'show_name': s.t('show_name'), 'tier_id': s['tier_id'], 'slots': pyLoads((pyOr(s['slots_json'], '[]')) as String),
      'sort_order': s['sort_order'], 'active': s.t('active'), 'archived': s.t('archived'),
      'start_at': s['start_at'], 'end_at': s['end_at'], 'website': s['website'], 'is_sample': s.t('is_sample'),
      'visible_now': promo.visibleNow(s, now()),
      'products': [for (final p in db.q('SELECT id,name FROM products WHERE sponsor_id=?', [s['id']])) {'id': p['id'], 'name': p['name']}],
    };

Map<String, Object?> _sponsorFields(Map<String, Object?> b) {
  final f = <String, Object?>{};
  for (final k in ['name', 'memo', 'alt_text', 'short_text', 'long_text', 'website']) {
    if (b.containsKey(k)) f[k] = promo.cleanText(b[k], k);
  }
  if (f.containsKey('website') && (f['website'] as String).isNotEmpty && !RegExp(r'^https?://').hasMatch(f['website'] as String)) f['website'] = '';
  if (b.containsKey('show_name')) f['show_name'] = truthy(b['show_name']) ? 1 : 0;
  if (b.containsKey('active')) f['active'] = truthy(b['active']) ? 1 : 0;
  if (b.containsKey('tier_id')) {
    final v = b['tier_id'];
    f['tier_id'] = (v == null || v == '' || v == 0 || v == '0') ? null : pyInt(v);
  }
  if (b.containsKey('slots')) {
    final valid = {for (final r in db.q('SELECT key FROM promo_slots')) r['key']};
    f['slots_json'] = pyDumps([for (final s in (pyOr(b['slots'], const []) as List)) if (valid.contains(s)) s]);
  }
  if (b.containsKey('sort_order')) f['sort_order'] = pyInt(b['sort_order']);
  for (final k in ['start_at', 'end_at']) {
    if (b.containsKey(k)) f[k] = (b[k] != null && b[k] != '') ? pyFloat(b[k]) : null;
  }
  return f;
}

void _setProductLinks(Object? sid, Object? productIds) {
  if (productIds == null) return;
  final ids = [for (final x in productIds as List) if (pyIsDigit(pyStr(x))) int.parse(pyStr(x))];
  db.tx((c) {
    c.exec('UPDATE products SET sponsor_id=NULL WHERE sponsor_id=?${ids.isNotEmpty ? ' AND id NOT IN (${_marks(ids.length)})' : ''}', [sid, ...ids]);
    for (final pid in ids) {
      c.exec('UPDATE products SET sponsor_id=? WHERE id=?', [sid, pid]);
    }
  });
}

const List<(String, int, int)> _slotLimits = [('max_items', 1, 20), ('per_page', 1, 6), ('rotate_sec', 0, 120)];

void _registerPromo(App app) {
  app.get('/api/admin/promo', adminRequired((req) {
    final st = db.allSettings();
    final settings = <String, Object?>{for (final k in promo.promoSettingKeys) k: st[k]};
    for (final k in ['host_logo_key', 'organizer_logo_key', 'academy_logo_key']) {
      settings[k.replaceAll('_key', '_url')] = promo.logoUrl(st[k], 's');
    }
    return ok({
      'sponsors': [for (final s in db.q('SELECT * FROM sponsors ORDER BY archived, sort_order, id')) _sponsorJson(s)],
      'tiers': [for (final t in db.q('SELECT * FROM sponsor_tiers ORDER BY archived, sort_order')) t.toMap()],
      'slots': [for (final s in db.q('SELECT * FROM promo_slots ORDER BY sort_order')) s.toMap()],
      'settings': settings, 'default_modes': promo.defaultModes, 'limits': promo.limits,
      'products': [for (final p in db.q('SELECT id,name,sponsor_id FROM products ORDER BY id')) {'id': p['id'], 'name': p['name'], 'sponsor_id': p['sponsor_id']}],
    });
  }));

  app.post('/api/admin/promo/sponsors', adminRequired((req) {
    final b = req.body();
    Map<String, Object?> f;
    try {
      f = _sponsorFields(b);
    } on Exception {
      return err('입력 값이 올바르지 않습니다.');
    }
    if (!truthy(f['name'])) return err('협찬사 이름을 입력해 주세요.');
    final t = now();
    f.putIfAbsent('active', () => 0);
    f.putIfAbsent('sort_order', () => (pyOr(db.q1('SELECT COALESCE(MAX(sort_order),0) AS m FROM sponsors')!['m'], 0) as num) + 10);
    f['created_at'] = t;
    f['updated_at'] = t;
    final sid = db.tx((c) => c.exec('INSERT INTO sponsors(${f.keys.join(',')}) VALUES(${_marks(f.length)})', f.values.toList()).lastRowId);
    _setProductLinks(sid, b['product_ids']);
    promo.recordHistory('협찬사 추가: ${f['name']}');
    return ok({'id': sid});
  }));

  app.post('/api/admin/promo/sponsors/order', adminRequired((req) {
    final ids = (pyOr(req.body()['ids'], const []) as List);
    db.tx((c) {
      for (var i = 0; i < ids.length; i++) {
        c.exec('UPDATE sponsors SET sort_order=? WHERE id=?', [(i + 1) * 10, pyInt(ids[i])]);
      }
    });
    promo.recordHistory('협찬사 노출 순서 변경');
    return ok();
  }));

  app.post('/api/admin/promo/sponsors/<int:sid>', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final s = db.q1('SELECT * FROM sponsors WHERE id=?', [sid]);
    if (s == null) return err('협찬사를 찾을 수 없습니다.', 404);
    final b = req.body();
    Map<String, Object?> f;
    try {
      f = _sponsorFields(b);
    } on Exception {
      return err('입력 값이 올바르지 않습니다.');
    }
    if (f.containsKey('name') && !truthy(f['name'])) return err('협찬사 이름을 입력해 주세요.');
    if (b.containsKey('archived')) {
      f['archived'] = truthy(b['archived']) ? 1 : 0;
      if (truthy(b['archived'])) f['active'] = 0;
    }
    if (truthy(b['remove_logo'])) f['logo_key'] = null;
    if (f.isNotEmpty) {
      f['updated_at'] = now();
      db.tx((c) => c.exec('UPDATE sponsors SET ${f.keys.map((k) => '$k=?').join(',')} WHERE id=?', [...f.values, sid]));
    }
    _setProductLinks(sid, b['product_ids']);
    final changed = f.keys.where((k) => k != 'updated_at').join(', ');
    promo.recordHistory('협찬사 수정: ${s['name']} (${changed.isNotEmpty ? changed : '상품 연결'})');
    return ok();
  }));

  app.post('/api/admin/promo/sponsors/<int:sid>/duplicate', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final s = db.q1('SELECT * FROM sponsors WHERE id=?', [sid]);
    if (s == null) return err('협찬사를 찾을 수 없습니다.', 404);
    final vals = s.toMap();
    vals['name'] = pyLeft('${s['name']} (복사본)', promo.limits['name']!);
    vals['active'] = 0;
    vals['archived'] = 0;
    vals['is_sample'] = 0;
    final t = now();
    final cols = promo.sponsorCols;
    final id = db.tx((c) => c.exec('INSERT INTO sponsors(${cols.join(',')},created_at,updated_at) VALUES(${_marks(cols.length)},?,?)',
        [for (final k in cols) vals[k], t, t]).lastRowId);
    promo.recordHistory('협찬사 복제: ${s['name']}');
    return ok({'id': id});
  }));

  app.post('/api/admin/promo/sponsors/<int:sid>/logo', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final s = db.q1('SELECT * FROM sponsors WHERE id=?', [sid]);
    if (s == null) return err('협찬사를 찾을 수 없습니다.', 404);
    final (data, name) = uploadFile(req);
    if (data == null) return err('파일을 선택해 주세요.');
    String key;
    int w, h;
    try {
      (key, w, h) = promo.processImage(data, filename: name ?? '');
    } on promo.UploadError catch (e) {
      return err(e.message);
    }
    db.tx((c) => c.exec('UPDATE sponsors SET logo_key=?, logo_w=?, logo_h=?, updated_at=? WHERE id=?', [key, w, h, now(), sid]));
    promo.recordHistory('로고 교체: ${s['name']}');
    return ok({'logo': promo.logoUrl(key)});
  }));

  app.post('/api/admin/promo/tiers', adminRequired((req) {
    final b = req.body();
    db.tx((c) {
      final tiers = (pyOr(b['tiers'], const []) as List);
      for (var i = 0; i < tiers.length; i++) {
        final t = tiers[i] as Map;
        final name = promo.cleanText(t['name'], 'tier');
        if (name.isEmpty) continue;
        if (truthy(t['id'])) {
          c.exec('UPDATE sponsor_tiers SET name=?, sort_order=?, archived=? WHERE id=?', [name, i, truthy(t['archived']) ? 1 : 0, pyInt(t['id'])]);
        } else {
          c.exec('INSERT INTO sponsor_tiers(name,sort_order) VALUES(?,?)', [name, i]);
        }
      }
    });
    promo.recordHistory('협찬 등급 수정');
    return ok();
  }));

  app.post('/api/admin/promo/slots/<key>', adminRequired((req) {
    final key = req.params['key']!;
    if (db.q1('SELECT 1 FROM promo_slots WHERE key=?', [key]) == null) return err('슬롯을 찾을 수 없습니다.', 404);
    final b = req.body();
    final f = <String, Object?>{};
    if (b.containsKey('enabled')) f['enabled'] = truthy(b['enabled']) ? 1 : 0;
    for (final (k, lo, hi) in _slotLimits) {
      if (b.containsKey(k)) f[k] = _clampI(pyInt(b[k]), lo, hi);
    }
    if (f.isNotEmpty) {
      db.tx((c) => c.exec('UPDATE promo_slots SET ${f.keys.map((k) => '$k=?').join(',')} WHERE key=?', [...f.values, key]));
      promo.recordHistory('노출 위치 설정 변경: $key');
    }
    return ok();
  }));

  app.post('/api/admin/promo/settings', adminRequired((req) {
    final b = req.body();
    db.tx((c) {
      for (final k in promo.promoSettingKeys) {
        if (!b.containsKey(k) || k.endsWith('_logo_key')) continue;
        if (k == 'promo_default_mode') {
          if (promo.defaultModes.containsKey(b[k])) db.setSetting(k, b[k], c);
        } else if (const ['promo_global_off', 'promo_stats_enabled', 'promo_links_enabled'].contains(k)) {
          db.setSetting(k, truthy(b[k]), c);
        } else {
          db.setSetting(k, promo.cleanText(b[k], k), c);
        }
      }
    });
    promo.recordHistory(!b.containsKey('promo_global_off')
        ? '행사·기본 표시 설정 변경'
        : (truthy(b['promo_global_off']) ? '전체 홍보 일괄 끄기' : '전체 홍보 다시 켜기'));
    return ok();
  }));

  app.post('/api/admin/promo/settings/logo/<which>', adminRequired((req) {
    final which = req.params['which']!;
    const names = {'host': '주최', 'organizer': '주관·후원', 'academy': '학원'};
    if (!names.containsKey(which)) return err('잘못된 요청입니다.');
    if (req.form['remove'] == '1') {
      db.setSetting('${which}_logo_key', null);
    } else {
      final (data, name) = uploadFile(req);
      if (data == null) return err('파일을 선택해 주세요.');
      try {
        final (key, _, _) = promo.processImage(data, filename: name ?? '');
        db.setSetting('${which}_logo_key', key);
      } on promo.UploadError catch (e) {
        return err(e.message);
      }
    }
    promo.recordHistory('${names[which]} 로고 변경');
    return ok();
  }));

  app.get('/api/admin/promo/preview', adminRequired((req) {
    final keys = [for (final r in db.q('SELECT key FROM promo_slots ORDER BY sort_order')) r['key'] as String];
    return ok({'slots': promo.resolveSlots(keys, countStats: false), 'event': promo.eventInfo()});
  }));

  app.get('/api/admin/promo/history', adminRequired((req) => ok({
        'history': [
          for (final r in db.q('SELECT id,at,summary FROM promo_history ORDER BY id DESC LIMIT 100')) {'id': r['id'], 'at': r['at'], 'summary': r['summary']}
        ]
      })));

  app.post('/api/admin/promo/history/<int:hid>/restore', adminRequired((req) {
    final hid = int.parse(req.params['hid']!);
    final h = db.q1('SELECT * FROM promo_history WHERE id=?', [hid]);
    if (h == null) return err('이력을 찾을 수 없습니다.', 404);
    promo.recordHistory('되돌리기 전 자동 저장');
    promo.applySnapshot(pyLoads(h['snapshot_json'] as String) as Map, mode: 'restore');
    promo.recordHistory('이전 설정으로 되돌리기 (#$hid)');
    return ok();
  }));

  app.get('/api/admin/promo/export.zip', adminRequired((req) {
    return sendBytes(promo.exportZip(), 'application/zip',
        asAttachment: true, downloadName: strftime('promo_settings_%Y%m%d_%H%M.zip'));
  }));

  app.post('/api/admin/promo/import', adminRequired((req) {
    final f = req.files['file'];
    if (f == null) return err('zip 파일을 선택해 주세요.');
    final data = f.bytes.length > 60 * 1024 * 1024 + 1 ? f.bytes.sublist(0, 60 * 1024 * 1024 + 1) : f.bytes;
    int n;
    try {
      n = promo.importZip(data);
    } on promo.UploadError catch (e) {
      return err(e.message);
    } catch (_) {
      return err('가져오기 파일 형식이 올바르지 않습니다.');
    }
    return ok({'message': '협찬사 $n곳의 설정을 가져왔습니다. 기존 협찬사는 삭제하지 않고 보관 처리했습니다.'});
  }));

  app.get('/api/admin/promo/stats', adminRequired((req) {
    final names = {for (final r in db.q('SELECT id,name FROM sponsors')) r['id']: r['name']};
    final labels = {for (final r in db.q('SELECT key,label FROM promo_slots')) r['key']: r['label']};
    final rows = db.q('SELECT slot, sponsor_id, SUM(count) AS n FROM promo_stats GROUP BY slot, sponsor_id ORDER BY n DESC');
    return ok({
      'stats': [
        for (final r in rows)
          {
            'slot': labels.containsKey(r['slot']) ? labels[r['slot']] : r['slot'],
            'sponsor': truthy(r['sponsor_id']) ? (names.containsKey(r['sponsor_id']) ? names[r['sponsor_id']] : '기본 표시') : '기본 표시',
            'count': r['n'],
          }
      ]
    });
  }));

  app.get('/api/admin/promo/stats.csv', adminRequired((req) {
    return textResponse(promo.statsCsv(), 'text/csv; charset=utf-8',
        headers: {'content-disposition': 'attachment; filename=promo_exposure_stats.csv'});
  }));
}

// ------------------------------------------------ 설정·네트워크
const Map<String, Type> settingKeys = {
  'level_down_coin_pct': int, 'level_up_coin_pct': int, 'allow_level_shift': bool, 'wifi_ssid': String, 'wifi_password': String,
  'wifi_security': String, 'wifi_hidden': bool, 'duel_enabled': bool, 'duel_max_bet': int, 'duel_tap_seconds': int, 'mode': String,
  'qr_enabled': bool, 'tag_token_in_url': bool, 'event_minutes': int, 'all_complete_bonus': int,
  'max_pause_sec': int, 'allow_signup': bool, 'login_qr_enabled': bool, 'show_ranking_to_students': bool, 'ranking_size': int,
  'port': int, 'host_ip_override': String,
  'crowd_free_max': int, 'crowd_busy_min': int,
};

void _registerSettings(App app) {
  app.get('/api/admin/settings', adminRequired((req) {
    final st = db.allSettings();
    return ok({'settings': {for (final k in settingKeys.keys) k: st[k]}, 'data_dir': dataDir(), 'version': version});
  }));

  app.post('/api/admin/settings', adminRequired((req) {
    final b = req.body();
    return db.tx((c) {
      for (final e in settingKeys.entries) {
        final k = e.key, typ = e.value;
        if (!b.containsKey(k)) continue;
        Object? v = b[k];
        try {
          if (typ == bool) {
            v = truthy(v);
          } else if (typ == int) {
            v = pyInt(v);
          } else {
            v = pyStr(v);
          }
        } on Exception {
          return err('$k 값이 올바르지 않습니다.');
        }
        if (k == 'wifi_security' && !const ['WPA', 'WEP', 'nopass'].contains(v)) return err('Wi-Fi 보안 방식이 올바르지 않습니다.');
        if (k == 'wifi_ssid' || k == 'wifi_password') v = pyLeft(dropControl(v as String), 63);
        if (k == 'mode' && !const ['free', 'tour', 'ordered'].contains(v)) return err('운영 모드 값이 올바르지 않습니다.');
        if (k == 'port' && !(1 <= (v as int) && v <= 65535)) return err('포트는 1~65535 사이여야 합니다.');
        if (k == 'host_ip_override') {
          v = (v as String).trim();
          if (v.isNotEmpty && !RegExp(r'^[0-9.]{7,15}$|^[A-Za-z0-9.\-]{1,63}$').hasMatch(v)) return err('서버 주소 형식이 올바르지 않습니다.');
        }
        if (typ == int && k != 'port') v = _clampI(v as int, 0, 100000);
        db.setSetting(k, v, c);
      }
      db.logAdmin('settings', [for (final k in b.keys) if (settingKeys.containsKey(k)) k].join(','), c);
      var msg = '저장했습니다.';
      if (b.containsKey('port')) msg += ' 포트 변경은 서버를 다시 시작해야 적용되며, NFC 태그에 기록된 URL도 바뀌므로 태그를 다시 기록해야 합니다.';
      return ok({'message': msg});
    });
  }));

  app.get('/api/admin/network', adminRequired((req) {
    final port = pyInt(db.getSetting('port', 8080));
    return ok({
      'candidates': netinfo.lanIpv4Candidates(), 'selected': netinfo.serverIp(), 'port': port,
      'base_url': netinfo.baseUrl(), 'override': db.getSetting('host_ip_override', ''), 'request_host': req.host,
    });
  }));

  app.post('/api/admin/backup', adminRequired((req) {
    final path = db.backupDb('manual');
    return path != null ? ok({'message': '백업했습니다: $path'}) : err('백업에 실패했습니다.');
  }));
}
