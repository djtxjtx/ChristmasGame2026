/// 미션 진행·게임 세션·보상 지급 (Python app/play.py 전체).
///
/// - 미션 수·완료율은 활성(보관 안 됨) 게임 기준으로 매번 계산한다.
/// - 보관·비활성 게임의 별·코인·완료 기록은 지우거나 회수하지 않는다.
/// - 결과 제출은 submit_key 와 세션 상태 전이(트랜잭션)로 한 번만 보상한다.
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart';
import 'crowd.dart' as crowd;
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'games_registry.dart' as games_registry;
import 'levels.dart' as levels;
import 'rank_groups.dart' as rank_groups;
import 'security.dart' as security;
import 'shop.dart' as shop;

const List<String> terminal = ['completed', 'abandoned', 'rejected', 'expired'];

typedef OwnerOk = bool Function(db.Row s);

List<db.Row> activeGames() => db.q('SELECT * FROM games WHERE active=1 AND archived=0 ORDER BY sort_order, created_at');

db.Row? gameRow(String? gameId) => db.q1('SELECT * FROM games WHERE id=?', [gameId]);

Map<String, List<db.Row>> tagsByGame() {
  final out = <String, List<db.Row>>{};
  for (final t in db.q("SELECT * FROM tags WHERE kind='GAME' AND game_id IS NOT NULL ORDER BY code")) {
    out.putIfAbsent(t['game_id'] as String, () => []).add(t);
  }
  return out;
}

/// {total, completed, remaining, rate, done_ids(Set), all_complete}
Map<String, Object?> progress(Object? studentId) {
  final ids = [for (final g in activeGames()) g['id'] as String];
  final done = <String>{};
  if (ids.isNotEmpty && truthy(studentId)) {
    final marks = List.filled(ids.length, '?').join(',');
    for (final r in db.q('SELECT game_id FROM completions WHERE student_id=? AND completed=1 AND game_id IN ($marks)', [studentId, ...ids])) {
      done.add(r['game_id'] as String);
    }
  }
  final total = ids.length;
  return {
    'total': total,
    'completed': done.length,
    'remaining': total - done.length,
    'rate': total > 0 ? pyRound(100 * done.length / total) : 0,
    'done_ids': done,
    'all_complete': total > 0 && done.length == total,
  };
}

Map<String, Object?> pick(Map<String, Object?> m, List<String> keys) => {for (final k in keys) k: m[k]};

Map<String, Object?> studentSummary(db.Row st) {
  final reserved = shop.reservedCoins(db.connect(), st['id']);
  final balance = st.i('coins_earned') - st.i('coins_spent');
  return {
    'id': st['id'],
    'name': st['name'],
    'grade': st['grade'],
    'coins_earned': st['coins_earned'],
    'coins_balance': balance,
    'coins_reserved': reserved,
    'coins_available': balance - reserved,
    'stars': st['stars'],
  };
}

Set<String> visitedGames(Object? studentId) => {
      for (final r in db.q('SELECT game_id FROM tag_visits WHERE student_id=? AND game_id IS NOT NULL', [studentId])) r['game_id'] as String
    };

/// (가능 여부, 이유). 모드: free / tour / ordered.
(bool, String) canPlay(Object? studentId, db.Row? game, {String? mode, Map<String, Object?>? prog}) {
  if (game == null || game.t('archived')) return (false, '현재 운영하지 않는 미션입니다.');
  if (!game.t('active')) return (false, '현재 운영하지 않는 미션입니다.');
  if (game.t('paused')) return (false, '이 미션은 잠시 쉬는 중이에요. 다른 미션을 먼저 해 보세요!');
  final maxC = game.i('max_concurrent');
  if (maxC > 0) {
    final cnt = db.q1(
        "SELECT COUNT(*) AS c FROM play_sessions WHERE game_id=? AND preview=0 AND status IN ('active','paused')"
        ' AND student_id<>? AND last_seen>?',
        [game['id'], pyOr(studentId, -1), now() - 180])!.i('c');
    if (cnt >= maxC) return (false, '지금 이 미션에 친구들이 많아요. 잠시 후 다시 와 주세요!');
  }
  mode = (truthy(mode) ? mode : null) ?? (db.getSetting('mode', 'tour') as String?);
  if (mode == 'tour') {
    if (!visitedGames(studentId).contains(game['id'])) return (false, '이 미션은 설치된 NFC 태그를 찾아 스마트폰을 대면 열려요!');
  } else if (mode == 'ordered') {
    prog ??= progress(studentId);
    final done = prog['done_ids'] as Set;
    for (final g in activeGames()) {
      if (done.contains(g['id'])) continue;
      if (g['id'] != game['id']) return (false, "순서대로 진행해요. 먼저 '${g['name']}' 미션을 완료해 주세요.");
      break;
    }
  }
  return (true, '');
}

