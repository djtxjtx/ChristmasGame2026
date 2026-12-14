/// v3.4 학년대별 랭킹 (Python app/rank_groups.py 중 구성 읽기·순위 계산 부분).
/// 관리 라우트(/api/admin/rank_groups …), /api/ranking/bands, 내보내기는 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'package:cg_core/cg_core.dart';

import 'db.dart' as db;
import 'treasure.dart' as treasure;

const List<Map<String, Object?>> defaultGroups = [
  {'key': 'g1', 'name': '초등 저학년', 'grades': ['초1', '초2', '초3']},
  {'key': 'g2', 'name': '초등 고학년', 'grades': ['초4', '초5', '초6']},
  {'key': 'g3', 'name': '중학생', 'grades': ['중1', '중2', '중3']},
  {'key': 'g4', 'name': '고등학생', 'grades': ['고1', '고2', '고3']},
];
const int nameMax = 20;
final RegExp keyRe = RegExp(r'^[a-z0-9_]{1,20}$');

String _cleanName(Object? v) => pyLeft(dropControl(pyStr(v ?? '')).trim(), nameMax);

String _newKey(Set<String> used) {
  var n = 1;
  while (used.contains('g$n')) {
    n++;
  }
  return 'g$n';
}

List<Map<String, Object?>> getGroups() {
  final saved = db.getSetting('rank_groups');
  if (saved is! List) {
    return [for (final g in defaultGroups) {...g, 'grades': List<String>.from(g['grades'] as List)}];
  }
  final out = <Map<String, Object?>>[];
  final seen = <String>{};
  final keys = <String>{};
  for (final x in saved) {
    if (x is! Map) continue;
    final name = _cleanName(x['name']);
    if (name.isEmpty) continue;
    var key = pyStr(pyOr(x['key'], ''));
    if (!keyRe.hasMatch(key) || keys.contains(key)) key = _newKey(keys);
    keys.add(key);
    final grades = <String>[];
    final src = x['grades'] is List ? x['grades'] as List : const [];
    for (final g in src) {
      if (allGrades.contains(g) && !seen.contains(g)) {
        seen.add(g as String);
        grades.add(g);
      }
    }
    out.add({'key': key, 'name': name, 'grades': grades});
  }
  return out;
}

Map<String, Object?>? groupForGrade(Object? grade, [List<Map<String, Object?>>? groups]) {
  for (final x in groups ?? getGroups()) {
    if ((x['grades'] as List).contains(grade)) return x;
  }
  return null;
}

int _rankIn(db.Conn conn, Object? coins, [List? grades]) {
  var sql = 'SELECT COUNT(*) FROM students WHERE disabled=0 AND ${treasure.scoreSql()}>?';
  final args = <Object?>[coins];
  if (grades != null) {
    if (grades.isEmpty) return 1;
    sql += ' AND grade IN (${List.filled(grades.length, '?').join(',')})';
    args.addAll(grades);
  }
  return conn.scalarInt(sql, args) + 1;
}

/// 학생의 학년대 순위 {group_key, group_name, rank, overall_rank}
Map<String, Object?>? position(Object? studentId, [db.Conn? conn]) {
  final c = conn ?? db.connect();
  final st = c.select1('SELECT grade, ${treasure.scoreSql()} AS coins_earned FROM students WHERE id=?', [studentId]);
  if (st == null) return null;
  final g = groupForGrade(st['grade']);
  final overall = _rankIn(c, st['coins_earned']);
  if (g != null) {
    return {'group_key': g['key'], 'group_name': g['name'], 'rank': _rankIn(c, st['coins_earned'], g['grades'] as List), 'overall_rank': overall};
  }
  return {'group_key': null, 'group_name': '전체', 'rank': overall, 'overall_rank': overall};
}

Map<String, Object?>? rankUp(Map<String, Object?>? before, Map<String, Object?>? after) {
  if (before == null || after == null || before['group_key'] != after['group_key']) return null;
  final a = after['rank'] as int, b = before['rank'] as int;
  if (a >= b) return null;
  return {'group': after['group_name'], 'group_key': after['group_key'], 'before': b, 'after': a, 'up': b - a};
}
