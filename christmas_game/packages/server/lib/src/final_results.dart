/// v3.6 최종 순위 확정 (Python app/final_results.py 중 스키마·계산·확정 부분).
/// 시상 화면 API·명단·Excel·인증서·결과 백업 zip 라우트는 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'package:cg_core/cg_core.dart';

import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'rank_groups.dart' as rank_groups;
import 'treasure.dart' as treasure;

const schema = '''
CREATE TABLE IF NOT EXISTS final_snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  reason TEXT NOT NULL,            -- auto | recalc
  end_at REAL,
  data_json TEXT NOT NULL
);
''';

const Map<String, String> certDefaults = {
  'certificate_title': '미션 완주 인증서',
  'certificate_text': '위 어린이는 행사의 미션에 끝까지 도전하여 이 인증서를 드립니다.',
  'certificate_date': '',
};

void ensureSchema() {
  db.connect().script(schema);
  certDefaults.forEach((k, v) {
    if (!db.hasSetting(k)) db.setSetting(k, v);
  });
}

(Map<Object?, int>, int) _doneMap() {
  final ids = [for (final r in db.q('SELECT id FROM games WHERE active=1 AND archived=0')) r['id']];
  final done = <Object?, int>{};
  if (ids.isNotEmpty) {
    for (final r in db.q(
        'SELECT student_id, COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN (${List.filled(ids.length, '?').join(',')}) '
        'GROUP BY student_id',
        ids)) {
      done[r['student_id']] = r.i('c');
    }
  }
  return (done, ids.length);
}

List<Map<String, Object?>> _rank(List<Map<String, Object?>> rows) {
  final out = <Map<String, Object?>>[];
  Object? prev;
  var rank = 0;
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    if (r['coins'] != prev) {
      rank = i + 1;
      prev = r['coins'];
    }
    out.add({...r, 'rank': rank});
  }
  return out;
}

Map<String, Object?> compute() {
  final (done, total) = _doneMap();
  final sc = treasure.scoreSql();
  final rows = [
    for (final r in db.q('SELECT id,name,grade,$sc AS coins_earned,stars,created_at FROM students WHERE disabled=0 '
        'ORDER BY $sc DESC, stars DESC, created_at ASC, id ASC'))
      <String, Object?>{'id': r['id'], 'name': r['name'], 'grade': r['grade'], 'coins': r['coins_earned'], 'stars': r['stars'], 'done': done[r['id']] ?? 0}
  ];
  final groups = rank_groups.getGroups();
  final bands = [
    for (final g in groups)
      {
        'key': g['key'], 'name': g['name'], 'grades': List.of(g['grades'] as List),
        'rows': _rank([for (final r in rows) if ((g['grades'] as List).contains(r['grade'])) r]),
      }
  ];
  final used = {for (final g in groups) ...(g['grades'] as List)};
  return {
    'bands': bands,
    'all': _rank(rows),
    'no_band': [for (final r in _rank(rows)) if (!used.contains(r['grade'])) r],
    'mission_total': total,
  };
}

Map<String, Object?>? latest() {
  final r = db.q1('SELECT * FROM final_snapshots ORDER BY id DESC LIMIT 1');
  if (r == null) return null;
  final d = Map<String, Object?>.from(pyLoads(r['data_json'] as String) as Map);
  d.addAll({'id': r['id'], 'at': r['at'], 'reason': r['reason'], 'end_at': r['end_at']});
  return d;
}

Map<String, Object?>? _save(String reason) {
  final data = compute();
  db.tx((c) {
    c.exec('INSERT INTO final_snapshots(at,reason,end_at,data_json) VALUES(?,?,?,?)',
        [event_state.now(), reason, event_state.endedAt(), pyDumps(data)]);
    if (reason == 'recalc') {
      db.logAdmin('final_recalc', '최종 순위 다시 계산', c);
    } else {
      db.logAdmin('final_auto', '행사 종료 후 보상 유예가 끝나 최종 순위 확정', c);
    }
    db.setSetting('awards_step', 0, c);
  });
  return latest();
}

/// 행사 종료 + 보상 유예 끝 + 확정 순위 없음 → 한 번 확정.
Map<String, Object?>? maybeFinalize() {
  if (!event_state.isEnded() || !event_state.graceOver()) return latest();
  return latest() ?? _save('auto');
}

Map<String, Object?>? recalc() => _save('recalc');

Map<String, Object?>? meta() {
  final s = latest();
  if (s == null) return null;
  return {'id': s['id'], 'at': s['at'], 'reason': s['reason']};
}
