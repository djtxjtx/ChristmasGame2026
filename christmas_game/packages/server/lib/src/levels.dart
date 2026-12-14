/// 학년·단계 (Python app/levels.py) — DB 설정을 읽고 쓰는 부분. 순수 규칙은 cg_core levels.dart.
library;

import 'package:cg_core/cg_core.dart' as core;

import 'clock.dart';
import 'db.dart' as db;

export 'package:cg_core/cg_core.dart'
    show levelKeys, gradeGroups, allGrades, defaultLevels, oldKeyMap, applyMode, demoSeconds, assistTime, challengeTime, challengeSpeed;

List<Map<String, Object?>> getLevels() => core.normalizeLevels(db.getSetting('levels'));

/// save_levels(items) — 오류는 PyValueError(한국어 메시지).
List<Map<String, Object?>> saveLevels(Object? items) {
  final out = core.validateLevels(items);
  db.setSetting('levels', out);
  return out;
}

Map<String, String> levelNames() => core.levelNamesOf(getLevels());

String levelForGrade(String? grade, [Object? gradeCheck = 0]) => core.levelForGrade(grade, gradeCheck, getLevels());

/// level_for_student(st) — st 는 Row 또는 Map.
String levelForStudent(Object st) {
  if (st is db.Row) {
    return levelForGrade(st['grade'] as String?, st.has('grade_check') ? st['grade_check'] : 0);
  }
  final m = st as Map;
  return levelForGrade(m['grade'] as String?, m.containsKey('grade_check') ? m['grade_check'] : 0);
}

int coinPct(int step) => core.coinPctFor(step,
    downPct: step < 0 ? db.getSetting('level_down_coin_pct', 80) : null,
    upPct: step > 0 ? db.getSetting('level_up_coin_pct', 100) : null);

/// shifted(base, step) → (단계, 모드, 코인 %)
(String, String, int) shifted(String? base, num step) => core.shiftedLevel(base, step, coinPct: coinPct);

/// migrate_v6() — 1회만. 실행 전 DB 백업.
Map<String, Object?>? migrateV6() {
  if (core.truthy(db.getSetting('levels_migrated_v6'))) return null;
  final backup = db.backupDb('before_levels_v6');
  var changedGames = 0;
  var flagged = 0;
  db.tx((c) {
    for (final g in c.select('SELECT id, settings_json FROM games')) {
      Object? s;
      try {
        s = core.pyLoads((g['settings_json'] as String?) ?? '{}');
      } on FormatException {
        s = {};
      }
      if (s is! Map) s = {};
      final neu = core.migrateSettingsV6(s);
      if (neu == null) continue;
      c.exec('UPDATE games SET settings_json=? WHERE id=?', [core.pyDumps(neu), g['id']]);
      changedGames++;
    }
    for (final st in c.select('SELECT id, grade FROM students')) {
      if (!core.allGrades.contains(st['grade'])) {
        c.exec('UPDATE students SET grade_check=1 WHERE id=?', [st['id']]);
        flagged++;
      }
    }
    db.setSetting('levels_migrated_v6', {'at': now(), 'backup': backup, 'games': changedGames, 'flagged_students': flagged}, c);
    db.logAdmin('migrate_levels_v6', 'games=$changedGames flagged=$flagged backup=${backup ?? 'None'}', c);
  });
  return {'games': changedGames, 'flagged_students': flagged, 'backup': backup};
}