void recordTagVisit(Object? studentId, db.Row tag) {
  final t = now();
  db.tx((c) => c.exec(
      'INSERT INTO tag_visits(student_id,tag_code,game_id,first_at,last_at) VALUES(?,?,?,?,?)'
      ' ON CONFLICT(student_id,tag_code) DO UPDATE SET last_at=excluded.last_at, count=count+1, game_id=excluded.game_id',
      [studentId, tag['code'], tag['game_id'], t, t]));
}

(Map<String, Object?>?, Map<String, Object?>?) gameSettings(db.Row game, String difficulty) {
  final mod = games_registry.getModule(game['module'] as String?);
  if (mod == null) return (null, null);
  final saved = pyLoads((pyOr(game['settings_json'], '{}')) as String);
  return (mod, games_registry.effectiveSettings(games_registry.manifestOf(mod), saved, difficulty));
}

(Map<String, Object?>?, String?) startSession(Object? studentId, db.Row game, String difficulty,
    {bool preview = false, String mode = 'normal', int coinPct = 100, String? baseLevel}) {
  final (mod, settings0) = gameSettings(game, difficulty);
  if (mod == null || mod['valid'] != true) return (null, '게임 모듈을 찾을 수 없거나 설정이 올바르지 않습니다.');
  final settings = levels.applyMode(games_registry.manifestOf(mod), settings0!, mode);
  final t = now();
  final sid = security.tokenUrlsafe(18);
  final key = security.tokenUrlsafe(12);
  db.tx((c) {
    if (studentId != null && !preview) {
      c.exec(
          "UPDATE play_sessions SET status='abandoned', ended_at=?, reject_reason='다른 게임 시작' "
          "WHERE student_id=? AND preview=0 AND status IN ('active','paused')",
          [t, studentId]);
    }
    c.exec(
        'INSERT INTO play_sessions(id,student_id,game_id,module,difficulty,preview,status,started_at,last_seen,settings_json,submit_key,'
        "mode,coin_pct,base_level) VALUES(?,?,?,?,?,?,'active',?,?,?,?,?,?,?)",
        [sid, studentId, game['id'], game['module'], difficulty, preview ? 1 : 0, t, t, pyDumps(settings), key, mode, coinPct,
          baseLevel ?? difficulty]);
  });
  return ({
    'session_id': sid, 'submit_key': key, 'settings': settings, 'difficulty': difficulty, 'mode': mode, 'coin_pct': coinPct,
    'preview': preview,
  }, null);
}

db.Row? getSession(String sid) => db.q1('SELECT * FROM play_sessions WHERE id=?', [sid]);

bool pauseSession(String sid, OwnerOk ownerOk) {
  final t = now();
  return db.tx((c) {
    final s = c.select1('SELECT * FROM play_sessions WHERE id=?', [sid]);
    if (s == null || !ownerOk(s) || s['status'] != 'active') return false;
    c.exec("UPDATE play_sessions SET status='paused', paused_at=?, pause_count=pause_count+1, last_seen=? WHERE id=?", [t, t, sid]);
    return true;
  });
}

