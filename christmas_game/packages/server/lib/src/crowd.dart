/// 붐비지 않는 미션 안내 (Python app/crowd.py 전체). 학생에게는 색·단계 글자만 보낸다.
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart' as clock;
import 'db.dart' as db;
import 'play.dart' as play;

const int windowSec = 180;
const int cacheSec = 30;
const int redWarnSec = 300;
const Map<String, Map<String, Object>> levels = {
  'free': {'level': 'free', 'label': '여유', 'emoji': '🟢', 'rank': 0},
  'normal': {'level': 'normal', 'label': '보통', 'emoji': '🟡', 'rank': 1},
  'busy': {'level': 'busy', 'label': '붐빔', 'emoji': '🔴', 'rank': 2},
};

final Map<String, Map<String, Object>> _cache = {};
final Map<String, Map<String, double>> _redSince = {};

double _now() => clock.now();

Map<String, int> thresholds() {
  var freeMax = 2, busyMin = 6;
  try {
    freeMax = pyInt(db.getSetting('crowd_free_max', 2));
  } on PyValueError {
    freeMax = 2;
  } on PyTypeError {
    freeMax = 2;
  }
  try {
    busyMin = pyInt(db.getSetting('crowd_busy_min', 6));
  } on PyValueError {
    busyMin = 6;
  } on PyTypeError {
    busyMin = 6;
  }
  if (freeMax < 0) freeMax = 0;
  if (busyMin < freeMax + 1) busyMin = freeMax + 1;
  return {'free_max': freeMax, 'busy_min': busyMin};
}

int _cmpCand((int, num, String) a, (int, num, String) b) {
  if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
  if (a.$2 != b.$2) return a.$2.compareTo(b.$2);
  return a.$3.compareTo(b.$3);
}

Map<String, Set<int>> _members(double now) {
  final since = now - windowSec;
  final where = <int, (int, num, String)>{};
  void consider(int sid, (int, num, String) cand) {
    final cur = where[sid];
    if (cur == null || _cmpCand(cand, cur) > 0) where[sid] = cand;
  }

  for (final r in db.q(
      "SELECT student_id, game_id, last_seen FROM play_sessions WHERE preview=0 AND student_id IS NOT NULL"
      " AND status IN ('active','paused') AND last_seen>?",
      [since])) {
    consider(r.i('student_id'), (1, (r['last_seen'] as num?) ?? 0, r['game_id'] as String));
  }
  for (final r in db.q('SELECT student_id, game_id, last_at FROM tag_visits WHERE game_id IS NOT NULL AND last_at>?', [since])) {
    consider(r.i('student_id'), (0, (r['last_at'] as num?) ?? 0, r['game_id'] as String));
  }
  final out = <String, Set<int>>{};
  where.forEach((sid, c) => out.putIfAbsent(c.$3, () => <int>{}).add(sid));
  return out;
}

(String, double) levelFor(int count, int limit, [Map<String, int>? th]) {
  th ??= thresholds();
  final v = limit > 0 ? count / limit * th['busy_min']! : count.toDouble();
  final key = v >= th['busy_min']! ? 'busy' : (v <= th['free_max']! ? 'free' : 'normal');
  return (key, v);
}

Map<String, double> _trackRed(Map<String, String> states, double now) {
  final rs = _redSince.putIfAbsent(db.dbPath(), () => {});
  states.forEach((gid, lv) {
    if (lv == 'busy') {
      rs.putIfAbsent(gid, () => now);
    } else {
      rs.remove(gid);
    }
  });
  return Map.of(rs);
}

int _limitOf(db.Row g) {
  final m = g.i('max_concurrent');
  return m > 0 ? m : 0;
}

/// {game_id: {count, limit, value, level, _members}}
Map<String, Map<String, Object?>> snapshot({List<db.Row>? games, bool cached = false, double? now}) {
  now ??= _now();
  final key = db.dbPath();
  Map<String, Set<int>>? members;
  if (cached) {
    final c = _cache[key];
    if (c != null) {
      final age = now - (c['at'] as double);
      if (age >= 0 && age < cacheSec) members = c['members'] as Map<String, Set<int>>;
    }
  }
  if (members == null) {
    members = _members(now);
    _cache[key] = {'at': now, 'members': members};
  }
  games ??= play.activeGames();
  final th = thresholds();
  final out = <String, Map<String, Object?>>{};
  for (final g in games) {
    final gid = g['id'] as String;
    final mem = members[gid] ?? <int>{};
    final lim = _limitOf(g);
    final (lv, v) = levelFor(mem.length, lim, th);
    out[gid] = {'count': mem.length, 'limit': lim, 'value': pyRoundTo(v, 2), 'level': lv, '_members': mem};
  }
  _trackRed({for (final e in out.entries) e.key: e.value['level'] as String}, now);
  return out;
}

