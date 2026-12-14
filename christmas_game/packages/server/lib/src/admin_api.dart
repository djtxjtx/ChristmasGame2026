/// 교사용 관리자 API (Python app/admin_api.py 전체): 대시보드, 학생, 미니게임, NFC 태그, 상품, 교환 승인,
/// 협찬·홍보, 네트워크, 설정, 인쇄 화면, QR.
library;

import 'dart:io';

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