Map<String, Object?> resumeSession(String sid, OwnerOk ownerOk) {
  final t = now();
  final maxPause = pyFloat(db.getSetting('max_pause_sec', 300));
  return db.tx((c) {
    final s = c.select1('SELECT * FROM play_sessions WHERE id=?', [sid]);
    if (s == null || !ownerOk(s)) return {'ok': false, 'error': '세션을 찾을 수 없어요.'};
    if (s['status'] == 'active') return {'ok': true};
    if (s['status'] != 'paused') return {'ok': false, 'expired': true, 'error': '이 게임은 이미 끝났어요. 다시 도전해 주세요!'};
    final total = (s['paused_total'] as num) + (t - ((s['paused_at'] as num?) ?? t));
    if (total > maxPause) {
      c.exec("UPDATE play_sessions SET status='expired', ended_at=?, paused_total=?, reject_reason='일시정지 시간 초과' WHERE id=?", [t, total, sid]);
      return {'ok': false, 'expired': true, 'error': '너무 오래 멈춰 있어서 이번 게임은 종료되었어요. 다시 도전해 주세요!'};
    }
    c.exec("UPDATE play_sessions SET status='active', paused_at=NULL, paused_total=?, last_seen=? WHERE id=?", [total, t, sid]);
    return {'ok': true};
  });
}

bool abandonSession(String sid, OwnerOk ownerOk) => db.tx((c) {
      final s = c.select1('SELECT * FROM play_sessions WHERE id=?', [sid]);
      if (s == null || !ownerOk(s) || terminal.contains(s['status'])) return false;
      c.exec("UPDATE play_sessions SET status='abandoned', ended_at=?, reject_reason='학생이 나감' WHERE id=?", [now(), sid]);
      return true;
    });

void expireIdleSessions() {
  final limit = pyFloat(db.getSetting('session_idle_expire_sec', 900));
  final t = now();
  final maxPause = pyFloat(db.getSetting('max_pause_sec', 300));
  db.tx((c) => c.exec(
      "UPDATE play_sessions SET status='expired', ended_at=?, reject_reason='장시간 응답 없음' "
      "WHERE status IN ('active','paused') AND COALESCE(last_seen, started_at) < ?",
      [t, t - limit - maxPause]));
}

String nextHint(int studentId) {
  final prog = progress(studentId);
  if (prog['all_complete'] == true) return '모든 미션을 완료했어요! 선물 상점에 가 보세요.';
  final mode = db.getSetting('mode', 'tour');
  if (mode != 'ordered') {
    final rec = crowd.recommend(studentId, prog: prog);
    if (rec != null) return rec['text'] as String;
  }
  final tbg = tagsByGame();
  final done = prog['done_ids'] as Set;
  for (final g in activeGames()) {
    if (done.contains(g['id'])) continue;
    final hint = g['hint'] as String?;
    final place = truthy(hint)
        ? hint!
        : [for (final t in tbg[g['id']] ?? const <db.Row>[]) if (truthy(t['location'])) t['location'] as String].join(', ');
    if (mode == 'ordered') return '다음 미션: ${g['name']}${place.isNotEmpty ? ' — $place' : ''}';
    return '아직 남은 미션: ${g['name']}${place.isNotEmpty ? ' (힌트: $place)' : ''}';
  }
  return '';
}