void invalidate() => _cache.remove(db.dbPath());

Map<String, Object?> publicBadge(Map<String, Object?> state) {
  final lv = levels[state['level']]!;
  return {'level': lv['level'], 'label': lv['label'], 'emoji': lv['emoji']};
}

String placeOf(db.Row game, [Map<String, List<db.Row>>? tbg]) {
  tbg ??= play.tagsByGame();
  final loc = [for (final t in tbg[game['id']] ?? const <db.Row>[]) if (truthy(t['location'])) t['location'] as String].join(', ');
  return loc.isNotEmpty ? loc : ((game['hint'] as String?) ?? '');
}

Map<String, Object?>? recommend(int studentId, {Map<String, Object?>? prog, Map<String, Map<String, Object?>>? snap, List<db.Row>? games}) {
  prog ??= play.progress(studentId);
  games ??= play.activeGames();
  snap ??= snapshot(games: games);
  final th = thresholds();
  (double, int, db.Row, String)? best;
  final done = prog['done_ids'] as Set;
  for (var idx = 0; idx < games.length; idx++) {
    final g = games[idx];
    if (done.contains(g['id']) || g.t('paused')) continue;
    final st = snap[g['id']];
    final mem = st == null ? <int>{} : st['_members'] as Set<int>;
    final n = mem.difference({studentId}).length;
    final (lv, v) = levelFor(n, _limitOf(g), th);
    if (best == null || v < best.$1 || (v == best.$1 && idx < best.$2)) best = (v, idx, g, lv);
  }
  if (best == null) return null;
  final g = best.$3, lv = best.$4;
  final place = placeOf(g);
  final tail = place.isNotEmpty ? ' 📍 $place' : '';
  final String text;
  if (lv == 'free') {
    text = '지금 ${g['name']} 미션이 한산해요!$tail';
  } else if (lv == 'normal') {
    text = '지금은 ${g['name']} 미션이 가장 덜 붐벼요.$tail';
  } else {
    text = '모든 미션이 붐비고 있어요. ${g['name']} 미션이 그나마 여유 있어요.$tail';
  }
  return {'game_id': g['id'], 'name': g['name'], 'level': lv, 'text': text};
}

(Map<String, Map<String, Object?>>, Map<String, Object?>?) mapInfo(
    int studentId, String mode, Map<String, Object?> prog, List<db.Row> games) {
  final snap = snapshot(games: games, cached: true);
  final badges = {for (final e in snap.entries) e.key: publicBadge(e.value)};
  Map<String, Object?>? rec;
  if (!(prog['all_complete'] as bool)) {
    if (mode == 'ordered') {
      final done = prog['done_ids'] as Set;
      for (final g in games) {
        if (!done.contains(g['id'])) {
          final place = placeOf(g);
          rec = {'game_id': g['id'], 'text': '다음 미션: ${g['name']}${place.isNotEmpty ? ' 📍 $place' : ''}'};
          break;
        }
      }
    } else {
      final r = recommend(studentId, prog: prog, snap: snap, games: games);
      if (r != null) rec = {'game_id': r['game_id'], 'text': r['text']};
    }
  }
  return (badges, rec);
}

/// 관리자 대시보드 rows 에 crowd 를 붙이고 5분 넘게 붐비는 미션 경고를 돌려준다.
(List<Map<String, Object?>>, Map<String, int>) dashboardInfo(List<Map<String, Object?>> rows, {double? now}) {
  now ??= _now();
  final games = [for (final r in rows) play.gameRow(r['id'] as String)].whereType<db.Row>().toList();
  final snap = snapshot(games: games, now: now);
  final rs = Map.of(_redSince[db.dbPath()] ?? const <String, double>{});
  final warnings = <Map<String, Object?>>[];
  for (final r in rows) {
    final s = snap[r['id']];
    if (s == null) continue;
    final lv = levels[s['level']]!;
    final since = s['level'] == 'busy' ? rs[r['id']] : null;
    r['crowd'] = {
      'level': lv['level'], 'label': lv['label'], 'emoji': lv['emoji'], 'count': s['count'],
      'limit': s['limit'], 'busy_since': since, 'busy_sec': since != null ? pyRound(now - since) : 0,
    };
    if (since != null && now - since >= redWarnSec && truthy(r['active'])) {
      final mins = ((now - since) / 60).floor();
      warnings.add({
        'game_id': r['id'], 'minutes': mins,
        'text': '${r['name']} 미션이 5분 넘게 붐빕니다 (약 $mins분째, ${s['count']}명). 다른 미션으로 안내해 주세요.',
      });
    }
  }
  return (warnings, thresholds());
}