/// 결과 제출 → (응답, 상태 코드). 같은 세션을 다시 제출하면 처음 응답 + duplicate.
(Map<String, Object?>, int) submitResult(String sid, String submitKey, Object? result, OwnerOk ownerOk) {
  final t = now();
  return db.tx((c) {
    final s = c.select1('SELECT * FROM play_sessions WHERE id=?', [sid]);
    if (s == null || !ownerOk(s)) return ({'ok': false, 'error': '게임 기록을 찾을 수 없어요.'}, 404);
    if (s['submit_key'] != submitKey) return ({'ok': false, 'error': '잘못된 제출입니다.'}, 403);
    if (s['status'] == 'completed') {
      final resp = Map<String, Object?>.from(pyLoads((pyOr(s['response_json'], '{"ok": true}')) as String) as Map);
      resp['duplicate'] = true;
      return (resp, 200);
    }
    const msgs = {
      'abandoned': '다른 게임을 시작해서 이 게임은 종료되었어요.',
      'expired': '시간이 너무 지나 이 게임은 종료되었어요.',
      'rejected': '이 게임 결과는 인정되지 않았어요.',
    };
    if (msgs.containsKey(s['status'])) return ({'ok': false, 'error': '${msgs[s['status']]} 다시 도전해 주세요!'}, 409);
    final pausedAt = s['paused_at'] as num?;
    final endT = (s['status'] == 'paused' && truthy(pausedAt)) ? pausedAt! : t;
    final startedAt = s['started_at'] as num;
    final activeRaw = endT - startedAt - (s['paused_total'] as num);
    final active = activeRaw > 0 ? activeRaw.toDouble() : 0.0;
    final game = c.select1('SELECT * FROM games WHERE id=?', [s['game_id']]);
    final mod = games_registry.getModule(s['module'] as String?);
    final settings = pyLoads(s['settings_json'] as String) as Map;
    if (mod == null || game == null) return ({'ok': false, 'error': '게임 정보를 찾을 수 없어요.'}, 404);
    final manifest = games_registry.manifestOf(mod);
    final (ok, reason, clean) = games_registry.validateResult(manifest, settings, result, active);
    if (!ok) {
      c.exec(
          "UPDATE play_sessions SET status='rejected', ended_at=?, active_sec=?, result_json=?, reject_reason=? WHERE id=?",
          [t, active, pyLeft(pyDumps(result), 2000), reason, sid]);
      return ({'ok': false, 'error': '결과를 확인할 수 없어 인정되지 않았어요. ($reason)'}, 422);
    }
    final score = clean!['score'] as num;
    final stars = games_registry.starsFor(score, settings);
    final unit = manifest['score_unit'] ?? '점';
    final scoreText = '${pyStr(score)}$unit';
    final studentId = s['student_id'] as int?;
    final preview = s.t('preview');
    if (!preview && studentId != null && !event_state.rewardAllowed(startedAt, t)) {
      final resp = {
        'ok': true, 'preview': false, 'event_ended': true, 'event_msg': event_state.endedMsg,
        'result': {'score': score, 'score_text': scoreText, 'stars': stars, 'coins': 0, 'coin_note': '행사가 끝나 보상이 지급되지 않았어요.', 'completed': false},
      };
      c.exec(
          "UPDATE play_sessions SET status='completed', ended_at=?, active_sec=?, result_json=?, score=?, stars=?, coins=0,"
          " paused_at=NULL, reject_reason='행사 종료 후 제출', response_json=? WHERE id=?",
          [t, active, pyDumps(clean), score, stars, pyDumps(resp), sid]);
      return (resp, 200);
    }
    var coins = 0;
    var coinNote = '';
    final minStars = game.i('min_stars_complete');
    final completedNow = stars >= (minStars > 0 ? minStars : 0);
    var bonus = 0;
    Map<String, Object?>? rankBefore;
    if (!preview && studentId != null) {
      rankBefore = rank_groups.position(studentId, c);
      final comp = c.select1('SELECT * FROM completions WHERE student_id=? AND game_id=?', [studentId, game['id']]);
      final rewarded = comp == null ? 0 : comp.i('rewarded_plays');
      final table = pyLoads((pyOr(game['coins_by_stars_json'], '[0]')) as String) as List;
      final rlimit = game.i('reward_limit');
      if (stars > 0 && (rlimit <= 0 || rewarded < rlimit)) {
        coins = table.isNotEmpty ? pyInt(table[stars < table.length - 1 ? stars : table.length - 1]) : 0;
        final pct = (s['coin_pct'] as num?) ?? 100;
        if (pct != 100 && coins > 0) {
          final v = pyRound(coins * pct / 100);
          coins = v > 1 ? v : 1;
        }
      } else if (stars > 0) {
        coinNote = '이 미션의 코인 보상 횟수를 모두 사용했어요. 기록은 저장돼요!';
      }
      final prevBest = comp == null ? 0 : comp.i('best_stars');
      final starGain = stars - prevBest > 0 ? stars - prevBest : 0;
      final wasComplete = comp != null && comp.t('completed');
      if (comp != null) {
        c.exec(
            'UPDATE completions SET best_score=MAX(best_score,?), best_stars=MAX(best_stars,?), plays=plays+1,'
            ' rewarded_plays=rewarded_plays+?, coins_total=coins_total+?, completed=MAX(completed,?),'
            ' first_completed_at=COALESCE(first_completed_at, CASE WHEN ? THEN ? END), last_at=? '
            'WHERE student_id=? AND game_id=?',
            [score, stars, coins > 0 ? 1 : 0, coins, completedNow ? 1 : 0, completedNow ? 1 : 0, t, t, studentId, game['id']]);
      } else {
        c.exec(
            'INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)'
            ' VALUES(?,?,?,?,1,?,?,?,?,?)',
            [studentId, game['id'], score, stars, coins > 0 ? 1 : 0, coins, completedNow ? 1 : 0, completedNow ? t : null, t]);
      }
      if (coins != 0) {
        c.exec('INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,?,?,?)',
            [studentId, coins, 'game', '${game['id']}:$sid', t]);
      }
      c.exec('UPDATE students SET coins_earned=coins_earned+?, stars=stars+? WHERE id=?', [coins, starGain, studentId]);
      final bonusAmt = pyInt(pyOr(db.getSetting('all_complete_bonus', 0), 0));
      if (completedNow && !wasComplete && bonusAmt > 0) {
        final ids = [for (final r in c.select('SELECT id FROM games WHERE active=1 AND archived=0')) r['id']];
        if (ids.isNotEmpty) {
          final marks = List.filled(ids.length, '?').join(',');
          final n = c.scalarInt('SELECT COUNT(*) FROM completions WHERE student_id=? AND completed=1 AND game_id IN ($marks)', [studentId, ...ids]);
          final got = c.scalarInt("SELECT COUNT(*) FROM coin_ledger WHERE student_id=? AND kind='bonus' AND ref='all_complete'", [studentId]);
          if (n == ids.length && got == 0) {
            bonus = bonusAmt;
            c.exec("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,'bonus','all_complete',?)", [studentId, bonus, t]);
            c.exec('UPDATE students SET coins_earned=coins_earned+? WHERE id=?', [bonus, studentId]);
          }
        }
      }
    }
    final resp = <String, Object?>{
      'ok': true,
      'preview': preview,
      'result': {
        'score': score, 'score_text': scoreText, 'stars': stars, 'coins': coins + bonus,
        'coin_note': bonus == 0 ? coinNote : '전체 미션 완료 보너스 $bonus코인 포함!', 'completed': completedNow,
      },
    };
    if (studentId != null && !preview) {
      final st = c.select1('SELECT * FROM students WHERE id=?', [studentId])!;
      final prog = progress(studentId);
      resp['me'] = studentSummary(st);
      resp['progress'] = pick(prog, const ['total', 'completed', 'remaining', 'rate']);
      resp['all_complete'] = prog['all_complete'];
      resp['next_hint'] = nextHint(studentId);
      final ru = rank_groups.rankUp(rankBefore, rank_groups.position(studentId, c));
      if (ru != null) resp['rank_up'] = ru;
    } else {
      resp['preview_note'] = '관리자 테스트 플레이 결과는 기록·보상에 반영되지 않습니다.';
    }
    c.exec(
        "UPDATE play_sessions SET status='completed', ended_at=?, active_sec=?, result_json=?, score=?, stars=?, coins=?,"
        ' paused_at=NULL, response_json=? WHERE id=?',
        [t, active, pyDumps(clean), score, stars, coins + bonus, pyDumps(resp), sid]);
    return (resp, 200);
  });
}

void touchSession(String sid) =>
    db.tx((c) => c.exec("UPDATE play_sessions SET last_seen=? WHERE id=? AND status IN ('active','paused')", [now(), sid]));

String difficultyFor(db.Row student) => levels.levelForStudent(student);

bool hasStudentRecords() => db.q1("SELECT COUNT(*) AS c FROM play_sessions WHERE preview=0 AND status='completed'")!.i('c') > 0;
